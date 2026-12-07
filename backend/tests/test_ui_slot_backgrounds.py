from hashlib import sha256
from io import BytesIO
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from PIL import Image

from core.ui_art_generation import DisplayArt
from core.ui_art_sources import PLATES, public_images


class SlotBackgroundTests(unittest.TestCase):
    def test_all_eight_keys_resolve_to_reviewed_pictures_and_reject_corruption(self):
        from core.recognition_asset_extract import resource_dir
        self.assertEqual(len(PLATES), 8)
        self.assertEqual(PLATES['assets/item_backgrounds/square_pink.png'], 'Card_Item_Bg_C')  # R-69: gear card
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            catalog = resource_dir(root) / 'Catalog/Windows/catalog_Windows.bytes'
            catalog.parent.mkdir(parents=True)
            catalog.write_bytes(b'synthetic catalog')
            sprites = {}
            for index, name in enumerate(sorted(set(PLATES.values()))):
                file = root / (name + '.png')
                with Image.new('RGBA', (256, 210), (index * 30, 50, 80, 255)) as source:
                    source.save(file)
                sprites[name] = dict(path=file.name, sha256=sha256(file.read_bytes()).hexdigest(), size=[256,210])
            cache = SimpleNamespace(root=root, manifest=dict(catalog_sha256=sha256(catalog.read_bytes()).hexdigest(),
                                                            icons={}, sprites=sprites))
            rules, _ = DisplayArt(root).rules()
            addresses = {rules[k] for k in PLATES}
            self.assertEqual(len(addresses), 5)
            def render():
                with patch('core.ui_art_sources.AddressablesCatalog'):
                    return {a:(data, reason) for a,data,reason in public_images(root, cache, addresses, lambda:None)}
            outputs = render()
            for key, name in PLATES.items():
                self.assertEqual(rules[key], 'cache/sprites/'+name)
                data, reason = outputs[rules[key]]
                self.assertIsNone(reason)
                with Image.open(BytesIO(data)) as image:
                    self.assertEqual((image.format, image.size), ('PNG', (252,204)))
            (root/'Card_Item_Bg_R.png').write_bytes(b'damaged')
            self.assertEqual(render()['cache/sprites/Card_Item_Bg_R'], (None, 'integrity_failed'))
