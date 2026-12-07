"""R-88 (2) (CM 12-02 23:55): what the user confirmed in review counts as evidence.

12-02 (MMC r88): three of the six reviews that '재검증' never closed (Asuna, Michiru, Chise (swimsuit)) were favorites
the user had already confirmed. The reconciliation trusts a field only when every evidence row for it is ok/verified,
and the scan's own 'orange dot present' row (inferred) stayed beside the user's confirmation, so the row could not
validate itself and an 'incomplete_inputs' review came back. A field with a user_review/verified row is now trusted.
The dot alone is still never proof (Lead R-76 (1)): without the user's answer nothing changes.
Akane's review (two other outfits never seen, no roster proof after a pause) closes when the user marks both unowned.
"""
from copy import deepcopy
import unittest

import test_reconciliation_session as sessions
import test_student_favorite_proof_r73 as favorite
from core.student_stats_catalog import student_stat_record

HIFUMI, HIFUMI_SWIMSUIT = favorite.HIFUMI, favorite.HIFUMI_SWIMSUIT
USER = {'field': 'equip4', 'status': 'verified', 'source': 'user_review', 'confidence': 1.0,
        'note': 'field confirmed in scanner review workspace'}


class ReviewTrustTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    dot_only = favorite.FavoriteProofTests.dot_only
    scan = favorite.FavoriteProofTests.scan

    def trusted(self, row):
        normalized, = self.engine.normalize([row])
        return 'equip4' in normalized['trusted']

    def test_a_confirmed_favorite_is_trusted_and_the_dot_alone_is_not(self):
        row = self.dot_only('kaede', 20)
        self.assertFalse(self.trusted(row))
        row['evidence'] = [e for e in row['evidence'] if e['source'] != 'favorite_tier_not_checked'] + [dict(USER)]
        self.assertTrue(self.trusted(row))

    def test_confirming_the_worn_favorite_closes_the_review(self):
        ranks = {HIFUMI: 30, HIFUMI_SWIMSUIT: 20}
        service, (_, swimsuit) = self.scan([self.candidate('hifumi', 30, ranks),
                                            self.dot_only('hifumi_swimsuit', 20, ranks, equip4='T1')])
        self.assertTrue(swimsuit['review_required'])
        payload = deepcopy(swimsuit['payload'])
        payload['values']['equip4'] = 'T1'
        closed = service.review(swimsuit['session_id'], swimsuit['generation'], swimsuit['candidate_id'],
                                swimsuit['revision'], payload, approve=False,
                                reason='edited_and_revalidated_in_scan_page', confirmed_fields=['equip4'])
        self.assertFalse(closed['review_required'], [e for e in closed['evidence'] if e['status'] not in ('ok', 'verified', 'inferred', 'skipped')])
        self.assertEqual('verified', closed['payload']['reconciliation']['status'])
        validation = next(e for e in closed['evidence'] if e['field'] == 'student_stat_validation')
        self.assertEqual('verified', validation['status'])
        self.assertFalse(closed['approved'])

    def test_marking_unseen_outfits_unowned_closes_their_review(self):
        alternates = list(student_stat_record('akane', catalog=self.engine.catalog).relationship.alternate_ids)
        self.assertEqual(2, len(alternates))
        service, (item,) = self.scan([self.candidate('akane', 26, {})])
        reviews = {r['field'] for r in item['payload']['reconciliation']['reviews']}
        self.assertEqual({f'relationship_ranks.{n}' for n in alternates}, reviews)
        self.assertTrue(item['review_required'])
        closed = service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                                deepcopy(item['payload']), approve=False, reason='edited_and_revalidated_in_scan_page',
                                confirmed_fields=[], relationship_ranks={}, relationship_unowned_ids=alternates)
        self.assertFalse(closed['review_required'])
        validation = next(e for e in closed['evidence'] if e['field'] == 'student_stat_validation')
        self.assertEqual('verified', validation['status'])
        ownership = {row['schaledb_id']: row['ownership'] for row in validation['details']['relationship_contributions']}
        self.assertEqual({'unowned'}, {ownership[n] for n in alternates})


if __name__ == '__main__':
    unittest.main()
