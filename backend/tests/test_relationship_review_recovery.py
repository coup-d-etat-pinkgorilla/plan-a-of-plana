"""R7/R5: real calculator + JSON repository + strict protocol, no game connection."""
from copy import deepcopy
import json
from pathlib import Path
import tempfile
import unittest

from jsonschema import Draft202012Validator
from core.repository_store import JsonRepository
from core.scanner_session import ScannerSessionService, ScanBatchResult
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.student_candidate_validation import StudentCandidateValidator
from core.student_scan_review import pending_from_wire

ROOT = Path(__file__).resolve().parents[2]
# Existing independently captured S4 fixture; these are not inferred user-report ranks.
MIKA = {'version': 1, 'student_id': 'mika', 'values': {
    'level': 90, 'student_star': 5, 'bond_rank': 74, 'skill2': 10,
    'equip1': 'T10', 'equip1_level': 70, 'equip2': 'T10', 'equip2_level': 70,
    'equip3': 'T10', 'equip3_level': 70, 'weapon_state': 'weapon_equipped',
    'weapon_star': 4, 'weapon_level': 60, 'stat_hp': 25, 'stat_atk': 25, 'stat_heal': 25,
    'combat_hp': 95756, 'combat_atk': 6893, 'combat_def': 121, 'combat_heal': 5948}}


class RelationshipReviewRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.repo = JsonRepository(Path(self.temp.name))
        self.pid = self.repo.create_profile('Synthetic R7 R5', 'fixture')['profile']['profile_id']
        self.schema = Draft202012Validator(json.loads((ROOT / 'contracts/scanner-protocol-v1.schema.json').read_bytes()))
        self.counter = 0

    def service(self, rows=None):
        validator = StudentCandidateValidator(self.repo)
        s = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(rows or []), 'failed'),
            inventory_matcher=lambda *_: [], repository=self.repo, student_validator=validator,
            asset_status=lambda: {'ready': True})
        self.addCleanup(s.close)
        return s

    def start(self, payload=MIKA, evidence=None):
        s = self.service([{'payload': deepcopy(payload), 'evidence': evidence or []}])
        start = s.start('student', 'fixture', self.pid)
        s.wait(start['session_id'])
        return s, s.snapshot(start['session_id'], start['generation'])['candidates'][0]

    def call(self, s, method, payload, error=None, schema=True):
        request = {'protocol': 1, 'id': 'fixture', 'type': 'request', 'method': method, 'payload': payload}
        if schema:
            self.schema.validate(request)
        response = ScannerProtocolV1(s).handle(request)
        self.schema.validate(response)
        if error:
            self.assertEqual(error, response['payload']['error']['code'], response)
        else:
            self.assertNotIn('error', response['payload'], response)
        return response['payload']

    @staticmethod
    def ids(item):
        return {k: item[k] for k in ('session_id', 'generation', 'candidate_id')}

    def review(self, s, item, approve=False, **answers):
        return self.call(s, 'scanner.candidate.review', {**self.ids(item),
            'expected_candidate_revision': item['revision'], 'candidate_payload': item['payload'],
            'approve': approve, 'reason': 'edited_and_revalidated_in_scan_page', **answers})['candidate']

    def revalidate(self, s, item, **answers):
        return self.call(s, 'scanner.candidate.revalidate', {**self.ids(item),
            'expected_candidate_revision': item['revision'], **answers})['candidate']

    def persist(self, s, item, method='scanner.candidate.defer', error=None, **overrides):
        self.counter += 1
        return self.call(s, method, {**self.ids(item), 'candidate_revision': item['revision'],
            'profile_id': self.pid, 'expected_repository_revision': self.repo.get_state(self.pid)['revision'],
            'idempotency_key': f'fixture-{self.counter}', **overrides}, error=error)

    def restart(self):
        self.repo = JsonRepository(Path(self.temp.name))
        s = self.service()
        # This must not invoke discovery, capture or start().
        s._target_provider = lambda: self.fail('restoring review must not discover game windows')
        saved = self.call(s, 'scanner.review.pending', {'profile_id': self.pid})
        return s, saved['snapshot']['candidates'][0]

    @staticmethod
    def stat(item):
        return next(row for row in item['evidence'] if row['field'] == 'student_stat_validation')

    def test_real_mika_normal_and_restored_review_revalidate_approve_apply(self):
        for restore in (False, True):
            with self.subTest(restore=restore):
                # Q-P15 (MMC 12-10): each pass on its own profile. The first pass confirms these same Mika values, and
                # a saved row that would apply nothing is not reopened.
                self.pid = self.repo.create_profile(f'Synthetic R7 R5 {restore}', f'fixture-{restore}')['profile'][
                    'profile_id']
                s, item = self.start()
                self.assertEqual('dependency_missing', self.stat(item)['status'])
                if restore:
                    self.persist(s, item)
                    s.close()
                    s, item = self.restart()
                item = self.review(s, item, relationship_ranks={'10122': 41}, relationship_unowned_ids=[])
                self.assertEqual('verified', self.stat(item)['status'])
                self.assertFalse(item['approved'])
                item = self.revalidate(s, item)
                self.assertEqual('verified', self.stat(item)['status'])
                if restore:
                    self.persist(s, item, 'scanner.candidate.commit', error='review_required')
                item = self.review(s, item, approve=True)
                self.persist(s, item, 'scanner.candidate.commit')
                students = self.repo.get_state(self.pid)['students']
                self.assertEqual(['mika'], [r['student_id'] for r in students])
                self.assertEqual(74, students[0]['values']['bond_rank'])
                self.assertEqual([], self.repo.get_student_scan_review(self.pid)['candidates'])

    def test_explicit_unowned_synthetic_stats_restore_and_apply_without_alternate_profile(self):
        payload = deepcopy(MIKA)
        # Synthetic no-alternate scenario: base contribution from the known fixture.
        payload['values'].update(combat_hp=94100, combat_atk=6635)
        validator = StudentCandidateValidator(self.repo)
        expected = validator(payload, self.pid, {}, frozenset({10122}))['details']['expected']
        # Generated synthetic screen for the persistence branch, not user ground truth.
        payload['values'].update(combat_hp=expected['MaxHP'], combat_atk=expected['AttackPower'])
        s, item = self.start(payload)
        item = self.review(s, item, relationship_ranks={}, relationship_unowned_ids=[10122])
        self.assertEqual('verified', self.stat(item)['status'])
        row = self.stat(item)['details']['relationship_contributions'][1]
        self.assertEqual('unowned', row['ownership'])
        self.assertFalse(row['applied']); self.assertIsNone(row['rank'])
        self.persist(s, item)
        s.close()
        s, item = self.restart()
        item = self.revalidate(s, item)
        self.assertEqual('verified', self.stat(item)['status'])
        item = self.review(s, item, approve=True)
        self.persist(s, item, 'scanner.candidate.commit')
        self.assertEqual(['mika'], [r['student_id'] for r in self.repo.get_state(self.pid)['students']])

    def test_owned_answers_survive_defer_and_fresh_repository(self):
        s, item = self.start()
        item = self.review(s, item, relationship_ranks={'10122': 41})
        self.persist(s, item)
        s.close()
        s, item = self.restart()
        self.assertFalse(item['approved']); self.assertTrue(item['review_required'])
        item = self.revalidate(s, item)
        self.assertEqual('verified', self.stat(item)['status'])
        row = self.stat(item)['details']['relationship_contributions'][1]
        self.assertEqual(('mika_swimsuit', '미카(수영복)', 'owned', False, 41),
                         (row['student_id'], row['display_name'], row['ownership'], row['confirmed_record'], row['rank']))

    def test_switch_owned_unowned_and_explicit_clear_removes_stale_answers(self):
        s, item = self.start()
        item = self.revalidate(s, item, relationship_ranks={'10122': 41})
        self.assertEqual('verified', self.stat(item)['status'])
        item = self.revalidate(s, item, relationship_unowned_ids=[10122])
        self.assertEqual('suspicious', self.stat(item)['status'])
        item = self.revalidate(s, item, relationship_ranks={'10122': 41})
        self.assertEqual('verified', self.stat(item)['status'])
        item = self.revalidate(s, item, relationship_ranks={}, relationship_unowned_ids=[])
        self.assertEqual('dependency_missing', self.stat(item)['status'])

    def test_invalid_answers_do_not_mutate_candidate_or_repository(self):
        s, item = self.start()
        for answer in ({'relationship_ranks': {'10122': 0}}, {'relationship_ranks': {'10122': True}},
                       {'relationship_ranks': {'010122': 41}}, {'relationship_ranks': None},
                       {'relationship_unowned_ids': None}, {'relationship_unowned_ids': [True]},
                       {'relationship_unowned_ids': [10122, 10122]},
                       {'relationship_unowned_ids': [999999]}, {'relationship_ranks': {'999999': 41}},
                       {'relationship_ranks': {'10122': 41}, 'relationship_unowned_ids': [10122]}):
            for method in ('scanner.candidate.review', 'scanner.candidate.revalidate'):
                with self.subTest(answer=answer, method=method):
                    payload = {**self.ids(item), 'expected_candidate_revision': item['revision'], **answer}
                    if method.endswith('.review'):
                        payload.update(candidate_payload=item['payload'], approve=False, reason='fixture')
                    self.call(s, method, payload, error='invalid_payload', schema=False)
                    self.assertEqual(item, s.candidate(item['session_id'], item['generation'], item['candidate_id']))
                    self.assertEqual(0, self.repo.get_state(self.pid)['revision'])

    def test_unknown_rows_exist_before_required_field_early_return(self):
        validator = StudentCandidateValidator(self.repo)
        for values in ({}, {'level': 90, 'student_star': 5, 'bond_rank': 74}):
            row = validator({'student_id': 'mika', 'values': values}, self.pid)['details']['relationship_contributions'][1]
            self.assertEqual(('mika_swimsuit', 'unknown', False),
                             (row['student_id'], row['ownership'], row['confirmed_record']))
            self.assertIsNotNone(row['display_name'])

    def test_restored_missing_dependency_or_stat_mismatch_cannot_be_approved_into_current(self):
        s, item = self.start()
        self.persist(s, item)
        s, item = self.restart()
        item = self.review(s, item, approve=True)
        self.persist(s, item, 'scanner.candidate.commit', error='review_required')
        item = self.review(s, item, approve=True, relationship_unowned_ids=[10122])
        self.assertEqual('suspicious', self.stat(item)['status'])
        self.persist(s, item, 'scanner.candidate.commit', error='review_required')
        self.assertEqual([], self.repo.get_state(self.pid)['students'])
        self.assertEqual(1, len(self.repo.get_student_scan_review(self.pid)['candidates']))

    def test_unrelated_uncertain_evidence_still_requires_explicit_confirmation(self):
        s, item = self.start(evidence=[{'field': 'level', 'status': 'uncertain', 'source': 'fixture'}])
        item = self.review(s, item, relationship_ranks={'10122': 41})
        self.assertEqual('verified', self.stat(item)['status'])
        self.assertTrue(item['review_required'])
        self.persist(s, item, 'scanner.candidate.commit', error='review_required')

    def test_legacy_pending_rows_remain_readable_and_invalid_saved_answers_rejected(self):
        row = {'candidate_id': 'legacy', 'revision': 1, 'payload': MIKA, 'evidence': [], 'audit': []}
        self.assertEqual(row, pending_from_wire({'version': 1, 'candidates': [row]})['candidates'][0])
        for inputs in ({'ranks': {'10122': 0}, 'unowned_ids': []},
                       {'ranks': {}, 'unowned_ids': [999999]},
                       {'ranks': {'10122': 41}, 'unowned_ids': [10122]}):
            with self.assertRaises(ValueError):
                pending_from_wire({'version': 1, 'candidates': [{**row, 'relationship_inputs': inputs}]})

    def test_missing_static_data_still_allows_pending_without_answers(self):
        payload = deepcopy(MIKA)
        payload['student_id'] = 'unmapped_fixture_student'
        s, item = self.start(payload)
        self.assertEqual('partial', self.stat(item)['status'])
        self.persist(s, item)
        s.close()
        s, item = self.restart()
        item = self.revalidate(s, item)
        self.assertEqual('partial', self.stat(item)['status'])
        self.assertEqual([], self.repo.get_state(self.pid)['students'])

    def test_report_payloads_reproduce_missing_dependencies_without_guessing_ranks(self):
        cases = json.loads((Path(__file__).parent / 'fixtures/relationship_review/reports.json').read_text(encoding='utf-8'))
        self.assertEqual(24, len(cases))
        for report in sorted({case['report'] for case in cases}):
            group = [case for case in cases if case['report'] == report]
            s = self.service([{'payload': case['payload'], 'evidence': []} for case in group])
            start = s.start('student', 'fixture', self.pid, student_scan_mode='full')
            s.wait(start['session_id'])
            items = s.snapshot(start['session_id'], start['generation'])['candidates']
            self.assertEqual(len(group), len(items))
            for case, item in zip(group, items):
                self.check_report_candidate(s, case, item)
            s.close()

    def check_report_candidate(self, s, case, item):
        with self.subTest(report=case['report'], student=case['payload']['student_id']):
            # S6-F no longer treats bare payload ranks (evidence=[]) as direct proof.
            # The original report's missing subset may therefore grow, never shrink by guessing.
            from core.student_stats_catalog import student_stat_record
            expected = sorted(student_stat_record(case['payload']['student_id']).relationship.alternate_ids)
            self.assertTrue(set(case['alternate_ids']).issubset(expected))
            evidence = self.stat(item)
            self.assertEqual('dependency_missing', evidence['status'])
            actual = sorted(int(d['key']) for d in evidence['details']['dependencies'] if d['kind'] == 'alternate_relationship')
            self.assertEqual(expected, actual)
            rows = [r for r in evidence['details']['relationship_contributions'] if r['kind'] == 'alternate']
            self.assertTrue(all(r['student_id'] and r['display_name'] for r in rows))
            self.persist(s, item)
            restored = self.service()
            saved = restored.pending_students(self.pid)
            restored_item = next(i for i in saved['snapshot']['candidates'] if i['candidate_id'] == item['candidate_id'])
            result = self.revalidate(restored, restored_item)
            self.assertEqual('dependency_missing', self.stat(result)['status'])
            self.assertEqual(expected, sorted(int(d['key']) for d in self.stat(result)['details']['dependencies']
                                             if d['kind'] == 'alternate_relationship'))
            self.assertEqual([], self.repo.get_state(self.pid)['students'])
            restored.close()

    def test_confirmed_record_is_separate_from_candidate_ownership_override(self):
        self.repo.update_students(self.pid, [{'version': 1, 'student_id': 'mika_swimsuit',
            'values': {'bond_rank': 41}}], 0, 'confirmed-alternate')
        validator = StudentCandidateValidator(self.repo)
        row = validator(MIKA, self.pid)['details']['relationship_contributions'][1]
        self.assertEqual(('owned', True, 41), (row['ownership'], row['confirmed_record'], row['rank']))
        row = validator(MIKA, self.pid, {}, frozenset({10122}))['details']['relationship_contributions'][1]
        self.assertEqual(('unowned', True, None), (row['ownership'], row['confirmed_record'], row['rank']))
        self.assertEqual(41, self.repo.get_state(self.pid)['students'][0]['values']['bond_rank'])

    def test_real_validator_revision_conflict_and_disk_failure_preserve_pending_until_retry(self):
        s, item = self.start()
        self.persist(s, item)
        s.close()
        s, item = self.restart()
        old_revision = item['revision']
        item = self.review(s, item, relationship_ranks={'10122': 41})
        self.call(s, 'scanner.candidate.revalidate', {**self.ids(item),
            'expected_candidate_revision': old_revision}, error='candidate_revision_conflict')
        item = self.review(s, item, approve=True)
        self.persist(s, item, 'scanner.candidate.commit', expected_repository_revision=0, error='revision_conflict')
        def fault(stage):
            if stage == 'before_write':
                raise OSError('synthetic disk failure')
        self.repo._fault = fault
        self.persist(s, item, 'scanner.candidate.commit', error='persistence_failed')
        self.assertEqual([], self.repo.get_state(self.pid)['students'])
        self.assertEqual(1, len(self.repo.get_student_scan_review(self.pid)['candidates']))
        self.repo._fault = lambda _: None
        self.persist(s, item, 'scanner.candidate.commit')
        self.assertEqual([], self.repo.get_student_scan_review(self.pid)['candidates'])

    def test_rank_limits_and_unknown_restore_legacy_are_not_assumed_unowned(self):
        s, item = self.start()
        for rank in (1, 100):
            item = self.revalidate(s, item, relationship_ranks={'10122': rank})
            self.assertEqual(rank, self.stat(item)['details']['relationship_contributions'][1]['rank'])
        legacy = {'candidate_id': 'legacy', 'revision': 1, 'payload': MIKA, 'evidence': [], 'audit': []}
        self.repo.save_student_scan_review(self.pid, legacy, 0, 'legacy')
        s, item = self.restart()
        item = self.revalidate(s, item)
        self.assertEqual('dependency_missing', self.stat(item)['status'])
