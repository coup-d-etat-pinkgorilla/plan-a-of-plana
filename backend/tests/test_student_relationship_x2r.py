"""49/36 must never be confirmed as nearest whole-template rank50."""
from pathlib import Path
import hashlib,json,unittest
from unittest.mock import patch
from PIL import Image
from core.recognition_assets import RecognitionAssetCatalog
from core.student_scan_recognizer import StudentBasicRecognizer
from core.studio_numeric_bank import StudioNumericMatch

FIXTURES=Path(__file__).parent/'fixtures/student_relationship_x2r'


class StudentRelationshipX2RTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.reader=StudentBasicRecognizer(RecognitionAssetCatalog())
        cls.records=json.loads((FIXTURES/'manifest.json').read_text(encoding='utf-8'))['records']

    def test_low_confidence_whole_rank_match_never_supplies_a_value(self):
        for record in self.records:
            with self.subTest(rank=record['rank']):
                path=FIXTURES/record['file']
                self.assertEqual(record['sha256'],hashlib.sha256(path.read_bytes()).hexdigest())
                with Image.open(path) as roi:result=self.reader.read_relationship_rank(roi,{})
                if record['rank'] in (36,49):
                    self.assertFalse(result.confirmed,result.note)
                    self.assertIsNone(result.value,result.note)
                elif result.confirmed:
                    self.assertEqual(50,result.value,result.note)

    def test_complete_position_bank_still_reads_36_49_and_50(self):
        for value in (36,49,50):
            with self.subTest(rank=value):
                match=StudioNumericMatch(value,.99,.8,tuple(str(value)),((0,0),(0,0)),True)
                with patch.object(self.reader.studio_numeric_bank,'match',return_value=match):
                    result=self.reader.read_relationship_rank(None,{})
                self.assertTrue(result.confirmed,result.note);self.assertEqual(value,result.value)

    def test_no_heart_never_becomes_a_rank(self):
        with Image.new('RGB',(70,40),'black') as roi:result=self.reader.read_relationship_rank(roi,{})
        self.assertFalse(result.confirmed);self.assertIsNone(result.value)


if __name__=='__main__':unittest.main()
