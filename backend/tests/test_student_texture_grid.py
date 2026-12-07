import unittest
from PIL import Image, ImageChops
from core.student_identity_recovery import portrait_crop
from core.student_scan_recognizer import ratio_crop
from core.student_portrait_pack import StudentPortraitMatcher, EMBEDDED_SIZES
from core.scanner_session import ScannerError


class StudentTextureGridTests(unittest.TestCase):
    region = dict(x1=.1593, y1=.0653, x2=.412, y2=.4333)

    def test_observed_window_uses_same_pixels_as_reference_grid(self):
        with Image.effect_mandelbrot((1276,718),(-2.0,-1.1,.8,1.1),35).convert("RGB") as frame:
            with frame.resize((1280,720),Image.Resampling.BILINEAR) as reference:
                with ratio_crop(reference,self.region) as expected, portrait_crop(frame,self.region) as actual:
                    self.assertEqual(actual.size,(323,265))
                    self.assertIsNone(ImageChops.difference(actual,expected).getbbox())
            with ratio_crop(frame,self.region) as original:
                self.assertEqual(original.size,(323,264))
                matcher = StudentPortraitMatcher.__new__(StudentPortraitMatcher)
                matcher.embedded = True
                matcher._accepted_sizes = set(EMBEDDED_SIZES[3])
                with self.assertRaises(ScannerError) as raised:
                    matcher._bank(original)
                self.assertEqual(raised.exception.code,"matcher_failed")

    def test_other_sizes_keep_original_pixel_grid(self):
        for size in ((1280,720),(1600,900),(1920,1080),(2560,1440),(1275,718),(1276,719),(718,1276)):
            with self.subTest(size=size), Image.linear_gradient("L").resize(size) as frame:
                with ratio_crop(frame,self.region) as expected, portrait_crop(frame,self.region) as actual:
                    self.assertEqual(actual.size,expected.size)
                    self.assertIsNone(ImageChops.difference(actual,expected).getbbox())
