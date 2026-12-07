"""Synthetic structural/routing tests. No user captures or observed quantities."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import numpy as np
from PIL import Image
from core.inventory_quantity_reader.rtl_reader import RtlQuantityReader, quantity_roi, read_strip
from core.inventory_quantity_reader.rtl_layout import PREP
from core.inventory_quantity_reader.rtl_templates import FONT_SHA256
from core.inventory_quantity_reader.provider import QuantityReaderProvider
from core.inventory_quantity_review import project


def card(text, anchor=88):
    q=np.zeros((95,117),dtype='float32');oy=78.
    for char in reversed(text):
        p=PREP[char];t=p['t'];x=round(anchor+p['left']);y=round(oy+p['top']);h,w=t.shape
        q[y:y+h,x:x+w]=np.maximum(q[y:y+h,x:x+w],t);anchor-=p['advance']
    return Image.fromarray(np.rint(255-q[:,:,None]*(255-np.array([45,70,99]))).clip(0,255).astype('uint8'))


class QuantityRtlTests(unittest.TestCase):
    def test_fft_correlations_have_no_wrap_or_missing_pixel_observations(self):
        from core.inventory_quantity_reader.rtl_ops import correlate
        rng=np.random.default_rng(16)
        for shape,kshape in (((9,13),(3,4)),((31,89),(15,20)),((12,9),(12,9))):
            image=rng.random(shape);kernel=rng.random(kshape)
            windows=np.lib.stride_tricks.sliding_window_view(image,kshape)
            expected=np.einsum('ijkl,kl->ij',windows,kernel)
            np.testing.assert_allclose(correlate(image,kernel),expected,rtol=1e-12,atol=1e-12)

    def test_expanded_left_roi_recovers_prefix_without_losing_right_suffix(self):
        self.assertEqual(quantity_roi((117,95)),(22,62,117,95))
        with card('x1778',anchor=80) as im:
            with im.crop((28,62,117,95)) as old:
                self.assertEqual(read_strip(np.asarray(old))['text'],'')
            result=RtlQuantityReader().read(im)
            self.assertEqual(result['text'],'x1778')
            self.assertEqual(project(result)['quantity'],'1778')
            self.assertFalse(result['approved']);self.assertFalse(result['hypothetical_guard_pass'])
        with card('x29K') as im:
            result=RtlQuantityReader().read(im)
            self.assertEqual(result['text'],'x29K')
            self.assertEqual(project(result)['thousands_quantity'],'29000')
            self.assertIsNone(project(result)['quantity'])

    def test_missing_prefix_cannot_be_supplied_by_grammar(self):
        reader=RtlQuantityReader()
        for text in ('029K','129K','229K','329K','429K','529K','629K','729K','829K','929K','29K','1778','261'):
            with self.subTest(text=text),card(text) as im:
                result=reader.read(im)
                self.assertEqual(result['text'],'')
                self.assertEqual(project(result)['quantity_kind'],'unreadable')
                self.assertNotIn('raw_text',result)

    def test_supported_review_observations_and_no_input_mutation(self):
        for text in ('x8','x5036','x204','x70K','x62','x9081','x555','x42K','x609'):
            with self.subTest(text=text),card(text) as im:
                before=im.tobytes();result=RtlQuantityReader().read(im)
                self.assertEqual(result['text'],text);self.assertEqual(im.tobytes(),before)
                self.assertTrue(result['review_required']);self.assertFalse(result['approved'])

    def test_blank_and_unsupported_geometry(self):
        for size in ((117,95),(50,40)):
            with Image.new('RGB',size,'white') as im:
                result=RtlQuantityReader().read(im)
                self.assertEqual(result['text'],'');self.assertFalse(result['approved'])

    def test_provider_selects_pinned_font_and_closes(self):
        with tempfile.TemporaryDirectory() as folder:
            font=Path(folder)/'font.ttf';font.write_bytes(b'font')
            provider=QuantityReaderProvider(lambda:font)
            with patch('core.inventory_quantity_reader.provider.sha256',return_value=Mock(hexdigest=lambda:FONT_SHA256)),card('x29K') as im:
                self.assertEqual(provider(im,(1280,720))['text'],'x29K')
                self.assertIsInstance(provider.reader,RtlQuantityReader)
            provider.close();self.assertIsNone(provider.reader)

    def test_unpinned_font_retains_existing_reader(self):
        with tempfile.TemporaryDirectory() as folder:
            font=Path(folder)/'font.ttf';font.write_bytes(b'other-font')
            provider=QuantityReaderProvider(lambda:font)
            with patch('core.inventory_quantity_reader.prep_reader.PrepReader') as legacy,card('x29K') as im:
                legacy.return_value.read.return_value={'text':'x29K'}
                self.assertEqual(provider(im,(1280,720)),{'text':'x29K'})
                legacy.assert_called_once_with(font)
                provider.close()


if __name__=='__main__':unittest.main()
