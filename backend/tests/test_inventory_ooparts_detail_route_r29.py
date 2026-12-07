"""R-29 candidate: an ooparts tile with a readable quantity keeps the live detail read."""
import unittest

from PIL import Image

from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.inventory_matcher_adapter import _InventoryScan
from core.inventory_navigation import PreparedInventory
from core.inventory_quantity_review import project


class OopartsDetailRouteTest(unittest.TestCase):
    def adapter(self):
        adapter = object.__new__(LongImageInventoryMatcherAdapter)
        adapter.last_long_image_metrics = {'restored': True}
        adapter._collected_quantity_text = {i: 'x1405' for i in range(10)}
        adapter._offline_image = None
        return adapter

    def test_ooparts_never_defers_any_column(self):
        adapter = self.adapter()
        with Image.new('RGB', (117, 92)) as crop:
            scan = _InventoryScan(frame=crop, source_size=(1280, 720), target={}, slots=[],
                                  prepared=PreparedInventory('item', 'ooparts', True, True))
            for index in range(10):
                self.assertFalse(adapter._defer_detail(scan, index, crop, project({'text': 'x1405'})))
            self.assertEqual({}, scan.unresolved_slots)
            self.assertEqual({}, scan.slot_crops)
            self.assertFalse(scan.review_required)

    def test_equipment_deferral_is_unchanged(self):
        adapter = self.adapter()
        with Image.new('RGB', (117, 92)) as crop:
            scan = _InventoryScan(frame=crop, source_size=(1280, 720), target={}, slots=[],
                                  prepared=PreparedInventory('equipment', 'equipment', True, True))
            self.assertFalse(adapter._defer_detail(scan, 0, crop, project({'text': 'x1405'})))
            self.assertTrue(adapter._defer_detail(scan, 1, crop, project({'text': 'x1405'})))
            self.addCleanup(scan.slot_crops[1].close)
            self.assertTrue(scan.unresolved_slots[1]['detail_available'])


if __name__ == '__main__':
    unittest.main()
