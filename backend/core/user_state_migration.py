"""Copy legacy user state once into v7, preserving every original byte."""
from contextlib import ExitStack, contextmanager
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import time
import uuid
import re

from core.windows_filesystem_paths import filesystem_path as _filesystem_path
from core.windows_filesystem_paths import windows_extended_name as _windows_extended_name

FOLDERS=('repository','recognition-assets','recognition-synth-cache','assets')
MIGRATION_BLOCKED_MESSAGE = (
    '사용자 자료 이관을 완료하지 못했습니다. 기존 자료는 보존되어 있습니다. '
    '오류 원인을 해결한 뒤 앱을 다시 실행해 주세요.'
)
# AW-56: the same restricted start, for a user folder or account store an app update would delete.
LOCATION_BLOCKED_MESSAGE = (
    '사용자 폴더나 계정 저장 위치가 앱 폴더 안이거나 전체 경로가 아니어서 시작하지 않았습니다. '
    '앱 업데이트 때 지워질 수 있으니 앱 폴더 밖의 전체 경로로 바꾼 뒤 다시 실행해 주세요.'
)
MIGRATION_FAILURE_REASONS = frozenset({
    'user_data_busy', 'user_data_link_not_migrated', 'user_data_folder_invalid',
    'v7_user_root_invalid', 'v7_destination_unrecognised',
    'legacy_repository_recovery_required', 'user_data_changed_during_migration',
    'user_data_io_error', 'user_data_migration_failed',
    'migration_staging_unrecognised', 'migration_staging_source_changed',
    'migration_staging_conflict', 'user_data_location_unsafe',
})
OWNER_FILE = '.v7-migration-owner.json'
# AW-40: the ownership record is written under this name and renamed into place, never written in place.
OWNER_TEMP = '.v7-migration-owner.tmp'
# AW-40 counterexample: the largest lone record read to tell whether an older build cut it off. It does not depend on
# the current source list, which may be shorter than the one that record was written for.
CUT_OFF_OWNER_LIMIT = 16 * 1024 * 1024
RECORD_TEMP = '.v7-migration-record.tmp'
OWNER_KIND = 'ba-planner-v7-user-migration'
STAGE_NAME = re.compile(r'\.v7-migration-([0-9a-f]{32})\Z')


class UserStateMigrationError(RuntimeError):
    pass


class MigrationCancelled(UserStateMigrationError):
    """A cooperative close retains a marked stage for the next process."""


def _check_cancel(cancelled):
    if cancelled is not None and cancelled():
        raise MigrationCancelled('user_data_migration_cancelled')


def _pin(path, cancelled=None):
    digest = hashlib.sha256()
    size = 0
    with path.open('rb') as source:
        while True:
            _check_cancel(cancelled)
            block = source.read(1024 * 1024)
            if not block:
                break
            size += len(block)
            digest.update(block)
    return {'bytes': size, 'sha256': digest.hexdigest()}


def migration_failure_details(error):
    reason = str(error) if isinstance(error, UserStateMigrationError) else 'user_data_io_error'
    if reason not in MIGRATION_FAILURE_REASONS:
        reason = 'user_data_migration_failed'
    return {'reason':reason, 'source_kept':True, 'restart_required':True}


class MigrationBlockedProtocol:
    """A startup failure cannot expose an empty or partially migrated repository."""
    def __init__(self, error):
        self.details = migration_failure_details(error)

    def handle(self, message):
        from core.protocol_envelope_v1 import trusted_request
        request = trusted_request(message)
        if request is None:
            return None
        message = (LOCATION_BLOCKED_MESSAGE if self.details['reason'] == 'user_data_location_unsafe'
                   else MIGRATION_BLOCKED_MESSAGE)
        return {'protocol':1, 'id':request['id'], 'type':'response', 'method':request['method'],
                'payload':{'error':{'code':'user_data_migration_failed',
                    'message':message, 'details':dict(self.details)}}}


def legacy_user_root(environ=None):
    environ=os.environ if environ is None else environ
    return (Path(environ['LOCALAPPDATA'])/'BA Planner' if environ.get('LOCALAPPDATA')
            else Path.home()/'.ba-planner')


def user_root(environ=None):
    environ=os.environ if environ is None else environ
    return (Path(environ['BA_PLANNER_USER_DIR']).expanduser() if environ.get('BA_PLANNER_USER_DIR')
            else legacy_user_root(environ)/'v7')


def _no_link(path):
    if path.is_symlink() or getattr(path.lstat(),'st_file_attributes',0)&0x400:
        raise UserStateMigrationError('user_data_link_not_migrated')


def _inventory(root, *, cancelled=None, on_file=None):
    root = _filesystem_path(root)
    result={}
    for name in FOLDERS:
        directory=root/name
        if not directory.exists():continue
        _check_cancel(cancelled)
        _no_link(directory)
        if not directory.is_dir():raise UserStateMigrationError('user_data_folder_invalid')
        for path in directory.rglob('*'):
            _check_cancel(cancelled)
            _no_link(path)
            if path.is_file():
                relative=path.relative_to(root).as_posix()
                # Guard files belong to the old process, never to the copy.
                if path.name in {'.repository.guard','.repository.lock'}:continue
                result[relative]=_pin(path, cancelled)
                if on_file is not None:
                    on_file(result[relative]['bytes'])
    return result


@contextmanager
def _guard(path):
    # The persistent file is an anchor; only the held OS lock means "busy".
    path = _filesystem_path(path)
    descriptor=os.open(path,os.O_CREAT|os.O_RDWR,0o600)
    acquired=False
    try:
        if os.fstat(descriptor).st_size==0:os.write(descriptor,b'0')
        os.lseek(descriptor,0,os.SEEK_SET)
        try:
            if os.name=='nt':
                import msvcrt
                msvcrt.locking(descriptor,msvcrt.LK_NBLCK,1)
            else:
                import fcntl
                fcntl.flock(descriptor,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except OSError as error:
            raise UserStateMigrationError('user_data_busy') from error
        acquired=True
        yield
    finally:
        if acquired:
            os.lseek(descriptor,0,os.SEEK_SET)
            if os.name=='nt':
                import msvcrt
                msvcrt.locking(descriptor,msvcrt.LK_UNLCK,1)
            else:
                import fcntl
                fcntl.flock(descriptor,fcntl.LOCK_UN)
        os.close(descriptor)


def _source_identity(legacy):
    return hashlib.sha256(os.path.normcase(str(legacy.resolve())).encode('utf-8')).hexdigest()


def _owner_record(legacy, staging, files):
    return {'schemaVersion': 1, 'kind': OWNER_KIND, 'stage_id': STAGE_NAME.fullmatch(staging.name)[1],
            'source_identity': _source_identity(legacy), 'files': files}


def _validate_stage(staging, legacy, files):
    """Never reuse a marked stage containing unknown files or linked paths."""
    _no_link(staging)
    if not staging.is_dir() or staging.resolve().parent != legacy.resolve():
        raise UserStateMigrationError('migration_staging_unrecognised')
    owner = staging / OWNER_FILE
    _no_link(owner)
    expected = _owner_record(legacy, staging, files)
    marker_limit = len(json.dumps(expected, sort_keys=True).encode('utf-8')) + 4096
    if not owner.is_file() or owner.stat().st_size > marker_limit:
        raise UserStateMigrationError('migration_staging_unrecognised')
    try:
        record = json.loads(owner.read_bytes())
    except (ValueError, OSError):
        raise UserStateMigrationError('migration_staging_unrecognised') from None
    if not isinstance(record, dict) or set(record) != set(expected):
        raise UserStateMigrationError('migration_staging_unrecognised')
    if any(json.dumps(record[key], sort_keys=True) != json.dumps(expected[key], sort_keys=True)
           for key in expected if key != 'files'):
        raise UserStateMigrationError('migration_staging_unrecognised')
    if json.dumps(record['files'], sort_keys=True) != json.dumps(files, sort_keys=True):
        raise UserStateMigrationError('migration_staging_source_changed')
    copied_record = {'schemaVersion': 1, 'state': 'copied', 'source_kept': True, 'files': files}
    expected_dirs = {str(parent) for name in files for parent in PurePosixPath(name).parents
                     if str(parent) != '.'}
    for path in staging.rglob('*'):
        _no_link(path)
        relative = path.relative_to(staging).as_posix()
        if relative == OWNER_FILE:
            continue
        if relative == RECORD_TEMP and path.is_file():
            continue
        if relative == '.v7-migration.json' and path.is_file():
            try:
                if (path.stat().st_size <= marker_limit and
                        json.dumps(json.loads(path.read_bytes()), sort_keys=True) == json.dumps(copied_record, sort_keys=True)):
                    continue
            except (ValueError, OSError):
                pass
            raise UserStateMigrationError('migration_staging_unrecognised')
        if path.is_dir() and relative in expected_dirs:
            continue
        if path.is_file() and relative in files:
            continue
        raise UserStateMigrationError('migration_staging_unrecognised')


def _interrupted_owner(stage, legacy, files):
    """True for a stage whose only entry is an ownership record that is not complete JSON (AW-40).

    Older builds wrote that record in place, so a write cut off part way left it empty or partial. No payload is
    copied before the record is durable, so such a stage holds no user data: like an unmarked copy it is skipped and
    left in place. A broken record beside any other entry is not this case and still fails closed.
    """
    owner = stage / OWNER_FILE
    _no_link(owner)
    if [entry.name for entry in stage.iterdir()] != [OWNER_FILE] or not owner.is_file():
        return False
    # A cut-off record is never longer than the whole one, but that one listed the source as it was then, which may
    # have held more files than now (AW-40 counterexample). So the bound is never below CUT_OFF_OWNER_LIMIT.
    limit = max(len(json.dumps(_owner_record(legacy, stage, files), sort_keys=True).encode('utf-8')) + 4096,
                CUT_OFF_OWNER_LIMIT)
    if owner.stat().st_size > limit:
        return False
    try:
        json.loads(owner.read_bytes())
    except ValueError:
        return True
    return False


def _discard_fresh_stage(staging, legacy):
    """Remove this invocation's fresh stage when its ownership record could not be written (AW-40).

    It holds at most that record, complete or cut off, and never payload; a stage holding anything else is left.
    The next start skips an unmarked stage anyway, so a failed removal only leaves it in place.
    """
    try:
        _no_link(staging)
        if staging.resolve().parent != legacy or not STAGE_NAME.fullmatch(staging.name):
            return
        entries = list(staging.iterdir())
        if any(entry.name not in (OWNER_TEMP, OWNER_FILE) or entry.is_symlink() or not entry.is_file()
               for entry in entries):
            return
        for entry in entries:
            entry.unlink()
        staging.rmdir()
    except (OSError, UserStateMigrationError):
        pass  # the write error is what this start reports


def _select_staging(legacy, files):
    owned = []
    for path in legacy.glob('.v7-migration-*'):
        # Older unmarked copies and foreign directories are left untouched.
        if not STAGE_NAME.fullmatch(path.name):
            continue
        _no_link(path)
        if not path.is_dir():
            continue
        if not (path / OWNER_FILE).exists():
            continue
        if _interrupted_owner(path, legacy, files):
            continue  # AW-40: an older build's cut-off record, skipped and kept like an unmarked copy
        _validate_stage(path, legacy, files)
        owned.append(path)
    if len(owned) > 1:
        raise UserStateMigrationError('migration_staging_conflict')
    if owned:
        return owned[0], False
    staging = legacy / ('.v7-migration-' + uuid.uuid4().hex)
    staging.mkdir()
    # No payload is copied until this ownership record is durable. It is written under a temporary name and renamed
    # into place, so a write cut off part way leaves an unmarked stage rather than a broken record (AW-40).
    try:
        with (staging / OWNER_TEMP).open('x', encoding='utf-8') as out:
            json.dump(_owner_record(legacy, staging, files), out, sort_keys=True)
            out.write('\n'); out.flush(); os.fsync(out.fileno())
        os.replace(staging / OWNER_TEMP, staging / OWNER_FILE)
    except BaseException:
        _discard_fresh_stage(staging, legacy)
        raise
    return staging, True


def _copy_chunked(source, target, cancelled, on_bytes):
    with source.open('rb') as old, target.open('wb') as new:
        while True:
            _check_cancel(cancelled)
            block = old.read(1024 * 1024)
            if not block:
                break
            new.write(block)
            on_bytes(len(block))
        new.flush()
        os.fsync(new.fileno())
    shutil.copystat(source, target)


def _publish_verified_stage(staging, destination, legacy, files, cancelled):
    # Windows can deny a directory rename while another handle is still closing.
    # Keep the usual single rename on the uncontended path.
    try:
        os.rename(staging, destination)
        return
    except PermissionError as error:
        if os.name != "nt" or getattr(error, "winerror", None) not in (5, 32, 33):
            raise
    # One retry bounds the extra validation to one pass over the two trees.
    time.sleep(0.1)
    _check_cancel(cancelled)
    if os.path.lexists(destination):
        raise UserStateMigrationError('v7_destination_unrecognised')
    _validate_stage(staging, legacy, files)
    if not (staging / '.v7-migration.json').is_file() or os.path.lexists(staging / RECORD_TEMP):
        raise UserStateMigrationError('migration_staging_unrecognised')
    if _inventory(staging, cancelled=cancelled) != files or _inventory(legacy, cancelled=cancelled) != files:
        raise UserStateMigrationError('user_data_changed_during_migration')
    _check_cancel(cancelled)
    os.rename(staging, destination)


def migrate(legacy_root, *, copy_file=None, progress=None, cancelled=None):
    supplied=_filesystem_path(legacy_root)
    if supplied.exists():_no_link(supplied)
    legacy=_filesystem_path(supplied.resolve())
    legacy.mkdir(parents=True,exist_ok=True)
    _no_link(legacy)
    destination=legacy/'v7'
    with _guard(legacy/'.v7-migration.guard'),ExitStack() as stack:
        if destination.exists():
            _no_link(destination)
            if not destination.is_dir():raise UserStateMigrationError('v7_user_root_invalid')
            if not (destination/'.v7-migration.json').is_file() and not (destination/'repository/catalog.json').is_file():
                raise UserStateMigrationError('v7_destination_unrecognised')
            return {'state':'existing','source_kept':True,'copied_files':0}
        repository=legacy/'repository'
        if repository.exists():
            _no_link(repository)
            stack.enter_context(_guard(repository/'.repository.guard'))
            # Let the existing repository recovery path resolve any incomplete
            # journal before migration; never snapshot an in-flight transaction.
            if any((repository/name).exists() for name in (
                    '.repository.transaction.json','.profile-delete.transaction.json',
                    '.tactical.lock','.tactical-v2.lock','.tactical-share-v1.lock','.repository.lock')):
                raise UserStateMigrationError('legacy_repository_recovery_required')
        status = {'phase': 'checking', 'completed_files': 0, 'total_files': None,
                  'completed_bytes': 0, 'total_bytes': None}
        def notify():
            if progress is not None:
                progress(dict(status))
        def checked(size):
            status['completed_files'] += 1
            status['completed_bytes'] += size
            notify()
        notify()
        before=_inventory(legacy, cancelled=cancelled, on_file=checked)
        _check_cancel(cancelled)
        staging, fresh=_select_staging(legacy, before)
        keep_stage = False
        try:
            status.update(phase='copying', completed_files=0, completed_bytes=0,
                          total_files=len(before), total_bytes=sum(p['bytes'] for p in before.values()))
            notify()
            resumed_files = 0
            def copied_bytes(size):
                status['completed_bytes'] += size
                notify()
            for relative, pin in before.items():
                _check_cancel(cancelled)
                source=legacy/relative
                target=staging/relative
                target.parent.mkdir(parents=True,exist_ok=True)
                if target.is_file() and _pin(target, cancelled) == pin:
                    resumed_files += 1
                    copied_bytes(pin['bytes'])
                elif copy_file is None:
                    _copy_chunked(source, target, cancelled, copied_bytes)
                else:
                    copy_file(source,target)
                    copied_bytes(pin['bytes'])
                status['completed_files'] += 1
                notify()
            status.update(phase='verifying', completed_files=0, completed_bytes=0,
                          total_files=2*len(before), total_bytes=2*sum(p['bytes'] for p in before.values()))
            notify()
            if (_inventory(staging, cancelled=cancelled, on_file=checked)!=before
                    or _inventory(legacy, cancelled=cancelled, on_file=checked)!=before):
                raise UserStateMigrationError('user_data_changed_during_migration')
            _validate_stage(staging, legacy, before)
            _check_cancel(cancelled)
            record={'schemaVersion':1,'state':'copied','source_kept':True,'files':before}
            with (staging/RECORD_TEMP).open('w',encoding='utf-8') as out:
                json.dump(record,out,sort_keys=True);out.write('\n');out.flush();os.fsync(out.fileno())
            os.replace(staging/RECORD_TEMP, staging/'.v7-migration.json')
            # Fully verified and marked. A failed publication can resume this
            # exact stage instead of removing and recopying it at next startup.
            keep_stage = True
            _publish_verified_stage(staging, destination, legacy, before, cancelled)
            return {'state':'copied','source_kept':True,'copied_files':len(before), 'resumed_files':resumed_files}
        except MigrationCancelled:
            keep_stage = True
            raise
        except UserStateMigrationError as error:
            if str(error) in {'migration_staging_unrecognised', 'user_data_link_not_migrated'}:
                keep_stage = True
            raise
        finally:
            if fresh and not keep_stage and staging.exists():
                # Only the fresh UUID staging owned by this invocation is removed.
                assert staging.resolve().parent==legacy and staging.name.startswith('.v7-migration-')
                _no_link(staging)
                shutil.rmtree(staging)


def ensure_default_user_root(environ=None, *, progress=None, cancelled=None):
    environ=os.environ if environ is None else environ
    # AW-56: in a distribution, a user folder or account store an app update would delete is refused before anything
    # is read or written (contracts/startup-user-data-v1.md "User data location in a distribution").
    from core.runtime_paths import user_data_location_problem
    if user_data_location_problem(environ) is not None:
        raise UserStateMigrationError('user_data_location_unsafe')
    if environ.get('BA_PLANNER_USER_DIR') or environ.get('BA_PLANNER_STORAGE_ROOT'):
        return {'state':'explicit-override','source_kept':True,'copied_files':0}
    return migrate(legacy_user_root(environ), progress=progress, cancelled=cancelled)
