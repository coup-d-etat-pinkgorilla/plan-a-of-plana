"""Answer startup requests while the original-preserving migration is running."""
from threading import Event, RLock, Thread
from time import monotonic

from core.protocol_envelope_v1 import trusted_request
from core.user_state_migration import MigrationBlockedProtocol, MigrationCancelled, UserStateMigrationError

MIGRATING_MESSAGE = '이전 자료를 옮기는 중입니다. 앱을 종료하지 말고 잠시 기다려 주세요.'
# f1r (CM 2026-12-04 19:25): a fresh install has nothing to move. Its check of an empty folder and
# publication of an empty copy are awaited this long instead of answered with user_data_migrating.
NOTHING_FOUND_WAIT = 2.0


class MigrationStartupProtocol:
    def __init__(self, factory, migrate, *, initial_wait=0.025, nothing_found_wait=NOTHING_FOUND_WAIT):
        self._factory = factory
        self._migrate = migrate
        self._wait = initial_wait
        self._nothing_found_wait = nothing_found_wait
        self._lock = RLock()
        self._done = Event()
        self._cancel = Event()
        self._closed = False
        self._protocol = None
        self._sink = None
        self._blocked = None
        self._status = {'phase': 'checking', 'completed_files': None, 'total_files': None,
                        'completed_bytes': None, 'total_bytes': None}
        self._worker = Thread(target=self._run, name='user-data-migration', daemon=True)
        self._worker.start()

    def _progress(self, status):
        with self._lock:
            self._status = dict(status)

    def _nothing_found(self):
        """No legacy file counted yet, or none to move (copying/verifying zero files)."""
        with self._lock:
            status = self._status
        return status.get('total_files') == 0 or (status.get('phase') == 'checking'
                                                   and not status.get('completed_files'))

    def _run(self):
        try:
            self._migrate(progress=self._progress, cancelled=self._cancel.is_set)
        except MigrationCancelled:
            pass  # Closing this process never publishes partial state.
        except (OSError, UserStateMigrationError) as error:
            with self._lock:
                self._blocked = MigrationBlockedProtocol(error)
        except Exception:
            with self._lock:
                self._blocked = MigrationBlockedProtocol(UserStateMigrationError('user_data_migration_failed'))
        finally:
            self._done.set()

    def bind_event_sink(self, sink):
        with self._lock:
            self._sink = sink
            protocol = self._protocol
        if protocol is not None:
            bind = getattr(protocol, 'bind_event_sink', None)
            if callable(bind):
                bind(sink)

    def handle(self, message):
        request = trusted_request(message)
        if request is None:
            return None
        # Fast failures/explicit roots keep their existing first-response shape.
        self._done.wait(self._wait)
        # Until a file to move is counted, wait (bounded) for the migration to end; a long check
        # or a real copy still answers user_data_migrating with its progress.
        deadline = monotonic() + self._nothing_found_wait
        while not self._done.is_set() and self._nothing_found():
            remaining = deadline - monotonic()
            if remaining <= 0:
                break
            self._done.wait(min(remaining, 0.01))
        with self._lock:
            if self._closed:
                return None
            if not self._done.is_set():
                details = {**self._status, 'source_kept': True, 'restart_required': False}
                return {'protocol': 1, 'id': request['id'], 'type': 'response', 'method': request['method'],
                        'payload': {'error': {'code': 'user_data_migrating', 'message': MIGRATING_MESSAGE,
                                              'retryable': True, 'details': details}}}
            if self._blocked is not None:
                return self._blocked.handle(message)
            if self._protocol is None:
                # Bind runtime data paths only after the destination is published.
                try:
                    self._protocol = self._factory()
                    bind = getattr(self._protocol, 'bind_event_sink', None)
                    if callable(bind) and self._sink is not None:
                        bind(self._sink)
                except Exception:
                    self._blocked = MigrationBlockedProtocol(UserStateMigrationError('user_data_migration_failed'))
                    return self._blocked.handle(message)
            protocol = self._protocol
        return protocol.handle(message)

    def response_queued(self, request, response):
        # Only an already dispatched application can own an input receipt.
        with self._lock:
            protocol = None if self._closed else self._protocol
        notify = getattr(protocol, 'response_queued', None)
        if callable(notify):
            notify(request, response)

    def transport_failed(self):
        # Writer-thread failure must not construct an app or wait for startup.
        self._cancel.set()
        notify = getattr(self._protocol, 'transport_failed', None)
        if callable(notify):
            notify()

    def close(self):
        with self._lock:
            if self._closed:
                return
            self._closed = True
            self._cancel.set()
            protocol = self._protocol
        self._worker.join(timeout=2)
        if protocol is not None:
            close = getattr(protocol, 'close', None)
            if callable(close):
                close()
