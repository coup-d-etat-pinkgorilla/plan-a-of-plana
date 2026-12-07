from unittest.mock import Mock,patch
import unittest
from core.backend_process import _LazyScannerService,_has_windows_targets
from core.scanner_session import ScannerError


class EmptyTargetDiscoveryTests(unittest.TestCase):
    def test_no_game_still_checks_assets_each_time_without_constructing_decoders(self):
        factory=Mock(side_effect=AssertionError('no game needs no native decoders'))
        ready=Mock(return_value={'ready':True,'asset_count':3052})
        probe=Mock(return_value=False)
        lazy=_LazyScannerService(factory,recognition_status=ready,target_presence_probe=probe)
        self.addCleanup(lazy.close)
        self.assertEqual([],lazy.targets());self.assertEqual([],lazy.targets())
        self.assertEqual(2,ready.call_count);self.assertEqual(2,probe.call_count);factory.assert_not_called()
        lazy.close()
        with self.assertRaises(RuntimeError):lazy.targets()
        self.assertEqual(2,probe.call_count)

    def test_no_game_cannot_bypass_missing_or_invalid_asset_status(self):
        for status in ({'ready':False},{'ready':1},None):
            factory=Mock(side_effect=ScannerError('asset_manifest_invalid','required catalog missing'))
            lazy=_LazyScannerService(factory,recognition_status=lambda:status,target_presence_probe=lambda:False)
            try:
                with self.subTest(status=status),self.assertRaises(ScannerError) as caught:lazy.targets()
                self.assertEqual('asset_manifest_invalid',caught.exception.code);factory.assert_called_once_with()
            finally:lazy.close()

    def test_present_game_keeps_native_initialization_before_target_response_and_once_only(self):
        scanner=Mock();target={'target_id':'fixture','title':'synthetic','status':'ready','dpi':120}
        scanner.targets.return_value=[target];factory=Mock(return_value=scanner)
        probe=Mock(return_value=True);ready=Mock(side_effect=AssertionError('present path keeps original factory gate'))
        sink=Mock();lazy=_LazyScannerService(factory,recognition_status=ready,target_presence_probe=probe)
        lazy.set_event_sink(sink)
        try:
            self.assertEqual([target],lazy.targets());self.assertEqual([target],lazy.targets())
            factory.assert_called_once_with();probe.assert_called_once_with();ready.assert_not_called()
            scanner.set_event_sink.assert_called_once_with(sink)
        finally:lazy.close()
        scanner.close.assert_called_once_with()

    def test_metadata_probe_closes_adapter_even_when_enumeration_fails(self):
        for value in ([],[{'target_id':'synthetic'}],ScannerError('target_provider_failed','synthetic error')):
            adapter=Mock()
            if isinstance(value,Exception):adapter.side_effect=value
            else:adapter.return_value=value
            with self.subTest(value=value),patch('core.windows_scanner_adapter.WindowsCaptureInputAdapter',return_value=adapter):
                if isinstance(value,Exception):
                    with self.assertRaises(ScannerError):_has_windows_targets()
                else:self.assertIs(bool(value),_has_windows_targets())
                adapter.close.assert_called_once_with()
                adapter.capture.assert_not_called();adapter.click.assert_not_called();adapter.press_key.assert_not_called()

if __name__=='__main__':unittest.main()
