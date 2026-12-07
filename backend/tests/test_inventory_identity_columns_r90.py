"""R-90 (CM 12-03 16:45): identity crops at the measured columns, six item lists on synthetic cards, order rescue.

1. The item page's identity crops (bank match, order prior, bank learning, drift check) follow the list's measured
   columns (the R-82 fit). A page whose columns cannot be measured takes the columns an earlier category of the same
   client size measured in this session; with none, it cuts at the legacy place and the grid confirms nothing.
2. Tactical BD, ooparts, activity reports and Elephs join tech notes and presents on synthetic list cards (1280x720),
   built right after extraction. Catalog identities the client does not carry need no card.
3. The sorted order confirms a tile held just under the bank gate (.88 band, lead .10), never by position: the six
   one-cell shifts and tiles outside the catalog confirm nothing wrong.
"""
from collections import Counter
import json
from pathlib import Path
import tempfile
from threading import Event
from types import SimpleNamespace as NS
import unittest
from unittest.mock import Mock, patch

from PIL import Image

from core.asset_preparation import AssetPreparationService, OperationGate
from core.inventory_catalog import CATALOG, ITEM_SCAN_PROFILES
from core.inventory_grid_geometry import (COLUMNS_FITTED, COLUMNS_LEGACY, COLUMNS_UNMEASURED, GridFit,
                                          fit_list_columns, measure_list_columns)
from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_navigation import InventoryNavigation
from core.inventory_tile_bank import BankMatch, TileBank
from core.recognition_synth import (SYNTH_GRID_ENABLED_WINDOWS, SynthTemplateSet, SynthUnavailable, client_absent,
                                    profile_universe)
from core.recognition_synth_cache import SynthCache
from core.scanner_matching import Match
from core.scanner_session import ScannerError
from core.slot_count_matcher import CountMatch
from core import recognition_thresholds as rt
from test_inventory_clean_capture import Port, SLOTS as CLEAN_SLOTS
from test_inventory_column_fit_r82 import LIVE_BANDS, SLOTS, drawn, navigation
from core.inventory_clean_capture import capture_clean_page

ITEM_COLUMNS = [(s['x1'] * 1280, s['x2'] * 1280) for s in SLOTS['item'][:5]]
FIT = fit_list_columns('item', LIVE_BANDS['item'], 1280, ITEM_COLUMNS)


class MeasureTests(unittest.TestCase):
    def test_three_states(self):
        self.assertEqual((COLUMNS_FITTED, FIT), measure_list_columns('item', LIVE_BANDS['item'], 1280, ITEM_COLUMNS))
        self.assertEqual((697.0, 1224.0), (FIT.left, FIT.right))
        self.assertEqual((COLUMNS_LEGACY, None),
                         measure_list_columns('item', [(678, 694), (1238, 1253)], 1280, ITEM_COLUMNS))
        # Activity reports (one row of four): the empty fifth column merges into the right band.
        self.assertEqual((COLUMNS_UNMEASURED, None),
                         measure_list_columns('item', [(678, 696), (1123, 1230), (1232, 1239)], 1280, ITEM_COLUMNS))
        self.assertEqual((COLUMNS_UNMEASURED, None), measure_list_columns('item', [(678, 696)], 1280, ITEM_COLUMNS))

    def test_box_is_the_compared_column_box(self):
        """The cut the 12-03 tester comparison measured (compare90 column_box): x through the fit, y unchanged."""
        for slot in SLOTS['item'][:10]:
            expected = (round(FIT.x(1280 * slot['x1'])), round(720 * slot['y1']),
                        round(FIT.x(1280 * slot['x2'])), round(720 * slot['y2']))
            self.assertEqual(expected, FIT.box(slot, 1280, 720))
        self.assertLess(FIT.box(SLOTS['item'][4], 1280, 720)[0], round(1280 * SLOTS['item'][4]['x1']))


class NavigationStateTests(unittest.TestCase):
    def calibrate(self, nav, first, second, *, rows=True):
        grid = GridFit(.2215, .1366, tuple(dict(s) for s in SLOTS['item'])) if rows else None
        nav.capture = NS(wait_stable=lambda *a, **k: second)
        with patch('core.inventory_navigation.fit_equipment_grid', return_value=grid), \
                patch.object(InventoryNavigation, 'gutter_tops', return_value=[1, 2, 3, 4]):
            nav.calibrate_grid({'inventory_scan_profile': 'ooparts'}, Event(), first, 'item')

    def nav(self):
        nav = navigation()
        nav.detail_recognizer = NS(regions=nav.detail_recognizer.regions, classify=lambda frame: 'item')
        return nav

    def test_fitted_legacy_and_unmeasured(self):
        nav = self.nav()
        self.calibrate(nav, drawn(697, 1224), drawn(697, 1224))
        state, columns = nav.identity_columns('item', (1280, 720))
        self.assertEqual('fitted', state)
        self.assertEqual((697.0, 1224.0), (columns.left, columns.right))
        legacy = self.nav()
        self.calibrate(legacy, drawn(695, 1238), drawn(695, 1238))
        self.assertEqual(('legacy', None), legacy.identity_columns('item', (1280, 720)))
        rows = self.nav()
        self.calibrate(rows, drawn(697, 1224), drawn(697, 1224), rows=False)  # legacy row layout
        self.assertEqual(('legacy', None), rows.identity_columns('item', (1280, 720)))
        lone = self.nav()
        self.calibrate(lone, drawn(697, 1224), drawn(695, 1238))  # columns that do not repeat
        self.assertEqual(('unmeasured', None), lone.identity_columns('item', (1280, 720)))
        self.assertIn('item_columns_unmeasured', [r.get('geometry') for r in lone.trace])

    def test_a_later_unmeasured_page_takes_this_sessions_columns_of_the_same_size(self):
        nav = self.nav()
        self.calibrate(nav, drawn(697, 1224), drawn(697, 1224))
        fitted = nav.identity_columns('item', (1280, 720))[1]
        # prepare() of the next category resets this scan's states and columns, not the session's.
        nav._column_states, nav._scan_columns, nav.trace = {}, {}, []
        self.calibrate(nav, drawn(697, 1224), drawn(695, 1238))
        self.assertEqual(('session', fitted), nav.identity_columns('item', (1280, 720)))
        self.assertEqual(('unmeasured', None), nav.identity_columns('item', (1920, 1080)))
        self.assertIsNone(nav.quantity_right('item', 3, 117))  # the quantity strip keeps its own rule
        legacy = self.nav()
        self.calibrate(legacy, drawn(695, 1238), drawn(695, 1238))
        self.calibrate(legacy, drawn(697, 1224), drawn(695, 1238))
        self.assertEqual(('session', None), legacy.identity_columns('item', (1280, 720)))

    def test_no_calibration_is_legacy(self):
        self.assertEqual(('legacy', None), self.nav().identity_columns('item', (1280, 720)))


def adapter():
    return object.__new__(InventoryMatcherAdapter)


class AdapterColumnTests(unittest.TestCase):
    def scan(self, source='item'):
        return NS(prepared=NS(profile_id='ooparts'), source_kind=source, source_size=(1280, 720))

    def test_only_a_wellformed_answer_for_the_item_and_equipment_pages_is_taken(self):
        subject = adapter()
        subject.navigation = NS(identity_columns=lambda source, size: ('fitted', FIT))
        self.assertEqual(('fitted', FIT), subject._identity_columns(self.scan()))
        self.assertEqual(('fitted', FIT), subject._identity_columns(self.scan('equipment')))  # R-96 (CM 12-03 23:00)
        self.assertEqual(('legacy', None), subject._identity_columns(self.scan('student')))
        for answer in (('weird', None), ('fitted', object()), 'fitted', None):
            subject.navigation = NS(identity_columns=lambda source, size, answer=answer: answer)
            self.assertEqual(('legacy', None), subject._identity_columns(self.scan()), answer)
        subject.navigation = Mock()
        self.assertEqual(('legacy', None), subject._identity_columns(self.scan()))
        subject.navigation = NS()
        self.assertEqual(('legacy', None), subject._identity_columns(self.scan()))

    def test_identity_crop_is_cut_at_the_fit_and_review_crops_stay(self):
        subject = adapter()
        with Image.new('RGB', (1280, 720), (90, 90, 90)) as frame:
            slot = SLOTS['item'][3]
            scan = NS(frame=frame, identity_columns=FIT)
            with subject._identity_crop(scan, 3, slot) as crop:
                box = FIT.box(slot, 1280, 720)
                self.assertEqual((box[2] - box[0], box[3] - box[1]), crop.size)
            scan.identity_columns = None
            with subject._identity_crop(scan, 3, slot) as crop, subject._slot_crop(scan, 3, slot) as legacy:
                self.assertEqual(legacy.size, crop.size)
            scan.identity_columns = NS(box=lambda *a: (5, 5, 5, 9))
            with self.assertRaises(ScannerError):
                subject._identity_crop(scan, 3, slot)

    def test_clean_capture_keeps_identity_crops_from_the_same_unselected_frames(self):
        port = Port(2)
        with port.frame() as first:
            result = capture_clean_page(port, {}, Event(), first, 'equipment', CLEAN_SLOTS, occupied=lambda _: True,
                                        identity=lambda frame, slot: frame.crop(
                                            (round(100 * slot['x1']), 0, round(100 * slot['x2']), 20)))
        try:
            self.assertEqual(set(result.crops), set(result.identity_crops))
            for i, crop in result.identity_crops.items():
                self.assertEqual({(20 + i * 30, 40, 70)}, set(crop.getdata()))
        finally:
            result.close()

    def test_long_image_keeps_each_pages_identity_crops(self):
        kept = {}
        with Image.new('RGB', (1280, 720), (90, 90, 90)) as frame, Image.new('RGB', (3, 3), (1, 2, 3)) as clean:
            scan = NS(frame=frame, identity_columns=FIT)
            visible = {i: SLOTS['item'][i] for i in (0, 1, 5)}
            long_image = NS(origins={0: (0, None), 1: (0, None), 5: (1, None)})
            LongImageInventoryMatcherAdapter._keep_identity_crops(scan, long_image, 0, visible, kept, {0: clean})
            self.assertEqual({0, 1}, set(kept))
            self.assertEqual({(1, 2, 3)}, set(kept[0].getdata()))
            box = FIT.box(SLOTS['item'][1], 1280, 720)
            self.assertEqual((box[2] - box[0], box[3] - box[1]), kept[1].size)
            scan.identity_columns = None
            none = {}
            LongImageInventoryMatcherAdapter._keep_identity_crops(scan, long_image, 0, visible, none)
            self.assertEqual({}, none)
        for image in kept.values():
            image.close()


class DetailLearningTests(unittest.TestCase):
    """A tile the detail panel names teaches the bank the same cut the bank matched (17:59 focus run: the slot
    reader handed the bank the matched id instead of the picture, and every profile scan with a detail panel
    failed). The count bank keeps learning from the legacy crop."""

    def read(self, identity_crop):
        subject = adapter()
        subject.detail_recovery = object()
        subject.threshold, subject.margin = .90, .015
        subject.matcher = Mock(match=Mock(return_value=Match('b', .5, .01)))
        subject.count_matcher = Mock(match=Mock(return_value=CountMatch('3', .99, .5)))

        def apply_detail(scan, reading, *_):
            reading.identity, reading.source, reading.quantity, reading.status = 'b', 'inventory_detail_template', '3', 'ok'
            reading.detail_identity = reading.detail_read = True

        subject._apply_detail = apply_detail
        matched, counted = [], []
        subject._bank_identity = lambda scan, index, image: matched.append(image)  # nothing banked yet
        subject._learn_count = lambda scan, crop, quantity: counted.append(crop)
        scan = NS(allowed_ids=frozenset({'a', 'b'}), prepared=NS(source='item', profile_id='ooparts'),
                  count_shadow_phase=False, count_bank=Mock(), bank=Mock(), bank_stats=Counter(), allow_synth=True,
                  detail_confirmed=[], no_press=False, source_size=(1280, 720), evidence=[])
        reading = subject._read_slot(scan, 3, 3, [], self.crop, Event(), identity_crop=identity_crop)
        return reading, scan, matched, counted

    def setUp(self):
        self.crop = self.enterContext(Image.linear_gradient('L').resize((40, 40)).convert('RGB'))
        self.cut = self.enterContext(Image.linear_gradient('L').resize((38, 40)).convert('RGB'))

    def test_matching_learning_and_the_drift_sample_read_the_measured_cut(self):
        reading, scan, matched, counted = self.read(self.cut)
        self.assertEqual(('b', 'ok'), (reading.identity, reading.status))
        self.assertEqual([self.cut], matched)
        scan.bank.add.assert_called_once_with('b', self.cut)
        self.assertEqual(1, scan.bank_stats['learned'])
        self.assertEqual([self.crop], counted)
        [(identity, sample)] = scan.detail_confirmed
        self.assertEqual(('b', self.cut.size), (identity, sample.size))
        sample.close()

    def test_without_a_measured_cut_everything_reads_the_legacy_crop(self):
        reading, scan, matched, counted = self.read(None)
        self.assertEqual([self.crop], matched)
        scan.bank.add.assert_called_once_with('b', self.crop)
        self.assertEqual([self.crop], counted)
        self.assertEqual(self.crop.size, scan.detail_confirmed[0][1].size)
        scan.detail_confirmed[0][1].close()


class TableBank:
    """Scores per tile (the identity crop's red value is its index) and identity; synthetic tier."""

    def __init__(self, table, outside=()):
        self.table, self.outside = table, frozenset(outside)
        self.entries = {identity: None for scores in table.values() for identity in scores}

    def __len__(self):
        return len(self.entries)

    def match(self, crop, candidates=None, vectors=None, allow_synth=True):
        scores = sorted(((i, s) for i, s in self.table[crop.getpixel((0, 0))[0]].items()
                         if candidates is None or i in candidates), key=lambda item: -item[1])
        if not scores or not allow_synth:
            return BankMatch(None, 0.0, 0.0)
        margin = scores[0][1] - (scores[1][1] if len(scores) > 1 else 0.0)
        return BankMatch(scores[0][0], scores[0][1], margin, 'synth', tuple(scores[:3]))

    def match_between(self, crop, allowed, order, low, high, allow_synth=True):
        between = {i for i in (allowed if allowed is not None else self.entries)
                   if i in order and (low is None or order[i] > low) and (high is None or order[i] < high)}
        return self.match(crop, allowed, None, allow_synth), self.match(crop, between, None, allow_synth)

    def profile_identities(self, profile):
        return frozenset(i for i in self.entries if i.startswith('c')) | self.outside


ORDER = {f'c{i}': i for i in range(40)}


def page_scan(table, *, state='fitted', columns=FIT, outside=(), allow_synth=True, profile='ooparts'):
    return NS(bank=TableBank(table, outside), allowed_ids=frozenset(ORDER), entries=[], read_until=-1,
              allow_synth=allow_synth, equipment_layout=None, order=ORDER, bank_guesses={}, bank_anchors=set(),
              identity_state=state, identity_columns=columns, prepared=NS(profile_id=profile), source_kind='item',
              outside_like=set(), evidence=[], bank_stats={'confident': 0, 'order_prior': 0, 'order_conflict': 0})


def tile(index):
    return Image.new('RGB', (4, 4), (index, 0, 0))


def read_page(scan, count):
    """Pass 1, then pass 2 in list order; a tile the grid confirms is recorded (as _record_entry does)."""
    subject = adapter()
    subject._identity_crop = lambda scan, index, slot: tile(index)
    with patch('core.inventory_matcher_adapter.image_has_visible_content', return_value=True):
        subject._match_page_bank(scan, {i: {} for i in range(count)})
    confirmed = {}
    for index in range(count):
        with tile(index) as crop:
            match = subject._bank_identity(scan, index, crop)
        if match is not None:
            confirmed[index] = match.identity
            scan.entries.append({'item_id': match.identity, 'observed_slot': index})
    return confirmed


SURE, HELD = .95, .89


class OrderRescueTests(unittest.TestCase):
    def test_thresholds_leave_the_gate_alone(self):
        self.assertEqual(.90, rt.value('inventory.tile_bank.score'))
        self.assertEqual(.015, rt.value('inventory.tile_bank.margin'))
        self.assertEqual(.88, rt.value('inventory.tile_bank.rescue_score'))
        self.assertEqual(.10, rt.value('inventory.tile_bank.rescue_margin'))

    def test_a_held_tile_between_confirmed_neighbours_is_rescued(self):
        scan = page_scan({0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .70}, 2: {'c2': SURE, 'c1': .60}})
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2'}, read_page(scan, 3))
        rescue = [e for e in scan.evidence if e['field'] == 'order_rescue[1]']
        self.assertEqual('tile_bank_order_rescue', rescue[0]['source'])
        self.assertEqual(1, scan.bank_stats['order_prior'])
        self.assertFalse(any(e['field'].startswith('slots[') for e in scan.evidence))

    def test_the_first_tile_of_the_list_needs_only_the_later_anchor(self):
        scan = page_scan({0: {'c0': HELD, 'c1': .70}, 1: {'c1': SURE}})
        self.assertEqual({0: 'c0', 1: 'c1'}, read_page(scan, 2))

    def test_shift_missing_item_names_the_tile_by_its_own_match(self):
        """The user lacks c3: the tile where c3 would sit holds c4, and c4 is what it is confirmed as."""
        table = {0: {'c0': SURE}, 1: {'c1': SURE}, 2: {'c2': SURE, 'c3': .70},
                 3: {'c4': HELD, 'c3': .72, 'c5': .60}, 4: {'c5': SURE, 'c4': .70}}
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2', 3: 'c4', 4: 'c5'}, read_page(page_scan(table), 5))

    def test_shift_outside_item_before_a_held_tile(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'box': .97, 'c2': .60}, 2: {'c2': HELD, 'c1': .70},
                 3: {'c3': SURE}}
        scan = page_scan(table, outside={'box'})
        self.assertEqual({0: 'c0', 2: 'c2', 3: 'c3'}, read_page(scan, 4))
        self.assertIn('outside_like[1]', [e['field'] for e in scan.evidence])

    def test_shift_outside_item_after_a_held_tile(self):
        """The outside tile looks confidently like c2 and would have become an anchor in its place."""
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .70}, 2: {'c2': .93, 'box': .97, 'c1': .60},
                 3: {'c3': SURE}}
        self.assertEqual({0: 'c0', 1: 'c1', 3: 'c3'}, read_page(page_scan(table, outside={'box'}), 4))

    def test_shift_page_boundary_without_a_later_anchor(self):
        table = {0: {'c0': SURE}, 1: {'c1': SURE}, 2: {'c2': HELD, 'c3': .50}}
        self.assertEqual({0: 'c0', 1: 'c1'}, read_page(page_scan(table), 3))

    def test_shift_two_adjacent_held_tiles(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .75}, 2: {'c2': HELD, 'c1': .80, 'c3': .50},
                 3: {'c3': SURE}}
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2', 3: 'c3'}, read_page(page_scan(table), 4))
        # The second looks most like the first's (recorded) item: what is left scores under the band.
        table[2] = {'c1': HELD, 'c2': .85, 'c3': .50}
        self.assertEqual({0: 'c0', 1: 'c1', 3: 'c3'}, read_page(page_scan(table), 4))

    def test_shift_rank_one_is_the_later_anchor(self):
        table = {0: {'c0': SURE}, 1: {'c2': HELD, 'c1': .70}, 2: {'c2': SURE}}
        self.assertEqual({0: 'c0', 2: 'c2'}, read_page(page_scan(table), 3))

    def test_a_family_look_alike_with_a_small_lead_is_not_rescued(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .84}, 2: {'c3': SURE}}
        self.assertEqual({0: 'c0', 2: 'c3'}, read_page(page_scan(table), 3))
        table[1] = {'c1': .87, 'c2': .50}  # under the band
        self.assertEqual({0: 'c0', 2: 'c3'}, read_page(page_scan(table), 3))

    def test_no_rescue_without_fitted_columns(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .70}, 2: {'c2': SURE}}
        self.assertEqual({0: 'c0', 2: 'c2'}, read_page(page_scan(table, state='legacy', columns=None), 3))
        self.assertEqual({0: 'c0', 2: 'c2'}, read_page(page_scan(table, state='session', columns=None), 3))
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2'}, read_page(page_scan(table, state='session'), 3))
        unmeasured = page_scan(table, state='unmeasured', columns=None)
        self.assertEqual({}, read_page(unmeasured, 3))
        self.assertEqual(set(), unmeasured.bank_anchors)
        self.assertEqual(3, len(unmeasured.bank_guesses))  # still offered as review candidates

    def test_legacy_columns_keep_the_c5e2_order_prior(self):
        table = {0: {'c0': SURE}, 1: {'c1': .91, 'c5': .905}, 2: {'c2': SURE}}
        # c1 is not confident over every candidate (lead .005) but is the only one between its neighbours.
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2'}, read_page(page_scan(table, state='legacy', columns=None), 3))


class OutsideCatalogTests(unittest.TestCase):
    """CM 16:45 ③: tiles outside the catalog interleaved in the list (ooparts boxes 10, tech notes 9, present 1)."""

    def interleaved(self, outside_count, *, held_every=3):
        table, truth, catalog = {}, {}, 0
        for index in range(2 * outside_count + 1):
            if index % 2:
                # An outside tile: its own card wins, and the catalog card that looks most like it is the next
                # catalog item in the list - confident, in order, between the neighbours (the worst case).
                table[index] = {f'out{index}': .97, f'c{catalog}': .93, f'c{catalog + 1}': .60}
                truth[index] = f'out{index}'
            else:
                score = HELD if catalog % held_every == 1 else SURE
                table[index] = {f'c{catalog}': score, f'c{catalog + 1}': .70}
                truth[index] = f'c{catalog}'
                catalog += 1
        return table, truth

    def test_outside_tiles_never_confirm_a_wrong_identity(self):
        for profile, count in (('ooparts', 10), ('tech_notes', 9), ('presents', 1)):
            with self.subTest(profile):
                table, truth = self.interleaved(count)
                outside = {i for i in truth.values() if i.startswith('out')}
                scan = page_scan(table, outside=outside, profile=profile)
                confirmed = read_page(scan, len(table))
                self.assertEqual({}, {i: v for i, v in confirmed.items() if truth[i] != v})
                self.assertFalse(any(truth[i].startswith('out') for i in confirmed))
                self.assertEqual(count, len(scan.outside_like))

    def test_without_the_outside_cards_the_same_list_would_go_wrong(self):
        table, truth = self.interleaved(3)
        confirmed = read_page(page_scan(table), len(table))  # no outside cards in the bank
        self.assertTrue({i: v for i, v in confirmed.items() if truth[i] != v})

    def test_other_pages_and_scans_without_the_synthetic_tier_have_no_outside_set(self):
        scan = page_scan({0: {'c0': SURE}}, outside={'box'})
        self.assertEqual(frozenset({'box'}), InventoryMatcherAdapter._outside_ids(scan))
        scan.source_kind = 'equipment'  # R-96 (CM 12-03 23:00): the equipment page guards its outside cards too
        self.assertEqual(frozenset({'box'}), InventoryMatcherAdapter._outside_ids(scan))
        scan.source_kind = 'student'
        self.assertEqual(frozenset(), InventoryMatcherAdapter._outside_ids(scan))
        scan.source_kind, scan.allow_synth = 'item', False
        self.assertEqual(frozenset(), InventoryMatcherAdapter._outside_ids(scan))
        scan.allow_synth, scan.bank = True, Mock()
        self.assertEqual(frozenset(), InventoryMatcherAdapter._outside_ids(scan))


class SyntheticCardTests(unittest.TestCase):
    RARITY = {'items': {
        'Item_Icon_Material_ExSkill_Fixture_0': {}, 'Item_Icon_Material_Fixture_0': {},
        'Item_Icon_WorkBook_Fixture': {}, 'Item_Icon_ExpItem_Fixture': {}, 'Item_Icon_SkillBook_Fixture': {},
        'Item_Icon_Favor_Fixture': {'category': 'Favor'}}}

    def test_narrowed_universes(self):
        fixtures = {'tactical_bd': {'Item_Icon_Material_ExSkill_Fixture_0'},
                    'ooparts': {'Item_Icon_Material_Fixture_0', 'Item_Icon_WorkBook_Fixture'},
                    'activity_reports': {'Item_Icon_ExpItem_Fixture'}}
        names = set(self.RARITY['items'])
        for profile, expected in fixtures.items():
            with self.subTest(profile):
                self.assertEqual(expected, set(profile_universe(profile, self.RARITY)) & names)

    def test_six_item_lists_have_list_cards_at_720(self):
        self.assertEqual(set(ITEM_SCAN_PROFILES), {p for p in SYNTH_GRID_ENABLED_WINDOWS if p != 'equipment'})
        for profile in ITEM_SCAN_PROFILES:
            self.assertIn((1280, 720), SYNTH_GRID_ENABLED_WINDOWS[profile])

    def test_client_absent_items(self):
        catalog = sorted(row.item_id for row in CATALOG if row.profile_id == 'ooparts' and row.item_id)
        items = {identity: {} for identity in catalog}
        self.assertEqual(frozenset(), client_absent('ooparts', {'items': items}))
        self.assertEqual(frozenset({catalog[0]}), client_absent('ooparts', {'items': {i: {} for i in catalog[1:]}}))
        # More than one in twenty missing: the item table is incomplete, nothing is declared absent.
        self.assertEqual(frozenset(), client_absent('ooparts', {'items': {}}))
        self.assertEqual(frozenset(), client_absent('equipment', {'items': {}}))

    def test_client_absent_elephs_need_no_secret_stone_row_for_any_form(self):
        from core.client_character_refs import load_refs
        refs, prefix = load_refs(), 'Item_Icon_SecretStone_'
        catalog = sorted(row.item_id for row in CATALOG if row.profile_id == 'student_elephs'
                         and row.item_id and row.item_id.startswith(prefix) and row.item_id[len(prefix):] in refs)
        gone = catalog[0]
        rows = {f'stone{n}': {'id': n, 'category': 'SecretStone'}
                for identity in catalog[1:] for n in refs[identity[len(prefix):]]}
        self.assertEqual(frozenset({gone}), client_absent('student_elephs', {'items': rows}))
        # A row under another category does not count; a row of any of its forms does.
        rows['coin'] = {'id': refs[gone[len(prefix):]][0], 'category': 'Coin'}
        self.assertEqual(frozenset({gone}), client_absent('student_elephs', {'items': rows}))
        rows['stone-gone'] = {'id': refs[gone[len(prefix):]][-1], 'category': 'SecretStone'}
        self.assertEqual(frozenset(), client_absent('student_elephs', {'items': rows}))

    def test_cache_reports_absent_identities(self):
        assets = NS(manifest={'icons': {}, 'sprites': {}}, font=lambda name: None)
        with tempfile.TemporaryDirectory() as root, \
                patch('core.recognition_synth_cache.profile_universe', return_value=[]), \
                patch('core.recognition_synth_cache.client_absent', return_value=frozenset({'gone'})):
            result = SynthCache(Path(root)).templates(assets, {}, profile='student_elephs', glyph_sizes=())
        self.assertEqual(frozenset({'gone'}), result.absent)

    def synth_scan(self, allowed):
        return NS(prepared=NS(profile_id='student_elephs'), source_size=(1280, 720), allowed_ids=allowed,
                  evidence=[], bank=TileBank(), allow_synth=False, glyph_seeds={}, source_kind='item')

    def test_absent_identities_do_not_switch_the_synthetic_tier_off(self):
        subject = adapter()
        with Image.new('RGB', (96, 96), (200, 40, 40)) as red, Image.new('RGB', (96, 96), (40, 40, 200)) as blue:
            templates = SynthTemplateSet('student_elephs', tiles={'a': red, 'b': blue}, absent=frozenset({'gone'}))
            subject.synth_provider = lambda profile, window: templates
            scan = self.synth_scan({'a', 'b', 'gone'})
            subject._load_synth(scan)
            self.assertTrue(scan.allow_synth)
            self.assertIn('client_absent=1', scan.evidence[-1]['note'])
            templates.absent = frozenset()
            scan = self.synth_scan({'a', 'b', 'gone'})
            subject._load_synth(scan)
            self.assertFalse(scan.allow_synth)
            self.assertIn('missing_grid_candidates=1', scan.evidence[-1]['note'])

    def test_unprepared_pc_runs_without_the_tier_and_confirms_nothing_from_the_grid(self):
        subject = adapter()

        def unavailable(profile, window):
            raise SynthUnavailable('no extracted asset cache')
        subject.synth_provider = unavailable
        scan = self.synth_scan({'c0', 'c1'})
        subject._load_synth(scan)
        self.assertFalse(scan.allow_synth)
        self.assertEqual('uncertain', scan.evidence[-1]['status'])
        table = page_scan({0: {'c0': SURE}, 1: {'c1': HELD}}, allow_synth=False)
        self.assertEqual({}, read_page(table, 2))
        empty = page_scan({0: {'c0': SURE}}, allow_synth=False)
        empty.bank = TileBank()
        self.assertEqual({}, read_page(empty, 1))


class PreparationTests(unittest.TestCase):
    def service(self, root, synth=True):
        rarity = Path(root) / 'item-rarity.json'
        rarity.write_text('{}', encoding='utf-8')
        service = AssetPreparationService(storage_root=root, cache_root=root, rarity_path=rarity,
                                          gate=OperationGate(), synth_root=Path(root) / 'synth' if synth else None)
        self.addCleanup(service.close)
        return service, NS(rarity_path=rarity)

    def test_cards_are_built_for_every_item_list_after_extraction(self):
        calls = []

        def build(cache, assets, rarity, *, profile, glyph_sizes=None, **kwargs):
            calls.append((profile, glyph_sizes))
            if profile == 'ooparts':
                raise SynthUnavailable('fixture')
            return SynthTemplateSet(profile)
        with tempfile.TemporaryDirectory() as root, patch.object(SynthCache, 'templates', autospec=True,
                                                                 side_effect=build):
            service, checked = self.service(root)
            service._prepare_list_cards(checked)
        self.assertEqual([(p, ()) for p in ITEM_SCAN_PROFILES], calls)

    def test_without_a_card_folder_or_after_cancel(self):
        with tempfile.TemporaryDirectory() as root, patch.object(SynthCache, 'templates') as build:
            service, checked = self.service(root, synth=False)
            service._prepare_list_cards(checked)
            self.assertFalse(build.called)
            service, checked = self.service(root)
            service._cancel.set()
            with self.assertRaises(ScannerError) as caught:
                service._prepare_list_cards(checked)
            self.assertEqual('asset_prepare_cancelled', caught.exception.code)
            self.assertFalse(build.called)
            service, _ = self.service(root)
            service._prepare_list_cards(NS(rarity_path=Path(root) / 'missing.json'))
            self.assertFalse(build.called)


if __name__ == '__main__':
    unittest.main()
