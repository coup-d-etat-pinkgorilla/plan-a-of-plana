"""CM-approved B observations: fixed 372 matches, 492 gaps, one invalid Aris.

No profile/image/research-store reads and no missing-input fitting. Display stats
exclude combat-only skill buffs, as in the approved 2026-10-29 comparison.
"""
from collections import Counter
import json
from pathlib import Path
import unittest

from core.student_stats import calculate_student_stats
from core.student_stats_catalog import load_student_stat_catalog, load_student_stat_formula, student_stat_record
from core.student_stats_types import (EquipmentAbsentV1, EquipmentLevelV1, PotentialLevelsV1,
    RelationshipLevelsV1, StudentStatBuildV1, UniqueWeaponLevelV1)

STATS = {'MaxHP': 'combat_hp', 'AttackPower': 'combat_atk',
         'DefensePower': 'combat_def', 'HealPower': 'combat_heal'}


class Approved372RegressionTests(unittest.TestCase):
    def test_fixed_approved_display_values_and_exclusions(self):
        fixture = json.loads((Path(__file__).parent / 'fixtures/student_stats_372_approved_v6.json').read_text())
        self.assertEqual(fixture['source']['grade'], 'B')
        self.assertEqual(fixture['source']['account_identifiers'], 0)
        self.assertEqual(len(fixture['samples']), 217)
        catalog, formula = load_student_stat_catalog(), load_student_stat_formula()
        counts = Counter()
        for sample in fixture['samples']:
            with self.subTest(sample=sample['sample'], student=sample['student_id']):
                inputs, states = sample['inputs'], sample['states']
                student = student_stat_record(sample['student_id'], catalog=catalog)
                missing = {stat: set() for stat in STATS}
                # Freeze the historical omission rule, without assuming any bond rank.
                for number in (student.schaledb_id, *student.relationship.alternate_ids):
                    other = catalog.students[number]
                    for stat in set(other.relationship.stat_types) & STATS.keys():
                        missing[stat].add(f'bond_rank:{number}')
                equipment = []
                for slot, category in enumerate(student.equipment, 1):
                    locked = inputs['level'] < {1: 1, 2: 10, 3: 20}[slot]
                    tier, level = inputs.get(f'equip{slot}_tier'), inputs.get(f'equip{slot}_level')
                    if states[f'equip{slot}'] == 'empty' or locked:
                        equipment.append(EquipmentAbsentV1())
                    elif tier is not None and level is not None:
                        equipment.append(EquipmentLevelV1(tier, level))
                    else:
                        self.fail(f'unexpected equipment dependency in fixed baseline: {slot}/{category}')
                potential = []
                for name, stat in (('stat_hp', 'MaxHP'), ('stat_atk', 'AttackPower'), ('stat_heal', 'HealPower')):
                    value = inputs.get(name)
                    if value is None and inputs['level'] >= 90 and inputs['student_star'] >= 5:
                        missing[stat].add(name)
                    potential.append(value or 0)
                weapon = None
                if inputs.get('weapon_star', 0) > 0 and inputs.get('weapon_level', 0) > 0:
                    weapon = UniqueWeaponLevelV1(inputs['weapon_star'], inputs['weapon_level'])
                elif inputs['student_star'] >= 5 and states['weapon_state'] not in (
                        'no_weapon_system', 'weapon_unlocked_not_equipped'):
                    for stat in ('MaxHP', 'AttackPower', 'HealPower'):
                        missing[stat].add('weapon')
                gear = states['equip4']
                gear_tier = int(gear[1:]) if gear in ('T1', 'T2') else 0
                if not gear_tier and gear not in ('empty', 'love_locked', 'level_locked'):
                    for item in student.favorite_gear:
                        stat = item.stat.removesuffix('_Base').removesuffix('_Coefficient')
                        if stat in missing:
                            missing[stat].add('favorite_gear')
                build = StudentStatBuildV1(inputs['level'], inputs['student_star'], tuple(equipment),
                    RelationshipLevelsV1(None, {}), weapon, gear_tier, PotentialLevelsV1(*potential),
                    inputs.get('skill2'))
                if sample['input_invalid']:
                    self.assertEqual((sample['sample'], sample['student_id']), (69, 'aris'))
                    self.assertEqual((inputs['weapon_star'], inputs['weapon_level']), (2, 50))
                    with self.assertRaisesRegex(ValueError, 'weapon level exceeds the 2-star cap'):
                        calculate_student_stats(student, build, catalog, include_skill_buffs=False, formula=formula)
                    counts['invalid_students'] += 1
                    continue
                result = calculate_student_stats(student, build, catalog, include_skill_buffs=False, formula=formula)
                self.assertEqual({s: set(v) for s, v in sample['excluded_stats'].items()},
                                 {s: v for s, v in missing.items() if v})
                for stat, field in STATS.items():
                    if missing[stat]:
                        self.assertTrue(any(m.startswith('bond_rank:') for m in missing[stat]))
                        counts['excluded_stats'] += 1
                    else:
                        self.assertEqual(result.partial_values[stat], sample['observed'][field], stat)
                        counts['matched_stats'] += 1
        self.assertEqual(dict(counts), {'matched_stats': 372, 'excluded_stats': 492, 'invalid_students': 1})
        self.assertEqual(dict(counts), fixture['expected_counts'])


if __name__ == '__main__':
    unittest.main()
