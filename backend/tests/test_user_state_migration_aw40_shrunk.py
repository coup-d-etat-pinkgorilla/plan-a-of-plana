"""AW-40 counterexample (audit 2026-11-29 20:36): an older build's cut-off ownership record alone, after the source shrank.

The gate-13 candidate read such a record only up to the size of the record the *current* source list would need plus
4,096 bytes. The audit kept the first 8,192 bytes of a 250-file record and let the source drop to 2 or 0 files before
the next start: that bound fell to about 4.5 KB, so every start refused the stage without ever reading it. A cut-off
record is still skipped and kept whatever the source holds now. Synthetic temporary roots only: no real user folder,
game, launcher or network.
"""
import json
from pathlib import Path
import tempfile
import unittest

from core import user_state_migration as migration

# Spelled out so the same file also runs against the gate-13 module as the reproduction.
OWNER_TEMP = '.v7-migration-owner.tmp'
READ_LIMIT = 16 * 1024 * 1024  # the largest lone record read to decide whether it is cut off


class ShrunkSourceTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw40-shrunk-')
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
    def shrink(root, keep):
        for path in sorted((root / 'repository').glob('item-*.bin'))[keep:]:
            path.unlink()
        return migration._inventory(root)

    @staticmethod
    def record(root, stage, files):
        legacy = migration._filesystem_path(root.resolve())
        return json.dumps(migration._owner_record(legacy, stage, files), sort_keys=True).encode('utf-8')

    @staticmethod
    def stages(root):
        return sorted(root.glob('.v7-migration-*'))

    @staticmethod
    def contents(stage):
        return {path.relative_to(stage).as_posix(): (path.read_bytes() if path.is_file() else None)
                for path in sorted(stage.rglob('*'))}

    def assert_next_starts_publish(self, root, files):
        self.assertEqual(migration.migrate(root)['state'], 'copied')
        self.assertEqual(migration.migrate(root)['state'], 'existing')
        self.assertEqual(migration._inventory(root / 'v7'), files)
        self.assertEqual(migration._inventory(root), files)

    def old_stage(self, root, files, raw_of):
        stage = root / ('.v7-migration-' + 'a' * 32)
        raw = raw_of(self.record(root, stage, files))
        stage.mkdir()
        (stage / migration.OWNER_FILE).write_bytes(raw)
        return stage, raw

    def test_a_cut_off_250_file_record_is_skipped_however_much_the_source_shrank(self):
        for keep in (250, 2, 0):
            with self.subTest(source_files_now=keep):
                root, written_for = self.root(f'shrunk-{keep}', 250)
                stage, cut = self.old_stage(root, written_for, lambda record: record[:8192])
                self.assertGreater(len(self.record(root, stage, written_for)), 3 * 8192)  # the whole record: ~31 KB
                now = self.shrink(root, keep)
                if keep < 250:
                    # The counterexample itself: the cut record is longer than the bound the current list gives.
                    self.assertGreater(len(cut), len(self.record(root, stage, now)) + 4096)
                self.assert_next_starts_publish(root, now)
                self.assertEqual(self.stages(root), [stage])  # left in place
                self.assertEqual(self.contents(stage), {migration.OWNER_FILE: cut})  # and unchanged

    def test_the_audits_controls_with_two_source_files(self):
        # A short old record or the new temporary record alone is skipped; a short record beside a file still blocks.
        for name in ('20-byte old record', 'temporary record only'):
            with self.subTest(stage=name):
                root, written_for = self.root(name.replace(' ', '-'), 250)
                stage = root / ('.v7-migration-' + 'b' * 32)
                stage.mkdir()
                entry = migration.OWNER_FILE if name.startswith('20') else OWNER_TEMP
                raw = self.record(root, stage, written_for)[:20 if name.startswith('20') else 8192]
                (stage / entry).write_bytes(raw)
                now = self.shrink(root, 2)
                self.assert_next_starts_publish(root, now)
                self.assertEqual(self.contents(stage), {entry: raw})
        root, written_for = self.root('beside-a-file', 250)
        stage, cut = self.old_stage(root, written_for, lambda record: record[:20])
        (stage / 'repository').mkdir()
        (stage / 'repository' / 'item-000.bin').write_bytes(b'synthetic user state 0')
        now = self.shrink(root, 2)
        kept = self.contents(stage)
        for _start in range(2):
            with self.assertRaisesRegex(migration.UserStateMigrationError, 'migration_staging_unrecognised'):
                migration.migrate(root)
        self.assertEqual(self.contents(stage), kept)
        self.assertFalse((root / 'v7').exists())
        self.assertEqual(migration._inventory(root), now)

    def test_a_lone_record_too_large_to_read_still_blocks(self):
        # Nothing is read past the limit; such a file is not taken for a cut-off record (fail closed, kept).
        root, now = self.root('over-the-limit', 2)
        stage = root / ('.v7-migration-' + 'c' * 32)
        stage.mkdir()
        raw = b'{"files": {' + b' ' * (READ_LIMIT + 1)
        (stage / migration.OWNER_FILE).write_bytes(raw)
        for _start in range(2):
            with self.assertRaisesRegex(migration.UserStateMigrationError, 'migration_staging_unrecognised'):
                migration.migrate(root)
        self.assertEqual((stage / migration.OWNER_FILE).read_bytes(), raw)
        self.assertFalse((root / 'v7').exists())


if __name__ == '__main__':
    unittest.main()
