from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock

from core.application_protocol_v1 import ApplicationProtocolV1
from core.asset_preparation import OperationGate, PreparationGuardedScanner
from core.backend_process import _LazyScannerService


class LazyNativeScannerTests(unittest.TestCase):
    def test_saved_review_survives_catalog_preparation_and_native_retry(self):
        from core.scanner_runtime import build_review_service
        from core.scanner_session import ScannerError
        from core.repository_store import JsonRepository
        from core.student_portrait_pack import CLIENT_CATALOG_MEMBER
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            profile = JsonRepository(root).create_profile("fixture", "review-cold-start")["profile"]["profile_id"]
            status = lambda: {"ready":False,"missing":[CLIENT_CATALOG_MEMBER],"corrupt":[]}
            native = Mock(side_effect=ScannerError("asset_manifest_invalid", "missing catalog"))
            lazy = _LazyScannerService(native, recognition_status=status, target_presence_probe=lambda:False,
                                       review_factory=lambda:build_review_service(root, status))
            self.addCleanup(lazy.close)
            restored = lazy.pending_students(profile)
            self.assertEqual([], lazy.targets())
            native.assert_not_called()
            handle = restored["session"]
            with self.assertRaises(ScannerError):
                lazy.start("student","fixture")
            owner = native.call_args.kwargs["session"]
            lazy.invalidate()
            self.assertEqual("completed",lazy.snapshot(handle["session_id"],handle["generation"])["terminal"])
            def prepare(session):
                self.assertIs(owner,session)
                session.bind_capture(target_provider=lambda:[],student_matcher=Mock(),inventory_matcher=Mock(),
                                     asset_status=lambda:{"ready":True})
                return session
            native.side_effect = prepare
            with self.assertRaises(ScannerError) as caught:
                lazy.start("student","absent")
            self.assertEqual("target_not_found",caught.exception.code)
            self.assertEqual("completed",lazy.snapshot(handle["session_id"],handle["generation"])["terminal"])
            self.assertEqual(2,native.call_count)

    def test_account_requests_and_close_do_not_load_native_templates(self):
        factory = Mock(side_effect=AssertionError('native initialization during account request'))
        lazy = _LazyScannerService(factory)
        guarded = PreparationGuardedScanner(lazy, OperationGate())
        with tempfile.TemporaryDirectory(prefix='ba-lazy-scanner-') as root:
            app = ApplicationProtocolV1(storage_root=Path(root), scanner_service=guarded)
            app.bind_event_sink(lambda _event: None)
            try:
                response = app.handle({'protocol': 1, 'id': 'account', 'type': 'request',
                    'method': 'repository.profile.list', 'payload': {}})
                self.assertNotIn('error', response['payload'])
            finally:
                app.close()
        factory.assert_not_called()

    def test_first_scanner_request_builds_once_and_forwards_current_event_sink(self):
        scanner = Mock()
        scanner.list_targets.return_value = {'targets': []}
        factory = Mock(return_value=scanner)
        lazy = _LazyScannerService(factory)
        first, second = Mock(), Mock()
        lazy.set_event_sink(first)
        self.assertEqual(lazy.list_targets(), {'targets': []})
        lazy.set_event_sink(second)
        lazy.list_targets()
        factory.assert_called_once_with()
        self.assertEqual(scanner.set_event_sink.call_args_list[0].args, (first,))
        self.assertEqual(scanner.set_event_sink.call_args_list[-1].args, (second,))
        lazy.close()
        lazy.close()
        scanner.close.assert_called_once_with()
        with self.assertRaises(RuntimeError):
            lazy.list_targets()

    def test_factory_failure_remains_retryable_without_retaining_half_initialized_service(self):
        scanner = Mock()
        factory = Mock(side_effect=[OSError('temporary initialization failure'), scanner])
        lazy = _LazyScannerService(factory)
        with self.assertRaises(OSError):
            lazy.list_targets()
        lazy.list_targets()
        self.assertEqual(factory.call_count, 2)
        lazy.close()

    def test_event_binding_failure_closes_partial_service(self):
        scanner = Mock()
        scanner.set_event_sink.side_effect = RuntimeError('binding failed')
        lazy = _LazyScannerService(Mock(return_value=scanner))
        with self.assertRaises(RuntimeError):
            lazy.list_targets()
        scanner.close.assert_called_once_with()
        self.assertIsNone(lazy._scanner)


if __name__ == '__main__':
    unittest.main()
