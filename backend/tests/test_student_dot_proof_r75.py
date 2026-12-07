"""R-75: the orange dot of general equipment slot 1-3 is proof that the slot is empty.

XB read the KR client on 11-30: every opened, empty slot 1-3 carried the dot (42/42) and no
equipped T1-T10 slot did (0/566). Slot 4 is not covered (Lead R-76 (1)): the same dot also marks
an equipped favorite that can still grow (3/51). The dot only makes the slot a trusted input of
the family check; the four stats still decide, so a misread never clears. Values, provenance and
approval never change.
"""
from copy import deepcopy
import unittest

import test_reconciliation_session as sessions
from core.scanner_session import ScannerSessionService, ScanBatchResult
from core.student_candidate_validation import StudentCandidateValidator, STAT_FIELDS

MIKA, SWIMSUIT = 10059, 10122
DOT = {'status': 'inferred', 'source': 'equipment_empty_dot', 'confidence': 1.0, 'note': 'orange dot present'}


class DotProofTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    pair = sessions.ReconciliationSessionTests.pair

    @staticmethod
    def dotted(row, *fields, source='equipment_empty_dot'):
        row['evidence'] = [e for e in row['evidence'] if e['field'] not in fields] + [
            {'field': field, **DOT, 'source': source} for field in fields]
        return row

    def trusted(self, row):
        normalized, = self.engine.normalize([row])
        return set(normalized['trusted'])

    def scan(self, rows):
        batch = lambda *_: ScanBatchResult(deepcopy(rows), 'completed', coverage_complete=True)
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=batch, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True}, student_validator=StudentCandidateValidator(self.repo),
            candidate_review_hook=lambda *_: self.fail('the check must not train recognition'))
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid, student_scan_mode='full')
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], 'completed')
        for raw, item in zip(rows, snapshot['candidates']):
            self.assertEqual(raw['payload']['values'], item['payload']['values'])
            self.assertEqual(raw['payload']['provenance'], item['payload']['provenance'])
            self.assertFalse(item['approved'])
        self.assertEqual(self.repo.get_state(self.pid)['students'], [])
        return snapshot['candidates']

    def mika(self, **changes):
        """Mika as the scan reads her; `changes` are what the game really shows (the stats follow them)."""
        row = self.candidate('mika', 74, {MIKA: 74, SWIMSUIT: 17})
        if changes:
            values = {**row['payload']['values'], **changes}
            expected = self.engine.validator({'student_id': 'mika', 'values': values}, None,
                                             {SWIMSUIT: 17})['details']['expected']
            row['payload']['values'].update({f: expected[s] for s, f in STAT_FIELDS.items()})
        return self.dotted(row, 'equip1', 'equip2', 'equip3')

    # Normalize -----------------------------------------------------------------------------

    def test_dot_on_an_opened_general_slot_is_trusted(self):
        self.assertLessEqual({'equip1', 'equip2', 'equip3'}, self.trusted(self.mika()))

    def test_dot_on_the_favorite_slot_is_not_proof(self):
        row = self.dotted(self.candidate('mika', 74, {MIKA: 74, SWIMSUIT: 17}), 'equip4')
        self.assertNotIn('equip4', self.trusted(row))

    def test_dot_counts_only_where_a_trusted_level_opened_the_slot(self):
        row = self.mika()
        row['payload']['values']['level'] = 15  # slot 2 opens at 10, slot 3 at 20
        trusted = self.trusted(row)
        self.assertLessEqual({'equip1', 'equip2'}, trusted)
        self.assertNotIn('equip3', trusted)
        unsure = self.mika()
        next(e for e in unsure['evidence'] if e['field'] == 'level')['status'] = 'uncertain'
        self.assertFalse({'equip1', 'equip2', 'equip3'} & self.trusted(unsure))
        solved = self.mika()
        solved['payload']['provenance']['level'] = 'inferred_by_reconciliation'
        self.assertFalse({'equip1', 'equip2', 'equip3'} & self.trusted(solved))

    def test_dot_with_any_other_read_of_the_slot_is_not_proof(self):
        row = self.mika()
        row['evidence'].append({'field': 'equip1', 'status': 'uncertain', 'source': 'equipment_icon',
                                'confidence': 0.4})
        self.assertNotIn('equip1', self.trusted(row))
        other = self.dotted(self.candidate('mika', 74, {MIKA: 74, SWIMSUIT: 17}), 'equip1',
                            source='equipment_icon_absent')
        self.assertNotIn('equip1', self.trusted(other))
        equipped = self.mika()
        equipped['payload']['values'].update(equip1='T1', equip1_level=1)
        self.assertNotIn('equip1', self.trusted(equipped))

    # Session -------------------------------------------------------------------------------

    def test_family_member_with_dotted_slots_clears(self):
        swimsuit = self.dotted(self.candidate('mika_swimsuit', 17, {MIKA: 74, SWIMSUIT: 17}),
                               'equip1', 'equip2', 'equip3')
        for item in self.scan([self.mika(), swimsuit]):
            self.assertFalse(item['review_required'])
            self.assertEqual(item['payload']['reconciliation']['status'], 'verified')

    def test_empty_read_without_the_dot_still_needs_the_stat_cross_check(self):
        # Three inferred empty slots from another source: the family check cannot use the row.
        rows = [self.dotted(self.candidate(sid, rank, {MIKA: 74, SWIMSUIT: 17}), 'equip1', 'equip2', 'equip3',
                            source='equipment_icon_absent') for sid, rank in (('mika', 74), ('mika_swimsuit', 17))]
        for item in self.scan(rows):
            self.assertTrue(item['review_required'])
            self.assertEqual({r['reason'] for r in item['payload']['reconciliation']['reviews']},
                             {'incomplete_inputs'})

    def test_dot_never_hides_a_stat_misread(self):
        # The game shows T1 in slot 1 (the stats carry it) while the scan reads the dot.
        mika, swimsuit = self.scan([self.mika(equip1='T1', equip1_level=1),
                                    self.dotted(self.candidate('mika_swimsuit', 17, {MIKA: 74, SWIMSUIT: 17}),
                                                'equip1', 'equip2', 'equip3')])
        self.assertTrue(mika['review_required'])
        checked = next(e for e in mika['evidence'] if e['field'] == 'student_stat_validation')
        self.assertNotEqual(checked['status'], 'verified')


if __name__ == '__main__':
    unittest.main()
