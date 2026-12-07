from contextlib import nullcontext
from copy import deepcopy
from io import BytesIO
import base64
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from jsonschema import Draft202012Validator, ValidationError
from core.scanner_input_diagnostics import capture_input_failure, input_failure
from core.scanner_session import ScannerError, ScannerSessionService, ScanBatchResult
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scan_context import ScanContext
from core.scan_report import session_summary, export_session
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from tests.test_scanner_fallback_f1 import NativeUser
from tests.test_scanner_session import FakeRepository

ROOT=Path(__file__).resolve().parents[2]

class Guard:
    def step(self, *_args, **_kwargs): return nullcontext()
    def stop(self): pass

class User(NativeUser):
    def __init__(self):
        super().__init__()
        self.roots={1:1,2:2,3:3,4:1}
        self.pids={1:111,2:111,3:222,4:111}
        self.classes={1:'UnityWndClass',2:'#32770',3:'PRIVATE_WINDOW_CLASS',4:'UnityWndClass'}
    def GetAncestor(self, hwnd, _flag): return self.roots.get(hwnd,0)
    def GetWindowThreadProcessId(self, hwnd, pid):
        pid._obj.value=self.pids.get(hwnd,0); return 5
    def GetClassNameW(self, hwnd, buffer, _size):
        buffer.value=self.classes.get(hwnd,'PRIVATE_UNKNOWN');return len(buffer.value)

class NativeInputDiagnosticsTests(unittest.TestCase):
    def setUp(self):
        patcher=patch('core.windows_scanner_adapter.UserInputGuard',Guard)
        patcher.start();self.addCleanup(patcher.stop)
        self.u=User();self.adapter=WindowsCaptureInputAdapter(isolate_capture=False)
        self.addCleanup(self.adapter.close)
        self.adapter._libraries=lambda:(self.u,None)
        self.target={'target_id':'hwnd:1'}

    def failure(self, action):
        with self.assertRaises(ScannerError) as caught: action()
        value=caught.exception.details['input_failure']
        self.assertEqual(value,input_failure(value))
        self.assertEqual([],self.u.sent);self.assertEqual([],self.u.posts)
        self.assertNotIn('PRIVATE',json.dumps(value))
        return caught.exception.code,value

    def test_same_process_overlay_still_blocks_and_is_distinct_from_focus_loss(self):
        self.u.hit=2
        code,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
        self.assertEqual('input_focus_changed',code)
        self.assertEqual(('click','occlusion','unity'),(d['action'],d['stage'],d['target_class']))
        self.assertEqual({'same_process':True,'same_root':False,'window_class':'dialog'},d['hit'])
        self.assertTrue(d['foreground']['same_root'])

    def test_missing_hit_window_still_blocks_before_input(self):
        for hit in (None, 0):
            with self.subTest(hit=hit):
                self.u.hit=hit
                code,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
                self.assertEqual('input_focus_changed',code)
                self.assertEqual('occlusion',d['stage'])
                self.assertIsNone(d['hit'])

    def test_child_of_target_is_still_accepted(self):
        self.u.hit=4
        self.adapter.click(self.target,.5,.5)
        self.assertEqual(1,len(self.u.sent))
        self.assertNotIn('_scanner_input_failure',self.target)

    def test_read_only_scan_context_needs_no_mutable_target_side_channel(self):
        self.target=ScanContext.of(self.target)
        self.u.hit=2
        _,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
        self.assertEqual('occlusion',d['stage'])
        self.assertIsNone(self.adapter._input_failure_state.value)

    def test_failure_snapshot_precedes_foreground_restore(self):
        self.target['student_scan_mode']='full'
        self.u.foreground=2
        self.u.activate=True;self.u.restore=True
        self.u.after_cursor=lambda:setattr(self.u,'foreground',3)
        code,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
        self.assertEqual('input_focus_changed',code)
        self.assertEqual('focus',d['stage'])
        self.assertEqual({'same_process':False,'same_root':False,'window_class':'other'},d['foreground'])
        self.assertEqual(2,self.u.foreground)

    def test_restore_error_keeps_original_observation_and_next_input_clears_it(self):
        self.target['student_scan_mode']='full';self.u.hit=2
        def failed_restore(*_): raise ScannerError('input_restore_failed','fixture')
        self.adapter._restore_foreground=failed_restore
        code,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
        self.assertEqual('input_restore_failed',code);self.assertEqual('occlusion',d['stage'])
        self.target.pop('student_scan_mode');self.u.hit=1
        self.adapter.click(self.target,.5,.5)
        self.assertNotIn('_scanner_input_failure',self.target)

    def test_foreground_activation_failure_uses_the_sample_that_made_it_fail(self):
        self.target['student_scan_mode']='full';self.u.foreground=3;self.u.activate=False
        code,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
        self.assertEqual('focus',d['stage']);self.assertFalse(d['foreground']['same_process'])
        self.assertEqual('other',d['foreground']['window_class'])

    def test_click_movement_keeps_geometry_code_and_adds_stage(self):
        calls=0
        original=self.u.ClientToScreen
        def move(hwnd, point):
            nonlocal calls
            calls+=1;result=original(hwnd,point)
            if calls>1: point._obj.x+=1
            return result
        self.u.ClientToScreen=move
        code,d=self.failure(lambda:self.adapter.click(self.target,.5,.5))
        self.assertEqual('input_geometry_changed',code);self.assertEqual('geometry',d['stage'])

    def test_key_scroll_and_both_drag_stops_capture_their_action_without_sending(self):
        self.adapter._foreground=lambda *_:True
        self.u.foreground=3
        actions=[('key',lambda:self.adapter.press_key(self.target,'left')),
                 ('scroll',lambda:self.adapter.scroll(self.target,120)),
                 ('drag',lambda:self.adapter.drag_scroll(self.target,(.3,.3),(.6,.6))),
                 ('drag',lambda:self.adapter.drag_path(self.target,[(.3,.3),(.6,.6)],.01))]
        for action,call in actions:
            with self.subTest(action=action):
                _,d=self.failure(call)
                self.assertEqual(action,d['action']);self.assertEqual('focus',d['stage'])

    def test_unavailable_metadata_is_unknown_not_an_invented_relationship(self):
        d=capture_input_failure(SimpleNamespace(),1,action='click',stage='focus',foreground=2)
        self.assertEqual('unknown',d['target_class'])
        self.assertEqual({'same_process':None,'same_root':None,'window_class':'unknown'},d['foreground'])


class InputDiagnosticsTransportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.schema=Draft202012Validator(json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes()))
        cls.d=capture_input_failure(User(),1,action='click',stage='occlusion',foreground=1,hit=2,hit_root=2)

    def service(self, *, opted=True, batch=True, details=None, kind='student'):
        details={'input_failure':deepcopy(self.d)} if details is None else details
        error=ScannerError('input_focus_changed','input target lost focus',details=details)
        def matcher(*_):
            if batch: return ScanBatchResult([], 'failed', error)
            raise error
        s=ScannerSessionService(target_provider=lambda:[{'target_id':'fixture','status':'ready'}],
            student_matcher=matcher,inventory_matcher=matcher,repository=FakeRepository(),
            asset_status=lambda:{'ready':True})
        self.addCleanup(s.close)
        start=s.start(kind,'fixture',include_diagnostics=opted)
        s.wait(start['session_id'])
        return s,start

    def test_batch_and_thrown_errors_reach_terminal_snapshot_and_summary(self):
        for batch in (False,True):
            for kind in ('student','inventory'):
                with self.subTest(batch=batch,kind=kind):
                    s,start=self.service(batch=batch,kind=kind)
                    snap=s.snapshot(start['session_id'],start['generation'],include_diagnostics=True)
                    self.assertEqual(self.d,snap['input_failure'])
                    terminal=snap['events'][-1]
                    self.schema.validate(terminal)
                    self.assertEqual(self.d,terminal['payload']['input_failure'])
                    self.schema.validate({'protocol':1,'id':'snapshot','type':'response',
                        'method':'scanner.session.snapshot','payload':snap})
                    summary=session_summary(s,start['session_id'],start['generation'],include_diagnostics=True)
                    self.assertEqual(self.d,summary['diagnostics']['input_failure'])
                    self.schema.validate({'protocol':1,'id':'summary','type':'response',
                        'method':'scanner.report.summary','payload':summary})

    def test_legacy_fields_unchanged_but_later_opt_in_reads_the_retained_failure(self):
        s,start=self.service(opted=False)
        snap=s.snapshot(start['session_id'],start['generation'])
        self.assertNotIn('input_failure',snap)
        self.assertNotIn('input_failure',snap['events'][-1]['payload'])
        self.assertNotIn('diagnostics',session_summary(s,start['session_id'],start['generation']))
        self.assertEqual(self.d,s.snapshot(start['session_id'],start['generation'],include_diagnostics=True)['input_failure'])

    def test_malformed_or_private_internal_metadata_is_dropped_not_exported(self):
        for bad in ({**self.d,'hwnd':1234},{**self.d,'action':'PRIVATE_PATH'},
                    {**self.d,'foreground':{**self.d['foreground'],'window_class':'PRIVATE_CLASS'}},
                    {**self.d,'hit':{**self.d['hit'],'same_process':1}}):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError): input_failure(bad)
                s,start=self.service(details={'input_failure':bad,'private':'PRIVATE_PATH'})
                snap=s.snapshot(start['session_id'],start['generation'],include_diagnostics=True)
                self.assertNotIn('input_failure',snap)
                self.assertNotIn('PRIVATE',json.dumps(snap))
                forged=deepcopy(snap['events'][-1]);forged['payload']['input_failure']=bad
                with self.assertRaises(ValidationError): self.schema.validate(forged)

    def test_export_zip_keeps_failure_and_cannot_accept_client_replacement(self):
        s,start=self.service(opted=False)
        context={k:None for k in ('app_version','data_version_id','asset_version','window_size','dpi','scan_profile')}
        context['scanner_diagnostics']={'readiness':None}
        result=export_session(s,start['session_id'],start['generation'],candidate_ids=[],
            include_images=False,note='',context=context)
        with zipfile.ZipFile(BytesIO(base64.b64decode(result['zip_base64']))) as z:
            self.assertIsNone(z.testzip())
            doc=json.loads(z.read('diagnostic.json'))
            self.assertEqual(self.d,doc['scanner_diagnostics']['input_failure'])
            self.assertEqual(self.d,doc['summary']['diagnostics']['input_failure'])
            self.assertNotIn('PRIVATE',json.dumps(doc))
        forged=deepcopy(context);forged['scanner_diagnostics']['input_failure']=self.d
        with self.assertRaises(ScannerError):
            export_session(s,start['session_id'],start['generation'],candidate_ids=[],
                include_images=False,note='',context=forged)
