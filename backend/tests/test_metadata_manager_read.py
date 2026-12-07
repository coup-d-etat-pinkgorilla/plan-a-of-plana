"""Synthetic MM A read contracts, facet oracles, isolation and closed failures."""
from copy import deepcopy
import io
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace as NS
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator, ValidationError
from tools import developer_tools as dev, metadata_manager_read as mm


def sample_model(**overrides):
    catalog = NS(students={
        'test_a': {'display_name': '가상 가', 'school': 'TEST', 'variant': None, 'template_name': 'test_a.png'},
        'test_b': {'display_name': '가상 나', 'school': 'TEST', 'variant': '가상 복장', 'template_name': 'test_b.png'},
        'test_c': {'display_name': '가상 다', 'variant': None}},
        forms={'test_b': [{'label': '가상 폼'}]}, jp_only_student_ids={'test_b'})
    items = [{'resource_key': key, 'item_id': raw, 'display_name': name, 'category': cat, 'family': None}
             for key, raw, name, cat in [('gift_a', 'Gift_A', '선물 가', 'present'),
                 ('gift_b', 'Gift_B', 'Gift B', 'present'), ('credits', None, '크레딧', 'credits'),
                 ('eligma', 'Item_Icon_SecretStone', '엘리그마', 'eligma')]]
    args = dict(catalog=catalog, items=items, refs={'test_a': [1], 'test_b': [2]},
        stats=NS(students={1: NS(relationship=NS(alternate_ids=(2,))), 2: NS(relationship=NS(alternate_ids=(1,)))}),
        assets={'assets/student_portraits/test_a.png', 'assets/item_icons/gift/Gift_A.png',
                'assets/item_icons/currency/Currency_Icon_Gold.png'},
        aliases={'schema_version': 1, 'revision': 7, 'by_student': {'test_a': ['  Same  NAME ', 'same name', '가'],
                                                                'test_b': ['same name']}},
        store={'state': 'disconnected', 'pins': {}, 'extracts': []},
        pins={'catalog': 'a'*64, 'stats': 'b'*64, 'aliases': 'c'*64, 'inventory': 'd'*64, 'bundled_catalog': True})
    args.update(overrides)
    return mm.ReadModel(**args)


def list_params(**changes):
    value = dict(query='', filter_ids=[], category_ids=[], cursor=None, limit=200)
    value.update(changes)
    return value


def request(method, params=None):
    return {'version': 1, 'method': mm.PREFIX+method, 'params': {} if params is None else params}


class MetadataManagerReadTests(unittest.TestCase):
    def test_all_nine_methods_have_synthetic_contract_fixtures(self):
        root = Path(__file__).resolve().parents[2]
        schema = json.loads((root/'contracts/developer-tools-metadata-read-v1.schema.json').read_text(encoding='utf-8'))
        fixture = json.loads((root/'contracts/fixtures/developer_tools_metadata_read_v1.json').read_text(encoding='utf-8'))
        Draft202012Validator.check_schema(schema)
        validator = Draft202012Validator(schema)
        self.assertEqual(mm.READS, {c['method'] for c in fixture['cases']})
        for case in fixture['cases']:
            with self.subTest(case=case['method']):
                validator.validate(case['request'])
                actual = mm.dispatch(case['request'], sample_model)
                self.assertEqual(case['response'], actual)
                specific = dict(schema, **{'$ref': '#/$defs/response_'+case['method'].replace('.', '_')})
                Draft202012Validator(specific).validate(actual)
                bad = deepcopy(actual); bad['result']['data']['unexpected'] = 1
                with self.assertRaises(ValidationError): Draft202012Validator(specific).validate(bad)
        for case in fixture['errors']:
            validator.validate(case['response'])
        bad = deepcopy(fixture['cases'][0]['response']); bad['result']['availability'] = 'unavailable'
        with self.assertRaises(ValidationError): validator.validate(bad)
        for bad in (request('status', {'extra': 1}), dict(request('status'), version=True)):
            with self.assertRaises(ValidationError): validator.validate(bad)

    def test_facets_keep_other_axis_and_ignore_own_selection(self):
        page = sample_model().handle('items.list', list_params(category_ids=['gift'], filter_ids=['missing_icon']))
        data = page['data']
        self.assertEqual(['gift_b'], [r['item_id'] for r in data['rows']])
        self.assertEqual({'gift': 1, 'currency': 1}, {f['id']: f['count'] for f in data['categories'] if f['id'] in ('gift', 'currency')})
        self.assertEqual({'missing_icon': 1, 'unknown': 2, 'non_korean': 1}, {f['id']: f['count'] for f in data['filters']})

    def test_facet_or_and_query_and_server_scopes(self):
        model = sample_model()
        data = model.handle('items.list', list_params(category_ids=['gift', 'currency'], filter_ids=['missing_icon', 'non_korean']))['data']
        self.assertEqual({'gift_b', 'eligma'}, {r['item_id'] for r in data['rows']})
        data = model.handle('students.list', list_params(server='jp', query='가상'))['data']
        self.assertEqual(['test_b'], [r['student_id'] for r in data['rows']])
        self.assertEqual([], data['categories'])
        data = model.handle('students.list', list_params(server='all', query='SAME NAME'))['data']
        self.assertEqual(2, data['total'])

    def test_cursor_paginates_without_losing_total_or_facets(self):
        model = sample_model(); params = list_params(limit=1)
        seen = []
        while True:
            data = model.handle('items.list', params)['data']
            self.assertEqual(4, data['total']); self.assertEqual(11, len(data['categories']))
            seen += [r['item_id'] for r in data['rows']]
            params['cursor'] = data['next_cursor']
            if params['cursor'] is None: break
        self.assertEqual(4, len(set(seen)))

    def test_cursor_rejects_different_snapshot_query_and_method(self):
        model = sample_model(); cursor = model.handle('items.list', list_params(limit=1))['data']['next_cursor']
        for target, method, params in [(sample_model(assets=set()), 'items.list', list_params(cursor=cursor)),
                (model, 'items.list', list_params(cursor=cursor, query='gift')),
                (model, 'students.list', list_params(cursor=cursor, server='all'))]:
            with self.subTest(method=method):
                self.assertEqual('StaleSnapshot', mm.dispatch(request(method, params), lambda: target)['error']['type'])

    def test_invalid_params_are_closed_validation(self):
        cases = [list_params(limit=True), list_params(limit=0), list_params(limit=201),
                 list_params(cursor='%%%'), list_params(filter_ids=['invented']), list_params(category_ids=['invented']),
                 list_params(query=[]), list_params(filter_ids='missing_icon'), dict(list_params(), extra=0)]
        for params in cases:
            with self.subTest(params=params):
                self.assertEqual('Validation', mm.dispatch(request('items.list', params), sample_model)['error']['type'])

    def test_alias_nfc_casefold_collision_and_no_autochoice(self):
        model = sample_model(); data = model.handle('students.aliases.index', {})['data']
        self.assertEqual(['Same NAME', '가'], model.aliases['test_a'])
        self.assertIn({'normalized': 'same name', 'student_ids': ['test_a', 'test_b']}, data['by_alias'])
        self.assertEqual(['가상 복장'], data['blocked_standalone'])
        self.assertFalse(data['blocked_standalone_verified'])
        detail = model.handle('students.aliases.get', {'student_id': 'test_a'})['data']
        self.assertEqual([{'alias': 'Same NAME', 'student_ids': ['test_a', 'test_b']}], detail['shared_with'])

    def test_absent_alias_file_is_known_empty_invalid_is_unavailable(self):
        self.assertEqual([], sample_model(aliases=None).handle('students.aliases.get', {'student_id': 'test_a'})['data']['aliases'])
        for aliases in ({}, {'schema_version': 1, 'revision': True, 'by_student': {}},
                        {'schema_version': 1, 'revision': 1, 'by_student': {'unknown': ['a']}}):
            page = sample_model(aliases=aliases).handle('students.aliases.index', {})
            self.assertEqual('unavailable', page['availability']); self.assertIsNone(page['data'])

    def test_reason_codes_are_closed_for_all_pages(self):
        root=Path(__file__).resolve().parents[2]
        schema=json.loads((root/'contracts/developer-tools-metadata-read-v1.schema.json').read_text(encoding='utf-8'))
        expected={'catalog_unavailable','inventory_unavailable','aliases_unavailable','store_status_unavailable',
            'blocked_standalone_review_pending','checks_not_implemented','field_provenance_unverified',
            'shared_relations_unverified','source_verification_unavailable','verification_incomplete'}
        self.assertEqual(expected,set(schema['$defs']['unavailable_reason']['enum']))
        self.assertEqual(expected,mm.UNAVAILABLE_REASONS)
        for method in mm.READS:
            name=method.replace('.','_')
            validator=Draft202012Validator({'$defs':schema['$defs'],'$ref':'#/$defs/page_'+name})
            for reason in expected:
                validator.validate(sample_model().unavailable(reason))
            for availability,data in [('unavailable',None),('partial',{})]:
                bad=sample_model().page(data,['verification_incomplete'],availability)
                bad['unavailable_reasons']=['future_unknown_reason']
                with self.assertRaises(ValidationError): validator.validate(bad)
        with self.assertRaises(mm.ReadError) as error:
            sample_model().unavailable('future_unknown_reason')
        self.assertEqual('Internal',error.exception.kind)

    def test_blocked_names_exclude_combat_labels_and_never_split_student_names(self):
        model=sample_model()
        model.catalog.forms['test_a']=[{'label':'1'},{'label':'2'},{'label':'폼 이름'}]
        model.catalog.students['test_a']['display_name']='수영복 미카'
        model.catalog.students['test_c']['variant']=' 가상   복장 '
        data=model.alias_index()['data']
        self.assertEqual(['가상 복장'],data['blocked_standalone'])
        self.assertFalse(data['blocked_standalone_verified'])

    def test_snapshot_pins_assets_aliases_and_store_state(self):
        base = sample_model().snapshot
        for overrides in ({'pins': {'catalog': 'e'*64}}, {'assets': set()}, {'aliases': None}, {'store': None}):
            self.assertNotEqual(base, sample_model(**overrides).snapshot)
        self.assertEqual(base, sample_model().snapshot)

    def test_jp_absence_unknown_and_no_physical_provenance_claim(self):
        rows = sample_model().handle('students.list', list_params(server='all'))['data']['rows']
        a = next(r for r in rows if r['student_id'] == 'test_a')
        self.assertEqual('unknown', a['jp']); self.assertEqual('unverified', a['source']['state'])
        portrait = next(v for v in a['completeness'] if v['slot'] == 'portrait')
        self.assertEqual('unknown', portrait['status']['kind'])
        self.assertEqual('present', a['portrait']['availability'])
        self.assertIsNone(a['last_change_fields'])

    def test_forms_use_explicit_stat_relations_not_names(self):
        data = sample_model().handle('students.forms.get', {'student_id': 'test_a'})['data']
        self.assertEqual({'test_a', 'test_b'}, {r['student_id'] for r in data['members']})
        self.assertEqual([True, None, None, None], [r['shared'] for r in data['shares']])
        data = sample_model(refs={}, stats=None).handle('students.forms.get', {'student_id': 'test_a'})['data']
        self.assertEqual(['test_a'], [r['student_id'] for r in data['members']]); self.assertIsNone(data['group_id'])

    def test_basic_is_allowlisted_scalar_and_never_promotes_source(self):
        model = sample_model(); model.catalog.students['test_a'].update(raw_blob='DO_NOT_EXPOSE',
            future_secret='DO_NOT_EXPOSE', equipment_slot_1={'nested': 'DO_NOT_EXPOSE'})
        page = model.handle('students.basic.get', {'student_id': 'test_a'})
        self.assertNotIn('DO_NOT_EXPOSE', json.dumps(page))
        for row in page['data']['fields']:
            self.assertEqual('unverified', row['field']['source']['state'])
            self.assertEqual([], row['comparisons']); self.assertEqual([], row['origin'])
        self.assertIsNone(next(r for r in page['data']['fields'] if r['id']=='equipment_slot_1')['field']['value'])

    def test_writes_disabled_and_unknown_status_not_pass(self):
        model = sample_model()
        self.assertTrue(all(not v['enabled'] and v['disabled_reason'] for v in model.handle('capabilities', {})['data'].values()))
        self.assertEqual('unknown', model.handle('status', {})['data']['release_readiness']['kind'])
        data = model.handle('sources.get', {})['data']
        for key in ('latest', 'behind_count', 'key_present', 'checked_snapshot_id'): self.assertIsNone(data[key])
        self.assertTrue(data['path_redacted'])
        self.assertTrue(all(row['status']['kind']=='unknown' for row in data['generated']+data['checks']))
        page=sample_model(store=None).handle('sources.get',{})
        self.assertEqual('unavailable',page['availability']); self.assertIsNone(page['data'])

    def test_missing_catalog_unavailable_vs_unknown_student_not_found(self):
        for method in ('students.list', 'items.list'):
            params = list_params(**({'server': 'all'} if method.startswith('students') else {}))
            page = sample_model(catalog=None).handle(method, params)
            self.assertEqual('unavailable', page['availability']); self.assertIsNone(page['data'])
        self.assertEqual('NotFound', mm.dispatch(request('students.basic.get', {'student_id': 'missing'}), sample_model)['error']['type'])
        self.assertEqual('Unavailable', mm.dispatch(request('students.basic.get', {'student_id': 'test_a'}), lambda: sample_model(catalog=None))['error']['type'])

    def test_new_envelope_rejects_coercion_extra_keys_and_writes(self):
        for req in (dict(request('status'), version=True), dict(request('status'), params=None),
                    dict(request('status'), extra=1), request('students.basic.get', {'student_id': '../outside'})):
            self.assertEqual('Validation', mm.dispatch(req, sample_model)['error']['type'])
        self.assertEqual('NotFound', mm.dispatch(request('students.aliases.apply'), sample_model)['error']['type'])

    def test_unexpected_error_redacts_exception_details(self):
        def fail(): raise OSError('PRIVATE_ABSOLUTE_PATH_AND_KEY')
        reply = mm.dispatch(request('status'), fail)
        self.assertEqual('Internal', reply['error']['type']); self.assertNotIn('PRIVATE', json.dumps(reply))

    def test_namespace_main_never_runs_user_migration(self):
        output = io.StringIO()
        with patch.object(mm, 'load_model', return_value=sample_model()), \
             patch('core.user_state_migration.ensure_default_user_root', side_effect=AssertionError('MIGRATION_FORBIDDEN')), \
             patch.object(dev.sys, 'stdin', io.StringIO(json.dumps(request('status')))), patch.object(dev.sys, 'stdout', output):
            self.assertEqual(0, dev.main())
        self.assertTrue(json.loads(output.getvalue())['ok'])

    def test_legacy_dispatch_does_not_load_new_reader(self):
        with patch.object(mm, 'load_model', side_effect=AssertionError('ISOLATION')), \
             patch.dict(dev.METHODS, {'metadata.list': lambda _: {'legacy': True}}):
            reply = dev.dispatch({'version': 1, 'method': 'metadata.list', 'params': None, 'extra': True})
        self.assertEqual({'legacy': True}, reply['result'])

    def test_loader_missing_malformed_inputs_create_no_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); catalog = root/'catalog.json'
            for raw in ('[]', '{bad', '{}'):
                catalog.write_text(raw, encoding='utf-8')
                before = {str(p.relative_to(root)): p.read_bytes() for p in root.rglob('*') if p.is_file()}
                model = mm.load_model(root, catalog)
                self.assertIsNone(model.catalog)
                self.assertIsNone(model.store)
                after = {str(p.relative_to(root)): p.read_bytes() for p in root.rglob('*') if p.is_file()}
                self.assertEqual(before, after)


if __name__ == '__main__': unittest.main()
