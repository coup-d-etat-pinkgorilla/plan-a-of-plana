import base64
import json
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from PIL import Image
from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_cards import FAMILIES, PURPOSE, StudentEquipmentCards
from tools.metadata_manager_preview import PreviewCatalog
from tools.metadata_manager_targets import is_synthetic, target_for


class StudentEquipmentCardPreviews(unittest.TestCase):
    def test_each_tier_exposes_the_two_scanner_comparison_locations(self):
        root=Path(__file__).resolve().parents[1]/"assets/recognition/v1"
        temp=TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        fixture=Path(temp.name)
        rows=[r for r in json.loads((root/"student_equipment_manifest.json").read_bytes())["assets"] if r["purpose"]==PURPOSE]
        (fixture/"manifest.json").write_text(json.dumps(dict(version=1,assets=rows)))
        for r in rows:
            path=fixture/r["path"]
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes((root/r["path"]).read_bytes())
        catalog=PreviewCatalog(registered_root=fixture)
        selected=[(key,entry) for key,(_,entry) in catalog.entries.items()
                  if entry.get("raw",{}).get("purpose")==PURPOSE]
        self.assertEqual(len(selected),180)
        self.assertEqual(len({key for key,_ in selected}),180)
        reader=StudentEquipmentCards(RecognitionAssetCatalog(fixture))
        self.addCleanup(reader.close)
        for key,entry in selected:
            self.assertTrue(is_synthetic(entry))
            self.assertEqual(target_for(entry),"target.equipment_tier")
            number,layout=entry["card"]
            family=Path(entry["raw"]["path"]).stem
            self.assertIn(family,FAMILIES)
            if family!="Badge" or number not in (1,10):
                continue
            payload=catalog.image(key)
            with Image.open(BytesIO(base64.b64decode(payload["data"]))) as preview,reader.crop(reader.sheet(family),number,basic=layout=="basic") as pixels:
                self.assertEqual(preview.size,pixels.size)
                self.assertEqual(preview.tobytes(),pixels.tobytes())
