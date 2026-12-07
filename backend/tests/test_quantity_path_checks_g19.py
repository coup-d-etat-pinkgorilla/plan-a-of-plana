"""⑲ ① (CM 12-02 07:20): checks on a quantity read's own glyph path (core.inventory_quantity_reader.path_checks).

The Unity tester sweep of ⑱ 2 found four real-form misreads on item art (x76 -> x276, x40 -> x740, x69 -> x1,
x9233 -> x923). Their pixels are game drawings and stay out of the repository; these strips are drawn from the
bundled glyph templates in the quantity colour, so each check meets the mechanism it stops and the same strip
without it.
"""
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

from core.inventory_quantity_reader import path_checks, rtl_reader
from core.inventory_quantity_reader import rtl_layout as base
from core.inventory_quantity_reader.rtl_reader import RtlQuantityReader

INK = np.array([45, 70, 99], dtype=float)


def blank(width=90, height=32):
    return np.full((height, width, 3), 255.0)


def draw(strip, char, x, y):
    """The bundled template of char with its top-left at (x, y), in the quantity colour over the strip."""
    t = base.PREP[char]['t']
    h, w = t.shape
    region = strip[y:y + h, x:x + w]
    a = t[:region.shape[0], :region.shape[1], None]
    strip[y:y + h, x:x + w] = region * (1 - a) + INK * a
    return strip


def step(char, x, y, loss):
    """A path step placed like the search places it: pen position (anchor) and origin from the template box."""
    p = base.PREP[char]
    anchor = x - p['left']
    origin = y - p['top']
    h, w = p['t'].shape
    return {'char': char, 'x': x, 'y': round(origin + p['top']), 'loss': loss, 'anchor': anchor,
            'input_box': [x, y, x + w, y + h]}


def result(text, steps):
    return {'text': text, 'candidates': [{'text': text, 'steps': steps, 'score': 0.1}], 'flags': []}


class PathCheckTests(unittest.TestCase):
    def test_a_glyph_far_off_its_template_ends_the_read(self):
        strip = blank()
        steps = [step('1', 60, 8, .5503), step('x', 48, 12, 1.0343)]
        self.assertEqual('quantity_glyph_off_template', path_checks.check(strip, result('x1', steps)))
        steps = [step('1', 60, 8, .30), step('x', 48, 12, path_checks.MAX_GLYPH_LOSS)]
        self.assertIsNone(path_checks.check(strip, result('x1', steps)))

    def test_the_prefix_read_as_a_digit_ends_the_read(self):
        # x276 for x76: the real x stands where the path put a '2' that fits it badly.
        strip = blank()
        draw(strip, 'x', 36, 12)
        x_place = step('x', 36, 12, 0.0)
        digit = dict(step('2', 36, 12, .4029), anchor=x_place['anchor'], y=x_place['y'] - round(
            base.PREP['x']['top'] - base.PREP['2']['top']))
        steps = [step('6', 60, 8, .0346), step('7', 48, 8, .0467), digit, step('x', 24, 12, .3425)]
        self.assertEqual('quantity_prefix_inside_read', path_checks.check(strip, result('x276', steps)))

    def test_a_digit_that_fits_keeps_the_read(self):
        strip = blank()
        draw(strip, 'x', 36, 12)
        x_place = step('x', 36, 12, 0.0)
        digit = dict(step('2', 36, 12, .05), anchor=x_place['anchor'], y=x_place['y'] - round(
            base.PREP['x']['top'] - base.PREP['2']['top']))
        steps = [step('6', 60, 8, .0346), step('7', 48, 8, .0467), digit, step('x', 24, 12, .10)]
        self.assertIsNone(path_checks.check(strip, result('x276', steps)))

    def test_an_x_without_glyph_colour_strokes_is_not_a_prefix(self):
        # R-72: the template alone may fit a blank stretch; the strokes must show the quantity colour.
        strip = blank()
        x_place = step('x', 36, 12, 0.0)
        digit = dict(step('2', 36, 12, .4029), anchor=x_place['anchor'], y=x_place['y'] - round(
            base.PREP['x']['top'] - base.PREP['2']['top']))
        steps = [step('6', 60, 8, .0346), step('7', 48, 8, .0467), digit, step('x', 24, 12, .3425)]
        self.assertIsNone(path_checks.check(strip, result('x276', steps)))

    def test_a_path_that_stops_short_of_the_label_end_ends_the_read(self):
        # x923 for x9233: the last glyph stayed outside the line support, so the path stops a glyph short of the
        # right-pivoted label's end, which a column-fitted strip puts a fixed few pixels before the strip end.
        width = 90
        steps = [step('3', 48, 8, .30), step('2', 37, 8, .30), step('9', 27, 8, .29), step('x', 14, 12, .35)]
        right = max(s['input_box'][2] for s in steps)
        self.assertGreater(width - right, path_checks.GAP_FITTED)
        self.assertEqual('quantity_glyph_after_read',
                         path_checks.check(blank(width=width), result('x923', steps), fitted=True))
        ending = width - path_checks.GAP_FITTED - right  # the same path moved to end at the limit
        moved = [dict(s, input_box=[s['input_box'][0] + ending, s['input_box'][1], s['input_box'][2] + ending,
                                    s['input_box'][3]]) for s in steps]
        self.assertIsNone(path_checks.check(blank(width=width), result('x923', moved), fitted=True))

    def test_a_strip_without_a_column_fit_allows_its_wider_end(self):
        # Without a fit the strip ends at the crop edge, further from the label's end (the recorded September
        # frames): the same path stands there unless it stops more than GAP_LEGACY short.
        steps = [step('3', 48, 8, .10), step('2', 37, 8, .10), step('9', 27, 8, .10), step('x', 14, 12, .10)]
        right = max(s['input_box'][2] for s in steps)
        at_limit = right + path_checks.GAP_LEGACY
        self.assertGreater(path_checks.GAP_LEGACY, path_checks.GAP_FITTED)
        self.assertIsNone(path_checks.check(blank(width=at_limit), result('x923', steps), fitted=False))
        self.assertEqual('quantity_glyph_after_read',
                         path_checks.check(blank(width=at_limit), result('x923', steps), fitted=True))
        self.assertEqual('quantity_glyph_after_read',
                         path_checks.check(blank(width=at_limit + 1), result('x923', steps), fitted=True))
        self.assertEqual('quantity_glyph_after_read',
                         path_checks.check(blank(width=at_limit + 1), result('x923', steps), fitted=False))

    def test_a_strip_ending_in_the_dark_margin_is_measured_to_the_margin(self):
        # The last column's strip ends at the card's own edge; the list's margin beyond it has the quantity colour.
        # The gap runs to where the margin begins (recorded frames: x334 read as x33 in the last column; cutting
        # the strip short of the margin instead left 34 of 175 fitted last-column cards with no read at all).
        steps = [step('3', 48, 8, .30), step('2', 37, 8, .30), step('9', 27, 8, .29), step('x', 14, 12, .35)]
        right = max(s['input_box'][2] for s in steps)
        margin = 12
        cases = ((path_checks.GAP_FITTED, None), (path_checks.GAP_FITTED + 1, 'quantity_glyph_after_read'))
        for gap, expected in cases:
            strip = blank(width=right + gap + margin)
            strip[:, right + gap:] = INK
            self.assertEqual(expected, path_checks.check(strip, result('x923', steps), fitted=True), gap)
        # A dark patch covering only the bottom half of the path's rows is no margin: the strip end counts.
        strip = blank(width=right + path_checks.GAP_FITTED + margin)
        top = min(s['input_box'][1] for s in steps)
        bottom = max(s['input_box'][3] for s in steps)
        strip[bottom - (bottom - top) // 2:, right + path_checks.GAP_FITTED:] = INK
        self.assertEqual('quantity_glyph_after_read', path_checks.check(strip, result('x923', steps), fitted=True))
        # Two dark columns are not a margin either.
        strip = blank(width=right + path_checks.GAP_FITTED + 2)
        strip[:, -2:] = INK
        self.assertEqual('quantity_glyph_after_read', path_checks.check(strip, result('x923', steps), fitted=True))

    def test_the_reader_leaves_a_checked_read_unread(self):
        steps = [step('1', 60, 8, .5503), step('x', 48, 12, 1.0343)]
        crop = Image.new('RGB', (117, 93), 'white')
        with patch.object(rtl_reader, 'read_strip', return_value=result('x1', steps)):
            read = RtlQuantityReader().read(crop)
        self.assertEqual('', read['text'])
        self.assertIn('quantity_glyph_off_template', read['flags'])
        self.assertIn('rtl_review_only', read['flags'])
        with patch.object(rtl_reader, 'read_strip', return_value={'text': '', 'candidates': [], 'flags': []}):
            self.assertEqual('', RtlQuantityReader().read(crop)['text'])


if __name__ == '__main__':
    unittest.main()
