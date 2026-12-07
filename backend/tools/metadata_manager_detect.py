"""JP update detection and addition candidates for the metadata manager (MMC D1a, item keys D1a3, D1b).

Design: debug/mm_complete_20261117/detect/design.md, accepted by CM 2026-11-23 02:30 (Q2 ~ Q6; Q1 was
replaced at 23:12, below). Contract reviewed by CF 2026-11-23 22:28; it moves to contracts/ together with
the CF decoder, until then: debug/mm_complete_20261117/detect-d1b/contracts/

- update.detect compares the installed JP client with the lock pin. It reads the launcher config
  and six fixed client files statically: quick hashes nothing, full hashes on this call only and
  reports how long that took. It never starts the launcher or the game, needs no key, starts no
  process and writes nothing. Full names the registered version whose manifest lists exactly the
  install's six hashes; none: registered is false (R-49, CM 2026-11-27 08:02 ③ — the launcher updates
  the client before the game downloads the data, so one client version can be registered twice).
- update.candidates.get compares the pinned JP extracts (verified by the lock) with one registered
  but unpinned JP version (checked against its own manifest and provenance: "store_internal") and
  lists new students and new equipment/gift rows. Nothing is written; approval stays with the
  existing changes.approve write.
- No response carries an absolute path, a user name or a key.
- Columns XB confirmed on the pinned JP extract (requests table R-MMC-D1-FIELDS 1 and 2, 2026-11-23,
  debug/xb_native_titles_20261123/mm-fields.json): CharacterExcel.collection_visible joins S3, and
  LocalizeEtcExcel.name_jp gives the Japanese name through CharacterExcel.localize_etc_id ->
  LocalizeEtcExcel.key (the join tools/battle_spec/animation_spectrum/build_animation_spectrum.py
  already uses).
- ItemExcel.icon (R-MMC-D1-FIELDS 3, XB 2026-11-23, debug/xb_r26_jp173_20261123/icon-shape.json) is an
  extensionless asset path under UIs/01_Common/03_NonEquipment/; its last component is the inventory
  key, the rule tools/asset_spec/fb_excel.py and assets/recognition/spec/item-rarity-v1.json already
  follow. The pinned build's ItemExcel sits in its own registered kind outside the lock (R-26-REGISTER:
  exceldb-json.r26.r1), so each side looks for ItemExcel.json in its exceldb-json* kinds and checks
  that kind against the client hashes. EquipmentExcel.icon is confirmed too (XB 2026-11-23 23:12): an
  extensionless path under UIs/01_Common/02_Equipment/ whose last component, a blueprint piece folded into
  its tier, is the equipment key (EQUIP-KEY plan 1, below).
- Detection proposes no student id (CM 2026-11-23 23:12, the user decides each id when approving):
  proposed_student_id stays null, a student candidate is keyed by its character_id, and neither the
  L1 rule nor the cursor or the snapshot depends on an id.
- MMC G5H (CM 2026-11-24 17:30: R-MMC-EQUIP-KEY plan 1 and the self-rehearsal fixes T1 · T2): one equipment
  candidate per inventory key with the other rows of that key as its fact lines, no candidate for a key the
  catalog has, equipment always L2; a registered version below the pinned client version is no new version
  (the same version string with another build hash is, e.g. a hotfix); detection answers unconfirmed, not
  no_install, when the pinned record that names the install could not be read.
- MMC R-50 (CM 2026-11-28 19:30 · 22:20, design debug/mm_complete_20261117/r50/design.md): full also says where a JP
  update stopped (stage: one of five, the first that holds in the order done, data_not_downloaded, detectable,
  key_check_needed, tables_not_registered). Quick, a full with a reason and no install say null. Beside the facts full
  already holds it stats three files: the install's ExcelDB bundle, and get_jp_key.py's key file and failure record
  in the home folder. No key file is ever opened.
- MMC R-49-ITEM37 (CM 2026-11-28 23:58 (가)): a version's ItemExcel can be registered again as a new edition when
  the extract gains a column (exceldb-json.item36.r1 -> item37.r1, the same 1,941 rows). Of one version's editions,
  exceldb-json.item<N>.r<M>, the largest by number (N, then M) is its item table and the others step aside; any
  other exceldb-json* kind with an ItemExcel must still hold the same bytes.
"""
from __future__ import annotations

import base64
from collections import Counter
from copy import deepcopy
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path, PureWindowsPath
import re
import threading
import time

from core import inventory_catalog
from core.equipment_items import canonical_equipment_item_id
from core.client_data_store import DEFAULT_STORE, ClientDataStore, ClientDataStoreError, _decode, _read, _relative
from tools.client_data_store_tools._common import xxh64
from tools.metadata_manager_read import PREFIX, ReadError, digest, normalized, require

METHODS = frozenset({'update.detect', 'update.candidates.get'})
SERVER = 'jp'
ROOT_ENV = 'BA_PLANNER_JP_CLIENT_DIR'
STORE_ENV = 'BA_CLIENT_DATA_DIR'
LAUNCHER_CONFIG = 'game-launcher-config.json'
# The six files register_client.py hashes for JP (jp_files), in hashing order: the DLL first so a
# time limit still leaves the version id.
FIXED_FILES = (
    ('GameAssembly.dll', ('GameAssembly.dll',)),
    ('global-metadata.dat', ('BlueArchive_Data', 'il2cpp_data', 'Metadata', 'global-metadata.dat')),
)
TABLE_DIR = ('BlueArchive_Data', 'StreamingAssets', 'TableBundles')
TABLE_FILES = ('ExcelDB.db', 'Excel.zip', 'LevelSkillDataDBSchema.db', 'LogicEffectDataDBSchema.db')
FILE_NAMES = tuple(name for name, _parts in FIXED_FILES) + TABLE_FILES
HASH_LIMIT_SECONDS = 120.0
CHUNK = 1 << 20
CONFIG_LIMIT = 1 << 20
SAMPLE = 20
RULE_VERSION = 'r49-item37-1'  # R-49-ITEM37 (CM 11-28 23:58 (가)): the largest item edition is the item table
# (r39-1: old JP students the catalog never took are candidates too; g5h-1: equipment keys (EQUIP-KEY plan 1) and
# the client version order (T2))
REFS = 'backend/data/metadata/v1/client-character-refs.json'
EXCEL_KIND = 'exceldb-json'
# A version's table extract and the kinds registered beside it (R-26-REGISTER: exceldb-json.r26.r1).
EXCEL_FAMILY = re.compile(r'exceldb-json(?:\.[a-z0-9][a-z0-9._-]*)?\Z')
# R-49-ITEM37: an ItemExcel edition kind of that family, numbers without leading zeros so each edition has one name.
ITEM_EDITION = re.compile(r'exceldb-json\.item(0|[1-9][0-9]{0,5})\.r(0|[1-9][0-9]{0,5})\Z')
ITEM_TABLE = 'ItemExcel.json'
GIFT_KIND = 'gift-affinity'
GIFT_SCHEMA = 'ba-planner.gift-affinity-source.v1'
GIFT_FILE = re.compile(r'gift-affinity-jp-[A-Za-z0-9._-]+\.json\Z')
VERSION_TEXT = re.compile(r'[0-9A-Za-z][0-9A-Za-z._-]{0,63}\Z')
VERSION_ID = re.compile(r'jp-[a-z0-9][a-z0-9._-]{0,125}\Z')
SHA = re.compile(r'[a-f0-9]{64}\Z')
DETECT_KEYS = frozenset({'mode'})
CANDIDATE_KEYS = frozenset({'to_version_id', 'kind_ids', 'query', 'cursor', 'limit', 'snapshot_id'})
KINDS = (('student', '학생'), ('item', '아이템'))
DETECT_REASONS = frozenset({'lock_unavailable', 'store_disconnected', 'pinned_manifest_unavailable',
                            'install_root_unknown', 'install_read_failed', 'hash_time_limit', 'pin_files_incomplete'})
# R-50: the stage ids in the contract's order (detect-v1 detect_stage.id; checked in the order _stage gives).
STAGES = ('data_not_downloaded', 'key_check_needed', 'tables_not_registered', 'detectable', 'done')
# get_jp_key.py's --out default (os.path.expanduser('~') / ba_jp_key.txt) and the failure record it leaves when the
# received key does not open the local ExcelDB. Only os.stat touches them: no key file is ever opened, and a key saved
# elsewhere with --out is not seen.
KEY_HOME_ENV = ('USERPROFILE', 'HOME')
KEY_FILE = 'ba_jp_key.txt'
KEY_FAILED = KEY_FILE + '.unverified'
CANDIDATE_REASONS = frozenset({'lock_unavailable', 'store_disconnected', 'catalog_unavailable', 'no_new_version',
                               'candidate_versions_ambiguous', 'source_verification_unavailable', 'identity_invalid',
                               'rule_parity_failed', 'item_table_not_extracted', 'gift_source_not_extracted',
                               'catalog_gap_only'})
# S6 audit reasons in check order (S1 base row, S2 three flags, S3 collection_visible then is_dummy).
EXCLUDE_ORDER = ('form_or_variant_row', 'not_playable', 'npc', 'not_released', 'not_in_collection', 'dummy')
LOCALIZE_TABLE = 'LocalizeEtcExcel.json'
NAME_FIELD = ('name_jp', '일본어 이름')
STUDENT_FIELDS = (
    ('school', '학교'), ('default_star_grade', '성급'), ('bullet_type', '공격 유형'), ('armor_type', '방어 유형'),
    ('tactic_role', '역할'), ('weapon_type', '무기'), ('squad_type', '편성'), ('tactic_range', '사거리'),
    ('equipment_slot', '장비 칸'), ('release_date', '출시일'),
)
STUDENT_EMPTY = (
    ('display_name_kr', '한국어 이름', 'human'), ('aliases', '별명', 'human'),
    ('search_tags', '검색 태그', 'human'), ('form_group', '형태 묶음', 'human'),
    ('growth_materials', '성장 재료', 'human'), ('gift_preferences', '선물 취향', 'after_approval'),
    ('recruit_type', '모집 유형', 'human'), ('kr_release', 'KR 출시', 'human'),
    ('portrait', '초상', 'after_approval'),
)
EQUIPMENT_FIELDS = (('equipment_category', '장비 분류(원본 값)'), ('tier_init', '티어(원본 값)'), ('max_level', '최대 레벨'))
ITEM_FIELDS = (('rarity', '희귀도(원본 값)'), ('item_category', '아이템 분류(원본 값)'))
KEY_FIELD = ('item_key', '아이템 키')
ITEM_EMPTY = (('display_name_kr', '한국어 이름', 'human'), ('icon', '아이콘', 'human'),
              ('scan_template', '스캔 템플릿', 'human'))
GIFT_EMPTY = (('exp_value', '선물 경험치', 'human'),)
# I1 (design §3): the prefixes of today's inventory catalog keys, longest first so BD wins over
# ooparts. Elephs (Item_Icon_SecretStone_*) come from students; the two currencies are fixed.
ITEM_FAMILIES = (
    ('equipment', 'Equipment_Icon_'),
    ('activity_report', 'Item_Icon_ExpItem_'),
    ('tech_notes', 'Item_Icon_SkillBook_'),
    ('tactical_bd', 'Item_Icon_Material_ExSkill_'),
    ('oopart', 'Item_Icon_Material_'),
    ('workbook', 'Item_Icon_WorkBook_'),
    ('present', 'Item_Icon_Favor_'),
)
# I3 (design section 3, R-MMC-D1-FIELDS 3): the key is the last component of ItemExcel.icon, which XB found to be an
# extensionless asset path in this folder for all 1,884 JP 1.73.0 rows.
ICON_FOLDER = 'UIs/01_Common/03_NonEquipment/'
ICON_NAME = re.compile(r'[A-Za-z0-9][A-Za-z0-9_]{0,127}\Z')
ITEM_ICON = 'Item_Icon_'
ELEPH = 'Item_Icon_SecretStone_'
# Names outside Item_Icon_* (XB: Event 141, Collectible 20, Equipment 9, Material 2 in JP 1.73.0) are counted, never
# proposed: none starts like a catalog key, and an Equipment_* name in the item table is no EquipmentExcel row.
OTHER_PREFIXES = (('Event_', 'event'), ('Collectible_', 'collectible'), ('Equipment_', 'equipment_icon'),
                  ('Material_', 'material_icon'))
# Audit reasons for new ItemExcel rows, in check order.
ITEM_EXCLUDE_ORDER = ('not_released', 'icon_shape_unknown', 'event', 'collectible', 'equipment_icon', 'material_icon',
                      'other_prefix', 'eleph', 'untracked_item', 'in_catalog')
# EQUIP-KEY plan 1 (CM 2026-11-24 17:30): XB confirmed EquipmentExcel.icon on the pinned JP build (2026-11-23 23:12:
# 200 of 200 rows, an extensionless asset path in this folder, 90 of them *_Piece blueprints).
EQUIPMENT_ICON_FOLDER = 'UIs/01_Common/02_Equipment/'
TIER_PIECE = re.compile(r'(Equipment_Icon_[A-Za-z0-9]+_Tier[0-9]+)_Piece\Z')
PIECE_ROW = ('piece_row', '같은 키의 조각 행')
SAME_KEY_ROW = ('same_key_row', '같은 키의 다른 행')
CLIENT_VERSION = re.compile(r'[0-9]+(?:\.[0-9]+)*\Z')
BUSY ='다른 지문 확인이 진행 중입니다. 끝난 뒤 다시 불러 주세요.'
NOT_PROCESSED = '요청을 처리하지 못했습니다.'

_HASH_LOCK = threading.Lock()
_CACHE: dict[str, tuple] = {}
_CACHE_SIZE = 4


def item_family(key):
    """The tracked family of an inventory key, or None (elephs, currencies, untracked rows)."""
    for family, prefix in ITEM_FAMILIES:
        if key.startswith(prefix):
            return family
    return None


class IdentityError(ValueError):
    """A table's id column is missing, not an int, or repeated."""


class Context:
    def __init__(self, root, lock_path=None, store_root=None, environ=None, clock=None, monotonic=None):
        self.root = Path(root)
        self.lock_path = Path(lock_path) if lock_path is not None else self.root / 'ba-data.lock'
        self.environ = os.environ if environ is None else environ
        self.store_root = Path(store_root if store_root is not None
                               else self.environ.get(STORE_ENV) or DEFAULT_STORE)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.monotonic = monotonic or time.perf_counter

    def open_store(self):
        """(ClientDataStore, lock SHA-256) or None when the lock is missing, invalid or has no JP pin."""
        try:
            raw = self.lock_path.read_bytes()
            store = ClientDataStore(self.lock_path, self.store_root)
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            return None
        if SERVER not in store.lock['pins']:
            return None
        return store, hashlib.sha256(raw).hexdigest()

    def stamp(self):
        return self.clock().astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

    def elapsed_ms(self, started):
        return max(0, int(round((self.monotonic() - started) * 1000)))


def _page(data, reasons, snapshot):
    availability = 'unavailable' if data is None else 'partial' if reasons else 'available'
    return {'schema_version': 1, 'availability': availability, 'snapshot_id': snapshot, 'state_revision': None,
            'data': data, 'unavailable_reasons': sorted(set(reasons))}


# --- update.detect ---------------------------------------------------------------------------

def _install_root(environ, manifest):
    value = environ.get(ROOT_ENV)
    if value:
        path = Path(value)
        return (path, 'env') if path.is_absolute() else (None, 'env')
    client_root = manifest.get('client_root') if isinstance(manifest, dict) else None
    if isinstance(client_root, str) and client_root and Path(client_root).is_absolute():
        return Path(client_root), 'store_manifest'
    return None, 'none'


def _launcher_version(root):
    path = root / LAUNCHER_CONFIG
    try:
        if path.stat().st_size > CONFIG_LIMIT:
            return None
        value = json.loads(path.read_bytes().decode('utf-8-sig'))
    except (OSError, UnicodeError, ValueError):
        return None
    version = value.get('version') if isinstance(value, dict) else None
    return version if isinstance(version, str) and VERSION_TEXT.fullmatch(version) else None


def _locate(root):
    """{logical name: (state, path)} with state present | missing | ambiguous; nothing is opened."""
    found = {}
    for name, parts in FIXED_FILES:
        path = root.joinpath(*parts)
        found[name] = ('present', path) if path.is_file() else ('missing', None)
    table = root.joinpath(*TABLE_DIR)
    try:
        with os.scandir(table) as entries:
            names = sorted(entry.name for entry in entries if entry.is_file())
    except OSError:
        names = []
    for name in TABLE_FILES:
        # JP stores TableBundles as '<xxh64(lowercase name)>_<crc32>' (_common.jp_bundle_path).
        prefix = f'{xxh64(name.lower())}_'
        hits = [entry for entry in names if entry.startswith(prefix)]
        found[name] = ('present', table / hits[0]) if len(hits) == 1 else ('ambiguous' if hits else 'missing', None)
    return found


def _hash_file(path, deadline, monotonic):
    """Hex SHA-256, or None when the deadline passes first."""
    digest_ = hashlib.sha256()
    with open(path, 'rb') as handle:
        while True:
            if monotonic() > deadline:
                return None
            chunk = handle.read(CHUNK)
            if not chunk:
                return digest_.hexdigest()
            digest_.update(chunk)


def _pinned_entry(manifest_files, name):
    entry = manifest_files.get(name)
    if not isinstance(entry, dict):
        return None, None
    size = entry.get('size') if type(entry.get('size')) is int else None
    installed = entry.get('installed_path')
    # Only the file name (crc32 tail) is compared; the absolute path never leaves this function.
    bundle = PureWindowsPath(installed).name if isinstance(installed, str) and installed else None
    return size, bundle


def _compare(located, mode, pin_files, manifest_files, ctx, started):
    rows, hashes, problems = [], {}, set()
    deadline = started + HASH_LIMIT_SECONDS
    for name in FILE_NAMES:
        state, path = located[name]
        pinned_size, pinned_bundle = _pinned_entry(manifest_files, name)
        size = None
        if path is not None:
            try:
                size = path.stat().st_size
            except OSError:
                problems.add('install_read_failed')
                state, path = 'not_hashed', None
        if path is not None:
            state = 'not_hashed'
            if pinned_size is not None and size != pinned_size:
                state = 'changed'
            elif name in TABLE_FILES and pinned_bundle is not None and path.name != pinned_bundle:
                state = 'changed'
            if mode == 'full' and 'hash_time_limit' not in problems:
                try:
                    sha = _hash_file(path, deadline, ctx.monotonic)
                except OSError:
                    problems.add('install_read_failed')
                else:
                    if sha is None:
                        problems.add('hash_time_limit')
                    else:
                        hashes[name] = sha
                        if name in pin_files:
                            state = 'same' if sha == pin_files[name] else 'changed'
        rows.append({'name': name, 'state': state, 'size': size, 'pinned_size': pinned_size})
    return rows, hashes, problems


def _detect(ctx, mode):
    started = ctx.monotonic()
    opened = ctx.open_store()
    if opened is None:
        return _page(None, ['lock_unavailable'], None)
    store, lock_sha = opened
    pin = store.lock['pins'][SERVER]
    pin_files = pin['files']
    reasons = ['pin_files_incomplete'] if any(name not in pin_files for name in FILE_NAMES) else []
    manifest, manifest_files = None, {}
    if not store.root.is_dir():
        reasons.append('store_disconnected')
    else:
        try:
            manifest, _sha = store._manifest(SERVER, pin['version_id'])
        except (ClientDataStoreError, OSError):
            reasons.append('pinned_manifest_unavailable')
        else:
            manifest_files = manifest['files']
    root, root_source = _install_root(ctx.environ, manifest)
    installed_version = version_id = registered = stage = None
    rows, verdict = [], 'no_install'
    if root is None:
        reasons.append('install_root_unknown')
        # T1 (MMC self-rehearsal 11-24, CM 17:30): the pinned record that names the install could not be read, so
        # nothing was looked for; "no install" would send a person to the game folder instead of the lock or store.
        if root_source == 'none' and {'pinned_manifest_unavailable', 'store_disconnected'} & set(reasons):
            verdict = 'unconfirmed'
    elif root.is_dir():
        installed_version = _launcher_version(root)
        located = _locate(root)
        if located['GameAssembly.dll'][0] == 'missing':
            rows, _hashes, problems = _compare(located, 'quick', pin_files, manifest_files, ctx, started)
        else:
            rows, hashes, problems = _compare(located, mode, pin_files, manifest_files, ctx, started)
            states = [row['state'] for row in rows]
            differs = (installed_version is not None and pin['client_version'] is not None
                       and installed_version != pin['client_version'])
            if differs or any(state in ('changed', 'missing', 'ambiguous') for state in states):
                verdict = 'updated'
            elif mode == 'full' and all(state == 'same' for state in states):
                verdict = 'same'
            else:
                verdict = 'unconfirmed'
            hashed = mode == 'full' and all(name in hashes for name in FILE_NAMES)
            # One pass over the registered manifests serves the registration below and the stage (R-50).
            listing = _registered(store) if hashed and store.root.is_dir() else []
            dll = hashes.get('GameAssembly.dll')
            if mode == 'full' and installed_version is not None and dll is not None:
                candidate = f'jp-{installed_version}-{dll[:8]}'
                if VERSION_ID.fullmatch(candidate) and not candidate.endswith('.'):
                    version_id = candidate
                    if store.root.is_dir():
                        # R-49 (CM 11-27 02:55): the launcher updates the client before the game downloads the data,
                        # so one client version can have two registrations (Lead labels the later one). Name the one
                        # whose six hashes are the install's; when none is, the install is not registered.
                        matches = _registered_matches(hashes, listing)
                        if len(matches) == 1:
                            version_id = matches[0]
                        registered = bool(matches) if hashed else None
            if hashed and store.root.is_dir() and not reasons and not problems:
                stage = _stage(ctx.environ, store, pin, verdict, hashes, listing, located['ExcelDB.db'][1])
        reasons.extend(sorted(problems))
    data = {'server': SERVER, 'mode': mode, 'verdict': verdict, 'root_source': root_source,
            'pinned': {'version_id': pin['version_id'], 'client_version': pin['client_version']},
            'installed': {'client_version': installed_version, 'version_id': version_id, 'registered': registered},
            'files': rows, 'stage': stage, 'checked_at': ctx.stamp(), 'duration_ms': ctx.elapsed_ms(started)}
    stable = {key: value for key, value in data.items() if key not in ('checked_at', 'duration_ms')}
    snapshot = digest({'method': 'update.detect', 'lock': lock_sha, 'data': stable, 'reasons': sorted(set(reasons))})
    return _page(data, reasons, snapshot)


def _registered(store):
    """[(versions row, {name: SHA-256})] of the registered JP versions whose manifest reads; [] without a listing."""
    try:
        listing = store.versions()['versions']
    except (ClientDataStoreError, OSError):
        return []
    found = []
    for row in listing:
        if row['server'] != SERVER:
            continue
        try:
            found.append((row, _manifest_hashes(store._manifest(SERVER, row['version_id'])[0])))
        except (ClientDataStoreError, OSError):
            continue
    return found


def _registered_matches(hashes, listing):
    """The registered JP versions whose manifest lists exactly these six SHA-256 values (R-49); [] when a hash is missing."""
    if any(name not in hashes for name in FILE_NAMES):
        return []
    return [row['version_id'] for row, files in listing if all(files.get(name) == hashes[name] for name in FILE_NAMES)]


def _stage(environ, store, pin, verdict, hashes, listing, bundle):
    """R-50 (CM 2026-11-28 19:30 · 22:20): where this JP update stopped, or None when none of the five can be told.

    The first that holds wins (design §2): done (same) -> data_not_downloaded (the install's four tables are a
    registration's whose DLL is another: the launcher changed the client, the game has not downloaded the data) ->
    detectable (one unpinned registration with the install's six hashes and its table extract, the rule
    update.candidates.get loads) -> key_check_needed (no key file verified after the data came) ->
    tables_not_registered. None: two registrations with the six hashes, or the one there is is the pin (another
    launcher version) or below it (T2). Only the last two stat the key files, and nothing here opens one.
    """
    if verdict == 'same':
        return _stage_row('done')
    matches = [row for row, files in listing if all(files.get(name) == hashes[name] for name in FILE_NAMES)]
    if len(matches) > 1:
        return None
    loaded = None
    if matches:
        row = matches[0]
        if row['pinned'] or not not_older(row['client_version'], pin['client_version']):
            return None
        loaded = _has_kind(store.root, row['version_id'], EXCEL_KIND)
    twins = sorted(row['version_id'] for row, files in listing
                   if all(files.get(name) == hashes[name] for name in TABLE_FILES)
                   and files.get('GameAssembly.dll') != hashes['GameAssembly.dll'])
    if twins:
        tables_of = pin['version_id'] if pin['version_id'] in twins else twins[0]
        return _stage_row('data_not_downloaded', tables_of=tables_of, tables_loaded=loaded)
    if loaded:
        return _stage_row('detectable', tables_loaded=True)
    try:
        written = os.stat(bundle).st_mtime  # the game writes a downloaded bundle at download time (11-26 23:01)
    except OSError:
        return None
    key, failed = _key_times(environ)
    # get_jp_key.py writes the key file only after the key opened the local ExcelDB, so one newer than the data is a
    # key verified against it. A failure record after the data, with no such key, is a key step that already failed.
    key_file = 'absent' if key is None else 'newer' if key >= written else 'older'
    unverified = key_file != 'newer' and failed is not None and failed >= written
    return _stage_row('tables_not_registered' if key_file == 'newer' else 'key_check_needed', tables_loaded=loaded,
                      key_file=key_file, key_unverified=unverified, key_checked_at=None if key is None else _utc(key),
                      tables_written_at=_utc(written))


def _stage_row(stage_id, *, tables_of=None, tables_loaded=None, key_file=None, key_unverified=None,
               key_checked_at=None, tables_written_at=None):
    return {'id': stage_id, 'tables_of': tables_of, 'tables_loaded': tables_loaded, 'key_file': key_file,
            'key_unverified': key_unverified, 'key_checked_at': key_checked_at, 'tables_written_at': tables_written_at}


def _key_times(environ):
    """(key file mtime, failure record mtime), None for one that is absent: os.stat only, a key file is never opened."""
    home = next((environ.get(name) for name in KEY_HOME_ENV if environ.get(name)), None)
    if not home or not Path(home).is_absolute():
        return None, None
    times = []
    for name in (KEY_FILE, KEY_FAILED):
        try:
            times.append(os.stat(Path(home) / name).st_mtime)
        except OSError:
            times.append(None)
    return times[0], times[1]


def _utc(seconds):
    return datetime.fromtimestamp(seconds, timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def detect(ctx, params):
    mode = params['mode']
    if mode != 'full':
        return _detect(ctx, mode)
    if not _HASH_LOCK.acquire(blocking=False):
        raise ReadError('Busy', BUSY)
    try:
        return _detect(ctx, mode)
    finally:
        _HASH_LOCK.release()


# --- update.candidates.get -------------------------------------------------------------------

class UnpinnedExtract:
    """One extract kind of a registered but unpinned version, checked against its own manifest.

    The checks mirror ClientDataStore.read_extract, but the anchor is the version's manifest, not
    the lock: the store is consistent with itself ("store_internal") until the lock pins it.
    """

    verification = 'store_internal'

    def __init__(self, root, version_id, kind, manifest_files):
        self.kind = kind
        self.base = _relative(root, f'extracts/{SERVER}/{version_id}/{kind}')
        raw = _read(_relative(self.base, 'provenance.json'))
        self.provenance_sha256 = hashlib.sha256(raw).hexdigest()
        provenance = _decode(raw)
        if not isinstance(provenance, dict) or provenance.get('schema') != 'ba-client-data.extract-provenance.v1':
            raise ClientDataStoreError('store_malformed_data', 'Invalid extract provenance')
        if (provenance.get('server'), provenance.get('version_id'), provenance.get('kind')) != (SERVER, version_id, kind):
            raise ClientDataStoreError('store_mixed_version', 'Extract provenance identity mismatch')
        if provenance.get('client_manifest_files') != manifest_files:
            raise ClientDataStoreError('store_mixed_version', 'Extract originated from different client hashes')
        claims = provenance.get('hash_claims', [])
        if not isinstance(claims, list) or any(not isinstance(claim, dict) or claim.get('matches_client_manifest') is not True
                                               for claim in claims):
            raise ClientDataStoreError('store_mixed_version', 'Declared extract source hash mismatch')
        records = provenance.get('files')
        if not isinstance(records, list):
            raise ClientDataStoreError('store_malformed_data', 'Missing provenance file list')
        self.files = {}
        for row in records:
            if (not isinstance(row, dict) or set(row) != {'path', 'sha256', 'size'} or not isinstance(row['path'], str)
                    or row['path'] in self.files or not isinstance(row['sha256'], str) or not SHA.fullmatch(row['sha256'])
                    or type(row['size']) is not int or row['size'] < 0):
                raise ClientDataStoreError('store_malformed_data', 'Invalid provenance file entry')
            self.files[row['path']] = row

    def json(self, name):
        row = self.files[name]
        raw = _read(_relative(self.base, name))
        if len(raw) != row['size'] or hashlib.sha256(raw).hexdigest() != row['sha256']:
            raise ClientDataStoreError('store_hash_mismatch', 'Extract file bytes/hash mismatch')
        return _decode(raw)


class LockedExtract:
    """A lock-pinned extract kind of the pinned version, read through ClientDataStore."""

    verification = 'lock'

    def __init__(self, store, kind):
        record = store.extracts[(SERVER, kind)]
        self.store, self.kind, self.provenance_sha256 = store, kind, record['provenance_sha256']
        self.files = {name: {'sha256': sha} for name, sha in record['files'].items()}

    def json(self, name):
        return self.store.read_json_extract(SERVER, self.kind, name)


def _registered_kinds(root, version_id):
    """The exceldb-json* kind folders registered for one version (names only, sorted)."""
    try:
        with os.scandir(_relative(root, f'extracts/{SERVER}/{version_id}')) as entries:
            return sorted(entry.name for entry in entries if entry.is_dir() and EXCEL_FAMILY.fullmatch(entry.name))
    except (OSError, ClientDataStoreError):
        return []


def _edition(kind):
    """(N, M) of an ItemExcel edition kind exceldb-json.item<N>.r<M> (R-49-ITEM37), else None."""
    match = ITEM_EDITION.fullmatch(kind)
    return None if match is None else (int(match[1]), int(match[2]))


def _item_source(root, version_id, first, anchor_files):
    """(reader, None) for the one ItemExcel.json of a version, else (None, page reason).

    first: readers already open for that side, in order of preference (its exceldb-json, then other
    lock-pinned kinds). The other registered exceldb-json* kinds are checked against the client hashes
    (anchor_files) the way the new side is: R-26-REGISTER left the pinned build's ItemExcel in
    exceldb-json.r26.r1, outside the lock. Two kinds with different ItemExcel bytes leave it unverified,
    except that of the item editions (R-49-ITEM37) only the largest by number takes part: an edition
    extracts the same table again (item36.r1 -> item37.r1 added a column), so the older ones step aside.
    """
    for reader in first:
        if ITEM_TABLE in reader.files:
            return reader, None
    opened = {reader.kind for reader in first}
    found, failed = [], False
    for kind in _registered_kinds(root, version_id):
        if kind in opened:
            continue
        try:
            reader = UnpinnedExtract(root, version_id, kind, anchor_files)
        except (ClientDataStoreError, OSError):
            failed = True
            continue
        if ITEM_TABLE in reader.files:
            found.append(reader)
    editions = {reader.kind: _edition(reader.kind) for reader in found}
    newest = max(filter(None, editions.values()), default=None)
    found = [reader for reader in found if editions[reader.kind] in (None, newest)]
    if len({reader.files[ITEM_TABLE]['sha256'] for reader in found}) == 1:
        return found[0], None
    return None, 'source_verification_unavailable' if found or failed else 'item_table_not_extracted'


def _manifest_hashes(manifest):
    files = manifest.get('files')
    result = {}
    for name, entry in files.items():
        if not isinstance(entry, dict) or not isinstance(entry.get('sha256'), str) or not SHA.fullmatch(entry['sha256']):
            raise ClientDataStoreError('store_malformed_data', 'Invalid manifest file hash')
        result[name] = entry['sha256']
    return result


def version_order(text):
    """A numeric dotted client version as a tuple without trailing zeros (1.73.0 == 1.73), else None."""
    if not isinstance(text, str) or not CLIENT_VERSION.fullmatch(text):
        return None
    parts = [int(part) for part in text.split('.')]
    while len(parts) > 1 and parts[-1] == 0:
        parts.pop()
    return tuple(parts)


def not_older(client_version, pinned_version):
    """T2: False only when both client versions are numeric and this one is below the pinned one.

    An equal version string with another build hash (another version id) stays a new build, e.g. a hotfix.
    """
    mine, pinned = version_order(client_version), version_order(pinned_version)
    return mine is None or pinned is None or mine >= pinned


def _has_kind(root, version_id, kind):
    return _relative(root, f'extracts/{SERVER}/{version_id}/{kind}/provenance.json').is_file()


def _load_refs(root):
    try:
        raw = (root / REFS).read_bytes()
        value = json.loads(raw.decode('utf-8'))
    except (OSError, UnicodeError, ValueError):
        return None
    students = value.get('students') if isinstance(value, dict) else None
    if not isinstance(students, dict) or not students or any(
            not isinstance(sid, str) or not isinstance(numbers, list) or not numbers
            or any(type(number) is not int for number in numbers) for sid, numbers in students.items()):
        return None
    return students, hashlib.sha256(raw).hexdigest()


def _rows(document):
    rows = document.get('data_list', document.get('rows')) if isinstance(document, dict) else document
    if not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
        raise ClientDataStoreError('store_malformed_data', 'Table rows must be a list of objects')
    return rows


def _index(rows, key='id'):
    index = {}
    for row in rows:
        value = row.get(key)
        if type(value) is not int or value in index:
            raise IdentityError(key)
        index[value] = row
    return index


def _exclusion(row, in_base, use_s3):
    """None when the row is a student under S1 ~ S3 (build_students.py:44 ~ 47 + collection_visible, is_dummy).

    Only an explicit S3 flag hides a row: a missing column keeps the S1 ~ S2 answer, so a schema change
    on the new side shows extra rows to a person instead of hiding a student.
    """
    if row is None or not in_base:
        return 'form_or_variant_row'
    if not row.get('is_playable_character'):
        return 'not_playable'
    if row.get('is_npc'):
        return 'npc'
    if row.get('production_step') != 3:
        return 'not_released'
    if use_s3 and row.get('collection_visible') is False:
        return 'not_in_collection'
    if use_s3 and row.get('is_dummy'):
        return 'dummy'
    return None


def _students(skill_rows, characters, use_s3):
    base = {row['character_skill_list_group_id'] for row in skill_rows
            if type(row.get('character_skill_list_group_id')) is int and row.get('form_index') == 0
            and not row.get('minimum_grade_character_weapon') and not row.get('minimum_tier_character_gear')}
    selected = {cid for cid in base if _exclusion(characters.get(cid), True, use_s3) is None}
    return selected, base


def old_students(characters, skill_rows, refs, names):
    """Character ids of the version's students the catalog never took (R-39, CM 2026-11-25 17:35).

    The strict rule S1 ~ S3 (collection-visible, not dummy — the S3 parity fallback of new-version comparisons, Q6,
    would add hidden form rows such as 1.73.0's 10144), minus every referenced number, minus rows without a Japanese
    name: release evidence the lock-verified tables carry (R-39 ④ — of 1.73.0's six, 10152 has no name, no profile
    and no recruitment row and stays out; a person decides it). `names` is _names() of the same version's LocalizeEtc:
    the version an approval binds to (the pinned one without a new version, else the new one). JP 1.75.0 names 10152,
    so the rule lists it there; the user took it in (2026-11-27 16:28, CM 16:33 ③: R-39 is six).
    """
    selected, _base = _students(skill_rows, characters, True)
    referenced = {number for numbers in refs.values() for number in numbers}
    return sorted(cid for cid in selected - referenced if characters[cid].get('localize_etc_id') in names)


def _parity(selected, refs):
    missing = sorted(sid for sid, numbers in refs.items() if not set(numbers) & selected)
    referenced = {number for numbers in refs.values() for number in numbers}
    return missing, len(selected - referenced)


def _text(value):
    if isinstance(value, list):
        text = ' · '.join(_text(item) for item in value)
    elif isinstance(value, dict):
        text = json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':'))
    else:
        text = str(value)
    return text if len(text) <= 200 else text[:199] + '…'


def _present(row, field):
    return field in row and row[field] is not None and row[field] != '' and row[field] != []


def _source(version_id, kind, table, sha):
    return {'state': 'store', 'kind': kind, 'version_id': version_id, 'sha256': sha, 'relative_ref': table}


def _candidate(**fields):
    row = {'candidate_id': None, 'kind': None, 'level': 'L1', 'label': None, 'character_id': None, 'dev_name': None,
           'proposed_student_id': None, 'server_state': None, 'item_key': None, 'category': None,
           'source_row_id': None, 'filled': [], 'empty': [], 'source': None}
    row.update(fields)
    return row


def _names(rows):
    """({LocalizeEtcExcel key: Japanese name}, reasons). A missing table only leaves the names empty."""
    if rows is None:
        return {}, []
    try:
        index = _index(rows, 'key')
    except IdentityError:
        return {}, ['identity_invalid']
    return {key: row['name_jp'].strip() for key, row in index.items()
            if isinstance(row.get('name_jp'), str) and row['name_jp'].strip()}, []


def _name_facts(row, names):
    """(Japanese name or None, filled, empty) through localize_etc_id -> LocalizeEtcExcel.key.

    The name leads both lists (design section 3: a reference fact from the new side).
    """
    key = row.get('localize_etc_id')
    name = _text(names[key]) if type(key) is int and key in names else None
    name_id, name_label = NAME_FIELD
    if name:
        return name, [{'id': name_id, 'label': name_label, 'value': name, 'table': LOCALIZE_TABLE}], []
    return None, [], [{'id': name_id, 'label': name_label, 'owner': 'source_missing'}]


def _owners(fields):
    return [{'id': field, 'label': label, 'owner': owner} for field, label, owner in fields]


def _student_candidate(cid, row, source, names):
    dev = row.get('dev_name')
    dev_name = dev.strip() if isinstance(dev, str) and dev.strip() else None
    name, filled, empty = _name_facts(row, names)
    filled += [{'id': field, 'label': label, 'value': _text(row[field]), 'table': 'CharacterExcel.json'}
               for field, label in STUDENT_FIELDS if _present(row, field)]
    empty += [{'id': field, 'label': label, 'owner': 'source_missing'}
              for field, label in STUDENT_FIELDS if not _present(row, field)]
    empty += _owners(STUDENT_EMPTY)
    # CM 2026-11-23 23:12: no proposed id (a person names the student when approving), so L1 needs only a
    # dev_name that lets that person recognise the row; proposed_student_id keeps its null default.
    return _candidate(candidate_id=f'cand.student.{cid}', kind='student', level='L1' if dev_name else 'L2',
                      label=name or dev_name or f'#{cid}', character_id=cid, dev_name=dev_name,
                      server_state='jp_only', source_row_id=cid, filled=filled, empty=empty, source=source)


def _key_missing(owner):
    field, label = KEY_FIELD
    return {'id': field, 'label': label, 'owner': owner}


def _equipment_key(row):
    """(icon name, inventory key) of an EquipmentExcel row; (None, None) when its icon has another shape.

    The key folds a tier blueprint piece into its tier the way the planner counts them
    (core.equipment_items.canonical_equipment_item_id); a series the planner does not know yet folds the same way.
    """
    icon = row.get('icon')
    if not isinstance(icon, str) or not icon.startswith(EQUIPMENT_ICON_FOLDER):
        return None, None
    name = icon[len(EQUIPMENT_ICON_FOLDER):]
    if not ICON_NAME.fullmatch(name):
        return None, None
    key = canonical_equipment_item_id(name)
    piece = TIER_PIECE.fullmatch(key)
    return name, piece.group(1) if piece else key


def _equipment_candidate(eid, row, source, key, others):
    """One equipment candidate; others are the (row id, icon name) of the other new rows of the same key.

    Equipment always waits for a person (L2): it enters the catalog through code (regen design section 5).
    """
    filled = [{'id': field, 'label': label, 'value': _text(row[field]), 'table': 'EquipmentExcel.json'}
              for field, label in EQUIPMENT_FIELDS if _present(row, field)]
    for other, name in others:
        field, label = PIECE_ROW if name.endswith('_Piece') else SAME_KEY_ROW
        filled.append({'id': field, 'label': label, 'value': f'#{other} · {name}', 'table': 'EquipmentExcel.json'})
    empty = ([] if key is not None else [_key_missing('source_missing')]) + _owners(ITEM_EMPTY)
    return _candidate(candidate_id=f'cand.item.equipment.{eid}', kind='item', level='L2',
                      label=key or f'장비 원본 행 #{eid}', item_key=key, category='equipment', source_row_id=eid,
                      filled=filled, empty=empty, source=source)


def _new_equipment(new, ids, source, catalog):
    """EQUIP-KEY plan 1 (CM 2026-11-24 17:30): one candidate per inventory key over the new EquipmentExcel rows.

    The candidate stands on the row whose icon is the key itself (else the lowest id) and lists the other rows of
    that key as fact lines; a key the catalog has already is no candidate. A row whose icon has another shape stays
    a candidate of its own without a key.
    """
    groups, keyless = {}, []
    for eid in ids:
        name, key = _equipment_key(new[eid])
        if key is None:
            keyless.append(eid)
        elif inventory_catalog.canonical_resource_key(key) not in catalog:
            groups.setdefault(key, []).append((eid, name))
    out = [_equipment_candidate(eid, new[eid], source, None, []) for eid in keyless]
    for key, rows in groups.items():
        anchor = next((eid for eid, name in rows if name == key), rows[0][0])
        out.append(_equipment_candidate(anchor, new[anchor], source, key,
                                        [(eid, name) for eid, name in rows if eid != anchor]))
    return out


def _gift_tags(row):
    names = row.get('tagNames')
    return ([{'id': 'tags', 'label': '선물 태그', 'value': _text(names), 'table': GIFT_KIND}]
            if isinstance(names, list) and names and all(isinstance(name, str) for name in names) else [])


def _gift_candidate(gid, row, source):
    """A new gift that no ItemExcel row keys (the table is missing on a side): L2."""
    empty = [_key_missing('source_missing')] + _owners(ITEM_EMPTY + GIFT_EMPTY)
    return _candidate(candidate_id=f'cand.item.present.{gid}', kind='item', level='L2', label=f'선물 원본 행 #{gid}',
                      category='present', source_row_id=gid, filled=_gift_tags(row), empty=empty, source=source)


def _icon_key(row):
    """The inventory key of an ItemExcel row (the last component of its icon path), or None."""
    icon = row.get('icon')
    if not isinstance(icon, str) or not icon.startswith(ICON_FOLDER):
        return None
    name = icon[len(ICON_FOLDER):]
    return name if ICON_NAME.fullmatch(name) else None


def _item_exclusion(row, key, catalog):
    """(audit reason, family) for one ItemExcel row; no reason means an I3 candidate of that family.

    Only the six Item_Icon_* families are proposed: equipment comes from EquipmentExcel (I2), elephs
    from students, and every other name lies outside today's catalog. production_step filters only
    when the column exists (design section 3).
    """
    if 'production_step' in row and row['production_step'] != 3:
        return 'not_released', None
    if key is None:
        return 'icon_shape_unknown', None
    if not key.startswith(ITEM_ICON):
        return next((reason for prefix, reason in OTHER_PREFIXES if key.startswith(prefix)), 'other_prefix'), None
    if key.startswith(ELEPH):
        return 'eleph', None
    family = item_family(key)
    if family is None:
        return 'untracked_item', None
    if inventory_catalog.canonical_resource_key(key) in catalog:
        return 'in_catalog', family
    return None, family


def _item_candidate(iid, row, key, family, source, names, gift, shared_key):
    """An I3 candidate; gift is the new gift-affinity row of the same id (I4: one candidate per item)."""
    name, filled, empty = _name_facts(row, names)
    filled += [{'id': field, 'label': label, 'value': _text(row[field]), 'table': ITEM_TABLE}
               for field, label in ITEM_FIELDS if _present(row, field)]
    empty += [{'id': field, 'label': label, 'owner': 'source_missing'}
              for field, label in ITEM_FIELDS if not _present(row, field)]
    if gift is not None:
        filled += _gift_tags(gift)
    empty += _owners(ITEM_EMPTY + (GIFT_EMPTY if family == 'present' else ()))
    # Two new rows cannot both become one catalog key, so a shared key waits for a person (L2).
    return _candidate(candidate_id=f'cand.item.{family}.{iid}', kind='item', level='L2' if shared_key else 'L1',
                      label=name or key, item_key=key, category=family, source_row_id=iid,
                      filled=filled, empty=empty, source=source)


def _gift_rows(document, version_id):
    if (not isinstance(document, dict) or document.get('schema') != GIFT_SCHEMA or document.get('server') != SERVER
            or document.get('versionId') != version_id):
        raise ClientDataStoreError('store_mixed_version', 'Gift source identity mismatch')
    section = document.get('b_favorItems')
    rows = section.get('rows') if isinstance(section, dict) else None
    if not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
        raise ClientDataStoreError('store_malformed_data', 'Gift rows must be a list of objects')
    return _index(rows)


def _single(names, pattern):
    hits = sorted(name for name in names if pattern.fullmatch(name))
    return hits[0] if len(hits) == 1 else None


def _new_gifts(store, to, gift_to, gift_state, reasons):
    """({gift id: row} new in the gift source, its source); empty when a side has no verified gift source."""
    pinned = store.lock['pins'][SERVER]['version_id']
    gift_from = store.extracts.get((SERVER, GIFT_KIND))
    gift_from_name = _single(gift_from['files'], GIFT_FILE) if gift_from else None
    gift_to_name = _single(gift_to.files, GIFT_FILE) if gift_to is not None else None
    if gift_from_name is None or gift_state == 'absent':
        reasons.append('gift_source_not_extracted')
        return {}, None
    if gift_to is None or gift_to_name is None:
        reasons.append('source_verification_unavailable')
        return {}, None
    try:
        old = _gift_rows(store.read_json_extract(SERVER, GIFT_KIND, gift_from_name), pinned)
        new = _gift_rows(gift_to.json(gift_to_name), to)
    except IdentityError:
        reasons.append('identity_invalid')
        return {}, None
    except ClientDataStoreError:
        reasons.append('source_verification_unavailable')
        return {}, None
    source = _source(to, GIFT_KIND, gift_to_name, gift_to.files[gift_to_name]['sha256'])
    return {gid: new[gid] for gid in sorted(set(new) - set(old))}, source


def _new_items(to, items, catalog, names, gifts, reasons, candidates):
    """I3 and I4 over ItemExcel: appends the candidates, returns (new-side rows by id, audit) or (None, None)."""
    (reader_from, reason_from), (reader_to, reason_to) = items
    if reader_from is None or reader_to is None:
        reasons.extend(reason for reason in (reason_from, reason_to) if reason is not None)
        return None, None
    try:
        old, new = _index(_rows(reader_from.json(ITEM_TABLE))), _index(_rows(reader_to.json(ITEM_TABLE)))
    except IdentityError:
        reasons.append('identity_invalid')
        return None, None
    except (ClientDataStoreError, OSError):
        reasons.append('source_verification_unavailable')
        return None, None
    source = _source(to, reader_to.kind, ITEM_TABLE, reader_to.files[ITEM_TABLE]['sha256'])
    verdicts = []
    # New item rows plus the new gifts the item table knows (normally the same ids).
    for iid in sorted((set(new) - set(old)) | (set(gifts) & set(new))):
        key = _icon_key(new[iid])
        verdicts.append((iid, key, *_item_exclusion(new[iid], key, catalog)))
    keys = Counter(key for _iid, key, reason, _family in verdicts if reason is None)
    audit = []
    for iid, key, reason, family in verdicts:
        if reason is None:
            candidates.append(_item_candidate(iid, new[iid], key, family, source, names, gifts.get(iid), keys[key] > 1))
        else:
            audit.append({'item_id': iid, 'key': key, 'reason': reason})
    excluded = {'counts': [{'reason': reason, 'count': sum(row['reason'] == reason for row in audit)}
                           for reason in ITEM_EXCLUDE_ORDER if any(row['reason'] == reason for row in audit)],
                'sample': audit[:SAMPLE]}
    return new, excluded


def _compute(store, to, refs, excel_to, gift_to, gift_state, items, catalog):
    """(rows, facts, reasons) for one comparison; ClientDataStoreError when a side cannot be verified.

    gift_state: 'absent' (no gift kind for the new version), 'unverified' (its provenance failed) or
    its provenance SHA-256 (then gift_to is the checked extract). items: _item_source of the pinned
    side and of the new side. catalog: today's inventory catalog keys.
    """
    reasons = []
    excel_from = store.extracts.get((SERVER, EXCEL_KIND))
    if excel_from is None:
        raise ClientDataStoreError('store_unpinned_extract', 'The pinned version has no table extract')

    def table_from(name):
        return _rows(store.read_json_extract(SERVER, EXCEL_KIND, name)) if name in excel_from['files'] else None

    def table_to(name):
        return _rows(excel_to.json(name)) if name in excel_to.files else None

    def source_to(name):
        row = excel_to.files.get(name)
        return _source(to, EXCEL_KIND, name, row['sha256'] if row else None)

    candidates, rule, excluded, removed = [], None, None, []
    names, name_reasons = _names(table_to(LOCALIZE_TABLE))
    reasons.extend(name_reasons)
    skills_from, chars_from = table_from('CharacterSkillListExcel.json'), table_from('CharacterExcel.json')
    skills_to, chars_to = table_to('CharacterSkillListExcel.json'), table_to('CharacterExcel.json')
    if None in (skills_from, chars_from, skills_to, chars_to):
        reasons.append('source_verification_unavailable')
    else:
        try:
            characters_from, characters_to = _index(chars_from), _index(chars_to)
        except IdentityError:
            reasons.append('identity_invalid')
        else:
            selected_from, _base = _students(skills_from, characters_from, True)
            missing, gap = _parity(selected_from, refs)
            use_s3 = True
            if missing:  # Q6 (CM 2026-11-23 02:30): back to S1 ~ S2 and say so
                use_s3 = False
                selected_from, _base = _students(skills_from, characters_from, False)
                missing, gap = _parity(selected_from, refs)
                if missing:
                    reasons.append('rule_parity_failed')
            selected_to, base_to = _students(skills_to, characters_to, use_s3)
            referenced = {number for numbers in refs.values() for number in numbers}
            source = source_to('CharacterExcel.json')
            for cid in sorted(selected_to - selected_from - referenced):
                candidates.append(_student_candidate(cid, characters_to[cid], source, names))
            # R-39: the pinned version's students the catalog never took, measured in the new tables like the new
            # students (one regeneration takes both). S1 ~ S3 on both sides, so an old student is inside selected_from
            # and never a new student as well, even under the S3 fallback. Its release evidence — a Japanese name — is
            # read in the new version, the one an approval binds to (so it survives the lock move): a row nameless on
            # the pin joins once the new version names it. Without a new version _old_only reads the pinned version.
            strict_from, _base = _students(skills_from, characters_from, True)
            for cid in old_students(characters_to, skills_to, refs, names):
                if cid in strict_from:
                    candidates.append(_student_candidate(cid, characters_to[cid], source, names))
            removed = sorted(selected_from - selected_to)
            audit = []
            for cid in sorted(set(characters_to) - set(characters_from) - referenced - selected_to):
                reason = _exclusion(characters_to[cid], cid in base_to, use_s3)
                dev = characters_to[cid].get('dev_name')
                audit.append({'character_id': cid, 'dev_name': dev if isinstance(dev, str) else None, 'reason': reason})
            excluded = {'counts': [{'reason': reason, 'count': sum(row['reason'] == reason for row in audit)}
                                   for reason in EXCLUDE_ORDER if any(row['reason'] == reason for row in audit)],
                        'sample': audit[:SAMPLE]}
            rule = {'filters': ['S1', 'S2', 'S3'] if use_s3 else ['S1', 'S2'], 's3_fallback': not use_s3,
                    'parity': {'catalog_students': len(refs), 'covered': len(refs) - len(missing),
                               'missing': missing[:SAMPLE], 'catalog_gap': gap}}
    equipment_from, equipment_to = table_from('EquipmentExcel.json'), table_to('EquipmentExcel.json')
    if equipment_from is None or equipment_to is None:
        reasons.append('source_verification_unavailable')
    else:
        try:
            old, new = _index(equipment_from), _index(equipment_to)
        except IdentityError:
            reasons.append('identity_invalid')
        else:
            candidates.extend(_new_equipment(new, sorted(set(new) - set(old)), source_to('EquipmentExcel.json'),
                                             catalog))
    gifts, gift_source = _new_gifts(store, to, gift_to, gift_state, reasons)
    item_rows, item_excluded = _new_items(to, items, catalog, names, gifts, reasons, candidates)
    for gid, row in gifts.items():
        if item_rows is None or gid not in item_rows:  # nothing keys this gift: it stands alone (L2)
            candidates.append(_gift_candidate(gid, row, gift_source))
    facts = {'rule': rule, 'excluded': excluded, 'removed': removed, 'item_excluded': item_excluded}
    return candidates, facts, sorted(set(reasons))


def _order(row):
    return (0 if row['kind'] == 'student' else 1, row['category'] or '', row['source_row_id'])


def _listing(rows, params, snapshot):
    kinds = set(params['kind_ids'])
    query = normalized(params['query']).casefold()

    def text(row):
        return ' '.join(str(value) for value in (row['candidate_id'], row['label'], row['dev_name'] or '',
                                                 row['category'] or '', row['item_key'] or ''))
    base = [row for row in rows if not query or query in normalized(text(row)).casefold()]
    categories = [{'id': kind, 'label': label, 'count': sum(row['kind'] == kind for row in base)} for kind, label in KINDS]
    picked = sorted((row for row in base if not kinds or row['kind'] in kinds), key=_order)
    scope = digest(['update.candidates', query, sorted(kinds)])
    offset = 0
    if params['cursor'] is not None:
        try:
            cursor = json.loads(base64.b64decode(params['cursor'].encode('ascii'), altchars=b'-_', validate=True))
            require(type(cursor) is dict and set(cursor) == {'snapshot', 'scope', 'offset'})
            require(type(cursor['offset']) is int and 0 <= cursor['offset'])
            if cursor['snapshot'] != snapshot or cursor['scope'] != scope:
                raise ReadError('StaleSnapshot', '자료나 검색 조건이 바뀌었습니다. 처음부터 다시 읽어 주세요.')
            require(cursor['offset'] <= len(picked))
            offset = cursor['offset']
        except ReadError:
            raise
        except (ValueError, UnicodeError, TypeError):
            raise ReadError('Validation', '목록 이어읽기 값이 올바르지 않습니다.') from None
    end = offset + params['limit']
    following = None if end >= len(picked) else base64.urlsafe_b64encode(json.dumps(
        {'snapshot': snapshot, 'scope': scope, 'offset': end}, separators=(',', ':')).encode()).decode()
    return picked[offset:end], len(picked), following, categories


def _empty(ctx, started, base, reasons, snapshot, params):
    if params['snapshot_id'] is not None and params['snapshot_id'] != snapshot:
        raise ReadError('StaleSnapshot', '자료가 바뀌었습니다. 처음부터 다시 읽어 주세요.')
    rows, total, following, categories = _listing([], params, snapshot)
    data = dict(base, to=None, counts=None, rule=None, excluded=None, removed=None, item_source=None,
                item_excluded=None, candidates=rows, next_cursor=following, total=total, categories=categories,
                checked_at=ctx.stamp(), duration_ms=ctx.elapsed_ms(started))
    return _page(data, reasons, snapshot)


def _old_rows(store, refs, version_id):
    """Candidate rows of the pinned version's old students (R-39), measured in its lock-verified tables."""
    excel = store.extracts.get((SERVER, EXCEL_KIND))
    if excel is None or not {'CharacterExcel.json', 'CharacterSkillListExcel.json'} <= set(excel['files']):
        raise ClientDataStoreError('store_unpinned_extract', 'The pinned version has no student tables')
    characters = _index(_rows(store.read_json_extract(SERVER, EXCEL_KIND, 'CharacterExcel.json')))
    skills = _rows(store.read_json_extract(SERVER, EXCEL_KIND, 'CharacterSkillListExcel.json'))
    localize = (_rows(store.read_json_extract(SERVER, EXCEL_KIND, LOCALIZE_TABLE))
                if LOCALIZE_TABLE in excel['files'] else None)
    names, _name_reasons = _names(localize)
    source = _source(version_id, EXCEL_KIND, 'CharacterExcel.json', excel['files']['CharacterExcel.json'])
    return [_student_candidate(cid, characters[cid], source, names)
            for cid in old_students(characters, skills, refs, names)]


def _old_only(ctx, started, store, refs, base, snapshot, params):
    """No new version loaded (R-39): the pinned version's old students are the only candidates, measured in the pinned
    (lock-verified) tables, with reason catalog_gap_only next to no_new_version. Without any, the empty page as before.
    The rows are cached by the listing snapshot (lock, refs, versions, rule) like _compute's; a failed read is not."""
    key = ('old_students', snapshot)
    rows_all = _CACHE.get(key)
    if rows_all is None:
        try:
            rows_all = _old_rows(store, refs, base['from']['version_id'])
        except (ClientDataStoreError, IdentityError, OSError):
            rows_all = []  # the old students cannot be read: the page says no_new_version only, as before
        else:
            if len(_CACHE) >= _CACHE_SIZE:
                _CACHE.clear()
            _CACHE[key] = rows_all
    if not rows_all:
        return _empty(ctx, started, base, ['no_new_version'], snapshot, params)
    if params['snapshot_id'] is not None and params['snapshot_id'] != snapshot:
        raise ReadError('StaleSnapshot', '자료가 바뀌었습니다. 처음부터 다시 읽어 주세요.')
    rows, total, following, categories = _listing(deepcopy(rows_all), params, snapshot)
    # catalog_gap_only says this page's rows are old students, so it stands beside rows only (detect-v1 R-39: total >= 1,
    # CF 2026-11-25 21:59). A kind filter or a query that keeps none gives the plain no_new_version page; the categories
    # still count the old students the query keeps.
    reasons = ['catalog_gap_only', 'no_new_version'] if total else ['no_new_version']
    data = dict(base, to=None, counts=None, rule=None, excluded=None, removed=None, item_source=None,
                item_excluded=None, candidates=rows, next_cursor=following, total=total, categories=categories,
                checked_at=ctx.stamp(), duration_ms=ctx.elapsed_ms(started))
    return _page(data, reasons, snapshot)


def _item_identity(reader, reason):
    return reason if reader is None else [reader.kind, reader.verification, reader.provenance_sha256]


def _item_side(reader):
    return None if reader is None else {'kind': reader.kind, 'verification': reader.verification}


def candidates(ctx, params):
    started = ctx.monotonic()
    opened = ctx.open_store()
    if opened is None:
        return _page(None, ['lock_unavailable'], None)
    store, lock_sha = opened
    if not store.root.is_dir():
        return _page(None, ['store_disconnected'], None)
    loaded_refs = _load_refs(ctx.root)
    if loaded_refs is None:
        return _page(None, ['catalog_unavailable'], None)
    refs, refs_sha = loaded_refs
    try:
        listing = store.versions()['versions']
    except (ClientDataStoreError, OSError):
        return _page(None, ['source_verification_unavailable'], None)
    pin = store.lock['pins'][SERVER]
    pinned = pin['version_id']
    unpinned = [row for row in listing if row['server'] == SERVER and not row['pinned']]
    # T2 (MMC self-rehearsal 11-24, CM 17:30): a registered version below the pinned client version is no new version,
    # so it is neither listed nor compared (no_new_version when it is named).
    loaded = [row for row in unpinned if not_older(row['client_version'], pin['client_version'])
              and _has_kind(store.root, row['version_id'], EXCEL_KIND)]
    base = {'server': SERVER, 'from': {'version_id': pinned, 'verification': 'lock'},
            'versions': [{'version_id': row['version_id'], 'client_version': row['client_version']} for row in loaded]}
    listing_snapshot = digest({'method': 'update.candidates.get', 'lock': lock_sha, 'refs': refs_sha,
                               'versions': base['versions'], 'rule': RULE_VERSION})
    to = params['to_version_id']
    if to is not None:
        if not any(row['version_id'] == to for row in unpinned):
            raise ReadError('NotFound', '저장소에 그 JP 버전이 없거나 이미 고정된 버전입니다.')
        if not any(row['version_id'] == to for row in loaded):
            return _empty(ctx, started, base, ['no_new_version'], listing_snapshot, params)
    elif not loaded:
        return _old_only(ctx, started, store, refs, base, listing_snapshot, params)
    elif len(loaded) > 1:
        return _empty(ctx, started, base, ['candidate_versions_ambiguous'], listing_snapshot, params)
    else:
        to = loaded[0]['version_id']
    try:
        manifest, manifest_sha = store._manifest(SERVER, to)
        manifest_files = _manifest_hashes(manifest)
        excel_to = UnpinnedExtract(store.root, to, EXCEL_KIND, manifest_files)
    except (ClientDataStoreError, OSError):
        return _page(None, ['source_verification_unavailable'], None)
    gift_to, gift_state = None, 'absent'
    if _has_kind(store.root, to, GIFT_KIND):
        try:
            gift_to = UnpinnedExtract(store.root, to, GIFT_KIND, manifest_files)
        except (ClientDataStoreError, OSError):
            gift_state = 'unverified'
        else:
            gift_state = gift_to.provenance_sha256
    pinned_kinds = sorted((pair for pair in store.extracts if pair[0] == SERVER and EXCEL_FAMILY.fullmatch(pair[1])),
                          key=lambda pair: (pair[1] != EXCEL_KIND, pair[1]))
    locked = [LockedExtract(store, kind) for _server, kind in pinned_kinds]
    items = (_item_source(store.root, pinned, locked, store.lock['pins'][SERVER]['files']),
             _item_source(store.root, to, [excel_to], manifest_files))
    catalog = frozenset(row['resource_key'] for row in inventory_catalog.catalog_payload())
    snapshot = digest({'method': 'update.candidates.get', 'lock': lock_sha, 'refs': refs_sha, 'to': to,
                       'manifest': manifest_sha, 'excel': excel_to.provenance_sha256, 'gift': gift_state,
                       'items': [_item_identity(*side) for side in items],
                       'catalog': inventory_catalog.CATALOG_REVISION, 'rule': RULE_VERSION})
    if params['snapshot_id'] is not None and params['snapshot_id'] != snapshot:
        raise ReadError('StaleSnapshot', '자료가 바뀌었습니다. 처음부터 다시 읽어 주세요.')
    cached = _CACHE.get(snapshot)
    if cached is None:
        try:
            cached = _compute(store, to, refs, excel_to, gift_to, gift_state, items, catalog)
        except (ClientDataStoreError, OSError):
            return _page(None, ['source_verification_unavailable'], None)
        if len(_CACHE) >= _CACHE_SIZE:
            _CACHE.clear()
        _CACHE[snapshot] = cached
    rows_all, facts, reasons = deepcopy(cached)  # callers may trim the response; the cache stays whole
    rows, total, following, categories = _listing(rows_all, params, snapshot)
    def total_of(audit):
        return sum(entry['count'] for entry in audit['counts']) if audit else 0
    counts = {'students': sum(row['kind'] == 'student' for row in rows_all),
              'items': sum(row['kind'] == 'item' for row in rows_all),
              'excluded': total_of(facts['excluded']), 'item_excluded': total_of(facts['item_excluded']),
              'removed': len(facts['removed'])}
    data = dict(base, to={'version_id': to, 'verification': 'store_internal'}, counts=counts, rule=facts['rule'],
                excluded=facts['excluded'], removed=facts['removed'][:SAMPLE],
                item_source={'from': _item_side(items[0][0]), 'to': _item_side(items[1][0])},
                item_excluded=facts['item_excluded'], candidates=rows, next_cursor=following, total=total,
                categories=categories, checked_at=ctx.stamp(), duration_ms=ctx.elapsed_ms(started))
    return _page(data, reasons, snapshot)


# --- request handling ------------------------------------------------------------------------

def validate(method, params):
    require(type(params) is dict)
    if method == 'update.detect':
        require(set(params) == DETECT_KEYS and params['mode'] in ('quick', 'full'))
        return
    require(set(params) == CANDIDATE_KEYS)
    to = params['to_version_id']
    require(to is None or (type(to) is str and VERSION_ID.fullmatch(to) is not None and not to.endswith('.')))
    kinds = params['kind_ids']
    require(type(kinds) is list and all(type(kind) is str for kind in kinds) and len(set(kinds)) == len(kinds)
            and set(kinds) <= {kind for kind, _label in KINDS})
    require(type(params['query']) is str and len(params['query']) <= 200)
    cursor = params['cursor']
    require(cursor is None or (type(cursor) is str and 0 < len(cursor) <= 2048))
    require(type(params['limit']) is int and 1 <= params['limit'] <= 200)
    snapshot = params['snapshot_id']
    require(snapshot is None or (type(snapshot) is str and SHA.fullmatch(snapshot) is not None))
    require(cursor is None or snapshot is not None, '이어읽기에는 snapshot_id가 필요합니다.')


HANDLERS = {'update.detect': detect, 'update.candidates.get': candidates}


def dispatch(request, *, root, lock_path=None, store_root=None, environ=None, clock=None, monotonic=None):
    try:
        require(type(request) is dict and set(request) == {'version', 'method', 'params'})
        require(type(request['version']) is int and request['version'] == 1)
        require(type(request['method']) is str and request['method'].startswith(PREFIX))
        method = request['method'][len(PREFIX):]
        if method not in METHODS:
            raise ReadError('NotFound', '읽기 기능을 찾을 수 없습니다.')
        validate(method, request['params'])
        context = Context(root, lock_path, store_root, environ, clock, monotonic)
        return {'version': 1, 'ok': True, 'result': HANDLERS[method](context, request['params'])}
    except ReadError as error:
        return {'version': 1, 'ok': False, 'error': {'type': error.kind, 'message': error.message}}
    except Exception:
        return {'version': 1, 'ok': False, 'error': {'type': 'Internal', 'message': NOT_PROCESSED}}
