"""R-73: the favorite (slot 4) on the KR client.

Plan 1: slot 4 is required only where the scanner's student catalog says the KR client shows a
favorite (`student_meta.favorite_item_enabled`; CM 13:20, Lead R-76 (5)). The stat catalog's region
columns only say whether stat data exists: they are kept by hand and disagree with the client for
some students (Ayane, Iroha and Karin (bunny girl) are false there; base Karin has stat data but no
KR favorite in the scanner catalog).
Plan 2: a favorite read from its orange dot alone (the matcher's `favorite_tier_not_checked`) is
proven empty only when every other required field is trusted, every other outfit's bond was read in
the scan, the four stats match with the favorite empty, and every tier the bond opens would change
them. The matcher's mark then becomes `verified`/`favorite_stat_proof`. A favorite that raises none
of the four stats never passes, the dot alone is never proof (Lead R-76 (1)), and an edit,
revalidation, family change or restart sends the favorite back to review. Values, provenance and
approval never change.
"""
from copy import deepcopy
import unittest
from unittest import mock

import test_reconciliation_session as sessions
from core import student_meta
from core.scanner_session import ScannerSessionService, ScanBatchResult
from core.student_candidate_validation import StudentCandidateValidator, STAT_FIELDS
from core.student_stats_catalog import student_stat_record

HIFUMI, HIFUMI_SWIMSUIT = 10003, 20005
DOT = {'field': 'equip4', 'status': 'inferred', 'source': 'equipment_empty_dot', 'confidence': 1.0,
       'note': 'favorite orange dot present'}
MARK = {'field': 'equip4', 'status': 'uncertain', 'source': 'favorite_tier_not_checked', 'confidence': None,
        'note': 'The upgrade dot does not establish the favorite gear tier.'}
UNPROVEN = [('inferred', 'equipment_empty_dot'), ('uncertain', 'favorite_tier_not_checked')]
PROVEN = [('inferred', 'equipment_empty_dot'), ('verified', 'favorite_stat_proof')]


class FavoriteProofTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    persist = sessions.ReconciliationSessionTests.persist
    review = sessions.ReconciliationSessionTests.review

    def dot_only(self, sid, bond, ranks=None, **real):
        """`sid` as the matcher reports a favorite seen only by its dot; `real` is what the game shows."""
        ranks = ranks or {}
        row = self.candidate(sid, bond, ranks)
        if real:
            record = student_stat_record(sid, catalog=self.engine.catalog)
            values = {**row['payload']['values'], **real}
            others = {n: v for n, v in ranks.items() if v and n in record.relationship.alternate_ids}
            expected = self.engine.validator({'student_id': sid, 'values': values}, None, others)['details']['expected']
            row['payload']['values'].update({f: expected[s] for s, f in STAT_FIELDS.items()})
        row['payload']['provenance']['equip4'] = 'equipment_empty_dot'
        row['evidence'] = [e for e in row['evidence'] if e['field'] != 'equip4'] + [dict(DOT), dict(MARK)]
        row['review_required'] = True
        return row

    def scan(self, rows, mode='full'):
        batch = lambda *_: ScanBatchResult(deepcopy(rows), 'completed', coverage_complete=True)
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=batch, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True}, student_validator=StudentCandidateValidator(self.repo),
            candidate_review_hook=lambda *_: self.fail('the check must not train recognition'))
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid, student_scan_mode=mode)
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], 'completed')
        for raw, item in zip(rows, snapshot['candidates']):
            self.assertEqual(raw['payload']['values'], item['payload']['values'])
            self.assertEqual(raw['payload']['provenance'], item['payload']['provenance'])
            self.assertFalse(item['approved'])
        self.assertEqual(self.repo.get_state(self.pid)['students'], [])
        return service, snapshot['candidates']

    @staticmethod
    def favorite(item):
        return [(e['status'], e['source']) for e in item['evidence'] if e['field'] == 'equip4']

    def proof(self, rows):
        return [result['favorite_proof'] for result in self.engine.analyze(rows)]

    # Plan 1 --------------------------------------------------------------------------------

    def required(self, sid, bond=20):
        row, = self.engine.normalize([self.candidate(sid, bond, {})])
        return self.engine.required(row, student_stat_record(sid, catalog=self.engine.catalog), full_scan=True)

    def test_slot_4_is_required_only_where_the_kr_client_shows_a_favorite(self):
        self.assertTrue(any(student_stat_record('ayane', catalog=self.engine.catalog).favorite_gear_released))
        for enabled in (True, False):
            with self.subTest(enabled=enabled), mock.patch.object(
                    student_meta, 'favorite_item_enabled', return_value=enabled) as flag:
                self.assertEqual('equip4' in self.required('ayane'), enabled)
                flag.assert_called_with('ayane')

    def test_real_students_follow_the_scanner_catalog(self):
        for sid in ('karin', 'karin_bunny_girl', 'ayane', 'kaede', 'hifumi_swimsuit'):
            with self.subTest(sid=sid):
                base, _ = student_meta.split_form_ref(sid)
                self.assertEqual('equip4' in self.required(sid), student_meta.favorite_item_enabled(base))

    # Plan 2: the proof ---------------------------------------------------------------------

    def test_favorite_is_proven_when_every_open_tier_would_change_the_stats(self):
        for bond in (15, 20):
            with self.subTest(bond=bond):
                self.assertEqual(self.proof([self.dot_only('kaede', bond)]), [True])

    def test_worn_favorite_read_from_its_dot_is_not_proven(self):
        for tier in ('T1', 'T2'):
            with self.subTest(tier=tier):
                self.assertEqual(self.proof([self.dot_only('kaede', 20, equip4=tier)]), [False])

    def test_favorite_outside_the_four_stats_is_never_proven(self):
        self.assertEqual(self.proof([self.dot_only('umika', 20)]), [False])

    def test_any_other_untrusted_input_blocks_the_proof(self):
        for field in ('equip1', 'bond_rank', 'level'):
            with self.subTest(field=field):
                row = self.dot_only('kaede', 20)
                next(e for e in row['evidence'] if e['field'] == field)['status'] = 'uncertain'
                self.assertEqual(self.proof([row]), [False])

    def test_other_outfit_must_be_read_in_the_same_scan(self):
        ranks = {HIFUMI: 30, HIFUMI_SWIMSUIT: 20}
        self.assertEqual(self.proof([self.candidate('hifumi', 30, ranks), self.dot_only('hifumi_swimsuit', 20, ranks)]),
                         [False, True])
        self.assertEqual(self.proof([self.dot_only('hifumi_swimsuit', 20, ranks)]), [False])

    def test_a_favorite_read_normally_carries_no_proof(self):
        row = self.candidate('kaede', 20, {})
        self.assertEqual(self.engine.favorite_dot_flags([row, self.dot_only('kaede', 20)]), [False, True])
        self.assertEqual(self.proof([row]), [False])

    def test_rows_keep_the_closed_context_shape(self):
        # Review contexts are stored with a closed row key set; the dot flag stays beside the rows.
        ranks = {HIFUMI: 30, HIFUMI_SWIMSUIT: 20}
        rows = [self.candidate('hifumi', 30, ranks), self.dot_only('hifumi_swimsuit', 20, ranks)]
        for normalized in self.engine.normalize(rows):
            self.assertEqual(set(normalized), {'student_id', 'values', 'identified', 'trusted', 'observations'})
        self.assertEqual(self.engine.analyze_normalized(self.engine.normalize(rows))[1]['favorite_proof'], False)

    # Plan 2: the session -------------------------------------------------------------------

    def test_full_scan_turns_the_mark_into_verified_evidence(self):
        _, (item,) = self.scan([self.dot_only('kaede', 20)])
        self.assertFalse(item['review_required'])
        self.assertEqual(self.favorite(item), PROVEN)

    def test_another_open_question_keeps_the_mark(self):
        row = self.dot_only('kaede', 20)
        row['evidence'].append({'field': 'skill2', 'status': 'uncertain', 'source': 'skill_digits', 'confidence': 0.3})
        _, (item,) = self.scan([row])
        self.assertTrue(item['review_required'])
        self.assertEqual(self.favorite(item), UNPROVEN)

    def test_without_a_proof_the_favorite_stays_in_review(self):
        for sid, real in (('umika', {}), ('kaede', {'equip4': 'T1'})):
            with self.subTest(sid=sid):
                _, (item,) = self.scan([self.dot_only(sid, 20, **real)])
                self.assertTrue(item['review_required'])
                self.assertEqual(self.favorite(item), UNPROVEN)

    def test_single_student_scan_has_no_favorite_proof(self):
        _, (item,) = self.scan([self.dot_only('kaede', 20)], mode='single')
        self.assertTrue(item['review_required'])
        self.assertEqual(self.favorite(item), UNPROVEN)

    def test_an_edit_sends_the_favorite_back_to_review(self):
        service, (item,) = self.scan([self.dot_only('kaede', 20)])
        payload = deepcopy(item['payload'])
        payload['values']['skill2'] = 9
        edited = self.review(service, item, payload)
        self.assertTrue(edited['review_required'])
        self.assertEqual(self.favorite(edited), UNPROVEN)

    def test_an_edit_that_confirms_the_favorite_keeps_it(self):
        service, (item,) = self.scan([self.dot_only('kaede', 20)])
        payload = deepcopy(item['payload'])
        payload['values']['skill2'] = 9
        edited = service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                                payload, approve=False, reason='edited_and_revalidated_in_scan_page',
                                confirmed_fields=['equip4'])
        self.assertEqual(self.favorite(edited), PROVEN)
        self.assertFalse(edited['approved'])

    def test_revalidation_sends_the_favorite_back_to_review(self):
        service, (item,) = self.scan([self.dot_only('kaede', 20)])
        again = service.revalidate(item['session_id'], item['generation'], item['candidate_id'], item['revision'])
        self.assertTrue(again['review_required'])
        self.assertEqual(self.favorite(again), UNPROVEN)

    def test_a_restart_sends_the_favorite_back_to_review(self):
        service, (item,) = self.scan([self.dot_only('kaede', 20)])
        self.persist(service, item)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertTrue(restored['review_required'])
        self.assertEqual(self.favorite(restored), UNPROVEN)

    def test_a_proven_family_member_is_saved_and_restored_for_review(self):
        ranks = {HIFUMI: 30, HIFUMI_SWIMSUIT: 20}
        service, (_, swimsuit) = self.scan([self.candidate('hifumi', 30, ranks),
                                            self.dot_only('hifumi_swimsuit', 20, ranks)])
        self.assertEqual(self.favorite(swimsuit), PROVEN)
        self.persist(service, swimsuit)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertEqual(restored['payload']['values'], swimsuit['payload']['values'])
        self.assertTrue(restored['review_required'])
        self.assertEqual(self.favorite(restored), UNPROVEN)

    def test_a_family_change_sends_the_siblings_favorite_back_to_review(self):
        ranks = {HIFUMI: 30, HIFUMI_SWIMSUIT: 20}
        service, (hifumi, swimsuit) = self.scan([self.candidate('hifumi', 30, ranks),
                                                 self.dot_only('hifumi_swimsuit', 20, ranks)])
        self.assertFalse(swimsuit['review_required'])
        self.assertEqual(self.favorite(swimsuit), PROVEN)
        payload = deepcopy(hifumi['payload'])
        payload['values']['bond_rank'] = 31
        self.review(service, hifumi, payload)
        snapshot = service.snapshot(swimsuit['session_id'], swimsuit['generation'])
        sibling = next(c for c in snapshot['candidates'] if c['candidate_id'] == swimsuit['candidate_id'])
        self.assertTrue(sibling['review_required'])
        self.assertEqual(self.favorite(sibling), UNPROVEN)
        self.assertFalse(sibling['approved'])


if __name__ == '__main__':
    unittest.main()
