"""R-88 (1) (CM 12-02 23:55): what the user picks in review reaches the candidate, and only equipment values the
scanner and the validator know are taken.

12-02: a deferred review held equip1 as 'empty ' (trailing space). It is neither empty nor a tier, so the student
never validated and seven revalidations did not close it (MMC r88). Equipment slots now take a closed set, a tier's
level lies within that tier's cap, and a refused review leaves the candidate as it was. The pick card (CF A) sends the
favorite as values.equip4 with confirmed_fields, and other outfits the user does not own as relationship_unowned_ids;
both reach the candidate. Whether they then count as evidence is step (2).
"""
from copy import deepcopy
import unittest

import test_reconciliation_session as sessions
import test_student_favorite_proof_r73 as favorite
from core.scanner_session import ScannerError

HIFUMI, HIFUMI_SWIMSUIT = favorite.HIFUMI, favorite.HIFUMI_SWIMSUIT


class ReviewValueTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    dot_only = favorite.FavoriteProofTests.dot_only
    scan = favorite.FavoriteProofTests.scan
    marks = staticmethod(favorite.FavoriteProofTests.favorite)

    def edit(self, service, item, confirmed=(), **values):
        payload = deepcopy(item['payload'])
        payload['values'].update(values)
        return service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                              payload, approve=False, reason='edited_and_revalidated_in_scan_page',
                              confirmed_fields=list(confirmed))

    def refused(self, service, item, **values):
        with self.assertRaises(ScannerError) as err:
            self.edit(service, item, **values)
        self.assertEqual('invalid_payload', err.exception.code)
        after = service.candidate(item['session_id'], item['generation'], item['candidate_id'])
        self.assertEqual(item['revision'], after['revision'])
        self.assertEqual(item['payload']['values'], after['payload']['values'])
        return err.exception

    def test_a_value_with_a_trailing_space_is_refused_and_names_its_field(self):
        service, (item,) = self.scan([self.candidate('kaede', 20, {})])
        error = self.refused(service, item, equip1='empty ')
        self.assertEqual('equip1', error.details['field'])
        self.assertIn('empty', error.details['allowed'])

    def test_values_outside_the_closed_set_are_refused(self):
        service, (item,) = self.scan([self.candidate('kaede', 20, {})])
        for field, value in (('equip1', 'T11'), ('equip2', 't3'), ('equip3', ''), ('equip1', 'unknown'),
                             ('equip4', 'T3'), ('equip4', 'T10'), ('equip2', 'love_locked')):
            with self.subTest(field=field, value=value):
                self.assertEqual(field, self.refused(service, item, **{field: value}).details['field'])

    def test_a_level_beyond_its_tier_cap_is_refused(self):
        service, (item,) = self.scan([self.candidate('kaede', 20, {})])
        error = self.refused(service, item, equip1='T4', equip1_level=41)
        self.assertEqual(('equip1_level', [1, 40]), (error.details['field'], error.details['allowed']))
        edited = self.edit(service, item, equip1='T4', equip1_level=40)
        self.assertEqual(('T4', 40), (edited['payload']['values']['equip1'], edited['payload']['values']['equip1_level']))

    def test_every_value_the_scanner_writes_is_taken(self):
        service, (item,) = self.scan([self.candidate('kaede', 20, {})])
        for values in ({'equip1': 'empty', 'equip1_level': None}, {'equip2': 'level_locked', 'equip2_level': None},
                       {'equip3': 'locked', 'equip3_level': None}, {'equip1': 'T10', 'equip1_level': 70},
                       {'equip4': 'love_locked'}, {'equip4': 'T2'}, {'equip4': None}):
            with self.subTest(values=values):
                item = self.edit(service, item, **values)
                for field, value in values.items():
                    self.assertEqual(value, item['payload']['values'][field])

    def test_the_favorite_pick_reaches_the_candidate(self):
        service, (item,) = self.scan([self.dot_only('umika', 20)])
        edited = self.edit(service, item, confirmed=['equip4'], equip4='T1')
        self.assertEqual('T1', edited['payload']['values']['equip4'])
        self.assertIn(('verified', 'user_review'), self.marks(edited))
        self.assertEqual(['equip4'], edited['audit'][-1]['confirmed_fields'])

    def test_other_outfits_the_user_does_not_own_reach_the_candidate(self):
        service, (item,) = self.scan([self.candidate('hifumi', 30, {HIFUMI: 30, HIFUMI_SWIMSUIT: 20})])
        edited = service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                                deepcopy(item['payload']), approve=False, reason='edited_and_revalidated_in_scan_page',
                                confirmed_fields=[], relationship_ranks={}, relationship_unowned_ids=[HIFUMI_SWIMSUIT])
        validation = next(e for e in edited['evidence'] if e['field'] == 'student_stat_validation')
        ownership = {row['schaledb_id']: row['ownership'] for row in validation['details']['relationship_contributions']}
        self.assertEqual('unowned', ownership[HIFUMI_SWIMSUIT])

    def test_other_scan_kinds_are_not_checked(self):
        from core.scanner_session import ScannerSessionService
        ScannerSessionService._review_values('inventory', {'values': {'equip1': 'empty '}})


if __name__ == '__main__':
    unittest.main()
