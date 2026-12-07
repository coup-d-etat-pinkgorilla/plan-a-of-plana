"""R-87 (CM 12-02 22:00): a full student scan started from the planner on the student list must survive a pause
in its start phase.

Since R-74 a full scan starts on the lobby or the student list and reads it before its first student input. The
resume check (gate 6b/6c) still treated those two screens only as screens the scan had left, so a pause before the
first student input ended the scan with `input_transition_unverified` unless the frame was 99.5% identical. The
planner start makes such a pause likely: the hand that pressed Start is still moving, and focus comes back from the
planner to the game (XB 12-02 21:52: list start from the planner button failed at the first capture with 0 students).

The replay tests drive the product's CooperativeNative, ScannerPauseControl and SessionInput with a fake game window.
"""
from threading import Event, RLock
from types import SimpleNamespace
import unittest

from PIL import Image

from core.cooperative_native import CooperativeNative
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerError
from core.scanner_session_input import AUTO, FOCUS, IDLE, RESTORED, SessionInput
from test_cooperative_native import Guard, Raw

SIZE = (100, 100)
MARK = {'student_list': (10, 200, 10), 'lobby': (200, 10, 10), 'basic': (10, 10, 200)}


def frame(panel, *, block=None, shade=100):
    """A game frame whose top-left pixel names its panel; `block` changes one area (a hover or an animation)."""
    image = Image.new('RGB', SIZE, (128, 128, 128))
    image.putpixel((0, 0), MARK[panel])
    if block is not None:
        image.paste((128 + shade, 128 + shade, 128 + shade), block)
    return image


def classify(image):
    pixel = image.getpixel((0, 0))
    return next((name for name, mark in MARK.items() if mark == pixel), 'unknown')


class _Authority:
    def setUp(self):
        self.control = ScannerPauseControl(RLock(), Event(), lambda *_: None, resume_effect_version=1)
        self.authority = SessionInput(self.control, classify)
        self.control.session_input = self.authority
        self.addCleanup(self.authority.finish)

    def call(self, now, *, read_only, bounds=None, completed=False, action='click'):
        adapter = SimpleNamespace(_capture_frame=lambda *_a, **_k: now.copy())
        return SimpleNamespace(read_only=read_only, adapter=adapter, target={}, cancel=Event(), geometry=SIZE + (0, 0),
                               completed=completed, game_input_sent=False, action=action, input_bounds=bounds)

    def remember(self, image):
        self.authority.remember(image)


class StartScreenCheckTests(_Authority, unittest.TestCase):
    """screen_ready on the start screens, before and after the scan has entered a student."""

    def test_first_observation_on_the_list_settles_without_a_reference(self):
        self.assertTrue(self.authority.screen_ready(self.call(frame('student_list'), read_only=True)))

    def test_list_observation_settles_although_the_frame_changed(self):
        self.remember(frame('student_list'))
        changed = frame('student_list', block=(60, 60, 90, 90))
        self.assertTrue(self.authority.screen_ready(self.call(changed, read_only=True)))

    def test_first_student_press_needs_its_own_surroundings_unchanged(self):
        self.remember(frame('student_list'))
        bounds = (4, 4, 37, 37)  # what _Call.set_input_bounds gives a click at (0.2, 0.2) on 100 x 100
        elsewhere = frame('student_list', block=(60, 60, 90, 90))
        self.assertTrue(self.authority.screen_ready(self.call(elsewhere, read_only=False, bounds=bounds)))
        under = frame('student_list', block=(10, 10, 40, 40))
        with self.assertRaises(ScannerError) as err:
            self.authority.screen_ready(self.call(under, read_only=False, bounds=bounds))
        self.assertEqual(('input_transition_unverified', 'game left the verified scan screen'),
                         (err.exception.code, err.exception.message))

    def test_lobby_press_settles_when_only_the_animation_moved(self):
        self.remember(frame('lobby'))
        animated = frame('lobby', block=(30, 20, 70, 60))
        bounds = (69, 77, 100, 100)  # a press at (0.85, 0.93)
        self.assertTrue(self.authority.screen_ready(self.call(animated, read_only=False, bounds=bounds)))

    def test_list_after_a_delivered_lobby_press_settles(self):
        self.remember(frame('lobby'))
        self.authority.observe_after_delivery = True
        listed = frame('student_list', block=(20, 20, 80, 80))
        self.assertTrue(self.authority.screen_ready(self.call(listed, read_only=False)))

    def test_list_after_a_verified_student_screen_still_means_the_game_left_the_scan(self):
        self.remember(frame('basic'))
        listed = frame('student_list', block=(20, 20, 80, 80))
        for read_only in (True, False):
            with self.subTest(read_only=read_only), self.assertRaises(ScannerError) as err:
                self.authority.screen_ready(self.call(listed, read_only=read_only, bounds=(4, 4, 37, 37)))
            self.assertEqual('input_transition_unverified', err.exception.code)

    def test_an_input_without_any_verified_screen_is_still_refused(self):
        with self.assertRaises(ScannerError) as err:
            self.authority.screen_ready(self.call(frame('student_list'), read_only=False, bounds=(4, 4, 37, 37)))
        self.assertEqual('no pre-pause screen for comparison', err.exception.message)


class PlannerStartReplayTests(unittest.TestCase):
    """The start of a full scan from the list: two reads, then the first student press (as in _roster_gate and
    _capture_identified -> entry recovery), through the product's cooperative session path."""

    def setUp(self):
        self.raw = Raw()
        self.raw.calls = []
        self.guard = Guard()
        self.guard.start = lambda: True
        self.idle = [4.0]
        self.guard.desktop_idle_seconds = lambda: self.idle[0]
        self.cancel = Event()
        self.events = []
        self.screen = [frame('student_list')]
        self.focus_requests = 0

        def foreground(*_):
            self.focus_requests += 1
            self.raw.foreground = 1
            return True

        self.adapter = SimpleNamespace(
            _libraries=lambda: (self.raw, None), _guard=self.guard, _client=lambda *_: SIZE,
            _checked_hwnd=lambda _: 1, _hwnd=lambda _: 1, _modifiers_clear=lambda _: True,
            diagnose=lambda _: {'status': 'ready'}, _capture_frame=lambda *a, **k: self.screen[0].copy(),
            _foreground=foreground)
        self.control = ScannerPauseControl(RLock(), self.cancel, self.emit, resume_effect_version=1)
        self.authority = SessionInput(self.control, classify)
        self.control.session_input = self.authority
        self.addCleanup(self.authority.finish)
        self.target = {'_scanner_cancel': self.cancel, '_scanner_control': self.control,
                       '_scanner_input_sections': self.authority, 'student_scan_mode': 'full'}
        self.native = CooperativeNative(self.adapter)
        self.adapter._cooperative = lambda: self.native
        self.on_pause = lambda: None
        self.pressed = []

    def emit(self, kind, payload):
        self.events.append((kind, payload.get('reason')))
        if kind == 'paused':
            self.on_pause()

    def start_from_the_list(self, after_first_read=None):
        def wait_stable(adapter, target):
            return adapter._capture_frame(target)

        def click(adapter, target, x_ratio, y_ratio):
            self.pressed.append((x_ratio, y_ratio, self.raw.foreground))

        with self.native.execute(self.target, wait_stable, (), {}, physical=False):
            pass  # _roster_gate reads the list
        if after_first_read is not None:
            after_first_read()
        with self.native.execute(self.target, wait_stable, (), {}, physical=False):
            pass  # _capture_identified sees the list, not Basic Info
        self.native.execute(self.target, click, (.2, .2), {}, physical=True)  # entry recovery: first student

    def test_planner_in_front_hand_still_moving_then_game_in_front(self):
        # The planner holds the foreground and the user pressed Start under 3 s ago: the first read pauses
        # (focus), the scanner brings the game forward once the hand lets go, and the list is read from there.
        self.raw.foreground = 2
        self.idle[0] = 1.0
        self.on_pause = lambda: self.idle.__setitem__(0, 4.0)
        self.start_from_the_list()
        self.assertEqual([('paused', FOCUS), ('resumed', RESTORED)], self.events)
        self.assertEqual([(.2, .2, 1)], self.pressed)
        self.assertEqual(1, self.focus_requests)

    def test_hand_moving_over_the_game_after_start_pauses_and_the_scan_goes_on(self):
        # The game is in front (the dock made it so); the hand that pressed Start moves over it after the first
        # read, and the cursor now lights a card: the frame after the pause is no longer identical.
        self.raw.foreground = 1

        def moved():
            self.control.input_detected.set()
            self.screen[0] = frame('student_list', block=(60, 60, 90, 90))

        self.start_from_the_list(after_first_read=moved)
        self.assertEqual([('paused', AUTO), ('resumed', IDLE)], self.events)
        self.assertEqual([(.2, .2, 1)], self.pressed)

    def test_a_list_that_scrolled_while_paused_still_blocks_the_first_press(self):
        self.raw.foreground = 1

        def scrolled_before_press():
            # The pause lands right before the press and the first card is no longer the one that was read.
            self.control.input_detected.set()
            self.screen[0] = frame('student_list', block=(10, 10, 40, 40))

        def wait_stable(adapter, target):
            return adapter._capture_frame(target)

        def click(adapter, target, x_ratio, y_ratio):
            self.pressed.append((x_ratio, y_ratio))

        with self.native.execute(self.target, wait_stable, (), {}, physical=False):
            pass
        scrolled_before_press()
        with self.assertRaises(ScannerError) as err:
            self.native.execute(self.target, click, (.2, .2), {}, physical=True)
        self.assertEqual('input_transition_unverified', err.exception.code)
        self.assertEqual([], self.pressed)


if __name__ == '__main__':
    unittest.main()
