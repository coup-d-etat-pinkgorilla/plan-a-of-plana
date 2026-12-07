"""Cooperative FB-10a control; acknowledgements occur only outside active port steps."""
from __future__ import annotations

from contextlib import contextmanager
from threading import Condition, Event, local
from typing import Callable


class ScannerPauseControl:
    def __init__(self, lock, cancel: Event, emit: Callable, *, cooperative=False, resume_effect_version=None, terminal_error_codes=(), selection_trace=None) -> None:
        self._condition = Condition(lock)
        self._cancel = cancel
        self._emit = emit
        self._selection_trace = selection_trace
        self._cooperative = cooperative
        self.resume_effect_version = resume_effect_version
        self._terminal_error_codes = frozenset(terminal_error_codes)
        self.resume_effect = None
        self._local = local()
        self._active = 0
        self.input_detected = Event()
        self.session_input = None
        self.state = 'running'
        self.reason = None
        self.terminal = None
        # R-74: a scan that paused even once cannot prove its student roster (the list may have changed).
        self.paused_once = False
        # R-89: set when the session announced its last game input (`input_finished`); every guarded
        # native input step refuses afterwards.
        self.input_closed = False

    def close_input(self):
        self.input_closed = True

    def wire(self, accepted=False):
        with self._condition:
            result = {'accepted': accepted, 'control_state': self.state,
                      'reason': self.reason, 'terminal': self.terminal}
            result.update(self.effect_wire())
            return result

    def effect_wire(self):
        with self._condition:
            if self.resume_effect_version == 1 and self.state in {'pause_requested', 'paused'}:
                return {'resume_effect': self.resume_effect if self.state == 'paused' else 'unknown'}
            return {}

    def error_resume_effect(self, code):
        # Only the session's audited fail-stop errors may promise terminal.
        return 'terminal' if code in self._terminal_error_codes else 'unknown'

    def pause(self, reason='user'):
        from core.scanner_session_input import AUTO, AUTO_REASONS
        if self.session_input is not None and reason == 'input_detected':
            reason = AUTO
        allowed = {'user', 'input_detected', 'target_minimized'}
        if self.session_input is not None:
            allowed.update(AUTO_REASONS)
        if self._cooperative and self.session_input is None:
            from core.cooperative_input import PAUSE_REASONS
            allowed = allowed | PAUSE_REASONS
        if reason not in allowed:
            raise ValueError('invalid pause reason')
        with self._condition:
            if (self.session_input is not None and reason == 'user' and self.reason in AUTO_REASONS
                    and self.state in ('pause_requested', 'paused') and not self._cancel.is_set()):
                self.reason = 'user'
                if self.state == 'paused':
                    self._emit('paused', {'reason': 'user', **self.effect_wire()})
                self._condition.notify_all()
                return self.wire(True)
            accepted = self.state == 'running' and not self._cancel.is_set()
            if accepted:
                self.paused_once = True
                self.state, self.reason = 'pause_requested', reason
                if self._selection_trace is not None:
                    self._selection_trace.control('pause_requested')
                self.resume_effect = 'unknown'
                self._condition.notify_all()
            return self.wire(accepted)

    def resume(self, ready: bool, *, automatic=False):
        from core.scanner_session_input import AUTO_REASONS
        with self._condition:
            if self.session_input is not None and (self.reason in AUTO_REASONS) != automatic:
                return self.wire(False)
            accepted = self.state == 'paused' and ready and not self._cancel.is_set()
            if accepted:
                reason = AUTO_REASONS[self.reason] if automatic else None
                if not automatic:
                    self.input_detected.clear()
                self.state, self.reason = 'running', None
                self.resume_effect = None
                if self._selection_trace is not None:
                    self._selection_trace.control('resumed')
                if self.session_input is not None:
                    self.session_input.resumes[reason or 'user'] += 1
                self._emit('resumed', {'reason': reason})
                self._condition.notify_all()
            elif self.state == 'paused' and not ready and self.session_input is None:
                self.reason = 'target_minimized'
            return self.wire(accepted)

    def wake(self):
        with self._condition:
            self._condition.notify_all()

    def finish(self, outcome):
        with self._condition:
            self.state, self.reason, self.terminal = 'terminal', None, outcome
            self.resume_effect = None
            self._condition.notify_all()

    def checkpoint(self, *, resume_effect='unknown'):
        with self._condition:
            self._checkpoint_locked(resume_effect)

    def _checkpoint_locked(self, resume_effect='unknown'):
        from core.scanner_session_input import AUTO_REASONS
        if resume_effect not in {'continue', 'reapprove', 'terminal', 'unknown'}:
            raise ValueError('invalid resume effect')
        if self.session_input is not None and resume_effect == 'reapprove':
            resume_effect = 'unknown'
        if self.input_detected.is_set() and self.state == 'running':
            self.pause('input_detected')
        # Nested capture/progress inside an already admitted input step must unwind
        # before acknowledging pause. Condition.wait releases the shared session lock.
        if getattr(self._local, 'depth', 0):
            return
        while not self._cancel.is_set() and self.state in {'pause_requested', 'paused'}:
            if self.state == 'pause_requested' and self._active == 0:
                self.state = 'paused'
                self.resume_effect = resume_effect
                if self.session_input is not None:
                    self.session_input.pauses[self.reason] += 1
                    if self.reason in AUTO_REASONS:
                        self.resume_effect = 'continue'
                if self._selection_trace is not None:
                    self._selection_trace.control('paused')
                self._emit('paused', {'reason': self.reason, **self.effect_wire()})
                continue
            if self.session_input is not None and self.state == 'paused' and self.reason in AUTO_REASONS:
                if self.session_input.ready_after_input():
                    self.resume(True, automatic=True)
                else:
                    self._condition.wait(.05)
            else:
                self._condition.wait()

    @contextmanager
    def operation(self, *, resume_effect='unknown'):
        with self._condition:
            self._checkpoint_locked(resume_effect)
            self._active += 1
            self._local.depth = getattr(self._local, 'depth', 0) + 1
        try:
            yield
        finally:
            with self._condition:
                self._local.depth -= 1
                self._active -= 1
                self._condition.notify_all()

    @property
    def nested(self):
        return bool(getattr(self._local, 'depth', 0))


def controlled_call(target, call):
    """Pause on minimization; preserve already performed input without replaying it."""
    control = target.get('_scanner_control')
    if control is None or target.get('_scanner_cleanup', False):
        return call()
    from core.scanner_session import ScannerError
    while True:
        try:
            with control.operation():
                result = call()
            control.checkpoint(resume_effect='continue')
            return result
        except ScannerError as exc:
            reason = {'input_busy': 'input_detected', 'target_minimized': 'target_minimized'}.get(exc.code)
            if reason is None:
                raise
            control.pause(reason)
            # A nested native capture may fail while its outer input lease is still
            # held. Let that outer boundary handle the error after releasing it.
            if control.nested:
                raise
            control.checkpoint()
            cancel = target.get('_scanner_cancel')
            if cancel is not None and cancel.is_set():
                raise ScannerError('cancelled', 'paused scanner operation cancelled') from exc
            if exc.details.get('performed'):
                # Existing recovery observes the screen before deciding what to do.
                # The operation must never be blindly repeated by this boundary.
                raise
