from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import Image

from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_cards import PREFIX, PURPOSE, FAMILIES, StudentEquipmentCards
from core.student_equipment_recognizer import StudentEquipmentRecognizer


class CombinedEquipmentCardTests(unittest.TestCase):
    def setUp(self):
        self.catalog=RecognitionAssetCatalog(Path(__file__).resolve().parents[1]/"assets/recognition/v1")

    def test_lazy_family_and_both_layouts(self):
        cards=StudentEquipmentCards(self.catalog)
        self.addCleanup(cards.close)
        self.assertEqual(cards.loads,0)
        for family in FAMILIES:
            sheet=cards.sheet(family)
            self.assertIsNotNone(sheet)
            for n in range(1,11):
                with cards.crop(sheet,n,basic=False) as native,cards.crop(sheet,n,basic=True) as basic:
                    self.assertEqual(native.size,(304,240))
                    self.assertEqual(basic.size,(200,160))
                self.assertIs(cards.sheet(family),sheet)
        self.assertEqual(cards.loads,len(FAMILIES))
        self.assertIsNone(cards.sheet("unregistered"))
        cards.close()
        self.assertIsNotNone(cards.sheet("Badge"))

    def test_incomplete_reordered_or_drifted_registration(self):
        rows=self.catalog.assets("student",PURPOSE)
        for registrations,usable in ((rows[:-1],False),(rows[::-1],True),
                                     ([replace(rows[0],sha256="0"*64)]+rows[1:],False),
                                     (rows+[rows[0]],False),([],False)):
            with self.subTest(usable=usable,count=len(registrations)),patch.object(self.catalog,"assets",return_value=registrations):
                cards=StudentEquipmentCards(self.catalog)
                try:
                    self.assertEqual(cards.sheet("Badge") is not None,usable)
                finally:
                    cards.close()

    def test_wrong_and_missing_family_data_use_the_whole_original_comparison(self):
        reader=StudentEquipmentRecognizer(self.catalog)
        self.addCleanup(reader.close)
        region=self.catalog.region("student")["basic_equipment_1_icon_region"]
        legacy=reader._legacy_base_card("Badge","T10")
        self.addCleanup(legacy.close)
        with patch.object(reader.combined_cards,"sheet",return_value=None):
            reference=reader._read_synthesized_tier(legacy,"Badge",region)
        true_resolve=self.catalog.resolve
        with TemporaryDirectory() as tmp:
            bad=Path(tmp)/"bad.png"
            def resolve(path):
                return bad if path==PREFIX+"Badge.png" else true_resolve(path)
            with patch.object(self.catalog,"resolve",side_effect=resolve):
                for exists in (False,True):
                    if exists:
                        bad.write_bytes(b"damaged")
                    with self.subTest(exists=exists):
                        self.assertIsNone(reader.combined_cards.sheet("Badge"))
                        self.assertEqual(reader._read_synthesized_tier(legacy,"Badge",region),reference)
                        self.assertEqual(reader._base_card("Badge","T10").tobytes(),legacy.tobytes())
        self.assertIsNotNone(reader.combined_cards.sheet("Badge"))


if __name__=="__main__":
    unittest.main()
