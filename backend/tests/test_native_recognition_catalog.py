import json
from pathlib import Path
import subprocess
import shutil
import tempfile
import unittest
from unittest.mock import patch

from core.native_recognition_catalog import NativeCatalogBuilder
from core.recognition_assets import RecognitionAssetCatalog
from core.scanner_session import ScannerError
from native_catalog_fixture import fake_renderer,make_inputs,pin,write_json


class NativeCatalogTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='ba-native-synthetic-')
        self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)
        self.source,self.assets,self.builder=make_inputs(self.root)

    def test_other_client_font_must_reproduce_exact_pinned_glyph(self):
        manifest = self.source / 'manifest.json'
        value = json.loads(manifest.read_bytes())
        glyph = next(row for row in value['assets'] if row['path'].endswith('/0.png'))
        font = self.assets.root / 'fonts/medium.ttf'
        font.write_bytes(b'updated test font')
        self.assets.manifest['fonts']['GyeonggiTitle-Medium']['sha256'] = pin(font.read_bytes())['sha256']
        self.assertFalse((self.builder.prepare(self.assets).root / glyph['path']).exists())
        rendered = fake_renderer(None, None, None)
        glyph.update(pin(rendered))
        write_json(manifest, value)
        self.assertEqual((self.builder.prepare(self.assets).root / glyph['path']).read_bytes(), rendered)

    def test_partial_never_copies_historical_capture_or_claims_ready(self):
        progress=[]
        result=self.builder.prepare(self.assets,lambda done,total:progress.append((done,total)))
        self.assertEqual(result.status,{'state':'partial','required':5,'available':4,'missing':1,'generated':3})
        self.assertFalse((result.root/'templates/control.png').exists())
        verification=RecognitionAssetCatalog(result.root).verify()
        self.assertEqual(verification['missing'],['templates/control.png'])
        self.assertEqual(verification['corrupt'],[])
        self.assertEqual(progress[0],(0,5))
        self.assertEqual(progress[-1],(5,5))
        self.assertEqual(self.builder.current(self.assets).root,result.root)

    def test_complete_supported_inputs_yield_a_scanner_catalog(self):
        source,assets,builder=make_inputs(self.root/'supported',unresolved=False)
        result=builder.prepare(assets)
        self.assertEqual(result.status['state'],'ready')
        self.assertTrue(RecognitionAssetCatalog(result.root).verify()['ready'])

    def test_cache_hit_does_not_render_or_write_again(self):
        first=self.builder.prepare(self.assets)
        with patch.object(self.builder,'renderer',side_effect=AssertionError('must reuse')):
            second=self.builder.prepare(self.assets)
        self.assertEqual(first.root,second.root)

    def test_repair_version_change_and_resume_reuse_verified_digit_members(self):
        from unittest.mock import Mock
        source, assets, builder = make_inputs(self.root/'recovery', unresolved=False)
        manifest = source/'manifest.json'
        value = json.loads(manifest.read_bytes())
        zero = next(row for row in value['assets'] if row['path'].endswith('/0.png'))
        zero.update(pin(fake_renderer(None, None, None)))
        one = dict(zero, digit='1', path=zero['path'].replace('/0.png', '/1.png'))
        value['assets'].append(one)
        write_json(manifest, value)
        render = Mock(wraps=fake_renderer)
        builder.renderer = render
        initial = builder.prepare(assets)
        self.assertEqual(initial.status['state'], 'ready')
        self.assertEqual(render.call_count, 2)

        # A newly installed registration revision adds one digit. The current
        # key changes before any new scan is permitted.
        two = dict(zero, digit='2', path=zero['path'].replace('/0.png', '/2.png'))
        value['assets'].append(two)
        write_json(manifest, value)
        assets.manifest['bundle_revision'] = '124'
        with self.assertRaises((OSError, ValueError)):
            builder.current(assets)
        render.reset_mock()
        updated = builder.prepare(assets)
        self.assertEqual([call.args[1]['digit'] for call in render.call_args_list], ['2'])
        self.assertEqual(updated.status['state'], 'ready')
        self.assertEqual((initial.root/zero['path']).read_bytes(), (updated.root/zero['path']).read_bytes())

        # A damaged receipt source as well as the current file forces real
        # regeneration of exactly the affected member.
        for tree in (initial.root, updated.root):
            (tree/one['path']).write_bytes(b'broken')
        with self.assertRaises(ValueError):
            builder.current(assets)
        render.reset_mock()
        repaired = builder.prepare(assets)
        self.assertEqual([call.args[1]['digit'] for call in render.call_args_list], ['1'])
        self.assertEqual(repaired.status['state'], 'ready')
        self.assertEqual((updated.root/zero['path']).read_bytes(), (repaired.root/zero['path']).read_bytes())

        three = dict(zero, digit='3', path=zero['path'].replace('/0.png', '/3.png'))
        four = dict(zero, digit='4', path=zero['path'].replace('/0.png', '/4.png'))
        value['assets'].extend((three,four))
        write_json(manifest, value)
        def interrupt(font, row, fields):
            if row['digit'] == '4':
                raise InterruptedError('interrupted generation')
            return fake_renderer(font, row, fields)
        builder.renderer = interrupt
        with self.assertRaises(InterruptedError):
            builder.prepare(assets)
        restarted = NativeCatalogBuilder(source, builder.cache_root, renderer=render)
        with self.assertRaises((OSError, ValueError)):
            restarted.current(assets)
        render.reset_mock()
        recovered = restarted.prepare(assets)
        self.assertEqual([call.args[1]['digit'] for call in render.call_args_list], ['4'])
        self.assertEqual(recovered.status['state'], 'ready')
        self.assertEqual((repaired.root/one['path']).read_bytes(), (recovered.root/one['path']).read_bytes())

    def test_corruption_rebuilds_without_deleting_the_previous_generation(self):
        old=self.builder.prepare(self.assets)
        glyph=old.root/'templates/student_numeric_synthetic/0.png'
        glyph.write_bytes(b'corrupt')
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')
        repaired=self.builder.prepare(self.assets)
        self.assertNotEqual(old.root,repaired.root)
        self.assertEqual(glyph.read_bytes(),b'corrupt')
        self.assertEqual(RecognitionAssetCatalog(repaired.root).verify()['corrupt'],[])

    def test_omitting_a_requirement_in_cache_is_rejected(self):
        result=self.builder.prepare(self.assets)
        manifest=result.root/'manifest.json'
        value=json.loads(manifest.read_bytes())
        value['assets']=[row for row in value['assets'] if row['path']!='templates/control.png']
        raw=write_json(manifest,value)
        self.repin_pointer(result,raw)
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')

    def repin_pointer(self,result,raw):
        import hashlib
        pointer=result.root.parent/'current.json'
        value=json.loads(pointer.read_bytes())
        value['manifest_sha256']=hashlib.sha256(raw).hexdigest()
        write_json(pointer,value)

    def test_required_flag_cannot_be_silently_weakened(self):
        result=self.builder.prepare(self.assets)
        manifest=result.root/'manifest.json'
        value=json.loads(manifest.read_bytes())
        value['assets'][-1]['required']=False
        raw=write_json(manifest,value)
        self.repin_pointer(result,raw)
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')

    def test_cancellation_preserves_old_pointer_and_owned_partial_generation(self):
        old=self.builder.prepare(self.assets)
        pointer=old.root.parent/'current.json'
        original=pointer.read_bytes()
        glyph=old.root/'templates/student_numeric_synthetic/0.png'
        glyph.write_bytes(b'force repair')
        cancelled=[False]
        def render(*args):
            cancelled[0]=True
            from native_catalog_fixture import fake_renderer
            return fake_renderer(*args)
        self.builder.renderer=render
        with self.assertRaises(ScannerError) as raised:
            self.builder.prepare(self.assets,cancelled=lambda:cancelled[0])
        self.assertEqual(raised.exception.code,'asset_prepare_cancelled')
        self.assertEqual(pointer.read_bytes(),original)
        self.assertTrue(old.root.is_dir())

    def test_failed_publication_preserves_the_previous_pointer(self):
        old=self.builder.prepare(self.assets)
        pointer=old.root.parent/'current.json'
        previous=pointer.read_bytes()
        (old.root/'templates/student_numeric_synthetic/0.png').write_bytes(b'force repair')
        with patch('core.native_recognition_catalog.os.replace',side_effect=OSError('synthetic failure')):
            with self.assertRaises(OSError):self.builder.prepare(self.assets)
        self.assertEqual(pointer.read_bytes(),previous)

    def test_font_change_during_render_does_not_publish(self):
        from native_catalog_fixture import fake_renderer
        def render(*args):
            (self.assets.root/'fonts/medium.ttf').write_bytes(b'changed input')
            return fake_renderer(*args)
        self.builder.renderer=render
        with self.assertRaisesRegex(ValueError,'font input changed'):
            self.builder.prepare(self.assets)
        self.assertEqual(list(self.builder.cache_root.rglob('current.json')),[])

    def test_source_path_escape_rejected_before_output_creation(self):
        value=json.loads((self.source/'manifest.json').read_bytes())
        value['assets'][-1]['path']='../escape.png'
        write_json(self.source/'manifest.json',value)
        with self.assertRaises(ValueError):self.builder.prepare(self.assets)
        self.assertFalse(self.builder.cache_root.exists())

    def test_junction_input_is_rejected_and_target_is_untouched(self):
        junction=self.root/'linked-source'
        made=subprocess.run(['cmd.exe','/d','/c','mklink','/J',str(junction),str(self.source)],capture_output=True)
        self.assertEqual(made.returncode,0,made.stderr)
        try:
            with self.assertRaisesRegex(ValueError,'linked'):
                NativeCatalogBuilder(junction,self.root/'other-native')
        finally:
            junction.rmdir()
        self.assertTrue((self.source/'manifest.json').is_file())

    def test_bad_pointer_never_follows_an_arbitrary_path(self):
        result=self.builder.prepare(self.assets)
        pointer=result.root.parent/'current.json'
        value=json.loads(pointer.read_bytes());value['generation']='../outside'
        write_json(pointer,value)
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')

    def test_missing_generated_member_is_invalid_not_an_unresolved_recipe(self):
        result=self.builder.prepare(self.assets)
        (result.root/'templates/student_numeric_synthetic/0.png').unlink()
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')

    def test_missing_render_font_invalidates_cached_generation(self):
        result=self.builder.prepare(self.assets)
        (result.root/'.native-medium.ttf').unlink()
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')

    def test_unsupported_capture_cannot_be_relabelled_as_generated(self):
        result=self.builder.prepare(self.assets)
        manifest=result.root/'manifest.json'
        value=json.loads(manifest.read_bytes())
        value['native_generated'].append('templates/control.png')
        (result.root/'templates/control.png').write_bytes(b'legacy capture bytes must never be copied')
        raw=write_json(manifest,value)
        self.repin_pointer(result,raw)
        self.assertEqual(self.builder.status(self.assets)['state'],'invalid')

    def test_deep_user_cache_paths_work_without_machine_long_path_settings(self):
        from core.native_recognition_catalog import _checked
        from native_catalog_fixture import fake_renderer
        builder=NativeCatalogBuilder(self.source,self.root/('long-cache-'+'x'*100),renderer=fake_renderer)
        self.assertTrue(builder.cache_root.resolve().is_relative_to(_checked(self.root).resolve()))
        self.addCleanup(lambda:shutil.rmtree(builder.cache_root) if builder.cache_root.exists() else None)
        result=builder.prepare(self.assets)
        self.assertGreater(len(str(result.root/'templates/student_numeric_synthetic/0.png')),260)
        self.assertEqual(builder.current(self.assets).root,result.root)
        self.assertEqual(result.status['state'],'partial')

    def test_dangling_junction_source_and_output_are_rejected_before_writes(self):
        for position in ('source','output'):
            with self.subTest(position=position):
                junction=self.root/('dangling-'+position)
                absent=self.root/('absent-'+position)
                result=subprocess.run(['cmd.exe','/d','/c','mklink','/J',str(junction),str(absent)],capture_output=True)
                self.assertEqual(result.returncode,0,result.stderr)
                try:
                    with self.assertRaisesRegex(ValueError,'linked'):
                        NativeCatalogBuilder(junction if position=='source' else self.source,
                                             junction if position=='output' else self.root/'fresh-output')
                    self.assertFalse(absent.exists())
                finally:
                    junction.rmdir()


if __name__=='__main__':unittest.main()
