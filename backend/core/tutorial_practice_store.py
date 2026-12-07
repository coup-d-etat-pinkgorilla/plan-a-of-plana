"""Owned tutorial repositories; ordinary account bytes are never copied or deleted.

Lock order: real repository guard -> owned repository guard -> v1/v2 participant
locks (the existing profile deletion transaction). A process-released lease keeps
another backend from recovering a tutorial that is still in use.
"""
from __future__ import annotations

from contextlib import contextmanager
from copy import deepcopy
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
from uuid import uuid4

from core.inventory_catalog import CATALOG_REVISION
from core.repository_dto import canonical_json
from core.repository_participant_lock import reclaim_cut_off_markers
from core.repository_store import JsonRepository, RepositoryError
from core.repository_transaction import acquire, release, _os_lock, _write_bytes, write_transaction
from core.scenario_store import ScenarioStore
from core.scan_commit_history_context import ScanCommitHistoryContext
from core.tutorial_dataset import tutorial_dataset

OWNER = 'ba-planner-tutorial-v1'
METHODS = frozenset('repository.practice.' + name for name in ('create', 'current', 'reset', 'end', 'recover'))
ID = re.compile(r'[0-9a-f]{24}')
TOKEN = re.compile(r'[0-9a-f]{32}')
CLEANUP_MESSAGE = '임시 계정 정리를 완료하지 못했습니다. 원래 계정은 보존되었습니다. 문제를 해결한 뒤 다시 시작해 주세요.'


def _record_removed_lock(name, size):
    # AW-68: one line in the backend's startup record (stderr), like the cleanup-blocked line; no account or path.
    print(f'Tutorial cleanup removed a cut-off lock file in the temporary account folder: {name}, {size} bytes.',
          file=sys.stderr, flush=True)


def fail(code, message):
    if code == 'practice_cleanup_failed':
        raise RepositoryError(code, CLEANUP_MESSAGE, retryable=True)
    raise RepositoryError(code, message)


def exact(value, keys):
    if not isinstance(value, dict) or set(value) != set(keys):
        fail('invalid_payload', 'tutorial payload has invalid fields')
    return value


def text(value):
    if not isinstance(value, str) or not value.strip():
        fail('invalid_payload', 'tutorial identifiers must be non-empty strings')
    return value


def revision(value):
    if type(value) is not int or value < 0:
        fail('invalid_payload', 'tutorial revision must be a non-negative integer')
    return value


class TutorialPracticeStore:
    def __init__(self, root: Path, *, fault=None, clock=None, recover=True):
        self.root = Path(root).resolve()
        self.real = JsonRepository(self.root)
        self.home = self.root / 'tutorial-practice'
        self.fault = fault or (lambda stage: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.before_replace = lambda: None
        self._descriptor = None
        with self.locked():
            self._canonical(self.home)
            self.home.mkdir(parents=True, exist_ok=True)
            try:
                self._load()
                if self.state['owned']:
                    self._acquire_process_lease()
                self._finish()
                if recover:
                    self._recover()
                if not self.state['owned']:
                    self.close()
            except BaseException:
                self.close()
                raise

    def _acquire_process_lease(self):
        if self._descriptor is not None:
            return False
        guard = self.home / 'process.guard'
        self._canonical(guard)
        descriptor = os.open(guard, os.O_RDWR | os.O_CREAT, 0o600)
        try:
            if os.fstat(descriptor).st_size == 0:
                os.write(descriptor, b'\0')
            _os_lock(descriptor)
        except BaseException as error:
            os.close(descriptor)
            if isinstance(error, OSError):
                raise RepositoryError('practice_session_active', 'another process owns the tutorial', retryable=True) from error
            raise
        self._descriptor = descriptor
        return True

    def refresh_locked(self):
        self._load()
        adopted = self._acquire_process_lease() if self.state['owned'] else False
        self._finish()
        if adopted:
            self._recover()  # The previous owner exited; never expose its orphan.
        if not self.state['owned']:
            self.close()

    def close(self):
        if self._descriptor is not None:
            descriptor, self._descriptor = self._descriptor, None
            try:
                _os_lock(descriptor, unlock=True)
            finally:
                os.close(descriptor)

    @contextmanager
    def locked(self):
        lease = acquire(self.root, RepositoryError)
        try:
            yield
        finally:
            release(lease)

    def _canonical(self, path):
        if not path.is_relative_to(self.root):
            fail('practice_cleanup_failed', 'tutorial path escapes its owner')
        for part in [path, *path.parents]:
            if part == self.root:
                break
            try:
                info = part.lstat()
            except FileNotFoundError:
                continue
            if stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & 0x400:
                fail('practice_cleanup_failed', 'tutorial links are not permitted')

    def _path(self, token):
        if not isinstance(token, str) or TOKEN.fullmatch(token) is None:
            fail('corrupt_data', 'tutorial ownership token is invalid')
        path = self.home / 'owned' / token
        self._canonical(path)
        return path

    def _load(self):
        path = self.home / 'registry.json'
        self._canonical(path)
        if not path.exists():
            owned = self.home / 'owned'
            self._canonical(owned)
            if owned.exists() and any(owned.iterdir()):
                fail('practice_cleanup_failed', 'unregistered tutorial state must be reviewed')
            self.state = {'version': 1, 'owner': OWNER, 'active': None, 'owned': {},
                          'selected': False, 'receipts': {}, 'retired': [], 'intent': None}
            return
        try:
            value = json.loads(path.read_text(encoding='utf-8'))
            if set(value) != {'version', 'owner', 'active', 'owned', 'selected', 'receipts', 'retired', 'intent'}:
                raise ValueError('shape')
            if type(value['version']) is not int or value['version'] != 1 or value['owner'] != OWNER or type(value['selected']) is not bool:
                raise ValueError('header')
            if not isinstance(value['owned'], dict) or not isinstance(value['receipts'], dict) or not isinstance(value['retired'], list):
                raise ValueError('collections')
            for token, record in value['owned'].items():
                self._path(token)
                if set(record) != {'profile_id', 'origin_profile_id'} or any(not isinstance(v, str) or not ID.fullmatch(v) for v in record.values()):
                    raise ValueError('owner')
            if value['active'] is not None and value['active'] not in value['owned']:
                raise ValueError('active')
            if any(not isinstance(v, str) or not ID.fullmatch(v) for v in value['retired']):
                raise ValueError('retired')
            for receipt in value['receipts'].values():
                if not isinstance(receipt, dict) or set(receipt) != {'request', 'response'} or not isinstance(receipt['request'], dict) or not isinstance(receipt['response'], dict):
                    raise ValueError('receipt')
            intent = value['intent']
            if intent is not None:
                if not isinstance(intent, dict) or set(intent) != {'key', 'request', 'response', 'active', 'selected', 'delete'}:
                    raise ValueError('intent')
                if not isinstance(intent['delete'], list) or len(set(intent['delete'])) != len(intent['delete']) or any(t not in value['owned'] for t in intent['delete']):
                    raise ValueError('intent owners')
                if intent['active'] is not None and (intent['active'] not in value['owned'] or intent['active'] in intent['delete']):
                    raise ValueError('intent active')
                if type(intent['selected']) is not bool or not isinstance(intent['request'], dict) or not isinstance(intent['response'], dict) or not isinstance(intent['key'], str):
                    raise ValueError('intent fields')
            self.state = value
            owned = self.home / 'owned'
            self._canonical(owned)
            if owned.exists():
                for item in owned.iterdir():
                    self._canonical(item)
                    if item.name not in value['owned']:
                        fail('practice_cleanup_failed', 'unregistered tutorial state must be reviewed')
        except (OSError, ValueError, TypeError, KeyError, UnicodeError) as error:
            raise RepositoryError('corrupt_data', 'tutorial ownership registry cannot be read') from error

    def _save(self):
        self._canonical(self.home / 'registry.json')
        self.fault('before_registry_publish')
        _write_bytes(self.home / 'registry.json', canonical_json(self.state).encode('utf-8'))

    def _owner(self, token):
        path = self._path(token)
        expected = {'version': 1, 'owner': OWNER, 'token': token, **self.state['owned'][token]}
        if path.exists():
            if path.is_dir() and not any(path.iterdir()):
                return path, expected  # Crash between mkdir/marker or marker/rmdir.
            self._canonical(path / 'owner.json')
            try:
                actual = json.loads((path / 'owner.json').read_text(encoding='utf-8'))
            except (OSError, ValueError, UnicodeError) as error:
                raise RepositoryError('practice_cleanup_failed', CLEANUP_MESSAGE, retryable=True) from error
            if actual != expected or type(actual.get('version')) is not int:
                fail('practice_cleanup_failed', 'tutorial ownership marker does not match')
        return path, expected

    def _tree(self, path):
        result = []
        for item in path.iterdir():
            self._canonical(item)
            result.append(item)
            if item.is_dir():
                result.extend(self._tree(item))
        return result

    def _erase(self, token):
        path, _ = self._owner(token)
        if not path.exists():
            return
        if not any(path.iterdir()):
            path.rmdir()
            return
        # Preflight the entire owned tree before the first destructive operation.
        self._tree(path)
        self.fault('before_cleanup')
        # AW-68: a lock an older build left empty or cut off in this temporary account folder would block the
        # deletion at every start; while it is erased, such a lock is removed and recorded (nothing else is).
        with reclaim_cut_off_markers(path, _record_removed_lock):
            repository = JsonRepository(path)
            if repository.catalog_path.exists():
                for profile in repository.list_profiles()['profiles']:
                    repository.delete_profile(profile['profile_id'], profile['revision'], 'tutorial-owned-cleanup')
        # The common delete journal has handled catalog/profile/tactical/scenario/
        # preset/share participants. The remaining files are wholly owned caches.
        paths = sorted(self._tree(path), key=lambda item: len(item.parts), reverse=True)
        for item in paths:
            self._canonical(item)
            if item.name == 'owner.json' and item.parent == path:
                continue
            item.rmdir() if item.is_dir() else item.unlink()
        (path / 'owner.json').unlink()
        path.rmdir()

    def _finish(self):
        intent = self.state['intent']
        if intent is None:
            return
        try:
            for token in intent['delete']:
                self._erase(token)
            if intent['delete']:
                self.fault('after_cleanup')
            result = deepcopy(self.state)
            active_id = result['owned'].get(intent['active'], {}).get('profile_id')
            for token in intent['delete']:
                profile_id = result['owned'].pop(token)['profile_id']
                if profile_id != active_id and profile_id not in result['retired']:
                    result['retired'].append(profile_id)
            if not intent['selected']:
                catalog = self.real._catalog()
                selected = intent['response'].get('selected_profile_id')
                if selected not in {p['profile_id'] for p in catalog['profiles']}:
                    selected = catalog['selected_profile_id']
                intent['response']['selected_profile_id'] = selected
                if catalog['selected_profile_id'] != selected:
                    catalog['selected_profile_id'] = selected
                    write_transaction(self.root, [(self.real.catalog_path, catalog)],
                                      self.real._atomic_write, self.real._fault, RepositoryError)
            result['active'], result['selected'], result['intent'] = intent['active'], intent['selected'], None
            if intent['key']:
                result['receipts'][intent['key']] = {'request': intent['request'], 'response': intent['response']}
            old, self.state = self.state, result
            try:
                self._save()
            except BaseException:
                self.state = old
                raise
            if not self.state['owned']:
                self.close()
        except (OSError, RepositoryError) as error:
            if isinstance(error, RepositoryError) and error.code == 'practice_cleanup_failed':
                raise
            raise RepositoryError('practice_cleanup_failed', CLEANUP_MESSAGE, retryable=True) from error

    def _commit(self, key, request, response, *, active, selected, delete=()):
        self.state['intent'] = {'key': key, 'request': request, 'response': response,
                                'active': active, 'selected': selected, 'delete': list(delete)}
        self._save()
        self._finish()
        return deepcopy(response)

    def _selected(self):
        if self.state['active'] and self.state['selected']:
            return self.state['owned'][self.state['active']]['profile_id']
        return self.real.list_profiles()['selected_profile_id']

    def _practice(self):
        token = self.state['active']
        if token is None:
            return None
        path, _ = self._owner(token)
        record = self.state['owned'][token]
        return {**record, 'is_practice': True, 'revision': JsonRepository(path).get_state(record['profile_id'])['revision'],
                'dataset_version': 'tutorial-v1', 'virtual_target_id': 'tutorial:1280x720'}

    def current(self):
        return {'practice': self._practice(), 'selected_profile_id': self._selected()}

    def _seed(self, path, profile_id, base_revision):
        repository = JsonRepository(path, clock=lambda: self.clock() - timedelta(days=1))
        created = repository.create_profile('튜토리얼 · 임시 계정', profile_id)
        temporary_id = created['profile']['profile_id']
        data = tutorial_dataset()
        lease = acquire(path, RepositoryError)
        try:
            profile = repository._profile(temporary_id)
            profile['profile_id'] = profile_id
            profile['revision'] = base_revision
            catalog = {'version': 1, 'selected_profile_id': profile_id, 'profiles': [
                {'profile_id': profile_id, 'revision': profile['revision'], 'display_name': '튜토리얼 · 임시 계정', 'avatar_student_id': 'hasumi'}]}
            repository._write_profile_catalog(profile, catalog)
            repository._profile_path(temporary_id).unlink()
        finally:
            release(lease)
        def context(kind, keys):
            return ScanCommitHistoryContext.from_wire({'source': 'scan',
                'session_id': data['previous_scan']['session_id'], 'generation': 1,
                'candidate_id': 'tutorial-previous-' + kind, 'candidate_revision': 1,
                'scan_kind': kind, 'inventory_scan_profile': 'tech_notes' if kind == 'inventory' else None,
                'applied_keys': keys, 'excluded_keys': [], 'retry_of': None},
                bucket='students' if kind == 'student' else 'inventory')
        repository.update_students(profile_id, data['previous_students'], base_revision, 'tutorial-seed-students',
            history_context=context('student', [row['student_id'] for row in data['previous_students']]))
        repository.update_inventory(profile_id, {'version': 1, 'catalog_revision': CATALOG_REVISION, 'entries': data['previous_inventory']},
            base_revision + 1, 'tutorial-seed-inventory', history_context=context('inventory', [row['key'] for row in data['previous_inventory']]))
        scenarios = ScenarioStore(path, profile_revision=lambda pid: repository.get_state(pid)['revision'], profile_state=repository.get_state)
        scenarios.create(profile_id, 0, 'tutorial-example', data['example_scenario']['name'], '',
                         base_revision + 2, data['example_scenario'])

    def _new_owned(self, record, base_revision):
        token = uuid4().hex
        self.state['owned'][token] = record
        self._save()  # Recovery knows the exact token before the directory exists.
        path = self._path(token)
        path.mkdir(parents=True)
        self.fault('after_mkdir')
        _write_bytes(path / 'owner.json', canonical_json({'version': 1, 'owner': OWNER, 'token': token, **record}).encode('utf-8'))
        self.fault('after_owner')
        self._seed(path, record['profile_id'], base_revision)
        self.fault('after_seed')
        return token

    def _recover(self):
        removed = sorted({record['profile_id'] for record in self.state['owned'].values()})
        self.before_replace()
        response = {'removed_profile_ids': removed, 'selected_profile_id': self._restore_selection()}
        return self._commit('', {}, response, active=None, selected=False, delete=list(self.state['owned'])) if removed else response

    def _restore_selection(self):
        catalog = self.real.list_profiles()
        active = self.state['owned'].get(self.state['active'])
        origin = active['origin_profile_id'] if active else None
        return origin if origin in {p['profile_id'] for p in catalog['profiles']} else catalog['selected_profile_id']

    def call(self, method, payload):
        action = method.removeprefix('repository.practice.')
        keys = {'current': set(), 'create': {'origin_profile_id', 'expected_origin_revision', 'idempotency_key'},
                'reset': {'profile_id', 'expected_revision', 'idempotency_key'},
                'end': {'profile_id', 'expected_revision', 'idempotency_key', 'reason'}, 'recover': {'idempotency_key'}}
        exact(payload, keys[action])
        for key in payload:
            (revision if key.startswith('expected_') else text)(payload[key])
        if action == 'end' and payload['reason'] not in {'completed', 'dismissed'}:
            fail('invalid_payload', 'tutorial end reason is invalid')
        with self.locked():
            self.refresh_locked()
            if action == 'current':
                return self.current()
            key = method + ':' + payload['idempotency_key']
            request = {'method': method, 'payload': payload}
            cached = self.state['receipts'].get(key)
            if cached:
                if cached['request'] != request:
                    fail('idempotency_conflict', 'tutorial key belongs to another complete request')
                return deepcopy(cached['response'])
            if action == 'create':
                if self.state['active'] is not None:
                    fail('practice_session_active', 'a tutorial account is already active')
                origin = self.real.get_state(payload['origin_profile_id'])
                if origin['revision'] != payload['expected_origin_revision']:
                    fail('revision_conflict', 'origin revision is stale')
                profile_id = uuid4().hex[:24]
                while profile_id in {r['profile_id'] for r in self.real.list_profiles()['profiles']} | set(self.state['retired']):
                    profile_id = uuid4().hex[:24]
                self._acquire_process_lease()
                token = self._new_owned({'profile_id': profile_id, 'origin_profile_id': payload['origin_profile_id']}, 0)
                self.state['active'], self.state['selected'] = token, True
                return self._commit(key, request, self.current(), active=token, selected=True)
            if action == 'recover':
                response = {'removed_profile_ids': sorted({r['profile_id'] for r in self.state['owned'].values()}),
                            'selected_profile_id': self._restore_selection()}
                self.before_replace()
                return self._commit(key, request, response, active=None, selected=False, delete=list(self.state['owned']))
            current = self._practice()
            if action == 'end' and payload['profile_id'] in self.state['retired'] and (current is None or current['profile_id'] != payload['profile_id']):
                response = {'deleted_profile_id': payload['profile_id'], 'selected_profile_id': self._selected(), 'already_deleted': True}
                return self._commit(key, request, response, active=self.state['active'], selected=self.state['selected'])
            if current is None or current['profile_id'] != payload['profile_id']:
                fail('practice_profile_required', 'the requested account is not the active tutorial')
            if current['revision'] != payload['expected_revision']:
                fail('revision_conflict', 'tutorial revision is stale')
            self.before_replace()
            old_token = self.state['active']
            if action == 'reset':
                token = self._new_owned(self.state['owned'][old_token].copy(), current['revision'])
                self.state['active'], self.state['selected'] = token, True
                return self._commit(key, request, self.current(), active=token, selected=True, delete=[old_token])
            response = {'deleted_profile_id': current['profile_id'],
                        'selected_profile_id': self._restore_selection(), 'already_deleted': False}
            return self._commit(key, request, response, active=None, selected=False, delete=list(self.state['owned']))
