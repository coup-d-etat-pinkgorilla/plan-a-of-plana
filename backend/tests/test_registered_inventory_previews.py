import json
import unittest

import test_metadata_manager_read_b as cases
from tools.metadata_manager_preview import PreviewCatalog
from tools.metadata_manager_targets import is_synthetic, target_for


class RegisteredInventoryPreviews(unittest.TestCase):
    def test_numeric_rank_previews_keep_their_location_and_labels(self):
        fixture = cases.PreviewTests()
        self.addCleanup(fixture.doCleanups)
        fixture.setUp()
        path = fixture.registered / "manifest.json"
        manifest = json.loads(path.read_bytes())
        sample = manifest["assets"][0]
        for purpose, label in (("tactical-rank-template", "5위"),
                               ("tactical-rank-glyph-sheet", "순위 판독 글자 · 숫자, 쉼표, 위")):
            raw = dict(sample, path=purpose + ".png", purpose=purpose, rank=5,
                       source_path="generated:tactical-rank-gyeonggi-bold-v1")
            (fixture.registered / raw["path"]).write_bytes((fixture.registered / sample["path"]).read_bytes())
            manifest["assets"] = [raw]
            path.write_text(json.dumps(manifest), encoding="utf8")
            catalog = PreviewCatalog(registered_root=fixture.registered, extracted_root=fixture.derived)
            self.assertIn(label, [r["label"] for r in catalog.rows("1280x720")])
            entry = dict(kind="registered", raw=raw)
            self.assertEqual("target.tactical_rank", target_for(entry))
            self.assertTrue(is_synthetic(entry))
            raw["source_path"] = "external"
            self.assertFalse(is_synthetic(entry))

    def test_only_the_registered_detail_replaces_its_matching_generated_preview(self):
        fixture = cases.PreviewTests()
        self.addCleanup(fixture.doCleanups)
        fixture.setUp()
        path = fixture.registered / "manifest.json"
        manifest = json.loads(path.read_bytes())
        sample = manifest["assets"][0]
        detail = dict(sample, path="equipment.png", purpose="inventory-detail-icon", scan_kind="inventory",
                      identity_value="equipment:Equipment_Test")
        (fixture.registered / detail["path"]).write_bytes((fixture.registered / sample["path"]).read_bytes())
        manifest["assets"].append(detail)
        for source, expected in (("generated:inventory-detail/linear-alpha_over-order21", ["normalized_grid", "registered_template"]),
                                 ("old-recognition-source", ["detail", "normalized_grid"])):
            with self.subTest(source=source):
                detail["source_path"] = source
                path.write_text(json.dumps(manifest), encoding="utf8")
                catalog = PreviewCatalog(registered_root=fixture.registered, extracted_root=fixture.derived)
                rows = catalog.rows("1280x720")
                self.assertEqual(expected, sorted(r["representation"] for r in rows if r["identity"] == "Equipment_Test"))
                self.assertEqual({"detail", "normalized_grid"},
                                 {r["representation"] for r in rows if r["identity"] == "Item_Test"})
