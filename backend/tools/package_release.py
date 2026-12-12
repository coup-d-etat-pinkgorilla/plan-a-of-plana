"""M6 offline release packager. Reads a built bundle/lock; never reads the store.

Update ZIPs have app-relative payloads below app/ and release-manifest.json at
the archive root. A full ZIP also contains the explicitly supplied launcher.
No build, download, upload, game extraction or user-data migration is performed.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath, PureWindowsPath
import re
import stat
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit
import zipfile

BACKEND = Path(__file__).resolve().parents[1]
if str(BACKEND) not in sys.path:
    sys.path.insert(0, str(BACKEND))
from core.client_data_store import ClientDataStore  # noqa: E402
from core.plana_baked import FILES as PLANA_FILES,decode_clip,read_bundle  # noqa: E402
from tools.release_payload_content import inspect_release_members  # noqa: E402

SEMVER = re.compile(r'[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?\Z')
RESERVED = {'.ba_planner_data_snapshot.json', 'CHANGELOG-data.md', 'latest.json',
            'latest-app.json', 'latest-data.json', 'release-manifest.json', '.ba_planner_build.json'}
PRIVATE = {'profiles', 'repository', 'logs', 'debug', 'scan-results', 'screenshots',
           'recognition-assets', 'recognition-synth-cache', 'user-data', 'developer_tools'}
IMAGES = {'.png', '.apng', '.jpg', '.jpeg', '.jfif', '.webp', '.bmp', '.dds', '.tga',
          '.gif', '.tif', '.tiff', '.avif', '.ico', '.svg', '.svgz', '.heic', '.heif'}
PUBLIC_UI_IMAGES = frozenset({
    'data/flutter_assets/assets/home_menu/' + name + '.png'
    for name in ('inventory', 'plan', 'pvp', 'scan', 'shittim', 'statistics', 'students')
} | {'data/flutter_assets/assets/studio_features/plan_a_title.png'})
GYEONGGI_PATH = 'data/flutter_assets/assets/fonts/GyeonggiTitle-Medium.ttf'
GYEONGGI_RECOGNITION_PATHS = frozenset({
    'backend/assets/recognition/v1/templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf',
    'backend/assets/recognition/v1/templates/student_equipment/equipment_level_medium.ttf',
})
GYEONGGI_SHA256 = 'da6fc2e29f3fdc1f25a1f94e18549040acef06ac8d7d9dc373e0f6eabbcae8da'
GYEONGGI_NOTICE = BACKEND / 'licenses/GyeonggiTitle-LICENSE.txt'
# Third-party notice of an app ZIP (CM 2026-11-29 19:35 AW-02 item 6, AW-48, AW-32). The notice and
# the full license texts it points to are Flutter assets (frontend/assets/licenses/ -> pubspec).
LICENSE_SOURCE = BACKEND.parent / 'frontend/assets/licenses'
LICENSE_ASSETS = 'data/flutter_assets/assets/licenses/'
THIRD_PARTY_NOTICES = LICENSE_ASSETS + 'THIRD-PARTY-NOTICES.txt'
# Each entry is one paragraph of the notice that must contain every listed string.
REQUIRED_NOTICE_ENTRIES = (
    ('GCC runtime in the NumPy OpenBLAS DLL',
     ('GCC runtime library', 'GPL-3.0-or-later WITH GCC-exception-3.1', 'libscipy_openblas64_',
      'GCC-exception-3.1.txt', 'GPL-3.0.txt')),
    ('FriBiDi loader in Pillow', ('fribidi-shim', 'LGPL-2.1-or-later', 'LGPL-2.1.txt')),
    ('Material Icons font', ('Material Icons', 'License: CC-BY-4.0', 'MaterialIcons-CC-BY-4.0.txt')),
    # ⑭ AW-02: the Flutter engine carries the Dart fallback root certificate data (MPL 2.0 text in NOTICES.Z).
    ('Flutter engine fallback root certificates', ('fallback_root_certificates', 'License: MPL-2.0', 'NOTICES.Z')),
)
MIT_TEXT = ('MIT License', 'Permission is hereby granted, free of charge', 'THE SOFTWARE IS PROVIDED "AS IS"')
REQUIRED_LICENSE_TEXTS = {
    'LGPL-2.1.txt': ('GNU LESSER GENERAL PUBLIC LICENSE', 'Version 2.1, February 1999'),
    # ⑮ AW-02 ③: the GCC runtime in the NumPy OpenBLAS DLL (texts as NumPy ships them in its LICENSE.txt).
    'GCC-exception-3.1.txt': ('GCC RUNTIME LIBRARY EXCEPTION', 'Version 3.1, 31 March 2009', '1. Grant of Additional Permission.'),
    'GPL-3.0.txt': ('GNU GENERAL PUBLIC LICENSE', 'Version 3, 29 June 2007', 'END OF TERMS AND CONDITIONS'),
    'MaterialIcons-CC-BY-4.0.txt': ('Attribution 4.0 International', 'Section 3 -- License Conditions.'),
}
NUMPY_OPENBLAS = re.compile(r'backend/\.venv/lib/site-packages/numpy\.libs/libscipy_openblas64_[^/]*\.dll', re.IGNORECASE)
NUMPY_LICENSE = re.compile(r'backend/\.venv/lib/site-packages/numpy-[^/]+\.dist-info/license\.txt', re.IGNORECASE)
NUMPY_GCC_TEXTS = ('GPL-3.0-or-later WITH GCC-exception-3.1', 'GCC RUNTIME LIBRARY EXCEPTION',
                   'Version 3.1, 31 March 2009', 'GNU GENERAL PUBLIC LICENSE', 'Version 3, 29 June 2007')
PROHIBITED_DIRS = {'test', 'tests', 'fixtures', '__tests__', '.git', '.svn', '.hg', '.aws', '.ssh'}
PROHIBITED_NAMES = {'fmod.dll', 'gameassembly.dll', 'global-metadata.dat', '.npmrc', '.pypirc',
                    'credentials', 'credentials.json', '.ba_planner_build.json',
                    'ba-data.lock', 'config.json', 'developer_tools.py'}
PROHIBITED_SUFFIXES = ('.db', '.sqlite', '.sqlite3', '.db-wal', '.db-shm', '.db-journal',
                       '.sqlite-wal', '.sqlite-shm', '.sqlite-journal', '.sqlite3-wal', '.sqlite3-shm', '.sqlite3-journal',
                       '.pem', '.key', '.pfx', '.p12')
KEY_TOOL = re.compile(r'(?:get_(?:jp|steam)_key|read_iori_combat|extract_(?:jp|steam)_keys?)\.(?:py|ps1|cmd|bat|exe)\Z')
# R-100 (CM 2026-12-04 00:50, EV risks.md): an app ZIP carries the compiled bytecode of every Python source
# below backend/ (app code, the bundled standard library and packages), so the first start on another PC
# does not compile some 700 modules before its first answer. Every ZIP member is dated 1980-01-01, so a
# timestamp .pyc would be thrown away; these are unchecked-hash .pyc (PEP 552) that the importer uses without
# re-reading the source. That holds because an app update replaces app/ as a whole and a data update copies
# app/ unchanged (DistributionUpdater), and every shipped source has its own .pyc beside it. They are compiled
# in a separate interpreter with PYTHONHASHSEED=0, so the same inputs package to the same bytes.
BYTECODE_TAG = 'cpython-311'
BYTECODE_RUNTIME_DLL = re.compile(r'backend/\.venv/Scripts/python3[0-9]+\.dll\Z', re.IGNORECASE)
_COMPILE_BYTECODE = r'''
import json, py_compile, sys
uncompiled = []
for source, dfile, target in json.loads(sys.stdin.buffer.read()):
    try:
        py_compile.compile(source, target, dfile, doraise=True, optimize=0,
                           invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH)
    except py_compile.PyCompileError:
        uncompiled.append(dfile)
sys.stdout.write(json.dumps(uncompiled))
'''


def assert_release_payload_path(name):
    """Reject prohibited inputs by portable relative path; never read secrets."""
    parts = portable_path(name).casefold().split('/')
    leaf = parts[-1]
    if (parts[:2] == ['backend', 'data'] and len(parts) >= 3 and parts[2] in {'asset_map', 'battle_rules'}
            or parts == ['backend', 'core', 'battle_execution_dto.py']):
        raise ValueError('developer research input must not be distributed: ' + name)
    prefix = ['backend', 'assets', 'recognition', 'v1', 'templates', 'tactical_lobby']
    if (parts[:6] == prefix and len(parts) >= 7
            and (parts[6] == 'names' or parts[6].startswith('name_'))):
        raise ValueError('local tactical name templates must be omitted from releases')
    if (any(part in PROHIBITED_DIRS or part in PRIVATE for part in parts) or leaf in PROHIBITED_NAMES
            or leaf == '.env' or leaf.startswith('.env.') or leaf.endswith('.env')
            or leaf.endswith(PROHIBITED_SUFFIXES) or KEY_TOOL.fullmatch(leaf)):
        raise ValueError('prohibited release payload: ' + name)


def assert_backend_image_policy(name, allow_bundled_recognition_assets=False):
    relative = name.casefold()
    if (relative.startswith('backend/assets/recognition/') and PurePosixPath(relative).name in
            {'detail_name_masks.json', 'basic_position_digits.json', 'position_digit_bank.json', 'whole_value_bank.json'}):
        raise ValueError('first-run recognition masks must not be distributed: ' + name)
    if (relative.startswith('backend/assets/recognition/')
            and PurePosixPath(relative).suffix in {'.npz', '.npy'}):
        raise ValueError('first-run glyph arrays must not be distributed: ' + name)
    if relative.startswith('backend/') and PurePosixPath(relative).suffix in IMAGES:
        if not (allow_bundled_recognition_assets and relative.startswith('backend/assets/recognition/v1/')):
            raise ValueError('first-run game assets must not be distributed: ' + name)


def is_recognition_json(name):
    name = name.casefold()
    return name.startswith('backend/assets/recognition/') and name.endswith('.json')


def assert_no_serialized_masks(stream):
    def contains_pixels(value):
        if isinstance(value, dict):
            return 'bits_hex' in value or any(contains_pixels(v) for v in value.values())
        if isinstance(value, list):
            if (len(value) == 3 and type(value[0]) is int and type(value[1]) is int
                    and value[0] > 0 and value[1] > 0 and isinstance(value[2], str)
                    and len(value[2]) == (value[0] * value[1] + 3) // 4
                    and re.fullmatch(r'[a-fA-F0-9]+', value[2])):
                return True
            return any(contains_pixels(v) for v in value)
        return False

    if contains_pixels(json.load(stream)):
        raise ValueError('first-run recognition masks must not be distributed')


def is_recognition_catalog(name):
    relative = PurePosixPath(name.casefold())
    return (relative.parent == PurePosixPath('backend/assets/recognition/v1')
            and (relative.name == 'manifest.json' or relative.name.endswith('_manifest.json')))


def assert_no_tactical_enrollment(stream):
    document = json.load(stream)
    if not isinstance(document, dict) or not isinstance(document.get('assets'), list):
        raise ValueError('invalid recognition catalog in release inputs')
    for row in document['assets']:
        if not isinstance(row, dict):
            raise ValueError('invalid recognition catalog entry in release inputs')
        if row.get('purpose') == 'tactical-name-template' or 'opponent_name' in row:
            raise ValueError('local tactical name registrations must be omitted from releases')


def assert_third_party_notices(files):
    """An app ZIP keeps the required notice entries and the full license texts (AW-02, AW-48, AW-32)."""
    if THIRD_PARTY_NOTICES not in files:
        raise ValueError('app release requires the third-party notice ' + THIRD_PARTY_NOTICES)
    text = files[THIRD_PARTY_NOTICES].read_bytes().decode('utf-8').replace('\r\n', '\n')
    paragraphs = re.split(r'\n[ \t]*\n', text)
    for label, needles in REQUIRED_NOTICE_ENTRIES:
        if not any(all(needle in paragraph for needle in needles) for paragraph in paragraphs):
            raise ValueError('third-party notice lacks the required entry: ' + label)
    if not all(needle in text for needle in MIT_TEXT):
        raise ValueError('third-party notice lacks the required entry: MIT License text of this program')
    for name, needles in REQUIRED_LICENSE_TEXTS.items():
        path = LICENSE_ASSETS + name
        if path not in files:
            raise ValueError('app release requires the full license text ' + path)
        raw = files[path].read_bytes()
        if not all(needle.encode('ascii') in raw for needle in needles) or raw != (LICENSE_SOURCE / name).read_bytes():
            raise ValueError('bundled license text differs from the approved text: ' + path)
    dlls = sorted(name for name in files if NUMPY_OPENBLAS.fullmatch(name))
    if dlls:
        licenses = [files[name].read_bytes() for name in files if NUMPY_LICENSE.fullmatch(name)]
        if not any(all(needle.encode('ascii') in raw for needle in NUMPY_GCC_TEXTS) for raw in licenses):
            raise ValueError('NumPy license with the GCC runtime exception and GPL-3.0 text is required next to ' + dlls[0])


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2, allow_nan=False) + '\n').encode('utf-8')


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def file_pin(path):
    digest = hashlib.sha256()
    size = 0
    with path.open('rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            digest.update(block)
            size += len(block)
    return {'bytes': size, 'sha256': digest.hexdigest()}


def portable_path(name):
    if not isinstance(name, str) or not name or '\\' in name or ':' in name:
        raise ValueError('unsafe package path')
    parts = name.split('/')
    if PurePosixPath(name).is_absolute() or any(
        part in ('', '.', '..') or part.endswith((' ', '.')) or PureWindowsPath(part).is_reserved()
        or any(ord(c) < 32 for c in part) for part in parts
    ):
        raise ValueError('unsafe package path')
    return name


def _under(path, parent):
    return path == parent or path.is_relative_to(parent)


def _regular(path, root):
    # Reject even an inward symlink/junction: package identity must be portable.
    cursor = path
    while _under(cursor, root):
        if _linked(cursor):
            raise ValueError('linked package inputs are unsupported')
        if cursor == root:
            break
        cursor = cursor.parent
    if not path.resolve().is_relative_to(root.resolve()) or not path.is_file():
        raise ValueError('package input escaped the bundle')


def _linked(path):
    return path.is_symlink() or bool(getattr(path.lstat(), 'st_file_attributes', 0)
                                     & getattr(stat, 'FILE_ATTRIBUTE_REPARSE_POINT', 0x400))


def inventory(bundle, mode, output, allow_bundled_ui_assets=False, allow_bundled_recognition_assets=False):
    base = bundle / 'backend/data' if mode == 'data' else bundle
    if not base.is_dir():
        raise ValueError('built bundle/backend/data is required')
    result = {}
    seen = set()
    plana_root = bundle / 'backend/data/plana/v1'
    plana_members = {'backend/data/plana/v1/' + name for name in PLANA_FILES}
    if plana_root.exists():
        # A .bin exception is granted only to the complete, bounded format-v1
        # bundle. Validate the numeric streams too, before creating any ZIP.
        plana = read_bundle(plana_root)
        for clip in plana['manifest']['clips']:
            decode_clip(plana,clip)
    for directory, dirs, names in os.walk(base, followlinks=False):
        directory = Path(directory)
        for child in dirs[:]:
            path = directory / child
            if _linked(path):
                raise ValueError('linked package directory is unsupported')
            if output != bundle and _under(path.resolve(), output):
                dirs.remove(child)
                continue
            if child in {'__pycache__', '.pytest_cache'}:
                dirs.remove(child)
                continue
            if directory == bundle and child == 'developer_tools':
                # sync_windows_release intentionally preserves the separate devtools bundle.
                dirs.remove(child)
                continue
            assert_release_payload_path(path.relative_to(bundle).as_posix())
            if child.casefold() in PRIVATE or child.casefold() == '.git':
                raise ValueError('private/developer directory in release bundle: ' + child)
            directory_name = path.relative_to(bundle).as_posix().casefold()
            if directory_name == 'backend/assets/recognition/asset_pack':
                raise ValueError('extractor reference pack must not be distributed')
            if directory_name == 'backend/tools':
                raise ValueError('developer tools must not be distributed')
        for name in sorted(names):
            path = directory / name
            relative = portable_path(path.relative_to(bundle).as_posix())
            if relative.casefold().startswith('backend/data/plana/') and relative not in plana_members:
                raise ValueError('unexpected Plana release member: ' + relative)
            if directory == bundle and (name in RESERVED or name.startswith(('Plan-A-of-Plana-', 'BA-Planner-v7-'))
                                        and name.endswith(('.zip', '.sha256'))):
                continue
            assert_release_payload_path(relative)
            if name.endswith(('.pyc', '.pyo')):
                continue
            _regular(path, bundle)
            if is_recognition_json(relative):
                with path.open('rb') as stream:
                    assert_no_serialized_masks(stream)
            if is_recognition_catalog(relative):
                with path.open('rb') as stream:
                    assert_no_tactical_enrollment(stream)
            if relative.casefold() in seen:
                raise ValueError('case-insensitive package path collision')
            seen.add(relative.casefold())
            parts = relative.casefold().split('/')
            if any(part in PRIVATE for part in parts) or name.casefold() in {'ba-data.lock', 'config.json'}:
                raise ValueError('private/local state in release bundle')
            if name.casefold() == 'developer_tools.py':
                raise ValueError('developer tool entrypoint in release bundle')
            assert_backend_image_policy(relative, allow_bundled_recognition_assets)
            if path.suffix.lower() in IMAGES and relative not in PUBLIC_UI_IMAGES:
                raise ValueError('first-run game assets must not be distributed: ' + relative)
            if relative.startswith('backend/assets/recognition/') and path.suffix.lower() in {'.ttf', '.otf'}:
                if not allow_bundled_recognition_assets or relative not in GYEONGGI_RECOGNITION_PATHS or file_pin(path)['sha256'] != GYEONGGI_SHA256:
                    raise ValueError('unapproved recognition font payload: ' + relative)
            if name.casefold() == 'gyeonggititle-medium.ttf':
                approved_path = relative == GYEONGGI_PATH or (allow_bundled_recognition_assets
                    and relative in GYEONGGI_RECOGNITION_PATHS)
                if not approved_path or file_pin(path)['sha256'] != GYEONGGI_SHA256:
                    raise ValueError('unapproved GyeonggiTitle font payload: ' + relative)
            if mode == 'data' and path.suffix.lower() not in {'.json', '.md', '.txt'} and relative not in plana_members:
                raise ValueError('data-only release accepts derived JSON/text files only')
            result[relative] = path
    if not any(p.startswith('backend/data/') for p in result):
        raise ValueError('release has no backend data')
    if mode == 'app' and 'ba_planner_v7.exe' not in result:
        raise ValueError('full release requires ba_planner_v7.exe')
    return dict(sorted(result.items()))


def make_snapshot(lock_path, files, data_server):
    raw = lock_path.read_bytes()
    # Constructor validates lock shape and paths only; no store manifest/extract is opened.
    reader = ClientDataStore(lock_path, lock_path.parent / '.unused-m6-store')
    lock = reader.lock
    if lock.get('store_root') == 'TEST_ONLY_OVERRIDDEN_BY_FIXTURE':
        raise ValueError('the client-data-store test fixture cannot identify a release')
    if data_server not in lock['pins']:
        raise ValueError('data server is not pinned')
    pins = {server: {'versionId': value['version_id'], 'clientVersion': value['client_version'],
                     'bundleRevision': value['bundle_revision'], 'files': value['files']}
            for server, value in sorted(lock['pins'].items())}
    extracts = [{'server': row['server'], 'versionId': row['version_id'], 'kind': row['kind'],
                 'provenanceSha256': row['provenance_sha256'], 'filesSha256': sha(json_bytes(row['files']))}
                for row in sorted(lock['extracts'], key=lambda row: (row['server'], row['kind']))]
    value = {'schemaVersion': 1, 'dataVersionId': pins[data_server]['versionId'],
             'lockSha256': sha(raw), 'pins': pins, 'extracts': extracts,
             'provenanceScope': 'lock-records-only; shipped-files-hashed-separately; manual-fields-retained',
             'files': [{'path': name, **file_pin(path)} for name, path in files.items()
                       if name.startswith('backend/data/')]}
    if lock_path.read_bytes() != raw:
        raise ValueError('lock changed during snapshot generation')
    return value


def _atomic(path, raw):
    fd, temporary = tempfile.mkstemp(prefix='.' + path.name + '-', suffix='.tmp', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as handle:
            handle.write(raw)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def _zip_entry(archive, name, raw=None, source=None, expected=None):
    info = zipfile.ZipInfo(portable_path(name), date_time=(1980, 1, 1, 0, 0, 0))
    info.compress_type = zipfile.ZIP_DEFLATED
    info.external_attr = 0o100644 << 16
    digest = hashlib.sha256()
    size = 0
    with archive.open(info, 'w', force_zip64=True) as target:
        if source is None:
            target.write(raw)
            digest.update(raw)
            size = len(raw)
        else:
            with source.open('rb') as handle:
                for block in iter(lambda: handle.read(1 << 20), b''):
                    target.write(block)
                    digest.update(block)
                    size += len(block)
    actual = {'bytes': size, 'sha256': digest.hexdigest()}
    if expected is not None and actual != expected:
        raise ValueError('package input changed while archiving: ' + name)


def compile_bytecode(files):
    """R-100: unchecked-hash .pyc for every backend/**.py of an app bundle.

    Returns (members, source pins, uncompiled). A source that does not compile (it could not be imported
    either) gets no .pyc and is listed. The source pins are checked again against the archived pins."""
    sources = [(name, path) for name, path in files.items() if name.startswith('backend/') and name.endswith('.py')]
    if not sources:
        return {}, {}, []
    if sys.implementation.cache_tag != BYTECODE_TAG or sys.version_info.releaselevel != 'final':
        raise ValueError('an app ZIP compiles its bytecode with CPython 3.11 (the bundled runtime)')
    runtimes = [name.casefold() for name in files if BYTECODE_RUNTIME_DLL.match(name)]
    if runtimes and runtimes != ['backend/.venv/scripts/python311.dll']:
        raise ValueError('bundled Python runtime is not CPython 3.11')
    environment = {key: os.environ[key] for key in ('SYSTEMROOT', 'TEMP', 'TMP') if key in os.environ}
    environment['PYTHONHASHSEED'] = '0'
    with tempfile.TemporaryDirectory(prefix='ba-m6-bytecode-') as work:
        jobs = [[str(path), name, str(Path(work) / f'{index}.pyc')] for index, (name, path) in enumerate(sources)]
        completed = subprocess.run([sys.executable, '-S', '-s', '-B', '-c', _COMPILE_BYTECODE],
                                   input=json.dumps(jobs).encode('utf-8'), capture_output=True,
                                   env=environment, check=False)
        if completed.returncode != 0:
            tail = completed.stderr.decode('utf-8', 'replace').strip().splitlines()
            raise ValueError('bytecode compilation failed' + (': ' + tail[-1] if tail else ''))
        uncompiled = json.loads(completed.stdout)
        if not isinstance(uncompiled, list) or not set(uncompiled) <= {name for name, _ in sources}:
            raise ValueError('bytecode compiler returned an unexpected report')
        members, pins = {}, {}
        for (name, path), (_, _, target) in zip(sources, jobs):
            if name in uncompiled:
                continue
            source = path.read_bytes()
            data = Path(target).read_bytes()
            if (data[:4] != importlib.util.MAGIC_NUMBER or int.from_bytes(data[4:8], 'little') != 0b01
                    or data[8:16] != importlib.util.source_hash(source)):
                raise ValueError('compiled bytecode does not match its source: ' + name)
            folder, _, leaf = name.rpartition('/')
            member = portable_path(f'{folder}/__pycache__/{leaf[:-3]}.{BYTECODE_TAG}.pyc')
            assert_release_payload_path(member)
            members['app/' + member] = data
            pins['app/' + name] = {'bytes': len(source), 'sha256': sha(source)}
    return members, pins, sorted(uncompiled)


def channel_bytes(mode, app_url, data_url, portrait_pack_url=None):
    if app_url is None and data_url is None and portrait_pack_url is None:
        return None
    if mode != 'app' or not isinstance(app_url, str) or not isinstance(data_url, str):
        raise ValueError('both channel URLs are required for an app release')
    urls = [app_url, data_url]
    if portrait_pack_url is not None:
        if not isinstance(portrait_pack_url, str):
            raise ValueError('portrait pack URL must be a string')
        urls.append(portrait_pack_url)
    for url in urls:
        parts = urlsplit(url)
        if (parts.scheme != 'https' or not parts.hostname or parts.username is not None
                or parts.password is not None or parts.fragment or any(c.isspace() for c in url)):
            raise ValueError('channel URL must be absolute HTTPS without credentials or fragment')
    channel = {'latestAppUrl': app_url, 'latestDataUrl': data_url}
    if portrait_pack_url is not None:
        from core import jp_portrait_supplement as pack
        filename = urlsplit(portrait_pack_url).path.rsplit('/', 1)[-1]
        reviewed = {PurePosixPath(pack.PACK).name: (pack.SIZE, pack.SHA256),
                    PurePosixPath(pack.PACK2).name: (pack.SIZE2, pack.SHA256_2)}
        size, pin = reviewed.get(filename, (None, None))
        if (filename not in reviewed
                or len(filename) > 64 or not re.fullmatch(r'[a-z0-9][a-z0-9_-]*(?:\.[a-z0-9_-]+)*\.zip', filename)
                or type(size) is not int or not 1 <= size <= 33554432
                or not re.fullmatch('[a-f0-9]{64}', pin)):
            raise ValueError('portrait pack URL and reviewed pack pins must agree')
        channel['portraitPack'] = {'url': portrait_pack_url, 'file': filename,
                                   'bytes': size, 'sha256': pin}
    return json_bytes(channel)


def validate_portrait_launcher(launcher):
    from tools.release_runner_icon import runner_icon_offsets
    raw = launcher.read_bytes()
    if len(runner_icon_offsets(raw, launcher=True)) != 4:
        raise ValueError('portrait pack launcher requires the four reviewed icon images')
    result = subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
                             '-File', str(BACKEND/'tools/read_launcher_version.ps1'),
                             '-Launcher', str(launcher.resolve())], capture_output=True, timeout=30)
    if result.returncode or result.stdout.strip() != b'1.1.0':
        raise ValueError('expected portrait pack launcher version 1.1.0')
    return sha(raw)


def generate_release(*, bundle_dir, output_dir, lock_path, mode, app_version, zip_url,
                     notes, min_launcher='1.0.0', data_server='jp', launcher=None,
                     allow_bundled_ui_assets=False, allow_bundled_recognition_assets=False,
                     latest_app_url=None, latest_data_url=None, internal_no_update_channel=False, portrait_pack_url=None):
    bundle = Path(bundle_dir).absolute()
    output = Path(output_dir).absolute()
    lock_path = Path(lock_path).resolve()
    if mode not in {'app', 'data'} or not all(isinstance(v, str) and SEMVER.fullmatch(v)
                                             for v in (app_version, min_launcher)):
        raise ValueError('release mode and semantic versions are required')
    if not isinstance(allow_bundled_ui_assets, bool) or allow_bundled_ui_assets and mode != 'app':
        raise ValueError('bundled UI assets are an explicit app-only alpha-1 option')
    if not isinstance(allow_bundled_recognition_assets, bool) or allow_bundled_recognition_assets and mode != 'app':
        raise ValueError('bundled recognition assets are an explicit app-only alpha-1 option')
    if not isinstance(internal_no_update_channel, bool) or internal_no_update_channel and mode != 'app':
        raise ValueError('an app ZIP without update channel is an explicit app-only internal option')
    url = urlsplit(zip_url)
    if url.scheme != 'https' or not url.hostname or url.username or url.password or url.fragment or any(c.isspace() for c in zip_url):
        raise ValueError('zip URL must be an absolute HTTPS URL without credentials/fragment')
    channel = channel_bytes(mode, latest_app_url, latest_data_url, portrait_pack_url)
    # AW-04: an installed app keeps the channel of its own app ZIP, so a public app ZIP without
    # one never updates again. Only an attended/internal build may opt out, explicitly.
    if mode == 'app' and channel is None and not internal_no_update_channel:
        raise ValueError('a public app ZIP requires both update channel URLs (--latest-app-url, --latest-data-url); '
                         'an attended internal build passes --internal-no-update-channel')
    if internal_no_update_channel and channel is not None:
        raise ValueError('--internal-no-update-channel cannot be combined with channel URLs')
    if not isinstance(notes, str) or not 1 <= len(notes) <= 8192:
        raise ValueError('release notes must contain 1..8192 characters')
    # Never turn release generation into a shared-store or application-data writer.
    lock = json.loads(lock_path.read_text(encoding='utf-8'))
    store = Path(lock['store_root']).expanduser().resolve()
    if _under(output.resolve(), store) or any(p.casefold() in PRIVATE - {'debug'} for p in output.parts):
        raise ValueError('output must be outside shared store and user-data roots')
    if any(p.casefold() == 'extracted' for p in output.parts) or _under(output.resolve(), (bundle / 'backend/data').resolve()):
        raise ValueError('output must not overwrite source data')
    files = inventory(bundle, mode, output.resolve(), allow_bundled_ui_assets, allow_bundled_recognition_assets)
    if mode == 'app':
        assert_third_party_notices(files)
    existing_channel = next((name for name in files if name.casefold() == 'update-channel.json'), None)
    if internal_no_update_channel and existing_channel is not None:
        raise ValueError('bundle contains an update channel; an internal build without channel cannot ship it')
    if channel is not None and existing_channel is not None:
        if files[existing_channel].read_bytes() != channel:
            raise ValueError('bundle contains a different update channel')
        del files[existing_channel]
    snapshot = make_snapshot(lock_path, files, data_server)
    snapshot_raw = json_bytes(snapshot)
    snapshot_sha = sha(snapshot_raw)
    zip_name = f'Plan-A-of-Plana-{mode}-{app_version}-{snapshot["dataVersionId"]}-{snapshot_sha[:12]}.zip'
    zip_path = output / zip_name
    zip_url = zip_url.replace('{filename}', zip_name)
    url = urlsplit(zip_url)
    if url.path.rsplit('/', 1)[-1] != zip_name:
        raise ValueError('zip URL filename must equal generated filename: ' + zip_name)
    launcher_sha = None
    if mode == 'app':
        if launcher is None:
            raise ValueError('full ZIP requires an explicit distribution launcher')
        launcher = Path(launcher)
        _regular(launcher.absolute(), launcher.absolute().parent)
        if portrait_pack_url is not None:
            launcher_sha = validate_portrait_launcher(launcher)
    elif launcher is not None:
        raise ValueError('data-only ZIP must not contain a launcher')
    old_changelog_path = output / 'CHANGELOG-data.md'
    if not old_changelog_path.exists():
        old_changelog_path = bundle / 'CHANGELOG-data.md'
    old = old_changelog_path.read_text(encoding='utf-8') if old_changelog_path.exists() else '# Data releases\n'
    marker = f'<!-- ba-data:{mode}:{app_version}:{snapshot_sha} -->'
    entry = f'{marker}\n## {app_version} / {snapshot["dataVersionId"]} ({mode})\n\n{notes}\n\nLock SHA256: `{snapshot["lockSha256"]}`\nSnapshot SHA256: `{snapshot_sha}`\n'
    if allow_bundled_recognition_assets:
        entry += '\n알파-1 비공개 테스터용 번들, 첫 실행 생성은 알파-2.\n'
    if internal_no_update_channel:
        entry += '\n내부 동석 빌드: 업데이트 채널 없음(자동 업데이트를 받지 않는다). 공개 배포 금지.\n'
    if marker in old and entry not in old:
        raise ValueError('same release identity has different changelog notes')
    changelog = old if marker in old else old.rstrip() + '\n\n' + entry
    generated = {'app/.ba_planner_data_snapshot.json': snapshot_raw,
                 'app/CHANGELOG-data.md': changelog.encode('utf-8')}
    if channel is not None:
        generated['app/update-channel.json'] = channel
    if GYEONGGI_PATH in files or not GYEONGGI_RECOGNITION_PATHS.isdisjoint(files):
        notice_path = 'licenses/GyeonggiTitle-LICENSE.txt'
        notice = GYEONGGI_NOTICE.read_bytes()
        if not notice.strip():
            raise ValueError('GyeonggiTitle license notice is required')
        if notice_path in files and files[notice_path].read_bytes() != notice:
            raise ValueError('bundled GyeonggiTitle notice differs from approved notice')
        if notice_path not in files:
            generated['app/' + notice_path] = notice
    bytecode, bytecode_sources, uncompiled = compile_bytecode(files) if mode == 'app' else ({}, {}, [])
    if not {name.casefold() for name in bytecode}.isdisjoint(('app/' + name).casefold() for name in files):
        raise ValueError('compiled bytecode collides with a bundled file')
    generated.update(bytecode)
    sources = {'app/' + name: path for name, path in files.items()}
    if launcher is not None:
        sources['BA Planner v7.exe'] = launcher
    pins = {name: file_pin(path) for name, path in sources.items()}
    if launcher_sha is not None and pins['BA Planner v7.exe']['sha256'] != launcher_sha:
        raise ValueError('launcher changed after its version and icon were verified')
    if any(pins[name] != pin for name, pin in bytecode_sources.items()):
        raise ValueError('package input changed while compiling bytecode')
    pins.update({name: {'bytes': len(raw), 'sha256': sha(raw)} for name, raw in generated.items()})
    manifest = {'schemaVersion': 1, 'releaseType': mode, 'appVersion': app_version,
                'dataVersionId': snapshot['dataVersionId'], 'dataSnapshotSha256': snapshot_sha,
                'bundledUiAssets': bool(PUBLIC_UI_IMAGES.intersection(files)),
                'bundledRecognitionAssets': allow_bundled_recognition_assets,
                'files': [{'path': name, **pin} for name, pin in sorted(pins.items())]}
    manifest_bytes = json_bytes(manifest)
    audit_pins = {**pins, 'release-manifest.json': {'bytes': len(manifest_bytes), 'sha256': sha(manifest_bytes)}}
    members = {name: path.read_bytes for name, path in sources.items()}
    for name, data in {**generated, 'release-manifest.json': manifest_bytes}.items():
        members[name] = lambda raw=data: raw
    before = inspect_release_members('before packaging', members.items(), audit_pins, PUBLIC_UI_IMAGES)
    output.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix='.m6-package-', suffix='.tmp', dir=output)
    os.close(fd)
    try:
        with zipfile.ZipFile(temporary, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            _zip_entry(archive, 'release-manifest.json', raw=manifest_bytes)
            for name in sorted(pins):
                _zip_entry(archive, name, raw=generated.get(name), source=sources.get(name), expected=pins[name])
        with zipfile.ZipFile(temporary) as archive:
            members = ((info.filename, lambda member=info: archive.read(member)) for info in archive.infolist())
            after = inspect_release_members('after packaging', members, audit_pins, PUBLIC_UI_IMAGES)
        zip_pin = file_pin(Path(temporary))
        if zip_path.exists() and file_pin(zip_path) != zip_pin:
            raise ValueError('immutable release filename already exists with different bytes; use a new app/data release version')
        latest = {'schemaVersion': 1, 'releaseType': mode, 'appVersion': app_version,
                  'dataVersionId': snapshot['dataVersionId'], 'dataSnapshotSha256': snapshot_sha,
                  'zipUrl': zip_url, 'sha256': zip_pin['sha256'], 'notes': notes, 'minLauncher': min_launcher}
        if not zip_path.exists():
            os.replace(temporary, zip_path)
        _atomic(output / '.ba_planner_data_snapshot.json', snapshot_raw)
        _atomic(output / 'CHANGELOG-data.md', changelog.encode('utf-8'))
        _atomic(output / (zip_name + '.sha256'), (zip_pin['sha256'] + '  ' + zip_name + '\n').encode('ascii'))
        if channel is not None:
            _atomic(output / 'update-channel.json', channel)
        # Each channel has a stable independent URL. Publishing data never removes
        # the app descriptor needed by an older installed app (CM X1-b).
        descriptor = output / ('latest-' + mode + '.json')
        _atomic(descriptor, json_bytes(latest))
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return {'zip': str(zip_path), 'zipBytes': zip_pin['bytes'], 'latest': latest,
            'latestPath': str(descriptor), 'snapshot': snapshot,
            'updateChannel': 'included' if channel is not None else
                             ('none-internal' if internal_no_update_channel else 'not-applicable-data'),
            'payloadAudit': {'before': before, 'after': after},
            'bytecode': {'files': len(bytecode), 'invalidation': 'unchecked-hash', 'tag': BYTECODE_TAG,
                         'uncompiled': uncompiled} if mode == 'app' else None,
            'verification': 'offline-package-only; launcher-update/native-alpha-not-verified'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bundle-dir', type=Path, required=True)
    parser.add_argument('--output-dir', type=Path, required=True)
    parser.add_argument('--lock', type=Path, default=BACKEND.parent / 'ba-data.lock')
    parser.add_argument('--mode', choices=('app', 'data'), required=True)
    parser.add_argument('--app-version', required=True)
    parser.add_argument('--zip-url', required=True)
    parser.add_argument('--notes', required=True)
    parser.add_argument('--min-launcher', default='1.0.0')
    parser.add_argument('--data-server', choices=('jp', 'steam'), default='jp')
    parser.add_argument('--launcher', type=Path)
    parser.add_argument('--allow-bundled-ui-assets', action='store_true',
                        help='legacy app-only argument; never expands the approved image list')
    parser.add_argument('--allow-bundled-recognition-assets', action='store_true',
                        help='private alpha-1 app ZIP only: include the existing recognition v1 pack')
    parser.add_argument('--latest-app-url', help='HTTPS location of the app descriptor')
    parser.add_argument('--latest-data-url', help='HTTPS location of the data descriptor')
    parser.add_argument('--portrait-pack-url', help='HTTPS URL of the reviewed optional JP portrait ZIP (app only)')
    parser.add_argument('--internal-no-update-channel', action='store_true',
                        help='attended/internal app ZIP only: package without update-channel.json '
                             '(the installed app never updates itself); never for a public release')
    args = parser.parse_args()
    try:
        result = generate_release(bundle_dir=args.bundle_dir, output_dir=args.output_dir, lock_path=args.lock,
            mode=args.mode, app_version=args.app_version, zip_url=args.zip_url, notes=args.notes,
            min_launcher=args.min_launcher, data_server=args.data_server, launcher=args.launcher,
            allow_bundled_ui_assets=args.allow_bundled_ui_assets,
            allow_bundled_recognition_assets=args.allow_bundled_recognition_assets,
            latest_app_url=args.latest_app_url, latest_data_url=args.latest_data_url,
            internal_no_update_channel=args.internal_no_update_channel, portrait_pack_url=args.portrait_pack_url)
    except (ValueError, OSError, zipfile.BadZipFile) as error:
        parser.exit(1, 'M6 packaging failed: ' + str(error) + '\n')
    print(json.dumps({key: value for key, value in result.items() if key != 'snapshot'}, ensure_ascii=True))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
