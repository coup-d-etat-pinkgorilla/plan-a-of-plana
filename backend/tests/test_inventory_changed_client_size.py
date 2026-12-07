from threading import Event
import unittest
from unittest.mock import Mock

from PIL import Image

from core.inventory_matcher_adapter import InventoryMatcherAdapter, _InventoryScan
from core.scanner_session import ScannerError
from test_inventory_equipment_geometry_esr1 import navigation


class ChangedClientSizeTests(unittest.TestCase):
    def setUp(self):
        self.nav = navigation()
        self.addCleanup(self.nav.close)
        self.original = Image.new("RGB", (1280, 720), "white")
        self.resized = Image.new("RGB", (1276, 718), "white")
        self.addCleanup(self.original.close)
        self.addCleanup(self.resized.close)

    def test_matching_grid_pixels_in_a_different_client_cannot_prove_no_motion(self):
        for baseline, now in [(self.original,self.resized),(self.resized,self.original)]:
            with self.subTest(size=now.size), self.assertRaises(ScannerError) as caught:
                self.nav.measure_shift(baseline,now,"equipment")
            self.assertEqual("input_geometry_changed",caught.exception.code)
        self.assertEqual((0,0),self.nav.measure_shift(self.resized,self.resized,"equipment"))

    def test_known_resize_blocks_wheel_or_menu_recovery_before_input(self):
        self.nav.capture.scroll=Mock()
        self.nav.prepare=Mock()
        for supported in (True, False):
            if not supported:
                self.nav.capture.scroll=None
            with self.assertRaises(ScannerError) as caught:
                self.nav.restore_first_page({},Event(),self.resized,self.original)
            self.assertEqual("input_geometry_changed",caught.exception.code)
            self.nav.prepare.assert_not_called()
            if supported:
                self.nav.capture.scroll.assert_not_called()

    def test_resize_after_drag_stops_before_next_input_and_releases_capture(self):
        self.nav.capture.drag_path=Mock()
        self.nav.drag_distance=Mock(return_value=.2)
        capture=self.resized.copy()
        self.nav.capture.wait_stable=Mock(return_value=capture)
        with self.assertRaises(ScannerError) as caught:
            self.nav.advance({},Event(),self.original,"equipment",.2)
        self.assertEqual("input_geometry_changed",caught.exception.code)
        self.nav.drag_distance.assert_called_once()
        with self.assertRaises(ValueError):
            capture.getpixel((0,0))

    def test_geometry_interruption_is_not_a_restore_or_a_zero_fill(self):
        adapter=object.__new__(InventoryMatcherAdapter)
        adapter.navigation=Mock()
        state=_InventoryScan(frame=self.original,source_size=self.original.size,target={},slots=[])
        state.prepared=Mock()
        outcome=adapter._interrupted(state,ScannerError("input_geometry_changed","size changed"),Event())
        self.assertFalse(outcome.candidates)
        self.assertEqual("failed",outcome.outcome)
        adapter.navigation.restore_first_page.assert_not_called()
