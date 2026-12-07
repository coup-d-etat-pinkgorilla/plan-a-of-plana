"""MMC M1 · M2 (regen design §2 · §3 · §9, CM 2026-11-24 17:30, CM 2026-11-25 12:45): the new-student id and
display-name check, and the approve / hold writes of contract draft developer-tools-metadata-additions-v1 (draft 5).

Reads the packaged student catalog (read-only) for the real id shapes and the costume table. The write tests build a
synthetic lock, store and JP versions with the helpers of test_metadata_manager_detect (temporary folders) and write
only a temporary user folder; the real store, lock, install and user folder are never opened.
"""
from __future__ import annotations

from copy import deepcopy
from datetime import datetime, timezone
import json
from pathlib import Path
import tempfile
import unittest

from jsonschema import Draft202012Validator

from tools import metadata_manager_additions as ad
from tools import metadata_manager_write_store as store
import test_metadata_manager_detect as t

HERE = Path(__file__).resolve()
ROOT = next(parent for parent in HERE.parents if (parent / 'backend/data/metadata/v1/student_catalog.json').is_file())
CATALOG_PATH = ROOT / 'backend/data/metadata/v1/student_catalog.json'
CATALOG = json.loads(CATALOG_PATH.read_text(encoding='utf-8'))['students']
# M4: the landed contract beside this test's backend (contracts/ of the checkout this file sits in).
CONTRACT = HERE.parents[2] / 'contracts/developer-tools-metadata-additions-v1.schema.json'
SCHEMA = json.loads(CONTRACT.read_text(encoding='utf-8'))
MEASURED_COSTUMES = {  # regen design §2.1 (281 students after the R-39 approvals)
    'racer': ('레이싱', 2), 'swimsuit': ('수영복', 50), 'new_year': ('새해', 10), 'dress': ('드레스', 9), 'battle': ('무장', 7),
    'bunny_girl': ('바니걸', 5), 'band': ('밴드', 4), 'school_uniform': ('교복', 4), 'maid': ('메이드', 4),
    'hot_springs': ('온천', 4), 'sportswear': ('체육복', 4), 'camping': ('캠핑', 3), 'cheerleader': ('응원단', 3),
    'pajama': ('파자마', 3), 'idol': ('아이돌', 3), 'christmas': ('크리스마스', 2), 'part_timer': ('아르바이트', 2),
    'qipao': ('치파오', 2), 'guide': ('가이드', 2), 'magical': ('매지컬', 2), 'casual': ('사복', 2), 'riding': ('라이딩', 1),
    'terror': ('테러', 1), 'kid': ('어린이', 1)}


def students(*extra):
    rows = {'hoshino': {'display_name': '호시노', 'variant': None}, 'aru': {'display_name': '아루', 'variant': None},
            'hoshino_swimsuit': {'display_name': '호시노(수영복)', 'variant': '수영복'},
            'aru_new_year': {'display_name': '아루(새해)', 'variant': '새해'},
            'hatsune_miku': {'display_name': '하츠네 미쿠', 'variant': None}}
    for sid, name, variant in extra:
        rows[sid] = {'display_name': name, 'variant': variant}
    return rows


class RuleTests(unittest.TestCase):
    def setUp(self):
        self.rules = ad.build_rules(students(), aliases=['오지상', ' Hoshi '], batch_ids=['kei_swimsuit'])

    def problems(self, sid, name='새 학생', **kwargs):
        return ad.check(self.rules, sid, name, **kwargs)[0]

    def test_every_catalog_id_has_the_shape_and_is_taken(self):
        rules = ad.build_rules(CATALOG)
        self.assertEqual(len(rules['taken_ids']), len(CATALOG))
        for sid, record in CATALOG.items():
            problems, _notices, _hint = ad.check(rules, sid, record['display_name'])
            self.assertNotIn('id_shape', problems, sid)
            self.assertNotIn('id_machine_form', problems, sid)
            self.assertIn('id_taken', problems, sid)
            self.assertIn('name_taken', problems, sid)

    def test_the_costume_table_matches_the_measured_catalog(self):
        table = ad.costume_table(CATALOG)
        self.assertEqual({row['segment']: (row['variant'], row['count']) for row in table}, MEASURED_COSTUMES)
        self.assertEqual([row['segment'] for row in table][:3], ['swimsuit', 'new_year', 'dress'])

    def test_each_problem_code(self):
        cases = {
            'id_shape': ['Hoshino', 'h', '1aru', 'aru__b', 'aru_', 'a' * 33, 'aru-x'],
            'id_machine_form': ['jp_10003', 'ch_20063', 'cand_1'],
            'id_taken': ['hoshino', 'aru_new_year'],
            'id_blocked': ['swimsuit'],
            'id_costume_only': ['new_year', 'swimsuit'],
            'id_batch_duplicate': ['kei_swimsuit'],
        }
        for code, ids in cases.items():
            for sid in ids:
                self.assertIn(code, self.problems(sid), (code, sid))
        self.assertIn('id_alias', ad.check(ad.build_rules(students(), aliases=['shiroko2']), 'shiroko2', '새 학생')[0])
        self.assertIn('id_derived_taken', self.problems('mika', derived_taken={'mika'}))
        self.assertIn('id_locked', self.problems('mika', approved_id='misono_mika'))
        self.assertNotIn('id_locked', self.problems('mika', approved_id='mika'))
        for name in ('', '   ', '가' * 101, '이름\x07'):
            self.assertIn('name_shape', self.problems('mika', name), repr(name))
        self.assertIn('name_taken', self.problems('mika', ' 호시노(수영복) '))
        self.assertIn('already_installed', self.problems('mika', installed=True))
        self.assertEqual(self.problems('mika', '미카'), [])

    def test_problems_come_in_table_order(self):
        problems = self.problems('swimsuit', '호시노', derived_taken={'swimsuit'}, approved_id='x_y', installed=True)
        self.assertEqual(problems, ['id_blocked', 'id_costume_only', 'id_derived_taken', 'id_locked', 'name_taken',
                                    'already_installed'])
        self.assertEqual(problems, [code for code in ad.PROBLEMS if code in problems])

    def test_costume_notices_and_hint(self):
        def notices(sid, name):
            _problems, found, hint = ad.check(self.rules, sid, name)
            return found, hint
        self.assertEqual(notices('aru_swimsuit', '아루(수영복)'), (['id_costume_hint'], 'aru'))
        self.assertEqual(notices('aru_swimsuit', '아루(드레스)'), (['id_costume_hint', 'costume_mismatch'], 'aru'))
        self.assertEqual(notices('aru_swimsuit', '아루'), (['id_costume_hint', 'costume_mismatch'], 'aru'))
        self.assertEqual(notices('aru_astronaut', '아루(우주복)'), (['id_costume_hint', 'costume_new'], 'aru'))
        self.assertEqual(notices('aru_2', '아루(2)'), (['id_costume_hint', 'costume_new', 'digit_segment'], 'aru'))
        self.assertEqual(notices('hatsune_miku_2', '미쿠 2'), (['digit_segment'], None))  # 'hatsune' is no id
        self.assertEqual(notices('mika', '미카'), ([], None))

    def test_names_split_and_compare_whole_values(self):
        self.assertEqual(ad.split_name(' 호시노 (수영복)'), ('호시노', '수영복'))
        self.assertEqual(ad.split_name('하츠네 미쿠'), ('하츠네 미쿠', None))
        self.assertEqual(ad.split_name('시로코*테러'), ('시로코*테러', None))
        self.assertEqual(ad.norm('  SWIMSUIT　 '), 'swimsuit')
        self.assertNotIn('name_taken', self.problems('mika', '호시노 선배'))  # whole values only, never containment
        self.assertEqual(self.rules['aliases'], ['hoshi', '오지상'])

    def test_rules_follow_the_contract(self):
        validator = Draft202012Validator({'$ref': '#/$defs/rules', '$defs': SCHEMA['$defs']})
        rules = ad.build_rules(CATALOG)
        self.assertEqual(sorted(error.message[:120] for error in validator.iter_errors(rules)), [])
        self.assertEqual((rules['id_pattern'], rules['machine_pattern'], rules['id_max_length']),
                         (SCHEMA['$defs']['rules']['properties']['id_pattern']['const'],
                          SCHEMA['$defs']['rules']['properties']['machine_pattern']['const'], 32))
        self.assertIn('swimsuit', rules['blocked'])
        self.assertIn('수영복', rules['blocked'])
        self.assertEqual(list(ad.PROBLEMS), SCHEMA['$defs']['problem_code']['enum'])  # table order
        self.assertEqual(set(ad.NOTICES), set(SCHEMA['$defs']['notice_code']['enum']))
        # Contract draft 4 (CF B, C): names come normalized like aliases; the screen-checkable codes are the const.
        self.assertEqual(rules['taken_display_names'], sorted({ad.norm(name) for name in rules['taken_display_names']}))
        self.assertEqual(rules['screen_checkable'],
                         SCHEMA['$defs']['rules']['properties']['screen_checkable']['const'])

    def test_students_give_the_costume_hint_its_names(self):
        # Contract draft 5 (CF E): every catalog student once, in display form; the ids are exactly taken_ids.
        rules = ad.build_rules(CATALOG)
        self.assertEqual([row['id'] for row in rules['students']], rules['taken_ids'])
        for row in rules['students']:
            record = CATALOG[row['id']]
            self.assertEqual((row['display_name'], row['group']), (record['display_name'], record['group']))
        _problems, notices, hint = ad.check(rules, 'hoshino_dress', '호시노(드레스)')
        self.assertIn('id_costume_hint', notices)
        self.assertEqual(ad.hint_label_values(rules, hint), {
            'base_id': 'hoshino', 'base_name': CATALOG['hoshino']['display_name'], 'group': CATALOG['hoshino']['group']})
        local = ad.build_rules(students())  # synthetic rows carry no group: the label without the group sentence
        self.assertEqual(ad.hint_label_values(local, 'aru'), {'base_id': 'aru', 'base_name': '아루', 'group': None})
        self.assertIsNone(ad.hint_label_values(local, 'mika'))


# --- writes (M1 records schema 2, M2 form.get · approvals.get · approve · hold) --------------------------------------

FIXED = datetime(2026, 12, 6, 1, 2, 3, tzinfo=timezone.utc)
NEW = 'cand.student.20063'  # the named new student of the synthetic new version (合成テスト生徒, CH0350)
LATER = 'cand.student.10003'  # released in the new version, no Japanese name


def validator(name):
    return Draft202012Validator({'$ref': f'#/$defs/{name}', '$defs': SCHEMA['$defs']})


def contract_errors(name, document):
    return sorted(error.message[:160] for error in validator(name).iter_errors(document))


def approve_params(snapshot, **changes):
    params = {'candidate_id': NEW, 'student_id': 'tester', 'display_name': '시험 학생', 'group': '시험 학생',
              'variant': None, 'has_favorite_item': 'no', 'reason': None, 'expected_snapshot_id': snapshot,
              'kr_release': None}
    params.update(changes)
    return params


class WriteTests(unittest.TestCase):
    def setUp(self):
        self.box = t.Sandbox(self)
        self.new = self.box.new_version()
        folder = tempfile.TemporaryDirectory(prefix='mma-user-')
        self.addCleanup(folder.cleanup)
        self.user = Path(folder.name)
        self.environ = {'BA_PLANNER_USER_DIR': str(self.user)}

    def call(self, method, params, *, environ=None):
        return ad.dispatch({'version': 1, 'method': 'metadata.manager.update.candidates.student.' + method,
                            'params': params}, root=self.box.repo, catalog_path=CATALOG_PATH,
                           environ=self.environ if environ is None else environ, lock_path=self.box.lock,
                           store_root=self.box.store, clock=lambda: FIXED)

    def form(self, candidate_id=NEW, **kwargs):
        response = self.call('form.get', {'candidate_id': candidate_id}, **kwargs)
        self.assertTrue(response['ok'], response)
        self.assertEqual(contract_errors('response_form_get', response), [])
        return response['result']

    def approve(self, candidate_id=NEW, **changes):
        snapshot = self.form(candidate_id)['snapshot_id']
        return self.call('approve', approve_params(snapshot, candidate_id=candidate_id, **changes))

    def hold(self, candidate_id=NEW, reason='id를 다시 정함'):
        snapshot = self.form(candidate_id)['snapshot_id']
        return self.call('hold', {'candidate_id': candidate_id, 'reason': reason, 'expected_snapshot_id': snapshot})

    def records_file(self):
        return self.user / store.RECORDS_RELATIVE

    def records(self):
        return json.loads(self.records_file().read_bytes())

    def refused(self, response, problems):
        self.assertFalse(response['ok'], response)
        self.assertEqual(contract_errors('error_write', response), [])
        self.assertEqual(response['error']['type'], 'Validation')
        self.assertEqual(response['error']['details']['problems'], problems)

    def new_row(self, cid=20063):
        characters, _skills = t.tables_to()
        return next(row for row in characters if row['id'] == cid)

    def pin_new_version(self):
        """Lead's step 5: the lock pins the new version (same extract bytes as Sandbox.new_version)."""
        dll = b'SYNTHETIC-NOT-A-CLIENT dll 1.74\n'
        files = dict(t.CLIENT, **{'GameAssembly.dll': dll})
        manifest_files = {name: t.sha(data) for name, data in files.items()}
        characters, skills = t.tables_to()
        tables = {'CharacterExcel.json': t.dump({'data_list': characters}),
                  'CharacterSkillListExcel.json': t.dump({'data_list': skills}),
                  'EquipmentExcel.json': t.dump({'data_list': t.EQUIPMENT_TO}),
                  t.detect.LOCALIZE_TABLE: t.dump({'data_list': t.LOCALIZE_TO}),
                  'ItemExcel.json': t.dump({'data_list': t.ITEMS_TO})}
        record = self.box.extract(self.new, 'exceldb-json', tables, manifest_files)
        lock = {'schema': 'ba-client-data.lock.v1', 'consumer': 'v7', 'store_root': str(self.box.store),
                'written_utc': '2026-12-07T00:00:00+00:00',
                'pins': {'jp': {'version_id': self.new, 'client_version': t.NEW_VERSION, 'bundle_revision': None,
                                'files': manifest_files}},
                'extracts': [record]}
        t.write(self.box.lock, t.dump(lock))

    def install(self, sid='tester', cid=20063):
        """XB's step 8: the catalog refs get the character id."""
        refs = dict(t.REFS, **{sid: [cid]})
        t.write(self.box.repo / t.detect.REFS, t.dump({'schemaVersion': 1, 'provenance': {}, 'students': refs}))

    def name_later(self, name='合成ナカマ', key=7004):
        """The new version re-extracted (same id) with a Japanese name for LATER; every other row stays the same."""
        characters, skills = t.tables_to()
        named = [dict(row, localize_etc_id=key) if row['id'] == 10003 else row for row in characters]
        self.box.new_version(characters=named, skills=skills, localize=t.LOCALIZE_TO + [{'key': key, 'name_jp': name}])

    def test_form_of_a_new_candidate_follows_the_contract(self):
        page = self.form()
        data = page['data']
        self.assertEqual((page['availability'], page['unavailable_reasons']),
                         ('partial', ['blocked_standalone_review_pending']))
        self.assertEqual((data['phase'], data['to_version_id'], data['character_id'], data['approval']),
                         ('candidate', self.new, 20063, None))
        self.assertEqual(data['helper'], {'label': t.NAME_JP, 'dev_name': 'CH0350', 'school_raw': 'Trinity',
                                          'school_label': '트리니티', 'portrait': None})
        self.assertEqual(data['can_approve'], {'enabled': True, 'disabled_reason': None})
        self.assertEqual(data['can_hold'], {'enabled': False, 'disabled_reason': ad.HOLD_AFTER_APPROVAL})
        self.assertEqual([row['id'] for row in data['rules']['students']], data['rules']['taken_ids'])
        self.assertEqual(len(data['rules']['taken_ids']), len(CATALOG))
        self.assertEqual(self.form(LATER)['data']['helper']['label'], 'Later_default')  # no Japanese name: dev_name
        self.assertFalse(self.records_file().exists())  # reads write nothing

    def test_a_candidate_without_a_japanese_name_is_listed_but_cannot_be_approved(self):
        # CM 2026-11-28 15:00 ⑤: the user keeps JP 1.75.0's 10155 (no Japanese name) as the update check. Its form
        # opens, approve is off with one sentence and refused the same way; nothing is written. Hold needs an
        # approval first.
        data = self.form(LATER)['data']
        self.assertEqual((data['phase'], data['helper']['label'], data['approval']),
                         ('candidate', 'Later_default', None))
        self.assertEqual((data['can_approve'], data['can_hold']),
                         ({'enabled': False, 'disabled_reason': ad.NAMELESS},
                          {'enabled': False, 'disabled_reason': ad.HOLD_AFTER_APPROVAL}))
        response = self.approve(LATER, student_id='later', display_name='나중 학생', group='나중 학생')
        self.assertEqual((response['error']['type'], response['error']['message']), ('NotFound', ad.NAMELESS))
        self.assertEqual(contract_errors('error_write', response), [])
        self.assertEqual(self.hold(LATER)['error']['message'], ad.NOTHING_TO_HOLD)
        self.assertFalse(self.records_file().exists())
        self.assertEqual(self.form()['data']['can_approve'], {'enabled': True, 'disabled_reason': None})  # named: on
        # The version an approval binds decides: once it names the row, the candidate is approvable.
        self.name_later()
        named = self.form(LATER)['data']
        self.assertEqual((named['helper']['label'], named['can_approve']),
                         ('合成ナカマ', {'enabled': True, 'disabled_reason': None}))
        self.assertTrue(self.approve(LATER, student_id='later', display_name='나중 학생', group='나중 학생')['ok'])

    def test_approve_writes_one_entry_bound_to_the_version_and_row(self):
        before = self.form()['snapshot_id']
        response = self.call('approve', approve_params(before, kr_release='released', reason=' 이름 확인 '))
        self.assertTrue(response['ok'], response)
        self.assertEqual(contract_errors('response_approve', response), [])
        result = response['result']
        self.assertEqual(result['previous_snapshot_id'], before)
        self.assertEqual(result['snapshot_id'], self.form()['snapshot_id'])
        self.assertNotEqual(result['snapshot_id'], before)
        self.assertEqual(result['data']['receipt'], {
            'capability': 'student_additions_review', 'revision': 1, 'recorded_at': '2026-12-06T01:02:03Z',
            'storage': {'kind': 'user_folder', 'display': store.RECORDS_RELATIVE}})
        view = result['data']['view']
        self.assertEqual((view['state'], view['student_id'], view['phase'], view['subject_valid'], view['kr_release'],
                          view['reason']), ('approved', 'tester', 'candidate', True, 'released', '이름 확인'))
        records = self.records()
        self.assertEqual(records['schema_version'], 2)
        row_sha = ad.character_row_sha256(self.new_row())
        self.assertEqual(records['student_additions'], {NEW: {
            'state': 'approved', 'character_id': 20063, 'to_version_id': self.new, 'character_row_sha256': row_sha,
            'student_id': 'tester', 'display_name': '시험 학생', 'group': '시험 학생', 'variant': None,
            'has_favorite_item': 'no', 'kr_release': 'released', 'reason': '이름 확인',
            'subject_digest': ad.subject_digest(self.new, 20063, row_sha), 'recorded_at': '2026-12-06T01:02:03Z'}})
        form = self.form()['data']
        self.assertEqual(form['can_hold'], {'enabled': True, 'disabled_reason': None})
        self.assertNotIn('tester', form['rules']['batch_ids'])  # its own id is no batch duplicate
        self.assertIn('tester', self.form(LATER)['data']['rules']['batch_ids'])
        self.assertEqual(sorted(p.name for p in self.records_file().parent.iterdir()), ['review-records.json'])

    def test_problems_refuse_with_codes_and_write_nothing(self):
        self.refused(self.approve(student_id='aru', display_name='아루'), ['id_taken', 'name_taken'])
        self.refused(self.approve(student_id='Shiroko'), ['id_shape'])  # a string id is id_shape, not request_shape
        self.refused(self.approve(student_id='jp_20063'), ['id_machine_form'])
        self.refused(self.approve(student_id='swimsuit'), ['id_blocked', 'id_costume_only'])
        self.refused(self.approve(display_name='   '), ['name_shape'])
        t.write(self.box.repo / ad.PORTRAITS / 'orphan.png', b'SYNTHETIC-NOT-A-PNG\n')  # a portrait of no student
        self.refused(self.approve(student_id='orphan'), ['id_derived_taken'])
        self.assertFalse(self.records_file().exists())

    def test_malformed_requests_are_request_shape(self):
        snapshot = self.form()['snapshot_id']
        for changes in ({'kr_release': '2026/12/06'}, {'kr_release': '2026-02-30'}, {'has_favorite_item': 'maybe'},
                        {'group': '   '}, {'variant': ''}, {'student_id': 7}, {'display_name': None},
                        {'candidate_id': 'cand.item.equipment.3'}):
            self.refused(self.call('approve', approve_params(snapshot, **changes)), ['request_shape'])
        params = approve_params(snapshot)
        params.pop('kr_release')
        self.refused(self.call('approve', params), ['request_shape'])
        self.refused(self.call('hold', {'candidate_id': NEW, 'reason': ' ', 'expected_snapshot_id': snapshot}),
                     ['request_shape'])
        read = self.call('form.get', {'candidate_id': 'cand.student.x'})
        self.assertEqual((read['error']['type'], 'details' in read['error']), ('Validation', False))
        self.assertEqual(contract_errors('error', read), [])
        self.assertEqual(self.call('approvals.get', {'limit': 10})['error']['type'], 'Validation')
        self.assertFalse(self.records_file().exists())

    def test_stale_snapshot_and_concurrent_writer(self):
        stale = self.call('approve', approve_params('0' * 64))
        self.assertEqual((stale['error']['type'], 'details' in stale['error']), ('StaleSnapshot', False))
        self.assertEqual(contract_errors('error_write', stale), [])
        snapshot = self.form()['snapshot_id']
        self.assertTrue(self.call('approve', approve_params(snapshot))['ok'])
        again = self.call('approve', approve_params(snapshot, student_id='tester_two'))
        self.assertEqual(again['error']['type'], 'StaleSnapshot')  # the form changed with the first write
        self.assertEqual(self.records()['student_additions'][NEW]['student_id'], 'tester')

    def test_same_approval_again_writes_nothing(self):
        first = self.approve()
        raw = self.records_file().read_bytes()
        second = self.call('approve', approve_params(first['result']['snapshot_id']))
        self.assertTrue(second['ok'], second)
        self.assertEqual(second['result']['data']['receipt']['revision'], 1)
        self.assertEqual(self.records_file().read_bytes(), raw)

    def test_hold_releases_the_id_and_only_then_another_id_is_taken(self):
        self.assertTrue(self.approve()['ok'])
        self.refused(self.approve(student_id='tester_two'), ['id_locked'])
        held = self.hold()
        self.assertTrue(held['ok'], held)
        self.assertEqual(contract_errors('response_hold', held), [])
        view = held['result']['data']['view']
        self.assertEqual((view['state'], view['student_id'], view['has_favorite_item'], view['reason']),
                         ('held', 'tester', None, 'id를 다시 정함'))
        self.assertEqual(self.form()['data']['can_hold']['disabled_reason'], ad.HOLD_AFTER_APPROVAL)
        self.assertIn('tester', self.form(LATER)['data']['rules']['batch_ids'])  # a held id stays reserved
        self.name_later()  # an approvable second candidate (a nameless one is refused before its id is read)
        self.refused(self.approve(LATER, student_id='tester', display_name='나중 학생', group='나중 학생'),
                     ['id_batch_duplicate'])
        again = self.approve(student_id='tester_two', display_name='시험 학생 둘', group='시험 학생 둘')
        self.assertTrue(again['ok'], again)
        self.assertEqual(self.records()['revision'], 3)

    def test_hold_without_an_approval_is_not_found(self):
        response = self.hold()
        self.assertEqual((response['error']['type'], response['error']['message']), ('NotFound', ad.NOTHING_TO_HOLD))
        self.assertEqual(contract_errors('error_write', response), [])

    def test_phases_follow_the_lock_and_the_refs(self):
        self.assertTrue(self.approve()['ok'])
        self.pin_new_version()  # the candidate comparison is gone (no_new_version), the approval stays checkable
        form = self.form()['data']
        self.assertEqual((form['phase'], form['to_version_id'], form['approval']['subject_valid']),
                         ('awaiting_install', self.new, True))
        self.assertTrue(form['can_approve']['enabled'] and form['can_hold']['enabled'])
        approvals = self.call('approvals.get', {})
        self.assertEqual(contract_errors('response_approvals_get', approvals), [])
        self.assertEqual(approvals['result']['data']['counts'],
                         {'approved': 1, 'held': 0, 'invalid': 0, 'awaiting_install': 1, 'installed': 0})
        self.assertEqual(approvals['result']['unavailable_reasons'], ['no_new_version'])
        # Never named before the pin: the comparison is gone, and in the pinned tables it has no Japanese name (R-39 ④:
        # no release evidence), so it is no old student either — nothing to name.
        response = self.call('form.get', {'candidate_id': LATER})
        self.assertEqual(response['error']['type'], 'NotFound')
        self.install()
        form = self.form()['data']
        self.assertEqual(form['phase'], 'installed')
        self.assertEqual((form['can_approve'], form['can_hold']), ({'enabled': False, 'disabled_reason': ad.INSTALLED},
                                                                   {'enabled': False, 'disabled_reason': ad.INSTALLED}))
        self.refused(self.approve(), ['already_installed'])
        self.refused(self.hold(), ['already_installed'])
        counts = self.call('approvals.get', {})['result']['data']['counts']
        self.assertEqual(counts, {'approved': 1, 'held': 0, 'invalid': 0, 'awaiting_install': 0, 'installed': 1})

    def test_a_changed_row_releases_the_approval(self):
        self.assertTrue(self.approve()['ok'])
        characters, skills = t.tables_to()
        changed = [dict(row, release_date='2026-12-16') if row['id'] == 20063 else row for row in characters]
        self.box.new_version(characters=changed, skills=skills)  # the same version id, re-extracted
        form = self.form()['data']
        self.assertEqual((form['approval']['state'], form['approval']['subject_valid']), ('approved', False))
        counts = self.call('approvals.get', {})['result']['data']['counts']
        self.assertEqual((counts['approved'], counts['invalid']), (0, 1))
        again = self.approve(student_id='tester_two', display_name='시험 학생 둘', group='시험 학생 둘')
        self.assertTrue(again['ok'], again)  # an approval that no longer matches locks no id
        entry = self.records()['student_additions'][NEW]
        self.assertEqual(entry['character_row_sha256'], ad.character_row_sha256(dict(self.new_row(),
                                                                                    release_date='2026-12-16')))

    def test_unknown_or_installed_without_record_is_not_found(self):
        for candidate_id in ('cand.student.20064', 'cand.student.10001', 'cand.student.99999'):
            response = self.call('form.get', {'candidate_id': candidate_id})
            self.assertEqual(response['error']['type'], 'NotFound', candidate_id)

    def test_no_user_folder_turns_the_writes_off(self):
        environ = {'BA_PLANNER_USER_DIR': str(self.user / 'missing')}
        page = self.form(environ=environ)
        self.assertEqual(page['data']['can_approve']['disabled_reason'], store.NO_USER_FOLDER)
        self.assertIn('records_unavailable', page['unavailable_reasons'])
        response = self.call('approve', approve_params(page['snapshot_id']), environ=environ)
        self.assertEqual(response['error']['type'], 'Unavailable')
        approvals = self.call('approvals.get', {}, environ=environ)['result']
        self.assertEqual((approvals['availability'], approvals['unavailable_reasons']),
                         ('unavailable', ['records_unavailable']))

    def test_lock_unreadable_makes_the_reads_unavailable(self):
        t.write(self.box.lock, b'{}\n')
        page = self.form()
        self.assertEqual((page['availability'], page['unavailable_reasons'], page['data']),
                         ('unavailable', ['lock_unavailable'], None))
        self.assertEqual(self.call('approve', approve_params('0' * 64))['error']['type'], 'Unavailable')

    def test_schema_1_records_read_as_2_and_are_written_as_2(self):
        acknowledged = {'synthetic_warn': {'reason': '합성 확인', 'subject_digest': 'a' * 64,
                                           'recorded_at': '2026-11-17T10:00:00Z'}}
        t.write(self.records_file(), store.serialize({'schema_version': 1, 'revision': 4,
                                                      'acknowledged': acknowledged, 'changes': {}, 'bundles': {}}))
        self.assertTrue(self.approve()['ok'])
        records = self.records()
        self.assertEqual((records['schema_version'], records['revision'], records['acknowledged']), (2, 5, acknowledged))
        self.assertEqual(list(records['student_additions']), [NEW])
        loaded, state = store.read_records(self.environ)
        self.assertEqual((state, list(ad.approved_entries(loaded))), ('ok', [NEW]))

    def test_records_check_refuses_bad_student_entries(self):
        self.assertTrue(self.approve()['ok'])
        good = self.records()
        store.validate_records(deepcopy(good))
        entry = good['student_additions'][NEW]
        for change in ({'character_id': 20064}, {'student_id': None}, {'student_id': 'Tester'},
                       {'has_favorite_item': 'maybe'}, {'kr_release': '2026/12/06'}, {'state': 'released'},
                       {'to_version_id': 'kr-1'}, {'character_row_sha256': None}):
            bad = deepcopy(good)
            bad['student_additions'][NEW] = dict(entry, **change)
            with self.assertRaises(ValueError, msg=str(change)):
                store.validate_records(bad)
        bad = deepcopy(good)
        bad['student_additions'][NEW] = dict(entry, state='held', reason=None, has_favorite_item=None)
        with self.assertRaises(ValueError):  # a hold always says why
            store.validate_records(bad)

    def test_writes_are_screen_only(self):
        self.assertEqual(ad.MCP_EXPOSED, {ad.APPROVALS})
        self.assertEqual(ad.METHODS - ad.MCP_EXPOSED, {ad.FORM, ad.APPROVE, ad.HOLD})

    def add_old_student(self, cid=10150, dev='CH0369', *, visible=True, name='コトネ', key=7010, new_version=False):
        """R-39: a pinned-version student the catalog never took, in a sandbox of its own. The pinned extract gets one
        more student row and, unless name is None, its LocalizeEtc row ('' is an empty name, like 1.73.0's 10152) —
        the release evidence detect.old_students needs. Without new_version no new version is loaded (the gap path:
        the approval binds the pin); with it the new version carries the same row (it binds the new version)."""
        self.box = t.Sandbox(self)
        characters, skills = t.tables_from()
        row = t.character(cid, dev, school='Gehenna', visible=visible, localize_etc_id=key)
        tables = {'CharacterExcel.json': t.dump({'data_list': characters + [row]}),
                  'CharacterSkillListExcel.json': t.dump({'data_list': skills + [t.skill(cid)]}),
                  'EquipmentExcel.json': t.dump({'data_list': t.EQUIPMENT_FROM})}
        if name is not None:
            tables[t.detect.LOCALIZE_TABLE] = t.dump({'data_list': [{'key': key, 'name_jp': name}]})
        self.box.records[0] = self.box.extract(self.box.pin, 'exceldb-json', tables, self.box.pin_files)
        self.box.write_lock()
        self.new = None
        if new_version:
            new_characters, new_skills = t.tables_to()
            self.new = self.box.new_version(characters=new_characters + [row], skills=new_skills + [t.skill(cid)],
                                            localize=t.LOCALIZE_TO + [{'key': key, 'name_jp': name or ''}])
        return f'cand.student.{cid}'

    def test_an_old_pinned_student_outside_the_catalog_is_approved_against_the_pin(self):
        old = self.add_old_student()
        data = self.form(old)['data']
        self.assertEqual((data['phase'], data['to_version_id'], data['character_id']), ('candidate', self.box.pin, 10150))
        self.assertEqual((data['helper']['label'], data['helper']['dev_name']), ('コトネ', 'CH0369'))
        self.assertEqual(data['can_approve'], {'enabled': True, 'disabled_reason': None})
        approvals = self.call('approvals.get', {})
        self.assertEqual(contract_errors('response_approvals_get', approvals), [])
        self.assertEqual(approvals['result']['unavailable_reasons'], ['no_new_version'])
        response = self.approve(old, student_id='testpinned', display_name='가상 핀 학생', group='가상 핀 학생')
        self.assertTrue(response['ok'], response)
        entry = self.records()['student_additions'][old]
        self.assertEqual((entry['state'], entry['to_version_id'], entry['character_id']),
                         ('approved', self.box.pin, 10150))
        self.assertEqual(self.form(old)['data']['phase'], 'awaiting_install')  # the lock pins it already
        self.assertTrue(self.hold(old)['ok'])
        self.assertTrue(self.approve(old, student_id='testpinned', display_name='가상 핀 학생', group='가상 핀 학생')['ok'])
        self.install('testpinned', 10150)
        self.assertEqual(self.form(old)['data']['phase'], 'installed')

    def test_a_hidden_or_nameless_pinned_row_outside_the_catalog_is_no_candidate(self):
        # Strict S3 (the 1.73.0 fallback row 10144), and no Japanese name — 1.73.0's 10152 (CH0252): no release
        # evidence, so it stays out and a person decides it (R-39 ④).
        for cid, dev, kwargs in ((10144, 'CH0355_02', {'visible': False}), (10152, 'CH0252', {'name': ''}),
                                 (10152, 'CH0252', {'name': None})):
            candidate_id = self.add_old_student(cid, dev, **kwargs)
            response = self.call('form.get', {'candidate_id': candidate_id})
            self.assertFalse(response['ok'], response)
            self.assertEqual(response['error']['type'], 'NotFound', kwargs)

    def test_with_a_new_version_an_old_student_binds_the_new_version(self):
        old = self.add_old_student(new_version=True)
        data = self.form(old)['data']
        self.assertEqual((data['phase'], data['to_version_id'], data['helper']['label']), ('candidate', self.new, 'コトネ'))
        self.assertTrue(self.approve(old, student_id='testpinned', display_name='가상 핀 학생', group='가상 핀 학생')['ok'])
        self.assertEqual(self.records()['student_additions'][old]['to_version_id'], self.new)
        self.assertEqual(self.form(old)['data']['approval']['subject_valid'], True)

    def test_an_id_kept_for_the_old_students_is_taken_for_the_new_version(self):
        old = self.add_old_student()
        self.assertTrue(self.approve(old, display_name='시험 학생 하나', group='시험 학생 하나')['ok'])
        self.new = self.box.new_version()  # the next version arrives before the install
        self.assertEqual(self.form(old)['data']['phase'], 'awaiting_install')  # still bound to the pin
        self.refused(self.approve(NEW), ['id_batch_duplicate'])  # both go into one regeneration


if __name__ == '__main__':
    unittest.main()
