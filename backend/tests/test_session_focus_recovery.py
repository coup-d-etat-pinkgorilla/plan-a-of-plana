from threading import Event, RLock
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image

from core.cooperative_native import CooperativeNative, run_transaction
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerError
from core.scanner_session_input import FOCUS, RESTORED, SessionInput
from test_cooperative_native import Guard, Raw


class SessionFocusRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.raw = Raw()
        self.raw.foreground = 2
        self.guard = Guard()
        self.guard.start = lambda: True
        self.guard.desktop_idle_seconds = lambda: 4.0
        self.cancel = Event()
        self.events = []
        self.adapter = SimpleNamespace(
            _libraries=lambda: (self.raw, None),
            _guard=self.guard, _client=lambda *_: (100, 100),
            _checked_hwnd=lambda _: 1, _modifiers_clear=lambda _: True,
            diagnose=lambda _: {'status': 'ready'},
            _capture_frame=lambda *args, **kwargs: Image.new('RGB', (100, 100), 'white'),
        )
        self.control = ScannerPauseControl(RLock(), self.cancel, self.emit, resume_effect_version=1)
        self.authority = SessionInput(self.control)
        self.control.session_input = self.authority
        self.addCleanup(self.authority.finish)
        with Image.new('RGB', (100, 100), 'white') as frame:
            self.authority.remember(frame)
        self.target = {'_scanner_cancel': self.cancel, '_scanner_control': self.control,
                       '_scanner_input_sections': self.authority}
        self.native = CooperativeNative(self.adapter)
        self.adapter._cooperative = lambda: self.native
        self.on_pause = lambda: setattr(self.raw, 'foreground', 1)

    def emit(self, kind, payload):
        self.events.append((kind, payload['reason']))
        if kind == 'paused':
            self.on_pause()

    def test_external_cursor_move_inside_requires_three_idle_seconds(self):
        from ctypes.wintypes import POINT
        call = Mock()
        call.foreground_cursor.side_effect = [POINT(20, 20), POINT(21, 20), POINT(21, 20)]
        call.inside.return_value = True
        call.adapter._modifiers_clear.return_value = True
        self.authority.guard = self.guard
        with patch("core.scanner_session_input.monotonic", return_value=10):
            self.authority.observe_cursor(call)
            self.assertFalse(self.control.input_detected.is_set())
            self.authority.observe_cursor(call)
            self.assertTrue(self.control.input_detected.is_set())
            self.authority.observe_cursor(call)
        with patch("core.scanner_session_input.monotonic", return_value=12.999):
            self.assertFalse(self.authority.quiet(call))
        with patch("core.scanner_session_input.monotonic", return_value=13):
            self.assertTrue(self.authority.quiet(call))

    def test_cursor_outside_and_new_foreground_baseline_do_not_pause(self):
        from ctypes.wintypes import POINT
        call = Mock()
        call.foreground_cursor.side_effect = [POINT(5, 5), POINT(6, 5), None, POINT(30, 30)]
        call.inside.return_value = False
        for _ in range(4):
            self.authority.observe_cursor(call)
        call.inside.assert_called_once()
        self.assertFalse(self.control.input_detected.is_set())

    def test_scanner_cursor_placement_is_excluded_from_the_next_comparison(self):
        from core.cooperative_native import _NativeProxy
        from ctypes.wintypes import POINT
        call = Mock(sections=self.authority, performed=False)
        call.foreground_cursor.side_effect = [POINT(4, 5), POINT(24, 25)]
        self.authority.observe_cursor(call)
        _NativeProxy(call, Mock()).SetCursorPos(24, 25)
        self.authority.observe_cursor(call)
        call.inside.assert_not_called()
        self.assertFalse(self.control.input_detected.is_set())

    def scan_step(self):
        step = Mock(return_value='read')
        def click(adapter, target):
            self.assertEqual(1, self.raw.foreground)
            return step()
        result = self.native.execute(self.target, click, (), {}, physical=True)
        self.assertEqual('read', result)
        step.assert_called_once_with()

    def test_focus_recovered_without_pausing(self):
        self.adapter._foreground = Mock(side_effect=lambda *a: setattr(self.raw, 'foreground', 1) or True)
        self.scan_step()
        self.adapter._foreground.assert_called_once()
        self.assertEqual([], self.events)

    def test_third_denial_pauses_and_native_foreground_return_resumes(self):
        self.adapter._foreground = Mock(return_value=False)
        self.scan_step()
        self.assertEqual(3, self.adapter._foreground.call_count)
        self.assertEqual([('paused', FOCUS), ('resumed', RESTORED)], self.events)
        self.assertEqual({FOCUS:1}, self.authority.pauses)
        self.assertEqual({RESTORED:1}, self.authority.resumes)

    def test_cancel_during_focus_wait_sends_nothing(self):
        self.on_pause = self.cancel.set
        self.adapter._foreground = Mock(return_value=False)
        with self.assertRaises(ScannerError) as err:
            self.scan_step()
        self.assertEqual('cancelled', err.exception.code)
        self.assertEqual([('paused', FOCUS)], self.events)

    def test_screen_departure_after_reacquisition_blocks_pending_input(self):
        self.adapter._foreground = Mock(side_effect=lambda *a: setattr(self.raw, 'foreground', 1) or True)
        self.adapter._capture_frame = lambda *a, **kw: Image.new('RGB', (100, 100), 'black')
        self.authority.classify = lambda f: 'lobby'
        with self.assertRaises(ScannerError) as err:
            self.scan_step()
        self.assertEqual('input_transition_unverified', err.exception.code)
        self.assertEqual([], self.raw.calls)

    def test_delivered_arrow_is_not_replayed_after_focus_loss(self):
        self.raw.foreground = 1
        self.target['student_scan_mode'] = 'full'
        def press_key(adapter, target):
            proxy, _ = self.native.libraries(adapter._libraries())
            proxy.PostMessageW(1, 0x100, 0x27, 1)
            self.raw.foreground = 2
            raise ScannerError(FOCUS, 'lost focus', details={'input_failure': {'stage':'focus'}})
        self.assertTrue(self.native.execute(self.target, press_key, (), {}, physical=True))
        self.assertEqual([('post', 0x100), ('post', 0x101)], self.raw.calls)
        self.assertEqual([('paused', FOCUS), ('resumed', RESTORED)], self.events)

    def run_arrow_during_focus_change(self, direction, change_at):
        from core.windows_scanner_adapter import WindowsCaptureInputAdapter

        adapter = WindowsCaptureInputAdapter()
        adapter._libraries = lambda: (self.raw, None)
        adapter._guard = self.guard
        size = (1280, 720)
        adapter._client = lambda *_: size
        adapter._checked_hwnd = self.adapter._checked_hwnd
        adapter._modifiers_clear = self.adapter._modifiers_clear
        adapter._capture_frame = lambda *args, **kwargs: Image.new('RGB', size, 'white')
        adapter._background_key_frame_diff = lambda *_: 1.0
        with Image.new('RGB', size, 'white') as reference:
            self.authority.remember(reference)
        self.target['student_scan_mode'] = 'full'
        self.raw.foreground = 1
        self.raw.MapVirtualKeyW = lambda vk, mode: {0x25: 0x4b, 0x27: 0x4d}[vk]
        deliveries = []
        captures = []

        def capture(*args, **kwargs):
            captures.append(self.raw.foreground)
            if change_at == 'capture' and len(captures) == 1:
                self.raw.foreground = 2
            return Image.new('RGB', size, 'white')

        def post(hwnd, message, vk, flags):
            self.assertEqual((1, {'left': 0x25, 'right': 0x27}[direction]), (hwnd, vk))
            deliveries.append((message, self.raw.foreground))
            if change_at == 'down' and message == adapter.WM_KEYDOWN:
                self.raw.foreground = 2
            return True

        self.raw.PostMessageW = post
        adapter.capture = capture
        adapter._foreground = Mock(side_effect=lambda *_: setattr(self.raw, 'foreground', 1) or True)
        self.assertTrue(adapter.press_key(self.target, direction))
        return deliveries, captures, adapter._foreground.call_count

    def test_arrows_recheck_focus_after_baseline_capture_before_posting(self):
        for direction in ('left', 'right'):
            with self.subTest(direction=direction):
                deliveries, captures, recovered = self.run_arrow_during_focus_change(direction, 'capture')
                self.assertEqual([(0x100, 1), (0x101, 1)], deliveries)
                self.assertEqual([1, 1], captures)
                self.assertEqual(1, recovered)

    def test_focus_change_after_native_arrow_down_only_releases_owned_key(self):
        deliveries, captures, recovered = self.run_arrow_during_focus_change('right', 'down')
        self.assertEqual([(0x100, 1), (0x101, 2)], deliveries)
        self.assertEqual([1], captures)
        self.assertEqual(0, recovered)

    def test_panel_callback_is_not_reentered_on_retry(self):
        self.adapter._foreground = Mock(return_value=False)
        panel = Mock(side_effect=self.scan_step)
        run_transaction(self.adapter, self.target, self.cancel, panel)
        panel.assert_called_once_with()

    def test_outside_typing_never_takes_focus_until_three_seconds(self):
        idle = iter([0, 1, 2.999, 3, 3, 3, 3, 3])
        activity = []
        def sample():
            activity.append(next(idle, 4))
            return activity[-1]
        self.guard.desktop_idle_seconds = sample
        self.on_pause = lambda: None
        def foreground(*_):
            self.assertGreaterEqual(activity[-1], 3)
            self.raw.foreground = 1
            return True
        self.adapter._foreground = Mock(side_effect=foreground)
        self.scan_step()
        self.adapter._foreground.assert_called_once()
        self.assertEqual([('paused', FOCUS), ('resumed', RESTORED)], self.events)

    def test_minimized_before_new_call_is_restored_without_manual_input(self):
        self.adapter._hwnd = lambda _: 1
        self.authority.call = SimpleNamespace(geometry=(100, 100, 0, 0))
        minimized = [True]
        def checked(_):
            if minimized[0]:
                raise ScannerError('target_minimized', 'fixture')
            return 1
        self.adapter._checked_hwnd = checked
        self.adapter.diagnose = lambda _: {'status': 'minimized' if minimized[0] else 'ready'}
        def restore(_):
            minimized[0] = False
        self.adapter.restore_minimized = Mock(side_effect=restore)
        self.scan_step()
        self.adapter.restore_minimized.assert_called_once()
        self.assertEqual([('paused','target_minimized'), ('resumed',RESTORED)], self.events)

    def test_manual_pause_cannot_become_auto_if_resume_while_minimized(self):
        self.control.state, self.control.reason = 'paused', 'user'
        self.assertFalse(self.control.resume(False)['accepted'])
        self.assertEqual('user', self.control.reason)
        self.assertFalse(self.control.resume(True, automatic=True)['accepted'])

    def test_animation_on_same_verified_panel_allows_fresh_read(self):
        self.raw.foreground = 1
        self.authority.classify = lambda _: 'basic'
        self.adapter._capture_frame = lambda *a, **kw: Image.new('RGB', (100, 100), 'grey')
        self.control.input_detected.set()
        def capture(adapter, target):
            return Image.new('RGB', (100, 100), 'grey')
        with self.native.execute(self.target, capture, (), {}, physical=False):
            pass
        self.assertEqual([('paused', 'game_input_detected'), ('resumed', 'game_input_idle')], self.events)

    def test_denied_foreground_is_retried_by_scanner_while_waiting(self):
        requests = []
        self.on_pause = lambda: None
        def foreground(*_):
            requests.append(True)
            if len(requests) == 4:
                self.raw.foreground = 1
                return True
            return False
        self.adapter._foreground = foreground
        self.scan_step()
        self.assertEqual(4, len(requests))
        self.assertEqual([('paused', FOCUS), ('resumed', RESTORED)], self.events)

    def test_minimized_after_key_delivery_releases_once_and_does_not_replay(self):
        self.raw.foreground = 1
        self.target['student_scan_mode'] = 'full'
        minimized = False
        def restore(_):
            nonlocal minimized
            minimized = False
        self.adapter.restore_minimized = Mock(side_effect=restore)
        self.adapter.diagnose = lambda _: {'status':'minimized' if minimized else 'ready'}
        def press_key(adapter, target):
            nonlocal minimized
            proxy, _ = self.native.libraries(adapter._libraries())
            proxy.PostMessageW(1, 0x100, 0x27, 1)
            minimized = True
            raise ScannerError('target_minimized', 'fixture')
        self.assertTrue(self.native.execute(self.target, press_key, (), {}, physical=True))
        self.assertEqual([('post', 0x100), ('post', 0x101)], self.raw.calls)
        self.assertEqual([('paused','target_minimized'), ('resumed',RESTORED)], self.events)

    def test_changed_physical_destination_blocks_stale_click(self):
        self.authority.classify = lambda _: 'basic'
        self.adapter._capture_frame = lambda *a,**kw: Image.new('RGB', (100, 100), 'black')
        self.adapter._foreground = lambda *_: setattr(self.raw,'foreground',1) or True
        def click(*_):
            self.fail('stale click delivered')
        with self.assertRaises(ScannerError) as err:
            self.native.execute(self.target, click, (.5,.5), {}, physical=True)
        self.assertEqual('input_transition_unverified', err.exception.code)

    def test_last_input_clock_wrap_and_unknown_clock(self):
        from core.user_input_guard import UserInputGuard
        def stamp(info):
            info._obj.dwTime = 0xfffffff0
            return True
        with patch('core.user_input_guard.ctypes.windll') as native:
            native.user32.GetLastInputInfo.side_effect = stamp
            native.kernel32.GetTickCount.return_value = 2984
            self.assertEqual(3, UserInputGuard.desktop_idle_seconds())
            native.kernel32.GetTickCount.return_value = 0xffffff00
            self.assertEqual(0, UserInputGuard.desktop_idle_seconds())
            native.user32.GetLastInputInfo.side_effect = None
            native.user32.GetLastInputInfo.return_value = False
            with self.assertRaises(ScannerError):
                UserInputGuard.desktop_idle_seconds()
