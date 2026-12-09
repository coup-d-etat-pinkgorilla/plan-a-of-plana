"""MMC 12-08 (CM 01:50 U1 item 2, CM 02:10 item 3): every catalog student is complete enough to plan.

Every student passes tools.student_completeness: skill and growth materials, Korean name and search tags, display-art
rows (KR-released students), eleph identity, base stats, and a plan from the unowned start to every maximum with no
warning and no label the inventory cannot resolve. A student that cannot pass yet is in PENDING with the reason; a
check that passes must leave PENDING, so the list cannot go stale. A new student passes or is put in PENDING by the
approval step (debug/mmc_u1u2_20261208/README.md section 5).
"""
from __future__ import annotations

import unittest

from core import student_meta
from core.inventory_catalog import resolve_planning_resource
from core.plan_shortages import derive_plan_shortages
from core.planning import GrowthPlan
from core.skill_material_labels import is_skill_book_label
from tools.student_completeness import check_all, max_goal

_NINTH = ('the secret-note (ninth) row is {}: the catalog rule gives "<first school> Note T5", but the field is filled, '
          'so a replace needs its own review; until then their calculator shows no 비의서 at skill M (gate 25-d U9)')
# student id -> {check: reason}. Filled by MMC 12-08 from tools.student_completeness on the candidate tree. The Korean
# search tags of 16 students are the user's answer of 12-08 11:51 (U3, relayed by UA), so no student waits on tags.
PENDING: dict[str, dict[str, str]] = {
    sid: {'skill_rows': _NINTH} for sid in ('hatsune_miku', 'misaka_mikoto', 'saten_ruiko', 'shoukouhou_misaki')
}
# Students whose skill materials were filled on 12-08 from the store (U1): eleven from JP 1.73.0 recipes, and the five
# JP-only students from the JP 1.75.0 recipes XB loaded at 10:20 (their stat rows from the JP 1.75.0 student-stats kind).
FILLED_12_08: tuple[str, ...] = (
    'anna', 'chiaki_swimsuit', 'erina', 'ibuki_swimsuit', 'iroha_swimsuit', 'kasumi_swimsuit', 'kokoro', 'kotone',
    'makoto_swimsuit', 'satsuki_swimsuit', 'tsumugi',
    'azusa_racer', 'hifumi_racer', 'manami', 'rana', 'urara')
# Collab students: no oopart in any skill recipe, but potential levels use one (growth_material_main filled on 12-08
# from JP 1.73.0 CharacterPotentialStatExcel; the same rule gives the filled main of 261 of 261 other students).
COLLAB_POTENTIAL_12_08: tuple[str, ...] = ('hatsune_miku', 'misaka_mikoto', 'saten_ruiko', 'shoukouhou_misaki')


class StudentCompletenessTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.report = check_all()

    def test_every_student_passes_or_is_pending(self):
        for student_id, problems in self.report.items():
            with self.subTest(student=student_id):
                self.assertLessEqual(set(problems), set(PENDING.get(student_id, {})), problems)

    def test_pending_checks_still_fail(self):
        for student_id, checks in PENDING.items():
            with self.subTest(student=student_id):
                self.assertIn(student_id, self.report)
                self.assertEqual(set(checks), set(checks) & set(self.report[student_id]))

    def test_filled_students_price_skill_books_in_a_shortage(self):
        """U1: from the unowned start to every maximum, each BD and note of the student's rows is required in full."""
        for student_id in FILLED_12_08:
            with self.subTest(student=student_id):
                result = derive_plan_shortages({}, GrowthPlan(goals=[max_goal(student_id)]), [])
                warnings = result['warnings']  # gate 25-d U9: the secret note resolves; no warning is skipped
                self.assertEqual([], warnings)
                required = {row['resource_key']: row['required'] for row in result['rows'] if row['resolved']}
                expected: dict[str, int] = {}
                for rows, times in ((student_meta.mapped_skill_ex_material_rows(student_id), 1),
                                    (student_meta.mapped_skill_material_rows(student_id), 3)):
                    for row in rows:
                        for label, amount in row.items():
                            if is_skill_book_label(label):  # the secret note too (gate 25-d U9)
                                key = resolve_planning_resource(label).resource_key
                                expected[key] = expected.get(key, 0) + amount * times
                self.assertTrue(expected)
                self.assertEqual(expected, {key: required.get(key) for key in expected})

    def test_filled_students_price_skill_ooparts(self):
        for student_id in FILLED_12_08:
            with self.subTest(student=student_id):
                result = derive_plan_shortages({}, GrowthPlan(goals=[max_goal(student_id)]), [])
                required = {row['resource_key']: row['required'] for row in result['rows'] if row['resolved']}
                main = resolve_planning_resource(f'{student_meta.growth_material_main(student_id)} T1')
                self.assertIsNotNone(main)
                self.assertGreater(required.get(main.resource_key, 0), 0)

    def test_collab_students_price_potential_ooparts_without_a_metadata_warning(self):
        for student_id in COLLAB_POTENTIAL_12_08:
            with self.subTest(student=student_id):
                result = derive_plan_shortages({}, GrowthPlan(goals=[max_goal(student_id)]), [])
                self.assertNotIn('No ooparts metadata found in student_meta.', result['warnings'])
                required = {row['resource_key']: row['required'] for row in result['rows'] if row['resolved']}
                for tier in (1, 2):
                    resource = resolve_planning_resource(f'{student_meta.growth_material_main(student_id)} T{tier}')
                    self.assertIsNotNone(resource)
                    self.assertGreater(required.get(resource.resource_key, 0), 0)
