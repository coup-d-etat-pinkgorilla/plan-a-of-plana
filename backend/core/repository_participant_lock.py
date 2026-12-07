"""Root guard before compatibility store markers; known crashed owners are recoverable."""
from contextlib import contextmanager
from dataclasses import dataclass
import json
import os
from pathlib import Path
import threading
import time
import uuid

from core.repository_dto import canonical_json
from core.repository_transaction import Lease, acquire, release

MARKERS = ('.tactical.lock', '.tactical-v2.lock', '.tactical-share-v1.lock')
# AW-68: the temporary account folders a tutorial cleanup is erasing right now, each with its record callback.
_reclaiming = {}
_reclaiming_mutex = threading.Lock()


def _owned(value, name):
    return (isinstance(value, dict) and set(value) == {'version', 'owner', 'marker'}
            and type(value['version']) is int and value['version'] == 1
            and value['owner'] == 'repository_participant' and value['marker'] == name)


def _lock_text(name):
    return canonical_json({'version': 1, 'owner': 'repository_participant', 'marker': name}).encode('utf-8')


def _folder_key(root):
    return os.path.normcase(str(Path(root).resolve()))


@contextmanager
def reclaim_cut_off_markers(folder: Path, report):
    """AW-68: while the caller erases the temporary account folder `folder`, a lock found there empty or cut off when
    the folder's OS guard is newly taken is removed and passed to report(name, size). Never for any other folder."""
    key = _folder_key(folder)
    with _reclaiming_mutex:
        _reclaiming[key] = report
    try:
        yield
    finally:
        with _reclaiming_mutex:
            _reclaiming.pop(key, None)


def _cut_off(marker, name):
    """The lock's bytes when it is empty or the start of this lock's text (an interrupted write), else None."""
    expected = _lock_text(name)
    try:
        with marker.open('rb') as stream:
            raw = stream.read(len(expected) + 1)
    except OSError:
        return None
    return raw if len(raw) < len(expected) and expected.startswith(raw) else None


def discard_stale_participants_locked(root: Path) -> None:
    """The caller has newly acquired the OS guard, excluding live participants.

    A crash can precede journal creation or follow journal removal. Normal reads
    also reclaim our exact owned markers in these two cases; manual markers stay.
    Reentrant root acquisitions never run this cleanup while markers are live.
    In a temporary account folder under cleanup, a marker an older build left empty
    or cut off is reclaimed as well (AW-68); everywhere else it stays.
    """
    with _reclaiming_mutex:
        report = _reclaiming.get(_folder_key(root))
    for name in MARKERS:
        marker = root / name
        if marker.is_symlink() or not marker.exists():
            continue
        try:
            known = _owned(json.loads(marker.read_text(encoding='utf-8')), name)
        except (OSError, ValueError, UnicodeError):
            known = False
        if known:
            marker.unlink()
            continue
        raw = _cut_off(marker, name) if report is not None else None
        if raw is not None:
            marker.unlink()
            report(name, len(raw))


def _publish(temporary, marker):
    # On Windows a rename never replaces an existing file, like the O_EXCL creation it stands in for. Retry only a
    # brief sharing conflict on the freshly written file, as replace_repository_file does.
    delays = iter((0.01, 0.025, 0.05, 0.1))
    while True:
        try:
            os.rename(temporary, marker)
            return
        except PermissionError as error:
            if os.name != 'nt' or getattr(error, 'winerror', None) not in (5, 32, 33):
                raise
            delay = next(delays, None)
            if delay is None:
                raise
            time.sleep(delay)


@dataclass
class ParticipantLease:
    guard: Lease
    marker: Path
    descriptor: int


def acquire_participant(root: Path, name: str, error_type) -> ParticipantLease:
    assert name in MARKERS
    guard = acquire(root, error_type)
    marker = guard.root / name
    temporary = marker.with_name(f'{name}.{uuid.uuid4().hex}.tmp')
    descriptor = -1
    owned = False
    try:
        if marker.is_symlink() or marker.resolve() != marker:
            raise error_type('corrupt_data', 'participant marker is not a canonical path')
        if marker.exists():
            # New OS guard acquisitions already removed our crashed markers.
            # A marker surviving a reentrant guard may still be owned by this
            # thread; never unlink it while its participant lease is live.
            raise error_type('repository_busy', 'a participant lock already exists', retryable=True)
        # AW-68: written in full under a temporary name and then renamed into place, so an interrupted write never
        # leaves an empty or cut-off lock under the lock's own name.
        with temporary.open('xb') as stream:
            stream.write(_lock_text(name))
            stream.flush()
            os.fsync(stream.fileno())
        _publish(temporary, marker)
        owned = True
        descriptor = os.open(marker, os.O_RDONLY)
        return ParticipantLease(guard, marker, descriptor)
    except Exception:
        try:
            if descriptor >= 0:
                os.close(descriptor)
            if owned:
                marker.unlink(missing_ok=True)
            temporary.unlink(missing_ok=True)
        finally:
            release(guard)
        raise


def release_participant(lease: ParticipantLease) -> None:
    try:
        try:
            os.close(lease.descriptor)
        finally:
            lease.marker.unlink(missing_ok=True)
    except OSError as error:
        raise lease.guard.error_type('persistence_failed', 'participant lock cleanup failed', retryable=True) from error
    finally:
        release(lease.guard)
