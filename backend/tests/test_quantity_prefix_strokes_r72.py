"""R-72: a leading x needs observed glyph-colour strokes.

The two live misreads (T6 gloves 4 -> x724, T6 hairpin 2 -> x722) kept no pixels,
only fingerprints. These synthetic cards rebuild their mechanism: artwork left of
the quantity widens the first cell, its glyph placement lands on a blank stretch,
and the thin x template still ranks first there although no glyph-colour pixel
lies under it (0-7 of 67 strong strokes here, 0 of 67 in both live misreads).
The art never covers the glyphs, as in the game, where the quantity is drawn over
the item art.

Across 16,376 recorded cards a real leading x shows 38-62 of 67; the only x with
less (19-21) were two more misreads of this kind (x226 for 26, x246 for 46), which
now read correctly. The recorded table below pins tracked frames.
"""
from hashlib import sha256
from pathlib import Path
import unittest

import numpy as np
from PIL import Image

from core.inventory_quantity_reader import prefix_strokes
from core.inventory_quantity_reader import rtl_geometry, rtl_reader
from core.inventory_quantity_reader.balanced.bottom_geometry import segment
from core.inventory_quantity_reader.rtl_reader import RtlQuantityReader, quantity_roi, read_strip
from core.inventory_quantity_review import project
from test_inventory_quantity_rtl import card

INK = (45, 70, 99)
RED, BROWN = (200, 40, 40), (120, 60, 20)
# (block x, y, w, h, colour) and (outline x, y, w, h) in quantity-strip pixels.
LAYOUTS = (
    ((21, 12, 7, 12, RED), (18, 17, 2, 7)),
    ((18, 16, 10, 8, BROWN), (15, 17, 2, 7)),
    ((12, 12, 7, 12, RED), (9, 17, 2, 7)),
    ((15, 12, 10, 12, BROWN), (12, 17, 2, 7)),
)


# Recorded game frames tracked in debug/: every card the scanner would cut, with the reading
# both the gate-14 and this reader give (45 cards; weakest real x 41 of 67 strong strokes).
RECORDED = (
    ('scanner_f10_live/equipment-three-pages-final/frame-00.png',
     '1c6966eb5d6c6393300e4352fa05139c3b9dd1d5c20266b9fbd81b859ee14d67', (
        ((687, 159, 804, 254), 'x131'),
        ((797, 159, 914, 254), 'x24K'),
        ((905, 159, 1022, 254), 'x25K'),
        ((1015, 159, 1132, 254), 'x28K'),
        ((1123, 159, 1240, 254), 'x1984'),
        ((687, 260, 804, 355), 'x2612'),
        ((797, 260, 914, 355), 'x2993'),
        ((905, 260, 1022, 355), 'x2874'),
        ((1015, 260, 1132, 355), 'x2867'),
        ((1123, 260, 1240, 355), 'x2895'),
        ((687, 361, 804, 456), 'x2965'),
        ((797, 361, 914, 456), 'x2949'),
        ((905, 361, 1022, 456), 'x2891'),
        ((1015, 361, 1132, 456), 'x306'),
        ((1123, 361, 1240, 456), 'x391'),
        ((687, 463, 804, 558), 'x230'),
        ((797, 463, 914, 558), 'x668'),
        ((905, 463, 1022, 558), 'x377'),
        ((1015, 463, 1132, 558), 'x1851'),
        ((1123, 463, 1240, 558), 'x1802'),
        ((687, 564, 804, 659), 'x2189'),
        ((797, 564, 914, 659), 'x573'),
        ((905, 564, 1022, 659), 'x414'),
        ((1015, 564, 1132, 659), 'x563'),
        ((1123, 564, 1240, 659), 'x859'),
    )),
    ('scanner_f10_live/item-tech-notes-terminal-final/frame-03.png',
     'dbf92d98d19ffacdc164dd4bc34f83680419b5820c9ee9f9f7cbf5ecc9d7f553', (
        ((690, 160, 807, 255), 'x2347'),
        ((798, 160, 915, 255), 'x843'),
        ((908, 160, 1025, 255), ''),
        ((1016, 160, 1133, 255), 'x46'),
        ((1126, 160, 1242, 255), 'x4436'),
        ((690, 261, 807, 356), 'x2132'),
        ((798, 261, 915, 356), 'x1455'),
        ((908, 261, 1025, 356), 'x448'),
        ((1016, 261, 1133, 356), 'x1737'),
        ((1126, 261, 1242, 356), 'x394'),
        ((690, 362, 807, 457), 'x349'),
        ((798, 362, 915, 457), 'x47'),
        ((908, 362, 1025, 457), 'x2612'),
        ((1016, 362, 1133, 457), 'x990'),
        ((1126, 362, 1242, 457), 'x717'),
        ((690, 464, 807, 559), 'x222'),
        ((798, 464, 915, 559), 'x3981'),
        ((908, 464, 1025, 559), 'x1801'),
        ((1016, 464, 1133, 559), 'x1033'),
        ((1126, 464, 1242, 559), 'x383'),
    )),
)


def with_art(word, block, outline):
    with card(word) as im:
        pixels = np.asarray(im.convert('RGB')).copy()
        left, top = quantity_roi(im.size)[:2]
    clean = pixels.copy()
    x, y, w, h, colour = block
    pixels[top + y:top + y + h, left + x:left + x + w] = colour
    x, y, w, h = outline
    pixels[top + y:top + y + h, left + x:left + x + w] = INK
    # The art stays clear of every pixel the quantity glyphs drew.
    glyphs = (clean != 255).any(axis=2)
    assert not ((pixels != clean).any(axis=2) & glyphs).any()
    return Image.fromarray(pixels)


def strip_of(image):
    with image.crop(quantity_roi(image.size)) as strip, strip.convert('RGB') as rgb:
        return np.asarray(rgb).copy()


def blank_stretch_x(strip):
    """The x the first-cell competition places, as the ⑬ reader adopted it."""
    s = segment(strip)
    ranked = rtl_geometry.classify(s['density'], s['units'][0], s['baseline'])['methods']['ink_outline']
    return s, ranked[0]


class PrefixStrokeTests(unittest.TestCase):
    def test_support_counts_the_strong_x_strokes_the_strip_shows(self):
        with card('x4') as im:
            pixels = strip_of(im)
        x = read_strip(pixels)['candidates'][0]['steps'][-1]
        mask = prefix_strokes.glyph_colour(pixels)
        self.assertEqual(prefix_strokes.x_support(mask, x), (67, 67))
        self.assertEqual(prefix_strokes.x_support(np.zeros_like(mask), x), (0, 67))

    def test_x_on_a_blank_stretch_cannot_start_a_quantity(self):
        reader = RtlQuantityReader()
        for word, quantity in (('x4', '4'), ('x2', '2')):
            for block, outline in LAYOUTS:
                with self.subTest(word=word, block=block):
                    image = with_art(word, block, outline)
                    strip = strip_of(image)
                    s, fake = blank_stretch_x(strip)
                    self.assertEqual(fake['char'], 'x')
                    count, total = prefix_strokes.x_support(prefix_strokes.glyph_colour(strip), fake)
                    self.assertLessEqual(count, 7)
                    receipt = rtl_reader.prefix_guard(
                        dict(s, units=s['units'][:1], glyph_colour=prefix_strokes.glyph_colour(strip)),
                        dict(candidates=[dict(steps=[dict(fake, visible=fake['input_ink_visible'])])]))
                    self.assertFalse(receipt['passed'])
                    self.assertIn('prefix_x_strokes_not_observed', receipt['reasons'])
                    self.assertEqual(receipt['prefix_x_stroke_support'], [count, total])
                    self.assertEqual(read_strip(strip)['text'], word)
                    result = reader.read(image)
                    self.assertEqual(project(result)['quantity'], quantity)
                    self.assertFalse(result['approved'])
                    self.assertTrue(result['review_required'])

    def test_quantity_whose_x_is_missing_goes_to_review(self):
        reader = RtlQuantityReader()
        for word in ('4', '24'):
            for block, outline in LAYOUTS:
                with self.subTest(word=word, block=block):
                    result = reader.read(with_art(word, block, outline))
                    self.assertEqual(result['text'], '')
                    self.assertEqual(project(result)['quantity_kind'], 'unreadable')

    def test_reader_input_is_never_changed(self):
        image = with_art('x4', *LAYOUTS[0])
        before = image.tobytes()
        RtlQuantityReader().read(image)
        self.assertEqual(image.tobytes(), before)

    def test_recorded_cards_read_as_before(self):
        reader = RtlQuantityReader()
        debug = Path(__file__).resolve().parents[2] / 'debug'
        for name, digest, cards in RECORDED:
            path = debug / name
            self.assertEqual(sha256(path.read_bytes()).hexdigest(), digest, name)
            with Image.open(path) as opened, opened.convert('RGB') as frame:
                for box, word in cards:
                    with self.subTest(frame=name, box=box), frame.crop(box) as crop:
                        self.assertEqual(reader.read(crop)['text'], word)


if __name__ == '__main__':
    unittest.main()
