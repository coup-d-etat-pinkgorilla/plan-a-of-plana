"""Favorite under the orange dot (CM 2026-11-29 19:05 MMC 2; XB debug/xb_r63_20261129/favorite-probe-results.md).

The basic window's orange dot on the favorite slot also marks an equipped favorite that can still grow: the gate-10
quick scan read Ayane's, Koyuki's and Momiji's T1 favorites as empty because the dot branch never read the tier. The
tier is now read first under the dot, with the registered T1/T2 tier templates; only an unreadable tier keeps the
dot's empty (the other eight dot students were empty and stay so).
"""
from __future__ import annotations

import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

from core.recognition_assets import RecognitionAssetCatalog
from core.runtime_paths import PACKAGED_RECOGNITION_ASSET_DIR
from core.student_equipment_recognizer import StudentEquipmentRecognizer
from core.student_scan_recognizer import StudentBasicCropSet

ORANGE = (255, 185, 24)  # the favorite dot test_student_equipment_s3 draws


class FavoriteUnderOrangeDotTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.catalog = RecognitionAssetCatalog(PACKAGED_RECOGNITION_ASSET_DIR)

    def setUp(self) -> None:
        self.recognizer = StudentEquipmentRecognizer(self.catalog)
        self.addCleanup(self.recognizer.close)

    def favorite(self, tier_image):
        """equip4 on a 200x100 basic window: the dot at (40, 10)-(61, 31), the tier crop pasted at (100, 10)."""
        frame = Image.new("RGB", (200, 100), "white")
        ImageDraw.Draw(frame).rectangle((40, 10, 60, 30), fill=ORANGE)
        regions = {"basic_favorite_empty_dot_region": {"x1": 40 / 200, "y1": .1, "x2": 61 / 200, "y2": .31}}
        if tier_image is not None:
            frame.paste(tier_image, (100, 10))
            regions["basic_favorite_tier_region"] = {
                "x1": 100 / 200, "y1": 10 / 100,
                "x2": (100 + tier_image.width) / 200, "y2": (10 + tier_image.height) / 100}
        crops = StudentBasicCropSet.from_frame(frame, regions)
        try:
            with (
                patch("core.student_equipment_recognizer.student_meta.favorite_item_enabled", return_value=True),
                patch("core.student_equipment_recognizer.student_meta.equipment_slots",
                      return_value=(None, None, None)),
            ):
                values, unresolved = self.recognizer.recognize(crops, student_ref="ayane", student_level=0)
        finally:
            crops.close()
            frame.close()
        return values["equip4"], unresolved

    def test_an_equipped_tier_under_the_dot_is_read_not_taken_for_empty(self) -> None:
        # Ayane, Koyuki and Momiji showed T1 under the dot; T2 is the other registered tier.
        for tier in ("T1", "T2"):
            with self.subTest(tier=tier):
                template = self.recognizer._favorite_templates[tier].copy()
                observed, unresolved = self.favorite(template)
                template.close()
                self.assertEqual((observed.value, observed.status, observed.source),
                                 (tier, "ok", "favorite_tier_template"))
                self.assertTrue(observed.note.endswith(";under_orange_dot"), observed.note)
                self.assertNotIn(4, unresolved)

    def test_the_dot_over_an_unreadable_tier_is_still_empty(self) -> None:
        # The other eight dot students had no tier under the dot: a blank tier crop, or no tier crop at all.
        blank = Image.new("RGB", self.recognizer._favorite_templates["T1"].size, "white")
        self.addCleanup(blank.close)
        for name, image in (("blank tier", blank), ("no tier region", None)):
            with self.subTest(case=name):
                observed, unresolved = self.favorite(image)
                self.assertEqual((observed.value, observed.status, observed.source, observed.note),
                                 ("empty", "inferred", "equipment_empty_dot", "favorite orange dot present"))
                self.assertNotIn(4, unresolved)


if __name__ == "__main__":
    unittest.main()
