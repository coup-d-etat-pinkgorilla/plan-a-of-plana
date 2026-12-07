"""MM B real handlers against approved v2 and read-only boundary oracles."""
from copy import deepcopy
import base64
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator
from core.recognition_asset_extract import EXTRACTOR_VERSION
from tools import metadata_manager_read_b as mm
from tools import metadata_manager_preview as preview
from tools import metadata_manager_growth as growth
from test_metadata_manager_read import sample_model

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = json.loads((ROOT/'contracts/developer-tools-metadata-read-b-v1.schema.json').read_text(encoding='utf-8'))


def request(method, **params):
    if method in ('installations.links.get', 'recognition.get', 'changes.get'):
        params = dict(query='', filter_ids=[], category_ids=[], cursor=None, limit=20, **params)
        if method == 'recognition.get':
            params = dict(resolution_id='1280x720', preview_id=None, snapshot_id=None, **params)
        if method == 'changes.get': params.setdefault('base_id', None)
    if method.startswith('students.'): params.setdefault('student_id', 'test_a')
    return dict(version=1, method='metadata.manager.'+method, params=params)


def validator(method, prefix='response'):
    return Draft202012Validator({'$ref':'#/$defs/'+prefix+'_'+method.replace('.','_'), '$defs':SCHEMA['$defs']})


def model(**kwargs):
    base = sample_model()
    base.catalog.gift_affinities = {'test_a':dict(preferred_tags=['a'],unique_tags=['b'])}
    return mm.ReadModel(base, **kwargs)


class ReadTests(unittest.TestCase):
    def test_registered_comparison_targets_and_synthetic_digits(self):
        from tools import metadata_manager_targets as t
        for purpose, expected in [('student-template','student_portrait'),
                                  ('student-basic-level-digit-template','student_level'),
                                  ('student-level-template','level_menu'),
                                  ('inventory-template','inventory_grid'),
                                  ('inventory-detail-icon','inventory_detail_icon')]:
            self.assertEqual(t.target_for(dict(kind='registered', raw=dict(purpose=purpose))), 'target.'+expected)
        for field in ('student_level','weapon_level','relationship_rank'):
            entry=dict(kind='registered',raw=dict(purpose='student-synthetic-digit-template',numeric_field=field))
            self.assertEqual(t.target_for(entry),'target.'+field)
            self.assertTrue(t.is_synthetic(entry))
        self.assertEqual(t.target_for(dict(kind='registered',raw=dict(purpose='future-purpose'))),'target.other')

    def test_all_nine_method_specific_shapes(self):
        m = model()
        for method in mm.READS:
            with self.subTest(method=method):
                req = request(method)
                validator(method, 'request').validate(req)
                response = mm.dispatch(req, lambda:m)
                self.assertTrue(response['ok'], response)
                validator(method).validate(response)

    def test_invalid_request_rejected_before_io(self):
        for method in mm.READS:
            for key,value in [('extra',1),('version',True),('params',None)]:
                req=request(method);req[key]=value
                with self.subTest(method=method,key=key):
                    response=mm.dispatch(req,lambda:self.fail('factory called'))
                    self.assertEqual(response['error']['type'],'Validation')
        for method in ('installations.links.get','recognition.get','changes.get'):
            for key,value in [('limit',True),('limit',201),('query','x'*201),('cursor','x'*2049),('filter_ids',[1]),('category_ids',None)]:
                req=request(method);req['params'][key]=value
                self.assertEqual(mm.dispatch(req,lambda:self.fail('factory called'))['error']['type'],'Validation')

    def test_preview_binding_validation(self):
        for key,value in [('resolution_id','synthetic_a'),('preview_id','../private'),('snapshot_id','bad')]:
            req=request('recognition.get');req['params'][key]=value
            self.assertEqual(mm.dispatch(req,lambda:self.fail('factory called'))['error']['type'],'Validation')
        req=request('recognition.get');req['params']['preview_id']='valid'
        self.assertEqual(mm.dispatch(req,lambda:self.fail('factory called'))['error']['type'],'Validation')
        req['params']['snapshot_id']='a'*64
        self.assertEqual(mm.dispatch(req,model)['error']['type'],'StaleSnapshot')

    def test_detail_reuses_a(self):
        m=model(); data=m.handle('students.detail.get',dict(student_id='test_a'))['data']
        self.assertEqual(data['basic'],m.base.handle('students.basic.get',dict(student_id='test_a'))['data'])
        self.assertEqual(data['forms'],m.base.handle('students.forms.get',dict(student_id='test_a'))['data'])
        self.assertEqual(data['history'],[])

    def test_gifts_points_not_invented_tiers(self):
        m=model(gifts={1:dict(tags=['a','b','c'],exp_value=20)},common_tags=['c'],gift_identities={1:('gift_a','선물 가','SR')})
        data=m.handle('students.gifts.get',dict(student_id='test_a'))['data']
        self.assertEqual(data['unclassified'][0]['favor'],80)
        self.assertTrue(all(not t['gifts'] for t in data['tiers']))
        self.assertEqual([t['collapsed'] for t in data['tiers']],[False,False,False,True])
        self.assertIsNone(data['shared_with'])
        self.assertIsNone(m.handle('students.gifts.get',dict(student_id='test_c'))['data']['unclassified'][0]['favor'])
        validator('students.gifts.get').validate(dict(version=1,ok=True,result=m.handle('students.gifts.get',dict(student_id='test_a'))))

    def test_detail_ui_assets_follow_catalog_and_actual_eleph_filename(self):
        m=model()
        portrait='assets/student_portraits/test_a_form_1.png'
        eleph='assets/student_elephs/Item_Icon_SecretStone_test_a.png'
        m.base.catalog.students['test_a']['template_name']='test_a_form_1.png'
        m.base.assets=frozenset((portrait,eleph))
        m.documents={'asset-map.json':{'assets':[dict(plannerPath='frontend/'+eleph,
            addressKey='synthetic-eleph',bundle='synthetic-bundle',textureName='synthetic-texture')]}}
        page=m.handle('students.detail.get',dict(student_id='test_a'))
        assets=page['data']['assets']
        self.assertEqual([r['preview']['relative_path'] for r in assets],[portrait,eleph])
        self.assertTrue(all(r['preview']['availability']=='present' for r in assets))
        self.assertEqual(assets[1]['address_key'],'synthetic-eleph')
        self.assertEqual(page['data']['bundles'][0]['texture'],'synthetic-texture')
        self.assertEqual(page['data']['basic']['student_id'],'test_a')
        validator('students.detail.get').validate(dict(version=1,ok=True,result=page))

    def test_detail_missing_or_unsafe_portrait_is_not_invented(self):
        for name in (None,'../test_a.png','nested/test_a.png',5):
            with self.subTest(name=name):
                m=model();m.base.catalog.students['test_a']['template_name']=name
                page=m.handle('students.detail.get',dict(student_id='test_a'))
                self.assertIsNone(page['data']['assets'][0]['preview'])
                self.assertEqual(page['data']['assets'][1]['preview']['availability'],'missing')
                validator('students.detail.get').validate(dict(version=1,ok=True,result=page))

    def test_no_evidence_stays_unknown(self):
        m=model()
        update=m.handle('update.plan.get',{})['data']
        self.assertEqual(len(update['steps']),9)
        self.assertTrue(all(s['state']=='unknown' and s['executable'] is False for s in update['steps']))
        release=m.handle('release.plan.get',{})['data']
        self.assertIsNone(release['artifacts']);self.assertIsNone(release['built_at'])
        self.assertTrue(all(b['checked'] is None for b in release['bundles']))
        changes=m.handle('changes.get',request('changes.get')['params'])['data']
        self.assertEqual(changes['bases'],[]);self.assertIsNone(changes['base_id']);self.assertIsNone(changes['total'])

    def test_link_paging_facets_search_and_staleness(self):
        docs={'asset-map.json':{'assets':[dict(plannerPath=f'frontend/assets/{name}.png',role=role,source=src,addressKey=addr)
              for name,role,src,addr in [('alpha','ui','manual',None),('beta','recognition','catalog','icon_beta'),('gamma','ui','catalog','icon_gamma')]]}}
        m=model(documents=docs);params=request('installations.links.get')['params'];params['limit']=1
        data=m.handle('installations.links.get',params)['data'];self.assertEqual(data['total'],3)
        seen={data['rows'][0]['id']}
        while data['next_cursor']:
            params['cursor']=data['next_cursor'];data=m.handle('installations.links.get',params)['data']
            self.assertNotIn(data['rows'][0]['id'],seen);seen.add(data['rows'][0]['id'])
        self.assertEqual(len(seen),3)
        params.update(cursor=None,category_ids=['ui'])
        data=m.handle('installations.links.get',params)['data']
        self.assertEqual(data['total'],2)
        self.assertEqual({f['id']:f['count'] for f in data['filters']},dict(unknown=2,manual=1,mapped=1))
        params['cursor']=data['next_cursor'];params['query']='gamma'
        with self.assertRaises(mm.ReadError) as ctx:m.handle('installations.links.get',params)
        self.assertEqual(ctx.exception.kind,'StaleSnapshot')
        params.update(cursor='invalid',query='')
        with self.assertRaises(mm.ReadError) as ctx:m.handle('installations.links.get',params)
        self.assertEqual(ctx.exception.kind,'Validation')

    def test_growth_missing_cells_and_independent_totals(self):
        categories=growth.tables_for('test_a',{}, {}, {}, {}, [], None)
        self.assertEqual([c['id'] for c in categories],[k for k,_ in growth.CATEGORIES])
        table=next(c for c in categories if c['id']=='ex_skill')['tables'][0]
        self.assertEqual(table['rows'][0]['credit'],dict(state='missing',value=None))
        self.assertIsNone(table['sum'])
        self.assertEqual(growth.cell(0),dict(state='value',value=0))
        self.assertEqual(growth.cell(None,unused=True),dict(state='not_used',value=None))

    def test_growth_delta_and_no_cross_category_sum(self):
        docs={'reference_tables.json':dict(credit_table_ex=dict(rows=[{'EX Lv':1,'크레딧 필요량(누적)':''},
              {'EX Lv':2,'크레딧 필요량(누적)':80000},{'EX Lv':3,'크레딧 필요량(누적)':580000}]))}
        meta=dict(mapped_skill_ex_material_rows=[{'BD':2},{'BD':3,'재료':4}])
        cats=growth.tables_for('test_a',meta,{},docs,{},[],None)
        table=next(c for c in cats if c['id']=='ex_skill')['tables'][0]
        self.assertEqual([r['credit']['value'] for r in table['rows'][:2]],[80000,500000])
        self.assertEqual(table['rows'][0]['cells'][1],dict(state='not_used',value=None))
        self.assertEqual(table['rows'][2]['cells'][1],dict(state='missing',value=None))
        self.assertTrue(all(t['sum'] is None for c in cats for t in c['tables']))

    def test_developer_dispatch_routes_without_legacy_writer(self):
        from tools import developer_tools as dev
        m=model()
        with patch.object(mm,'load_model',return_value=m) as load, patch('core.user_state_migration.ensure_default_user_root',side_effect=AssertionError('migration')):
            for method in mm.READS:
                response=dev.dispatch(request(method))
                self.assertTrue(response['ok'],response)
            self.assertEqual(load.call_count,9)
            with patch('sys.stdin',io.StringIO(json.dumps(request('overview.get')))),patch('sys.stdout',io.StringIO()) as out:
                self.assertEqual(dev.main(),0)
                self.assertTrue(json.loads(out.getvalue())['ok'])

    def test_unknown_method_and_failures_are_sanitized(self):
        result=mm.dispatch(request('unknown.get'),lambda:self.fail('factory called'))
        self.assertEqual(result['error']['type'],'NotFound')
        result=mm.dispatch(request('overview.get'),lambda:(_ for _ in ()).throw(RuntimeError('C:/private/user')))
        self.assertEqual(result['error']['type'],'Internal')
        self.assertNotIn('private',str(result))

    def test_mapping_proxy_inputs(self):
        from types import MappingProxyType
        m=model(gift_identities=MappingProxyType({1:('gift_a','선물','SR')}),bond_data=(((15,),),MappingProxyType({1:1})))
        self.assertIsInstance(m.snapshot,str)

    def test_approved_fixture_and_schema_rejection(self):
        fixture=json.loads((ROOT/'contracts/fixtures/developer_tools_metadata_read_b_v1.json').read_text(encoding='utf-8'))
        for case in fixture['cases']:
            method=case['request']['method'].removeprefix('metadata.manager.')
            validator(method,'request').validate(case['request'])
            response=case['response']
            if response['ok']:validator(method).validate(response)


class PreviewTests(unittest.TestCase):
    def setUp(self):
        from PIL import Image
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name);self.derived=self.root/'derived';self.child=self.derived/('a'*16)
        self.child.mkdir(parents=True);self.registered=self.root/'registered';self.registered.mkdir()
        self.manifest=dict(extractor_version=EXTRACTOR_VERSION,catalog_sha256='a'*64,bundle_revision='42',icons={},sprites={},fonts={})
        for section,names in [('icons',['Equipment_Test','Equipment_Test_Piece','Item_Test']),
                              ('sprites',['Card_Item_Bg_'+r for r in ('N','R','SR','SSR','C')])]:
            for i,name in enumerate(names):
                p=self.child/(name+'.png')
                with Image.new('RGBA',(32,32),(20+i*20,50,200,190)) as im:
                    im.save(p);pixel=hashlib.sha256(im.tobytes()).hexdigest()
                self.manifest[section][name]=dict(path=p.name,sha256=hashlib.sha256(p.read_bytes()).hexdigest(),pixel_sha256=pixel)
        rarity=dict(items={'Item_Test':dict(category='Favor',rarity='SR')},equipment={'Equipment_Test':dict(category='Hat',rarity='SSR')})
        raw=json.dumps(rarity).encode();(self.child/'item-rarity.json').write_bytes(raw)
        self.manifest['rarity_sha256']=hashlib.sha256(raw).hexdigest()
        (self.child/'manifest.json').write_text(json.dumps(self.manifest),encoding='utf-8')
        raw=(self.child/'Item_Test.png').read_bytes();(self.registered/'registered.png').write_bytes(raw)
        (self.registered/'manifest.json').write_text(json.dumps(dict(version=1,assets=[dict(path='registered.png',sha256=hashlib.sha256(raw).hexdigest(),identity='test',scan_kind='student')],adaptive_samples=[dict(path='../never.png')])),encoding='utf-8')
        self.catalog=preview.PreviewCatalog(registered_root=self.registered,extracted_root=self.derived)

    def selected(self, representation='normalized_grid'):
        return next(r for r in self.catalog.rows('1280x720') if r['identity']=='Equipment_Test' and r['representation']==representation)

    def test_target_filter_intersection_paging_counts_and_pixel_identity(self):
        m=model(preview=self.catalog)
        params=request('recognition.get')['params']
        params.update(category_ids=['target.inventory_grid'],limit=1)
        page=m.handle('recognition.get',params)
        validator('recognition.get').validate(dict(version=1,ok=True,result=page))
        data=page['data'];self.assertEqual(data['total'],2)
        first=data['templates'][0];self.assertEqual(first['representation'],'normalized_grid')
        params['cursor']=data['next_cursor'];data=m.handle('recognition.get',params)['data']
        self.assertEqual(data['templates'][0]['representation'],'normalized_grid')
        self.assertNotEqual(data['templates'][0]['id'],first['id']);self.assertIsNone(data['next_cursor'])
        params['category_ids']=['target.inventory_detail_icon']
        with self.assertRaises(mm.ReadError) as ctx:m.handle('recognition.get',params)
        self.assertEqual(ctx.exception.kind,'StaleSnapshot')
        params.update(cursor=None,category_ids=['equipment','target.inventory_detail_icon'],filter_ids=['synthetic'])
        page=m.handle('recognition.get',params);data=page['data']
        self.assertEqual(data['total'],1)
        self.assertEqual(data['templates'][0]['id'],self.selected('detail')['id'])
        counts={f['id']:f['count'] for f in data['template_categories']}
        self.assertEqual(counts['target.inventory_grid'],1)
        self.assertEqual(counts['items'],1)
        self.assertEqual(counts['student'],0)
        params.update(preview_id=data['templates'][0]['id'],snapshot_id=m.snapshot)
        self.assertEqual(m.handle('recognition.get',params)['data']['preview']['image'],self.catalog.image(params['preview_id']))

    def test_registered_synthetic_digits_can_be_grouped_with_direct_level_templates(self):
        manifest=json.loads((self.registered/'manifest.json').read_text())
        base=manifest['assets'][0]
        definitions=[('synth','student-synthetic-digit-template','student_level'),
                     ('direct','student-basic-level-digit-template',None),
                     ('weapon','student-synthetic-digit-template','weapon_level'),
                     ('menu','student-level-template',None)]
        for key,purpose,field in definitions:
            (self.registered/(key+'.png')).write_bytes((self.registered/'registered.png').read_bytes())
            manifest['assets'].append(dict(base,path=key+'.png',purpose=purpose,numeric_field=field))
        (self.registered/'manifest.json').write_text(json.dumps(manifest))
        catalog=preview.PreviewCatalog(registered_root=self.registered)
        m=model(preview=catalog);params=request('recognition.get')['params']
        params['category_ids']=['target.student_level']
        data=m.handle('recognition.get',params)['data'];self.assertEqual(data['total'],2)
        params['filter_ids']=['synthetic']
        data=m.handle('recognition.get',params)['data'];self.assertEqual(data['total'],1)
        self.assertEqual(data['templates'][0]['label'],'synth')
        validator('recognition.get').validate(dict(version=1,ok=True,result=m.handle('recognition.get',params)))

    def test_png_matches_production_generator_and_no_writes(self):
        from core.recognition_asset_extract import AssetCache
        from core.recognition_synth import synthesize
        before={p.relative_to(self.root).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in self.root.rglob('*') if p.is_file()}
        for representation in ('normalized_grid','detail'):
            row=self.selected(representation);image=self.catalog.image(row['id'])
            result=synthesize(AssetCache(self.child,self.manifest),json.loads((self.child/'item-rarity.json').read_text()),profile='equipment',identities=['Equipment_Test'],glyph_sizes=())
            try:
                bank=result.tiles if representation=='normalized_grid' else result.details
                self.assertEqual(image,preview.png_image(bank['Equipment_Test']))
            finally:result.close()
            raw=base64.b64decode(image['data']);self.assertEqual(hashlib.sha256(raw).hexdigest(),image['sha256'])
        row=self.selected();self.assertEqual(row['recipe']['background_key'],'Card_Item_Bg_SSR')
        self.assertEqual(row['recipe']['icon_key'],'Equipment_Test_Piece')
        after={p.relative_to(self.root).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in self.root.rglob('*') if p.is_file()}
        self.assertEqual(before,after)

    def test_preview_off_page_and_failure_do_not_change_page(self):
        m=model(preview=self.catalog);params=request('recognition.get')['params']
        params['query']='no such row';plain=m.handle('recognition.get',params)
        params.update(preview_id=self.selected()['id'],snapshot_id=m.snapshot)
        selected=m.handle('recognition.get',params)
        self.assertEqual(selected['data']['templates'],[])
        self.assertIsNotNone(selected['data']['preview']['image'])
        self.assertEqual(selected['data']['categories'],plain['data']['categories'])
        self.assertEqual(selected['availability'],plain['availability'])
        validator('recognition.get').validate(dict(version=1,ok=True,result=selected))
        params['preview_id']='unknown_id';failed=m.handle('recognition.get',params)
        self.assertEqual(failed['unavailable_reasons'],plain['unavailable_reasons'])
        self.assertEqual(failed['data']['preview']['template_id'],'unknown_id')
        self.assertEqual(failed['data']['preview']['snapshot_id'],m.snapshot)
        self.assertEqual(failed['data']['preview']['unavailable_reasons'],['template_preview_unavailable'])
        validator('recognition.get').validate(dict(version=1,ok=True,result=failed))

    def test_no_image_generation_for_listing(self):
        with patch.object(self.catalog,'image',side_effect=AssertionError('generated list')):
            m=model(preview=self.catalog);m.handle('recognition.get',request('recognition.get')['params'])

    def test_corrupt_and_escaping_inputs_fail_locally(self):
        row=self.selected();(self.child/'Equipment_Test_Piece.png').write_bytes(b'corrupt')
        result=self.catalog.preview(row['id'],'a'*64);self.assertIsNone(result['image'])
        for path in ('../private.png','C:/private.png','/private.png','a\\b.png','a/./b.png'):
            with self.subTest(path=path),self.assertRaises(ValueError):preview.safe_path(self.child,path)

    def test_stale_derived_manifest_and_limits(self):
        row=self.selected();(self.child/'manifest.json').write_text('{}')
        self.assertIsNone(self.catalog.preview(row['id'],'a'*64)['image'])
        from PIL import Image
        with Image.new('RGBA',(1025,1025)) as im:
            with self.assertRaises(ValueError):preview.png_image(im)

    def test_decoder_exception_is_preview_only(self):
        from PIL import Image
        m=model(preview=self.catalog);params=request('recognition.get')['params']
        plain=m.handle('recognition.get',params)
        params.update(preview_id=self.selected()['id'],snapshot_id=m.snapshot)
        for error in (Image.DecompressionBombError('private details'),RuntimeError('private details')):
            with self.subTest(error=type(error).__name__),patch.object(self.catalog,'image',side_effect=error):
                result=m.handle('recognition.get',params)
                self.assertEqual(result['availability'],plain['availability'])
                self.assertEqual(result['unavailable_reasons'],plain['unavailable_reasons'])
                self.assertEqual(result['data']['preview']['unavailable_reasons'],['template_preview_unavailable'])
                self.assertNotIn('private',str(result))

    def test_external_registered_source_does_not_claim_bundled_path(self):
        row=next(r for r in self.catalog.rows('1280x720') if r['representation']=='registered_template')
        self.assertIsNone(row['source']['relative_ref'])

    def test_resolution_and_generated_sources(self):
        for res in preview.RESOLUTIONS:
            rows=self.catalog.rows(res)
            self.assertTrue(all(r['resolution_id']==res for r in rows))
            m=model(preview=self.catalog);params=request('recognition.get')['params'];params['resolution_id']=res
            validator('recognition.get').validate(dict(version=1,ok=True,result=m.handle('recognition.get',params)))
        self.assertEqual(self.selected()['source']['state'],'generated')
        self.assertNotIn('never',json.dumps(self.catalog.rows('1280x720')))


def changes_request(**params):
    return dict(version=1, method='metadata.manager.changes.get', params=dict(dict(
        query='', filter_ids=[], category_ids=[], cursor=None, limit=20, base_id=None), **params))


class AdditionTests(unittest.TestCase):
    """MMC D1b: ⑥ lists the JP item addition candidates of tools.metadata_manager_detect.

    Every case reads a synthetic lock, store and install (test_metadata_manager_detect.Sandbox) in its
    own temporary folder; the real lock, store, install and user folder are never opened.
    """

    def setUp(self):
        import test_metadata_manager_detect as td
        from tools import metadata_manager_detect as detect
        self.td, self.detect = td, detect
        self.box = td.Sandbox(self)

    def additions(self, box=None, **environ):
        box = box or self.box
        self.detect._CACHE.clear()
        return mm.load_additions(box.repo, dict({'BA_CLIENT_DATA_DIR': str(box.store)}, **environ))

    def changes(self, additions, *, records=None, **params):
        m = model(additions=additions, records=records)
        response = mm.dispatch(changes_request(**params), lambda: m)
        self.assertTrue(response['ok'], response)
        self.assertEqual([error.message for error in validator('changes.get').iter_errors(response)], [])
        return response['result']

    def test_item_candidates_become_change_rows_and_students_stay_out(self):
        new = self.box.new_version()
        adds = self.additions()
        self.assertEqual((adds['base'], adds['reasons']),
                         ({'id': new, 'label': f'{self.box.pin} → {new} · JP 추가 후보'}, []))
        page = self.changes(adds)
        self.assertEqual((page['availability'], page['unavailable_reasons']),
                         ('partial', ['change_history_unavailable']))
        data = page['data']
        self.assertEqual((data['bases'], data['base_id'], data['total']), ([adds['base']], new, 3))
        # CM 2026-11-23 23:12 + user 2026-11-24: student candidates have no id yet, so they are no change rows.
        self.assertEqual([(row['id'], row['kind'], row['level'], row['state']) for row in data['changes']],
                         [('cand.item.equipment.3', 'item', 'L2', 'pending'),
                          ('cand.item.present.5002', 'item', 'L1', 'pending'),
                          ('cand.item.tech_notes.6001', 'item', 'L1', 'pending')])
        equipment, gift, note = data['changes']
        shown = ('target', 'field', 'before', 'after', 'subject', 'target_mono', 'note_line', 'deleted', 'portrait',
                 'related', 'reason', 'status')
        self.assertEqual({key: gift[key] for key in shown}, {
            'target': f'{self.td.GIFT_NAME_JP} #5002', 'field': '새 아이템 추가 · 선물', 'before': None,
            'after': 'Item_Icon_Favor_Synthetic_2', 'subject': None, 'target_mono': False,
            'note_line': f'새 아이템 — 선물 · {self.td.GIFT_NAME_JP}', 'deleted': False, 'portrait': None, 'related': [],
            'reason': None, 'status': {'kind': 'warn', 'code': 'change_pending', 'text': '승인 대기'}})
        self.assertEqual((gift['source']['kind'], gift['source']['version_id'], gift['source']['relative_ref']),
                         ('exceldb-json', new, 'ItemExcel.json'))
        facts = {fact['id']: fact for fact in gift['facts']}
        self.assertEqual(list(facts), ['verification', 'item_key', 'name_jp', 'rarity', 'item_category', 'tags',
                                       'display_name_kr', 'icon', 'scan_template', 'exp_value'])
        # CF 5(d): the weaker store_internal check is said on the row a person approves.
        self.assertEqual((facts['verification']['value'], facts['verification']['status']['kind']),
                         ('새 쪽 저장소 자체 기록으로 검증 · 고정 쪽 저장소 자체 기록으로 검증', 'warn'))
        self.assertEqual((facts['item_key']['value'], facts['item_key']['mono']), ('Item_Icon_Favor_Synthetic_2', True))
        self.assertEqual((facts['tags']['value'], facts['tags']['note'], facts['tags']['status']['kind']),
                         ('BoxGift', 'gift-affinity', 'ok'))
        exp = facts['exp_value']
        self.assertEqual((exp['value'], exp['note'], exp['status']['kind']), (None, '사람', 'manual'))
        # G5H EQUIP-KEY plan 1: the equipment row is keyed (approval binds to the key) and its piece is a fact line.
        self.assertEqual((equipment['target'], equipment['field'], equipment['after'], equipment['target_mono']),
                         ('Equipment_Icon_Hat_Tier11 #3', '새 아이템 추가 · 장비', 'Equipment_Icon_Hat_Tier11', True))
        equipment_facts = {fact['id']: fact for fact in equipment['facts']}
        self.assertEqual(equipment_facts['verification']['value'],
                         '새 쪽 저장소 자체 기록으로 검증 · 고정 쪽 고정 기록(lock)으로 검증')
        self.assertEqual((equipment_facts['item_key']['value'], equipment_facts['item_key']['status']['text']),
                         ('Equipment_Icon_Hat_Tier11', '아이콘 이름의 마지막 성분 · 설계도 조각은 티어 키로 접음'))
        self.assertEqual((equipment_facts['piece_row']['value'], equipment_facts['piece_row']['note']),
                         ('#4 · Equipment_Icon_Hat_Tier11_Piece', 'EquipmentExcel.json'))
        self.assertNotIn('XB 확인 대기', {fact['note'] for fact in equipment['facts']})
        self.assertEqual((note['target'], note['target_mono'], note['note_line']),
                         ('Item_Icon_SkillBook_Synthetic_0 #6001', True,
                          '새 아이템 — 기술 노트 · Item_Icon_SkillBook_Synthetic_0'))
        found = mm.dispatch(changes_request(query='favor_synthetic_2'), lambda: model(additions=adds))
        self.assertEqual([row['id'] for row in found['result']['data']['changes']], ['cand.item.present.5002'])

    def test_no_new_version_keeps_the_empty_review(self):
        adds = self.additions()
        self.assertEqual((adds['base'], adds['rows'], adds['reasons']), (None, [], []))
        page = self.changes(adds)
        self.assertEqual(page['unavailable_reasons'], ['baseline_unavailable', 'change_history_unavailable'])
        data = page['data']
        self.assertEqual((data['bases'], data['base_id'], data['total'], data['changes']), ([], None, None, []))

    def test_detect_reasons_reach_the_review_under_their_names(self):
        self.box.new_version()
        elsewhere = mm.load_additions(self.box.base / 'elsewhere', {'BA_CLIENT_DATA_DIR': str(self.box.store)})
        self.assertEqual(elsewhere['reasons'], ['candidates_unavailable'])  # no lock
        no_store = self.additions(BA_CLIENT_DATA_DIR=str(self.box.base / 'no-store'))
        self.assertEqual(no_store['reasons'], ['candidates_unavailable'])
        missing = self.td.Sandbox(self, items=False)
        missing.new_version()
        adds = self.additions(missing)
        self.assertEqual(adds['reasons'], ['item_table_not_extracted'])
        self.assertEqual([(row['id'], row['level'], row['after']) for row in adds['rows']],
                         [('cand.item.equipment.3', 'L2', 'Equipment_Icon_Hat_Tier11'),
                          ('cand.item.present.5002', 'L2', None)])
        self.assertEqual(self.changes(adds)['unavailable_reasons'],
                         ['change_history_unavailable', 'item_table_not_extracted'])
        self.box.new_version('1.75.0', dll=b'SYNTHETIC-NOT-A-CLIENT dll 1.75\n')
        adds = self.additions()
        self.assertEqual((adds['base'], adds['reasons']), (None, ['candidate_versions_ambiguous']))
        self.assertEqual(self.changes(adds)['unavailable_reasons'],
                         ['baseline_unavailable', 'change_history_unavailable', 'candidate_versions_ambiguous'])
        self.td.write(self.box.repo / self.detect.REFS, b'{')
        self.assertEqual(self.additions()['reasons'], ['catalog_unavailable'])
        with patch.object(self.detect, 'candidates', side_effect=RuntimeError('detection fault')):
            self.assertEqual(self.additions(), {'base': None, 'rows': [], 'reasons': ['candidates_unavailable'],
                                                'snapshot': None})

    def test_every_detect_reason_has_a_review_reason_and_the_words_follow_the_labels(self):
        enum = set(SCHEMA['$defs']['b_page_reason']['enum'])
        for code in self.detect.CANDIDATE_REASONS:
            mapped = mm.ADDITION_REASONS.get(code, code)
            self.assertTrue(mapped is None or (mapped in mm.REASONS and mapped in enum), code)
        self.assertIn('item', SCHEMA['$defs']['b_change']['properties']['kind']['enum'])
        labels = json.loads((ROOT/'contracts/developer-tools-metadata-detect-v1.labels.json').read_text(
            encoding='utf-8'))
        self.assertEqual((mm.ITEM_CATEGORIES, mm.EMPTY_OWNERS, mm.VERIFICATIONS),
                         (labels['category'], labels['owner'], labels['verification']))

    def test_paging_crosses_detect_pages_from_one_snapshot(self):
        self.box.new_version()
        real = self.detect.candidates
        cursors = []

        def small_pages(context, params):
            cursors.append(params['cursor'])
            return real(context, dict(params, limit=1))
        with patch.object(self.detect, 'candidates', side_effect=small_pages):
            adds = self.additions()
        self.assertEqual(len(cursors), 3)
        self.assertEqual([row['id'] for row in adds['rows']],
                         ['cand.item.equipment.3', 'cand.item.present.5002', 'cand.item.tech_notes.6001'])

    def test_review_records_bind_to_the_key_and_show_the_state(self):
        self.box.new_version()
        adds = self.additions()
        gift = next(row for row in adds['rows'] if row['id'] == 'cand.item.present.5002')
        records = {'changes': {gift['id']: {'state': 'approved', 'reason': None, 'recorded_at': '2026-12-06T00:00:00Z',
                                            'subject_digest': mm.store.change_subject(gift)}}}
        rows = {row['id']: row for row in self.changes(adds, records=records)['data']['changes']}
        self.assertEqual((rows[gift['id']]['state'], rows[gift['id']]['status']),
                         ('approved', {'kind': 'ok', 'code': 'change_approved', 'text': '승인'}))
        plan = model(additions=adds, records=records).handle('release.plan.get', {})
        self.assertEqual(plan['data']['note_lines'], [f'새 아이템 — 선물 · {self.td.GIFT_NAME_JP}'])
        moved = deepcopy(adds)  # the same row with another key is another addition: the approval no longer applies
        next(row for row in moved['rows'] if row['id'] == gift['id'])['after'] = 'Item_Icon_Favor_Synthetic_9'
        rows = {row['id']: row for row in self.changes(moved, records=records)['data']['changes']}
        self.assertEqual((rows[gift['id']]['state'], rows[gift['id']]['status']['text']), ('pending', '승인 대기'))

    def test_base_selection(self):
        new = self.box.new_version()
        adds = self.additions()
        self.assertEqual(self.changes(adds, base_id=new)['data']['base_id'], new)
        wrong = mm.dispatch(changes_request(base_id='jp-9.9.9-deadbeef'), lambda: model(additions=adds))
        self.assertEqual(wrong['error']['type'], 'NotFound')
        empty = dict(base=None, rows=[], reasons=[], snapshot=None)
        none = mm.dispatch(changes_request(base_id=new), lambda: model(additions=empty))
        self.assertEqual(none['error']['type'], 'Validation')

    def test_approval_goes_through_the_existing_write_path(self):
        from tools import metadata_manager_write as w
        self.box.new_version()
        adds = self.additions()
        user = tempfile.TemporaryDirectory()
        self.addCleanup(user.cleanup)
        environ = {'BA_PLANNER_USER_DIR': user.name}

        def factory(method):
            records, pin, state = mm.records_inputs(environ)
            return model(additions=adds, records=records, records_state=state,
                         pins={} if pin is None else {'review_records': pin})

        def write(method, params):
            return w.dispatch({'version': 1, 'method': 'metadata.manager.' + method,
                               'params': dict(params, expected_snapshot_id=factory('changes.get').snapshot)},
                              root=Path(user.name), catalog_path=Path(user.name) / 'catalog.json', environ=environ,
                              b_factory=factory, clock=lambda: datetime(2026, 12, 6, tzinfo=timezone.utc))
        refused = write('changes.approve', {'change_ids': ['cand.item.equipment.3', 'cand.item.present.5002'],
                                            'reason': None})
        self.assertEqual(refused['error']['type'], 'Validation')  # bulk approval is L1 only; equipment is always L2
        approved = write('changes.approve', {'change_ids': ['cand.item.present.5002', 'cand.item.tech_notes.6001'],
                                             'reason': None})
        self.assertTrue(approved['ok'], approved)
        self.assertEqual([(row['id'], row['state'], row['reason']) for row in approved['result']['data']['changes']],
                         [('cand.item.present.5002', 'approved', '일괄'),
                          ('cand.item.tech_notes.6001', 'approved', '일괄')])
        held = write('changes.hold', {'change_id': 'cand.item.equipment.3', 'reason': '장비 키 대기'})['result']
        self.assertEqual((held['data']['change']['state'], held['data']['change']['status']['text']), ('held', '보류'))

    def test_load_model_reads_additions_only_for_review_reads_with_an_environment(self):
        user = tempfile.TemporaryDirectory()
        self.addCleanup(user.cleanup)
        environ = {'BA_PLANNER_USER_DIR': user.name}
        seen = []
        with patch.object(mm, 'load_additions', side_effect=lambda root, env: seen.append((root, env)) or None), \
                patch.object(mm.a, 'load_model', return_value=sample_model()):
            for method in ('changes.get', 'release.plan.get', 'overview.get', 'students.detail.get'):
                mm.load_model(self.box.repo, self.box.repo / 'catalog.json', method=method, environ=environ)
            mm.load_model(self.box.repo, self.box.repo / 'catalog.json', method='changes.get')
        self.assertEqual(seen, [(self.box.repo, environ)] * 2)

    def test_developer_tools_route_the_detection_reads(self):
        from tools import developer_tools as dev
        seen = []

        def fake(request, **kwargs):
            seen.append((request['method'], kwargs))
            return {'version': 1, 'ok': True, 'result': {}}
        with patch.object(self.detect, 'dispatch', side_effect=fake), \
                patch('core.user_state_migration.ensure_default_user_root', side_effect=AssertionError('migration')):
            for method in sorted(self.detect.METHODS):
                reply = dev.dispatch({'version': 1, 'method': 'metadata.manager.' + method, 'params': {}})
                self.assertTrue(reply['ok'])
        self.assertEqual([method for method, _kwargs in seen],
                         ['metadata.manager.' + method for method in sorted(self.detect.METHODS)])
        self.assertTrue(all(kwargs == {'root': dev.V7_DIR, 'environ': os.environ} for _method, kwargs in seen))


if __name__=='__main__':unittest.main()
