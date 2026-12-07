from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
import unittest
from unittest.mock import Mock, patch

from PIL import Image
from core.asset_preparation import AssetPreparationService, OperationGate
from core.asset_preparation_protocol_v1 import AssetPreparationProtocolV1
from core.inventory_detail_recovery import InventoryDetailRecognizer
from core.inventory_title_resolution import DEFAULT, InventoryTitleSets, dimensions
from core.scanner_session import ScannerError, ScannerSessionService


class InventoryTitleTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.store = InventoryTitleSets(self.root,self.root/'recipe')
        self.paths = {f'{kind}_{field}.png':f'{kind}:{field}' for kind in ('equipment','item') for field in ('title','list_title')}
        self.size = dict(width=1600,height=900)
        self.service = AssetPreparationService(storage_root=self.root, cache_root=self.root/'cache',
            rarity_path=self.root/'rarity.json',gate=OperationGate(),inventory_titles=self.store)
        self.addCleanup(self.service.close)
        self.game = dict(valid=True,path='sample',catalog_sha256='a'*64,bundle_revision='123',reason=None)
        self.service._game = lambda:self.game.copy()
        self.service._cache = lambda game:({'state':'ready'},object())
        self.api = AssetPreparationProtocolV1(self.service)
        self.events = []
        self.service.set_event_sink(self.events.append)
        def render(_cache,size):
            return self.root/f'{size[0]}x{size[1]}.zip',{p:v.encode() for p,v in self.paths.items()}
        patcher = patch.object(self.store,'_render',side_effect=render)
        patcher.start()
        self.addCleanup(patcher.stop)

    def call(self,method,payload):
        return self.api.handle(dict(id='r',protocol=1,type='request',method='assets.prepare.'+method,payload=payload))['payload']

    def start(self):
        return self.call('start',dict(scope='inventory_titles',resolution=self.size))

    def complete(self):
        cursor=self.start()
        self.service.wait()
        return self.call('snapshot',cursor)['job']

    def test_start_wire_dimensions(self):
        for size,code in [({'width':1280,'height':720},'invalid_payload'),({'width':1,'height':True},'invalid_payload'),
                          ({'width':1366,'height':768},'unsupported_window_aspect_ratio'),
                          ({'width':16000,'height':9000},'invalid_payload'),({'width':16},'invalid_payload')]:
            error=self.call('start',dict(scope='inventory_titles',resolution=size))['error']
            self.assertEqual(code,error['code'])
            if code=='unsupported_window_aspect_ratio':
                self.assertEqual(size,error['details'])
        for payload in ({'resolution':self.size}, {'scope':'inventory_titles'}, {'scope':'plana','resolution':self.size}):
            self.assertEqual('invalid_payload',self.call('start',payload)['error']['code'])
        self.assertEqual(DEFAULT,dimensions(dict(width=1280,height=720)))

    def test_publish_reuse_damage_and_last_result(self):
        self.service.last_path.write_bytes(b'previous full result')
        job=self.complete()
        self.assertEqual(('succeeded',4,4,4,0),(job['state'],job['done'],job['created'],job['available'],job['reused']))
        self.assertEqual(self.size,job['resolution'])
        self.assertEqual([0,1,2,3,4,4],[e['payload']['done'] for e in self.events])
        self.assertTrue(all(e['payload']['scope']=='inventory_titles' and e['payload']['resolution']==self.size for e in self.events))
        self.assertEqual(4,self.complete()['reused'])
        archive=self.root/'1600x900.zip'
        self.assertEqual(4,len(self.store.load(lambda:None,(1600,900))))
        original=archive.read_bytes()
        archive.write_bytes(original[:-1]+bytes([original[-1]^1]))
        with self.assertRaises(ScannerError) as failed:
            self.store.load(lambda:None,(1600,900))
        self.assertEqual('recognition_resolution_not_prepared',failed.exception.code)
        self.assertEqual(4,self.complete()['created'])
        self.assertEqual(original,archive.read_bytes())
        self.assertEqual(b'previous full result',self.service.last_path.read_bytes())
        self.assertEqual({},self.store.load(lambda:self.fail('720p consulted additional titles'),DEFAULT))

    def test_cancel_before_publish_and_failed_status(self):
        entered,release=Event(),Event()
        original=self.store._render.side_effect
        def delayed(cache,size):
            entered.set()
            self.assertTrue(release.wait(2))
            return original(cache,size)
        self.store._render.side_effect=delayed
        cursor=self.start()
        try:
            self.assertTrue(entered.wait(2))
            self.assertTrue(self.call('cancel',cursor)['cancel_requested'])
        finally:
            release.set()
        self.service.wait()
        job=self.call('snapshot',cursor)['job']
        self.assertEqual(('cancelled',0,['cancelled']),(job['state'],job['available'],job['reason_codes']))
        self.assertFalse((self.root/'1600x900.zip').exists())
        self.service._cache=lambda _:({'state':'invalid'},None)
        job=self.complete()
        self.assertEqual(('failed',0,['asset_cache_invalid']),(job['state'],job['available'],job['reason_codes']))
        self.assertFalse(self.service.last_path.exists())

    def test_scanner_preflight_precedes_session_creation(self):
        matcher=Mock()
        def preflight(_):
            self.store.load(lambda:None,(1600,900))
        scanner=ScannerSessionService(repository=Mock(),target_provider=lambda:[{'target_id':'window'}],
            student_matcher=matcher,inventory_matcher=matcher,asset_status=lambda:{'ready':True},inventory_preflight=preflight)
        self.addCleanup(scanner.close)
        for target,expected in [('missing','target_not_found'),('window','recognition_resolution_not_prepared')]:
            with self.assertRaises(ScannerError) as failure:
                scanner.start('inventory',target)
            self.assertEqual(expected,failure.exception.code)
        self.assertEqual(0,scanner._generation)
        matcher.assert_not_called()

    def test_reader_changes_only_title_images_and_rechecks_changed_dimensions(self):
        calls=[]
        with Image.new('RGB',(2,2),'red') as im, BytesIO() as stream:
            im.save(stream,format='PNG')
            data=stream.getvalue()
        def load(size):
            calls.append(size)
            return {} if size==DEFAULT else {key:data for key in self.paths}
        cat=Mock()
        cat.region_for_purpose.return_value={}
        cat.assets.return_value=[]
        cat._manifest={}
        reader=InventoryDetailRecognizer(cat,title_loader=load)
        self.addCleanup(reader.close)
        reader.prepare_title_size((1600,900))
        with Image.new('RGB',(1600,900)) as frame:
            reader.classify(frame)
        self.assertEqual(4,len(reader._titles))
        with Image.new('RGB',DEFAULT) as frame:
            reader.classify(frame)
        self.assertEqual({},reader._titles)
        self.assertEqual([(1600,900),DEFAULT],calls)
