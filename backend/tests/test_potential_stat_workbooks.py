"""MMC 12-08 fix candidate: potential training charges each stat's own workbook.

JP 1.73.0 CharacterPotentialExcel -> CharacterPotentialStatExcel -> RecipeIngredientExcel, for all 276 students with
potential rows: levels 1 to 25 of one stat take 70 of that stat's workbook (MaxHP, Attack or HealPower) and the main
oopart T1 225 and T2 70. The plan charged all three stats to the MaxHP workbook (210 for three full stats), as v6 did.
"""
from __future__ import annotations

import unittest

from core import student_meta
from core.inventory_catalog import resolve_planning_resource
from core.plan_shortages import derive_plan_shortages
from core.planning import GrowthPlan, StudentGoal

WORKBOOKS = {'hp': 'Item_Icon_WorkBook_PotentialMaxHP', 'atk': 'Item_Icon_WorkBook_PotentialAttack',
             'heal': 'Item_Icon_WorkBook_PotentialHealPower'}
STUDENT = 'aru'


def required(**targets: int) -> dict[str, int]:
    goal = StudentGoal(student_id=STUDENT, **{f'target_stat_{stat}': level for stat, level in targets.items()})
    result = derive_plan_shortages({}, GrowthPlan(goals=[goal]), [])
    return {row['resource_key']: row['required'] for row in result['rows'] if row['resolved']}


class PotentialStatWorkbookTests(unittest.TestCase):
    def setUp(self):
        self.keys = {stat: resolve_planning_resource(f'{name} T1').resource_key for stat, name in WORKBOOKS.items()}

    def test_each_stat_takes_seventy_of_its_own_workbook(self):
        for stat in WORKBOOKS:
            with self.subTest(stat=stat):
                rows = required(**{stat: 25})
                self.assertEqual({self.keys[other]: (70 if other == stat else None) for other in WORKBOOKS},
                                 {self.keys[other]: rows.get(self.keys[other]) for other in WORKBOOKS})

    def test_three_full_stats_take_seventy_of_each_workbook_and_the_same_ooparts(self):
        rows = required(hp=25, atk=25, heal=25)
        self.assertEqual({key: 70 for key in self.keys.values()}, {key: rows.get(key) for key in self.keys.values()})
        main = student_meta.growth_material_main(STUDENT)
        for tier, amount in ((1, 675), (2, 210)):
            self.assertEqual(amount, rows.get(resolve_planning_resource(f'{main} T{tier}').resource_key))


if __name__ == '__main__':
    unittest.main()
