"""㉕-d U9 (MMC, CM 2026-12-09 00:55): the ninth skill row "<School> Note T5" is 비의서 in the growth calculator.

12-09 00:47 (user, 0.99.2): raising Erina to skill M in the growth calculator added the raw label "RedWinter Note T5";
비의서 belongs there. Every student's ninth normal-skill row (skill 9 -> 10) is {"<School> Note T5": 1} (the four
collab students have it empty), Erina's spelled as the 17 other Red Winter students'. v6 drew Note tier 5 as 비의서
(gui/viewer_shared.py), but the planner's aliases held tiers 1 to 4 only (inventory_catalog._planning_aliases), so the
label stayed unresolved and reached the screen raw. Each school's T5 now resolves to the one 비의서 row, and the
completeness check reads every material name (재료 이름이 모두 풀린다) with no exemption.
"""
from __future__ import annotations

from copy import deepcopy
from dataclasses import replace
import json
from pathlib import Path
import re
import unittest
from unittest.mock import patch

from core import student_meta
from core.inventory_catalog import resolve_planning_resource
from core.plan_shortages import derive_plan_shortages
from core.planning import GrowthPlan
from core.protocol_v1 import PlanningProtocolV1
from tools.student_completeness import max_goal

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / 'contracts/fixtures/planning_student_calculate_v1.json'
SECRET = 'Item_Icon_SkillBook_Ultimate'
HANGUL = re.compile('[가-힣]')
# Their skill recipes use the notes of eight schools, so the ninth row has no school to name (1.0.1 decision).
COLLAB = ('hatsune_miku', 'misaka_mikoto', 'saten_ruiko', 'shoukouhou_misaki')
# The one material name the screens showed as it is on 12-09: the favorite item tier 2 gift selection box, which has
# no Korean name in the inventory catalog (planning_calc._calculate_favorite_item_cost; 1.0.1 candidate).
KNOWN_RAW = 'Item_Icon_Favor_Selection -> Item_Icon_Favor_Selection'


def ninth(student_id: str) -> dict[str, int] | None:
    rows = student_meta.mapped_skill_material_rows(student_id) or []
    return rows[8] if len(rows) == 9 else None


def calculator(student_id: str, inventory: dict | None = None) -> dict:
    """planning.student.calculate as the growth calculator sends it: the shared fixture's first request (every skill
    at 1) with the student swapped in and the three normal skills raised to M (10)."""
    request = deepcopy(json.loads(FIXTURE.read_text(encoding='utf-8'))['cases'][0]['request'])
    request['payload']['current_student']['student_id'] = student_id
    for key in ('skill1', 'skill2', 'skill3'):
        request['payload']['targets'][key] = 10
    if inventory is not None:
        request['payload']['inventory'] = inventory
    return PlanningProtocolV1().handle(request)['payload']


class SecretNoteU9Tests(unittest.TestCase):
    def test_every_school_t5_is_the_one_secret_note(self):
        schools = {label.rsplit(' ', 2)[0] for sid in student_meta.all_ids() for label in (ninth(sid) or {})}
        self.assertIn('RedWinter', schools)
        self.assertIn('Odyssey', schools)  # Odyssey (Kokoro, Kotone), a catalog school since B3, resolves too
        for school in sorted(schools):
            with self.subTest(school=school):
                row = resolve_planning_resource(f'{school} Note T5')
                self.assertIsNotNone(row)
                self.assertEqual((SECRET, '비의서', 'tech_notes'), (row.resource_key, row.display_name, row.category))
        for label in ('Millennium BD T5', 'Millennium Note T6', 'Nowhere Note T5'):
            with self.subTest(label=label):
                self.assertIsNone(resolve_planning_resource(label))

    def test_every_ninth_row_is_one_secret_note(self):
        """Every catalog student but the four collab ones carries one "<School> Note T5": 1 (277 of 281 on 12-09)."""
        filled = 0
        for student_id in sorted(student_meta.all_ids()):
            row = ninth(student_id)
            with self.subTest(student=student_id):
                if student_id in COLLAB:
                    self.assertEqual({}, row)
                    continue
                self.assertEqual(1, len(row or {}))
                (label, amount), = row.items()
                self.assertEqual(1, amount)
                self.assertRegex(label, r'^[A-Za-z]+ Note T5$')
                filled += 1
        self.assertEqual(len(student_meta.all_ids()) - len(COLLAB), filled)

    def test_erina_at_skill_m_lists_secret_note(self):
        """The user's case: three normal skills to M need 비의서 3; no raw label, every name Korean."""
        payload = calculator('erina')
        self.assertNotIn('error', payload)
        rows = {row['resource_key']: row for row in payload['resources']}
        self.assertEqual([], [key for key in rows if key.startswith('unresolved:')])
        self.assertEqual(('비의서', 3), (rows[SECRET]['display_name'], rows[SECRET]['required']))
        self.assertEqual([], [row['display_name'] for row in payload['resources']
                              if not HANGUL.search(row['display_name'])])

    def test_owned_secret_notes_give_a_shortage(self):
        payload = calculator('erina', {'version': 1, 'entries': [{'key': SECRET, 'item_id': SECRET, 'quantity': '2'}]})
        row = next(row for row in payload['resources'] if row['resource_key'] == SECRET)
        self.assertEqual((3, 2, 1), (row['required'], row['owned'], row['shortage']))

    def test_one_student_of_each_school_at_skill_m(self):
        first: dict[str, str] = {}
        for student_id in sorted(student_meta.all_ids()):
            for label in ninth(student_id) or {}:
                first.setdefault(label, student_id)
        for label, student_id in sorted(first.items()):
            with self.subTest(label=label, student=student_id):
                payload = calculator(student_id)
                rows = {row['resource_key']: row for row in payload['resources']}
                self.assertEqual(3, rows[SECRET]['required'])
                self.assertNotIn(f'unresolved:{label}', rows)

    def test_two_schools_share_one_secret_note_row(self):
        other = next(sid for sid in sorted(student_meta.all_ids())
                     if (ninth(sid) or {}).keys() - {'RedWinter Note T5'})
        result = derive_plan_shortages({}, GrowthPlan(goals=[max_goal('erina'), max_goal(other)]), [])
        rows = [row for row in result['rows'] if row['resource_key'] == SECRET]
        self.assertEqual(1, len(rows))
        self.assertEqual((6, sorted(['erina', other])), (rows[0]['required'], rows[0]['affected_student_ids']))
        self.assertEqual([], [w for w in result['warnings'] if w.startswith('Unresolved inventory identity')])

    def test_completeness_reads_every_material_name(self):
        """'재료 이름이 모두 풀린다': no exemption, the rows' names too. A resolved name that is not Korean is listed apart
        (raw_names), and the list over every student is the one name known on 12-09 (first run, ../run-25d.md A)."""
        from tools import student_completeness as completeness
        self.assertFalse(hasattr(completeness, 'KNOWN_UNRESOLVED'))
        summary = completeness.calculate_goal_cost(completeness.unowned_start_record('erina'), max_goal('erina'))
        self.assertEqual([], completeness.material_names('erina', summary))
        rows = [*student_meta.mapped_skill_material_rows('erina')[:8], {'RedWinter Note T6': 1}]
        with patch.object(completeness.student_meta, 'mapped_skill_material_rows', return_value=rows):
            self.assertEqual(['RedWinter Note T6'], completeness.material_names('erina', summary))
        real = completeness.resolve_planning_resource

        def english(label):
            row = real(label)
            return replace(row, display_name='Secret Note') if row is not None and row.resource_key == SECRET else row

        with patch.object(completeness, 'resolve_planning_resource', side_effect=english):
            self.assertEqual([], completeness.material_names('erina', summary))
            raw = completeness.raw_names('erina')
        self.assertIn('RedWinter Note T5 -> Secret Note', raw)
        self.assertTrue(all(text.endswith(' -> Secret Note') or text == KNOWN_RAW for text in raw), raw)
        seen = {text for sid in sorted(student_meta.all_ids()) for text in completeness.raw_names(sid)}
        self.assertEqual({KNOWN_RAW}, seen)

    def test_materials_list_is_the_calculator_list(self):
        """--materials (new-student step 7): the list the user reads after raising the student to every maximum."""
        from tools import student_completeness as completeness
        listed = completeness.max_materials('erina')
        self.assertTrue(all(row['resolved'] for row in listed))
        self.assertIn({'name': '비의서', 'required': 3, 'category': 'tech_notes', 'resolved': True}, listed)


if __name__ == '__main__':
    unittest.main()
