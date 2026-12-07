from copy import deepcopy
from io import BytesIO
from pathlib import Path
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from PIL import Image, PngImagePlugin
from jsonschema import Draft202012Validator

from core.application_protocol_v1 import ApplicationProtocolV1
from core.inventory_catalog import CATALOG_REVISION
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScannerError, ScannerSessionService
from core.scan_report import export_session, replay_zip, summarize, MAX_ZIP_BYTES

CANDIDATE = Path(__file__).resolve().parents[2]
CONTEXT = {'app_version':'0.1.0','data_version_id':'jp-1.73.0','asset_version':'v1',
           'window_size':[1280,720],'dpi':96,'scan_profile':'single'}


def crop(color='red',size=(32,12)):
    image = Image.new('RGB',size,color)
    out = BytesIO()
    info = PngImagePlugin.PngInfo()
    info.add_text('private','SECRET_METADATA')
    image.save(out,format='PNG',pnginfo=info)
    image.close()
    return out.getvalue()


def evidence(field='weapon_level_fallback',status='ok',source='weapon_panel_fallback'):
    return {'field':field,'status':status,'source':source,'confidence':1.,'note':'SECRET_NOTE_PATH',
            'details':{'crop_png_base64':base64.b64encode(crop()).decode(),
                       'crop_width':32,'crop_height':12,'crop_source':'basic_info','title':'SECRET_TITLE'}}


class ScanReportX5Tests(unittest.TestCase):
    def service(self,kind='student',rows=None):
        if rows is None:
            payload = {'version':1,'student_id':'shiroko','values':{'level':90}}
            rows = [{'payload':payload,'evidence':[evidence()]},
                    {'payload':{**payload,'student_id':'akane'},'evidence':[]}]
        ids = iter(['session','selected','other'])
        service = ScannerSessionService(
            target_provider=lambda:[{'target_id':'fixture','title':'SECRET_TITLE','status':'ready'}],
            student_matcher=lambda *_:rows, inventory_matcher=lambda *_:rows,
            id_factory=lambda:next(ids),asset_status=lambda:{'ready':True},repository=None)
        self.addCleanup(service.close)
        service.start(kind,'fixture')
        service.wait('session')
        return service

    def export(self,service,images=True,ids=None,context=None):
        result = export_session(service,'session',1,ids or ['selected'],images,'explicit user note',context or CONTEXT)
        raw = base64.b64decode(result['zip_base64'])
        self.assertEqual(len(raw),result['bytes'])
        self.assertEqual(hashlib.sha256(raw).hexdigest(),result['sha256'])
        return result,raw

    def test_summary_deduplicates_cells_and_slots_and_ignores_shadow_and_profile_skips(self):
        rows = [evidence('weapon_level','uncertain','basic'),evidence(),evidence(),
                evidence('slots[7]','partial','inventory_detail_panel'),
                evidence('entries[7].item_id','uncertain','grid'),
                evidence('slots[8]','skipped','inventory_profile_catalog'),
                evidence('slots[9].quantity','shadow','count_bank')]
        snapshot = {'terminal':'completed','scan_kind':'inventory','candidates':[{'evidence':rows}]}
        result = summarize(snapshot)
        self.assertEqual(2,result['fallback_cells'])
        self.assertEqual(3,result['unconfirmed_cells'])
        self.assertEqual(1,result['failed_slots'])
        self.assertIsNone(result['limit_exceeded'])
        self.assertEqual('pending',result['limit_calibration'])
        limits = {key:result[key] for key in ('fallback_cells','unconfirmed_cells','failed_slots')}
        self.assertFalse(summarize(snapshot,limits)['limit_exceeded'])
        limits['failed_slots'] = 0
        self.assertTrue(summarize(snapshot,limits)['limit_exceeded'])

    def test_selected_only_zip_strips_notes_names_titles_paths_audit_and_png_metadata(self):
        service = self.service()
        service._sessions['session'].candidates['selected'].audit = [{'account_name':'SECRET_ACCOUNT'}]
        response,raw = self.export(service)
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            decoded = b''.join(archive.read(name) for name in archive.namelist())
            for marker in (b'SECRET',b'akane',b'crop_png_base64',b'profile_id',b'provenance'):
                self.assertNotIn(marker,decoded)
            diagnostic = json.loads(archive.read('diagnostic.json'))
            self.assertEqual('explicit user note',diagnostic['note'])
            self.assertEqual(1,len(diagnostic['candidates']))
            self.assertEqual('shiroko',diagnostic['candidates'][0]['payload']['student_id'])
        self.assertTrue(response['recognition_replay'])
        replay = replay_zip(raw)
        self.assertTrue(replay['same'])
        self.assertEqual(1,len(replay['actual']['result']['roi_observations']))

    def test_image_opt_out_is_diagnostic_replay_and_does_not_decode_crops(self):
        service = self.service()
        with patch('core.scan_report._safe_png',side_effect=AssertionError('must not decode')):
            response,raw = self.export(service,False)
            result = replay_zip(raw)
        self.assertFalse(response['recognition_replay'])
        self.assertTrue(result['same'])
        self.assertEqual(0,response['images_included'])
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            self.assertFalse(any(name.startswith('roi/') for name in archive.namelist()))

    def test_inventory_problem_slot_replays_existing_count_reader_from_private_crop_only(self):
        image = Image.new('RGB',(234,190),'white')
        rows = [{'payload':{'version':1,'catalog_revision':CATALOG_REVISION,'entries':[]},
                 'evidence':[evidence('slots[7]','partial','inventory_detail_panel')],
                 '_answer_specimen':{'slot_crops':{7:image}}}]
        service = self.service('inventory',rows)
        response,raw = self.export(service)
        self.assertEqual(1,response['summary']['failed_slots'])
        replay = replay_zip(raw)
        self.assertTrue(replay['same'])
        self.assertEqual('slot_count_glyph',replay['actual']['result']['roi_observations'][0]['observation']['source'])

    def test_inventory_export_excludes_healthy_items_and_stat_evidence_keeps_numeric_diagnostics(self):
        service = self.service('inventory',[{'payload':{'version':1,'catalog_revision':CATALOG_REVISION,'entries':[]},
                                           'evidence':[evidence('slots[7]','partial','inventory_detail_panel')]}])
        item = service._sessions['session'].candidates['selected']
        item.payload['entries'] = [{'key':'problem_id','quantity':None,'observed_slot':7},
                                   {'key':'HEALTHY_SECRET_ID','quantity':'22','observed_slot':8}]
        _,raw = self.export(service,False)
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            self.assertNotIn(b'HEALTHY_SECRET_ID',archive.read('diagnostic.json'))
        student = self.service()
        item = student._sessions['session'].candidates['selected']
        item.evidence.append({'field':'student_stat_validation','status':'mismatch','source':'formula',
            'details':{'expected':{'AttackPower':101,'SECRET_ACCOUNT':999},'observed':{'AttackPower':104},
                       'delta':{'AttackPower':3},'account_name':'SECRET_ACCOUNT',
                       'dependencies':[{'kind':'candidate_field','key':'level'}]}})
        _,raw = self.export(student,False)
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            diagnostic = archive.read('diagnostic.json')
            self.assertNotIn(b'SECRET_ACCOUNT',diagnostic)
            details = json.loads(diagnostic)['candidates'][0]['evidence'][-1]['details']
        self.assertEqual({'AttackPower':101},details['expected'])
        self.assertEqual({'AttackPower':3},details['delta'])

    def test_1440_problem_tile_keeps_original_pixels_and_captured_window_size(self):
        rows = [{'payload':{'version':1,'catalog_revision':CATALOG_REVISION,'entries':[]},
                 'evidence':[evidence('slots[7]','partial','inventory_detail_panel')],
                 '_answer_specimen':{'source_size':(2560,1440),
                                     'slot_crops':{7:Image.new('RGB',(468,380),'white')}}}]
        response,raw = self.export(self.service('inventory',rows))
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            diagnostic = json.loads(archive.read('diagnostic.json'))
            with Image.open(BytesIO(archive.read('roi/0000.png'))) as image:
                self.assertEqual((468,380),image.size)
                self.assertEqual((255,255,255),image.getpixel((400,300)))
        self.assertEqual([2560,1440],diagnostic['context']['window_size'])
        self.assertTrue(replay_zip(raw)['same'])

    def test_already_released_images_are_unavailable_and_never_recaptured(self):
        service = self.service()
        service._release_candidate_images(service._sessions['session'],service._sessions['session'].candidates['selected'])
        response,raw = self.export(service)
        self.assertEqual(0,response['images_included'])
        self.assertFalse(response['recognition_replay'])
        self.assertTrue(replay_zip(raw)['same'])

    def test_export_preserves_repository_session_and_transient_crops(self):
        service = self.service()
        before = service.snapshot('session',1)
        self.export(service)
        self.assertEqual(before,service.snapshot('session',1))

    def test_running_sessions_unsupported_kinds_and_wrong_candidates_are_rejected(self):
        for terminal,kind,code in ((None,'student','report_not_ready'),('completed','tactical_lobby','report_unsupported')):
            with self.assertRaises(ScannerError) as caught:
                summarize({'terminal':terminal,'scan_kind':kind,'candidates':[]})
            self.assertEqual(code,caught.exception.code)
        service = self.service()
        with self.assertRaises(ScannerError) as caught:
            self.export(service,ids=['missing'])
        self.assertEqual('candidate_not_found',caught.exception.code)

    def test_unknown_context_values_remain_null_and_input_shape_is_strict(self):
        service = self.service()
        response,_ = self.export(service,context={key:None for key in CONTEXT})
        self.assertIsNone(response['summary']['limit_exceeded'])
        for ids,images,note,context in (([],False,'',CONTEXT),(['selected','selected'],False,'',CONTEXT),
                (['selected'],'yes','',CONTEXT),(['selected'],False,'a\nb',CONTEXT),
                (['selected'],False,'',{**CONTEXT,'account_name':'x'})):
            with self.assertRaises(ScannerError):
                export_session(service,'session',1,ids,images,note,context)

    def test_full_frames_and_bad_png_are_rejected(self):
        service = self.service()
        for image in (crop(size=(1280,720)),b'not png'):
            row = service._sessions['session'].candidates['selected'].evidence[0]
            row['details']['crop_png_base64'] = base64.b64encode(image).decode()
            with self.assertRaises(ScannerError) as caught:
                self.export(service)
            self.assertEqual('invalid_report_image',caught.exception.code)

    def test_tampering_traversal_duplicates_and_oversize_are_rejected_without_extraction(self):
        _,raw = self.export(self.service(),False)
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            files = {name:archive.read(name) for name in archive.namelist()}
        for bad in ({**files,'diagnostic.json':b'{}'}, {**files,'../escape':b'x'}):
            out = BytesIO()
            with zipfile.ZipFile(out,'w') as archive:
                for name,value in bad.items():
                    archive.writestr(name,value)
            with self.assertRaises(ScannerError):
                replay_zip(out.getvalue())
        with self.assertRaises(ScannerError):
            replay_zip(b'x'*(MAX_ZIP_BYTES+1))

    def test_failure_before_first_candidate_still_exports_a_diagnostic(self):
        service = self.service(rows=[])
        session = service._sessions['session']
        session.terminal = 'failed'
        session.events[-1]['payload'].update(outcome='failed',error={'code':'capture_timeout','message':'SECRET_PATH'})
        response = export_session(service,'session',1,[],False,'',CONTEXT)
        raw = base64.b64decode(response['zip_base64'])
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            diagnostic = json.loads(archive.read('diagnostic.json'))
        self.assertEqual('capture_timeout',diagnostic['session']['error_code'])
        self.assertEqual(0,response['summary']['candidate_count'])
        self.assertTrue(replay_zip(raw)['same'])

    def test_replay_compares_real_reread_against_pinned_baseline_and_rejects_duplicates(self):
        _,raw = self.export(self.service())
        with patch('core.scan_report._roi_results',return_value=[{'changed':True}]):
            self.assertFalse(replay_zip(raw)['same'])
        out = BytesIO()
        with zipfile.ZipFile(BytesIO(raw)) as original, zipfile.ZipFile(out,'w') as archive:
            for name in original.namelist():
                archive.writestr(name,original.read(name))
            with self.assertWarns(UserWarning):
                archive.writestr('diagnostic.json',b'{}')
        with self.assertRaises(ScannerError):
            replay_zip(out.getvalue())

    def test_existing_golden_cli_accepts_the_zip_and_emits_exact_comparison_artifacts(self):
        _,raw = self.export(self.service())
        with tempfile.TemporaryDirectory(prefix='ba-x5-cli-') as directory:
            root = Path(directory)
            path = root/'report.zip'
            path.write_bytes(raw)
            result = subprocess.run([sys.executable,'-m','tools.scanner_consolidation_replay',
                '--report-zip',str(path),'--dump-dir',str(root/'dump')],
                cwd=CANDIDATE/'backend',env=os.environ.copy(),capture_output=True)
            self.assertEqual(0,result.returncode,result.stderr.decode('utf-8','replace'))
            comparison = json.loads((root/'dump/comparisons/x5-report.json').read_bytes())
            self.assertTrue(comparison['strict_equal'])
            self.assertIn(b'ROI recognition',result.stdout)
            self.assertEqual({'report.zip','dump'}, {p.name for p in root.iterdir()})

    def test_tutorial_router_keeps_report_sessions_inside_their_original_scope(self):
        from core.repository_store import JsonRepository
        from core.tutorial_runtime import TutorialApplicationProtocol
        with tempfile.TemporaryDirectory(prefix='ba-x5-tutorial-') as directory:
            root = Path(directory)
            repository = JsonRepository(root)
            origin = repository.create_profile('SECRET_ACCOUNT','origin')['profile']['profile_id']
            app = TutorialApplicationProtocol(storage_root=root,
                real_factory=lambda:self.fail('report must not initialize native runtime'))
            try:
                def call(method,payload):
                    return app.handle({'protocol':1,'id':'r','type':'request','method':method,'payload':payload})['payload']
                practice = call('repository.practice.create',{'origin_profile_id':origin,
                    'expected_origin_revision':0,'idempotency_key':'practice'})['practice']
                session = call('scanner.session.start',{'scan_kind':'student','target_id':'tutorial:1280x720',
                    'profile_id':practice['profile_id'],'student_scan_mode':'full'})
                reference = {'session_id':session['session_id'],'generation':session['generation']}
                app._practice().scanner_service.wait(session['session_id'])
                self.assertNotIn('error',call('scanner.report.summary',reference))
                snapshot = call('scanner.session.snapshot',reference)
                exported = call('scanner.report.export',{**reference,'candidate_ids':[snapshot['candidates'][0]['candidate_id']],
                    'include_images':False,'note':'','context':CONTEXT})
                self.assertNotIn('error',exported)
                self.assertTrue(replay_zip(base64.b64decode(exported['zip_base64']))['same'])
                call('repository.practice.end',{'profile_id':practice['profile_id'],
                    'expected_revision':practice['revision'],'idempotency_key':'end','reason':'completed'})
                self.assertEqual('practice_profile_required',call('scanner.report.summary',reference)['error']['code'])
            finally:
                app.close()

    def test_real_scanner_protocol_and_application_dispatch_validate_against_new_schema(self):
        service = self.service()
        protocol = ScannerProtocolV1(service)
        validator = Draft202012Validator(json.loads((CANDIDATE/'contracts/scanner-protocol-v1.schema.json').read_bytes()))
        requests = [
            {'protocol':1,'id':'summary','type':'request','method':'scanner.report.summary',
             'payload':{'session_id':'session','generation':1}},
            {'protocol':1,'id':'export','type':'request','method':'scanner.report.export',
             'payload':{'session_id':'session','generation':1,'candidate_ids':['selected'],
                        'include_images':False,'note':'','context':CONTEXT}},
        ]
        # Application's existing scanner route must discover both methods from
        # the shared METHODS set; no alternate untrusted-envelope path is added.
        app = ApplicationProtocolV1.__new__(ApplicationProtocolV1)
        app.scanner = protocol
        for request in requests:
            validator.validate(request)
            response = app.handle(request)
            validator.validate(response)
            self.assertNotIn('error',response['payload'])
        bad = deepcopy(requests[0]); bad['payload']['unexpected'] = True
        response = app.handle(bad)
        validator.validate(response)
        self.assertEqual('invalid_payload',response['payload']['error']['code'])


if __name__=='__main__':
    unittest.main()
