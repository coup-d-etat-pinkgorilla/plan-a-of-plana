import unittest
from pathlib import Path

from core import native_equipment_menu as menu


class EquipmentMenuRecipeTests(unittest.TestCase):
    def test_only_reviewed_recipe_in_either_line_ending_is_accepted(self):
        recipe = Path(__file__).resolve().parents[1] / 'assets/recognition/spec' / (menu.RECIPE + '.json')
        lf = recipe.read_bytes().replace(b'\r\n', b'\n')
        for raw in (lf, lf.replace(b'\n', b'\r\n')):
            with self.subTest(ending='CRLF' if b'\r' in raw else 'LF'):
                self.assertEqual(menu.render(raw, None, None, None, None), {})
        for raw in (lf + b'\r\n', lf + b' ', lf[:-1], lf.replace(b'\n', b'\r')):
            with self.assertRaisesRegex(ValueError, 'equipment badge recipe changed'):
                menu.render(raw, None, None, None, None)
