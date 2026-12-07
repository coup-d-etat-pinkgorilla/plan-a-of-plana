"""R-44 user-installation Plana cache with a synthetic producer: no game asset, pose data or real rig."""
from copy import deepcopy
from io import BytesIO
from pathlib import Path
import hashlib,json,tempfile,threading,time,unittest
from unittest.mock import Mock
from PIL import Image
from core import plana_assets
from core.plana_assets import PlanaAssetsService,_stats
from core.plana_baked import read_bundle,source_pin_id
from core.scanner_session import ScannerError
from tests.plana_fixture import fixture


class PlanaAssetsTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(prefix='synthetic-plana-assets-');self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name);self.game=self.root/'game';self.game.mkdir()
        self.file=self.game/'np0035-inert.bundle';self.file.write_bytes(b'inert synthetic source')
        self.skeleton=b'synthetic skeleton'
        self.atlas=b'synthetic NP0035 atlas, no game content\n'
        pixels=bytes([12,34,56,255])*4
        self.source={'skel_sha256':hashlib.sha256(self.skeleton).hexdigest(),
            'atlas_text_sha256':hashlib.sha256(self.atlas).hexdigest(),'texture_raw_sha256':hashlib.sha256(pixels).hexdigest(),
            'texture_width':2,'texture_height':2,'texture_format':4,'texture_raw_bytes':16,'mip_count':1}
        out=BytesIO()
        with Image.frombytes('RGBA',(2,2),pixels) as image:image.save(out,format='PNG')
        self.png=out.getvalue();self.decode=Mock(return_value=self.png)
        self.extract=Mock(side_effect=self.extracted);self.game_finder=Mock(return_value=self.game)
        self.produce=Mock(side_effect=self.produced)
        self.cache=self.root/'cache';self.service=self.make()

    def make(self,**options):
        values=dict(game_finder=self.game_finder,extractor=self.extract,producer=self.produce,supported=(self.source,),producer_version=1)
        values.update(options);return PlanaAssetsService(self.cache,**values)

    def extracted(self,game):
        self.assertEqual(self.game,game)
        return {'source':deepcopy(self.source),'skeleton':self.skeleton,'atlas':self.atlas,'png':self.decode,
                'installed_files':{self.file.name:_stats(self.file)}}

    def produced(self,skeleton,atlas,source_json,out,*,selection,should_cancel):
        self.assertEqual((self.skeleton,self.atlas,'tutorial'),(skeleton,atlas,selection))
        self.assertFalse(should_cancel());self.assertFalse(out.exists());self.assertTrue(out.parent.name.startswith('.plana-stage-'))
        return fixture(out,source=json.loads(source_json))

    def wait_for_bake_end(self):
        self.assertTrue(plana_assets._BAKE_SLOT.acquire(timeout=10),'background bake did not end')
        plana_assets._BAKE_SLOT.release()

    def generations(self):
        return sorted(p.name for p in self.cache.iterdir() if p.is_dir() and not p.name.startswith('.'))

    def blocking_producer(self,calls):
        """Writes into a converter-style '.ow-l-*' temporary, then waits; a cancelled run leaves the temporary."""
        def produce(skeleton,atlas,source_json,out,*,selection,should_cancel):
            row={'started':threading.Event(),'release':threading.Event(),'ended':threading.Event(),'stopped':None}
            calls.append(row)
            try:
                temporary=Path(tempfile.mkdtemp(prefix='.ow-l-',dir=out.parent));(temporary/'clips.bin').write_bytes(b'half')
                row['started'].set();row['release'].wait(10)
                row['stopped']=should_cancel()
                if row['stopped']:raise RuntimeError('synthetic bake stopped')
                (temporary/'clips.bin').unlink();temporary.rmdir()
                return fixture(out,source=json.loads(source_json))
            finally:row['ended'].set()
        return produce

    def prepare(self,service=None):
        progress=[];result=(service or self.service).prepare(self.game,lambda a,b:progress.append((a,b)))
        return result,progress

    def snapshot(self):
        return {p:p.read_bytes() for p in self.root.rglob('*') if p.is_file()}

    def test_producer_cache_ready_paths_source_pins_counts_and_reuse(self):
        self.assertTrue(self.service.enabled())
        before=self.service.status();self.assertEqual(('missing','assets_not_prepared'),(before['state'],before['reason']))
        self.assertEqual(source_pin_id(self.source),before['source_pin_id']);self.assertEqual(self.source,before['expected_source'])
        self.assertIsNone(before['bundle'])
        result,progress=self.prepare();self.assertEqual((2,0,0),(result['created'],result['reused'],result['failed']))
        self.assertEqual([(0,2),(1,2),(2,2)],progress)
        status=self.service.status();self.assertEqual('ready',status['state'])
        self.assertEqual(source_pin_id(self.source),status['source_pin_id'])
        self.assertEqual(self.png,Path(status['texture']['path']).read_bytes())
        self.assertEqual(self.atlas,Path(status['atlas']['path']).read_bytes())
        motion=Path(status['bundle']['manifest_path']).parent
        self.assertEqual(motion,Path(status['bundle']['clips_path']).parent);self.assertEqual('motion',motion.name)
        self.assertEqual(source_pin_id(self.source),read_bundle(motion)['manifest']['source_pin_id'])
        self.assertFalse(any(p.suffix in ('.skel','.bundle') or p.name=='skeleton' for p in self.cache.rglob('*')))
        self.assertNotIn(self.skeleton,b''.join(p.read_bytes() for p in self.cache.rglob('*') if p.is_file()))
        self.extract.reset_mock();self.decode.reset_mock();self.produce.reset_mock()
        reused,_=self.prepare();self.assertEqual((0,2),(reused['created'],reused['reused']))
        self.extract.assert_not_called();self.decode.assert_not_called();self.produce.assert_not_called()

    def test_status_is_read_only(self):
        self.prepare();before=self.snapshot()
        for _ in range(3):self.service.status()
        self.assertEqual(before,self.snapshot())
        fresh=self.make();self.assertEqual('ready',fresh.status()['state']);self.assertEqual(before,self.snapshot())

    def test_missing_installation_does_not_extract(self):
        self.game_finder.return_value=None
        status=self.service.status();self.assertEqual(('missing','installation_missing'),(status['state'],status['reason']))
        self.assertEqual(source_pin_id(self.source),status['source_pin_id'])
        result=self.service.prepare(None,lambda *_:None)
        self.assertEqual(('missing','installation_missing',2),(result['state'],result['reason'],result['failed']))
        self.extract.assert_not_called();self.produce.assert_not_called()
        self.assertFalse((self.cache/'current.json').exists())

    def test_installation_without_np0035_source_is_a_bounded_failure(self):
        self.extract.side_effect=ValueError('NP0035 address missing')
        result,_=self.prepare();self.assertEqual(('missing','preparation_failed',2),(result['state'],result['reason'],result['failed']))
        self.assertFalse((self.cache/'current.json').exists());self.assertFalse(list(self.cache.glob('.plana-stage-*')))
        self.assertEqual('assets_not_prepared',self.service.status()['reason'])
        self.assertEqual({'step':'extract','type':'ValueError'},json.loads((self.cache/'last-attempt.json').read_bytes())['error'])

    def test_source_mismatch_reports_pins_without_decoding_producing_or_publishing(self):
        actual={**self.source,'texture_raw_sha256':'f'*64}
        self.extract.side_effect=lambda _game:{**self.extracted(self.game),'source':actual}
        result,_=self.prepare();self.assertEqual('pin_mismatch',result['state']);self.assertEqual(2,result['failed'])
        self.decode.assert_not_called();self.produce.assert_not_called();self.assertFalse((self.cache/'current.json').exists())
        status=self.service.status();self.assertEqual('pin_mismatch',status['state']);self.assertEqual(actual,status['actual_source'])
        self.assertIsNone(status['bundle'])
        # The installation changes back to the verified source: a retry supersedes the stale failure receipt.
        self.file.write_bytes(b'updated client');self.extract.side_effect=self.extracted
        self.assertEqual('assets_not_prepared',self.service.status()['reason'])
        result,_=self.prepare();self.assertEqual('ready',result['state']);self.assertEqual('ready',self.service.status()['state'])

    def test_source_file_change_invalidates_installation_receipt_and_same_pin_reuses_generation(self):
        self.prepare();old=self.service.status()['bundle'];self.file.write_bytes(b'changed synthetic source')
        self.assertEqual('installation_changed',self.service.status()['reason'])
        self.produce.reset_mock();self.decode.reset_mock()
        result,_=self.prepare();self.assertEqual(2,result['reused']);self.assertEqual('ready',self.service.status()['state'])
        self.produce.assert_not_called();self.decode.assert_not_called();self.assertEqual(old,self.service.status()['bundle'])

    def test_corrupt_generation_is_preserved_while_a_new_one_repairs_it(self):
        for member in ('texture.png','clips_path'):
            with self.subTest(member=member):
                self.prepare();status=self.service.status()
                old=Path(status['texture']['path'] if member=='texture.png' else status['bundle']['clips_path'])
                old.write_bytes(b'corrupt synthetic bytes')
                self.assertEqual(('missing','cache_invalid'),(self.service.status()['state'],self.service.status()['reason']))
                self.assertIsNone(self.service.status()['bundle'])
                repaired,_=self.prepare();self.assertEqual(2,repaired['created'])
                fresh=self.service.status();self.assertEqual('ready',fresh['state'])
                self.assertNotEqual(str(old.parent),str(Path(fresh['texture']['path']).parent))
                self.assertEqual(b'corrupt synthetic bytes',old.read_bytes())

    def test_missing_motion_file_or_extra_member_is_cache_invalid(self):
        self.prepare();status=self.service.status();motion=Path(status['bundle']['geometry_path'])
        motion.rename(motion.with_name('moved.json'))
        self.assertEqual('cache_invalid',self.service.status()['reason'])
        motion.with_name('moved.json').rename(motion);self.assertEqual('ready',self.service.status()['state'])
        extra=motion.parent.parent/'extra.bin';extra.write_bytes(b'x')
        self.assertEqual('cache_invalid',self.service.status()['reason'])

    def test_cancel_during_bake_answers_at_once_then_final_place_unchanged_and_no_temporary(self):
        # CM 11-26 23:28 test 1: cancel mid-bake -> final place changes 0, temporaries 0 once the bake ends.
        self.prepare();pointer=(self.cache/'current.json').read_bytes();previous=self.snapshot()
        newer=self.make(producer_version=2);calls=[];newer.producer=self.blocking_producer(calls)
        self.assertEqual('assets_not_prepared',newer.status()['reason'])
        # The user presses cancel once the bake is running.
        cancelled=lambda:bool(calls) and calls[0]['started'].is_set()
        with self.assertRaises(ScannerError) as caught:
            newer.prepare(self.game,lambda *_:None,cancelled=cancelled)
        self.assertEqual('asset_prepare_cancelled',caught.exception.code)
        self.assertFalse(calls[0]['ended'].is_set(),'cancel must answer while the bake is still running')
        calls[0]['release'].set();self.wait_for_bake_end()
        self.assertTrue(calls[0]['stopped'],'the bake is told to stop')
        self.assertEqual(pointer,(self.cache/'current.json').read_bytes())
        for path,raw in previous.items():self.assertEqual(raw,path.read_bytes())
        self.assertEqual(set(previous),{p for p in self.root.rglob('*') if p.is_file()})
        self.assertFalse(list(self.cache.glob('.plana-stage-*')));self.assertFalse(list(self.cache.rglob('.ow-l-*')))
        self.assertEqual('ready',self.service.status()['state'])

    def test_restart_right_after_cancel_waits_for_the_earlier_bake_and_publishes_once(self):
        # CM 11-26 23:28 test 2: cancel, then start again at once -> one publication, never two bakes at a time.
        calls=[];self.service.producer=self.blocking_producer(calls)
        cancelled=lambda:bool(calls) and calls[0]['started'].is_set()
        with self.assertRaises(ScannerError):self.service.prepare(self.game,lambda *_:None,cancelled=cancelled)
        self.assertFalse(calls[0]['ended'].is_set())
        result={}
        second=threading.Thread(target=lambda:result.update(self.service.prepare(self.game,lambda *_:None)),daemon=True)
        second.start();time.sleep(0.3)
        self.assertEqual(1,len(calls),'the restart must wait for the earlier bake');self.assertFalse(self.generations())
        calls[0]['release'].set()
        self.assertTrue(calls[0]['ended'].wait(10))
        for _ in range(200):
            if len(calls)==2:break
            time.sleep(0.05)
        self.assertEqual(2,len(calls));self.assertTrue(calls[0]['ended'].is_set())
        calls[1]['release'].set();second.join(10);self.assertFalse(second.is_alive())
        self.assertEqual(('ready',2),(result['state'],result['created']))
        self.assertEqual(1,len(self.generations()));self.assertEqual('ready',self.service.status()['state'])
        self.assertTrue(calls[0]['stopped']);self.assertFalse(calls[1]['stopped'])
        self.wait_for_bake_end()
        self.assertFalse(list(self.cache.glob('.plana-stage-*')));self.assertFalse(list(self.cache.rglob('.ow-l-*')))

    def test_bake_without_cancel_publishes_once(self):
        # CM 11-26 23:28 test 4: no cancel -> exactly one publication.
        calls=[];self.service.producer=self.blocking_producer(calls)
        threading.Thread(target=lambda:(time.sleep(0.2),calls[0]['release'].set()),daemon=True).start()
        result,progress=self.prepare();self.wait_for_bake_end()
        self.assertEqual(('ready',2),(result['state'],result['created']));self.assertEqual([(0,2),(1,2),(2,2)],progress)
        self.assertEqual(1,len(calls));self.assertFalse(calls[0]['stopped'])
        self.assertEqual(1,len(self.generations()));self.assertEqual('ready',self.service.status()['state'])
        self.assertFalse(list(self.cache.glob('.plana-stage-*')));self.assertFalse(list(self.cache.rglob('.ow-l-*')))

    def test_generation_rename_retries_a_briefly_locked_directory(self):
        real=plana_assets.os.rename;calls=[]
        def locked_twice(source,target):
            calls.append(Path(target).name)
            if len(calls)<=2:raise PermissionError(5,'synthetic scanner lock')
            return real(source,target)
        plana_assets.os.rename=locked_twice
        try:result,_=self.prepare()
        finally:plana_assets.os.rename=real
        self.assertEqual(('ready',2),(result['state'],result['created']));self.assertEqual(3,len(calls))
        with self.assertRaises(FileNotFoundError):  # only a lock is retried; other errors pass straight through
            plana_assets._rename_dir(self.root/'absent',self.root/'x',waits=(5,))
        def always(source,target):raise PermissionError(5,'synthetic scanner lock')
        plana_assets.os.rename=always
        try:
            with self.assertRaises(PermissionError):plana_assets._rename_dir(self.root,self.root/'y',waits=(0,0))
        finally:plana_assets.os.rename=real

    def test_failed_stage_cleanup_still_frees_the_bake_slot(self):
        original=PlanaAssetsService._remove_stage
        def failing(stage,root):raise OSError('synthetic locked file')
        PlanaAssetsService._remove_stage=staticmethod(failing)
        try:
            with self.assertRaises(OSError):self.prepare()
        finally:PlanaAssetsService._remove_stage=staticmethod(original)
        self.wait_for_bake_end()
        result,_=self.prepare();self.assertEqual('ready',result['state'])

    def test_producer_failure_is_bounded_and_leaves_no_stage(self):
        def broken(skeleton,atlas,source_json,out,*,selection,should_cancel):
            temporary=Path(tempfile.mkdtemp(prefix='.ow-l-',dir=out.parent));(temporary/'clips.bin').write_bytes(b'half')
            raise ValueError('unsupported synthetic rig')
        self.produce.side_effect=broken
        result,_=self.prepare();self.assertEqual(('missing','preparation_failed'),(result['state'],result['reason']))
        self.assertFalse((self.cache/'current.json').exists());self.assertFalse(list(self.cache.glob('.plana-stage-*')))
        self.assertEqual(['owner.json'],sorted(p.name for p in self.cache.iterdir() if p.name!='last-attempt.json'))
        # The failure is no longer silent: step and exception type are kept, the message (may hold paths) is not.
        last=json.loads((self.cache/'last-attempt.json').read_bytes())
        self.assertEqual({'step':'bake','type':'ValueError'},last['error']);self.assertNotIn('synthetic',json.dumps(last))
        self.assertEqual('assets_not_prepared',self.service.status()['reason'])

    def test_crash_leftover_stage_is_removed_by_the_next_prepare_but_unknown_files_stay(self):
        # CM 11-26 23:28 test 3: an app closed mid-bake leaves a stage (with the converter's temporary inside).
        self.prepare();pointer=(self.cache/'current.json').read_bytes()
        stage=self.cache/'.plana-stage-0123';(stage/'motion').mkdir(parents=True)
        for name in ('texture.png','atlas.txt'):(stage/name).write_bytes(b'half')
        (stage/'motion'/'clips.bin').write_bytes(b'half')
        temporary=stage/'.ow-l-k2j4';temporary.mkdir()
        for name in ('clips.bin','geometry.json','manifest.json'):(temporary/name).write_bytes(b'half')
        closed=self.cache/'.plana-stage-4567';(closed/'.ow-l-x').mkdir(parents=True);(closed/'.ow-l-x'/'clips.bin').write_bytes(b'half')
        self.assertEqual('ready',self.service.status()['state'])
        odd=self.cache/'.plana-stage-keep';odd.mkdir();(odd/'unknown.bin').write_bytes(b'foreign')
        oddtemp=self.cache/'.plana-stage-keep2'/'.ow-l-y';oddtemp.mkdir(parents=True);(oddtemp/'unknown.bin').write_bytes(b'foreign')
        outside=self.root/'.plana-stage-outside';(outside/'motion').mkdir(parents=True);(outside/'motion'/'clips.bin').write_bytes(b'x')
        self.file.write_bytes(b'client updated, same pin');self.prepare()
        self.assertFalse(stage.exists());self.assertFalse(closed.exists())
        self.assertEqual(b'foreign',(odd/'unknown.bin').read_bytes());self.assertEqual(b'foreign',(oddtemp/'unknown.bin').read_bytes())
        self.assertEqual(b'x',(outside/'motion'/'clips.bin').read_bytes())
        self.assertNotEqual(pointer,(self.cache/'current.json').read_bytes());self.assertEqual('ready',self.service.status()['state'])

    def test_producer_version_change_makes_a_new_generation_and_keeps_the_old_one(self):
        self.prepare();old=Path(self.service.status()['bundle']['clips_path']).parent.parent
        newer=self.make(producer_version=2);result,_=self.prepare(newer);self.assertEqual(2,result['created'])
        fresh=Path(newer.status()['bundle']['clips_path']).parent.parent
        self.assertNotEqual(old,fresh);self.assertTrue(old.is_dir())
        self.assertEqual('assets_not_prepared',self.service.status()['reason'])

    def test_two_runs_in_fresh_caches_are_byte_identical(self):
        self.prepare();first={p.relative_to(self.cache):p.read_bytes() for p in self.cache.rglob('*') if p.is_file()}
        other=self.make();other.cache_root=self.root/'second';self.prepare(other)
        second={p.relative_to(other.cache_root):p.read_bytes() for p in other.cache_root.rglob('*') if p.is_file()}
        self.assertEqual(sorted(first),sorted(second))
        for name in first:
            if name.name!='current.json' and name.name!='last-attempt.json':self.assertEqual(first[name],second[name],name)

    def test_unowned_cache_and_linked_or_escaping_pointer_do_not_touch_foreign_files(self):
        self.cache.mkdir();sentinel=self.cache/'keep.bin';sentinel.write_bytes(b'foreign')
        result,_=self.prepare();self.assertEqual(2,result['failed']);self.assertEqual(b'foreign',sentinel.read_bytes())
        self.assertEqual([sentinel],list(self.cache.iterdir()));sentinel.unlink()
        self.prepare();pointer=json.loads((self.cache/'current.json').read_bytes())
        for name in ('../escape','x'*64+'-'+'0'*16):
            (self.cache/'current.json').write_bytes(json.dumps({**pointer,'generation':name}).encode())
            self.assertNotEqual('ready',self.service.status()['state'])


if __name__=='__main__':unittest.main()
