from copy import deepcopy
from pathlib import Path
from threading import Event
from types import SimpleNamespace
import base64
import json
import tempfile
import unittest
from unittest.mock import patch
import zipfile
from io import BytesIO

from PIL import Image
from jsonschema import Draft202012Validator

from core.repository_store import JsonRepository, RepositoryError
from core.scanner_session import ScannerSessionService, ScannerError, ScanBatchResult
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.student_scan_resilience import StudentScanResilience, unidentified_candidate
from core.student_scan_review import candidate_payload
from core.scan_report_context import packaged_context
from core.scan_report import export_session
from core.windows_scanner_adapter import WindowsCaptureInputAdapter

ROOT = Path(__file__).resolve().parents[2]
STUDENT = {'version': 1, 'student_id': 'shiroko', 'values': {'level': 90}}


class X2ScanPersistenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.repo = JsonRepository(Path(self.temp.name))
        self.pid = self.repo.create_profile('Synthetic new PC', 'new-pc')['profile']['profile_id']

    def service(self, rows, outcome='completed'):
        service = ScannerSessionService(target_provider=lambda: [{'target_id':'fixture','status':'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(rows), outcome),
            inventory_matcher=lambda *_: [], repository=self.repo, asset_status=lambda:{'ready':True})
        self.addCleanup(service.close)
        start=service.start('student','fixture',self.pid)
        service.wait(start['session_id'])
        return service,start,service.snapshot(start['session_id'],start['generation'])['candidates']

    def request(self, start, item, revision, key):
        return {**{k:start[k] for k in ('session_id','generation')},'candidate_id':item['candidate_id'],
                'candidate_revision':item['revision'],'profile_id':self.pid,
                'expected_repository_revision':revision,'idempotency_key':key}

    def test_failed_and_cancelled_sessions_keep_valid_individual_students_applicable(self):
        for outcome in ('failed','cancelled'):
            with self.subTest(outcome=outcome):
                s,start,items=self.service([{'payload':STUDENT,'evidence':[]}],outcome)
                rev=self.repo.get_state(self.pid)['revision']
                result=s.commit(**self.request(start,items[0],rev,outcome))
                self.assertEqual(rev+1,result['revision'])
                self.assertEqual('shiroko',self.repo.get_state(self.pid)['students'][0]['student_id'])

    def test_pending_then_normal_then_restart_approval_atomically_removes_pending(self):
        rows=[{'payload':STUDENT,'review_required':True,'evidence':[]},
              {'payload':{**STUDENT,'student_id':'akane'},'evidence':[]}]
        s,start,items=self.service(rows,'failed')
        request=self.request(start,items[0],0,'defer')
        result=s.defer_student(**request)
        self.assertEqual('pending_review',result['disposition'])
        self.assertEqual([],self.repo.get_state(self.pid)['students'])
        self.assertEqual(result,s.defer_student(**request))
        self.assertEqual(0,self.repo.get_history_summary([self.pid])['profiles'][0]['total_event_count'])
        normal=s.commit(**self.request(start,items[1],1,'normal'))
        self.assertEqual(2,normal['revision'])
        # New repository and service instances prove restart persistence, not an in-memory cache.
        self.repo=JsonRepository(Path(self.temp.name))
        restored,_,_=self.service([])
        pending=restored.pending_students(self.pid);item=pending['snapshot']['candidates'][0]
        self.assertTrue(item['review_required']);self.assertFalse(item['approved'])
        session=pending['session']
        reviewed=restored.review(session['session_id'],session['generation'],item['candidate_id'],
            item['revision'],item['payload'],approve=True,reason='explicit user confirmation')
        applied=restored.commit(**self.request(session,reviewed,2,'apply-reviewed'))
        self.assertEqual(3,applied['revision'])
        self.assertEqual([],self.repo.get_student_scan_review(self.pid)['candidates'])
        self.assertEqual({'shiroko','akane'},{r['student_id'] for r in self.repo.get_state(self.pid)['students']})

    def test_unknown_identity_is_pending_only_and_never_current(self):
        raw=unidentified_candidate(ScannerError('identity_unconfirmed','fixture'))
        s,start,items=self.service([raw])
        self.assertIsNone(items[0]['payload']['student_id'])
        with self.assertRaises(ScannerError):
            s.commit(**self.request(start,items[0],0,'not-approved'))
        with self.assertRaises(ScannerError):
            s.review(start['session_id'],start['generation'],items[0]['candidate_id'],1,
                     items[0]['payload'],approve=True,reason='cannot approve unknown')
        s.defer_student(**self.request(start,items[0],0,'save-unknown'))
        self.assertEqual([],self.repo.get_state(self.pid)['students'])
        self.assertIsNone(self.repo.get_student_scan_review(self.pid)['candidates'][0]['payload']['student_id'])
        with self.assertRaises(ValueError):candidate_payload({**raw['payload'],'values':{'level':90}})

    def test_defer_revision_conflict_and_real_write_failure_preserve_candidates(self):
        s,start,items=self.service([{'payload':STUDENT,'review_required':True,'evidence':[]}])
        request=self.request(start,items[0],1,'stale')
        with self.assertRaises(RepositoryError) as conflict:s.defer_student(**request)
        self.assertEqual('revision_conflict',conflict.exception.code)
        def fault(stage):
            if stage=='before_write':raise OSError('synthetic disk failure')
        self.repo._fault=fault
        request=self.request(start,items[0],0,'retry')
        with self.assertRaises(RepositoryError) as failure:s.defer_student(**request)
        self.assertEqual('persistence_failed',failure.exception.code)
        self.assertEqual(1,len(s.snapshot(start['session_id'],start['generation'])['candidates']))
        self.repo._fault=lambda _:None
        self.assertEqual(1,s.defer_student(**request)['revision'])
        self.assertEqual(1,len(self.repo.get_student_scan_review(self.pid)['candidates']))

    def test_protocol_requests_and_success_responses_match_schema(self):
        schema=Draft202012Validator(json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes()))
        s,start,items=self.service([{'payload':STUDENT,'review_required':True,'evidence':[]}])
        protocol=ScannerProtocolV1(s)
        for method,payload in [('scanner.candidate.defer',self.request(start,items[0],0,'wire')),
                               ('scanner.review.pending',{'profile_id':self.pid})]:
            request={'protocol':1,'id':'x2','type':'request','method':method,'payload':payload}
            schema.validate(request);response=protocol.handle(request)
            self.assertNotIn('error',response['payload']);schema.validate(response)

    def test_failed_pending_promotion_preserves_pending_and_current_until_retry(self):
        s,start,items=self.service([{'payload':STUDENT,'review_required':True,'evidence':[]}])
        s.defer_student(**self.request(start,items[0],0,'hold'))
        item=s.review(start['session_id'],start['generation'],items[0]['candidate_id'],1,
                      STUDENT,approve=True,reason='explicit review')
        def fault(stage):
            if stage=='before_write':raise OSError('synthetic disk failure')
        self.repo._fault=fault
        request=self.request(start,item,1,'promote')
        with self.assertRaises(RepositoryError):s.commit(**request)
        self.assertEqual([],self.repo.get_state(self.pid)['students'])
        self.assertEqual(1,len(self.repo.get_student_scan_review(self.pid)['candidates']))
        self.repo._fault=lambda _:None
        self.assertEqual(2,s.commit(**request)['revision'])
        self.assertEqual([],self.repo.get_student_scan_review(self.pid)['candidates'])

    def test_write_error_is_actionable_and_does_not_expose_exception_path(self):
        s,start,items=self.service([{'payload':STUDENT,'review_required':True,'evidence':[]}])
        with patch.object(self.repo,'save_student_scan_review',side_effect=RepositoryError(
                'persistence_failed','atomic repository write failed',retryable=True,
                details={'stage':'SECRET_USER_PATH'})):
            response=ScannerProtocolV1(s).handle({'id':'error','method':'scanner.candidate.defer',
                'payload':self.request(start,items[0],0,'fault')})
        error=response['payload']['error']
        self.assertEqual('persistence_failed',error['code']);self.assertIn('쓰기 권한',error['message'])
        self.assertNotIn('SECRET_USER_PATH',json.dumps(error));self.assertTrue(error['details']['retryable'])

    def test_restored_pending_cannot_be_applied_to_another_profile(self):
        s,start,items=self.service([{'payload':STUDENT,'review_required':True,'evidence':[]}])
        s.defer_student(**self.request(start,items[0],0,'hold'))
        pending=s.pending_students(self.pid);session=pending['session'];item=pending['snapshot']['candidates'][0]
        item=s.review(session['session_id'],session['generation'],item['candidate_id'],item['revision'],
                      item['payload'],approve=True,reason='explicit review')
        other=self.repo.create_profile('Other synthetic account','other')['profile']['profile_id']
        request={**self.request(session,item,0,'wrong-profile'),'profile_id':other}
        with self.assertRaises(ScannerError) as caught:s.commit(**request)
        self.assertEqual('profile_mismatch',caught.exception.code)
        self.assertEqual([],self.repo.get_state(other)['students'])
        self.assertEqual(1,len(self.repo.get_student_scan_review(self.pid)['candidates']))

    def test_full_review_queue_returns_reason_without_losing_saved_or_new_candidates(self):
        # A5 (MMC 12-10): the fillers are distinct unconfirmed students, which no rule drops before the 1000-row cap.
        rows=[{'candidate_id':f'pending-{i}','revision':1,
               'payload':{'version':1,'student_id':f'synthetic_filler_{i}','values':{},'provenance':{}},
               'evidence':[],'audit':[]} for i in range(1000)]
        self.repo._catalog_mutation(self.pid,0,'seed-full-review','synthetic-test-queue',
            lambda _c,p:p.update(student_scan_review={'version':1,'candidates':rows}))
        s,start,items=self.service([{'payload':STUDENT,'review_required':True,'evidence':[]}])
        response=ScannerProtocolV1(s).handle({'id':'full','method':'scanner.candidate.defer',
            'payload':self.request(start,items[0],1,'new-row')})
        self.assertEqual('review_queue_full',response['payload']['error']['code'])
        self.assertIn('검토',response['payload']['error']['message'])
        self.assertEqual(1,self.repo.get_state(self.pid)['revision'])
        self.assertEqual(1000,len(self.repo.get_student_scan_review(self.pid)['candidates']))
        self.assertEqual(1,len(s.snapshot(start['session_id'],start['generation'])['candidates']))


class X2IdentityIsolationTests(unittest.TestCase):
    def matcher(self, error):
        class Base:
            def _scan_with_forms(_self,*_):raise error
        class Adapter(StudentScanResilience,Base):pass
        return Adapter()

    def test_identity_failure_yields_review_and_next_student_is_still_readable(self):
        class Base:
            count=0
            def _scan_with_forms(self,*_):
                self.count+=1
                if self.count==1:raise ScannerError('identity_unconfirmed','fixture')
                return [{'payload':STUDENT,'evidence':[]}]
        class Adapter(StudentScanResilience,Base):pass
        m=Adapter();rows=[];progress=lambda *_:None;cancel=Event()
        first=m._scan_full_student({},cancel,progress,rows,set())
        rows.extend(first[1]);second=m._scan_full_student({},cancel,progress,rows,{first[0]})
        self.assertIsNone(rows[0]['payload']['student_id']);self.assertEqual('shiroko',second[0])
        self.assertEqual('shiroko',second[1][0]['payload']['student_id'])

    def test_nonidentity_errors_and_cancellation_remain_fail_stop(self):
        for code in ('capture_failed','input_restore_failed','cancelled'):
            with self.subTest(code=code),self.assertRaises(ScannerError):
                self.matcher(ScannerError(code,'fixture'))._scan_with_forms({},Event(),lambda *_:None)
        cancel=Event();cancel.set()
        with self.assertRaises(ScannerError):
            self.matcher(ScannerError('identity_unconfirmed','fixture'))._scan_with_forms({},cancel,lambda *_:None)

    def test_eight_consecutive_unknowns_end_collection_without_more_capture(self):
        m=self.matcher(AssertionError('must not capture'))
        rows=[unidentified_candidate(ScannerError('identity_unconfirmed','fixture')) for _ in range(8)]
        self.assertIsNone(m._scan_full_student({},Event(),lambda *_:None,rows,set()))


class X2FocusAndReportTests(unittest.TestCase):
    def capture(self, failure=False, user_changed=False, cancelled=False):
        u=SimpleNamespace(foreground=9)
        u.GetForegroundWindow=lambda:u.foreground
        u.SetForegroundWindow=lambda hwnd:setattr(u,'foreground',hwnd)
        adapter=WindowsCaptureInputAdapter(isolate_capture=False)
        adapter._libraries=lambda:(u,None)
        target={'target_id':'hwnd:1','student_scan_mode':'full','_scanner_cancel':Event()}
        def frame(*_,**__):
            u.foreground=7 if user_changed else 1
            if cancelled:target['_scanner_cancel'].set()
            if failure:raise ScannerError('capture_failed','fixture')
            return Image.new('RGB',(2,2))
        adapter._capture_frame=frame
        return adapter,u,target

    def test_focus_restored_after_success_failure_and_cancellation(self):
        for failure,cancelled in ((False,False),(True,False),(False,True)):
            with self.subTest(failure=failure,cancelled=cancelled):
                adapter,u,target=self.capture(failure=failure,cancelled=cancelled)
                if failure:
                    with self.assertRaises(ScannerError):adapter.capture(target)
                else:adapter.capture(target).close()
                self.assertEqual(9,u.foreground)

    def test_capture_does_not_steal_focus_back_from_user_selected_window(self):
        adapter,u,target=self.capture(user_changed=True)
        adapter.capture(target).close();self.assertEqual(7,u.foreground)

    def test_packaged_versions_and_measured_dpi_fill_null_report_context(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);backend=root/'app/backend';backend.mkdir(parents=True)
            (root/'release-manifest.json').write_text(json.dumps({'schemaVersion':1,'releaseType':'app',
                'appVersion':'7.0.0-alpha.1.1','dataVersionId':'jp-1.73.0'}))
            versions=packaged_context(backend)
            self.assertEqual('7.0.0-alpha.1.1',versions['app_version'])
            service=ScannerSessionService(target_provider=lambda:[{'target_id':'fixture','status':'ready'}],
                student_matcher=lambda *_:[],inventory_matcher=lambda *_:[],repository=None,
                asset_status=lambda:{'ready':True},report_context=lambda _:{'dpi':144})
            self.addCleanup(service.close);start=service.start('student','fixture');service.wait(start['session_id'])
            context={k:None for k in ('app_version','data_version_id','asset_version','window_size','dpi','scan_profile')}
            with patch('core.scan_report_context.packaged_context',return_value=versions):
                exported=export_session(service,start['session_id'],start['generation'],[],False,'',context)
            with zipfile.ZipFile(BytesIO(base64.b64decode(exported['zip_base64']))) as z:
                reported=json.loads(z.read('diagnostic.json'))['context']
            self.assertEqual(144,reported['dpi']);self.assertEqual('jp-1.73.0',reported['data_version_id'])
            self.assertEqual('7.0.0-alpha.1.1',reported['app_version'])
