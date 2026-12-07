"""R-95 (CM 12-03 23:00): the list goes back to its first page through the filter menu's confirm; the wheel stays the
fallback. Screens are states here, not pixels: the fake game answers each press, and the navigation reads the states
through the checks it uses live (menu shown, values as prepared, menu gone, first page measured)."""
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image

from core.inventory_detail_recovery import DetailCount, DetailRecoveryResult, DetailResult
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_navigation import CATEGORY_BOXES, CATEGORY_FILTERS, InventoryNavigation, PreparedInventory
from core.scanner_session import ScannerError
# Modules, not their TestCase classes: a class imported here would be collected and run a second time.
import test_inventory_detail_f9 as f9
import test_inventory_long_image_lsi1 as lsi1
from test_student_panel_f2 import FastEvent

CONTROLS = ('filtermenu_button', 'eq_filtermenu_button', 'filter_tab', 'sort_tab', 'filter_confirm_button',
            'eq_filter_confirm_button', 'filter_cancel_button', 'filter_reset_button', 'sort_rule_check',
            'sort_name_rule_check', 'eq_sort_rule_check', *CATEGORY_FILTERS.values())
SLOTS = [dict(x1=.1 * c, x2=.1 * c + .08, y1=.3 + .14 * r, y2=.42 + .14 * r, cx=.1 * c + .04, cy=.36 + .14 * r)
         for r in range(4) for c in range(5)]
OPEN = {'item': 'filtermenu_button', 'equipment': 'eq_filtermenu_button'}
CONFIRM = {'item': 'filter_confirm_button', 'equipment': 'eq_filter_confirm_button'}


class Game:
    """The list page and its filter menu: what a press does and what a capture shows."""

    def __init__(self, source='item', profile='tactical_bd', *, opens=True, confirm_taken=True, confirm_resets=True,
                 closes=True, sort_ok=True, tab='sort_tab', categories=None, unclear=False):
        self.source, self.profile = source, profile
        self.opens, self.confirm_taken, self.confirm_resets, self.closes = opens, confirm_taken, confirm_resets, closes
        self.sort_ok, self.tab, self.unclear = sort_ok, tab, unclear
        wanted = CATEGORY_FILTERS.get(profile)
        self.categories = categories or {name: 'selected' if name == wanted else 'empty' for name in CATEGORY_BOXES}
        self.menu, self.top, self.list_page, self.size = False, False, True, (1280, 720)
        self.presses, self.wheel = [], []

    def press(self, name, cleanup):
        self.presses.append((name, cleanup))
        if name in OPEN.values():
            self.menu = self.menu or self.opens
        elif name in CONFIRM.values() and self.menu and self.confirm_taken:
            self.menu = not self.closes
            self.top = self.top or self.confirm_resets
        elif name == 'filter_cancel_button' and self.menu and self.closes:
            self.menu = False

    def wheel_up(self):
        self.wheel.append(120)
        self.top = self.top or not self.menu

    def frame(self):
        image = Image.new('RGB', self.size, '#789abc')
        image.info.update(menu=self.menu, top=self.top, list_page=self.list_page)
        return image


class Capture:
    def __init__(self, game, centres):
        self.game, self.centres = game, centres

    def click(self, target, x, y):
        self.game.press(self.centres[(round(x, 6), round(y, 6))], bool(target.get('_scanner_cleanup', False)))

    def scroll(self, target, delta):
        self.game.wheel_up()

    def wait_stable(self, target, cancel, timeout=2):
        if cancel.is_set():
            raise ScannerError('cancelled', 'fixture')
        return self.game.frame()


def navigation(game):
    nav = object.__new__(InventoryNavigation)
    controls = {name: dict(x1=i / 40, y1=.05, x2=i / 40 + .02, y2=.07) for i, name in enumerate(CONTROLS)}
    nav.capture = Capture(game, {(round((r['x1'] + r['x2']) / 2, 6), round((r['y1'] + r['y2']) / 2, 6)): name
                                 for name, r in controls.items()})
    nav.catalog, nav.templates, nav.images, nav.trace = None, {}, {}, []
    nav._header_guards, nav._local_header_assets = {}, {}
    nav.regions = {'controls': controls, 'list_viewport': {game.source: dict(y1=.2, y2=.8)}}
    nav.detail_recognizer = SimpleNamespace(regions={'sources': {game.source: {'grid_slots': SLOTS}}},
                                            classify=lambda frame: game.source if frame.info['list_page'] else None)

    def decision(frame, name, threshold):
        shown = frame.info['menu']
        if shown and game.unclear:
            return .85, None
        if name == 'filter_title':
            return (.95, True) if shown else (.1, False)
        radio = shown and game.sort_ok and (game.source == 'equipment' or game.tab == 'sort_tab')
        return (.95, True) if radio else (.2, False)

    nav._decision = decision
    nav.tab_active = lambda frame, tab: frame.info['menu'] and game.tab == tab
    nav.category_state = lambda frame, name: game.categories[name]
    nav.gutter_tops = lambda frame, source: [10, 111]
    nav.measure_shift = lambda before, after, source, expected=None: (0.0, 1.0) if after.info['top'] else (.3, 2.0)
    return nav


def target_of(game):
    return {} if game.source == 'equipment' else {'inventory_scan_profile': game.profile}


class FilterReturnTests(unittest.TestCase):
    def restore(self, game, *, by_filter=True, nav=None, cancel=None):
        nav = nav or navigation(game)
        with game.frame() as first:
            result = nav.restore_first_page(target_of(game), cancel or FastEvent(), first, first, rows=12,
                                            by_filter=by_filter)
        return nav, result

    def test_confirm_alone_returns_each_list_with_nothing_changed(self):
        cases = (Game('item', 'tactical_bd'), Game('item', 'ooparts', tab='filter_tab'),
                 Game('item', 'student_elephs'), Game('equipment', 'equipment', tab=None))
        for game in cases:
            with self.subTest(source=game.source, profile=game.profile, tab=game.tab):
                nav, result = self.restore(game)
                self.assertIsNone(result)
                self.assertEqual('filter', nav.last_restore)
                self.assertEqual([(OPEN[game.source], False), (CONFIRM[game.source], False)], game.presses)
                self.assertEqual([], game.wheel)
                self.assertFalse(game.menu)
                self.assertTrue(game.top)

    def test_values_not_as_prepared_are_cancelled_unchanged_and_the_wheel_returns(self):
        two = {**{name: 'empty' for name in CATEGORY_BOXES}, 'bd_filter': 'selected', 'note_filter': 'selected'}
        cases = (('sort radio off', Game('item', 'tactical_bd', sort_ok=False)),
                 ('two categories', Game('item', 'tactical_bd', tab='filter_tab', categories=two)),
                 ('no tab seen', Game('item', 'tactical_bd', tab=None)),
                 ('equipment sort radio off', Game('equipment', 'equipment', sort_ok=False)))
        for name, game in cases:
            with self.subTest(name):
                nav, result = self.restore(game)
                self.assertIsNone(result)
                self.assertEqual([(OPEN[game.source], False), ('filter_cancel_button', True)], game.presses)
                self.assertIn(dict(restore_filter='menu_not_as_prepared'), nav.trace)
                self.assertEqual('wheel', nav.last_restore)
                self.assertTrue(game.wheel)

    def test_one_press_only_when_the_menu_does_not_show(self):
        game = Game(opens=False)
        nav, _ = self.restore(game)
        self.assertEqual([('filtermenu_button', False)], game.presses)
        self.assertIn(dict(restore_filter='menu_not_shown'), nav.trace)
        self.assertEqual('wheel', nav.last_restore)

    def test_a_confirm_that_leaves_the_list_where_it_was_hands_over_to_the_wheel(self):
        game = Game(confirm_resets=False)
        nav, _ = self.restore(game)
        self.assertEqual([('filtermenu_button', False), ('filter_confirm_button', False)], game.presses)
        self.assertIn(dict(restore_filter='not_first_page'), nav.trace)
        self.assertEqual('wheel', nav.last_restore)
        self.assertTrue(game.wheel)

    def test_a_refused_confirm_is_cancelled_unchanged(self):
        game = Game(confirm_taken=False)
        nav, _ = self.restore(game)
        self.assertEqual([('filtermenu_button', False), ('filter_confirm_button', False), ('filter_cancel_button', True)],
                         game.presses)
        self.assertIn(dict(restore_filter='confirm_not_taken'), nav.trace)
        self.assertEqual('wheel', nav.last_restore)

    def test_a_menu_that_will_not_close_or_cannot_be_told_stops_without_the_wheel(self):
        cases = ((Game(closes=False), [('filtermenu_button', False), ('filter_confirm_button', False),
                                       ('filter_cancel_button', True)]),
                 (Game(unclear=True), [('filtermenu_button', False)]))
        for game, presses in cases:
            with self.subTest(closes=game.closes, unclear=game.unclear):
                with self.assertRaises(ScannerError) as caught:
                    self.restore(game)
                self.assertEqual('inventory_prepare_unconfirmed', caught.exception.code)
                self.assertEqual(presses, game.presses)
                self.assertEqual([], game.wheel)

    def test_nothing_is_pressed_unless_the_list_page_is_shown_now(self):
        game = Game()
        nav = navigation(game)
        first = game.frame()
        self.addCleanup(first.close)
        game.list_page = False
        with self.assertRaises(ScannerError) as caught:
            nav.restore_first_page(target_of(game), FastEvent(), first, first, rows=12, by_filter=True)
        self.assertEqual([], game.presses)
        self.assertIn(dict(restore_filter='list_not_shown'), nav.trace)
        # The wheel's own check reports the other screen, as before R-95.
        self.assertEqual('inventory_prepare_unconfirmed', caught.exception.code)

    def test_without_by_filter_or_its_controls_the_wheel_returns_as_before(self):
        game = Game()
        nav, result = self.restore(game, by_filter=False)
        self.assertIsNone(result)
        self.assertEqual(([], 'wheel'), (game.presses, nav.last_restore))
        self.assertEqual([120] * 4, game.wheel)
        for missing in ('filtermenu_button', 'filter_confirm_button', 'filter_cancel_button'):
            with self.subTest(missing=missing):
                game = Game()
                nav = navigation(game)
                del nav.regions['controls'][missing]
                self.restore(game, nav=nav)
                self.assertEqual(([], 'wheel'), (game.presses, nav.last_restore))
                self.assertIn(dict(restore_filter='unavailable'), nav.trace)
        game = Game(profile=None)
        nav, _ = self.restore(game)
        self.assertEqual(([], 'wheel'), (game.presses, nav.last_restore))

    def test_cancel_and_a_changed_client_stop_before_any_press(self):
        game = Game()
        cancel = FastEvent()
        cancel.set()
        with self.assertRaises(ScannerError) as caught:
            self.restore(game, cancel=cancel)
        self.assertEqual(('cancelled', [], []), (caught.exception.code, game.presses, game.wheel))
        game = Game()
        nav = navigation(game)
        with Image.new('RGB', (1276, 718)) as resized, game.frame() as first, self.assertRaises(ScannerError) as caught:
            nav.restore_first_page(target_of(game), FastEvent(), resized, first, rows=12, by_filter=True)
        self.assertEqual(('input_geometry_changed', [], []), (caught.exception.code, game.presses, game.wheel))


class CallerTests(unittest.TestCase):
    def test_the_long_image_returns_through_the_filter_and_notes_which_way(self):
        adapter, scan = lsi1.AdapterTests.setup_adapter(self)
        calls = []

        def restore(*args, **kwargs):
            calls.append(kwargs)
            adapter.navigation.last_restore = 'filter'
        adapter.navigation.restore_first_page = restore
        with patch.object(InventoryMatcherAdapter, '_prepare_scan'), \
                patch.object(InventoryMatcherAdapter, '_advance_page', lsi1.AdapterTests.finish):
            adapter._prepare_scan(scan, Event())
        self.assertEqual([True], [call.get('by_filter') for call in calls])
        metrics = adapter.last_long_image_metrics
        self.assertEqual('filter', metrics['restore'])
        metrics.update(identity_pass='offline')
        adapter._long_offline_result = [dict(evidence=[dict(field='scan_coverage', note='rows')])]
        note = adapter._finalize(scan)[0]['evidence'][0]['note']
        self.assertTrue(note.startswith('rows;long_image=rows_v1;identity_pass=offline;'))
        self.assertTrue(note.endswith(';restore=filter'))

    # The safe abort after a failed scroll and the pressing walk's equipment return keep the wheel: the locked replays
    # (scanner consolidation scenarios) follow their recorded inputs there, and a revisit needs its selection kept.
    def test_a_failed_scroll_keeps_the_wheel_return(self):
        adapter = f9.F9AdapterTests.adapter(self)
        adapter.max_pages = 2
        nav = f9.F9AdapterTests.nav()
        nav.page_slots.return_value = {0: f9.SLOTS[0]}
        nav.prepare.return_value = PreparedInventory('item', 'tech_notes', True, True)
        nav.verify_profile_order.return_value = True
        nav.advance.side_effect = ScannerError('inventory_scroll_unverified', 'fixture')
        adapter.navigation = nav
        adapter.detail_recovery.read.return_value = DetailRecoveryResult(
            DetailResult(f9.ITEM, .95, .1, DetailCount('42', .9)))
        result = f9.F9AdapterTests.scan(self, adapter)
        self.assertTrue(result.error.details['first_page_restored'])
        self.assertNotIn('by_filter', nav.restore_first_page.call_args.kwargs)

    def test_the_pressing_walks_equipment_return_keeps_the_wheel(self):
        frame = Image.new('RGB', (1280, 720))
        self.addCleanup(frame.close)
        adapter = object.__new__(InventoryMatcherAdapter)
        adapter.capture = SimpleNamespace(wait_stable=lambda *_a, **_k: frame.copy())
        reader = SimpleNamespace(classify=lambda _frame: 'equipment', selected=lambda _frame, _source, _slots: 0,
                                 read=lambda _frame, _source: SimpleNamespace(identity='A'))
        adapter.detail_recovery = Mock(recognizer=reader, same_grid=lambda *_a: True)
        adapter.navigation = Mock()
        adapter.navigation.page_slots.return_value = {i: f9.SLOTS[0] for i in range(5)}
        scan = SimpleNamespace(original_item_slot=0, original_equipment_id='A', first_page=frame, offset=.3,
                               source_size=(1280, 720), target={}, read_until=9)
        self.assertIsNone(adapter._finish_equipment_selection(scan, Event()))
        self.assertNotIn('by_filter', adapter.navigation.restore_first_page.call_args.kwargs)


if __name__ == '__main__':
    unittest.main()
