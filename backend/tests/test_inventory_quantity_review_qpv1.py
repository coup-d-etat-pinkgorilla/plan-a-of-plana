"""Synthetic QPV1 integration: explicit review, frozen source, durable provenance."""
from copy import deepcopy
import json
from pathlib import Path
import tempfile
import unittest

from core.inventory_quantity_review import project, validate_review, validate_records, review_records
from core.inventory_catalog import CATALOG_REVISION, BY_KEY
from core.scanner_session import ScannerSessionService, ScannerError, _Session
from core.repository_store import JsonRepository
from core.scan_report import _payload
from core.inventory_matcher_adapter import InventoryMatcherAdapter, _SlotReading, _InventoryScan
from PIL import Image


class QuantityReviewTests(unittest.TestCase):
    def row(self, text='x27K'):
        item = next(row for row in BY_KEY.values() if row.profile_id == 'tactical_bd')
        return dict(key=item.resource_key, item_id=item.item_id, observed_slot=0,
                    inventory_scan_profile='tactical_bd', **project({'text': text}))

    def payload(self, text='x27K'):
        return dict(version=1, catalog_revision=CATALOG_REVISION, entries=[self.row(text)])

    def selected(self, payload, quantity='27000', provenance='user_selected_thousands'):
        result=deepcopy(payload);result['entries'][0].update(quantity=quantity, quantity_provenance=provenance)
        return result

    def setup_service(self, text='x27K'):
        temp=tempfile.TemporaryDirectory();self.addCleanup(temp.cleanup)
        repo=JsonRepository(Path(temp.name));pid=repo.create_profile('Synthetic QPV1','create')['profile']['profile_id']
        hook=[]
        service=ScannerSessionService(target_provider=lambda: [], student_matcher=lambda *_: [],
            inventory_matcher=lambda *_: [], repository=repo, asset_status=lambda: {'ready': True},
            candidate_review_hook=lambda *a: hook.append(a))
        self.addCleanup(service.close)
        session=_Session('session',1,'inventory',{'inventory_scan_profile':'tactical_bd'},pid,terminal='completed')
        original=self.payload(text)
        candidate=service._make_candidate(session,dict(candidate_id='candidate',payload=original,evidence=[
            dict(field='entries[0].quantity',status='uncertain',source='quantity_review_v1')]))
        candidate.answer_specimen={'synthetic':True}
        session.candidates['candidate']=candidate;service._sessions['session']=session
        request=dict(session_id='session',generation=1,candidate_id='candidate',candidate_revision=1,
                     profile_id=pid,expected_repository_revision=0,idempotency_key='apply')
        return repo,service,request,original,hook

    def test_projection_keeps_k_unselected_and_never_rounds(self):
        for text,kind,q,k in [('x27K','abbreviated',None,'27000'),('27K','abbreviated',None,'27000'),
                              ('x1477','numeric_candidate','1477',None),('','unreadable',None,None),
                              ('nickname','unreadable',None,None)]:
            with self.subTest(text=text):
                row=project({'text':text,'value':'999','hypothetical_guard_pass':True})
                self.assertEqual((row['quantity_kind'],row['quantity'],row['thousands_quantity']),(kind,q,k))
        self.assertEqual(project({'text':'x12345678901234567890K'})['thousands_quantity'],'12345678901234567890000')

    def test_review_requires_explicit_choice_and_frozen_source(self):
        p=self.payload()
        for changed in [p,self.selected(p,'27001'),self.selected(p,provenance='automatic'),
                        self.selected(p,provenance='user_confirmed_candidate')]:
            with self.assertRaises(ValueError):validate_review(p,changed,approve=True)
        for field,value in [('recognized_text','28K'),('thousands_quantity','28000'),('item_id','invented'),('observed_slot',1)]:
            changed=self.selected(p);changed['entries'][0][field]=value
            with self.assertRaises(ValueError):validate_review(p,changed,approve=True)
        stripped=self.selected(p)
        for field in ('quantity_kind','recognized_text','thousands_quantity','quantity_provenance'):stripped['entries'][0].pop(field,None)
        with self.assertRaises(ValueError):validate_review(p,stripped,approve=True)
        validate_review(p,self.selected(p),approve=True)
        validate_review(p,self.selected(p,'27510','user_entered_quantity'),approve=True)

    def test_numeric_correction_cannot_masquerade_as_original(self):
        p=self.payload('x1477')
        validate_review(p,self.selected(p,'1177','user_entered_quantity'),approve=True)
        with self.assertRaises(ValueError):validate_review(p,self.selected(p,'1177','user_confirmed_candidate'),approve=True)
        validate_review(p,self.selected(p,'1477','user_confirmed_candidate'),approve=True)

    def test_legacy_payload_and_unknown_fields_stay_strict(self):
        p=self.payload();p['entries'][0]={k:v for k,v in p['entries'][0].items() if k not in {'quantity_kind','recognized_text','thousands_quantity'}}
        p['entries'][0]['quantity']='7';validate_review(p,p,approve=True)
        ScannerSessionService._validated_payload('inventory',p)
        p['entries'][0]['resolution']='use_candidate'
        with self.assertRaises(ScannerError):ScannerSessionService._validated_payload('inventory',p)

    def test_unreadable_requires_manual_integer(self):
        p=self.payload('')
        validate_review(p,self.selected(p,'0','user_entered_quantity'),approve=True)
        for value in ('01','-1','1.0','1,000',27,None):
            with self.assertRaises(ValueError):validate_review(p,self.selected(p,value,'user_entered_quantity'),approve=True)

    def test_service_no_auto_apply_no_training_and_durable_split(self):
        repo,service,request,p,hook=self.setup_service()
        path=repo._profile_path(request['profile_id']);before=path.read_bytes()
        with self.assertRaises(ScannerError):service.commit(**request)
        with self.assertRaises(ScannerError):service.review('session',1,'candidate',1,p,approve=True,reason='review')
        self.assertEqual(path.read_bytes(),before)
        reviewed=service.review('session',1,'candidate',1,self.selected(p),approve=True,reason='review')
        self.assertEqual(hook,[])
        self.assertEqual(path.read_bytes(),before)
        request['candidate_revision']=reviewed['revision']
        result=service.commit(**request)
        after=path.read_bytes();self.assertEqual(service.commit(**request),result);self.assertEqual(path.read_bytes(),after)
        profile=json.loads(after);event=profile['current_history']['events'][-1]
        record=event['quantity_reviews'][0]
        self.assertEqual((record['recognized_text'],record['quantity'],record['quantity_provenance']),('x27K','27000','user_selected_thousands'))
        self.assertNotIn('quantity_kind',profile['inventory']['entries'][0])
        reopened=JsonRepository(repo.root);self.assertEqual(reopened.get_state(request['profile_id'])['revision'],1)
        from core.history_query import query_events
        public=query_events(request['profile_id'],1,profile['current_history'],{'profile_id':request['profile_id']})
        self.assertNotIn('quantity_reviews',public['events'][0])
        # Even an unchanged value cannot claim a different manual confirmation.
        from core.scan_commit_history_context import ScanCommitHistoryContext
        from core.repository_store import RepositoryError
        context=dict(
            source='scan',session_id='synthetic-second',generation=1,candidate_id='second',candidate_revision=1,
            scan_kind='inventory',inventory_scan_profile='tactical_bd',applied_keys=[record['resource_key']],excluded_keys=[],retry_of=None,
            quantity_reviews=[dict(record,quantity='27510',quantity_provenance='user_entered_quantity')])
        with self.assertRaises(RepositoryError):
            repo.update_inventory(request['profile_id'],profile['inventory'],1,'forged-no-change',
                                  history_context=ScanCommitHistoryContext.from_wire(context,bucket='inventory'))
        self.assertEqual(path.read_bytes(),after)

    def test_revision_and_repeated_review_preserve_original(self):
        repo,service,request,p,hook=self.setup_service('x1477')
        corrected=self.selected(p,'1177','user_entered_quantity')
        service.review('session',1,'candidate',1,corrected,approve=False,reason='edit')
        with self.assertRaises(ScannerError):service.review('session',1,'candidate',1,corrected,approve=True,reason='review')
        with self.assertRaises(ScannerError):service.review('session',1,'candidate',2,self.selected(p,'1177','user_confirmed_candidate'),approve=True,reason='review')
        result=service.review('session',1,'candidate',2,corrected,approve=True,reason='review')
        self.assertEqual(result['revision'],3)

    def test_report_keeps_original_and_choice_without_images(self):
        p=self.selected(self.payload('x1477'),'1177','user_entered_quantity')
        result=_payload(p,'inventory',[dict(field='entries[0].quantity',status='uncertain')])
        self.assertEqual(result['entries'][0]['recognized_text'],'x1477')
        self.assertEqual(result['entries'][0]['quantity'],'1177')
        self.assertEqual(result['entries'][0]['quantity_provenance'],'user_entered_quantity')
        p['entries'][0]['recognized_text']='private_name'
        self.assertNotIn('recognized_text',_payload(p,'inventory',[dict(field='entries[0].quantity',status='uncertain')])['entries'][0])

    def test_history_scope_and_provenance_validation(self):
        p=self.selected(self.payload());records=review_records(p)
        validate_records(records,[records[0]['resource_key']])
        with self.assertRaises(ValueError):validate_records(records,[])
        bad=deepcopy(records);bad[0]['quantity']='27001'
        with self.assertRaises(ValueError):validate_records(bad,[records[0]['resource_key']])

    def test_adapter_records_all_qpv_rows_as_uncertain(self):
        with Image.new('RGB',(100,100)) as image:
            scan=_InventoryScan(image,(1280,720),{},[])
            row=self.row('x1477')
            reading=_SlotReading(0,row['item_id'],1.,1.,'verified','ok','1477',1.,'quantity_review_v1','',True,
                                 quantity_review=project({'text':'x1477'}))
            InventoryMatcherAdapter._record_entry(scan,reading,image)
            self.assertEqual(scan.entries[0]['quantity_kind'],'numeric_candidate')
            self.assertEqual(scan.evidence[-1]['status'],'uncertain');self.assertTrue(scan.review_required)
            for crop in scan.slot_crops.values():crop.close()

    def adapter(self, *, banked=True, text='x27K'):
        import test_inventory_tile_bank_c5e2 as fixture
        helper=fixture.AdapterBankTests();self.addCleanup(helper.doCleanups)
        match=fixture.BankMatch(fixture.ITEM,.96,.05,'session') if banked else fixture.BankMatch(None,0.,0.)
        adapter=helper.adapter(None,fixture.ScriptedBank([match]))
        adapter.quantity_reader=lambda *_:dict(text=text,score=.4,flags=['low_digit_score'],hypothetical_guard_pass=False)
        return helper,adapter

    def test_verified_banked_identity_does_not_need_quantity_detail(self):
        helper,adapter=self.adapter()
        result=helper.scan(adapter)
        adapter.detail_recovery.read.assert_not_called()
        entry=next(row for row in result['payload']['entries'] if row.get('observed_slot')==0)
        self.assertIsNone(entry['quantity']);self.assertEqual(entry['thousands_quantity'],'27000')
        self.assertEqual(entry['quantity_kind'],'abbreviated');self.assertTrue(result['review_required'])

    def test_unknown_identity_still_needs_detail_and_never_becomes_an_entry(self):
        from core.inventory_detail_recovery import DetailRecoveryResult, DetailResult, DetailCount
        helper,adapter=self.adapter(banked=False)
        adapter.detail_recovery.read.return_value=DetailRecoveryResult(DetailResult(None,.4,0.,DetailCount(None)))
        result=helper.scan(adapter)
        adapter.detail_recovery.read.assert_called_once()
        self.assertFalse(any('quantity_kind' in row for row in result['payload']['entries']))
        self.assertIn(0,result['_answer_specimen']['unresolved_slots'])

    def test_detail_conflict_does_not_acquire_a_review_quantity(self):
        from core.inventory_detail_recovery import DetailRecoveryResult, DetailResult, DetailCount
        import test_inventory_tile_bank_c5e2 as fixture
        helper,adapter=self.adapter(banked=False)
        adapter.detail_recovery.read.return_value=DetailRecoveryResult(DetailResult(fixture.ITEM,.95,.1,DetailCount(None),'inventory_detail_conflict'))
        result=helper.scan(adapter)
        self.assertFalse(any('quantity_kind' in row for row in result['payload']['entries']))

    def test_reader_fallback_does_not_initialize_for_unsupported_geometry(self):
        from core.inventory_quantity_reader.provider import QuantityReaderProvider
        from unittest.mock import Mock
        loader=Mock(side_effect=AssertionError('must not load'))
        reader=QuantityReaderProvider(loader)
        with Image.new('RGB',(117,96)) as crop:
            self.assertIsNone(reader(crop,(1920,1080)))
        with Image.new('RGB',(60,45)) as crop:
            self.assertIsNone(reader(crop,(1280,720)))
        loader.assert_not_called()
        from core.recognition_synth import SynthUnavailable
        reader=QuantityReaderProvider(Mock(side_effect=SynthUnavailable('not prepared')))
        with Image.new('RGB',(117,96)) as crop:
            self.assertIsNone(reader(crop,(1280,720)))

    def test_malformed_extension_rejected_as_invalid_candidate(self):
        for field in ('quantity_kind','quantity_provenance'):
            payload=self.payload();payload['entries'][0][field]=[]
            with self.assertRaises(ScannerError) as raised:ScannerSessionService._validated_payload('inventory',payload)
            self.assertEqual(raised.exception.code,'invalid_candidate')

    def test_shared_synthetic_contract_fixture(self):
        from jsonschema import Draft202012Validator
        root=Path(__file__).resolve().parents[2]
        schema=json.loads((root/'contracts/inventory-quantity-review-v1.schema.json').read_text())
        fixture=json.loads((root/'contracts/fixtures/inventory_quantity_review_v1.json').read_text())
        Draft202012Validator.check_schema(schema)
        for case in fixture['cases']:
            for role in ('producer','approved'):
                Draft202012Validator({**schema,'$ref':'#/$defs/'+role}).validate(case[role])
            identity = self.row()
            if case['producer']['quantity_kind'] == 'unseen_saved':
                identity['observed_slot'] = None
            original=dict(identity,**case['producer']);approved=dict(identity,**case['approved'])
            validate_review({'entries':[original]},{'entries':[approved]},approve=True)
        wrong=dict(fixture['cases'][2]['producer'],quantity='27000')
        self.assertFalse(Draft202012Validator({**schema,'$ref':'#/$defs/producer'}).is_valid(wrong))

if __name__=='__main__':unittest.main()
