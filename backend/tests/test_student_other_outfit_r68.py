"""R-68: after a student scan, how another outfit's bond enters the stat check.

Row 1: an outfit this scan read is checked with its read rank and is never solved for.
Row 2: an outfit the scan did not visit counts as unowned only with a roster proof
       (completed, full coverage, and a list that showed every owned student). No
       matcher supplies that proof yet, so the row is off in production.
Row 3: otherwise the solve may clear a student only when every possible rank of the
       unseen outfit gives a zero bonus; single-student and stopped scans included.
The check only changes review flags; values, provenance and approval never change.
"""
from copy import deepcopy
import unittest

import test_reconciliation_session as sessions
from core.scanner_session import ScannerSessionService, ScanBatchResult
from core.student_candidate_validation import StudentCandidateValidator
from core.student_reconciliation_review import ZERO_BONUS_NOTE

MIKA, SWIMSUIT = 10059, 10122
AKANE, BUNNY, UNIFORM = 13000, 20019, 20057


class OtherOutfitTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    pair = sessions.ReconciliationSessionTests.pair
    persist = sessions.ReconciliationSessionTests.persist

    def scan(self, rows, *, mode='full', outcome='completed', coverage=True, roster=False):
        batch = lambda *_: ScanBatchResult(deepcopy(rows), outcome, coverage_complete=coverage,
                                           roster_complete=roster)
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=batch, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True}, student_validator=StudentCandidateValidator(self.repo),
            candidate_review_hook=lambda *_: self.fail('the check must not train recognition'))
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid, student_scan_mode=mode)
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], outcome)
        for raw, item in zip(rows, snapshot['candidates']):
            self.assertEqual(raw['payload']['values'], item['payload']['values'])
            self.assertEqual(raw['payload']['provenance'], item['payload']['provenance'])
            self.assertFalse(item['approved'])
        self.assertEqual(self.repo.get_state(self.pid)['students'], [])
        return service, snapshot['candidates']

    @staticmethod
    def validation(item):
        return next(e for e in item['evidence'] if e['field'] == 'student_stat_validation')

    def akane(self, bunny=0, uniform=0, bond=22):
        return self.candidate('akane', bond, {AKANE: bond, BUNNY: bunny, UNIFORM: uniform})

    # Row 1 -------------------------------------------------------------------------------

    def test_read_rank_that_disagrees_stays_in_review_although_a_solve_would_pass(self):
        # Mika's four stats carry no swimsuit bonus, as if the swimsuit were not owned. Solving
        # for the swimsuit from Mika's stats alone would give 0 or 1 and pass, but the scan read
        # the swimsuit at rank 17, so that read rank is what Mika is checked with.
        rows = [self.candidate('mika', 74, {MIKA: 74, SWIMSUIT: 0}),
                self.candidate('mika_swimsuit', 17, {MIKA: 74, SWIMSUIT: 17})]
        _, (mika, swimsuit) = self.scan(rows)
        self.assertTrue(mika['review_required'])
        self.assertNotEqual(self.validation(mika)['note'], ZERO_BONUS_NOTE)
        self.assertEqual({r['reason'] for r in mika['payload']['reconciliation']['reviews']}, {'equation_conflict'})
        self.assertTrue(swimsuit['review_required'])

    def test_read_rank_that_agrees_clears_without_a_solve(self):
        _, items = self.scan(self.pair(17))
        for item in items:
            self.assertFalse(item['review_required'])
            self.assertEqual(self.validation(item)['status'], 'verified')
            self.assertNotEqual(self.validation(item)['note'], ZERO_BONUS_NOTE)

    def test_outfit_seen_without_a_sure_identity_is_never_solved_for(self):
        # ⑬ cleared this Mika: the swimsuit row's identity was uncertain, so the solve still
        # allowed "not owned" and gave 0 or 1. The swimsuit was on screen in this scan.
        mika = self.candidate('mika', 74, {MIKA: 74, SWIMSUIT: 0})
        seen = self.candidate('mika_swimsuit', 17, {MIKA: 74, SWIMSUIT: 17})
        next(e for e in seen['evidence'] if e['field'] == 'student_id')['status'] = 'uncertain'
        _, (item, _) = self.scan([mika, seen])
        self.assertTrue(item['review_required'])
        self.assertNotEqual(self.validation(item)['note'], ZERO_BONUS_NOTE)

    # Row 2 (dormant) ---------------------------------------------------------------------

    def test_roster_proof_makes_unvisited_outfits_unowned(self):
        _, (item,) = self.scan([self.akane()], roster=True)
        self.assertFalse(item['review_required'])
        checked = self.validation(item)
        self.assertEqual((checked['status'], checked['details']['dependencies']), ('verified', []))
        self.assertEqual(item['payload']['reconciliation']['status'], 'verified')

    def test_without_the_proof_unvisited_outfits_stay_unknown(self):
        for kwargs in (dict(), dict(roster=True, outcome='cancelled'), dict(roster=True, coverage=False)):
            with self.subTest(**kwargs):
                _, (item,) = self.scan([self.akane()], **kwargs)
                self.assertTrue(item['review_required'])
                checked = self.validation(item)
                self.assertEqual(checked['status'], 'dependency_missing')
                self.assertEqual(sorted(d['key'] for d in checked['details']['dependencies']),
                                 [str(BUNNY), str(UNIFORM)])

    def test_roster_proof_never_hides_a_stat_misread(self):
        # The bunny-girl outfit really is owned at rank 20 but the scan never visited it: with the
        # proof it counts as unowned, Akane's stats then disagree, and she stays in review.
        _, (item,) = self.scan([self.akane(bunny=20)], roster=True)
        self.assertTrue(item['review_required'])
        self.assertNotEqual(self.validation(item)['status'], 'verified')

    def test_production_scans_carry_no_roster_proof(self):
        self.assertFalse(ScanBatchResult([]).roster_complete)

    # Row 3 -------------------------------------------------------------------------------

    def test_single_scan_clears_only_when_the_unseen_outfit_adds_nothing(self):
        service, (item,) = self.scan(self.pair(0)[:1], mode='single')
        self.assertFalse(item['review_required'])
        self.assertEqual(self.validation(item)['note'], ZERO_BONUS_NOTE)
        self.persist(service, item)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertTrue(restored['review_required'])
        for rank in (17, 74):
            with self.subTest(rank=rank):
                _, (item,) = self.scan(self.pair(rank)[:1], mode='single')
                self.assertTrue(item['review_required'])
                self.assertEqual(self.validation(item)['status'], 'dependency_missing')

    def test_stopped_full_scan_uses_the_same_zero_bonus_rule(self):
        _, (item,) = self.scan(self.pair(0)[:1], outcome='cancelled', coverage=False)
        self.assertFalse(item['review_required'])
        self.assertEqual(self.validation(item)['note'], ZERO_BONUS_NOTE)
        _, (item,) = self.scan(self.pair(17)[:1], outcome='cancelled', coverage=False)
        self.assertTrue(item['review_required'])

    def test_unknown_outfit_bond_keeps_the_state_the_screen_explains(self):
        # The review screen words this state as '다른 복장의 인연을 알 수 없어 능력치를 확인하지
        # 못했습니다' (CF): stat validation dependency_missing on an alternate_relationship.
        _, (item,) = self.scan(self.pair(17)[:1])
        checked = self.validation(item)
        self.assertEqual(checked['status'], 'dependency_missing')
        self.assertEqual(checked['details']['dependencies'],
                         [{'kind': 'alternate_relationship', 'key': str(SWIMSUIT)}])


if __name__ == '__main__':
    unittest.main()
