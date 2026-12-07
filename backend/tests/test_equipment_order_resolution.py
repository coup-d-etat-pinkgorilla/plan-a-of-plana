from contextlib import ExitStack
import random
from threading import Event
import unittest

from PIL import Image

from core.inventory_long_image import InventoryLongImage
from core.inventory_navigation import PreparedInventory
from core.scanner_matchers import ratio_crop
import test_inventory_long_image_lsi1 as lsi1


class EquipmentOrderResolutionTests(unittest.TestCase):
    def check_new_item(self, keep_next_item):
        """A new tile can replace an unowned catalogue item or displace an owned item."""
        fixture = lsi1.AdapterTests()
        self.addCleanup(fixture.doCleanups)
        adapter, scan, _, rows = fixture.banked_case()
        positions = lsi1.slots()
        scan.prepared = PreparedInventory('equipment', 'equipment', True, True)
        scan.allow_synth = True
        adapter.quantity_reader = lambda *_: {'text': 'x37'}
        adapter._collected_quantity_text = {i: 'x37' for i in range(10)}
        adapter.last_long_image_metrics['restored'] = True

        def paste(image, slot):
            bounds = positions[slot]
            scan.frame.paste(image, (round(bounds['x1'] * 1280), round(bounds['y1'] * 720)))

        with ExitStack() as stack:
            originals = {i: stack.enter_context(ratio_crop(scan.frame, p)) for i, p in positions.items()}
            with Image.frombytes('RGB', (256, 360), random.Random(20261125).randbytes(256*360*3)) as new:
                paste(new, 4)
            if keep_next_item:
                for i in range(5, 10):
                    paste(originals[i-1], i)
            image = InventoryLongImage()
            stack.callback(image.close)
            image.add(scan.frame, positions, page=0)
            image.seal()
            result = adapter._try_offline(scan, image, [(0, positions)], Event())
            self.assertIsNotNone(result)
            self.addCleanup(fixture.close_candidates, result)
            item = result[0]
            self.assertTrue(item['review_required'])
            self.assertNotIn(4, {e['observed_slot'] for e in item['payload']['entries']})
            pending = item['_answer_specimen']['unresolved_slots'][4]
            self.assertNotIn(4, item['_answer_specimen'].get('order_inferred_slots', ()))
            if not keep_next_item:
                self.assertEqual([rows[4].item_id], pending['order_choices'])
            self.assertFalse(any(e['field'] == 'entries[4].item_id' and e['status'] == 'ok'
                                 for e in item['evidence']))
            adapter.detail_recovery.read.assert_not_called()

    def test_new_tile_replaces_unowned_item_with_one_order_choice(self):
        self.check_new_item(False)

    def test_new_tile_displaces_owned_item(self):
        self.check_new_item(True)
