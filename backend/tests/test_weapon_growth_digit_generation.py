import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image

from core.recognition_assets import RecognitionAssetCatalog
from core.student_weapon_recognizer import StudentWeaponRecognizer
from tools import sync_student_weapon_s2w_assets as weapon_sync
from tools.build_weapon_growth_digits import generate_weapon_levels
from tools.build_weapon_growth_stars import generate_weapon_stars


class WeaponGrowthDigitGenerationTests(unittest.TestCase):
    def test_rebuild_preserves_v7_lock_and_its_capture_region(self):
        root = weapon_sync.RECOGNITION_ROOT
        region_file = Path("regions/student_weapon_regions.json")
        regions = json.loads((root / region_file).read_bytes())
        with tempfile.TemporaryDirectory() as tmp:
            reference = Path(tmp) / "reference"
            source = reference / "regions"
            source.mkdir(parents=True)
            menu = {name: regions[name] for name in ("weapon_level_digit1", "weapon_level_digit2", "weapon_star_region")}
            (source / "student_weaponmenu_regions.json").write_text(json.dumps(menu), encoding="utf8")
            states = reference / "templates/weapon_state"
            states.mkdir(parents=True)
            for path, (purpose, _) in weapon_sync.CONTROLS.items():
                if purpose == "student-weapon-state-template":
                    (states / Path(path).name).write_bytes((root / path).read_bytes())
            basic = {key: regions[key] for key in ("weapon_info_menu_button", "weapon_menu_quit_button")}
            basic["weapon_detect_flag_region"] = regions["basic_weapon_state_region"]
            (source / "student_data_regions.json").write_text(json.dumps({"student_data": basic}), encoding="utf8")
            target = Path(tmp) / "rebuilt"
            with patch.object(weapon_sync, "V6_ROOT", reference):
                weapon_sync.sync(target)
            rebuilt = json.loads((target / "student_weapon_manifest.json").read_bytes())["assets"]
            lock, = (row for row in rebuilt if row["purpose"] == "student-weapon-lock-template")
            self.assertEqual((root / lock["path"]).read_bytes(), (target / lock["path"]).read_bytes())
            self.assertEqual(regions["basic_weapon_lock_region"],
                             json.loads((target / region_file).read_bytes())["basic_weapon_lock_region"])
            manifest = target / "student_weapon_manifest.json"
            first = manifest.read_bytes()
            packaged = json.loads((root / manifest.name).read_bytes())["assets"]
            def registrations(rows):
                return [(row["path"], row["purpose"], row.get("weapon_value")) for row in rows]

            self.assertCountEqual(registrations(packaged), registrations(rebuilt))
            basic_star, = (row for row in rebuilt if row["purpose"] == "student-weapon-basic-star-template")
            self.assertEqual((root / basic_star["path"]).read_bytes(), (target / basic_star["path"]).read_bytes())
            (target / "templates/generated/weapon_growth/2_0.png").unlink()
            weapon_sync.sync(target, growth_only=True)
            self.assertEqual(first, manifest.read_bytes())
            with patch.object(weapon_sync, "V6_ROOT", reference):
                weapon_sync.sync(target)
                self.assertEqual(first, manifest.read_bytes())
                (states / "NO_WEAPON_SYSTEM.png").unlink()
                with self.assertRaisesRegex(ValueError, "three distributor"):
                    weapon_sync.sync(target)
            self.assertEqual(first, manifest.read_bytes())

    def test_clean_generation_matches_every_packaged_digit(self):
        root = Path(__file__).resolve().parents[1] / "assets/recognition/v1"
        catalog = RecognitionAssetCatalog(root)
        packaged = {asset.identity: asset for asset in catalog.assets("student", "student-weapon-menu-level-template")}
        with tempfile.TemporaryDirectory() as tmp:
            rows = generate_weapon_levels(Path(tmp))
            self.assertEqual(set(packaged), {row["weapon_value"] for row in rows})
            for row in rows:
                with self.subTest(digit=row["weapon_value"]):
                    asset = packaged[row["weapon_value"]]
                    self.assertEqual(asset.path, row["path"])
                    with Image.open(root / asset.path) as reference, Image.open(Path(tmp) / row["path"]) as new:
                        self.assertEqual((reference.mode, reference.size, reference.tobytes()),
                                         (new.mode, new.size, new.tobytes()))

    def test_generated_stars_match_pack_and_fifth_is_rejected(self):
        root = weapon_sync.RECOGNITION_ROOT
        reader = StudentWeaponRecognizer(RecognitionAssetCatalog(root))
        self.addCleanup(reader.close)
        with tempfile.TemporaryDirectory() as tmp:
            rows = generate_weapon_stars(Path(tmp))
            self.assertEqual([1, 2, 3, 4, 5], [int(row["weapon_value"]) for row in rows])
            region = reader.regions["weapon_star_region"]
            with Image.new("RGB", (1280, 720), "white") as frame:
                x, y, right, bottom = (round(region[key] * scale) for key, scale in
                                       zip(("x1", "y1", "x2", "y2"), (1280, 720, 1280, 720)))
                self.assertIsNone(reader.recognize_menu(frame)["weapon_star"].value)
                for row in rows:
                    with self.subTest(grade=row["weapon_value"]):
                        with Image.open(root / row["path"]) as packed, Image.open(Path(tmp) / row["path"]) as new:
                            self.assertEqual((packed.size, packed.tobytes()), (new.size, new.tobytes()))
                            with new.resize((right - x, bottom - y), Image.Resampling.LANCZOS) as tile:
                                frame.paste(tile, (x, y))
                        result = reader.recognize_menu(frame)["weapon_star"]
                        expected = int(row["weapon_value"])
                        self.assertEqual(expected if expected <= 4 else None, result.value)

    def test_registered_weapon_screen_reads_sixty(self):
        folder = Path(__file__).parent / "fixtures/student_panel_f2_live"
        record = next(row for row in json.loads((folder / "manifest.json").read_bytes())["records"]
                      if row["file"] == "weapon.png")
        frame = folder / record["file"]
        self.assertEqual(hashlib.sha256(frame.read_bytes()).hexdigest(), record["sha256"])
        root = Path(__file__).resolve().parents[1] / "assets/recognition/v1"
        reader = StudentWeaponRecognizer(RecognitionAssetCatalog(root))
        self.addCleanup(reader.close)
        with Image.open(frame) as image:
            observed = reader.recognize_menu(image)
        self.assertEqual(4, observed["weapon_star"].value)
        level = observed["weapon_level"]
        self.assertTrue(level.confirmed)
        self.assertEqual(60, level.value)
