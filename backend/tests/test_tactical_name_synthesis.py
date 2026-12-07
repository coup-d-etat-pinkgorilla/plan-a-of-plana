from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from PIL import Image, ImageDraw, ImageFont
from core.recognition_assets import RecognitionAssetCatalog
from core.scanner_session import ScannerError
from core.tactical_name_field import FONT, PURPOSE, SOURCE, NameField
from tools.export_tactical_name_assets import build


class SyntheticNamesTests(unittest.TestCase):
    def setUp(self):
        self.temp=TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        source=RecognitionAssetCatalog().resolve(FONT)
        p=self.root/FONT
        p.parent.mkdir(parents=True)
        self.font=source.read_bytes()
        p.write_bytes(self.font)
        reg="regions/tactic.json"
        region_data=json.dumps(dict(rows=[dict(name=dict(x1=.3613281,x2=.5820313,y1=.3923611,y2=.4513889))])).encode()
        (self.root/reg).parent.mkdir()
        (self.root/reg).write_bytes(region_data)
        self.base=[dict(path=FONT,purpose="student-synthetic-digit-template",scan_kind="student",bytes=len(self.font),
                       sha256=sha256(self.font).hexdigest(),required=True),
                   dict(path=reg,purpose="tactical-lobby-regions",scan_kind="tactical_lobby",bytes=len(region_data),
                       sha256=sha256(region_data).hexdigest(),required=True)]
        self.set_entries([])
        self.names=("가을별","가을볕")
        self.paths=[f"templates/tactical_lobby/names/opponent_{i}.png" for i in range(2)]
        self.prepared=build(self.catalog,zip(self.paths,self.names))
        self.set_entries([r for r,_ in self.prepared])

    def set_entries(self,rows):
        (self.root/"manifest.json").write_text(json.dumps(dict(version=1,assets=self.base+rows)),encoding="utf8")
        self.catalog=RecognitionAssetCatalog(self.root)

    def query(self,text):
        # Independent whole-line source at 1440p, projected to the first row at 720p.
        font=ImageFont.truetype(BytesIO(self.font),42)
        im=Image.new("RGB",(566,86),(235,235,235))
        ImageDraw.Draw(im).text((128,8),text,font=font,fill=(61,61,61),anchor="lt")
        return im.resize((283,43),Image.Resampling.LANCZOS)

    def test_close_names_resolve_without_opening_reference_images(self):
        field=NameField(self.catalog)
        for name in self.names:
            with self.subTest(name=name):
                self.assertEqual(name,field.match(self.query(name)).identity)
        self.assertEqual("unreadable_name",field.match(self.query("가을벌")).source)
        self.assertTrue(all(not self.catalog.resolve(key).exists() for key in self.paths))

    def test_incomplete_bank_and_corrupt_font_fail_at_name_read(self):
        rows=[r.copy() for r,_ in self.prepared]
        rows[0].pop("source_path")
        self.set_entries(rows)
        with self.assertRaisesRegex(ScannerError,"inconsistent"):
            NameField(self.catalog).match(self.query(self.names[0]))
        self.set_entries([r for r,_ in self.prepared])
        (self.root/FONT).write_bytes(self.font[:-1])
        field=NameField(self.catalog)
        with self.assertRaisesRegex(ScannerError,"verification"):
            field.match(self.query(self.names[0]))
        (self.root/FONT).write_bytes(self.font)
        self.assertEqual(self.names[0],field.match(self.query(self.names[0])).identity)

    def test_deterministic_export_and_directory_constraint(self):
        self.assertEqual(self.prepared,build(self.catalog,zip(self.paths,self.names)))
        with self.assertRaises(ValueError):
            build(self.catalog,[("../private.png","가상")])
        with self.assertRaises(ValueError):
            build(self.catalog,[(self.paths[0],"가상"),(self.paths[0],"표본")])
