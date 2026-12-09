"""FD-182 process protocol router with physically isolated tutorial stores."""
from __future__ import annotations

from copy import deepcopy
from contextlib import nullcontext
from threading import RLock

from core.application_protocol_v1 import ApplicationProtocolV1
from core.protocol_envelope_v1 import is_account_read, is_discovery_read, is_static_read, trusted_request
from core.repository_store import JsonRepository, RepositoryError
from core.scanner_protocol_v1 import METHODS as SCANNER_METHODS, ScannerProtocolV1
from core.tutorial_practice_store import CLEANUP_MESSAGE, METHODS, TutorialPracticeStore
from core.tutorial_replay import TARGET, build_tutorial_scanner


class TutorialApplicationProtocol:
    def __init__(self, *, storage_root, real_factory=None, fault=None, replay_step=None):
        self.store = TutorialPracticeStore(storage_root, fault=fault)
        self.store.before_replace = self._close_practice
        self._factory = real_factory or (lambda: ApplicationProtocolV1(storage_root=storage_root))
        self._real_app = None
        self._practice_app = None
        self._practice_token = None
        self._events = lambda event: None
        self._sessions = {}
        self._step = replay_step
        self._lock = RLock()
        self._non_account_lock = RLock()

    def _real(self):
        if self._real_app is None:
            self._real_app = self._factory()
            self._real_app.bind_event_sink(self._events)
        return self._real_app

    def _practice(self):
        token = self.store.state['active']
        if token is None:
            raise RepositoryError('practice_profile_required', 'an active tutorial account is required')
        if self._practice_app is None or self._practice_token != token:
            self._close_practice()
            path, _ = self.store._owner(token)
            scanner = build_tutorial_scanner(JsonRepository(path), self._events, step=self._step)
            self._practice_app = ApplicationProtocolV1(storage_root=path, scanner_service=scanner)
            self._practice_app.bind_event_sink(self._events)
            self._practice_token = token
        return self._practice_app

    def _close_practice(self):
        if getattr(self, '_practice_app', None) is not None:
            self._practice_app.close()
            self._practice_app = None
            self._practice_token = None

    def bind_event_sink(self, sink):
        self._events = sink
        for app in (self._real_app, self._practice_app):
            if app is not None:
                app.bind_event_sink(sink)

    def response_queued(self, request, response):
        # Preserve the scanner session owner; do not create an app on callback.
        payload = request.get('payload') if isinstance(request, dict) else None
        if not isinstance(payload, dict):
            return
        session_id = payload.get('session_id')
        with self._lock:
            if not isinstance(session_id, str) or session_id not in self._sessions:
                return
            token = self._sessions[session_id]
            app = (self._real_app if token is None else
                   self._practice_app if token == self._practice_token else None)
        notify = getattr(app, 'response_queued', None)
        if callable(notify):
            notify(request, response)

    def transport_failed(self):
        # Cancel all existing owners, including a non-selected real session.
        # Do not acquire the dispatch lock on the output writer thread.
        for app in (self._real_app, self._practice_app):
            notify = getattr(app, 'transport_failed', None)
            if callable(notify):
                notify()

    def close(self):
        with self._non_account_lock, self._lock:
            try:
                self._close_practice()
                if self._real_app is not None:
                    app, self._real_app = self._real_app, None
                    app.close()
            finally:
                self.store.close()

    @staticmethod
    def _response(request, payload):
        return {'protocol': 1, 'id': request['id'], 'type': 'response', 'method': request['method'], 'payload': payload}

    def handle(self, message):
        request = trusted_request(message)
        if request is None:
            return None
        # Gate 25-d B2: the start-loaded catalog reads pass the native-work barrier like account reads; they still
        # route under self._lock, which a discovery read holds only while it picks its owner.
        barrier = (nullcontext() if is_account_read(request) or is_static_read(request)
                   else self._non_account_lock)
        with barrier:
            try:
                with self._lock:
                    try:
                        with self.store.locked():
                            self.store.refresh_locked()
                    except (RepositoryError, OSError):
                        if request['method'] not in METHODS:
                            return TutorialCleanupBlockedProtocol().handle(request)
                        raise
                    if request['method'] in METHODS:
                        result = self.store.call(request['method'], request['payload'])
                        return self._response(request, result)
                    practice = self.store.state['active'] is not None and self.store.state['selected']
                    if not is_discovery_read(request) or (practice and request['method'] in SCANNER_METHODS):
                        return self._dispatch(request)
                    # Fix the real owner under the route lock; only account reads may pass its native work.
                    app = self._real()
                return app.handle(request)
            except RepositoryError as error:
                if error.code == 'practice_cleanup_failed':
                    return TutorialCleanupBlockedProtocol().handle(request)
                if request['method'] in SCANNER_METHODS:
                    return ScannerProtocolV1._error(request['id'], request['method'], error.code, str(error))
                code = error.code
                if request['method'] in METHODS and code not in {'invalid_payload', 'profile_not_found', 'revision_conflict',
                    'idempotency_conflict', 'practice_profile_required', 'practice_session_active', 'practice_cleanup_failed', 'corrupt_data', 'storage_error'}:
                    code = 'corrupt_data' if code == 'migration_required' else 'storage_error'
                return self._response(request, {'error': {'code': code, 'message': str(error), 'retryable': error.retryable}})
            except OSError:
                return self._response(request, {'error': {'code': 'storage_error',
                    'message': 'Tutorial storage could not be updated.', 'retryable': True}})

    def _dispatch(self, request):
        method, payload = request['method'], request['payload']
        state = self.store.state
        record = state['owned'].get(state['active'])
        practice_id = record['profile_id'] if record else None
        selected = practice_id is not None and state['selected']
        # These methods validate their own exact payload before any state read.
        if method == 'repository.profile.list' and payload == {} and selected:
            result = self.store.real.list_profiles()
            result['profiles'] = [{**p, 'selected': False} for p in result['profiles']]
            result['selected_profile_id'] = practice_id
            return self._response(request, result)
        if method == 'repository.profile.current' and payload == {} and selected:
            response = self._practice().handle(request)
            response['payload']['profile']['is_practice'] = True
            return response
        if not isinstance(payload, dict):
            return self._real().handle(request)
        ids = payload.get('profile_ids', [payload.get('profile_id')])
        if not isinstance(ids, list):
            return self._real().handle(request)
        if any(isinstance(pid, str) and pid in state['retired'] and pid != practice_id for pid in ids):
            raise RepositoryError('practice_profile_required', 'the tutorial account was removed')
        scoped = practice_id is not None and practice_id in ids
        if scoped and any(pid != practice_id for pid in ids):
            raise RepositoryError('practice_profile_required', 'tutorial and real account scopes cannot be combined')
        if method in SCANNER_METHODS:
            if method == 'scanner.target.list' and payload == {} and selected:
                return self._response(request, {'targets': [deepcopy(TARGET)]})
            if method == 'scanner.recognition.status' and selected:
                return self._practice().handle(request)
            if method == 'scanner.session.start':
                virtual = payload.get('target_id') == TARGET['target_id']
                if virtual or scoped:
                    if not virtual or not scoped or not selected:
                        raise RepositoryError('practice_profile_required', 'virtual scans require the selected tutorial account')
                    if payload.get('scan_kind') == 'student' and payload.get('student_scan_mode') != 'full':
                        raise RepositoryError('invalid_payload', 'tutorial students use the full scan scenario')
                    if payload.get('scan_kind') not in {'student', 'inventory'} or (payload.get('scan_kind') == 'inventory' and payload.get('inventory_scan_profile') not in {'tech_notes', 'tactical_bd'}):
                        raise RepositoryError('invalid_payload', 'tutorial replay parameters are unsupported')
                    app = self._practice()
                else:
                    if selected:
                        raise RepositoryError('practice_profile_required', 'native scans cannot run while tutorial is selected')
                    app = self._real()
                response = app.handle(request)
                if 'session_id' in response['payload']:
                    self._sessions[response['payload']['session_id']] = state['active'] if virtual else None
                return response
            session_id = payload.get('session_id')
            if isinstance(session_id, str) and session_id in self._sessions:
                token = self._sessions[session_id]
                if token is not None:
                    if token != state['active'] or not selected or (method == 'scanner.candidate.commit' and not scoped):
                        raise RepositoryError('practice_profile_required', 'tutorial session belongs to another account or generation')
                    return self._practice().handle(request)
                if scoped or selected:
                    raise RepositoryError('practice_profile_required', 'real scanner candidates cannot enter a tutorial account')
            elif isinstance(session_id, str) and session_id.startswith('tutorial:'):
                raise RepositoryError('practice_profile_required', 'tutorial session is no longer active')
            if selected:
                return self._practice().handle(request)
            return self._real().handle(request)
        if scoped:
            if method == 'repository.profile.delete':
                raise RepositoryError('practice_profile_required', 'use tutorial end to remove the temporary account')
            result = self._practice().handle(request)
            if method == 'repository.profile.select' and 'error' not in result['payload']:
                with self.store.locked():
                    self.store.state['selected'] = True
                    self.store._save()
            return result
        result = self._real().handle(request)
        if method == 'repository.profile.select' and 'error' not in result['payload']:
            with self.store.locked():
                self.store.state['selected'] = False
                self.store._save()
        return result


class TutorialCleanupBlockedProtocol:
    """No account exposure after startup cleanup failure; safe correlated errors."""
    startup_blocked = True

    def handle(self, message):
        request = trusted_request(message)
        if request is None:
            return None
        return TutorialApplicationProtocol._response(request, {'error': {
            'code': 'practice_cleanup_failed', 'retryable': True,
            'message': CLEANUP_MESSAGE}})


def build_tutorial_application(**kwargs):
    try:
        return TutorialApplicationProtocol(**kwargs)
    except (RepositoryError, OSError):
        return TutorialCleanupBlockedProtocol()
