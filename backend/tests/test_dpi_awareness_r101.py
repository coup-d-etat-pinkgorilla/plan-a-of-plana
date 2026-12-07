"""R-101: the backend and its capture worker are per-monitor DPI aware (V2) process-wide.

CM 2026-12-04 00:50. A scripted desktop models Windows' DPI virtualization at 200 % (DPI 192):
a DPI-aware 1280 x 720 game client seen from a DPI-unaware caller reads as 640 x 360 and its
coordinates are halved. After enable() the same adapter code measures, captures, clicks,
scrolls and drags in physical pixels. No native call is made and the test process's own
DPI awareness is never changed.

CM 2026-12-04 19:15: a scan starts only when the game window's DPI is 96 (100 %); 120, 144 and
192 are refused with `unsupported_display_scale` at the start check, before any input. Other
scales come after 1.0 (R-106).
"""
from __future__ import annotations

import ctypes
import io
import json
from queue import Queue
import struct
from threading import Event
from time import monotonic
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image

from core import dpi_awareness
from core.scanner_session import ScannerError, ScannerSessionService
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from input_guard_stub import patch_input_guard

_GUARD = patch_input_guard()


def setUpModule():
    _GUARD.start()


def tearDownModule():
    _GUARD.stop()


HWND = 0x4242
OTHER = 0x9999
TARGET = {'target_id': 'hwnd:4242'}
ORIGIN = (300, 200)        # physical client origin on the desktop
CLIENT = (1280, 720)       # physical client size of the DPI-aware game
DESKTOP = (2560, 1440)     # physical virtual desktop
WM_LBUTTONDOWN, WM_MOUSEWHEEL = 0x0201, 0x020A


def norm(handle):
    raw = handle.value if isinstance(handle, ctypes.c_void_p) else handle
    return ctypes.c_void_p(raw).value


class Native:
    """Callable that accepts ctypes signature assignments like a WinDLL function."""
    def __init__(self, callback):
        self.callback = callback

    def __call__(self, *args):
        return self.callback(*args)


class ScaledDesktop:
    """One DPI-aware game window on a monitor at `scale` (DPI 96 * scale)."""
    def __init__(self, *, scale=2, dpi=192):
        self.scale, self.dpi = scale, dpi
        self.process = norm(-1)          # python.exe declares no DPI awareness
        self.process_set = False
        self.thread = None
        self.foreground = HWND
        self.cursor = None               # always physical
        self.sent, self.posted, self.bitmaps, self.process_calls = [], [], [], []
        user = dict(
            SetProcessDpiAwarenessContext=self.set_process, SetThreadDpiAwarenessContext=self.set_thread,
            GetThreadDpiAwarenessContext=self.context, AreDpiAwarenessContextsEqual=lambda a, b: norm(a) == norm(b),
            IsWindow=lambda h: h == HWND, IsIconic=lambda _h: False, IsWindowVisible=lambda _h: True,
            GetWindowTextLengthW=lambda _h: 12, GetWindowTextW=self.title,
            GetWindowThreadProcessId=self.identity, GetForegroundWindow=lambda: self.foreground,
            BringWindowToTop=lambda _h: True, SetForegroundWindow=lambda _h: True,
            GetClientRect=self.client_rect, GetWindowRect=self.window_rect,
            ClientToScreen=self.client_to_screen, SetCursorPos=self.set_cursor,
            WindowFromPoint=lambda _p: HWND, GetAncestor=lambda h, _flag: h, GetAsyncKeyState=lambda _k: 0,
            SendInput=self.send, PostMessageW=self.post, GetSystemMetrics=self.metric,
            GetDpiForWindow=lambda _h: self.dpi, GetWindowLongW=lambda _h, _i: 0x00C00000,
            GetDC=lambda _h: 0x10, ReleaseDC=lambda _h, _dc: 1, PrintWindow=lambda _h, _dc, _flags: True,
        )
        self.user = SimpleNamespace(**{name: Native(function) for name, function in user.items()})
        gdi = dict(
            CreateCompatibleDC=lambda _dc: 0x20, CreateCompatibleBitmap=self.bitmap,
            SelectObject=lambda _dc, _obj: 0x40, DeleteObject=lambda _obj: True, DeleteDC=lambda _dc: True,
            BitBlt=lambda *_args: True, GetDIBits=lambda _dc, _bitmap, _start, lines, *_rest: lines,
        )
        self.gdi = SimpleNamespace(**{name: Native(function) for name, function in gdi.items()})

    # DPI contexts
    def set_process(self, context):
        self.process_calls.append(norm(context))
        if self.process_set:
            return False
        self.process, self.process_set = norm(context), True
        return True

    def set_thread(self, context):
        previous, self.thread = self.context(), norm(context)
        return previous

    def context(self):
        return self.thread if self.thread is not None else self.process

    def physical(self):
        return self.context() in (norm(-4), norm(-3))

    def caller(self, x, y):
        return (x, y) if self.physical() else (int(x / self.scale), int(y / self.scale))

    # window and input
    def title(self, _hwnd, buffer, _size):
        buffer.value = 'Blue Archive'
        return 12

    @staticmethod
    def identity(_hwnd, pid):
        pid._obj.value = 100
        return 200

    def client_rect(self, _hwnd, rect):
        rect._obj.left = rect._obj.top = 0
        rect._obj.right, rect._obj.bottom = self.caller(*CLIENT)
        return True

    def window_rect(self, _hwnd, rect):
        left, top = self.caller(ORIGIN[0] - 8, ORIGIN[1] - 32)
        right, bottom = self.caller(ORIGIN[0] + CLIENT[0] + 8, ORIGIN[1] + CLIENT[1] + 8)
        rect._obj.left, rect._obj.top, rect._obj.right, rect._obj.bottom = left, top, right, bottom
        return True

    def client_to_screen(self, _hwnd, point):
        x, y = self.caller(*ORIGIN)
        point._obj.x += x
        point._obj.y += y
        return True

    def set_cursor(self, x, y):
        self.cursor = (x, y) if self.physical() else (round(x * self.scale), round(y * self.scale))
        return True

    def send(self, count, events, _size):
        for event in events[:count]:
            self.sent.append((event.type, event.mi.dx, event.mi.dy, event.mi.dwFlags))
        return count

    def post(self, _hwnd, message, wparam, lparam):
        self.posted.append((message, wparam, lparam))
        return True

    def metric(self, index):
        return {76: 0, 77: 0, 78: self.caller(*DESKTOP)[0], 79: self.caller(*DESKTOP)[1]}[index]

    def bitmap(self, _dc, width, height):
        self.bitmaps.append((width, height))
        return 0x30


class EnableTests(unittest.TestCase):
    def test_process_becomes_per_monitor_v2_once(self):
        desktop = ScaledDesktop()
        self.assertEqual('unaware', dpi_awareness.current(desktop.user))
        self.assertEqual('per_monitor_v2', dpi_awareness.enable(desktop.user))
        self.assertEqual([norm(-4)], desktop.process_calls)
        self.assertEqual('per_monitor_v2', dpi_awareness.current(desktop.user))

    def test_a_process_already_set_keeps_and_reports_its_own_awareness(self):
        desktop = ScaledDesktop()
        desktop.process, desktop.process_set = norm(-2), True
        self.assertEqual('system', dpi_awareness.enable(desktop.user))
        self.assertEqual(norm(-2), desktop.process)

    def test_older_windows_fallbacks_and_failures_never_raise(self):
        user = SimpleNamespace(SetProcessDPIAware=Native(lambda: True))
        shcore = SimpleNamespace(SetProcessDpiAwareness=Native(lambda value: 0 if value == 2 else 1))
        self.assertEqual('per_monitor', dpi_awareness.enable(user, shcore))
        self.assertEqual('system', dpi_awareness.enable(user, SimpleNamespace()))
        def broken(*_args):
            raise OSError('scripted failure')
        self.assertEqual('unknown', dpi_awareness.enable(SimpleNamespace(SetProcessDpiAwarenessContext=Native(broken))))
        self.assertEqual('unknown', dpi_awareness.current(SimpleNamespace()))
        with patch.object(dpi_awareness, 'sys', SimpleNamespace(platform='linux')):
            self.assertEqual('not_windows', dpi_awareness.enable())
            self.assertEqual('not_windows', dpi_awareness.current())

    def test_scale_line_is_one_ascii_line(self):
        line = dpi_awareness.scale_line(dpi=144, client=(1280, 720), frame=None, backend='per_monitor_v2', worker=None)
        self.assertEqual('scanner scale: dpi=144 (150%) client=1280x720 frame=none backend=per_monitor_v2 worker=unknown',
                         line)
        line.encode('ascii')
        self.assertEqual(['per_monitor_v2', None, None, None],
                         [dpi_awareness.worker_label(v) for v in ('per_monitor_v2', 'C:\\private', 7, None)])


class StartupOrderTests(unittest.TestCase):
    def test_backend_entry_enables_before_it_reads_any_request(self):
        from core import backend_process
        order = []
        stdio = SimpleNamespace(stdin=Mock(), stdout=Mock(), stderr=io.StringIO())
        stdio.stdin.reconfigure.side_effect = lambda **_kwargs: order.append('stdin')
        with patch.object(backend_process, 'sys', stdio), \
                patch('core.dpi_awareness.enable', side_effect=lambda: order.append('enable') or 'per_monitor_v2'), \
                patch('core.user_state_startup.MigrationStartupProtocol', Mock()), \
                patch('core.stdio_server.serve', side_effect=lambda **_kwargs: order.append('serve')):
            backend_process.main()
        self.assertEqual(['enable', 'stdin', 'serve'], order)

    def test_capture_worker_enables_before_its_adapter_and_reports_it_in_every_header(self):
        from core import windows_capture_worker as worker
        order = []

        class Adapter:
            def __init__(self, *, isolate_capture):
                order.append('adapter')
                self.last_capture_trace = []
                self.calls = 0

            def _capture_direct(self, _target, _cancel, _deadline):
                self.calls += 1
                if self.calls == 2:
                    raise ScannerError('capture_failed', 'scripted')
                return Image.new('RGB', (4, 2))

        line = json.dumps({'title_contains': 'blue archive', 'target': {'target_id': 'hwnd:1'}, 'deadline': 1.0})
        stdio = SimpleNamespace(stdin=SimpleNamespace(buffer=io.BytesIO((line + '\n' + line + '\n').encode())),
                                stdout=SimpleNamespace(buffer=io.BytesIO()))
        with patch.object(worker, 'sys', stdio), \
                patch('core.dpi_awareness.enable', side_effect=lambda: order.append('enable') or 'per_monitor_v2'), \
                patch('core.windows_scanner_adapter.WindowsCaptureInputAdapter', Adapter):
            worker.main()
        self.assertEqual(['enable', 'adapter'], order)
        data = stdio.stdout.buffer.getvalue()
        length = struct.unpack('<I', data[:4])[0]
        first = json.loads(data[4:4 + length])
        self.assertEqual(([4, 2], 'per_monitor_v2'), (first['size'], first['dpi_awareness']))
        rest = data[4 + length + 4 * 2 * 3:]
        second = json.loads(rest[4:4 + struct.unpack('<I', rest[:4])[0]])
        self.assertEqual(('capture_failed', 'per_monitor_v2'), (second['error']['code'], second['dpi_awareness']))

    def test_parent_keeps_only_a_known_worker_label(self):
        from core.windows_capture_worker import CaptureWorker
        for reported, kept in (('per_monitor_v2', 'per_monitor_v2'), ('system', 'system'),
                               ('C:\\private', None), (7, None), (None, None)):
            with self.subTest(reported=reported):
                worker = CaptureWorker()
                worker.process = Mock()
                worker.process.poll.return_value = None
                worker._results = Queue()
                header = {'size': [2, 1], 'trace': []}
                if reported is not None:
                    header['dpi_awareness'] = reported
                worker._results.put((header, bytes(6)))
                frame, _trace = worker.capture({'target_id': 'hwnd:1'}, 'blue archive', Event(), monotonic() + 1)
                frame.close()
                self.assertEqual(kept, worker.dpi_awareness)


class PhysicalPixelTests(unittest.TestCase):
    def adapter(self, desktop):
        patcher = patch.object(WindowsCaptureInputAdapter, '_libraries', return_value=(desktop.user, desktop.gdi))
        patcher.start()
        self.addCleanup(patcher.stop)
        adapter = WindowsCaptureInputAdapter(isolate_capture=False)
        self.addCleanup(adapter.close)
        return adapter

    def test_an_unaware_process_sees_the_window_at_half_size(self):
        desktop = ScaledDesktop()
        adapter = self.adapter(desktop)
        frame = adapter._render(TARGET, 3)
        self.addCleanup(frame.close)
        self.assertEqual((640, 360), frame.size)
        desktop.foreground = OTHER
        adapter.click(TARGET, 0.5, 0.5)
        self.assertEqual((WM_LBUTTONDOWN, 1, (180 << 16) | 320), desktop.posted[0])

    def test_size_check_capture_click_scroll_and_drag_use_physical_pixels(self):
        desktop = ScaledDesktop()
        adapter = self.adapter(desktop)
        self.assertEqual('per_monitor_v2', dpi_awareness.enable(desktop.user))
        # The start check measures the physical 1280 x 720 client, then refuses DPI 192 (CM 12-04 19:15).
        with patch('core.windows_scanner_adapter.target_elevation', return_value='same'), \
                self.assertRaises(ScannerError) as refused:
            adapter.check_scan_resolution(TARGET)
        self.assertEqual(('unsupported_display_scale', dict(dpi=192, scale_percent=200, width=1280, height=720)),
                         (refused.exception.code, refused.exception.details))
        self.assertEqual(CLIENT, adapter.client_size(TARGET))
        frame = adapter._render(TARGET, 3)
        self.addCleanup(frame.close)
        self.assertEqual(CLIENT, frame.size)
        frame_window = adapter._render(TARGET, 2)
        self.addCleanup(frame_window.close)
        self.assertEqual(CLIENT, frame_window.size)
        self.assertEqual([CLIENT, (CLIENT[0] + 16, CLIENT[1] + 40)], desktop.bitmaps)

        adapter.click(TARGET, 0.5, 0.5)
        self.assertEqual(([640, 360], [940, 560]), (adapter.last_input_trace['client'], adapter.last_input_trace['screen']))
        self.assertEqual((940, 560), desktop.cursor)

        adapter.scroll(TARGET, -120)
        self.assertEqual((ORIGIN[0] + round(CLIENT[0] * .78), ORIGIN[1] + round(CLIENT[1] * .55)), desktop.cursor)

        desktop.sent.clear()
        adapter.drag_path(TARGET, [(0.5, 0.8), (0.5, 0.2)], 0)
        self.assertEqual([[940, ORIGIN[1] + 576], [940, ORIGIN[1] + 144]], adapter.last_input_trace['screen_path'])
        self.assertEqual((940, ORIGIN[1] + 576), desktop.cursor)
        moves = [event for event in desktop.sent if event[3] & 0x8000]
        self.assertEqual(1, len(moves))
        x = moves[0][1] * (DESKTOP[0] - 1) / 65535
        y = moves[0][2] * (DESKTOP[1] - 1) / 65535
        self.assertLessEqual(abs(x - 940), 1)
        self.assertLessEqual(abs(y - (ORIGIN[1] + 144)), 1)
        self.assertEqual({'dpi': 192}, adapter.report_context(TARGET))

    def test_posted_inputs_carry_physical_client_and_screen_points(self):
        desktop = ScaledDesktop()
        adapter = self.adapter(desktop)
        dpi_awareness.enable(desktop.user)
        desktop.foreground = OTHER
        adapter.click(TARGET, 0.5, 0.5)
        adapter.scroll(TARGET, -120)
        point = (ORIGIN[0] + round(CLIENT[0] * .78), ORIGIN[1] + round(CLIENT[1] * .55))
        self.assertEqual((WM_LBUTTONDOWN, 1, (360 << 16) | 640), desktop.posted[0])
        self.assertEqual((WM_MOUSEWHEEL, (-120 & 0xFFFF) << 16, (point[1] << 16) | point[0]), desktop.posted[-1])

    def test_dpi_96_passes_and_a_small_window_is_still_refused(self):
        desktop = ScaledDesktop(scale=1, dpi=96)
        adapter = self.adapter(desktop)
        dpi_awareness.enable(desktop.user)
        adapter.check_scan_resolution(TARGET)
        with patch(__name__ + '.CLIENT', (1024, 576)):
            with self.assertRaises(ScannerError) as error:
                adapter.check_scan_resolution(TARGET)
        self.assertEqual(('unsupported_scan_resolution', 1024, 576),
                         (error.exception.code, error.exception.details['width'], error.exception.details['height']))


class DisplayScaleRefusalTests(unittest.TestCase):
    """CM 2026-12-04 19:15: only window DPI 96 starts a scan; the refusal comes before any input."""

    def desktop(self, dpi, *, client=CLIENT):
        desktop = ScaledDesktop(scale=dpi / 96, dpi=dpi)
        desktop.focus = []
        desktop.user.SetForegroundWindow = Native(lambda h: desktop.focus.append(('foreground', h)) or True)
        desktop.user.BringWindowToTop = Native(lambda h: desktop.focus.append(('top', h)) or True)
        dpi_awareness.enable(desktop.user)
        desktop.client = client
        return desktop

    def check(self, desktop, *, elevation='same'):
        with patch.object(WindowsCaptureInputAdapter, '_libraries', return_value=(desktop.user, desktop.gdi)), \
                patch('core.windows_scanner_adapter.target_elevation', return_value=elevation), \
                patch(__name__ + '.CLIENT', desktop.client):
            adapter = WindowsCaptureInputAdapter(isolate_capture=False)
            try:
                adapter.check_scan_resolution(TARGET)
            finally:
                adapter.close()

    def assert_no_input(self, desktop):
        self.assertEqual(([], [], None, [], []),
                         (desktop.sent, desktop.posted, desktop.cursor, desktop.bitmaps, desktop.focus))

    def test_dpi_96_passes_and_120_144_192_are_refused_before_any_input(self):
        for dpi, percent in ((96, 100), (120, 125), (144, 150), (192, 200)):
            with self.subTest(dpi=dpi):
                desktop = self.desktop(dpi)
                if dpi == 96:
                    self.check(desktop)
                else:
                    with self.assertRaises(ScannerError) as refused:
                        self.check(desktop)
                    self.assertEqual('unsupported_display_scale', refused.exception.code)
                    self.assertEqual(dict(dpi=dpi, scale_percent=percent, width=1280, height=720),
                                     refused.exception.details)
                self.assert_no_input(desktop)

    def test_scale_is_reported_before_the_window_size_and_after_the_privilege(self):
        desktop = self.desktop(144, client=(1256, 693))
        with self.assertRaises(ScannerError) as refused:
            self.check(desktop)
        self.assertEqual(('unsupported_display_scale', dict(dpi=144, scale_percent=150, width=1256, height=693)),
                         (refused.exception.code, refused.exception.details))
        with self.assertRaises(ScannerError) as elevated:
            self.check(desktop, elevation='elevated')
        self.assertEqual('target_elevated', elevated.exception.code)
        self.assert_no_input(desktop)

    def test_an_unreadable_window_dpi_never_refuses(self):
        for dpi in (0, None):
            with self.subTest(dpi=dpi):
                desktop = self.desktop(96)
                if dpi is None:
                    del desktop.user.GetDpiForWindow
                else:
                    desktop.user.GetDpiForWindow = Native(lambda _h: 0)
                self.check(desktop)
                desktop.client = (1600, 900)
                with self.assertRaises(ScannerError) as refused:
                    self.check(desktop)
                self.assertEqual('unsupported_scan_resolution', refused.exception.code)
                self.assert_no_input(desktop)

    def test_session_start_refuses_student_item_and_equipment_scans_without_a_new_generation(self):
        desktop = self.desktop(144)
        matcher, preflight = Mock(return_value=[]), Mock()
        with patch.object(WindowsCaptureInputAdapter, '_libraries', return_value=(desktop.user, desktop.gdi)), \
                patch('core.windows_scanner_adapter.target_elevation', return_value='same'):
            adapter = WindowsCaptureInputAdapter(isolate_capture=False)
            self.addCleanup(adapter.close)
            provider = Mock(return_value=[dict(TARGET)])
            provider.check_scan_resolution.side_effect = adapter.check_scan_resolution
            service = ScannerSessionService(repository=Mock(), target_provider=provider, student_matcher=matcher,
                                            inventory_matcher=matcher, inventory_preflight=preflight,
                                            asset_status=lambda: {'ready': True})
            self.addCleanup(service.close)
            previous = service._generation
            for kind, profile in (('student', None), ('inventory', 'presents'), ('inventory', 'equipment')):
                with self.subTest(kind=kind, profile=profile), self.assertRaises(ScannerError) as refused:
                    service.start(kind, TARGET['target_id'], inventory_scan_profile=profile)
                self.assertEqual(('unsupported_display_scale', 150),
                                 (refused.exception.code, refused.exception.details['scale_percent']))
        self.assertEqual((previous, 3), (service._generation, provider.check_scan_resolution.call_count))
        matcher.assert_not_called()
        preflight.assert_not_called()
        self.assert_no_input(desktop)


if __name__ == '__main__':
    unittest.main()
