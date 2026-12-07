"""MMC G5H (R-MMC-G5 ②, CM 2026-11-24 17:30): ⑧ step states from facts (tools.metadata_manager_update_state).

Every case reads a synthetic lock, store and install (test_metadata_manager_detect.Sandbox) in its own temporary
folder and names the store through the environment; the real lock, store, install and user folder are never
opened, nothing is hashed and nothing is written by the code under test.
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from tools import metadata_manager_additions as ad
from tools import metadata_manager_detect as detect
from tools import metadata_manager_read_b as mm
from tools import metadata_manager_update_state as us
from tools import metadata_manager_write as w
import test_metadata_manager_detect as td
from test_metadata_manager_read import sample_model

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = json.loads((ROOT / 'contracts/developer-tools-metadata-read-b-v1.schema.json').read_text(encoding='utf-8'))
WRITE_SCHEMA = json.loads((ROOT / 'contracts/developer-tools-metadata-write-v1.schema.json').read_text(encoding='utf-8'))
# The write contract refers to read-b by $id: both resolve from this registry, never over the network.
REGISTRY = Registry().with_resources([(schema['$id'], Resource.from_contents(schema)) for schema in (
    json.loads((ROOT / 'contracts/developer-tools-metadata-read-v1.schema.json').read_text(encoding='utf-8')),
    SCHEMA, WRITE_SCHEMA)])
PLAN_PAGE = Draft202012Validator({'$ref': SCHEMA['$id'] + '#/$defs/response_update_plan_get'}, registry=REGISTRY)
DRY_RUN = Draft202012Validator({'$ref': WRITE_SCHEMA['$id'] + '#/$defs/response_update_step_dry_run'}, registry=REGISTRY)
PINNED_DONE = ['done', 'done', 'done', 'done', 'unknown', 'done', 'unknown', 'unknown', 'unknown']


class StateTests(unittest.TestCase):
    def setUp(self):
        detect._CACHE.clear()
        self.box = td.Sandbox(self)

    def environ(self, box=None):
        return {'BA_CLIENT_DATA_DIR': str((box or self.box).store)}

    def found(self, box=None):
        box = box or self.box
        return us.evidence(box.repo, self.environ(box))

    def states(self, found):
        return [row['state'] for row in us.steps(found)]

    def facts(self, found, number):
        return {fact['id']: fact['value'] for fact in us.steps(found)[number - 1]['facts']}

    def test_the_pinned_version_went_through_the_lock(self):
        found = self.found()
        self.assertEqual(found['target'], {'version_id': self.box.pin, 'client_version': td.PIN_VERSION, 'pinned': True,
                                           'registered': True, 'loaded': ['exceldb-json', 'gift-affinity'],
                                           'changelog': None, 'status_doc': False})
        self.assertEqual(self.states(found), PINNED_DONE)
        self.assertEqual(self.facts(found, 1), {'pinned_version': f'{self.box.pin} ({td.PIN_VERSION})',
                                                'installed_client': f'{td.PIN_VERSION} · 확인 필요'})
        steps = us.steps(found)
        self.assertEqual([steps[number]['status']['code'] for number in (4, 6, 7, 8)], ['not_recorded'] * 4)
        self.assertEqual(steps[4]['status']['text'], us.NO_DIFF)
        # A changelog from the previous version and the status document make step 5 done.
        changelog = f'jp-1.72.0-00000000__{self.box.pin}.json'
        td.write(self.box.store / 'changelog' / 'jp' / changelog, b'{}')
        td.write(self.box.store / 'status' / 'jp' / f'{self.box.pin}.md', b'# status\n')
        found = self.found()
        self.assertEqual(self.states(found)[4], 'done')
        self.assertEqual(self.facts(found, 5), {'changelog': changelog, 'status_doc': '있음'})

    def test_a_new_client_that_is_not_registered_is_step_one(self):
        td.write(self.box.install / 'game-launcher-config.json', td.dump({'version': td.NEW_VERSION}))
        found = self.found()
        self.assertIsNone(found['target'])
        self.assertEqual(self.states(found), ['current'] + ['locked'] * 8)
        first = us.steps(found)[0]
        self.assertEqual((first['status']['kind'], first['status']['code']), ('warn', 'derived_current'))
        self.assertEqual(self.facts(found, 1)['installed_client'], f'{td.NEW_VERSION} · 고정 버전과 다름')

    def test_an_update_in_progress_follows_the_store(self):
        new = self.box.new_version()
        found = self.found()
        self.assertEqual((found['target']['version_id'], found['target']['pinned']), (new, False))
        self.assertEqual(self.states(found), ['done'] * 4 + ['current'] + ['locked'] * 4)
        self.assertEqual(self.facts(found, 1)['target_version'], f'{new} ({td.NEW_VERSION})')
        td.write(self.box.store / 'changelog' / 'jp' / f'{self.box.pin}__{new}.json', b'{}')
        self.assertEqual(self.states(self.found())[4:6], ['current', 'locked'])  # the status document is missing
        td.write(self.box.store / 'status' / 'jp' / f'{new}.md', b'# status\n')
        self.assertEqual(self.states(self.found()), ['done'] * 5 + ['current'] + ['locked'] * 3)

    def test_a_missing_extract_kind_holds_the_key_and_load_steps(self):
        self.box.new_version(gifts=False)
        found = self.found()
        self.assertEqual(found['target']['loaded'], ['exceldb-json'])
        self.assertEqual(self.states(found), ['done', 'current', 'done'] + ['locked'] * 6)
        self.assertEqual(self.facts(found, 4), {'kinds_loaded': '1 / 2', 'kinds_missing': 'gift-affinity'})

    def test_older_versions_start_no_update_and_the_highest_new_one_is_the_target(self):
        self.box.new_version('1.72.0', dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.72\n')
        self.assertTrue(self.found()['target']['pinned'])  # T2: an older registered version is no new version
        self.box.new_version()
        newest = self.box.new_version('1.75.0', dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.75\n')
        self.assertEqual(self.found()['target']['version_id'], newest)

    def test_new_versions_that_cannot_be_ordered_leave_every_step_unknown(self):
        self.box.new_version('beta1', dll=b'SYNTHETIC-NOT-A-CLIENT beta 1\n')
        self.box.new_version('beta2', dll=b'SYNTHETIC-NOT-A-CLIENT beta 2\n')
        found = self.found()
        self.assertEqual(found['reason'], 'versions_ambiguous')
        self.assertEqual(set(self.states(found)), {'unknown'})
        self.assertIn('new_versions', self.facts(found, 1))

    def test_a_client_registered_before_and_after_its_data_download_follows_the_loaded_one(self):
        # R-49 (CM 11-27 02:55 · 08:02): 1.75.0 was registered when the launcher updated the client and again, under a
        # label, after the game downloaded the data. The two cannot be ordered; the one with tables is the update.
        dll = b'SYNTHETIC-NOT-A-CLIENT dll 1.75\n'
        files = dict(td.CLIENT, **{'GameAssembly.dll': dll})
        before, after = f'jp-1.75.0-{td.sha(dll)[:8]}', f'jp-1.75.0.data.0416bd13-{td.sha(dll)[:8]}'
        self.box.register(before, '1.75.0', files)
        self.box.register(after, '1.75.0.data.0416bd13', files)
        found = self.found()
        self.assertEqual(found['reason'], 'versions_ambiguous')  # nothing loaded yet: still two candidates
        self.assertEqual(set(self.states(found)), {'unknown'})
        self.box.extract(after, 'exceldb-json', {'CharacterExcel.json': td.dump({'data_list': []})},
                         {name: td.sha(data) for name, data in files.items()})
        found = self.found()
        self.assertNotIn('reason', found)
        self.assertEqual((found['target']['version_id'], found['target']['loaded']), (after, ['exceldb-json']))
        self.assertEqual(self.states(found), ['done', 'current', 'done'] + ['locked'] * 6)

    def test_unreadable_facts_leave_every_step_unknown(self):
        cases = {'lock_unavailable': us.evidence(self.box.base / 'elsewhere', self.environ()),
                 'store_disconnected': us.evidence(self.box.repo, {'BA_CLIENT_DATA_DIR': str(self.box.base / 'none')})}
        broken = td.Sandbox(self)
        td.write(broken.store / 'clients' / 'jp' / broken.pin / 'manifest.json', b'{')
        cases['store_unreadable'] = self.found(broken)
        moved = td.Sandbox(self)  # the lock pins a version the store never registered
        lock = json.loads(moved.lock.read_text(encoding='utf-8'))
        fake = 'jp-9.9.9-deadbeef'
        lock['pins']['jp']['version_id'] = fake
        for record in lock['extracts']:
            record['version_id'], record['path'] = fake, f'extracts/jp/{fake}/{record["kind"]}'
        td.write(moved.lock, td.dump(lock))
        cases['pinned_manifest_unavailable'] = self.found(moved)
        for reason, found in cases.items():
            self.assertEqual(found['reason'], reason)
            steps = us.steps(found)
            self.assertEqual({row['state'] for row in steps}, {'unknown'}, reason)
            self.assertEqual(steps[0]['status'], {'kind': 'unknown', 'code': 'evidence_unavailable',
                                                  'text': us.REASON_TEXT[reason]})

    def test_step_six_carries_the_new_student_approvals_as_a_fact_only(self):
        # MMC M3 (R-39): beside step 6, the counts approvals.get gives for the user folder's review records.
        user = tempfile.TemporaryDirectory(prefix='mmu-user-')
        self.addCleanup(user.cleanup)
        relative = 'backend/data/metadata/v1/student_catalog.json'
        catalog = next(parent for parent in Path(__file__).resolve().parents if (parent / relative).is_file()) / relative
        td.write(self.box.repo / relative, catalog.read_bytes())
        environ = dict(self.environ(), BA_PLANNER_USER_DIR=user.name)
        found = us.evidence(self.box.repo, environ)
        self.assertEqual(found['approvals'], {'approved': 0, 'held': 0, 'invalid': 0, 'awaiting_install': 0,
                                              'installed': 0})
        self.assertEqual(self.facts(found, 6)['student_approvals'], '승인 0 · 보류 0 · 설치 대기 0 · 설치됨 0')
        self.box.new_version()

        def call(method, params):
            return ad.dispatch({'version': 1, 'method': ad.PREFIX + ad.STUDENT + method, 'params': params},
                               root=self.box.repo, environ=environ, clock=lambda: td.FIXED)
        before = self.states(us.evidence(self.box.repo, environ))
        form = call('form.get', {'candidate_id': 'cand.student.20063'})
        written = call('approve', {'candidate_id': 'cand.student.20063', 'student_id': 'tester', 'display_name': '시험 학생',
                                   'group': '시험 학생', 'variant': None, 'has_favorite_item': 'no', 'reason': None,
                                   'expected_snapshot_id': form['result']['snapshot_id'], 'kr_release': None})
        self.assertTrue(written['ok'], written)
        found = us.evidence(self.box.repo, environ)
        self.assertEqual((found['approvals']['approved'], found['approvals']['held']), (1, 0))
        self.assertEqual(self.facts(found, 6)['student_approvals'], '승인 1 · 보류 0 · 설치 대기 0 · 설치됨 0')
        self.assertEqual(self.states(found), before)  # a fact only: the states do not wait for approvals
        # A user folder that does not exist: no fact, nothing else changes (never the real user folder).
        bare = us.evidence(self.box.repo, dict(self.environ(), BA_PLANNER_USER_DIR=str(self.box.base / 'no-user-folder')))
        self.assertIsNone(bare['approvals'])
        self.assertNotIn('student_approvals', self.facts(bare, 6))
        self.assertEqual(self.states(bare), before)

    def test_evidence_is_stable_reads_only_and_carries_no_path(self):
        new = self.box.new_version()
        before = self.box.fingerprint()
        with patch.object(detect, '_hash_file', side_effect=AssertionError('the plan must not hash')):
            first, second = self.found(), self.found()
        self.assertEqual(first, second)
        self.assertEqual(self.box.fingerprint(), before)
        text = json.dumps([first, us.steps(first)], ensure_ascii=False)
        for value in (str(self.box.base), self.box.base.as_posix(), 'checked_at', 'duration_ms'):
            self.assertNotIn(value, text)
        self.assertIn(new, text)


class PageTests(unittest.TestCase):
    """The ⑧ page and its dry run read one evidence through read_b and the writer."""

    def setUp(self):
        detect._CACHE.clear()
        self.box = td.Sandbox(self)
        self.environ = {'BA_CLIENT_DATA_DIR': str(self.box.store)}

    def model(self, found):
        return mm.ReadModel(sample_model(), plan_evidence=found)

    def test_page_states_follow_the_evidence_and_stay_valid(self):
        new = self.box.new_version()
        found = mm.load_plan_evidence(self.box.repo, self.environ)
        page = self.model(found).handle('update.plan.get', {})
        PLAN_PAGE.validate({'version': 1, 'ok': True, 'result': page})
        self.assertEqual(page['unavailable_reasons'], ['update_execution_unavailable'])
        self.assertEqual([step['state'] for step in page['data']['steps']], ['done'] * 4 + ['current'] + ['locked'] * 4)
        self.assertEqual(page['data']['history'], [])
        self.assertTrue(all(step['log'] == [] and step['when'] is None and step['executable'] is False
                            for step in page['data']['steps']))
        self.assertIn(new, json.dumps(page['data']['steps'][0]['facts'], ensure_ascii=False))
        # The evidence is part of the snapshot; without it (no environment) every step stays unknown as before.
        plain = mm.ReadModel(sample_model())
        self.assertNotEqual(self.model(found).snapshot, plain.snapshot)
        self.assertEqual(self.model(found).snapshot, self.model(mm.load_plan_evidence(self.box.repo, self.environ)).snapshot)
        self.assertEqual({step['state'] for step in plain.handle('update.plan.get', {})['data']['steps']}, {'unknown'})

    def test_a_fault_in_reading_the_facts_leaves_every_step_unknown(self):
        with patch.object(us, 'evidence', side_effect=RuntimeError('synthetic fault')):
            found = mm.load_plan_evidence(self.box.repo, self.environ)
        self.assertEqual(found, {'reason': 'evidence_failed'})
        page = self.model(found).handle('update.plan.get', {})
        PLAN_PAGE.validate({'version': 1, 'ok': True, 'result': page})
        self.assertEqual(page['unavailable_reasons'], ['update_execution_unavailable', 'store_status_unavailable'])
        self.assertEqual({step['state'] for step in page['data']['steps']}, {'unknown'})

    def test_load_model_reads_the_evidence_only_for_the_plan_with_an_environment(self):
        seen = []
        with patch.object(mm, 'load_plan_evidence', side_effect=lambda root, env: seen.append((root, env)) or None), \
                patch.object(mm, 'load_additions', return_value=None), \
                patch.object(mm.a, 'load_model', return_value=sample_model()):
            for method in ('update.plan.get', 'release.plan.get', 'changes.get', 'overview.get'):
                mm.load_model(self.box.repo, self.box.repo / 'catalog.json', method=method, environ=self.environ)
            mm.load_model(self.box.repo, self.box.repo / 'catalog.json', method='update.plan.get')
        self.assertEqual(seen, [(self.box.repo, self.environ)])

    def test_the_dry_run_follows_the_derived_states(self):
        self.box.new_version()
        found = mm.load_plan_evidence(self.box.repo, self.environ)
        user = tempfile.TemporaryDirectory()
        self.addCleanup(user.cleanup)
        model = self.model(found)

        def dry_run(number):
            response = w.dispatch({'version': 1, 'method': 'metadata.manager.update.step.dry_run',
                                   'params': {'step_number': number, 'expected_snapshot_id': model.snapshot}},
                                  root=Path(user.name), catalog_path=Path(user.name) / 'catalog.json',
                                  environ={'BA_PLANNER_USER_DIR': user.name}, b_factory=lambda method: model,
                                  clock=lambda: datetime(2026, 12, 6, tzinfo=timezone.utc))
            DRY_RUN.validate(response)
            return response['result']['data']['plan']
        self.assertEqual((dry_run(5)['ready'], dry_run(5)['blocked_by']), (True, []))
        self.assertEqual(dry_run(6)['blocked_by'], ['앞 단계 ⑤의 완료가 확인되지 않았습니다.'])
        self.assertEqual(dry_run(9)['blocked_by'], [f'앞 단계 {mark}의 완료가 확인되지 않았습니다.' for mark in '⑤⑥⑦⑧'])


if __name__ == '__main__':
    unittest.main()
