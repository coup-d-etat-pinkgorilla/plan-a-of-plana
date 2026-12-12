"""Only positional rescue in a measured equipment grid, never a replacement guess."""
from types import SimpleNamespace as NS
from unittest import TestCase
from unittest.mock import Mock
from PIL import Image
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_tile_bank import BankMatch, TileBank, synth_query_vectors


def hit(score=.891, margin=.033, name="a", colour=True):
    return BankMatch(name, score, margin, "synth", (), colour)


class AlignmentTests(TestCase):
    def setUp(self):
        self.reader = object.__new__(InventoryMatcherAdapter)
        self.crop = Image.new("RGB", (113, 92))
        self.addCleanup(self.crop.close)
        self.scan = NS(source_kind="equipment", source_size=(1280,720), identity_state="fitted",
                       identity_columns=object(), prepared=NS(profile_id="equipment", sort_verified=True,
                       filter_verified=True), allow_synth=True, allowed_ids={"a","b","c"}, outside_like=set(),
                       order={"a":1,"b":2,"c":0}, evidence=[], bank=Mock(), bank_anchors={2},
                       bank_guesses={1:hit(),2:hit(.95,name="b")}, bank_stats={"order_prior":0},
                       entries=[{"item_id":"c","observed_slot":0}])
        self.scan.bank.match.return_value=hit(.92)
        self.scan.bank.match_between.return_value=hit(),hit()

    def check(self, first=None, low=0, high=2, outside=frozenset()):
        return self.reader._aligned_equipment(self.scan,1,self.crop,first or hit(),hit(),hit(),low,high,outside)

    def test_normal_path_preserves_anchors(self):
        self.scan.bank.profile_identities.return_value=frozenset()
        result=self.reader._bank_identity(self.scan,1,self.crop)
        self.assertEqual(result.identity,"a")
        self.assertEqual(self.scan.bank_anchors,{2})
        self.assertEqual(self.scan.bank_stats["order_prior"],1)
        self.assertEqual(self.scan.bank.match.call_count,4)
        self.assertIn("aligned_y",self.scan.evidence[-1]["note"])

    def test_cannot_use_a_previous_scan_or_unverified_grid(self):
        for key,value in (("source_size",(1920,1080)),("source_kind","item"),("identity_state","session"),
                          ("identity_state","unmeasured"),("identity_columns",None),("allow_synth",False)):
            original=getattr(self.scan,key)
            setattr(self.scan,key,value)
            self.assertIsNone(self.check())
            setattr(self.scan,key,original)
        self.scan.prepared.sort_verified=False
        self.assertIsNone(self.check())
        self.scan.bank.match.assert_not_called()

    def test_original_veto(self):
        for first in (hit(.87),hit(margin=.01),hit(name="b"),hit(colour=False),hit(.94)):
            self.assertIsNone(self.check(first))
        self.assertIsNone(self.check(low=None))
        self.assertIsNone(self.check(high=None))
        self.assertIsNone(self.check(high=1))
        self.scan.bank.match.assert_not_called()

    def test_different_winner_colour_conflict_and_weak_score(self):
        for veto in (hit(.94,name="b"),hit(.96,colour=False),hit(.94,name="unknown")):
            self.scan.bank.match.side_effect=[hit(.93),veto]
            self.assertIsNone(self.check())
        self.scan.bank.match.side_effect=None
        self.scan.bank.match.return_value=hit(.899)
        self.assertIsNone(self.check())

    def test_cross_position_runner_up(self):
        self.scan.bank.match.side_effect=[hit(.91,.02),hit(.917,.01)]*2
        self.assertIsNone(self.check())

    def test_outside_rival(self):
        self.scan.bank.match.return_value=hit(.89,name="other")
        self.assertIsNone(self.check(outside={"other"}))

    def test_real_matcher_on_shifted_pattern(self):
        # Only a geometry unit test. No screenshot, student or production template.
        from PIL import ImageDraw
        draw=ImageDraw.Draw(self.crop)
        for j in range(8):
            draw.rectangle((10+j*9,10+j*5,16+j*9,23+j*5),fill=(190,120,210))
        bank=TileBank()
        with self.crop.crop((0,1,113,93)) as shifted:
            bank._set_synth("a",synth_query_vectors(shifted)[0])
        self.scan.bank=bank
        self.assertIsNotNone(self.check())

