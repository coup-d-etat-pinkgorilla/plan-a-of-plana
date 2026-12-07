"""The fixed virtual scan must expose six changed rows for ordinary bulk apply."""
from copy import deepcopy
from pathlib import Path
import tempfile,unittest
from unittest.mock import Mock
from core.repository_store import JsonRepository
from core.tutorial_dataset import tutorial_dataset
from core.tutorial_runtime import TutorialApplicationProtocol


class TutorialBulkValidationTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(prefix='synthetic-tutorial-bulk-')
        self.addCleanup(self.temp.cleanup);self.root=Path(self.temp.name)
        self.repo=JsonRepository(self.root)
        self.origin=self.repo.create_profile('Synthetic origin','origin')['profile']['profile_id']
        self.original={p.relative_to(self.root).as_posix():p.read_bytes()
                       for p in self.root.rglob('*') if p.is_file()}
        self.native=Mock(side_effect=AssertionError('virtual practice initialized native resources'))
        self.app=TutorialApplicationProtocol(storage_root=self.root,real_factory=self.native)
        self.addCleanup(self.app.close)
        self.practice=self.call('repository.practice.create',{'origin_profile_id':self.origin,
            'expected_origin_revision':self.repo.get_state(self.origin)['revision'],'idempotency_key':'practice'})['practice']
        started=self.call('scanner.session.start',{'scan_kind':'student',
            'target_id':'tutorial:1280x720','profile_id':self.practice['profile_id'],'student_scan_mode':'full'})
        self.session={key:started[key] for key in ('session_id','generation')}
        self.app._practice().scanner_service.wait(self.session['session_id'])
        self.rows=self.call('scanner.session.snapshot',self.session)['candidates']

    def call(self,method,payload):
        response=self.app.handle({'protocol':1,'type':'request','id':'r','method':method,'payload':payload})['payload']
        self.assertNotIn('error',response,response);return response

    def validation(self,row):
        return next(e for e in row['evidence'] if e['field']=='student_stat_validation')

    def test_nine_rows_keep_six_changed_bulk_candidates_one_new_and_two_review(self):
        examples=tutorial_dataset()['student_examples']
        self.assertEqual(9,len(self.rows))
        for row,example in zip(self.rows,examples):
            with self.subTest(student=row['payload']['student_id']):
                verdict=self.validation(row)
                self.assertEqual('suspicious' if example['review_required'] else 'verified',verdict['status'])
                self.assertEqual(example['review_required'],row['review_required'])
                self.assertTrue(verdict['details']['synthetic'])
                self.assertEqual('tutorial_fixture',verdict['details']['validation_kind'])
        changed=[row for row,example in zip(self.rows,examples) if example['classification']=='changed']
        self.assertEqual(6,len(changed));revision=self.practice['revision']
        for index,row in enumerate(changed):
            result=self.call('scanner.candidate.commit',{**self.session,'candidate_id':row['candidate_id'],
                'candidate_revision':row['revision'],'profile_id':self.practice['profile_id'],
                'expected_repository_revision':revision,'idempotency_key':f'bulk-{index}'})
            revision=result['revision']
        state=self.call('repository.state.get',{'profile_id':self.practice['profile_id']})
        expected={r['student_id']:r['values']['level'] for r in [e['student'] for e in examples[:6]]}
        self.assertEqual(expected,{r['student_id']:r['values']['level'] for r in state['students']})
        for row in self.rows[-2:]:
            response=self.app.handle({'protocol':1,'type':'request','id':'blocked','method':'scanner.candidate.commit',
                'payload':{**self.session,'candidate_id':row['candidate_id'],'candidate_revision':row['revision'],
                'profile_id':self.practice['profile_id'],'expected_repository_revision':revision,'idempotency_key':row['candidate_id']}})
            self.assertEqual('review_required',response['payload']['error']['code'])
        self.native.assert_not_called()
        self.assertFalse((self.root/'recognition-assets').exists())
        for n,b in self.original.items():self.assertEqual(b,(self.root/n).read_bytes())

    def test_editing_a_fixed_value_invalidates_and_restoring_it_revalidates(self):
        row=self.rows[0];edited=deepcopy(row['payload']);edited['values']['level']+=1
        def review(candidate,payload):
            return self.call('scanner.candidate.review',{**self.session,'candidate_id':candidate['candidate_id'],
                'expected_candidate_revision':candidate['revision'],'candidate_payload':payload,'approve':False,
                'reason':'edited_and_revalidated_in_scan_page','confirmed_fields':[]})['candidate']
        changed=review(row,edited)
        self.assertEqual('dependency_missing',self.validation(changed)['status']);self.assertTrue(changed['review_required'])
        restored=review(changed,row['payload'])
        self.assertEqual('verified',self.validation(restored)['status']);self.assertFalse(restored['review_required'])
        self.native.assert_not_called()


if __name__=='__main__':unittest.main()
