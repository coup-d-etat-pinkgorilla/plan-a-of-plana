from copy import deepcopy
import unittest
from unittest.mock import Mock, patch

import test_reconciliation_session as sessions
import test_student_weapon_unlock_x8 as weapons
from core.student_reconciliation_review import ZERO_BONUS_NOTE
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher


class EquivalentReviewTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    service = sessions.ReconciliationSessionTests.service
    candidate = sessions.ReconciliationSessionTests.candidate
    pair = sessions.ReconciliationSessionTests.pair
    review = sessions.ReconciliationSessionTests.review
    persist = sessions.ReconciliationSessionTests.persist

    @staticmethod
    def validation(item):
        return next(entry for entry in item['evidence'] if entry['field'] == 'student_stat_validation')

    def test_exact_zero_bonus_checks_outputs_without_assigning_ownership(self):
        raw = self.pair(0)[0]
        service, (item,) = self.service([raw])
        self.assertFalse(item['review_required'])
        self.assertFalse(item['approved'])
        self.assertEqual(raw['payload']['values'], item['payload']['values'])
        self.assertEqual(raw['payload']['provenance'], item['payload']['provenance'])
        checked = self.validation(item)
        self.assertEqual(('verified', ZERO_BONUS_NOTE), (checked['status'], checked['note']))
        self.assertEqual(set(checked['details']['delta'].values()), {0})
        alternate, = (row for row in checked['details']['relationship_contributions'] if row['kind'] == 'alternate')
        self.assertEqual((alternate['ownership'], alternate['rank'], alternate['applied']), ('unknown', None, False))
        self.assertEqual(item['payload']['reconciliation'], dict(version=1, status='verified', proposals=[], reviews=[]))
        self.assertEqual(self.repo.get_state(self.pid)['students'], [])
        self.persist(service, item)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertTrue(restored['review_required'])
        self.assertFalse(restored['approved'])
        self.assertEqual(self.validation(restored)['note'], ZERO_BONUS_NOTE)
        changed = deepcopy(restored['payload'])
        changed['values']['combat_atk'] += 1
        edited = self.review(service, restored, changed)
        self.assertTrue(edited['review_required'])
        self.assertNotEqual(self.validation(edited)['note'], ZERO_BONUS_NOTE)

    def test_independent_review_and_other_evidence_survive(self):
        for raw_flag in (True, False):
            with self.subTest(raw_flag=raw_flag):
                raw = self.pair(0)[0]
                raw['review_required'] = raw_flag
                if not raw_flag:
                    raw['evidence'].append(dict(field='equip4', status='uncertain',
                        source='favorite_tier_not_checked', confidence=None, note='requires its own check'))
                _, (item,) = self.service([raw])
                self.assertTrue(item['review_required'])
                self.assertFalse(item['approved'])

    def test_other_solution_sets_keep_the_review(self):
        # R-68 row 3: a single-student scan now clears a zero bonus as a full scan does
        # (test_student_other_outfit_r68); a nonzero solution set stays in review in both.
        for mode, rank in (('single', 17), ('full', 17), ('full', 74)):
            with self.subTest(mode=mode, rank=rank):
                _, (item,) = self.service(self.pair(rank)[:1], mode=mode)
                self.assertTrue(item['review_required'])
                self.assertNotEqual(self.validation(item)['note'], ZERO_BONUS_NOTE)
                self.assertTrue(item['payload']['reconciliation']['reviews'])

    def test_only_two_positive_views_of_unmounted_five_star_weapon_clear_the_retry(self):
        opened = weapons.obs('weapon_unlocked_not_equipped')
        for first, later, fields, expected in (
                (opened, opened, weapons.basic(), 'ok'),
                (weapons.obs('weapon_locked'), opened, weapons.basic(), 'uncertain'),
                (opened, weapons.obs('no_weapon_system'), weapons.basic(), 'uncertain'),
                (opened, opened, weapons.basic(level=1), 'uncertain'),
                (opened, opened, weapons.basic(star=None), 'uncertain')):
            with self.subTest(first=first, later=later, fields=fields):
                adapter = WeaponUnlockStudentMatcher.__new__(WeaponUnlockStudentMatcher)
                adapter.basic_recognizer = Mock()
                adapter.basic_recognizer.recognize.return_value = fields
                adapter.capture = Mock()
                adapter._weapon_basic_state = Mock(side_effect=[first, later])
                adapter._basic_crops = Mock()
                with patch('core.student_weapon_unlock_adapter.recapture_same_student') as reread:
                    _, _, (proof,) = adapter._recapture_weapon_unlock(
                        Mock(), weapons.basic(), Mock(student_ref='mika'), {}, weapons.Cancel())
                reread.assert_called_once()
                self.assertEqual(proof['status'], expected)
