import unittest
from types import SimpleNamespace
from unittest.mock import Mock
from PIL import Image
from core.student_attribute_render_bank import AttributeRenderBank, KEYS, SOURCE, tile_size
from core.student_identity_recovery import StudentIdentityRecognizer
from tools.metadata_manager_targets import attribute_render_label, is_synthetic

class AttributeRenderBankTests(unittest.TestCase):
    def test_crop_rounds_both_frame_edges(self):
        self.assertEqual(tile_size(dict(x1=.101,x2=.123,y1=.1,y2=.2),1280),(28,72))

    def test_missing_sheet_rejected_before_pixel_read(self):
        catalog=Mock()
        catalog.assets.return_value=[SimpleNamespace(identity="1280"),SimpleNamespace(identity="1600")]
        with self.assertRaisesRegex(ValueError,"incomplete"):
            AttributeRenderBank(catalog,{},dict.fromkeys(KEYS))
        catalog.resolve.assert_not_called()

    def test_partial_catalog_never_commits_a_loaded_bank(self):
        catalog=Mock()
        catalog.assets.return_value=[SimpleNamespace(source_path=SOURCE),SimpleNamespace(source_path="../legacy")]
        recognizer=StudentIdentityRecognizer(catalog)
        with self.assertRaisesRegex(ValueError,"incomplete"):
            recognizer._load()
        self.assertEqual(recognizer.templates,{})
        self.assertIsNone(recognizer.render_bank)
        catalog.resolve.assert_not_called()

    def test_strong_disagreement_stays_unknown(self):
        region=dict(x1=0.,y1=0.,x2=1.,y2=1.)
        catalog=Mock()
        from core.student_attribute_filter import AXES
        catalog.region_for_purpose.return_value={"basic_attribute_"+k:region for k in AXES}
        recognizer=StudentIdentityRecognizer(catalog)
        with Image.new("RGB",(12,12)) as image:
            recognizer.templates={"position:back":image}
            recognizer.render_bank=Mock()
            recognizer.render_bank.rank.return_value=([("back",1.),("front",0.)],False)
            self.assertEqual(recognizer.attributes(image),{})
            self.assertTrue(all(not r["accepted"] for r in recognizer.last_attribute_observations.values()))

    def test_metadata_preview_requires_matching_source_identity_and_path(self):
        raw=dict(scan_kind="student",source_path=SOURCE,purpose="student-attribute-template",
                 path="templates/student_identity/attributes/position/middle.png",identity_value="position:middle")
        self.assertEqual(attribute_render_label(raw),"중열")
        self.assertTrue(is_synthetic(dict(kind="registered",raw=raw)))
        for k,v in (("identity_value","position:back"),("source_path","../legacy"),("scan_kind","inventory")):
            self.assertIsNone(attribute_render_label(dict(raw,**{k:v})))
