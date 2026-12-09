"""Alpha1.1 cold readiness timed out while constructing unused native decoders."""
from threading import RLock
import unittest
from unittest.mock import Mock,patch

from core.asset_preparation import AssetPreparationService,OperationGate,PreparationGuardedScanner
from core.backend_process import _LazyScannerService
from core.scanner_protocol_v1 import ScannerProtocolV1


class ScannerReadinessX2RTests(unittest.TestCase):
    def test_wire_readiness_does_not_initialize_native_runtime(self):
        status={'ready':True,'missing':[],'corrupt':[],'asset_count':3}
        factory=Mock(side_effect=AssertionError('readiness initialized native decoders'))
        check=Mock(return_value=status)
        scanner=_LazyScannerService(factory,recognition_status=check)
        guarded=PreparationGuardedScanner(scanner,OperationGate())
        self.addCleanup(scanner.close)
        response=ScannerProtocolV1(guarded).handle({'protocol':1,'id':'r','type':'request',
            'method':'scanner.recognition.status','payload':{}})
        self.assertEqual(status,response['payload'])
        factory.assert_not_called();check.assert_called_once_with()

    def test_readiness_is_fresh_for_missing_corrupt_and_repaired_assets(self):
        states=[{'ready':False,'missing':['templates/a.png'],'corrupt':[]},
                {'ready':False,'missing':[],'corrupt':['templates/a.png']},
                {'ready':True,'missing':[],'corrupt':[]}]
        factory=Mock();check=Mock(side_effect=states)
        scanner=_LazyScannerService(factory,recognition_status=check)
        for expected in states:self.assertEqual(expected,scanner.recognition_status())
        scanner.invalidate()
        factory.assert_not_called();scanner.close()
        with self.assertRaises(RuntimeError):scanner.recognition_status()
        self.assertEqual(3,check.call_count)

    def test_failed_readiness_remains_retryable_without_partial_runtime(self):
        factory=Mock();check=Mock(side_effect=[OSError('unavailable'),{'ready':True}])
        scanner=_LazyScannerService(factory,recognition_status=check)
        self.addCleanup(scanner.close)
        with self.assertRaises(OSError):scanner.recognition_status()
        self.assertEqual({'ready':True},scanner.recognition_status())
        self.assertIsNone(scanner._scanner);factory.assert_not_called()

    def test_legacy_factory_and_first_target_request_keep_native_lifecycle(self):
        runtime=Mock();runtime.recognition_status.return_value={'ready':True}
        factory=Mock(return_value=runtime)
        legacy=_LazyScannerService(factory)
        self.assertEqual({'ready':True},legacy.recognition_status())
        factory.assert_called_once_with();legacy.close()
        runtime.close.assert_called_once_with()
        factory.reset_mock();runtime.reset_mock()
        scanner=_LazyScannerService(factory,recognition_status=lambda:{'ready':True})
        scanner.recognition_status();factory.assert_not_called()
        scanner.targets();scanner.targets();factory.assert_called_once_with()
        scanner.close();runtime.close.assert_called_once_with()

    def test_preparation_verifies_the_selected_root_without_decoders(self):
        preparation=object.__new__(AssetPreparationService)
        # Gate 25-d B1: recognition_status reads the job state and its memo under the lock; no job runs here.
        preparation._lock=RLock();preparation._job=None;preparation._generation=0;preparation._recognition_memo=None
        preparation.native_builder=None
        preparation.selected_game_path=Mock()
        with patch('core.recognition_assets.RecognitionAssetCatalog') as catalog:
            catalog.return_value.verify.return_value={'ready':False,'missing':['a'],'corrupt':[]}
            self.assertEqual({'ready':False,'missing':['a'],'corrupt':[]},preparation.recognition_status())
            catalog.assert_called_once_with(game_finder=preparation.selected_game_path)
            catalog.return_value.verify.assert_called_once_with()


if __name__=='__main__':unittest.main()
