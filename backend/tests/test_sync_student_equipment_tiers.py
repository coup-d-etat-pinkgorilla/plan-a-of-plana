"""Exercise S3 generation, publication and menu reading with disposable assets."""

import json
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image

from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_card_tier import EquipmentCardTiers
from core.student_equipment_recognizer import EquipmentMenuRecognizer
from tools import sync_student_equipment_s3_assets as s3


class EquipmentSyncTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name) / "catalog"
        self.v6 = Path(scratch.name) / "donors"
        self.root.mkdir()
        self.manifest = self.root / "student_equipment_manifest.json"
        (self.root / "manifest.json").write_text('{"version":1,"assets":[]}')
        baseline = json.loads((s3.RECOGNITION_ROOT / self.manifest.name).read_bytes())
        self.regions = json.loads((s3.RECOGNITION_ROOT / s3.REGION).read_bytes())
        menu = self.regions.copy()
        buttons = {
            k: menu.pop(k) for k in ("equipment_button", "equipmentmenu_quit_button")
        }
        for name, value in (
            (s3.REGION, menu),
            ("regions/student_data_regions.json", {"student_data": buttons}),
        ):
            path = self.v6 / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(value))
        with Image.new("L", (5, 7), 192) as placeholder:
            for row in baseline["assets"]:
                source = row.get("source_path", "")
                if (
                    source.startswith("../v6/")
                    and source.endswith(".png")
                    and row["purpose"] != "student-equipment-menu-tier-template"
                ):
                    dest = self.v6 / source.removeprefix("../v6/")
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    placeholder.save(dest)
        self.external = self.root / "templates/student_equipment/f7/true.png"
        self.external.parent.mkdir(parents=True)
        self.external.write_bytes(b"another manifest owns this file")

    def sync(self, **kwargs):
        return s3.sync(root=self.root, v6=self.v6, **kwargs)

    def test_full_refresh_and_partial_refresh_read_different_slots(self):
        self.sync()
        original = self.manifest.read_bytes()
        self.assertEqual(101, len(json.loads(original)["assets"]))
        for mode in (True, False):
            self.sync(tiers_only=mode)
            self.assertEqual(original, self.manifest.read_bytes())
        self.assertEqual(b"another manifest owns this file", self.external.read_bytes())
        catalog = RecognitionAssetCatalog(self.root)
        self.assertTrue(catalog.verify()["ready"])
        reader = EquipmentMenuRecognizer(catalog)
        for size in ((1280, 720), (1600, 900), (1920, 1080), (2560, 1440)):
            with self.subTest(size=size), Image.new("RGB", size, "gray") as frame:
                tiers = ("T10", "T5", "T8", "T2")
                for slot, tier in enumerate(tiers, 1):
                    region = self.regions[f"equipment_{slot}"]
                    x, y, end_x, end_y = [
                        round(region[k] * extent)
                        for k, extent in zip(("x1", "y1", "x2", "y2"), (*size, *size))
                    ]
                    file = (
                        self.root / f"{s3.BASE}/menu/equip{slot}/equip{slot}_{tier}.png"
                    )
                    with (
                        Image.open(file) as src,
                        src.resize(
                            (end_x - x, end_y - y), Image.Resampling.BILINEAR
                        ) as tile,
                    ):
                        frame.paste(tile, (x, y))
                got = reader.recognize(frame, (4, 2, 1, 3), scan_level=False)
                self.assertEqual(
                    [(t, "ok") for t in tiers],
                    [
                        (got[f"equip{s}"].value, got[f"equip{s}"].status)
                        for s in range(1, 5)
                    ],
                )
        self.assertIsNotNone(reader.tier_sheet)

    def test_unregistered_or_stale_sheet_uses_legacy_bank(self):
        self.sync()
        original = json.loads(self.manifest.read_bytes())
        for retained in (False, True):
            rows = json.loads(json.dumps(original["assets"]))
            (row,) = [r for r in rows if r["path"] == s3.TIER_ASSET]
            if retained:
                row["sha256"] = "0" * 64
            else:
                rows.remove(row)
            self.manifest.write_text(json.dumps({**original, "assets": rows}))
            reader = EquipmentMenuRecognizer(RecognitionAssetCatalog(self.root))
            self.assertIsNone(reader.tier_sheet)
            self.assertEqual(32, len(reader.tiers))

    def test_invalid_coordinate_or_missing_donor_cannot_publish(self):
        self.sync()
        before = self.manifest.read_bytes()
        region = self.root / s3.REGION
        region.write_bytes(b"{}")
        with self.assertRaisesRegex(ValueError, "coordinates"):
            self.sync(tiers_only=True)
        donor = self.v6 / "templates/equip2_flag/equip2_empty.png"
        donor.unlink()
        with self.assertRaisesRegex(ValueError, "Missing distributor"):
            self.sync()
        self.assertEqual(before, self.manifest.read_bytes())
        self.assertEqual(b"{}", region.read_bytes())

    def test_changed_region_cannot_publish_tiers_for_old_coordinates(self):
        self.sync()
        manifest = self.manifest.read_bytes()
        region = self.root / s3.REGION
        tier = self.root / f"{s3.BASE}/menu/equip2/equip2_T3.png"
        tier.unlink()
        build = s3.build_menu_assets

        def change_region(*args):
            rows = build(*args)
            region.write_bytes(b"{}")
            return rows

        with patch.object(s3, "build_menu_assets", change_region):
            with self.assertRaisesRegex(RuntimeError, "asset changed"):
                self.sync(tiers_only=True)
        self.assertFalse(tier.exists())
        self.assertEqual(b"{}", region.read_bytes())
        self.assertEqual(manifest, self.manifest.read_bytes())

    def test_full_refresh_preserves_basic_bank_added_while_tiers_render(self):
        bank = self.root / s3.BASE / "basic_position_digits.json"
        build = s3.build_menu_assets

        def install_bank(*args):
            rows = build(*args)
            bank.parent.mkdir(parents=True, exist_ok=True)
            bank.write_bytes(b"{}")
            return rows

        with patch.object(s3, "build_menu_assets", install_bank):
            with self.assertRaisesRegex(RuntimeError, "asset changed"):
                self.sync()
        self.assertEqual(b"{}", bank.read_bytes())
        self.assertFalse(self.manifest.exists())
        self.assertFalse((self.root / s3.TIER_ASSET).exists())

    def test_normal_cli_and_tier_repair_without_v6(self):
        cli = [
            sys.executable,
            "-B",
            str(Path(s3.__file__)),
            "--recognition-root",
            str(self.root),
        ]
        first = subprocess.run(
            [*cli, "--v6-root", str(self.v6)],
            capture_output=True,
            text=True,
            check=True,
        )
        data = self.manifest.read_bytes()
        tier = self.root / f"{s3.BASE}/menu/equip3/equip3_T10.png"
        expected = tier.read_bytes()
        tier.unlink()
        second = subprocess.run(
            [*cli, "--tiers-only", "--v6-root", str(self.root / "absent")],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertEqual(json.loads(first.stdout), json.loads(second.stdout))
        self.assertEqual(data, self.manifest.read_bytes())
        self.assertEqual(expected, tier.read_bytes())

    def test_card_confirmation_requires_registered_and_intact_art(self):
        self.sync()
        catalog = RecognitionAssetCatalog(self.root)
        reader = EquipmentMenuRecognizer(catalog)
        self.assertIsNotNone(EquipmentCardTiers.load(catalog, reader.tiers))
        manifest = json.loads(self.manifest.read_bytes())
        (card,) = [r for r in manifest["assets"] if r["path"] == s3.CARD_ASSET]
        manifest["assets"].remove(card)
        self.manifest.write_text(json.dumps(manifest))
        self.assertIsNone(
            EquipmentCardTiers.load(RecognitionAssetCatalog(self.root), reader.tiers)
        )
        (self.root / s3.CARD_ASSET).write_bytes(b"invalid")
        self.assertIsNone(EquipmentCardTiers.load(catalog, reader.tiers))

    def test_partial_refresh_preserves_foreign_rows_and_rejects_identity_collision(
        self,
    ):
        self.sync()
        manifest = json.loads(self.manifest.read_bytes())
        extra = {"path": "extra", "purpose": "unrelated", "scan_kind": "student"}
        manifest["assets"].append(extra)
        self.manifest.write_text(json.dumps(manifest))
        self.sync(tiers_only=True)
        self.assertIn(extra, json.loads(self.manifest.read_bytes())["assets"])
        (tier,) = [r for r in manifest["assets"] if r.get("equipment_value") == "1:T10"]
        manifest["assets"].append({**tier, "path": "another"})
        before = json.dumps(manifest).encode()
        self.manifest.write_bytes(before)
        with self.assertRaisesRegex(ValueError, "identity"):
            self.sync(tiers_only=True)
        self.assertEqual(before, self.manifest.read_bytes())
