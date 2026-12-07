"""EV 6 · 7 (CM 2026-12-04 14:00): only the game's window is a target; a game started as
administrator is refused at scan start, because Windows drops input to it without an error.

Synthetic native fakes only (no real window, process or token is touched)."""
from __future__ import annotations

import ctypes
from ctypes import wintypes
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from core.scanner_session import ScannerError, ScannerSessionService
from core.scanner_target_metadata import (
    PROCESS_QUERY_LIMITED_INFORMATION, TOKEN_INTEGRITY_LEVEL, TOKEN_QUERY, _TOKEN_MANDATORY_LABEL,
    configure_privilege_libraries, not_the_game, target_elevation,
)
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from test_scanner_target_metadata_fb4 import FakeWindows, HANDLE, HWND, IDENTITY

MEDIUM, HIGH = 0x2000, 0x3000
OWN_PROCESS, OWN_TOKEN, GAME_TOKEN = 0x7001, 0x7002, 0x7003
SIDS = {OWN_TOKEN: 0x8001, GAME_TOKEN: 0x8002}


class FakePrivilege(FakeWindows):
    """FakeWindows plus GetCurrentProcess / OpenProcessToken / GetTokenInformation / SID reads."""

    def __init__(self, *, own=MEDIUM, game=MEDIUM):
        super().__init__()
        self.levels = {SIDS[OWN_TOKEN]: own, SIDS[GAME_TOKEN]: game}
        self.open_error = 5
        self.own_token_ok = self.game_token_ok = True
        self.token_error = 5
        self.after_token = lambda: None
        self.kernel.GetCurrentProcess = lambda: OWN_PROCESS
        self.advapi = SimpleNamespace(OpenProcessToken=self.open_token, GetTokenInformation=self.token_information,
                                      GetSidSubAuthorityCount=self.sub_count, GetSidSubAuthority=self.sub_authority)

    def open(self, access, inherit, pid):
        self.open_calls.append((access, inherit, pid))
        if self.process_ok:
            return HANDLE
        ctypes.set_last_error(self.open_error)
        return None

    def open_token(self, process, access, token):
        self.assert_token_access = access
        ok = self.own_token_ok if process == OWN_PROCESS else self.game_token_ok
        if not ok:
            ctypes.set_last_error(self.token_error)
            return False
        token._obj.value = OWN_TOKEN if process == OWN_PROCESS else GAME_TOKEN
        self.after_token()
        return True

    def token_information(self, token, kind, buffer, size, needed):
        self.assert_kind = kind
        if buffer is None:
            needed._obj.value = ctypes.sizeof(_TOKEN_MANDATORY_LABEL) + 16
            return False
        label = _TOKEN_MANDATORY_LABEL.from_buffer(buffer)
        label.Label.Sid = SIDS[token]
        return True

    def sub_count(self, _sid):
        return ctypes.pointer(ctypes.c_ubyte(1))

    def sub_authority(self, sid, index):
        self.assert_index = index
        return ctypes.pointer(wintypes.DWORD(self.levels[sid]))

    def elevation(self, expected=IDENTITY):
        return target_elevation(HWND, expected_identity=expected, libraries=(self.user, self.kernel, self.advapi))


class NotTheGameTests(unittest.TestCase):
    def verdict(self, native, expected=IDENTITY):
        return not_the_game(HWND, expected_identity=expected, libraries=(native.user, native.kernel))

    def test_only_a_positive_other_class_or_executable_excludes(self):
        native = FakeWindows()
        self.assertFalse(self.verdict(native))
        self.assertEqual([HANDLE], native.closed)
        native = FakeWindows()
        native.class_name = 'Chrome_WidgetWin_1'
        self.assertTrue(self.verdict(native))
        self.assertEqual([], native.open_calls)
        native = FakeWindows()
        native.path = 'C:\\Tools\\Viewer\\BlueArchiveViewer.exe'
        self.assertTrue(self.verdict(native))
        self.assertEqual([HANDLE], native.closed)

    def test_unreadable_or_changed_windows_stay_listed(self):
        for flag, value in (('process_ok', False), ('name_ok', False), ('name_error', True)):
            native = FakeWindows()
            native.path = 'C:\\Other.exe'
            setattr(native, flag, value)
            with self.subTest(flag=flag):
                self.assertFalse(self.verdict(native))
        native = FakeWindows()
        native.path = 'C:\\Other.exe'
        native.after_name = lambda: setattr(native, 'pid', 999)
        self.assertFalse(self.verdict(native))
        self.assertFalse(self.verdict(FakeWindows(), expected=None))
        self.assertFalse(self.verdict(FakeWindows(), expected=(1, 2)))
        with patch('core.scanner_target_metadata._libraries', return_value=None):
            self.assertFalse(not_the_game(HWND, expected_identity=IDENTITY))

    def test_adapter_lists_the_game_and_unknowns_but_not_other_windows(self):
        callback_factory = getattr(ctypes, 'WINFUNCTYPE', ctypes.CFUNCTYPE)
        for class_name, path, process_ok, listed in (
                ('UnityWndClass', 'C:\\Games\\BlueArchive.exe', True, True),
                ('Chrome_WidgetWin_1', 'C:\\Browser\\browser.exe', True, False),
                ('UnityWndClass', 'C:\\Games\\SomeOtherGame.exe', True, False),
                ('UnityWndClass', 'C:\\Games\\SomeOtherGame.exe', False, True)):
            native = FakeWindows()
            native.class_name, native.path, native.process_ok = class_name, path, process_ok
            native.title = 'Blue Archive - Video'
            adapter = WindowsCaptureInputAdapter()
            self.addCleanup(adapter.close)
            with self.subTest(class_name=class_name, path=path, process_ok=process_ok), \
                    patch.object(adapter, '_libraries', return_value=(native.user, None)), \
                    patch('core.scanner_target_metadata._libraries', return_value=(native.user, native.kernel)), \
                    patch.object(ctypes, 'WINFUNCTYPE', callback_factory, create=True), \
                    patch.object(ctypes, 'set_last_error', create=True), \
                    patch.object(ctypes, 'get_last_error', return_value=0, create=True):
                self.assertEqual(listed, len(adapter()) == 1)


class ElevationTests(unittest.TestCase):
    def test_levels_compare_when_both_tokens_read(self):
        for own, game, expected in ((MEDIUM, MEDIUM, 'same'), (MEDIUM, HIGH, 'elevated'),
                                    (HIGH, HIGH, 'same'), (HIGH, MEDIUM, 'same')):
            native = FakePrivilege(own=own, game=game)
            with self.subTest(own=own, game=game):
                self.assertEqual(expected, native.elevation())
                self.assertEqual([(PROCESS_QUERY_LIMITED_INFORMATION, False, IDENTITY[0])], native.open_calls)
                self.assertEqual([OWN_TOKEN, GAME_TOKEN, HANDLE], native.closed)
                self.assertEqual((TOKEN_QUERY, TOKEN_INTEGRITY_LEVEL, 0),
                                 (native.assert_token_access, native.assert_kind, native.assert_index))

    def test_a_refused_limited_open_means_elevated_only_for_a_non_administrator(self):
        for own, error, expected in ((MEDIUM, 5, 'elevated'), (HIGH, 5, 'unknown'), (MEDIUM, 87, 'unknown')):
            native = FakePrivilege(own=own)
            native.process_ok, native.open_error = False, error
            with self.subTest(own=own, error=error):
                self.assertEqual(expected, native.elevation())
                self.assertEqual([OWN_TOKEN], native.closed)

    def test_hidden_tokens_identity_changes_and_missing_libraries_never_refuse(self):
        native = FakePrivilege(game=HIGH)
        native.game_token_ok = False
        self.assertEqual('unknown', native.elevation())
        self.assertEqual([OWN_TOKEN, HANDLE], native.closed)
        native = FakePrivilege(game=HIGH)
        native.own_token_ok = False
        self.assertEqual('unknown', native.elevation())
        self.assertEqual([], native.open_calls)
        native = FakePrivilege(game=HIGH)
        native.after_token = lambda: setattr(native, 'pid', 999) if native.levels else None
        self.assertEqual('unknown', native.elevation())
        native = FakePrivilege(game=HIGH)
        self.assertEqual('unknown', native.elevation(expected=None))
        self.assertEqual('unknown', native.elevation(expected=(1, 2)))
        self.assertEqual([], native.open_calls)
        native.advapi.GetSidSubAuthority = Mock(side_effect=OSError('scripted'))
        self.assertEqual('unknown', native.elevation())
        with patch('core.scanner_target_metadata._privilege_libraries', return_value=None):
            self.assertEqual('unknown', target_elevation(HWND, expected_identity=IDENTITY))

    def test_real_signatures_are_pointer_safe(self):
        kernel = SimpleNamespace(GetCurrentProcess=Mock())
        advapi = SimpleNamespace(**{name: Mock() for name in (
            'OpenProcessToken', 'GetTokenInformation', 'GetSidSubAuthorityCount', 'GetSidSubAuthority')})
        configure_privilege_libraries(kernel, advapi)
        self.assertIs(ctypes.c_void_p, kernel.GetCurrentProcess.restype)
        self.assertIs(ctypes.c_void_p, advapi.OpenProcessToken.argtypes[0])
        self.assertIs(ctypes.c_void_p, advapi.OpenProcessToken.argtypes[2]._type_)
        self.assertIs(ctypes.c_void_p, advapi.GetTokenInformation.argtypes[0])
        self.assertIs(wintypes.DWORD, advapi.GetSidSubAuthority.restype._type_)


class StartRefusalTests(unittest.TestCase):
    TARGET = {'target_id': 'hwnd:1', '_window_identity': IDENTITY}

    def adapter(self):
        adapter = WindowsCaptureInputAdapter(isolate_capture=False)
        self.addCleanup(adapter.close)
        return adapter

    def test_elevated_game_is_refused_before_the_size_check(self):
        adapter = self.adapter()
        with patch('core.windows_scanner_adapter.target_elevation', return_value='elevated') as elevation, \
                patch.object(adapter, '_libraries', return_value=(Mock(), None)), \
                patch.object(adapter, 'client_size') as size:
            with self.assertRaises(ScannerError) as refused:
                adapter.check_scan_resolution(self.TARGET)
        self.assertEqual('target_elevated', refused.exception.code)
        size.assert_not_called()
        self.assertEqual(((1,), {'expected_identity': IDENTITY}), elevation.call_args)

    def test_same_unknown_or_a_failing_check_go_on_to_the_size_check(self):
        for outcome in ('same', 'unknown', OSError('scripted')):
            adapter = self.adapter()
            effect = {'side_effect': outcome} if isinstance(outcome, Exception) else {'return_value': outcome}
            with self.subTest(outcome=outcome), \
                    patch('core.windows_scanner_adapter.target_elevation', **effect), \
                    patch.object(adapter, '_libraries', return_value=(Mock(), None)), \
                    patch.object(adapter, 'client_size', return_value=(1600, 900)), \
                    patch.object(adapter, '_fullscreen', return_value=False):
                with self.assertRaises(ScannerError) as refused:
                    adapter.check_scan_resolution(self.TARGET)
                self.assertEqual('unsupported_scan_resolution', refused.exception.code)

    def test_session_start_reports_target_elevated_without_a_new_generation(self):
        win = Mock()
        win._check_input_privilege.side_effect = lambda t: WindowsCaptureInputAdapter._check_input_privilege(win, t)
        win._hwnd.side_effect = WindowsCaptureInputAdapter._hwnd
        win._identities = {}
        win._libraries.return_value = (Mock(), None)
        provider = Mock(return_value=[{'target_id': 'hwnd:1', '_window_identity': IDENTITY}])
        provider.check_scan_resolution.side_effect = lambda t: WindowsCaptureInputAdapter.check_scan_resolution(win, t)
        matcher = Mock(return_value=[])
        service = ScannerSessionService(repository=Mock(), target_provider=provider, student_matcher=matcher,
                                        inventory_matcher=matcher, asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        previous = service._generation
        with patch('core.windows_scanner_adapter.target_elevation', return_value='elevated'):
            for kind in ('student', 'inventory'):
                with self.subTest(kind=kind), self.assertRaises(ScannerError) as refused:
                    service.start(kind, 'hwnd:1')
                self.assertEqual('target_elevated', refused.exception.code)
        self.assertEqual(previous, service._generation)
        matcher.assert_not_called()
        win.client_size.assert_not_called()


if __name__ == '__main__':
    unittest.main()
