"""The product must not publish a bank assembled from unverified glyphs."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

from core.inventory_quantity_reader import rtl_templates as rtl


class LocalRtlGlyphTests(TestCase):
    def test_reject_wrong_font_before_selecting_gdi_font(self):
        from core.inventory_quantity_reader.rtl_generate import generate
        with self.assertRaisesRegex(ValueError, 'font pin mismatch'):
            generate(b'wrong-font', rtl.META)

    def test_partial_bank_never_visible(self):
        with TemporaryDirectory() as folder:
            font = Path(folder) / 'test-font'
            font.write_bytes(b'test')
            with patch.object(rtl, 'BANK', {}), patch(
                'core.inventory_quantity_reader.rtl_generate.generate', return_value={'1_t': None}
            ):
                with self.assertRaisesRegex(ValueError, 'incomplete RTL'):
                    rtl.ensure_bank(font)
                self.assertEqual(rtl.BANK, {})

    def test_render_difference_fails_integrity_check(self):
        import numpy as np
        values = {key: np.zeros((1, 2), dtype='<f4') for key in rtl._KEYS}
        with self.assertRaisesRegex(ValueError, 'unexpected RTL glyph pixels'):
            rtl._verified(values)
