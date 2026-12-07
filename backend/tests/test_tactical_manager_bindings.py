import json
import unittest

import test_metadata_manager_read_b as cases
from tools.metadata_manager_preview import PreviewCatalog
from tools.metadata_manager_targets import is_synthetic


class TacticalManagerBindings(unittest.TestCase):
    def test_published_rank_strings_have_the_unit_in_the_manager(self):
        fixture = cases.PreviewTests()
        self.addCleanup(fixture.doCleanups)
        fixture.setUp()
        path = fixture.registered / "manifest.json"
        manifest = json.loads(path.read_bytes())
        manifest["assets"][0].update(purpose="tactical-rank-template", rank="8",
            source_path="generated:tactical-rank-gyeonggi-bold-v1")
        path.write_text(json.dumps(manifest), encoding="utf8")
        catalog = PreviewCatalog(registered_root=fixture.registered, extracted_root=fixture.derived)
        self.assertIn("8위", [r["label"] for r in catalog.rows("1280x720")])

    def test_only_the_registered_name_generator_enters_synthetic_filter(self):
        raw={"purpose":"tactical-name-template","source_path":"generated:tactical-name-layout-v1"}
        self.assertTrue(is_synthetic({"kind":"registered","raw":raw}))
        raw["source_path"]="legacy"
        self.assertFalse(is_synthetic({"kind":"registered","raw":raw}))
