import math
from unittest import TestCase

from PIL import Image

from core.recognition_image_ops import ncc_signed_lanczos
from core.student_weapon_lock_masks import WeaponLockMasks


class WeaponLockMaskTests(TestCase):
    def test_score_and_confidence_at_adjacent_cutoffs_match_original_correlation(self):
        # Odd widths leave unused bits at the end of each row in Pillow's binary format.
        with Image.new("L", (11, 7)) as template:
            template.paste(255, (3, 2, 8, 5))
            template.putpixel((4, 1), 255)
            bank = WeaponLockMasks([template], 200, 2)
            self.addCleanup(bank.close)
            for dx, dy in ((0, 0), (-2, 1), (3, 0)):
                with Image.new("L", template.size) as crop:
                    crop.paste(template, (dx, dy))
                    crop.putpixel((0, 0), 255)
                    scores = []
                    for x in range(-2, 3):
                        for y in range(-2, 3):
                            with Image.new("L", template.size) as shifted:
                                shifted.paste(template, (x, y))
                                scores.append(ncc_signed_lanczos(crop, shifted))
                    expected = max(0.0, *scores)
                    self.assertEqual(expected, bank.score(crop))
                    self.assertEqual(expected, bank.score(crop, expected))
                    self.assertEqual(0.0, bank.score(crop, math.nextafter(expected, 2.0)))

    def test_empty_bank_and_constant_inputs_return_zero(self):
        with Image.new("L", (9, 9), 255) as flat:
            for templates in ([], [flat]):
                bank = WeaponLockMasks(templates, 200, 2)
                self.assertEqual(0.0, bank.score(flat))
                bank.close()
                self.assertEqual(0.0, bank.score(flat))
