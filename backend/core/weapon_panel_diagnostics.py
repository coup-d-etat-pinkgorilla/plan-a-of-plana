"""WPD1 bounded weapon observations; never rerun an input or classification."""
from contextlib import contextmanager
from contextvars import ContextVar
from functools import wraps
from math import isfinite
from time import monotonic

ACTIVE = ContextVar('weapon_panel_diagnostic', default=None)
PHASE = ContextVar('weapon_panel_phase', default='open')
INPUT_ROW = ContextVar('weapon_panel_input_row', default=None)
STATES = ('basic', 'level', 'star', 'weapon', 'equipment', 'skill', 'stat', 'unknown')
THRESHOLDS = ('tab.correlation_floor', 'title.score', 'title.margin', 'title.ambiguous', 'tab.score')
LIMIT = 64


def schema(cause):
    from core.recognition_diagnostics import obj, enum, nullable, integer, array, BOOL, SCORE
    signed = dict(type='number', minimum=-1, maximum=1)
    row = obj(phase=enum('open', 'read', 'restore'),
              stage=enum('transaction', 'open_input', 'capture', 'menu_check', 'detail_read', 'restore_input'),
              outcome=enum('returned', 'raised'), methods={**array(enum('send_input', 'post_message'), 2), 'uniqueItems':True},
              state=nullable(enum(*STATES)),
              scores=nullable(obj(**{key: nullable(signed) for key in STATES[:-1]})),
              thresholds=nullable(obj(**{key: nullable(SCORE) for key in THRESHOLDS})),
              error=nullable(cause), foreground=enum(None, 'planner', 'game', 'other', 'none'),
              elapsed_ms=integer(0, 600000))
    return obj(version={'type':'integer', 'const':1}, events=array(row, LIMIT), truncated=BOOL)


def _safe(callback, *args):
    try:
        return callback(*args)
    except Exception:
        return None


def _foreground(port, target):
    # Read-only Win32 calls. No activation, title, raw PID or handle is retained.
    from core.inventory_preparation_diagnostics import _relation
    user, _ = port._io_libraries()
    hwnd = port._hwnd(target)
    foreground = int(user.GetForegroundWindow() or 0)
    if not foreground:
        return 'none'
    if foreground == hwnd:
        return 'game'
    relation = _relation(user, hwnd, foreground, getattr(port, '_planner_identity', None))
    if relation['same_process'] is True or relation['same_root'] is True:
        return 'game'
    if relation['window_class'] == 'planner':
        return 'planner'
    # Unknown APIs/identity must not masquerade as a confirmed foreign owner.
    if relation['same_process'] is None or relation['same_root'] is None:
        return None
    return 'other'


@contextmanager
def collecting(target, kind):
    from core.scan_context import ScanContext
    trace = ScanContext.of(target).recognition_trace
    value = None
    if kind == 'weapon' and trace is not None:
        def begin():
            with trace.lock:
                weapon = trace.current.get('weapon') if trace.current and not trace.expired else None
                if weapon is not None:
                    packet = weapon.setdefault('panel_trace', dict(version=1, events=[], truncated=False))
                    return trace, packet
        value = _safe(begin)
    token = ACTIVE.set(value)
    try:
        yield
    finally:
        ACTIVE.reset(token)


def method(name):
    """Called immediately before an existing native attempt, including rejected calls."""
    row = INPUT_ROW.get()
    if row is not None and name in ('send_input', 'post_message'):
        _safe(lambda: row['methods'].append(name) if name not in row['methods'] else None)


def _number(value, low=-1):
    return float(value) if type(value) in (int, float) and isfinite(value) and low <= value <= 1 else None


def classified(row, recovery):
    """Copy only scores from a classification that actually returned this time."""
    if row is None:
        return
    def copy_scores():
        from core import recognition_thresholds as rt
        row['scores'] = {k:_number(recovery.recognizer.scores.get(k)) for k in STATES[:-1]}
        row['thresholds'] = {k:_number(rt.value('student.panel.' + k), 0) for k in THRESHOLDS}
    _safe(copy_scores)


@contextmanager
def event(stage, port, target, recognizer=None):
    sink = ACTIVE.get()
    if sink is None:
        yield
        return
    started = monotonic()
    row = dict(phase=PHASE.get(), stage=stage, outcome='returned', methods=[], state=None,
               scores=None, thresholds=None, error=None, foreground=None, elapsed_ms=0)
    token = INPUT_ROW.set(row) if stage in ('open_input', 'restore_input') else None
    try:
        yield row
    except BaseException as exc:
        from core.recognition_diagnostics import _cause_entry
        row['outcome'] = 'raised'
        row['error'] = _safe(_cause_entry, exc) or dict(kind='unknown', code='unknown')
        raise
    finally:
        if token is not None:
            INPUT_ROW.reset(token)
        def finish():
            row['elapsed_ms'] = min(600000, max(0, int((monotonic() - started) * 1000)))
            row['foreground'] = _safe(_foreground, port, target)
            if recognizer is not None:
                if stage != 'menu_check' or row['scores'] is not None:
                    row['state'] = recognizer.state if recognizer.state in STATES else 'unknown'
            trace, packet = sink
            with trace.lock:
                if trace.expired:
                    return
                if len(packet['events']) < LIMIT:
                    packet['events'].append(row)
                else:
                    packet['truncated'] = True
        _safe(finish)


def phase(name):
    def decorate(function):
        @wraps(function)
        def wrapped(self, target, *args, **kwargs):
            if ACTIVE.get() is None:
                return function(self, target, *args, **kwargs)
            token = PHASE.set(name)
            try:
                with event('transaction', self.capture, target, self):
                    return function(self, target, *args, **kwargs)
            finally:
                PHASE.reset(token)
        return wrapped
    return decorate


@contextmanager
def reading():
    token = PHASE.set('read')
    try:
        yield
    finally:
        PHASE.reset(token)
