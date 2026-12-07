"""Opt-in input authority. No native APIs, persistence, or frontend dependencies."""
from collections import OrderedDict
from copy import deepcopy
from threading import Condition, RLock
from time import monotonic
from uuid import UUID, uuid4

POLICY = 'cooperative_sections_v1'
OPERATIONS = frozenset({'key_fallback','panel_transaction','scroll','drag','capture_foreground','recovery'})
REASONS = frozenset({'background_unavailable','detail_required','navigation_required','recovery_required'})
OUTCOMES = frozenset({'completed','declined','expired','interrupted','cancelled','target_changed','failed'})
PAUSE_REASONS = frozenset({'input_section_declined','input_section_expired','input_section_unavailable',
                           'input_focus_changed','input_geometry_changed'})

class SectionStopped(RuntimeError):
    def __init__(self, reason, outcome):
        super().__init__(reason)
        self.reason, self.outcome = reason, outcome


def valid_lease(value):
    if not isinstance(value, str):
        return False
    try:
        parsed = UUID(value)
        return parsed.version == 4 and str(parsed) == value
    except (ValueError, AttributeError):
        return False


def validate_section(value):
    common = {'version','lease_id','state','operation','reason'}
    extras = {'requested': {'request_timeout_ms':60000,'max_active_ms':30000,'idle_ms':500,'arming_timeout_ms':5000},
              'arming': {'max_active_ms':30000,'idle_ms':500,'arming_timeout_ms':5000},
              'active': {'max_active_ms':30000}, 'ended': {'outcome':None}}
    if not isinstance(value, dict) or not isinstance(value.get('state'), str) or value.get('state') not in extras:
        raise ValueError('invalid input section state')
    expected = extras[value['state']]
    if set(value) != common | set(expected) or type(value['version']) is not int or value['version'] != 1:
        raise ValueError('invalid input section fields')
    if not valid_lease(value['lease_id']) or not isinstance(value['operation'], str) or value['operation'] not in OPERATIONS or not isinstance(value['reason'], str) or value['reason'] not in REASONS:
        raise ValueError('invalid input section identity')
    for key, item in expected.items():
        if key == 'outcome':
            if not isinstance(value[key], str) or value[key] not in OUTCOMES: raise ValueError('invalid section outcome')
        elif type(value[key]) is not int or value[key] != item:
            raise ValueError('invalid section limit')
    return deepcopy(value)


class InputSections:
    """One live lease; receipt replay never renews authority. Callbacks must not wait."""
    def __init__(self, emit, pause, *, lock=None, clock=monotonic, ids=lambda: str(uuid4()), cancel=None):
        self._condition = Condition(lock or RLock())
        self._clock, self._ids, self._emit, self._pause = clock, ids, emit, pause
        self._cancel_event = cancel
        self._current = None
        self._deadline = 0.0
        self._receipts = OrderedDict()
        self._issued = set()
        self._queued = False
        self._closed = False
        self._stop_reason = None
        self._counter = None

    def _wire(self):
        return deepcopy(self._current)

    def snapshot(self):
        with self._condition:
            self._tick()
            return self._wire()

    def request(self, operation, reason):
        if operation not in OPERATIONS or reason not in REASONS:
            raise ValueError('invalid section request')
        with self._condition:
            self._tick()
            if self._closed: raise SectionStopped('cancelled', 'cancelled')
            if self._current and self._current['state'] != 'ended':
                raise RuntimeError('input transaction already pending')
            identity = self._ids()
            if not valid_lease(identity) or identity in self._issued:
                raise ValueError('lease identifier must be fresh')
            self._issued.add(identity)
            self._current = {'version':1,'lease_id':identity,'state':'requested',
                'operation':operation,'reason':reason,'request_timeout_ms':60000,
                'max_active_ms':30000,'idle_ms':500,'arming_timeout_ms':5000}
            self._queued, self._stop_reason, self._counter = False, None, None
            self._deadline = self._clock() + 60.0
            self._emit('input_section_required', {'input_section':self._wire()})
            self._condition.notify_all()
            return self._wire()

    def answer(self, identity, decision):
        if not valid_lease(identity) or not isinstance(decision, str) or decision not in {'approve','decline'}:
            raise ValueError('invalid input answer')
        with self._condition:
            self._tick()
            old = self._receipts.get(identity)
            state = self._current['state'] if self._current and identity == self._current['lease_id'] else None
            if old:
                if old[0] == decision: return deepcopy(old[1])
                return {'accepted':False,'state':state,'reason':'decision_conflict'}
            if self._closed:
                return {'accepted':False,'state':state,'reason':'cancelled'}
            if state is None:
                return {'accepted':False,'state':None,'reason':'unknown_lease'}
            if state != 'requested':
                reason = self._current.get('outcome')
                return {'accepted':False,'state':state,'reason':reason if reason in {'expired','cancelled'} else 'ended'}
            if decision == 'decline':
                self._end('declined', 'input_section_declined')
                result = {'accepted':True,'state':'ended','reason':'declined'}
            else:
                self._current['state'] = 'arming'
                del self._current['request_timeout_ms']
                self._deadline = self._clock() + 5.0
                result = {'accepted':True,'state':'arming','reason':'approved'}
            self._receipts[identity] = (decision, deepcopy(result))
            while len(self._receipts) > 64: self._receipts.popitem(last=False)
            self._condition.notify_all()
            return result

    def response_queued(self, identity):
        with self._condition:
            self._tick()
            if self._current and self._current['lease_id'] == identity and self._current['state'] == 'arming':
                self._queued = True
                self._condition.notify_all()

    def observe(self, *, available, buttons_clear, idle_seconds, counter):
        """Values are sampled by an adapter, never exported. No fake client clock."""
        with self._condition:
            self._tick()
            if not self._current or self._current['state'] not in {'arming','active'}: return
            if not available:
                self._end('failed', 'input_section_unavailable'); return
            if self._counter is None: self._counter = counter
            elif counter != self._counter:
                self._end('interrupted', 'input_detected'); return
            if self._current['state'] == 'arming' and self._queued and buttons_clear and idle_seconds >= .5:
                self._current['state'] = 'active'
                self._current.pop('idle_ms'); self._current.pop('arming_timeout_ms')
                self._deadline = self._clock() + 30.0
                self._emit('input_section_active', {'input_section':self._wire()})
                self._condition.notify_all()

    def authorize(self):
        with self._condition:
            self._tick()
            if self._closed or not self._current or self._current['state'] != 'active':
                outcome = self._current.get('outcome','failed') if self._current else 'failed'
                raise SectionStopped(self._stop_reason or 'input_section_unavailable', outcome)
            return self._current['lease_id']

    def wait(self, cancel, sample):
        # sample and native metadata reads happen outside the shared session lock.
        while True:
            if cancel.is_set(): self.cancel()
            with self._condition:
                self._tick()
                current = self._wire()
                if self._closed or (current and current['state'] == 'ended'):
                    raise SectionStopped(self._stop_reason or 'cancelled', current.get('outcome','cancelled') if current else 'cancelled')
                if not current: raise RuntimeError('no requested lease')
            # Also monitor target-local interruption while approval is pending.
            self.observe(**sample())
            with self._condition:
                if self._current['state'] == 'active': return self.authorize()
                self._condition.wait(.025)

    def complete(self):
        with self._condition:
            self._tick()
            if self._current and self._current['state'] == 'active': self._end('completed')

    def revoke(self, outcome='interrupted', reason='input_detected'):
        with self._condition: self._end(outcome, reason)

    def cancel(self):
        with self._condition:
            self._closed = True
            self._end('cancelled')
            self._stop_reason = 'cancelled'
            self._condition.notify_all()

    def finish(self):
        with self._condition:
            self._closed = True
            self._end('cancelled')
            self._condition.notify_all()

    def ensure_open(self):
        with self._condition:
            self._tick()
            if self._closed: raise SectionStopped('cancelled','cancelled')

    def _tick(self):
        if self._cancel_event is not None and self._cancel_event.is_set():
            self._closed = True
            self._end('cancelled')
            self._stop_reason = 'cancelled'
        if self._current and self._current['state'] != 'ended' and self._clock() >= self._deadline:
            arming = self._current['state'] == 'arming'
            self._end('failed' if arming else 'expired',
                      'input_section_unavailable' if arming else 'input_section_expired')

    def _end(self, outcome, reason=None):
        if outcome not in OUTCOMES: raise ValueError('invalid section outcome')
        if not self._current or self._current['state'] == 'ended': return
        keep = {'version','lease_id','state','operation','reason'}
        self._current = {k:v for k,v in self._current.items() if k in keep}
        self._current.update(state='ended',outcome=outcome)
        self._stop_reason = reason
        self._emit('input_section_ended', {'input_section':self._wire()})
        if reason: self._pause(reason)
        self._condition.notify_all()
