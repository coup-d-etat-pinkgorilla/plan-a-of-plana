from threading import Event
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

from PIL import Image
from core.recognition_diagnostics import RecognitionTrace
from core.scan_context import ScanContext
from core.scanner_diagnostics import StudentVisitProgress
from core.scanner_session import ScannerError
from core.scanner_matchers import _StudentWalker
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from test_scanner_fallback_f1 import NativeUser, NativeGdi, TARGET


class NavigationTests(TestCase):
    def test_seen_confirmed_visit_has_no_panels_candidate_or_extra_capture(self):
        matcher = object.__new__(WeaponUnlockStudentMatcher)
        matcher.basic_recognizer = SimpleNamespace()
        matcher.name_matcher = None
        trace = matcher._recognition_trace = RecognitionTrace(1)
        trace.begin()
        trace.completed = 1
        frame = Image.new("RGB", (4, 4))
        matcher._capture_identified = Mock(return_value=(frame, SimpleNamespace(student_ref="hoshino_battle#2")))
        matcher._basic_crops = Mock(side_effect=AssertionError("duplicate reached detailed scan"))
        progress = StudentVisitProgress(lambda *_: None)
        progress.visits = {"hoshino_battle":1}
        key, rows = matcher._scan_full_student(ScanContext.of({"student_scan_mode":"full"}),
                                                Event(), progress, [], {"hoshino_battle"})
        self.assertEqual((key, rows), ("hoshino_battle", []))
        self.assertEqual((progress.last_student_id,progress.last_student_index), ("hoshino_battle#2",1))
        self.assertEqual((trace.current["stage"],trace.completed), ("navigation",2))
        matcher._capture_identified.assert_called_once()
        with self.assertRaises(ValueError):
            frame.getpixel((0,0))

    def run_click(self, observations, *, allow_focus=True, cancel=None):
        adapter = WindowsCaptureInputAdapter(isolate_capture=False)
        raw = NativeUser()
        raw.foreground = 9
        raw.activate = allow_focus
        self.raw = raw
        values = iter(observations)
        self.at_focus = []
        def check():
            self.at_focus.append(raw.foreground)
            value = next(values)
            if isinstance(value, Exception):
                raise value
            return value

        # This fake supplies only the admission boundary. The real click method
        # uses the injected native port for every foreground, cursor and button call.
        admitted = SimpleNamespace(execute=lambda ctx,method,args,kw,physical:method(adapter,ctx,*args,**kw))
        with patch.object(adapter,"_cooperative",return_value=admitted), patch.object(
            adapter,"_io_libraries",return_value=(raw,NativeGdi())), patch.object(
            adapter,"_libraries",return_value=(raw,NativeGdi())):
            adapter.click({**TARGET,"student_scan_mode":"full","_scanner_input_sections":object(),
                "_scanner_input_purpose":"student_navigation","_scanner_cancel":cancel or Event(),
                "_scanner_navigation_check":check}, .9777, .53465)

    def test_already_moved_during_approval_does_not_take_foreground_or_click(self):
        self.run_click([False])
        self.assertEqual(self.at_focus,[9])
        self.assertEqual(self.raw.foreground_calls,[])
        self.assertEqual((self.raw.sent,self.raw.posts),([],[]))

    def test_move_on_activation_does_not_double_advance(self):
        self.run_click([True, False])
        self.assertEqual(self.at_focus,[9,1])
        self.assertEqual((self.raw.sent,self.raw.posts),([],[]))
        self.assertEqual(self.raw.foreground,9)

    def test_confirmed_same_screen_can_use_one_arrow(self):
        self.run_click([True, True])
        self.assertEqual(self.at_focus,[9,1])
        self.assertEqual(len(self.raw.sent),1)
        self.assertEqual(self.raw.posts,[])

    def test_unknown_identity_and_denied_focus_send_no_input(self):
        with self.assertRaises(ScannerError) as caught:
            self.run_click([True, ScannerError("identity_unconfirmed","synthetic")])
        self.assertEqual(caught.exception.code,"identity_unconfirmed")
        self.assertEqual(self.raw.sent+self.raw.posts,[])
        with self.assertRaises(ScannerError) as caught:
            self.run_click([True],allow_focus=False)
        self.assertEqual(caught.exception.code,"input_focus_changed")
        self.assertEqual(self.at_focus,[9])
        self.assertEqual(self.raw.sent+self.raw.posts,[])

    def test_cancel_before_check_never_moves(self):
        cancel = Event()
        cancel.set()
        with self.assertRaises(ScannerError) as caught:
            self.run_click([],cancel=cancel)
        self.assertEqual(caught.exception.code,"cancelled")
        self.assertEqual(self.at_focus,[])
        self.assertEqual(self.raw.sent+self.raw.posts,[])

    def test_walker_supplies_single_read_only_check_for_pending_key(self):
        matcher = object.__new__(WeaponUnlockStudentMatcher)
        frame = Image.new("RGB",(4,4))
        matcher._capture_identified = Mock(return_value=(frame,SimpleNamespace(student_ref="aris_battle")))
        cancel = Event()
        calls = []
        def click(ctx, *_):
            calls.append(ctx.navigation_check())
        target = ScanContext.of({"student_scan_mode":"full"}).replace(input_sections=object())
        walker = _StudentWalker(SimpleNamespace(press_key=lambda *_:True),click,target,cancel)
        walker.navigate()
        matcher._revisit(walker,"aris","aris",lambda *_:None,[])
        self.assertEqual(calls,[False])
        ctx = matcher._capture_identified.call_args.args[0]
        self.assertIs(ctx.first_student, False)
        self.assertIsNone(ctx.recognition_trace)
        self.assertEqual(matcher._capture_identified.call_args.kwargs,{"max_attempts":1})
        self.assertFalse(walker.pending_button_fallback)
        with self.assertRaises(ValueError):
            frame.getpixel((0,0))
