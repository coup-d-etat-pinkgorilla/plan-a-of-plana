from pathlib import Path
from tempfile import TemporaryDirectory
import json
import unittest
from unittest.mock import patch

from native_catalog_fixture import make_inputs, pin, write_json


class InstalledArt(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.source, self.cache, self.builder = make_inputs(Path(self.temp.name))
        self.item = 'Item_Icon_Favor_0'
        self.icon_path = f'icons/items/{self.item}.png'
        self.art = b'test png bytes'
        self.row = dict(path=f'templates/inventory/presents/{self.item}.png', purpose='inventory-template',
                        scan_kind='inventory', category='presents', item_id=self.item, required=True, **pin(self.art))
        self.cache.manifest['icons'] = {self.item: {'path': self.icon_path, 'kind': 'items', **pin(self.art)}}
        self.file = self.cache.root / self.icon_path
        self.file.parent.mkdir(parents=True)
        self.file.write_bytes(self.art)

    def add(self, row):
        manifest = self.source/'manifest.json'
        data = json.loads(manifest.read_bytes())
        data['assets'].append(row)
        write_json(manifest, data)

    def test_correct_item_and_pin_are_required(self):
        self.add(self.row)
        self.cache.manifest['icons'][self.item]['path'] = '../outside.png'
        first = self.builder.prepare(self.cache)
        self.assertFalse((first.root/self.row['path']).exists())
        self.cache.manifest['icons'][self.item]['path'] = self.icon_path
        second = self.builder.prepare(self.cache)
        self.assertNotEqual(first.source_key, second.source_key)
        self.assertEqual((second.root/self.row['path']).read_bytes(), self.art)
        self.assertEqual(self.builder.current(self.cache).root, second.root)

    def test_unverified_bytes_cannot_publish(self):
        self.add(self.row)
        self.file.write_bytes(self.art[:-1])
        with self.assertRaisesRegex(ValueError, 'artwork changed'):
            self.builder.prepare(self.cache)

    def test_repinning_exact_art_in_cache_remains_invalid(self):
        self.add(self.row)
        result = self.builder.prepare(self.cache)
        path = result.root/'manifest.json'
        manifest = json.loads(path.read_bytes())
        self.assertEqual(manifest['assets'][-1]['path'], self.row['path'])
        (result.root/self.row['path']).write_bytes(b'bad')
        manifest['assets'][-1].update(pin(b'bad'))
        new = write_json(path, manifest)
        pointer = result.root.parent/'current.json'
        pointer_data = json.loads(pointer.read_bytes())
        pointer_data['manifest_sha256'] = pin(new)['sha256']
        write_json(pointer, pointer_data)
        self.assertEqual(self.builder.status(self.cache)['state'], 'invalid')

    def test_unsupported_catalog_holds_portrait_without_search(self):
        self.add(dict(path='templates/tactical_lobby/public_portraits/airi.png', purpose='tactical-student-template',
                      scan_kind='tactical_lobby', source_path='public:tactical-character-portrait-v1', student_id='airi',
                      required=True, **pin(b'portrait')))
        with patch('core.native_public_portraits.render', side_effect=AssertionError):
            result = self.builder.prepare(self.cache)
        self.assertEqual(result.status['state'], 'partial')
        self.assertFalse((result.root/'templates/tactical_lobby/public_portraits/airi.png').exists())
