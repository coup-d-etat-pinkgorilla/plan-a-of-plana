"""Cooperative input adapter; all native calls remain in the existing Win32 port."""
from ctypes import byref, wintypes
from threading import Event, local
from core.cooperative_input import SectionStopped
from core.scanner_session import ScannerError


class _CaptureAuthorityNeeded(RuntimeError):
    """Unwind a passive render before waiting for focus restoration authority."""
    pass


class _NativeProxy:
    def __init__(self, owner, raw):
        self.owner, self.raw = owner, raw
    def __getattr__(self, name):
        value = getattr(self.raw, name)
        if name == 'SendInput': return lambda count, events, size: self.owner.send(self.raw, count, events, size)
        if name == 'PostMessageW': return lambda *args: self.owner.post(self.raw, *args)
        if name in {'SetForegroundWindow','BringWindowToTop','AttachThreadInput','SetCursorPos'}:
            def guarded(*args):
                # Detaching a queue created by this transaction is release-only cleanup.
                if name == 'AttachThreadInput' and args[-1] is False:
                    if tuple(args[:2]) not in self.owner.attached: return False
                    result = value(*args)
                    if result: self.owner.attached.discard(tuple(args[:2]))
                    return result
                if name == 'SetForegroundWindow' and self.owner.passive_capture:
                    self.owner.background_check()
                    from core.scanner_target_metadata import window_identity
                    identity = window_identity(self.raw, args[0])
                    if identity is None or self.owner.performed:
                        raise SectionStopped('input_section_unavailable','target_changed')
                    self.owner.restore_target = (args[0], identity)
                    raise _CaptureAuthorityNeeded()
                if (name in {'BringWindowToTop', 'SetForegroundWindow', 'AttachThreadInput'}
                        and getattr(self.owner.sections, 'policy', None) == 'session_input_v1'
                        and int(self.raw.GetForegroundWindow() or 0) != self.owner.hwnd
                        and not self.owner.sections.quiet(self.owner)):
                    self.owner.diagnosed_pause_reason = 'input_focus_changed'
                    raise SectionStopped('input_section_unavailable', 'target_changed')
                self.owner.check(focus=name == 'SetCursorPos')
                if name == 'SetCursorPos':
                    self.owner.check_hit(wintypes.POINT(*args))
                result = value(*args)
                if name == 'SetCursorPos' and result and getattr(self.owner.sections, 'policy', None) == 'session_input_v1':
                    self.owner.sections.previous_cursor = None
                self.owner.performed |= bool(result)
                if name == 'AttachThreadInput' and result: self.owner.attached.add(tuple(args[:2]))
                return result
            return guarded
        return value


def section_request(method_name, target):
    """Select existing wire values from the admitted operation's internal purpose."""
    operation = {'press_key':'key_fallback','click':'panel_transaction',
                 'panel_transaction':'panel_transaction','inventory_detail':'panel_transaction',
                 'scroll':'scroll','drag_scroll':'drag','drag_path':'drag'}.get(method_name,'capture_foreground')
    if target.get('_scanner_cleanup', False):
        return 'recovery', 'recovery_required'
    navigation = method_name == 'click' and target.get('_scanner_input_purpose') == 'student_navigation'
    reason = ('navigation_required' if navigation or operation in {'scroll','drag'} else
              'background_unavailable' if operation in {'key_fallback','capture_foreground'} else 'detail_required')
    return operation, reason


class CooperativeNative:
    def __init__(self, adapter):
        self.adapter = adapter
        self.local = local()
        from core.planner_identity import native_launcher_identity
        adapter._planner_identity = native_launcher_identity()

    def libraries(self, raw):
        current = getattr(self.local, 'call', None)
        return (_NativeProxy(current, raw[0]), raw[1]) if current else raw

    def execute(self, target, method, args, kwargs, *, physical):
        current = getattr(self.local, 'call', None)
        if current is not None:
            return method(self.adapter, target, *args, **kwargs)
        if not hasattr(self.adapter, '_input_failure_state'): self.adapter._input_failure_state = local()
        self.adapter._input_failure_state.value = None
        self.adapter._input_failure_state.foreground = None
        sections = target['_scanner_input_sections']
        cancel = target.get('_scanner_cancel', Event())
        control = target.get('_scanner_control')
        # Posted keys for full walks have no automatic physical fallback after an
        # ambiguous posted transition. Other input paths require explicit authority.
        background_key = method.__name__ == 'press_key' and target.get('student_scan_mode') == 'full'
        physical = physical and not background_key
        call = _Call(self.adapter, target, sections, cancel, control)
        call.action = {'press_key':'key','scroll':'scroll','drag_scroll':'drag','drag_path':'drag'}.get(method.__name__,'click')
        call.read_only = method.__name__ in ('capture', 'wait_stable')
        if getattr(sections, 'policy', None) == 'session_input_v1':
            call.set_input_bounds(method.__name__, args, kwargs)
        call.passive_capture = not physical and (method.__name__ in {'capture','wait_stable'} or background_key)
        guard = self.adapter._guard
        if getattr(sections, 'policy', None) == 'session_input_v1':
            return self.execute_session(call, method, args, kwargs, physical)
        guard.configure_scope(call._inside, control.input_detected if control else None)
        while True:
            if cancel.is_set(): raise ScannerError('cancelled','cooperative input cancelled')
            if control is not None: control.checkpoint()
            if cancel.is_set(): raise ScannerError('cancelled','cooperative input cancelled')
            # A checkpoint can outlive the guard's idle shutdown. Restart only
            # at this input-free boundary; a fresh lease is still required below.
            guard.start()
            # A new approval/operation boundary cannot reuse an earlier diagnosis.
            call.diagnosed_pause_reason = None
            if physical:
                if target.get('_scanner_cleanup',False):
                    prior = sections.snapshot()
                    # A normal, completed transaction may request a new explicit
                    # recovery grant. A cancelled/interrupted lease may not.
                    if prior is None or prior.get('outcome') != 'completed':
                        raise ScannerError('input_section_unavailable','recovery requires manual re-observation')
                operation, reason = section_request(method.__name__, target)
                sections.request(operation,reason)
                call.global_mode = False
                try: sections.wait(cancel, call.sample)
                except SectionStopped as exc:
                    sections.revoke(exc.outcome,call.pause_reason(exc))
                    if cancel.is_set(): raise ScannerError('cancelled','input approval cancelled') from exc
                    if control is None: raise ScannerError(exc.reason,'input section stopped') from exc
                    guard.configure_scope(call._inside, control.input_detected)
                    control.checkpoint(resume_effect='reapprove')
                    continue
            try:
                self.local.call = call
                def perform():
                    if call.restore_target is not None:
                        previous, identity = call.restore_target
                        from core.scanner_target_metadata import window_identity
                        if window_identity(call.raw, previous) != identity:
                            raise SectionStopped('input_section_unavailable','target_changed')
                        call.check()
                        # A user-selected foreground is never overwritten.
                        if int(call.raw.GetForegroundWindow() or 0) == call.hwnd:
                            self.adapter._restore_foreground(_NativeProxy(call,call.raw),target,call.hwnd,previous)
                        call.restore_target = None
                    return method(self.adapter,target,*args,**kwargs)
                if control is None:
                    result = perform()
                else:
                    with control.operation(): result = perform()
                if not call.release_owned():
                    sections.revoke('failed','input_section_unavailable')
                    raise ScannerError('input_release_failed','synthetic input release was not confirmed')
                if physical: sections.complete()
                return result
            except _CaptureAuthorityNeeded:
                # Only input-free capture can retry. Its original frame was closed
                # by capture's finally. Approval wait is outside operation().
                if call.performed or not call.passive_capture:
                    raise ScannerError('input_section_unavailable','capture requires re-observation')
                physical, call.passive_capture = True, False
                continue
            except SectionStopped as exc:
                # Release synthetic presses before acknowledging/waiting on pause.
                # finally would otherwise run only after the user resumes.
                released = call.release_owned()
                reason = call.pause_reason(exc)
                if physical: sections.revoke(exc.outcome, reason)
                elif control is not None: control.pause(reason)
                if not released:
                    raise ScannerError('input_release_failed','synthetic input release was not confirmed') from exc
                self.local.call = None
                guard.configure_scope(call._inside, control.input_detected if control else None)
                if cancel.is_set(): raise ScannerError('cancelled','cooperative input cancelled') from exc
                if control is not None:
                    diagnostic = self.adapter._input_failure_state.value
                    error_code = ('input_geometry_changed' if diagnostic['stage'] == 'geometry' else 'input_focus_changed') if diagnostic is not None else None
                    control.checkpoint(resume_effect=control.error_resume_effect(error_code))
                # Never replay a possibly performed input after resuming.
                diagnostic = self.adapter._input_failure_state.value
                if diagnostic is not None:
                    code = 'input_geometry_changed' if diagnostic['stage']=='geometry' else 'input_focus_changed'
                    raise ScannerError(code,'input target changed',details={'input_failure':diagnostic,'performed':call.performed}) from exc
                raise ScannerError('input_section_unavailable','input transaction needs re-observation',details={'performed':call.performed}) from exc
            except Exception as exc:
                # Native adapter checks also raise ScannerError directly, without
                # passing through _NativeProxy's SectionStopped boundary.
                reason = call.direct_error_reason(exc)
                if reason is not None:
                    released = call.release_owned()
                    if not released:
                        raise ScannerError('input_release_failed', 'synthetic input release was not confirmed',
                                           details={'performed':call.performed}) from exc
                    if control is not None and control.input_detected.is_set():
                        reason = 'input_detected'
                    sections.revoke('cancelled' if cancel.is_set() else 'failed', reason)
                    self.local.call = None
                    guard.configure_scope(call._inside, control.input_detected if control else None)
                    if control is not None:
                        # Passive capture can fail without an active input lease.
                        control.pause(reason)
                        control.checkpoint(resume_effect=control.error_resume_effect(getattr(exc, 'code', None)))
                    if cancel.is_set():
                        raise ScannerError('cancelled', 'cooperative input cancelled') from exc
                sections.revoke('cancelled' if cancel.is_set() else 'failed')
                if isinstance(exc,ScannerError):
                    exc.details.setdefault('performed',call.performed)
                    diagnostic = self.adapter._input_failure_state.value
                    if diagnostic is not None: exc.details.setdefault('input_failure',diagnostic)
                raise
            finally:
                import sys
                original = sys.exc_info()[1]
                released = call.release_owned()
                self.local.call = None
                guard.configure_scope(call._inside, control.input_detected if control else None)
                if not released:
                    if isinstance(original,ScannerError): original.details['release_failed'] = True
                    elif original is None: raise ScannerError('input_release_failed','synthetic input release was not confirmed')


    def execute_session(self, call, method, args, kwargs, physical):
        """Retry the pending native step only while it has sent no game input."""
        from core.scanner_session_input import FOCUS, MINIMIZED
        authority, control = call.sections, call.control
        authority.bind(call)
        if call.started_minimized:
            control.pause(MINIMIZED)
        focus_budget = 3
        needs_focus = physical or method.__name__ == 'press_key'
        call.foreground_step = needs_focus
        verify_before_retry = False
        while True:
            authority.ensure_open()
            control.checkpoint()
            if call.cancel.is_set():
                raise ScannerError('cancelled', 'scan cancelled')
            try:
                outside = int(call.raw.GetForegroundWindow() or 0) != call.hwnd
                if outside and not authority.quiet(call):
                    control.pause(FOCUS)
                    continue
                if needs_focus and not self.adapter._modifiers_clear(call.raw):
                    self.adapter._checked_hwnd(call.target)
                    call.cancel.wait(.05)
                    continue
                if needs_focus and int(call.raw.GetForegroundWindow() or 0) != call.hwnd:
                    if focus_budget == 0:
                        control.pause(FOCUS)
                        control.checkpoint(resume_effect='continue')
                        focus_budget = 3
                        continue
                    call.background_check()
                    focus_budget -= 1
                    if not self.adapter._foreground(call.raw, call.target, call.hwnd):
                        call.cancel.wait(.1)
                        continue
                    verify_before_retry = True
                if verify_before_retry:
                    if not authority.screen_ready(call):
                        control.pause(FOCUS)
                        continue
                    verify_before_retry = False
                self.local.call = call
                with control.operation():
                    if call.restore_target is not None:
                        previous, identity = call.restore_target
                        from core.scanner_target_metadata import window_identity
                        if (window_identity(call.raw, previous) == identity and
                                int(call.raw.GetForegroundWindow() or 0) == call.hwnd):
                            self.adapter._restore_foreground(_NativeProxy(call,call.raw),call.target,call.hwnd,previous)
                        call.restore_target = None
                    result = method(self.adapter, call.target, *args, **kwargs)
                if method.__name__ in ('capture','wait_stable'):
                    authority.remember(result)
                call.completed = True
                return result
            except _CaptureAuthorityNeeded:
                if call.performed or not call.passive_capture:
                    raise ScannerError('input_transition_unverified', 'capture result ambiguous')
                call.passive_capture = False
            except SectionStopped as exc:
                if exc.reason == 'input_detected':
                    control.pause('input_detected')
                elif call.diagnosed_pause_reason == FOCUS:
                    needs_focus = True
                    verify_before_retry = True
                    if call.blocked_point is not None or not focus_budget or call.game_input_sent:
                        control.pause(FOCUS)
                    else:
                        focus_budget -= 1
                elif not self.adapter._guard.available:
                    authority.available = False
                    raise ScannerError('input_guard_unavailable','game input monitoring unavailable') from exc
                else:
                    diagnostic = self.adapter._input_failure_state.value
                    if diagnostic is not None:
                        code = 'input_geometry_changed' if diagnostic['stage'] == 'geometry' else 'input_focus_changed'
                        raise ScannerError(code,'target changed',details={'input_failure':diagnostic}) from exc
                    raise ScannerError('input_transition_unverified','cannot safely repeat the operation') from exc
            except ScannerError as exc:
                diagnostic = exc.details.get('input_failure') or {}
                if exc.code == MINIMIZED:
                    control.pause(MINIMIZED)
                    verify_before_retry = True
                elif exc.code == 'input_busy':
                    # A held modifier outside the game is not game input.
                    if control.input_detected.is_set():
                        control.pause('input_detected')
                else:
                    if exc.code == FOCUS and diagnostic.get('stage') == 'occlusion':
                        point = wintypes.POINT()
                        if not call.raw.GetCursorPos(byref(point)):
                            raise
                        call.blocked_point = point
                    elif exc.code != FOCUS or diagnostic.get('stage') != 'focus':
                        raise
                    needs_focus = True
                    verify_before_retry = True
                    if call.blocked_point is not None or not focus_budget or call.game_input_sent:
                        control.pause(FOCUS)
                    else:
                        focus_budget -= 1
            finally:
                self.local.call = None
                if not call.release_owned():
                    raise ScannerError('input_release_failed','could not confirm release')
            if call.game_input_sent:
                # Navigation and detail matchers observe the resulting screen. Replaying
                # an already delivered click, drag, or posted arrow can skip a student.
                authority.observe_after_delivery = True
                try:
                    control.checkpoint(resume_effect='continue')
                finally:
                    authority.observe_after_delivery = False
                if call.cancel.is_set():
                    raise ScannerError('cancelled', 'scan cancelled')
                return True if method.__name__ == 'press_key' else None
            call.diagnosed_pause_reason = None
            self.adapter._input_failure_state.value = None


class _Call:
    def __init__(self, adapter, target, sections, cancel, control):
        self.adapter, self.target, self.sections = adapter, target, sections
        self.cancel, self.control = cancel, control
        self.pressed, self.posted, self.attached = {}, {}, set()
        self.performed = False
        self.game_input_sent = False
        self.blocked_point = None
        self.foreground_step = False
        self.global_mode = False
        self.passive_capture = False
        self.restore_target = None
        self.action = 'click'
        self.diagnosed_pause_reason = None
        self.completed = self.read_only = self.started_minimized = False
        self.input_bounds = None
        raw, _ = adapter._libraries()
        self.raw = raw
        try:
            self.hwnd = adapter._checked_hwnd(target)
            self.geometry = self.placement()
        except (ScannerError, SectionStopped) as error:
            if getattr(sections, 'policy', None) != 'session_input_v1':
                raise
            if getattr(error, 'code', None) != 'target_minimized' and adapter.diagnose(target)['status'] != 'minimized':
                raise
            self.hwnd = adapter._hwnd(target)
            self.geometry = sections.call.geometry if sections.call is not None else None
            self.started_minimized = True
        self._inside = self.inside

    def foreground_cursor(self):
        if self.started_minimized or int(self.raw.GetForegroundWindow() or 0) != self.hwnd:
            return None
        point = wintypes.POINT()
        if self.raw.GetCursorPos(byref(point)):
            return point
        return None

    def set_input_bounds(self, method, args, kwargs):
        """Keep a local visual anchor around the pending point or entire drag path."""
        if not self.geometry:
            return
        if method == 'click':
            points = [args or (kwargs.get('x_ratio'), kwargs.get('y_ratio'))]
        elif method == 'scroll':
            points = [self.target.get('_scanner_scroll_point', (.78, .55))]
        elif method == 'drag_scroll':
            points = args or (kwargs.get('start'), kwargs.get('end'))
        elif method == 'drag_path':
            points = args[0] if args else kwargs.get('path')
        else:
            return
        if not points or not all(isinstance(p, (tuple,list)) and len(p) == 2 and
                all(isinstance(v, (int,float)) and 0 <= v <= 1 for v in p) for p in points):
            return
        width, height = self.geometry[:2]
        xs = [round(p[0] * width) for p in points]
        ys = [round(p[1] * height) for p in points]
        self.input_bounds = (max(0,min(xs)-16), max(0,min(ys)-16),
                             min(width,max(xs)+17), min(height,max(ys)+17))

    def placement(self):
        width,height = self.adapter._client(self.raw,self.hwnd)
        origin = wintypes.POINT()
        if not self.raw.ClientToScreen(self.hwnd,byref(origin)):
            raise SectionStopped('input_section_unavailable','target_changed')
        return width,height,origin.x,origin.y

    def inside(self, kind, point=None):
        raw, hwnd = self.raw, self.hwnd
        try:
            current = self.adapter._checked_hwnd(self.target)
        except ScannerError as exc:
            if exc.code == 'target_minimized' and getattr(self.sections, 'policy', None) == 'session_input_v1':
                return False
            raise
        if current != hwnd or self.placement() != self.geometry:
            return True
        if kind == 'keyboard':
            other = int(raw.GetForegroundWindow() or 0)
            return int(raw.GetAncestor(other,2) or other or 0) == hwnd
        hit = int(raw.WindowFromPoint(point) or 0)
        if int(raw.GetAncestor(hit,2) or hit or 0) != hwnd: return False
        local_point = wintypes.POINT(point.x,point.y)
        if not raw.ScreenToClient(hwnd,byref(local_point)): return True
        return 0 <= local_point.x < self.geometry[0] and 0 <= local_point.y < self.geometry[1]

    def sample(self):
        self.background_check()
        state = self.sections.snapshot()
        if not self.global_mode and state is not None and state['state'] in {'arming','active'}:
            self.adapter._guard.configure_scope(None, self.control.input_detected if self.control else None)
            self.global_mode = True
        data = self.adapter._guard.observation()
        data['buttons_clear'] = self.adapter._modifiers_clear(self.raw)
        return data

    def background_check(self):
        self.sections.ensure_open()
        if self.cancel.is_set(): raise SectionStopped('cancelled','cancelled')
        if not self.adapter._guard.available: raise SectionStopped('input_section_unavailable','failed')
        if self.control is not None and self.control.input_detected.is_set():
            raise SectionStopped('input_detected','interrupted')
        if self.adapter._checked_hwnd(self.target) != self.hwnd or self.placement() != self.geometry:
            self.diagnostic('geometry')
            raise SectionStopped('input_section_unavailable','target_changed')

    def diagnostic(self,stage,**kwargs):
        self.diagnosed_pause_reason = None
        capture = getattr(self.adapter,'_input_failure',None)
        if callable(capture):
            failure = capture(self.raw,self.target,self.hwnd,self.action,stage,**kwargs)
            from core.scanner_input_diagnostics import input_failure
            # The adapter retains the first terminal diagnostic. Its return value
            # describes this decision, including after an explicit approval retry.
            if not isinstance(failure, ScannerError):
                return
            try:
                diagnostic = input_failure(failure.details.get('input_failure'))
            except ValueError:
                return
            if diagnostic['stage'] == stage:
                self.diagnosed_pause_reason = ('input_geometry_changed' if stage == 'geometry'
                                               else 'input_focus_changed')

    def pause_reason(self, stopped):
        # The pause controller preserves an already requested/acknowledged cause.
        if stopped.reason == 'input_section_unavailable' and stopped.outcome == 'target_changed':
            return self.diagnosed_pause_reason or stopped.reason
        return stopped.reason

    @staticmethod
    def direct_error_reason(error):
        # Use only this exception's evidence, before the retained terminal
        # diagnostic is attached below. A code alone is not an observation.
        if not isinstance(error, ScannerError) or error.code not in {'input_focus_changed', 'input_geometry_changed'}:
            return None
        from core.scanner_input_diagnostics import input_failure
        try:
            diagnostic = input_failure(error.details.get('input_failure'))
        except ValueError:
            return None
        reason = 'input_geometry_changed' if diagnostic['stage'] == 'geometry' else 'input_focus_changed'
        return reason if error.code == reason else None

    def check(self, *, focus=False, hit=False):
        self.background_check()
        if getattr(self.sections, 'policy', None) != 'session_input_v1':
            self.sections.observe(**self.sample())
            self.sections.authorize()
        if focus:
            foreground = int(self.raw.GetForegroundWindow() or 0)
            if foreground != self.hwnd:
                self.diagnostic('focus',foreground=foreground)
                raise SectionStopped('input_section_unavailable','target_changed')
        if hit:
            point = wintypes.POINT()
            if not self.raw.GetCursorPos(byref(point)):
                raise SectionStopped('input_section_unavailable','target_changed')
            self.check_hit(point)

    def check_hit(self,point):
        other = int(self.raw.WindowFromPoint(point) or 0)
        root = int(self.raw.GetAncestor(other,2) or other or 0)
        if root != self.hwnd:
            self.blocked_point = wintypes.POINT(point.x, point.y)
            self.diagnostic('occlusion',foreground=int(self.raw.GetForegroundWindow() or 0),hit=other,hit_root=root)
            raise SectionStopped('input_section_unavailable','target_changed')

    @staticmethod
    def key(event):
        if event.type == 1:
            return ('key',int(event.ki.wVk),int(event.ki.wScan)), bool(event.ki.dwFlags & 2)
        flags = int(event.mi.dwFlags)
        if flags & 2: return ('left',), False
        if flags & 4: return ('left',), True
        return None, False

    def send(self, raw, count, events, size):
        records = [(events[i],*self.key(events[i])) for i in range(count)]
        release = bool(records) and all(up and token in self.pressed for _,token,up in records)
        if not release:
            self.check(focus=True, hit=any(event.type == 0 for event,_,_ in records))
            if any(up and token not in self.pressed and not any(t == token and not u for _,t,u in records[:i]) for i,(_,token,up) in enumerate(records)):
                raise SectionStopped('input_section_unavailable','failed')
        inserted = raw.SendInput(count,events,size)
        if type(inserted) is not int or not 0 <= inserted <= count: raise SectionStopped('input_section_unavailable','failed')
        if (getattr(self.sections, 'policy', None) == 'session_input_v1' and
                any(event.type == 0 and event.mi.dwFlags & 1 for event, _, _ in records[:inserted])):
            self.sections.previous_cursor = None
        for event,token,up in records[:inserted]:
            if token is not None:
                if up: self.pressed.pop(token,None)
                else: self.pressed[token] = (event,size)
        self.performed |= inserted > 0 and not release
        self.game_input_sent |= inserted > 0 and not release
        return inserted

    def post(self, raw, hwnd, message, wp, lp):
        token = (hwnd, message-1, wp) if message in {0x101,0x202} else (hwnd,message,wp)
        # Mouse-up wparam omits MK_LBUTTON; normalize its token.
        if message in {0x201,0x202}: token = (hwnd,0x201,0)
        up = message in {0x101,0x202}
        release = up and token in self.posted
        if not release:
            if getattr(self.sections, 'policy', None) == 'session_input_v1':
                student_arrow = (self.target.get('student_scan_mode') == 'full'
                                 and message == 0x100 and wp in (0x25, 0x27))
                if not student_arrow:
                    if self.foreground_step:
                        foreground = int(raw.GetForegroundWindow() or 0)
                        if foreground != self.hwnd:
                            self.diagnostic('focus', foreground=foreground)
                            raise SectionStopped('input_section_unavailable', 'target_changed')
                    raise ScannerError('input_transition_unverified', 'foreground operation could not be confirmed')
                # The reference capture can outlive the entry-time focus check.
                self.check(focus=True)
            elif self.global_mode: self.check()
            else: self.background_check()
            if up: raise SectionStopped('input_section_unavailable','failed')
        result = raw.PostMessageW(hwnd,message,wp,lp)
        if result:
            if up: self.posted.pop(token,None)
            elif message in {0x100,0x201}: self.posted[token] = (hwnd,message,wp,lp)
        self.performed |= bool(result) and not release
        self.game_input_sent |= bool(result) and not release
        return result

    def release_owned(self):
        # Native caller also releases in finally; this catches early exceptions.
        from core.windows_scanner_adapter import _INPUT, _KEYBDINPUT, _MOUSEINPUT
        from ctypes import sizeof
        for token,(event,size) in list(self.pressed.items()):
            release = (_INPUT(type=1,ki=_KEYBDINPUT(wVk=event.ki.wVk,wScan=event.ki.wScan,dwFlags=event.ki.dwFlags|2))
                       if event.type == 1 else _INPUT(type=0,mi=_MOUSEINPUT(dwFlags=4)))
            try:
                if self.raw.SendInput(1,(_INPUT*1)(release),sizeof(_INPUT)) == 1: self.pressed.pop(token,None)
            except (OSError,AttributeError,TypeError): pass
        for token,(hwnd,message,wp,lp) in list(self.posted.items()):
            try:
                if self.raw.PostMessageW(hwnd,message+1,0 if message == 0x201 else wp,lp | ((1<<30)|(1<<31)) if message == 0x100 else lp):
                    self.posted.pop(token,None)
            except (OSError,AttributeError,TypeError): pass

        for pair in list(self.attached):
            try:
                if self.raw.AttachThreadInput(*pair,False): self.attached.discard(pair)
            except (OSError,AttributeError,TypeError): pass
        return not (self.pressed or self.posted or self.attached)


def run_transaction(port, target, cancel, callback, *, operation='panel_transaction'):
    """Group a verified open/read/close transaction into one explicit grant."""
    sections = target.get('_scanner_input_sections')
    if sections is None:
        return callback()
    if port is None or not callable(getattr(port, '_cooperative', None)):
        raise ScannerError('input_section_unavailable','capture port has no cooperative input boundary')
    if getattr(sections, 'policy', None) == 'session_input_v1':
        # Each native operation in this callback owns its own resumable boundary.
        # Earlier operations in a panel open/read/close sequence must never replay.
        return callback()
    from core.scan_context import ScanContext
    context = ScanContext.of(target).replace(cancel=cancel)
    def transaction(adapter, admitted_target):
        return callback()
    transaction.__name__ = operation
    return port._cooperative().execute(context,transaction,(),{},physical=True)
