import copy
import json
import os
from pathlib import Path
import sys
import tempfile
from threading import Event
import time
import unittest
from unittest.mock import Mock

from jsonschema import Draft202012Validator
from core.user_state_startup import MigrationStartupProtocol
from startup_migration_fixture import StartupPeer

ROOT=Path(__file__).resolve().parents[2]
SCHEMA=json.loads((ROOT/'contracts/startup-user-data-v1.schema.json').read_bytes())

def request(method='repository.profile.list',index='startup'):
    return {'protocol':1,'id':index,'type':'request','method':method,'payload':{}}


class ResponsiveStartupTests(unittest.TestCase):
    def test_all_domains_return_safe_progress_without_constructing_or_writing_repository(self):
        release=Event();entered=Event();factory=Mock()
        def migrate(*,progress,cancelled):
            progress({'phase':'copying','completed_files':1,'total_files':5,'completed_bytes':20,'total_bytes':100})
            entered.set()
            while not release.wait(.01):
                if cancelled():return
        protocol=MigrationStartupProtocol(factory,migrate,initial_wait=0)
        try:
            self.assertTrue(entered.wait(2))
            for method in ('repository.profile.list','scanner.target.list','planning.student.get',
                           'assets.prepare.status','practice.session.current','unknown.method'):
                response=protocol.handle(request(method))
                Draft202012Validator(SCHEMA).validate(response)
                error=response['payload']['error']
                self.assertEqual(error['code'],'user_data_migrating')
                self.assertTrue(error['retryable'])
                self.assertEqual(error['details']['completed_files'],1)
                self.assertEqual(error['details']['total_bytes'],100)
            self.assertIsNone(protocol.handle({'protocol':1,'payload':{}}))
            factory.assert_not_called()
        finally:protocol.close()

    def test_completion_switches_to_same_process_app_and_binds_events_once(self):
        release=Event();app=Mock();app.handle.return_value={'normal':True};factory=Mock(return_value=app)
        def migrate(*,progress,**_):
            progress({'phase':'checking','completed_files':1,'total_files':None,'completed_bytes':10,'total_bytes':None})
            release.wait(2)
        protocol=MigrationStartupProtocol(factory,migrate,initial_wait=0)
        sink=Mock();protocol.bind_event_sink(sink)
        self.assertEqual(protocol.handle(request())['payload']['error']['code'],'user_data_migrating')
        release.set();self.assertTrue(protocol._done.wait(2))
        self.assertEqual(protocol.handle(request()),{'normal':True})
        self.assertEqual(protocol.handle(request()),{'normal':True})
        factory.assert_called_once_with();app.bind_event_sink.assert_called_once_with(sink)
        protocol.close();protocol.close();app.close.assert_called_once_with()

    def test_failure_remains_global_and_never_exposes_exception_paths_or_builds_app(self):
        def fail(**_):raise PermissionError('PRIVATE_ACCOUNT_AND_FILENAME')
        factory=Mock();protocol=MigrationStartupProtocol(factory,fail)
        try:
            self.assertTrue(protocol._done.wait(2))
            response=protocol.handle(request())
            Draft202012Validator(SCHEMA).validate(response)
            self.assertEqual(response['payload']['error']['code'],'user_data_migration_failed')
            self.assertEqual(response['payload']['error']['details']['reason'],'user_data_io_error')
            self.assertNotIn('PRIVATE_ACCOUNT',json.dumps(response))
            factory.assert_not_called()
        finally:protocol.close()

    def test_close_cancels_worker_before_application_can_be_created(self):
        ended=Event()
        def wait(*,cancelled,**_):
            while not cancelled():time.sleep(.005)
            ended.set()
        factory=Mock();protocol=MigrationStartupProtocol(factory,wait)
        protocol.close()
        self.assertTrue(ended.is_set());self.assertFalse(protocol._worker.is_alive())
        self.assertIsNone(protocol.handle(request()));factory.assert_not_called()

    def test_schema_rejects_malformed_progress_and_keeps_original_failure_shape(self):
        def fail(**_):raise PermissionError()
        protocol=MigrationStartupProtocol(Mock(),fail)
        try:
            self.assertTrue(protocol._done.wait(2));blocked=protocol.handle(request())
            Draft202012Validator(SCHEMA).validate(blocked)
            self.assertEqual(set(blocked['payload']['error']),{'code','message','details'})
        finally:protocol.close()
        good={'protocol':1,'id':'x','type':'response','method':'x','payload':{'error':{
            'code':'user_data_migrating','message':'safe','retryable':True,'details':{
                'phase':'checking','completed_files':None,'total_files':None,
                'completed_bytes':0,'total_bytes':None,'source_kept':True,'restart_required':False}}}}
        Draft202012Validator(SCHEMA).validate(good)
        for key,value in [('phase','private-path'),('completed_bytes',-1),('completed_files',True),
                          ('source_kept',False),('restart_required',True),('filename','secret')]:
            bad=copy.deepcopy(good);bad['payload']['error']['details'][key]=value
            self.assertFalse(Draft202012Validator(SCHEMA).is_valid(bad),(key,value))
        bad=copy.deepcopy(good);bad['payload']['error']['retryable']=False
        self.assertFalse(Draft202012Validator(SCHEMA).is_valid(bad))

    def test_actual_stdio_remains_responsive_past_30_seconds_then_becomes_normal_without_restart(self):
        with tempfile.TemporaryDirectory(prefix='ba-slow-migration-') as folder:
            local=Path(folder);release=local/'release-copy';root=local/'BA Planner'
            (root/'repository').mkdir(parents=True)
            (root/'repository/synthetic.bin').write_bytes(b'only synthetic state')
            code='''import pathlib,sys,time
from core import user_state_migration as migration
from core import backend_process
original=migration._copy_chunked
def slow(old,new,cancelled,on_bytes):
    while not pathlib.Path(sys.argv[1]).exists():
        migration._check_cancel(cancelled)
        time.sleep(.01)
    return original(old,new,cancelled,on_bytes)
migration._copy_chunked=slow
backend_process.main()
'''
            env={**os.environ,'LOCALAPPDATA':str(local),'BA_PLANNER_DISABLE_GAME_DISCOVERY':'1'}
            for name in ('BA_PLANNER_USER_DIR','BA_PLANNER_STORAGE_ROOT'):env.pop(name,None)
            with StartupPeer([sys.executable,'-c',code,str(release)],cwd=ROOT/'backend',env=env) as peer:
                start=time.monotonic();first=peer.send(request(),timeout=5)
                self.assertLess(time.monotonic()-start,5)
                self.assertEqual(first['payload']['error']['code'],'user_data_migrating')
                Draft202012Validator(SCHEMA).validate(first)
                pid=peer.process.pid
                # Hold a real copy beyond the frontend's original total probe limit.
                while time.monotonic()-start<30.1:
                    response=peer.send(request('assets.prepare.status','still-migrating'))
                    self.assertEqual(response['payload']['error']['code'],'user_data_migrating')
                    Draft202012Validator(SCHEMA).validate(response)
                    time.sleep(.5)
                self.assertEqual(peer.process.pid,pid);self.assertIsNone(peer.process.poll())
                self.assertFalse((root/'v7').exists())
                release.write_bytes(b'finish now')
                normal=peer.until_ready(request())
                self.assertNotIn('error',normal['payload'])
                self.assertEqual(peer.process.pid,pid)
                self.assertEqual(len(list(root.glob('.v7-migration-*'))),0)
                self.assertEqual((root/'repository/synthetic.bin').read_bytes(),b'only synthetic state')


class FreshInstallTests(unittest.TestCase):
    """f1r (CM 2026-12-04 19:25): with nothing to move, a fresh install never answers user_data_migrating."""
    EMPTY={'completed_files':0,'total_files':0,'completed_bytes':0,'total_bytes':0}

    def test_nothing_to_move_is_awaited_and_answered_normally(self):
        app=Mock();app.handle.return_value={'normal':True};factory=Mock(return_value=app)
        def migrate(*,progress,cancelled):
            progress({'phase':'checking','completed_files':0,'total_files':None,'completed_bytes':0,'total_bytes':None})
            time.sleep(.1)
            for phase in ('copying','verifying'):
                progress({'phase':phase,**self.EMPTY});time.sleep(.1)
        protocol=MigrationStartupProtocol(factory,migrate)
        try:
            self.assertEqual(protocol.handle(request()),{'normal':True})
            factory.assert_called_once_with()
        finally:protocol.close()

    def test_a_check_that_finds_nothing_past_the_bound_still_answers_progress(self):
        release=Event();entered=Event()
        def migrate(*,progress,cancelled):
            progress({'phase':'checking','completed_files':0,'total_files':None,'completed_bytes':0,'total_bytes':None})
            entered.set()
            while not release.wait(.01):
                if cancelled():return
        protocol=MigrationStartupProtocol(Mock(),migrate,initial_wait=0,nothing_found_wait=.05)
        try:
            self.assertTrue(entered.wait(2))
            start=time.monotonic();response=protocol.handle(request())
            self.assertGreaterEqual(time.monotonic()-start,.05)
            Draft202012Validator(SCHEMA).validate(response)
            details=response['payload']['error']['details']
            self.assertEqual(('user_data_migrating','checking',0),
                             (response['payload']['error']['code'],details['phase'],details['completed_files']))
        finally:release.set();protocol.close()

    def test_actual_fresh_install_answers_its_first_request_normally(self):
        with tempfile.TemporaryDirectory(prefix='ba-fresh-install-') as folder:
            local=Path(folder)
            # Publication of the empty copy is held well past the 25 ms first wait.
            code='''import time
from core import user_state_migration as migration
from core import backend_process
original=migration._publish_verified_stage
def slow(*args):
    time.sleep(.3)
    return original(*args)
migration._publish_verified_stage=slow
backend_process.main()
'''
            env={**os.environ,'LOCALAPPDATA':str(local),'BA_PLANNER_DISABLE_GAME_DISCOVERY':'1'}
            for name in ('BA_PLANNER_USER_DIR','BA_PLANNER_STORAGE_ROOT'):env.pop(name,None)
            with StartupPeer([sys.executable,'-c',code],cwd=ROOT/'backend',env=env) as peer:
                first=peer.send(request(),timeout=20)
                self.assertNotIn('error',first['payload'])
            self.assertTrue((local/'BA Planner/v7/.v7-migration.json').is_file())


if __name__=='__main__':unittest.main()
