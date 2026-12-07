from contextlib import ExitStack
from pathlib import Path
import tempfile,unittest
from unittest.mock import Mock
from core.application_protocol_v1 import ApplicationProtocolV1
from core.asset_preparation import OperationGate,PreparationGuardedScanner
from core.backend_process import _LazyScannerService
from core.scanner_session import ScannerError
from core.tutorial_runtime import TutorialApplicationProtocol


class AccountReadinessQueueX2RTests(unittest.TestCase):
    def test_account_creation_after_ready_or_failed_asset_probe_never_loads_native_decoders(self):
        for failure in (False,True):
            with self.subTest(failure=failure),ExitStack() as resources:
                root=Path(resources.enter_context(tempfile.TemporaryDirectory(prefix='synthetic-account-probe-')))
                native=Mock(side_effect=AssertionError('account path initialized native decoders'))
                status=Mock(side_effect=ScannerError('asset_manifest_invalid','unavailable')) if failure else Mock(return_value={'ready':True,'missing':[],'corrupt':[]})
                lazy=_LazyScannerService(native,recognition_status=status)
                app=TutorialApplicationProtocol(storage_root=root,real_factory=lambda:ApplicationProtocolV1(
                    storage_root=root,scanner_service=PreparationGuardedScanner(lazy,OperationGate())))
                resources.callback(app.close)
                def call(method,payload):return app.handle({'protocol':1,'type':'request','id':'r','method':method,'payload':payload})['payload']
                readiness=call('scanner.recognition.status',{})
                if failure:self.assertEqual('asset_manifest_invalid',readiness['error']['code'])
                else:self.assertTrue(readiness['ready'])
                created=call('repository.profile.create',{'display_name':'Synthetic account','idempotency_key':'new-account'})
                self.assertNotIn('error',created);self.assertTrue(created['profile']['selected'])
                native.assert_not_called();status.assert_called_once_with()


if __name__=='__main__':unittest.main()
