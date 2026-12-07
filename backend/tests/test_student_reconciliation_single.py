from copy import deepcopy
import unittest

import test_student_reconciliation as fixtures
import test_reconciliation_session as session_fixtures
from core.student_reconciliation_adapter import StudentReconciliation
from core.student_reconciliation_single import analyze_single, solve_missing, structural_rank_classes
from core.student_reconciliation import Equation
from core.student_reconciliation_review import reconciliation, context


class SingleInverseTests(unittest.TestCase):
    candidate = fixtures.ReconciliationTests.candidate
    pair = fixtures.ReconciliationTests.pair

    @classmethod
    def setUpClass(cls):
        cls.engine = StudentReconciliation()

    def analyze(self, row, ranks=None, unowned=frozenset()):
        original = deepcopy(row)
        validation = self.engine.validator(row['payload'], None, ranks, unowned)
        result = analyze_single(self.engine, row, validation)
        self.assertEqual(row, original)
        if result is not None:
            reconciliation(result['reconciliation'])
            context(result['context'])
        return result

    def test_unique_missing_rank_and_no_mutation(self):
        row = self.pair()[0]
        result = self.analyze(row)
        self.assertEqual(result['reconciliation']['proposals'], [])
        proposal, = result['reconciliation']['reviews']
        self.assertEqual((proposal['field'], proposal['reason'], proposal['candidate_values']),
                         ('relationship_ranks.10122', 'missing_direct', [17]))
        self.assertEqual(proposal['receipt']['domain'], list(range(101)))
        self.assertEqual(proposal['receipt']['solution_values'], [17])
        self.assertTrue(all(e['matches'] for e in proposal['receipt']['equations']))
        self.assertEqual(result['ranks'], {})
        self.assertFalse(row['approved'])

    def test_two_solutions_saturation_and_no_solution(self):
        for rank, reason, solutions in [(0, 'ambiguous', [0, 1]),
                                       (74, 'saturated_interval', list(range(50, 101))),
                                       (17, 'no_exact_solution', [])]:
            row = self.pair(rank)[0]
            if rank == 17:
                row['payload']['values']['combat_def'] += 1
            result = self.analyze(row)['reconciliation']
            self.assertEqual(result['proposals'], [])
            self.assertEqual(result['reviews'][0]['reason'], reason)
            self.assertEqual(result['reviews'][0]['candidate_values'], solutions)

    def test_two_missing_other_missing_and_no_missing_emit_nothing(self):
        self.assertIsNone(self.analyze(self.candidate('aris', 33, {10066: 17, 10134: 20})))
        row = self.pair()[0]
        row['payload']['values'].pop('stat_hp')
        self.assertIsNone(self.analyze(row))
        self.assertIsNone(self.analyze(row, {10122: 17}))
        self.assertIsNone(self.analyze(self.pair()[0], {10122: 17}))

    def test_confirmed_other_alternate_anchors_single_missing_only(self):
        row = self.candidate('aris', 33, {10066: 17, 10134: 20})
        result = self.analyze(row, {10134: 20})
        self.assertEqual(result['ranks'], {10134: 20})
        self.assertEqual(result['context']['known_ranks'], {'10134': 20})
        obs = result['reconciliation']['reviews'][0]['receipt']['observations']
        self.assertTrue(any(o['value'] == 20 and o['source_kind'] == 'user_confirmed' for o in obs))

    def test_missing_or_uncertain_inputs_outputs_never_propose(self):
        for field in ('bond_rank', 'level', 'combat_atk', 'student_id'):
            row = self.pair()[0]
            next(e for e in row['evidence'] if e['field'] == field)['status'] = 'uncertain'
            self.assertEqual(self.analyze(row)['reconciliation']['proposals'], [])

    def test_any_undefined_domain_value_blocks_false_unique(self):
        calls = []
        def calculate(values):
            rank = values[10122]
            calls.append(rank)
            return None if rank == 100 else (rank, 1, 2, 3)
        result = solve_missing(Equation('synthetic', 'mika', 10059, (10122,),
            (17, 1, 2, 3), calculate), 10122)
        self.assertEqual(calls, list(range(101)))
        self.assertIsNone(result.value)
        self.assertEqual(result.reason, 'incomplete_inputs')
        self.assertEqual(result.solutions, (17,))
        self.assertEqual(result.invalid, (100,))

    def test_structural_classes_never_produce_a_unique_proposal(self):
        groups = structural_rank_classes(self.engine.catalog.students[10122])
        self.assertEqual([g['ranks'] for g in groups], [[0, 1], list(range(50, 101))])
        for group in groups:
            for rank in group['ranks']:
                self.assertEqual(self.analyze(self.pair(rank)[0])['reconciliation']['proposals'], [])

    def test_runtime_receipt_matches_approved_display_fixture_shapes(self):
        import json
        from pathlib import Path
        from jsonschema import Draft202012Validator
        # Use the committed public fixture, never an absolute debug dependency.
        root = Path(fixtures.__file__).resolve().parents[2]
        examples = json.loads((root/'contracts/fixtures/student-reconciliation-v1.json').read_text())
        schema = json.loads((root/'contracts/student-reconciliation-v1.schema.json').read_text())
        cases = [(17, 'missing_direct', 'unique-missing-sibling-rank17'),
                 (74, 'saturated_interval', 'saturated-interval'),
                 (0, 'ambiguous', 'unowned-or-rank1'),
                 (17, 'no_exact_solution', 'equation-no-exact-solution')]
        for rank, reason, name in cases:
            row = self.pair(rank)[0]
            if reason == 'no_exact_solution':
                row['payload']['values']['combat_def'] += 1
            rec = self.analyze(row)['reconciliation']
            Draft202012Validator(schema).validate(rec)
            entry = (rec['reviews'] or rec['proposals'])[0]
            self.assertEqual(entry.get('reason'), reason)
            # Existing approved examples and new runtime receipts use the identical closed wire.
            approved = next(e['reconciliation'] for e in examples if e['case'] == name)
            reference = (approved['reviews'] or approved['proposals'])[0]
            if reason == 'missing_direct':
                self.assertEqual(entry['candidate_values'], [reference['to']])
                self.assertEqual(entry['receipt']['method'], 'constraint_review')
            else:
                self.assertEqual(set(entry), set(reference))
                self.assertEqual(entry['receipt']['method'], reference['receipt']['method'])
            self.assertEqual(set(entry['receipt']), set(reference['receipt']))
            for key in ('domain', 'solution_values', 'solution_count', 'invalid_values', 'tolerance'):
                self.assertEqual(entry['receipt'][key], reference['receipt'][key], key)

    def test_catalog_only_alternate_has_safe_receipt(self):
        number = 20060
        own = next(n for n, r in self.engine.catalog.students.items()
                   if r.relationship.alternate_ids == (number,) and n in self.engine.validator.student_ids)
        sid = self.engine.validator.student_ids[own]
        row = self.candidate(sid, 33, {number: 17})
        result = self.analyze(row)
        entries = result['reconciliation']['proposals'] or result['reconciliation']['reviews']
        self.assertTrue(any(o['student_id'] == self.engine.catalog.students[number].path
                            for o in entries[0]['receipt']['observations']))


class SingleSessionTests(unittest.TestCase):
    candidate = fixtures.ReconciliationTests.candidate
    pair = fixtures.ReconciliationTests.pair
    setUp = session_fixtures.ReconciliationSessionTests.setUp
    review = session_fixtures.ReconciliationSessionTests.review
    enter_alt = session_fixtures.ReconciliationSessionTests.enter_alt
    persist = session_fixtures.ReconciliationSessionTests.persist

    def service(self, rows=(), outcome='completed'):
        return session_fixtures.ReconciliationSessionTests.service(self, rows, 'single', outcome)

    test_apply_approve_commit = session_fixtures.ReconciliationSessionTests.test_apply_revalidate_approve_commit_uses_existing_repository_path
    test_restore_manual_rank = session_fixtures.ReconciliationSessionTests.test_restore_manual_rank_has_no_inverse_grade_and_requires_reapproval
    test_restore_catalog_change = session_fixtures.ReconciliationSessionTests.test_restore_changed_catalog_invalidates_proposal
    test_restore_payload_change = session_fixtures.ReconciliationSessionTests.test_restore_changed_payload_recomputes_before_apply
    test_forged_receipt = session_fixtures.ReconciliationSessionTests.test_forged_request_receipt_ignored_and_marker_rejected
    test_combined_apply_approval = session_fixtures.ReconciliationSessionTests.test_apply_and_approve_in_one_request_rejected
    test_manual_edit = session_fixtures.ReconciliationSessionTests.test_manual_edit_clears_marker_and_receipt
    test_revalidate_edit = session_fixtures.ReconciliationSessionTests.test_revalidate_changed_relationship_also_clears_marker
    test_changed_other_input = session_fixtures.ReconciliationSessionTests.test_changed_other_input_cannot_reuse_proposal_marker
    test_manual_answer = session_fixtures.ReconciliationSessionTests.test_manual_alternate_answer_discards_old_proposal_and_private_context
    test_report_json = session_fixtures.ReconciliationSessionTests.test_report_json_preserves_safe_receipt_without_images

    def test_outside_scope_has_no_key(self):
        rows = [self.candidate('aris', 33, {10066: 17, 10134: 20})]
        _, items = self.service(rows)
        self.assertNotIn('reconciliation', items[0]['payload'])
        row = self.pair()[0]
        row['payload']['values'].pop('stat_hp')
        _, items = self.service([row])
        self.assertNotIn('reconciliation', items[0]['payload'])

    def with_confirmed_rank(self, number, rank):
        original = self.repo.get_state
        sid = self.engine.validator.student_ids[number]
        def state(pid):
            result = original(pid)
            result['students'] = [*result['students'], {'student_id': sid, 'values': {'bond_rank': rank}}]
            return result
        self.repo.get_state = state

    def test_existing_confirmed_rank_has_no_extension(self):
        self.with_confirmed_rank(10122, 17)
        _, items = self.service(self.pair()[:1])
        self.assertNotIn('reconciliation', items[0]['payload'])

    def test_confirmed_other_rank_survives_apply_and_restore(self):
        from core.student_reconciliation_review import MARKER
        self.with_confirmed_rank(10134, 20)
        row = self.candidate('aris', 33, {10066: 17, 10134: 20})
        service, items = self.service([row])
        payload = deepcopy(items[0]['payload'])
        self.assertEqual(payload['reconciliation']['proposals'], [])
        self.assertEqual(payload['reconciliation']['reviews'][0]['candidate_values'], [17])
        item = self.review(service, items[0], payload, relationship_ranks={'10066': 17})
        self.assertEqual(next(e for e in item['evidence'] if e['field'] == 'student_stat_validation')['status'], 'verified')
        self.persist(service, item)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertFalse(restored['approved'])
        current = service._session(restored['session_id'], restored['generation']).candidates[restored['candidate_id']]
        self.assertEqual(current.validation_relationship_ranks, {10066: 17, 10134: 20})

    def test_stale_revision_rejected_after_apply(self):
        service, items = self.service(self.pair()[:1])
        self.enter_alt(service, items[0])
        with self.assertRaises(session_fixtures.ScannerError):
            self.enter_alt(service, items[0])

    def test_restore_changed_known_rank_invalidates_context(self):
        self.with_confirmed_rank(10134, 20)
        service, items = self.service([self.candidate('aris', 33, {10066: 17, 10134: 20})])
        self.persist(service, items[0])
        saved = self.repo.get_student_scan_review(self.pid)
        saved['candidates'][0]['relationship_inputs']['ranks']['10134'] = 21
        self.repo.get_student_scan_review = lambda _: deepcopy(saved)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertNotIn('reconciliation', restored['payload'])
        self.assertGreater(restored['revision'], items[0]['revision'])

    def test_restore_changed_applied_rank_invalidates_receipt(self):
        service, items = self.service(self.pair()[:1])
        item = self.enter_alt(service, items[0])
        self.persist(service, item)
        saved = self.repo.get_student_scan_review(self.pid)
        saved['candidates'][0]['relationship_inputs']['ranks']['10122'] = 18
        self.repo.get_student_scan_review = lambda _: deepcopy(saved)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertNotIn('reconciliation', restored['payload'])
        self.assertFalse(any(e.get('source') == 'student_reconciliation_v1' for e in restored['evidence']))


if __name__ == '__main__':
    unittest.main()
