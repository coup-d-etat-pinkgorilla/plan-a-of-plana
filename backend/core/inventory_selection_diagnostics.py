"""ISD1: bounded, image-free selection evidence, exported only inside report ZIPs."""
from collections import deque
from contextlib import contextmanager
from contextvars import ContextVar
from copy import deepcopy
import json
from threading import RLock

MAX_EVENTS = 128
MAX_BYTES = 65536
MAX_NUMBER = 2147483647
PROFILES = frozenset({'unknown', 'equipment', 'student_elephs', 'tech_notes',
                      'tactical_bd', 'ooparts', 'activity_reports', 'presents'})
PHASES = frozenset({'page', 'read', 'click', 'observe', 'restore', 'control', 'failure'})
OUTCOMES = frozenset({'started', 'ready', 'returned', 'matched', 'mismatch', 'kept',
    'restored', 'pause_requested', 'paused', 'resumed', 'capture_failed', 'capture_timeout',
    'input_busy', 'input_failed', 'input_partial', 'input_focus_changed', 'input_geometry_changed',
    'cancelled', 'inventory_page_changed', 'inventory_selection_unknown',
    'inventory_detail_unconfirmed', 'inventory_restore_failed', 'other'})
EVENT_KEYS = frozenset('sequence page slot previous expected observed click_attempt observation_attempt cleanup phase outcome performed'.split())


def encoded(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, allow_nan=False,
                       separators=(',', ':')) + '\n').encode('utf-8')


def _require(condition):
    if not condition:
        raise ValueError('invalid inventory selection diagnostic')


def _integer(value, low, high, nullable=False):
    _require((nullable and value is None) or (type(value) is int and low <= value <= high))


def _native(value):
    _require(type(value) is dict and set(value) == {'foreground_result', 'methods_attempted'})
    result = value['foreground_result']
    _require(result is None or (type(result) is str and result in {'acquired', 'refused', 'not_attempted'}))
    methods = value['methods_attempted']
    _require(type(methods) is list and methods in ([], ['send_input'], ['post_message'], ['send_input', 'post_message']))


def _event(row):
    _require(type(row) is dict and set(row) in (EVENT_KEYS, EVENT_KEYS | {'native'}))
    if 'native' in row:
        _require(row.get('phase') == 'click' and row.get('outcome') != 'started')
        _native(row['native'])
    _integer(row['sequence'], 1, MAX_NUMBER)
    _integer(row['page'], 1, MAX_NUMBER, True)
    for key in ('slot', 'previous', 'expected', 'observed'):
        _integer(row[key], 0, 255, True)
    for key in ('click_attempt', 'observation_attempt'):
        _integer(row[key], 1, 3, True)
    _require(type(row['cleanup']) is bool)
    _require(row['performed'] is None or type(row['performed']) is bool)
    _require(type(row['phase']) is str and row['phase'] in PHASES)
    _require(type(row['outcome']) is str and row['outcome'] in OUTCOMES)


def validate(value):
    """Closed ZIP-only contract; old reports may omit this object entirely."""
    _require(type(value) is dict and set(value) ==
             {'version', 'profile', 'total_events', 'dropped_events', 'truncated', 'events'})
    _require(type(value['version']) is int and value['version'] == 1)
    _require(type(value['profile']) is str and value['profile'] in PROFILES)
    _integer(value['total_events'], 0, MAX_NUMBER)
    _integer(value['dropped_events'], 0, MAX_NUMBER)
    _require(type(value['truncated']) is bool)
    rows = value['events']
    _require(type(rows) is list and len(rows) <= MAX_EVENTS)
    _require(value['total_events'] == value['dropped_events'] + len(rows))
    _require(value['truncated'] == (value['dropped_events'] > 0))
    previous = 0
    for row in rows:
        _event(row)
        _require(previous < row['sequence'] <= value['total_events'])
        previous = row['sequence']
    _require(len(encoded(value)) <= MAX_BYTES)
    return deepcopy(value)


class InventorySelectionTrace:
    """Per-session ring. Diagnostic rejection never interrupts native operations."""
    def __init__(self, profile=None):
        self.profile = profile if type(profile) is str and profile in PROFILES else 'unknown'
        self._lock = RLock()
        self._events = deque(maxlen=MAX_EVENTS)
        self._total = 0
        self._page = 0

    def next_page(self):
        with self._lock:
            self._page = min(MAX_NUMBER, self._page + 1)
            return self._page

    def record(self, phase, outcome, *, page=None, slot=None, previous=None,
               expected=None, observed=None, click_attempt=None,
               observation_attempt=None, cleanup=False, performed=None, native=None):
        with self._lock:
            if self._total == MAX_NUMBER:
                return
            self._total += 1
            row = dict(sequence=self._total, phase=phase, outcome=outcome, page=page,
                       slot=slot, previous=previous, expected=expected, observed=observed,
                       click_attempt=click_attempt, observation_attempt=observation_attempt,
                       cleanup=cleanup, performed=performed)
            if native is not None:
                row['native'] = deepcopy(native)
            try:
                _event(row)
            except ValueError:
                return
            self._events.append(row)
            while len(encoded(self._value())) > MAX_BYTES:
                self._events.popleft()

    def _value(self):
        dropped = self._total - len(self._events)
        return dict(version=1, profile=self.profile, total_events=self._total,
                    dropped_events=dropped, truncated=dropped > 0, events=list(self._events))

    def snapshot(self):
        with self._lock:
            return validate(self._value())

    def control(self, outcome):
        self.record('control', outcome)


def error_outcome(error):
    code = getattr(error, 'code', None)
    return code if type(code) is str and code in OUTCOMES else 'other'


# Scoped to exactly one recovery click, including its ordinary cleanup clicks.
# No native reads, captured images, handles, paths, or exception text enter here.
_CLICK = ContextVar('inventory_selection_click', default=None)


@contextmanager
def collecting_click(enabled=True):
    row = dict(foreground_result='not_attempted', methods_attempted=[]) if enabled else None
    token = _CLICK.set(row)
    try:
        yield row
    finally:
        _CLICK.reset(token)


def native_foreground(result):
    """None marks entry; a bool records the existing acquisition check's result."""
    row = _CLICK.get()
    if row is not None and (result is None or type(result) is bool):
        row['foreground_result'] = None if result is None else ('acquired' if result else 'refused')


def native_method(name):
    """Mark an existing attempt, never an inferred success or a new input call."""
    row = _CLICK.get()
    if row is not None and type(name) is str and name in ('send_input', 'post_message'):
        if name not in row['methods_attempted']:
            row['methods_attempted'].append(name)
