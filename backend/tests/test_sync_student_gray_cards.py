from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import recognition_asset_publication, sync_student_gray_cards as sync


class StudentGrayCardPublicationTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.manifest = self.root/sync.MANIFEST
        self.other = {"path":"example.png","purpose":"other","note":"preserve"}
        self.original = {"version":1,"extension":True,"assets":[self.other]}
        self.manifest.write_text(json.dumps(self.original),encoding="utf8")
        names = {"templates/generated/student_equipment/cards/Badge.png":sync.PURPOSE,
                 sync.ATLAS:sync.INNER[sync.ATLAS][0],sync.METADATA:sync.INNER[sync.METADATA][0]}
        self.files = {path:path.encode() for path in names}
        rows = {path:dict(path=path,purpose=purpose,scan_kind="student",required=True,bytes=len(data),
                         sha256=sha256(data).hexdigest(),source_path=sync.SOURCE)
                for path,purpose in names.items() for data in [self.files[path]]}
        self.enterContext(patch.object(sync,"generate",return_value=(rows,self.files)))

    def test_repeat_preserves_bytes_order_and_extensions(self):
        self.assertEqual(sync.synchronize(self.root,self.root)["written"],3)
        document = json.loads(self.manifest.read_bytes())
        document["assets"][1]["extension"] = 17
        document["assets"].insert(2,document["assets"].pop(0))
        self.manifest.write_text(json.dumps(document),encoding="utf8")
        original = self.manifest.read_bytes()
        self.assertFalse(sync.synchronize(self.root,self.root)["manifest_changed"])
        self.assertEqual(original,self.manifest.read_bytes())

    def test_unregistered_collision_stops_all_writes(self):
        file = self.root/sync.ATLAS
        file.parent.mkdir(parents=True)
        file.write_bytes(b"other work")
        before = self.manifest.read_bytes()
        with self.assertRaisesRegex(ValueError,"Unregistered"):
            sync.synchronize(self.root,self.root)
        self.assertEqual(file.read_bytes(),b"other work")
        self.assertEqual(self.manifest.read_bytes(),before)
        self.assertFalse((self.root/sync.METADATA).exists())

    def test_failed_manifest_rolls_back_both_banks_and_sheet(self):
        replace = recognition_asset_publication._replace
        def fail_manifest(path, content):
            if path == self.manifest:
                raise OSError("synthetic interruption")
            return replace(path,content)
        before = self.manifest.read_bytes()
        with patch.object(recognition_asset_publication,"_replace",side_effect=fail_manifest):
            with self.assertRaisesRegex(OSError,"interruption"):
                sync.synchronize(self.root,self.root)
        self.assertEqual(self.manifest.read_bytes(),before)
        self.assertTrue(all(not (self.root/path).exists() for path in self.files))

    def test_changed_registered_file_remains_intact(self):
        sync.synchronize(self.root,self.root)
        file = self.root/sync.ATLAS
        file.write_bytes(b"edited")
        before = self.manifest.read_bytes()
        with self.assertRaisesRegex(ValueError,"conflicts"):
            sync.synchronize(self.root,self.root)
        self.assertEqual(file.read_bytes(),b"edited")
        self.assertEqual(self.manifest.read_bytes(),before)
