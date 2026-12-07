"""Input-failure metadata captured before cleanup; never exports native identities."""
from copy import deepcopy
import ctypes
from ctypes import wintypes

ACTIONS = frozenset({'click', 'key', 'scroll', 'drag'})
STAGES = frozenset({'focus', 'occlusion', 'geometry'})
CLASSES = frozenset({'unity', 'dialog', 'chromium', 'app_frame', 'shell', 'other', 'unknown'})
CLASS_NAMES = {'UnityWndClass': 'unity', '#32770': 'dialog',
               'Chrome_WidgetWin_0': 'chromium', 'Chrome_WidgetWin_1': 'chromium',
               'ApplicationFrameWindow': 'app_frame', 'Progman': 'shell',
               'WorkerW': 'shell', 'Shell_TrayWnd': 'shell'}


def input_failure(value):
    """Validate an exact bounded shape; callers may drop malformed internal data."""
    if not isinstance(value, dict) or set(value) != {'version', 'action', 'stage', 'target_class', 'foreground', 'hit'}:
        raise ValueError('invalid input failure fields')
    if type(value['version']) is not int or value['version'] not in {1, 2}:
        raise ValueError('invalid input failure version')
    classes = CLASSES | {'planner'} if value['version'] == 2 else CLASSES
    for key, allowed in (('action', ACTIONS), ('stage', STAGES), ('target_class', classes)):
        if not isinstance(value[key], str) or value[key] not in allowed:
            raise ValueError('invalid input failure enum')
    for key in ('foreground', 'hit'):
        row = value[key]
        if row is None:
            continue
        if not isinstance(row, dict) or set(row) != {'same_process', 'same_root', 'window_class'}:
            raise ValueError('invalid window relationship fields')
        if not isinstance(row['window_class'], str) or row['window_class'] not in classes:
            raise ValueError('invalid window class')
        if any(row[k] is not None and type(row[k]) is not bool for k in ('same_process', 'same_root')):
            raise ValueError('invalid window relationship flags')
    return deepcopy(value)


def capture_input_failure(u, hwnd, *, action, stage, foreground=None, hit=None, hit_root=None, planner=None, version=1):
    """Only called at the failed decision. Observation failure must not hide it."""
    def process(window):
        if not window:
            return None
        try:
            pid = wintypes.DWORD()
            thread = u.GetWindowThreadProcessId(window, ctypes.byref(pid))
            return int(pid.value) if thread and pid.value else None
        except (AttributeError, OSError, TypeError, ValueError):
            return None
    def root(window):
        if not window:
            return None
        try:
            result = int(u.GetAncestor(window, 2) or 0)
            return result or None
        except (AttributeError, OSError, TypeError, ValueError):
            return None
    def kind(window):
        if not window:
            return 'unknown'
        try:
            buffer = ctypes.create_unicode_buffer(128)
            count = u.GetClassNameW(window, buffer, len(buffer))
            if count and version == 2 and buffer.value == 'FLUTTER_RUNNER_WIN32_WINDOW' and planner is not None and planner(window):
                return 'planner'
            return CLASS_NAMES.get(buffer.value, 'other') if count else 'unknown'
        except (AttributeError, OSError, TypeError, ValueError):
            return 'unknown'
    pid = process(hwnd)
    target_root = root(hwnd)
    def relation(window, known_root=None):
        if not window:
            return None
        other_pid = process(window)
        other_root = known_root if known_root is not None else root(window)
        return {'same_process': other_pid == pid if other_pid and pid else None,
                'same_root': other_root == target_root if other_root and target_root else None,
                'window_class': kind(window)}
    return input_failure({'version':version, 'action':action, 'stage':stage, 'target_class':kind(hwnd),
                          'foreground':relation(foreground), 'hit':relation(hit, hit_root)})
