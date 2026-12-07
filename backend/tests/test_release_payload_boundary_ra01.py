"""Real packager and PowerShell copy boundaries against inert prohibited sentinels."""
from copy import deepcopy
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import zipfile

import test_release_package_m6 as fixtures
from tools import package_release as m6
from tools.audit_release_payload import audit

ROOT=Path(__file__).resolve().parents[2]
SENTINELS=(
    'backend/core/.env','backend/core/.env.production','backend/data/settings.env',
    'backend/data/client.db','backend/data/CLIENT.DB','backend/data/client.sqlite3',
    'backend/data/client.db-wal','backend/assets/recognition/v1/GameAssembly.dll',
    'backend/assets/recognition/v1/global-metadata.dat','backend/core/tests/case.py',
    'backend/assets/fixtures/record.json','backend/core/Test/example.py',
    'backend/core/get_jp_key.py','backend/core/get_steam_key.ps1','backend/core/read_iori_combat.py',
    'backend/core/credentials.json','backend/assets/private.pem',
)


class ReleasePayloadBoundaryTests(unittest.TestCase):
    def fixture(self):
        f=fixtures.ReleasePackageM6Tests();f.setUp();self.addCleanup(f.doCleanups);return f

    def test_packager_rejects_each_prohibited_input_before_any_output_even_with_both_flags(self):
        for name in SENTINELS:
            with self.subTest(name=name):
                f=self.fixture();p=f.put(name,b'inert prohibited sentinel')
                with self.assertRaisesRegex(ValueError,'prohibited release payload'):
                    f.run_package('app',allow_bundled_ui_assets=True,allow_bundled_recognition_assets=True)
                self.assertFalse(f.output.exists())
                self.assertEqual(p.read_bytes(),b'inert prohibited sentinel')

    def test_old_build_stamp_is_omitted_from_app_payload(self):
        f=self.fixture();f.put('.ba_planner_build.json',b'{"flutterCommand":"C:/private-sdk/flutter.bat"}')
        result=f.run_package('app')
        with zipfile.ZipFile(result['zip']) as z:
            self.assertFalse(any('.ba_planner_build.json' in name for name in z.namelist()))

    def test_powershell_preflight_rejects_each_sentinel_including_hidden_env_without_copying(self):
        shell=shutil.which('powershell.exe') or shutil.which('pwsh');self.assertIsNotNone(shell)
        with tempfile.TemporaryDirectory(prefix='ba-ra01-sync-') as temp:
            root=Path(temp);cases=[]
            for i,name in enumerate(SENTINELS):
                backend=root/str(i)/'backend'
                for part in ('core','data','assets'):(backend/part).mkdir(parents=True)
                p=root/str(i)/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b'inert prohibited sentinel')
                cases.append({'backend':str(backend),'sentinel':str(p),'destination':str(root/str(i)/'output'),'hidden':i==0})
            case_file=root/'cases.json';case_file.write_text(json.dumps(cases),encoding='utf-8')
            script=root/'exercise.ps1';script.write_text(r'''
param([string]$Sync,[string]$Cases)
$ErrorActionPreference='Stop'
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($Sync,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in @('Assert-ReleasePayloadPath','Assert-ReleasePayloadTree','New-PortableBackendRuntime','Copy-BackendRuntime')) {
    $f=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
    if (-not $f) { throw "Missing $name" };Invoke-Expression $f.Extent.Text
}
$results=@(foreach ($case in (Get-Content -LiteralPath $Cases -Raw | ConvertFrom-Json)) {
    $backendDirectory=$case.backend
    if ($case.hidden) { [IO.File]::SetAttributes($case.sentinel,[IO.FileAttributes]::Hidden) }
    $rejected=$false
    try { Copy-BackendRuntime $case.destination }
    catch { if ($_.Exception.Message -notmatch 'Prohibited release payload') { throw };$rejected=$true }
    if (-not $rejected -or (Test-Path -LiteralPath $case.destination)) { throw 'Sentinel was copied or accepted' }
    @{rejected=$rejected;copied=$false}
})
$results | ConvertTo-Json -Compress
''',encoding='utf-8-sig')
            p=subprocess.run([shell,'-NoProfile','-ExecutionPolicy','Bypass','-File',str(script),
                '-Sync',str(ROOT/'frontend/tool/sync_windows_release.ps1'),'-Cases',str(case_file)],
                capture_output=True,text=True,encoding='utf-8',errors='replace',timeout=60)
            self.assertEqual(p.returncode,0,p.stdout+p.stderr)
            rows=json.loads(p.stdout);self.assertEqual(len(rows),len(SENTINELS))
            self.assertTrue(all(r['rejected'] and not r['copied'] for r in rows))

    def allowlist(self,f,result):
        intended={
            'BA Planner v7.exe':m6.file_pin(f.launcher),
            **{'app/'+n:m6.file_pin(f.bundle/n) for n in (
                'ba_planner_v7.exe','backend/core/backend_process.py','backend/data/metadata/v1/catalog.json')},
            # AW-02 / AW-48: the third-party notice and its full license texts (Flutter assets).
            **{'app/'+m6.LICENSE_ASSETS+n:m6.file_pin(fixtures.LICENSES/n) for n in fixtures.LICENSE_FILES},
            'app/.ba_planner_data_snapshot.json':{'bytes':len(m6.json_bytes(result['snapshot'])),'sha256':m6.sha(m6.json_bytes(result['snapshot']))},
            'app/CHANGELOG-data.md':m6.file_pin(f.output/'CHANGELOG-data.md'),
            # AW-04: a public app ZIP carries the update channel; the sidecar has the same bytes.
            'app/update-channel.json':m6.file_pin(f.output/'update-channel.json'),
        }
        return {'schemaVersion':1,'files':[{'path':n,**pin} for n,pin in intended.items()]}

    def test_zip_audit_matches_independent_intended_sources_and_rejects_extra_member(self):
        f=self.fixture();result=f.run_package('app');allowed=self.allowlist(f,result)
        self.assertEqual(audit(result['zip'],allowed)['payload_files'],len(allowed['files']))
        with zipfile.ZipFile(result['zip'],'a') as z:z.writestr('app/backend/core/unlisted.py',b'inert unlisted source')
        with self.assertRaisesRegex(ValueError,'membership'):audit(result['zip'],allowed)

    def test_zip_audit_recompiles_bytecode_and_rejects_forged_missing_or_orphan_pyc(self):
        # R-100: the allow-list names sources only; each .pyc must be what its allowed source compiles to.
        f=self.fixture();result=f.run_package('app');allowed=self.allowlist(f,result)
        pyc='app/backend/core/__pycache__/backend_process.cpython-311.pyc'
        receipt=audit(result['zip'],allowed)
        self.assertEqual(receipt['bytecode_files'],1)
        def rebuilt(name,change):
            out=f.root/name
            with zipfile.ZipFile(result['zip']) as src,zipfile.ZipFile(out,'w') as dst:
                manifest=json.loads(src.read('release-manifest.json'))
                members={n:src.read(n) for n in src.namelist() if n!='release-manifest.json'}
                change(members)
                manifest['files']=[{'path':n,'bytes':len(d),'sha256':m6.sha(d)} for n,d in members.items()]
                dst.writestr('release-manifest.json',m6.json_bytes(manifest))
                for n,d in members.items():dst.writestr(n,d)
            return out
        with zipfile.ZipFile(result['zip']) as z:original=z.read(pyc)
        forged=rebuilt('forged.zip',lambda m:m.__setitem__(pyc,original[:16]+bytes(len(original)-16)))
        with self.assertRaisesRegex(ValueError,'bytecode differs'):audit(forged,allowed)
        missing=rebuilt('missing.zip',lambda m:m.pop(pyc))
        with self.assertRaisesRegex(ValueError,'bytecode membership'):audit(missing,allowed)
        orphan=rebuilt('orphan.zip',lambda m:m.__setitem__('app/backend/core/__pycache__/unlisted.cpython-311.pyc',original))
        with self.assertRaisesRegex(ValueError,'bytecode membership'):audit(orphan,allowed)

    def test_zip_audit_checks_member_bytes_not_only_manifest(self):
        f=self.fixture();result=f.run_package('app');allowed=self.allowlist(f,result)
        damaged=f.root/'changed.zip'
        with zipfile.ZipFile(result['zip']) as source,zipfile.ZipFile(damaged,'w') as target:
            for name in source.namelist():
                target.writestr(name,b'changed' if name=='app/backend/core/backend_process.py' else source.read(name))
        with self.assertRaisesRegex(ValueError,'content differs'):audit(damaged,allowed)
        forbidden=deepcopy(allowed);forbidden['files'][0]['path']='app/backend/core/get_jp_key.py'
        with self.assertRaisesRegex(ValueError,'prohibited'):audit(result['zip'],forbidden)

    def test_fmod_and_relocated_backend_images_are_rejected(self):
        for name, message in (('backend/.venv/Lib/FmOd.DlL', 'prohibited'),
                              ('backend/Data/Icons/case.PNG', 'first-run game assets')):
            with self.subTest(name=name):
                f=self.fixture()
                result=f.run_package('app')
                allowed=self.allowlist(f,result)
                raw=b'inert sentinel'
                f.put(name,raw)
                with self.assertRaisesRegex(ValueError,message):
                    f.run_package('app')
                row={'path':'app/'+name,'bytes':len(raw),'sha256':m6.sha(raw)}
                allowed['files'].append(row)
                changed=f.root/'unexpected.zip'
                with zipfile.ZipFile(result['zip']) as src, zipfile.ZipFile(changed,'w') as dst:
                    for member in src.namelist():
                        data=src.read(member)
                        if member=='release-manifest.json':
                            manifest=json.loads(data)
                            manifest['files'].append(row)
                            data=m6.json_bytes(manifest)
                        dst.writestr(member,data)
                    dst.writestr(row['path'],raw)
                with self.assertRaisesRegex(ValueError,message):
                    audit(changed,allowed)
