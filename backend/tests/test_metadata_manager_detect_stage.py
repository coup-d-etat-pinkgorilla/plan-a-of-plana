"""MMC R-50 (CM 2026-11-28 19:30 · 22:20): update.detect full says where a JP update stopped (stage).

Design: debug/mm_complete_20261117/r50/design.md. CM 22:20 kept decisions 1, 3 and 4 and changed 2: the second stage
means "키 확인 필요". get_jp_key.py has no option for it, so its line (the user's choice, 11-28) names the update
runbook's local check of the existing key (no server request) first and the key step only when that fails; detection
itself only tells whether a key file was verified after the data came.

Every test replays one update on the synthetic lock, store and install of test_metadata_manager_detect.Sandbox plus a
synthetic home folder in the same temporary folder. The key files there hold synthetic text and are only ever stat'ed.
The real install, store, lock, user folder and home folder are never touched, and nothing here starts a process.
"""
from __future__ import annotations

import builtins
from copy import deepcopy
from datetime import datetime, timezone
import getpass
import io
import json
import os
from pathlib import Path
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator

from tools import metadata_manager_detect as detect
from test_metadata_manager_detect import CLIENT, FIXED, Sandbox, Steps, client_path, dump, sha, write

CONTRACTS = Path(__file__).resolve().parents[2] / 'contracts'
SCHEMA = json.loads((CONTRACTS / 'developer-tools-metadata-detect-v1.schema.json').read_text(encoding='utf-8'))
LABELS = json.loads((CONTRACTS / 'developer-tools-metadata-detect-v1.labels.json').read_text(encoding='utf-8'))
RESPONSE = Draft202012Validator({'$defs': SCHEMA['$defs'], '$ref': '#/$defs/response_update_detect'})
DLL = b'SYNTHETIC-NOT-A-CLIENT dll 1.75\n'
DATA = b'SYNTHETIC-NOT-A-DB excel 1.75\n'
CLIENT_ONLY = dict(CLIENT, **{'GameAssembly.dll': DLL})
DOWNLOADED = dict(CLIENT_ONLY, **{'ExcelDB.db': DATA})
BEFORE, AFTER = f'jp-1.75.0-{sha(DLL)[:8]}', f'jp-1.75.0.data.0416bd13-{sha(DLL)[:8]}'
KEY, FAILED = 'ba_jp_key.txt', 'ba_jp_key.txt.unverified'
SECRET = 'SYNTHETIC-KEY-TEXT-NEVER-READ'
# The game wrote the data at T_DATA: a key file from before it is "older", one from after it "newer".
T_OLD_KEY, T_DATA, T_NEW_KEY = FIXED.timestamp() - 3 * 86400, FIXED.timestamp() - 7200, FIXED.timestamp() - 3600


def utc(seconds):
    return datetime.fromtimestamp(seconds, timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def facts(stage_id, **changes):
    row = {'id': stage_id, 'tables_of': None, 'tables_loaded': None, 'key_file': None, 'key_unverified': None,
           'key_checked_at': None, 'tables_written_at': None}
    row.update(changes)
    return row


class Update:
    """One JP update replayed on a Sandbox as 11-26 ~ 27 went: launcher, Lead, game, key step, XB and Lead, lock."""

    def __init__(self, test):
        detect._CACHE.clear()
        self.test, self.box = test, Sandbox(test)
        self.home = self.box.base / 'home'
        self.home.mkdir()
        self.environ = {'USERPROFILE': str(self.home)}
        self.manifests = {}

    def launcher(self, version='1.75.0', dll=DLL):
        """The launcher replaces the client; the tables stay the earlier build's."""
        write(self.box.install / 'game-launcher-config.json', dump({'version': version}))
        write(client_path(self.box.install, 'GameAssembly.dll'), dll)

    def game(self, data=DATA):
        """The game downloads the data and writes the bundle at that time."""
        path = client_path(self.box.install, 'ExcelDB.db')
        write(path, data)
        os.utime(path, (T_DATA, T_DATA))

    def key(self, seconds, name=KEY):
        path = self.home / name
        write(path, (SECRET + '\n').encode('ascii'))
        os.utime(path, (seconds, seconds))

    def register(self, version_id, files, *, client_version='1.75.0', tables=False):
        self.manifests[version_id] = self.box.register(version_id, client_version, files)
        if tables:
            self.load(version_id)

    def load(self, version_id, kind='exceldb-json', name='CharacterExcel.json'):
        self.box.extract(version_id, kind, {name: dump({'data_list': []})}, self.manifests[version_id])

    def pin(self):
        """Approval, XB regeneration and the gate are done: the lock moves to the downloaded build."""
        lock = json.loads(self.box.lock.read_text(encoding='utf-8'))
        lock['pins']['jp'] = {'version_id': AFTER, 'client_version': '1.75.0', 'bundle_revision': None,
                              'files': {name: sha(data) for name, data in DOWNLOADED.items()}}
        lock['extracts'] = []
        write(self.box.lock, dump(lock))

    def page(self, mode='full', environ=None, **kwargs):
        response = self.box.call('update.detect', {'mode': mode}, environ=self.environ if environ is None else environ,
                                 **kwargs)
        self.test.assertTrue(response['ok'], response)
        self.test.assertEqual([error.message for error in RESPONSE.iter_errors(response)], [])
        return response['result']

    def stage(self, mode='full', **kwargs):
        return self.page(mode, **kwargs)['data']['stage']


class StageTests(unittest.TestCase):
    def test_one_update_walks_the_five_stages_in_order(self):
        run = Update(self)
        self.assertEqual(run.stage(), facts('done'))
        run.launcher()  # 11-26 22:29
        self.assertEqual(run.stage(), facts('data_not_downloaded', tables_of=run.box.pin))
        run.register(BEFORE, CLIENT_ONLY)  # 22:35: registered before the data came, nothing loaded
        self.assertEqual(run.stage(), facts('data_not_downloaded', tables_of=run.box.pin, tables_loaded=False))
        run.key(T_OLD_KEY)
        run.game()  # 23:01
        older = facts('key_check_needed', key_file='older', key_unverified=False, key_checked_at=utc(T_OLD_KEY),
                      tables_written_at=utc(T_DATA))
        self.assertEqual(run.stage(), older)
        run.register(AFTER, DOWNLOADED)  # 23:12
        self.assertEqual(run.stage(), dict(older, tables_loaded=False))
        run.key(T_NEW_KEY)  # 11-27 00:19: the key step verified a key against the new data
        self.assertEqual(run.stage(), facts('tables_not_registered', tables_loaded=False, key_file='newer',
                                            key_unverified=False, key_checked_at=utc(T_NEW_KEY),
                                            tables_written_at=utc(T_DATA)))
        run.load(AFTER)  # 08:04
        self.assertEqual(run.stage(), facts('detectable', tables_loaded=True))
        run.pin()
        self.assertEqual(run.stage(), facts('done'))

    def test_data_not_downloaded_names_the_build_whose_tables_the_install_still_has(self):
        run = Update(self)
        run.launcher()
        run.key(T_OLD_KEY)  # no key is looked at before the data comes
        third = b'SYNTHETIC-NOT-A-CLIENT dll 1.74\n'
        run.register(f'jp-1.74.0-{sha(third)[:8]}', dict(CLIENT, **{'GameAssembly.dll': third}),
                     client_version='1.74.0')
        self.assertEqual(run.stage(), facts('data_not_downloaded', tables_of=run.box.pin))
        # The tables of builds other than the pin: the first of their ids is named.
        older = b'SYNTHETIC-NOT-A-DB excel 1.74\n'
        ids = []
        for dll in (b'SYNTHETIC-NOT-A-CLIENT dll 1.74a\n', b'SYNTHETIC-NOT-A-CLIENT dll 1.74b\n'):
            ids.append(f'jp-1.74.0-{sha(dll)[:8]}')
            run.register(ids[-1], dict(CLIENT, **{'GameAssembly.dll': dll, 'ExcelDB.db': older}),
                         client_version='1.74.0')
        write(client_path(run.box.install, 'ExcelDB.db'), older)
        self.assertEqual(run.stage(), facts('data_not_downloaded', tables_of=min(ids)))

    def test_key_check_is_needed_while_no_key_was_verified_after_the_data(self):
        run = Update(self)
        run.launcher()
        run.game()
        absent = facts('key_check_needed', key_file='absent', key_unverified=False, tables_written_at=utc(T_DATA))
        self.assertEqual(run.stage(), absent)
        self.assertEqual(run.stage(environ={}), absent)  # no home folder named: nothing else is looked for
        self.assertEqual(run.stage(environ={'USERPROFILE': 'relative'}), absent)
        # A failure record after the data: a key step ran and its key did not open the install.
        run.key(T_NEW_KEY, FAILED)
        self.assertEqual(run.stage(), dict(absent, key_unverified=True))
        run.key(T_OLD_KEY)
        self.assertEqual(run.stage(), facts('key_check_needed', key_file='older', key_unverified=True,
                                            key_checked_at=utc(T_OLD_KEY), tables_written_at=utc(T_DATA)))
        # A failure record from before the data belongs to an earlier update.
        run.key(T_OLD_KEY - 60, FAILED)
        self.assertFalse(run.stage()['key_unverified'])
        # get_jp_key.py saves under os.path.expanduser('~'): HOME stands in when USERPROFILE is missing.
        self.assertEqual(run.stage(environ={'HOME': str(run.home)})['key_file'], 'older')

    def test_tables_wait_for_lead_once_a_key_follows_the_data(self):
        run = Update(self)
        run.launcher()
        run.game()
        run.key(T_NEW_KEY)
        newer = facts('tables_not_registered', key_file='newer', key_unverified=False, key_checked_at=utc(T_NEW_KEY),
                      tables_written_at=utc(T_DATA))
        self.assertEqual(run.stage(), newer)
        run.key(T_NEW_KEY + 60, FAILED)  # a later failure does not undo a key verified after the data
        self.assertEqual(run.stage(), newer)
        run.register(AFTER, DOWNLOADED)
        self.assertEqual(run.stage(), dict(newer, tables_loaded=False))
        # Kinds beside the table extract (R-57 viewer tables, R-49 ItemExcel) are no table load.
        run.load(AFTER, 'viewer-cafe-tables.r57.r1', 'CafeTables.json')
        run.load(AFTER, 'exceldb-json.item37.r1', 'ItemExcel.json')
        self.assertEqual(run.stage(), dict(newer, tables_loaded=False))

    def test_detectable_needs_one_unpinned_registration_with_its_tables(self):
        run = Update(self)
        run.launcher()
        run.game()
        run.register(AFTER, DOWNLOADED, tables=True)
        # Loaded tables mean the extraction already opened the data: the key is not looked at.
        with patch.object(detect, '_key_times', side_effect=AssertionError('key looked at')):
            page = run.page()
        self.assertEqual(page['data']['stage'], facts('detectable', tables_loaded=True))
        self.assertEqual(page['data']['installed'],
                         {'client_version': '1.75.0', 'version_id': AFTER, 'registered': True})

    def test_quick_has_no_stage(self):
        run = Update(self)
        steps = (lambda: None, run.launcher, run.game, lambda: run.register(AFTER, DOWNLOADED, tables=True), run.pin)
        for step in steps:
            step()
            self.assertIsNone(run.stage('quick'))

    def test_no_stage_when_none_of_the_five_can_be_told(self):
        run = Update(self)
        # The launcher's version moved, the six files are still the pin's: the pin is no next step.
        write(run.box.install / 'game-launcher-config.json', dump({'version': '1.73.1'}))
        page = run.page()
        self.assertEqual((page['data']['verdict'], page['data']['stage']), ('updated', None))
        run.launcher()
        run.game()
        page = run.page(monotonic=Steps(0, 1, 1, 500))  # a reason: the time limit left files unhashed
        self.assertEqual((page['unavailable_reasons'], page['data']['stage']), (['hash_time_limit'], None))
        run.register(AFTER, DOWNLOADED, tables=True)
        run.register(f'jp-1.75.0.again-{sha(DLL)[:8]}', DOWNLOADED, tables=True)
        self.assertIsNone(run.stage())  # two registrations with the install's six hashes
        page = run.page(environ=dict(run.environ, **{detect.ROOT_ENV: str(run.box.base / 'nothing')}))
        self.assertEqual((page['data']['verdict'], page['data']['stage']), ('no_install', None))
        # The install's registration below the pinned client version is no new version (T2), so no next step either.
        low = Update(self)
        dll = b'SYNTHETIC-NOT-A-CLIENT dll 1.72\n'
        low.launcher('1.72.0', dll)
        low.register(f'jp-1.72.0-{sha(dll)[:8]}', dict(CLIENT, **{'GameAssembly.dll': dll}),
                     client_version='1.72.0', tables=True)
        self.assertIsNone(low.stage())

    def test_key_files_are_stat_only_and_never_opened(self):
        run = Update(self)
        run.launcher()
        run.game()
        run.key(T_OLD_KEY)
        run.key(T_NEW_KEY, FAILED)
        opened, stages = [], []
        real_open, real_io_open, real_os_open = builtins.open, io.open, os.open

        def watch(opener):
            def opening(file, *args, **kwargs):
                opened.append(file if isinstance(file, int) else os.fspath(file))
                return opener(file, *args, **kwargs)
            return opening

        def detect_watched():
            with patch.object(builtins, 'open', watch(real_open)), patch.object(io, 'open', watch(real_io_open)), \
                    patch.object(os, 'open', watch(real_os_open)):
                stages.append(run.box.call('update.detect', {'mode': 'full'}, environ=run.environ))
        detect_watched()
        run.key(T_NEW_KEY + 60)
        detect_watched()
        self.assertEqual([response['result']['data']['stage']['id'] for response in stages],
                         ['key_check_needed', 'tables_not_registered'])
        names = [Path(entry).name for entry in opened if not isinstance(entry, int)]
        self.assertIn(client_path(run.box.install, 'ExcelDB.db').name, names)  # the watch sees the hashing
        self.assertEqual([name for name in names if name.startswith('ba_jp_key')], [])

    def test_stage_carries_no_path_user_or_key_and_follows_the_contract(self):
        run = Update(self)
        run.launcher()
        run.game()
        run.key(T_OLD_KEY)
        run.key(T_NEW_KEY, FAILED)
        texts = [json.dumps(run.box.call('update.detect', {'mode': mode}, environ=run.environ), ensure_ascii=False)
                 for mode in ('quick', 'full')]
        forbidden = {str(run.home), str(run.home).replace('\\', '/'), str(run.box.base), 'ba_jp_key', SECRET,
                     os.path.expanduser('~')}
        user = getpass.getuser()
        for text in texts:
            for value in forbidden:
                self.assertNotIn(value, text)
                self.assertNotIn(json.dumps(value)[1:-1], text)
            if len(user) >= 3:
                self.assertNotIn(user, text)
        quick, full = (json.loads(text) for text in texts)
        self.assertEqual(full['result']['data']['stage']['id'], 'key_check_needed')
        self.assertTrue(RESPONSE.is_valid(full) and RESPONSE.is_valid(quick))
        bad = deepcopy(quick)  # quick hashes nothing, so it names no stage
        bad['result']['data']['stage'] = full['result']['data']['stage']
        self.assertFalse(RESPONSE.is_valid(bad))
        bad = deepcopy(full)  # the closed list: the 19:42 draft's name is not in it
        bad['result']['data']['stage']['id'] = 'key_step_needed'
        self.assertFalse(RESPONSE.is_valid(bad))
        self.assertEqual(SCHEMA['$defs']['detect_stage']['properties']['id']['enum'], list(detect.STAGES))
        self.assertEqual(list(LABELS['stage']), list(detect.STAGES))
        self.assertEqual(list(LABELS['key_file']), ['absent', 'older', 'newer'])
        self.assertEqual((list(LABELS['stage_unknown']), list(LABELS['stage_note'])),
                         (['quick', 'full'], ['key_unverified']))


if __name__ == '__main__':
    unittest.main()
