"""Storage isolation against a synthetic, contaminated parent environment."""
import io
from hashlib import sha256
import os
from pathlib import Path
import tempfile
import subprocess
import sys
import unittest
from unittest.mock import patch

from tools.run_isolated_tests import BACKEND, RecordedResult, isolated_environment


class TestStorageIsolationTests(unittest.TestCase):
    def test_runner_replaces_application_overrides_without_logging_parent_values(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            parent = dict(PATH='synthetic-path', BA_PLANNER_USER_DIR='unused-parent',
                          BA_PLANNER_STORAGE_ROOT='unused-parent', LOCALAPPDATA='unused-parent',
                          BA_PLANNER_EXTRACTED_ASSET_DIR='unused-parent',
                          BA_PLANNER_ASSET_DIR='unused-parent', BA_PLANNER_V6_DIR='unused-parent')
            env = isolated_environment(root, parent)
            for key in ('BA_PLANNER_USER_DIR','BA_PLANNER_STORAGE_ROOT','LOCALAPPDATA','APPDATA'):
                self.assertTrue(Path(env[key]).is_relative_to(root), key)
            self.assertEqual(Path(env['TEMP']), root.parent)
            self.assertEqual(env['TMP'], env['TEMP'])
            self.assertEqual(env['PATH'], parent['PATH'])
            self.assertNotIn('BA_PLANNER_DISABLE_GAME_DISCOVERY', env)
            self.assertNotIn('BA_PLANNER_ASSET_DIR', env)
            self.assertNotIn('BA_PLANNER_EXTRACTED_ASSET_DIR', env)
            self.assertNotIn('BA_PLANNER_V6_DIR', env)
            self.assertEqual(parent['BA_PLANNER_STORAGE_ROOT'], 'unused-parent')

    def test_fixture_script_child_imports_current_backend(self):
        with tempfile.TemporaryDirectory(prefix='ba-tsi-child-') as temporary:
            root = Path(temporary)
            script = root/'probe.py'
            script.write_text('import core; print(core.__file__)\n', encoding='utf-8')
            process = subprocess.run([sys.executable, '-B', str(script)], cwd=root,
                env=isolated_environment(root), capture_output=True, text=True, timeout=10)
            self.assertEqual(process.returncode, 0, process.stderr)
            self.assertEqual(Path(process.stdout.strip()).resolve(), (BACKEND/'core/__init__.py').resolve())

    def test_timing_receipt_records_subtest_failure_as_failure(self):
        class FailingSubtest(unittest.TestCase):
            def runTest(self):
                with self.subTest(field='synthetic'):
                    self.fail('synthetic failure')
        result = unittest.TextTestRunner(stream=io.StringIO(), resultclass=RecordedResult).run(
            unittest.TestSuite([FailingSubtest()]))
        self.assertFalse(result.wasSuccessful())
        self.assertEqual(result.records[0]['outcome'], 'FAIL')
        self.assertLessEqual(result.records[0]['started_utc'], result.records[0]['ended_utc'])

    def test_existing_backend_probes_do_not_write_parent_storage(self):
        names = [
            'test_inventory_protocol.InventoryProtocolTests.test_real_stdio_process_serves_catalog_and_shortages',
            'test_student_catalog.StudentCatalogTests.test_catalog_rejects_payload_and_real_process_serves_list',
            'test_stdio_protocol_server.StdioServerTests.test_real_module_process_round_trip',
            'test_scanner_stdio_transport.ScannerStdioTransportTests.test_real_process_serves_asset_readiness_and_windows_target_list',
            'test_backend_warmup.BackendWarmupTests.test_application_warms_before_publishing_normal_protocol_and_keeps_scanner_lazy',
            'test_backend_warmup.BackendWarmupTests.test_application_startup_and_profile_probe_do_not_construct_native_scanner',
        ]
        with tempfile.TemporaryDirectory(prefix='ba-isolation-parent-') as temporary:
            root = Path(temporary)
            parent = isolated_environment(root)
            for key in ('BA_PLANNER_USER_DIR','BA_PLANNER_STORAGE_ROOT','LOCALAPPDATA'):
                Path(parent[key]).mkdir(parents=True, exist_ok=True)
            def snapshot():
                return sorted((str(path.relative_to(root)), path.stat().st_mtime_ns,
                               sha256(path.read_bytes()).hexdigest() if path.is_file() else None)
                              for path in (root, *root.rglob('*')))
            before = snapshot()
            for name in names:
                with self.subTest(probe=name), patch.dict(os.environ, parent, clear=True):
                    suite = unittest.defaultTestLoader.loadTestsFromName(name)
                    result = unittest.TestResult()
                    suite.run(result)
                    self.assertEqual(result.testsRun, 1)
                    self.assertTrue(result.wasSuccessful(), result.errors + result.failures)
                    self.assertEqual(snapshot(), before)


if __name__ == '__main__':
    unittest.main()
