import json
import unittest

from core.inventory_quantity_review import compare_numeric_observations, project, validate_entry


class QuantityCorroborationTests(unittest.TestCase):
    def test_evidence_requires_two_displays_and_keeps_abbreviations(self):
        for current, earlier, detail, expected in (
            ("x3","x215","215","x215"), ("x215","x3","215","x215"),
            ("x3","x215","21",""), ("x3","x215",None,""),
            ("x3","x3","215",""), ("x215","x215",None,"x215"),
            ("x27K","x27K","27830","x27K"), ("x27K","x3","27000","x27K"),
            ("","x215","215",""), ("x215", "", None, "x215"),
        ):
            with self.subTest(current=current, earlier=earlier, detail=detail):
                a,b = project({"text":current}),project({"text":earlier})
                chosen,_ = compare_numeric_observations(a,b,detail)
                self.assertEqual(project({"text":expected}),chosen)
                self.assertEqual((current,earlier),(a["recognized_text"],b["recognized_text"]))
                validate_entry(chosen)

    def run_adapter(self, *, current="x3", earlier="x215", detail="215", source="inventory_detail_count", banked=True):
        import test_inventory_quantity_review_qpv1 as qpv
        import test_inventory_tile_bank_c5e2 as fixture
        from core.inventory_detail_recovery import DetailCount, DetailResult, DetailRecoveryResult
        helper,adapter=qpv.QuantityReviewTests.adapter(self,banked=banked,text=current)
        adapter._collected_quantity_text={0:earlier}
        adapter.detail_recovery.read.return_value=DetailRecoveryResult(
            DetailResult(fixture.ITEM,.95,.1,DetailCount(detail,.9,source=source)))
        result=helper.scan(adapter)
        entry,=[r for r in result["payload"]["entries"] if r.get("observed_slot")==0]
        evidence,=[r for r in result["evidence"] if r["field"]=="entries[0].quantity"]
        validate_entry(entry)
        self.assertTrue(result["review_required"])
        self.assertEqual("uncertain",evidence["status"])
        return entry,evidence,adapter.detail_recovery.read.call_count

    def test_conflicting_grid_observations_consult_verified_detail(self):
        entry,evidence,calls=self.run_adapter()
        self.assertEqual((1,"215","x215"),(calls,entry["quantity"],entry["recognized_text"]))
        self.assertEqual(dict(collected="215",current="3",detail="215"),json.loads(evidence["note"])["quantity_comparison"])

    def test_grid_fallback_cannot_corroborate_its_own_value(self):
        entry,_,calls=self.run_adapter(source="verified_grid_count_fallback")
        self.assertEqual((1,None,"unreadable"),(calls,entry["quantity"],entry["quantity_kind"]))

    def test_identical_grid_observations_keep_existing_fast_path(self):
        entry,_,calls=self.run_adapter(earlier="x3")
        self.assertEqual((0,"3"),(calls,entry["quantity"]))

    def test_conflicting_independent_detail_is_reviewed_even_if_both_grid_reads_match(self):
        entry,_,calls=self.run_adapter(earlier="x3",banked=False)
        self.assertEqual((1,None),(calls,entry["quantity"]))

    def test_abbreviated_choice_is_retained(self):
        entry,_,calls=self.run_adapter(current="x27K",earlier="x27K",detail="27830",banked=False)
        self.assertEqual((1,None,"27000"),(calls,entry["quantity"],entry["thousands_quantity"]))
