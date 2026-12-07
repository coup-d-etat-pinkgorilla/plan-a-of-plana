"""Re-pin the student portrait index chain after a student catalog change that leaves every portrait as it is.

The shipped portrait index (assets/recognition/v1/templates/generated/student_static/v1/manifest.json) pins the
SHA-256 of data/metadata/v1/student_catalog.json. Four more pins follow it: the index's manifest.sha256 receipt, its
two rows in assets/recognition/v1/manifest.json, the source and local index pins in
assets/recognition/spec/native-student-portraits-v1.json, and PIN in core/native_student_portraits.py (the recipe's
own hash). After a catalog edit that keeps every portrait identity (a flag such as has_favorite_item_kr), this rewrites
those five files: each old hash is replaced exactly once and the result is read back with the product's own readers.
No portrait image is opened and no game is read. A student or form added, removed or renamed needs a newly reviewed
pack instead (tools/export_student_portrait_assets.py).

A prepared PC re-renders its derived recognition files after such a change (the native source key and the shared
dependency hash change; only the numeric templates are reused), so the release notes say so.

usage (from backend/):
  python -m tools.repin_student_portrait_index --check   report only; exit 1 when the chain does not match the catalog
  python -m tools.repin_student_portrait_index           re-pin; then re-run the student scanner goldens
                                                         (tools.scanner_consolidation_replay): their evidence
                                                         records the catalog's hash as well
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys
import tempfile
import types

BACKEND = Path(__file__).resolve().parents[1]
if __package__ in (None, ''):
    sys.path.insert(0, str(BACKEND))

CATALOG = 'data/metadata/v1/student_catalog.json'
V1 = 'assets/recognition/v1/'
DIRECTORY = 'templates/generated/student_static/v1/'
INDEX = V1 + DIRECTORY + 'manifest.json'
RECEIPT = V1 + DIRECTORY + 'manifest.sha256'
RECOGNITION = V1 + 'manifest.json'
RECIPE = 'assets/recognition/spec/native-student-portraits-v1.json'
RENDERER = 'core/native_student_portraits.py'


def _sha(raw: bytes) -> str:
    return sha256(raw).hexdigest()


def _pin(raw: bytes) -> list:
    return [len(raw), _sha(raw)]


def _canon(value) -> bytes:
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2) + '\n').encode()


def _replace(raw: bytes, before: str, after: str, where: str) -> bytes:
    if raw.count(before.encode()) != 1:
        raise ValueError(f'{where}: expected exactly one pin {before[:12]}')
    return raw.replace(before.encode(), after.encode())


def _read(backend: Path) -> dict:
    return {name: (backend / name).read_bytes() for name in (CATALOG, INDEX, RECEIPT, RECOGNITION, RECIPE, RENDERER)}


def _recipe_pin(code: bytes) -> str:
    lines = [line for line in code.decode('utf-8').splitlines() if line.startswith('PIN = "')]
    if len(lines) != 1:
        raise ValueError(f'{RENDERER}: expected one PIN line')
    return lines[0][len('PIN = "'):-1]


def _row(recognition: dict, path: str) -> list:
    rows = [r for r in recognition['assets'] if r.get('path') == path]
    if len(rows) != 1:
        raise ValueError(f'{RECOGNITION}: expected one row for {path}')
    return [rows[0]['bytes'], rows[0]['sha256']]


def check(backend: Path = BACKEND) -> list[str]:
    """Every pin in the chain that does not match the file it names; empty when the chain is whole."""
    files = _read(backend)
    index, recognition, recipe = (json.loads(files[name]) for name in (INDEX, RECOGNITION, RECIPE))
    problems = []
    if index.get('metadata_sha256') != _sha(files[CATALOG]):
        problems.append(f'{INDEX} pins catalog {str(index.get("metadata_sha256"))[:12]}, the catalog is '
                        f'{_sha(files[CATALOG])[:12]}')
    if files[RECEIPT] != (_sha(files[INDEX]) + '\n').encode('ascii'):
        problems.append(f'{RECEIPT} does not name the index')
    for path, name in ((DIRECTORY + 'manifest.json', INDEX), (DIRECTORY + 'manifest.sha256', RECEIPT)):
        if _row(recognition, path) != _pin(files[name]):
            problems.append(f'{RECOGNITION} row for {path} does not match it')
        if recipe['indexes'][name.rsplit('/', 1)[1]][0] != _pin(files[name]):
            problems.append(f'{RECIPE} source pin for {path} does not match it')
    if _recipe_pin(files[RENDERER]) != _sha(files[RECIPE]):
        problems.append(f'{RENDERER} PIN does not name {RECIPE}')
    return problems


def repin(backend: Path = BACKEND, *, write: bool = True) -> dict:
    """Re-pin the chain to the current catalog; returns {path: [old sha, new sha]} of the files it (would) change."""
    files = _read(backend)
    catalog = _sha(files[CATALOG])
    index = json.loads(files[INDEX])
    old = index['metadata_sha256']
    if old == catalog:
        problems = check(backend)
        if problems:
            raise ValueError('the index names the catalog but the rest of the chain is broken: ' + '; '.join(problems))
        return {}
    if check(backend) != [f'{INDEX} pins catalog {old[:12]}, the catalog is {catalog[:12]}']:
        raise ValueError('the chain is broken beyond the catalog pin: ' + '; '.join(check(backend)))
    from core import student_portrait_pack as pack
    identities = pack.allowed_identities()
    if {row['identity'] for row in index['entries']} != set(identities):
        raise ValueError('the catalog adds or removes a portrait identity: a newly reviewed pack is needed')
    pack._validated_rows(index['entries'], identities)

    new_index = _replace(files[INDEX], old, catalog, INDEX)
    recipe = json.loads(files[RECIPE])
    local = json.loads(new_index)
    for row in local['entries']:
        row['bytes'], row['sha256'] = recipe['items'][row['identity']]['encoded']
    local_index = _canon(local)
    source_receipt = (_sha(new_index) + '\n').encode('ascii')
    local_receipt = (_sha(local_index) + '\n').encode('ascii')
    new_recipe, new_recognition = files[RECIPE], files[RECOGNITION]
    indexes = (('manifest.json', new_index, local_index), ('manifest.sha256', source_receipt, local_receipt))
    for name, source, bound in indexes:
        old_source, old_local = recipe['indexes'][name]
        if [len(source), len(bound)] != [old_source[0], old_local[0]]:
            raise ValueError(f'{RECIPE}: the {name} index changed size, not only its catalog pin')
        new_recipe = _replace(new_recipe, old_source[1], _sha(source), RECIPE)
        new_recipe = _replace(new_recipe, old_local[1], _sha(bound), RECIPE)
        new_recognition = _replace(new_recognition, old_source[1], _sha(source), RECOGNITION)
    new_code = _replace(files[RENDERER], _sha(files[RECIPE]), _sha(new_recipe), RENDERER)
    changed = {INDEX: new_index, RECEIPT: source_receipt, RECOGNITION: new_recognition, RECIPE: new_recipe,
               RENDERER: new_code}

    # Read the result back the way the product does, before anything is written: the re-pinned renderer code checks
    # the new recipe and binds the new index, and the pack reader accepts that index for the new catalog.
    renderer = types.ModuleType('repinned_native_student_portraits')
    exec(compile(new_code, str(backend / RENDERER), 'exec'), renderer.__dict__)
    projection = renderer.read_recipe(new_recipe)
    client = index['catalog_sha256']
    bound = renderer.bound_indexes(projection, new_index, client)
    if json.loads(bound[renderer.INDEX])['metadata_sha256'] != catalog:
        raise ValueError('the bound local index does not carry the catalog pin')
    with tempfile.TemporaryDirectory(prefix='repin-portrait-index-') as folder:
        (Path(folder) / 'manifest.json').write_bytes(new_index)
        (Path(folder) / 'manifest.sha256').write_bytes(source_receipt)
        pack._read_index(Path(folder), client, catalog, 'manifest.json', True)
    if write:
        for name, raw in changed.items():
            (backend / name).write_bytes(raw)
        if check(backend):
            raise ValueError('re-pinned chain does not check: ' + '; '.join(check(backend)))
    return {name: [_sha(files[name]), _sha(raw)] for name, raw in changed.items()}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split('\n', 1)[0])
    parser.add_argument('--check', action='store_true', help='report only; exit 1 when the chain does not match')
    args = parser.parse_args()
    if args.check:
        problems = check()
        print('\n'.join(problems) if problems else 'portrait index chain matches the student catalog')
        raise SystemExit(1 if problems else 0)
    changed = repin()
    print(json.dumps(changed, indent=1) if changed else 'portrait index chain already matches the student catalog')


if __name__ == '__main__':
    main()
