import json
from pathlib import Path
import unittest

from tools.metadata_manager_generation import LOCATIONS
from tools.metadata_manager_student_templates import student_template_label
from tools.metadata_manager_targets import READ_TARGETS, is_synthetic, target_for


class WeaponCardPreview(unittest.TestCase):
    def test_reviewed_star_belongs_to_its_own_read_facet(self):
        root = Path(__file__).resolve().parents[1] / "assets/recognition/v1"
        rows = json.loads((root / "student_weapon_manifest.json").read_bytes())["assets"]
        star, = (r for r in rows if r["purpose"] == "student-weapon-basic-star-template")
        entry = {"kind": "registered", "raw": star}
        self.assertTrue(is_synthetic(entry))
        self.assertEqual("target.weapon_basic_star", target_for(entry))
        self.assertEqual("학생 기본 정보 · 전용무기 성급", READ_TARGETS["weapon_basic_star"])
        self.assertNotIn("target.weapon_basic_star", LOCATIONS)
        for change in ({"sha256": "0" * 64}, {"weapon_value": "4"}, {"source_path": "local"},
                       {"path": "templates/generated/weapon_growth/stars/1.png"}):
            with self.subTest(change=change):
                self.assertIsNone(student_template_label({**star, **change}))
