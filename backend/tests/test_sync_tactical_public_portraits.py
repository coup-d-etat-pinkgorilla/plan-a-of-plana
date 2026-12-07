from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from PIL import Image

from tools import recognition_asset_publication, sync_tactical_public_portraits as sync


def png(color):
    with Image.new("RGBA", (252, 204), color) as image, BytesIO() as stream:
        image.save(stream, format="PNG")
        return stream.getvalue(), sha256(image.tobytes()).hexdigest()


class TacticalTextureReviewTests(unittest.TestCase):
    def test_missing_duplicate_and_changed_public_textures_require_review(self):
        with TemporaryDirectory() as temp:
            game = Path(temp)
            resources = sync.resource_dir(game)
            catalog_file = resources / "Catalog/Windows/catalog_Windows.bytes"
            catalog_file.parent.mkdir(parents=True)
            catalog_file.write_bytes(b"synthetic catalog")
            catalog_pin = sha256(catalog_file.read_bytes()).hexdigest()
            bundle = resources / "GameData/Windows/portrait.bundle"
            bundle.parent.mkdir(parents=True)
            bundle.write_bytes(b"synthetic bundle")
            _, pixels = png("green")
            rows = {"sample":{"address":"uis/01_common/01_character/student_portrait_sample","pixel_sha256":pixels}}
            def texture(color):
                return SimpleNamespace(type=SimpleNamespace(name="Texture2D"),peek_name=lambda:"Student_Portrait_Sample",
                                       read=lambda:SimpleNamespace(image=Image.new("RGBA",(252,204),color)))
            catalog = SimpleNamespace(bundle_for=lambda address:"portrait.bundle")
            for objects, message in (([], "Incomplete"),([texture("red")], "needs review"),
                                     ([texture("green"),texture("green")], "Ambiguous")):
                with self.subTest(message=message), patch.object(sync,"AddressablesCatalog",return_value=catalog), \
                     patch.dict(sys.modules,{"UnityPy":SimpleNamespace(load=lambda file:SimpleNamespace(objects=objects))}):
                    with self.assertRaisesRegex(ValueError,message):
                        sync.render(game,rows,catalog_pin)
            with self.assertRaisesRegex(ValueError,"catalog changed"):
                sync.render(game,rows,"0"*64)


class TacticalPublicPortraitPublisherTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.manifest = self.root / "manifest.json"
        self.roster = self.root / "students.json"
        self.roster.write_text(json.dumps({"students":{"student":{}},"forms":{"student":[{"template_name":"student_1.png"}]}}),encoding="utf8")
        self.enterContext(patch.object(sync, "METADATA", self.roster))
        old, _ = png("blue")
        self.new, pixels = png("green")
        self.old = old
        self.entry = dict(path=sync.DIRECTORY+"student_1.png", purpose=sync.PURPOSE, scan_kind="tactical_lobby",
                          student_id="student", required=True, bytes=len(old), sha256=sha256(old).hexdigest(), source_path=sync.SOURCE)
        self.file = self.root / self.entry["path"]
        self.file.parent.mkdir(parents=True)
        self.file.write_bytes(old)
        self.other = dict(path="ranks/example.png", purpose="tactical-rank-template")
        self.manifest.write_text(json.dumps({"version":1, "assets":[self.other, self.entry]}), encoding="utf8")
        recipe = {"rows":{"student_1":{"student_id":"student","pixel_sha256":pixels,"previous_png_sha256":self.entry["sha256"]}},
                  "registration_order":["student_1"], "legacy":{}, "source_catalog":"a"*64}
        self.enterContext(patch.object(sync, "load_recipe", return_value=recipe))
        self.enterContext(patch.object(sync, "render", return_value={"student_1":self.new}))

    def test_refreshes_the_second_form_and_preserves_repeat_bytes(self):
        self.assertEqual(1, sync.synchronize(None, self.root)["written"])
        saved = self.manifest.read_bytes()
        other, row = json.loads(saved)["assets"]
        self.assertEqual(self.other, other)
        self.assertEqual("student", row["student_id"])
        self.assertEqual(sha256(self.new).hexdigest(),row["sha256"])
        self.assertEqual(self.new, self.file.read_bytes())
        self.assertEqual({"portraits":1,"written":0,"manifest_changed":False}, sync.synchronize(None, self.root))
        self.assertEqual(saved, self.manifest.read_bytes())

    def test_refresh_preserves_interleaved_order_when_recipe_sorts_differently(self):
        recipe = sync.load_recipe.return_value
        new_stem = "another"
        recipe["rows"][new_stem] = dict(recipe["rows"]["student_1"], student_id=new_stem)
        recipe["registration_order"] = [new_stem, "student_1"]
        sync.render.return_value[new_stem] = self.new
        roster = json.loads(self.roster.read_bytes())
        roster["students"][new_stem] = {}
        self.roster.write_text(json.dumps(roster), encoding="utf8")
        second = dict(self.entry, path=sync.DIRECTORY+new_stem+".png", student_id=new_stem)
        (self.root/second["path"]).write_bytes(self.old)
        rows = [self.entry, self.other, second]
        self.manifest.write_text(json.dumps({"version":1, "assets":rows}), encoding="utf8")
        self.assertEqual(2, sync.synchronize(None, self.root)["written"])
        after = json.loads(self.manifest.read_bytes())["assets"]
        self.assertEqual([row["path"] for row in rows], [row["path"] for row in after])
        self.assertEqual(self.other, after[1])

    def test_conflicting_file_is_preserved(self):
        original = self.manifest.read_bytes()
        self.file.write_bytes(b"independent change")
        with self.assertRaisesRegex(ValueError, "differs from registration"):
            sync.synchronize(None, self.root)
        self.assertEqual(original, self.manifest.read_bytes())
        self.assertEqual(b"independent change", self.file.read_bytes())

    def test_new_student_or_changed_form_requires_a_review_before_any_writes(self):
        previous = self.manifest.read_bytes()
        self.roster.write_text(json.dumps({"students":{"new_student":{}},"forms":{}}),encoding="utf8")
        with self.assertRaisesRegex(ValueError, "roster or combat forms"):
            sync.synchronize(None,self.root)
        self.assertEqual(previous,self.manifest.read_bytes())
        self.assertEqual(self.old,self.file.read_bytes())

    def test_rolls_back_the_png_if_publishing_the_manifest_fails(self):
        original = self.manifest.read_bytes()
        replace = recognition_asset_publication._replace
        def fail_manifest(path, data):
            if path == self.manifest:
                raise OSError("synthetic publication interruption")
            replace(path, data)
        with patch.object(recognition_asset_publication, "_replace", side_effect=fail_manifest):
            with self.assertRaisesRegex(OSError, "synthetic publication interruption"):
                sync.synchronize(None, self.root)
        self.assertEqual(self.old, self.file.read_bytes())
        self.assertEqual(original, self.manifest.read_bytes())


if __name__ == "__main__":
    unittest.main()
