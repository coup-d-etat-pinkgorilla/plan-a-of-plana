"""Offline synthetic M6 packaging: no real build/store/game or user state."""
from copy import deepcopy
from base64 import b64decode
from io import BytesIO, StringIO
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from jsonschema import Draft202012Validator, FormatChecker
from tools import package_release as m6

ROOT = Path(__file__).parents[2]
PUBLIC_FONT = ROOT / 'frontend/assets/fonts/GyeonggiTitle-Medium.ttf'
TEST_PNG = b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j6XkAAAAASUVORK5CYII=')
LICENSES = ROOT / 'frontend/assets/licenses'
LICENSE_FILES = ('THIRD-PARTY-NOTICES.txt', 'LGPL-2.1.txt', 'MaterialIcons-CC-BY-4.0.txt',
                 'GCC-exception-3.1.txt', 'GPL-3.0.txt')  # ⑮ AW-02 ③: the GCC runtime's texts
# AW-04: an app ZIP is public by default and then carries both channel URLs.
CHANNEL = {'latest_app_url': 'https://test.invalid/latest-app.json',
           'latest_data_url': 'https://test.invalid/latest-data.json'}


class ReleasePackageM6Tests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='ba-m6-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bundle = self.root / 'bundle'
        self.output = self.root / 'publish'
        self.bundle.mkdir()
        self.put('backend/data/metadata/v1/catalog.json', b'{"students":[]}\n')
        self.put('backend/core/backend_process.py', b'# synthetic runtime\n')
        self.put('ba_planner_v7.exe', b'inert executable fixture')
        # The app build ships the third-party notice and its full license texts as Flutter assets.
        for name in LICENSE_FILES:
            self.put(m6.LICENSE_ASSETS + name, (LICENSES / name).read_bytes())
        self.launcher = self.root / 'launcher.exe'
        self.launcher.write_bytes(b'inert launcher fixture')
        self.lock = self.root / 'ba-data.lock'
        self.lock.write_bytes(m6.json_bytes({'schema':'ba-client-data.lock.v1','consumer':'v7',
            'store_root':str(self.root / 'never-open-store'),'written_utc':'2026-10-20T00:00:00Z',
            'pins':{'jp':{'version_id':'jp-1.73.0-test','client_version':'1.73.0','bundle_revision':None,'files':{'catalog.json':'a'*64}}},
            'extracts':[{'server':'jp','version_id':'jp-1.73.0-test','kind':'student-stats',
                'path':'extracts/jp/jp-1.73.0-test/student-stats','provenance_sha256':'b'*64,
                'files':{'stats.json':'c'*64}}]}))

    def put(self, name, raw):
        p = self.bundle / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(raw)
        return p

    def run_package(self, mode='data', **kwargs):
        options = {'bundle_dir':self.bundle,'output_dir':self.output,'lock_path':self.lock,
                   'mode':mode,'app_version':'7.0.0-alpha.1',
                   'zip_url':'https://example.invalid/releases/{filename}', 'notes':'Synthetic data update'}
        if mode == 'app':
            options['launcher'] = self.launcher
            options.update(CHANNEL)
        options.update(kwargs)
        return m6.generate_release(**options)

    def validate(self, filename, payload):
        schema = json.loads((ROOT / 'contracts' / filename).read_text(encoding='utf-8'))
        Draft202012Validator.check_schema(schema)
        Draft202012Validator(schema, format_checker=FormatChecker()).validate(payload)

    def test_data_zip_exact_scope_manifest_hashes_and_real_descriptor(self):
        before = {p:p.read_bytes() for p in self.bundle.rglob('*') if p.is_file()}
        result = self.run_package()
        self.validate('data-snapshot-v1.schema.json', result['snapshot'])
        self.validate('release-latest-v1.schema.json', result['latest'])
        archive = Path(result['zip'])
        self.assertEqual(m6.file_pin(archive)['sha256'], result['latest']['sha256'])
        with zipfile.ZipFile(archive) as z:
            self.assertEqual(set(z.namelist()), {'release-manifest.json',
                'app/.ba_planner_data_snapshot.json','app/CHANGELOG-data.md',
                'app/backend/data/metadata/v1/catalog.json'})
            manifest = json.loads(z.read('release-manifest.json'))
            self.validate('release-package-v1.schema.json', manifest)
            for entry in manifest['files']:
                raw = z.read(entry['path'])
                self.assertEqual(entry['sha256'], m6.sha(raw))
                self.assertEqual(entry['bytes'], len(raw))
            self.assertEqual(result['latest']['dataSnapshotSha256'], m6.sha(z.read('app/.ba_planner_data_snapshot.json')))
        self.assertEqual(before, {p:p.read_bytes() for p in self.bundle.rglob('*') if p.is_file()})
        self.assertNotIn('store_root', json.dumps(result['snapshot']))
        self.assertNotIn(str(self.root), json.dumps(result['snapshot']))

    def test_research_data_directories_block_both_packages_before_publication(self):
        for folder in ('Battle_Rules', 'Asset_Map'):
            directory = self.bundle / 'backend/data' / folder
            directory.mkdir()
            for mode in ('app', 'data'):
                with self.subTest(folder=folder, mode=mode):
                    with self.assertRaisesRegex(ValueError, 'developer research input'):
                        self.run_package(mode)
                    self.assertFalse(self.output.exists())
            directory.rmdir()

    def test_research_dto_is_excluded_from_app_and_outside_data_scope(self):
        self.put('backend/core/Battle_Execution_DTO.py', b'# not an app module')
        with self.assertRaisesRegex(ValueError, 'developer research input'):
            self.run_package('app')
        self.assertFalse(self.output.exists())
        with zipfile.ZipFile(self.run_package('data')['zip']) as archive:
            self.assertFalse(any('battle_execution_dto' in p.casefold() for p in archive.namelist()))

    def test_rejects_extractor_reference_pack_even_with_alpha_image_option(self):
        self.put('backend/assets/recognition/ASSET_PACK/manifest.json', b'{}')
        for allow_images in (False, True):
            with self.subTest(allow_images=allow_images):
                with self.assertRaisesRegex(ValueError, 'extractor reference pack'):
                    self.run_package('app', allow_bundled_recognition_assets=allow_images)
                self.assertFalse(any(self.output.glob('*.zip')))

    def test_full_zip_has_bootstrap_and_app_and_omits_separate_devtools(self):
        self.put('developer_tools/private.exe', b'do not distribute')
        self.put('BA-Planner-v7-old.zip', b'old output')
        self.put('Plan-A-of-Plana-old.zip.sha256', b'old checksum')
        result = self.run_package('app')
        self.assertTrue(Path(result['zip']).name.startswith('Plan-A-of-Plana-app-'))
        with zipfile.ZipFile(result['zip']) as z:
            self.assertNotIn('app/BA-Planner-v7-old.zip', z.namelist())
            self.assertNotIn('app/Plan-A-of-Plana-old.zip.sha256', z.namelist())
            self.assertEqual(z.read('BA Planner v7.exe'), self.launcher.read_bytes())
            self.assertIn('app/ba_planner_v7.exe', z.namelist())
            self.assertIn('app/backend/core/backend_process.py', z.namelist())
            self.assertFalse(any('developer_tools' in name for name in z.namelist()))

    def test_portrait_pack_matches_reviewed_pins_in_app_channel_only(self):
        from core import jp_portrait_supplement as pack
        name = Path(pack.PACK).name
        url = 'https://example.invalid/packs/' + name
        channel = json.loads(m6.channel_bytes('app', CHANNEL['latest_app_url'], CHANNEL['latest_data_url'], url))
        self.assertEqual(channel['portraitPack'], dict(url=url, bytes=pack.SIZE, sha256=pack.SHA256, file=name))
        with self.assertRaisesRegex(ValueError, 'four reviewed icon images'):
            self.run_package('app', portrait_pack_url=url)
        with self.assertRaises(ValueError):
            self.run_package('data', portrait_pack_url=url)
        for bad in (url.replace('https:', 'http:'), url + '#fragment', url + '.other'):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.run_package('app', portrait_pack_url=bad)

    @unittest.skipUnless(os.name == 'nt', 'Windows launcher resources')
    def test_own_icon_only_in_the_compiled_root_launcher(self):
        from tools.release_runner_icon import runner_icon_offsets
        compile_result = subprocess.run(['powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                                         str(ROOT/'frontend/tool/compile_release_launcher.ps1'),
                                         '-Output', str(self.root/'own.exe')], capture_output=True, timeout=90)
        self.assertEqual(compile_result.returncode, 0, compile_result.stderr.decode(errors='replace'))
        raw = (self.root/'own.exe').read_bytes()
        offsets = runner_icon_offsets(raw, launcher=True)
        self.assertEqual(len(offsets), 4)
        self.launcher.write_bytes(raw)
        from core import jp_portrait_supplement as pack
        url = 'https://example.invalid/packs/' + Path(pack.PACK).name
        out = self.run_package('app', portrait_pack_url=url)
        with zipfile.ZipFile(out['zip']) as archive:
            self.assertEqual(archive.read('BA Planner v7.exe'), raw)
            self.assertEqual(archive.read('app/update-channel.json'), (self.output/'update-channel.json').read_bytes())
            self.assertEqual(json.loads(archive.read('app/update-channel.json'))['portraitPack']['sha256'], pack.SHA256)
        self.put('other.exe', raw)
        with self.assertRaisesRegex(ValueError, 'rule 11'):
            self.run_package('app')
        (self.bundle/'other.exe').unlink()
        # A second copy of the artwork outside its PE resource is still blocked.
        self.launcher.write_bytes(raw + (ROOT/'frontend/windows/runner/resources/app_icon.ico').read_bytes())
        with self.assertRaisesRegex(ValueError, 'rule 11'):
            self.run_package('app')

    def test_channel_in_app_manifest_matches_publication_sidecar(self):
        urls = {'latest_app_url':'https://test.invalid/latest-app.json',
                'latest_data_url':'https://test.invalid/latest-data.json'}
        result = self.run_package('app',**urls)
        with zipfile.ZipFile(result['zip']) as archive:
            data = archive.read('app/update-channel.json')
            self.assertEqual(json.loads(data),{'latestAppUrl':urls['latest_app_url'],'latestDataUrl':urls['latest_data_url']})
            manifest = json.loads(archive.read('release-manifest.json'))
            pin = next(row for row in manifest['files'] if row['path']=='app/update-channel.json')
            self.assertEqual(pin['sha256'],m6.sha(data))
        self.assertEqual(data,(self.output/'update-channel.json').read_bytes())
        channel_path = self.bundle/'Update-Channel.json'
        channel_path.write_bytes(data)
        repeated = self.run_package('app',**urls)
        with zipfile.ZipFile(repeated['zip']) as archive:
            self.assertEqual(['app/update-channel.json'],
                             [p for p in archive.namelist() if p.casefold()=='app/update-channel.json'])
        channel_path.write_bytes(b'{}')
        with self.assertRaisesRegex(ValueError,'different update channel'):
            self.run_package('app',**urls)
        for mode,app,data in [('app',urls['latest_app_url'],None),('data',*urls.values()),
                              ('app','https://user@example.invalid/test',urls['latest_data_url'])]:
            with self.subTest(mode=mode,app=app), self.assertRaises(ValueError):
                self.run_package(mode,latest_app_url=app,latest_data_url=data)

    def test_repeat_is_byte_identical_and_changelog_appends_once(self):
        first = self.run_package()
        raw = Path(first['zip']).read_bytes()
        notes = (self.output / 'CHANGELOG-data.md').read_bytes()
        second = self.run_package()
        self.assertEqual(raw, Path(second['zip']).read_bytes())
        self.assertEqual(notes, (self.output / 'CHANGELOG-data.md').read_bytes())
        self.assertEqual(notes.count(b'<!-- ba-data:'), 1)

    def test_projected_client_store_fixture_cannot_label_release(self):
        fixture = json.loads((ROOT/'backend/tests/fixtures/client_data_store_m1.json').read_bytes())
        self.lock.write_text(json.dumps(fixture['lock']),encoding='utf8')
        with self.assertRaisesRegex(ValueError,'test fixture'):
            self.run_package('app')
        self.assertFalse(self.output.exists())

    def test_same_game_pin_new_data_gets_new_snapshot_and_zip_identity(self):
        first = self.run_package()
        self.put('backend/data/metadata/v1/catalog.json', b'{"students":["new"]}\n')
        second = self.run_package()
        self.assertEqual(first['latest']['appVersion'], second['latest']['appVersion'])
        self.assertEqual(first['latest']['dataVersionId'], second['latest']['dataVersionId'])
        self.assertNotEqual(first['latest']['dataSnapshotSha256'], second['latest']['dataSnapshotSha256'])
        self.assertNotEqual(first['zip'], second['zip'])
        self.assertEqual((self.output / 'CHANGELOG-data.md').read_bytes().count(b'<!-- ba-data:'), 2)

    def test_same_identity_changed_notes_cannot_republish(self):
        self.run_package()
        old = (self.output / 'latest-data.json').read_bytes()
        with self.assertRaisesRegex(ValueError, 'different changelog notes'):
            self.run_package(notes='silently changed')
        self.assertEqual(old, (self.output / 'latest-data.json').read_bytes())

    def test_missing_app_executable_or_launcher_rejected(self):
        with self.assertRaises(ValueError): self.run_package('app', launcher=None)
        (self.bundle / 'ba_planner_v7.exe').unlink()
        with self.assertRaises(ValueError): self.run_package('app')
        self.assertFalse(self.output.exists())

    def test_unknown_mode_versions_and_unsafe_urls_rejected_before_writes(self):
        for kwargs in ({'mode':'all'},{'app_version':'../7'},{'min_launcher':'1'},
                       {'zip_url':'http://example.invalid/a.zip'},
                       {'zip_url':'https://user:pass@example.invalid/a.zip'},
                       {'zip_url':'https://example.invalid/{filename}#fragment'},
                       {'zip_url':'https://example.invalid/wrong.zip'},{'notes':''}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError): self.run_package(**kwargs)
        self.assertFalse(self.output.exists())

    def test_shared_store_or_data_input_output_rejected(self):
        for path in (self.root/'never-open-store'/'publish',self.bundle/'backend/data/publish'):
            with self.subTest(path=path), self.assertRaises(ValueError): self.run_package(output_dir=path)
            self.assertFalse(path.exists())

    def test_invalid_lock_does_not_produce_output_or_touch_store(self):
        lock = json.loads(self.lock.read_bytes());lock['extracts'][0]['version_id']='jp-other'
        self.lock.write_bytes(m6.json_bytes(lock))
        with self.assertRaises(ValueError): self.run_package()
        self.assertFalse(self.output.exists())
        self.assertFalse((self.root/'never-open-store').exists())

    def test_private_data_developer_writer_and_game_images_reject_full_zip(self):
        for name in ('repository/profile.json','backend/tools/developer_tools.py',
                     'data/flutter_assets/assets/student_portraits/test.png',
                     'backend/assets/recognition/v1/test.png','data/flutter_assets/assets/GyeonggiTitle-Medium.ttf'):
            p = self.put(name, b'private synthetic sentinel')
            with self.subTest(name=name), self.assertRaises(ValueError): self.run_package('app')
            p.unlink()
            # Keep only empty parent directories; a private directory is itself a rejection.
            for parent in sorted(self.bundle.rglob('*'), reverse=True):
                if parent.is_dir() and not any(parent.iterdir()): parent.rmdir()
        self.assertFalse(self.output.exists())

    def test_data_zip_rejects_code_in_data_and_does_not_include_other_app_code(self):
        p = self.put('backend/data/hidden.py', b'not data')
        with self.assertRaises(ValueError): self.run_package()
        p.unlink()
        self.assertFalse(self.output.exists())

    def test_input_mutation_during_archiving_does_not_publish_latest(self):
        original = m6._zip_entry
        def mutate(archive, name, **kwargs):
            if name.endswith('catalog.json'):
                kwargs['source'].write_bytes(b'changed in flight')
            return original(archive, name, **kwargs)
        with patch.object(m6, '_zip_entry', side_effect=mutate), self.assertRaisesRegex(ValueError, 'changed while archiving'):
            self.run_package()
        self.assertFalse((self.output/'latest-data.json').exists())
        self.assertEqual(list(self.output.iterdir()), [])

    def test_output_inside_bundle_does_not_archive_previous_release_recursively(self):
        self.output = self.bundle
        self.run_package()
        result = self.run_package()
        with zipfile.ZipFile(result['zip']) as z:
            self.assertFalse(any(name.endswith(('.zip','.sha256','latest.json',
                                                 'latest-app.json','latest-data.json')) for name in z.namelist()))

    def test_app_data_descriptors_survive_independent_channel_publication(self):
        app = self.run_package('app')
        app_raw = (self.output/'latest-app.json').read_bytes()
        self.put('backend/data/metadata/v1/catalog.json', b'{"students":["updated"]}\n')
        data = self.run_package()
        self.assertEqual(app_raw, (self.output/'latest-app.json').read_bytes())
        data_raw = (self.output/'latest-data.json').read_bytes()
        self.assertEqual(json.loads(app_raw)['zipUrl'], app['latest']['zipUrl'])
        self.assertEqual(json.loads(data_raw), data['latest'])
        newer = self.run_package('app', app_version='7.0.0-alpha.2')
        self.assertEqual(data_raw, (self.output/'latest-data.json').read_bytes())
        self.assertNotEqual(newer['latest']['appVersion'], data['latest']['appVersion'])
        # Consumer must choose this new app before considering the now-incompatible data entry.
        self.assertEqual(Path(data['latestPath']).name, 'latest-data.json')
        self.assertFalse((self.output/'latest.json').exists())

    def test_public_package_contains_only_the_eight_approved_image_paths(self):
        prefix='data/flutter_assets/assets/'
        expected={prefix+'home_menu/'+name+'.png' for name in
                  ('inventory','plan','pvp','scan','shittim','statistics','students')}
        expected.add(prefix+'studio_features/plan_a_title.png')
        for path in expected:
            self.put(path, TEST_PNG)
        result=self.run_package('app')
        with zipfile.ZipFile(result['zip']) as archive:
            images={name for name in archive.namelist() if Path(name).suffix.lower() in m6.IMAGES}
            self.assertEqual(images,{'app/'+path for path in expected})
            self.assertIs(json.loads(archive.read('release-manifest.json'))['bundledUiAssets'],True)
        repeat=self.run_package('app',allow_bundled_ui_assets=True)
        self.assertEqual(result['latest']['sha256'],repeat['latest']['sha256'])

    def test_ninth_or_misplaced_image_fails_before_publication(self):
        self.put('data/flutter_assets/assets/home_menu/inventory.png',b'approved')
        for path in ('data/flutter_assets/assets/home_menu/extra.png','data/flutter_assets/assets/item_backgrounds/square.png',
                     'data/flutter_assets/assets/home_menu/Plan.png','elsewhere/plan.png','packages/other/image.webp',
                     'data/flutter_assets/assets/extra.SVG','backend/assets/recognition/v1/control.png'):
            with self.subTest(path=path):
                candidate=self.put(path,b'fixture')
                try:
                    for flags in ({},{'allow_bundled_ui_assets':True,'allow_bundled_recognition_assets':True}):
                        with self.assertRaisesRegex(ValueError,'first-run game assets'):
                            self.run_package('app',**flags)
                        self.assertFalse(self.output.exists())
                finally:
                    candidate.unlink()

    def test_content_audit_checks_sources_generated_metadata_and_launcher(self):
        result=self.run_package('app')
        audit=result['payloadAudit']
        with zipfile.ZipFile(result['zip']) as archive:
            self.assertEqual(len(archive.namelist()),audit['before']['files'])
        self.assertEqual(audit['before'],audit['after'])
        self.assertEqual(set(map(str,range(1,13))),set(audit['after']['rules']))
        previous=(self.output/'latest-app.json').read_bytes()
        self.launcher.write_bytes(TEST_PNG)
        with self.assertRaisesRegex(ValueError,'before packaging: release content blocked'):
            self.run_package('app',app_version='1.0.1')
        self.assertEqual(previous,(self.output/'latest-app.json').read_bytes())
        self.launcher.write_bytes(b'inert launcher fixture')
        with self.assertRaisesRegex(ValueError,'before packaging: release content blocked'):
            self.run_package('app',app_version='1.0.1',notes='Synthetic test location C:/Users/TestPersonX/doc/file')
        self.assertEqual(previous,(self.output/'latest-app.json').read_bytes())

    def test_content_audit_rejects_nested_picture_and_invalid_approved_picture(self):
        buf=BytesIO()
        with zipfile.ZipFile(buf,'w') as z:
            z.writestr('photo.png',TEST_PNG)
        p=self.put('backend/data/note.zip',buf.getvalue())
        with self.assertRaisesRegex(ValueError,'before packaging: release content blocked'):
            self.run_package('app')
        p.unlink()
        self.put('data/flutter_assets/assets/home_menu/plan.png',buf.getvalue())
        with self.assertRaisesRegex(ValueError,'before packaging: release content blocked'):
            self.run_package('app')
        self.assertFalse(self.output.exists())

    def test_post_audit_rejects_extra_member_before_replacing_published_descriptor(self):
        result=self.run_package('app')
        previous={p.name:p.read_bytes() for p in self.output.iterdir()}
        real=m6._zip_entry
        def append_member(archive,name,**args):
            real(archive,name,**args)
            if name=='release-manifest.json':
                archive.writestr('unexpected.txt','extra')
        with patch.object(m6,'_zip_entry',side_effect=append_member):
            with self.assertRaisesRegex(ValueError,'after packaging: unexpected or duplicate'):
                self.run_package('app',app_version='1.0.1')
        self.assertEqual(previous,{p.name:p.read_bytes() for p in self.output.iterdir()})

    def test_alpha_ui_flag_cannot_allow_recognition_private_or_data_mode(self):
        for name in ('backend/assets/recognition/v1/synthetic.png',
                     'backend/tools/hidden.py', 'profiles/secret.json'):
            path = self.put(name, b'forbidden synthetic sentinel')
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.run_package('app', allow_bundled_ui_assets=True)
            path.unlink()
            for parent in sorted(self.bundle.rglob('*'), reverse=True):
                if parent.is_dir() and not any(parent.iterdir()): parent.rmdir()
        for value in (True, 'yes'):
            with self.subTest(value=value), self.assertRaises(ValueError):
                self.run_package(allow_bundled_ui_assets=value)
        self.assertFalse(self.output.exists())

    def test_approved_public_font_gets_unchanged_notice_even_without_ui_flag(self):
        font = self.put(m6.GYEONGGI_PATH, PUBLIC_FONT.read_bytes())
        result = self.run_package('app')
        with zipfile.ZipFile(result['zip']) as z:
            self.assertEqual(z.read('app/' + m6.GYEONGGI_PATH), font.read_bytes())
            self.assertEqual(z.read('app/licenses/GyeonggiTitle-LICENSE.txt'), m6.GYEONGGI_NOTICE.read_bytes())
            manifest = json.loads(z.read('release-manifest.json'))
            self.assertIs(manifest['bundledUiAssets'], False)
            self.assertIn('app/licenses/GyeonggiTitle-LICENSE.txt', {f['path'] for f in manifest['files']})

    @unittest.skipUnless(os.name == 'nt', 'Windows resource compiler test')
    def test_compiled_runner_ring_is_limited_to_the_four_icon_resources(self):
        from tools.release_runner_icon import runner_icon_offsets
        sdk = Path(os.environ['ProgramFiles(x86)']) / 'Windows Kits/10/bin'
        compilers = sorted(sdk.glob('*/x64/rc.exe'))
        csc = Path(os.environ['SystemRoot']) / 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        if not compilers or not csc.is_file():
            self.skipTest('Windows SDK and .NET Framework compilers required')
        shutil.copyfile(ROOT/'frontend/windows/runner/resources/app_icon.ico', self.root/'ring.ico')
        (self.root/'icon.rc').write_text('LANGUAGE 9, 1\n101 ICON "ring.ico"\n', encoding='ascii')
        (self.root/'stub.cs').write_text('class Stub { static void Main() {} }', encoding='ascii')
        subprocess.run([str(compilers[-1]),'/nologo','/fo','icon.res','icon.rc'], cwd=self.root, check=True, capture_output=True)
        subprocess.run([str(csc),'/nologo','/target:winexe','/win32res:icon.res','/out:runner.exe','stub.cs'],
                       cwd=self.root, check=True, capture_output=True)
        runner=(self.root/'runner.exe').read_bytes()
        positions=sorted(runner_icon_offsets(runner))
        self.assertEqual(4,len(positions))
        target=self.put('ba_planner_v7.exe',runner)
        with patch('tools.release_runner_icon.runner_icon_offsets',return_value=set()):
            with self.assertRaisesRegex(ValueError,'rule 11'):
                self.run_package('app')
        result=self.run_package('app')
        self.assertEqual(result['payloadAudit']['before'],result['payloadAudit']['after'])
        with zipfile.ZipFile(result['zip']) as archive:
            self.assertEqual(runner,archive.read('app/ba_planner_v7.exe'))
        self.launcher.write_bytes(runner)
        with self.assertRaisesRegex(ValueError,'rule 11'):
            self.run_package('app')
        self.launcher.write_bytes(b'inert launcher fixture')
        # The same approved bytes elsewhere in the runner are not an icon resource.
        from tools.release_payload_content import png_info
        pos=positions[0]
        target.write_bytes(runner+runner[pos:png_info(runner,pos)[2]])
        with self.assertRaisesRegex(ValueError,'rule 11'):
            self.run_package('app')
        damaged=bytearray(runner)
        damaged[pos+40] ^= 1
        target.write_bytes(damaged)
        with self.assertRaisesRegex(ValueError,'rule 11'):
            self.run_package('app')

    def test_public_font_requires_exact_approved_bytes_and_notice(self):
        self.put(m6.GYEONGGI_PATH, b'synthetic pinned font')
        with self.assertRaisesRegex(ValueError, 'unapproved GyeonggiTitle'):
            self.run_package('app', allow_bundled_ui_assets=True)
        self.put(m6.GYEONGGI_PATH, PUBLIC_FONT.read_bytes())
        self.put('licenses/GyeonggiTitle-LICENSE.txt', b'different notice')
        with self.assertRaisesRegex(ValueError, 'differs from approved notice'):
            self.run_package('app')
        self.assertFalse(self.output.exists())

    def test_data_manifest_cannot_claim_bundled_ui_assets(self):
        result = self.run_package()
        with zipfile.ZipFile(result['zip']) as z:
            manifest = json.loads(z.read('release-manifest.json'))
        self.assertIs(manifest['bundledUiAssets'], False)
        manifest['bundledUiAssets'] = True
        schema = json.loads((ROOT/'contracts/release-package-v1.schema.json').read_text(encoding='utf-8'))
        self.assertFalse(Draft202012Validator(schema).is_valid(manifest))

    def test_schema_fixture_positive_and_negative(self):
        fixture = json.loads((ROOT/'contracts/fixtures/release_latest_v1.json').read_text())
        schema = json.loads((ROOT/'contracts/release-latest-v1.schema.json').read_text())
        validator = Draft202012Validator(schema, format_checker=FormatChecker())
        for case in fixture['cases']:
            with self.subTest(case=case['id']):
                self.assertEqual(validator.is_valid(case['message']), case['valid'])
        bad = deepcopy(fixture['cases'][0]['message']);bad['extra']=True
        self.assertFalse(validator.is_valid(bad))

    def test_snapshot_and_zip_schemas_reject_traversal_at_every_depth(self):
        for schema_name in ('data-snapshot-v1.schema.json','release-package-v1.schema.json'):
            schema = json.loads((ROOT/'contracts'/schema_name).read_text())
            validator = Draft202012Validator(schema['properties']['files']['items'])
            for path in ('backend/data/../outside.json','backend/data/sub/../../outside.json',
                         '../outside.json','/absolute.json','C:/outside.json',
                         'backend/data/./file.json','backend/data/a\\file.json','backend/data/a\x00.json'):
                with self.subTest(schema=schema_name,path=path):
                    self.assertFalse(validator.is_valid({'path':path,'bytes':1,'sha256':'a'*64}))
            self.assertTrue(validator.is_valid({'path':'backend/data/v1/a.json','bytes':1,'sha256':'a'*64}))

    def test_legacy_recognition_flag_does_not_admit_packaged_images(self):
        self.put('backend/assets/recognition/v1/templates/control.png',b'fixture')
        with self.assertRaisesRegex(ValueError,'first-run game assets'):
            self.run_package('app',allow_bundled_recognition_assets=True)
        self.assertFalse(self.output.exists())

    def test_recognition_flag_rejects_ui_other_backend_and_private_files(self):
        for name in ('data/flutter_assets/assets/portrait.png','backend/assets/unrelated.png',
                     'backend/assets/recognition/other/test.png','backend/tools/x.py','profiles/private.json'):
            with self.subTest(name=name):
                p=self.put(name,b'forbidden sentinel')
                with self.assertRaises(ValueError):self.run_package('app',allow_bundled_recognition_assets=True)
                p.unlink()
                for d in sorted(self.bundle.rglob('*'),reverse=True):
                    if d.is_dir() and not any(d.iterdir()):d.rmdir()

    def test_recognition_flag_is_boolean_app_only_and_data_schema_false(self):
        for value in (True,'yes',1):
            with self.subTest(value=value),self.assertRaises(ValueError):
                self.run_package(allow_bundled_recognition_assets=value)
        with self.assertRaises(ValueError):self.run_package('app',allow_bundled_recognition_assets=1)
        result=self.run_package()
        with zipfile.ZipFile(result['zip']) as z:manifest=json.loads(z.read('release-manifest.json'))
        self.assertIs(manifest['bundledRecognitionAssets'],False)
        manifest['bundledRecognitionAssets']=True
        self.assertFalse(Draft202012Validator(json.loads((ROOT/'contracts/release-package-v1.schema.json').read_bytes())).is_valid(manifest))

    def test_recognition_medium_font_requires_flag_and_approved_hash(self):
        p=self.put('backend/assets/recognition/v1/templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf',PUBLIC_FONT.read_bytes())
        with self.assertRaises(ValueError):self.run_package('app')
        result=self.run_package('app',allow_bundled_recognition_assets=True)
        with zipfile.ZipFile(result['zip']) as z:
            self.assertEqual(z.read('app/licenses/GyeonggiTitle-LICENSE.txt'),m6.GYEONGGI_NOTICE.read_bytes())
        p.write_bytes(b'changed font')
        with self.assertRaises(ValueError):self.run_package('app',allow_bundled_recognition_assets=True)

    def test_recognition_font_alias_is_also_pinned_and_requires_its_own_flag(self):
        p=self.put('backend/assets/recognition/v1/templates/student_equipment/equipment_level_medium.ttf',PUBLIC_FONT.read_bytes())
        with self.assertRaises(ValueError):self.run_package('app',allow_bundled_ui_assets=True)
        result=self.run_package('app',allow_bundled_recognition_assets=True)
        with zipfile.ZipFile(result['zip']) as z:
            self.assertEqual(z.read('app/licenses/GyeonggiTitle-LICENSE.txt'), m6.GYEONGGI_NOTICE.read_bytes())
        p.write_bytes(b'corrupt font')
        with self.assertRaises(ValueError):self.run_package('app',allow_bundled_recognition_assets=True)

    def test_public_app_zip_requires_update_channel_unless_explicitly_internal(self):
        # AW-04: the installed app keeps the channel of its own app ZIP; without one it never updates.
        no_channel = {'latest_app_url': None, 'latest_data_url': None}
        with self.assertRaisesRegex(ValueError, 'public app ZIP requires both update channel URLs'):
            self.run_package('app', **no_channel)
        self.assertFalse(self.output.exists())
        result = self.run_package('app', internal_no_update_channel=True, **no_channel)
        self.assertEqual('none-internal', result['updateChannel'])
        with zipfile.ZipFile(result['zip']) as archive:
            self.assertFalse(any(p.casefold().endswith('update-channel.json') for p in archive.namelist()))
            self.assertIn('업데이트 채널 없음', archive.read('app/CHANGELOG-data.md').decode('utf-8'))
        self.assertFalse((self.output / 'update-channel.json').exists())
        public = self.run_package('app', app_version='7.0.0-alpha.2')
        self.assertEqual('included', public['updateChannel'])
        self.assertEqual('not-applicable-data', self.run_package()['updateChannel'])
        with self.assertRaisesRegex(ValueError, 'cannot be combined with channel URLs'):
            self.run_package('app', app_version='7.0.0-alpha.3', internal_no_update_channel=True)
        for value in (1, 'yes'):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, 'app-only internal option'):
                self.run_package('app', app_version='7.0.0-alpha.3', internal_no_update_channel=value, **no_channel)
        with self.assertRaisesRegex(ValueError, 'app-only internal option'):
            self.run_package(internal_no_update_channel=True)
        self.put('update-channel.json', b'{}')
        with self.assertRaisesRegex(ValueError, 'bundle contains an update channel'):
            self.run_package('app', app_version='7.0.0-alpha.3', internal_no_update_channel=True, **no_channel)
        with self.assertRaisesRegex(ValueError, 'public app ZIP requires'):
            self.run_package('app', app_version='7.0.0-alpha.3', **no_channel)
        self.assertFalse(any('7.0.0-alpha.3' in p.name for p in self.output.iterdir()))

    def test_cli_names_the_internal_option_and_accepts_it(self):
        argv = ['package_release.py', '--bundle-dir', str(self.bundle), '--output-dir', str(self.output),
                '--lock', str(self.lock), '--mode', 'app', '--app-version', '1.0.0',
                '--zip-url', 'https://example.invalid/releases/{filename}', '--notes', 'attended build',
                '--launcher', str(self.launcher)]
        with patch('sys.argv', argv), patch('sys.stderr', new_callable=StringIO) as error:
            with self.assertRaises(SystemExit) as stop:
                m6.main()
        self.assertEqual(1, stop.exception.code)
        self.assertIn('--internal-no-update-channel', error.getvalue())
        self.assertFalse(self.output.exists())
        with patch('sys.argv', argv + ['--internal-no-update-channel']), patch('sys.stdout', new_callable=StringIO) as out:
            self.assertEqual(0, m6.main())
        self.assertEqual('none-internal', json.loads(out.getvalue())['updateChannel'])

    def test_app_zip_requires_notice_entries_and_full_license_texts(self):
        # CM 2026-11-29 19:35 (AW-02 item 6), AW-48 and AW-32.
        notice = self.bundle / m6.THIRD_PARTY_NOTICES
        original = notice.read_bytes()
        result = self.run_package('app')
        with zipfile.ZipFile(result['zip']) as archive:
            for name in LICENSE_FILES:
                self.assertEqual((LICENSES / name).read_bytes(), archive.read('app/' + m6.LICENSE_ASSETS + name))
        previous = (self.output / 'latest-app.json').read_bytes()
        broken = {
            'GCC runtime': original.replace(b'GPL-3.0-or-later WITH GCC-exception-3.1', b'GPL-3.0-or-later'),
            'GCC runtime split': original.replace(b'  License: GPL-3.0-or-later WITH', b'\n  License: GPL-3.0-or-later WITH'),
            'GCC runtime full texts': original.replace(b'GCC-exception-3.1.txt and GPL-3.0.txt', b'the NumPy license'),
            'FriBiDi loader': original.replace(b'fribidi-shim', b'loader'),
            'FriBiDi full text': original.replace(b'assets/licenses/LGPL-2.1.txt', b'assets/licenses/LGPL.txt'),
            'Material Icons': original.replace(b'CC-BY-4.0 (Creative', b'Apache-2.0 (Creative'),
            'MIT License text': original.replace(b'Permission is hereby granted', b'Permission granted'),
            'Flutter MPL 2.0 data': original.replace(b'License: MPL-2.0', b'License: see NOTICES'),
        }
        for label, raw in broken.items():
            with self.subTest(label=label):
                self.assertNotEqual(original, raw)
                notice.write_bytes(raw)
                with self.assertRaisesRegex(ValueError, 'third-party notice lacks the required entry'):
                    self.run_package('app', app_version='7.0.0-alpha.2')
        notice.unlink()
        with self.assertRaisesRegex(ValueError, 'requires the third-party notice'):
            self.run_package('app', app_version='7.0.0-alpha.2')
        notice.write_bytes(original)
        for name in LICENSE_FILES[1:]:
            with self.subTest(name=name):
                text = self.bundle / m6.LICENSE_ASSETS / name
                text.write_bytes(text.read_bytes() + b'\nchanged\n')
                with self.assertRaisesRegex(ValueError, 'differs from the approved text'):
                    self.run_package('app', app_version='7.0.0-alpha.2')
                text.unlink()
                with self.assertRaisesRegex(ValueError, 'requires the full license text'):
                    self.run_package('app', app_version='7.0.0-alpha.2')
                text.write_bytes((LICENSES / name).read_bytes())
        self.assertEqual(previous, (self.output / 'latest-app.json').read_bytes())
        self.assertFalse(any('7.0.0-alpha.2' in p.name for p in self.output.iterdir()))
        notice.unlink()
        self.run_package()  # a data-only ZIP carries no Flutter assets

    def test_numpy_openblas_dll_requires_its_gcc_runtime_license_text(self):
        site = 'backend/.venv/Lib/site-packages/'
        self.put(site + 'numpy.libs/libscipy_openblas64_-0123456789abcdef.dll', b'inert dll fixture')
        with self.assertRaisesRegex(ValueError, 'NumPy license with the GCC runtime exception'):
            self.run_package('app')
        license_path = self.put(site + 'numpy-2.3.2.dist-info/LICENSE.txt', b'BSD-3-Clause only')
        with self.assertRaisesRegex(ValueError, 'NumPy license with the GCC runtime exception'):
            self.run_package('app')
        self.assertFalse(self.output.exists())
        license_path.write_bytes(b'\n\n'.join(text.encode('ascii') for text in m6.NUMPY_GCC_TEXTS))
        with zipfile.ZipFile(self.run_package('app')['zip']) as archive:
            self.assertIn('app/' + site + 'numpy-2.3.2.dist-info/LICENSE.txt', archive.namelist())

    def test_explicit_debug_artifact_output_is_allowed(self):
        result = self.run_package(output_dir=self.root/'debug'/'m6-artifact')
        self.assertTrue(Path(result['zip']).is_file())

    # R-100: the first start on another PC must not compile the whole runtime before its first answer.
    def test_app_zip_carries_unchecked_hash_bytecode_the_importer_uses_as_is(self):
        self.put('backend/core/r100_probe.py', b'VALUE = 1\n')
        self.put('backend/.venv/Lib/site-packages/r100pkg/__init__.py', b'NAME = "pkg"\n')
        self.put('backend/core/r100_broken.py', b'def broken(:\n')
        result = self.run_package('app')
        self.assertEqual(result['bytecode'], {'files': 3, 'invalidation': 'unchecked-hash', 'tag': 'cpython-311',
                                              'uncompiled': ['backend/core/r100_broken.py']})
        extracted = self.root / 'installed'
        with zipfile.ZipFile(result['zip']) as archive:
            names = archive.namelist()
            manifest = {row['path']: row for row in json.loads(archive.read('release-manifest.json'))['files']}
            archive.extractall(extracted)
        pycs = sorted(name for name in names if name.endswith('.pyc'))
        self.assertEqual(pycs, ['app/backend/.venv/Lib/site-packages/r100pkg/__pycache__/__init__.cpython-311.pyc',
                                'app/backend/core/__pycache__/backend_process.cpython-311.pyc',
                                'app/backend/core/__pycache__/r100_probe.cpython-311.pyc'])
        for name in pycs:
            data = (extracted / name).read_bytes()
            source = (extracted / name.replace('__pycache__/', '').replace('.cpython-311.pyc', '.py')).read_bytes()
            self.assertEqual(data[:4], importlib.util.MAGIC_NUMBER)
            self.assertEqual(int.from_bytes(data[4:8], 'little'), 1)  # hash-based, unchecked
            self.assertEqual(data[8:16], importlib.util.source_hash(source))
            self.assertEqual(manifest[name], {'path': name, 'bytes': len(data), 'sha256': m6.sha(data)})
            self.assertNotIn(str(self.root).encode('utf-8'), data)  # compiled under the app-relative name
        # The ZIP dates every member 1980-01-01; the importer must still take the shipped .pyc without
        # compiling or checking the source: change the source and the shipped bytecode still answers.
        (extracted / 'app/backend/core/r100_probe.py').write_bytes(b'VALUE = 2\n')
        probe = subprocess.run([sys.executable, '-I', '-B', '-c',
                                'import sys; sys.path.insert(0, sys.argv[1]); import r100_probe; '
                                'print(r100_probe.VALUE, r100_probe.__cached__ is not None)',
                                str(extracted / 'app/backend/core')], capture_output=True, text=True, check=True)
        self.assertEqual(probe.stdout.split(), ['1', 'True'])

    def test_app_bytecode_is_byte_identical_on_repeat_and_absent_from_data_zip(self):
        self.put('backend/core/r100_sets.py', b'NAMES = {"alpha", "beta", "gamma", "delta"}\nIN = "x" in {"a", "b", "c"}\n')
        first = self.run_package('app')
        raw = Path(first['zip']).read_bytes()
        shutil.rmtree(self.output)
        self.assertEqual(raw, Path(self.run_package('app')['zip']).read_bytes())
        data = self.run_package('data')
        self.assertIsNone(data['bytecode'])
        with zipfile.ZipFile(data['zip']) as archive:
            self.assertFalse([name for name in archive.namelist() if name.endswith('.pyc')])

    def test_bytecode_refuses_other_runtime_and_source_changed_while_compiling(self):
        self.put('backend/.venv/Scripts/python312.dll', b'inert runtime fixture')
        with self.assertRaisesRegex(ValueError, 'not CPython 3.11'):
            self.run_package('app')
        (self.bundle / 'backend/.venv/Scripts/python312.dll').unlink()
        with patch.object(m6, 'BYTECODE_TAG', 'cpython-312'), self.assertRaisesRegex(ValueError, 'CPython 3.11'):
            self.run_package('app')
        source = self.bundle / 'backend/core/backend_process.py'
        real_run = subprocess.run

        def compile_then_edit(*args, **kwargs):
            completed = real_run(*args, **kwargs)
            source.write_bytes(b'# edited while compiling\n')
            return completed
        with patch.object(m6.subprocess, 'run', compile_then_edit), \
                self.assertRaisesRegex(ValueError, 'does not match its source'):
            self.run_package('app')
        self.assertFalse(self.output.exists() and any(self.output.glob('*.zip')))


if __name__ == '__main__':
    unittest.main()
