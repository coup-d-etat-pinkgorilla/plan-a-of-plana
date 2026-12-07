from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from io import BytesIO
import base64
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from jsonschema import Draft202012Validator
from core import weapon_panel_diagnostics as wpd
from core.cooperative_input import SectionStopped
from core.recognition_diagnostics import RecognitionTrace, WEAPON, OBSERVATIONS, validate
from core.scan_context import ScanContext
from core.scan_report import export_session, replay_zip, session_summary
from core.scanner_session import ScannerError
from core.student_panel_recovery import StudentPanelRecovery, read_panel_fields
from test_student_panel_f2 import FakeRecognizer, FastEvent, ScriptedUI, observation, TARGET
import test_recognition_diagnostics as diagnostic_tests
from test_recognition_diagnostics import CONTEXT
from tests.test_scanner_input_diagnostics import User, Guard
from core.windows_scanner_adapter import WindowsCaptureInputAdapter

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = json.loads((ROOT/'contracts/fixtures/scanner_weapon_panel_wpd1_v1.json').read_bytes())
WEAPON_BASE = FIXTURE['valid'][0]['weapon']


class WPD1Tests(unittest.TestCase):
    def trace(self):
        trace = RecognitionTrace(1)
        trace.begin()
        trace.current['weapon'] = deepcopy(WEAPON_BASE)
        return trace

    def scenario(self, states, *, traced=True, reader=None, trace=None):
        trace = (trace or self.trace()) if traced else None
        target = ScanContext.of(TARGET).replace(recognition_trace=trace)
        ui = ScriptedUI(states)
        recognizer = FakeRecognizer()
        recognizer.scores = {k:(-.2 if k == 'skill' else .1) for k in wpd.STATES[:-1]}
        machine = StudentPanelRecovery(ui, None, recognizer=recognizer)
        self.addCleanup(machine.close)
        menu = SimpleNamespace(recovery=machine, close=machine.restore,
            capture=lambda t,c:machine.open(t,c,'weapon',dict(x1=.7,x2=.8,y1=.5,y2=.6)))
        reader = reader or (lambda frame:{'weapon_star':observation(4)})
        error = None
        result = None
        with patch('core.student_panel_recovery.Event', FastEvent):
            try:
                result = read_panel_fields(menu,'weapon',target,FastEvent(),{},('weapon_star',),reader)
            except Exception as exc:
                error = exc
        for frame in ui.frames:
            with self.assertRaises(ValueError): frame.getpixel((0,0))
        if trace:
            validate(trace.current['weapon'], WEAPON)
        return ui, trace, result, error

    def events(self, trace):
        return trace.current['weapon']['panel_trace']['events']

    def test_success_and_disabled_actions_results_equal(self):
        on = self.scenario(['basic','weapon','basic'])
        with patch.object(wpd, '_foreground', side_effect=AssertionError('must not observe')) as native:
            off = self.scenario(['basic','weapon','basic'],traced=False)
        native.assert_not_called()
        self.assertEqual(on[0].actions, off[0].actions)
        self.assertEqual(on[2:],off[2:])
        self.assertIsNone(on[3])
        events = self.events(on[1])
        self.assertEqual({'open','read','restore'}, {r['phase'] for r in events})
        self.assertEqual(3, sum(r['stage']=='capture' for r in events))
        self.assertEqual(-.2,next(r['scores']['skill'] for r in events if r['scores']))
        self.assertEqual(1,sum(r['stage']=='open_input' for r in events))
        self.assertTrue(all(r['foreground'] is None for r in events))

    def test_unconfirmed_root_kept_before_safe_restore(self):
        ui,trace,result,error = self.scenario(['basic']*6)
        self.assertIsNone(error)
        self.assertEqual('partial',result['weapon_panel'].status)
        self.assertEqual(1,len(ui.actions))
        errors = [r['error']['code'] for r in self.events(trace) if r['error']]
        self.assertEqual(['panel_unconfirmed','panel_open_failed'],errors)
        self.assertFalse(trace.current['weapon']['detail_opened'])
        self.assertEqual('basic',trace.current['weapon']['restore'])

    def test_capture_failures_are_bounded_and_root_retained(self):
        failure = ScannerError('capture_timeout','PRIVATE_UID')
        ui,trace,result,error = self.scenario(['basic']+[failure]*4+['basic'])
        self.assertIsNone(error)
        self.assertEqual(4,sum(r['stage']=='capture' and r['error'] is not None for r in self.events(trace)))
        self.assertNotIn('PRIVATE',json.dumps(self.events(trace)))
        self.assertEqual(1,len(ui.actions))

    def test_read_error_is_captured_before_wrapper_and_restored(self):
        def fail(frame): raise ValueError('PRIVATE_PATH')
        _,trace,result,error = self.scenario(['basic','weapon','basic'],reader=fail)
        self.assertIsNone(error)
        self.assertEqual('partial',result['weapon_panel'].status)
        read = next(r for r in self.events(trace) if r['stage']=='detail_read')
        self.assertEqual({'kind':'value','code':'unknown'},read['error'])
        self.assertEqual('basic',trace.current['weapon']['restore'])

    def test_classification_exception_does_not_reuse_old_scores(self):
        with patch.object(FakeRecognizer,'classify',side_effect=ValueError('PRIVATE')):
            ui,trace,_,error=self.scenario(['basic'])
        self.assertIsInstance(error,ValueError)
        row=next(r for r in self.events(trace) if r['stage']=='menu_check')
        self.assertIsNone(row['scores'])
        self.assertIsNone(row['thresholds'])
        self.assertIsNone(row['state'])
        self.assertEqual([],ui.actions)

    def test_recapture_and_restore_escape_are_observed(self):
        trace=self.trace()
        target=ScanContext.of(TARGET).replace(recognition_trace=trace)
        ui=ScriptedUI(['basic','weapon','weapon','unknown','basic'])
        machine=StudentPanelRecovery(ui,None,recognizer=FakeRecognizer())
        self.addCleanup(machine.close)
        menu=SimpleNamespace(recovery=machine,close=machine.restore,
            capture=lambda t,c:machine.open(t,c,'weapon',dict(x1=.7,x2=.8,y1=.5,y2=.6)),
            recapture=lambda t,c:machine.recapture(t,c,'weapon'))
        reads=iter([{'weapon_star':observation(None)},{'weapon_star':observation(4)}])
        with patch('core.student_panel_recovery.Event',FastEvent):
            result=read_panel_fields(menu,'weapon',target,FastEvent(),{},('weapon_star',),lambda f:next(reads),attempts=2)
        self.assertEqual(4,result['weapon_star'].value)
        self.assertEqual(('key','escape'),ui.actions[-1])
        rows=self.events(trace)
        self.assertEqual(2,sum(r['stage']=='detail_read' for r in rows))
        self.assertEqual(1,sum(r['phase']=='read' and r['stage']=='capture' for r in rows))
        self.assertEqual(1,sum(r['stage']=='restore_input' for r in rows))

    def test_restore_failure_retains_original_and_controls_unchanged(self):
        on = self.scenario(['basic']+['weapon']*8)
        off = self.scenario(['basic']+['weapon']*8,traced=False)
        self.assertEqual(on[0].actions,off[0].actions)
        self.assertEqual(on[3].code,off[3].code)
        self.assertEqual('panel_restore_failed',on[3].code)
        self.assertEqual('panel_restore_failed',self.events(on[1])[-1]['error']['code'])

    def test_section_stop_propagates_same_instance_without_extra_input(self):
        stop = SectionStopped('input_detected','interrupted')
        ui,trace,result,error = self.scenario(['basic',stop])
        self.assertIs(stop,error)
        self.assertEqual(1,len(ui.actions))
        self.assertTrue(any(r['error']=={'kind':'control','code':'section_stopped'} for r in self.events(trace)))

    def test_identity_change_keeps_specific_root(self):
        _,trace,_,error = self.scenario(['basic','weapon','other-student'])
        self.assertEqual('panel_restore_failed',error.code)
        self.assertTrue(any(r['error']=={'kind':'scanner','code':'panel_student_changed'} for r in self.events(trace)))

    def test_observer_failure_never_replaces_result_or_exception(self):
        with patch.object(wpd, '_foreground', side_effect=RuntimeError('PRIVATE')):
            _,trace,result,error = self.scenario(['basic','weapon','basic'])
        self.assertIsNone(error)
        self.assertEqual(4,result['weapon_star'].value)
        self.assertTrue(all(r['foreground'] is None for r in self.events(trace)))

    def test_bound_release_and_thread_isolation(self):
        def worker(count):
            trace = self.trace()
            target = ScanContext.of({}).replace(recognition_trace=trace)
            with wpd.collecting(target,'weapon'):
                for _ in range(count):
                    with wpd.event('capture',None,target): pass
            return trace
        with ThreadPoolExecutor(max_workers=2) as pool:
            traces = list(pool.map(worker,[70,3]))
        self.assertEqual([64,3],[len(self.events(t)) for t in traces])
        self.assertTrue(traces[0].current['weapon']['panel_trace']['truncated'])
        self.assertIsNone(wpd.ACTIVE.get())
        trace=traces[1]
        with wpd.collecting(ScanContext.of({}).replace(recognition_trace=trace),'weapon'):
            trace.release()
            with wpd.event('capture',None,{}): pass
        self.assertTrue(trace.expired)

    def test_fixture_runtime_strict_schema_and_privacy(self):
        schema = json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        self.assertEqual(OBSERVATIONS,schema['$defs']['recognitionObservations'])
        validator = Draft202012Validator(WEAPON)
        for case in FIXTURE['valid']:
            with self.subTest(case['name']):
                validate(case['weapon'],WEAPON)
                validator.validate(case['weapon'])
        for case in FIXTURE['invalid']:
            with self.subTest(case['name']), self.assertRaises(ValueError):
                validate(case['weapon'],WEAPON)
        for value in (float('nan'),float('inf'),-.01,1.01,True):
            weapon=deepcopy(FIXTURE['valid'][-1]['weapon'])
            weapon['panel_trace']['events'][0]['thresholds']['title.score']=value
            with self.subTest(value=value),self.assertRaises(ValueError):validate(weapon,WEAPON)

    def test_report_roundtrip_and_opt_out_member_bytes(self):
        helper = diagnostic_tests.RecognitionDiagnosticsTests()
        self.addCleanup(helper.doCleanups)
        service=helper.service()
        trace=self.scenario(['basic']*6)[1]
        service._sessions['s'].recognition_trace=trace
        summary=session_summary(service,'s',1,include_diagnostics=True)
        response,raw,diagnostic=helper.export(service,False)
        self.assertEqual(0,response['images_included'])
        self.assertTrue(replay_zip(raw)['same'])
        self.assertEqual(summary['diagnostics']['recognition_observations'],diagnostic['scanner_diagnostics']['recognition_observations'])
        context={k:v for k,v in CONTEXT.items() if k!='scanner_diagnostics'}
        def members():
            report=export_session(service,'s',1,[],False,'',context)
            with zipfile.ZipFile(BytesIO(base64.b64decode(report['zip_base64']))) as archive:
                return {name:archive.read(name) for name in archive.namelist()}
        before=members()
        del trace.current['weapon']['panel_trace']
        self.assertEqual(before,members())

    def test_native_attempts_capture_failed_send_and_post_without_extra_input(self):
        with patch('core.windows_scanner_adapter.UserInputGuard',Guard):
            adapter=WindowsCaptureInputAdapter(isolate_capture=False)
        self.addCleanup(adapter.close)
        user=User();user.foreground=1;user.inserted=0
        adapter._libraries=lambda:(user,None)
        adapter._planner_identity=SimpleNamespace(matches=lambda pid:pid==222)
        trace=self.trace();target=ScanContext.of({'target_id':'hwnd:1'}).replace(recognition_trace=trace)
        with wpd.collecting(target,'weapon'),wpd.event('open_input',adapter,target):
            adapter.click(target,.5,.5)
        row=self.events(trace)[0]
        self.assertEqual(['send_input','post_message'],row['methods'])
        self.assertEqual('game',row['foreground'])
        self.assertEqual('returned',row['outcome'])
        self.assertNotIn('hwnd',json.dumps(row))

    def test_foreground_closed_owner_and_unavailable(self):
        user=User()
        port=SimpleNamespace(_io_libraries=lambda:(user,None),_hwnd=lambda target:1,
                             _planner_identity=SimpleNamespace(matches=lambda pid:pid==222))
        user.classes[3]='FLUTTER_RUNNER_WIN32_WINDOW'
        for hwnd,expected in ((0,'none'),(1,'game'),(3,'planner')):
            user.foreground=hwnd
            self.assertEqual(expected,wpd._foreground(port,{}))
        port._planner_identity=SimpleNamespace(matches=lambda pid:False)
        self.assertEqual('other',wpd._foreground(port,{}))
