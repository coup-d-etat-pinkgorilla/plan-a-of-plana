"""AW-30 (audit 2026-11-29), the backend side: nothing may be written under the default v7/ before the backend's first
migration has published it (contracts/startup-user-data-v1.md).

BackendRefusesTests pins the backend's refusal of a v7/ it did not create, for everything the update channel and the
app's update settings can leave there first; AW-30 leaves the backend unchanged. LauncherFirstStartTests runs the
compiled launcher update code on a new PC and then the real backend first start: the fixed launcher (CF gate 12) must
not leave that state behind. The launcher is never replaced by a self-update, so this has to hold in the build that
ships; LauncherEntryTests compiles the launcher's own Program.cs with the updater and runs the update entry
Program.Main calls (UpdateWithProgress since gate 13), checking only what it leaves on disk. Main itself is not run:
it reads the PC's real default folder. Synthetic temporary folders only: the real user folder, the shipped launcher,
the app and the network are never used.
"""
import itertools
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from core import user_state_migration as migration
from startup_migration_fixture import StartupPeer
from test_distribution_updater import encode, sha, snapshot

BACKEND = Path(__file__).resolve().parents[1]
ROOT = Path(__file__).resolve().parents[2]
LAUNCHER = ROOT / 'frontend/windows/release_launcher'
FIXTURES = ROOT / 'backend/tests/fixtures/distribution_updater'


def result(outcome, reason=None):
    # The launcher's JavaScriptSerializer writes compact JSON; the backend never reads these bytes.
    return json.dumps({'schemaVersion': 1, 'checkedAtUtc': '2026-12-12T00:00:00Z', 'outcome': outcome,
                       'reason': reason}, separators=(',', ':')).encode('utf-8')


# What a first start can find in v7/ when something wrote there before the backend: the launcher's Record()
# (DistributionUpdater.cs) and the app's update settings (update_preferences.dart creates the folder recursively).
LEFT_FIRST = {
    'update check: up to date': {'update/last-result.json': result('up_to_date')},
    'update check: download failed': {'update/last-result.json': result('failed', 'download_failed')},
    'result folder only (record write failed)': {'update': None},
    'user folder only': {},
    'record draft (cut before its rename)': {'update/last-result-' + '7' * 32 + '.tmp': result('up_to_date')},
    'app setting: automatic updates off': {'update/auto_update_disabled.flag': b''},
    'app setting: check on next start': {'update/check_now.flag': b''},
}
# Launcher outcome -> the (outcome, reason) its record holds.
OUTCOMES = {'download_failed': ('failed', 'download_failed'), 'up_to_date': ('up_to_date', None),
            'channel_invalid': ('failed', 'channel_invalid'), 'recovery_failed': ('failed', 'recovery_failed')}


def tree(folder):
    return {path.relative_to(folder).as_posix(): (path.read_bytes() if path.is_file() else None)
            for path in sorted(folder.rglob('*'))}


class FirstStartFolders:
    """A synthetic LOCALAPPDATA per case: <local>/BA Planner is the legacy root, <local>/BA Planner/v7 the user root."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw30-')
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)

    def local(self, name):
        local = self.base / name
        local.mkdir()
        return local, local / 'BA Planner', local / 'BA Planner' / 'v7'

    @staticmethod
    def leave(user, files):
        user.mkdir(parents=True)
        for name, raw in files.items():
            path = user / name
            if raw is None:
                path.mkdir(parents=True)
            else:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(raw)
        return tree(user)

    @staticmethod
    def old_data(legacy):
        for name, raw in {'repository/catalog.json': b'{"synthetic": "old account list"}',
                          'assets/current/value.json': b'synthetic override'}.items():
            path = legacy / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(raw)
        return migration._inventory(legacy)

    @staticmethod
    def stages(legacy):
        return sorted(legacy.glob('.v7-migration-*'))

    def assert_blocked(self, local, *, starts=2):
        for _start in range(starts):
            with self.assertRaisesRegex(migration.UserStateMigrationError, 'v7_destination_unrecognised'):
                migration.ensure_default_user_root({'LOCALAPPDATA': str(local)})


class BackendRefusesTests(FirstStartFolders, unittest.TestCase):
    def test_what_the_launcher_or_app_leaves_first_blocks_every_start_untouched(self):
        for index, (name, files) in enumerate(LEFT_FIRST.items()):
            with self.subTest(left=name):
                local, legacy, user = self.local(f'left-{index}')
                kept = self.leave(user, files)
                self.assert_blocked(local)
                self.assertEqual(tree(user), kept)
                self.assertEqual(self.stages(legacy), [])

    def test_old_data_beside_the_launcher_record_is_never_reached(self):
        local, legacy, user = self.local('old-data')
        before = self.old_data(legacy)
        kept = self.leave(user, LEFT_FIRST['update check: up to date'])
        self.assert_blocked(local)
        self.assertEqual(migration._inventory(legacy), before)
        self.assertEqual(tree(user), kept)
        self.assertEqual(self.stages(legacy), [])

    def test_without_those_files_the_same_first_start_migrates(self):
        for old in (False, True):
            with self.subTest(old_data=old):
                local, legacy, user = self.local(f'clean-{old}')
                before = self.old_data(legacy) if old else {}
                environ = {'LOCALAPPDATA': str(local)}
                self.assertEqual(migration.ensure_default_user_root(environ)['state'], 'copied')
                self.assertEqual(migration.ensure_default_user_root(environ)['state'], 'existing')
                self.assertEqual(migration._inventory(user), before)

    def test_actual_backend_starts_answer_blocked_twice(self):
        local, legacy, user = self.local('process')
        kept = self.leave(user, LEFT_FIRST['update check: up to date'])
        environ = {**os.environ, 'LOCALAPPDATA': str(local), 'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1'}
        for name in ('BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT'):
            environ.pop(name, None)
        for start in range(2):
            with StartupPeer([sys.executable, '-m', 'core.backend_process'], cwd=BACKEND, env=environ) as peer:
                response = peer.until_ready({'protocol': 1, 'id': str(start), 'type': 'request',
                                             'method': 'repository.profile.list', 'payload': {}}, timeout=10)
            self.assertEqual(peer.process.returncode, 0, ''.join(peer.errors))
            error = response['payload']['error']
            self.assertEqual((error['code'], error['details']['reason']),
                             ('user_data_migration_failed', 'v7_destination_unrecognised'))
        self.assertEqual(tree(user), kept)
        self.assertEqual(self.stages(legacy), [])


@unittest.skipUnless(os.name == 'nt', 'the launcher update code is .NET Framework on Windows')
class LauncherFirstStartTests(FirstStartFolders, unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        shell = shutil.which('powershell.exe')
        if shell is None:
            raise unittest.SkipTest('compiling the launcher update code needs Windows PowerShell')
        compiled = tempfile.TemporaryDirectory(prefix='ba-aw30-launcher-')
        cls.addClassCleanup(compiled.cleanup)
        cls.harness = Path(compiled.name) / 'UpdaterHarness.exe'
        built = subprocess.run([shell, '-NoProfile', '-ExecutionPolicy', 'Bypass',
                                '-File', str(FIXTURES / 'compile.ps1'),
                                '-Updater', str(LAUNCHER / 'DistributionUpdater.cs'),
                                '-Harness', str(FIXTURES / 'Harness.cs'), '-Output', str(cls.harness)],
                               capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=120)
        if built.returncode:
            raise AssertionError(built.stdout + built.stderr)

    def installed(self, name, outcome):
        """An installed app (the launcher reads its install record) and a channel, as a 1.0 public ZIP carries."""
        install = self.base / name
        app = install / 'app'
        files = {'backend/data/a.json': b'old-data'}
        for relative, raw in {**files, 'ba_planner_v7.exe': b'inert EXE'}.items():
            path = app / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(raw)
        installed_snapshot = snapshot(files, 'jp-test-1')
        (app / '.ba_planner_data_snapshot.json').write_bytes(installed_snapshot)
        (app / '.ba_planner_install.json').write_bytes(encode({'appVersion': '1.0.0', 'dataVersionId': 'jp-test-1',
                                                               'dataSnapshotSha256': sha(installed_snapshot)}))
        channel = {'latestAppUrl': 'https://test.invalid/latest-app.json',
                   'latestDataUrl': 'https://test.invalid/latest-data.json'}
        (install / 'update-channel.json').write_bytes(b'{}' if outcome == 'channel_invalid' else encode(channel))
        if outcome == 'recovery_failed':
            (install / '.update-transaction.json').write_bytes(b'{}')
        served = {}
        if outcome == 'up_to_date':  # the feed names an older app
            older = self.base / (name + '-latest-app.json')
            older.write_bytes(encode({'schemaVersion': 1, 'releaseType': 'app', 'appVersion': '0.9.0',
                                      'dataVersionId': 'jp-test-2', 'dataSnapshotSha256': 'c' * 64,
                                      'zipUrl': 'https://test.invalid/app.zip', 'sha256': 'd' * 64,
                                      'notes': 'TEST_ONLY', 'minLauncher': '1.0.0'}))
            served[channel['latestAppUrl']] = str(older)
        return install, served  # download_failed: nothing is served (offline)

    def launcher(self, command, install, user, served):
        feed = install.with_name(install.name + '-feed.json')
        feed.write_bytes(encode(served))
        run = subprocess.run([str(self.harness), command, str(install), str(user / 'update'), str(feed)],
                             capture_output=True, text=True, encoding='utf-8', timeout=30)
        self.assertEqual(run.returncode, 0, run.stderr)
        return json.loads(run.stdout)

    def test_a_launcher_that_may_create_the_default_folder_blocks_the_backend(self):
        # Before gate 12, Program.Main passed the default folder like one the user chose ('try': it may create it).
        install, served = self.installed('may-create', 'download_failed')
        local, legacy, user = self.local('may-create-local')
        self.launcher('try', install, user, served)
        self.assertEqual(sorted(tree(user)), ['update', 'update/last-result.json'])
        self.assert_blocked(local)

    def test_the_fixed_launcher_leaves_nothing_before_the_first_start_and_records_after_it(self):
        # 'trydefault' is what Program.Main passes for the default user folder (LauncherEntryTests runs it via Program).
        for index, (outcome, old) in enumerate(itertools.product(OUTCOMES, (False, True))):
            with self.subTest(outcome=outcome, old_data=old):
                install, served = self.installed(f'fixed-{index}', outcome)
                local, legacy, user = self.local(f'fixed-local-{index}')
                before = self.old_data(legacy) if old else {}
                untouched = tree(local)
                self.launcher('trydefault', install, user, served)
                self.assertEqual(tree(local), untouched)  # nothing written, so no v7/ before the first migration
                environ = {'LOCALAPPDATA': str(local)}
                self.assertEqual(migration.ensure_default_user_root(environ)['state'], 'copied')
                self.assertEqual(migration._inventory(user), before)
                self.launcher('trydefault', install, user, served)  # set up now: the next check is recorded
                record = json.loads((user / 'update/last-result.json').read_bytes())
                self.assertEqual((record['outcome'], record['reason']), OUTCOMES[outcome])
                self.assertEqual(migration.ensure_default_user_root(environ)['state'], 'existing')


# The launcher's two sources, compiled as the release build does (frontend/tool/build_windows_release.ps1) but into a
# library, and a harness that calls Program's own update entry with a synthetic channel feed.
COMPILE_ENTRY = r'''param([string]$Launcher, [string]$Updater, [string]$Harness, [string]$Library, [string]$Output)
$ErrorActionPreference = 'Stop'
Add-Type -Path @($Launcher, $Updater) -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing', 'System.Core',
    'System.Web.Extensions', 'System.IO.Compression', 'System.IO.Compression.FileSystem') `
    -OutputAssembly $Library -OutputType Library
Add-Type -Path $Harness -ReferencedAssemblies @('System.Core', 'System.Web.Extensions') `
    -OutputAssembly $Output -OutputType ConsoleApplication
'''
ENTRY_HARNESS = r'''using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Web.Script.Serialization;

internal static class LauncherEntryHarness
{
    // args: compiled launcher library, install root, preferences root (<user root>\update), may create (true/false),
    // feed (JSON map of channel URL -> local file; any other URL is offline).
    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            var json = new JavaScriptSerializer();
            Assembly launcher = Assembly.LoadFrom(args[0]);
            Type updater = launcher.GetType("DistributionUpdater", true);
            Type program = launcher.GetType("Program", true);
            const BindingFlags any = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
            var map = (Dictionary<string, object>)json.DeserializeObject(File.ReadAllText(args[4]));
            var requested = new List<string>();
            Func<string, byte[]> fetch = delegate(string url)
            {
                requested.Add(url);
                if (!map.ContainsKey(url)) throw new IOException("synthetic offline");
                return File.ReadAllBytes((string)map[url]);
            };
            updater.GetField("Fetch", any).SetValue(null, fetch);
            bool mayCreate = bool.Parse(args[3]);
            // Program's own update entry: the (root, preferences root, may create) method Main calls, whatever its name
            // (UpdateWithProgress since gate 13). Without one (gate 12) Main calls the updater directly.
            var entries = program.GetMethods(any).Where(m => m.ReturnType == typeof(bool)
                && m.GetParameters().Select(p => p.ParameterType)
                    .SequenceEqual(new[] { typeof(string), typeof(string), typeof(bool) })).ToList();
            if (entries.Count > 1) throw new InvalidOperationException("more than one launcher update entry");
            string used;
            if (entries.Count == 1)
            {
                used = "Program." + entries[0].Name;
                entries[0].Invoke(null, new object[] { args[1], args[2], mayCreate });
            }
            else
            {
                used = "DistributionUpdater.TryUpdate";
                updater.GetMethod("TryUpdate", any, null, new[] { typeof(string), typeof(string), typeof(bool) }, null)
                    .Invoke(null, new object[] { args[1], args[2], mayCreate });
            }
            var output = new Dictionary<string, object> { {"entry", used}, {"requested", requested} };
            Console.WriteLine(json.Serialize(output));
            return 0;
        }
        catch (Exception error)
        {
            Exception cause = error is TargetInvocationException && error.InnerException != null
                ? error.InnerException : error;
            Console.Error.WriteLine(cause.GetType().Name + ": " + cause.Message);
            return 2;
        }
    }
}
'''


@unittest.skipUnless(os.name == 'nt', 'the launcher is .NET Framework on Windows')
class LauncherEntryTests(FirstStartFolders, unittest.TestCase):
    """The result of the update entry Program.Main calls, not the shape of the call (CM 2026-11-29 23:58)."""
    installed = LauncherFirstStartTests.installed

    @classmethod
    def setUpClass(cls):
        shell = shutil.which('powershell.exe')
        if shell is None:
            raise unittest.SkipTest('compiling the launcher needs Windows PowerShell')
        compiled = tempfile.TemporaryDirectory(prefix='ba-aw30-entry-')
        cls.addClassCleanup(compiled.cleanup)
        folder = Path(compiled.name)
        cls.library, cls.harness = folder / 'Launcher.dll', folder / 'LauncherEntryHarness.exe'
        (folder / 'LauncherEntryHarness.cs').write_text(ENTRY_HARNESS, encoding='utf-8')
        (folder / 'compile-entry.ps1').write_text(COMPILE_ENTRY, encoding='utf-8')
        built = subprocess.run([shell, '-NoProfile', '-ExecutionPolicy', 'Bypass',
                                '-File', str(folder / 'compile-entry.ps1'),
                                '-Launcher', str(LAUNCHER / 'Program.cs'),
                                '-Updater', str(LAUNCHER / 'DistributionUpdater.cs'),
                                '-Harness', str(folder / 'LauncherEntryHarness.cs'), '-Library', str(cls.library),
                                '-Output', str(cls.harness)],
                               capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=180)
        if built.returncode:
            raise AssertionError(built.stdout + built.stderr)

    def entry(self, install, user, may_create, served):
        feed = install.with_name(install.name + '-entry-feed.json')
        feed.write_bytes(encode(served))
        run = subprocess.run([str(self.harness), str(self.library), str(install), str(user / 'update'),
                              'true' if may_create else 'false', str(feed)],
                             capture_output=True, text=True, encoding='utf-8', timeout=60)
        self.assertEqual(run.returncode, 0, run.stderr)
        return json.loads(run.stdout)['entry']

    def test_an_unset_up_default_folder_gets_no_result_folder_until_the_first_start(self):
        # Main passes the default user folder as one it may not create (a user-chosen folder may be created).
        for index, (outcome, old) in enumerate(itertools.product(OUTCOMES, (False, True))):
            with self.subTest(outcome=outcome, old_data=old):
                install, served = self.installed(f'entry-{index}', outcome)
                local, legacy, user = self.local(f'entry-local-{index}')
                before = self.old_data(legacy) if old else {}
                untouched = tree(local)
                self.entry(install, user, False, served)
                self.assertEqual(tree(local), untouched)  # no v7/, no update/ before the backend's first migration
                environ = {'LOCALAPPDATA': str(local)}
                self.assertEqual(migration.ensure_default_user_root(environ)['state'], 'copied')
                self.assertEqual(migration._inventory(user), before)
                self.entry(install, user, False, served)  # set up now: the next check is recorded
                record = json.loads((user / 'update/last-result.json').read_bytes())
                self.assertEqual((record['outcome'], record['reason']), OUTCOMES[outcome])
                self.assertEqual(migration.ensure_default_user_root(environ)['state'], 'existing')

    def test_a_folder_the_user_chose_is_created_and_the_check_recorded(self):
        # The opposite flag reaches the updater too: the entry neither drops nor fixes it.
        install, served = self.installed('entry-chosen', 'download_failed')
        chosen = self.base / 'chosen-user-folder'
        self.entry(install, chosen, True, served)
        record = json.loads((chosen / 'update/last-result.json').read_bytes())
        self.assertEqual((record['outcome'], record['reason']), OUTCOMES['download_failed'])


if __name__ == '__main__':
    unittest.main()
