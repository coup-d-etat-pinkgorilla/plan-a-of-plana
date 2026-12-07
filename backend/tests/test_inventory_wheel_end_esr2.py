"""ESR2: ignored equipment drags need independent wheel/end verification."""
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock
from PIL import Image,ImageDraw
from core.inventory_grid_geometry import fit_equipment_grid
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.scanner_session import ScannerError
from test_inventory_equipment_geometry_esr1 import navigation


class WheelEndTests(unittest.TestCase):
    def setUp(self):
        self.nav=navigation()
        base=self.nav.grid_slots('equipment')
        # Synthetic regular geometry; no user image or recognition label.
        fit=fit_equipment_grid(base,[258,357,455,553,652],720)
        self.nav._scan_slots={'equipment':list(fit.slots)}
        self.nav.capture.drag_path=Mock()
        self.nav.capture.scroll=Mock()
        self.before=Image.new('RGB',(1280,720),'#cccccc')
        self.frames=[]
        def settled(*_):
            frame=self.before.copy();self.frames.append(frame);return frame,[]
        self.nav.settled_after=settled

    def tearDown(self):
        self.before.close()
        for frame in self.frames:frame.close()
        self.nav.capture.frame.close()
        self.nav.close()

    def run_move(self,readings):
        self.nav.measure_shift=Mock(side_effect=readings)
        return self.nav.advance({},Event(),self.before,'equipment',.5)

    def test_ignored_drags_then_verified_wheel_motion_continue(self):
        moved=self.run_move([(0,1),(0,1),(.3,8)])
        self.addCleanup(moved.frame.close)
        self.assertFalse(moved.terminal)
        self.assertEqual(.3,moved.shift)
        self.assertEqual(2,self.nav.capture.drag_path.call_count)
        self.nav.capture.scroll.assert_called_once()
        target,delta=self.nav.capture.scroll.call_args.args
        self.assertEqual(-30,delta)
        self.assertEqual((self.nav.grid_slots('equipment')[2]['cx'],
            sum(self.nav.regions['list_viewport']['equipment'].values())/2),target.get('_scanner_scroll_point'))
        self.assertIs(self.before,self.nav.measure_shift.call_args_list[-1].args[0])

    def test_two_independent_wheel_no_motion_observations_are_required(self):
        moved=self.run_move([(0,1)]*4)
        self.addCleanup(moved.frame.close)
        self.assertTrue(moved.terminal)
        self.assertEqual('verified_no_motion',moved.reason)
        self.assertEqual(2,self.nav.capture.scroll.call_count)
        self.assertIs(moved.frame,self.frames[-1])
        with self.assertRaises(ValueError):self.frames[0].getpixel((0,0))

    def test_a_later_wheel_motion_is_not_terminal(self):
        moved=self.run_move([(0,1),(0,1),(0,1),(.2,2)])
        self.addCleanup(moved.frame.close)
        self.assertFalse(moved.terminal)
        self.assertEqual(2,self.nav.capture.scroll.call_count)

    def test_bad_wheel_match_fails_and_closes_frame(self):
        with self.assertRaises(ScannerError) as exc:self.run_move([(0,1),(0,1),(.3,100)])
        self.assertEqual('inventory_scroll_unverified',exc.exception.code)
        with self.assertRaises(ValueError):self.frames[-1].getpixel((0,0))
        self.assertEqual(1,self.nav.capture.scroll.call_count)

    def test_changed_list_source_fails_without_accepting_motion(self):
        self.nav.detail_recognizer.classify=lambda _:'item'
        with self.assertRaises(ScannerError) as exc:self.run_move([(0,1),(0,1)])
        self.assertEqual('inventory_scroll_unverified',exc.exception.code)
        self.assertEqual(2,self.nav.measure_shift.call_count)

    def test_input_busy_does_not_retry_or_claim_end(self):
        self.nav.capture.scroll.side_effect=ScannerError('input_busy','synthetic user movement')
        with self.assertRaises(ScannerError) as exc:self.run_move([(0,1),(0,1)])
        self.assertEqual('input_busy',exc.exception.code)
        self.assertEqual(1,self.nav.capture.scroll.call_count)
        self.assertEqual([],self.frames)

    def test_cancel_between_wheel_observations_stops_input(self):
        cancel=Event()
        self.nav.capture.scroll.side_effect=lambda *_:cancel.set()
        self.nav.measure_shift=Mock(return_value=(0,1))
        with self.assertRaises(ScannerError) as exc:
            self.nav._wheel_after_unmoving_drag({},cancel,self.before,'equipment')
        self.assertEqual('cancelled',exc.exception.code)
        self.assertEqual(1,self.nav.capture.scroll.call_count)

    def test_missing_wheel_port_does_not_claim_end(self):
        self.nav.capture.scroll=None
        with self.assertRaises(ScannerError) as exc:self.run_move([(0,1),(0,1)])
        self.assertEqual('inventory_scroll_unverified',exc.exception.code)

    def test_moving_drag_needs_no_wheel(self):
        moved=self.run_move([(.4,1)])
        self.addCleanup(moved.frame.close)
        self.assertFalse(moved.terminal)
        self.nav.capture.scroll.assert_not_called()

    def test_verified_wheel_mode_stays_for_next_page_and_end(self):
        first=self.run_move([(0,1),(0,1),(.3,8)])
        self.addCleanup(first.frame.close)
        second=self.run_move([(.3,8)])
        self.addCleanup(second.frame.close)
        end=self.run_move([(0,1),(0,1)])
        self.addCleanup(end.frame.close)
        self.assertTrue(end.terminal)
        self.assertEqual(2,self.nav.capture.drag_path.call_count)
        self.assertEqual(4,self.nav.capture.scroll.call_count)

    def test_unverified_wheel_does_not_enable_mode(self):
        with self.assertRaises(ScannerError):self.run_move([(0,1),(0,1),(.3,100)])
        self.assertNotIn('equipment',getattr(self.nav,'_wheel_sources',set()))

    def test_new_preparation_clears_previous_wheel_mode(self):
        self.nav._wheel_sources={'equipment'}
        self.nav.detail_recognizer.classify=Mock(side_effect=ScannerError('synthetic','stop before input'))
        with self.assertRaises(ScannerError):self.nav.prepare({},Event(),self.before)
        self.assertEqual(set(),self.nav._wheel_sources)

    def test_legacy_geometry_keeps_original_input_sequence(self):
        self.nav._scan_slots={}
        moved=self.run_move([(0,1),(0,1)])
        self.addCleanup(moved.frame.close)
        self.assertTrue(moved.terminal)
        self.nav.capture.scroll.assert_not_called()
        self.assertEqual(2,self.nav.capture.drag_path.call_count)

    def test_partial_tail_is_read_only_and_prevents_false_completed(self):
        readable=self.nav.page_slots('equipment',0)
        tail=self.nav.page_slots('equipment',0,readable=False)
        self.assertEqual(set(range(25)),set(readable))
        self.assertEqual(set(range(30)),set(tail))
        self.assertLess(tail[25]['y1'],tail[25]['y2'])
        self.assertEqual(self.nav.regions['list_viewport']['equipment']['y2'],tail[25]['y2'])
        ImageDraw.Draw(self.before).rectangle((710,660,760,680),fill='black')
        scan=SimpleNamespace(target={},frame=self.before,source_kind='equipment',source_size=(1280,720),
            offset=0,rows_per_move=4,row_centering=0,evidence=[],read_until=24,coverage_complete=False)
        adapter=object.__new__(InventoryMatcherAdapter);adapter.navigation=self.nav
        self.nav.measure_shift=Mock(return_value=(0,1))
        with self.assertRaises(ScannerError) as exc:adapter._advance_page(scan,Event())
        self.assertEqual('inventory_scroll_unverified',exc.exception.code)
        self.assertFalse(scan.coverage_complete)

    def test_empty_tail_can_finish_after_independent_end_checks(self):
        scan=SimpleNamespace(target={},frame=self.before,source_kind='equipment',source_size=(1280,720),
            offset=0,rows_per_move=4,row_centering=0,evidence=[],read_until=24,coverage_complete=False)
        adapter=object.__new__(InventoryMatcherAdapter);adapter.navigation=self.nav
        self.nav.measure_shift=Mock(return_value=(0,1))
        self.assertFalse(adapter._advance_page(scan,Event()))
        self.assertTrue(scan.coverage_complete)
        self.assertEqual(2,self.nav.capture.scroll.call_count)


if __name__=='__main__':unittest.main()
