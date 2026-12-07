"""Best-effort, read-only OS metadata for existing scanner target rows.

No capture, input, process memory or server inference. A PID/thread identity
brackets queries so a closed/reused HWND never returns the collected metadata.
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes
from functools import lru_cache
import ntpath
import sys

PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
TOKEN_QUERY = 0x0008
TOKEN_INTEGRITY_LEVEL = 25
ERROR_ACCESS_DENIED = 5
SECURITY_MANDATORY_HIGH_RID = 0x3000
GAME_CLASS = "UnityWndClass"
GAME_EXECUTABLE = "bluearchive.exe"


def configure_libraries(user32, kernel32) -> None:
    """Set pointer-safe signatures before any native call; injectable for tests."""
    handle = ctypes.c_void_p
    specs = {
        "IsWindow": (wintypes.BOOL, [handle]),
        "IsIconic": (wintypes.BOOL, [handle]),
        "IsWindowVisible": (wintypes.BOOL, [handle]),
        "GetWindowThreadProcessId": (wintypes.DWORD, [handle, ctypes.POINTER(wintypes.DWORD)]),
        "GetClientRect": (wintypes.BOOL, [handle, ctypes.POINTER(wintypes.RECT)]),
        "GetClassNameW": (ctypes.c_int, [handle, wintypes.LPWSTR, ctypes.c_int]),
    }
    for name, (result, args) in specs.items():
        function = getattr(user32, name)
        function.restype, function.argtypes = result, args
    # Older Windows can still supply identity metadata without physical sizes.
    setter = getattr(user32, "SetThreadDpiAwarenessContext", None)
    if setter is not None:
        setter.restype, setter.argtypes = handle, [handle]
    dpi_query = getattr(user32, "GetDpiForWindow", None)
    if dpi_query is not None:
        dpi_query.restype, dpi_query.argtypes = wintypes.UINT, [handle]
    for name, result, args in (
        ("OpenProcess", handle, [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]),
        ("QueryFullProcessImageNameW", wintypes.BOOL,
         [handle, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]),
        ("CloseHandle", wintypes.BOOL, [handle]),
    ):
        function = getattr(kernel32, name)
        function.restype, function.argtypes = result, args


@lru_cache(maxsize=1)
def _libraries():
    if sys.platform != "win32":
        return None
    try:
        user32 = ctypes.WinDLL("user32", use_last_error=True)
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        configure_libraries(user32, kernel32)
        return user32, kernel32
    except (OSError, AttributeError):
        return None


def window_identity(user32, hwnd: int) -> tuple[int, int] | None:
    """Read only the owning PID/thread, including minimized windows."""
    try:
        if not user32.IsWindow(hwnd):
            return None
        pid = wintypes.DWORD()
        thread = int(user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid)))
        return (int(pid.value), thread) if pid.value and thread else None
    except Exception:
        return None


def _physical_size(user32, hwnd: int) -> tuple[int | None, int | None]:
    setter = getattr(user32, "SetThreadDpiAwarenessContext", None)
    if setter is None or user32.IsIconic(hwnd):
        return None, None
    old_context = setter(ctypes.c_void_p(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))
    if not old_context:
        return None, None
    size = (None, None)
    restored = False
    try:
        rect = wintypes.RECT()
        if user32.GetClientRect(hwnd, ctypes.byref(rect)):
            width, height = int(rect.right - rect.left), int(rect.bottom - rect.top)
            if width > 0 and height > 0:
                size = width, height
    finally:
        # R-101 (CM 12-04 00:50): the backend and capture worker are per-monitor aware (V2)
        # process-wide from their start (core.dpi_awareness). This thread switch stays so any
        # other caller still reads physical sizes; it restores the thread's own context and
        # never manufactures scaled sizes.
        restored = bool(setter(old_context))
    return size if restored else (None, None)


def _game(user32, kernel32, hwnd: int, pid: int) -> str | None:
    if not user32.IsWindowVisible(hwnd):
        return None
    return "blue_archive" if _game_window(user32, kernel32, hwnd, pid) == "yes" else None


def _game_window(user32, kernel32, hwnd: int, pid: int) -> str:
    """"yes" / "no" / "unknown": the game's window class and executable name, as far as Windows says."""
    class_name = ctypes.create_unicode_buffer(256)
    if not user32.GetClassNameW(hwnd, class_name, len(class_name)):
        return "unknown"
    if class_name.value != GAME_CLASS:
        return "no"
    handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
    if not handle:
        return "unknown"  # e.g. a game started as administrator; the start check names that case
    try:
        # Full path exists only in this transient buffer; never emit/log/store it.
        path = ctypes.create_unicode_buffer(32768)
        length = wintypes.DWORD(len(path))
        if not kernel32.QueryFullProcessImageNameW(handle, 0, path, ctypes.byref(length)):
            return "unknown"
        if not 0 < length.value < len(path):
            return "unknown"
        return "yes" if ntpath.basename(path.value).casefold() == GAME_EXECUTABLE else "no"
    finally:
        kernel32.CloseHandle(handle)


def not_the_game(hwnd: int, *, expected_identity: tuple[int, int] | None, libraries=None) -> bool:
    """EV 6 (CM 12-04 14:00): True only when Windows positively shows a titled window is not the game.

    A window titled "Blue Archive" is listed only if its class is the game's and, when its process
    can be read, its executable is BlueArchive.exe. Anything unreadable stays listed (unknown).
    """
    try:
        native = libraries if libraries is not None else _libraries()
        if native is None:
            return False
        user32, kernel32 = native
        before = window_identity(user32, hwnd)
        if before is None or expected_identity is None or before != tuple(expected_identity):
            return False
        verdict = _game_window(user32, kernel32, hwnd, before[0])
        return verdict == "no" and window_identity(user32, hwnd) == before
    except Exception:
        return False


class _SID_AND_ATTRIBUTES(ctypes.Structure):
    _fields_ = [("Sid", ctypes.c_void_p), ("Attributes", wintypes.DWORD)]


class _TOKEN_MANDATORY_LABEL(ctypes.Structure):
    _fields_ = [("Label", _SID_AND_ATTRIBUTES)]


@lru_cache(maxsize=1)
def _privilege_libraries():
    if sys.platform != "win32":
        return None
    try:
        # Own instances: never reuse (or cache) whatever `_libraries` returns, which tests replace.
        user32 = ctypes.WinDLL("user32", use_last_error=True)
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        advapi32 = ctypes.WinDLL("advapi32", use_last_error=True)
        configure_libraries(user32, kernel32)
        configure_privilege_libraries(kernel32, advapi32)
        return user32, kernel32, advapi32
    except (OSError, AttributeError):
        return None


def configure_privilege_libraries(kernel32, advapi32) -> None:
    handle = ctypes.c_void_p
    kernel32.GetCurrentProcess.restype, kernel32.GetCurrentProcess.argtypes = handle, []
    for name, result, args in (
        ("OpenProcessToken", wintypes.BOOL, [handle, wintypes.DWORD, ctypes.POINTER(handle)]),
        ("GetTokenInformation", wintypes.BOOL,
         [handle, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD)]),
        ("GetSidSubAuthorityCount", ctypes.POINTER(ctypes.c_ubyte), [ctypes.c_void_p]),
        ("GetSidSubAuthority", ctypes.POINTER(wintypes.DWORD), [ctypes.c_void_p, wintypes.DWORD]),
    ):
        function = getattr(advapi32, name)
        function.restype, function.argtypes = result, args


def _integrity(kernel32, advapi32, process) -> tuple[int | None, bool]:
    """(mandatory integrity RID of the process token or None, whether the token was refused)."""
    opened = ctypes.c_void_p()
    if not advapi32.OpenProcessToken(process, TOKEN_QUERY, ctypes.byref(opened)):
        return None, ctypes.get_last_error() == ERROR_ACCESS_DENIED
    token = opened.value
    try:
        needed = wintypes.DWORD()
        advapi32.GetTokenInformation(token, TOKEN_INTEGRITY_LEVEL, None, 0, ctypes.byref(needed))
        if not 0 < needed.value <= 4096:
            return None, False
        buffer = ctypes.create_string_buffer(needed.value)
        if not advapi32.GetTokenInformation(token, TOKEN_INTEGRITY_LEVEL, buffer, needed.value, ctypes.byref(needed)):
            return None, False
        sid = ctypes.cast(buffer, ctypes.POINTER(_TOKEN_MANDATORY_LABEL)).contents.Label.Sid
        count = advapi32.GetSidSubAuthorityCount(sid)
        if not count or not count[0]:
            return None, False
        return int(advapi32.GetSidSubAuthority(sid, count[0] - 1)[0]), False
    finally:
        kernel32.CloseHandle(token)


def target_elevation(hwnd: int, *, expected_identity: tuple[int, int] | None, libraries=None) -> str:
    """EV 7 (CM 12-04 14:00): "elevated" / "same" / "unknown" for the window's process.

    Windows silently drops input sent to a process at a higher integrity level (UIPI), so a game
    started as administrator ignores every scanner click. "elevated" means its level reads higher
    than this process, or this non-administrator process may not even open it for a limited query
    (what an elevated process of the same user refuses). A process that opens but hides its token
    stays "unknown": the scan is never refused on a guess.
    """
    try:
        native = libraries if libraries is not None else _privilege_libraries()
        if native is None:
            return "unknown"
        user32, kernel32, advapi32 = native
        before = window_identity(user32, hwnd)
        if before is None or expected_identity is None or before != tuple(expected_identity):
            return "unknown"
        own, _ = _integrity(kernel32, advapi32, kernel32.GetCurrentProcess())
        if own is None:
            return "unknown"
        handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, before[0])
        if not handle:
            denied = ctypes.get_last_error() == ERROR_ACCESS_DENIED
            verdict = "elevated" if denied and own < SECURITY_MANDATORY_HIGH_RID else "unknown"
        else:
            try:
                level, _ = _integrity(kernel32, advapi32, handle)
            finally:
                kernel32.CloseHandle(handle)
            verdict = "unknown" if level is None else ("elevated" if level > own else "same")
        return verdict if window_identity(user32, hwnd) == before else "unknown"
    except Exception:
        return "unknown"


def target_metadata(hwnd: int, *, expected_identity: tuple[int, int] | None = None,
                    libraries=None) -> dict[str, int | str | None]:
    """Independent optional metadata; failures do not change target status.

    Callers enumerating windows supply the identity sampled before title/status
    queries. Unknown identity means no metadata may be attached to that row.
    """
    empty = {"client_width": None, "client_height": None, "game": None}
    try:
        native = libraries if libraries is not None else _libraries()
        if native is None:
            return empty
        user32, kernel32 = native
        before = window_identity(user32, hwnd)
        if before is None or expected_identity is None or before != expected_identity:
            return empty
        try:
            width, height = _physical_size(user32, hwnd)
        except Exception:
            width, height = None, None
        try:
            game = _game(user32, kernel32, hwnd, before[0])
        except Exception:
            game = None
        dpi_query = getattr(user32, 'GetDpiForWindow', None)
        dpi = None
        if dpi_query is not None:
            try:
                measured = dpi_query(hwnd)
                if type(measured) is int and 48 <= measured <= 960:
                    dpi = measured
            except Exception:
                pass
        # Include the last minimized-state query inside the identity bracket.
        if user32.IsIconic(hwnd):
            width, height = None, None
        if window_identity(user32, hwnd) != before:
            return empty
        result = {"client_width": width, "client_height": height, "game": game}
        if dpi_query is not None:
            result['dpi'] = dpi
        return result
    except Exception:
        return empty
