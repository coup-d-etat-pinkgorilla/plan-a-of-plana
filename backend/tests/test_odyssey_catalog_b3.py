"""B3 (MMC 12-10, CM 12:55 B3 · I-O1): the Odyssey school's notes and BDs are inventory catalog rows after Wildhunt.

Until 1.0.0 (MMC 12-08 U1) Odyssey (code 17; Kokoro and Kotone, KR release 2026-12-08) resolved for planning only: no
catalog row, so the owned quantity and the shortage stayed unknown and a scanned Odyssey tile had no name to take.
B3-A makes the four notes and four BDs catalog rows after Wildhunt (order_index 44-47, 비의서 48), adds their rows to
the recognition item table (JP 1.75.0 ItemExcel ids 3120-3123, 4120-4123) and their display-art rules.
"""
from copy import deepcopy
import json
from pathlib import Path
import unittest

from core import inventory_catalog as catalog
from core import student_meta
from core.inventory_order_rules import load_metadata, order_key
from core.protocol_v1 import PlanningProtocolV1
from core.recognition_synth import client_absent, profile_universe
from core.repository_inventory import rebase_inventory_snapshot

ROOT = Path(__file__).resolve().parents[2]
RARITY = ROOT / 'backend/assets/recognition/spec/item-rarity-v1.json'
FIXTURE = ROOT / 'contracts/fixtures/planning_student_calculate_v1.json'
TIERS = ('초급', '일반', '상급', '최상급')
FAMILIES = {'tech_notes': ('Item_Icon_SkillBook', 'Note', '기술 노트', 4120),
            'tactical_bd': ('Item_Icon_Material_ExSkill', 'BD', '전술 교육 BD', 3120)}


class OdysseyCatalogB3Tests(unittest.TestCase):
    def test_rows_follow_wildhunt_and_the_secret_note_moves_to_48(self):
        for profile, (prefix, _kind, _noun, _first) in FAMILIES.items():
            rows = sorted((r for r in catalog.CATALOG if r.profile_id == profile), key=lambda r: r.order_index)
            self.assertEqual([f'{prefix}_Wildhunt_3'] + [f'{prefix}_Odyssey_{t}' for t in range(4)],
                             [r.item_id for r in rows[43:48]])
            for t in range(4):
                row = catalog.BY_KEY[f'{prefix}_Odyssey_{t}']
                self.assertEqual((44 + t, True, 'Odyssey', profile, t + 1),
                                 (row.order_index, row.zero_fill_allowed, row.school, row.family, row.tier))
        self.assertEqual(48, catalog.BY_KEY['Item_Icon_SkillBook_Ultimate'].order_index)

    def test_plan_labels_and_names_resolve_to_the_catalog_rows(self):
        state = catalog._catalog_state()
        for profile, (prefix, kind, noun, _first) in FAMILIES.items():
            for t, tier in enumerate(TIERS):
                row = catalog.BY_KEY[f'{prefix}_Odyssey_{t}']
                self.assertEqual(f'오디세이아 {noun} ({tier})', row.display_name)
                for label in (row.resource_key, row.display_name, f'Odyssey {kind} T{t + 1}'):
                    self.assertIs(row, catalog.resolve_planning_resource(label))
                self.assertNotIn(row.resource_key, state.planning_only)
        self.assertEqual('Item_Icon_SkillBook_Ultimate', catalog.resolve_planning_resource('Odyssey Note T5').resource_key)

    def test_rarity_rows_keep_the_order_rule_and_the_synthetic_tier_whole(self):
        rarity = json.loads(RARITY.read_text(encoding='utf-8'))
        meta = load_metadata()
        for profile, (prefix, _kind, _noun, first) in FAMILIES.items():
            self.assertEqual([first + t for t in range(4)], [meta[f'{prefix}_Odyssey_{t}']['id'] for t in range(4)])
            self.assertEqual(frozenset(), client_absent(profile, rarity))
            self.assertLessEqual({r.item_id for r in catalog.CATALOG if r.profile_id == profile},
                                 set(profile_universe(profile, rarity)))
        notes = sorted((r for r in catalog.CATALOG if r.profile_id == 'tech_notes'), key=lambda r: r.order_index)
        self.assertEqual(notes, sorted(notes, key=lambda r: order_key('tech_notes', r.item_id, meta)))

    def test_a_stored_odyssey_entry_is_a_catalog_entry_and_the_calculator_counts_it(self):
        key = 'Item_Icon_SkillBook_Odyssey_0'
        inventory = {'version': 1, 'entries': [{'key': key, 'item_id': key, 'quantity': '5'}]}
        (entry,) = rebase_inventory_snapshot(inventory)['entries']
        self.assertEqual((44, 'tech_notes'), (entry['index'], entry['profile_id']))
        # The growth calculator request of test_secret_note_u9_g25d.calculator(): Kokoro's skills 1-3 to M.
        request = deepcopy(json.loads(FIXTURE.read_text(encoding='utf-8'))['cases'][0]['request'])
        request['payload']['current_student']['student_id'] = 'kokoro'
        for skill in ('skill1', 'skill2', 'skill3'):
            request['payload']['targets'][skill] = 10
        request['payload']['inventory'] = inventory
        row = next(r for r in PlanningProtocolV1().handle(request)['payload']['resources'] if r['resource_key'] == key)
        required = 3 * sum(r.get('Odyssey Note T1', 0) for r in student_meta.mapped_skill_material_rows('kokoro'))
        self.assertEqual(('오디세이아 기술 노트 (초급)', required, 5, max(0, required - 5)),
                         (row['display_name'], row['required'], row['owned'], row['shortage']))

    def test_display_art_draws_the_eight_icons(self):  # A4
        from core.ui_art_generation import DisplayArt
        rules, _ = DisplayArt(ROOT, ROOT / 'backend/assets/ui/display-art-v1.json').rules()
        for folder, prefix, address in (('skill_book', 'Item_Icon_SkillBook', 'item_icon_skillbook'),
                                        ('skill_db', 'Item_Icon_Material_ExSkill', 'item_icon_material_exskill')):
            for t in range(4):
                self.assertEqual(f'uis/01_common/03_nonequipment/{address}_odyssey_{t}',
                                 rules[f'assets/item_icons/{folder}/{prefix}_Odyssey_{t}.png'])


if __name__ == '__main__':
    unittest.main()
