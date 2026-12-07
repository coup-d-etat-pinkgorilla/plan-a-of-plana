"""Digit shape must be visible independently of the rest of the potential label."""
import unittest
import numpy as np
from PIL import Image

from core.potential_growth_digits import PotentialGrowthDigits
from core.potential_growth_layout import DIGIT_BOXES, TEMPLATE_SIZES
from core.recognition_assets import RecognitionAssetCatalog


class GrowthDigitInkTests(unittest.TestCase):
    def test_first_digit_must_explain_more_than_the_background(self):
        catalog = RecognitionAssetCatalog(game_finder=lambda:None)
        bank = PotentialGrowthDigits("hp")
        labels = {}
        for asset in catalog.assets("student","student-potential-template"):
            kind, _, value = asset.identity.partition(":")
            if kind != "hp":
                continue
            with Image.open(catalog.resolve(asset.path)) as source:
                bank.add(int(value),source)
                if value in ("10","14","18"):
                    labels[int(value)] = source.convert("RGB").resize(TEMPLATE_SIZES[kind])
        self.assertEqual(set(labels),{10,14,18})
        for level, frame in labels.items():
            with self.subTest(level=level), frame:
                self.assertTrue(bank.matches(frame,level))
                box = DIGIT_BOXES["hp"][level][0]
                with frame.crop(box) as digit, Image.new("RGB",digit.size,frame.getpixel(box[:2])) as blank:
                    with Image.blend(blank,digit,.35) as faint:
                        frame.paste(faint,box[:2])
                    self.assertTrue(bank.matches(frame,level))
                    pixels = np.array(digit)
                    column_colors = np.rint(pixels.mean(axis=0)).astype(np.uint8)
                    with Image.fromarray(np.broadcast_to(column_colors, pixels.shape).copy()) as background:
                        frame.paste(background,box[:2])
                self.assertFalse(bank.matches(frame,level))
