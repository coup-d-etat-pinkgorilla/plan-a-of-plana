"""C5e-6c: the synthetic tier sits below real bank tiers and only for D16-gated profiles."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw
from core.inventory_catalog import CATALOG

from core.inventory_detail_recovery import DetailCount, DetailRecoveryResult, DetailResult
from core.inventory_navigation import PageMove, PreparedInventory
from core.inventory_tile_bank import TileBank
from core.recognition_asset_extract import find_game_dir
from core.recognition_synth import SynthTemplateSet, SynthUnavailable, normalize_tile, synth_grid_enabled
from core.scanner_matchers import CountMatch, InventoryMatcherAdapter, Match
from core.scanner_session import ScanBatchResult
from test_inventory_detail_f9 import GridUI, ITEM
from test_student_panel_f2 import FastEvent

V7 = Path(__file__).resolve().parents[2]
RARITY = V7 / "backend/assets/recognition/spec/item-rarity-v1.json"
RECORDING = V7 / "debug/scanner_c5e1d_live/tech_notes"


def slot_crop(colour):
    """A 117x95 runtime slot crop whose dataset window (inset 1..2 px) holds a coloured icon."""
    crop = Image.new("RGB", (117, 95), (204, 204, 204))
    draw = ImageDraw.Draw(crop)
    draw.rectangle((2, 2, 100, 93), fill=(235, 235, 235))
    draw.polygon([(30, 12), (80, 16), (76, 66), (28, 62)], fill=colour)
    draw.ellipse((45, 28, 62, 45), fill=(20, 20, 20))
    return crop


def synthetic_tile(colour):
    with slot_crop(colour) as crop, crop.crop((1, 1, 99, 92)) as window:
        return normalize_tile(window)


class BankTierTests(unittest.TestCase):
    def test_synthetic_entries_match_runtime_slot_crops_and_yield_to_real_tiles(self):
        bank = TileBank()
        bank.add_synth("red", synthetic_tile((210, 50, 50)))
        bank.add_synth("blue", synthetic_tile((50, 50, 210)))
        found = bank.match(slot_crop((210, 50, 50)))
        self.assertEqual(("red", "synth"), (found.identity, found.tier))
        self.assertTrue(found.confident)
        self.assertIsNone(bank.match(slot_crop((210, 50, 50)), allow_synth=False).identity)
        bank.add("red", slot_crop((210, 50, 50)))
        self.assertEqual("session", bank.match(slot_crop((210, 50, 50))).tier)
        # The synthetic vectors stay for drift scoring after the real tile replaced the entry.
        self.assertGreater(bank.synth_score("red", slot_crop((210, 50, 50))), .9)
        bank.add_synth("red", synthetic_tile((210, 50, 50)))
        self.assertEqual("session", bank.entries["red"].tier)
        with self.assertRaises(ValueError):
            bank.add("red", slot_crop((1, 2, 3)), "synth")


class Provider:
    def __init__(self, tiles=None, error=None):
        self.tiles, self.error, self.calls = tiles or {}, error, []

    def __call__(self, profile, window):
        self.calls.append(profile)
        if self.error:
            raise SynthUnavailable(self.error)
        return SynthTemplateSet(profile, tiles=dict(self.tiles))


class OneCardGrid(GridUI):
    def __init__(self, size):
        width, height = size
        self.size = size
        super().__init__(slots=[dict(x1=20 / width, y1=40 / height,
                                     x2=137 / width, y2=135 / height,
                                     cx=78 / width, cy=87 / height)])

    def wait_stable(self, target, cancel, timeout=2):
        with super().wait_stable(target, cancel, timeout) as state:
            frame = Image.new("RGB", self.size, "white")
            frame.paste(state, (0, 0))
        with slot_crop((210, 50, 50)) as card:
            frame.paste(card, (20, 40))
        return frame


class AdapterSynthTests(unittest.TestCase):
    def full_note_provider(self, tiles):
        other = self.enterContext(synthetic_tile((25, 85, 210)))
        catalog = {r.item_id: other for r in CATALOG if r.profile_id == "tech_notes"}
        self.assertTrue(tiles.keys() <= catalog.keys())
        return Provider({**catalog, **tiles})

    def test_d16_grid_gate_is_profile_and_resolution_scoped(self):
        for profile in ("tech_notes", "presents", "equipment"):
            self.assertTrue(synth_grid_enabled(profile, (1280, 720)))
            self.assertTrue(synth_grid_enabled(profile, (2560, 1440)))
        self.assertTrue(synth_grid_enabled("tech_notes", (1920, 1080)))
        self.assertTrue(synth_grid_enabled("presents", (1920, 1080)))
        self.assertFalse(synth_grid_enabled("equipment", (1920, 1080)))
        # R-90 ② (CM 12-03 16:45): the other four item lists at 1280x720 only, the size of their live reads.
        for profile in ("tactical_bd", "ooparts", "activity_reports", "student_elephs"):
            self.assertTrue(synth_grid_enabled(profile, (1280, 720)))
            self.assertFalse(synth_grid_enabled(profile, (1920, 1080)))
            self.assertFalse(synth_grid_enabled(profile, (2560, 1440)))

    def adapter(self, provider, profile="tech_notes", count="42", size=(1280, 720)):
        ui = OneCardGrid(size)
        adapter = object.__new__(InventoryMatcherAdapter)
        adapter.capture = ui
        adapter.threshold, adapter.margin, adapter.max_pages, adapter.answer_samples = .8, .03, 1, None
        adapter.slots = ui.slots
        adapter.matcher = Mock(templates=[1])
        adapter.matcher.match.return_value = Match(ITEM, .7, .01)
        adapter.count_matcher = Mock()
        adapter.count_matcher.match.return_value = CountMatch(count, .9, .1)
        reader = ui.reader()
        reader.regions = {"sources": {"item": {"grid_slots": ui.slots}}}
        adapter.detail_recovery = Mock(recognizer=reader)
        adapter.detail_recovery.read.return_value = DetailRecoveryResult(DetailResult(ITEM, .95, .1, DetailCount("7", .9)))
        adapter.synth_provider = provider
        nav = Mock()
        nav.phase_residuals.return_value = [0.0, 0.0]
        nav.prepare.return_value = PreparedInventory("item", profile, True, True)
        nav.verify_profile_order.return_value = True
        nav.page_slots.return_value = {0: ui.slots[0]}
        nav.advance.side_effect = lambda *_: PageMove(ui.wait_stable({}, FastEvent()), 0.0, True, "verified_no_motion")
        adapter.navigation = nav
        return adapter

    @staticmethod
    def scan(adapter):
        result = adapter({}, FastEvent(), lambda *_: None)
        rows = result.candidates if isinstance(result, ScanBatchResult) else result
        for row in rows:
            for crop in row.get("_answer_specimen", {}).get("slot_crops", {}).values():
                crop.close()
        return rows[0]

    @staticmethod
    def evidence(row, field):
        return [e for e in row["evidence"] if e["field"] == field]

    def test_enabled_profile_loads_the_tier_and_records_drift(self):
        provider = self.full_note_provider({ITEM: self.enterContext(Image.new("RGB", (96, 96), (200, 200, 200)))})
        adapter = self.adapter(provider, count=None)
        row = self.scan(adapter)
        self.assertEqual(["tech_notes"], provider.calls)
        self.assertEqual("ok", self.evidence(row, "synth_tier")[0]["status"])
        self.assertEqual(1, len(self.evidence(row, "synth_drift")))
        self.assertIn(ITEM, adapter.tile_banks[(1280, 720)].synth)

    def test_gated_profiles_and_unavailable_tier_scan_without_it(self):
        provider = Provider({ITEM: Image.new("RGB", (96, 96), (200, 200, 200))})
        adapter = self.adapter(provider, profile="equipment", size=(1920, 1080))
        row = self.scan(adapter)
        # A gated profile asks only for count glyph seeds (C5e-3); its tiles never enter the bank.
        self.assertEqual(["equipment"], provider.calls)
        self.assertEqual([], self.evidence(row, "synth_tier"))
        self.assertEqual({}, adapter.tile_banks[(1920, 1080)].synth)
        row = self.scan(self.adapter(Provider(error="game client folder not found")))
        tier, = self.evidence(row, "synth_tier")
        self.assertEqual("uncertain", tier["status"])
        self.assertIn("game client folder not found", tier["note"])
        self.assertEqual([], self.evidence(row, "synth_drift"))
        self.assertEqual(1, len([e for e in row["payload"]["entries"] if e["observed_slot"] == 0]))

    def test_drift_detected_disables_the_tier_for_the_session(self):
        adapter = self.adapter(Provider({ITEM: Image.new("RGB", (96, 96), (200, 200, 200))}))
        guard = adapter._synth_guard()
        guard.disabled.add(("tech_notes", (1280, 720)))
        row = self.scan(adapter)
        self.assertIn("disabled after synth_drift_detected", self.evidence(row, "synth_tier")[0]["note"])
        self.assertEqual([], adapter.synth_provider.calls)

    def test_a_slot_confirmed_by_a_synthetic_tile_alone_is_synth_bank(self):
        with synthetic_tile((210, 50, 50)) as tile:
            adapter = self.adapter(self.full_note_provider({ITEM: tile}))
            row = self.scan(adapter)
        adapter.detail_recovery.read.assert_not_called()
        self.assertIn("synth_bank", [e["source"] for e in row["evidence"] if e["field"].endswith(".item_id")])

    def test_identical_candidates_require_detail_confirmation(self):
        with synthetic_tile((210, 50, 50)) as tile:
            adapter = self.adapter(self.full_note_provider({ITEM: tile, "Item_Icon_SkillBook_Hyakkiyako_1": tile}))
            row = self.scan(adapter)
        adapter.detail_recovery.read.assert_called_once()
        self.assertNotIn("synth_bank", [e["source"] for e in row["evidence"] if e["field"].endswith(".item_id")])

    def test_first_partial_bank_uses_detail_even_if_only_rival_matches(self):
        rival = "Item_Icon_SkillBook_Hyakkiyako_1"
        with synthetic_tile((210, 50, 50)) as tile:
            adapter = self.adapter(Provider({rival: tile}))
            row = self.scan(adapter)
        adapter.detail_recovery.read.assert_called_once()
        self.assertEqual("uncertain", self.evidence(row, "synth_tier")[0]["status"])
        self.assertEqual([ITEM], [r["item_id"] for r in row["payload"]["entries"] if r.get("observed_slot") == 0])

    def test_expanded_catalog_requires_new_competitors_and_preserves_observations(self):
        bank = TileBank()
        with synthetic_tile((210, 50, 50)) as red, synthetic_tile((25, 85, 210)) as blue:
            bank.replace_profile_synth("gifts", {"gift":blue}, {"gift"})
            bank.replace_profile_synth("notes", {"note":red}, {"note"})
            bank.add("note", red, "user_confirmed")
            for _ in range(2):
                self.assertEqual({"new"}, bank.replace_profile_synth("notes", {"note":red}, {"note","new"}))
                self.assertEqual({"gift"}, set(bank.synth))
                self.assertEqual("user_confirmed", bank.entries["note"].tier)
            self.assertEqual(set(), bank.replace_profile_synth("notes", {"note":red,"new":blue}, {"note","new"}))
            self.assertEqual({"gift","note","new"}, set(bank.synth))
            self.assertEqual("user_confirmed", bank.entries["note"].tier)

    def test_unsupported_window_requires_detail_even_for_exact_tile(self):
        with synthetic_tile((210, 50, 50)) as tile:
            adapter = self.adapter(Provider({ITEM: tile}), size=(1600, 900))
            row = self.scan(adapter)
        adapter.detail_recovery.read.assert_called_once()
        self.assertFalse(adapter.tile_banks[(1600, 900)].synth)
        self.assertEqual([], self.evidence(row, "synth_tier"))


class SynthDetailFallbackTests(unittest.TestCase):
    """C5e-6d: after the captured templates, the synthetic detail icon names the tile."""

    def test_detail_panel_falls_back_to_synthetic_icons(self):
        from core.inventory_detail_recovery import InventoryDetailRecognizer
        from core.recognition_assets import RecognitionAssetCatalog
        from core.recognition_image_ops import icon_vectors
        from core.recognition_synth import DETAIL_ROI, normalize_detail
        frame = Image.new("RGB", (1280, 720), (181, 227, 244))
        x1, y1, x2, y2 = (round(DETAIL_ROI[0] * 1280), round(DETAIL_ROI[1] * 720), round(DETAIL_ROI[2] * 1280), round(DETAIL_ROI[3] * 720))
        draw = ImageDraw.Draw(frame)
        draw.polygon([(x1 + 20, y1 + 30), (x2 - 30, y1 + 40), (x2 - 40, y2 - 20), (x1 + 30, y2 - 30)], fill=(200, 60, 160))
        draw.ellipse((x1 + 50, y1 + 60, x1 + 90, y1 + 100), fill=(20, 20, 20))
        with frame.crop((x1, y1, x2, y2)) as crop, normalize_detail(crop) as own:
            own_vectors = icon_vectors(own)
        other = Image.new("RGB", (128, 128), (60, 200, 80))
        ImageDraw.Draw(other).rectangle((20, 20, 100, 70), fill=(250, 250, 250))
        reader = InventoryDetailRecognizer(RecognitionAssetCatalog())
        try:
            reader.synth_details["equipment"] = {"Equipment_Icon_Hat_Useall_Piece": own_vectors, "other": icon_vectors(other)}
            result = reader.read(frame, "equipment")
            if reader.uses_linear_icons:
                self.assertIsNone(result.identity)
                self.assertIsNone(reader.synth_identity(frame, "equipment"))
            else:
                self.assertEqual(("Equipment_Icon_Hat_Useall_Piece", "synth_detail_icon"), (result.identity, result.source))
            reader.synth_details["equipment"] = {"a": own_vectors, "b": own_vectors}  # no margin: unidentified
            self.assertIsNone(reader.read(frame, "equipment").identity)
        finally:
            reader.close()


@unittest.skipUnless(find_game_dir() and RARITY.is_file() and any((V7 / "debug/scanner_c5e1d_live/equipment").glob("frame-*.png")),
                     "local Steam client, rarity snapshot and recording frames required")
class UniversalBlueprintReplayTests(unittest.TestCase):
    def test_universal_blueprints_are_identified_by_synthetic_detail_icons(self):
        from core.inventory_count_bank import CountBank, CountRead
        from core.recognition_assets import RecognitionAssetCatalog
        from core.recognition_synth_provider import SynthProvider
        from tools.scanner_consolidation_replay import LockedReplayCapture, ReplayCancel, build_inventory_matcher
        with tempfile.TemporaryDirectory() as root:
            capture = LockedReplayCapture(V7 / "debug/scanner_c5e1d_live/equipment")
            matcher, close = build_inventory_matcher(capture, RecognitionAssetCatalog(), None)
            matcher.synth_provider = SynthProvider(Path(root) / "assets", Path(root) / "synth", RARITY)
            try:
                with patch.object(CountBank, "read", return_value=CountRead(None, "", 0.0, 0.0)):
                    result = matcher({"inventory_scan_profile": "equipment"}, ReplayCancel(), lambda *_: None)
                capture.close()
            finally:
                close()
        row = (result.candidates if hasattr(result, "candidates") else result)[0]
        useall = [e["item_id"] for e in sorted(row["payload"]["entries"], key=lambda e: e["observed_slot"] or 0) if "Useall" in e["item_id"]]
        self.assertEqual(9, len(useall))
        self.assertEqual("Equipment_Icon_Necklace_Useall_Piece", useall[0])
        self.assertEqual("Equipment_Icon_Hat_Useall_Piece", useall[-1])
        note = next(e["note"] for e in row["evidence"] if e["field"] == "tile_bank")
        self.assertIn("unknown_new=0", note)


@unittest.skipUnless(find_game_dir() and RARITY.is_file() and any(RECORDING.glob("frame-*.png")),
                     "local Steam client, rarity snapshot and recording frames required")
class BankEmptySynthOnReplayTests(unittest.TestCase):
    def test_tech_notes_are_identified_by_the_synthetic_tier_alone(self):
        from core.recognition_assets import RecognitionAssetCatalog
        from core.recognition_synth_provider import SynthProvider
        from tools.scanner_consolidation_replay import LockedReplayCapture, ReplayCancel, build_inventory_matcher
        with tempfile.TemporaryDirectory() as root:
            capture = LockedReplayCapture(RECORDING)
            matcher, close = build_inventory_matcher(capture, RecognitionAssetCatalog(), None)
            matcher.synth_provider = SynthProvider(Path(root) / "assets", Path(root) / "synth", RARITY)
            try:
                # With learned counts the first scan already skips detail clicks (C5e-3), which a locked replay
                # cannot follow; counts are kept out here so every detail read still checks the identity.
                from core.inventory_count_bank import CountBank, CountRead
                with patch.object(CountBank, "read", return_value=CountRead(None, "", 0.0, 0.0)):
                    result = matcher({"inventory_scan_profile": "tech_notes"}, ReplayCancel(), lambda *_: None)
                capture.close()  # the synthetic tier sends no input: the recording replays exactly
            finally:
                close()
        row = (result.candidates if hasattr(result, "candidates") else result)[0]
        note = next(e["note"] for e in row["evidence"] if e["field"] == "tile_bank")
        stats = dict(item.split("=") for item in note.split(";"))
        self.assertEqual("45", stats["confident"])
        self.assertEqual("45", stats["agree"])
        self.assertEqual("0", stats["disagree"])
        drift = next(e for e in row["evidence"] if e["field"] == "synth_drift")
        self.assertEqual("ok", drift["status"])


if __name__ == "__main__":
    unittest.main()
