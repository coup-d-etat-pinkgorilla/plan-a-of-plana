import base64
import copy
import hashlib
import io
import json
from pathlib import Path
import unittest

from PIL import Image, ImageFont

import test_metadata_manager_read_b as helpers
from tools.metadata_manager_preview import PreviewCatalog


class RuntimeTemplateTests(unittest.TestCase):
    def setUp(self):
        self.fixture = helpers.PreviewTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)

    def test_background_pixels_and_cache_key_follow_rarity(self):
        from core.recognition_synth import synthesize, compose_equipment_tile, slot_crop, normalize_tile, S_NORMAL
        from core.recognition_asset_extract import AssetCache
        from core.recognition_synth_cache import _input_key, SynthCache
        f = self.fixture
        rarity = json.loads((f.child/'item-rarity.json').read_text())
        cache = AssetCache(f.child, f.manifest)
        result = synthesize(cache, rarity, profile='equipment', glyph_sizes=())
        self.addCleanup(result.close)
        with Image.open(cache.icon('Equipment_Test_Piece')) as icon, Image.open(cache.sprite('Card_Item_Bg_SSR')) as bg:
            with compose_equipment_tile(icon, bg, S_NORMAL) as tile, slot_crop(tile, S_NORMAL) as crop, normalize_tile(crop) as expected:
                self.assertEqual(expected.tobytes(), result.tiles['Equipment_Test'].tobytes())
        key = _input_key('Equipment_Test', 'equipment', f.manifest, rarity)
        changed = copy.deepcopy(f.manifest)
        changed['sprites']['Card_Item_Bg_C']['pixel_sha256'] = 'b'*64
        self.assertEqual(key, _input_key('Equipment_Test', 'equipment', changed, rarity))
        changed['sprites']['Card_Item_Bg_SSR']['pixel_sha256'] = 'c'*64
        self.assertNotEqual(key, _input_key('Equipment_Test', 'equipment', changed, rarity))
        disk = SynthCache(f.root/'cache')
        old = disk.templates(cache, rarity, profile='equipment', glyph_sizes=())
        old.close()
        index = json.loads((disk.dir/'index.json').read_text())
        index['generator_version'] = 2
        (disk.dir/'index.json').write_text(json.dumps(index))
        rebuilt = SynthCache(f.root/'cache')
        new = rebuilt.templates(cache, rarity, profile='equipment', glyph_sizes=())
        self.addCleanup(new.close)
        self.assertEqual(rebuilt.stats['built'], 1)
        self.assertEqual(rebuilt.stats['hit'], 0)
        # An obsolete pink input is no longer required for a new cache.
        del cache.manifest['sprites']['Card_Item_Bg_C']
        no_pink = synthesize(cache, rarity, profile='equipment', glyph_sizes=())
        self.addCleanup(no_pink.close)
        self.assertEqual(no_pink.tiles['Equipment_Test'].tobytes(), result.tiles['Equipment_Test'].tobytes())
        self.assertEqual(no_pink.details['Equipment_Test'].tobytes(), result.details['Equipment_Test'].tobytes())

    def font(self):
        for candidate in ('C:/Windows/Fonts/arial.ttf', 'DejaVuSans.ttf'):
            try:
                font = ImageFont.truetype(candidate, 20)
                return Path(font.path)
            except OSError:
                pass
        self.skipTest('local TrueType font required for procedural reference parity')

    def test_all_reference_pixels_equal_real_reader_and_preview_is_read_only(self):
        from core.inventory_quantity_reader.prep_reader import PrepProbe
        from core.inventory_quantity_reader.reference_preview import variants, CHARACTERS, reference
        f = self.fixture
        font = f.child/'test-font.ttf'
        font.write_bytes(self.font().read_bytes())
        f.manifest['fonts']['GyeonggiTitle-Bold'] = dict(path=font.name,sha256=hashlib.sha256(font.read_bytes()).hexdigest())
        (f.child/'manifest.json').write_text(json.dumps(f.manifest))
        catalog = PreviewCatalog(extracted_root=f.derived)
        probe = PrepProbe(font)
        self.addCleanup(lambda: [im.close() for refs in probe.references.values() for im in refs])
        count = 0
        for index, variant in enumerate(variants()):
            for char in CHARACTERS:
                with reference(font, variant, char) as im:
                    expected = probe.references[char][index]
                    self.assertEqual((im.size,im.tobytes()), (expected.size,expected.tobytes()))
                    count += 1
        self.assertEqual(count,3060)
        rows = [r for r in catalog.rows('1280x720') if r['id'].startswith('count.')]
        self.assertEqual(len(rows),3060)
        self.assertFalse(any(r['id'].startswith('count.') for r in catalog.rows('1920x1080')))
        m = helpers.model(preview=catalog)
        params = helpers.request('recognition.get')['params']
        params.update(category_ids=['target.inventory_count'],filter_ids=['synthetic'],limit=200)
        page = m.handle('recognition.get',params)
        helpers.validator('recognition.get').validate(dict(version=1,ok=True,result=page))
        self.assertEqual(page['data']['total'],3060)
        row = page['data']['templates'][0]
        params.update(preview_id=row['id'],snapshot_id=m.snapshot)
        before = {p:hashlib.sha256(p.read_bytes()).hexdigest() for p in f.child.iterdir() if p.is_file()}
        page = m.handle('recognition.get',params)
        helpers.validator('recognition.get').validate(dict(version=1,ok=True,result=page))
        image = page['data']['preview']['image']
        self.assertIsNotNone(image)
        entry = catalog.entries[row['id']][1]
        with Image.open(io.BytesIO(base64.b64decode(image['data']))) as actual, reference(font,entry['variant'],entry['char']) as expected:
            self.assertEqual(actual.convert('L').tobytes(),expected.tobytes())
        self.assertEqual(before,{p:hashlib.sha256(p.read_bytes()).hexdigest() for p in before})
        font.write_bytes(b'changed')
        self.assertIsNone(catalog.preview(row['id'],m.snapshot)['image'])


if __name__ == '__main__':
    unittest.main()
