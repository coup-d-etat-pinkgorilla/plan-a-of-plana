from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tools import inventory_name_export as names
from tools import sync_inventory_f9_assets as sync


class InventoryNamePublicationTests(unittest.TestCase):
    def test_bundled_names_and_native_masks_are_reviewed_as_one_set(self):
        rows, profiles = names.export_names(sync.DEST)
        self.assertEqual(len(rows), names.NAME_COUNT + 1)
        self.assertEqual(rows[-1]["sha256"], names.MASK_PIN)
        regions = json.loads((sync.DEST / names.REGIONS).read_bytes())
        self.assertEqual(profiles, regions["profiles"])

    def test_matching_manifest_hash_cannot_bless_changed_native_masks(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            blob = b'{"version":1,"banks":{}}'
            path = root / names.ASSET_PATH
            path.parent.mkdir(parents=True)
            path.write_bytes(blob)
            mask = names.asset(names.ASSET_PATH, blob, names.PURPOSE)
            self.assertEqual(mask["sha256"], sha256(blob).hexdigest())
            (root / names.MANIFEST).write_text(json.dumps({"version": 1, "assets": [mask]}))
            with self.assertRaisesRegex(ValueError, "registered name masks"):
                names.export_names(root / "out", installed_source=root)
            self.assertFalse((root / "out").exists())
