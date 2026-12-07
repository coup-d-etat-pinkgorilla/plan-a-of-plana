from pathlib import Path
import unittest

from PIL import Image, ImageDraw
from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_recognizer import StudentEquipmentRecognizer


class EmptyEquipmentCrop(unittest.TestCase):
    def test_sparse_grey_card_cannot_be_a_t1_bag(self):
        root = Path(__file__).resolve().parents[1] / "assets/recognition/v1"
        catalog = RecognitionAssetCatalog(root, game_finder=lambda:None)
        reader = StudentEquipmentRecognizer(catalog)
        self.addCleanup(reader.close)
        region = catalog.region("student")["basic_equipment_2_icon_region"]
        for width, height in [(100,80),(200,160)]:
            scale = width // 100
            with self.subTest(width=width), Image.new("RGB",(width,height),(186,186,186)) as image:
                draw = ImageDraw.Draw(image)
                draw.rectangle((32*scale,30*scale,33*scale-1,31*scale-1),fill="white")
                draw.rectangle((52*scale,43*scale,54*scale-1,45*scale-1),fill="white")
                self.assertIsNone(reader.read_direct_tier(image,"Bag",region).value)
                self.assertIsNone(reader.read_tier(image,"Bag",region).value)
