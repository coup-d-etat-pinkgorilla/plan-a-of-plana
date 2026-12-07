"""Gate 15 live: equipment 112's detail revisit stopped before any input without saying which of its four checks
failed. The error now names the first failing check, in the original order, and also a mismatch after the click
(details['revisit_check']); the code and the message stay as they were (CM 12-01 08:40, for gate 17)."""
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image

from core.inventory_review_revisit import read_offscreen
from core.scanner_session import ScannerError


class RevisitCheckTests(unittest.TestCase):
    def setUp(self):
        self.adapter = Mock()
        self.recovery = self.adapter.detail_recovery
        self.reader = self.recovery.recognizer
        self.box = dict(x1=0., x2=1., y1=0., y2=1.)
        self.frame = Image.new('RGB', (100, 80), 'blue')
        self.addCleanup(self.frame.close)
        self.scan = SimpleNamespace(frame=self.frame, first_page=self.frame, source_kind='equipment', target={},
                                    read_until=98, allowed_ids={'original', 'new'})
        self.adapter.capture.wait_stable.side_effect = lambda *_: self.frame.copy()
        self.recovery.click_from_offscreen.side_effect = lambda *_: self.frame.copy()
        self.recovery.observe_selection.side_effect = lambda *a: (self.frame.copy(), a[4])
        self.recovery.same_grid.return_value = True
        self.reader.selected.return_value = None
        self.panel('original')

    def panel(self, identity):
        self.reader.read.side_effect = lambda *_: SimpleNamespace(identity=identity)

    def stop(self, visible=None, art=True):
        with patch('core.inventory_review_revisit.matches_review_art', return_value=art):
            with self.assertRaises(ScannerError) as caught:
                read_offscreen(self.adapter, self.scan, Event(), (0, 'original', [self.box], 0),
                               visible or {98: self.box}, 98, self.frame, [])
        return caught.exception

    def test_the_first_failing_check_is_named_in_the_original_order(self):
        cases = [('card_changed', {}), ('detail_not_origin', {'panel': 'other'}),
                 ('selection_visible', {'panel': 'other', 'selected': 2}),
                 ('origin_visible', {'panel': 'other', 'selected': 2, 'visible': True})]
        for reason, state in cases:
            with self.subTest(reason):
                self.panel(state.get('panel', 'original'))
                self.reader.selected.return_value = state.get('selected')
                error = self.stop({0: self.box, 98: self.box} if state.get('visible') else None, art=False)
                self.assertEqual(('inventory_detail_unconfirmed', '목록 카드와 기존 선택을 대조할 수 없습니다.',
                                  {'revisit_check': reason}), (error.code, error.message, error.details))
        self.recovery.click_from_offscreen.assert_not_called()

    def test_a_mismatch_after_the_click_is_named_too(self):
        error = self.stop()  # the panel still shows the origin after the click: not the requested item
        self.assertEqual(('inventory_detail_unconfirmed', {'revisit_check': 'after_click'}),
                         (error.code, error.details))
        self.recovery.click_from_offscreen.assert_called_once()

    def test_cancel_still_wins(self):
        cancel = Event()
        cancel.set()
        with patch('core.inventory_review_revisit.matches_review_art', return_value=False):
            with self.assertRaises(ScannerError) as caught:
                read_offscreen(self.adapter, self.scan, cancel, (0, 'original', [self.box], 0),
                               {98: self.box}, 98, self.frame, [])
        self.assertEqual('cancelled', caught.exception.code)


if __name__ == '__main__':
    unittest.main()
