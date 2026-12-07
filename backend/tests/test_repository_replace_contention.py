import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from core import repository_transaction as tx
from core.repository_store import JsonRepository, RepositoryError
from core.scanner_session import ScannerError
import test_scanner_commit_history_sfb2b as history_cases


class RepositoryReplaceContentionTests(unittest.TestCase):
    def test_other_errors_propagate_without_waiting(self):
        for error in (PermissionError("generic denial"), FileNotFoundError("missing"), OSError("storage error")):
            with self.subTest(error=type(error).__name__), patch.object(os, "replace", side_effect=error) as replace:
                with patch.object(tx.time, "sleep") as sleep, self.assertRaises(type(error)) as caught:
                    tx.replace_repository_file(Path("sample.tmp"), Path("sample.json"))
                self.assertIs(caught.exception, error)
                replace.assert_called_once()
                sleep.assert_not_called()

    @unittest.skipUnless(os.name == "nt", "Windows sharing modes")
    def test_only_retryable_windows_codes_repeat_the_same_rename(self):
        for code in (5, 32, 33, 19):
            with self.subTest(code=code):
                error = PermissionError("synthetic failure")
                error.winerror = code
                with patch.object(os, "replace", side_effect=error) as replace, patch.object(tx.time, "sleep") as sleep:
                    with self.assertRaises(PermissionError) as caught:
                        tx.replace_repository_file(Path("one.tmp"), Path("one.json"))
                    self.assertIs(caught.exception, error)
                    count = 1 if code == 19 else 5
                    self.assertEqual(count, replace.call_count)
                    self.assertEqual(count-1, sleep.call_count)
                    self.assertEqual(1, len({call.args for call in replace.call_args_list}))

    @unittest.skipUnless(os.name == "nt", "Windows sharing modes")
    def test_transient_open_handle_preserves_scan_receipt_across_replay(self):
        fixture = history_cases.ScannerCommitHistoryIntegrationTests()
        self.addCleanup(fixture.doCleanups)
        fixture.setUpClass()
        repo, port, service, request, _ = fixture.setup_case()
        path = repo._profile_path(request["profile_id"])
        replace = os.replace
        attempts = []
        def file_temporarily_in_use(source, destination):
            if destination == path and not attempts:
                attempts.append(source)
                with destination.open("rb"), self.assertRaises(PermissionError) as caught:
                    replace(source, destination)
                raise caught.exception
            if destination == path:
                attempts.append(source)
            return replace(source, destination)
        with patch.object(os, "replace", file_temporarily_in_use):
            first = service.commit(**request)
            self.assertEqual(first, service.commit(**request))
        self.assertEqual(2, len(attempts))
        self.assertEqual(attempts[0], attempts[1])
        self.assertEqual(1, len(port.calls))
        stored = JsonRepository(repo.root)._profile(request["profile_id"])
        self.assertEqual(2, stored["revision"])
        self.assertEqual(1, stored["current_history"]["total_counts"]["scan"])

    @unittest.skipUnless(os.name == "nt", "Windows sharing modes")
    def test_persistent_handle_preserves_old_state_then_same_commit_recovers(self):
        fixture = history_cases.ScannerCommitHistoryIntegrationTests()
        self.addCleanup(fixture.doCleanups)
        fixture.setUpClass()
        repo, _, service, request, _ = fixture.setup_case()
        path = repo._profile_path(request["profile_id"])
        prior = path.read_bytes()
        with path.open("rb"), self.assertRaises((RepositoryError, ScannerError)):
            service.commit(**request)
        self.assertEqual(prior, path.read_bytes())
        self.assertEqual(2, service.commit(**request)["revision"])
        self.assertEqual(2, service.commit(**request)["revision"])
        stored = repo._profile(request["profile_id"])
        self.assertEqual(1, stored["current_history"]["total_counts"]["scan"])
        self.assertFalse((repo.root/tx.JOURNAL).exists())
        self.assertEqual([], list(repo.root.rglob("*.tmp")))
