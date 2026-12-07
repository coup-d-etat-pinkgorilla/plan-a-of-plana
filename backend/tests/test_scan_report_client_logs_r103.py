"""R-103 (CM 2026-12-04 14:00): report ZIPs carry the app's engine log files, masked again.

All names, folders and secrets below are synthetic. Logs are read only when a folder is wired.
"""
from io import BytesIO, StringIO
from pathlib import Path
from types import SimpleNamespace
import base64
import hashlib
import json
import os
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

from core.application_protocol_v1 import ApplicationProtocolV1
from core.report_client_logs import (LOG_NAMES, MAX_LOG_BYTES, TRUNCATED, _Masker, client_log_files)
from core.runtime_paths import BACKEND_DIR
from core.scan_report import export_session, replay_zip
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScannerError, ScannerSessionService

CONTEXT = {'app_version': '0.1.0', 'data_version_id': 'jp-1.73.0', 'asset_version': 'v1',
           'window_size': [1280, 720], 'dpi': 96, 'scan_profile': 'single'}
ENV = {'USERPROFILE': 'C:\\Users\\Tester Kim', 'LOCALAPPDATA': 'C:\\Users\\Tester Kim\\AppData\\Local',
       'APPDATA': 'C:\\Users\\Tester Kim\\AppData\\Roaming', 'TEMP': 'C:\\Users\\TESTER~1\\AppData\\Local\\Temp',
       'USERNAME': 'Tester Kim', 'COMPUTERNAME': 'DESKTOP-SECRET7', 'USERDOMAIN': 'DESKTOP-SECRET7'}
SECRETS = ('Tester', 'TESTER', 'tester', 'SECRET7', '홍길동', 'NAS-SECRET', 'hunter2', 'abc123', 'xyz789')


def log_text(*lines):
    return '\n'.join(['Plan A of Plana backend log v1', 'written=2026-12-04T06:00:00.000Z', 'protocol=1',
                      'connection=disconnected', 'process_generation=2', 'lifecycle:', *lines, ''])


class MaskTests(unittest.TestCase):
    def test_folders_names_and_secrets_are_masked_and_file_names_stay(self):
        mask = _Masker(Path('D:\\PlanData\\BA'), ENV)
        app_file = str(BACKEND_DIR / 'core' / 'scanner_session.py')
        text = '\n'.join([
            'File "C:\\Users\\Tester Kim\\AppData\\Local\\Plan A of Plana\\app\\backend\\core\\x.py", line 12',
            'log D:\\PlanData\\BA\\logs\\backend-stderr.log',
            'game E:\\Games\\홍길동\\BlueArchive\\BlueArchive.exe started',
            'share \\\\NAS-SECRET\\home$\\tester\\x.txt',
            'host desktop-secret7 user tester kim',
            'token=abc123 --password hunter2 Authorization: Bearer xyz789',
            'temp C:\\Users\\TESTER~1\\AppData\\Local\\Temp\\ba\\a.tmp',
            "repr 'C:\\\\Users\\\\Tester Kim\\\\AppData' and \\\\?\\C:\\Users\\Tester Kim\\y.txt",
            'other C:\\Users\\Someone Else\\file.txt',
            'source ' + app_file,
            'url https://example.invalid/a/b keeps C:\\ and scanner scale: dpi=144 (150%) client=1280x720',
        ])
        masked = mask(text)
        for secret in SECRETS + ('Someone', 'PlanData', 'Games'):
            self.assertNotIn(secret, masked)
        lines = masked.split('\n')
        self.assertTrue(lines[0].startswith('File "%LOCALAPPDATA%\\Plan A of Plana\\app\\backend\\core\\x.py"'), lines[0])
        self.assertEqual('log <user-folder>\\logs\\backend-stderr.log', lines[1])
        self.assertEqual('game E:\\<path>\\BlueArchive.exe started', lines[2])
        self.assertEqual('share <unc-path>', lines[3])
        self.assertEqual('host <computer-name> user <user-name>', lines[4])
        self.assertNotIn('Bearer xyz', lines[5])
        self.assertIn('token=<redacted>', lines[5])
        self.assertTrue(lines[6].endswith('\\a.tmp'), lines[6])
        self.assertIn('%USERPROFILE%\\file.txt', lines[8])
        self.assertEqual('source <app>' + app_file[len(str(BACKEND_DIR.parent)):], lines[9])
        self.assertIn('https://example.invalid/a/b keeps C:\\ and scanner scale: dpi=144 (150%) client=1280x720',
                      lines[10])

    def test_app_masked_profile_forms_and_short_or_placeholder_like_names(self):
        user = Path(ENV['LOCALAPPDATA']) / 'BA Planner' / 'v7'
        masked = _Masker(user, ENV)('%USERPROFILE%\\AppData\\Local\\BA Planner\\v7\\repository\\x.json')
        self.assertEqual('<user-folder>\\repository\\x.json', masked)
        env = {**ENV, 'USERNAME': 'user', 'COMPUTERNAME': 'ab', 'USERDOMAIN': 'path'}
        mask = _Masker(Path('D:\\PlanData\\BA'), env)
        masked = mask('D:\\PlanData\\BA\\x %USERPROFILE%\\c E:\\a\\b.txt user ab path')
        self.assertEqual('<user-folder>\\x %USERPROFILE%\\c E:\\<path>\\b.txt <user-name> ab <user-domain>', masked)
        # Folder names may hold spaces, so a later drive-less `\` path on the same line folds into
        # `<path>` with them: more is hidden, never less (a `:` of a next drive path stops it).
        self.assertEqual('E:\\<path>\\c', mask('E:\\a\\b.txt %USERPROFILE%\\c'))
        self.assertEqual('E:\\<path>\\b.txt to F:\\<path>\\d.txt', mask('E:\\a\\b.txt to F:\\c\\d.txt'))


class FileTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='ba-r103-')
        self.addCleanup(temp.cleanup)
        self.logs = Path(temp.name) / 'user' / 'logs'
        self.logs.mkdir(parents=True)

    def test_nothing_is_read_without_a_wired_folder_or_files(self):
        self.assertEqual({}, client_log_files(None))
        self.assertEqual({}, client_log_files(self.logs / 'missing'))
        self.assertEqual({}, client_log_files(self.logs))
        (self.logs / LOG_NAMES[0]).mkdir()  # not a regular file
        self.assertEqual({}, client_log_files(self.logs))

    def test_present_files_are_masked_utf8_with_lf_and_controls_replaced(self):
        (self.logs / LOG_NAMES[1]).write_bytes(
            log_text('- g1: started C:\\Users\\Tester Kim\\x.log', '- bad \xff\x00 byte').encode('utf-8')
            .replace(b'\n', b'\r\n').replace('\xff'.encode('utf-8'), b'\xff'))
        files = client_log_files(self.logs, ENV)
        self.assertEqual(['client/backend-stderr.previous.log'], list(files))
        text = files['client/backend-stderr.previous.log'].decode('utf-8')
        self.assertNotIn('\r', text)
        self.assertNotIn('\x00', text)
        self.assertNotIn('Tester', text)
        self.assertIn('- g1: started %USERPROFILE%\\x.log', text)
        self.assertIn('- bad \ufffd? byte', text)

    def test_long_files_keep_only_the_newest_whole_lines_within_64_kib(self):
        lines = ['- line %06d %s' % (n, 'x' * 40) for n in range(12000)]  # about 650 KB
        (self.logs / LOG_NAMES[0]).write_text(log_text(*lines), encoding='utf-8')
        raw = client_log_files(self.logs, ENV)['client/backend-stderr.log']
        self.assertLessEqual(len(raw), MAX_LOG_BYTES)
        text = raw.decode('utf-8').split('\n')
        self.assertEqual(TRUNCATED, text[0])
        self.assertRegex(text[1], r'^- line \d{6} x{40}$')
        self.assertEqual(lines[-1], text[-2])
        self.assertEqual('', text[-1])
        small = log_text('- g1: started')
        (self.logs / LOG_NAMES[0]).write_text(small, encoding='utf-8')
        self.assertEqual(small.encode('utf-8'), client_log_files(self.logs, ENV)['client/backend-stderr.log'])


class ReportTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='ba-r103-report-')
        self.addCleanup(temp.cleanup)
        self.logs = Path(temp.name) / 'user' / 'logs'
        self.logs.mkdir(parents=True)
        (self.logs / LOG_NAMES[0]).write_text(log_text('stderr:', '- C:\\Users\\Tester Kim\\a.py boom'),
                                              encoding='utf-8')
        (self.logs / LOG_NAMES[1]).write_text(log_text('- g1: exited'), encoding='utf-8')

    def service(self):
        payload = {'version': 1, 'student_id': 'shiroko', 'values': {'level': 90}}
        rows = [{'payload': payload, 'evidence': []}, {'payload': {**payload, 'student_id': 'akane'}, 'evidence': []}]
        ids = iter(['session', 'selected', 'other'])
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'title': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: rows, inventory_matcher=lambda *_: rows,
            id_factory=lambda: next(ids), asset_status=lambda: {'ready': True}, repository=None)
        self.addCleanup(service.close)
        service.start('student', 'fixture')
        service.wait('session')
        return service

    @staticmethod
    def members(raw):
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            return {name: archive.read(name) for name in archive.namelist()}

    @staticmethod
    def rezip(files):
        manifest = json.loads(files['manifest.json'])
        manifest['files'] = {name: {'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest()}
                             for name, raw in sorted(files.items()) if name != 'manifest.json'}
        files = {**files, 'manifest.json': json.dumps(manifest).encode('utf-8')}
        out = BytesIO()
        with zipfile.ZipFile(out, 'w') as archive:
            for name, raw in sorted(files.items()):
                archive.writestr(name, raw)
        return out.getvalue()

    def test_wired_export_binds_both_masked_logs_and_replays(self):
        service = self.service()
        with patch.dict(os.environ, ENV):
            result = export_session(service, 'session', 1, ['selected'], False, 'note', CONTEXT,
                                    client_log_dir=self.logs)
        raw = base64.b64decode(result['zip_base64'])
        files = self.members(raw)
        self.assertEqual({'diagnostic.json', 'scenarios.json', 'golden/x5-report.json', 'manifest.json',
                          'client/backend-stderr.log', 'client/backend-stderr.previous.log'}, set(files))
        manifest = json.loads(files['manifest.json'])['files']
        for name in ('client/backend-stderr.log', 'client/backend-stderr.previous.log'):
            self.assertEqual({'bytes': len(files[name]), 'sha256': hashlib.sha256(files[name]).hexdigest()},
                             manifest[name])
        self.assertIn(b'%USERPROFILE%\\a.py boom', files['client/backend-stderr.log'])
        self.assertNotIn(b'Tester', b''.join(files.values()))
        self.assertTrue(replay_zip(raw)['same'])
        plain = self.members(base64.b64decode(export_session(
            service, 'session', 1, ['selected'], False, 'note', CONTEXT)['zip_base64']))
        self.assertEqual(4, len(plain))
        for name in ('diagnostic.json', 'scenarios.json', 'golden/x5-report.json'):
            self.assertEqual(plain[name], files[name])

    def test_replay_rejects_oversize_non_utf8_and_unknown_client_members(self):
        result = export_session(self.service(), 'session', 1, ['selected'], False, '', CONTEXT,
                                client_log_dir=self.logs)
        files = self.members(base64.b64decode(result['zip_base64']))
        self.assertTrue(replay_zip(self.rezip(files))['same'])
        for bad in ({**files, 'client/backend-stderr.log': b'x' * (MAX_LOG_BYTES + 1)},
                    {**files, 'client/backend-stderr.log': b'\xff\xfe'},
                    {**files, 'client/other.log': b'x'},
                    {**files, 'client/../escape.log': b'x'}):
            with self.assertRaises(ScannerError) as caught:
                replay_zip(self.rezip(bad))
            self.assertEqual('invalid_report', caught.exception.code)

    def test_only_the_wired_protocol_reads_logs(self):
        service = self.service()
        request = {'protocol': 1, 'id': 'export', 'type': 'request', 'method': 'scanner.report.export',
                   'payload': {'session_id': 'session', 'generation': 1, 'candidate_ids': ['selected'],
                               'include_images': False, 'note': '', 'context': CONTEXT}}
        with tempfile.TemporaryDirectory(prefix='ba-r103-app-') as root:
            plain = ApplicationProtocolV1(storage_root=Path(root), scanner_service=service)
            wired = ApplicationProtocolV1(storage_root=Path(root), scanner_service=service, report_log_dir=self.logs)
            self.assertIsNone(plain.scanner.report_log_dir)
            self.assertEqual(self.logs, wired.scanner.report_log_dir)
        for protocol, count in ((ScannerProtocolV1(service), 4),
                                (ScannerProtocolV1(service, report_log_dir=self.logs), 6)):
            payload = protocol.handle(request)['payload']
            self.assertEqual(count, len(self.members(base64.b64decode(payload['zip_base64']))))


class BackendEntryTests(unittest.TestCase):
    def test_real_application_wires_the_user_folder_logs(self):
        from core import backend_process
        from core.user_state_migration import user_root
        captured = {}
        with tempfile.TemporaryDirectory(prefix='ba-r103-entry-') as temp:
            with patch.dict(os.environ, {'BA_PLANNER_USER_DIR': str(Path(temp) / 'user'),
                                         'BA_PLANNER_STORAGE_ROOT': str(Path(temp) / 'user' / 'repository'),
                                         'LOCALAPPDATA': str(Path(temp) / 'local'),
                                         'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1'}), \
                    patch('core.backend_warmup.warm_backend_data', lambda: None), \
                    patch('core.tutorial_runtime.build_tutorial_application',
                          side_effect=lambda **kw: captured.update(kw) or Mock(startup_blocked=False)), \
                    patch('core.asset_preparation.AssetPreparationService'), \
                    patch('core.native_recognition_catalog.NativeCatalogBuilder'), \
                    patch('core.plana_assets.PlanaAssetsService'), \
                    patch('core.ui_art_generation.DisplayArt'), \
                    patch('core.inventory_title_resolution.InventoryTitleSets'), \
                    patch('core.application_protocol_v1.ApplicationProtocolV1') as application:
                backend_process._build_application()
                captured['real_factory']()
                self.assertEqual(user_root() / 'logs', application.call_args.kwargs['report_log_dir'])

    def test_entry_writes_stderr_as_utf8_and_tolerates_a_stream_without_reconfigure(self):
        from core import backend_process
        for stderr in (Mock(), StringIO()):
            stdio = SimpleNamespace(stdin=Mock(), stdout=Mock(), stderr=stderr)
            with patch.object(backend_process, 'sys', stdio), \
                    patch('core.dpi_awareness.enable', lambda: 'per_monitor_v2'), \
                    patch('core.user_state_startup.MigrationStartupProtocol', Mock()), \
                    patch('core.stdio_server.serve', Mock()):
                backend_process.main()
            if isinstance(stderr, Mock):
                stderr.reconfigure.assert_called_once_with(encoding='utf-8', errors='backslashreplace')


if __name__ == '__main__':
    unittest.main()
