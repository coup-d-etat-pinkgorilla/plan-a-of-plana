"""SF1a-2: real adapter click/diagnosis; only OS and input guard are synthetic."""
from ctypes import sizeof
from threading import Event, RLock, Thread
import unittest
from unittest.mock import patch

from core.cooperative_input import InputSections
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerError
from core.windows_scanner_adapter import WindowsCaptureInputAdapter, _INPUT, _MOUSEINPUT
from test_cooperative_native import Raw, Guard


class DecisionRaw(Raw):
    def __init__(self):
        super().__init__()
        self.after_cursor = lambda: None

    def IsWindow(self, hwnd): return True
    def IsWindowVisible(self, hwnd): return True
    def IsIconic(self, hwnd): return False
    def GetWindowTextLengthW(self, hwnd): return len('Blue Archive')
    def GetWindowTextW(self, hwnd, buffer, size):
        buffer.value = 'Blue Archive'
        return len(buffer.value)
    def GetWindowThreadProcessId(self, hwnd, pid):
        pid._obj.value = hwnd
        return hwnd
    def GetClassNameW(self, hwnd, buffer, size):
        buffer.value = 'UnityWndClass' if hwnd == 1 else 'FLUTTER_RUNNER_WIN32_WINDOW'
        return len(buffer.value)
    def GetClientRect(self, hwnd, rect):
        rect._obj.right = rect._obj.bottom = 100
        return True
    def GetAsyncKeyState(self, key): return 0
    def SetCursorPos(self, *args):
        result = super().SetCursorPos(*args)
        self.after_cursor()
        return result


class DirectAdapterPauseTests(unittest.TestCase):
    def setUp(self):
        self.raw = DecisionRaw()
        self.adapter = WindowsCaptureInputAdapter()
        self.adapter._libraries = lambda: (self.raw, None)
        self.guard = Guard()
        self.guard.start = lambda: True
        self.adapter._guard = self.guard
        with patch('core.planner_identity.native_launcher_identity', return_value=None):
            self.router = self.adapter._cooperative()
        self.cancel, self.required, self.paused = Event(), Event(), Event()
        self.events, self.results = [], []
        lock = RLock()
        def emit(kind, payload):
            self.events.append((kind, payload, list(self.raw.calls)))
            if kind == 'input_section_required': self.required.set()
            if kind == 'paused': self.paused.set()
        self.control = ScannerPauseControl(lock, self.cancel, emit, cooperative=True)
        self.sections = InputSections(emit, self.control.pause, lock=lock, cancel=self.cancel)
        self.target = dict(target_id='hwnd:1', _scanner_input_sections=self.sections,
                           _scanner_cancel=self.cancel, _scanner_control=self.control)
        self.thread = None

    def tearDown(self):
        self.cancel.set(); self.sections.cancel(); self.control.wake()
        if self.thread:
            self.thread.join(2)
            self.assertFalse(self.thread.is_alive())

    def start(self, kind, *, existing=None, held=False, release_failed=False, transform=None,
              pending_input=False, other_error=False, passive=False):
        capture = self.adapter._input_failure
        if transform:
            def alter(*args, **kwargs):
                return transform(capture(*args, **kwargs))
            self.adapter._input_failure = alter
        def mutate():
            if existing: self.control.pause(existing)
            if pending_input: self.control.input_detected.set()
            if release_failed: self.raw.results = [0, 0]
            if kind == 'focus': self.raw.foreground = 2
            elif kind == 'occlusion': self.raw.hit = 2
            elif kind == 'geometry': self.raw.origin = (1, 0)
        self.raw.after_cursor = mutate
        def panel_transaction(adapter, target):
            if held:
                proxy = adapter._io_libraries()[0]
                proxy.SendInput(1, (_INPUT*1)(_INPUT(type=0, mi=_MOUSEINPUT(dwFlags=2))), sizeof(_INPUT))
            if other_error:
                # A retained earlier diagnostic must not reclassify an unrelated failure.
                adapter._input_failure(self.raw, target, 1, 'click', 'geometry')
                raise ScannerError('input_failed', 'unrelated failure')
            if passive:
                self.raw.foreground = 2
                adapter._require_input_focus(self.raw, target, 1, 'click')
            else:
                adapter.click(target, .2, .2)
        def run():
            try:
                try:
                    # The ordinary path enters the real decorated adapter method.
                    if not held and not other_error and not passive:
                        self.adapter.click(self.target, .2, .2)
                    else:
                        self.router.execute(self.target, panel_transaction, (), {}, physical=not passive)
                except ScannerError:
                    # Session boundary acknowledges any pending pause before terminal publication.
                    self.control.checkpoint()
                    raise
            except Exception as exc:
                self.results.append(exc)
        self.thread = Thread(target=run)
        self.thread.start()
        if not passive:
            self.assertTrue(self.required.wait(2))
            lease = self.sections.snapshot()['lease_id']
            self.sections.answer(lease, 'approve')
            self.sections.response_queued(lease)

    def check_pause(self, reason, terminal):
        self.assertTrue(self.paused.wait(2), self.results)
        self.assertEqual(reason, self.control.reason)
        event = next(e for e in self.events if e[0] == 'paused')
        self.assertEqual(reason, event[1]['reason'])
        calls = list(self.raw.calls)
        self.assertTrue(self.thread.is_alive(), 'terminal must wait for explicit resume')
        self.assertTrue(self.control.resume(True)['accepted'])
        self.thread.join(2)
        self.assertFalse(self.thread.is_alive())
        self.assertEqual(terminal, self.results[0].code)
        self.assertEqual(calls, self.raw.calls, 'resume must not replay the failed input')

    def test_real_click_focus_first_pause(self):
        self.start('focus')
        self.check_pause('input_focus_changed', 'input_focus_changed')
        self.assertEqual('focus', self.results[0].details['input_failure']['stage'])

    def test_real_click_occlusion_first_pause(self):
        self.start('occlusion')
        self.check_pause('input_focus_changed', 'input_focus_changed')
        self.assertEqual('occlusion', self.results[0].details['input_failure']['stage'])

    def test_real_click_geometry_first_pause(self):
        self.start('geometry')
        self.check_pause('input_geometry_changed', 'input_geometry_changed')
        self.assertEqual('geometry', self.results[0].details['input_failure']['stage'])

    def test_owned_release_precedes_first_pause(self):
        self.start('focus', held=True)
        self.check_pause('input_focus_changed', 'input_focus_changed')
        event = next(e for e in self.events if e[0] == 'paused')
        self.assertEqual(('send', [4]), event[2][-1])

    def test_existing_user_reason_wins(self):
        self.start('focus', existing='user')
        self.check_pause('user', 'input_focus_changed')

    def test_existing_input_reason_wins(self):
        self.start('focus', existing='input_detected')
        self.check_pause('input_detected', 'input_focus_changed')

    def test_detected_input_wins_before_new_reason(self):
        self.start('focus', pending_input=True)
        self.check_pause('input_detected', 'input_focus_changed')

    def test_bad_diagnostic_does_not_guess(self):
        def invalid(exc):
            exc.details['input_failure']['unexpected'] = True
            return exc
        self.start('focus', transform=invalid)
        self.check_pause('input_detected', 'input_focus_changed')

    def test_code_stage_mismatch_does_not_guess(self):
        def mismatch(exc):
            exc.details['input_failure']['stage'] = 'geometry'
            return exc
        self.start('focus', transform=mismatch)
        self.check_pause('input_detected', 'input_focus_changed')

    def test_missing_current_diagnostic_does_not_use_retained(self):
        def remove(exc):
            exc.details.pop('input_failure')
            return exc
        self.start('focus', transform=remove)
        self.check_pause('input_detected', 'input_focus_changed')

    def test_unrelated_exception_does_not_use_retained(self):
        self.start('focus', other_error=True)
        self.check_pause('input_detected', 'input_failed')

    def test_cancel_from_direct_error_pause_does_not_replay(self):
        self.start('focus')
        self.assertTrue(self.paused.wait(2))
        self.assertEqual('input_focus_changed', self.control.reason)
        calls = list(self.raw.calls)
        self.cancel.set(); self.sections.cancel(); self.control.wake()
        self.thread.join(2)
        self.assertEqual('cancelled', self.results[0].code)
        self.assertEqual(calls, self.raw.calls)

    def test_release_failure_has_priority_over_direct_error(self):
        self.start('focus', held=True, release_failed=True)
        self.thread.join(2)
        self.assertFalse(self.thread.is_alive())
        self.assertFalse(self.paused.is_set())
        self.assertEqual('input_release_failed', self.results[0].code)
        self.assertEqual(1, self.raw.calls.count(('send', [2])))

    def test_passive_direct_error_has_no_approval_or_replay(self):
        self.start('focus', passive=True)
        self.check_pause('input_focus_changed', 'input_focus_changed')
        self.assertFalse(self.required.is_set())
        self.assertEqual([], self.raw.calls)


if __name__ == '__main__': unittest.main()
