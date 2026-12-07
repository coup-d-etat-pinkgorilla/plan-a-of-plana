"""A single BD detail panel must show the same school and tier in its title and icon."""
from pathlib import Path
import unittest

from PIL import Image, ImageEnhance

from core.inventory_detail_recovery import InventoryDetailRecognizer
from core.recognition_assets import RecognitionAssetCatalog


class BdDetailConflictTests(unittest.TestCase):
    def test_registered_disc_requires_consistent_school_and_tier(self):
        root = Path(__file__).resolve().parents[1] / "assets/recognition/v1"
        catalog = RecognitionAssetCatalog(root, game_finder=lambda: None)
        reader = InventoryDetailRecognizer(catalog)
        self.addCleanup(reader.close)
        profile = reader.regions["profiles"]["tactical_bd"]
        picture = "Item_Icon_Material_ExSkill_Abydos_0"
        cases = (("Abydos_0", picture, False), ("Arius_0", None, False), ("Abydos_1", None, False),
                 ("Abydos_0", picture, True), ("Abydos_1", None, True))
        for suffix, expected, shifted in cases:
            title = "Item_Icon_Material_ExSkill_" + suffix
            with self.subTest(title=suffix, shifted=shifted), Image.new("RGB", (1280, 720), (65, 86, 106)) as panel:
                for part, item in (("icon", picture), ("name", title)):
                    assets = catalog.assets("inventory", "inventory-detail-" + part)
                    asset = next(a for a in assets if a.identity == "tactical_bd:" + item)
                    rect = profile[part]
                    box = tuple(round(rect[k] * n) for k, n in zip(("x1","y1","x2","y2"), panel.size*2))
                    with Image.open(catalog.resolve(asset.path)) as source, source.convert("RGB") as rgb:
                        with rgb.resize((box[2]-box[0], box[3]-box[1]), Image.Resampling.LANCZOS) as patch:
                            if part == "icon" and shifted:
                                with patch.transform(patch.size, Image.Transform.AFFINE, (1,0,-2,0,1,1),
                                                     fillcolor=patch.getpixel((0,0))) as moved:
                                    with ImageEnhance.Brightness(moved).enhance(.97) as dimmed:
                                        panel.paste(dimmed, box[:2])
                            else:
                                panel.paste(patch, box[:2])
                result = reader.read(panel, profile["source"])
                self.assertEqual(expected, result.identity)
                if expected is None:
                    self.assertEqual("inventory_detail_conflict", result.source)
                    self.assertEqual("identity_conflict", result.count.reason)
                    self.assertIsNone(result.count.value)
