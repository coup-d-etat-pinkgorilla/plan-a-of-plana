from copy import deepcopy
from io import BytesIO
import base64,json
from pathlib import Path
from types import MethodType
import unittest,zipfile
from unittest.mock import Mock
from jsonschema import Draft202012Validator,ValidationError

from core.scanner_diagnostics import readiness,request_diagnostics,summary_termination,termination
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScannerError,ScannerSessionService,ScanBatchResult
from core.scan_report import export_session,replay_zip,session_summary
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from test_scanner_session import FakeRepository

ROOT=Path(__file__).resolve().parents[2]
CONTEXT={'app_version':'7.0.0-alpha.1.2','data_version_id':None,'asset_version':None,
         'window_size':None,'dpi':96,'scan_profile':'full'}


def row(sid):
    return {'payload':{'version':1,'student_id':sid,'values':{},'provenance':{}},
            'evidence':[],'review_required':sid is None}


def ready(state='not_ready'):
    return {'state':state,'ready':False,'missing_count':14,'corrupt_count':0,
            'missing_names':[],'corrupt_names':[],'error_code':None}


class FastEvent:
    def is_set(self):return False
    def wait(self,_seconds):return False


class VisitDiagnosticsTests(unittest.TestCase):
    def replay(self,sequence):
        matcher=object.__new__(WeaponUnlockStudentMatcher)
        matcher._check_portrait_source = None
        class Input:
            def press_key(self,*_args):return True
            def click(self,*_args):pass
        matcher.capture=Input();iterator=iter(sequence)
        def scan(_self,*_args):
            try:value=next(iterator)
            except StopIteration:raise ScannerError('capture_failed','script ended')
            if isinstance(value,Exception):raise value
            return [row(value)]
        matcher._scan_current=MethodType(scan,matcher)
        return matcher({'student_scan_mode':'full'},FastEvent(),lambda *_args:None)

    def test_mid_ring_revisit_keeps_original_index_and_counts_forms_as_one_visit(self):
        result=self.replay(['mika','aris','nagisa','aris','ako_dress','mika'])
        self.assertTrue(result.coverage_complete)
        self.assertEqual('full_complete',result.termination['reason'])
        self.assertEqual(4,result.termination['processed_students'])
        self.assertEqual(4,result.termination['collected_candidates'])
        self.assertEqual(('mika',1),(result.termination['last_student_id'],result.termination['last_student_index']))
        self.assertIsNone(result.termination['total_students'])

    def test_eight_unidentified_review_rows_have_an_explicit_partial_reason(self):
        result=self.replay([ScannerError('identity_unconfirmed','uncertain')]*8)
        self.assertEqual('completed',result.outcome)
        self.assertFalse(result.coverage_complete)
        self.assertEqual('identity_review_limit',result.termination['reason'])
        self.assertEqual(8,result.termination['processed_students'])
        self.assertEqual(8,result.termination['last_student_index'])
        self.assertIsNone(result.termination['last_student_id'])

    def test_capture_failure_does_not_claim_the_previous_student_was_the_failed_frame(self):
        result=self.replay(['mika','aris',ScannerError('capture_failed','PRIVATE_PATH')])
        self.assertEqual('failed',result.outcome)
        self.assertEqual('failed',result.termination['reason'])
        self.assertIsNone(result.termination['last_student_id'])
        self.assertIsNone(result.termination['last_student_index'])
        self.assertEqual(2,result.termination['processed_students'])
        self.assertNotIn('PRIVATE_PATH',json.dumps(result.termination))

    def test_navigation_failure_is_not_complete(self):
        result=self.replay(['aris']*5)
        self.assertEqual('navigation_unconfirmed',result.termination['reason'])
        self.assertFalse(result.termination['coverage_complete'])

    def test_form_failure_handoff_retains_completed_current_rows_once(self):
        matcher=object.__new__(WeaponUnlockStudentMatcher)
        matcher._check_portrait_source = None
        class Input:
            def press_key(self,*_a):return True
            def click(self,*_a):pass
        matcher.capture=Input()
        error=ScannerError('form_restore_failed','not restored')
        error.completed_candidates=[row('hoshino_battle'),row('hoshino_battle#2')]
        def fail(*_args):raise error
        matcher._scan_with_forms=fail
        result=matcher({'student_scan_mode':'full'},FastEvent(),lambda *_a:None)
        self.assertEqual(2,len(result.candidates))
        self.assertEqual(1,result.termination['processed_students'])
        self.assertEqual(2,result.termination['collected_candidates'])
        self.assertEqual('failed',result.termination['reason'])


class WireAndReportDiagnosticsTests(unittest.TestCase):
    def test_malformed_diagnostic_enum_values_return_payload_errors(self):
        for field,value in [('state',[]),('error_code',{})]:
            with self.subTest(field=field),self.assertRaises(ScannerError) as caught:
                readiness({**ready(),field:value})
            self.assertEqual('invalid_payload',caught.exception.code)
        with self.assertRaises(ScannerError) as caught:
            termination({**summary_termination([]), 'reason':[]})
        self.assertEqual('invalid_payload',caught.exception.code)

    @classmethod
    def setUpClass(cls):
        cls.validator=Draft202012Validator(json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes()))

    def service(self,*,include=False,outcome='completed',coverage=False,report_context=None,batch=None):
        events=[];batch=batch or ScanBatchResult([row('mika'),row('aris')],outcome,coverage_complete=coverage)
        service=ScannerSessionService(target_provider=lambda:[{'target_id':'fixture','title':'fixture','status':'ready','dpi':120}],
            student_matcher=lambda *_a:deepcopy(batch),inventory_matcher=lambda *_a:[],repository=FakeRepository(),
            asset_status=lambda:{'ready':True,'missing':[],'corrupt':[]},event_sink=events.append,
            report_context=report_context or (lambda _target:{'dpi':144}))
        self.addCleanup(service.close)
        start=service.start('student','fixture',student_scan_mode='full',include_diagnostics=include)
        service.wait(start['session_id'])
        return service,start,events

    def test_legacy_terminal_and_snapshot_keep_their_exact_field_sets(self):
        service,start,events=self.service()
        end=events[-1]['payload']
        self.assertEqual({'session_id','generation','sequence','scan_kind','event_kind','outcome'},set(end))
        self.assertNotIn('termination',service.snapshot(start['session_id'],start['generation']))

    def test_opt_in_terminal_and_snapshot_validate_and_show_partial_completed(self):
        service,start,events=self.service(include=True)
        end=events[-1]['payload'];self.validator.validate(events[-1])
        self.assertEqual('completed',end['outcome'])
        self.assertEqual('unknown',end['termination']['reason'])
        self.assertFalse(end['termination']['coverage_complete'])
        snap=service.snapshot(start['session_id'],start['generation'],include_diagnostics=True)
        self.assertEqual(end['termination'],snap['termination'])
        response={'protocol':1,'type':'response','id':'snapshot','method':'scanner.session.snapshot','payload':snap}
        self.validator.validate(response)

    def test_full_complete_has_a_positive_coverage_signal(self):
        _service,_start,events=self.service(include=True,coverage=True)
        self.assertTrue(events[-1]['payload']['termination']['coverage_complete'])
        self.assertEqual('full_complete',events[-1]['payload']['termination']['reason'])

    def test_real_bounded_identity_stop_publishes_all_eight_review_candidates_and_partial_end(self):
        batch=VisitDiagnosticsTests().replay([ScannerError('identity_unconfirmed','uncertain')]*8)
        service,start,events=self.service(include=True,batch=batch)
        snapshot=service.snapshot(start['session_id'],start['generation'],include_diagnostics=True)
        self.assertEqual(8,len(snapshot['candidates']))
        self.assertEqual('completed',events[-1]['payload']['outcome'])
        self.assertEqual('identity_review_limit',events[-1]['payload']['termination']['reason'])
        self.assertFalse(events[-1]['payload']['termination']['coverage_complete'])
        self.validator.validate(events[-1])

    def test_new_request_shapes_validate_without_changing_the_legacy_shapes(self):
        for method,payload in [
            ('scanner.session.start',{'scan_kind':'student','target_id':'fixture','student_scan_mode':'full','include_diagnostics':True}),
            ('scanner.session.snapshot',{'session_id':'s','generation':1,'include_diagnostics':True}),
            ('scanner.report.summary',{'session_id':'s','generation':1,'include_diagnostics':True})]:
            request={'protocol':1,'type':'request','id':'r','method':method,'payload':payload}
            self.validator.validate(request)
            legacy=deepcopy(request);legacy['payload'].pop('include_diagnostics');self.validator.validate(legacy)
            request['payload']['include_diagnostics']=1
            with self.assertRaises(ValidationError):self.validator.validate(request)

    def test_summary_diagnostics_are_opt_in_and_dpi_is_measured(self):
        service,start,_events=self.service()
        legacy=session_summary(service,start['session_id'],start['generation'])
        self.assertNotIn('diagnostics',legacy)
        current=session_summary(service,start['session_id'],start['generation'],include_diagnostics=True)
        self.assertEqual(144,current['diagnostics']['dpi'])
        self.assertIsNone(current['diagnostics']['readiness'])
        self.assertEqual({**legacy,'diagnostics':current['diagnostics']},current)

    def test_missing_measurement_uses_only_the_retained_measured_target_value(self):
        service,start,_events=self.service(report_context=lambda _target:{})
        current=session_summary(service,start['session_id'],start['generation'],include_diagnostics=True)
        self.assertEqual(120,current['diagnostics']['dpi'])
        with service._lock:service._session(start['session_id'],start['generation']).target.pop('dpi')
        current=session_summary(service,start['session_id'],start['generation'],include_diagnostics=True)
        self.assertIsNone(current['diagnostics']['dpi'])

    def test_new_report_response_and_zip_carry_the_same_safe_readiness_and_server_end(self):
        service,start,_events=self.service()
        snap=service.snapshot(start['session_id'],start['generation'])
        ids=[r['candidate_id'] for r in snap['candidates']]
        context={**CONTEXT,'scanner_diagnostics':{'readiness':ready()}}
        result=export_session(service,start['session_id'],start['generation'],ids,False,'',context)
        with zipfile.ZipFile(BytesIO(base64.b64decode(result['zip_base64']))) as z:diagnostic=json.loads(z.read('diagnostic.json'))
        self.assertEqual(result['summary']['diagnostics'],diagnostic['scanner_diagnostics'])
        self.assertEqual(ready(),diagnostic['scanner_diagnostics']['readiness'])
        self.assertEqual(144,diagnostic['scanner_diagnostics']['dpi'])
        self.assertEqual('unknown',diagnostic['scanner_diagnostics']['termination']['reason'])
        self.assertTrue(replay_zip(base64.b64decode(result['zip_base64']))['same'])
        self.validator.validate({'protocol':1,'type':'response','id':'export','method':'scanner.report.export','payload':result})

    def test_old_context_does_not_change_legacy_zip_or_summary_shape(self):
        service,start,_events=self.service()
        ids=[r['candidate_id'] for r in service.snapshot(start['session_id'],start['generation'])['candidates']]
        result=export_session(service,start['session_id'],start['generation'],ids,False,'',CONTEXT)
        self.assertNotIn('diagnostics',result['summary'])
        with zipfile.ZipFile(BytesIO(base64.b64decode(result['zip_base64']))) as z:
            diagnostic=json.loads(z.read('diagnostic.json'))
        self.assertNotIn('scanner_diagnostics',diagnostic)

    def test_protocol_opt_ins_are_exact_booleans_and_unknown_fields_are_rejected(self):
        service,start,_events=self.service()
        protocol=ScannerProtocolV1(service)
        for method in ('scanner.session.snapshot','scanner.report.summary'):
            for flag in (0,1,None,'true'):
                payload={k:start[k] for k in ('session_id','generation')};payload['include_diagnostics']=flag
                result=protocol.handle({'protocol':1,'type':'request','id':'bad','method':method,'payload':payload})
                self.assertEqual('invalid_payload',result['payload']['error']['code'])


class DiagnosticsPrivacyTests(unittest.TestCase):
    def test_unicode_names_require_a_known_catalog_basename(self):
        value=ready();value.update(missing_count=1,missing_names=['스크린샷 2026-08-23.png'])
        self.assertEqual(value,readiness(value,allowed_asset_names=set(value['missing_names'])))
        with self.assertRaises(ScannerError):readiness(value,allowed_asset_names=set())

    def test_arbitrary_names_paths_controls_bad_counts_and_error_text_are_rejected(self):
        bad=[]
        for name in ('C:\\Users\\private\\a.png','../a.png','https://example/a.png','private_name.png','a\n.png'):
            item=ready();item['missing_names']=[name];bad.append(item)
        for count in (-1,True,1.5):
            item=ready();item['missing_count']=count;bad.append(item)
        item=ready();item['error_code']='PRIVATE_MESSAGE';bad.append(item)
        item=ready();item['ready']=None;bad.append(item)
        for value in bad:
            with self.subTest(value=value),self.assertRaises(ScannerError):readiness(value,allowed_asset_names={'known.png'})

    def test_unknown_or_failed_readiness_never_manufactures_counts(self):
        value={'state':'request_failed','ready':None,'missing_count':None,'corrupt_count':None,
               'missing_names':[],'corrupt_names':[],'error_code':'request_timeout'}
        self.assertEqual(value,readiness(value))
        value['missing_count']=0
        with self.assertRaises(ScannerError):readiness(value)

    def test_report_client_cannot_supply_or_replace_the_backend_termination(self):
        with self.assertRaises(ScannerError):request_diagnostics({'readiness':None,'termination':{}})

    def test_termination_rejects_private_id_unknown_version_and_false_complete(self):
        baseline=summary_termination([row('mika')],mode='full',coverage=True)
        for field,value in [('last_student_id','PRIVATE_ACCOUNT'),('version',2),('processed_students',True),
                            ('last_student_index',0),('reason','unknown')]:
            item={**baseline,field:value}
            with self.subTest(field=field),self.assertRaises(ScannerError):termination(item)

    def test_restored_review_has_no_new_scan_coverage(self):
        result=summary_termination([row('mika')],mode='full',coverage=True,restored=True)
        self.assertEqual('restored_review',result['reason']);self.assertIsNone(result['coverage_complete'])
        self.assertIsNone(result['last_student_index'])


if __name__=='__main__':unittest.main()
