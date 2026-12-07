"""R-100: the content checker reads compiled .pyc as binary. The one reviewed Pillow image literal
(ImageFont.py, already approved as text) is approved in its compiled form at that exact member only."""
import importlib.util
from pathlib import Path
import py_compile
import tempfile
import unittest

from tools.release_payload_content import BLOCK, Checker, Entry, PILLOW_FONT_PYC

BACKEND = Path(__file__).resolve().parents[1]
SOURCE = BACKEND / '.venv/Lib/site-packages/PIL/ImageFont.py'


def compiled():
    with tempfile.TemporaryDirectory(prefix='ba-r100-pyc-') as work:
        target = Path(work) / 'ImageFont.pyc'
        py_compile.compile(str(SOURCE), str(target), 'backend/.venv/Lib/site-packages/PIL/ImageFont.py',
                           doraise=True, invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH)
        return target.read_bytes()


def blocks(raw, logical):
    checker = Checker(ui_images=set())
    checker.check(Entry('app/' + logical, logical, len(raw), lambda: raw))
    return [tuple(hit[:2]) for hit in checker.hits if hit[1] == BLOCK]


@unittest.skipUnless(SOURCE.is_file(), 'bundled Pillow source not present')
class CompiledPillowImageTests(unittest.TestCase):
    def test_compiled_image_font_is_approved_only_at_its_own_member(self):
        raw = compiled()
        self.assertEqual(raw[:4], importlib.util.MAGIC_NUMBER)
        self.assertEqual(blocks(raw, PILLOW_FONT_PYC), [])
        self.assertEqual(blocks(raw, 'backend/core/__pycache__/fonts.cpython-311.pyc'), [(11, BLOCK)])

    def test_a_changed_image_at_that_member_is_still_blocked(self):
        raw = compiled()
        at = raw.index(b'iVBORw0KGgo')
        changed = raw[:at + 40] + (b'B' if raw[at + 40:at + 41] != b'B' else b'C') + raw[at + 41:]
        self.assertEqual(blocks(changed, PILLOW_FONT_PYC), [(11, BLOCK)])


if __name__ == '__main__':
    unittest.main()
