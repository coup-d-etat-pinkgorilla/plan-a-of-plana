"""Generate a reviewed JP roster overlay from a read-only review folder and extracted tables."""
import argparse
import ast
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def read(path):
    return json.loads(path.read_bytes())


def write(path, obj):
    path.write_bytes((json.dumps(obj, ensure_ascii=False, indent=2, sort_keys=True) + '\n').encode())


def file_hash(path):
    return sha256(path.read_bytes()).hexdigest() if path.is_file() else None


def indexed(path):
    rows = read(path)['data_list']
    result = {row['id']: row for row in rows}
    if len(rows) != len(result):
        raise ValueError(f'duplicate row IDs: {path.name}')
    return result


def check_approval_sheet(path, approved):
    """Compare the human checklist's character/student pairs to effective approvals."""
    lines = path.read_text(encoding='utf-8-sig').splitlines()
    def cells(line):
        return [cell.strip() for cell in line.strip().strip('|').split('|')]

    headers = [i for i, line in enumerate(lines) if line.lstrip().startswith('|')
               and {'후보 ID', '학생 id'} <= set(cells(line))]
    if len(headers) != 1:
        raise ValueError('expected one approval table with 후보 ID and 학생 id columns')
    start, = headers
    columns = cells(lines[start])
    if len(set(columns)) != len(columns) or start + 1 >= len(lines):
        raise ValueError('invalid approval table header')
    separators = cells(lines[start + 1])
    if len(separators) != len(columns) or not all(re.fullmatch(r':?-{3,}:?', s) for s in separators):
        raise ValueError('invalid approval table separator')
    expected = {}
    for line in lines[start + 2:]:
        if not line.lstrip().startswith('|'):
            break
        row = cells(line)
        if len(row) != len(columns):
            raise ValueError('incomplete approval sheet row')
        cid, sid = row[columns.index('후보 ID')], row[columns.index('학생 id')]
        if sid.startswith('`') and sid.endswith('`'):
            sid = sid[1:-1]
        if not re.fullmatch(r'[1-9][0-9]*', cid) or not re.fullmatch(r'[a-z][a-z0-9_]{1,31}', sid):
            raise ValueError('invalid ID in approval sheet')
        if int(cid) in expected or sid in expected.values():
            raise ValueError(f'duplicate ID in approval sheet at {cid}')
        expected[int(cid)] = sid
    actual = {row['character_id']: row['student_id'] for row in approved}
    different = sorted(cid for cid in expected.keys() | actual.keys()
                       if expected.get(cid) != actual.get(cid))
    if not expected or len(actual) != len(approved) or different:
        raise ValueError(f'approval sheet mismatch; check character IDs {different}')


def in_backend(backend, expression):
    code = 'import sys;sys.path.insert(0,sys.argv[1]);' + expression
    return subprocess.check_output(
        [sys.executable, '-I', '-B', '-c', code, str(backend)], cwd=backend, text=True
    ).strip()


# The historical landing also delivered hand-authored reader logic and regression tests.
# Only these sources can come from an explicitly supplied, reviewed migration.
SOURCE_PATHS = {
    'backend/' + name for name in (
        'core/jp_portrait_supplement.py', 'core/jp_roster_gifts.py',
        'core/student_attribute_filter.py', 'core/student_bond.py', 'core/student_meta.py',
        'core/student_meta_types.py', 'core/student_portrait_pack.py', 'core/ui_art_generation.py',
        'tests/student_roster_reference.py', 'tests/test_jp_roster_supplement.py',
        'tests/test_m3_retired_provider.py', 'tests/test_metadata_manager_additions.py',
        'tests/test_student_bond_fb11b.py', 'tools/gift_experience_model.py',
    )
}


def install_reviewed_sources(tree, migration):
    if not migration:
        return set()
    records = {row['path']: row for row in read(migration)['paths']}
    for rel in sorted(SOURCE_PATHS):
        row = records[rel]
        source = migration.parent / 'overlay' / rel
        dest = tree / rel
        if file_hash(source) != row['after_sha256'] or file_hash(dest) != row['before_sha256']:
            raise ValueError(f'reviewed code or baseline differs: {rel}')
        shutil.copyfile(source, dest)
    return SOURCE_PATHS.copy()


def generate(args, tree):
    backend = tree / 'backend'
    sys.path.insert(0, str(backend))
    from core.canonical_metadata import CanonicalMetadataCatalog
    from core.student_bond_data import GROUP_BY_CHARACTER
    from tools.metadata_manager_additions import approved_entries, character_row_sha256, subject_digest
    from tools.metadata_manager_write_store import read_records
    from tools.metadata_store_preview import FIELDS, digest
    from tools.metadata_store_regenerate import render_student_source

    records, state = read_records({'BA_PLANNER_USER_DIR': str(args.user_dir)})
    if state != 'ok':
        raise ValueError(f'approval records: {state}')
    approved = sorted((r for r in approved_entries(records).values() if r['to_version_id'] == args.version),
                      key=lambda r: r['character_id'])
    if not approved:
        raise ValueError('no approvals for the requested version')
    if args.expected_ids:
        check_approval_sheet(args.expected_ids, approved)
    directory = backend / 'data/metadata/v1'
    catalog_path = directory / 'student_catalog.json'
    refs_path = directory / 'client-character-refs.json'
    catalog, refs = read(catalog_path), read(refs_path)
    sources = args.store / 'extracts/jp' / args.version
    char_file = sources / 'exceldb-json/CharacterExcel.json'
    item_file = sources / args.item_kind / 'ItemExcel.json'
    chars, items, academy = map(indexed, (char_file, item_file, args.academy))
    recipe = read(args.recipe)
    labels = {f: {int(code): label for label, code in codes.items()} for f, codes in recipe['enum_codes'].items()}
    labels['school'].setdefault(17, '오디세이아')  # Reviewed addition to the earlier recipe.
    equip = {}
    for row in indexed(sources / 'exceldb-json/EquipmentExcel.json').values():
        icon = re.fullmatch(r'.*/Equipment_Icon_([A-Za-z]+)_Tier1', row['icon'] or '')
        if row.get('wear') and row.get('tier_init') == 1 and icon:
            if equip.setdefault(row['equipment_category'], icon[1]) != icon[1]:
                raise ValueError('conflicting tier-one equipment categories')
    tags = read(args.tags)['d_enumComparison']['Tag']['jp']
    by_tag = {code: name for name, code in tags.items()}
    def tag_names(codes):
        if len(set(codes)) != len(codes):
            raise ValueError('duplicate gift tags')
        return [by_tag[code] for code in codes]

    gifts = read(directory / 'gift-exp-frozen-v2.json')['gifts']
    module = ast.parse((backend / 'core/gift_meta_data.py').read_bytes())
    old_gifts, = [ast.literal_eval(n.value) for n in module.body if isinstance(n, ast.AnnAssign)
                  and isinstance(n.target, ast.Name) and n.target.id == 'GIFT_ITEMS']
    supplement = dict(version_id=args.version, character_sha256=file_hash(char_file),
                      item_sha256=file_hash(item_file), academy_sha256=file_hash(args.academy),
                      students={}, gift_tag_overrides={})
    for gid, old in old_gifts.items():
        gift = items[gid]
        if gift['item_category'] != 6 or gift['max_gift_tags'] != 3:
            raise ValueError(f'unsupported gift row {gid}')
        names = tag_names(gift['tags'])
        if set(names) != set(old['tags']):
            supplement['gift_tag_overrides'][str(gid)] = names
    groups, pairs, subjects = {}, {}, {}
    used_ids = {i for ids in refs['students'].values() for i in ids}
    for approval in approved:
        cid, sid = approval['character_id'], approval['student_id']
        raw, affinity = chars[cid], academy[cid]
        binding = character_row_sha256(raw)
        if (binding != approval['character_row_sha256'] or
                subject_digest(args.version, cid, binding) != approval['subject_digest']):
            raise ValueError(f'stale approval: {cid}')
        if cid in used_ids or sid in catalog['students'] or sid in refs['students']:
            raise ValueError(f'ID collision or already added: {cid} / {sid}')
        if approval['kr_release'] is not None or approval['has_favorite_item'] != 'no':
            raise ValueError(f'JP-only addition needs a reviewed release/favorite-item policy: {sid}')
        used_ids.add(cid)
        student = {k: approval[k] for k in ('group', 'variant', 'display_name', 'has_favorite_item')}
        student.update(template_name=sid+'.png', kr_scan_portrait_available=False,
                       rarity=str(raw['default_star_grade']), position={0:'back',1:'front',2:'middle'}[raw['tactic_range']],
                       combat_class={1:'striker',2:'special'}[raw['squad_type']])
        for field, mapping in labels.items():
            student[field] = mapping[raw[FIELDS[field]]]
        if len(raw['equipment_slot']) != 3:
            raise ValueError(f'unsupported equipment slots: {sid}')
        for index, category in enumerate(raw['equipment_slot'], 1):
            student[f'equipment_slot_{index}'] = equip[category]
        catalog['students'][sid] = student
        catalog['server_availability']['kr_release'][sid] = None
        refs['students'][sid] = [cid]
        subjects[sid] = approval['subject_digest']
        preferred, unique = affinity['favor_item_tags'], affinity['favor_item_unique_tags']
        tags_for_student = dict(preferred_tags=tag_names(preferred), unique_tags=tag_names(unique))
        catalog['gift_affinities'][sid] = tags_for_student
        group = raw['favor_levelup_type']
        if cid not in GROUP_BY_CHARACTER:
            groups[cid] = group
        elif GROUP_BY_CHARACTER[cid] != group:
            raise ValueError(f'bond group changed: {sid}')
        supplement['students'][sid] = dict(character_id=cid, academy_row_sha256=digest(affinity),
                                           tags_sha256=digest(tags_for_student), favor_levelup_type=group)
        personal = set(preferred) | set(unique)
        for gid in old_gifts:
            gift_tags = set(items[gid]['tags'])
            multiplier = 1 + min(3, len(gift_tags & (personal | {108, 109, 513})))
            pairs[f'{sid}/{gid}'] = [multiplier, bool(personal & gift_tags), multiplier*gifts[str(gid)]['exp_value']]
    supplement['pairs_sha256'] = digest(pairs)
    refs['provenance'].update(form_id_map_sha256=digest(refs['students']),
                              reviewed_additions=dict(version=args.version, subject_digests=subjects))
    write(refs_path, refs)
    write(catalog_path, catalog)
    generated = render_student_source(CanonicalMetadataCatalog.from_payload(read(catalog_path))).encode()
    (backend / 'core/student_meta_data.py').write_bytes(generated)
    # The reviewed runtime module names the supplement it consumes, including for a later recipe.
    reader = backend / 'core/jp_roster_gifts.py'
    reader_bytes = reader.read_bytes()
    source_match = re.search(rb" / 'data/metadata/v1/(gift-roster-[a-z0-9-]+\.json)'", reader_bytes)
    if not source_match:
        raise ValueError('missing reviewed gift supplement path')
    filename = source_match[1].decode()
    spec_path = directory / filename
    if spec_path.exists():
        raise ValueError(f'supplement already exists; preserve earlier cohorts: {filename}')
    write(spec_path, supplement)
    updated, count = re.subn(rb"(?m)^PIN = '[0-9a-f]{64}'",
                             f"PIN = '{digest(supplement)}'".encode(), reader_bytes)
    if count != 1:
        raise ValueError('missing or ambiguous gift-reader fingerprint')
    reader.write_bytes(updated)
    bond_path = backend / 'core/student_bond_data.py'
    if groups:
        raw = bond_path.read_bytes()
        anchor = b'GROUP_BY_CHARACTER = MappingProxyType({'
        if raw.count(anchor) != 1:
            raise ValueError('bond group definition changed')
        version = re.match(r'jp-([0-9]+\.[0-9]+\.[0-9]+)', args.version)[1]
        note = f'# JP {version} additions from CharacterExcel.favor_levelup_type ({filename}).'
        newline = b'\r\n' if b'\r\n' in raw else b'\n'
        prefix = ''.join(f'{k}: {v}, ' for k, v in sorted(groups.items())).encode()
        bond_path.write_bytes(raw.replace(anchor, note.encode()+newline+anchor+prefix))
    return len(approved), len(pairs), {p.relative_to(tree).as_posix() for p in
        (refs_path, catalog_path, backend/'core/student_meta_data.py', spec_path, reader, bond_path)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version', required=True)
    for name in ('tree', 'store', 'user-dir', 'out', 'academy', 'tags'):
        parser.add_argument('--'+name, type=Path, required=True)
    parser.add_argument('--item-kind', default='exceldb-json.item37.r1')
    parser.add_argument('--recipe', type=Path, default=Path(__file__).with_name('metadata_recipes')/'swimsuit-roster-v1.json')
    parser.add_argument('--migration', type=Path, help='Reviewed source migration manifest, beside overlay/')
    parser.add_argument('--compare', type=Path, help='Optional sealed path and raw-byte SHA list')
    parser.add_argument('--expected-ids', type=Path, help='Human approval sheet (Markdown table with 후보 ID and 학생 id)')
    args = parser.parse_args()
    for name, value in vars(args).items():
        if isinstance(value, Path):
            setattr(args, name, value.resolve())
    if not re.fullmatch(r'jp-\d+\.\d+\.\d+[a-zA-Z0-9.-]*', args.version) or not re.fullmatch(r'[a-z0-9][a-z0-9.-]*', args.item_kind):
        parser.error('invalid version or kind')
    if args.out.exists() or any(args.out.is_relative_to(p) for p in (args.tree,args.store,args.user_dir)):
        parser.error('use a new output directory outside the inputs')
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.out.parent, prefix='regen-') as tmp:
        tree = Path(tmp)/'tree'
        backend = tree/'backend'
        # The portrait reader checks the two indexes and the recipe. It does not need the image collection.
        for rel in ('backend/core','backend/tools','backend/data', 'backend/tests/fixtures/scanner_consolidation/golden'):
            shutil.copytree(args.tree/rel, tree/rel, ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
        portrait_index = 'backend/assets/recognition/v1/templates/generated/student_static/v1/'
        inputs = ['frontend/tool/export_student_catalog_asset.py', 'backend/assets/recognition/v1/manifest.json',
                  'backend/assets/recognition/spec/native-student-portraits-v1.json',
                  portrait_index+'manifest.json', portrait_index+'manifest.sha256']
        inputs.extend(p for p in SOURCE_PATHS if p.startswith('backend/tests/') and (args.tree/p).is_file())
        for rel in inputs:
            (tree/rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(args.tree/rel, tree/rel)
        (tree/'frontend/assets').mkdir(parents=True)
        for key in list(os.environ):
            if key.startswith('BA_PLANNER_'):
                del os.environ[key]
        os.environ['BA_PLANNER_USER_DIR'] = str(Path(tmp)/'runtime-user')
        old_filter = 'from core.student_attribute_filter import build_candidates;print(build_candidates({}).metadata_sha256)'
        old = in_backend(backend, old_filter)
        copied = install_reviewed_sources(tree, args.migration)
        approved, pairs, changed = generate(args, tree)
        pins = in_backend(backend, 'import json;from tools.repin_student_portrait_index import repin;print(json.dumps(list(repin())))')
        changed.update('backend/'+p for p in json.loads(pins))
        fresh = in_backend(backend, old_filter)
        for path in (backend/'tests/fixtures/scanner_consolidation/golden').glob('student*.json'):
            content = path.read_bytes()
            if old.encode() not in content:
                raise ValueError(f'prior evidence missing in {path.name}')
            path.write_bytes(content.replace(old.encode(), fresh.encode()))
            changed.add(path.relative_to(tree).as_posix())
        subprocess.run([sys.executable,'-I','-B',str(tree/'frontend/tool/export_student_catalog_asset.py')],check=True)
        changed.add('frontend/assets/student_catalog.json')
        result = Path(tmp)/'result'
        result.mkdir()
        paths = {}
        for rel in sorted(changed | copied):
            before, after = file_hash(args.tree/rel), file_hash(tree/rel)
            if before != after:
                dest = result/'overlay'/rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(tree/rel, dest)
                paths[rel] = dict(before_sha256=before, after_sha256=after,
                                  origin='generated' if rel in changed else 'reviewed_source')
        if args.compare:
            expected = {r['path']: r for r in read(args.compare)['paths']}
            differences = sorted(paths.keys() ^ expected.keys())
            for rel in sorted(paths.keys() & expected.keys()):
                if (any(paths[rel][key] != expected[rel][key] for key in ('before_sha256', 'after_sha256'))
                        or (result/'overlay'/rel).read_bytes() != (args.compare.parent/'overlay'/rel).read_bytes()):
                    differences.append(rel)
            if differences:
                raise ValueError('byte comparison failed: '+', '.join(differences))
        write(result/'receipt.json',dict(version=args.version,approved=approved,gift_pairs=pairs,paths=paths,
                                       reference_sha256=file_hash(args.compare) if args.compare else None))
        result.rename(args.out)
        print(f'{approved} approvals, {pairs} gift pairs, {len(paths)} paths in {args.out}')


if __name__ == '__main__':
    main()
