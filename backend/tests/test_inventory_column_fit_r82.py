"""R-82: the list's columns, fitted from its two outer grey bands, end the quantity strip (CM 12-01 08:40).

In the legacy (September) layout the legacy columns stay exactly. In the current client's layout the strips of the
third and fourth columns end before the next card's tier label instead of taking 4.4 / 7.5 px of it. Slot regions
and clicks do not move. (Since R-90 the item page's identity crops follow the same fit:
test_inventory_identity_columns_r90.)
"""
from hashlib import sha256
import json
from pathlib import Path
import tempfile
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

from core.inventory_grid_geometry import GridFit, LEGACY_LIST_EDGES, OUTLINE_LEGACY, fit_list_columns
from core.inventory_long_image import ExactQuantityCache
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_navigation import InventoryNavigation
from core.inventory_quantity_reader import rtl_reader
from core.inventory_quantity_reader.provider import QuantityReaderProvider
from core.inventory_quantity_reader.rtl_reader import RtlQuantityReader, quantity_roi

BACKEND = Path(__file__).resolve().parents[1]
V7 = BACKEND.parent
REGIONS = BACKEND / 'assets/recognition/v1/regions'
DETAIL = json.loads((REGIONS / 'inventory_detail_f9_regions.json').read_bytes())
NAVIGATION = json.loads((REGIONS / 'inventory_navigation_f10_regions.json').read_bytes())
SLOTS = {source: DETAIL['sources'][source]['grid_slots'] for source in ('equipment', 'item')}
LEGACY = [(s['x1'] * 1280, s['x2'] * 1280) for s in SLOTS['equipment'][:5]]
# Gate 16 live, KR client 1280x720 (XB debug/xb_g16_live_20261201/r82-gear.json, r82-bag.json): the grey bands
# around the first page, and the left x of the next card's tier glyph seen inside the legacy strips of the third and
# fourth columns (1021 and 1126; those strips end at 1022 and 1132, exclusive).
LIVE_BANDS = {'equipment': [(675, 696), (1225, 1230), (1232, 1238), (1248, 1251)],
              'item': [(678, 696), (1224, 1230), (1232, 1239), (1248, 1253)]}
LIVE_GLYPH_LEFT = {2: 1021, 3: 1126}
# Gate 17 live (XB debug/xb_g17_live_20261201): the left x of the right neighbour's tier-plate outline for the second,
# third and fourth columns; inside the second column's legacy strip it made 289 read as 28971 (⑱, CM 12-01 15:50).
LIVE_OUTLINE_LEFT = {1: 908, 2: 1014, 3: 1120}
# Tracked recorded frames of the legacy layout (the R-72 test pins two of them).
SEPTEMBER = [('equipment', V7 / 'debug/scanner_f10_live/equipment-three-pages-final/frame-00.png'),
             ('item', V7 / 'debug/scanner_f10_live/item-tech-notes-terminal-final/frame-03.png'),
             ('equipment', BACKEND / 'tests/fixtures/inventory_navigation_f10_live/equipment-page0.png'),
             ('item', BACKEND / 'tests/fixtures/inventory_navigation_f10_live/item-page0.png'),
             ('equipment', BACKEND / 'tests/fixtures/inventory_detail_f9_live/equipment.png')]


def navigation():
    nav = object.__new__(InventoryNavigation)
    nav.regions = NAVIGATION
    nav.detail_recognizer = SimpleNamespace(regions=DETAIL, classify=lambda frame: 'equipment')
    nav.trace, nav._scan_slots, nav._scan_columns, nav._grid_heights = [], {}, {}, {}
    return nav


def drawn(left, right):
    """A 1280x720 list: gutter grey around five touching card columns between the two list edges."""
    image = Image.new('RGB', (1280, 720), (30, 30, 30))
    draw = ImageDraw.Draw(image)
    draw.rectangle((640, 150, 1279, 690), fill=(204, 204, 204))
    pitch = (right - left) / 5
    for column in range(5):
        for row in range(6):
            x0, y0 = left + column * pitch, 155 + row * 98.36
            draw.rectangle((round(x0), round(y0), round(x0 + pitch) - 1, round(y0 + 92)), fill=(60, 90, 140))
    return image


class FitTests(unittest.TestCase):
    def test_legacy_edges_keep_the_legacy_columns(self):
        self.assertEqual((692.0, 1236.0), LEGACY_LIST_EDGES['equipment'])
        self.assertIsNone(fit_list_columns('equipment', [(675, 691), (1236, 1251)], 1280, LEGACY))
        self.assertIsNone(fit_list_columns('equipment', [(675, 692), (1235, 1251)], 1280, LEGACY))  # 1 px

    def test_live_bands_end_the_strip_before_the_next_tier_glyph(self):
        fit = fit_list_columns('equipment', LIVE_BANDS['equipment'], 1280, LEGACY)
        self.assertEqual((697.0, 1225.0), (fit.left, fit.right))
        self.assertEqual([112, 108, 106, 101, 106], [fit.strip_right(c, 117) for c in range(5)])
        for column, glyph in LIVE_GLYPH_LEFT.items():
            crop_left = round(LEGACY[column][0])
            self.assertGreater(crop_left + 117, glyph, column)  # gate 16: the glyph is inside the strip
            self.assertLessEqual(crop_left + fit.strip_right(column, 117), glyph, column)  # candidate: outside
        bag = [(s['x1'] * 1280, s['x2'] * 1280) for s in SLOTS['item'][:5]]
        item = fit_list_columns('item', LIVE_BANDS['item'], 1280, bag)
        self.assertEqual((697.0, 1224.0), (item.left, item.right))

    def test_strips_end_at_least_two_px_before_the_next_plate_outline(self):
        fit = fit_list_columns('equipment', LIVE_BANDS['equipment'], 1280, LEGACY)
        for column, outline in LIVE_OUTLINE_LEFT.items():
            crop_left = round(LEGACY[column][0])
            self.assertAlmostEqual(outline, fit.x(sum(LEGACY[column + 1]) / 2 - OUTLINE_LEGACY), delta=.5)
            self.assertGreater(crop_left + 117, outline, column)  # gate 17: the outline was inside the strip
            self.assertLessEqual(crop_left + fit.strip_right(column, 117), outline - 2, column)  # exclusive end

    def test_the_band_nearest_the_cards_is_the_edge(self):
        fit = fit_list_columns('equipment', [(660, 683), (686, 696), (1225, 1230), (1232, 1238)], 1280, LEGACY)
        self.assertEqual((697.0, 1225.0), (fit.left, fit.right))

    def test_anything_else_keeps_the_legacy_columns(self):
        right = [(1225, 1230), (1232, 1238)]
        cases = {'no left band': right, 'no right band': [(675, 696)],
                 'narrow left band': [(695, 696)] + right,
                 'left moved too far': [(675, 703)] + right,
                 'right moved too far': [(675, 696), (1218, 1254)],
                 'grey inside the grid': [(675, 696), (900, 905)] + right,
                 'empty slots merged into the right band': [(675, 696), (1123, 1230), (1232, 1238)]}
        for name, bands in cases.items():
            with self.subTest(name):
                self.assertIsNone(fit_list_columns('equipment', bands, 1280, LEGACY))
        self.assertIsNone(fit_list_columns('student', LIVE_BANDS['equipment'], 1280, LEGACY))
        self.assertIsNone(fit_list_columns('equipment', LIVE_BANDS['equipment'], 1280, LEGACY[:4]))

    def test_other_widths_scale_the_edges(self):
        fit = fit_list_columns('equipment', [(996, 1043), (1838, 1881)], 1920,
                               [(a * 1.5, b * 1.5) for a, b in LEGACY])
        self.assertAlmostEqual((1838 - 1044) / (1854 - 1038), fit.scale, places=6)


class NavigationTests(unittest.TestCase):
    def test_tracked_legacy_frames_keep_the_legacy_columns(self):
        nav = navigation()
        for source, path in SEPTEMBER:
            with self.subTest(path.name), Image.open(path) as image, image.convert('RGB') as frame:
                left, right = LEGACY_LIST_EDGES[source]
                bands = nav.column_bands(frame, source)
                self.assertIn(left - 1, [last for first, last in bands])
                self.assertIn(right, [first for first, last in bands])
                self.assertIsNone(nav.fit_columns(frame, source))

    def test_current_layout_is_measured(self):
        nav = navigation()
        fit = nav.fit_columns(drawn(696, 1225), 'equipment')
        self.assertEqual((696.0, 1225.0), (fit.left, fit.right))
        self.assertIsNone(nav.fit_columns(drawn(692, 1236), 'equipment'))

    def calibrate(self, second):
        nav = navigation()
        rows = GridFit(.2215, .1366, tuple(dict(s) for s in SLOTS['equipment']))
        nav.capture = SimpleNamespace(wait_stable=lambda *a, **k: second)
        with patch('core.inventory_navigation.fit_equipment_grid', return_value=rows), \
                patch.object(InventoryNavigation, 'gutter_tops', return_value=[1, 2, 3, 4]):
            nav.calibrate_grid({}, Event(), drawn(696, 1225), 'equipment')
        return nav

    def test_calibration_records_columns_but_keeps_every_slot_region(self):
        nav = self.calibrate(drawn(696, 1225))
        self.assertEqual([dict(s) for s in SLOTS['equipment']], nav._scan_slots['equipment'])
        self.assertEqual([111, 107, 105, 101, 106], [nav.quantity_right('equipment', i, 117) for i in range(5)])
        self.assertEqual(101, nav.quantity_right('equipment', 78, 117))  # #79 gloves, fourth column
        self.assertEqual(105, nav.quantity_right('equipment', 42, 117))  # #43 hairpin, third column
        self.assertIsNone(nav.quantity_right('item', 42, 117))
        self.assertEqual('equipment_columns', nav.trace[-1]['geometry'])

    def test_columns_that_do_not_repeat_are_dropped(self):
        nav = self.calibrate(drawn(692, 1236))
        self.assertIsNone(nav.quantity_right('equipment', 3, 117))
        self.assertNotIn('equipment_columns', [r.get('geometry') for r in nav.trace])


class StripTests(unittest.TestCase):
    def test_strip_ends_at_right_only_when_given(self):
        self.assertEqual((22, 61, 117, 93), quantity_roi((117, 93)))
        self.assertEqual((22, 61, 108, 93), quantity_roi((117, 93), 108))
        self.assertEqual((22, 61, 117, 93), quantity_roi((117, 93), 140))
        self.assertEqual((22, 61, 23, 93), quantity_roi((117, 93), 5))

    def test_reader_reads_the_shorter_strip(self):
        seen = []

        def strip(rgb):
            seen.append(rgb.shape)
            return {'text': 'x4', 'candidates': [], 'flags': []}

        crop = Image.new('RGB', (117, 93), 'white')
        with patch.object(rtl_reader, 'read_strip', side_effect=strip):
            RtlQuantityReader().read(crop)
            RtlQuantityReader().read(crop, right=108)
        self.assertEqual([(32, 95, 3), (32, 86, 3)], seen)

    def test_provider_passes_the_end_only_to_a_reader_that_takes_it(self):
        with tempfile.TemporaryDirectory() as folder:
            font = Path(folder) / 'font.bin'
            font.write_bytes(b'not a font')
            provider = QuantityReaderProvider(lambda: font)
            provider.font_path = font
            provider.font_stamp = (font.stat().st_size, font.stat().st_mtime_ns, sha256(font.read_bytes()).hexdigest())
            crop = Image.new('RGB', (117, 93))
            for takes, right, expected in ((True, 108, {'right': 108}), (False, 108, {}), (True, None, {})):
                with self.subTest(takes=takes, right=right):
                    provider.reader = Mock(takes_right=takes)
                    provider(crop, (1280, 720), right=right)
                    self.assertEqual(expected, provider.reader.read.call_args.kwargs)
            provider.reader = None

    def test_exact_cache_reuses_only_the_same_end(self):
        calls = []

        def reader(crop, size, right=None):
            calls.append(right)
            return {'text': str(right)}

        metrics = dict(long_reads=0, exact_reuse=0, fresh_reads=0)
        cache = ExactQuantityCache(reader, metrics)
        crop = Image.new('RGB', (117, 93), 'white')
        cache.prime(crop, (1280, 720), right=108)
        self.assertEqual({'text': '108'}, cache(crop, (1280, 720), right=108))
        self.assertEqual({'text': 'None'}, cache(crop, (1280, 720)))
        self.assertEqual([108, None], calls)
        self.assertEqual((1, 1, 1), (metrics['long_reads'], metrics['exact_reuse'], metrics['fresh_reads']))

    def test_adapter_takes_only_an_integer_end_from_a_prepared_scan(self):
        adapter = object.__new__(InventoryMatcherAdapter)
        crop = Image.new('RGB', (117, 93))
        scan = SimpleNamespace(prepared=object(), source_kind='equipment')
        for answer, expected in ((108, 108), (None, None), (Mock(), None), (True, None)):
            with self.subTest(answer=answer):
                adapter.navigation = SimpleNamespace(quantity_right=lambda source, index, width, a=answer: a)
                self.assertEqual(expected, adapter._quantity_right(scan, 3, crop))
        adapter.navigation = Mock()  # older test doubles never give a strip end
        self.assertIsNone(adapter._quantity_right(scan, 3, crop))
        self.assertIsNone(adapter._quantity_right(SimpleNamespace(prepared=None, source_kind='equipment'), 3, crop))


if __name__ == '__main__':
    unittest.main()
