"""MMC D1a (item keys D1a3): JP update detection and addition candidates (tools/metadata_manager_detect.py).

Every test builds a synthetic lock, store and JP install in its own temporary folder and passes the
paths explicitly (lock_path, store_root, environ). The real install folder, the shared store, the
live lock and the user folder are never touched, and nothing here starts a process.
"""
from __future__ import annotations

import builtins
from collections import Counter
from datetime import datetime, timezone
import getpass
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools import metadata_manager_detect as detect
from tools.client_data_store_tools._common import xxh64

PIN_VERSION, NEW_VERSION = '1.73.0', '1.74.0'
FIXED = datetime(2026, 12, 6, 1, 2, 3, tzinfo=timezone.utc)
CLIENT = {
    'GameAssembly.dll': b'SYNTHETIC-NOT-A-CLIENT dll 1.73\n',
    'global-metadata.dat': b'SYNTHETIC-NOT-METADATA 1.73\n',
    'ExcelDB.db': b'SYNTHETIC-NOT-A-DB excel 1.73\n',
    'Excel.zip': b'SYNTHETIC-NOT-A-ZIP 1.73\n',
    'LevelSkillDataDBSchema.db': b'SYNTHETIC level skill 1.73\n',
    'LogicEffectDataDBSchema.db': b'SYNTHETIC logic effect 1.73\n',
}
REFS = {'aru': [10001], 'mutsuki': [10002], 'hoshino_battle': [10098, 10099]}


def equipment_row(eid, name, *, tier=11, level=70):
    # EquipmentExcel.icon (XB 2026-11-23 23:12): an extensionless asset path, as the extract writes it.
    return {'id': eid, 'equipment_category': 2, 'tier_init': tier, 'max_level': level,
            'icon': None if name is None else 'UIs/01_Common/02_Equipment/Equipment_Icon_' + name}


EQUIPMENT_FROM = [equipment_row(1, 'Hat_Tier1', tier=1, level=10), equipment_row(2, 'Hat_Tier2', tier=2, level=20)]
# G5H EQUIP-KEY plan 1: the new tier's blueprint piece folds into the tier key, so the two rows are one candidate.
EQUIPMENT_TO = EQUIPMENT_FROM + [equipment_row(3, 'Hat_Tier11'), equipment_row(4, 'Hat_Tier11_Piece', level=1)]
EQUIPMENT_KEY = 'Equipment_Icon_Hat_Tier11'
# Synthetic LocalizeEtcExcel rows (key -> name_jp, R-MMC-D1-FIELDS 2); 7002 belongs to no candidate.
NAME_JP = '合成テスト生徒'
GIFT_NAME_JP = '合成ギフト'
LOCALIZE_TO = [{'key': 7001, 'name_jp': NAME_JP}, {'key': 7002, 'name_jp': '合成NPC'},
               {'key': 7003, 'name_jp': GIFT_NAME_JP}]
# R-26-REGISTER: the pinned build's ItemExcel was registered in its own kind and left out of the lock.
ITEM_KIND = 'exceldb-json.r26.r1'


def item(iid, name, *, step=3, local=0, rarity=0, category=0, folder='UIs/01_Common/03_NonEquipment/'):
    # Column names as the extract writes them (snake_case of MX.Data.Excel.ItemExcel); the icon value has the
    # shape XB confirmed (R-MMC-D1-FIELDS 3): an extensionless asset path in one UI folder.
    return {'id': iid, 'rarity': rarity, 'production_step': step, 'localize_etc_id': local, 'item_category': category,
            'icon': None if name is None else folder + name}


ITEMS_FROM = [item(1, 'Item_Icon_CraftItem_0'), item(10, 'Item_Icon_ExpItem_0', category=1),
              item(5000, 'Item_Icon_Favor_Synthetic_0', category=4),
              item(5001, 'Item_Icon_Favor_Synthetic_1', category=4)]
# One new row per I3 outcome: two candidates, then one row for every audit reason.
ITEMS_NEW = [
    item(5002, 'Item_Icon_Favor_Synthetic_2', category=4, rarity=2, local=7003),  # present, the new gift too
    item(6001, 'Item_Icon_SkillBook_Synthetic_0', category=3, rarity=1),  # tech_notes, no Japanese name
    item(6002, 'Item_Icon_ExpItem_0', category=1),  # in_catalog
    item(6003, 'Event_Synthetic_Chocolate'), item(6004, 'Collectible_Icon_Synthetic'),
    item(6005, 'Equipment_Icon_Selection_Tier11_Piece'), item(6006, 'Material_Synthetic_0'),
    item(6007, 'Sticker_Synthetic_0'), item(6008, 'Item_Icon_SecretStone_Synthetic'),
    item(6009, 'Item_Icon_Event_Point_Synthetic'), item(6010, None),
    item(6011, 'Item_Icon_Material_Synthetic_0', step=2),
]
ITEMS_TO = ITEMS_FROM + ITEMS_NEW


def sha(data):
    return hashlib.sha256(data).hexdigest()


def dump(value):
    return (json.dumps(value, ensure_ascii=False, indent=2) + '\n').encode('utf-8')


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return data


def bundle(name, crc='0a1b2c3d'):
    return f'{xxh64(name.lower())}_{crc}'


def client_path(root, name, crc='0a1b2c3d'):
    if name == 'GameAssembly.dll':
        return root / 'GameAssembly.dll'
    if name == 'global-metadata.dat':
        return root / 'BlueArchive_Data' / 'il2cpp_data' / 'Metadata' / 'global-metadata.dat'
    return root / 'BlueArchive_Data' / 'StreamingAssets' / 'TableBundles' / bundle(name, crc)


def character(cid, dev, *, playable=True, npc=False, step=3, dummy=False, visible=True, **extra):
    # Every real row carries both S3 flags as bool (R-MMC-D1-FIELDS 1).
    return {'id': cid, 'dev_name': dev, 'is_playable_character': playable, 'is_npc': npc,
            'production_step': step, 'is_dummy': dummy, 'collection_visible': visible, **extra}


def skill(cid, form=0, weapon=0, gear=0):
    return {'character_skill_list_group_id': cid, 'form_index': form,
            'minimum_grade_character_weapon': weapon, 'minimum_tier_character_gear': gear}


def tables_from():
    characters = [character(10001, 'Aru_default', school='Gehenna'), character(10002, 'Mutsuki_default'),
                  character(10003, 'Later_default', step=2), character(10098, 'Hoshino_Battle'),
                  character(10099, 'Hoshino_Battle_Form'), character(9001, 'NPC_Guide', npc=True),
                  character(19001, 'dummy_Striker1', dummy=True), character(500001, 'Enemy_A', playable=False)]
    skills = [skill(10001), skill(10001, weapon=1), skill(10002), skill(10003), skill(10098), skill(10098, form=1),
              skill(9001), skill(19001), skill(500001)]
    return characters, skills


def tables_to():
    characters, skills = tables_from()
    characters = [dict(row) for row in characters]
    for row in characters:
        if row['id'] == 10003:
            row['production_step'] = 3  # released in the new version
        if row['id'] == 10002:
            row['production_step'] = 0  # no longer a student in the new version
    characters += [
        character(20063, 'CH0350', school='Trinity', default_star_grade=3, bullet_type='Explosion',
                  armor_type='LightArmor', tactic_role='DamageDealer', weapon_type='SR', squad_type='Main',
                  tactic_range='Back', equipment_slot=['Hat', 'Hairpin', 'Watch'], release_date='2026-12-09',
                  localize_etc_id=7001),
        character(20064, 'NPC_New', npc=True, localize_etc_id=7002), character(20065, 'CH0351', step=2),
        character(8540199, 'CH0350_854Event', dummy=True), character(20066, 'CH0350_Form'),
        character(600001, 'Enemy_B', playable=False), character(20067, 'CH0350_FixedEchelon', visible=False)]
    skills = skills + [skill(20063), skill(20064), skill(20065), skill(8540199), skill(20066, form=1), skill(600001),
                       skill(20067)]
    return characters, skills


def gift_doc(version_id, ids):
    rows = [{'id': gid, 'tags': [1], 'tagNames': ['BoxGift'], 'rowSha': sha(str(gid).encode())} for gid in ids]
    return {'schema': detect.GIFT_SCHEMA, 'server': 'jp', 'versionId': version_id,
            'b_favorItems': {'rows': rows, 'rowCount': len(rows)}}


class Sandbox:
    """A synthetic repo (refs + lock), store and JP install under one temporary folder."""

    def __init__(self, test, *, client_root=True, items=True):
        temporary = tempfile.TemporaryDirectory(prefix='mmd-')
        test.addCleanup(temporary.cleanup)
        self.base = Path(temporary.name)
        self.repo, self.store, self.install = self.base / 'repo', self.base / 'store', self.base / 'install'
        self.lock = self.repo / 'ba-data.lock'
        write(self.store / 'README.md', b'SYNTHETIC ONLY\n')
        write(self.repo / detect.REFS, dump({'schemaVersion': 1, 'provenance': {}, 'students': REFS}))
        for name, data in CLIENT.items():
            write(client_path(self.install, name), data)
        write(self.install / 'game-launcher-config.json', dump({'version': PIN_VERSION}))
        self.pin = f'jp-{PIN_VERSION}-{sha(CLIENT["GameAssembly.dll"])[:8]}'
        self.pin_files = {name: sha(data) for name, data in CLIENT.items()}
        self.register(self.pin, PIN_VERSION, CLIENT, client_root=client_root)
        characters, skills = tables_from()
        self.records = [
            self.extract(self.pin, 'exceldb-json', {
                'CharacterExcel.json': dump({'data_list': characters}),
                'CharacterSkillListExcel.json': dump({'data_list': skills}),
                'EquipmentExcel.json': dump({'data_list': EQUIPMENT_FROM})}, self.pin_files),
            self.extract(self.pin, 'gift-affinity', {
                f'gift-affinity-jp-{PIN_VERSION}.json': dump(gift_doc(self.pin, [5000, 5001]))}, self.pin_files)]
        if items:  # registered beside the pinned kinds but never written into the lock
            self.extract(self.pin, ITEM_KIND, {'ItemExcel.json': dump({'data_list': ITEMS_FROM})}, self.pin_files)
        self.write_lock()

    def register(self, version_id, client_version, files, *, client_root=True):
        manifest = {'schema': 'ba-client-data.client-manifest.v1', 'server': 'jp', 'version_id': version_id,
                    'client_version': client_version, 'bundle_revision': None,
                    'registered_utc': '2026-12-06T00:00:00+00:00',
                    'files': {name: {'sha256': sha(data), 'size': len(data),
                                     'installed_path': str(client_path(self.install, name))}
                              for name, data in files.items()},
                    'note': '', 'archive': []}
        if client_root:
            manifest['client_root'] = str(self.install)
        write(self.store / 'clients' / 'jp' / version_id / 'manifest.json', dump(manifest))
        return {name: sha(data) for name, data in files.items()}

    def extract(self, version_id, kind, files, manifest_files, *, provenance_files=None):
        directory = self.store / 'extracts' / 'jp' / version_id / kind
        rows = [{'path': name, 'sha256': sha(data), 'size': len(data)} for name, data in files.items()]
        for name, data in files.items():
            write(directory / name, data)
        provenance = {'schema': 'ba-client-data.extract-provenance.v1', 'server': 'jp', 'version_id': version_id,
                      'kind': kind, 'client_manifest_files': manifest_files,
                      'hash_claims': [{'matches_client_manifest': True}], 'files': provenance_files or rows}
        raw = write(directory / 'provenance.json', dump(provenance))
        return {'server': 'jp', 'version_id': version_id, 'kind': kind, 'path': f'extracts/jp/{version_id}/{kind}',
                'provenance_sha256': sha(raw), 'files': {name: sha(data) for name, data in files.items()}}

    def write_lock(self, pin_files=None):
        lock = {'schema': 'ba-client-data.lock.v1', 'consumer': 'v7', 'store_root': str(self.store),
                'written_utc': '2026-12-06T00:00:00+00:00',
                'pins': {'jp': {'version_id': self.pin, 'client_version': PIN_VERSION, 'bundle_revision': None,
                                'files': pin_files or self.pin_files}},
                'extracts': self.records}
        write(self.lock, dump(lock))

    def new_version(self, client_version=NEW_VERSION, *, characters=None, skills=None, gifts=True, items=ITEMS_TO,
                    item_kind='exceldb-json', localize=LOCALIZE_TO, dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.74\n',
                    equipment=None):
        files = dict(CLIENT, **{'GameAssembly.dll': dll})
        version_id = f'jp-{client_version}-{sha(dll)[:8]}'
        manifest_files = self.register(version_id, client_version, files)
        new_characters, new_skills = tables_to()
        tables = {'CharacterExcel.json': dump({'data_list': characters if characters is not None else new_characters}),
                  'CharacterSkillListExcel.json': dump({'data_list': skills if skills is not None else new_skills}),
                  'EquipmentExcel.json': dump({'data_list': EQUIPMENT_TO if equipment is None else equipment})}
        if localize is not None:
            tables[detect.LOCALIZE_TABLE] = dump({'data_list': localize})
        if items is not None and item_kind == 'exceldb-json':
            tables['ItemExcel.json'] = dump({'data_list': items})
        self.extract(version_id, 'exceldb-json', tables, manifest_files)
        if items is not None and item_kind != 'exceldb-json':
            self.extract(version_id, item_kind, {'ItemExcel.json': dump({'data_list': items})}, manifest_files)
        if gifts:
            self.extract(version_id, 'gift-affinity', {
                f'gift-affinity-jp-{client_version}.json': dump(gift_doc(version_id, [5000, 5001, 5002]))},
                manifest_files)
        return version_id

    def call(self, method, params, *, environ=None, monotonic=None, store_root=None, lock_path=None, root=None):
        return detect.dispatch({'version': 1, 'method': 'metadata.manager.' + method, 'params': params},
                               root=root or self.repo, lock_path=lock_path or self.lock,
                               store_root=store_root or self.store, environ={} if environ is None else environ,
                               clock=lambda: FIXED, monotonic=monotonic)

    def fingerprint(self):
        return {str(path.relative_to(self.base)): (sha(path.read_bytes()) if path.is_file() else None)
                for path in sorted(self.base.rglob('*'))}


def candidate_params(**changes):
    params = {'to_version_id': None, 'kind_ids': [], 'query': '', 'cursor': None, 'limit': 50, 'snapshot_id': None}
    params.update(changes)
    return params


class Steps:
    """A fake monotonic clock: returns the given values in order, then repeats the last one."""

    def __init__(self, *values):
        self.values, self.last = list(values), 0.0

    def __call__(self):
        if self.values:
            self.last = self.values.pop(0)
        return self.last


class DetectTests(unittest.TestCase):
    def setUp(self):
        detect._CACHE.clear()
        self.box = Sandbox(self)

    def result(self, mode='quick', **kwargs):
        response = self.box.call('update.detect', {'mode': mode}, **kwargs)
        self.assertTrue(response['ok'], response)
        return response['result']

    def states(self, page):
        return {row['name']: row['state'] for row in page['data']['files']}

    def test_quick_without_difference_is_unconfirmed_and_hashes_nothing(self):
        with patch.object(detect, '_hash_file', side_effect=AssertionError('quick must not hash')):
            page = self.result('quick')
        self.assertEqual(page['availability'], 'available')
        data = page['data']
        self.assertEqual((data['verdict'], data['mode'], data['root_source']), ('unconfirmed', 'quick', 'store_manifest'))
        self.assertEqual(set(self.states(page).values()), {'not_hashed'})
        self.assertEqual([row['name'] for row in data['files']], list(detect.FILE_NAMES))
        self.assertEqual(data['installed'], {'client_version': PIN_VERSION, 'version_id': None, 'registered': None})
        self.assertEqual(data['pinned'], {'version_id': self.box.pin, 'client_version': PIN_VERSION})
        self.assertEqual(data['checked_at'], '2026-12-06T01:02:03Z')

    def test_full_same_reports_version_id_registration_and_time(self):
        page = self.result('full', monotonic=Steps(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2.41))
        data = page['data']
        self.assertEqual(data['verdict'], 'same')
        self.assertEqual(set(self.states(page).values()), {'same'})
        self.assertEqual(data['installed'], {'client_version': PIN_VERSION, 'version_id': self.box.pin, 'registered': True})
        self.assertEqual(data['duration_ms'], 2410)
        sizes = {row['name']: (row['size'], row['pinned_size']) for row in data['files']}
        self.assertEqual(sizes['ExcelDB.db'], (len(CLIENT['ExcelDB.db']),) * 2)

    def test_version_string_change_is_updated_in_quick(self):
        write(self.box.install / 'game-launcher-config.json', dump({'version': NEW_VERSION}))
        data = self.result('quick')['data']
        self.assertEqual((data['verdict'], data['installed']['client_version']), ('updated', NEW_VERSION))

    def test_same_size_content_change_needs_full(self):
        path = client_path(self.box.install, 'ExcelDB.db')
        path.write_bytes(CLIENT['ExcelDB.db'].replace(b'excel', b'EXCEL'))
        self.assertEqual(self.result('quick')['data']['verdict'], 'unconfirmed')
        page = self.result('full')
        self.assertEqual(page['data']['verdict'], 'updated')
        self.assertEqual(self.states(page)['ExcelDB.db'], 'changed')
        self.assertEqual(self.states(page)['Excel.zip'], 'same')

    def test_size_or_bundle_name_change_is_updated_in_quick(self):
        client_path(self.box.install, 'Excel.zip').write_bytes(b'longer synthetic zip contents\n')
        page = self.result('quick')
        self.assertEqual((page['data']['verdict'], self.states(page)['Excel.zip']), ('updated', 'changed'))
        client_path(self.box.install, 'Excel.zip').write_bytes(CLIENT['Excel.zip'])
        client_path(self.box.install, 'ExcelDB.db').rename(client_path(self.box.install, 'ExcelDB.db', 'ffffffff'))
        page = self.result('quick')
        self.assertEqual((page['data']['verdict'], self.states(page)['ExcelDB.db']), ('updated', 'changed'))

    def test_missing_and_ambiguous_table_bundles(self):
        client_path(self.box.install, 'Excel.zip').rename(self.box.install / 'moved-away.zip')
        write(client_path(self.box.install, 'ExcelDB.db', '99999999'), b'second candidate\n')
        page = self.result('quick')
        self.assertEqual(page['data']['verdict'], 'updated')
        self.assertEqual((self.states(page)['Excel.zip'], self.states(page)['ExcelDB.db']), ('missing', 'ambiguous'))

    def test_install_root_from_environment_and_no_install(self):
        data = self.result('quick', environ={detect.ROOT_ENV: str(self.box.install)})['data']
        self.assertEqual((data['root_source'], data['verdict']), ('env', 'unconfirmed'))
        page = self.result('quick', environ={detect.ROOT_ENV: str(self.box.base / 'not-installed')})
        self.assertEqual((page['availability'], page['data']['verdict'], page['data']['files']), ('available', 'no_install', []))
        page = self.result('quick', environ={detect.ROOT_ENV: 'relative\\folder'})
        self.assertEqual((page['data']['root_source'], page['data']['verdict']), ('env', 'no_install'))
        self.assertEqual(page['unavailable_reasons'], ['install_root_unknown'])

    def test_unknown_root_without_client_root(self):
        box = Sandbox(self, client_root=False)
        page = box.call('update.detect', {'mode': 'quick'})['result']
        self.assertEqual((page['availability'], page['data']['verdict'], page['data']['root_source']),
                         ('partial', 'no_install', 'none'))
        self.assertEqual(page['unavailable_reasons'], ['install_root_unknown'])

    def test_missing_game_assembly_is_no_install(self):
        client_path(self.box.install, 'GameAssembly.dll').rename(self.box.install / 'elsewhere.bin')
        data = self.result('full')['data']
        self.assertEqual(data['verdict'], 'no_install')
        self.assertEqual({row['name']: row['state'] for row in data['files']}['GameAssembly.dll'], 'missing')

    def test_lock_missing_or_store_disconnected(self):
        page = self.box.call('update.detect', {'mode': 'quick'}, lock_path=self.box.base / 'missing.lock')['result']
        self.assertEqual((page['availability'], page['data'], page['unavailable_reasons']),
                         ('unavailable', None, ['lock_unavailable']))
        page = self.box.call('update.detect', {'mode': 'quick'}, store_root=self.box.base / 'no-store',
                             environ={detect.ROOT_ENV: str(self.box.install)})['result']
        self.assertEqual((page['availability'], page['data']['verdict']), ('partial', 'unconfirmed'))
        self.assertEqual(page['unavailable_reasons'], ['store_disconnected'])
        self.assertTrue(all(row['pinned_size'] is None for row in page['data']['files']))

    def test_incomplete_pin_and_pinned_manifest_mismatch(self):
        files = dict(self.box.pin_files)
        files.pop('LogicEffectDataDBSchema.db')
        self.box.write_lock(pin_files=files)
        page = self.result('quick')
        # The manifest may list more files than the pin; only the pinned names must match it.
        self.assertEqual(page['unavailable_reasons'], ['pin_files_incomplete'])
        self.assertEqual(self.states(page)['LogicEffectDataDBSchema.db'], 'not_hashed')
        self.box.write_lock(pin_files=dict(self.box.pin_files, **{'Excel.zip': 'f' * 64}))
        page = self.result('quick')
        self.assertEqual((page['unavailable_reasons'], page['data']['root_source']),
                         (['install_root_unknown', 'pinned_manifest_unavailable'], 'none'))

    def test_hash_time_limit_keeps_the_dll_and_stays_unconfirmed(self):
        page = self.result('full', monotonic=Steps(0, 1, 1, 500))
        self.assertEqual(page['availability'], 'partial')
        self.assertEqual(page['unavailable_reasons'], ['hash_time_limit'])
        states = self.states(page)
        self.assertEqual(states['GameAssembly.dll'], 'same')
        self.assertEqual({states[name] for name in detect.FILE_NAMES[1:]}, {'not_hashed'})
        self.assertEqual((page['data']['verdict'], page['data']['installed']['version_id']), ('unconfirmed', self.box.pin))

    def test_read_failure_is_reported_without_a_path(self):
        with patch.object(detect, '_hash_file', side_effect=PermissionError(str(self.box.install))):
            page = self.result('full')
        self.assertEqual((page['data']['verdict'], page['unavailable_reasons']), ('unconfirmed', ['install_read_failed']))
        self.assertNotIn(str(self.box.base), json.dumps(page, ensure_ascii=False))

    def test_concurrent_full_is_busy(self):
        self.assertTrue(detect._HASH_LOCK.acquire(blocking=False))
        try:
            response = self.box.call('update.detect', {'mode': 'full'})
            self.assertEqual(response['error']['type'], 'Busy')
            self.assertTrue(self.box.call('update.detect', {'mode': 'quick'})['ok'])
        finally:
            detect._HASH_LOCK.release()

    def test_snapshot_ignores_time(self):
        first = self.result('quick')
        later = self.box.call('update.detect', {'mode': 'quick'}, monotonic=Steps(5, 9))['result']
        self.assertEqual(first['snapshot_id'], later['snapshot_id'])
        self.assertNotEqual(first['snapshot_id'], self.result('full')['snapshot_id'])

    def test_full_names_the_registration_whose_six_hashes_are_the_install(self):
        # R-49 (CM 11-27 02:55 · 08:02): the launcher updated the client, the version was registered, then the game
        # downloaded new data and the version was registered again under a label. Full names the one the install is.
        dll = b'SYNTHETIC-NOT-A-CLIENT dll 1.75\n'
        client_only = dict(CLIENT, **{'GameAssembly.dll': dll})
        downloaded = dict(client_only, **{'ExcelDB.db': b'SYNTHETIC-NOT-A-DB excel 1.75\n'})
        before, after = f'jp-1.75.0-{sha(dll)[:8]}', f'jp-1.75.0.data.0416bd13-{sha(dll)[:8]}'
        self.box.register(before, '1.75.0', client_only)
        write(self.box.install / 'game-launcher-config.json', dump({'version': '1.75.0'}))
        for name, data in client_only.items():
            write(client_path(self.box.install, name), data)
        self.assertEqual(self.result('full')['data']['installed'],
                         {'client_version': '1.75.0', 'version_id': before, 'registered': True})
        write(client_path(self.box.install, 'ExcelDB.db'), downloaded['ExcelDB.db'])
        # Data downloaded, not registered yet: the id an earlier registration took is no registration of this install.
        page = self.result('full')
        self.assertEqual((page['data']['verdict'], page['data']['installed']),
                         ('updated', {'client_version': '1.75.0', 'version_id': before, 'registered': False}))
        self.box.register(after, '1.75.0.data.0416bd13', downloaded)
        self.assertEqual(self.result('full')['data']['installed'],
                         {'client_version': '1.75.0', 'version_id': after, 'registered': True})
        # Quick never hashes, so it names nothing either way; a time limit leaves the registration unknown.
        self.assertEqual(self.result('quick')['data']['installed'],
                         {'client_version': '1.75.0', 'version_id': None, 'registered': None})
        page = self.result('full', monotonic=Steps(0, 1, 1, 500))
        self.assertEqual((page['unavailable_reasons'], page['data']['installed']),
                         (['hash_time_limit'], {'client_version': '1.75.0', 'version_id': before, 'registered': None}))


class CandidateTests(unittest.TestCase):
    def setUp(self):
        detect._CACHE.clear()
        self.box = Sandbox(self)

    def page(self, **changes):
        response = self.box.call('update.candidates.get', candidate_params(**changes))
        self.assertTrue(response['ok'], response)
        return response['result']

    def error(self, **changes):
        response = self.box.call('update.candidates.get', candidate_params(**changes))
        self.assertFalse(response['ok'], response)
        return response['error']['type']

    def test_new_students_items_and_audit(self):
        new = self.box.new_version()
        page = self.page()
        self.assertEqual((page['availability'], page['unavailable_reasons']), ('available', []))
        data = page['data']
        self.assertEqual((data['from'], data['to']), ({'version_id': self.box.pin, 'verification': 'lock'},
                                                     {'version_id': new, 'verification': 'store_internal'}))
        self.assertEqual([row['candidate_id'] for row in data['candidates']],
                         ['cand.student.10003', 'cand.student.20063', 'cand.item.equipment.3', 'cand.item.present.5002',
                          'cand.item.tech_notes.6001'])
        self.assertEqual(data['counts'], {'students': 2, 'items': 3, 'excluded': 6, 'item_excluded': 10, 'removed': 1})
        self.assertEqual(data['removed'], [10002])
        student = data['candidates'][1]
        self.assertEqual((student['level'], student['proposed_student_id'], student['server_state'], student['label'],
                          student['dev_name']), ('L1', None, 'jp_only', NAME_JP, 'CH0350'))
        self.assertEqual([fact['id'] for fact in student['filled']],
                         ['name_jp'] + [field for field, _label in detect.STUDENT_FIELDS])
        self.assertEqual(student['filled'][0], {'id': 'name_jp', 'label': '일본어 이름', 'value': NAME_JP,
                                                'table': 'LocalizeEtcExcel.json'})
        self.assertIn({'id': 'equipment_slot', 'label': '장비 칸', 'value': 'Hat · Hairpin · Watch',
                       'table': 'CharacterExcel.json'}, student['filled'])
        owners = {row['id']: row['owner'] for row in student['empty']}
        self.assertNotIn('name_jp', owners)
        self.assertEqual((owners['display_name_kr'], owners['portrait']), ('human', 'after_approval'))
        self.assertNotIn('xb_pending', set(owners.values()))
        self.assertEqual(student['source']['relative_ref'], 'CharacterExcel.json')
        released = data['candidates'][0]
        # No localize_etc_id: the Japanese name stays empty (first) and the label falls back to dev_name.
        self.assertEqual((released['label'], released['empty'][0]),
                         ('Later_default', {'id': 'name_jp', 'label': '일본어 이름', 'owner': 'source_missing'}))
        self.assertEqual({row['owner'] for row in released['empty'] if row['id'] == 'school'}, {'source_missing'})
        self.assertEqual(data['excluded']['counts'], [{'reason': reason, 'count': 1} for reason in detect.EXCLUDE_ORDER])
        self.assertEqual({row['character_id']: row['reason'] for row in data['excluded']['sample']},
                         {20064: 'npc', 20065: 'not_released', 20066: 'form_or_variant_row',
                          20067: 'not_in_collection', 600001: 'not_playable', 8540199: 'dummy'})
        self.assertEqual(data['rule'], {'filters': ['S1', 'S2', 'S3'], 's3_fallback': False,
                                        'parity': {'catalog_students': 3, 'covered': 3, 'missing': [], 'catalog_gap': 0}})

    def test_item_keys_come_from_the_icon_name_with_an_item_audit(self):
        new = self.box.new_version()
        data = self.page()['data']
        # R-26-REGISTER: the pinned ItemExcel comes from its own registered kind, checked against the client hashes.
        self.assertEqual(data['item_source'], {'from': {'kind': ITEM_KIND, 'verification': 'store_internal'},
                                               'to': {'kind': 'exceldb-json', 'verification': 'store_internal'}})
        equipment, gift, note = data['candidates'][2:]
        self.assertEqual([(row['level'], row['category'], row['item_key'], row['label'])
                          for row in (equipment, gift, note)],
                         [('L2', 'equipment', EQUIPMENT_KEY, EQUIPMENT_KEY),
                          ('L1', 'present', 'Item_Icon_Favor_Synthetic_2', GIFT_NAME_JP),
                          ('L1', 'tech_notes', 'Item_Icon_SkillBook_Synthetic_0', 'Item_Icon_SkillBook_Synthetic_0')])
        self.assertIn({'id': 'tier_init', 'label': '티어(원본 값)', 'value': '11', 'table': 'EquipmentExcel.json'},
                      equipment['filled'])
        # G5H EQUIP-KEY plan 1: the piece row of the same key is a fact line; only people fill the empty fields.
        self.assertEqual(equipment['filled'][-1], {'id': 'piece_row', 'label': '같은 키의 조각 행',
                                                   'value': '#4 · Equipment_Icon_Hat_Tier11_Piece',
                                                   'table': 'EquipmentExcel.json'})
        self.assertEqual({row['owner'] for row in equipment['empty']}, {'human'})
        # I4: the new gift and its ItemExcel row are one candidate, and the gift source adds the tags.
        self.assertEqual(gift['filled'], [
            {'id': 'name_jp', 'label': '일본어 이름', 'value': GIFT_NAME_JP, 'table': 'LocalizeEtcExcel.json'},
            {'id': 'rarity', 'label': '희귀도(원본 값)', 'value': '2', 'table': 'ItemExcel.json'},
            {'id': 'item_category', 'label': '아이템 분류(원본 값)', 'value': '4', 'table': 'ItemExcel.json'},
            {'id': 'tags', 'label': '선물 태그', 'value': 'BoxGift', 'table': 'gift-affinity'}])
        self.assertEqual([(row['id'], row['owner']) for row in gift['empty']],
                         [('display_name_kr', 'human'), ('icon', 'human'), ('scan_template', 'human'),
                          ('exp_value', 'human')])
        self.assertEqual(gift['source'], {'state': 'store', 'kind': 'exceldb-json', 'version_id': new,
                                          'sha256': sha(dump({'data_list': ITEMS_TO})),
                                          'relative_ref': 'ItemExcel.json'})
        self.assertEqual([row['id'] for row in note['empty']], ['name_jp', 'display_name_kr', 'icon', 'scan_template'])
        self.assertEqual(data['item_excluded']['counts'],
                         [{'reason': reason, 'count': 1} for reason in detect.ITEM_EXCLUDE_ORDER])
        self.assertEqual({row['item_id']: (row['reason'], row['key']) for row in data['item_excluded']['sample']}, {
            6002: ('in_catalog', 'Item_Icon_ExpItem_0'), 6003: ('event', 'Event_Synthetic_Chocolate'),
            6004: ('collectible', 'Collectible_Icon_Synthetic'),
            6005: ('equipment_icon', 'Equipment_Icon_Selection_Tier11_Piece'),
            6006: ('material_icon', 'Material_Synthetic_0'), 6007: ('other_prefix', 'Sticker_Synthetic_0'),
            6008: ('eleph', 'Item_Icon_SecretStone_Synthetic'),
            6009: ('untracked_item', 'Item_Icon_Event_Point_Synthetic'),
            6010: ('icon_shape_unknown', None), 6011: ('not_released', 'Item_Icon_Material_Synthetic_0')})

    def test_judged_items_without_exclusions_are_two_empty_lists(self):
        # CF R-MMC-D1-CONTRACT 5(a): once both item tables are read, no exclusion is {'counts': [], 'sample': []},
        # never null. Null stays for a table that could not be judged (next test); both count as 0.
        self.box.new_version(items=ITEMS_FROM + ITEMS_NEW[:2])
        page = self.page()
        self.assertEqual((page['availability'], page['unavailable_reasons']), ('available', []))
        data = page['data']
        self.assertEqual((data['item_excluded'], data['counts']['item_excluded'], data['counts']['items']),
                         ({'counts': [], 'sample': []}, 0, 3))
        box = Sandbox(self)
        box.new_version(items=ITEMS_FROM)  # no new item row at all: the new gift stands alone
        page = box.call('update.candidates.get', candidate_params())['result']
        self.assertEqual((page['availability'], page['unavailable_reasons']), ('available', []))
        data = page['data']
        self.assertEqual((data['item_source']['to'], data['item_excluded'], data['counts']['item_excluded']),
                         ({'kind': 'exceldb-json', 'verification': 'store_internal'}, {'counts': [], 'sample': []}, 0))
        self.assertEqual([(row['candidate_id'], row['level'], row['item_key']) for row in data['candidates'][2:]],
                         [('cand.item.equipment.3', 'L2', EQUIPMENT_KEY), ('cand.item.present.5002', 'L2', None)])

    def test_item_table_missing_on_one_side_leaves_the_gift_unkeyed(self):
        box = Sandbox(self, items=False)
        box.new_version()
        page = box.call('update.candidates.get', candidate_params())['result']
        self.assertEqual(page['unavailable_reasons'], ['item_table_not_extracted'])
        data = page['data']
        self.assertEqual((data['item_source']['from'], data['item_excluded'], data['counts']['item_excluded']),
                         (None, None, 0))
        gift = data['candidates'][-1]
        self.assertEqual((gift['candidate_id'], gift['level'], gift['item_key'], gift['label']),
                         ('cand.item.present.5002', 'L2', None, '선물 원본 행 #5002'))
        self.assertEqual(gift['empty'][0], {'id': 'item_key', 'label': '아이템 키', 'owner': 'source_missing'})
        detect._CACHE.clear()
        self.box.new_version(items=None)
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], ['item_table_not_extracted'])
        self.assertEqual(page['data']['item_source'], {'from': {'kind': ITEM_KIND, 'verification': 'store_internal'},
                                                       'to': None})

    def test_item_table_in_a_registered_kind_or_the_lock(self):
        self.box.new_version(item_kind='exceldb-json.r27.r1')
        data = self.page()['data']
        self.assertEqual(data['item_source']['to'], {'kind': 'exceldb-json.r27.r1', 'verification': 'store_internal'})
        gift = data['candidates'][3]
        self.assertEqual((gift['candidate_id'], gift['source']['kind']),
                         ('cand.item.present.5002', 'exceldb-json.r27.r1'))
        detect._CACHE.clear()
        self.box.records.append(self.box.extract(self.box.pin, ITEM_KIND, {
            'ItemExcel.json': dump({'data_list': ITEMS_FROM})}, self.box.pin_files))
        self.box.write_lock()
        data = self.page()['data']
        self.assertEqual(data['item_source']['from'], {'kind': ITEM_KIND, 'verification': 'lock'})
        self.assertEqual(data['counts']['items'], 3)

    def test_unverified_or_conflicting_item_tables_drop_items_only(self):
        path = self.box.store / 'extracts' / 'jp' / self.box.pin / ITEM_KIND / 'ItemExcel.json'
        path.write_bytes(path.read_bytes().replace(b'CraftItem_0', b'CraftItem_9'))
        self.box.new_version()
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], ['source_verification_unavailable'])
        self.assertEqual((page['data']['counts']['students'], page['data']['item_excluded']), (2, None))
        self.assertEqual([row['candidate_id'] for row in page['data']['candidates'][2:]],
                         ['cand.item.equipment.3', 'cand.item.present.5002'])
        detect._CACHE.clear()
        box = Sandbox(self)
        # An unrelated broken kind does not matter, the same bytes twice are one table, different bytes are not.
        write(box.store / 'extracts' / 'jp' / box.pin / 'exceldb-json.costume.r1' / 'provenance.json', b'{}')
        box.extract(box.pin, 'exceldb-json.r26.r0', {'ItemExcel.json': dump({'data_list': ITEMS_FROM})}, box.pin_files)
        box.new_version()
        page = box.call('update.candidates.get', candidate_params())['result']
        self.assertEqual((page['unavailable_reasons'], page['data']['item_source']['from']),
                         ([], {'kind': 'exceldb-json.r26.r0', 'verification': 'store_internal'}))
        detect._CACHE.clear()
        box.extract(box.pin, 'exceldb-json.r26.r2', {'ItemExcel.json': dump({'data_list': ITEMS_FROM[:2]})},
                    box.pin_files)
        page = box.call('update.candidates.get', candidate_params())['result']
        self.assertEqual((page['unavailable_reasons'], page['data']['item_source']['from']),
                         (['source_verification_unavailable'], None))

    def test_the_largest_item_edition_is_the_item_table(self):
        # R-49-ITEM37 (CM 11-28 23:58 (가)): exceldb-json.item<N>.r<M> kinds hold one version's ItemExcel in editions
        # (item36 -> item37 added a column). The largest by number, N then M, is the table; other kinds must agree.
        new = self.box.new_version(item_kind='exceldb-json.item36.r1')
        provenance = self.box.store / 'extracts' / 'jp' / new / 'exceldb-json.item36.r1' / 'provenance.json'
        anchor = json.loads(provenance.read_bytes())['client_manifest_files']

        def state():
            page = self.page()
            notes = [row['source']['kind'] for row in page['data']['candidates']
                     if row['candidate_id'] == 'cand.item.tech_notes.6001']
            return page['unavailable_reasons'], page['data']['item_source']['to'], notes

        def add(kind, rows):
            detect._CACHE.clear()
            self.box.extract(new, kind, {'ItemExcel.json': dump({'data_list': rows})}, anchor)
            return state()

        def edition(kind):
            return [], {'kind': kind, 'verification': 'store_internal'}, [kind]

        self.assertEqual(state(), edition('exceldb-json.item36.r1'))
        wide = [dict(row, show_contents=True) for row in ITEMS_TO]  # the same rows with one more column
        self.assertEqual(add('exceldb-json.item37.r1', wide), edition('exceldb-json.item37.r1'))
        # By number, not by name ('item9' sorts after 'item37' as text), then by revision.
        self.assertEqual(add('exceldb-json.item9.r5', ITEMS_TO[:-1]), edition('exceldb-json.item37.r1'))
        self.assertEqual(add('exceldb-json.item37.r2', ITEMS_TO), edition('exceldb-json.item37.r2'))
        # Only editions step aside: another kind with other bytes still leaves the table unverified.
        self.assertEqual(add('exceldb-json.r27.r1', ITEMS_FROM), (['source_verification_unavailable'], None, []))

    def test_shared_keys_and_icon_shapes(self):
        items = ITEMS_FROM + [
            item(6001, 'Item_Icon_SkillBook_Synthetic_0'), item(6012, 'Item_Icon_SkillBook_Synthetic_0'),
            item(6020, 'Item_Icon_SkillBook_Synthetic_1', folder='UIs/01_Common/26_ShopContent/'),
            item(6021, 'Item_Icon_SkillBook_Synthetic/2'), item(6022, 'Item_Icon_SkillBook_Synthetic_3.png'),
            {'id': 6023, 'icon': 'UIs/01_Common/03_NonEquipment/Item_Icon_WorkBook_Synthetic'}]
        self.box.new_version(items=items)
        data = self.page()['data']
        # Two new rows cannot both become one key; a row without production_step is not filtered by it.
        self.assertEqual([(row['candidate_id'], row['level']) for row in data['candidates'][2:]],
                         [('cand.item.equipment.3', 'L2'), ('cand.item.present.5002', 'L2'),
                          ('cand.item.tech_notes.6001', 'L2'), ('cand.item.tech_notes.6012', 'L2'),
                          ('cand.item.workbook.6023', 'L1')])
        self.assertEqual(data['item_excluded']['counts'], [{'reason': 'icon_shape_unknown', 'count': 3}])
        self.assertEqual({row['key'] for row in data['item_excluded']['sample']}, {None})

    def test_snapshot_follows_the_inventory_catalog(self):
        self.box.new_version()
        first = self.page()['snapshot_id']
        with patch.object(detect.inventory_catalog, 'CATALOG_REVISION', '0' * 64, create=True):
            self.assertNotEqual(self.page()['snapshot_id'], first)
        self.assertEqual(self.page()['snapshot_id'], first)

    def test_detection_proposes_no_student_id(self):
        # CM 2026-11-23 23:12: the user names each new student when approving. Detection leaves the id empty, keys the
        # candidate by character_id, and the level needs only a dev_name to recognise the row by.
        write(self.box.repo / detect.REFS, dump({'students': dict(REFS, ch_20063=[10001])}))  # the old proposal, taken
        characters, skills = tables_to()
        self.box.new_version(characters=characters + [character(20068, ' ')], skills=skills + [skill(20068)])
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], [])
        self.assertEqual([(row['candidate_id'], row['level'], row['label'], row['proposed_student_id'])
                          for row in page['data']['candidates'] if row['kind'] == 'student'],
                         [('cand.student.10003', 'L1', 'Later_default', None),
                          ('cand.student.20063', 'L1', NAME_JP, None), ('cand.student.20068', 'L2', '#20068', None)])
        self.assertEqual((self.page(query='ch_20063')['data']['total'], self.page(query='20063')['data']['total']),
                         (0, 1))

    def test_referenced_numbers_are_not_candidates(self):
        characters, skills = tables_to()
        skills.append(skill(10099))
        self.box.new_version(characters=characters, skills=skills)
        ids = [row['candidate_id'] for row in self.page()['data']['candidates']]
        self.assertNotIn('cand.student.10099', ids)

    def test_parity_falls_back_to_s1_s2_and_says_so(self):
        characters, skills = tables_from()
        for row in characters:
            if row['id'] == 10001:
                row['is_dummy'] = True
        self.box.records[0] = self.box.extract(self.box.pin, 'exceldb-json', {
            'CharacterExcel.json': dump({'data_list': characters}),
            'CharacterSkillListExcel.json': dump({'data_list': skills}),
            'EquipmentExcel.json': dump({'data_list': EQUIPMENT_FROM})}, self.box.pin_files)
        self.box.write_lock()
        self.box.new_version()
        data = self.page()['data']
        self.assertEqual((data['rule']['filters'], data['rule']['s3_fallback']), (['S1', 'S2'], True))
        self.assertEqual(data['rule']['parity']['missing'], [])
        # Without S3 the event entity and the hidden row are no longer filtered out.
        ids = [row['candidate_id'] for row in data['candidates']]
        self.assertIn('cand.student.8540199', ids)
        self.assertIn('cand.student.20067', ids)

    def test_hidden_catalog_student_also_falls_back(self):
        characters, skills = tables_from()
        for row in characters:
            if row['id'] == 10098:
                row['collection_visible'] = False  # the only selectable number of hoshino_battle (10099 is a form row)
        self.box.records[0] = self.box.extract(self.box.pin, 'exceldb-json', {
            'CharacterExcel.json': dump({'data_list': characters}),
            'CharacterSkillListExcel.json': dump({'data_list': skills}),
            'EquipmentExcel.json': dump({'data_list': EQUIPMENT_FROM})}, self.box.pin_files)
        self.box.write_lock()
        self.box.new_version()
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], [])
        rule = page['data']['rule']
        self.assertEqual((rule['filters'], rule['s3_fallback'], rule['parity']['covered']), (['S1', 'S2'], True, 3))

    def test_parity_failure_is_partial_with_missing_students(self):
        write(self.box.repo / detect.REFS, dump({'students': dict(REFS, ghost=[77777])}))
        self.box.new_version()
        page = self.page()
        self.assertIn('rule_parity_failed', page['unavailable_reasons'])
        # S1 ~ S2 stays in force after the fallback, so the dummy and hidden rows count as students again.
        self.assertEqual(page['data']['rule'], {'filters': ['S1', 'S2'], 's3_fallback': True, 'parity': {
            'catalog_students': 4, 'covered': 3, 'missing': ['ghost'], 'catalog_gap': 1}})
        self.assertEqual(page['data']['counts']['students'], 4)

    def test_japanese_name_table_missing_or_broken(self):
        self.box.new_version(localize=None)
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], [])
        student = page['data']['candidates'][1]
        self.assertEqual((student['label'], student['level'], student['empty'][0]['id'], student['empty'][0]['owner']),
                         ('CH0350', 'L1', 'name_jp', 'source_missing'))
        # Items fall back to their key the same way.
        self.assertEqual(page['data']['candidates'][3]['label'], 'Item_Icon_Favor_Synthetic_2')
        detect._CACHE.clear()
        box = Sandbox(self)
        box.new_version(localize=LOCALIZE_TO + [{'key': 7001, 'name_jp': '重複'}])
        response = box.call('update.candidates.get', candidate_params())
        page = response['result']
        self.assertEqual(page['unavailable_reasons'], ['identity_invalid'])
        # A broken name table never hides a student or an item: the lists stay, only the names go empty.
        self.assertEqual((page['data']['counts']['students'], page['data']['counts']['items']), (2, 3))
        self.assertEqual(page['data']['candidates'][1]['label'], 'CH0350')

    def pin_old_student(self, cid=10150, dev='CH0369', *, visible=True, name='コトネ', key=7010):
        """R-39: the pinned extract gets a student the catalog never took (its LocalizeEtc row only when name is not None;
        '' is a row with an empty name, like 1.73.0's 10152)."""
        characters, skills = tables_from()
        characters = characters + [character(cid, dev, school='Gehenna', visible=visible, localize_etc_id=key)]
        skills = skills + [skill(cid)]
        tables = {'CharacterExcel.json': dump({'data_list': characters}),
                  'CharacterSkillListExcel.json': dump({'data_list': skills}),
                  'EquipmentExcel.json': dump({'data_list': EQUIPMENT_FROM})}
        if name is not None:
            tables[detect.LOCALIZE_TABLE] = dump({'data_list': [{'key': key, 'name_jp': name}]})
        self.box.records[0] = self.box.extract(self.box.pin, 'exceldb-json', tables, self.box.pin_files)
        self.box.write_lock()
        return characters, skills

    def test_old_students_are_the_candidates_without_a_new_version(self):
        self.pin_old_student()
        page = self.page()
        self.assertEqual((page['availability'], page['unavailable_reasons']),
                         ('partial', ['catalog_gap_only', 'no_new_version']))
        data = page['data']
        self.assertEqual((data['to'], data['counts'], data['rule'], data['total']), (None, None, None, 1))
        row = data['candidates'][0]
        self.assertEqual((row['candidate_id'], row['kind'], row['level'], row['label'], row['dev_name']),
                         ('cand.student.10150', 'student', 'L1', 'コトネ', 'CH0369'))
        self.assertEqual((row['source']['version_id'], row['source']['relative_ref']), (self.box.pin, 'CharacterExcel.json'))
        self.assertEqual(row['filled'][0], {'id': 'name_jp', 'label': '일본어 이름', 'value': 'コトネ',
                                            'table': 'LocalizeEtcExcel.json'})
        self.assertEqual(data['categories'], [{'id': 'student', 'label': '학생', 'count': 1},
                                              {'id': 'item', 'label': '아이템', 'count': 0}])
        # CF 2026-11-25 21:59: catalog_gap_only stands beside rows only (detect-v1 R-39: total >= 1). A kind filter or a
        # query that keeps no row gives the plain no_new_version page; the student facet still counts what the query keeps.
        items = self.page(kind_ids=['item'])
        self.assertEqual((items['unavailable_reasons'], items['data']['total'], items['data']['candidates']),
                         (['no_new_version'], 0, []))
        self.assertEqual([facet['count'] for facet in items['data']['categories']], [1, 0])
        self.assertEqual(items['snapshot_id'], page['snapshot_id'])
        missed = self.page(query='no-such-student')
        self.assertEqual((missed['unavailable_reasons'], missed['data']['total'],
                          [facet['count'] for facet in missed['data']['categories']]), (['no_new_version'], 0, [0, 0]))
        found = self.page(query='ch0369')
        self.assertEqual((found['unavailable_reasons'], found['data']['total']), (['catalog_gap_only', 'no_new_version'], 1))
        row['filled'].clear()  # a caller trimming its page leaves the cached rows whole
        again = self.page()
        self.assertEqual(again['snapshot_id'], page['snapshot_id'])  # stable while nothing changes
        self.assertEqual(again['data']['candidates'][0]['filled'][0]['value'], 'コトネ')
        self.assertEqual(self.error(snapshot_id='0' * 64), 'StaleSnapshot')

    def test_old_rows_without_a_name_or_hidden_stay_out(self):
        for kwargs in ({'name': ''}, {'name': None}, {'visible': False}):
            detect._CACHE.clear()
            self.box = Sandbox(self)
            self.pin_old_student(**kwargs)
            page = self.page()
            self.assertEqual((page['unavailable_reasons'], page['data']['total']), (['no_new_version'], 0), kwargs)

    def test_old_students_join_the_new_version_candidates(self):
        characters, _skills = self.pin_old_student()
        new_characters, new_skills = tables_to()
        old = next(row for row in characters if row['id'] == 10150)
        new = self.box.new_version(characters=new_characters + [old], skills=new_skills + [skill(10150)],
                                   localize=LOCALIZE_TO + [{'key': 7010, 'name_jp': 'コトネ'}])
        page = self.page(kind_ids=['student'])
        self.assertEqual(page['unavailable_reasons'], [])
        rows = {row['candidate_id']: row for row in page['data']['candidates']}
        self.assertIn('cand.student.20063', rows)  # the new student stays
        self.assertEqual((rows['cand.student.10150']['source']['version_id'], rows['cand.student.10150']['label']),
                         (new, 'コトネ'))
        self.assertEqual(page['data']['counts']['students'], len(rows))
        self.assertEqual(page['data']['rule']['parity']['catalog_gap'], 1)

    def test_with_a_new_version_the_japanese_name_is_read_there(self):
        # An approval binds the new version, so its Japanese name decides (R-39 ④): a row nameless on the pin (like
        # 1.73.0's 10152) joins once the new version names it; a row the new version leaves nameless stays out.
        for pinned_name, new_name, listed in (('', '合成旧JP生徒', True), ('コトネ', None, False)):
            detect._CACHE.clear()
            self.box = Sandbox(self)
            characters, _skills = self.pin_old_student(name=pinned_name)
            old = next(row for row in characters if row['id'] == 10150)
            new_characters, new_skills = tables_to()
            localize = LOCALIZE_TO + ([{'key': 7010, 'name_jp': new_name}] if new_name else [])
            self.box.new_version(characters=new_characters + [old], skills=new_skills + [skill(10150)], localize=localize)
            rows = {row['candidate_id']: row for row in self.page(kind_ids=['student'])['data']['candidates']}
            self.assertEqual('cand.student.10150' in rows, listed, (pinned_name, new_name))
            if listed:
                self.assertEqual(rows['cand.student.10150']['label'], new_name)

    def test_no_new_version_and_ambiguous_versions(self):
        page = self.page()
        self.assertEqual((page['availability'], page['unavailable_reasons']), ('partial', ['no_new_version']))
        self.assertEqual((page['data']['to'], page['data']['candidates'], page['data']['total']), (None, [], 0))
        first = self.box.new_version()
        second = self.box.new_version('1.75.0', dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.75\n')
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], ['candidate_versions_ambiguous'])
        self.assertEqual({row['version_id'] for row in page['data']['versions']}, {first, second})
        chosen = self.page(to_version_id=second)
        self.assertEqual(chosen['data']['to']['version_id'], second)

    def test_unknown_or_pinned_version_is_not_found(self):
        self.box.new_version()
        self.assertEqual(self.error(to_version_id='jp-9.9.9-deadbeef'), 'NotFound')
        self.assertEqual(self.error(to_version_id=self.box.pin), 'NotFound')

    def test_registered_version_without_tables_has_no_candidates(self):
        files = dict(CLIENT, **{'GameAssembly.dll': b'registered only\n'})
        version_id = f'jp-{NEW_VERSION}-{sha(files["GameAssembly.dll"])[:8]}'
        self.box.register(version_id, NEW_VERSION, files)
        page = self.page(to_version_id=version_id)
        self.assertEqual(page['unavailable_reasons'], ['no_new_version'])

    def test_tampered_new_table_is_unavailable(self):
        new = self.box.new_version()
        path = self.box.store / 'extracts' / 'jp' / new / 'exceldb-json' / 'CharacterExcel.json'
        path.write_bytes(path.read_bytes().replace(b'CH0350', b'CH0999'))
        page = self.page()
        self.assertEqual((page['availability'], page['unavailable_reasons']),
                         ('unavailable', ['source_verification_unavailable']))

    def test_duplicate_ids_keep_items(self):
        characters, skills = tables_to()
        characters.append(character(20063, 'CH0350_again'))
        self.box.new_version(characters=characters, skills=skills)
        page = self.page()
        self.assertIn('identity_invalid', page['unavailable_reasons'])
        self.assertEqual(page['data']['counts']['students'], 0)
        self.assertEqual(page['data']['counts']['items'], 3)
        self.assertIsNone(page['data']['rule'])

    def test_gift_kind_absent_keeps_item_candidates(self):
        self.box.new_version(gifts=False)
        page = self.page()
        self.assertEqual(page['unavailable_reasons'], ['gift_source_not_extracted'])
        items = [row for row in page['data']['candidates'] if row['kind'] == 'item']
        self.assertEqual([(row['category'], row['level']) for row in items],
                         [('equipment', 'L2'), ('present', 'L1'), ('tech_notes', 'L1')])
        self.assertNotIn('tags', [fact['id'] for fact in items[1]['filled']])

    def test_paging_filters_and_stale_snapshot(self):
        self.box.new_version()
        first = self.page(limit=1)
        self.assertEqual((first['data']['total'], len(first['data']['candidates'])), (5, 1))
        snapshot, cursor = first['snapshot_id'], first['data']['next_cursor']
        second = self.page(limit=1, cursor=cursor, snapshot_id=snapshot)
        self.assertEqual(second['data']['candidates'][0]['candidate_id'], 'cand.student.20063')
        self.assertEqual(self.error(limit=1, cursor=cursor, snapshot_id='0' * 64), 'StaleSnapshot')
        self.assertEqual(self.error(limit=1, cursor=cursor, snapshot_id=snapshot, query='ch'), 'StaleSnapshot')
        self.assertEqual(self.error(limit=1, cursor='not base64!', snapshot_id=snapshot), 'Validation')
        items = self.page(kind_ids=['item'])['data']
        self.assertEqual(([row['kind'] for row in items['candidates']], items['categories']),
                         (['item'] * 3, [{'id': 'student', 'label': '학생', 'count': 2},
                                         {'id': 'item', 'label': '아이템', 'count': 3}]))
        found = self.page(query='ch0350')['data']['candidates']
        self.assertEqual([row['candidate_id'] for row in found], ['cand.student.20063'])
        found = self.page(query=NAME_JP[:4])['data']['candidates']
        self.assertEqual([row['candidate_id'] for row in found], ['cand.student.20063'])
        # The item key is searchable even when the label is the Japanese name.
        found = self.page(query='favor_synthetic')['data']['candidates']
        self.assertEqual([row['candidate_id'] for row in found], ['cand.item.present.5002'])

    def test_cached_result_is_not_shared_with_callers(self):
        self.box.new_version()
        first = self.page()
        first['data']['candidates'][1]['filled'].clear()
        first['data']['rule']['parity']['missing'].append('changed by a caller')
        again = self.page()['data']
        self.assertEqual(len(again['candidates'][1]['filled']), len(detect.STUDENT_FIELDS) + 1)
        self.assertEqual(again['rule']['parity']['missing'], [])

    def test_lock_store_and_refs_unavailable(self):
        self.box.new_version()
        response = self.box.call('update.candidates.get', candidate_params(), lock_path=self.box.base / 'none.lock')
        self.assertEqual(response['result']['unavailable_reasons'], ['lock_unavailable'])
        response = self.box.call('update.candidates.get', candidate_params(), store_root=self.box.base / 'no-store')
        self.assertEqual(response['result']['unavailable_reasons'], ['store_disconnected'])
        response = self.box.call('update.candidates.get', candidate_params(), root=self.box.base / 'no-repo')
        self.assertEqual(response['result']['unavailable_reasons'], ['catalog_unavailable'])


class RequestTests(unittest.TestCase):
    def setUp(self):
        detect._CACHE.clear()
        self.box = Sandbox(self)

    def kind(self, request):
        response = detect.dispatch(request, root=self.box.repo, lock_path=self.box.lock, store_root=self.box.store,
                                   environ={})
        return response['error']['type'] if not response['ok'] else 'ok'

    def test_closed_parameters_and_envelope(self):
        def request(method, params, version=1):
            return {'version': version, 'method': 'metadata.manager.' + method, 'params': params}
        self.assertEqual(self.kind(request('update.detect', {'mode': 'quick'})), 'ok')
        for params in ({}, {'mode': 'deep'}, {'mode': 'quick', 'path': 'C:\\'}, {'mode': ['quick']}, []):
            self.assertEqual(self.kind(request('update.detect', params)), 'Validation', params)
        good = candidate_params()
        self.assertEqual(self.kind(request('update.candidates.get', good)), 'ok')
        for change in ({'limit': 0}, {'limit': 201}, {'limit': True}, {'kind_ids': ['student', 'student']},
                       {'kind_ids': ['npc']}, {'to_version_id': 'JP-1.74.0'}, {'to_version_id': '../escape'},
                       {'to_version_id': 'steam-r1-aaaaaaaa'}, {'query': 'x' * 201}, {'cursor': 'abc'},
                       {'snapshot_id': 'zz'}, {'extra': 1}):
            self.assertEqual(self.kind(request('update.candidates.get', dict(good, **change))), 'Validation', change)
        missing = dict(good)
        missing.pop('query')
        self.assertEqual(self.kind(request('update.candidates.get', missing)), 'Validation')
        self.assertEqual(self.kind(request('update.detect', {'mode': 'quick'}, version=2)), 'Validation')
        self.assertEqual(self.kind(request('update.run', {})), 'NotFound')
        self.assertEqual(self.kind({'version': 1, 'method': 'update.detect', 'params': {'mode': 'quick'}}), 'Validation')

    def test_unexpected_failure_is_internal_without_detail(self):
        with patch.object(detect, '_detect', side_effect=RuntimeError(str(self.box.base))):
            response = detect.dispatch({'version': 1, 'method': 'metadata.manager.update.detect',
                                        'params': {'mode': 'quick'}}, root=self.box.repo, lock_path=self.box.lock,
                                       store_root=self.box.store, environ={})
        self.assertEqual(response['error'], {'type': 'Internal', 'message': detect.NOT_PROCESSED})


class SafetyTests(unittest.TestCase):
    def setUp(self):
        detect._CACHE.clear()
        self.box = Sandbox(self)
        self.box.new_version()

    def test_no_write_no_folder_no_process(self):
        real_open, real_io_open = builtins.open, io.open

        def guard(opener):
            def opened(file, mode='r', *args, **kwargs):
                if any(flag in mode for flag in 'wax+'):
                    raise AssertionError(f'write open {mode}')
                return opener(file, mode, *args, **kwargs)
            return opened

        def refuse(*_args, **_kwargs):
            raise AssertionError('forbidden')
        before = self.box.fingerprint()
        with patch.object(builtins, 'open', guard(real_open)), patch.object(io, 'open', guard(real_io_open)), \
                patch.object(Path, 'mkdir', refuse), patch.object(Path, 'touch', refuse), \
                patch.object(Path, 'write_bytes', refuse), patch.object(Path, 'write_text', refuse), \
                patch.object(os, 'replace', refuse), patch.object(os, 'rename', refuse), \
                patch.object(os, 'remove', refuse), patch.object(os, 'unlink', refuse), \
                patch.object(os, 'mkdir', refuse), patch.object(os, 'makedirs', refuse), \
                patch.object(os, 'system', refuse), patch.object(subprocess, 'Popen', refuse), \
                patch.object(os, 'startfile', refuse, create=True):
            for mode in ('quick', 'full'):
                self.assertTrue(self.box.call('update.detect', {'mode': mode})['ok'])
            self.assertTrue(self.box.call('update.candidates.get', candidate_params())['ok'])
        self.assertEqual(before, self.box.fingerprint())

    def test_responses_carry_no_path_or_user_name(self):
        texts = [json.dumps(self.box.call('update.detect', {'mode': mode}), ensure_ascii=False) for mode in ('quick', 'full')]
        texts.append(json.dumps(self.box.call('update.candidates.get', candidate_params()), ensure_ascii=False))
        forbidden = {str(self.box.base), str(self.box.base).replace('\\', '/'), os.path.expanduser('~')}
        user = getpass.getuser()
        for text in texts:
            for value in forbidden:
                self.assertNotIn(value, text)
                self.assertNotIn(json.dumps(value)[1:-1], text)
            if len(user) >= 3:
                self.assertNotIn(user, text)
            self.assertNotIn(':\\\\', text)


class FamilyTests(unittest.TestCase):
    def test_item_families_cover_today_catalog_one_to_one(self):
        from core.inventory_catalog import catalog_payload
        pairs, outside = Counter(), Counter()
        for row in catalog_payload():
            family = detect.item_family(row['resource_key'])
            if family is None:
                outside[row['category']] += 1
            else:
                pairs[(family, row['category'])] += 1
        self.assertEqual(set(outside), {'student_eleph', 'credits', 'eligma'})
        self.assertEqual(len(pairs), len(detect.ITEM_FAMILIES))
        self.assertEqual(len({family for family, _category in pairs}), len(detect.ITEM_FAMILIES))
        self.assertEqual(len({category for _family, category in pairs}), len(detect.ITEM_FAMILIES))

    def test_bd_prefix_wins_over_ooparts(self):
        self.assertEqual(detect.item_family('Item_Icon_Material_ExSkill_Trinity_0'), 'tactical_bd')
        self.assertEqual(detect.item_family('Item_Icon_Material_Nebra_0'), 'oopart')
        self.assertIsNone(detect.item_family('Item_Icon_SecretStone_aru'))

    def test_item_table_names_outside_item_icon_are_never_proposed(self):
        # The family prefix alone would call an equipment selection box equipment; the item table rule counts it.
        self.assertEqual(detect.item_family('Equipment_Icon_Selection_Tier2_Piece'), 'equipment')
        for key, reason in (('Equipment_Icon_Selection_Tier2_Piece', 'equipment_icon'), ('Event_Synthetic', 'event'),
                            ('Collectible_Icon_Synthetic', 'collectible'), ('Material_Synthetic', 'material_icon'),
                            ('Furniture_Synthetic', 'other_prefix'), ('Item_Icon_SecretStone_aru', 'eleph')):
            self.assertEqual(detect._item_exclusion({'production_step': 3}, key, frozenset()), (reason, None), key)
        self.assertEqual(detect._item_exclusion({}, 'Item_Icon_Favor_Synthetic', frozenset()), (None, 'present'))


class G5HTests(unittest.TestCase):
    """MMC G5H (CM 2026-11-24 17:30): EQUIP-KEY plan 1 and the self-rehearsal fixes T1 · T2."""

    def setUp(self):
        detect._CACHE.clear()
        self.box = Sandbox(self)

    def candidates(self, **changes):
        response = self.box.call('update.candidates.get', candidate_params(**changes))
        self.assertTrue(response['ok'], response)
        return response['result']

    def test_equipment_rows_fold_into_one_candidate_per_inventory_key(self):
        rows = EQUIPMENT_FROM + [
            equipment_row(3, 'Hat_Tier11'), equipment_row(4, 'Hat_Tier11_Piece', level=1),
            equipment_row(5, 'Gloves_Tier11_Piece', level=1),  # only the piece is new: it carries the key
            equipment_row(6, 'Hat_Tier2_Piece', tier=2, level=1),  # Equipment_Icon_Hat_Tier2 is in the catalog
            equipment_row(7, 'Earring_Tier1', tier=1), equipment_row(8, 'Earring_Tier1_Piece', tier=1, level=1),
            equipment_row(9, 'Earring_Useall_Piece', tier=1, level=1),  # a blueprint for every tier keeps its name
            equipment_row(12, 'Hat_Tier11'),  # a second row of the same key that is no piece
            dict(equipment_row(10, None), icon='UIs/01_Common/02_Equipment/Equipment_Icon_Hat_Tier12.png'),
            {'id': 11, 'equipment_category': 2}]
        self.box.new_version(equipment=rows)
        page = self.candidates(kind_ids=['item'])
        equipment = [row for row in page['data']['candidates'] if row['category'] == 'equipment']
        self.assertEqual([(row['candidate_id'], row['item_key'], row['label'], row['level']) for row in equipment], [
            ('cand.item.equipment.3', 'Equipment_Icon_Hat_Tier11', 'Equipment_Icon_Hat_Tier11', 'L2'),
            ('cand.item.equipment.5', 'Equipment_Icon_Gloves_Tier11', 'Equipment_Icon_Gloves_Tier11', 'L2'),
            ('cand.item.equipment.7', 'Equipment_Icon_Earring_Tier1', 'Equipment_Icon_Earring_Tier1', 'L2'),
            ('cand.item.equipment.9', 'Equipment_Icon_Earring_Useall_Piece', 'Equipment_Icon_Earring_Useall_Piece', 'L2'),
            ('cand.item.equipment.10', None, '장비 원본 행 #10', 'L2'),
            ('cand.item.equipment.11', None, '장비 원본 행 #11', 'L2')])
        lines = {row['candidate_id']: [(fact['id'], fact['value']) for fact in row['filled']
                                       if fact['id'] in ('piece_row', 'same_key_row')] for row in equipment}
        self.assertEqual(lines, {
            'cand.item.equipment.3': [('piece_row', '#4 · Equipment_Icon_Hat_Tier11_Piece'),
                                      ('same_key_row', '#12 · Equipment_Icon_Hat_Tier11')],
            'cand.item.equipment.5': [], 'cand.item.equipment.7': [('piece_row', '#8 · Equipment_Icon_Earring_Tier1_Piece')],
            'cand.item.equipment.9': [], 'cand.item.equipment.10': [], 'cand.item.equipment.11': []})
        owners = {row['candidate_id']: [(fact['id'], fact['owner']) for fact in row['empty']] for row in equipment}
        self.assertEqual(owners['cand.item.equipment.3'],
                         [('display_name_kr', 'human'), ('icon', 'human'), ('scan_template', 'human')])
        self.assertEqual(owners['cand.item.equipment.10'][0], ('item_key', 'source_missing'))
        self.assertNotIn('xb_pending', {owner for rows_ in owners.values() for _id, owner in rows_})
        self.assertEqual(page['data']['counts']['items'], len(page['data']['candidates']))

    def test_equipment_key_folding_follows_the_planner(self):
        self.assertEqual(detect._equipment_key({'icon': 'UIs/01_Common/02_Equipment/Equipment_Icon_Watch_Tier3_Piece'}),
                         ('Equipment_Icon_Watch_Tier3_Piece', 'Equipment_Icon_Watch_Tier3'))
        self.assertEqual(detect._equipment_key({'icon': 'UIs/01_Common/02_Equipment/Equipment_Icon_Exp_3'}),
                         ('Equipment_Icon_Exp_3', 'Equipment_Icon_Exp_3'))
        for icon in (None, 7, 'UIs/01_Common/03_NonEquipment/Equipment_Icon_Hat_Tier3',
                     'UIs/01_Common/02_Equipment/Equipment_Icon_Hat/Tier3'):
            self.assertEqual(detect._equipment_key({'icon': icon}), (None, None), icon)

    def test_unreadable_pinned_record_is_unconfirmed_not_no_install(self):
        # T1: the record that names the install could not be read, so the install was never looked for.
        write(self.box.store / 'clients' / 'jp' / self.box.pin / 'manifest.json', b'{')
        page = self.box.call('update.detect', {'mode': 'quick'})['result']
        self.assertEqual((page['data']['verdict'], page['data']['root_source'], page['unavailable_reasons']),
                         ('unconfirmed', 'none', ['install_root_unknown', 'pinned_manifest_unavailable']))
        box = Sandbox(self)
        page = box.call('update.detect', {'mode': 'quick'}, store_root=box.base / 'no-store')['result']
        self.assertEqual((page['data']['verdict'], page['unavailable_reasons']),
                         ('unconfirmed', ['install_root_unknown', 'store_disconnected']))
        # The record was read and names no install, and no environment names one: no install it is.
        page = Sandbox(self, client_root=False).call('update.detect', {'mode': 'quick'})['result']
        self.assertEqual((page['data']['verdict'], page['unavailable_reasons']), ('no_install', ['install_root_unknown']))
        # An environment that names a folder without a client still says no_install.
        page = box.call('update.detect', {'mode': 'quick'}, environ={detect.ROOT_ENV: str(box.base / 'nothing')})['result']
        self.assertEqual(page['data']['verdict'], 'no_install')

    def test_a_registered_version_below_the_pin_is_no_new_version(self):
        older = self.box.new_version('1.72.0', dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.72\n')
        page = self.candidates()
        self.assertEqual((page['unavailable_reasons'], page['data']['versions'], page['data']['to']),
                         (['no_new_version'], [], None))
        named = self.candidates(to_version_id=older)
        self.assertEqual((named['unavailable_reasons'], named['data']['to']), (['no_new_version'], None))
        # T2: the same version string with another build hash (a hotfix) is still a new build.
        hotfix = self.box.new_version(PIN_VERSION, dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.73 hotfix\n')
        page = self.candidates()
        self.assertEqual(([row['version_id'] for row in page['data']['versions']], page['data']['to']),
                         ([hotfix], {'version_id': hotfix, 'verification': 'store_internal'}))
        newer = self.box.new_version()
        page = self.candidates()
        self.assertEqual(page['unavailable_reasons'], ['candidate_versions_ambiguous'])
        self.assertEqual(sorted(row['version_id'] for row in page['data']['versions']), sorted([hotfix, newer]))

    def test_client_version_order(self):
        self.assertEqual(detect.version_order('1.73.0'), (1, 73))
        self.assertEqual(detect.version_order('1.73'), detect.version_order('1.73.0.0'))
        for text in (None, '', 'beta', '1.73b', '1..2', ' 1.73', '1.73.'):
            self.assertIsNone(detect.version_order(text), text)
        self.assertTrue(detect.not_older('1.74.0', '1.73.0'))
        self.assertTrue(detect.not_older('1.73', '1.73.0'))
        self.assertTrue(detect.not_older('1.73.10', '1.73.9'))
        self.assertFalse(detect.not_older('1.72.9', '1.73.0'))
        self.assertTrue(detect.not_older('beta', '1.73.0'))
        self.assertTrue(detect.not_older('1.72.0', None))


if __name__ == '__main__':
    unittest.main()
