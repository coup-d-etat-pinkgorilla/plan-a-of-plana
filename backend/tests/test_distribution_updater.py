"""Offline tests of the compiled Windows C# updater; no app is executed."""
from pathlib import Path
import hashlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT/'backend/tests/fixtures/distribution_updater'
EXE = None
def encode(value): return (json.dumps(value,sort_keys=True,ensure_ascii=False)+'\n').encode()
def sha(raw): return hashlib.sha256(raw).hexdigest()
def pin(path,raw): return {'path':path,'bytes':len(raw),'sha256':sha(raw)}

DROP=object()
def changed(value,changes):
    """R10 (㉕-c): a copy of [value] with keys set, or removed when the new value is DROP."""
    value=dict(value)
    for key,new in (changes or {}).items():
        if new is DROP:value.pop(key)
        else:value[key]=new
    return value

def snapshot(files,version='jp-test-2',change=None,pin_change=None):
    return encode(changed({'schemaVersion':1,'dataVersionId':version,'lockSha256':'a'*64,
        'pins':{'jp':{'versionId':version,'clientVersion':None,'bundleRevision':None,'files':{'test':'b'*64}}},
        'extracts':[],'provenanceScope':'lock-records-only; shipped-files-hashed-separately; manual-fields-retained',
        'files':[changed(pin(name,raw),pin_change) for name,raw in sorted(files.items())]},change))


class WindowsUpdaterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        global EXE
        cls.compiled = tempfile.TemporaryDirectory(prefix='ba-updater-compiled-')
        cls.addClassCleanup(cls.compiled.cleanup)
        EXE = Path(cls.compiled.name)/'UpdaterHarness.exe'
        shell = shutil.which('powershell.exe')
        if shell is None:
            raise unittest.SkipTest('Windows .NET Framework updater requires Windows PowerShell')
        result = subprocess.run([shell, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            str(FIXTURES/'compile.ps1'), '-Updater',
            str(ROOT/'frontend/windows/release_launcher/DistributionUpdater.cs'),
            '-Harness', str(FIXTURES/'Harness.cs'), '-Output', str(EXE)],
            capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=60)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)

    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='ba-updater-offline-')
        self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)
        self.app=self.root/'app'; self.app.mkdir()
        files={'backend/data/a.json':b'old-data','backend/data/removed.json':b'old-removed'}
        for name,raw in {**files,'ba_planner_v7.exe':b'inert old EXE',
                         'backend/core/keep.py':b'keep-code'}.items():
            path=self.app/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(raw)
        raw=snapshot(files,'jp-test-1')
        (self.app/'.ba_planner_data_snapshot.json').write_bytes(raw)
        (self.app/'.ba_planner_install.json').write_bytes(encode({'appVersion':'1.0.0',
            'dataVersionId':'jp-test-1','dataSnapshotSha256':sha(raw)}))
        self.preferences=self.root/'prefs';self.preferences.mkdir()
        self.fixture=self.root/'fixtures';self.fixture.mkdir()
        self.channel={'latestAppUrl':'https://test.invalid/latest-app.json',
                      'latestDataUrl':'https://test.invalid/latest-data.json'}
        (self.root/'update-channel.json').write_bytes(encode(self.channel))
        self.map={}

    def tree(self):
        return {p.relative_to(self.app).as_posix():p.read_bytes() for p in self.app.rglob('*') if p.is_file()}

    def package(self,kind='app',version='2.0.0',*,extra=None,unlisted=None,bad_pin=False,link=False,recognition_policy=None,
                snapshot_change=None,snapshot_pin_change=None,manifest_change=None,manifest_pin_change=None):
        data={'backend/data/a.json':b'new-data'}
        snap=snapshot(data,change=snapshot_change,pin_change=snapshot_pin_change)
        payload={'app/'+name:raw for name,raw in data.items()}
        payload.update({'app/.ba_planner_data_snapshot.json':snap,'app/CHANGELOG-data.md':b'new changelog'})
        if kind=='app':payload.update({'BA Planner v7.exe':b'inert new launcher',
                                       'app/ba_planner_v7.exe':b'inert new app'})
        payload.update(extra or {})
        manifest={'schemaVersion':1,'releaseType':kind,'appVersion':version,'dataVersionId':'jp-test-2',
                  'dataSnapshotSha256':sha(snap),
                  'files':[changed(pin(name,raw),manifest_pin_change) for name,raw in sorted(payload.items())]}
        if recognition_policy is not None:manifest['bundledRecognitionAssets']=recognition_policy
        manifest=changed(manifest,manifest_change)
        if bad_pin:manifest['files'][0]['sha256']='0'*64
        out=io.BytesIO()
        with zipfile.ZipFile(out,'w') as archive:
            archive.writestr('release-manifest.json',encode(manifest))
            for index,(name,raw) in enumerate(payload.items()):
                info=zipfile.ZipInfo(name)
                if link and index==0:info.create_system=3;info.external_attr=0xA1FF<<16
                archive.writestr(info,raw)
            for name,raw in (unlisted or {}).items():archive.writestr(name,raw)
        raw=out.getvalue()
        descriptor={'schemaVersion':1,'releaseType':kind,'appVersion':version,'dataVersionId':'jp-test-2',
            'dataSnapshotSha256':sha(snap),'zipUrl':'https://test.invalid/'+kind+'.zip','sha256':sha(raw),
            'notes':'TEST_ONLY','minLauncher':'1.0.0'}
        return descriptor,raw

    def run_harness(self,*args,ok=True):
        p=subprocess.run([str(EXE),*map(str,args)],capture_output=True,text=True,encoding='utf-8',timeout=20)
        if ok:self.assertEqual(p.returncode,0,p.stderr)
        else:self.assertNotEqual(p.returncode,0,p.stdout)
        return p.stdout.strip()

    def install(self,descriptor,raw,*,ok=True):
        desc=self.fixture/'descriptor.json';desc.write_bytes(encode(descriptor))
        archive=self.fixture/'payload.zip';archive.write_bytes(raw)
        return self.run_harness('install',self.root,desc,archive,descriptor['releaseType'],ok=ok)

    def serve(self,url,raw):
        path=self.fixture/(str(len(self.map))+'.bin');path.write_bytes(raw)
        self.map[url]=str(path)

    def attempt(self, command='try'):
        path=self.fixture/'map.json';path.write_bytes(encode(self.map))
        return json.loads(self.run_harness(command,self.root,self.preferences,path))

    def assert_record(self, outcome, reason=None, version=None):
        record=json.loads((self.preferences/'last-result.json').read_bytes())
        self.assertRegex(record.pop('checkedAtUtc'), r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$')
        expected={'schemaVersion':1,'outcome':outcome,'reason':reason}
        if version is not None:
            expected['version']=version
        self.assertEqual(record,expected)

    def a_day_later(self):
        """EV 8: after a failed check the next automatic one waits a day. Tests that chain attempts move the last
        failure back 25 hours (the record stays a failure)."""
        from datetime import datetime,timedelta,timezone
        path=self.preferences/'last-result.json'
        if not path.is_file():return
        record=json.loads(path.read_bytes())
        record['checkedAtUtc']=(datetime.now(timezone.utc)-timedelta(hours=25)).strftime('%Y-%m-%dT%H:%M:%SZ')
        path.write_bytes(encode(record))

    def test_unattempted_check_preserves_last_record(self):
        previous=self.preferences/'last-result.json'
        previous.write_bytes(b'previous')
        (self.preferences/'auto_update_disabled.flag').touch()
        self.attempt()
        self.assertEqual(previous.read_bytes(),b'previous')
        (self.preferences/'auto_update_disabled.flag').unlink()
        (self.root/'update-channel.json').unlink()
        self.attempt()
        self.assertEqual(previous.read_bytes(),b'previous')

    def test_invalid_channel_and_bad_archive_record_different_failures(self):
        channel=self.root/'update-channel.json'
        channel.write_bytes(b'{}')
        self.assertEqual(self.attempt()['requested'],[])
        self.assert_record('failed','channel_invalid')
        channel.write_bytes(encode(self.channel))
        descriptor,_=self.package()
        self.serve(self.channel['latestAppUrl'],encode(descriptor))
        self.serve(descriptor['zipUrl'],b'invalid fixture')
        self.a_day_later()
        self.assertFalse(self.attempt()['changed'])
        self.assert_record('failed','verification_failed')

    def test_up_to_date_records_actual_check(self):
        app,_=self.package('app','1.0.0')
        data,_=self.package('data','1.0.0')
        data['dataSnapshotSha256']=sha((self.app/'.ba_planner_data_snapshot.json').read_bytes())
        self.serve(self.channel['latestAppUrl'],encode(app))
        self.serve(self.channel['latestDataUrl'],encode(data))
        self.assertFalse(self.attempt()['changed'])
        self.assert_record('up_to_date')

    def test_invalid_recovery_marker_never_claims_rollback(self):
        (self.root/'.update-transaction.json').write_bytes(b'{}')
        self.assertEqual(self.attempt()['requested'],[])
        self.assert_record('failed','recovery_failed')

    def test_result_write_failure_preserves_successful_install_result(self):
        (self.preferences/'last-result.json').mkdir()
        desc,raw=self.package()
        self.serve(self.channel['latestAppUrl'],encode(desc))
        self.serve(desc['zipUrl'],raw)
        self.assertTrue(self.attempt()['changed'])
        self.assertEqual(list(self.preferences.glob('*.tmp')),[])

    def test_failed_publish_records_only_verified_restoration(self):
        before=self.tree()
        desc,raw=self.package()
        self.serve(self.channel['latestAppUrl'],encode(desc))
        self.serve(desc['zipUrl'],raw)
        self.assertFalse(self.attempt('tryfail')['changed'])
        self.assertEqual(self.tree(),before)
        self.assert_record('rolled_back','install_failed','1.0.0')

    def test_failed_publish_cannot_verify_damaged_old_install(self):
        (self.app/'backend/data/a.json').write_bytes(b'corrupt old snapshot')
        desc,raw=self.package()
        self.serve(self.channel['latestAppUrl'],encode(desc))
        self.serve(desc['zipUrl'],raw)
        self.assertFalse(self.attempt('tryfail')['changed'])
        self.assert_record('failed','recovery_failed')

    def test_full_app_swap_changes_app_and_keeps_launcher_and_user_files(self):
        (self.root/'BA Planner v7.exe').write_bytes(b'running launcher')
        (self.preferences/'private.json').write_bytes(b'user state')
        self.install(*self.package())
        self.assertEqual((self.app/'ba_planner_v7.exe').read_bytes(),b'inert new app')
        self.assertEqual((self.root/'BA Planner v7.exe').read_bytes(),b'running launcher')
        self.assertEqual((self.preferences/'private.json').read_bytes(),b'user state')
        self.assertFalse((self.root/'app-previous').exists())
        self.assertEqual(json.loads((self.app/'.ba_planner_install.json').read_bytes())['appVersion'],'2.0.0')

    def test_data_swap_preserves_code_removes_only_obsolete_staged_data(self):
        self.install(*self.package('data','1.0.0'))
        self.assertEqual((self.app/'ba_planner_v7.exe').read_bytes(),b'inert old EXE')
        self.assertEqual((self.app/'backend/core/keep.py').read_bytes(),b'keep-code')
        self.assertFalse((self.app/'backend/data/removed.json').exists())
        self.assertEqual((self.app/'backend/data/a.json').read_bytes(),b'new-data')

    def test_compiled_updater_accepts_explicit_app_recognition_policy(self):
        self.install(*self.package(recognition_policy=True,extra={'app/backend/assets/recognition/v1/templates/test.png':b'pinned image fixture'}))
        self.assertEqual((self.app/'backend/assets/recognition/v1/templates/test.png').read_bytes(),b'pinned image fixture')

    def test_compiled_updater_rejects_invalid_or_data_recognition_policy(self):
        before=self.tree()
        for kind,value in [('app','true'),('app',1),('data',True)]:
            with self.subTest(kind=kind,value=value):self.install(*self.package(kind,recognition_policy=value),ok=False)
            self.assertEqual(self.tree(),before)

    def test_bad_zip_hash_never_changes_current_app(self):
        before=self.tree();desc,raw=self.package();desc['sha256']='0'*64
        self.install(desc,raw,ok=False);self.assertEqual(self.tree(),before)

    def test_bad_member_hash_never_publishes_staging(self):
        before=self.tree();self.install(*self.package(bad_pin=True),ok=False)
        self.assertEqual(self.tree(),before);self.assertFalse((self.root/'app-staging').exists())

    def test_traversal_and_windows_reserved_names_fail_closed(self):
        before=self.tree()
        for name in ('../escape','app/../escape','app/C:/escape','app/NUL.txt','app/file.','app/evil\\file'):
            with self.subTest(name=name):
                self.install(*self.package(extra={name:b'bad'}),ok=False)
                self.assertEqual(self.tree(),before)
        self.assertFalse((self.root.parent/'escape').exists())

    def test_case_collision_unlisted_file_and_link_are_rejected(self):
        before=self.tree()
        for options in ({'extra':{'app/BACKEND/data/A.JSON':b'duplicate'}},
                        {'unlisted':{'app/extra.bin':b'unlisted'}},{'link':True}):
            self.install(*self.package(**options),ok=False);self.assertEqual(self.tree(),before)

    def test_data_package_cannot_update_code_or_another_app_version(self):
        before=self.tree()
        self.install(*self.package('data','1.0.0',extra={'app/backend/core/attack.py':b'bad'}),ok=False)
        self.install(*self.package('data','2.0.0'),ok=False)
        self.assertEqual(self.tree(),before)

    def test_min_launcher_missing_keys_and_bool_version_rejected(self):
        """R10 (㉕-c): the unknown descriptor key left this list — it is now ignored (next test); two missing required
        keys came in. minLauncher 9.0.0 still fails in Descriptor (TryUpdate records it as launcher_too_old, R9)."""
        before=self.tree()
        for change in ({'minLauncher':'9.0.0'},{'notes':DROP},{'minLauncher':DROP},{'schemaVersion':True},
                       {'zipUrl':'https://user:password@test.invalid/app.zip'}):
            desc,raw=self.package();desc=changed(desc,change)
            self.install(desc,raw,ok=False);self.assertEqual(self.tree(),before)

    def test_r10_unknown_release_keys_are_ignored_and_required_keys_stay_strict(self):
        """R10 (EV 12-08 03:48 · ㉕-c): the launcher is never replaced by an update (R-20 ②), so keys a later release
        adds to the descriptor, the ZIP's release manifest (and its file pins) or the data snapshot (and its pins) do
        not stop it. A missing required key still fails closed and changes nothing."""
        desc,raw=self.package(manifest_change={'futureField':1},manifest_pin_change={'mode':'0644'},
                              snapshot_change={'futureField':[1]},snapshot_pin_change={'kind':'data'})
        self.install(changed(desc,{'futureField':True,'channel':'stable'}),raw)
        self.assertEqual((self.app/'ba_planner_v7.exe').read_bytes(),b'inert new app')
        self.assertEqual((self.app/'backend/data/a.json').read_bytes(),b'new-data')
        before=self.tree()
        for missing,options in (('manifest dataSnapshotSha256',{'manifest_change':{'dataSnapshotSha256':DROP}}),
                                ('manifest pin bytes',{'manifest_pin_change':{'bytes':DROP}}),
                                ('snapshot provenanceScope',{'snapshot_change':{'provenanceScope':DROP}}),
                                ('snapshot pin sha256',{'snapshot_pin_change':{'sha256':DROP}})):
            with self.subTest(missing=missing):
                self.install(*self.package('app','3.0.0',**options),ok=False)
                self.assertEqual(self.tree(),before)
                self.assertFalse((self.root/'app-staging').exists())

    def test_r9_a_release_for_a_newer_launcher_records_launcher_too_old(self):
        """R9 (EV 12-08 03:48 · ㉕-c): minLauncher above this launcher (1.1.0) is recorded as launcher_too_old — before the
        ZIP is downloaded, also when the rest of the descriptor is in a later format — and app/ stays as it is."""
        app_url,data_url=self.channel['latestAppUrl'],self.channel['latestDataUrl']
        before=self.tree()
        for case in ('app','later format','data'):
            with self.subTest(case=case):
                self.map={}
                if case=='data':
                    same,_=self.package('app','1.0.0');desc,raw=self.package('data','1.0.0')
                    desc['minLauncher']='1.1.1'
                    self.serve(app_url,encode(same));self.serve(data_url,encode(desc));expected=[app_url,data_url]
                else:
                    desc,raw=self.package()
                    desc=changed(desc,{'minLauncher':'9.0.0'} if case=='app' else
                                 {'minLauncher':'1.2.0','schemaVersion':2,'notes':DROP,'channel':'stable'})
                    self.serve(app_url,encode(desc));expected=[app_url]
                self.serve(desc['zipUrl'],raw)
                self.a_day_later()
                result=self.attempt()
                self.assertEqual((result['changed'],result['requested'],result['launchable']),(False,expected,True))
                self.assert_record('failed','launcher_too_old')
                self.assertEqual(self.tree(),before)
        # Like any failure it quiets the automatic check for a day (EV 8); a manual check would still run.
        self.assertEqual(self.attempt()['requested'],[])
        # A malformed minLauncher is still a failed verification; one this launcher meets installs.
        desc,raw=self.package()
        for minimum in ('9','1.1.0'):
            with self.subTest(minLauncher=minimum):
                self.map={};self.serve(app_url,encode(changed(desc,{'minLauncher':minimum})));self.serve(desc['zipUrl'],raw)
                self.a_day_later()
                self.attempt()
                if minimum=='9':self.assert_record('failed','verification_failed')
                else:self.assert_record('updated_app',None,'2.0.0')

    def test_unknown_channel_key_is_ignored(self):
        self.channel['jpPackFeedUrl'] = 'https://test.invalid/jp-pack.json'
        (self.root / 'update-channel.json').write_bytes(encode(self.channel))
        (self.preferences / 'check_now.flag').touch()
        descriptor, raw = self.package()
        self.serve(self.channel['latestAppUrl'], encode(descriptor))
        self.serve(descriptor['zipUrl'], raw)
        result = self.attempt()
        self.assertEqual(result['requested'], [self.channel['latestAppUrl'], descriptor['zipUrl']])

    def test_missing_required_channel_keys_fail_before_contacting_feed(self):
        for key in ('latestAppUrl','latestDataUrl'):
            with self.subTest(key=key):
                channel = dict(self.channel)
                del channel[key]
                (self.root / 'update-channel.json').write_bytes(encode(channel))
                (self.preferences / 'check_now.flag').touch()
                before = self.tree()
                self.assertEqual(self.attempt()['requested'], [])
                self.assertEqual(self.tree(), before)

    def test_disabled_automatic_updates_do_not_contact_feed(self):
        (self.preferences/'auto_update_disabled.flag').touch()
        result=self.attempt();self.assertFalse(result['changed']);self.assertEqual(result['requested'],[])

    def test_manual_check_overrides_disabled_and_installs_app_before_data(self):
        (self.preferences/'auto_update_disabled.flag').touch();(self.preferences/'check_now.flag').touch()
        desc,raw=self.package();self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        result=self.attempt();self.assertTrue(result['changed'])
        self.assert_record('updated_app',version='2.0.0')
        self.assertEqual(result['requested'],[self.channel['latestAppUrl'],desc['zipUrl']])
        self.assertFalse((self.preferences/'check_now.flag').exists())

    def test_same_app_uses_only_compatible_data_snapshot(self):
        app_desc,_=self.package('app','1.0.0');data_desc,raw=self.package('data','1.0.0')
        self.serve(self.channel['latestAppUrl'],encode(app_desc))
        self.serve(self.channel['latestDataUrl'],encode(data_desc));self.serve(data_desc['zipUrl'],raw)
        self.assertTrue(self.attempt()['changed'])
        self.assert_record('updated_data',version='jp-test-2')
        self.assertEqual((self.app/'backend/core/keep.py').read_bytes(),b'keep-code')

    def test_wrong_app_data_and_downgrade_never_download_payload(self):
        app_desc,_=self.package('app','1.0.0');data_desc,_=self.package('data','2.0.0')
        self.serve(self.channel['latestAppUrl'],encode(app_desc));self.serve(self.channel['latestDataUrl'],encode(data_desc))
        result=self.attempt();self.assertFalse(result['changed']);self.assertEqual(len(result['requested']),2)
        old,_=self.package('app','0.9.0');self.serve(self.channel['latestAppUrl'],encode(old))
        result=self.attempt();self.assertFalse(result['changed']);self.assertEqual(len(result['requested']),1)

    def test_offline_keeps_current_app_without_throwing(self):
        before=self.tree();result=self.attempt()
        self.assertFalse(result['changed']);self.assertEqual(self.tree(),before)
        self.assert_record('failed','download_failed')

    def test_interrupted_old_app_move_is_recovered_before_any_network(self):
        before=self.tree();self.app.rename(self.root/'app-previous')
        (self.root/'.update-transaction.json').write_bytes(encode({'schemaVersion':1,'owner':'ba-planner-updater'}))
        result=self.attempt();self.assertFalse(result['changed']);self.assertEqual(self.tree(),before)
        self.assertEqual(result['requested'],[])
        self.assert_record('rolled_back','install_failed','1.0.0')
        self.assertFalse((self.root/'.update-transaction.json').exists())

    def test_unknown_staging_is_not_deleted_or_overwritten(self):
        staging=self.root/'app-staging';staging.mkdir();(staging/'keep').write_bytes(b'unknown existing')
        before=self.tree();self.install(*self.package(),ok=False)
        self.assertEqual(self.tree(),before);self.assertEqual((staging/'keep').read_bytes(),b'unknown existing')

    def test_power_cut_while_staging_is_written_recovers_on_next_run(self):
        """AW-01: before the journal exists only app-staging is left; the next run must not stay stuck."""
        before=self.tree();desc,raw=self.package()
        descriptor=self.fixture/'descriptor.json';descriptor.write_bytes(encode(desc))
        archive=self.fixture/'payload.zip';archive.write_bytes(raw)
        p=subprocess.run([str(EXE),'installcrash',str(self.root),str(descriptor),str(archive),'app'],
                         capture_output=True,text=True,encoding='utf-8',timeout=20)
        self.assertEqual(p.returncode,3,p.stdout+p.stderr)
        self.assertEqual(self.tree(),before)
        self.assertTrue((self.root/'app-staging').is_dir())
        self.assertTrue((self.root/'.update-staging.json').is_file())
        self.assertFalse((self.root/'.update-transaction.json').exists())
        self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        result=self.attempt()
        self.assertTrue(result['changed'])
        self.assertEqual(self.tree()['ba_planner_v7.exe'],b'inert new app')
        self.assertFalse((self.root/'app-staging').exists())
        self.assertFalse((self.root/'.update-staging.json').exists())
        self.assert_record('updated_app',None,'2.0.0')

    def test_power_cut_recovery_without_network_still_clears_marked_staging(self):
        before=self.tree();desc,raw=self.package('data','1.0.0')
        descriptor=self.fixture/'descriptor.json';descriptor.write_bytes(encode(desc))
        archive=self.fixture/'payload.zip';archive.write_bytes(raw)
        p=subprocess.run([str(EXE),'installcrash',str(self.root),str(descriptor),str(archive),'data'],
                         capture_output=True,text=True,encoding='utf-8',timeout=20)
        self.assertEqual(p.returncode,3,p.stdout+p.stderr)
        self.assertTrue((self.root/'app-staging').is_dir())
        result=self.attempt()
        self.assertFalse(result['changed']);self.assertEqual(self.tree(),before)
        self.assertFalse((self.root/'app-staging').exists())
        self.assertFalse((self.root/'.update-staging.json').exists())
        self.assert_record('failed','download_failed')

    def test_successful_install_leaves_no_staging_marker(self):
        self.install(*self.package())
        self.assertFalse((self.root/'.update-staging.json').exists())
        self.assertFalse((self.root/'app-staging').exists())

    def default_attempt(self, user_root):
        path=self.fixture/'map.json';path.write_bytes(encode(self.map))
        return json.loads(self.run_harness('trydefault',self.root,user_root/'update',path))

    def test_first_check_on_a_new_pc_does_not_create_the_default_user_root(self):
        """AW-30: the backend must find no v7/ (or only its own) on first start."""
        user=self.root/'localappdata'/'BA Planner'/'v7'
        result=self.default_attempt(user)
        self.assertFalse(result['changed'])
        self.assertFalse((self.root/'localappdata').exists())
        old,_=self.package('app','0.9.0');self.serve(self.channel['latestAppUrl'],encode(old))
        result=self.default_attempt(user)
        self.assertEqual(len(result['requested']),1,'the check still runs')
        self.assertFalse((self.root/'localappdata').exists())

    def test_default_user_root_set_up_by_the_backend_gets_the_result(self):
        for marker in ('.v7-migration.json','repository/catalog.json'):
            with self.subTest(marker=marker):
                user=self.root/('set-up-'+marker.replace('/','-'))/'v7'
                (user/marker).parent.mkdir(parents=True,exist_ok=True);(user/marker).write_bytes(b'{}')
                self.default_attempt(user)
                self.preferences=user/'update'
                self.assert_record('failed','download_failed')

    def test_vc_runtime_check_names_every_missing_dll_and_the_package(self):
        """AW-22: without the VC++ runtime the launcher says what to install instead of failing silently."""
        names=['MSVCP140.dll','VCRUNTIME140.dll','VCRUNTIME140_1.dll']
        ready=json.loads(self.run_harness('vcruntime',*names))
        self.assertEqual(ready,{'missing':[],'message':None})
        bare=json.loads(self.run_harness('vcruntime'))
        self.assertEqual(bare['missing'],names)
        self.assertIn('Visual C++ 재배포 패키지(x64)',bare['message'])
        self.assertIn('https://aka.ms/vs/17/release/vc_redist.x64.exe',bare['message'])
        partial=json.loads(self.run_harness('vcruntime','vcruntime140.dll','VCRUNTIME140_1.DLL'))
        self.assertEqual(partial['missing'],['MSVCP140.dll'])

    def test_publish_failure_rolls_back_old_app_then_recovers_transaction(self):
        before=self.tree();desc,raw=self.package()
        descriptor=self.fixture/'descriptor.json';descriptor.write_bytes(encode(desc))
        archive=self.fixture/'payload.zip';archive.write_bytes(raw)
        self.run_harness('installfail',self.root,descriptor,archive,'app',ok=False)
        self.assertEqual(self.tree(),before)
        self.attempt()
        self.assertEqual(self.tree(),before);self.assertFalse((self.root/'.update-transaction.json').exists())

    def test_recovery_restores_verified_previous_app_if_new_data_is_corrupt(self):
        before=self.tree();shutil.copytree(self.app,self.root/'app-previous')
        (self.app/'backend/data/a.json').write_bytes(b'corrupt interrupted app')
        (self.root/'.update-transaction.json').write_bytes(encode({'schemaVersion':1,'owner':'ba-planner-updater'}))
        self.attempt()
        self.assertEqual(self.tree(),before)
        self.assertEqual(len(list(self.root.glob('app-rejected-*'))),1)
        self.assert_record('rolled_back','verification_failed','1.0.0')

    def test_semantic_versions_do_not_overflow_and_order_prereleases(self):
        for a,b,sign in [('1.0.0','1.0.0-alpha',1),('1.0.0-alpha.9','1.0.0-alpha.10',-1),
                         ('999999999999999999999.0.0','2.0.0',1),('1.0.0','1.0.0',0),
                         ('1.0.0-2','1.0.0-beta',-1)]:
            result=int(self.run_harness('versions',a,b))
            self.assertEqual((result>0)-(result<0),sign)

    def test_committed_m6_packager_app_and_data_are_consumed_without_translation(self):
        from test_release_package_m6 import ReleasePackageM6Tests
        fixture=ReleasePackageM6Tests();fixture.setUp();self.addCleanup(fixture.doCleanups)
        first=fixture.run_package('app')
        self.install(first['latest'],Path(first['zip']).read_bytes())
        self.assertEqual((self.app/'backend/core/backend_process.py').read_bytes(),b'# synthetic runtime\n')
        fixture.put('backend/data/metadata/v1/catalog.json',b'{"students":["updated"]}\n')
        second=fixture.run_package('data')
        self.install(second['latest'],Path(second['zip']).read_bytes())
        self.assertEqual((self.app/'backend/data/metadata/v1/catalog.json').read_bytes(),b'{"students":["updated"]}\n')
        self.assertEqual((self.app/'backend/core/backend_process.py').read_bytes(),b'# synthetic runtime\n')

    # ⑬ — AW-01 rebuttal · AW-18 · AW-26 · AW-49 · AW-19 · AW-50 · AW-56 (debug/cf_g13_pair_20261129/notes-launcher.md)
    JOURNAL=b'{"schemaVersion":1,"owner":"ba-planner-updater"}'
    STAGING_MARKER=b'{"schemaVersion":1,"owner":"ba-planner-updater","state":"staging"}'

    def damaged(self,canonical):
        """What a power cut can leave of a marker written straight to its final name (the ⑫ writer)."""
        return {'empty':b'','first byte':canonical[:1],'12 bytes':canonical[:12],
                'zero-filled':canonical[:7]+b'\0'*9,'all but the last':canonical[:-1]}

    def crash_install(self,command,desc,raw):
        descriptor=self.fixture/'descriptor.json';descriptor.write_bytes(encode(desc))
        archive=self.fixture/'payload.zip';archive.write_bytes(raw)
        p=subprocess.run([str(EXE),command,str(self.root),str(descriptor),str(archive),desc['releaseType']],
                         capture_output=True,text=True,encoding='utf-8',timeout=20)
        self.assertEqual(p.returncode,3,p.stdout+p.stderr)

    def journal_in_progress(self):
        (self.root/'.update-transaction.json').write_bytes(encode({'schemaVersion':1,'owner':'ba-planner-updater'}))

    def test_damaged_staging_marker_is_ours_and_no_longer_blocks_updates(self):
        """AW-01 (⑬): a staging marker cut short while written, with or without app-staging, is cleared."""
        before=self.tree()
        for name,raw in self.damaged(self.STAGING_MARKER).items():
            for with_staging in (False,True):
                with self.subTest(marker=name,staging=with_staging):
                    (self.root/'.update-staging.json').write_bytes(raw)
                    if with_staging:
                        (self.root/'app-staging/backend').mkdir(parents=True)
                        (self.root/'app-staging/backend/part').write_bytes(b'partial')
                    self.a_day_later()
                    result=self.attempt()
                    self.assert_record('failed','download_failed')
                    self.assertEqual(self.tree(),before)
                    self.assertFalse((self.root/'.update-staging.json').exists())
                    self.assertFalse((self.root/'app-staging').exists())
                    self.assertTrue(result['launchable'])
        (self.root/'.update-staging.json').write_bytes(self.STAGING_MARKER[:12])
        desc,raw=self.package();self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        self.a_day_later()
        self.assertTrue(self.attempt()['changed'])
        self.assert_record('updated_app',None,'2.0.0')

    def test_damaged_journal_before_any_move_keeps_the_good_app(self):
        """AW-01 (⑬): the journal is written before app moves, so a damaged one beside app changes nothing in it."""
        before=self.tree()
        for name,raw in self.damaged(self.JOURNAL).items():
            with self.subTest(journal=name):
                staging=self.root/'app-staging';shutil.copytree(self.app,staging)
                (staging/'ba_planner_v7.exe').write_bytes(b'inert new app')
                (self.root/'.update-staging.json').write_bytes(self.STAGING_MARKER)
                (self.root/'.update-transaction.json').write_bytes(raw)
                result=self.attempt()
                self.assert_record('failed','download_failed')
                self.assertEqual(self.tree(),before)
                for leftover in ('app-staging','app-previous','.update-staging.json','.update-transaction.json'):
                    self.assertFalse((self.root/leftover).exists(),leftover)
                self.assertTrue(result['launchable'])

    def test_damaged_journal_beside_a_moved_app_keeps_both_and_stops(self):
        """AW-01 (⑬): app and app-previous both there with a damaged journal: order unknown, nothing is removed."""
        before=self.tree();shutil.copytree(self.app,self.root/'app-previous')
        (self.root/'.update-transaction.json').write_bytes(self.JOURNAL[:12])
        result=self.attempt()
        self.assert_record('failed','recovery_failed')
        self.assertEqual(result['requested'],[])
        self.assertEqual(self.tree(),before)
        self.assertTrue((self.root/'app-previous/ba_planner_v7.exe').is_file())
        self.assertEqual((self.root/'.update-transaction.json').read_bytes(),self.JOURNAL[:12])
        self.assertTrue(result['launchable'],'app itself still verifies')

    def test_damaged_journal_with_the_app_moved_away_restores_the_previous_app(self):
        before=self.tree();self.app.rename(self.root/'app-previous')
        (self.root/'.update-transaction.json').write_bytes(b'')
        result=self.attempt()
        self.assert_record('rolled_back','install_failed','1.0.0')
        self.assertEqual(self.tree(),before);self.assertEqual(result['requested'],[])
        self.assertFalse((self.root/'.update-transaction.json').exists())

    def test_foreign_staging_marker_fails_closed_but_the_verified_app_opens(self):
        staging=self.root/'app-staging';staging.mkdir();(staging/'keep').write_bytes(b'unknown existing')
        (self.root/'.update-staging.json').write_bytes(b'{"owner":"someone-else"}')
        before=self.tree();result=self.attempt()
        self.assert_record('failed','recovery_failed')
        self.assertEqual(result['requested'],[])
        self.assertEqual(self.tree(),before)
        self.assertEqual((staging/'keep').read_bytes(),b'unknown existing')
        self.assertEqual((self.root/'.update-staging.json').read_bytes(),b'{"owner":"someone-else"}')
        self.assertTrue(result['launchable'])

    def test_power_cut_while_a_marker_is_written_never_leaves_a_partial_marker(self):
        """AW-01 (⑬): only a temporary file can be cut short; the next run removes it and the update goes ahead."""
        for command,name,canonical,version in (('installcrashmarker','.update-staging.json',self.STAGING_MARKER,'2.0.0'),
                                                ('installcrashjournal','.update-transaction.json',self.JOURNAL,'3.0.0')):
            with self.subTest(marker=name):
                before=self.tree();desc,raw=self.package('app',version)
                self.crash_install(command,desc,raw)
                self.assertFalse((self.root/name).exists(),'the final name only ever appears complete')
                temporaries=list(self.root.glob(name+'.*.tmp'))
                self.assertEqual(len(temporaries),1)
                self.assertEqual(temporaries[0].read_bytes(),canonical)
                self.assertEqual(self.tree(),before)
                self.map={};self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
                result=self.attempt()
                self.assert_record('updated_app',None,version)
                self.assertTrue(result['changed'])
                self.assertEqual(list(self.root.glob('.update-*')),[])
                self.assertFalse((self.root/'app-staging').exists())

    def test_failed_recovery_with_an_unverifiable_app_is_not_launchable(self):
        """AW-18: TryUpdate tells the launcher not to open an app a failed recovery could not verify."""
        (self.app/'backend/data/a.json').write_bytes(b'corrupt old snapshot')
        desc,raw=self.package();self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        result=self.attempt('tryfail')
        self.assert_record('failed','recovery_failed')
        self.assertFalse(result['launchable'])

    def test_interrupted_update_without_a_verifiable_app_is_not_launchable(self):
        for damage in ('data','executable'):
            with self.subTest(damage=damage):
                if damage=='data':(self.app/'backend/data/a.json').write_bytes(b'corrupt interrupted app')
                else:
                    (self.app/'backend/data/a.json').write_bytes(b'old-data');(self.app/'ba_planner_v7.exe').unlink()
                self.journal_in_progress()
                result=self.attempt()
                self.assert_record('failed','recovery_failed')
                self.assertEqual(result['requested'],[])
                self.assertFalse(result['launchable'])
                self.assertTrue((self.root/'.update-transaction.json').is_file())

    def skip_launch(self):
        return json.loads(self.run_harness('skiplaunch',self.root))['launchable']

    def test_launch_that_leaves_the_update_alone_still_refuses_an_unverifiable_app(self):
        """AW-18 (⑭, 감사 반례): '그래도 열기'로 업데이트를 건너뛰어도, 복구가 검증하지 못해 막았던 앱은 열지 않는다."""
        (self.app/'backend/data/a.json').write_bytes(b'corrupt old snapshot')
        desc,raw=self.package();self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        self.assertFalse(self.attempt('tryfail')['launchable'])
        self.assertTrue(self.app.joinpath('ba_planner_v7.exe').is_file(),'the executable is still there')
        self.assertFalse(self.skip_launch())
        self.assertFalse(self.skip_launch(),'the next launch is refused the same way')

    def test_launch_that_leaves_an_interrupted_update_alone_checks_the_app(self):
        for damage in ('data','executable','none'):
            with self.subTest(damage=damage):
                (self.app/'backend/data/a.json').write_bytes(b'corrupt interrupted app' if damage=='data' else b'old-data')
                exe=self.app/'ba_planner_v7.exe'
                if damage=='executable':exe.unlink()
                elif not exe.is_file():exe.write_bytes(b'launcher fixture exe')
                self.journal_in_progress()
                self.assertEqual(self.skip_launch(),damage=='none')
                self.assertTrue((self.root/'.update-transaction.json').is_file(),'the check moves nothing')
                (self.root/'.update-transaction.json').unlink()

    def test_launch_that_leaves_the_update_alone_is_ordinary_without_an_interrupted_update(self):
        """Nothing interrupted: the same as the ordinary launch (which does not re-verify app/ either)."""
        self.assertTrue(self.skip_launch())
        (self.app/'backend/data/a.json').write_bytes(b'changed without any update')
        self.assertTrue(self.skip_launch())
        self.assertEqual(list(self.root.glob('.update-*')),[])

    def test_program_checks_the_app_also_when_it_leaves_the_update_alone(self):
        import re
        source=(ROOT/'frontend/windows/release_launcher/Program.cs').read_text(encoding='utf-8')
        compact=re.sub(r'\s+','',source)
        self.assertIn('boollaunchable=checkUpdates?UpdateWithProgress(rootDirectory,Path.Combine(userRoot,"update"),'
                      '!String.IsNullOrEmpty(userOverride)):DistributionUpdater.LaunchableWithoutUpdate(rootDirectory);'
                      'if(!launchable)',compact)

    def test_ordinary_outcomes_stay_launchable(self):
        self.assertTrue(self.attempt()['launchable'])
        desc,raw=self.package();self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        self.a_day_later()
        self.assertTrue(self.attempt()['launchable'])
        self.assert_record('updated_app',None,'2.0.0')
        blocked=json.loads(self.run_harness('progresstext','checking','0','0'))['blocked']
        self.assertIn('열지 않았습니다',blocked);self.assertIn('새 폴더에 모두 풀고',blocked)

    def test_recovery_keeps_the_previous_app_when_the_new_executable_is_missing(self):
        """AW-26: a valid data snapshot alone no longer lets recovery delete a good previous app."""
        before=self.tree();shutil.copytree(self.app,self.root/'app-previous')
        (self.app/'ba_planner_v7.exe').unlink()
        self.journal_in_progress()
        result=self.attempt()
        self.assert_record('rolled_back','verification_failed','1.0.0')
        self.assertEqual(self.tree(),before)
        self.assertEqual(result['requested'],[])
        self.assertFalse((self.root/'app-previous').exists())
        rejected=list(self.root.glob('app-rejected-*'));self.assertEqual(len(rejected),1)
        self.assertFalse((rejected[0]/'ba_planner_v7.exe').exists())
        self.assertTrue(result['launchable'])

    def test_same_named_process_whose_path_is_denied_is_unknown_not_this_install(self):
        """AW-49: the launcher no longer reads a refused path as 'this app is already open'."""
        exe=str(self.app/'ba_planner_v7.exe');other=str(self.root/'elsewhere'/'ba_planner_v7.exe')
        for processes,state in [([],'None'),([other],'None'),(['exited'],'None'),(['exited',other],'None'),
                                ([exe],'Same'),([exe.upper()],'Same'),(['denied',exe],'Same'),
                                (['denied'],'Unknown'),([other,'denied'],'Unknown'),(['exited','denied'],'Unknown')]:
            with self.subTest(processes=processes):
                self.assertEqual(json.loads(self.run_harness('running',exe,*processes))['state'],state)
        message=json.loads(self.run_harness('running',exe))['message']
        self.assertIn('위치를 확인할 수 없습니다',message);self.assertIn('업데이트를 확인하지 않습니다',message)

    def link_in_install_folder(self):
        import _winapi
        target=self.root/'unrelated-target';target.mkdir()
        link=self.root/'unrelated-link'
        _winapi.CreateJunction(str(target),str(link))
        self.addCleanup(lambda: os.rmdir(link) if os.path.lexists(link) else None)

    def test_checks_off_or_no_channel_ignore_unrelated_links_and_keep_the_last_result(self):
        """AW-19: the install folder is not scanned before the launcher knows it will check."""
        self.link_in_install_folder()
        previous=self.preferences/'last-result.json';previous.write_bytes(b'previous')
        (self.preferences/'auto_update_disabled.flag').touch()
        result=self.attempt()
        self.assertEqual(previous.read_bytes(),b'previous');self.assertEqual(result['requested'],[])
        self.assertTrue(result['launchable'])
        (self.preferences/'auto_update_disabled.flag').unlink();(self.root/'update-channel.json').unlink()
        self.attempt();self.assertEqual(previous.read_bytes(),b'previous')

    def test_recovery_failure_while_checks_are_off_keeps_the_last_result(self):
        """AW-19: no attempted check, no new failure record; a verified rollback is still recorded (contract)."""
        previous=self.preferences/'last-result.json';previous.write_bytes(b'previous')
        (self.preferences/'auto_update_disabled.flag').touch()
        (self.root/'.update-staging.json').write_bytes(b'{"owner":"someone-else"}')
        result=self.attempt()
        self.assertEqual(previous.read_bytes(),b'previous');self.assertEqual(result['requested'],[])
        self.assertTrue(result['launchable'])
        (self.root/'.update-staging.json').unlink()
        before=self.tree();self.app.rename(self.root/'app-previous');self.journal_in_progress()
        self.attempt()
        self.assertEqual(self.tree(),before)
        self.assert_record('rolled_back','install_failed','1.0.0')

    def test_update_reports_each_phase_for_the_progress_window(self):
        """AW-50: the launcher's window can say whether it checks, downloads or installs."""
        desc,raw=self.package();self.serve(self.channel['latestAppUrl'],encode(desc));self.serve(desc['zipUrl'],raw)
        self.assertEqual(self.attempt()['phases'],['checking','downloading','installing'])
        self.assertEqual(self.attempt()['phases'],['checking'],'same app version; the data feed is offline')
        (self.preferences/'auto_update_disabled.flag').touch()
        self.assertEqual(self.attempt()['phases'],[])
        (self.preferences/'auto_update_disabled.flag').unlink()
        newer,payload=self.package('app','3.0.0')
        self.crash_install('installcrash',newer,payload)
        self.map={};self.serve(self.channel['latestAppUrl'],encode(newer));self.serve(newer['zipUrl'],payload)
        self.a_day_later()
        self.assertEqual(self.attempt()['phases'],['recovering','checking','downloading','installing'])

    def test_progress_window_text(self):
        def text(phase,received=0,total=0):
            return json.loads(self.run_harness('progresstext',phase,str(received),str(total)))['text']
        self.assertIn('업데이트를 내려받고 있습니다... 12.1 / 82.0 MB',text('downloading',12*1048576+104858,82*1048576))
        self.assertIn('업데이트를 내려받고 있습니다... 3.0 MB',text('downloading',3*1048576,-1))
        for phase,words in (('checking','확인하고'),('installing','설치하고'),('recovering','마무리하고')):
            with self.subTest(phase=phase):
                self.assertIn(words,text(phase));self.assertIn('창을 닫지 말고',text(phase))

    def test_user_folder_inside_app_or_given_as_a_relative_path_is_refused(self):
        """AW-56: an app update replaces app/ as a whole; the launcher refuses such a user folder before starting."""
        root=str(self.root);default=str(self.root/'localappdata'/'BA Planner'/'v7')
        def problem(user='-',storage='-',effective=None):
            effective=effective or (user if user!='-' else default)
            return json.loads(self.run_harness('userroot',root,effective,user,storage))['problem']
        for user in (str(self.app/'user'),str(self.app),str(self.root/'APP'/'x'),str(self.root/'app-previous'/'x'),
                     str(self.root/'app-staging'),str(self.root/'app-rejected-0123'/'x'),str(self.app)+'\\.\\u',
                     str(self.root/'userdata'/'..'/'app'/'u')):
            with self.subTest(inside=user):
                self.assertIn('앱 폴더 안을 가리킵니다',problem(user))
        for user in ('userdata','.\\userdata','..\\elsewhere','C:userdata','\\userdata','~\\BA'):
            with self.subTest(relative=user):
                self.assertIn('전체 경로가 아닙니다',problem(user))
        self.assertIn('BA_PLANNER_STORAGE_ROOT',problem(storage=str(self.app/'repository')))
        self.assertIn('전체 경로가 아닙니다',problem(storage='repository'))
        self.assertIn('사용자 폴더',problem(effective=str(self.app/'v7')))
        for user in ('-',str(self.root/'userdata'),root,str(self.root.parent/'outside'),str(self.root/'application')):
            with self.subTest(allowed=user):
                self.assertIsNone(problem(user))

    @unittest.skipUnless(os.name=='nt','the distribution is a Windows install')
    def test_launcher_judges_the_shared_location_cases_like_the_backend(self):
        """⑮ AW-56: every case of fixtures/user_data_location/cases-v1.json (shared with the backend's
        test_user_data_location_aw56) gets the same verdict from the launcher, judged by actual location:
        junctions into app, a junction to the install root, a junctioned account store, \\\\?\\ paths, letter case, `..`."""
        from test_user_data_location_aw56 import CASES,build_layout,environ_for
        install,outside=build_layout(self.root/'aw56')
        for case in CASES['cases']:
            env=environ_for(case,install,outside)
            user=env.get('BA_PLANNER_USER_DIR','-');storage=env.get('BA_PLANNER_STORAGE_ROOT','-')
            # The default user folder is <LOCALAPPDATA>\BA Planner\v7, as the backend picks it.
            effective=user if user!='-' else env['LOCALAPPDATA']+'\\BA Planner\\v7'
            with self.subTest(case=case['name']):
                problem=json.loads(self.run_harness('userroot',install,effective,user,storage))['problem']
                self.assertEqual('allowed' if problem is None else 'refused',case['expected'],problem)

    def test_a_folder_reached_through_a_junction_names_its_actual_location(self):
        """⑮ AW-56: the message shows the path as written and where it actually leads."""
        if os.name!='nt':self.skipTest('junctions are a Windows feature')
        import _winapi
        (self.app/'inner').mkdir();outside=self.root.parent/(self.root.name+'-outside');outside.mkdir()
        self.addCleanup(shutil.rmtree,outside,True)
        _winapi.CreateJunction(str(self.app/'inner'),str(outside/'into-app'))
        given=str(outside/'into-app'/'user')
        problem=json.loads(self.run_harness('userroot',self.root,given,given,'-'))['problem']
        self.assertIn('앱 폴더 안을 가리킵니다',problem)
        # The final path may spell letter case differently from tempfile's path.
        self.assertIn(given.lower(),problem.lower())
        self.assertIn(('실제 위치: '+str(self.app/'inner'/'user')).lower(),problem.lower())


    # CM 12-04 14:00 · EV risks 1 · 8 · 105 — the launcher cannot be changed by an update after 1.0.
    def test_network_request_enables_tls12_and_default_proxy_credentials(self):
        """EV 1: TLS 1.2 is on whatever the PC's .NET defaults are; risks 105: a signed-in proxy gets the user's
        default credentials. Nothing is sent."""
        result=json.loads(self.run_harness('request','https://test.invalid/latest-app.json'))
        self.assertEqual(result,{'tls12':True,'proxyDefaultCredentials':True,'timeout':15000,
            'readWriteTimeout':15000,'userAgent':'BA-Planner-v7-Launcher/1.1.0'})

    def write_result(self,outcome,hours_ago,reason=None):
        from datetime import datetime,timedelta,timezone
        at=(datetime.now(timezone.utc)-timedelta(hours=hours_ago)).strftime('%Y-%m-%dT%H:%M:%SZ')
        raw=encode({'schemaVersion':1,'checkedAtUtc':at,'outcome':outcome,'reason':reason})
        (self.preferences/'last-result.json').write_bytes(raw)
        return raw

    def test_a_recent_failure_quiets_automatic_checks_for_a_day_but_not_a_manual_check(self):
        """EV 8: a failed check is not repeated on every launch for 24 hours; the failure stays the last result."""
        app=self.channel['latestAppUrl']
        for reason in ('download_failed','verification_failed','install_failed','channel_invalid'):
            with self.subTest(reason=reason):
                raw=self.write_result('failed',1,reason)
                self.assertEqual(self.attempt(),{'changed':False,'requested':[],'launchable':True,'phases':[]})
                self.assertEqual((self.preferences/'last-result.json').read_bytes(),raw)
        # A manual check from the settings page runs at once and is used up.
        (self.preferences/'check_now.flag').touch()
        self.assertEqual(self.attempt()['requested'],[app])
        self.assertFalse((self.preferences/'check_now.flag').exists())
        self.assert_record('failed','download_failed')
        # Older than a day, dated in the future (clock moved back) or not a failure: the automatic check runs.
        for outcome,hours,reason in (('failed',25,'download_failed'),('failed',-1,'download_failed'),
                                     ('up_to_date',1,None),('rolled_back',1,'install_failed')):
            with self.subTest(outcome=outcome,hours=hours):
                self.write_result(outcome,hours,reason)
                self.assertEqual(self.attempt()['requested'],[app])
                self.assert_record('failed','download_failed')
        for broken in (b'', b'not json', encode({'outcome':'failed','checkedAtUtc':'yesterday'})):
            with self.subTest(broken=broken):
                (self.preferences/'last-result.json').write_bytes(broken)
                self.assertEqual(self.attempt()['requested'],[app])

    def test_the_quiet_day_still_finishes_an_interrupted_update(self):
        """EV 8: the skip covers only the network check; recovery of app/ runs on every launch."""
        self.write_result('failed',1,'download_failed')
        (self.root/'.update-transaction.json').write_bytes(b'{}')
        self.assertEqual(self.attempt()['requested'],[])
        self.assert_record('failed','recovery_failed')

    def test_an_unwritable_install_folder_fails_before_the_payload_download(self):
        """EV 8: Program Files and the like — the ZIP is not downloaded only to fail at the first write."""
        if os.name!='nt':self.skipTest('Windows folder permissions')
        user=subprocess.run(['whoami','/user','/fo','csv','/nh'],capture_output=True,text=True,check=True).stdout
        sid=user.strip().split(',')[-1].strip('"')
        deny=['icacls',str(self.root),'/deny',f'*{sid}:(WD,AD)']
        subprocess.run(deny,capture_output=True,check=True)
        self.addCleanup(subprocess.run,['icacls',str(self.root),'/remove:d',f'*{sid}'],capture_output=True)
        before=self.tree()
        desc,raw=self.package()
        self.serve(self.channel['latestAppUrl'],encode(desc))
        self.serve(desc['zipUrl'],raw)
        self.assertEqual(self.attempt(),{'changed':False,'requested':[self.channel['latestAppUrl']],
            'launchable':True,'phases':['checking']})
        self.assert_record('failed','install_failed')
        self.assertEqual(self.tree(),before)
        subprocess.run(['icacls',str(self.root),'/remove:d',f'*{sid}'],capture_output=True,check=True)
        self.assertEqual([p.name for p in self.root.iterdir() if p.name.startswith('.write-check-')],[])


if __name__=='__main__':
    unittest.main(verbosity=2)
