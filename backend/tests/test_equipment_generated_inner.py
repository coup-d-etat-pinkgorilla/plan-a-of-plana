from hashlib import sha256
import json
from pathlib import Path
import unittest
from PIL import Image
from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_recognizer import StudentEquipmentRecognizer
from core.student_equipment_cards import FAMILIES
from core.student_scan_recognizer import StudentBasicCropSet
from tools.export_student_equipment_inner_atlas import ATLAS,METADATA,build_inner_atlas


class GeneratedBasicEquipment(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root=Path(__file__).resolve().parents[1]/"assets/recognition/v1"
        cls.catalog=RecognitionAssetCatalog(cls.root,game_finder=lambda:None)
        cls.regions=cls.catalog.region("student")

    def test_published_bank_rebuilds_from_nine_sheets(self):
        outputs,inputs=build_inner_atlas(self.root)
        self.assertEqual(len(inputs),9)
        self.assertEqual(set(outputs),{ATLAS,METADATA})
        for path,data in outputs.items():
            self.assertEqual(data,(self.root/path).read_bytes())
        self.assertEqual(len(json.loads(outputs[METADATA])["records"]),90)

    def test_uniform_regions_cannot_confirm_a_tier(self):
        reader=StudentEquipmentRecognizer(self.catalog)
        self.addCleanup(reader.close)
        for color in ("white","black",(181,188,199)):
            with Image.new("RGB",(100,80),color) as frame:
                for family in FAMILIES:
                    region=self.regions["basic_equipment_1_icon_region"]
                    self.assertIsNone(reader.read_direct_tier(frame,family,region).value)
                    self.assertIsNone(reader.read_tier(frame,family,region).value)

    def test_conflicting_empty_marker_requires_detail_only_for_that_slot(self):
        folder=Path(__file__).resolve().parent/"fixtures/student_equipment_f7_live"
        source=next(r for r in json.loads((folder/"manifest.json").read_bytes())["assets"] if r["file"]=="mika-basic.png")
        path=folder/source["file"]
        self.assertEqual(sha256(path.read_bytes()).hexdigest(),source["sha256"])
        reader=StudentEquipmentRecognizer(self.catalog)
        self.addCleanup(reader.close)
        with Image.open(path) as frame:
            crops=StudentBasicCropSet.from_frame(frame,self.regions)
        self.addCleanup(crops.close)
        marker=crops.images["basic_equipment_2_empty_dot_region"]
        marker.paste((255,185,24),(0,0,*marker.size))
        fields,slots=reader.recognize(crops,student_ref="mika",student_level=90)
        self.assertEqual(slots,(2,))
        self.assertIsNone(fields["equip2"].value)
        self.assertIsNone(fields["equip2_level"].value)
        self.assertEqual(fields["equip1"].value,"T10")
        self.assertEqual(fields["equip3"].value,"T10")
