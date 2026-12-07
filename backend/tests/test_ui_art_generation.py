import hashlib
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
import json
from pathlib import Path
import tempfile
from threading import Barrier
import unittest

from PIL import Image
from core.scanner_session import ScannerError
from core.ui_art_generation import DisplayArt


class DisplayArtTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.key = 'assets/student_portraits/test.png'
        self.game = dict(path='synthetic', valid=True, catalog_sha256='a'*64, bundle_revision='7')
        recipe = self.root/'recipe.json'
        recipe.write_text(json.dumps({'version':1,'entries':{self.key:'uis/test'}}))
        self.payload = BytesIO()
        Image.new('RGBA',(2,2),(255,100,50,255)).save(self.payload,format='PNG')
        self.calls = 0
        self.art = DisplayArt(self.root, recipe, self.render)

    def render(self, _game, _cache, addresses, checkpoint):
        self.calls += 1
        for address in addresses:
            checkpoint()
            yield address, self.payload.getvalue(), None

    def prepare(self, *, cancelled=lambda:False, current=None):
        return self.art.prepare(self.game,None,lambda *_:None,cancelled,current or (lambda:self.game))

    def test_published_manifest_identity_and_reuse(self):
        self.assertEqual('missing',self.art.status(self.game)['state'])
        result = self.prepare()
        generation = self.root/'ui-assets/v1'/result['generation_sha256']
        manifest = (generation/'manifest.json').read_bytes()
        self.assertEqual(hashlib.sha256(manifest).hexdigest(),generation.name)
        self.assertEqual(self.payload.getvalue(),(generation/self.key).read_bytes())
        self.assertEqual((1,0),(result['available'],result['failed']))
        self.assertEqual(result,self.prepare())
        self.assertEqual(1,self.calls)
        self.assertEqual('stale',self.art.status(dict(self.game,bundle_revision='8'))['state'])

    def test_corruption_is_repaired_before_reuse(self):
        result = self.prepare()
        path = self.root/'ui-assets/v1'/result['generation_sha256']/self.key
        path.write_bytes(b'broken')
        self.assertEqual('invalid',self.art.status(self.game,check_files=True)['state'])
        self.assertEqual(result,self.prepare())
        self.assertEqual(self.payload.getvalue(),path.read_bytes())

    def test_failed_key_in_manifest(self):
        self.art.renderer = lambda *_:[('uis/test',None,'source_missing')]
        result = self.prepare()
        self.assertEqual(('partial',0,1),(result['state'],result['available'],result['failed']))
        manifest = self.root/'ui-assets/v1'/result['generation_sha256']/'manifest.json'
        self.assertEqual({'status':'failed','reason':'source_missing'},json.loads(manifest.read_bytes())['entries'][self.key])

    def test_status_rejects_extra_manifest_field_even_with_correct_hash(self):
        ready = self.prepare()
        base = self.root / 'ui-assets/v1'
        original = base / ready['generation_sha256'] / 'manifest.json'
        doc = json.loads(original.read_bytes())
        doc['extra'] = 'unsupported'
        raw = json.dumps(doc).encode()
        digest = hashlib.sha256(raw).hexdigest()
        (base / digest).mkdir()
        (base / digest / 'manifest.json').write_bytes(raw)
        (base / 'current.json').write_text(json.dumps({'generation_sha256': digest}))
        self.assertEqual('invalid', self.art.status(self.game)['state'])
        self.assertEqual(ready, self.prepare())

    def test_non_png_and_overlong_recipe_key(self):
        self.art.renderer = lambda *_: [('uis/test', b'invalid image', None)]
        result = self.prepare()
        self.assertEqual(('partial', 0, 1), (result['state'], result['available'], result['failed']))
        key = 'assets/student_portraits/' + 'a' * 225 + '.png'
        self.art.recipe.write_text(json.dumps({'version': 1, 'entries': {key: 'uis/test'}}))
        with self.assertRaisesRegex(ValueError, 'invalid display key'):
            self.prepare()

    def test_simultaneous_first_preparations_publish_same_complete_generation(self):
        barrier = Barrier(2, timeout=10)

        def render(*_):
            barrier.wait()
            yield 'uis/test', self.payload.getvalue(), None

        self.art.renderer = render
        with ThreadPoolExecutor(max_workers=2) as workers:
            first, second = [workers.submit(self.prepare) for _ in range(2)]
            published = first.result()
            self.assertEqual(published, second.result())
        self.assertEqual('ready', published['state'])
        self.assertEqual(published, self.art.status(self.game, check_files=True))

    def test_cancel_or_install_change_preserves_pointer(self):
        ready = self.prepare()
        self.game['bundle_revision']='9'
        for args in ({'cancelled':lambda:True},{'current':lambda:dict(self.game,bundle_revision='10')}):
            with self.assertRaises(ScannerError):
                self.prepare(**args)
        pointer = json.loads((self.root/'ui-assets/v1/current.json').read_bytes())
        self.assertEqual(ready['generation_sha256'],pointer['generation_sha256'])
