from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import Image

from core.recognition_assets import RecognitionAssetCatalog
from core.runtime_paths import PACKAGED_RECOGNITION_ASSET_DIR, resolve_recognition_asset_dir
from core.scanner_session import ScannerError


ASSETS = PACKAGED_RECOGNITION_ASSET_DIR


from versioned_catalog_fixture import VersionedCatalogCase


class RecognitionAssetTests(VersionedCatalogCase, unittest.TestCase):
    def test_verification_reloads_paths_and_rejects_escape_after_a_good_pass(self) -> None:
        with TemporaryDirectory() as temporary:
            root = Path(temporary) / 'recognition'
            root.mkdir()
            (Path(temporary) / 'outside').write_bytes(b'outside')
            manifest = root / 'manifest.json'
            manifest.write_text(json.dumps({'version':1,'assets':[]}), encoding='utf-8')
            catalog = RecognitionAssetCatalog(root)
            self.assertTrue(catalog.verify()['ready'])
            manifest.write_text(json.dumps({'version':1,'assets':[{'path':'../outside'}]}), encoding='utf-8')
            with self.assertRaisesRegex(ScannerError, 'escapes recognition root'):
                catalog.verify()

    def test_production_manifest_hashes_and_runtime_resolution(self) -> None:
        catalog = RecognitionAssetCatalog(self.asset_dir, game_finder=lambda: self.game_dir)
        status = catalog.verify()
        self.assertTrue(status["ready"])
        self.assertEqual(274, len(catalog.assets("student", "student-template")))  # B1 (1.0.1): + kokoro, kotone scan portraits
        self.assertEqual(497, len(catalog.assets("inventory", "inventory-template")))
        self.assertEqual(10, len(catalog.assets("inventory", "inventory-count-template")))
        self.assertEqual(17, len(catalog.assets("student", "student-basic-skill-template")))
        self.assertEqual(19, len(catalog.assets("student", "student-basic-level-digit-template")))
        self.assertEqual(187, len(catalog.assets("student", "student-basic-combat-digit-template")))
        self.assertEqual(10, len(catalog.assets("student", "student-basic-weapon-level-digit-template")))
        self.assertEqual(16, len(catalog.assets("student", "student-relationship-rank-template")))
        relationship_digits = catalog.assets(
            "student",
            "student-relationship-rank-digit-template",
        )
        self.assertEqual(32, len(relationship_digits))
        self.assertEqual(set("0123456789"), {asset.identity for asset in relationship_digits})
        synthetic_digits = catalog.assets("student", "student-synthetic-digit-template")
        self.assertEqual(602, len(synthetic_digits))
        self.assertEqual(set("0123456789"), {asset.identity for asset in synthetic_digits if asset.identity})
        studio_bank = catalog.assets("student", "student-studio-numeric-digit-bank")
        self.assertEqual(1, len(studio_bank))
        studio_payload = json.loads(
            catalog.resolve(studio_bank[0].path).read_text(encoding="utf-8")
        )
        self.assertEqual(160, studio_payload["template_count"])
        self.assertTrue(studio_payload["processing"]["production"])
        self.assertEqual(3, len(catalog.assets("student", "student-weapon-state-template")))
        self.assertEqual(1, len(catalog.assets("student", "student-weapon-lock-template")))
        self.assertEqual(20, len(catalog.assets("student", "student-weapon-menu-level-template")))
        self.assertEqual(4, len(catalog.assets("student", "student-weapon-menu-star-template")))
        self.assertEqual(["reference"], [r.identity for r in catalog.assets("student", "student-weapon-basic-star-template")])
        rejected_stars = catalog.assets("student", "student-weapon-menu-star-rejection")
        self.assertEqual(["5"], [asset.identity for asset in rejected_stars])
        self.assertEqual(3382, status["asset_count"])  # ⑱ 2: + Erika's eleph detail template (student_elephs 264 -> 265); B1 (1.0.1): + kokoro, kotone scan portraits (student-template 272 -> 274)
        self.assertEqual(
            "generated:static-00-idle-zero-v1",
            next(
                item["source_path"]
                for item in catalog.load()["assets"]
                if item["path"] == "templates/generated/student_static/v1/images/airi.png"
            ),
        )
        portrait_region = catalog.region("student")["student_texture_region"]
        numeric_regions = catalog.region("student")
        self.assertEqual(
            (2, 2, 2, 2, 2, 1, 2, 3),
            tuple(
                len(numeric_regions[key]["cells"])
                for key in (
                    "basic_student_level_studio_cells",
                    "basic_weapon_level_studio_cells",
                    "basic_equipment_1_level_studio_cells",
                    "basic_equipment_2_level_studio_cells",
                    "basic_equipment_3_level_studio_cells",
                    "basic_relationship_rank_studio_1_cells",
                    "basic_relationship_rank_studio_2_cells",
                    "basic_relationship_rank_studio_3_cells",
                )
            ),
        )
        self.assertEqual(0.0653, portrait_region["y1"])
        self.assertEqual(0.4333, portrait_region["y2"])
        portrait_box = (
            round(2560 * portrait_region["x1"]),
            round(1440 * portrait_region["y1"]),
            round(2560 * portrait_region["x2"]),
            round(1440 * portrait_region["y2"]),
        )
        self.assertEqual((647, 530), (
            portrait_box[2] - portrait_box[0],
            portrait_box[3] - portrait_box[1],
        ))
        for asset in catalog.assets("student", "student-template"):
            with Image.open(catalog.resolve(asset.path)) as template:
                self.assertEqual((323, 265), template.size)
        for asset in catalog.load()["assets"]:
            self.assertTrue(catalog.resolve(asset["path"]).is_file())

    def test_missing_corrupt_and_version_mismatch_fail_readiness(self) -> None:
        with TemporaryDirectory() as root:
            copied = Path(root) / "assets"
            shutil.copytree(self.asset_dir, copied)
            catalog = RecognitionAssetCatalog(copied, game_finder=lambda: self.game_dir)
            airi = "templates/generated/student_static/v1/images/airi.png"
            (copied / airi).unlink()
            self.assertFalse(catalog.verify()["ready"])
            self.assertIn(airi, catalog.verify()["missing"])
            shutil.copy2(self.asset_dir / airi, copied / airi)
            (copied / airi).write_bytes(b"corrupt")
            self.assertIn(airi, catalog.verify()["corrupt"])
            shutil.copy2(self.asset_dir / airi, copied / airi)
            basic_digit = copied / "templates/student_basic/weaponlevel_glyph/0.png"
            basic_digit.write_bytes(b"corrupt")
            self.assertIn(
                "templates/student_basic/weaponlevel_glyph/0.png",
                catalog.verify()["corrupt"],
            )
            manifest = json.loads((copied / "manifest.json").read_text(encoding="utf-8"))
            manifest["version"] = 2
            (copied / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            with self.assertRaisesRegex(ScannerError, "version"):
                catalog.verify()

    def test_default_and_environment_override_roots_are_separate(self) -> None:
        with patch.dict(os.environ, {}, clear=True):
            self.assertEqual(PACKAGED_RECOGNITION_ASSET_DIR, resolve_recognition_asset_dir())
        with TemporaryDirectory() as root:
            override = Path(root) / "recognition-v1"
            with patch.dict(os.environ, {"BA_PLANNER_RECOGNITION_ASSET_DIR": str(override)}):
                self.assertEqual(override, resolve_recognition_asset_dir())
                self.assertEqual(override, RecognitionAssetCatalog().root)

if __name__ == "__main__":
    unittest.main()
