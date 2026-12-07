"""R-96 (CM 12-03 23:00): the equipment page's identity crops follow the list's measured columns, like the item page's.

The equipment list narrowed the same way as the bag (XB gate 19 live, 1280x720: 697-1225 against the legacy 692-1236).
On the legacy cut a card sits under the crop only in the middle columns; the grid named 20 of 113 tiles there, 14 in
column 1 and 6 in column 2 (debug/xb_g19_live_20261202/1-19-equipment.json). The R-90 rules now hold for equipment:
the measured cut (or this session's equipment cut), else the legacy place confirming nothing; the order rescue and the
outside-card guard; the compressed-grid correction (EquipmentLayout) only for a legacy cut.
"""
from threading import Event
from types import SimpleNamespace as NS
import unittest
from unittest.mock import Mock, patch

from core.inventory_grid_geometry import GridFit, fit_list_columns
from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.inventory_matcher_adapter import IDENTITY_COLUMN_SOURCES, InventoryMatcherAdapter
from core.inventory_navigation import InventoryNavigation
from test_inventory_column_fit_r82 import LEGACY, LIVE_BANDS, SLOTS, drawn, navigation
from test_inventory_identity_columns_r90 import HELD, SURE, page_scan, read_page

FIT = fit_list_columns('equipment', LIVE_BANDS['equipment'], 1280, LEGACY)


def equipment_scan(table, *, state='fitted', columns=FIT, outside=(), allow_synth=True):
    scan = page_scan(table, state=state, columns=columns, outside=outside, allow_synth=allow_synth,
                     profile='equipment')
    scan.source_kind = 'equipment'
    return scan


def calibrate(nav, first, second, source='equipment', rows=True):
    """prepare() of one category on two frames (rows patched, columns measured from the drawn bands)."""
    nav.detail_recognizer = NS(regions=nav.detail_recognizer.regions, classify=lambda frame: source)
    nav._column_states, nav._scan_columns, nav.trace = {}, {}, []
    grid = GridFit(.2215, .1366, tuple(dict(s) for s in SLOTS[source])) if rows else None
    nav.capture = NS(wait_stable=lambda *a, **k: second)
    with patch('core.inventory_navigation.fit_equipment_grid', return_value=grid), \
            patch.object(InventoryNavigation, 'gutter_tops', return_value=[1, 2, 3, 4]):
        nav.calibrate_grid({'inventory_scan_profile': source if source == 'equipment' else 'ooparts'}, Event(),
                           first, source)


class ColumnTests(unittest.TestCase):
    def test_both_inventory_pages_cut_at_the_measured_columns(self):
        self.assertEqual(frozenset({'item', 'equipment'}), IDENTITY_COLUMN_SOURCES)
        self.assertEqual((697.0, 1225.0), (FIT.left, FIT.right))

    def test_the_legacy_cut_sits_on_a_card_only_in_the_middle_columns(self):
        """Card centre, measured minus legacy (px): about +3.4, +0.2, -3.0, -6.2, -9.4 for columns 0-4."""
        shifts = [FIT.x(1280 * float(s['cx'])) - 1280 * float(s['cx']) for s in SLOTS['equipment'][:5]]
        self.assertLess(abs(shifts[1]), 1)
        self.assertTrue(all(2.5 < abs(shifts[c]) < 3.5 for c in (0, 2)), shifts)
        self.assertTrue(all(abs(shifts[c]) > 6 for c in (3, 4)), shifts)

    def test_the_equipment_answer_is_taken(self):
        subject = object.__new__(InventoryMatcherAdapter)
        subject.navigation = NS(identity_columns=lambda source, size: ('fitted', FIT) if source == 'equipment' else None)
        scan = NS(prepared=NS(profile_id='equipment'), source_kind='equipment', source_size=(1280, 720))
        self.assertEqual(('fitted', FIT), subject._identity_columns(scan))
        box = FIT.box(SLOTS['equipment'][3], 1280, 720)
        self.assertLess(box[0], round(1280 * float(SLOTS['equipment'][3]['x1'])))


class NavigationTests(unittest.TestCase):
    def test_fitted_legacy_and_unmeasured(self):
        nav = navigation()
        calibrate(nav, drawn(697, 1225), drawn(697, 1225))
        state, columns = nav.identity_columns('equipment', (1280, 720))
        self.assertEqual(('fitted', 697.0, 1225.0), (state, columns.left, columns.right))
        legacy = navigation()
        calibrate(legacy, drawn(692, 1236), drawn(692, 1236))
        self.assertEqual(('legacy', None), legacy.identity_columns('equipment', (1280, 720)))
        rows = navigation()
        calibrate(rows, drawn(697, 1225), drawn(697, 1225), rows=False)  # legacy row layout
        self.assertEqual(('legacy', None), rows.identity_columns('equipment', (1280, 720)))
        lone = navigation()
        calibrate(lone, drawn(697, 1225), drawn(692, 1236))  # columns that do not repeat
        self.assertEqual(('unmeasured', None), lone.identity_columns('equipment', (1280, 720)))

    def test_session_columns_come_from_the_equipment_page_only(self):
        """The bag's columns do not stand in for equipment's (their legacy edges differ: 695-1238, 692-1236)."""
        nav = navigation()
        calibrate(nav, drawn(697, 1224), drawn(697, 1224), source='item')
        self.assertEqual('fitted', nav.identity_columns('item', (1280, 720))[0])
        calibrate(nav, drawn(697, 1225), drawn(692, 1236))
        self.assertEqual(('unmeasured', None), nav.identity_columns('equipment', (1280, 720)))
        calibrate(nav, drawn(697, 1225), drawn(697, 1225))
        fitted = nav.identity_columns('equipment', (1280, 720))[1]
        calibrate(nav, drawn(697, 1225), drawn(692, 1236))
        self.assertEqual(('session', fitted), nav.identity_columns('equipment', (1280, 720)))


class LayoutTests(unittest.TestCase):
    """The compressed-grid correction re-cuts a legacy crop at the measured shift; a measured cut needs none."""

    def scan(self, columns):
        scan = equipment_scan({0: {'c0': HELD, 'c1': .70}}, state='fitted' if columns else 'legacy', columns=columns)
        scan.equipment_layout = Mock(qualify=Mock(side_effect=lambda crop, column, scan, candidates, raw: raw))
        return scan

    def test_a_measured_cut_is_not_moved_again(self):
        scan = self.scan(FIT)
        read_page(scan, 1)
        scan.equipment_layout.qualify.assert_not_called()

    def test_the_legacy_cut_keeps_the_correction(self):
        scan = self.scan(None)
        read_page(scan, 1)
        scan.equipment_layout.qualify.assert_called_once()

    def test_the_long_image_measures_the_correction_only_for_a_legacy_cut(self):
        subject = object.__new__(LongImageInventoryMatcherAdapter)
        with patch('core.inventory_long_image_adapter.EquipmentLayout.from_page', return_value='layout') as made:
            self.assertIsNone(subject._equipment_layout(NS(identity_columns=FIT), object(), Event()))
            made.assert_not_called()
            self.assertEqual('layout', subject._equipment_layout(NS(identity_columns=None), object(), Event()))
            made.assert_called_once()


class EquipmentOrderTests(unittest.TestCase):
    """The order rescue and its six one-cell shifts on the equipment page (no wrong identity)."""

    def test_a_held_tile_between_confirmed_neighbours_is_rescued(self):
        scan = equipment_scan({0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .70}, 2: {'c2': SURE, 'c1': .60}})
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2'}, read_page(scan, 3))
        self.assertIn('order_rescue[1]', [e['field'] for e in scan.evidence])

    def test_shift_missing_item_names_the_tile_by_its_own_match(self):
        table = {0: {'c0': SURE}, 1: {'c1': SURE}, 2: {'c2': SURE, 'c3': .70},
                 3: {'c4': HELD, 'c3': .72, 'c5': .60}, 4: {'c5': SURE, 'c4': .70}}
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2', 3: 'c4', 4: 'c5'}, read_page(equipment_scan(table), 5))

    def test_shift_outside_item_before_a_held_tile(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'box': .97, 'c2': .60}, 2: {'c2': HELD, 'c1': .70},
                 3: {'c3': SURE}}
        scan = equipment_scan(table, outside={'box'})
        self.assertEqual({0: 'c0', 2: 'c2', 3: 'c3'}, read_page(scan, 4))
        self.assertIn('outside_like[1]', [e['field'] for e in scan.evidence])

    def test_shift_outside_item_after_a_held_tile(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .70}, 2: {'c2': .93, 'box': .97, 'c1': .60},
                 3: {'c3': SURE}}
        self.assertEqual({0: 'c0', 1: 'c1', 3: 'c3'}, read_page(equipment_scan(table, outside={'box'}), 4))

    def test_shift_page_boundary_without_a_later_anchor(self):
        table = {0: {'c0': SURE}, 1: {'c1': SURE}, 2: {'c2': HELD, 'c3': .50}}
        self.assertEqual({0: 'c0', 1: 'c1'}, read_page(equipment_scan(table), 3))

    def test_shift_two_adjacent_held_tiles(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .75}, 2: {'c2': HELD, 'c1': .80, 'c3': .50},
                 3: {'c3': SURE}}
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2', 3: 'c3'}, read_page(equipment_scan(table), 4))
        table[2] = {'c1': HELD, 'c2': .85, 'c3': .50}
        self.assertEqual({0: 'c0', 1: 'c1', 3: 'c3'}, read_page(equipment_scan(table), 4))

    def test_shift_rank_one_is_the_later_anchor(self):
        table = {0: {'c0': SURE}, 1: {'c2': HELD, 'c1': .70}, 2: {'c2': SURE}}
        self.assertEqual({0: 'c0', 2: 'c2'}, read_page(equipment_scan(table), 3))

    def test_unmeasured_confirms_nothing_and_legacy_keeps_the_c5e2_prior_without_rescue(self):
        table = {0: {'c0': SURE}, 1: {'c1': HELD, 'c2': .70}, 2: {'c2': SURE}}
        unmeasured = equipment_scan(table, state='unmeasured', columns=None)
        self.assertEqual({}, read_page(unmeasured, 3))
        self.assertEqual(3, len(unmeasured.bank_guesses))  # still offered as review candidates
        self.assertEqual({0: 'c0', 2: 'c2'}, read_page(equipment_scan(table, state='legacy', columns=None), 3))
        prior = {0: {'c0': SURE}, 1: {'c1': .91, 'c5': .905}, 2: {'c2': SURE}}
        self.assertEqual({0: 'c0', 1: 'c1', 2: 'c2'},
                         read_page(equipment_scan(prior, state='legacy', columns=None), 3))


class EquipmentOutsideTests(unittest.TestCase):
    """Equipment cards outside the catalog (the universal blueprints) interleaved in the list confirm nothing wrong."""

    @staticmethod
    def interleaved(outside_count):
        table, truth, catalog = {}, {}, 0
        for index in range(2 * outside_count + 1):
            if index % 2:
                table[index] = {f'out{index}': .97, f'c{catalog}': .93, f'c{catalog + 1}': .60}
                truth[index] = f'out{index}'
            else:
                table[index] = {f'c{catalog}': HELD if catalog % 3 == 1 else SURE, f'c{catalog + 1}': .70}
                truth[index] = f'c{catalog}'
                catalog += 1
        return table, truth

    def test_outside_tiles_never_confirm_a_wrong_identity(self):
        table, truth = self.interleaved(9)
        outside = {i for i in truth.values() if i.startswith('out')}
        scan = equipment_scan(table, outside=outside)
        confirmed = read_page(scan, len(table))
        self.assertEqual({}, {i: v for i, v in confirmed.items() if truth[i] != v})
        self.assertEqual(9, len(scan.outside_like))
        self.assertEqual(frozenset(outside), InventoryMatcherAdapter._outside_ids(scan))


if __name__ == '__main__':
    unittest.main()
