"""Audit every ZIP member against an independently prepared build/source allow-list.

R-100: an app ZIP also carries one unchecked-hash .pyc beside each Python source below app/backend/. The
allow-list names sources only; the audit compiles every allowed source itself (from the verified ZIP bytes,
same settings as the release contract) and requires exactly those .pyc members, byte for byte."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile

if not __package__:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.package_release import assert_no_serialized_masks, is_recognition_json, assert_backend_image_policy, assert_no_tactical_enrollment, assert_release_payload_path, is_recognition_catalog, portable_path

BYTECODE_MEMBER = re.compile(r'app/backend/(?:.+/)?__pycache__/[^/]+\.pyc\Z', re.IGNORECASE)
_COMPILE = r'''
import json, py_compile, sys
done = {}
for source, dfile, target in json.loads(sys.stdin.buffer.read()):
    try:
        py_compile.compile(source, target, dfile, doraise=True, optimize=0,
                           invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH)
        done[dfile] = target
    except py_compile.PyCompileError:
        pass
sys.stdout.write(json.dumps(done))
'''


def expected_bytecode(sources):
    """{.pyc member: bytes} compiled here from {app/backend/**.py member: verified bytes}."""
    if not sources:
        return {}
    if sys.implementation.cache_tag != 'cpython-311':
        raise ValueError('the bytecode audit runs on CPython 3.11 (the bundled runtime)')
    environment = {key: os.environ[key] for key in ('SYSTEMROOT', 'TEMP', 'TMP') if key in os.environ}
    environment['PYTHONHASHSEED'] = '0'
    with tempfile.TemporaryDirectory(prefix='ba-audit-bytecode-') as work:
        jobs = []
        for index, (name, data) in enumerate(sorted(sources.items())):
            source = Path(work) / f'{index}.py'
            source.write_bytes(data)
            jobs.append([str(source), name.removeprefix('app/'), str(Path(work) / f'{index}.pyc')])
        completed = subprocess.run([sys.executable, '-S', '-s', '-B', '-c', _COMPILE],
                                   input=json.dumps(jobs).encode('utf-8'), capture_output=True,
                                   env=environment, check=False)
        if completed.returncode != 0:
            raise ValueError('bytecode audit could not compile the allowed sources')
        done = json.loads(completed.stdout)
        result = {}
        for dfile, target in done.items():
            folder, _, leaf = dfile.rpartition('/')
            result[f'app/{folder}/__pycache__/{leaf[:-3]}.cpython-311.pyc'] = Path(target).read_bytes()
    return result


def audit(archive, allowlist, *, allow_bundled_recognition_assets=False):
    if (type(allowlist.get('schemaVersion')) is not int or allowlist['schemaVersion'] != 1
            or not isinstance(allowlist.get('files'), list)):
        raise ValueError('a versioned build/source allow-list is required')
    expected = {}; seen = set()
    for row in allowlist['files']:
        if (not isinstance(row, dict) or set(row) != {'path', 'bytes', 'sha256'}
                or type(row['bytes']) is not int or row['bytes'] < 0
                or not isinstance(row['sha256'], str) or not re.fullmatch('[0-9a-f]{64}', row['sha256'])):
            raise ValueError('invalid allow-list file pin')
        name = portable_path(row['path'])
        if name.casefold() in seen:
            raise ValueError('duplicate allow-list path')
        seen.add(name.casefold())
        if not (name == 'BA Planner v7.exe' or name.startswith('app/')):
            raise ValueError('unexpected allow-list root')
        assert_release_payload_path(name.removeprefix('app/'))
        expected[name] = {'bytes': row['bytes'], 'sha256': row['sha256']}
    with zipfile.ZipFile(archive) as z:
        names = z.namelist()
        if len(names) != len(set(n.casefold() for n in names)):
            raise ValueError('duplicate ZIP path')
        bytecode = {name for name in names if BYTECODE_MEMBER.match(name)}
        if set(names) - bytecode != {'release-manifest.json', *expected} or bytecode & set(expected):
            raise ValueError('ZIP membership differs from build/source allow-list')
        manifest = json.loads(z.read('release-manifest.json'))
        for name in expected:
            assert_backend_image_policy(name.removeprefix('app/'),
                allow_bundled_recognition_assets and manifest.get('bundledRecognitionAssets') is True)
        manifest_rows = manifest['files']
        actual = {row['path']: {'bytes': row['bytes'], 'sha256': row['sha256']} for row in manifest_rows}
        compiled_pins = {name: pin for name, pin in actual.items() if name in bytecode}
        if (len(actual) != len(manifest_rows) or set(compiled_pins) != bytecode
                or {name: pin for name, pin in actual.items() if name not in bytecode} != expected):
            raise ValueError('ZIP manifest differs from build/source allow-list')
        for name, pin in expected.items():
            assert_release_payload_path(name.removeprefix('app/'))
            digest = hashlib.sha256(); size = 0
            with z.open(name) as stream:
                for block in iter(lambda: stream.read(1 << 20), b''):
                    digest.update(block); size += len(block)
            if {'bytes': size, 'sha256': digest.hexdigest()} != pin:
                raise ValueError('ZIP content differs from build/source allow-list: ' + name)
            if is_recognition_json(name.removeprefix('app/')):
                with z.open(name) as stream:
                    assert_no_serialized_masks(stream)
            if is_recognition_catalog(name.removeprefix('app/')):
                with z.open(name) as stream:
                    assert_no_tactical_enrollment(stream)
        # Sources are verified above; their bytecode must be exactly what they compile to.
        compiled = expected_bytecode({name: z.read(name) for name in expected
                                      if name.startswith('app/backend/') and name.endswith('.py')})
        if set(compiled) != bytecode:
            raise ValueError('ZIP bytecode membership differs from the allowed sources')
        for name, data in compiled.items():
            pin = {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
            if z.read(name) != data or compiled_pins[name] != pin:
                raise ValueError('ZIP bytecode differs from its allowed source: ' + name)
    return {'status': 'PASS', 'payload_files': len(expected), 'bytecode_files': len(bytecode), 'manifest_files': 1,
            'total_payload_bytes': sum(row['bytes'] for row in expected.values()),
            'membership': 'EXACT_BUILD_SOURCE_ALLOWLIST', 'all_members_crc_and_sha256_verified': True}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--zip', type=Path, required=True)
    p.add_argument('--allowlist', type=Path, required=True)
    p.add_argument('--report', type=Path, required=True)
    p.add_argument('--allow-bundled-recognition-assets', action='store_true')
    a = p.parse_args()
    if a.report.exists(): p.error('a fresh report is required')
    receipt = audit(a.zip, json.loads(a.allowlist.read_bytes()),
                    allow_bundled_recognition_assets=a.allow_bundled_recognition_assets)
    a.report.parent.mkdir(parents=True, exist_ok=True)
    a.report.write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(receipt))


if __name__ == '__main__':
    main()
