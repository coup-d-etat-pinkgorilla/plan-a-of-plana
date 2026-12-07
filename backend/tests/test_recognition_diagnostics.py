from copy import deepcopy
from io import BytesIO
from pathlib import Path
from threading import Event
from types import SimpleNamespace
from unittest.mock import Mock,patch
import base64,json,unittest,zipfile
from PIL import Image
from jsonschema import Draft202012Validator
from core.recognition_diagnostics import RecognitionTrace,REGISTERED_REGIONS,OBSERVATIONS,FAILURE,validate
from core.scanner_session import ScannerSessionService,ScannerError
from core.scan_report import export_session,replay_zip
from core.scan_context import ScanContext
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from core.student_scan_recognizer import StudentBasicRecognizer,Observation
from core.studio_numeric_bank import StudioNumericMatch

CONTEXT=dict(app_version='0.1',data_version_id=None,asset_version='v1',window_size=[1280,720],dpi=96,scan_profile='single',scanner_diagnostics={'readiness':None})

class RecognitionDiagnosticsTests(unittest.TestCase):
    def trace(self):
        trace=RecognitionTrace(1);trace.begin()
        with Image.new('RGB',(1280,720),'pink') as image:trace.capture(image,REGISTERED_REGIONS)
        return trace
    def service(self,matcher=None):
        ids=iter(['s','c','s2','c2'])
        service=ScannerSessionService(target_provider=lambda:[dict(target_id='f',title='PRIVATE_TITLE',status='ready')],
            student_matcher=matcher or (lambda *_:[]),inventory_matcher=lambda *_:[],asset_status=lambda:{'ready':True},repository=None,id_factory=lambda:next(ids))
        self.addCleanup(service.close)
        service.start('student','f');service.wait('s');return service
    def export(self,service,images=True):
        response=export_session(service,'s',1,[],images,'',CONTEXT)
        raw=base64.b64decode(response['zip_base64'])
        with zipfile.ZipFile(BytesIO(raw)) as archive:diagnostic=json.loads(archive.read('diagnostic.json'))
        return response,raw,diagnostic
    def test_no_candidate_failure_exports_attempt_not_previous_student(self):
        def matcher(target,*_):
            trace=target.recognition_trace
            trace.begin();trace.current['student_id']='hina_dress';trace.completed+=1
            trace.begin();trace.current['student_id']='himari';trace.completed+=1
            trace.begin();trace.stage('identity')
            with Image.new('RGB',(1280,720),'pink') as image:trace.capture(image,REGISTERED_REGIONS)
            error=ValueError('PRIVATE_UID PRIVATE_PATH PRIVATE_NAME');trace.fail(error);raise error
        service=self.service(matcher);response,raw,d=self.export(service)
        failure=d['scanner_diagnostics']['recognition_failure']
        self.assertEqual((3,2,None,'value','identity'),tuple(failure[k] for k in ('visit_index','completed_visits','student_id','error_kind','stage')))
        self.assertNotIn(b'PRIVATE',raw)
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            for name in archive.namelist():self.assertNotIn(b'PRIVATE',archive.read(name))
        self.assertGreater(response['images_included'],0);self.assertFalse(response['recognition_replay']);self.assertTrue(replay_zip(raw)['same'])
    def test_image_consent_false_never_decodes_or_exports(self):
        service=self.service();service._sessions['s'].recognition_trace=self.trace()
        with patch('core.scan_report._safe_png',side_effect=AssertionError('no image decoding')):
            response,raw,d=self.export(service,False);self.assertTrue(replay_zip(raw)['same'])
        self.assertEqual(0,response['images_included'])
        self.assertTrue(all(r['unavailable_reason']=='consent_off' for r in d['scanner_diagnostics']['recognition_observations']['attempts'][0]['rois']))
    def test_diagnostics_opt_out_preserves_legacy(self):
        service=self.service();service._sessions['s'].recognition_trace=self.trace()
        context={k:v for k,v in CONTEXT.items() if k!='scanner_diagnostics'}
        response=export_session(service,'s',1,[],True,'',context)
        with zipfile.ZipFile(BytesIO(base64.b64decode(response['zip_base64']))) as archive:
            d=json.loads(archive.read('diagnostic.json'))
        self.assertNotIn('scanner_diagnostics',d);self.assertEqual(0,response['images_included'])
    def test_new_generation_and_close_release_images(self):
        service=self.service();trace=self.trace();service._sessions['s'].recognition_trace=trace
        service.start('student','f');service.wait('c')
        self.assertFalse(trace.images);self.assertTrue(trace.expired)
        later=service._sessions['c'].recognition_trace;self.assertEqual(2,later.generation);self.assertFalse(later.rows)
        service.close();self.assertTrue(later.expired)
    def test_capture_registry_rejects_custom_full_frame_and_nameplate(self):
        trace=RecognitionTrace(1);trace.begin()
        with Image.new('RGB',(1280,720)) as image:trace.capture(image,{'bond_heart':dict(x1=0,y1=0,x2=1,y2=1),'identity_illustration':dict(x1=.1,y1=.77,x2=.2,y2=.81)})
        self.assertFalse(trace.images)
        self.assertEqual('unsafe_region',trace.current['rois'][0]['unavailable_reason'])
    def test_bounded_roi_size_and_metadata_eviction(self):
        trace=RecognitionTrace(1)
        for i in range(35):
            trace.begin()
            with Image.new('RGB',(2560,1440)) as frame:trace.capture(frame,REGISTERED_REGIONS)
        observations,_=trace.snapshot(True)
        self.assertEqual(32,len(observations['attempts']));self.assertEqual(3,observations['discarded_count'])
        self.assertLessEqual(len(trace.images),128);self.assertLessEqual(sum(map(len,trace.images.values())),8*1024*1024)
        self.assertEqual('limit_exceeded',observations['attempts'][-1]['rois'][0]['unavailable_reason'])
        self.assertIn((35,'bond_heart'),trace.images)
        trace.release();self.assertFalse(trace.images)
    def test_strict_validation_rejects_extras_nonfinite_bool_unknown_and_generation(self):
        good,_=self.trace().snapshot()
        for mutate in (lambda x:x.update(secret='PRIVATE'),lambda x:x.update(generation=True),
            lambda x:x['attempts'][0].update(student_id='PRIVATE_NAME'),lambda x:x['attempts'][0].update(generation=2),
            lambda x:x['attempts'][0].update(attempt=4),lambda x:x['attempts'][0].update(stage='PRIVATE_PATH')):
            bad=deepcopy(good);mutate(bad)
            with self.assertRaises(ValueError):validate(bad,OBSERVATIONS)
        trace=self.trace();trace.fail(TypeError('PRIVATE'));failure=trace.snapshot()[1]
        for value in (True,float('nan'),float('inf'),-1):
            bad=deepcopy(failure);bad['attempt']=value
            with self.assertRaises(ValueError):validate(bad,FAILURE)
    def test_runtime_mro_preserves_capture_exception_kind(self):
        adapter=WeaponUnlockStudentMatcher.__new__(WeaponUnlockStudentMatcher)
        adapter._check_portrait_source = None
        adapter.basic_recognizer=SimpleNamespace();adapter.capture=SimpleNamespace(wait_stable=Mock(side_effect=KeyError('PRIVATE_PATH')))
        for name in ('weapon_menu','equipment_menu','stat_menu','level_menu','star_menu','skill_menu'):setattr(adapter,name,None)
        adapter._clear_active_session_templates=lambda:None
        trace=RecognitionTrace(7);target=ScanContext.of({'student_scan_mode':'single'}).replace(recognition_trace=trace,generation=7)
        with self.assertRaises(KeyError):adapter(target,Event(),lambda *_:None)
        self.assertEqual(('capture','key',None),tuple(trace.failure[k] for k in ('stage','error_kind','student_id')))
        self.assertIsNone(adapter._recognition_trace)
    def test_bond_position_numbers_are_observations_not_answers(self):
        for value in (36,49,50):
            recognizer=StudentBasicRecognizer.__new__(StudentBasicRecognizer)
            def match(cells,*,field,roi_names):
                if len(roi_names)!=2:return StudioNumericMatch(None,0,0,(),(),False)
                return StudioNumericMatch(value,1,1,tuple(str(value)),(),True,False,False,False,tuple((digit,1,1) for digit in str(value)))
            recognizer.studio_numeric_bank=SimpleNamespace(match=match)
            result=recognizer.read_relationship_rank(None,{})
            self.assertEqual(value,result.value)
            record=recognizer.last_bond_diagnostic
            self.assertIsNone(record['independent_rank']);self.assertIsNone(record['heart_ratio'])
            self.assertEqual([int(x) for x in str(value)],[x['value'] for x in record['layouts'][1]['digits']])
    def test_bond_missing_crop_clears_previous_trace(self):
        recognizer=StudentBasicRecognizer.__new__(StudentBasicRecognizer)
        recognizer.studio_numeric_bank=SimpleNamespace(match=lambda *a,**kw:StudioNumericMatch(None,0,0,(),(),False))
        recognizer.last_bond_diagnostic={'PRIVATE':'stale'}
        result=recognizer.read_relationship_rank(None)
        self.assertIsNone(result.value);self.assertNotIn('PRIVATE',recognizer.last_bond_diagnostic)
    def test_contract_fixture_matches_runtime_and_strict_schema(self):
        root=Path(__file__).resolve().parents[2]
        schema=json.loads((root/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        fixture=json.loads((root/'contracts/fixtures/scanner_recognition_diagnostics_v1.json').read_bytes())
        self.assertEqual(OBSERVATIONS,schema['$defs']['recognitionObservations'])
        for case in fixture['cases']:
            validate(case['recognition_observations'],OBSERVATIONS)
            if 'recognition_failure' in case:validate(case['recognition_failure'],FAILURE)
            Draft202012Validator({'$ref':'#/$defs/scannerDiagnostics','$defs':schema['$defs']}).validate(case)

    def test_replay_rejects_rehashed_tampered_roi_and_diagnostics(self):
        from hashlib import sha256
        service=self.service();service._sessions['s'].recognition_trace=self.trace()
        response,raw,d=self.export(service)
        def changed(mutate):
            with zipfile.ZipFile(BytesIO(raw)) as archive:files={name:archive.read(name) for name in archive.namelist()}
            diagnostic=json.loads(files['diagnostic.json']);scenario=json.loads(files['scenarios.json'])
            mutate(diagnostic,scenario,files)
            files['diagnostic.json']=json.dumps(diagnostic).encode()
            scenario['scenarios'][0]['diagnostic_sha256']=sha256(files['diagnostic.json']).hexdigest()
            files['scenarios.json']=json.dumps(scenario).encode()
            manifest=json.loads(files['manifest.json'])
            manifest['files']={name:dict(bytes=len(value),sha256=sha256(value).hexdigest()) for name,value in files.items() if name!='manifest.json'}
            files['manifest.json']=json.dumps(manifest).encode()
            out=BytesIO()
            with zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED) as archive:
                for name,value in files.items():archive.writestr(name,value)
            return out.getvalue()
        mutations=[lambda d,s,f:s['scenarios'][0]['crops'][0].update(visit_index=True),
            lambda d,s,f:s['scenarios'][0]['crops'][0].update(field='PRIVATE'),
            lambda d,s,f:s['scenarios'][0]['crops'][0].update(sha256='0'*64),
            lambda d,s,f:s['scenarios'][0]['crops'][0].update(size=[512,512]),
            lambda d,s,f:d['scanner_diagnostics']['recognition_observations'].update(generation=9),
            lambda d,s,f:d['scanner_diagnostics']['recognition_observations']['attempts'][0].update(secret='PRIVATE'),
            lambda d,s,f:s['scenarios'][0]['crops'][0].update(candidate=0)]
        for mutate in mutations:
            with self.assertRaises(ScannerError):replay_zip(changed(mutate))

    def test_canonical_alternate_outfit_and_unknown_are_distinct(self):
        from core.recognition_diagnostic_adapter import RecognitionDiagnosticsMixin
        adapter=RecognitionDiagnosticsMixin();trace=RecognitionTrace(1);trace.begin();adapter._recognition_trace=trace
        adapter.identity_recognizer=SimpleNamespace(last_filter_evidence={},last_diagnostic_ranking=(('aris',.9),('aris_maid',.89)))
        adapter._diagnostic_identity(None)
        self.assertIsNone(trace.current['student_id'])
        self.assertEqual(['aris','aris_maid'],[row['student_id'] for row in trace.current['identity']['candidates']])
        adapter._diagnostic_identity(SimpleNamespace(student_ref='PRIVATE',score=.9,margin=.1,source='PRIVATE'))
        self.assertIsNone(trace.current['student_id']);self.assertEqual('unknown',trace.current['identity']['source'])
        validate(trace.snapshot()[0],OBSERVATIONS)

    def test_failure_categories_and_retry_do_not_reuse_previous_failure(self):
        for error,kind in ((ScannerError('input_focus_changed','PRIVATE'),'input'),(ScannerError('capture_timeout','PRIVATE'),'capture'),
            (OSError('PRIVATE'),'io'),(TypeError('PRIVATE'),'type')):
            trace=RecognitionTrace(1);trace.begin();trace.fail(error)
            self.assertEqual(kind,trace.failure['error_kind']);trace.begin();self.assertIsNone(trace.failure)

    def test_panel_recovery_observes_open_retry_and_safe_restore(self):
        from core.student_panel_recovery import _read_panel_fields
        trace=RecognitionTrace(1);trace.begin()
        trace.current['weapon']={'detail_opened':False,'detail_attempts':0,'restore':'not_attempted'}
        target=ScanContext.of({}).replace(recognition_trace=trace)
        menu=SimpleNamespace(capture=lambda *a:Image.new('RGB',(2,2)),recapture=lambda *a:Image.new('RGB',(2,2)),
            close=lambda *a:None,recovery=SimpleNamespace(state='basic'))
        reads=iter([{'weapon_star':Observation(None,0,'uncertain','fixture','')},{'weapon_star':Observation(3,1,'ok','fixture','')}])
        result=_read_panel_fields(menu,'weapon',target,Event(),{},('weapon_star',),lambda frame:next(reads),attempts=3)
        self.assertEqual(3,result['weapon_star'].value)
        self.assertEqual(dict(detail_opened=True,detail_attempts=2,restore='basic'),trace.current['weapon'])
        self.assertEqual('weapon_detail',trace.current['stage'])

    def test_star_slots_missing_image_resets_trace(self):
        reader=StudentBasicRecognizer.__new__(StudentBasicRecognizer);reader.last_weapon_slots=[{'stale':1}]
        self.assertEqual('region_missing',reader.read_weapon_star(None).status);self.assertEqual([],reader.last_weapon_slots)
        with Image.new('RGB',(205,54)) as crop:reader.read_weapon_star(crop)
        self.assertEqual(4,len(reader.last_weapon_slots))

    def test_calibrated_49_and_independent_36_conflict_stays_null(self):
        reader=StudentBasicRecognizer.__new__(StudentBasicRecognizer)
        reader.relationship_rank_templates={};reader.relationship_rank_digit_templates={}
        def match(*args,roi_names,**kwargs):
            return StudioNumericMatch(49,1,1,('4','9'),(),True,True,False,False,(('4',1,1),('9',1,1))) if len(roi_names)==2 else StudioNumericMatch(None,0,0,(),(),False)
        reader.studio_numeric_bank=SimpleNamespace(match=match)
        with Image.new('RGB',(20,20),(250,150,220)) as crop:
            with patch('core.student_scan_recognizer.rank_glyph',side_effect=[('36',1,1),('3',1,1),('6',1,1)]), patch('core.student_scan_recognizer.split_relationship_rank_digits',side_effect=lambda mask,n:[crop,crop] if n==2 else []):
                result=reader.read_relationship_rank(crop)
        self.assertIsNone(result.value);self.assertEqual('independent_numeric_conflict',result.source)
        self.assertTrue(reader.last_bond_diagnostic['conflict']);self.assertEqual(36,reader.last_bond_diagnostic['independent_rank'])
        self.assertEqual('user_confirmed',reader.last_bond_diagnostic['layouts'][1]['sample_kind'])

    def test_nonfinite_scores_rejected_and_wrong_source_cannot_escape(self):
        from core.recognition_diagnostics import read
        trace=self.trace();trace.current['identity']=dict(candidates=[],score=0.,margin=0.,source='unknown',scope='full',basic_verified=True)
        good=trace.snapshot()[0]
        for value in (float('nan'),float('inf'),True,-.1,1.1):
            bad=deepcopy(good);bad['attempts'][0]['identity']['score']=value
            with self.assertRaises(ValueError):validate(bad,OBSERVATIONS)
        self.assertEqual('unknown',read(Observation(49,.9,'ok','PRIVATE_PATH','PRIVATE'))['source'])

    def test_actual_unlock_pipeline_with_trace_keeps_replacement_values(self):
        from test_student_weapon_unlock_x8 import WeaponUnlockX8Tests
        trace=RecognitionTrace(1)
        def make(cls):
            instance=object.__new__(cls);instance._recognition_trace=trace;return instance
        with patch.object(WeaponUnlockStudentMatcher,'__new__',staticmethod(make)):
            WeaponUnlockX8Tests('test_inherited_pipeline_uses_later_crops_for_equipment_and_answer_specimens').test_inherited_pipeline_uses_later_crops_for_equipment_and_answer_specimens()
        observations,failure=trace.snapshot()
        self.assertIsNone(failure)
        weapon=observations['attempts'][0]['weapon']
        self.assertEqual('weapon_equipped',weapon['state']);self.assertEqual(4,weapon['star']['value'])
        self.assertEqual(60,weapon['level']['value']);self.assertFalse(weapon['detail_needed'])

    def test_failure_before_capture_reports_not_captured_without_images(self):
        def matcher(target,*_):
            target.recognition_trace.begin()
            error=ScannerError('capture_failed','PRIVATE');target.recognition_trace.fail(error);raise error
        service=self.service(matcher);response,raw,d=self.export(service)
        self.assertEqual(0,response['images_included']);self.assertEqual(11,d['images']['unavailable_or_omitted'])
        self.assertTrue(all(row['unavailable_reason']=='not_captured' and row['source_size'] is None
            for row in d['scanner_diagnostics']['recognition_observations']['attempts'][0]['rois']))
        self.assertTrue(replay_zip(raw)['same'])

    def test_second_capture_failure_keeps_attempt_two(self):
        adapter=WeaponUnlockStudentMatcher.__new__(WeaponUnlockStudentMatcher)
        adapter._check_portrait_source = None
        adapter.basic_recognizer=SimpleNamespace();adapter.entry_recovery=None
        adapter.capture=SimpleNamespace(wait_stable=Mock(side_effect=[Image.new('RGB',(2,2)),ScannerError('capture_timeout','PRIVATE')]))
        for name in ('weapon_menu','equipment_menu','stat_menu','level_menu','star_menu','skill_menu'):setattr(adapter,name,None)
        adapter.identity_recognizer=SimpleNamespace(identify=lambda *a,**kw:None,last_filter_evidence={})
        adapter.matcher=None;adapter.texture_region=None;adapter.threshold=.9;adapter.margin=.1
        adapter._diagnostic_capture=lambda frame:None;adapter._clear_active_session_templates=lambda:None
        trace=RecognitionTrace(1);target=ScanContext.of({}).replace(recognition_trace=trace)
        cancel=SimpleNamespace(is_set=lambda:False,wait=lambda _:False)
        with self.assertRaises(ScannerError):adapter(target,cancel,lambda *_:None)
        self.assertEqual(2,trace.failure['attempt']);self.assertEqual('capture',trace.failure['stage']);self.assertIsNone(trace.failure['student_id'])

    def test_safe_panel_open_failure_is_terminal_diagnostic_not_pending(self):
        from core.recognition_diagnostic_adapter import RecognitionDiagnosticsMixin
        class Base:
            def _resolve_weapon(self,observations,independent,target,cancel):return []
        class Adapter(RecognitionDiagnosticsMixin,Base):pass
        adapter=Adapter();trace=RecognitionTrace(1);trace.begin();adapter._recognition_trace=trace
        adapter.basic_recognizer=SimpleNamespace(last_weapon_slots=[]);adapter.weapon_menu=object()
        obs=lambda v:Observation(v,1 if v is not None else 0,'ok' if v is not None else 'uncertain','basic_weapon_state_template','')
        values={'student_star':obs(5),'weapon_level':obs(None),'weapon_star':obs(None)}
        adapter._resolve_weapon(values,obs('weapon_equipped'),{},Event())
        self.assertFalse(trace.current['weapon']['detail_opened']);self.assertEqual('failed',trace.current['weapon']['detail_result'])

    def test_identity_correction_then_release_clears_original_roi(self):
        def matcher(target,*_):
            trace=target.recognition_trace;trace.begin();trace.current['student_id']='aris'
            with Image.new('RGB',(1280,720),'pink') as image:trace.capture(image,REGISTERED_REGIONS)
            return [dict(payload={'version':1,'student_id':'aris','values':{}},evidence=[])]
        service=self.service(matcher);session=service._sessions['s'];item=session.candidates['c']
        self.assertTrue(session.recognition_trace.images)
        item.payload['student_id']='nagisa'
        service._release_candidate_images(session,item)
        self.assertFalse(session.recognition_trace.images)
        self.assertFalse(session.recognition_candidate_ids)
