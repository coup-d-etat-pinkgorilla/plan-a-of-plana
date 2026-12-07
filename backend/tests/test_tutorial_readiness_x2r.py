from pathlib import Path
from contextlib import ExitStack
import tempfile,unittest
from unittest.mock import Mock
from core.repository_store import JsonRepository
from core.tutorial_runtime import TutorialApplicationProtocol


class TutorialReadinessX2RTests(unittest.TestCase):
    def test_empty_user_without_game_or_catalog_can_run_the_selected_virtual_scenario(self):
        with ExitStack() as resources:
            directory=resources.enter_context(tempfile.TemporaryDirectory(prefix='synthetic-tutorial-readiness-'))
            root=Path(directory);repo=JsonRepository(root)
            pid=repo.create_profile('Synthetic only','synthetic')['profile']['profile_id']
            native=Mock(side_effect=AssertionError('virtual tutorial requested a native application'))
            app=TutorialApplicationProtocol(storage_root=root,real_factory=native)
            resources.callback(app.close)
            def call(method,payload=None):
                response=app.handle({'protocol':1,'type':'request','id':'r','method':method,'payload':payload or {}})
                self.assertNotIn('error',response['payload'],response)
                return response['payload']
            practice=call('repository.practice.create',{'origin_profile_id':pid,
                'expected_origin_revision':repo.get_state(pid)['revision'],'idempotency_key':'practice'})['practice']
            status=call('scanner.recognition.status')
            self.assertTrue(status['ready']);self.assertEqual([],status['missing']);self.assertEqual([],status['corrupt'])
            target=call('scanner.target.list')['targets'][0]
            start=call('scanner.session.start',{'scan_kind':'student','target_id':target['target_id'],
                'profile_id':practice['profile_id'],'student_scan_mode':'full','include_diagnostics':True})
            app._practice().scanner_service.wait(start['session_id'])
            snapshot=call('scanner.session.snapshot',{'session_id':start['session_id'],'generation':start['generation'],'include_diagnostics':True})
            self.assertEqual('completed',snapshot['terminal']);self.assertEqual(9,len(snapshot['candidates']))
            self.assertTrue(snapshot['termination']['coverage_complete'])
            self.assertEqual(9,snapshot['termination']['total_students'])
            self.assertFalse((root/'recognition-assets').exists())
            native.assert_not_called()


if __name__=='__main__':unittest.main()
