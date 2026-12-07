"""Build a fresh, isolated Windows CPython 3.11 runtime from local inputs.

This does not build the app, download dependencies, or certify native scanning.
Inputs remain unchanged. An existing output is always refused, including a
partially built output; the tool never deletes a runtime or active environment.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import stat
import sys
import re

PTH = b'.\n..\\Lib\n..\\DLLs\n..\\Lib\\site-packages\n..\\..\\\n'
COMMON_EXCLUDES = {'__pycache__', '.pytest_cache', '.git'}
STDLIB_EXCLUDES = COMMON_EXCLUDES | {
    'site-packages', 'test', 'tests', 'idlelib', 'tkinter', 'turtledemo',
    'turtle.py', 'ensurepip', 'venv',
}
GUI_PREFIXES = ('pyside', 'pyqt', 'shiboken', 'qtpy')
RUNTIME_ROOTS = ('pillow', 'unitypy', 'openpyxl', 'defusedxml', 'numpy', 'opencv-python-headless')
FMOD_INIT = 'Lib/site-packages/fmod_toolkit/__init__.py'


def defer_optional_audio(path):
    """UnityPy imports this package while reading textures. Load FMOD only for audio."""
    source = path.read_text(encoding='utf-8')
    eager = 'from .fmod import get_pyfmodex_system_instance, raw_to_wav, sound_to_wav, subsound_to_wav  # noqa: F401'
    if source.strip() != eager + '\n\n__version__ = "0.1.3"':
        raise ValueError('unreviewed fmod_toolkit initializer in portable runtime')
    lazy = '''__all__ = ("get_pyfmodex_system_instance", "raw_to_wav", "sound_to_wav", "subsound_to_wav")


def __getattr__(name):
    if name not in __all__:
        raise AttributeError(name)
    from importlib import import_module
    return getattr(import_module(".fmod", __name__), name)
'''
    path.write_text(source.replace(eager, lazy), encoding='utf-8', newline='\n')


def opencv_image_files(distribution):
    """Include the headless image binding, its loader and notices from one wheel."""
    if distribution.version != '4.13.0.92' or not distribution.files:
        raise ValueError('unreviewed OpenCV image dependency')
    approved = set()
    for entry in distribution.files:
        rel = entry.as_posix()
        if '..' in entry.parts:
            continue
        if rel.startswith('cv2/'):
            take = entry.suffix == '.py' or rel in {'cv2/cv2.pyd', 'cv2/LICENSE.txt', 'cv2/LICENSE-3RD-PARTY.txt'}
        else:
            take = rel.startswith('opencv_python_headless-4.13.0.92.dist-info/') and entry.name in {
                'METADATA','WHEEL','LICENSE.txt','LICENSE-3RD-PARTY.txt'}
        if not take:
            continue
        source = distribution.locate_file(entry)
        reject_link(source)
        digest = base64.urlsafe_b64encode(hashlib.sha256(source.read_bytes()).digest()).rstrip(b'=').decode()
        if not entry.hash or entry.hash.mode != 'sha256' or entry.hash.value != digest:
            raise ValueError('OpenCV wheel member differs from its RECORD')
        approved.add(rel)
    if not {'cv2/cv2.pyd','cv2/__init__.py','cv2/LICENSE.txt','cv2/LICENSE-3RD-PARTY.txt'} <= approved:
        raise ValueError('incomplete headless OpenCV image binding')
    return approved


def production_files(packages):
    """Resolve installed production distributions through their wheel RECORDs.

    Extras are not enabled. Skip older-interpreter dependencies when their
    upper bound excludes the build interpreter. Retain other conditions.
    No package is downloaded, installed, imported or removed from the source.
    """
    normalized = lambda name: re.sub(r'[-_.]+', '-', name).lower()
    available = {normalized(d.metadata['Name']): d for d in importlib.metadata.distributions(path=[str(packages)])}
    selected, pending = {}, list(RUNTIME_ROOTS)
    while pending:
        name = normalized(pending.pop())
        if name in selected:
            continue
        if name not in available:
            raise ValueError('missing installed production dependency: ' + name)
        distribution = available[name]
        selected[name] = distribution
        for requirement in distribution.requires or []:
            parts = requirement.split(';', 1)
            if len(parts) == 2 and re.search(r'\bextra\b', parts[1]):
                continue
            if len(parts) == 2:
                older = re.fullmatch(r"""python_version\s*<\s*["'](\d+)\.(\d+)["']""", parts[1].strip())
                if older and sys.version_info[:2] >= tuple(map(int, older.groups())):
                    continue
            match = re.match(r'[A-Za-z0-9][A-Za-z0-9._-]*', parts[0].strip())
            if not match:
                raise ValueError('invalid production dependency metadata')
            pending.append(normalized(match.group()))
    names = set()
    for distribution in selected.values():
        if normalized(distribution.metadata['Name']) == 'opencv-python-headless':
            names.update(opencv_image_files(distribution))
            continue
        if distribution.files is None:
            raise ValueError('production wheel RECORD is required')
        for relative in distribution.files:
            # Installer provenance (PEP 610) can contain a local wheel path.
            if (len(relative.parts) == 2 and relative.parts[0].casefold().endswith('.dist-info')
                    and relative.name.casefold() == 'direct_url.json'):
                continue
            # Installed wheels may ship their own test data. They are not
            # runtime dependencies and the release boundary rejects them.
            if any(p.casefold() in {'test', 'tests', 'fixtures', '__tests__'} for p in Path(relative).parts):
                continue
            source = Path(distribution.locate_file(relative)).absolute()
            # Script entry points live outside site-packages and are unnecessary
            # to the JSONL backend. Never use a wheel path to escape this root.
            if '..' in Path(relative).parts or not source.is_relative_to(packages):
                continue
            if not excluded(source.name, 'packages'):
                names.add(source.relative_to(packages).as_posix())
    return names


def pin(path):
    digest = hashlib.sha256()
    size = 0
    with path.open('rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            digest.update(block)
            size += len(block)
    return {'bytes': size, 'sha256': digest.hexdigest()}


def reject_link(path):
    if path.is_symlink() or getattr(path.lstat(), 'st_file_attributes', 0) & 0x400:
        raise ValueError(f'linked input/output is unsupported: {path}')


def checked_absolute(path):
    path = Path(os.path.abspath(path))
    for ancestor in (*reversed(path.parents), path):
        if ancestor.exists() or ancestor.is_symlink():
            reject_link(ancestor)
    return path


def excluded(name, kind):
    lowered = name.casefold()
    if lowered == 'fmod.dll' or lowered in COMMON_EXCLUDES or lowered.endswith(('.pyc', '.pyo')):
        return True
    if kind == 'stdlib':
        return lowered in STDLIB_EXCLUDES
    if kind == 'dll':
        return lowered in {'_tkinter.pyd', 'tcl86t.dll', 'tk86t.dll', 'py.ico', 'pyc.ico', 'pyd.ico'} or lowered.startswith('_test')
    if kind == 'packages':
        return lowered.startswith(GUI_PREFIXES + ('ba_planner_v7_backend', '__editable__')) or lowered.endswith(('.pth', '.egg-link'))
    return False


def plan(base, packages, *, production_only=True):
    base, packages = checked_absolute(base), checked_absolute(packages)
    if not base.is_dir() or not packages.is_dir():
        raise ValueError('CPython base and installed site-packages directories are required')
    rows, seen = [], set()
    package_members = production_files(packages) if production_only else None

    def add(source, relative):
        reject_link(source)
        if not stat.S_ISREG(source.stat().st_mode):
            raise ValueError('only regular files may be bundled')
        name = relative.as_posix()
        if name.casefold() in seen:
            raise ValueError(f'case-insensitive destination collision: {name}')
        seen.add(name.casefold())
        rows.append({'source': str(source), 'path': name, **pin(source)})

    for name in ('python.exe', 'python311.dll', 'python3.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'):
        add(base / name, Path('Scripts') / name)
    add(base / 'LICENSE.txt', Path('LICENSE-Python.txt'))
    for source, target, kind in ((base / 'Lib', Path('Lib'), 'stdlib'),
                                 (base / 'DLLs', Path('DLLs'), 'dll'),
                                 (packages, Path('Lib/site-packages'), 'packages')):
        reject_link(source)
        for directory, dirs, files in os.walk(source, followlinks=False):
            directory = Path(directory)
            for name in [*dirs, *files]:
                # Reject links even when their names would otherwise be excluded.
                reject_link(directory / name)
            dirs[:] = sorted(name for name in dirs if not excluded(name, kind))
            for name in sorted(files):
                member = (directory / name).relative_to(source).as_posix()
                if not excluded(name, kind) and (kind != 'packages' or package_members is None or member in package_members):
                    add(directory / name, target / (directory / name).relative_to(source))
    return sorted(rows, key=lambda row: row['path'])


def build(base, packages, output, *, production_only=True):
    base, packages, output = map(checked_absolute, (base, packages, output))
    if output.exists():
        raise ValueError('output already exists; refusing overwrite')
    for source in (base, packages):
        if output.is_relative_to(source) or source.is_relative_to(output):
            raise ValueError('output and source trees must be disjoint')
    rows = plan(base, packages, production_only=production_only)
    output.mkdir(parents=True, exist_ok=False)
    for row in rows:
        source, target = Path(row['source']), output / row['path']
        target.parent.mkdir(parents=True, exist_ok=True)
        with source.open('rb') as incoming, target.open('xb') as outgoing:
            for block in iter(lambda: incoming.read(1 << 20), b''):
                outgoing.write(block)
        if pin(target) != {key: row[key] for key in ('bytes', 'sha256')}:
            raise ValueError(f'input changed during build: {source}')
    files = [{key: row[key] for key in ('path', 'bytes', 'sha256')} for row in rows]
    for row in files:
        if row['path'] == FMOD_INIT:
            target = output / FMOD_INIT
            defer_optional_audio(target)
            row.update(pin(target))
    (output / 'Scripts/python311._pth').write_bytes(PTH)
    files.append({'path': 'Scripts/python311._pth', **pin(output / 'Scripts/python311._pth')})
    distributions = []
    for metadata in sorted((output / 'Lib/site-packages').glob('*.dist-info/METADATA')):
        fields = metadata.read_text(encoding='utf-8').splitlines()
        distributions.append({key.lower(): next((line[len(key) + 2:] for line in fields if line.startswith(key + ': ')), '')
                              for key in ('Name', 'Version')})
    return {'format': 1, 'python': '3.11', 'source_base': str(base),
            'source_packages': str(packages), 'output': str(output),
            'files': files, 'file_count': len(files),
            'total_bytes': sum(row['bytes'] for row in files),
            'distributions': distributions, 'input_pins': rows,
            'production_only': production_only,
            'verification': 'BUILD_ONLY; relocation, JSONL and app/native readiness are separate'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--python-base', type=Path, default=Path(sys.base_prefix))
    parser.add_argument('--site-packages', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    report, output = checked_absolute(args.report), checked_absolute(args.output)
    if report.exists() or report.is_relative_to(output):
        parser.error('a fresh report outside the runtime output is required')
    if os.name != 'nt' or sys.version_info[:2] != (3, 11):
        parser.error('run with Windows CPython 3.11')
    receipt = build(args.python_base, args.site_packages, output)
    report.parent.mkdir(parents=True, exist_ok=True)
    with report.open('x', encoding='utf-8', newline='\n') as handle:
        json.dump(receipt, handle, ensure_ascii=False, indent=2)
        handle.write('\n')
    print(json.dumps({key: receipt[key] for key in ('file_count', 'total_bytes', 'distributions', 'verification')}))


if __name__ == '__main__':
    main()
