from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

from core.basic_skill_sheet import ASSET, BasicSkillSheet
from core.recognition_assets import RecognitionAssetCatalog
from core.student_scan_recognizer import StudentBasicRecognizer
from tools import scanner_consolidation_replay as replay
from catalog_test_binding import versioned_screen_test


class BasicSkillSheetTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = RecognitionAssetCatalog()
        cls.reader = StudentBasicRecognizer(cls.catalog)

    def test_native_sizes_read_independent_normal_eight_and_reject_damaged_three_lookalike(self):
        self.assertIsNotNone(self.reader.basic_skill_sheet)
        reference, = [r for r in self.catalog.assets("student","student-basic-skill-template")
                      if "/normal/" in r.path and Path(r.path).name == "8.png"]
        with Image.open(self.catalog.resolve(reference.path)) as original:
            for size in ((44,25),(66,38),(88,50)):
                with self.subTest(size=size), original.resize(size,Image.Resampling.LANCZOS) as tile:
                    self.assertEqual(8,self.reader.read_skill(tile,is_ex=False).value)
            with original.convert("RGB") as rgb, rgb.resize((66,38),Image.Resampling.LANCZOS) as tile:
                # Fixed development regression: remove the left half of the changing numeral.
                ImageDraw.Draw(tile).rectangle((37,6,46,32),fill="white")
                self.assertIsNone(self.reader.read_skill(tile,is_ex=False).value)

    def test_incomplete_sheet_and_changed_layout_use_existing_bank(self):
        resolve = self.catalog.resolve
        with TemporaryDirectory() as temp:
            sheet = Path(temp)/"sheet.png"
            sheet.write_bytes(b"truncated")
            with patch.object(self.catalog,"resolve",side_effect=lambda rel: sheet if rel==ASSET else resolve(rel)):
                reader = StudentBasicRecognizer(self.catalog)
                self.assertIsNone(reader.basic_skill_sheet)
                self.assertIn("max",reader.skill_templates["ex"])
        with patch.object(self.catalog,"region",return_value={}):
            self.assertIsNone(BasicSkillSheet.load(self.catalog))

    def test_unrecognized_crop_uses_original_templates(self):
        reader = StudentBasicRecognizer(self.catalog)
        self.assertFalse(reader.skill_templates)
        with Image.new("RGB",(71,29),"white") as frame:
            self.assertIsNone(reader.read_skill(frame,is_ex=False).value)
        self.assertIn("max",reader.skill_templates["normal"])

    @versioned_screen_test
    def test_unreadable_basic_still_attempts_unavailable_growth_screen(self):
        scenario, = [s for s in replay.load_scenarios() if s["id"]=="student_single_shizuko_skill_panel_unopened_1280"]
        self.assertEqual([],replay.verify_inputs(scenario))
        frame = replay.ReplayCapture._frame
        regions = self.catalog.region("student")
        def obscure(port):
            image = frame(port)
            draw = ImageDraw.Draw(image)
            for key in ("basic_Skill_1","basic_Skill_2"):
                roi = regions[key]
                box = tuple(round(roi[k]*n) for k,n in zip(("x1","y1","x2","y2"),image.size*2))
                draw.rectangle(box,fill="white")
            return image
        with patch.object(replay,"RecognitionAssetCatalog",return_value=self.catalog), \
             patch.object(replay.ReplayCapture,"_frame",obscure):
            observed = replay.run_scenario(scenario)
        candidate, = observed["result"]
        self.assertTrue(candidate["review_required"])
        self.assertIsNone(candidate["payload"]["values"].get("skill1"))
        self.assertIsNone(candidate["payload"]["values"].get("skill2"))
        self.assertEqual(["basic"],observed["screens_captured"])
        click, = observed["inputs"]
        self.assertIn("skill_menu_button",click["names"])
        self.assertTrue(click["unmapped"])
