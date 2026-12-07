from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_navigation import PreparedInventory
from core.inventory_order_review import matches_review_art, order_choices, review_art
from core.scanner_session import ScannerError


class InventoryOrderReviewTests(unittest.TestCase):
    def test_same_art_must_beat_near_duplicate_in_both_halves(self):
        with Image.new('RGB',(100,80),'gray') as original, Image.new('RGB',(100,80),'navy') as rival:
            ImageDraw.Draw(original).rectangle((30,20,70,50),fill='yellow')
            with original.copy() as duplicate:
                ImageDraw.Draw(duplicate).rectangle((60,15,80,50),fill='blue')
                self.assertTrue(matches_review_art(original,original,[review_art(rival)]))
                self.assertFalse(matches_review_art(original,original,[review_art(duplicate)]))

    def test_unique_and_missing_items(self):
        order = dict(zip('abcdefg', range(7)))
        anchors = [dict(item_id='b', observed_slot=1), dict(item_id='e', observed_slot=4)]
        self.assertEqual(order_choices(order, anchors, {0, 2, 3, 5}),
                         {0: ['a'], 2: ['c'], 3: ['d'], 5: ['f', 'g']})
        self.assertNotIn(3, order_choices(order, anchors, {3}))
        self.assertEqual({}, order_choices(order, [], {0, 1}))
        anchors[0]['item_id'] = 'f'
        self.assertEqual({}, order_choices(order, anchors, {2, 3}))

    def test_long_review_preserves_observed_k_and_waits_for_confirmation(self):
        from core.inventory_matcher_adapter import _InventoryScan
        from core.inventory_quantity_review import project
        adapter = object.__new__(LongImageInventoryMatcherAdapter)
        adapter.last_long_image_metrics = {'restored': True}
        adapter._collected_quantity_text = {1: 'x27K'}
        adapter._offline_image = object()
        with Image.new('RGB', (100, 80)) as crop:
            scan = _InventoryScan(frame=crop, source_size=(1280,720), target={}, slots=[],
                                  prepared=PreparedInventory('equipment','equipment',True,True))
            self.assertTrue(adapter._defer_detail(scan, 1, crop, project({'text':'x27K'})))
            self.addCleanup(scan.slot_crops[1].close)
            self.assertEqual(scan.entries, [])
            row = scan.unresolved_slots[1]
            self.assertIsNone(row['quantity_review']['quantity'])
            self.assertTrue(scan.review_required and row['detail_available'])
            self.assertFalse(adapter._defer_detail(scan, 2, crop, project({'text':'x1'})))
            scan.prepared = PreparedInventory('item','tactical_bd',True,True)
            self.assertFalse(adapter._defer_detail(scan, 1, crop, project({'text':'x27K'})))

    def test_detail_selects_current_position_then_restores_and_refuses_changed_art(self):
        adapter = object.__new__(LongImageInventoryMatcherAdapter)
        adapter.slots = []
        adapter.max_pages = 2
        adapter.detail_recovery = Mock()
        adapter.capture = Mock()
        adapter._load_answer_samples = Mock()
        adapter._tile_bank = Mock()
        adapter._load_synth = Mock()
        slot = dict(x1=.5, x2=1., y1=0., y2=1.)
        adapter._visible_slots = lambda *_: {10: dict(x1=0., x2=.5, y1=0., y2=1.), 11: slot}
        def prepare(scan, cancel):
            scan.prepared = PreparedInventory('equipment','equipment',True,True)
            scan.source_kind = 'equipment'
            scan.allowed_ids = {'barrel'}
        with Image.new('RGB',(200,80),'gray') as frame, patch.object(InventoryMatcherAdapter,'_prepare_inventory_page',side_effect=prepare):
            ImageDraw.Draw(frame).rectangle((130,20,155,50), fill='white')
            adapter.capture.wait_stable.side_effect = lambda *_: frame.copy()
            adapter.detail_recovery.page.baseline = frame
            adapter.detail_recovery.page.source = 'equipment'
            adapter.detail_recovery.recognizer.classify.return_value = 'equipment'
            adapter.detail_recovery.read.return_value = SimpleNamespace(failure=None,detail=SimpleNamespace(identity='barrel'))
            with frame.crop((100,0,200,80)) as crop:
                self.assertEqual('barrel', adapter.review_detail({},Event(),'equipment',11,crop,frame.size,[]))
                self.assertEqual(1, adapter.detail_recovery.read.call_args.args[2])
                crop.putpixel((35,25),(100,100,100))
                with self.assertRaises(ScannerError) as stopped:
                    adapter.review_detail({},Event(),'equipment',11,crop,frame.size,[])
                self.assertEqual('inventory_detail_unconfirmed',stopped.exception.code)
            self.assertEqual(1, adapter.detail_recovery.read.call_count)
            self.assertEqual(2, adapter.detail_recovery.end_page.call_count)
            adapter._load_answer_samples.assert_not_called()
            adapter._tile_bank.assert_not_called()
            adapter._load_synth.assert_not_called()

    def test_lost_selection_on_later_page_rewinds_only_if_grid_is_reverified(self):
        with Image.new('RGB', (200,80), 'gray') as frame:
            for same_grid in (True, False):
                with self.subTest(same_grid=same_grid):
                    adapter = object.__new__(LongImageInventoryMatcherAdapter)
                    adapter.slots = []
                    adapter.max_pages = 2
                    adapter.capture = Mock()
                    adapter.capture.wait_stable.side_effect = lambda *_: frame.copy()
                    adapter.detail_recovery = Mock()
                    adapter.detail_recovery.recognizer.classify.return_value = 'equipment'
                    adapter.detail_recovery.same_grid.return_value = same_grid
                    adapter.navigation = Mock()
                    def prepare(scan, cancel):
                        scan.prepared = PreparedInventory('equipment','equipment',True,True)
                        scan.source_kind = 'equipment'
                        scan.first_page = frame.copy()
                    def advance(scan, cancel):
                        scan.offset = 0.5
                        return True
                    adapter._prepare_inventory_page = prepare
                    adapter._visible_slots = Mock(side_effect=[{0:{}}, {25:{}}])
                    adapter._retain_overlap = Mock()
                    adapter.detail_recovery.begin_page.side_effect = ScannerError(
                        'inventory_selection_unknown', 'selection could not be observed')
                    with patch.object(InventoryMatcherAdapter, '_advance_page', side_effect=advance):
                        with self.assertRaises(ScannerError) as stopped:
                            adapter.review_detail({}, Event(), 'equipment', 25, frame, frame.size, [])
                    self.assertEqual(stopped.exception.code, 'inventory_selection_unknown')
                    self.assertEqual(adapter.navigation.restore_first_page.call_count, int(same_grid))
                    adapter.detail_recovery.read.assert_not_called()
