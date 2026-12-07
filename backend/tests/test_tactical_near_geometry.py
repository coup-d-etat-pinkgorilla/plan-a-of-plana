import sys
import unittest
from pathlib import Path
from unittest.mock import Mock

import numpy as np
from PIL import Image

if __name__ == "__main__":
    HERE = Path(__file__).resolve().parent
    sys.path.insert(0, str(HERE.parent / "xb_tactical_pairwise_20261120/installed/backend"))
    import tactical_portrait_field as trial
else:
    from core import tactical_portrait_field as trial


class PortraitGeometryTests(unittest.TestCase):
    region = dict(x1=400/2560, y1=327/1440, x2=525/2560, y2=445/1440)

    def invoke(self, impl, frame, region):
        reader = impl.PublicPortraitField.__new__(impl.PublicPortraitField)
        reader._match = Mock(return_value=impl.UNKNOWN)
        reader.match_region(frame, region)
        return reader._match

    def test_existing_supported_sizes_sample_identical_pixels(self):
        for w,h in ((1280,720),(1920,1080),(2560,1440)):
            with self.subTest(w=w), Image.effect_noise((w,h),50).convert("RGB") as frame:
                after = self.invoke(trial, frame, self.region).call_args.args
                sx, sy = w/2560, h/1440
                with frame.transform((125,118),Image.Transform.AFFINE,
                                     (sx,0,400*sx,0,sy,327*sy),Image.Resampling.BILINEAR) as expected:
                    np.testing.assert_array_equal(expected,after[0])
                self.assertEqual(round(118*sy),after[1])

    def test_only_exact_new_geometry_is_added(self):
        for size, accepted in (((1276,718),True),((1275,718),False),((1277,718),False),
                               ((1276,717),False),((1276,719),False),((718,1276),False)):
            with self.subTest(size=size), Image.new("RGB",size) as frame:
                sample = self.invoke(trial,frame,self.region)
                self.assertEqual(sample.called,accepted)
                if accepted:
                    work,h = sample.call_args.args
                    self.assertEqual((work.shape,h),((118,125,3),59))

    def test_invalid_roi_still_skips_reader(self):
        with Image.new("RGB",(1276,718)) as frame:
            for patch in (dict(x1=-.1), dict(x2=1.1), dict(y1=0), dict(x2=self.region["x1"])):
                with self.subTest(patch=patch):
                    self.invoke(trial,frame,self.region | patch).assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
