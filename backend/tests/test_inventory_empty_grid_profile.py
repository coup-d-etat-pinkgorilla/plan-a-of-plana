import unittest
from unittest.mock import patch

from PIL import Image

from core.inventory_catalog import CATALOG
from core.inventory_detail_recovery import DetailCount, DetailRecoveryResult, DetailResult
from core.inventory_navigation import PreparedInventory
from core.recognition_assets import RecognitionAssetCatalog
from core.runtime_paths import PACKAGED_RECOGNITION_ASSET_DIR
from core.scanner_matching import NoProfileTemplates, TemplateMatcher
from core.scanner_session import ScannerError
import test_inventory_quantity_review_qpv1 as qpv
from test_student_panel_f2 import FastEvent


class EmptyProfileTests(unittest.TestCase):
    def setup_scan(self, profile, detail_id=None):
        _, adapter = qpv.QuantityReviewTests.adapter(self, banked=False, text="x7")
        adapter.matcher = TemplateMatcher(RecognitionAssetCatalog(PACKAGED_RECOGNITION_ASSET_DIR),
                                          "inventory","inventory-template",lazy=True)
        adapter.navigation.prepare.return_value = PreparedInventory("item",profile,True,True)
        adapter.detail_recovery.read.return_value = DetailRecoveryResult(
            DetailResult(detail_id,.96,.07,DetailCount("7",.95)))
        return adapter

    @staticmethod
    def item(profile):
        return next(r.item_id for r in CATALOG if r.profile_id == profile)

    def observe(self, adapter, profile):
        result = adapter({"inventory_scan_profile":profile}, FastEvent(), lambda *_:None)
        candidates = result.candidates if hasattr(result,"candidates") else result
        for candidate in candidates:
            for crop in candidate.get("_answer_specimen",{}).get("slot_crops",{}).values():
                self.addCleanup(crop.close)
        entries = [e for c in candidates for e in c["payload"]["entries"] if e.get("observed_slot")==0]
        return result, entries

    def test_profiles_without_bundled_icons_reach_the_detail_reader(self):
        for profile in ("activity_reports","student_elephs"):
            with self.subTest(profile=profile):
                expected = self.item(profile)
                adapter = self.setup_scan(profile, expected)
                result, entries = self.observe(adapter, profile)
                self.assertIsNone(getattr(result,"error",None))
                self.assertEqual([(expected,"7")],[(e["item_id"],e["quantity"]) for e in entries])
                adapter.detail_recovery.read.assert_called_once()
                args = adapter.detail_recovery.read.call_args.args
                self.assertIsNone(args[3])
                self.assertFalse(args[5])

    def test_unknown_and_outside_detail_cannot_become_inventory_entries(self):
        for detail_id in (None, self.item("tech_notes")):
            with self.subTest(detail_id=detail_id):
                adapter = self.setup_scan("activity_reports", detail_id)
                result, entries = self.observe(adapter,"activity_reports")
                self.assertEqual([],entries)
                self.assertIsNone(getattr(result,"error",None))
                adapter.detail_recovery.read.assert_called_once()

    def test_absent_detail_keeps_the_existing_missing_templates_error(self):
        adapter = self.setup_scan("activity_reports")
        adapter.detail_recovery = None
        # Exercise the restricted lookup after a global match cannot establish membership.
        adapter.margin = 1.0
        result, entries = self.observe(adapter,"activity_reports")
        self.assertEqual([],entries)
        self.assertEqual("template_missing",result.error.code)

    def test_other_missing_asset_errors_remain_errors(self):
        adapter = self.setup_scan("activity_reports")
        with patch.object(adapter.matcher,"match",side_effect=ScannerError("template_missing","damaged asset")):
            result, entries = self.observe(adapter,"activity_reports")
        self.assertEqual([],entries)
        self.assertEqual("template_missing",result.error.code)
        adapter.detail_recovery.read.assert_not_called()

    def test_matching_user_confirmed_sample_takes_precedence_with_no_bundled_candidate(self):
        adapter = self.setup_scan("activity_reports")
        item = self.item("activity_reports")
        with Image.new("RGB",(96,96),(230,40,170)) as sample:
            adapter.matcher.add_user_template("local_sample",item,sample)
            got = adapter.matcher.match(sample, allowed_identities={item}, prefer_user=True, threshold=.8, margin=.03)
            self.assertEqual((item,"user_confirmed"),(got.identity,got.source))
            with self.assertRaises(NoProfileTemplates):
                adapter.matcher.match(sample, allowed_identities={self.item("student_elephs")},prefer_user=True)
