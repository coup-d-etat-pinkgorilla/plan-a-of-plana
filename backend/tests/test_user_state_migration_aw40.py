"""AW-40 (audit 2026-11-29): an ownership record cut off while it is written must not block every later start.

The audit cut the first migration's `.v7-migration-owner.json` at 0 and 20 bytes (process end) and at 8,192 bytes of a
250-entry record (a write error); every later start then stopped on migration_staging_unrecognised with no user file
copied. Synthetic temporary roots only: no real user folder, game, launcher or network.
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from core import user_state_migration as migration

BACKEND = Path(__file__).resolve().parents[1]
# The fixed module writes the record under this name first (migration.OWNER_TEMP). It is spelled out so the same file
# also runs against the unfixed module as the reproduction.
OWNER_TEMP = '.v7-migration-owner.tmp'
OWNER_NAMES = ('.v7-migration-owner.json', OWNER_TEMP)
BROKEN = b'{"files": {"repository/item-0'  # a record cut off part way, as an older build left it in place

# One migration in a child process that ends part way through the ownership record: os._exit runs no finally block and
# no cleanup, as a power cut or a killed process would.
KILLED_CHILD = r'''
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[3])
from core import user_state_migration as migration
cut, native = int(sys.argv[2]), Path.open
class Cut:
    def __init__(self, stream):
        self.stream, self.left = stream, cut
    def __enter__(self):
        return self
    def __exit__(self, *error):
        self.stream.close()
    def write(self, text):
        if len(text) <= self.left:
            self.left -= len(text)
            return self.stream.write(text)
        self.stream.write(text[:self.left]); self.stream.flush(); os.fsync(self.stream.fileno())
        os._exit(9)
    def flush(self):
        self.stream.flush()
    def fileno(self):
        return self.stream.fileno()
def cut_open(path, *args, **kwargs):
    stream = native(path, *args, **kwargs)
    mode = args[0] if args else kwargs.get('mode', 'r')
    return Cut(stream) if path.name in ('.v7-migration-owner.json', '.v7-migration-owner.tmp') and mode[0] in 'wx' \
        else stream
Path.open = cut_open
migration.migrate(Path(sys.argv[1]))
'''
# The same kind of end right after the ownership record is renamed into place, before any payload is copied.
KILLED_AFTER_OWNER = r'''
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[2])
from core import user_state_migration as migration
native = os.replace
def replace_then_end(source, target, *args, **kwargs):
    native(source, target, *args, **kwargs)
    if Path(target).name == '.v7-migration-owner.json':
        os._exit(9)
os.replace = replace_then_end
migration.migrate(Path(sys.argv[1]))
'''


class FailingStream:
    """A text stream whose storage takes `limit` characters (the record is ASCII: bytes) and then reports an error."""

    def __init__(self, stream, limit):
        self.stream, self.left = stream, limit

    def __enter__(self):
        return self

    def __exit__(self, *error):
        self.stream.close()

    def write(self, text):
        if len(text) <= self.left:
            self.left -= len(text)
            return self.stream.write(text)
        self.stream.write(text[:self.left])
        self.left = 0
        self.stream.flush()
        raise OSError(28, 'synthetic: no space left on the device')

    def flush(self):
        self.stream.flush()

    def fileno(self):
        return self.stream.fileno()


class InterruptedOwnerRecordTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw40-')
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)

    def root(self, name, count):
        root = self.base / name / 'BA Planner'
        root.mkdir(parents=True)
        for index in range(count):
            path = root / 'repository' / f'item-{index:03d}.bin'
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b'synthetic user state %d' % index)
        return root, migration._inventory(root)

    @staticmethod
    def stages(root):
        return sorted(root.glob('.v7-migration-*'))

    @staticmethod
    def contents(stage):
        return {path.relative_to(stage).as_posix(): (path.read_bytes() if path.is_file() else None)
                for path in sorted(stage.rglob('*'))}

    @staticmethod
    def record(root, stage, before):
        legacy = migration._filesystem_path(root.resolve())
        return json.dumps(migration._owner_record(legacy, stage, before), sort_keys=True).encode('utf-8')

    def assert_next_starts_publish(self, root, before):
        self.assertEqual(migration.migrate(root)['state'], 'copied')
        self.assertEqual(migration.migrate(root)['state'], 'existing')
        self.assertEqual(migration._inventory(root / 'v7'), before)
        self.assertEqual(migration._inventory(root), before)

    def test_a_start_killed_inside_the_owner_record_no_longer_blocks_later_starts(self):
        # The audit's cuts at 0 and 20 bytes, on a new PC (nothing to copy) and beside three user files.
        for cut, count in ((0, 0), (20, 0), (20, 3)):
            with self.subTest(cut=cut, files=count):
                root, before = self.root(f'killed-{cut}-{count}', count)
                child = subprocess.run([sys.executable, '-c', KILLED_CHILD, str(root), str(cut), str(BACKEND)],
                                       cwd=BACKEND, capture_output=True, text=True, timeout=60)
                self.assertEqual(child.returncode, 9, child.stderr)
                left, = self.stages(root)
                kept = self.contents(left)
                self.assertEqual([len(raw) for raw in kept.values()], [cut], kept)  # only the cut record
                self.assertFalse((root / 'v7').exists())
                self.assert_next_starts_publish(root, before)
                self.assertEqual(self.stages(root), [left])  # never deleted
                self.assertEqual(self.contents(left), kept)  # nor changed

    def test_a_start_killed_right_after_the_owner_record_resumes_that_stage(self):
        # XB's gate-13 check: the record is whole and in place, nothing copied yet. The next start reuses that very
        # stage (no new copy) instead of skipping it like a cut-off one.
        root, before = self.root('killed-after-owner', 3)
        child = subprocess.run([sys.executable, '-c', KILLED_AFTER_OWNER, str(root), str(BACKEND)],
                               cwd=BACKEND, capture_output=True, text=True, timeout=60)
        self.assertEqual(child.returncode, 9, child.stderr)
        left, = self.stages(root)
        self.assertEqual(sorted(self.contents(left)), [migration.OWNER_FILE])
        stage_id = json.loads((left / migration.OWNER_FILE).read_bytes())['stage_id']
        self.assert_next_starts_publish(root, before)
        self.assertEqual(self.stages(root), [])
        self.assertEqual(json.loads((root / 'v7' / migration.OWNER_FILE).read_bytes())['stage_id'], stage_id)

    def test_a_write_error_inside_the_owner_record_leaves_nothing_that_blocks(self):
        # The audit's case: 250 entries make a record of about 31 KB; storage takes 8,192 bytes and then fails.
        root, before = self.root('write-error', 250)
        self.assertGreater(len(self.record(root, root / ('.v7-migration-' + 'e' * 32), before)), 3 * 8192)
        native = Path.open

        def failing_open(path, *args, **kwargs):
            stream = native(path, *args, **kwargs)
            mode = args[0] if args else kwargs.get('mode', 'r')
            return FailingStream(stream, 8192) if path.name in OWNER_NAMES and mode[0] in 'wx' else stream
        with patch.object(Path, 'open', failing_open), self.assertRaises(OSError):
            migration.migrate(root)
        self.assertFalse((root / 'v7').exists())
        self.assert_next_starts_publish(root, before)
        self.assertEqual(self.stages(root), [])  # the fresh stage holding only the cut record went with the error

    def test_an_older_builds_broken_owner_record_alone_is_skipped_and_kept(self):
        for name, count in (('empty', 3), ('cut part way', 3), ('zero-filled', 3), ('8 KiB of 31 KB', 250)):
            with self.subTest(record=name):
                root, before = self.root('alone-' + name.replace(' ', '-'), count)
                stage = root / ('.v7-migration-' + 'c' * 32)
                raw = {'empty': b'', 'cut part way': BROKEN, 'zero-filled': b'\0' * 4096,
                       '8 KiB of 31 KB': self.record(root, stage, before)[:8192]}[name]
                stage.mkdir()
                (stage / migration.OWNER_FILE).write_bytes(raw)
                self.assert_next_starts_publish(root, before)
                self.assertEqual(self.stages(root), [stage])
                self.assertEqual(self.contents(stage), {migration.OWNER_FILE: raw})

    def test_a_broken_owner_record_beside_anything_else_still_blocks(self):
        others = (('a copied user file', 'repository/item-000.bin', b'synthetic user state 0'),
                  ('an unknown file', 'keep-unknown', b'foreign state'),
                  ('an empty folder', 'repository', None),
                  ('the commit record draft', migration.RECORD_TEMP, b'partial record'),
                  ('the owner record draft', OWNER_TEMP, b'{"files'))
        for name, entry, raw in others:
            with self.subTest(beside=name):
                root, before = self.root('beside-' + name.replace(' ', '-'), 3)
                stage = root / ('.v7-migration-' + 'd' * 32)
                stage.mkdir()
                (stage / migration.OWNER_FILE).write_bytes(BROKEN)
                if raw is None:
                    (stage / entry).mkdir()
                else:
                    (stage / entry).parent.mkdir(parents=True, exist_ok=True)
                    (stage / entry).write_bytes(raw)
                kept = self.contents(stage)
                for _start in range(2):
                    with self.assertRaisesRegex(migration.UserStateMigrationError, 'migration_staging_unrecognised'):
                        migration.migrate(root)
                self.assertEqual(self.contents(stage), kept)
                self.assertEqual(self.stages(root), [stage])
                self.assertFalse((root / 'v7').exists())
                self.assertEqual(migration._inventory(root), before)


if __name__ == '__main__':
    unittest.main()
