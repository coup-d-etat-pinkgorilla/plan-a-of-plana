"""MMC writes: contract, review records in a temporary user folder, atomicity, staleness, dry runs.

Every test uses a temporary BA_PLANNER_USER_DIR (or a temporary LOCALAPPDATA) passed as a dict and a
temporary repository root; no test writes the real user folder or the real alias override (C2).
"""
from copy import deepcopy
from datetime import datetime, timezone
from hashlib import sha256
import io
import json
import os
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from tools import metadata_manager_read as a
from tools import metadata_manager_read_b as b
from tools import metadata_manager_write as w
from tools import metadata_manager_write_store as store
from tools.metadata_manager_read import status
from test_metadata_manager_read import sample_model

ROOT = Path(__file__).resolve().parents[2]
CONTRACTS = ROOT / 'contracts'
SCHEMA = json.loads((CONTRACTS / 'developer-tools-metadata-write-v1.schema.json').read_text(encoding='utf-8'))
B_SCHEMA = json.loads((CONTRACTS / 'developer-tools-metadata-read-b-v1.schema.json').read_text(encoding='utf-8'))
REGISTRY = Registry().with_resources([(schema['$id'], Resource.from_contents(schema)) for schema in (
    json.loads((CONTRACTS / 'developer-tools-metadata-read-v1.schema.json').read_text(encoding='utf-8')),
    B_SCHEMA, SCHEMA)])
FIXED = datetime(2026, 11, 17, 10, 0, 0, tzinfo=timezone.utc)
B_CHANGE = json.loads((CONTRACTS / 'fixtures/developer_tools_metadata_read_b_v1.json').read_text(encoding='utf-8'))
B_CHANGE = next(case for case in B_CHANGE['cases'] if case['id'] == 'changes_get_available_shape')
B_CHANGE = B_CHANGE['response']['result']['data']['changes'][0]


def validator(name):
    return Draft202012Validator({'$ref': SCHEMA['$id'] + '#/$defs/' + name}, registry=REGISTRY)


def b_validator(name):
    return Draft202012Validator({'$ref': B_SCHEMA['$id'] + '#/$defs/' + name}, registry=REGISTRY)


def change_row(change_id, level, note_line=None):
    return dict(deepcopy(B_CHANGE), id=change_id, level=level, target='합성 대상 ' + change_id,
                field='합성 필드', note_line=note_line)


def check(check_id, kind, value='1'):
    return dict(id=check_id, name='합성 ' + check_id, note=None, value=value, value_note=None, diff_from=None,
                diff_to=None, mono=False, source=None, status=status(kind, 'synthetic_' + kind, '합성 ' + kind))


class SyntheticB(b.ReadModel):
    """MM B model with synthetic warn/ok/blocked checks, changes and check runs (real ones have none)."""

    def __init__(self, base, *, checks=(), changes=(), runs=(), bundle_label=None, **kwargs):
        super().__init__(base, **kwargs)
        self._checks, self._changes, self._runs = deepcopy(list(checks)), deepcopy(list(changes)), list(runs)
        self._bundle_label = bundle_label

    def overview_groups(self):
        groups = super().overview_groups()
        groups[0]['items'].extend(deepcopy(self._checks))
        return groups

    def change_rows(self):
        return deepcopy(self._changes)

    def check_runs(self):
        return list(self._runs)

    def bundle_rows(self):
        rows = super().bundle_rows()
        if self._bundle_label:
            rows[0]['label'] = self._bundle_label
        return rows


def fingerprint(root):
    root = Path(root)
    return {path.relative_to(root).as_posix(): (sha256(path.read_bytes()).hexdigest() if path.is_file() else 'dir')
            for path in sorted(root.rglob('*'))}


class WriteTests(unittest.TestCase):
    def setUp(self):
        user = tempfile.TemporaryDirectory()
        repo = tempfile.TemporaryDirectory()
        self.addCleanup(user.cleanup)
        self.addCleanup(repo.cleanup)
        self.user, self.repo = Path(user.name), Path(repo.name)
        self.env = {'BA_PLANNER_USER_DIR': str(self.user)}
        self.options = dict(checks=[check('synthetic_warn', 'warn'), check('synthetic_ok', 'ok')],
                            changes=[change_row('chg_l1_a', 'L1', '합성 노트 가'), change_row('chg_l1_b', 'L1'),
                                     change_row('chg_l3', 'L3'), change_row('chg_none', None)])

    def model(self, method='overview.get', **overrides):
        records, pin, state = b.records_inputs(self.env)
        options = dict(self.options, **overrides)
        return SyntheticB(sample_model(), pins={} if pin is None else {'review_records': pin},
                          records=records, records_state=state, **options)

    def call(self, method, params, *, model_options=None, **kwargs):
        options = model_options or {}
        kwargs.setdefault('b_factory', lambda read_method: self.model(read_method, **options))
        kwargs.setdefault('environ', self.env)
        return w.dispatch({'version': 1, 'method': 'metadata.manager.' + method, 'params': params},
                          root=self.repo, catalog_path=self.repo / 'catalog.json', clock=lambda: FIXED, **kwargs)

    def snapshot(self, **options):
        return self.model(**options).snapshot

    def records_file(self):
        return self.user / store.RECORDS_RELATIVE

    def ack(self, reason='합성 확인 사유', **params):
        return self.call('checks.acknowledge', dict(dict(check_id='synthetic_warn', reason=reason,
                                                         expected_snapshot_id=self.snapshot()), **params))

    def assert_valid(self, method, response):
        self.assertTrue(response['ok'], response)
        errors = list(validator('response_' + method.replace('.', '_')).iter_errors(response))
        self.assertEqual(errors, [], method)

    # --- contract ------------------------------------------------------------------------------
    def test_contract_fixtures_and_rejects(self):
        Draft202012Validator.check_schema(SCHEMA)
        top = Draft202012Validator(SCHEMA, registry=REGISTRY)
        fixtures = json.loads((CONTRACTS / 'developer-tools-metadata-write-v1.fixtures.json').read_text(encoding='utf-8'))
        methods = set()
        for case in fixtures['cases']:
            short = case['method'][len(w.PREFIX):]
            methods.add(short)
            for part, prefix in (('request', 'request_'), ('response', 'response_')):
                with self.subTest(case=case['id'], part=part):
                    self.assertEqual(list(top.iter_errors(case[part])), [])
                    self.assertEqual(list(validator(prefix + short.replace('.', '_')).iter_errors(case[part])), [])
        self.assertEqual(methods, set(w.METHODS))
        self.assertEqual([e['error']['type'] for e in fixtures['errors']], sorted(a.ERRORS))
        rejects = json.loads((CONTRACTS / 'developer-tools-metadata-write-v1.reject.fixtures.json').read_text(encoding='utf-8'))
        for reject in rejects['rejects']:
            with self.subTest(reject=reject['id']):
                self.assertTrue(list(top.iter_errors(reject['document'])))
        self.assertEqual(list(SCHEMA['$defs']['capability_table']['required']), list(w.CAPABILITY_KEYS))

    def test_fixture_requests_pass_server_validation(self):
        fixtures = json.loads((CONTRACTS / 'developer-tools-metadata-write-v1.fixtures.json').read_text(encoding='utf-8'))
        for case in fixtures['cases']:
            with self.subTest(case=case['id']):
                w.validate(case['method'][len(w.PREFIX):], case['request']['params'])

    # --- capabilities ---------------------------------------------------------------------------
    def test_capabilities_follow_user_decisions(self):
        response = self.call('write.capabilities', {})
        self.assert_valid('write.capabilities', response)
        table = response['result']['data']
        self.assertEqual(list(table), list(w.CAPABILITY_KEYS))
        enabled = {key for key, value in table.items() if value['enabled']}
        self.assertEqual(enabled, {'changes_review', 'checks_acknowledge', 'release_bundle_check',
                                   'update_dry_run', 'release_dry_run'})
        self.assertEqual(table['aliases_edit']['disabled_reason'], w.ALIASES_OFF)
        self.assertEqual(table['aliases_edit']['storage'], {'kind': 'repository', 'display': a.ALIAS_REF})
        self.assertEqual(table['item_names_edit']['disabled_reason'], w.ITEM_NAMES_OFF)
        self.assertEqual(table['update_execute']['disabled_reason'], '사용자 PC 실행 전용 · 별도 승인')
        self.assertEqual(table['release_build']['disabled_reason'], '사용자 PC 실행 전용 · 별도 승인')
        self.assertEqual(table['checks_acknowledge']['storage'],
                         {'kind': 'user_folder', 'display': 'developer-tools/metadata-manager/review-records.json'})
        self.assertEqual(fingerprint(self.user), {})

    def test_default_user_folder_must_be_recognised_and_is_never_created(self):
        local = self.user
        env = {'LOCALAPPDATA': str(local)}
        v7 = local / 'BA Planner' / 'v7'
        for prepare in (lambda: None, lambda: v7.mkdir(parents=True)):
            prepare()
            response = self.call('write.capabilities', {}, environ=env)
            self.assertEqual(response['result']['data']['checks_acknowledge']['disabled_reason'], store.NO_USER_FOLDER)
            reply = self.call('checks.acknowledge', dict(check_id='synthetic_warn', reason='사유',
                                                         expected_snapshot_id=self.snapshot()), environ=env)
            self.assertEqual(reply['error'], {'type': 'Unavailable', 'message': store.NO_USER_FOLDER})
            self.assertFalse((v7 / 'developer-tools').exists())
        self.assertEqual(sorted(p.name for p in v7.iterdir()), [])
        (v7 / '.v7-migration.json').write_text('{}', encoding='utf-8')
        self.assertTrue(self.call('write.capabilities', {}, environ=env)['result']['data']['checks_acknowledge']['enabled'])

    # --- acknowledge ----------------------------------------------------------------------------
    def test_acknowledge_writes_one_file_and_moves_the_snapshot(self):
        before = self.snapshot()
        response = self.ack()
        self.assert_valid('checks.acknowledge', response)
        result = response['result']
        self.assertEqual(result['previous_snapshot_id'], before)
        self.assertNotEqual(result['snapshot_id'], before)
        self.assertEqual(result['snapshot_id'], self.snapshot())
        self.assertEqual(result['data']['receipt'], {
            'capability': 'checks_acknowledge',
            'storage': {'kind': 'user_folder', 'display': store.RECORDS_RELATIVE},
            'revision': 1, 'recorded_at': '2026-11-17T10:00:00Z'})
        self.assertEqual(result['data']['view']['acknowledged'], [{'check_id': 'synthetic_warn', 'reason': '합성 확인 사유'}])
        files = fingerprint(self.user)
        self.assertEqual(sorted(files), ['developer-tools', 'developer-tools/metadata-manager', store.RECORDS_RELATIVE])
        raw = self.records_file().read_bytes()
        self.assertTrue(raw.endswith(b'}\n') and b'\r' not in raw)
        record = json.loads(raw)
        self.assertEqual(record['revision'], 1)
        self.assertEqual(record['acknowledged']['synthetic_warn']['subject_digest'],
                         store.check_subject(check('synthetic_warn', 'warn')))
        self.assertEqual(fingerprint(self.repo), {})
        for name in ('overview_get', 'release_plan_get'):
            page = self.model().handle(name.replace('_get', '.get').replace('_', '.'), {})
            self.assertEqual(list(b_validator('page_' + name).iter_errors(page)), [])
        release = self.model().handle('release.plan.get', {})['data']
        self.assertEqual(release['note_acknowledged'], ['확인한 경고 · 합성 synthetic_warn — 합성 확인 사유'])

    def test_acknowledge_rejections_write_nothing(self):
        self.assertTrue(self.ack()['ok'])
        written = fingerprint(self.user)
        cases = [
            (dict(check_id='synthetic_absent'), 'NotFound'),
            (dict(check_id='synthetic_ok'), 'Validation'),
            (dict(check_id='students.count'), 'Validation'),
            (dict(reason='   '), 'Validation'),
            ({}, 'Validation'),
            (dict(expected_snapshot_id='c' * 64), 'StaleSnapshot'),
        ]
        for params, kind in cases:
            with self.subTest(params=params):
                reply = self.ack(**params)
                self.assertEqual(reply['error']['type'], kind, reply)
                self.assertEqual(fingerprint(self.user), written)
        self.assertEqual(self.ack()['error']['message'], w.NO_CHANGE)

    def test_records_apply_only_while_the_subject_matches(self):
        self.assertTrue(self.ack()['ok'])
        changed = dict(self.options, checks=[check('synthetic_warn', 'warn', value='2')])
        overview = self.model(**changed).handle('overview.get', {})['data']
        self.assertEqual(overview['acknowledged'], [])
        self.assertEqual(self.model().handle('overview.get', {})['data']['acknowledged'][0]['check_id'], 'synthetic_warn')

    # --- approve / hold -------------------------------------------------------------------------
    def approve(self, ids, reason=None):
        return self.call('changes.approve', dict(change_ids=ids, reason=reason, expected_snapshot_id=self.snapshot()))

    def hold(self, change_id, reason=None):
        return self.call('changes.hold', dict(change_id=change_id, reason=reason, expected_snapshot_id=self.snapshot()))

    def test_approve_and_hold_rules(self):
        for ids, reason, kind in ((['chg_l1_a', 'chg_l3'], '사유', 'Validation'), (['chg_l3'], None, 'Validation'),
                                  (['chg_none'], '  ', 'Validation'), (['chg_l1_a', 'chg_absent'], None, 'NotFound')):
            with self.subTest(ids=ids, reason=reason):
                self.assertEqual(self.approve(ids, reason)['error']['type'], kind)
                self.assertFalse(self.records_file().exists())
        batch = self.approve(['chg_l1_a', 'chg_l1_b'])
        self.assert_valid('changes.approve', batch)
        self.assertEqual([(c['id'], c['state'], c['reason']) for c in batch['result']['data']['changes']],
                         [('chg_l1_a', 'approved', '일괄'), ('chg_l1_b', 'approved', '일괄')])
        self.assertEqual(self.approve(['chg_l1_a', 'chg_l1_b'])['error']['message'], w.NO_CHANGE)
        held = self.hold('chg_l3', ' 원천 확인 대기 ')
        self.assert_valid('changes.hold', held)
        self.assertEqual((held['result']['data']['change']['state'], held['result']['data']['change']['reason']),
                         ('held', '원천 확인 대기'))
        self.assertEqual(held['result']['data']['receipt']['revision'], 2)
        self.assertEqual(self.hold('chg_l3', '원천 확인 대기')['error']['message'], w.NO_CHANGE)
        single = self.approve(['chg_l3'], 'L3 사유')
        self.assert_valid('changes.approve', single)
        self.assertEqual(single['result']['data']['changes'][0]['state'], 'approved')
        self.assertEqual(self.approve(['chg_none'], '분류 전 사유')['result']['data']['changes'][0]['reason'], '분류 전 사유')
        page = self.model().handle('changes.get', dict(w.CHANGES_PAGE, limit=20))
        self.assertEqual(list(b_validator('page_changes_get').iter_errors(page)), [])
        release = self.model().handle('release.plan.get', {})['data']
        self.assertEqual(release['note_lines'], ['합성 노트 가'])

    # --- bundles ------------------------------------------------------------------------------------
    def bundle(self, bundle_id='snapshot', checked=True, **options):
        return self.call('release.bundle.set', dict(bundle_id=bundle_id, checked=checked,
                                                    expected_snapshot_id=self.snapshot(**options)),
                         model_options=options)

    def test_bundle_checks(self):
        response = self.bundle()
        self.assert_valid('release.bundle.set', response)
        bundles = {row['id']: row['checked'] for row in response['result']['data']['view']['bundles']}
        self.assertEqual(bundles, {'snapshot': True, 'first_run': None, 'release': None})
        self.assertEqual(self.bundle()['error']['message'], w.NO_CHANGE)
        self.assertEqual(self.bundle('absent')['error']['type'], 'NotFound')
        self.assertTrue(self.bundle(checked=False)['ok'])
        relabelled = self.model(bundle_label='다른 묶음').handle('release.plan.get', {})['data']['bundles']
        self.assertIsNone(relabelled[0]['checked'])

    # --- concurrency, locking, atomicity ----------------------------------------------------------
    @unittest.skipUnless(os.name == 'nt', 'Windows drive paths')
    def test_checked_target_rejects_drive_components_before_resolution(self):
        for relative in ('C:record.json', 'nested/D:record.json'):
            with self.subTest(relative=relative), self.assertRaises(a.ReadError) as rejected:
                store.checked_target(self.user, relative)
            self.assertEqual('Internal', rejected.exception.kind)

    @unittest.skipUnless(os.name == 'nt', 'Windows final-path resolution')
    def test_checked_target_while_another_writer_creates_its_parent(self):
        import ntpath

        target = self.records_file()
        final_path = ntpath._getfinalpathname
        created = False

        def concurrent_mkdir(path):
            nonlocal created
            try:
                return final_path(path)
            except FileNotFoundError:
                if not created and Path(path) == target:
                    target.parent.mkdir(parents=True)
                    created = True
                raise

        with patch.object(ntpath, '_getfinalpathname', concurrent_mkdir):
            self.assertEqual(store.checked_target(self.user, store.RECORDS_RELATIVE), target)
        self.assertTrue(created)
        self.assertFalse(target.exists())

    def test_concurrent_writes_one_wins_the_other_is_stale(self):
        expected = self.snapshot()
        barrier = threading.Barrier(2)
        local = threading.local()

        def factory(method):
            # Both writers read the same snapshot before either of them writes (first read only;
            # the winner's second read builds its response).
            model = self.model(method)
            if not getattr(local, 'waited', False):
                local.waited = True
                barrier.wait(timeout=30)
            return model

        results = []

        def run(bundle_id):
            results.append(w.dispatch({'version': 1, 'method': 'metadata.manager.release.bundle.set',
                                       'params': dict(bundle_id=bundle_id, checked=True, expected_snapshot_id=expected)},
                                      root=self.repo, catalog_path=self.repo / 'c.json', environ=self.env,
                                      b_factory=factory, clock=lambda: FIXED))

        threads = [threading.Thread(target=run, args=(name,)) for name in ('snapshot', 'first_run')]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=60)
        outcomes = sorted('ok' if r['ok'] else r['error']['type'] for r in results)
        self.assertEqual(outcomes, ['StaleSnapshot', 'ok'])
        self.assertEqual(len(json.loads(self.records_file().read_bytes())['bundles']), 1)

    def test_busy_when_the_target_lock_is_held(self):
        target = store.checked_target(self.user, store.RECORDS_RELATIVE)
        held, release = threading.Event(), threading.Event()

        def holder():
            with store.target_lock(target, self.user):
                held.set()
                release.wait(timeout=30)

        thread = threading.Thread(target=holder)
        thread.start()
        try:
            self.assertTrue(held.wait(timeout=30))
            with patch.object(store, 'LOCK_WAIT_SECONDS', 0.05):
                reply = self.bundle()
            self.assertEqual(reply['error'], {'type': 'Busy', 'message': store.BUSY})
        finally:
            release.set()
            thread.join(timeout=30)
        self.assertFalse(self.records_file().exists())
        self.assertTrue(self.bundle()['ok'])

    def test_lock_key_is_short_hash_of_the_normalised_absolute_path(self):
        target = self.user / 'x.json'
        expected = sha256(os.path.normcase(os.path.abspath(str(target))).encode('utf-8')).hexdigest()[:16]
        self.assertEqual(store.lock_key(target), expected)
        self.assertNotEqual(store.lock_key(target), store.lock_key(self.repo / 'x.json'))

    def test_failed_replace_keeps_the_original_bytes(self):
        self.assertTrue(self.bundle()['ok'])
        original = self.records_file().read_bytes()

        def broken(source, target):
            raise OSError('disk full')

        def locked(source, target):
            raise PermissionError('in use')

        for replace, kind in ((broken, 'Internal'), (locked, 'Busy')):
            with self.subTest(kind=kind):
                reply = self.call('release.bundle.set', dict(bundle_id='release', checked=True,
                                                             expected_snapshot_id=self.snapshot()), replace=replace)
                self.assertEqual(reply['error']['type'], kind)
                self.assertEqual(self.records_file().read_bytes(), original)
                self.assertEqual([p.name for p in self.records_file().parent.iterdir()], ['review-records.json'])
        self.assertEqual(self.call('write.capabilities', {})['result']['data']['changes_review']['enabled'], True)

    def test_leftover_temporary_from_a_dead_writer_is_removed(self):
        folder = self.records_file().parent
        folder.mkdir(parents=True)
        leftover = folder / '.review-records.json.999-deadbeef.mmc-tmp'
        leftover.write_bytes(b'partial')
        self.assertTrue(self.bundle()['ok'])
        self.assertEqual(sorted(p.name for p in folder.iterdir()), ['review-records.json'])

    def test_invalid_records_file_is_never_overwritten(self):
        self.records_file().parent.mkdir(parents=True)
        self.records_file().write_bytes(b'{"schema_version": 1, "revision": 0}\n')
        table = self.call('write.capabilities', {})['result']['data']
        self.assertEqual(table['release_bundle_check']['disabled_reason'], store.INVALID_FILE)
        reply = self.bundle()
        self.assertEqual(reply['error'], {'type': 'Unavailable', 'message': store.INVALID_FILE})
        self.assertEqual(self.records_file().read_bytes(), b'{"schema_version": 1, "revision": 0}\n')
        self.assertEqual(self.model().handle('overview.get', {})['data']['acknowledged'], [])

    def test_linked_folder_is_refused(self):
        junction = self.user / 'developer-tools'
        elsewhere = tempfile.TemporaryDirectory()
        self.addCleanup(elsewhere.cleanup)
        try:
            import _winapi
            _winapi.CreateJunction(elsewhere.name, str(junction))
        except (ImportError, AttributeError, OSError) as error:
            self.skipTest(f'junction not available: {error}')
        # Remove the junction itself (not its target) before the folders are cleaned up.
        self.addCleanup(lambda: os.rmdir(junction) if junction.exists() else None)
        table = self.call('write.capabilities', {})['result']['data']
        self.assertEqual(table['checks_acknowledge']['disabled_reason'], store.LINKED_FOLDER)
        self.assertEqual(self.bundle()['error'], {'type': 'Unavailable', 'message': store.LINKED_FOLDER})
        self.assertEqual(fingerprint(elsewhere.name), {})

    # --- dry runs ----------------------------------------------------------------------------------
    def test_dry_runs_write_nothing_and_start_no_process(self):
        self.assertTrue(self.bundle()['ok'])
        before = (fingerprint(self.user), fingerprint(self.repo))
        snapshot = self.snapshot()
        blocked = AssertionError('a dry run must not start a process')
        with patch('subprocess.Popen', side_effect=blocked), patch('os.system', side_effect=blocked):
            first = self.call('update.step.dry_run', dict(step_number=1, expected_snapshot_id=snapshot))
            third = self.call('update.step.dry_run', dict(step_number=3, expected_snapshot_id=snapshot))
            absent = self.call('update.step.dry_run', dict(step_number=42, expected_snapshot_id=snapshot))
            release = self.call('release.build.dry_run', dict(expected_snapshot_id=snapshot))
            stale = self.call('release.build.dry_run', dict(expected_snapshot_id='c' * 64))
        for method, response in (('update.step.dry_run', first), ('update.step.dry_run', third),
                                 ('release.build.dry_run', release)):
            self.assert_valid(method, response)
            self.assertEqual(response['result']['snapshot_id'], snapshot)
            self.assertEqual(response['result']['previous_snapshot_id'], snapshot)
            self.assertIs(response['result']['data']['plan']['written'], False)
        self.assertTrue(first['result']['data']['plan']['ready'])
        self.assertEqual(third['result']['data']['plan']['blocked_by'],
                         ['앞 단계 ①의 완료가 확인되지 않았습니다.', '앞 단계 ②의 완료가 확인되지 않았습니다.'])
        self.assertEqual(third['result']['data']['plan']['would_run'][0]['tool'], 'store:register_client.py')
        self.assertEqual(absent['error']['type'], 'NotFound')
        self.assertEqual(stale['error']['type'], 'StaleSnapshot')
        self.assertEqual(release['result']['data']['plan']['blocked_by'], [
            '① 배포 점검 실행 기록이 없습니다.', '① 배포 점검: 확인하지 않은 경고가 1개 있습니다.',
            '동봉물 3개 중 2개를 아직 확인하지 않았습니다.'])
        self.assertEqual((fingerprint(self.user), fingerprint(self.repo)), before)

    def test_release_dry_run_ready_when_checks_pass_and_bundles_are_checked(self):
        options = dict(runs=[{'id': 'synthetic_run'}])
        self.assertTrue(self.ack()['ok'])
        for bundle_id in ('snapshot', 'first_run', 'release'):
            self.assertTrue(self.bundle(bundle_id, **options)['ok'])
        reply = self.call('release.build.dry_run', dict(expected_snapshot_id=self.snapshot(**options)),
                          model_options=options)
        self.assert_valid('release.build.dry_run', reply)
        self.assertEqual(reply['result']['data']['plan']['blocked_by'], [])
        self.assertTrue(reply['result']['data']['plan']['ready'])

    # --- aliases / item names stay off (D3 · D4) ------------------------------------------------------
    def test_alias_and_item_name_writes_stay_off(self):
        before = (fingerprint(self.user), fingerprint(self.repo))
        def refuse(*_):
            raise AssertionError('no model is read for a disabled write')
        alias = self.call('students.aliases.set', dict(student_id='test_a', aliases=['가'], expected_snapshot_id='a' * 64),
                          a_factory=refuse, b_factory=refuse)
        self.assertEqual(alias['error'], {'type': 'Unavailable', 'message': w.ALIASES_OFF})
        item = self.call('items.name.set', dict(item_id='gift_b', name='선물 나', expected_snapshot_id='a' * 64),
                         a_factory=refuse, b_factory=refuse)
        self.assertEqual(item['error'], {'type': 'Unavailable', 'message': w.ITEM_NAMES_OFF})
        self.assertEqual((fingerprint(self.user), fingerprint(self.repo)), before)
        self.assertFalse(a.BLOCKED_STANDALONE_VERIFIED)
        self.assertIs(sample_model().alias_index()['data']['blocked_standalone_verified'], False)

    def test_alias_rules_for_the_cm_follow_up(self):
        self.assertEqual(w.normalize_aliases(['  나  나 ', 'NA', 'na', '  ', 'Ｂ']), ['나 나', 'NA', 'Ｂ'])
        problems = w.alias_problems(['수영복', '수영복 미카', '2', '★', 'SWIMSUIT', '가'], ['수영복', 'Swimsuit'])
        self.assertEqual(problems, ['단독으로 쓸 수 없는 이름입니다: 수영복', '숫자 · 기호만인 별명은 쓸 수 없습니다: 2',
                                    '숫자 · 기호만인 별명은 쓸 수 없습니다: ★', '단독으로 쓸 수 없는 이름입니다: SWIMSUIT'])
        self.assertEqual(w.alias_problems([f'별명{n}' for n in range(33)], []), ['학생 한 명의 별명은 32개까지입니다.'])
        previous = {'schema_version': 1, 'revision': 7, 'by_student': {'test_a': ['가'], 'test_b': ['same name']}}
        document = w.alias_document(previous, 'test_a', ['가', '나'])
        self.assertEqual(document['revision'], 8)
        self.assertEqual(previous['by_student']['test_a'], ['가'])
        model = sample_model(aliases=document)
        self.assertTrue(model.alias_valid)
        self.assertEqual(model.aliases['test_a'], ['가', '나'])
        cleared = w.alias_document(document, 'test_a', [])
        self.assertNotIn('test_a', cleared['by_student'])
        self.assertTrue(sample_model(aliases=cleared).alias_valid)

    # --- envelope --------------------------------------------------------------------------------
    def test_invalid_requests_are_rejected_before_any_read(self):
        def refuse(*_):
            raise AssertionError('factory called')
        good = dict(bundle_id='snapshot', checked=True, expected_snapshot_id='a' * 64)
        for params in ({**good, 'extra': 1}, {**good, 'checked': None}, {k: v for k, v in good.items() if k != 'expected_snapshot_id'},
                       {**good, 'expected_snapshot_id': 'A' * 64}, {**good, 'bundle_id': 'with space'}):
            with self.subTest(params=params):
                reply = self.call('release.bundle.set', params, b_factory=refuse)
                self.assertEqual(reply['error']['type'], 'Validation')
        for method, params in (('update.step.dry_run', dict(step_number=True, expected_snapshot_id='a' * 64)),
                               ('update.step.dry_run', dict(step_number=100, expected_snapshot_id='a' * 64)),
                               ('changes.approve', dict(change_ids=['x', 'x'], reason=None, expected_snapshot_id='a' * 64)),
                               ('checks.acknowledge', dict(check_id='x', reason='a\nb', expected_snapshot_id='a' * 64)),
                               ('students.aliases.set', dict(student_id='test_a', aliases=['가'] * 2, expected_snapshot_id='a' * 64)),
                               ('write.capabilities', dict(x=1))):
            with self.subTest(method=method):
                self.assertEqual(self.call(method, params, b_factory=refuse)['error']['type'], 'Validation')
        self.assertEqual(self.call('update.step.run', dict(step_number=1, expected_snapshot_id='a' * 64))['error']['type'], 'NotFound')
        self.assertEqual(self.call('release.build', dict(expected_snapshot_id='a' * 64))['error']['type'], 'NotFound')
        broken = w.dispatch({'version': 1, 'method': 'metadata.manager.write.capabilities', 'params': {}},
                            root=self.repo, catalog_path=self.repo, environ={'BA_PLANNER_USER_DIR': 1})
        self.assertEqual(broken['error'], {'type': 'Internal', 'message': w.NOT_PROCESSED})

    def test_developer_tools_routes_writes_without_migration(self):
        from tools import developer_tools as dev
        with patch.dict(os.environ, {'BA_PLANNER_USER_DIR': str(self.user)}), \
                patch('core.user_state_migration.ensure_default_user_root', side_effect=AssertionError('migration')):
            reply = dev.dispatch({'version': 1, 'method': 'metadata.manager.write.capabilities', 'params': {}})
            self.assertTrue(reply['result']['data']['checks_acknowledge']['enabled'])
            with patch.object(b, 'load_model', return_value=self.model()) as load:
                self.assertTrue(dev.dispatch({'version': 1, 'method': 'metadata.manager.overview.get', 'params': {}})['ok'])
            self.assertIs(load.call_args.kwargs['environ'], os.environ)
            with patch('sys.stdin', io.StringIO(json.dumps({'version': 1, 'method': 'metadata.manager.write.capabilities',
                                                            'params': {}}))), \
                    patch('sys.stdout', io.StringIO()) as out:
                self.assertEqual(dev.main(), 0)
                self.assertTrue(json.loads(out.getvalue())['ok'])
        self.assertEqual(fingerprint(self.user), {})


if __name__ == '__main__':
    unittest.main()
