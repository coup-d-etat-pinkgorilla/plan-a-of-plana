from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import recognition_asset_publication
from tools import sync_student_star_f5_assets as stars


class StudentStarSyncTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.manifest = self.root / "student_star_manifest.json"
        self.grade = f"{stars.DIRECTORY}grade_1.png"
        self.region = stars.REGION
        self.files = {self.region: b"region"}
        self.files.update({f"{stars.DIRECTORY}grade_{n}.png": f"grade={n}".encode() for n in range(1, 6)})
        renderer = patch.object(stars, "render_pack", return_value=self.files)
        renderer.start()
        self.addCleanup(renderer.stop)

    def sync(self):
        return stars.sync(self.root, self.root)

    def test_preserves_extra_rows_order_extension_and_noop_bytes(self):
        rows = self.sync()
        rows.insert(2, {"path": "extra.png", "purpose": "extra", "extra_value": 2})
        rows[1]["distributor_note"] = "first"
        original = json.dumps({"version": 1, "source_version": stars.RECIPE, "assets": rows, "extra": 3}).encode()
        self.manifest.write_bytes(original)
        with patch.object(recognition_asset_publication, "_replace", side_effect=AssertionError):
            self.assertEqual(self.sync(), rows)
        self.assertEqual(self.manifest.read_bytes(), original)

    def test_legacy_star_replaced_in_place_without_changing_old_file(self):
        legacy = "templates/student_star/star_1.png"
        path = self.root / legacy
        path.parent.mkdir(parents=True)
        path.write_bytes(b"previous")
        old = dict(path=legacy, scan_kind="student", purpose="student-star-template",
                   star_value="1", required=True, sha256=sha256(b"previous").hexdigest(), bytes=8)
        extra = {"path": "other.png", "purpose": "other"}
        self.manifest.write_text(json.dumps({"version": 1, "assets": [extra, old], "revision": 9}))
        rows = self.sync()
        self.assertEqual([r["path"] for r in rows[:2]], ["other.png", self.grade])
        self.assertEqual(json.loads(self.manifest.read_bytes())["revision"], 9)
        self.assertEqual(path.read_bytes(), b"previous")

    def test_conflicting_registered_or_unregistered_file_prevents_all_writes(self):
        path = self.root / self.grade
        path.parent.mkdir(parents=True)
        path.write_bytes(b"changed")
        with self.assertRaises(ValueError):
            self.sync()
        self.assertFalse(self.manifest.exists())
        self.assertFalse((self.root / self.region).exists())
        path.unlink()
        self.sync()
        original = self.manifest.read_bytes()
        path.write_bytes(b"local change")
        with self.assertRaises(ValueError):
            self.sync()
        self.assertEqual(path.read_bytes(), b"local change")
        self.assertEqual(original, self.manifest.read_bytes())
        edited = json.loads(original)
        edited["assets"][1].update(bytes=12, sha256=sha256(b"local change").hexdigest())
        self.manifest.write_text(json.dumps(edited))
        with self.assertRaises(ValueError):
            self.sync()
        self.assertEqual(json.loads(self.manifest.read_bytes()), edited)

    def test_concurrent_generation_preserves_the_other_edit(self):
        real = stars.publish
        def after_local_edit(manifest, original, updated, writes, **kwargs):
            path = self.root / self.grade
            path.parent.mkdir(parents=True)
            path.write_bytes(b"new local version")
            real(manifest, original, updated, writes, **kwargs)
        with patch.object(stars, "publish", side_effect=after_local_edit):
            with self.assertRaises(RuntimeError):
                self.sync()
        self.assertEqual((self.root / self.grade).read_bytes(), b"new local version")
        self.assertFalse((self.root / self.region).exists())
        self.assertFalse(self.manifest.exists())

    def test_failure_partway_restores_previous_file_set_and_retry_succeeds(self):
        replace = recognition_asset_publication._replace
        def fail_second(path, data):
            if path == self.root / self.grade:
                raise OSError("interrupted installation")
            replace(path, data)
        with patch.object(recognition_asset_publication, "_replace", side_effect=fail_second):
            with self.assertRaises(OSError):
                self.sync()
        self.assertFalse((self.root / self.region).exists())
        self.assertFalse(self.manifest.exists())
        self.assertEqual(len(self.sync()), 6)
