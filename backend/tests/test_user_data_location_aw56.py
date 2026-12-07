"""AW-56 (audit 2026-11-29), the backend side: a user folder or account store an app update would delete is refused.

The rule is contracts/startup-user-data-v1.md "User data location in a distribution"; the cases in
fixtures/user_data_location/cases-v1.json are shared with the release launcher, which applies the same rule. The
backend checks only when it runs from a distribution (<install root>/app/backend). Judged by the actual location:
relative values, `..`, letter case and junctions are each exercised. DirectStartTests starts the real backend from a
synthetic install without the launcher, as opening app\ba_planner_v7.exe directly does. Synthetic temporary folders
only: the real user folder, the shipped app and the network are never used.
"""
import _winapi
import json
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

from core import runtime_paths
from core import user_state_migration as migration
from startup_migration_fixture import StartupPeer

BACKEND = Path(__file__).resolve().parents[1]
CASES = json.loads((BACKEND / 'tests/fixtures/user_data_location/cases-v1.json').read_text(encoding='utf-8'))


def build_layout(base):
    """The shared layout under base; returns (install, outside)."""
    for folder in CASES['layout']['folders']:
        (base / folder).mkdir(parents=True, exist_ok=True)
    for link, target in CASES['layout']['junctions']:
        _winapi.CreateJunction(str(base / target), str(base / link))
    return base / 'install', base / 'outside'


def environ_for(case, install, outside):
    def fill(value):
        return (value.replace('{INSTALL}', str(install).upper()).replace('{install}', str(install))
                .replace('{outside}', str(outside)))
    environ = {'LOCALAPPDATA': fill(case.get('localappdata', '{outside}\\default-local'))}
    for key, name in (('user_dir', 'BA_PLANNER_USER_DIR'), ('storage_root', 'BA_PLANNER_STORAGE_ROOT')):
        if key in case:
            environ[name] = fill(case[key])
    return environ


@unittest.skipUnless(os.name == 'nt', 'the distribution is a Windows install')
class LocationRuleTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw56-')
        self.addCleanup(tmp.cleanup)
        self.install, self.outside = build_layout(Path(tmp.name))
        self.base = Path(tmp.name)

    def test_every_shared_case_in_a_distribution(self):
        backend = self.install / 'app' / 'backend'
        self.assertEqual(runtime_paths.distribution_root(backend), self.install)
        for case in CASES['cases']:
            with self.subTest(case=case['name']):
                problem = runtime_paths.user_data_location_problem(environ_for(case, self.install, self.outside),
                                                                   backend_dir=backend)
                self.assertEqual('allowed' if problem is None else 'refused', case['expected'], problem)

    def test_the_same_values_are_left_alone_outside_a_distribution(self):
        # A source checkout or a test run is not an install: nothing changes there.
        source = self.base / 'source' / 'backend'
        source.mkdir(parents=True)
        self.assertIsNone(runtime_paths.distribution_root(source))
        for case in CASES['cases']:
            with self.subTest(case=case['name']):
                self.assertIsNone(runtime_paths.user_data_location_problem(
                    environ_for(case, self.install, self.outside), backend_dir=source))

    def test_the_rule_reads_the_folders_the_backend_uses(self):
        # The user folder and account store it judges are the ones user_root() and resolve_repository_root() pick.
        for case in CASES['cases']:
            environ = environ_for(case, self.install, self.outside)
            if not all(runtime_paths.full_path(value) for value in environ.values()):
                continue  # refused before any folder is chosen
            with self.subTest(case=case['name']):
                folders = runtime_paths.user_data_folders(environ)
                saved = dict(os.environ)
                try:
                    os.environ.clear()
                    os.environ.update(environ)
                    self.assertEqual(folders, (migration.user_root(environ), runtime_paths.resolve_repository_root()))
                finally:
                    os.environ.clear()
                    os.environ.update(saved)

    def test_the_relative_cases_land_inside_app_from_the_backends_working_folder(self):
        # Why a relative value is refused outright: the app starts the backend in app\backend.
        backend = self.install / 'app' / 'backend'
        for value in ('user', '.\\user', 'repository'):
            with self.subTest(value=value):
                actual = Path(os.path.realpath(os.path.join(backend, value)))
                self.assertTrue(actual.is_relative_to(self.install / 'app'))


@unittest.skipUnless(os.name == 'nt', 'the distribution is a Windows install')
class DirectStartTests(unittest.TestCase):
    """The real backend started from a synthetic <install>\\app\\backend, with no launcher in front of it."""

    @classmethod
    def setUpClass(cls):
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw56-direct-')
        cls.addClassCleanup(tmp.cleanup)
        cls.base = Path(tmp.name)
        cls.install, cls.outside = build_layout(cls.base / 'layout')
        backend = cls.install / 'app' / 'backend'
        # The code must sit under app\backend itself (its own location is what the backend checks); bulky read-only
        # data is reached through junctions, as the copy would otherwise be hundreds of megabytes.
        shutil.copytree(BACKEND / 'core', backend / 'core', ignore=shutil.ignore_patterns('__pycache__'))
        for name in ('data', 'assets'):
            _winapi.CreateJunction(str(BACKEND / name), str(backend / name))
        cls.backend = backend

    def start(self, environ):
        env = {**os.environ, 'PYTHONDONTWRITEBYTECODE': '1', 'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1',
               'LOCALAPPDATA': str(self.base / 'local')}
        for name in ('BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT', 'BA_PLANNER_ASSET_DIR',
                     'BA_PLANNER_EXTRACTED_ASSET_DIR', 'BA_PLANNER_METADATA_PATH'):
            env.pop(name, None)
        env.update(environ)
        # A blocked start answers every method alike. This one is served without building the scanner catalog, which
        # refuses the junctioned assets of this synthetic install ('linked native catalog path') by design.
        with StartupPeer([sys.executable, '-m', 'core.backend_process'], cwd=self.backend, env=env) as peer:
            response = peer.until_ready({'protocol': 1, 'id': 'direct', 'type': 'request',
                                         'method': 'repository.practice.current', 'payload': {}}, timeout=60)
        self.assertEqual(peer.process.returncode, 0, ''.join(peer.errors))
        return response['payload']

    def app_tree(self):
        # Every folder a refused start could have written into; the junctioned data/assets are not walked.
        app = self.install / 'app'
        return {folder: sorted(p.name for p in (app / folder).iterdir()) for folder in ('.', 'backend', 'inner', 'repo')}

    def test_a_folder_an_update_would_delete_is_refused_before_anything_is_written(self):
        before = self.app_tree()
        for name, environ in (('relative', {'BA_PLANNER_USER_DIR': 'user'}),
                              ('inside app', {'BA_PLANNER_USER_DIR': str(self.install / 'app' / 'user')}),
                              ('junction into app', {'BA_PLANNER_USER_DIR': str(self.outside / 'into-app' / 'user')}),
                              ('relative account store', {'BA_PLANNER_USER_DIR': str(self.outside / 'user'),
                                                          'BA_PLANNER_STORAGE_ROOT': 'repository'})):
            with self.subTest(case=name):
                error = self.start(environ)['error']
                self.assertEqual((error['code'], error['details']), ('user_data_migration_failed',
                                 {'reason': 'user_data_location_unsafe', 'source_kept': True, 'restart_required': True}))
                self.assertEqual(self.app_tree(), before)
                self.assertFalse((self.install / 'app' / 'inner' / 'user').exists())
                self.assertFalse((self.outside / 'user').exists())
                self.assertFalse((self.base / 'local').exists())

    def test_a_folder_outside_the_app_starts_normally(self):
        payload = self.start({'BA_PLANNER_USER_DIR': str(self.base / 'chosen-outside')})
        self.assertNotIn('error', payload, payload)
        self.assertIsNone(payload['practice'])
        self.assertTrue((self.base / 'chosen-outside' / 'repository').is_dir())


if __name__ == '__main__':
    unittest.main()
