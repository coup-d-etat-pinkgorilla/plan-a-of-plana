"""CM 12-08 01:50 ㉕-c (EV 12-07 18:52 · 21:24): the distribution launcher after an app update.
R6 — the portrait pack to fetch comes from the app's channel file (app\\update-channel.json "portraitPack"), else the
built-in 11-student pack; the same filters hold. R2 — a failed fetch records why ("none" · "connection" · "mismatch"
· "save" · "channel"). R7 — every start says what this launcher can do (update\\launcher.json + BA_PLANNER_LAUNCHER),
never creating the default user folder. U6 — the launcher exe carries the app's own logo (app_icon.ico).
Offline: the compiled C# harness gets a URL → file map; a missing URL is offline, the value "404" is "not published".
Synthetic bytes only; nothing is fetched from the network."""
from pathlib import Path
import ctypes
from ctypes import wintypes
import hashlib
import json
import re
import shutil
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT/'backend/tests/fixtures/distribution_updater'
LAUNCHER = ROOT/'frontend/windows/release_launcher'
BUILT_IN = ('https://github.com/coup-d-etat-pinkgorilla/plan-a-of-plana/releases/download/'
            'jp-portrait-pack-1/jp-portrait-eleven.zip')
FEED_URL = 'https://example.invalid/packs/jp-portrait-twelve.zip'
EXE = None


def powershell():
    shell = shutil.which('powershell.exe')
    if shell is None:
        raise unittest.SkipTest('Windows .NET Framework launcher requires Windows PowerShell')
    return shell


class LauncherPackInfoTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        global EXE
        cls.compiled = tempfile.TemporaryDirectory(prefix='ba-g25c-compiled-')
        cls.addClassCleanup(cls.compiled.cleanup)
        EXE = Path(cls.compiled.name)/'UpdaterHarness.exe'
        result = subprocess.run([powershell(), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            str(FIXTURES/'compile.ps1'), '-Updater', str(LAUNCHER/'DistributionUpdater.cs'),
            '-Harness', str(FIXTURES/'Harness.cs'), '-Output', str(EXE)],
            capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=60)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-g25c-')
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.install = self.base/'install'; (self.install/'app').mkdir(parents=True)
        self.user = self.base/'user'; self.user.mkdir()
        self.prefs = self.user/'update'; self.prefs.mkdir()
        self.packs = self.user/'ui-assets'/'packs'
        self.map = self.base/'map.json'
        self.pack = self.base/'served.zip'
        self.pack.write_bytes(bytes(range(256)) * 9)

    def harness(self, *args):
        p = subprocess.run([str(EXE), *map(str, args)], capture_output=True, text=True, encoding='utf-8', timeout=20)
        return p

    def channel(self, entry=None, where='app', extra=None):
        value = {'latestAppUrl': 'https://example.invalid/app.json',
                 'latestDataUrl': 'https://example.invalid/data.json'}
        if entry is not None:
            value['portraitPack'] = entry
        value.update(extra or {})
        target = self.install/'app'/'update-channel.json' if where == 'app' else self.install/'update-channel.json'
        target.write_text(json.dumps(value), encoding='utf-8')

    def entry(self, **change):
        raw = self.pack.read_bytes()
        value = {'url': FEED_URL, 'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest(),
                 'file': 'jp-portrait-twelve.zip'}
        value.update(change)
        return value

    def fetch(self, served=None, ask=True, install=True):
        if ask:
            (self.prefs/'portrait_pack.flag').write_bytes(b'')
        self.map.write_text(json.dumps(served or {}), encoding='utf-8')
        args = ['portrait', self.user, self.prefs, self.map] + ([self.install] if install else [])
        p = self.harness(*args)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        return json.loads(p.stdout)

    def result_file(self):
        return json.loads((self.prefs/'portrait_pack_last_result.json').read_text(encoding='utf-8'))

    # --- R6 ---------------------------------------------------------------------------------------------------------

    def test_r6_channel_entry_decides_url_size_sha_and_file_name(self):
        self.channel(self.entry())
        out = self.fetch({FEED_URL: str(self.pack)})
        self.assertEqual((out['outcome'], out['requested'], out['phases']), ('installed', [FEED_URL], ['portraits']))
        self.assertEqual((self.packs/'jp-portrait-twelve.zip').read_bytes(), self.pack.read_bytes())
        self.assertFalse((self.packs/'jp-portrait-eleven.zip').exists())
        self.assertNotIn('reason', self.result_file())
        out = self.fetch({FEED_URL: str(self.pack)})
        self.assertEqual((out['outcome'], out['requested']), ('present', []))

    def test_r6_no_entry_or_no_channel_fetches_the_built_in_pack(self):
        self.assertEqual(self.fetch({})['requested'], [BUILT_IN])
        self.channel(None)
        self.assertEqual(self.fetch({})['requested'], [BUILT_IN])
        self.channel(None, extra={'portraitPack': None})
        self.assertEqual(self.fetch({})['requested'], [BUILT_IN])
        # the ㉕-a call (no install root) keeps the built-in pack
        self.channel(self.entry())
        self.assertEqual(self.fetch({}, install=False)['requested'], [BUILT_IN])

    def test_r6_the_app_channel_file_wins_over_the_install_root_one(self):
        other = 'https://example.invalid/packs/root.zip'
        self.channel(self.entry(url=other), where='root')
        self.assertEqual(self.fetch({})['requested'], [other])
        self.channel(self.entry(), where='app')
        self.assertEqual(self.fetch({})['requested'], [FEED_URL])

    def test_r6_unknown_keys_inside_the_entry_are_ignored(self):
        self.channel(self.entry(students=12, note='later'))
        self.assertEqual(self.fetch({FEED_URL: str(self.pack)})['outcome'], 'installed')

    def test_r6_malformed_entries_fetch_nothing_and_say_channel(self):
        bad = [
            self.entry(url='http://example.invalid/p.zip'),
            self.entry(url='https://user@example.invalid/p.zip'),
            self.entry(bytes=0),
            self.entry(bytes=33554433),
            self.entry(bytes='1'),
            self.entry(sha256='A' * 64),
            self.entry(sha256='0' * 63),
            self.entry(file='../escape.zip'),
            self.entry(file='sub\\pack.zip'),
            self.entry(file='sub/pack.zip'),
            self.entry(file='Pack.ZIP'),
            self.entry(file='pack.exe'),
            self.entry(file='.zip'),
            self.entry(file='a..zip'),
            self.entry(file='pack.zip\n'),
            self.entry(file='p' * 61 + '.zip'),
            {k: v for k, v in self.entry().items() if k != 'sha256'},
            'not an object',
        ]
        for entry in bad:
            with self.subTest(entry=entry):
                self.channel(entry)
                out = self.fetch({FEED_URL: str(self.pack), BUILT_IN: str(self.pack)})
                self.assertEqual((out['outcome'], out['requested']), ('failed', []))
                self.assertEqual(self.result_file()['reason'], 'channel')
                self.assertFalse(self.packs.exists())
        (self.install/'app'/'update-channel.json').write_text('{not json', encoding='utf-8')
        self.assertEqual(self.fetch({})['requested'], [])
        self.assertEqual(self.result_file()['reason'], 'channel')

    def test_r6_size_at_the_cap_is_accepted_by_the_filter(self):
        self.channel(self.entry(bytes=33554432))
        out = self.fetch({})
        self.assertEqual((out['requested'], self.result_file()['reason']), ([FEED_URL], 'connection'))

    # --- R2 ---------------------------------------------------------------------------------------------------------

    def test_r2_reasons(self):
        self.channel(self.entry())
        self.assertEqual(self.fetch({FEED_URL: '404'})['outcome'], 'failed')
        self.assertEqual(self.result_file()['reason'], 'none')
        self.fetch({})
        self.assertEqual(self.result_file()['reason'], 'connection')
        other = self.base/'other.zip'; other.write_bytes(b'x' * len(self.pack.read_bytes()))
        self.fetch({FEED_URL: str(other)})
        self.assertEqual(self.result_file()['reason'], 'mismatch')
        short = self.base/'short.zip'; short.write_bytes(self.pack.read_bytes()[:-1])
        self.fetch({FEED_URL: str(short)})
        self.assertEqual(self.result_file()['reason'], 'mismatch')
        record = self.result_file()
        self.assertEqual(set(record), {'schemaVersion', 'outcome', 'reason', 'checkedAt'})
        self.assertEqual((record['schemaVersion'], record['outcome']), (1, 'failed'))
        self.assertRegex(record['checkedAt'], r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')

    def test_r2_save_reasons_missing_user_folder_and_link(self):
        import _winapi
        self.channel(self.entry())
        missing = self.base/'not-set-up'
        (self.prefs/'portrait_pack.flag').write_bytes(b'')
        self.map.write_text(json.dumps({FEED_URL: str(self.pack)}), encoding='utf-8')
        p = self.harness('portrait', missing, self.prefs, self.map, self.install)
        out = json.loads(p.stdout)
        self.assertEqual((out['outcome'], out['requested']), ('failed', []))
        self.assertEqual(self.result_file()['reason'], 'save')
        self.assertFalse(missing.exists())
        outside = self.base/'outside'; outside.mkdir()
        (self.user/'ui-assets').mkdir()
        _winapi.CreateJunction(str(outside), str(self.packs))
        out = self.fetch({FEED_URL: str(self.pack)})
        self.assertEqual((out['outcome'], out['requested']), ('failed', []))
        self.assertEqual(self.result_file()['reason'], 'save')
        self.assertEqual(list(outside.iterdir()), [])

    def test_r2_success_and_present_write_no_reason(self):
        self.channel(self.entry())
        self.fetch({FEED_URL: str(self.pack)})
        self.assertEqual(self.result_file()['outcome'], 'installed')
        self.assertNotIn('reason', self.result_file())
        self.fetch({})
        self.assertEqual(self.result_file()['outcome'], 'present')
        self.assertNotIn('reason', self.result_file())

    # --- R7 ---------------------------------------------------------------------------------------------------------

    def info(self, prefs, mode):
        p = self.harness('launcherinfo', prefs, mode)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        return json.loads(p.stdout)

    def test_r7_text_names_the_version_and_features(self):
        out = self.info(self.prefs, 'default')
        text = json.loads(out['text'])
        self.assertEqual(text, {'schemaVersion': 1, 'launcherVersion': '1.1.0',
                                'features': ['portrait_pack', 'portrait_pack_reason', 'portrait_pack_channel']})
        self.assertEqual(out['environment'], out['text'])
        self.assertEqual(out['variable'], 'BA_PLANNER_LAUNCHER')

    def test_r7_file_is_written_beside_the_update_results_and_kept_identical(self):
        out = self.info(self.prefs, 'default')
        path = self.prefs/'launcher.json'
        self.assertEqual(path.read_bytes(), out['text'].encode('utf-8'))
        before = path.stat().st_mtime_ns
        self.info(self.prefs, 'default')
        self.assertEqual(path.stat().st_mtime_ns, before)
        path.write_text('{"schemaVersion":1,"launcherVersion":"1.0.0","features":[]}', encoding='utf-8')
        self.info(self.prefs, 'default')
        self.assertEqual(path.read_bytes(), out['text'].encode('utf-8'))
        self.assertEqual(sorted(p.name for p in self.prefs.iterdir()), ['launcher.json'])

    def test_r7_default_user_folder_is_not_created_until_the_backend_set_it_up(self):
        fresh = self.base/'fresh'/'v7'
        out = self.info(fresh/'update', 'default')
        self.assertFalse((self.base/'fresh').exists())
        self.assertTrue(out['environment'])
        fresh.mkdir(parents=True)
        self.info(fresh/'update', 'default')
        self.assertFalse((fresh/'update').exists())
        (fresh/'.v7-migration.json').write_text('{}', encoding='utf-8')
        self.info(fresh/'update', 'default')
        self.assertTrue((fresh/'update'/'launcher.json').is_file())

    def test_r7_a_chosen_user_folder_may_be_created(self):
        chosen = self.base/'chosen'
        self.info(chosen/'update', 'create')
        self.assertTrue((chosen/'update'/'launcher.json').is_file())

    def test_r7_launcher_publishes_before_the_update_and_passes_the_install_root(self):
        source = (LAUNCHER/'Program.cs').read_text(encoding='utf-8')
        compact = re.sub(r'\s+', '', source)
        publish = compact.index('LauncherInfo.Publish(Path.Combine(userRoot,"update"),!String.IsNullOrEmpty(userOverride));')
        self.assertLess(compact.index('if(userRootProblem!=null)'), publish)
        self.assertLess(publish, compact.index('UpdateWithProgress(rootDirectory,'))
        self.assertIn('PortraitPack.TryFetch(root,Path.GetDirectoryName(preferencesRoot),preferencesRoot);', compact)
        # the app is started by the launcher process itself (it inherits BA_PLANNER_LAUNCHER)
        self.assertIn('Process.Start(newProcessStartInfo{FileName=executablePath,', compact)
        self.assertNotIn('EnvironmentVariables', compact)

    def test_r7_user_agent_carries_the_new_launcher_version(self):
        p = self.harness('request', 'https://test.invalid/latest-app.json')
        self.assertEqual(json.loads(p.stdout)['userAgent'], 'BA-Planner-v7-Launcher/1.1.0')
        self.assertIn('internal const string LauncherVersion = "1.1.0";',
                      (LAUNCHER/'DistributionUpdater.cs').read_text(encoding='utf-8'))


class LauncherIconTests(unittest.TestCase):
    """U6: compile the real launcher with frontend/tool/compile_release_launcher.ps1 and read its icon resources."""

    @classmethod
    def setUpClass(cls):
        cls.compiled = tempfile.TemporaryDirectory(prefix='ba-g25c-launcher-')
        cls.addClassCleanup(cls.compiled.cleanup)
        cls.exe = Path(cls.compiled.name)/'BA Planner v7.exe'
        result = subprocess.run([powershell(), '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            str(ROOT/'frontend/tool/compile_release_launcher.ps1'), '-Output', str(cls.exe)],
            capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=120)
        if result.returncode or not cls.exe.is_file():
            raise AssertionError(result.stdout + result.stderr)

    @staticmethod
    def ico_images(path):
        raw = path.read_bytes()
        reserved, kind, count = struct.unpack_from('<HHH', raw, 0)
        assert (reserved, kind) == (0, 1) and count > 0
        images = []
        for i in range(count):
            size, offset = struct.unpack_from('<II', raw, 6 + 16 * i + 8)
            images.append(raw[offset:offset + size])
        return images

    @staticmethod
    def exe_icons(path):
        kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        kernel.LoadLibraryExW.restype = wintypes.HMODULE
        kernel.LoadLibraryExW.argtypes = [wintypes.LPCWSTR, wintypes.HANDLE, wintypes.DWORD]
        kernel.FindResourceW.restype = wintypes.HANDLE
        kernel.FindResourceW.argtypes = [wintypes.HMODULE, wintypes.LPVOID, wintypes.LPVOID]
        kernel.SizeofResource.restype = wintypes.DWORD
        kernel.SizeofResource.argtypes = [wintypes.HMODULE, wintypes.HANDLE]
        kernel.LoadResource.restype = wintypes.HANDLE
        kernel.LoadResource.argtypes = [wintypes.HMODULE, wintypes.HANDLE]
        kernel.LockResource.restype = ctypes.c_void_p
        kernel.LockResource.argtypes = [wintypes.HANDLE]
        kernel.FreeLibrary.argtypes = [wintypes.HMODULE]
        module = kernel.LoadLibraryExW(str(path), None, 0x2 | 0x20)  # DATAFILE | IMAGE_RESOURCE
        assert module, ctypes.get_last_error()
        try:
            def resource(kind, ident):
                found = kernel.FindResourceW(module, ctypes.c_void_p(ident), ctypes.c_void_p(kind))
                if not found:
                    return None
                size = kernel.SizeofResource(module, found)
                return ctypes.string_at(kernel.LockResource(kernel.LoadResource(module, found)), size)
            group = None
            for ident in [32512, *range(1, 128)]:
                group = resource(14, ident)  # RT_GROUP_ICON (csc /win32icon names it 32512)
                if group:
                    break
            assert group, 'no RT_GROUP_ICON'
            count = struct.unpack_from('<H', group, 4)[0]
            ids = [struct.unpack_from('<H', group, 6 + 14 * i + 12)[0] for i in range(count)]
            return [resource(3, ident) for ident in ids]  # RT_ICON
        finally:
            kernel.FreeLibrary(module)

    def test_u6_launcher_carries_every_image_of_the_app_logo(self):
        icon = ROOT/'frontend/windows/runner/resources/app_icon.ico'
        self.assertEqual(sorted(self.exe_icons(self.exe)), sorted(self.ico_images(icon)))

    # U6 remainder (EV 12-08 03:48): the two progress windows, created hidden from the compiled launcher in a separate
    # Windows PowerShell; WM_GETICON says whether the window carries an icon (a dialog frame has none unless one is set).
    WINDOW_ICON_SCRIPT = r'''param([string]$Exe)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace U6 -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int m, IntPtr w, IntPtr l);'
$launcher = [Reflection.Assembly]::LoadFrom($Exe)
$flags = [Reflection.BindingFlags]'Instance,Public,NonPublic'
$done = New-Object System.Threading.ManualResetEvent $false
$status = [Func[string]]{ 'checking' }
# Constructor arguments as plain objects (PowerShell would pass its PSObject wrappers).
$syncArgs = New-Object 'object[]' 1
$syncArgs[0] = 'unused.ps1'
$updateArgs = New-Object 'object[]' 2
$updateArgs[0] = $done.psobject.BaseObject
$updateArgs[1] = $status.psobject.BaseObject
$forms = [ordered]@{
    sync = $launcher.GetType('SyncProgressForm', $true).GetConstructors($flags)[0].Invoke($syncArgs)
    update = $launcher.GetType('UpdateProgressForm', $true).GetConstructors($flags)[0].Invoke($updateArgs)
}
$out = [ordered]@{}
foreach ($name in @($forms.Keys)) {
    $form = $forms[$name]
    $handle = $form.Handle
    $out[$name] = [ordered]@{
        big = ([U6.Win]::SendMessage($handle, 0x7F, [IntPtr]1, [IntPtr]::Zero) -ne [IntPtr]::Zero)
        small = ([U6.Win]::SendMessage($handle, 0x7F, [IntPtr]0, [IntPtr]::Zero) -ne [IntPtr]::Zero)
        visible = $form.Visible
    }
    $form.Dispose()
}
$out | ConvertTo-Json -Compress -Depth 4
'''

    def test_u6_progress_windows_carry_the_launcher_icon(self):
        script = Path(self.compiled.name)/'u6_window_icon.ps1'
        script.write_text(self.WINDOW_ICON_SCRIPT, encoding='ascii')
        p = subprocess.run([powershell(), '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
            str(script), '-Exe', str(self.exe)],
            capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=120)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        shown = {'big': True, 'small': True, 'visible': False}
        self.assertEqual(json.loads(p.stdout.strip().splitlines()[-1]), {'sync': shown, 'update': shown})
        compact = re.sub(r'\s+', '', (LAUNCHER/'Program.cs').read_text(encoding='utf-8'))
        self.assertEqual(compact.count('Icon=Program.OwnIcon();'), 2)
        self.assertIn('try{returnSystem.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);}'
                      'catch(Exception){returnnull;}', compact)

    def test_u6_release_build_uses_the_same_compile(self):
        build = (ROOT/'frontend/tool/build_windows_release.ps1').read_text(encoding='utf-8')
        self.assertIn('compile_release_launcher.ps1', build)
        self.assertNotIn('Add-Type', build)
        script = (ROOT/'frontend/tool/compile_release_launcher.ps1').read_bytes()
        self.assertTrue(all(b < 0x80 for b in script), 'Windows PowerShell 5.1 reads a BOM-less script as ANSI')


if __name__ == '__main__':
    unittest.main()
