"""Build a user-local recognition catalog from reviewed install-time sources."""
from __future__ import annotations

from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path, PurePosixPath, PureWindowsPath
import re
import stat
from collections import defaultdict
from uuid import uuid4

from PIL import __version__ as PILLOW_VERSION
from core.native_art_identity import matches_png
from core import native_equipment_art, native_star_art, native_skill_art, native_potential_art
from core import native_skill_locks, native_show_all, native_detail, native_detail_count
from core import native_inventory_titles, native_inventory_grid, native_combat_digits, native_student_portraits
from core import native_student_attributes
from core import native_rank_art
from core import native_equipment_menu
from core import native_sampled_digits
from core import native_combat_bounds
from core import native_equipment_digits
from core import native_bond_masks
from core import native_slot_digits, native_level_digits
from core import native_favorite_tiers
from core import native_navigation_headers
from core import native_weapon_state_art
from core import native_student_labels
from core import native_archived_count_zero
from core.native_student_label_registration import SPRITES as STUDENT_LABEL_SPRITES
from core import native_kr_grid
from core.student_growth_digits import LEVEL_CELLS, render_layout

from core.recognition_assets import RecognitionAssetCatalog
from core.scanner_session import ScannerError
from core.student_numeric_renderer import render_numeric_template

from core import native_inventory_names as labels, native_numeric_banks as banks

GENERATOR_VERSION = 34
UI_RECIPES = (
    ('native-student-attributes-v1', native_student_attributes),
    ('native-potential-v1', native_potential_art),
    ('native-skill-locks-v1', native_skill_locks),
    ('native-show-all-v1', native_show_all),
    ('native-detail-layout-v1', native_detail),
    ('native-detail-count-v1', native_detail_count),
    ('native-inventory-titles-v1', native_inventory_titles),
)
RASTER_BANKS = {labels.BANK, banks.STUDIO, banks.WHOLE, banks.EQUIPMENT}
KR_MEDIUM = '11a877937389617c0fa4ba621d0a75da2e36b22556d0faded51401697ff29fb0'
PUBLIC_MEDIUM = 'da6fc2e29f3fdc1f25a1f94e18549040acef06ac8d7d9dc373e0f6eabbcae8da'
PUBLIC_FONT_PATH = Path(__file__).resolve().parents[2] / 'data/flutter_assets/assets/fonts/GyeonggiTitle-Medium.ttf'
PUBLIC_FONT_MEMBERS = {
    'templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf',
    'templates/student_equipment/equipment_level_medium.ttf',
}
OWNER_KIND = 'ba-planner-native-catalog'
HEX64 = re.compile(r'[0-9a-f]{64}\Z')
HEX32 = re.compile(r'[0-9a-f]{32}\Z')
FONT_PURPOSES = {'student-synthetic-digit-template', 'student-equipment-font'}
STATIC_INDEX = 'templates/generated/student_static/v1/manifest'
WEAPON_CELLS = {f'templates/generated/weapon_growth/{n}_{v}.png': f'{n}:{v}'
                for n, values in ((1, '123456789'), (2, (*'0123456789', 'null'))) for v in values}
GROWTH_RECIPES = (
    ('student-growth-digits-v1', 'level_menu', 'student-level-template', LEVEL_CELLS),
    ('weapon-growth-digits-v1', 'weapon_menu_level', 'student-weapon-menu-level-template', WEAPON_CELLS),
)


def _present_id(row):
    item = row.get('item_id')
    if (row.get('purpose') == 'inventory-template' and row.get('category') == 'presents'
            and isinstance(item, str) and re.fullmatch(r'Item_Icon_Favor_[A-Za-z0-9_]+', item)
            and row['path'] == f'templates/inventory/presents/{item}.png'):
        return item
    return None


def _portrait_stem(row):
    from core.native_public_portraits import DIRECTORY, PURPOSE, SOURCE
    name = PurePosixPath(row['path']).stem
    if (row.get('purpose') == PURPOSE and row.get('source_path') == SOURCE
            and row.get('scan_kind') == 'tactical_lobby' and row['path'] == DIRECTORY + name + '.png'):
        return name
    return None


def _exact_source(row):
    return (_present_id(row) is not None or _portrait_stem(row) is not None or native_inventory_grid.registered(row)
            or native_rank_art.registered(row) or native_equipment_menu.registered(row)
            or native_combat_digits.registered(row) or native_sampled_digits.registered(row)
            or native_student_portraits.registered(row) or native_equipment_art.registered(row)
            or native_star_art.registered(row) or native_skill_art.registered(row)
            or any(row.get('purpose') == purpose and row['path'] in cells for _, _, purpose, cells in GROWTH_RECIPES)
            or (row.get('purpose') == 'student-static-pack-index' and row['path'] == STATIC_INDEX + '.sha256'))


def _sha(raw):
    return hashlib.sha256(raw).hexdigest()


def _public_medium(installed_pin):
    # The released public font is already distributed with the app under its own notice.
    # Only this checked pair has identical numeric outlines and metrics.
    if installed_pin != KR_MEDIUM:
        return None
    try:
        path = _checked(PUBLIC_FONT_PATH)
        if path.stat().st_size != 2968964:
            return None
        with path.open('rb') as stream:
            raw = stream.read(2968965)
    except (OSError, ValueError):
        return None
    return raw if _sha(raw) == PUBLIC_MEDIUM else None


def _json(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, allow_nan=False) + '\n').encode('utf-8')


def _checked(path):
    path = Path(os.path.abspath(path))
    # Hash/generation directories plus nested recipe names exceed MAX_PATH on
    # ordinary user roots. Pass absolute extended names to every native I/O.
    if os.name == 'nt' and not str(path).startswith('\\\\?\\'):
        name = str(path)
        path = Path('\\\\?\\UNC\\' + name[2:] if name.startswith('\\\\') else '\\\\?\\' + name)
    for ancestor in (*reversed(path.parents), path):
        try:
            info = ancestor.lstat()
        except FileNotFoundError:
            continue
        # exists()/is_symlink() are both false for a dangling NTFS junction.
        if stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & 0x400:
            raise ValueError('linked native catalog path')
    return path


def _parts(name):
    if not isinstance(name, str) or not name or '\\' in name or ':' in name:
        raise ValueError('invalid native catalog member')
    parts = name.split('/')
    if (PurePosixPath(name).is_absolute()
            or any(p in ('', '.', '..') or p.endswith((' ', '.')) or PureWindowsPath(p).is_reserved() for p in parts)):
        raise ValueError('invalid native catalog member')
    return parts


def _member(root, name, checked=None):
    parts = _parts(name)
    if checked is None:
        return _checked(root.joinpath(*parts))
    # A verification/build pass checks shared directories once, while every
    # member still gets a fresh lstat. Do not cache checks across requests.
    if root not in checked:
        _checked(root)
        checked.add(root)
    cursor = root
    for index, part in enumerate(parts):
        cursor = cursor / part
        if cursor in checked:
            continue
        try:
            info = cursor.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & 0x400:
            raise ValueError('linked native catalog path')
        if index < len(parts) - 1:
            checked.add(cursor)
    return cursor


def _pin(raw):
    return {'bytes': len(raw), 'sha256': _sha(raw)}


def _write(path, raw):
    # Callers pass a guarded member of the fresh owned generation. Exclusive
    # creation also refuses an existing file or final-component link.
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('xb') as handle:
        handle.write(raw)
        handle.flush()
        os.fsync(handle.fileno())


def unknown_native_status(state='unknown'):
    return {'state': state, 'required': None, 'available': None, 'missing': None, 'generated': None}


@dataclass(frozen=True)
class PreparedNativeCatalog:
    root: Path
    source_key: str
    status: dict
    scanner_verification: dict


class NativeCatalogBuilder:
    def __init__(self, source_root, cache_root, *, renderer=render_numeric_template, bundled_root=None, game_finder=None):
        self.game_finder = game_finder
        self.source_root, self.cache_root = _checked(source_root), _checked(cache_root)
        self.bundled_root = self.source_root if bundled_root is None else _checked(bundled_root)
        if self.source_root.is_relative_to(self.cache_root) or self.cache_root.is_relative_to(self.source_root):
            raise ValueError('native source and output must be disjoint')
        self.renderer = renderer

    def _inputs(self, assets, *, with_recipe_inputs=False):
        names = ('manifest.json', *RecognitionAssetCatalog.AUXILIARY_MANIFESTS)
        rows, files, seen, checked = [], {}, set(), set()
        for name in names:
            path = _member(self.source_root, name, checked)
            # All current purpose manifests are mandatory in the bootstrap spec.
            raw = path.read_bytes()
            value = json.loads(raw)
            if not isinstance(value, dict) or value.get('version') != 1 or not isinstance(value.get('assets'), list):
                raise ValueError('invalid native source manifest')
            files[name] = raw
            for row in value['assets']:
                if (not isinstance(row, dict) or type(row.get('required')) is not bool
                        or type(row.get('bytes')) is not int or row['bytes'] < 0
                        or not isinstance(row.get('sha256'), str) or not HEX64.fullmatch(row['sha256'])):
                    raise ValueError('invalid native source entry')
                _parts(row['path'])
                if row['path'].casefold() in seen:
                    raise ValueError('duplicate native catalog member')
                seen.add(row['path'].casefold())
                rows.append(dict(row))
                if Path(row['path']).suffix.casefold() == '.json' and row['path'] not in RASTER_BANKS:
                    member = _member(self.source_root, row['path'], checked)
                    content = member.read_bytes()
                    parsed = json.loads(content.decode('utf-8'))
                    # Historical JSON pins may preserve a checkout's CRLF bytes.
                    lf = content.replace(b'\r\n', b'\n')
                    choices = (content, lf, lf.replace(b'\n', b'\r\n'))
                    content = next((raw for raw in choices if _pin(raw) == {'bytes': row['bytes'], 'sha256': row['sha256']}), None)
                    if content is None or json.loads(content.decode('utf-8')) != parsed:
                        raise ValueError('native JSON source pin mismatch')
                    files[row['path']] = content
        if not rows or not any(row['required'] for row in rows):
            raise ValueError('native source contains no requirements')
        if not isinstance(assets.manifest, dict) or not isinstance(assets.manifest.get('fonts'), dict):
            raise ValueError('invalid native extraction manifest')
        font_entry = assets.manifest['fonts'].get('GyeonggiTitle-Medium')
        if not isinstance(font_entry, dict):
            raise ValueError('native font input missing')
        font_path = _member(_checked(assets.root), font_entry['path'])
        font = font_path.read_bytes()
        if _sha(font) != font_entry['sha256']:
            raise ValueError('native font input changed')
        art_sources = {}
        if any(native_student_portraits.registered(row) for row in rows):
            raw = _member(self.source_root.parent, native_student_portraits.RECIPE).read_bytes()
            native_student_portraits.read_recipe(raw)
            art_sources['student_portraits'] = native_student_portraits.PIN
        if any(native_inventory_grid.registered(row) for row in rows):
            spec = native_inventory_grid.read_recipe(_member(self.source_root.parent, native_inventory_grid.RECIPE).read_bytes())
            art_sources['jp_inventory_grid'] = (native_inventory_grid.PIN if native_inventory_grid.source(spec,_member) else None)
            local_grid = native_kr_grid.read_recipe(_member(self.source_root.parent, native_kr_grid.RECIPE).read_bytes())
            art_sources['kr_inventory_grid'] = native_kr_grid.PIN
            if not art_sources['jp_inventory_grid']:
                for key in local_grid['items']:
                    source = assets.manifest.get('icons', {}).get(key, {})
                    art_sources['kr_grid/'+key] = (source.get('path'),source.get('sha256'))
        def record(group, name):
            value = assets.manifest.get(group, {}).get(name, {})
            art_sources[f'{group}/{name}'] = (value.get('path'), value.get('sha256'), value.get('kind'))
        if any(native_combat_digits.registered(row) for row in rows):
            record('fonts', native_combat_digits.FONT)
        if any(native_sampled_digits.registered(row) or native_combat_bounds.registered(row)
                   or native_equipment_digits.registered(row) or native_bond_masks.registered(row)
                   or native_slot_digits.registered(row) or native_level_digits.registered(row)
                   or native_favorite_tiers.registered(row) or native_navigation_headers.registered(row) for row in rows):
            for name in native_sampled_digits.FONT_PINS:
                record('fonts', name)
        if any(native_weapon_state_art.registered(row) for row in rows):
            for name in native_weapon_state_art.sprite_names():
                record('sprites', name)
        if any(native_student_labels.registered(row) for row in rows):
            record('fonts','GyeonggiTitle-Bold')
            for name in STUDENT_LABEL_SPRITES:
                record('sprites',name)
        if any(native_rank_art.registered(row) for row in rows):
            record('fonts', native_rank_art.FONT)
        if any(native_equipment_menu.registered(row) for row in rows):
            record('fonts', 'GyeonggiTitle-Bold')
            for name in native_equipment_menu.SPRITES:
                record('sprites', name)
            name = native_equipment_menu.RECIPE
            art_sources[name] = _sha(_member(self.source_root.parent, f'spec/{name}.json').read_bytes())
        for row in rows:
            item = _present_id(row)
            if item:
                record('icons', item)
        if any(native_equipment_art.registered(row) or native_equipment_art.background_member(row) for row in rows):
            record('sprites', 'Card_Item_Bg_N')
            for family in native_equipment_art.FAMILIES:
                for tier in range(1, 11):
                    record('icons', f'Equipment_Icon_{family}_Tier{tier}')
        for filename, _, purpose, cells in GROWTH_RECIPES:
            if any(row.get('purpose') == purpose and row['path'] in cells for row in rows):
                record('fonts', 'GyeonggiTitle-Bold')
                art_sources[filename] = _sha(_member(self.source_root.parent, f'spec/{filename}.json').read_bytes())
        if any(native_star_art.registered(row) for row in rows):
            for name in (*native_star_art.SPRITES, 'Common_Icon_Formation_Star_2'):
                record('sprites', name)
            for name in ('student-star-slots-v1', 'weapon-growth-stars-v1'):
                art_sources[name] = _sha(_member(self.source_root.parent, f'spec/{name}.json').read_bytes())
        if any(native_skill_art.registered(row) for row in rows):
            record('fonts', 'GyeonggiTitle-Bold')
            for name in ('ImageFont_Max', 'Image_Deco_Circle', 'Common_Bg_Raius20px', 'Common_Line_Raius20px'):
                record('sprites', name)
            art_sources['native-skills-v1'] = _sha(_member(self.source_root.parent, 'spec/native-skills-v1.json').read_bytes())
        for filename, renderer in UI_RECIPES:
            if not any(renderer.registered(row) for row in rows):
                continue
            raw = _member(self.source_root.parent, f'spec/{filename}.json').read_bytes()
            recipe = renderer.read_recipe(raw)
            art_sources[filename] = _sha(raw)
            if renderer is native_detail:
                for name in recipe['textures']:
                    record('sprites', name)
                for item in recipe['items'].values():
                    record('icons', item['key'])
                continue
            record('fonts', 'GyeonggiTitle-Bold')
            for name in recipe['sprites']:
                record('sprites', name)
        if any(labels.label_member(row) for row in rows):
            for name in labels.recipe_data()['source_pins']:
                record('sprites', name)
            record('fonts', 'GyeonggiTitle-Bold')
        if any(row['path'] == banks.STUDIO for row in rows):
            record('fonts', 'GyeonggiTitle-Bold')
            art_sources['studio_layout'] = _sha(_member(self.source_root.parent, 'spec/native-studio-layout-v1.json').read_bytes())
        public_medium = _public_medium(_sha(font))
        identity = {'public_medium': PUBLIC_MEDIUM if public_medium is not None else None,
                    'generator': GENERATOR_VERSION, 'pillow': PILLOW_VERSION,
                    'catalog_sha256': assets.manifest.get('catalog_sha256'),
                    'bundle_revision': assets.manifest.get('bundle_revision'),
                    'font_sha256': _sha(font),
                    'art_inputs': art_sources,
                    'sources': {name: _sha(raw) for name, raw in sorted(files.items())}}
        if (not isinstance(identity['catalog_sha256'], str) or not HEX64.fullmatch(identity['catalog_sha256'])
                or not isinstance(identity['bundle_revision'], str) or not identity['bundle_revision'].isascii()
                or not identity['bundle_revision'].isdigit()):
            raise ValueError('invalid native client identity')
        # Existing verified generations from the original recipe keep their source key.
        # A previously partial catalog from any later installation is retried once.
        from core.native_public_portraits import load_recipe
        if identity['catalog_sha256'] != load_recipe()['source_catalog']:
            identity['visible_sprite_policy'] = 'visible-rgba-v1'
        result = (rows, files, font, _sha(_json(identity)), public_medium)
        if with_recipe_inputs:
            # Revision selects the current catalog. Identical source bytes can still
            # serve a new revision; catalog-specific recipe gates are retained below.
            materials = {section: {name: {k: v.get(k) for k in ('sha256','path','kind','pixel_sha256')}
                                   for name, v in assets.manifest.get(section, {}).items()}
                         for section in ('icons', 'sprites', 'fonts')}
            dependencies = dict(generator=GENERATOR_VERSION, pillow=PILLOW_VERSION,
                                public_medium=identity['public_medium'], artwork=art_sources,
                                materials=materials, sources={name: digest for name, digest in identity['sources'].items()
                                if name not in names})
            digits = dict(generator=GENERATOR_VERSION, pillow=PILLOW_VERSION,
                          font=identity['font_sha256'], public_medium=identity['public_medium'],
                          specification=identity['sources'].get('templates/student_numeric_synthetic/renderer_spec.json'))
            return (*result, _sha(_json(dependencies)), _sha(_json(digits)))
        return result

    @staticmethod
    def _report(catalog, generated):
        result = catalog.verify()
        if result['corrupt']:
            raise ValueError('native derived files corrupt')
        rows = catalog.load()['assets']
        required = sum(row['required'] for row in rows)
        missing = len(result['missing'])
        return {'state': 'partial' if missing else 'ready', 'required': required,
                'available': required - missing, 'missing': missing, 'generated': len(generated)}, result

    def _current(self, key, source_rows):
        directory = _member(self.cache_root, key)
        pointer = json.loads(_member(directory, 'current.json').read_bytes())
        return self._inspect_generation(key, source_rows, directory, pointer)

    def _inspect_generation(self, key, source_rows, directory, pointer):
        if (set(pointer) != {'version', 'source_key', 'generation', 'manifest_sha256'}
                or pointer['version'] != 1 or pointer['source_key'] != key
                or not isinstance(pointer['generation'], str) or not HEX32.fullmatch(pointer['generation'])):
            raise ValueError('invalid native catalog pointer')
        root = _member(directory, pointer['generation'])
        owner = json.loads(_member(root, '.native-owner.json').read_bytes())
        if owner != {'version': 1, 'kind': OWNER_KIND, 'source_key': key, 'generation': pointer['generation']}:
            raise ValueError('native catalog ownership mismatch')
        raw = _member(root, 'manifest.json').read_bytes()
        if _sha(raw) != pointer['manifest_sha256']:
            raise ValueError('native catalog manifest changed')
        value = json.loads(raw)
        if not isinstance(value, dict):
            raise ValueError('invalid native catalog manifest')
        if _sha(_member(root, '.native-medium.ttf').read_bytes()) != value.get('native_font_sha256'):
            raise ValueError('native rendering font changed')
        generated = value.get('native_generated')
        if (value.get('source_version') != 'user-local-native-v1' or value.get('native_source_key') != key or not isinstance(generated, list)
                or len(set(generated)) != len(generated)
                or not isinstance(value.get('assets'), list) or len(value['assets']) != len(source_rows)):
            raise ValueError('invalid native catalog inventory')
        generated = set(generated)
        checked = set()
        recipes = {}
        for expected, actual in zip(source_rows, value['assets']):
            ui = next(((filename, renderer) for filename, renderer in UI_RECIPES if renderer.registered(expected)), None)
            # A local catalog may change only the bytes/hash of generated members.
            if actual['path'] in generated and labels.label_member(expected):
                if (not labels.accepts_pin(expected, actual['bytes'], actual['sha256'])
                        or dict(expected, bytes=actual['bytes'], sha256=actual['sha256']) != actual):
                    raise ValueError('unexpected generated name pin')
            elif actual['path'] in generated and expected != actual and native_level_digits.registered(expected):
                if not native_level_digits.accepts(expected, actual):
                    raise ValueError('unexpected student or weapon level rendering')
            elif actual['path'] in generated and native_favorite_tiers.registered(expected):
                if not native_favorite_tiers.accepts(expected,actual):
                    raise ValueError('unexpected favorite tier rendering')
            elif actual['path'] in generated and native_archived_count_zero.registered(expected):
                if not native_archived_count_zero.accepts(expected,actual):
                    raise ValueError('unexpected historical digit cell')
            elif actual['path'] in generated and native_student_labels.registered(expected):
                if not native_student_labels.accepts(expected,actual):
                    raise ValueError('unexpected student status label rendering')
            elif actual['path'] in generated and native_weapon_state_art.registered(expected):
                if not native_weapon_state_art.accepts(expected,actual):
                    raise ValueError('unexpected weapon state or lock rendering')
            elif actual['path'] in generated and native_navigation_headers.registered(expected):
                if not native_navigation_headers.accepts(expected,actual):
                    raise ValueError('unexpected navigation rendering')
            elif (actual['path'] in generated and native_star_art.accepts_student(expected, actual['bytes'], actual['sha256'])):
                if dict(expected, bytes=actual['bytes'], sha256=actual['sha256']) != actual:
                    raise ValueError('unexpected star metadata')
            elif actual['path'] in generated and native_equipment_art.background_member(expected):
                if not native_equipment_art.accepts_background(expected,actual):
                    raise ValueError('unexpected basic card background')
            elif actual['path'] in generated and expected != actual and native_slot_digits.registered(expected):
                if not native_slot_digits.accepts(expected, actual):
                    raise ValueError('unexpected inventory digit rendering')
            elif actual['path'] in generated and expected != actual and native_bond_masks.registered(expected):
                if not native_bond_masks.accepts(expected,actual):
                    raise ValueError('unexpected bond rendering')
            elif actual['path'] in generated and expected != actual and native_equipment_digits.registered(expected):
                if not native_equipment_digits.accepts(expected,actual):
                    raise ValueError('unexpected equipment level digit rendering')
            elif actual['path'] in generated and expected != actual and native_combat_bounds.registered(expected):
                if not native_combat_bounds.accepts(expected, actual):
                    raise ValueError('unexpected combat rendering')
            elif actual['path'] in generated and expected != actual and native_inventory_grid.registered(expected):
                if 'kr_grid' not in recipes:
                    recipes['kr_grid']=native_kr_grid.read_recipe(_member(self.source_root.parent,native_kr_grid.RECIPE).read_bytes())
                if not native_kr_grid.allows(expected,actual,recipes['kr_grid']):
                    raise ValueError('unexpected Korean grid icon registration')
            elif actual['path'] in generated and expected != actual and (native_student_portraits.registered(expected) or native_student_portraits.is_index(expected)):
                if 'portraits' not in recipes:
                    recipes['portraits'] = native_student_portraits.read_recipe(
                        _member(self.source_root.parent, native_student_portraits.RECIPE).read_bytes())
                valid = native_student_portraits.allows(expected, actual['bytes'], actual['sha256'], recipes['portraits'])
                if not valid and native_student_portraits.is_index(expected):
                    if 'bound_indexes' not in recipes:
                        from core.student_portrait_pack import installed_catalog_pin
                        source_index = _member(self.source_root, native_student_portraits.INDEX).read_bytes()
                        recipes['bound_indexes'] = native_student_portraits.bound_indexes(
                            recipes['portraits'], source_index, installed_catalog_pin(self.game_finder))
                    expected_bytes = recipes['bound_indexes'][expected['path']]
                    valid = (len(expected_bytes), _sha(expected_bytes)) == (actual['bytes'], actual['sha256'])
                if (not valid
                        or dict(expected, bytes=actual['bytes'], sha256=actual['sha256']) != actual):
                    raise ValueError('unexpected generated portrait registration')
            elif actual['path'] in generated and ui:
                filename, renderer = ui
                if filename not in recipes:
                    raw = _member(self.source_root.parent, f'spec/{filename}.json').read_bytes()
                    recipes[filename] = renderer.read_recipe(raw)
                if (not renderer.allows(expected, actual['bytes'], actual['sha256'], recipes[filename])
                        or dict(expected, bytes=actual['bytes'], sha256=actual['sha256']) != actual):
                    raise ValueError(f'unexpected generated pin for {filename}')
            elif actual['path'] in generated and not _exact_source(expected) and actual['path'] not in RASTER_BANKS:
                if {k: v for k, v in expected.items() if k not in ('bytes', 'sha256')} != {k: v for k, v in actual.items() if k not in ('bytes', 'sha256')}:
                    raise ValueError('native catalog requirements changed')
            elif expected != actual:
                raise ValueError('native catalog requirements changed')
            path = _member(root, actual['path'], checked)
            if (actual['path'] in generated or (actual['path'].endswith('.json') and actual['path'] not in RASTER_BANKS)) and not path.is_file():
                raise ValueError('native derived member missing')
        paths = {row['path'] for row in source_rows}
        supported = {row['path'] for row in source_rows
                     if (row['path'].endswith('.ttf') and row['purpose'] in FONT_PURPOSES)
                     or (row['path'].endswith('.png') and row['purpose'] == 'student-synthetic-digit-template')
                     or _exact_source(row) or native_student_portraits.is_index(row) or any(renderer.registered(row) for _, renderer in UI_RECIPES)
                     or native_combat_bounds.registered(row) or native_equipment_digits.registered(row) or native_bond_masks.registered(row)
                     or native_slot_digits.registered(row) or native_level_digits.registered(row)
                     or native_favorite_tiers.registered(row) or native_equipment_art.background_member(row)
                   or native_navigation_headers.registered(row) or native_weapon_state_art.registered(row)
                   or native_student_labels.registered(row) or native_archived_count_zero.registered(row)
                     or labels.label_member(row) or row['path'] in RASTER_BANKS}
        if not generated.issubset(paths & supported):
            raise ValueError('unexpected generated native member')
        catalog = RecognitionAssetCatalog(root, game_finder=self.game_finder)
        status, verification = self._report(catalog, generated)
        return PreparedNativeCatalog(root, key, status, verification)

    def current(self, assets):
        rows, _, _, key, _ = self._inputs(assets)
        return self._current(key, rows)

    def inspect_bundled(self):
        """Return the fresh scanner verification and required count for a readable bundle."""
        try:
            _member(self.bundled_root, 'manifest.json').read_bytes()
            missing_indexes = []
            for name in RecognitionAssetCatalog.AUXILIARY_MANIFESTS:
                try:
                    _member(self.bundled_root, name).read_bytes()
                except FileNotFoundError:
                    missing_indexes.append(name)
            catalog = RecognitionAssetCatalog(self.bundled_root, game_finder=self.game_finder)
            rows = catalog.load()['assets']
            checked, seen = set(), set()
            for row in rows:
                if (not isinstance(row, dict) or type(row.get('required')) is not bool
                        or not isinstance(row.get('path'), str) or row['path'].casefold() in seen):
                    return None
                seen.add(row['path'].casefold())
                _member(self.bundled_root, row['path'], checked)
            result = catalog.verify()
            if missing_indexes:
                result['missing'].extend(missing_indexes)
                result['ready'] = False
            required = sum(row['required'] for row in rows)
            if required < 1 and not missing_indexes:
                return None
            return result, required
        except (OSError, ValueError, KeyError, TypeError, ScannerError):
            return None

    def bundled_status(self):
        inspection = self.inspect_bundled()
        if inspection is None or not inspection[0]['ready']:
            return None
        _, required = inspection
        return {"state": "ready", "required": required, "available": required,
                "missing": 0, "generated": 0}

    def status(self, assets):
        bundled = self.bundled_status()
        if bundled is not None:
            return bundled
        if assets is None:
            return unknown_native_status('missing')
        try:
            rows, _, _, key, _ = self._inputs(assets)
            if not _member(self.cache_root, key+'/current.json').exists():
                return unknown_native_status('missing')
            return self._current(key, rows).status
        except (OSError, ValueError, KeyError, TypeError, ScannerError):
            return unknown_native_status('invalid')

    def prepare(self, assets, progress=None, *, cancelled=lambda: False):
        rows, sources, font, key, public_medium, dependency_hash, digit_hash = self._inputs(assets, with_recipe_inputs=True)
        from core.native_preparation_recovery import reuse_group, save_group

        groups = defaultdict(list)
        for row in rows:
            groups[self._recipe_group(row)].append(row)

        def fingerprint(group, members):
            digit = group.startswith('templates/student_numeric_synthetic/')
            version = 2 if group == 'student-portraits' else 1
            return _sha(_json([version, digit_hash if digit else dependency_hash,
                               None if digit else assets.manifest['catalog_sha256'], group, members]))

        def notify(done):
            if cancelled():
                raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')
            if progress:
                progress(done, len(rows))
        notify(0)
        try:
            existing = self._current(key, rows)
        except (OSError, ValueError, KeyError, TypeError, ScannerError):
            existing = None
        if existing is not None:
            # Adopt catalogs built by older releases only after full scanner
            # verification. The hint skips indexing; it never grants scan readiness.
            indexed = _member(self.cache_root, '.recipe-recovery/indexed-' + key + '-' + existing.root.name)
            if existing.status['state'] == 'ready' and not indexed.exists():
                previous = json.loads(_member(existing.root, 'manifest.json').read_bytes())
                actual = {r['path']:r for r in previous['assets']}
                generated = set(previous['native_generated'])
                checked = set()
                for group, members in groups.items():
                    notify(0)
                    names = [r['path'] for r in members]
                    if all(_member(existing.root, name, checked).is_file() for name in names):
                        save_group(self.cache_root, fingerprint(group, members), key, existing.root.name,
                                   [actual[name] for name in names], [name for name in names if name in generated], _member)
                indexed.parent.mkdir(parents=True, exist_ok=True)
                indexed.touch(exist_ok=True)
            notify(len(rows))
            return existing
        directory = _member(self.cache_root, key)
        directory.mkdir(parents=True, exist_ok=True)
        generation = uuid4().hex
        root = _member(directory, generation)
        root.mkdir(exist_ok=False)
        owner = {'version': 1, 'kind': OWNER_KIND, 'source_key': key, 'generation': generation}
        _write(root/'.native-owner.json', _json(owner))
        _write(root / '.native-medium.ttf', font)
        completed, generated = {}, []
        for group, members in groups.items():
            notify(len(completed))
            stamp = fingerprint(group, members)
            recovered = reuse_group(self.cache_root, root, stamp, members, _member)
            if recovered is None:
                # Gate 25-d B3 (MMC, CM 2026-12-08 23:15): a group reports while it renders (each portrait of the two
                # portrait groups), below its own end, so the count does not stand at 521 and 800 while they draw.
                def within(drawn, start=len(completed), size=len(members)):
                    notify(start + min(drawn, size - 1))
                result, produced = self._render_group(members, rows, assets, sources, font, public_medium, root,
                                                      cancelled, progress=within)
                if all(_member(root, r['path']).is_file() for r in result):
                    save_group(self.cache_root, stamp, key, generation, result, produced, _member)
            else:
                result, produced = recovered
            completed.update((r['path'], r) for r in result)
            generated.extend(produced)
        output = [completed[r['path']] for r in rows]
        generated_names = set(generated)
        generated = [r['path'] for r in rows if r['path'] in generated_names]
        asset_root = _checked(assets.root)
        font_pin = _pin(font)
        # The temporary local font is an owned derived file, not a shipped asset.
        # Keep it in the immutable generation and include it in integrity checks.
        value = {'version': 1, 'source_version': 'user-local-native-v1',
                 'native_source_key': key, 'native_generated': generated,
                 'native_font_sha256': font_pin['sha256'],
                 'assets': output, 'supported_resolutions': [[1280, 720], [1920, 1080], [2560, 1440]]}
        if (native_equipment_art.BACKGROUND in generated and asset_root.parent==self.cache_root.parent
                and re.fullmatch('[0-9a-f]{16}',asset_root.name)):
            value['native_card_source']=asset_root.name
        manifest = _json(value)
        _write(root/'manifest.json', manifest)
        # Source changes or cancellation must not publish an obsolete generation.
        if self._inputs(assets)[3] != key:
            raise ValueError('native inputs changed during preparation')
        notify(len(rows))
        pointer = {'version': 1, 'source_key': key, 'generation': generation, 'manifest_sha256': _sha(manifest)}
        result = self._inspect_generation(key, rows, directory, pointer)
        notify(len(rows))
        if result.status['state'] == 'ready':
            indexed = _member(self.cache_root, '.recipe-recovery/indexed-' + key + '-' + generation)
            indexed.parent.mkdir(parents=True, exist_ok=True)
            indexed.touch(exist_ok=True)
        temporary = directory/('.current-'+uuid4().hex+'.tmp')
        _write(temporary, _json(pointer))
        os.replace(temporary, _member(directory, 'current.json'))
        return result

    @staticmethod
    def _recipe_group(row):
        # A sheet and the pictures it validates must reach the renderer together.
        if native_inventory_grid.registered(row) or native_equipment_art.registered(row) or native_equipment_art.background_member(row):
            return 'equipment-and-grid'
        if native_student_portraits.registered(row) or native_student_portraits.is_index(row):
            return 'student-portraits'
        if native_skill_art.registered(row) or native_skill_locks.registered(row):
            return 'skill-sheets-and-locks'
        for recipe, renderer in UI_RECIPES:
            if renderer.registered(row):
                return recipe
        if native_star_art.registered(row):
            return 'star-sheets'
        if labels.label_member(row):
            return 'inventory-names'
        if native_equipment_menu.registered(row):
            return 'equipment-menu'
        if _portrait_stem(row):
            return 'public-portraits'
        if row['purpose'] == 'student-synthetic-digit-template' and row['path'].endswith('.png'):
            return row['path']
        return row['purpose']

    def _render_group(self, rows, all_rows, assets, sources, font, public_medium, root, cancelled, progress=None):
        generated = []
        output = []
        checked = set()
        spec_name = 'templates/student_numeric_synthetic/renderer_spec.json'
        spec = json.loads(sources[spec_name]) if spec_name in sources else None
        font_pin = _pin(font)
        # Rendering uses the staged local font, never an installed/repository font path.
        local_font = root/'.native-medium.ttf'
        from core.native_public_portraits import load_recipe, render
        portrait_rows = {stem: row for row in rows if (stem := _portrait_stem(row))}
        def checkpoint():
            if cancelled():
                raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')

        pictures = {}
        if portrait_rows and self.game_finder:
            recipe = load_recipe()
            selected = {stem: recipe['rows'][stem] for stem, row in portrait_rows.items()
                        if stem in recipe['rows'] and recipe['rows'][stem]['student_id'] == row.get('student_id')}
            game = self.game_finder() if selected else None
            if game is not None:
                pictures = render(game, selected, assets.manifest['catalog_sha256'], checkpoint=checkpoint,
                                  progress=progress)
        asset_root = _checked(assets.root)
        def read_input(group, key, relative):
            record = assets.manifest.get(group, {}).get(key, {})
            if record.get('path') != relative:
                return None
            raw = _member(asset_root, relative, checked).read_bytes()
            if _sha(raw) != record.get('sha256'):
                raise ValueError('extracted artwork changed')
            return raw

        equipment = (native_equipment_art.render(read_input, checkpoint)
                     if any(native_equipment_art.registered(row) or native_equipment_art.background_member(row) for row in rows) else {})
        skills = {}
        if any(native_skill_art.registered(row) for row in rows):
            skills = native_skill_art.draw(
                _member(self.source_root.parent, 'spec/native-skills-v1.json').read_bytes(),
                read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'),
                lambda name: read_input('sprites', name, f'sprites/{name}.png'), checkpoint)
        stars = {}
        if any(native_star_art.registered(row) for row in rows):
            sprites = {}
            for sprite, fingerprint in native_star_art.SPRITES.items():
                raw = read_input('sprites', sprite, f'sprites/{sprite}.png')
                if matches_png(raw, fingerprint):
                    sprites[sprite] = native_star_art.load_sprite(raw, sprite)
            region = sources.get('regions/student_star_regions.json', b'')
            if (sprites.keys() == native_star_art.SPRITES.keys()
                    and _sha(region) == '7b58d4aa17cd4d84057668e59c7a90252f5bea19cb099988760402f4fd6d01f6'):
                layout = json.loads(_member(self.source_root.parent, 'spec/student-star-slots-v1.json').read_bytes())
                revised = any(assets.manifest['sprites'][name]['pixel_sha256'] != pin
                              for name, pin in native_star_art.SPRITES.items())
                stars.update(native_star_art.draw_student(layout, sprites, region, premultiply=revised))
            blue = read_input('sprites', 'Common_Icon_Formation_Star_2', 'sprites/Common_Icon_Formation_Star_2.png')
            if blue:
                layout = json.loads(_member(self.source_root.parent, 'spec/weapon-growth-stars-v1.json').read_bytes())
                stars.update(native_star_art.draw_weapon(layout, blue))
        growth = {}
        for filename, family, purpose, cells in GROWTH_RECIPES:
            if any(row.get('purpose') == purpose and row['path'] in cells for row in rows):
                bold = read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf')
                if bold:
                    spec_path = _member(self.source_root.parent, f'spec/{filename}.json')
                    layout = json.loads(spec_path.read_bytes())['families'][family]
                    for path, raw, _ in render_layout(layout, bold, cells):
                        growth[path] = raw
        requested = {row['path']: row for row in rows}
        names = {row['path']: row for row in rows if labels.label_member(row)}
        extra = {}
        attributes = {r['path']:r for r in rows if native_student_attributes.registered(r)}
        if attributes:
            raw = _member(self.source_root.parent, 'spec/native-student-attributes-v1.json').read_bytes()
            recipe = native_student_attributes.read_recipe(raw)
            if attributes.keys() == recipe['members'].keys():
                rendered = native_student_attributes.render(
                    recipe, read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'),
                    lambda name: read_input('sprites', name, f'sprites/{name}.png'), checkpoint)
                if rendered.keys() == attributes.keys() and all(
                        native_student_attributes.allows(attributes[k], len(v), _sha(v), recipe)
                        for k, v in rendered.items()):
                    extra.update(rendered)
        portraits = {r['student_id']:r for r in rows if native_student_portraits.registered(r)}
        if portraits and self.game_finder:
            game = self.game_finder()
            if game is not None:
                recipe = native_student_portraits.read_recipe(
                    _member(self.source_root.parent, native_student_portraits.RECIPE).read_bytes())
                extra.update(native_student_portraits.render(game, recipe, portraits, _member, checkpoint,
                                                            sources.get(native_student_portraits.INDEX),
                                                            progress=progress))
        combat = {}
        ranks = {}
        menu = {}
        if any(native_equipment_menu.registered(row) for row in rows):
            filename = native_equipment_menu.RECIPE
            menu = native_equipment_menu.render(
                _member(self.source_root.parent, f'spec/{filename}.json').read_bytes(),
                read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'), public_medium,
                lambda name: read_input('sprites', name, f'sprites/{name}.png'), checkpoint)
        if any(native_rank_art.registered(row) for row in rows):
            name = native_rank_art.FONT
            ranks = native_rank_art.render(read_input('fonts', name, f'fonts/{name}.ttf'))
        if any(native_combat_digits.registered(row) for row in rows):
            name = native_combat_digits.FONT
            combat = native_combat_digits.render(read_input('fonts', name, f'fonts/{name}.ttf'))
        sampled = native_sampled_digits.render(rows,
            lambda name: read_input('fonts', name, f'fonts/{name}.ttf'), checkpoint)
        extra.update(native_combat_bounds.render(rows,
              lambda name: read_input('fonts', name, f'fonts/{name}.ttf'), checkpoint))
        extra.update(native_equipment_digits.render(rows,
                lambda name: read_input('fonts', name, f'fonts/{name}.ttf'), checkpoint))
        extra.update(native_bond_masks.render(rows,
                lambda name: read_input('fonts', name, f'fonts/{name}.ttf'), checkpoint))
        extra.update(native_level_digits.render(rows,
                lambda name: read_input('fonts', name, f'fonts/{name}.ttf'), checkpoint))
        extra.update(native_favorite_tiers.render(rows,lambda name:read_input('fonts',name,f'fonts/{name}.ttf')))
        extra.update(native_navigation_headers.render(rows,
            lambda:read_input('fonts','GyeonggiTitle-Bold','fonts/GyeonggiTitle-Bold.ttf'),checkpoint))
        extra.update(native_weapon_state_art.render(rows,
                lambda name:read_input('sprites',name,f'sprites/{name}.png'),checkpoint))
        extra.update(native_student_labels.render(rows,
                lambda:read_input('fonts','GyeonggiTitle-Bold','fonts/GyeonggiTitle-Bold.ttf'),
                lambda name:read_input('sprites',name,f'sprites/{name}.png'),checkpoint))
        extra.update(native_archived_count_zero.render(rows,
                lambda:read_input('fonts','GyeonggiTitle-Bold','fonts/GyeonggiTitle-Bold.ttf')))
        backgrounds = [r for r in rows if native_equipment_art.background_member(r)]
        sheets = [r for r in rows if r.get('purpose') == native_equipment_art.PURPOSE]
        if (backgrounds
                and {r['path'] for r in sheets} == {native_equipment_art.PREFIX+f+'.png' for f in native_equipment_art.FAMILIES}
                and all(r['path'] in equipment and _sha(equipment[r['path']])==r['sha256'] for r in sheets)):
            gray=read_input('sprites','Card_Item_Bg_N','sprites/Card_Item_Bg_N.png')
            gray = native_equipment_art.background_file(gray)
            if gray:
                extra[native_equipment_art.BACKGROUND] = gray
        extra.update(native_slot_digits.render(rows,
                lambda name: read_input('fonts', name, f'fonts/{name}.ttf'), checkpoint))
        grid = {r['path']:r for r in rows if native_inventory_grid.registered(r)}
        if grid:
            grid_spec = native_inventory_grid.read_recipe(_member(self.source_root.parent, native_inventory_grid.RECIPE).read_bytes())
            jp = native_inventory_grid.source(grid_spec, _member)
            if jp is not None:
                extra.update(native_inventory_grid.render(jp, grid_spec, grid, _member, checkpoint))
            else:
                local=native_kr_grid.read_recipe(_member(self.source_root.parent,native_kr_grid.RECIPE).read_bytes())
                sheets=[r for r in rows if r.get('purpose')==native_equipment_art.PURPOSE]
                if (len(grid)==422 and len(sheets)==len(native_equipment_art.ATLAS_ORDER)
                        and all(r['path'] in equipment and _sha(equipment[r['path']])==r['sha256'] for r in sheets)):
                    extra.update(native_kr_grid.render(grid,local,
                        lambda key,relative:read_input('icons',key,relative),checkpoint))
        titles = {r['path']: r for r in rows if native_inventory_titles.registered(r)}
        if titles:
            raw = _member(self.source_root.parent, 'spec/native-inventory-titles-v1.json').read_bytes()
            recipe = native_inventory_titles.read_recipe(raw)
            if titles.keys() == recipe['items'].keys():
                rendered = native_inventory_titles.render(recipe,
                    _member(asset_root, 'fonts/GyeonggiTitle-Bold.ttf'),
                    lambda name: read_input('sprites', name, f'sprites/{name}.png'))
                if rendered.keys() == titles.keys() and all(
                        native_inventory_titles.allows(titles[k], len(v), _sha(v), recipe)
                        for k,v in rendered.items()):
                    extra.update(rendered)
        count_rows = {r['path']: r for r in rows if native_detail_count.registered(r)}
        if count_rows:
            raw = _member(self.source_root.parent, 'spec/native-detail-count-v1.json').read_bytes()
            recipe = native_detail_count.read_recipe(raw)
            if recipe['members'].keys() <= count_rows.keys():
                count_images = native_detail_count.render(
                    recipe, read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'), checkpoint)
                if count_images.keys() == recipe['members'].keys() and all(
                        native_detail_count.allows(count_rows[k], len(v), _sha(v), recipe)
                        for k, v in count_images.items()):
                    extra.update(count_images)
        details = {row['identity_value']: row for row in rows if native_detail.registered(row)}
        if details:
            raw = _member(self.source_root.parent, 'spec/native-detail-layout-v1.json').read_bytes()
            recipe = native_detail.read_recipe(raw)
            source_matches = (details.keys() == recipe['items'].keys()
                              and all(assets.manifest.get('icons', {}).get(v['key'], {}).get('sha256') == v['input_sha']
                                      and details[k]['sha256'] == v['original'] for k,v in recipe['items'].items()))
            if source_matches:
                for identity, image in native_detail.render(recipe,
                        lambda name: read_input('sprites', name, f'sprites/{name}.png'),
                        lambda name, path: read_input('icons', name, path), checkpoint):
                    extra[details[identity]['path']] = image
        controls = {row['path']: row for row in rows if native_show_all.registered(row)}
        if controls:
            raw = _member(self.source_root.parent, 'spec/native-show-all-v1.json').read_bytes()
            recipe = native_show_all.read_recipe(raw)
            rendered = native_show_all.render(
                recipe, lambda name: read_input('sprites', name, f'sprites/{name}.png'),
                read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'))
            if controls.keys() == rendered.keys() and all(
                    native_show_all.allows(controls[path], len(image), _sha(image), recipe)
                    for path, image in rendered.items()):
                extra.update(rendered)
        lock_rows = {row['path']: row for row in rows if native_skill_locks.registered(row)}
        if lock_rows:
            raw = _member(self.source_root.parent, 'spec/native-skill-locks-v1.json').read_bytes()
            lock_recipe = native_skill_locks.read_recipe(raw)
            lock_images = native_skill_locks.render(
                lock_recipe, read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'),
                lambda name: read_input('sprites', name, f'sprites/{name}.png'), skills)
            if lock_images.keys() == lock_rows.keys() and all(
                    native_skill_locks.allows(lock_rows[path], len(image), _sha(image), lock_recipe)
                    for path, image in lock_images.items()):
                extra.update(lock_images)
        potential = {row['path']: row for row in rows if native_potential_art.registered(row)}
        if potential:
            layout_raw = _member(self.source_root.parent, 'spec/native-potential-v1.json').read_bytes()
            layout = native_potential_art.read_recipe(layout_raw)
            images = native_potential_art.render(
                layout_raw, read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf'),
                lambda name: read_input('sprites', name, f'sprites/{name}.png'), checkpoint)
            if images.keys() == potential.keys() and all(
                    native_potential_art.allows(potential[name], len(raw), _sha(raw), layout)
                    for name, raw in images.items()):
                extra.update(images)
        bold = None
        if names or banks.STUDIO in requested:
            bold = read_input('fonts', 'GyeonggiTitle-Bold', 'fonts/GyeonggiTitle-Bold.ttf')
            bold_path = _member(asset_root, 'fonts/GyeonggiTitle-Bold.ttf')
            if bold and names:
                sprites = {name: read_input('sprites', name, f'sprites/{name}.png')
                           for name in labels.recipe_data()['source_pins']}
                if all(sprites.values()):
                    rendered = labels.render(bold_path, sprites, checkpoint)
                    if rendered.keys() == names.keys() and all(
                            labels.accepts_pin(names[k], len(v), _sha(v)) for k, v in rendered.items()):
                        extra.update(rendered)
        numeric = {}
        if banks.STUDIO in requested and bold and _sha(bold) == labels.recipe_data()['font']:
            layout = json.loads(_member(self.source_root.parent, 'spec/native-studio-layout-v1.json').read_bytes())
            numeric[banks.STUDIO] = banks.render_studio(bold_path, layout)
        if public_medium is not None and spec is not None and banks.WHOLE in requested:
            numeric[banks.WHOLE] = banks.render_whole(public_medium, spec['fields'])
        if public_medium is not None and banks.EQUIPMENT in requested:
            region = next((json.loads(sources[r['path']]) for r in all_rows if r['purpose'] == 'student-regions'), {})
            if 'basic_equipment_1_level_digits_quad' in region:
                numeric[banks.EQUIPMENT] = banks.render_equipment(public_medium, region['basic_equipment_1_level_digits_quad'])
        for name, data in numeric.items():
            for candidate in (data, data.replace(b'\n', b'\r\n')):
                if len(candidate) == requested[name]['bytes'] and _sha(candidate) == requested[name]['sha256']:
                    extra[name] = candidate
                    break
        for entry in rows:
            if cancelled():
                raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')
            row = dict(entry)
            name = row['path']
            raw = extra.get(name, sources.get(name))
            if _exact_source(row):
                candidate = None
                item = _present_id(row)
                if item is not None:
                    icon = assets.manifest.get('icons', {}).get(item, {})
                    if (icon.get('sha256') == row['sha256'] and icon.get('kind') == 'items'
                            and icon.get('path') == f'icons/items/{item}.png'):
                        candidate = read_input('icons', item, icon['path'])
                elif name == STATIC_INDEX + '.sha256' and name not in extra and STATIC_INDEX + '.json' in sources:
                    candidate = (_sha(sources[STATIC_INDEX + '.json']) + '\n').encode('ascii')
                elif native_equipment_art.registered(row):
                    candidate = equipment.get(name)
                elif native_combat_digits.registered(row):
                    candidate = combat.get(row['sha256'])
                elif native_sampled_digits.registered(row):
                    candidate = sampled.get(row['sha256'])
                elif native_rank_art.registered(row):
                    candidate = ranks.get(name)
                elif native_equipment_menu.registered(row):
                    candidate = menu.get(name)
                elif native_skill_art.registered(row):
                    candidate = skills.get(name)
                elif name in growth:
                    candidate = growth[name]
                elif name in stars:
                    candidate = stars[name]
                else:
                    candidate = pictures.get(_portrait_stem(row))
                if candidate is not None and (_pin(candidate) == {'bytes': row['bytes'], 'sha256': row['sha256']}
                        or native_star_art.accepts_student(row, len(candidate), _sha(candidate))):
                    raw = candidate
            if name.endswith('.ttf') and row.get('purpose') in FONT_PURPOSES:
                if font_pin == {'bytes': row['bytes'], 'sha256': row['sha256']}:
                    raw = font
                elif (name in PUBLIC_FONT_MEMBERS and public_medium is not None
                      and row['sha256'] == PUBLIC_MEDIUM and row['bytes'] == len(public_medium)):
                    raw = public_medium
            elif (name.endswith('.png') and row.get('purpose') == 'student-synthetic-digit-template'
                    and spec is not None):
                if spec['font']['sha256'] == font_pin['sha256']:
                    raw = self.renderer(local_font, row, spec['fields'])
                else:
                    # The client may supply a different build of the same font.
                    # Keep only glyphs identical to the released template bytes.
                    try:
                        rendered = self.renderer(local_font, row, spec['fields'])
                    except (OSError, ValueError):
                        rendered = None
                    if rendered is not None and _pin(rendered) == {'bytes': row['bytes'], 'sha256': row['sha256']}:
                        raw = rendered
                    elif public_medium is not None and spec['font']['sha256'] == PUBLIC_MEDIUM:
                        candidate = self.renderer(public_medium, row, spec['fields'])
                        if _pin(candidate) == {'bytes': row['bytes'], 'sha256': row['sha256']}:
                            raw = candidate
            if raw is not None:
                if not name.endswith('.json') or name in extra:
                    generated.append(name)
                    row.update(_pin(raw))
                _write(_member(root, name, checked), raw)
            output.append(row)
        return output, generated
