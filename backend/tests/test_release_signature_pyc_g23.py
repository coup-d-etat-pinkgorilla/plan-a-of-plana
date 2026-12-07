"""㉓ (CM 2026-12-05 00:30 3): packaging audit REVIEW 16 narrow allow. Three compiled sources in the app ZIP
(imghdr · email.mime.image · Pillow GifImagePlugin) carry format-detection constants b'GIF87a' / b'GIF89a', not
pictures. They are approved only at their own member with their exact compiled bytes; anything else stays REVIEW."""
from pathlib import Path
import py_compile
import sys
import tempfile
import unittest

from tools.release_payload_content import REVIEW, REVIEWED_SIGNATURE_PYC, Checker, Entry

BACKEND = Path(__file__).resolve().parents[1]
BASE_LIB = Path(sys.base_prefix) / 'Lib'
SOURCES = {
    'backend/.venv/Lib/__pycache__/imghdr.cpython-311.pyc':
        (BASE_LIB / 'imghdr.py', 'backend/.venv/Lib/imghdr.py'),
    'backend/.venv/Lib/email/mime/__pycache__/image.cpython-311.pyc':
        (BASE_LIB / 'email/mime/image.py', 'backend/.venv/Lib/email/mime/image.py'),
    'backend/.venv/Lib/site-packages/PIL/__pycache__/GifImagePlugin.cpython-311.pyc':
        (BACKEND / '.venv/Lib/site-packages/PIL/GifImagePlugin.py',
         'backend/.venv/Lib/site-packages/PIL/GifImagePlugin.py'),
}


def compiled(source, dfile):
    with tempfile.TemporaryDirectory(prefix='ba-g23-pyc-') as work:
        target = Path(work) / 'x.pyc'
        py_compile.compile(str(source), str(target), dfile, doraise=True, optimize=0,
                           invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH)
        return target.read_bytes()


def signature_reviews(raw, logical):
    checker = Checker(ui_images=set())
    checker.check(Entry('app/' + logical, logical, len(raw), lambda: raw))
    return [tuple(hit[:2]) for hit in checker.hits if hit[1] == REVIEW and '서명' in hit[4]]


@unittest.skipUnless(sys.version_info[:2] == (3, 11) and all(src.is_file() for src, _ in SOURCES.values()),
                     'Python 3.11 sources for the three members not present')
class ReviewedSignaturePycTests(unittest.TestCase):
    def test_list_is_exactly_the_three_members(self):
        self.assertEqual(set(REVIEWED_SIGNATURE_PYC), set(SOURCES))

    def test_each_member_is_approved_only_with_its_own_bytes_at_its_own_place(self):
        for logical, (source, dfile) in SOURCES.items():
            with self.subTest(logical=logical):
                raw = compiled(source, dfile)
                self.assertIn(b'GIF89a', raw)
                self.assertEqual(signature_reviews(raw, logical), [])
                self.assertEqual(signature_reviews(raw, 'backend/core/__pycache__/other.cpython-311.pyc'),
                                 [(11, REVIEW), (11, REVIEW)])

    def test_changed_bytes_at_the_member_stay_review(self):
        logical, (source, dfile) = next(iter(SOURCES.items()))
        raw = compiled(source, dfile)
        changed = raw[:-1] + bytes([raw[-1] ^ 1])
        self.assertEqual(signature_reviews(changed, logical), [(11, REVIEW), (11, REVIEW)])


if __name__ == '__main__':
    unittest.main()
