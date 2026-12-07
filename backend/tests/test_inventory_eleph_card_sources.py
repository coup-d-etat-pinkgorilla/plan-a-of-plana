import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from core.recognition_synth import eleph_sources, profile_sources, profile_universe, synth_grid_enabled
from core.recognition_synth_cache import _input_key
from core.recognition_synth_provider import SynthProvider


class ElephCardSourcesTests(unittest.TestCase):
    def setUp(self):
        self.identity = "Item_Icon_SecretStone_fixture_swimsuit"
        self.source = "Item_Icon_SecretStone_CH0031"
        self.row = {"id": 16031, "category": "SecretStone", "rarity": "N",
                    "name_kr": "검수(수영복)의 엘레프", "icon_path": "icons/items/" + self.source}
        self.slot = SimpleNamespace(profile_id="student_elephs", item_id=self.identity,
                                    display_name="검수(수영복)의 엘레프")
        self.refs = {"fixture_swimsuit": (16031, 16032)}

    def sources(self, items, extra=()):
        return eleph_sources(items, [self.slot,*extra], self.refs)

    def test_unique_form_and_name_must_agree(self):
        items = {self.source: self.row}
        self.assertEqual(self.sources(items), {self.identity: self.source})
        for change in ({"category": "Coin"}, {"name_kr": "검수의 엘레프"}, {"name_kr": None},
                       {"icon_path": "icons/items/other"}, {"id": 16033}):
            with self.subTest(change=change):
                self.assertEqual(self.sources({self.source: {**self.row, **change}}), {})
        for number in (16031, 16032):
            with self.subTest(number=number):
                self.assertEqual(self.sources({**items, "other": {**self.row, "id": number}}), {})
        self.refs["another"] = (16031,)
        other = SimpleNamespace(profile_id="student_elephs", item_id="Item_Icon_SecretStone_another",
                                display_name=self.slot.display_name)
        self.assertEqual(self.sources(items, [other]), {})

    def test_key_covers_layout_changes_and_does_not_invalidate_ordinary_item_cards(self):
        inputs = {"icons": {"key": {"pixel_sha256": "icon"}},
                  "sprites": {"Card_Item_Bg_N": {"pixel_sha256":"card"}}}
        row = {"category": "Exp", "rarity": "N"}
        item = _input_key("key", "presents", inputs, {"items":{"key":row}})
        from core.recognition_synth import GENERATOR_VERSION
        self.assertEqual(item, f"key|icon|card|N|g{GENERATOR_VERSION}")
        equip = _input_key("key", "equipment", inputs, {"equipment":{"key":row}})
        blueprint = _input_key("key", "equipment", inputs, {"equipment":{"key":{**row, "category":"Blueprint"}}})
        self.assertNotEqual(equip, blueprint)

    def test_other_inventory_categories_do_not_leak_into_eleph_profile(self):
        rarity={"items":{self.source:{**self.row,"category":"Coin"}}}
        self.assertEqual(profile_sources("student_elephs",rarity), ({},{}))
        self.assertEqual(profile_universe("student_elephs",rarity), [])
        # R-90 ②: list cards decide Elephs at 1280x720 only (the live read); other sizes stay detail-only.
        self.assertTrue(synth_grid_enabled("student_elephs",(1280,720)))
        for size in ((1920,1080),(2560,1440)):
            self.assertFalse(synth_grid_enabled("student_elephs",size))

    def test_detail_only_request_does_not_render_unused_list_cards(self):
        reader = SynthProvider(Path("unused"), Path("unused"), Path("unused"))
        reader._assets = SimpleNamespace()
        reader._rarity = {"items":{"existing":{}}}
        with patch("core.recognition_synth_provider.SynthCache.templates") as generate:
            # 1920x1080: a size whose Eleph list cards are still off (R-90 ② enabled 1280x720 only).
            reader.for_candidates("student_elephs",(1920,1080),{"existing",self.identity})
            self.assertEqual(generate.call_args.kwargs["identities"], {"existing"})
            reader("student_elephs",(1920,1080))
            self.assertIsNone(generate.call_args.kwargs["identities"])
