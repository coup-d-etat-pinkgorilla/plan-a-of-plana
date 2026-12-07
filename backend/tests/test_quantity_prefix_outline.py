import unittest
import numpy as np
from PIL import Image
from core.inventory_quantity_reader.rtl_reader import read_strip
from core.inventory_quantity_reader.balanced.enhanced2 import expanded
from core.inventory_quantity_reader import rtl_layout as base
from test_inventory_quantity_rtl import card

class Tests(unittest.TestCase):
    def test_outline_footprint_preserves_pixels_and_adds_only_leading_band(self):
        q=np.arange(32*95,dtype='float32').reshape(32,95)/3040
        yy,xx=np.mgrid[:32,:95];mask=(yy>=8)&(yy<27)&(xx>=22)&(xx<35)
        unit=dict(u=[22.,35.],box=[22,8,35,27],mask=mask,forced_split=False)
        s=dict(density=q,baseline=25);before=q.copy();result=expanded(s,unit)
        self.assertEqual(22-int(np.ceil(2.5*base.META['scale'])),result['u'][0])
        self.assertEqual(35.,result['u'][1]);np.testing.assert_array_equal(q,before)
        self.assertFalse(result['mask'][:8].any());self.assertFalse(result['mask'][27:].any())
    def test_translated_generated_quantities_remain_review_only(self):
        for word in ('x309','x68K','x1778'):
            with card(word) as im:
                rgb=np.asarray(im)[60:94,20:117]
                for dy in (-1,0,1):
                    for dx in (-1,0,1):
                        # Slice existing synthetic white margins, no interpolation.
                        crop=rgb[2+dy:32+dy,2+dx:95+dx].copy();before=crop.copy()
                        r=read_strip(crop)
                        self.assertEqual(word,r['text'],(word,dx,dy,r))
                        self.assertFalse(r['approved']);self.assertTrue(r['review_required'])
                        np.testing.assert_array_equal(crop,before)
    def test_digit_prefixes_cannot_become_x_after_translation(self):
        for digit in '0123456789':
            with card(digit+'36') as im:
                for dy in (-1,1):
                    r=read_strip(np.asarray(im)[62+dy:94+dy,22:117])
                    self.assertEqual('',r['text'],(digit,dy))
