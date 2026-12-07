import json
from hashlib import sha256
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image

from tools import inventory_icon_export as icons
from tools import sync_inventory_f9_assets as sync


def write_json(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj), encoding="utf-8")


class InventoryDetailPublicationTests(unittest.TestCase):
    def test_reviewed_geometry_keeps_equipment_and_item_sources_distinct(self):
        regions = json.loads((sync.DEST / icons.REGIONS).read_bytes())
        icons.validate_geometry(regions)
        regions["profiles"]["equipment"]["source"] = "item"
        with self.assertRaisesRegex(ValueError, "geometry"):
            icons.validate_geometry(regions)

    def test_pack_manifest_checked_before_any_output(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            put = root / "prepared"
            write_json(put / "manifest.json", {"entries": []})
            with self.assertRaisesRegex(ValueError, "Unreviewed"):
                icons.export_icons(root / "output", put)
            self.assertFalse((root / "output").exists())

    def test_default_f9_catalog_uses_reviewed_generated_icons(self):
        rows = json.loads((sync.DEST / icons.MANIFEST).read_bytes())["assets"]
        rows = [r for r in rows if r["purpose"] == icons.PURPOSE]
        regions = json.loads((sync.DEST / icons.REGIONS).read_bytes())
        self.assertEqual(regions["detail_icon_model"], icons.MODEL)
        self.assertTrue(all(row["source_path"] == icons.SOURCE for row in rows))
        self.assertIn(icons.roster(rows), {icons.BASE, icons.EXPANDED, icons.BLUEPRINTS, icons.ELEPHS})
        self.assertEqual(icons.roster(rows), regions.get("detail_icon_roster", icons.BASE))
        self.assertNotEqual(icons.roster([*rows[:-1], rows[0]]), icons.roster(rows))

    def test_new_install_uses_verified_shipped_bytes_and_refuses_damaged_source(self):
        with TemporaryDirectory() as tmp:
            source = Path(tmp) / "shipped"
            target = Path(tmp) / "stage"
            identity = "presents:gift"
            relative = icons.relative(identity)
            path = source / relative
            path.parent.mkdir(parents=True)
            with Image.new("RGB", (14, 13), "orange") as image:
                image.save(path)
            blob = path.read_bytes()
            rows = [dict(path=relative, scan_kind="inventory", purpose=icons.PURPOSE, required=True,
                         bytes=len(blob), sha256=sha256(blob).hexdigest(), source_path=icons.SOURCE,
                         identity_value=identity)]
            write_json(source / icons.MANIFEST, {"version": 1, "assets": rows})
            with patch.object(icons, "BASE", icons.roster(rows)):
                self.assertEqual(rows, icons.export_icons(target, installed_source=source))
                self.assertEqual(blob, (target / relative).read_bytes())
                path.write_bytes(blob + b"changed")
                second = Path(tmp) / "second"
                with self.assertRaisesRegex(ValueError, "Damaged installed"):
                    icons.export_icons(second, installed_source=source)
                self.assertFalse(second.exists())

    def test_full_rebuild_keeps_original_template_workflow_and_failed_rebuild(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            legacy = root / "v6"
            output = root / "recognition"
            bounds = {"points_ratio": [{"x": .1, "y": .2}, {"x": .4, "y": .5}]}
            for source in ("item", "equipment"):
                write_json(legacy / "regions" / f"{source}_regions.json", {source: {}})
                dirname = "inventory_count" if source == "item" else "equipment_count"
                write_json(legacy / "templates" / dirname / "layout.json", {"digit_groups": []})
                initial = root / "debug/scanner_f9_live" / f"{source}-initial" / "frame.png"
                initial.parent.mkdir(parents=True)
                with Image.new("RGB", (256,144), "white") as image:
                    image.save(initial)
            icon_dir = legacy / "templates/inventory_detail/presents"
            names = legacy / "templates/inventory_detail_names"
            write_json(icon_dir / "icon.json", bounds)
            write_json(names / "item_name_image_region.region.json", bounds)
            (names / "presents").mkdir()
            with Image.new("RGB", (16,16), "blue") as image:
                image.save(icon_dir / "Item.png")
                image.save(names / "presents/Item.png")
            with patch.multiple(sync, ROOT=root, DEST=output, V6=legacy):
                sync.main()
                before = {p: p.read_bytes() for p in output.rglob("*") if p.is_file()}
                manifest = json.loads(before[output / icons.MANIFEST])
                self.assertEqual(1, sum(r["purpose"] == icons.PURPOSE for r in manifest["assets"]))
                self.assertNotIn("detail_icon_model", json.loads(before[output / icons.REGIONS]))
                sync.main()
                (legacy / "templates/inventory_count/layout.json").unlink()
                with self.assertRaises(FileNotFoundError):
                    sync.main()
                self.assertEqual(before, {p: p.read_bytes() for p in output.rglob("*") if p.is_file()})


if __name__ == "__main__":
    unittest.main()
