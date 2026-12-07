import ctypes
from ctypes import wintypes
from contextlib import contextmanager
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from core import user_state_migration as migration


@contextmanager
def hold_directory(path):
    """A reader which shares writes but does not share rename/delete on this test directory."""
    api = ctypes.WinDLL("kernel32", use_last_error=True)
    api.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD,
                                wintypes.LPVOID, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
    api.CreateFileW.restype = wintypes.HANDLE
    api.CloseHandle.argtypes = (wintypes.HANDLE,)
    handle = api.CreateFileW(str(path), 0x80000000, 3, None, 3, 0x02000000, None)
    if handle == ctypes.c_void_p(-1).value:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        yield
    finally:
        api.CloseHandle(handle)


@unittest.skipUnless(os.name == "nt", "uses native Windows directory sharing")
class DirectoryPublication(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory(prefix="ba-publish-")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "BA Planner"
        self.source = self.root / "recognition-assets" / "sample.bin"
        self.source.parent.mkdir(parents=True)
        self.source.write_bytes(b"synthetic original")
        self.before = migration._inventory(self.root)
        self.denials = []
        self.stages = []

    def contend(self, *, keep_locked=False, on_denied=None):
        native = os.rename
        def rename(stage, dest):
            self.stages.append(stage.name)
            if keep_locked or not self.denials:
                with hold_directory(stage):
                    try:
                        native(stage, dest)
                    except PermissionError as exc:
                        self.assertIn(exc.winerror, (5, 32, 33))
                        self.denials.append(exc.winerror)
                        if on_denied:
                            on_denied(stage, dest)
                        raise
                    self.fail("native rename succeeded while directory was locked")
            return native(stage, dest)
        return patch.object(migration.os, "rename", side_effect=rename)

    def test_brief_contention_publishes_the_same_verified_copy(self):
        with self.contend():
            result = migration.migrate(self.root)
        self.assertEqual(result["state"], "copied")
        self.assertEqual(len(self.denials), 1)
        self.assertEqual(self.stages, [self.stages[0]] * 2)
        self.assertEqual(migration._inventory(self.root / "v7"), self.before)
        self.assertEqual(migration._inventory(self.root), self.before)

    def test_persistent_contention_preserves_completed_stage_for_resume(self):
        with self.contend(keep_locked=True), self.assertRaises(PermissionError):
            migration.migrate(self.root)
        self.assertEqual(len(self.denials), 2)
        self.assertFalse((self.root / "v7").exists())
        stage, = self.root.glob(".v7-migration-*")
        self.assertEqual({stage.name}, set(self.stages))
        self.assertEqual(migration._inventory(stage), self.before)
        result = migration.migrate(self.root, copy_file=lambda *args: self.fail("unexpected recopy"))
        self.assertEqual(result["resumed_files"], len(self.before))
        self.assertEqual(migration._inventory(self.root / "v7"), self.before)

    def test_existing_destination_is_preserved_during_retry(self):
        def create_other(stage, dest):
            dest.mkdir()
            (dest / "foreign").write_bytes(b"keep")
        with self.contend(on_denied=create_other), self.assertRaisesRegex(
                migration.UserStateMigrationError, "v7_destination_unrecognised"):
            migration.migrate(self.root)
        self.assertEqual((self.root / "v7/foreign").read_bytes(), b"keep")
        self.assertEqual(len(self.stages), 1)

    def test_changed_source_is_rejected_during_retry(self):
        def edit_original(stage, dest):
            self.source.write_bytes(b"edited")
        with self.contend(on_denied=edit_original), self.assertRaisesRegex(
                migration.UserStateMigrationError, "user_data_changed_during_migration"):
            migration.migrate(self.root)
        self.assertFalse((self.root / "v7").exists())
        self.assertEqual(self.source.read_bytes(), b"edited")

    def test_changed_stage_is_rejected_during_retry(self):
        def change_copy(stage, dest):
            (stage / "recognition-assets/sample.bin").write_bytes(b"changed")
        with self.contend(on_denied=change_copy), self.assertRaisesRegex(
                migration.UserStateMigrationError, "user_data_changed_during_migration"):
            migration.migrate(self.root)
        self.assertFalse((self.root / "v7").exists())
        self.assertEqual(migration._inventory(self.root), self.before)

    def test_incomplete_commit_record_is_not_published_during_retry(self):
        def interrupt_record(stage, dest):
            (stage / ".v7-migration.json").replace(stage / migration.RECORD_TEMP)
        with self.contend(on_denied=interrupt_record), self.assertRaisesRegex(
                migration.UserStateMigrationError, "migration_staging_unrecognised"):
            migration.migrate(self.root)
        self.assertFalse((self.root / "v7").exists())
        self.assertEqual(migration._inventory(self.root), self.before)

    def test_cancel_during_retry_keeps_stage_and_source(self):
        with self.contend(), self.assertRaises(migration.MigrationCancelled):
            migration.migrate(self.root, cancelled=lambda: bool(self.denials))
        self.assertFalse((self.root / "v7").exists())
        stage, = self.root.glob(".v7-migration-*")
        self.assertEqual(migration._inventory(stage), self.before)
        self.assertEqual(migration._inventory(self.root), self.before)
