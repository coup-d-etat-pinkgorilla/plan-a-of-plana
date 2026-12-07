from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image

from core.inventory_review_revisit import read_offscreen
from core.inventory_detail_recovery import InventoryDetailRecovery
from core.scanner_session import ScannerError


class OffscreenSelectionTests(unittest.TestCase):
    def setUp(self):
        self.adapter = Mock()
        self.recovery = self.adapter.detail_recovery
        self.reader = self.recovery.recognizer
        self.box = dict(x1=0., x2=1., y1=0., y2=1.)
        self.frame = Image.new('RGB',(100, 80),'blue')
        self.addCleanup(self.frame.close)
        self.scan = SimpleNamespace(frame=self.frame, first_page=self.frame, source_kind='equipment',
            target={}, read_until=98, allowed_ids={'original','new'})
        self.adapter.capture.wait_stable.side_effect = lambda *_: self.frame.copy()
        self.recovery.click_from_offscreen.side_effect = lambda *_: self.frame.copy()
        self.recovery.observe_selection.side_effect = lambda *a: (self.frame.copy(),a[4])
        self.recovery.same_grid.return_value = True
        self.reader.selected.return_value = None
        self.detail('original','new','new','original')
        self.cancel = Event()

    def detail(self,*identities):
        self.reader.read.side_effect = [SimpleNamespace(identity=k) for k in identities]

    def run_check(self):
        return read_offscreen(self.adapter,self.scan,self.cancel,(0,'original',[self.box],0),
                              {98:self.box},98,self.frame,[])

    def test_reads_target_and_checks_original_after_return(self):
        with patch('core.inventory_review_revisit.matches_review_art',return_value=True):
            self.assertEqual('new',self.run_check())
        self.assertEqual(2,self.recovery.click_from_offscreen.call_count)
        self.adapter.navigation.restore_first_page.assert_called_once()

    def test_unknown_origin_or_wrong_art_only_rewinds_the_verified_grid(self):
        for alternate in (True,False):
            with self.subTest(alternate=alternate):
                self.adapter.reset_mock()
                self.detail('different' if alternate else 'original')
                with patch('core.inventory_review_revisit.matches_review_art',return_value=alternate):
                    with self.assertRaises(ScannerError):
                        self.run_check()
                self.recovery.click_from_offscreen.assert_not_called()
                self.adapter.navigation.restore_first_page.assert_called_once()

    def test_no_input_after_cancel_or_grid_change(self):
        for cancelled in (False,True):
            with self.subTest(cancelled=cancelled):
                self.recovery.same_grid.return_value = cancelled
                if cancelled:
                    self.cancel.set()
                with self.assertRaises(ScannerError):
                    self.run_check()
                self.recovery.click_from_offscreen.assert_not_called()
                self.adapter.navigation.restore_first_page.assert_not_called()

    def test_unverified_home_grid_does_not_issue_restore_click_or_return_a_label(self):
        self.recovery.same_grid.side_effect = (True, False)
        with patch('core.inventory_review_revisit.matches_review_art',return_value=True):
            with self.assertRaises(ScannerError) as err:
                self.run_check()
        self.assertEqual('inventory_restore_failed',err.exception.code)
        self.assertEqual(1,self.recovery.click_from_offscreen.call_count)

    def test_changed_panel_or_card_at_the_input_grant_issues_no_click(self):
        port = object.__new__(InventoryDetailRecovery)
        port.capture = self.adapter.capture
        port.same_grid = Mock(return_value=True)
        port.recognizer = self.reader
        port._click_until = Mock()
        for panel, card_matches in [('other',True),('original',False)]:
            with self.subTest(panel=panel):
                self.detail(panel)
                with self.assertRaises(ScannerError):
                    port.click_from_offscreen({},self.cancel,self.frame,'equipment',0,[self.box],
                                              'original',lambda frame:card_matches)
                port._click_until.assert_not_called()
