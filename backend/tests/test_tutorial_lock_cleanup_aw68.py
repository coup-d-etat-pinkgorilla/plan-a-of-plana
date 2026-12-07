"""AW-68 (audit 2026-11-29): a tutorial cleanup cut off while it creates a participant lock must not block every start.

Ending or dismissing the tutorial deletes the temporary account through the profile deletion transaction, which first
creates the three participant locks. An older build created each lock under its own name and then wrote it, so a
process end in between left it empty or partly written, and every later start answered the account list, the original
account and recovery with practice_cleanup_failed. The rule (contracts/startup-practice-v1.md): a lock nobody holds is
removed when its text is exactly ours (as before, in any folder), or when it is empty or the start of that text and it
lies in a temporary account folder being cleaned up (new; one startup record line). Anything else stays and blocks.
Synthetic temporary roots only: no real user folder, game or network.
"""
import contextlib
import io
import itertools
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from core.repository_dto import canonical_json
from core.repository_participant_lock import acquire_participant, release_participant
from core.repository_store import JsonRepository, RepositoryError
from core.tutorial_dataset import tutorial_dataset
from core.tutorial_runtime import TutorialApplicationProtocol, build_tutorial_application

BACKEND = Path(__file__).resolve().parents[1]
MARKERS = ('.tactical.lock', '.tactical-v2.lock', '.tactical-share-v1.lock')
RECORD = 'Tutorial cleanup removed a cut-off lock file in the temporary account folder: {name}, {size} bytes.'


def lock_text(name):
    return canonical_json({'version': 1, 'owner': 'repository_participant', 'marker': name}).encode('utf-8')


# A whole tutorial in one child process: create, then end or dismiss with lock <marker> handled as <mode>. The older
# build's lock creation is replayed: 'empty' / 'cut' (first 7 bytes) / 'complete' are what a process end right after
# that point left under the lock's name, 'write_error' is a failed write in a process that lives on. 'before' and
# 'after' end the process around the candidate's own rename instead (the lock is written under a temporary name).
CHILD = r'''
import json, os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from core import profile_delete_transaction as deletion, repository_participant_lock as locks
from core.repository_dto import canonical_json
from core.repository_transaction import acquire, release
from core.tutorial_runtime import TutorialApplicationProtocol
root, origin, marker, mode, reason = Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5], sys.argv[6]
native_acquire, native_rename = locks.acquire_participant, os.rename
def older_build(where, name, error_type):
    if name != marker or mode not in ('empty', 'cut', 'complete', 'write_error'):
        return native_acquire(where, name, error_type)
    guard = acquire(where, error_type)
    path = guard.root / name
    text = canonical_json({'version': 1, 'owner': 'repository_participant', 'marker': name}).encode('utf-8')
    if mode == 'write_error':
        path.write_bytes(b'')
        path.unlink()
        release(guard)
        raise OSError(28, 'synthetic: no space left on the device')
    path.write_bytes({'empty': b'', 'cut': text[:7], 'complete': text}[mode])
    os._exit(9)
def around_rename(source, target, *args, **kwargs):
    if Path(target).name == marker and mode == 'before':
        os._exit(9)
    native_rename(source, target, *args, **kwargs)
    if Path(target).name == marker and mode == 'after':
        os._exit(9)
locks.acquire_participant = deletion.acquire_participant = older_build
os.rename = around_rename
app = TutorialApplicationProtocol(storage_root=root)
def call(method, payload):
    return app.handle({'protocol': 1, 'id': method, 'type': 'request', 'method': method, 'payload': payload})['payload']
real = call('repository.state.get', {'profile_id': origin})
practice = call('repository.practice.create', {'origin_profile_id': origin, 'expected_origin_revision': real['revision'],
                                               'idempotency_key': 'create'})['practice']
ended = call('repository.practice.end', {'profile_id': practice['profile_id'], 'expected_revision': practice['revision'],
                                          'idempotency_key': 'end', 'reason': reason})
app.close()
print(json.dumps(ended))
'''

# Holds a folder's OS guard, as a live participant does, until its stdin closes.
HOLDER = r'''
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from core.repository_store import RepositoryError
from core.repository_transaction import acquire, release
lease = acquire(Path(sys.argv[2]), RepositoryError)
print('held', flush=True)
sys.stdin.read()
release(lease)
'''


def snapshot(root, *, skip=()):
    return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob('*')
            if p.is_file() and not p.name.endswith('.guard') and 'tutorial-practice' not in p.relative_to(root).parts
            and p.relative_to(root).as_posix() not in skip}


class TutorialLockCleanupTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw68-')
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.count = 0

    def account(self):
        """A repository with one real account; returns (root, origin id, its bytes)."""
        self.count += 1
        root = self.base / f'root-{self.count}'
        real = JsonRepository(root)
        origin = real.create_profile('실제 계정', 'real-origin')['profile']['profile_id']
        real.update_students(origin, tutorial_dataset()['previous_students'][:1], 0, 'private-current')
        return root, origin, snapshot(root)

    def orphan(self, root, origin):
        """A tutorial account left behind by a process that ended (its lease is free); returns its folder."""
        app = TutorialApplicationProtocol(storage_root=root)
        try:
            revision = self.call(app, 'repository.state.get', {'profile_id': origin})['revision']
            self.call(app, 'repository.practice.create', {'origin_profile_id': origin,
                                                          'expected_origin_revision': revision, 'idempotency_key': 'c'})
            return app.store._path(app.store.state['active'])
        finally:
            app.close()

    @staticmethod
    def call(app, method, payload=None):
        return app.handle({'protocol': 1, 'id': method, 'type': 'request', 'method': method,
                           'payload': {} if payload is None else payload})['payload']

    def start(self, root, origin):
        """One backend start: (account list, original account, recovery) payloads and the startup record."""
        with contextlib.redirect_stderr(io.StringIO()) as record:
            app = build_tutorial_application(storage_root=root)
        try:
            answers = (self.call(app, 'repository.profile.list'),
                       self.call(app, 'repository.state.get', {'profile_id': origin}),
                       self.call(app, 'repository.practice.recover', {'idempotency_key': 'recover'}))
        finally:
            close = getattr(app, 'close', None)
            if callable(close):
                close()
        return answers, record.getvalue()

    def assert_starts(self, root, origin, *, blocked, times=3):
        records = []
        for _start in range(times):
            answers, record = self.start(root, origin)
            records.append(record)
            codes = [answer.get('error', {}).get('code') for answer in answers]
            if blocked:
                self.assertEqual(codes, ['practice_cleanup_failed'] * 3)
            else:
                self.assertEqual(codes, [None] * 3, answers)
                self.assertEqual([p['profile_id'] for p in answers[0]['profiles'] if p.get('selected')], [origin])
        return records

    def plant(self, folder, name, raw):
        (folder / name).write_bytes(raw)
        return raw

    def test_the_audits_thirty_conditions(self):
        # End and dismiss x the three locks x none / empty / 7 bytes / complete / write error (process alive).
        modes = ('none', 'empty', 'cut', 'complete', 'write_error')
        for reason, marker, mode in itertools.product(('completed', 'dismissed'), MARKERS, modes):
            with self.subTest(reason=reason, lock=marker, mode=mode):
                root, origin, before = self.account()
                child = subprocess.run([sys.executable, '-c', CHILD, str(BACKEND), str(root), origin, marker, mode,
                                        reason], cwd=BACKEND, capture_output=True, text=True, timeout=120)
                self.assertEqual(child.returncode, 9 if mode in ('empty', 'cut', 'complete') else 0, child.stderr)
                self.assert_starts(root, origin, blocked=False)
                self.assertEqual(snapshot(root), before)
                self.assertEqual(list((root / 'tutorial-practice' / 'owned').glob('*')), [])

    def test_a_lock_another_process_holds_blocks_whatever_it_holds(self):
        for content in ('empty', 'cut', 'complete', 'foreign'):
            with self.subTest(content=content):
                root, origin, before = self.account()
                folder = self.orphan(root, origin)
                text = lock_text('.tactical.lock')
                holder = subprocess.Popen([sys.executable, '-c', HOLDER, str(BACKEND), str(folder)], cwd=BACKEND,
                                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
                try:
                    self.assertEqual(holder.stdout.readline().strip(), 'held')
                    # Written while the other process holds the folder (its own fresh guard reclaims a dead owner's
                    # complete lock, so planting first would test that instead).
                    raw = self.plant(folder, '.tactical.lock', {'empty': b'', 'cut': text[:7], 'complete': text,
                                                                'foreign': b'{"owner":"someone else"}'}[content])
                    self.assert_starts(root, origin, blocked=True, times=2)
                    self.assertEqual((folder / '.tactical.lock').read_bytes(), raw)
                finally:
                    holder.communicate('', timeout=30)
                self.assertEqual(holder.returncode, 0)
                self.assert_starts(root, origin, blocked=content == 'foreign', times=1)
                self.assertEqual(snapshot(root), before)

    def test_our_complete_lock_nobody_holds_is_removed_as_before(self):
        for name in MARKERS:
            with self.subTest(lock=name, folder='temporary account'):
                root, origin, before = self.account()
                folder = self.orphan(root, origin)
                self.plant(folder, name, lock_text(name))
                records = self.assert_starts(root, origin, blocked=False)
                self.assertFalse(folder.exists())
                self.assertEqual(records, [''] * 3)  # the existing rule: no record line
                self.assertEqual(snapshot(root), before)
            with self.subTest(lock=name, folder='real account'):
                root, origin, before = self.account()
                self.plant(root, name, lock_text(name))
                self.assertEqual(len(JsonRepository(root).list_profiles()['profiles']), 1)
                self.assertFalse((root / name).exists())

    def test_an_empty_or_cut_off_lock_in_a_temporary_account_folder_is_removed_and_recorded(self):
        for name in MARKERS:
            text = lock_text(name)
            for size in (0, 1, 7, len(text) - 1):
                with self.subTest(lock=name, size=size):
                    root, origin, before = self.account()
                    folder = self.orphan(root, origin)
                    self.plant(folder, name, text[:size])
                    records = self.assert_starts(root, origin, blocked=False)
                    self.assertFalse(folder.exists())
                    self.assertEqual(records[0].splitlines(), [RECORD.format(name=name, size=size)])
                    self.assertEqual(records[1:], ['', ''])
                    self.assertNotIn(str(root), records[0])
                    self.assertNotIn('실제 계정', records[0])
                    self.assertEqual(snapshot(root), before)

    def test_a_lock_whose_text_is_not_ours_stays_and_blocks(self):
        text = lock_text('.tactical-v2.lock')
        for name, raw in (('another owner', b'{"marker":".tactical-v2.lock","owner":"someone","version":1}'),
                          ('zero bytes of our length', b'\0' * len(text)),
                          ('a start that is not ours', b'{"owner":'),
                          ('ours and one byte more', text + b'x')):
            with self.subTest(content=name):
                root, origin, before = self.account()
                folder = self.orphan(root, origin)
                self.plant(folder, '.tactical-v2.lock', raw)
                records = self.assert_starts(root, origin, blocked=True, times=2)
                self.assertEqual((folder / '.tactical-v2.lock').read_bytes(), raw)
                self.assertEqual(records, ['', ''])
                self.assertEqual(snapshot(root), before)

    def test_a_cut_off_lock_in_the_real_account_folder_is_not_removed(self):
        text = lock_text('.tactical.lock')
        for size in (0, 7):
            with self.subTest(size=size):
                root, origin, before = self.account()
                self.orphan(root, origin)  # a cleanup runs at the next start
                raw = self.plant(root, '.tactical.lock', text[:size])
                records = self.assert_starts(root, origin, blocked=False, times=2)
                self.assertEqual((root / '.tactical.lock').read_bytes(), raw)
                self.assertEqual(records, ['', ''])
                with self.assertRaises(RepositoryError) as caught:
                    acquire_participant(root, '.tactical.lock', RepositoryError)
                self.assertEqual(caught.exception.code, 'repository_busy')  # unchanged: a person decides
                self.assertEqual(snapshot(root, skip=('.tactical.lock',)), before)

    def test_the_lock_is_written_under_a_temporary_name_first(self):
        # Ends just before and just after the lock gets its name: never a cut-off lock under that name.
        for mode, marker in itertools.product(('before', 'after'), MARKERS):
            with self.subTest(end=mode, lock=marker):
                root, origin, before = self.account()
                child = subprocess.run([sys.executable, '-c', CHILD, str(BACKEND), str(root), origin, marker, mode,
                                        'completed'], cwd=BACKEND, capture_output=True, text=True, timeout=120)
                self.assertEqual(child.returncode, 9, child.stderr)
                folder, = (root / 'tutorial-practice' / 'owned').iterdir()
                left = (folder / marker).read_bytes() if (folder / marker).exists() else None
                self.assertIn(left, (None, lock_text(marker)))
                self.assert_starts(root, origin, blocked=False)
                self.assertEqual(snapshot(root), before)

    def test_a_live_participant_still_owns_its_lock(self):
        # The candidate's renamed lock is whole and held for the lease's life, then removed.
        root, _origin, _before = self.account()
        lease = acquire_participant(root, '.tactical.lock', RepositoryError)
        try:
            self.assertEqual((root / '.tactical.lock').read_bytes(), lock_text('.tactical.lock'))
            self.assertEqual([p.name for p in root.glob('.tactical.lock.*')], [])
        finally:
            release_participant(lease)
        self.assertFalse((root / '.tactical.lock').exists())


if __name__ == '__main__':
    unittest.main()
