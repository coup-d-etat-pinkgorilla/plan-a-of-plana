"""Bounded first-menu evidence; no input routing, images, or native identities on wire."""
from copy import deepcopy
import ctypes
from ctypes import wintypes
import math
from threading import RLock

from core.planner_identity import native_launcher_identity
from core.scanner_input_diagnostics import CLASS_NAMES

PROFILES = frozenset({'student_elephs', 'tech_notes', 'tactical_bd', 'ooparts', 'activity_reports', 'presents'})
ERRORS = frozenset({'inventory_filter_unconfirmed', 'cancelled', 'input_failed', 'input_partial',
                    'input_busy', 'input_focus_changed', 'input_geometry_changed', 'other'})
CLASSES = frozenset(CLASS_NAMES.values()) | {'other', 'unknown', 'planner'}
SCORES = frozenset({'filter_title', 'sort_rule_check', 'sort_name_rule_check', 'eq_sort_rule_check'})
METHODS = ([], ['send_input'], ['post_message'], ['send_input', 'post_message'])


def _require(condition):
    if not condition: raise ValueError('invalid inventory preparation diagnostic')


def _object(value, keys):
    _require(isinstance(value, dict) and set(value) == set(keys.split()))


def _number(value, nullable=False):
    _require((nullable and value is None) or
             (type(value) in (int, float) and math.isfinite(value) and 0 <= value <= 1))


def inventory_preparation(value):
    """Validate closed consumer invariants; do not recalculate recognition decisions."""
    _object(value, 'version generation source profile stage status error_code attempts')
    _require(type(value['version']) is int and value['version'] == 1)
    _require(type(value['generation']) is int and value['generation'] >= 1)
    _require(value['source'] in ('item', 'equipment') and value['stage'] == 'open_menu')
    equipment = value['source'] == 'equipment'
    _require(isinstance(value['profile'], str) and
             (value['profile'] == 'equipment' if equipment else value['profile'] in PROFILES))
    status = value['status']
    _require(status in ('in_progress', 'ready', 'unconfirmed', 'interrupted'))
    error = value['error_code']
    _require(error is None or (isinstance(error, str) and error in ERRORS))
    rows = value['attempts']
    _require(isinstance(rows, list) and len(rows) <= 2)
    ready = []
    for index, row in enumerate(rows, 1):
        _object(row, 'attempt button methods_attempted foreground_acquired foreground input_completed input_error_code observations')
        _require(type(row['attempt']) is int and row['attempt'] == index)
        _require(row['button'] == ('eq_filtermenu_button' if equipment else 'filtermenu_button'))
        methods = row['methods_attempted']
        _require(isinstance(methods, list) and methods in METHODS)
        acquired = row['foreground_acquired']
        _require(acquired is None or type(acquired) is bool)
        relation = row['foreground']
        if relation is not None:
            _object(relation, 'same_process same_root window_class')
            _require(isinstance(relation['window_class'], str) and relation['window_class'] in CLASSES)
            _require(all(relation[k] is None or type(relation[k]) is bool for k in ('same_process', 'same_root')))
        _require(acquired is not None or (relation is None and methods == []))
        _require('send_input' not in methods or acquired is True)
        completed, failure = row['input_completed'], row['input_error_code']
        _require(type(completed) is bool)
        _require(failure is None or (isinstance(failure, str) and failure in ERRORS - {'inventory_filter_unconfirmed'}))
        _require(not completed or (bool(methods) and failure is None))
        observed = row['observations']
        _require(isinstance(observed, list) and len(observed) <= 3 and (not observed or completed))
        for oi, obs in enumerate(observed, 1):
            _object(obs, 'observation scores thresholds menu_ready')
            _require(type(obs['observation']) is int and obs['observation'] == oi)
            _require(isinstance(obs['scores'], dict) and set(obs['scores']) == SCORES)
            for score in obs['scores'].values(): _number(score, nullable=True)
            _object(obs['thresholds'], 'filter_title sort_check_visible')
            _number(obs['thresholds']['filter_title'])
            _number(obs['thresholds']['sort_check_visible'], nullable=True)
            _require(type(obs['menu_ready']) is bool)
            if obs['menu_ready']: ready.append((index, oi))
    if status == 'ready':
        _require(bool(rows) and bool(rows[-1]['observations']))
        _require(ready == [(len(rows), len(rows[-1]['observations']))])
    else: _require(not ready)
    if status == 'unconfirmed':
        _require(error == 'inventory_filter_unconfirmed' and len(rows) == 2)
        _require(all(len(r['observations']) == 3 for r in rows))
    elif status == 'interrupted': _require(error is not None and error != 'inventory_filter_unconfirmed')
    else: _require(error is None)
    return deepcopy(value)


def diagnostic_call(trace, operation, *args):
    """An observer must never replace an input/capture result or exception."""
    if trace is None: return None
    try: return getattr(trace, operation)(*args)
    except Exception:
        # A broken/oversized internal record is omitted, not exported or repaired
        # into fabricated evidence. This does not alter the scanner's outcome.
        try: trace.invalidate()
        except Exception: pass
        return None


def _error(exc):
    code = getattr(exc, 'code', None)
    return code if isinstance(code, str) and code in ERRORS else 'other'


def _relation(user, target, foreground, identity):
    if not foreground: return None
    def pid(window):
        try:
            value = wintypes.DWORD()
            tid = user.GetWindowThreadProcessId(window, ctypes.byref(value))
            return int(value.value) if tid and value.value else None
        except (AttributeError, OSError, TypeError, ValueError): return None
    def root(window):
        try: return int(user.GetAncestor(window, 2) or 0) or None
        except (AttributeError, OSError, TypeError, ValueError): return None
    target_pid, foreground_pid = pid(target), pid(foreground)
    target_root, foreground_root = root(target), root(foreground)
    kind = 'unknown'
    try:
        buffer = ctypes.create_unicode_buffer(128)
        if user.GetClassNameW(foreground, buffer, len(buffer)):
            kind = CLASS_NAMES.get(buffer.value, 'other')
            if buffer.value == 'FLUTTER_RUNNER_WIN32_WINDOW' and identity is not None and foreground_pid:
                try:
                    if identity.matches(foreground_pid): kind = 'planner'
                except Exception: pass
    except (AttributeError, OSError, TypeError, ValueError): pass
    return dict(same_process=foreground_pid == target_pid if foreground_pid and target_pid else None,
                same_root=foreground_root == target_root if foreground_root and target_root else None,
                window_class=kind)


class InventoryPreparationTrace:
    """One session, first prepare only. RLock protects coherent report copies."""
    def __init__(self, generation):
        self._lock = RLock()
        self._generation = generation
        self._value = None
        self._active = False
        self._valid = True
        self._identity = None

    def invalidate(self):
        with self._lock:
            self._valid = False
            self._active = False
            self._identity = None

    def begin(self, source, profile):
        with self._lock:
            if self._value is not None or not self._valid: return False
            self._value = dict(version=1, generation=self._generation, source=source, profile=profile,
                               stage='open_menu', status='in_progress', error_code=None, attempts=[])
            self._active = True
            try: self._identity = native_launcher_identity()
            except Exception: self._identity = None
            return True

    def attempt(self, button):
        with self._lock:
            if not self._active: return
            rows = self._value['attempts']
            _require(len(rows) < 2)
            rows.append(dict(attempt=len(rows) + 1, button=button, methods_attempted=[],
                             foreground_acquired=None, foreground=None, input_completed=False,
                             input_error_code=None, observations=[]))

    def foreground(self, user, hwnd, acquired, foreground):
        with self._lock:
            if not self._active: return
            row = self._value['attempts'][-1]
            row.update(foreground_acquired=acquired,
                       foreground=_relation(user, hwnd, foreground, self._identity))

    def method(self, method):
        with self._lock:
            if not self._active: return
            methods = self._value['attempts'][-1]['methods_attempted']
            _require(methods + [method] in METHODS)
            methods.append(method)

    def input_finished(self, exc):
        with self._lock:
            if not self._active: return
            code = None if exc is None else _error(exc)
            if code == 'inventory_filter_unconfirmed': code = 'other'
            self._value['attempts'][-1].update(input_completed=exc is None, input_error_code=code)

    def observation(self, scores, thresholds, ready):
        with self._lock:
            if not self._active: return
            rows = self._value['attempts'][-1]['observations']
            _require(len(rows) < 3)
            rows.append(dict(observation=len(rows) + 1, scores=deepcopy(scores),
                             thresholds=deepcopy(thresholds), menu_ready=ready))
            # Publish a coherent successful snapshot even before prepare's close.
            if ready: self._value.update(status='ready', error_code=None)

    def finish(self, exc):
        with self._lock:
            if not self._active: return
            code = None if exc is None else _error(exc)
            # Once the menu was observed, a later frame-copy/close error must
            # not turn the true observation into invalid interrupted evidence.
            # The original exception still belongs to the session outcome.
            if self._value['status'] != 'ready':
                self._value.update(status=('ready' if exc is None else
                    'unconfirmed' if code == 'inventory_filter_unconfirmed' else 'interrupted'), error_code=code)
            self._active = False
            self._identity = None

    def snapshot(self, generation):
        with self._lock:
            if not self._valid or self._value is None or type(generation) is not int or generation != self._generation:
                return None
            try: return inventory_preparation(self._value)
            except (ValueError, TypeError): return None
