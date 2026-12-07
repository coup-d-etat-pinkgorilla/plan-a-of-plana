import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock,call,patch

from core.asset_preparation import AssetPreparationService,OperationGate
from core.asset_preparation_cache import game_identity
from core.backend_process import _LazyScannerService
from core.recognition_assets import RecognitionAssetCatalog
from core.recognition_asset_extract import AssetCache,ATLAS_SPRITES,FONTS,EXTRACTOR_VERSION,resource_dir
from core.scanner_session import ScannerError
from native_catalog_fixture import make_inputs,write_json


class NativePreparationTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='np-')
        self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)
        self.source,self.font_assets,self.builder=make_inputs(self.root)
        self.game=self.root/'game'
        resources=resource_dir(self.game)
        (resources/'Catalog/Windows').mkdir(parents=True)
        (resources/'Catalog/Windows/catalog_Windows.bytes').write_bytes(b'CCDB\x01synthetic-native')
        for name in ('Catalog','Preload','GameData'):
            path=resources/name/'BundleRevision';path.parent.mkdir(exist_ok=True);path.write_text('123')
        self.rarity=self.root/'rarity.json';self.rarity.write_text('{}')
        self.changed=Mock()
        self.extract_calls=0
        self.events=[]
        self.service=AssetPreparationService(storage_root=self.root/'repository',cache_root=self.root/'cache',
            rarity_path=self.rarity,gate=OperationGate(),game_finder=lambda:self.game,
            extractor=self.extract,native_builder=self.builder,catalog_changed=self.changed)
        self.service.set_event_sink(self.events.append)
        self.addCleanup(self.service.close)

    def extract(self,game_dir,cache_root,rarity_path,progress,**_kwargs):
        self.extract_calls+=1
        game=game_identity(game_dir,'auto')
        root=cache_root/game['catalog_sha256'][:16]
        root.mkdir(parents=True,exist_ok=True)
        font=(self.font_assets.root/'fonts/medium.ttf').read_bytes()
        manifest={'extractor_version':EXTRACTOR_VERSION,'catalog_sha256':game['catalog_sha256'],
                  'bundle_revision':game['bundle_revision'],'rarity_sha256':hashlib.sha256(rarity_path.read_bytes()).hexdigest(),
                  'missing':[],'icons':{},'sprites':{},'fonts':{},'reused_files':0}
        (root/'item-rarity.json').write_bytes(rarity_path.read_bytes())
        for section,names in (('icons',['fake']),('sprites',[*ATLAS_SPRITES,'Card_Item_Bg_C']),('fonts',FONTS)):
            for name in names:
                relative=section+'/'+name+'.synthetic'
                path=root/relative;path.parent.mkdir(exist_ok=True)
                raw=font if section=='fonts' else name.encode()
                path.write_bytes(raw)
                manifest[section][name]={'path':relative,'sha256':hashlib.sha256(raw).hexdigest()}
        write_json(root/'manifest.json',manifest)
        progress('fonts',1,1)
        return AssetCache(root,manifest)

    def start(self):
        cursor=self.service.start();self.service.wait()
        return self.service.snapshot(**cursor)['job']

    def validator(self):
        from jsonschema import Draft202012Validator
        path=Path(__file__).resolve().parents[2]/'contracts/asset-preparation-v1.schema.json'
        return Draft202012Validator(json.loads(path.read_bytes()))

    def test_f2_success_is_partial_when_native_requirements_are_missing(self):
        job=self.start()
        self.assertEqual(job['state'],'partial')
        self.assertEqual(job['reason_codes'],['native_assets_missing'])
        self.assertEqual(job['unit'],'files')
        status=self.service.status()
        self.assertEqual(status['cache']['state'],'ready')
        self.assertEqual(status['native'],{'state':'partial','required':5,'available':4,'missing':1,'generated':3})
        self.assertEqual(status['last_result'],job)
        self.changed.assert_called_once_with()
        validator=self.validator()
        validator.validate({'protocol':1,'id':'status','type':'response','method':'assets.prepare.status','payload':status})
        for event in self.events:validator.validate(event)
        catalog=[event for event in self.events if event['payload']['stage']=='catalog']
        self.assertTrue(catalog)
        self.assertTrue(all(event['payload']['unit']=='files' for event in catalog))

    def test_second_start_reuses_both_caches_without_rendering(self):
        self.start()
        with patch.object(self.builder,'renderer',side_effect=AssertionError('must reuse')):
            job=self.start()
        self.assertEqual(self.extract_calls,1)
        self.assertEqual(job['state'],'partial')
        self.assertEqual(job['created'],0)

    def test_incomplete_distribution_blocks_before_native_runtime_creation(self):
        self.start()
        with patch('core.recognition_assets.RecognitionAssetCatalog.verify',return_value={'ready':False}):
            with self.assertRaises(ScannerError) as raised:self.service.scanner_catalog_root()
        self.assertEqual(raised.exception.code,'asset_manifest_invalid')
        self.assertNotIn(str(self.root),raised.exception.message)

    def test_ready_local_catalog_is_preferred_to_packaged_root(self):
        source,_,builder=make_inputs(self.root/'ready-source',unresolved=False)
        self.service.native_builder=builder
        job=self.start()
        self.assertEqual(job['state'],'succeeded')
        self.assertEqual(job['reason_codes'],[])
        _,assets=self.service._cache(self.service._game())
        expected=builder.current(assets).root
        self.assertEqual(self.service.scanner_catalog_root(),expected)

    def test_ready_local_verification_is_used_once_and_refreshed_on_every_request(self):
        source, _, builder = make_inputs(self.root/'verify-local', unresolved=False)
        builder.game_finder = self.service.selected_game_path
        self.service.native_builder = builder
        self.assertEqual(self.start()['state'], 'succeeded')
        _, assets = self.service._cache(self.service._game())
        root = builder.current(assets).root
        local_checks = []
        verify = RecognitionAssetCatalog.verify

        def count_checks(catalog):
            result = verify(catalog)
            if catalog.root == root:
                local_checks.append(result)
            return result

        with patch.object(RecognitionAssetCatalog, 'verify', count_checks), patch.dict(
                os.environ, BA_PLANNER_RECOGNITION_ASSET_DIR=str(source)):
            self.assertEqual(self.service.recognition_status(), local_checks[0])
            self.assertEqual(len(local_checks), 1)
            glyph = root/'templates/student_numeric_synthetic/0.png'
            original = glyph.read_bytes()
            stat = glyph.stat()
            glyph.write_bytes(bytes([original[0] ^ 1]) + original[1:])
            os.utime(glyph, ns=(stat.st_atime_ns, stat.st_mtime_ns))
            self.assertFalse(self.service.recognition_status()['ready'])
            self.assertEqual(len(local_checks), 2)
            self.assertTrue(local_checks[-1]['corrupt'])
            with self.assertRaises(ScannerError):
                self.service.scanner_catalog_root()
            self.assertEqual(len(local_checks), 3)
            glyph.write_bytes(original)
            self.assertEqual(self.service.scanner_catalog_root(), root)
            self.assertEqual(len(local_checks), 4)

    def test_different_game_finder_still_requires_its_own_local_verification(self):
        source, _, builder = make_inputs(self.root/'different-game', unresolved=False)
        self.service.native_builder = builder
        self.assertEqual(self.start()['state'], 'succeeded')
        _, assets = self.service._cache(self.service._game())
        root = builder.current(assets).root
        finders = []
        verify = RecognitionAssetCatalog.verify

        def check_selected_game(catalog):
            result = verify(catalog)
            if catalog.root == root:
                finders.append(catalog.game_finder)
                if catalog.game_finder == self.service.selected_game_path:
                    return dict(result, ready=False, missing=['installed_client_catalog'])
            return result

        with patch.object(RecognitionAssetCatalog, 'verify', check_selected_game), patch.dict(
                os.environ, BA_PLANNER_RECOGNITION_ASSET_DIR=str(source)):
            self.assertFalse(self.service.recognition_status()['ready'])
            self.assertEqual(finders, [builder.game_finder, self.service.selected_game_path])

    def test_native_cancel_persists_files_unit_and_never_announces_success(self):
        from native_catalog_fixture import fake_renderer
        def render(*args):
            self.service._cancel.set()
            return fake_renderer(*args)
        self.builder.renderer=render
        job=self.start()
        self.assertEqual(job['state'],'cancelled')
        self.assertEqual(job['reason_codes'],['cancelled'])
        self.assertEqual(self.service.status()['last_result'],job)
        self.assertEqual(list(self.builder.cache_root.rglob('current.json')),[])
        self.assertIsNone(self.service.gate.owner())

    def test_schema_rejects_bundle_units_for_catalog_stage(self):
        self.start()
        event=next(e for e in self.events if e['payload']['stage']=='catalog')
        invalid=json.loads(json.dumps(event))
        invalid['payload']['unit']='bundles'
        self.assertFalse(self.validator().is_valid(invalid))

    def test_lazy_runtime_is_rebound_to_the_same_owner_after_catalog_invalidation(self):
        # R-102 (CM 12-04 00:50): preparation releases only the native runtime; the owner and its
        # sessions stay, and the next capture call binds a runtime built on the new catalog to it.
        owner=Mock();owner.targets.return_value=['old']
        factory=Mock(return_value=owner)
        lazy=_LazyScannerService(factory)
        sink=Mock();lazy.set_event_sink(sink)
        self.assertEqual(lazy.targets(),['old'])
        lazy.invalidate()
        owner.release_capture.assert_called_once_with();owner.close.assert_not_called()
        owner.targets.return_value=['new']
        self.assertEqual(lazy.targets(),['new'])
        self.assertEqual(factory.call_args_list,[call(),call(session=owner)])
        owner.set_event_sink.assert_called_once_with(sink)
        lazy.close();owner.close.assert_called_once_with()

    def test_factory_rejects_missing_catalog_before_windows_adapter(self):
        import core.scanner_runtime as runtime
        with patch.object(runtime,'RecognitionAssetCatalog') as catalog,patch.object(runtime,'WindowsCaptureInputAdapter') as windows:
            catalog.return_value.verify.return_value={'ready':False}
            with self.assertRaises(ScannerError) as raised:
                runtime.build_scanner_service(self.root/'repository',recognition_asset_root=self.root/'incomplete')
        self.assertEqual(raised.exception.code,'asset_manifest_invalid')
        windows.assert_not_called()

    def complete_bundled_source(self):
        rows=json.loads((self.source/'manifest.json').read_bytes())['assets']
        known={
            '0.png':b'unused historical image',
            'GyeonggiTitle-Medium.ttf':(self.font_assets.root/'fonts/medium.ttf').read_bytes(),
            'equipment_level_medium.ttf':(self.font_assets.root/'fonts/medium.ttf').read_bytes(),
        }
        for row in rows:
            p=self.source/row['path']
            if not p.exists():
                p.parent.mkdir(parents=True,exist_ok=True)
                p.write_bytes(known[p.name])

    def test_bundled_catalog_is_ready_before_any_f2_cache_and_is_selected(self):
        self.complete_bundled_source()
        status=self.service.status()
        self.assertEqual(status['cache']['state'],'missing')
        self.assertEqual(status['native'],{'state':'ready','required':5,'available':5,'missing':0,'generated':0})
        self.assertEqual(self.service.scanner_catalog_root(),self.builder.source_root)

    def test_bundled_pack_still_runs_supplemental_extraction_without_native_generation(self):
        self.complete_bundled_source()
        with patch.object(self.builder,'prepare',side_effect=AssertionError('complete pack needs no regeneration')):
            job=self.start()
        self.assertEqual(self.extract_calls,1)
        self.assertEqual(job['state'],'succeeded')
        self.assertEqual(job['reason_codes'],[])
        self.assertEqual(self.service.status()['native']['state'],'ready')

    def test_supplemental_failure_does_not_hide_or_block_complete_pack(self):
        self.complete_bundled_source()
        self.service.extractor=Mock(side_effect=RuntimeError('synthetic extractor failure'))
        self.assertEqual(self.start()['state'],'failed')
        self.assertEqual(self.service.status()['native']['state'],'ready')
        self.assertEqual(self.service.scanner_catalog_root(),self.builder.source_root)

    def test_missing_corrupt_or_relabelled_pack_cannot_claim_bundled_ready(self):
        self.complete_bundled_source()
        p=self.source/'templates/control.png';original=p.read_bytes()
        p.write_bytes(b'corrupt')
        self.assertIsNone(self.builder.bundled_status())
        p.write_bytes(original)
        manifest=self.source/'manifest.json';value=json.loads(manifest.read_bytes())
        value['assets'][0]['required']='true';write_json(manifest,value)
        self.assertIsNone(self.builder.bundled_status())

    def test_missing_auxiliary_manifest_is_not_a_complete_bundled_pack(self):
        self.complete_bundled_source()
        (self.source/'student_basic_manifest.json').unlink()
        self.assertIsNone(self.builder.bundled_status())

    def test_selected_bundle_with_missing_skill_index_stays_blocked_until_repaired(self):
        self.complete_bundled_source()
        path = self.source / 'student_skill_manifest.json'
        original = path.read_bytes()
        with patch.dict('os.environ', BA_PLANNER_RECOGNITION_ASSET_DIR=str(self.source)):
            self.assertTrue(self.service.recognition_status()['ready'])
            path.unlink()
            status = self.service.recognition_status()
            self.assertFalse(status['ready'])
            self.assertEqual([path.name], status['missing'])
            with self.assertRaises(ScannerError) as failed:
                self.service.scanner_catalog_root()
            self.assertEqual('asset_manifest_invalid', failed.exception.code)
            path.write_bytes(original)
            self.assertTrue(self.service.recognition_status()['ready'])
            self.assertTrue(self.service.scanner_catalog_root().samefile(self.source))

    def test_duplicate_member_cannot_reenter_as_the_same_development_root(self):
        self.complete_bundled_source()
        manifest = self.source / 'manifest.json'
        value = json.loads(manifest.read_bytes())
        value['assets'].append(value['assets'][0])
        write_json(manifest, value)
        with patch.dict('os.environ', BA_PLANNER_RECOGNITION_ASSET_DIR=str(self.source)):
            for request in (self.service.recognition_status, self.service.scanner_catalog_root):
                with self.subTest(request=request.__name__), self.assertRaises(ScannerError) as failed:
                    request()
                self.assertEqual('asset_manifest_invalid', failed.exception.code)

    def test_explicit_empty_recognition_override_does_not_use_complete_source_pack(self):
        self.complete_bundled_source()
        empty=self.root/'explicit-empty-assets';empty.mkdir()
        self.builder.bundled_root=empty
        self.assertIsNone(self.builder.bundled_status())
        self.assertEqual(self.service.status()['native']['state'],'missing')
        with patch('core.recognition_assets.RecognitionAssetCatalog.verify',return_value={'ready':False}):
            with self.assertRaises(ScannerError) as raised:self.service.scanner_catalog_root()
        self.assertEqual(raised.exception.code,'asset_manifest_invalid')
