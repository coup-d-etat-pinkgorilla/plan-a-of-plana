import unittest
from threading import Event
from unittest.mock import Mock

from PIL import Image

from core import recognition_thresholds as rt
from core.inventory_navigation import InventoryNavigation
from core.scanner_session import ScannerError
from core.student_identity_recovery import StudentEntryRecovery
from core.student_panel_recovery import PANEL_CLOSE_KEYS, TAB_KEYS, StudentPanelRecognizer


class NavigationEvidenceTests(unittest.TestCase):
    def test_uncertain_competitor_blocks_tab_and_entry(self):
        scores = dict.fromkeys((*PANEL_CLOSE_KEYS, *TAB_KEYS), (0., 0.))
        threshold = rt.value("student.panel.tab.score")
        scores["basic"] = (1., 1.)
        self.assertEqual(StudentPanelRecognizer._bounded_state(scores), ("basic", False))
        scores["star"] = (threshold - .01, threshold + .01)
        self.assertEqual(StudentPanelRecognizer._bounded_state(scores), ("unknown", True))
        recovery = object.__new__(StudentEntryRecovery)
        recovery.panels = Mock()
        recovery.panels.recognizer.classify.return_value = "unknown"
        recovery.panels.recognizer.panel_indeterminate = True
        self.assertEqual(recovery.classify(None), "unknown")

    def test_verified_title_precedes_underlying_tab(self):
        scores = dict.fromkeys((*PANEL_CLOSE_KEYS, *TAB_KEYS), (0., 0.))
        scores["basic"] = scores["equipment"] = (1., 1.)
        self.assertEqual(StudentPanelRecognizer._bounded_state(scores), ("equipment", False))

    def setUp(self):
        self.navigation = object.__new__(InventoryNavigation)
        self.navigation.capture = Mock()
        self.navigation.capture.wait_stable.side_effect = lambda *args: Image.new("RGB", (2, 2))
        self.navigation._decision = Mock(return_value=(.5, None))
        self.navigation.trace = []
        self.navigation.click = Mock()
        self.navigation.switch_tab = Mock()

    def test_ambiguous_sort_does_not_send_input(self):
        nav = self.navigation
        with self.assertRaises(ScannerError) as error:
            nav.ensure_sort({}, Event(), "equipment", "equipment")
        self.assertEqual(error.exception.code, "inventory_sort_unconfirmed")
        with self.assertRaises(ScannerError) as error:
            nav.ensure_equipment_sort({}, Event(), "equipment")
        self.assertEqual(error.exception.code, "inventory_sort_unconfirmed")
        nav.click.assert_not_called()
        nav.switch_tab.assert_not_called()

    def test_menu_accepts_independently_proven_radio(self):
        with self.assertRaises(ScannerError) as error:
            self.navigation.menu_ready(None, "equipment")
        self.assertEqual(error.exception.code, "inventory_prepare_unconfirmed")
        self.navigation._decision.side_effect = [(.5, None), (1., True)]
        self.assertTrue(self.navigation.menu_ready(None, "equipment"))
