from hashlib import sha256
from pathlib import Path
import unittest

from PIL import Image

from core.recognition_assets import RecognitionAssetCatalog


class InventoryGiftInstallation(unittest.TestCase):
    def test_full_gift_family_uses_game_art_and_preserves_all_reference_pixels(self):
        catalog = RecognitionAssetCatalog(Path(__file__).resolve().parents[1]/"assets/recognition/v1")
        icons = sorted(
            (asset for asset in catalog.assets("inventory", "inventory-template")
             if asset.path.startswith("templates/inventory/presents/")),
            key=lambda asset: asset.identity,
        )
        self.assertEqual(len({asset.identity for asset in icons}), 75)
        bank = sha256()
        for asset in icons:
            self.assertEqual(asset.source_path, f"asset-pack/icons/items/{asset.identity}.png")
            with Image.open(catalog.resolve(asset.path)) as image:
                self.assertEqual(image.size, (304, 240))
                bank.update(asset.identity.encode() + b"\0" + image.convert("RGBA").tobytes())
        self.assertEqual(bank.hexdigest(), "b2428c095c9ae822ebe2d9b07b8b0d71c59994aaf6333a52c4c4687122a0b1b5")
