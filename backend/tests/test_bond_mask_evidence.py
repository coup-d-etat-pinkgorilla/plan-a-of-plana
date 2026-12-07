import unittest
from pathlib import Path
import subprocess
import sys
from itertools import product

import numpy as np
from PIL import Image

from core.bond_mask_evidence import MaskBank, bits, calibration, compare_layouts
from core import native_bond_masks
from core import native_bond_recipe_data


class BondBoundsTests(unittest.TestCase):
    def test_student_diagnostic_crops_do_not_load_the_font_renderer_runtime(self):
        probe = (
            "import sys\n"
            "from core.student_scan_recognizer import ratio_crop, quad_crop, studio_polygon_crop\n"
            "assert 'numpy' not in sys.modules\n"
        )
        subprocess.run([sys.executable, '-B', '-c', probe],
                       cwd=Path(__file__).resolve().parents[1], check=True, timeout=10)

    def test_registered_rank_layouts_keep_archive_and_prior_generation_placement(self):
        whole = {k:v for k,v in native_bond_masks.CATALOG.items() if v[0]==native_bond_masks.WHOLE}
        self.assertEqual(16,len(whole))
        for path, (_, _, original, fresh, _, _) in whole.items():
            previous = native_bond_recipe_data.CATALOG[path][3]
            self.assertFalse(native_bond_masks.positioned(path,original))
            self.assertFalse(native_bond_masks.positioned(path,previous))
            self.assertTrue(native_bond_masks.positioned(path,fresh))

    def test_unverified_font_cannot_prepare_a_registered_rank(self):
        path,row = next((k,v) for k,v in native_bond_masks.CATALOG.items() if v[0]==native_bond_masks.WHOLE)
        registered = dict(path=path,scan_kind='student',purpose=row[0],relationship_rank=row[1],sha256=row[2])
        self.assertTrue(native_bond_masks.registered(registered))
        self.assertFalse(native_bond_masks.registered(dict(registered,relationship_rank='0')))
        self.assertEqual({},native_bond_masks.render([registered], lambda _:b'invalid font', lambda:None))

    def test_score_interval_contains_reference(self):
        rng = np.random.default_rng(233)
        for size in ((28, 20), (32, 48)):
            base = rng.random(size) > .65
            with Image.fromarray(base.astype('uint8') * 255) as local:
                original = base ^ (rng.random(size) < .07)
                with Image.fromarray(original.astype('uint8') * 255) as ref:
                    ref_bits = bits(ref)
                    bank = MaskBank([('4', local, calibration(ref, local))], {})
                for _ in range(64):
                    with Image.fromarray((rng.random(size) > .6).astype('uint8') * 255) as query:
                        q = bits(query)
                        score = (q & ref_bits).bit_count() / max(1, (q | ref_bits).bit_count())
                        low, high = bank.ranges(query)['4']
                        self.assertLessEqual(low, score)
                        self.assertLessEqual(score, high)

    def test_crossing_margin_never_promotes_and_competitors_remain_credible(self):
        cells = [[{'1': (.68, .92), '3': (.7, .86)}]]
        value, _, _, alternatives = compare_layouts(cells, .65, .1)
        self.assertIsNone(value)
        self.assertEqual({1, 3}, alternatives)
        for left, right in product((.68, .8, .92), (.7, .8, .86)):
            exact = [[{'1': (left, left), '3': (right, right)}]]
            accepted = compare_layouts(exact, .65, .1)[0]
            if accepted is not None:
                self.assertIn(accepted, alternatives)

    def test_invalid_leading_zero_and_ambiguous_layout(self):
        self.assertIsNone(compare_layouts([[{'0': (1., 1.)}, {'4': (1., 1.)}]], .65, .1)[0])
        self.assertIsNone(compare_layouts([[{'5': (.7, .9)}], [{'2': (.8, .8)}, {'4': (.8, .8)}]], .65, .1)[0])
