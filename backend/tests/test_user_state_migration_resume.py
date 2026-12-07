import json
import os
from pathlib import Path
import shutil
import sys
import subprocess
import tempfile
import time
import unittest

from core import user_state_migration as migration
from startup_migration_fixture import StartupPeer

BACKEND=Path(__file__).resolve().parents[1]


class ResumeMigrationTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='ba-owned-migration-')
        self.addCleanup(self.tmp.cleanup)
        self.local=Path(self.tmp.name)
        self.root=self.local/'BA Planner';self.root.mkdir()
        for name,raw in {'repository/00-done.bin':b'first synthetic file',
                         'repository/zz-pending.bin':b'second synthetic state'*100,
                         'assets/opaque.bin':b'not a game asset'}.items():
            p=self.root/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(raw)
        self.before=migration._inventory(self.root)

    def cancelled_stage(self):
        cancel=False
        def copy(old,new):
            nonlocal cancel
            shutil.copy2(old,new);cancel=True
        with self.assertRaises(migration.MigrationCancelled):
            migration.migrate(self.root,copy_file=copy,cancelled=lambda:cancel)
        stages=list(self.root.glob('.v7-migration-*'))
        self.assertEqual(len(stages),1)
        self.assertTrue((stages[0]/migration.OWNER_FILE).is_file())
        return stages[0]

    def test_cancel_resume_skips_verified_files_and_never_allocates_another_stage(self):
        stage=self.cancelled_stage();stage_id=stage.name
        copied=[]
        def copy(old,new):copied.append(new);return shutil.copy2(old,new)
        result=migration.migrate(self.root,copy_file=copy)
        self.assertEqual(result['resumed_files'],1)
        self.assertEqual(len(copied),len(self.before)-1)
        self.assertEqual({p.parent.parent.name for p in copied}, {stage_id})
        self.assertEqual(migration._inventory(self.root/'v7'),self.before)
        self.assertEqual(migration._inventory(self.root),self.before)
        self.assertFalse(list(self.root.glob('.v7-migration-*')))

    def test_partial_expected_file_is_recopied_but_foreign_stage_is_untouched(self):
        stage=self.cancelled_stage()
        expected=next((stage/'repository').iterdir());expected.write_bytes(b'partial')
        foreign=self.root/('.v7-migration-'+'f'*32);foreign.mkdir();(foreign/'keep').write_bytes(b'unknown')
        result=migration.migrate(self.root)
        self.assertEqual(result['resumed_files'],0)
        self.assertEqual(migration._inventory(self.root/'v7'),self.before)
        self.assertEqual((foreign/'keep').read_bytes(),b'unknown')

    def test_changed_original_blocks_without_new_copy_or_deleting_owned_stage(self):
        stage=self.cancelled_stage();(self.root/'repository/00-done.bin').write_bytes(b'new original')
        with self.assertRaisesRegex(migration.UserStateMigrationError,'migration_staging_source_changed'):
            migration.migrate(self.root)
        self.assertEqual(list(self.root.glob('.v7-migration-*')),[stage])
        self.assertFalse((self.root/'v7').exists())

    def test_unknown_stage_entry_and_bad_identity_are_preserved_and_blocked(self):
        stage=self.cancelled_stage();unknown=stage/'do-not-overwrite';unknown.write_bytes(b'private')
        with self.assertRaisesRegex(migration.UserStateMigrationError,'migration_staging_unrecognised'):
            migration.migrate(self.root)
        self.assertEqual(unknown.read_bytes(),b'private')
        unknown.unlink()
        marker=stage/migration.OWNER_FILE
        record=json.loads(marker.read_bytes());record['source_identity']='0'*64
        marker.write_text(json.dumps(record),encoding='utf-8')
        with self.assertRaisesRegex(migration.UserStateMigrationError,'migration_staging_unrecognised'):
            migration.migrate(self.root)
        self.assertEqual(list(self.root.glob('.v7-migration-*')),[stage])

    def test_unknown_entry_added_during_fresh_copy_is_not_published_or_deleted(self):
        def copy(old,new):
            shutil.copy2(old,new)
            (new.parent.parent/'keep-unknown').write_bytes(b'foreign state')
        with self.assertRaisesRegex(migration.UserStateMigrationError,'migration_staging_unrecognised'):
            migration.migrate(self.root,copy_file=copy)
        stages=list(self.root.glob('.v7-migration-*'));self.assertEqual(len(stages),1)
        self.assertEqual((stages[0]/'keep-unknown').read_bytes(),b'foreign state')
        self.assertFalse((self.root/'v7').exists())
        self.assertEqual(migration._inventory(self.root),self.before)

    def test_multiple_owned_stages_fail_without_merging_or_deleting(self):
        stage=self.cancelled_stage();other=self.root/('.v7-migration-'+'a'*32)
        shutil.copytree(stage,other)
        marker=other/migration.OWNER_FILE;record=json.loads(marker.read_bytes());record['stage_id']='a'*32
        marker.write_text(json.dumps(record),encoding='utf-8')
        with self.assertRaisesRegex(migration.UserStateMigrationError,'migration_staging_conflict'):
            migration.migrate(self.root)
        self.assertEqual(set(self.root.glob('.v7-migration-*')),{stage,other})

    def test_owner_boolean_version_is_not_treated_as_schema_integer_one(self):
        stage=self.cancelled_stage();marker=stage/migration.OWNER_FILE
        record=json.loads(marker.read_bytes());record['schemaVersion']=True
        marker.write_text(json.dumps(record),encoding='utf-8')
        with self.assertRaisesRegex(migration.UserStateMigrationError,'migration_staging_unrecognised'):
            migration.migrate(self.root)
        self.assertTrue(marker.exists())

    @unittest.skipUnless(os.name=='nt','Windows junction fixture')
    def test_owned_stage_junction_is_rejected_without_touching_foreign_target(self):
        stage=self.cancelled_stage();foreign=self.local/'foreign';foreign.mkdir()
        (foreign/'keep').write_bytes(b'not migration data')
        junction=stage/'assets'
        self.assertFalse(junction.exists())
        result=subprocess.run(['cmd','/c','mklink','/J',str(junction),str(foreign)],capture_output=True)
        self.assertEqual(result.returncode,0,result.stderr)
        with self.assertRaisesRegex(migration.UserStateMigrationError,'user_data_link_not_migrated'):
            migration.migrate(self.root)
        self.assertEqual((foreign/'keep').read_bytes(),b'not migration data')
        self.assertFalse((self.root/'v7').exists())

    def test_incomplete_final_record_is_replaceable_only_with_valid_owner(self):
        stage=self.cancelled_stage();(stage/migration.RECORD_TEMP).write_bytes(b'partial record')
        migration.migrate(self.root)
        self.assertFalse((self.root/'v7'/migration.RECORD_TEMP).exists())
        self.assertEqual(migration._inventory(self.root/'v7'),self.before)

    def test_progress_contains_counts_only_and_hashes_stream_without_read_bytes(self):
        progress=[]
        from unittest.mock import patch
        original=Path.read_bytes
        def no_payload_read(path):
            self.assertNotIn(path.suffix,('.bin',))
            return original(path)
        with patch.object(Path,'read_bytes',no_payload_read):
            migration.migrate(self.root,progress=progress.append)
        self.assertEqual({r['phase'] for r in progress},{'checking','copying','verifying'})
        for r in progress:
            self.assertEqual(set(r),{'phase','completed_files','total_files','completed_bytes','total_bytes'})
            self.assertNotIn(str(self.root),json.dumps(r))
        self.assertEqual(progress[-1]['completed_bytes'],2*sum(p['bytes'] for p in self.before.values()))

    def test_actual_kill_after_partial_copy_then_restart_reuses_uuid(self):
        control=self.local/'copy-blocked'
        code='''import pathlib,time,sys
from core import user_state_migration as migration
from core import backend_process
original=migration._copy_chunked
def blocked(old,new,cancelled,on_bytes):
    if old.name=='zz-pending.bin':
        new.write_bytes(b'partial')
        pathlib.Path(sys.argv[1]).write_text(str(new.parent.parent.name))
        while True:
            migration._check_cancel(cancelled)
            time.sleep(.01)
    return original(old,new,cancelled,on_bytes)
migration._copy_chunked=blocked
backend_process.main()
'''
        env={**os.environ,'LOCALAPPDATA':str(self.local),'BA_PLANNER_DISABLE_GAME_DISCOVERY':'1'}
        for n in ('BA_PLANNER_USER_DIR','BA_PLANNER_STORAGE_ROOT'):env.pop(n,None)
        peer=StartupPeer([sys.executable,'-c',code,str(control)],cwd=BACKEND,env=env)
        try:
            deadline=time.monotonic()+5
            while not control.exists() and time.monotonic()<deadline:time.sleep(.01)
            self.assertTrue(control.exists())
            request={'protocol':1,'id':'pending','type':'request','method':'repository.profile.list','payload':{}}
            self.assertEqual(peer.send(request)['payload']['error']['code'],'user_data_migrating')
        finally:peer.close(kill=True)
        stages=list(self.root.glob('.v7-migration-*'));self.assertEqual(len(stages),1)
        self.assertEqual(stages[0].name,control.read_text())
        self.assertFalse((self.root/'v7').exists())
        with StartupPeer([sys.executable,'-m','core.backend_process'],cwd=BACKEND,env=env) as next_peer:
            request={'protocol':1,'id':'resumed','type':'request','method':'repository.profile.list','payload':{}}
            response=next_peer.until_ready(request)
            self.assertNotIn('error',response['payload'])
        self.assertEqual(migration._inventory(self.root),self.before)
        for name,pin in self.before.items():self.assertEqual(migration._pin(self.root/'v7'/name),pin)
        self.assertFalse(list(self.root.glob('.v7-migration-*')))


if __name__=='__main__':unittest.main()
