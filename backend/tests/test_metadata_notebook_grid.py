import json
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from PIL import Image
from test_metadata_manager_read_b import model, request
from tools.metadata_manager_preview import PreviewCatalog


class NotebookGridTests(TestCase):
    def test_only_generated_padding_appears_in_the_synthetic_filter_and_preserves_alpha(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            entries = []
            donor = 'Item_Icon_SkillBook_Sample_3'
            keys = ['Item_Icon_SkillBook_Sample_0', 'Item_Icon_SkillBook_Sample_1']
            for index, key in enumerate(keys):
                relative = f'templates/inventory/skill_book/{key}.png'
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with Image.new('RGBA', (16, 16), (40, 60, 75, 0)) as image:
                    image.putpixel((8, 8), (200, 130, 50, 255))
                    image.save(path)
                    expected_pixels = sha256(image.tobytes()).hexdigest()
                provenance = (f'generated/public-icon-transparent-padding/{key}/{donor}'
                              if index == 0 else f'asset-pack/icons/items/{key}.png')
                entries.append(dict(purpose='inventory-template', scan_kind='inventory', category='skill_book',
                                    item_id=key, path=relative, source_path=provenance,
                                    bytes=path.stat().st_size, sha256=sha256(path.read_bytes()).hexdigest()))
            (root / 'manifest.json').write_text(json.dumps(dict(version=1, assets=entries)), encoding='utf8')
            catalog = PreviewCatalog(registered_root=root, names={keys[0]: '시험 기술 노트'})
            reader = model(preview=catalog)
            params = request('recognition.get')['params']
            params.update(filter_ids=['synthetic'], category_ids=['target.inventory_grid'])
            page = reader.handle('recognition.get', params)['data']
            self.assertEqual([(r['identity'], r['label']) for r in page['templates']], [(keys[0], '시험 기술 노트')])
            params.update(preview_id=page['templates'][0]['id'], snapshot_id=reader.snapshot)
            image = reader.handle('recognition.get', params)['data']['preview']['image']
            self.assertEqual(image['pixel_sha256'], expected_pixels)
