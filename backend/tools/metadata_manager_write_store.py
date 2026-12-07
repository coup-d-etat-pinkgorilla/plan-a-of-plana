"""MMC writes: where records live, path checks, the per-target OS lock, atomic replace, record format.

Only fixed relative paths are written. Nothing here migrates, initialises or creates a user root:
the default v7 user folder must already be recognised (the app ran once), otherwise writes stay off.

Records schema 2 (MMC M1, regen design §3 · §9): a new section student_additions holds the new-student approvals of
contract developer-tools-metadata-additions-v1. A schema 1 file is read as schema 2 with no student additions and is
written as schema 2 by the next write of any section (a developer-tool file, so no older reader has to keep working).
"""
from __future__ import annotations

from contextlib import contextmanager
from copy import deepcopy
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import secrets
import stat
import time

from tools.metadata_manager_read import ReadError, digest

RECORDS_RELATIVE = 'developer-tools/metadata-manager/review-records.json'
RECORDS_STORAGE = {'kind': 'user_folder', 'display': RECORDS_RELATIVE}
SCHEMA_VERSION = 2
SECTIONS_V1 = ('acknowledged', 'changes', 'bundles')
SECTIONS = SECTIONS_V1 + ('student_additions',)
SECTION_LIMITS = {'acknowledged': 4096, 'changes': 4096, 'bundles': 256, 'student_additions': 512}
RECORD_ID = re.compile(r'[a-zA-Z0-9_.:-]{1,256}')
# student_additions (schema 2): one closed entry per student candidate, keyed by its candidate id.
STUDENT_ENTRY = ('state', 'character_id', 'to_version_id', 'character_row_sha256', 'student_id', 'display_name',
                 'group', 'variant', 'has_favorite_item', 'kr_release', 'reason', 'subject_digest', 'recorded_at')
STUDENT_CANDIDATE = re.compile(r'cand\.student\.([0-9]{1,12})')
VERSION_ID = re.compile(r'jp-[a-z0-9][a-z0-9._-]{0,125}')
STUDENT_ID = re.compile(r'[a-z][a-z0-9]*(?:_[a-z0-9]+)*')
SHORT_TEXT = re.compile(r'[^\x00-\x1f\x7f]{1,100}')
KR_RELEASE = re.compile(r'20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])|released')
SHA = re.compile(r'[a-f0-9]{64}')
DATE_TIME = re.compile(r'\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(\.\d+)?Z')
LINE_TEXT = re.compile(r'[^\x00-\x1f\x7f]{1,4096}')
MAX_REVISION = 2**31 - 1
LOCK_WAIT_SECONDS = 2.0
TEMP_SUFFIX = '.mmc-tmp'
_REPARSE_POINT = 0x400

NO_USER_FOLDER = '앱을 한 번 실행해 사용자 폴더를 만든 뒤 쓸 수 있습니다.'
LINKED_FOLDER = '저장 위치에 연결(링크) 폴더가 있어 쓰지 않습니다.'
INVALID_FILE = '저장 파일 형식이 맞지 않아 덮어쓰지 않습니다.'
BUSY = '다른 쓰기가 진행 중입니다. 잠시 뒤 다시 시도하세요.'
STALE = '다른 곳에서 자료가 바뀌었습니다. 다시 읽은 뒤 시도하세요.'


class Location:
    """Records root and file, or the Korean reason why record writes are off."""

    def __init__(self, root, path, reason):
        self.root, self.path, self.reason = root, path, reason


def _is_link(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    return stat.S_ISLNK(info.st_mode) or bool(getattr(info, 'st_file_attributes', 0) & _REPARSE_POINT)


def checked_target(root, relative):
    """root/relative after refusing links on every existing component and any escape from root."""
    root = Path(root)
    relative = Path(relative)
    parts = relative.parts
    if not parts or '..' in parts or any(Path(part).anchor for part in parts):
        raise ReadError('Internal', '저장 경로가 올바르지 않습니다.')
    current = root
    if _is_link(current):
        raise ReadError('Unavailable', LINKED_FOLDER)
    for part in parts:
        current = current / part
        if _is_link(current):
            raise ReadError('Unavailable', LINKED_FOLDER)
    # Resolve an existing prefix. On Windows non-strict resolution of a missing
    # file can switch to extended-path spelling while another writer creates its parent.
    resolved_root = root.resolve(strict=True)
    probe = current
    while probe != root:
        try:
            resolved = probe.resolve(strict=True)
        except FileNotFoundError:
            probe = probe.parent
            continue
        if resolved_root not in resolved.parents:
            raise ReadError('Unavailable', LINKED_FOLDER)
        break
    return current


def records_location(environ):
    """Where review records live (D1 = user folder). Never creates the user root."""
    from core.user_state_migration import user_root
    explicit = bool(environ.get('BA_PLANNER_USER_DIR'))
    root = user_root(environ)
    if _is_link(root):
        return Location(None, None, LINKED_FOLDER)
    if not root.is_dir():
        return Location(None, None, NO_USER_FOLDER)
    if not explicit and not ((root / '.v7-migration.json').is_file() or (root / 'repository/catalog.json').is_file()):
        # A v7 root the app has not set up yet: writing here would make the next app start refuse
        # the migration (v7_destination_unrecognised), so stay off instead.
        return Location(None, None, NO_USER_FOLDER)
    try:
        path = checked_target(root, RECORDS_RELATIVE)
    except ReadError as error:
        return Location(None, None, error.message)
    return Location(root, path, None)


def empty_records():
    return {'schema_version': SCHEMA_VERSION, 'revision': 0, 'acknowledged': {}, 'changes': {}, 'bundles': {},
            'student_additions': {}}


def _closed(value, keys):
    if type(value) is not dict or set(value) != set(keys):
        raise ValueError('closed object')


def _optional_text(value):
    return value is None or type(value) is str and SHORT_TEXT.fullmatch(value) is not None


def _check_student(key, entry):
    """One student_additions entry (contract developer-tools-metadata-additions-v1 approval, stored form)."""
    _closed(entry, STUDENT_ENTRY)
    match = STUDENT_CANDIDATE.fullmatch(key)
    cid = entry['character_id']
    sid = entry['student_id']
    approved = entry['state'] == 'approved'
    ok = (match is not None and type(cid) is int and int(match[1]) == cid and entry['state'] in ('approved', 'held')
          and type(entry['to_version_id']) is str and VERSION_ID.fullmatch(entry['to_version_id']) is not None
          and not entry['to_version_id'].endswith('.')
          and (sid is None or type(sid) is str and STUDENT_ID.fullmatch(sid) is not None and 2 <= len(sid) <= 32)
          and all(_optional_text(entry[field]) for field in ('display_name', 'group', 'variant', 'reason'))
          and entry['has_favorite_item'] in (None, 'yes', 'no')
          and (entry['kr_release'] is None or type(entry['kr_release']) is str
               and KR_RELEASE.fullmatch(entry['kr_release']) is not None))
    if approved:  # an approval names the student completely; a hold may keep the names it released
        ok = ok and None not in (sid, entry['display_name'], entry['group'], entry['has_favorite_item'])
        ok = ok and type(entry['character_row_sha256']) is str and SHA.fullmatch(entry['character_row_sha256'])
    else:
        ok = ok and entry['has_favorite_item'] is None and entry['reason'] is not None and (
            entry['character_row_sha256'] is None or type(entry['character_row_sha256']) is str
            and SHA.fullmatch(entry['character_row_sha256']) is not None)
    return bool(ok)


def _check_entry(section, entry, key=None):
    if section == 'student_additions':
        ok = _check_student(key, entry)
    elif section == 'acknowledged':
        _closed(entry, ('reason', 'subject_digest', 'recorded_at'))
        ok = type(entry['reason']) is str and LINE_TEXT.fullmatch(entry['reason'])
    elif section == 'changes':
        _closed(entry, ('state', 'reason', 'subject_digest', 'recorded_at'))
        ok = entry['state'] in ('approved', 'held') and (
            entry['reason'] is None or type(entry['reason']) is str and LINE_TEXT.fullmatch(entry['reason']))
    else:
        _closed(entry, ('checked', 'subject_digest', 'recorded_at'))
        ok = type(entry['checked']) is bool
    if not (ok and type(entry['subject_digest']) is str and SHA.fullmatch(entry['subject_digest'])
            and type(entry['recorded_at']) is str and DATE_TIME.fullmatch(entry['recorded_at'])):
        raise ValueError('record entry')


def validate_records(value):
    """The records document in schema 2; a schema 1 document comes back as schema 2 with no student additions."""
    if type(value) is dict and type(value.get('schema_version')) is int and value['schema_version'] == 1:
        _closed(value, ('schema_version', 'revision') + SECTIONS_V1)
        value = dict(value, schema_version=SCHEMA_VERSION, student_additions={})
    _closed(value, ('schema_version', 'revision') + SECTIONS)
    if type(value['schema_version']) is not int or value['schema_version'] != SCHEMA_VERSION:
        raise ValueError('schema_version')
    if type(value['revision']) is not int or not 0 <= value['revision'] <= MAX_REVISION:
        raise ValueError('revision')
    for section in SECTIONS:
        entries = value[section]
        if type(entries) is not dict or len(entries) > SECTION_LIMITS[section]:
            raise ValueError(section)
        for key, entry in entries.items():
            if not RECORD_ID.fullmatch(key):
                raise ValueError('record id')
            _check_entry(section, entry, key)
    return value


def _no_duplicates(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('duplicate key')
        result[key] = value
    return result


def parse_records(raw):
    def reject(_):
        raise ValueError('non-finite number')
    value = json.loads(raw.decode('utf-8'), object_pairs_hook=_no_duplicates, parse_constant=reject)
    return validate_records(value)


def load_records(path):
    """(records, pin, state): state is 'missing' (no file yet), 'ok' or 'invalid'."""
    if path is None:
        return None, None, 'unavailable'
    try:
        raw = path.read_bytes()
    except FileNotFoundError:
        return empty_records(), None, 'missing'
    pin = sha256(raw).hexdigest()
    try:
        return parse_records(raw), pin, 'ok'
    except (ValueError, UnicodeError):
        return None, pin, 'invalid'


def read_records(environ):
    """(records, state) of the user's review records, read-only — the public read for XB's recipe tool (regen design
    X1). records is a schema 2 document (a missing file reads as empty); state is 'ok', 'missing', 'invalid' or the
    Korean reason why the user folder cannot be used (then records is None)."""
    location = records_location(environ)
    if location.reason is not None:
        return None, location.reason
    records, _pin, state = load_records(location.path)
    return (deepcopy(records) if records is not None else None), state


def serialize(value):
    return (json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + '\n').encode('utf-8')


def now_text(clock=None):
    moment = clock() if clock else datetime.now(timezone.utc)
    return moment.astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def check_subject(item):
    return digest({'id': item['id'], 'value': item['value'], 'diff_from': item['diff_from'],
                   'diff_to': item['diff_to'], 'kind': item['status']['kind'], 'code': item['status']['code']})


def change_subject(change):
    return digest({key: change[key] for key in ('id', 'kind', 'target', 'field', 'before', 'after', 'deleted', 'level')})


def bundle_subject(bundle, version, data_version):
    return digest({'id': bundle['id'], 'label': bundle['label'], 'version': version, 'data_version': data_version})


def with_entries(records, section, entries):
    """A new records document with entries replaced in one section and the revision raised by one."""
    updated = deepcopy(records)
    updated[section].update(deepcopy(entries))
    if updated['revision'] >= MAX_REVISION:
        raise ReadError('Unavailable', INVALID_FILE)
    updated['revision'] += 1
    if len(updated[section]) > SECTION_LIMITS[section]:
        raise ReadError('Unavailable', '기록이 너무 많아 더 쓰지 않습니다.')
    return validate_records(updated)


def lock_key(target):
    """First 16 hex of SHA-256 over the normalised absolute target path (CF 18:38 condition 5)."""
    return sha256(os.path.normcase(os.path.abspath(str(target))).encode('utf-8')).hexdigest()[:16]


_KERNEL32 = None


def _kernel32():
    global _KERNEL32
    if _KERNEL32 is None:
        import ctypes
        from ctypes import wintypes
        kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)
        kernel32.CreateMutexW.argtypes = (wintypes.LPVOID, wintypes.BOOL, wintypes.LPCWSTR)
        kernel32.CreateMutexW.restype = wintypes.HANDLE
        kernel32.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        kernel32.WaitForSingleObject.restype = wintypes.DWORD
        kernel32.ReleaseMutex.argtypes = (wintypes.HANDLE,)
        kernel32.ReleaseMutex.restype = wintypes.BOOL
        kernel32.CloseHandle.argtypes = (wintypes.HANDLE,)
        kernel32.CloseHandle.restype = wintypes.BOOL
        _KERNEL32 = kernel32
    return _KERNEL32


_WAIT_OBJECT_0, _WAIT_ABANDONED, _WAIT_TIMEOUT = 0x0, 0x80, 0x102


@contextmanager
def _windows_mutex(name, wait):
    kernel32 = _kernel32()
    handle = kernel32.CreateMutexW(None, False, name)
    if not handle:
        raise ReadError('Internal', '쓰기 잠금을 만들지 못했습니다.')
    acquired = False
    try:
        result = kernel32.WaitForSingleObject(handle, int(wait * 1000))
        # WAIT_ABANDONED: the previous owner died while holding it; we own it now and the
        # snapshot check that follows decides whether the write may go ahead.
        if result in (_WAIT_OBJECT_0, _WAIT_ABANDONED):
            acquired = True
        elif result == _WAIT_TIMEOUT:
            raise ReadError('Busy', BUSY)
        else:
            raise ReadError('Internal', '쓰기 잠금을 확인하지 못했습니다.')
        yield
    finally:
        if acquired:
            kernel32.ReleaseMutex(handle)
        kernel32.CloseHandle(handle)


@contextmanager
def _posix_lock(directory, wait):
    import fcntl
    descriptor = os.open(directory, os.O_RDONLY)
    try:
        deadline = time.monotonic() + wait
        while True:
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise ReadError('Busy', BUSY) from None
                time.sleep(0.05)
        try:
            yield
        finally:
            fcntl.flock(descriptor, fcntl.LOCK_UN)
    finally:
        os.close(descriptor)


@contextmanager
def target_lock(target, root, *, wait=None):
    """Serialise writers of one target file; no lock file is created next to the target."""
    wait = LOCK_WAIT_SECONDS if wait is None else wait
    if os.name == 'nt':
        with _windows_mutex('Local\\BAPlanner.MetadataManager.' + lock_key(target), wait):
            yield
    else:
        with _posix_lock(Path(root), wait):
            yield


def current_pin(path):
    try:
        return sha256(path.read_bytes()).hexdigest()
    except FileNotFoundError:
        return None


def atomic_write(target, data, *, replace=os.replace):
    """Write data to target through a same-folder temporary file; the original stays on failure."""
    directory = target.parent
    directory.mkdir(parents=True, exist_ok=True)
    prefix = '.' + target.name + '.'
    # The caller holds the target lock, so a leftover temporary for this target is a dead writer's.
    for leftover in directory.glob(prefix + '*' + TEMP_SUFFIX):
        if leftover.is_file() and not _is_link(leftover):
            leftover.unlink()
    temporary = directory / f'{prefix}{os.getpid()}-{secrets.token_hex(4)}{TEMP_SUFFIX}'
    try:
        with open(temporary, 'xb') as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        replace(temporary, target)
    except BaseException:
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass
        raise


def write_bytes(target, data, *, replace=os.replace):
    try:
        atomic_write(target, data, replace=replace)
    except PermissionError:
        raise ReadError('Busy', '다른 프로그램이 파일을 쓰고 있습니다. 잠시 뒤 다시 시도하세요.') from None
    except OSError:
        raise ReadError('Internal', '저장하지 못했습니다. 원래 파일은 그대로입니다.') from None
