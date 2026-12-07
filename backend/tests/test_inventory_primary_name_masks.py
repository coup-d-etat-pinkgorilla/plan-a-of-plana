from dataclasses import replace
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from PIL import Image, ImageOps

from core.inventory_detail_recovery import binary_bits
from core import inventory_detail_recovery as detail
from core.inventory_name_bank import ASSET_PATH, InventoryNameBank, PURPOSE
from core.recognition_assets import RecognitionAssetCatalog
from core.scanner_session import ScannerError


class PrimaryNameMasksTests(unittest.TestCase):
    def setUp(self):
        assets = Path(detail.__file__).resolve().parents[1]/"assets/recognition/v1"
        self.catalog = RecognitionAssetCatalog(assets, game_finder=lambda: None)
        self.profiles = self.catalog.region_for_purpose("inventory", "inventory-detail-regions")["profiles"]

    def bank(self):
        return InventoryNameBank(self.catalog, self.profiles)

    def test_fallback_masks_match_every_primary_png_after_its_normal_resize(self):
        bank = self.bank()
        self.assertFalse(bank.fallback_checked)
        masks = bank.for_frame((1600, 900))
        self.assertTrue(bank.fallback_checked)
        self.assertIs(masks, bank.for_frame((1366, 768)))
        self.assertEqual(masks.keys(), bank.paths.keys())
        for identity, path in bank.paths.items():
            with self.subTest(identity=identity), Image.open(self.catalog.resolve(path)) as image:
                with image.convert("RGB") as rgb:
                    rgb.thumbnail((160, 64))
                    self.assertEqual((rgb.size, binary_bits(rgb, rgb.size)), masks[identity])

    def test_missing_primary_still_fails_even_with_intact_compiled_bank(self):
        bank = self.bank()
        first = bank.names[0].path
        resolve = self.catalog.resolve
        with TemporaryDirectory() as temp:
            with patch.object(self.catalog, "resolve", side_effect=lambda p: Path(temp)/"missing" if p == first else resolve(p)):
                self.assertIsNotNone(bank.for_frame((1280, 720)))
                with self.assertRaises(ScannerError) as caught:
                    bank.for_frame((1600, 900))
                self.assertEqual("asset_manifest_invalid", caught.exception.code)
        self.assertFalse(bank.fallback_checked)
        self.assertIsNotNone(bank.for_frame((1600, 900)))

    def test_unreviewed_consistent_pack_uses_png_for_non_native_size(self):
        asset, = self.catalog.assets("inventory", PURPOSE)
        raw = self.catalog.resolve(ASSET_PATH).read_bytes() + b" "
        altered = replace(asset, bytes=len(raw), sha256=sha256(raw).hexdigest())
        assets, resolve = self.catalog.assets, self.catalog.resolve
        with TemporaryDirectory() as temp:
            path = Path(temp)/"compiled.json"
            path.write_bytes(raw)
            with patch.object(self.catalog, "resolve", side_effect=lambda p: path if p == ASSET_PATH else resolve(p)), \
                 patch.object(self.catalog, "assets", side_effect=lambda k, p: [altered] if p == PURPOSE else assets(k, p)):
                bank = self.bank()
                self.assertIsNotNone(bank.for_frame((1920, 1080)))
                self.assertIsNone(bank.for_frame((1600, 900)))
                self.assertTrue(bank.fallback_checked)

    def test_pack_absent_keeps_png_comparison(self):
        assets = self.catalog.assets
        with patch.object(self.catalog, "assets", side_effect=lambda k, p: [] if p == PURPOSE else assets(k, p)):
            bank = self.bank()
            self.assertIsNone(bank.for_frame((1280, 720)))
            self.assertIsNone(bank.for_frame((1600, 900)))
            self.assertFalse(bank.compiled_install)

    def test_contrary_name_is_scored_by_original_png_path_on_900p(self):
        for identity in ("equipment:Equipment_Icon_Shoes_Tier2", "equipment:Equipment_Icon_WeaponExpGrowthA_2"):
            with self.subTest(identity=identity):
                self.check_contrary_name(identity)

    def check_contrary_name(self, identity):
        reader = detail.InventoryDetailRecognizer(self.catalog)
        self.addCleanup(reader.close)
        name = self.bank().paths[identity]
        template = reader.image(name)
        region = self.profiles["equipment"]["name"]
        crop, glyph_score = detail.ratio_crop, detail.glyph_score
        with template.copy() as thumb:
            thumb.thumbnail((160, 64))
            with detail.binary(thumb) as mask, ImageOps.invert(mask) as opposite:
                scores = []
                def observe(query, sample):
                    score = glyph_score(query, sample)
                    if sample is template:
                        scores.append(score)
                    return score
                def name_query(frame, box):
                    return opposite.convert("RGB") if box == region else crop(frame, box)
                with Image.new("RGB", (1600,900)) as frame, patch.object(detail, "ratio_crop", name_query), \
                     patch.object(detail, "glyph_score", observe):
                    reader.read(frame, "equipment")
                self.assertEqual([glyph_score(opposite, template)], scores)
