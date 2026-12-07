"""R-101: the backend and its capture worker are per-monitor DPI aware (V2) process-wide.

CM 2026-12-04 00:50. At a Windows scale other than 100 % a DPI-unaware process sees the
DPI-aware game window through Windows' coordinate virtualization: at 200 % a 1280 x 720
client reads as 640 x 360, so captures, clicks, scrolls and drags all missed (an external
tester's first student-list check failed at DPI 192). The backend shows no window, so
process-wide awareness loses nothing and leaves one coordinate space: client sizes,
captured frames, cursor and screen points, posted client coordinates and the low-level
input hook (whose points Windows always reports per-monitor aware) are physical pixels at
every scale.
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes
import sys

PER_MONITOR_AWARE_V2 = -4
PER_MONITOR_AWARE = -3
SYSTEM_AWARE = -2
UNAWARE = -1
UNAWARE_GDI_SCALED = -5
PROCESS_PER_MONITOR_DPI_AWARE = 2

_CONTEXTS = (
    (PER_MONITOR_AWARE_V2, 'per_monitor_v2'), (PER_MONITOR_AWARE, 'per_monitor'),
    (SYSTEM_AWARE, 'system'), (UNAWARE, 'unaware'), (UNAWARE_GDI_SCALED, 'unaware_gdi_scaled'),
)
LABELS = frozenset(label for _, label in _CONTEXTS) | {'unknown', 'not_windows'}


def _native(name):
    return ctypes.WinDLL(name, use_last_error=True)


def current(user32=None) -> str:
    """The calling thread's actual awareness; a thread override wins over the process value."""
    if user32 is None:
        if sys.platform != 'win32':
            return 'not_windows'
        try:
            user32 = _native('user32')
        except OSError:
            return 'unknown'
    try:
        getter = user32.GetThreadDpiAwarenessContext
        equal = user32.AreDpiAwarenessContextsEqual
        getter.restype, getter.argtypes = ctypes.c_void_p, []
        equal.restype, equal.argtypes = wintypes.BOOL, [ctypes.c_void_p, ctypes.c_void_p]
        context = getter()
        for value, label in _CONTEXTS:
            if equal(context, ctypes.c_void_p(value)):
                return label
    except (AttributeError, OSError, TypeError, ValueError):
        pass
    return 'unknown'


def enable(user32=None, shcore=None) -> str:
    """Make this process per-monitor DPI aware (V2) before any window geometry is read.

    Older Windows falls back to per-monitor V1 (8.1) and then system awareness. A process
    whose awareness was already set keeps it. Returns what the process actually has, and
    never raises: an unknown state is reported, not fatal to the start.
    """
    if user32 is None and sys.platform != 'win32':
        return 'not_windows'
    state = 'unknown'
    try:
        user32 = user32 if user32 is not None else _native('user32')
        setter = getattr(user32, 'SetProcessDpiAwarenessContext', None)
        if setter is not None:
            setter.restype, setter.argtypes = wintypes.BOOL, [ctypes.c_void_p]
            setter(ctypes.c_void_p(PER_MONITOR_AWARE_V2))
            state = current(user32)
        else:
            try:
                shcore = shcore if shcore is not None else _native('shcore')
                awareness = shcore.SetProcessDpiAwareness
                awareness.restype, awareness.argtypes = ctypes.c_long, [ctypes.c_int]
                if awareness(PROCESS_PER_MONITOR_DPI_AWARE) == 0:
                    state = 'per_monitor'
            except (AttributeError, OSError):
                fallback = getattr(user32, 'SetProcessDPIAware', None)
                if fallback is not None:
                    fallback.restype, fallback.argtypes = wintypes.BOOL, []
                    if fallback():
                        state = 'system'
            if state == 'unknown':
                state = current(user32)
    except (AttributeError, OSError, TypeError, ValueError):
        state = 'unknown'
    return state


def worker_label(value) -> str | None:
    """A capture worker's reported awareness, kept only when it is a known label."""
    return value if isinstance(value, str) and value in LABELS else None


def scale_line(*, dpi: int, client, frame, backend, worker) -> str:
    """The one diagnostic line for a scan at a window DPI other than 96 (ASCII only)."""
    def size(value):
        return '%dx%d' % tuple(value) if value is not None else 'none'
    return ('scanner scale: dpi=%d (%d%%) client=%s frame=%s backend=%s worker=%s'
            % (dpi, round(dpi * 100 / 96), size(client), size(frame), backend or 'unknown', worker or 'unknown'))
