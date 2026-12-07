"""One user-authorized scan. No per-operation grant or approval timeout."""
from collections import Counter
from threading import Event
from time import monotonic

from core.scanner_session import ScannerError

SESSION_POLICY = 'session_input_v1'
AUTO = 'game_input_detected'
IDLE = 'game_input_idle'
FOCUS = 'input_focus_changed'
RESTORED = 'game_focus_restored'
MINIMIZED = 'target_minimized'
AUTO_REASONS = {AUTO: IDLE, FOCUS: RESTORED, MINIMIZED: RESTORED}
IDLE_SECONDS = 3.0
# R-74 (gate 16): a full student scan starts on one of these screens and reads it before its first input.
START_SCREENS = ('lobby', 'student_list')


class SessionInput:
    policy = SESSION_POLICY

    def __init__(self, control, classify=None):
        self.control = control
        self.classify = classify
        self.closed = Event()
        self.available = False
        self.guard = None
        self.call = None
        self.reference = None
        self.observe_after_delivery = False
        self.next_window_attempt = 0.0
        self.previous_cursor = None
        self.cursor_quiet_after = 0.0
        self.pauses = Counter()
        self.resumes = Counter()

    def bind(self, call):
        self.call = call
        self.guard = call.adapter._guard
        self.guard.configure_scope(call._inside, self.control.input_detected)
        self.available = self.guard.start()
        if not self.available:
            raise ScannerError('input_guard_unavailable', 'game input monitoring unavailable')
        self.observe_cursor(call)

    def observe_cursor(self, call):
        # Some remote or programmatic cursor placements move the actual OS
        # pointer without generating an eligible low-level mouse event.
        # Positions live only for this scan. Native moves invalidate the pair.
        point = call.foreground_cursor()
        previous = self.previous_cursor
        self.previous_cursor = (point.x, point.y) if point is not None else None
        if previous is not None and self.previous_cursor is not None and self.previous_cursor != previous:
            if call.inside('mouse', point):
                self.cursor_quiet_after = monotonic() + IDLE_SECONDS
                self.control.input_detected.set()

    def remember(self, frame):
        if self.reference is not None:
            self.reference.close()
        self.reference = frame.copy()

    def screen_ready(self, call):
        """A changed but recognized surface may settle. Never reuse coordinates on another surface.

        R-87 (CM 12-02 22:00): the lobby and the student list became scan screens with R-74, which made a full
        scan start there; this check (gate 6b/6c) still treated them only as screens the scan had left. While
        the last verified screen is itself a start screen (or none is verified yet), a pause there settles like
        any recognized surface: an observation always (it reuses no coordinates and the scan re-reads the screen),
        an input only where its own surroundings are unchanged. After a verified student screen they still mean
        the game left the scan.
        """
        if self.reference is None and not call.read_only:
            raise ScannerError('input_transition_unverified', 'no pre-pause screen for comparison')
        with call.adapter._capture_frame(call.target, cancel=call.cancel) as now:
            if now.size != call.geometry[:2]:
                raise ScannerError('input_geometry_changed', 'capture size changed while paused')
            from core.recognition_image_ops import image_similarity
            if self.reference is not None and now.size == self.reference.size and image_similarity(self.reference, now) >= .995:
                return True
            panel = self.classify(now) if self.classify else None
            before = self.classify(self.reference) if self.classify and self.reference is not None else None
            if panel in START_SCREENS:
                if self.reference is None or before in START_SCREENS:
                    if call.read_only or self.observe_after_delivery or (call.completed and call.game_input_sent):
                        return True
                    if before == panel and (call.completed or call.action == 'key'):
                        return True
                    if before == panel and call.input_bounds is not None:
                        with now.crop(call.input_bounds) as current, self.reference.crop(call.input_bounds) as previous:
                            if image_similarity(previous, current) >= .995:
                                return True
            elif panel not in (None, 'unknown'):
                if (self.observe_after_delivery or (call.completed and call.game_input_sent)
                        or (self.reference is None and call.read_only)):
                    return True
                if self.reference is not None and before == panel:
                    if call.read_only or call.completed or call.action == 'key':
                        return True
                    if call.input_bounds is not None:
                        with now.crop(call.input_bounds) as current, self.reference.crop(call.input_bounds) as previous:
                            if image_similarity(previous, current) >= .995:
                                return True
            raise ScannerError('input_transition_unverified', 'game left the verified scan screen')

    def quiet(self, call):
        return (monotonic() >= self.cursor_quiet_after and self.guard.desktop_idle_seconds() >= IDLE_SECONDS
                and call.adapter._modifiers_clear(call.raw))

    def ready_after_input(self):
        from core.cooperative_input import SectionStopped
        call = self.call
        if call is None or self.closed.is_set() or call.cancel.is_set():
            return False
        # Consume the signal which caused this pause before observing idleness.
        # Later input stays latched through resume and guards the next operation.
        self.control.input_detected.clear()
        self.observe_cursor(call)
        observation = self.guard.observation()
        self.available = observation['available']
        if not self.available:
            raise ScannerError('input_guard_unavailable', 'game input monitoring unavailable')
        if not self.quiet(call):
            return False
        try:
            return self._recover(call, observation)
        except SectionStopped:
            if call.adapter.diagnose(call.target)['status'] != 'minimized':
                raise ScannerError('input_geometry_changed', 'could not confirm the game client placement')
            return False
        except ScannerError as exc:
            if exc.code != MINIMIZED:
                raise
            return False

    def _recover(self, call, observation):
        if call.adapter.diagnose(call.target)['status'] == 'minimized':
            if monotonic() >= self.next_window_attempt:
                self.next_window_attempt = monotonic() + .5
                call.adapter.restore_minimized(call.target)
            return False
        if call.adapter._checked_hwnd(call.target) != call.hwnd:
            raise ScannerError('target_closed', 'original scan window is gone')
        placement = call.placement()
        if call.geometry is None and call.read_only and placement[:2] == (1280, 720):
            call.geometry = placement
        if placement != call.geometry:
            raise ScannerError('input_geometry_changed', 'game client changed while paused')
        if int(call.raw.GetForegroundWindow() or 0) != call.hwnd:
            if monotonic() < self.next_window_attempt or not self.quiet(call):
                return False
            self.next_window_attempt = monotonic() + .5
            if not call.adapter._foreground(call.raw, call.target, call.hwnd):
                return False
        if call.blocked_point is not None:
            hit = int(call.raw.WindowFromPoint(call.blocked_point) or 0)
            if int(call.raw.GetAncestor(hit, 2) or hit) != call.hwnd:
                return False
        if not self.screen_ready(call):
            return False
        if self.closed.is_set() or call.cancel.is_set():
            return False
        if call.adapter._checked_hwnd(call.target) != call.hwnd or call.placement() != call.geometry:
            raise ScannerError('input_geometry_changed', 'game client changed during resume capture')
        final = self.guard.observation()
        if not final['available']:
            self.available = False
            raise ScannerError('input_guard_unavailable', 'game input monitoring unavailable')
        if int(call.raw.GetForegroundWindow() or 0) != call.hwnd or not self.quiet(call):
            return False
        ready = final['counter'] == observation['counter'] and not self.control.input_detected.is_set()
        if ready:
            call.blocked_point = None
        return ready

    def diagnostics(self):
        return dict(input_guard_available=self.available, approval_requests=0, approval_expirations=0,
                    pauses=sum(self.pauses.values()), resumes=sum(self.resumes.values()),
                    pause_reasons=dict(self.pauses), resume_reasons=dict(self.resumes))

    def snapshot(self):
        return None

    def ensure_open(self):
        if self.closed.is_set():
            raise ScannerError('cancelled', 'scanner input authority ended')

    def cancel(self):
        self.closed.set()

    def finish(self):
        self.closed.set()
        if self.guard is not None:
            self.guard.configure_scope(None, None)
        if self.reference is not None:
            self.reference.close()
        self.reference = self.call = self.guard = None
        self.previous_cursor = None
