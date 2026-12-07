from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import Image
from tools import recognition_asset_publication, sync_inventory_grid_assets as sync


def png(level):
    with Image.new("RGBA", (304, 240), (120, 88, 90, 200)) as image, BytesIO() as buf:
        image.save(buf, format="PNG", compress_level=level)
        return buf.getvalue()


class GridSynchronizationTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.dest, self.source = self.root / "dest", self.root / "source"
        self.rel = "templates/inventory/equipment/Equipment_Icon_Test.png"
        self.manifest = self.dest / "manifest.json"
        self.old, self.new = png(1), png(9)
        for root, data in ((self.dest, self.old), (self.source, self.new)):
            path = root / self.rel
            path.parent.mkdir(parents=True)
            path.write_bytes(data)
        key = "Equipment_Icon_Test"
        row = dict(item_id=key, path=self.rel, source_path="generated/public-inventory-art-v1/jp/" + key,
                   bytes=len(self.new), sha256=sha256(self.new).hexdigest())
        listing = json.dumps([row]).encode()
        (self.source / "rows.json").write_bytes(listing)
        self.enterContext(patch.object(sync, "APPROVED_LIST", sha256(listing).hexdigest()))
        row.update(source_path="../v6/templates/icons/equipment/" + key + ".png",
                   bytes=len(self.old), sha256=sha256(self.old).hexdigest(), required=True,
                   category="equipment", scan_kind="inventory", purpose="inventory-template")
        self.doc = dict(version=1, assets=[row])
        self.manifest.write_text(json.dumps(self.doc), encoding="utf8")

    def run_sync(self):
        return sync.synchronize(self.source, self.dest)

    def test_manifest_failure_restores_replaced_icon(self):
        original = self.manifest.read_bytes()
        replace = recognition_asset_publication._replace
        def fail_manifest(path, data):
            if path == self.manifest:
                raise OSError("registration failure")
            replace(path, data)
        with patch.object(recognition_asset_publication, "_replace", side_effect=fail_manifest):
            with self.assertRaisesRegex(OSError, "registration failure"):
                self.run_sync()
        self.assertEqual(original, self.manifest.read_bytes())
        self.assertEqual(self.old, (self.dest / self.rel).read_bytes())

    def test_duplicate_path_with_different_case_is_rejected(self):
        self.doc["assets"].append(dict(path=self.rel.upper(), purpose="third-party"))
        self.manifest.write_text(json.dumps(self.doc), encoding="utf8")
        with self.assertRaisesRegex(ValueError, "duplicate registration path"):
            self.run_sync()
        self.assertEqual(self.old, (self.dest / self.rel).read_bytes())

    def test_missing_or_damaged_export_file_is_rejected(self):
        (self.source / self.rel).write_bytes(b"broken")
        with self.assertRaisesRegex(ValueError, "generated icon changed"):
            self.run_sync()
        self.assertEqual(self.old, (self.dest / self.rel).read_bytes())

    def test_unchanged_registration_keeps_original_formatting(self):
        self.run_sync()
        raw = json.dumps(json.loads(self.manifest.read_bytes()), indent=4).encode()
        self.manifest.write_bytes(raw)
        self.assertEqual(self.run_sync()["updated_rows"], 0)
        self.assertEqual(self.manifest.read_bytes(), raw)
