"""CM 12-07 10:40 ㉕ candidate: the launcher fetches the JP early-student portrait pack only on the user's request
(portrait_pack.flag), accepts only the pinned bytes, never creates the default user folder and refuses links.
Offline: the compiled C# updater harness gets a URL → file map; a missing URL is offline. EV 12-07 00:22 1-1: the
launcher wraps the app start."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT/'backend/tests/fixtures/distribution_updater'
URL = ('https://github.com/coup-d-etat-pinkgorilla/plan-a-of-plana/releases/download/'
       'jp-portrait-pack-1/jp-portrait-eleven.zip')
BYTES = 675005
SHA = '96cef322fc5102643f1e330ff11a480b722791be8811f3fa570ac0d84a4b58f1'
EXE = None


def updater_source():
    return (ROOT/'frontend/windows/release_launcher/DistributionUpdater.cs').read_text(encoding='utf-8')


class PortraitPackLauncherTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        global EXE
        cls.compiled = tempfile.TemporaryDirectory(prefix='ba-portrait-compiled-')
        cls.addClassCleanup(cls.compiled.cleanup)
        EXE = Path(cls.compiled.name)/'UpdaterHarness.exe'
        shell = shutil.which('powershell.exe')
        if shell is None:
            raise unittest.SkipTest('Windows .NET Framework updater requires Windows PowerShell')
        result = subprocess.run([shell, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
            str(FIXTURES/'compile.ps1'), '-Updater',
            str(ROOT/'frontend/windows/release_launcher/DistributionUpdater.cs'),
            '-Harness', str(FIXTURES/'Harness.cs'), '-Output', str(EXE)],
            capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=60)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='ba-portrait-')
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.user = self.base/'user'; self.user.mkdir()
        self.prefs = self.user/'update'; self.prefs.mkdir()
        self.target = self.user/'ui-assets'/'packs'/'jp-portrait-eleven.zip'
        self.map = self.base/'map.json'

    def fake_pack(self, size=BYTES):
        # Synthetic bytes never carry the pinned SHA: they exercise the refusal paths only.
        return b'\0' * size

    def run_portrait(self, served=None, user=None):
        self.map.write_text(json.dumps(served or {}), encoding='utf-8')
        p = subprocess.run([str(EXE), 'portrait', str(user or self.user), str(self.prefs), str(self.map)],
                           capture_output=True, text=True, encoding='utf-8', timeout=20)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        return json.loads(p.stdout)

    def ask(self):
        (self.prefs/'portrait_pack.flag').write_bytes(b'')

    def result_file(self):
        return json.loads((self.prefs/'portrait_pack_last_result.json').read_text(encoding='utf-8'))

    def test_constants_match_the_backend_reader(self):
        reader = (ROOT/'backend/core/jp_portrait_supplement.py')
        source = updater_source()
        self.assertIn('internal const long Bytes = %d;' % BYTES, source)
        self.assertIn('internal const string Sha256 = "%s";' % SHA, source)
        self.assertIn('internal const string Url =\n        "%s";' % URL, source)
        self.assertIn(r'internal const string Relative = @"ui-assets\packs\jp-portrait-eleven.zip";', source)
        if reader.is_file():
            text = reader.read_text(encoding='utf-8')
            self.assertIn("PACK = 'ui-assets/packs/jp-portrait-eleven.zip'", text)
            self.assertIn('SIZE = %d' % BYTES, text)
            self.assertIn("SHA256 = '%s'" % SHA, text)

    def test_nothing_asked_means_no_network_and_no_file(self):
        out = self.run_portrait({URL: str(self.base)})
        self.assertEqual(out, {'outcome': None, 'requested': [], 'phases': []})
        self.assertFalse((self.user/'ui-assets').exists())
        self.assertFalse((self.prefs/'portrait_pack_last_result.json').exists())

    def test_wrong_bytes_are_refused_and_the_request_is_used_once(self):
        bad = self.base/'bad.zip'; bad.write_bytes(self.fake_pack())
        self.ask()
        out = self.run_portrait({URL: str(bad)})
        self.assertEqual(out['outcome'], 'failed')
        self.assertEqual(out['requested'], [URL])
        self.assertEqual(out['phases'], ['portraits'])
        self.assertFalse(self.target.exists())
        self.assertFalse(self.target.with_name('jp-portrait-eleven.zip.part').exists())
        self.assertFalse((self.prefs/'portrait_pack.flag').exists())
        self.assertEqual(self.result_file()['outcome'], 'failed')
        self.assertEqual(self.result_file()['schemaVersion'], 1)
        self.assertRegex(self.result_file()['checkedAt'], r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$')
        # used once: the next start does nothing
        self.assertEqual(self.run_portrait({URL: str(bad)})['requested'], [])

    def test_wrong_size_is_refused(self):
        short = self.base/'short.zip'; short.write_bytes(self.fake_pack(BYTES - 1))
        self.ask()
        self.assertEqual(self.run_portrait({URL: str(short)})['outcome'], 'failed')
        self.assertFalse(self.target.exists())

    def test_offline_is_a_recorded_failure(self):
        self.ask()
        out = self.run_portrait({})
        self.assertEqual((out['outcome'], out['requested']), ('failed', [URL]))
        self.assertEqual(self.result_file()['outcome'], 'failed')

    def test_missing_user_folder_is_not_created_and_not_fetched(self):
        missing = self.base/'not-set-up'
        self.ask()
        out = self.run_portrait({URL: str(self.base)}, user=missing)
        self.assertEqual((out['outcome'], out['requested']), ('failed', []))
        self.assertFalse(missing.exists())

    def test_linked_packs_folder_is_refused(self):
        import _winapi
        outside = self.base/'outside'; outside.mkdir()
        (self.user/'ui-assets').mkdir()
        _winapi.CreateJunction(str(outside), str(self.user/'ui-assets'/'packs'))
        bad = self.base/'bad.zip'; bad.write_bytes(self.fake_pack())
        self.ask()
        out = self.run_portrait({URL: str(bad)})
        self.assertEqual((out['outcome'], out['requested']), ('failed', []))
        self.assertEqual(list(outside.iterdir()), [])

    def test_real_pack_installs_then_counts_as_present(self):
        # The pinned pack is not in the repository; BA_PLANNER_PORTRAIT_PACK may point at a local copy.
        source = Path(os.environ.get('BA_PLANNER_PORTRAIT_PACK', '') or self.base/'none.zip')
        if not source.is_file() or hashlib.sha256(source.read_bytes()).hexdigest() != SHA:
            self.skipTest('pinned pack not on this PC')
        self.ask()
        out = self.run_portrait({URL: str(source)})
        self.assertEqual((out['outcome'], out['requested'], out['phases']), ('installed', [URL], ['portraits']))
        self.assertEqual(hashlib.sha256(self.target.read_bytes()).hexdigest(), SHA)
        self.ask()
        out = self.run_portrait({URL: str(source)})
        self.assertEqual((out['outcome'], out['requested']), ('present', []))

    def test_launcher_asks_after_the_update_and_wraps_the_app_start(self):
        source = (ROOT/'frontend/windows/release_launcher/Program.cs').read_text(encoding='utf-8')
        compact = re.sub(r'\s+', '', source)
        self.assertIn('PortraitPack.TryFetch(root,Path.GetDirectoryName(preferencesRoot),preferencesRoot);', compact)
        self.assertLess(compact.index('DistributionUpdater.TryUpdate(root,preferencesRoot'),
                        compact.index('PortraitPack.TryFetch('))
        self.assertIn('try{Process.Start(newProcessStartInfo{FileName=executablePath,', compact)
        self.assertIn('catch(Exception){MessageBox.Show(LauncherChecks.LaunchFailedMessage,', compact)
        self.assertIn('일본 서버 선행 학생 초상을 내려받고 있습니다', updater_source())


if __name__ == '__main__':
    unittest.main()
