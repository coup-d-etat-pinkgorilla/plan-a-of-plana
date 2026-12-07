"""MTW2 closed contract, snapshot and read-only dispatch regression."""
import base64
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from PIL import Image
from jsonschema import Draft202012Validator
from tools import metadata_manager_generation as g
from tools.template_workbench_render import png_bytes

ROOT=Path(__file__).resolve().parents[2]


def request(**changes):
    params=dict(query='',filter_ids=[],target_ids=[],cursor=None,limit=20,preview_id=None,snapshot_id=None)
    params.update(changes)
    return dict(version=1,method=g.METHOD,params=params)


class GenerationTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        with Image.new('RGBA',(2,2),(255,0,0,255)) as image:raw=png_bytes(image)
        (self.root/'source.png').write_bytes(raw)
        self.ref=dict(root='registered',path='source.png',sha256=sha256(raw).hexdigest())
        self.rows=[]
        for target in g.LOCATIONS:
            field=target.removeprefix('target.')
            if field in g.EXISTING or field in g.MISSING:continue
            self.rows.append(dict(id='sample.'+field,target=field,label='검수 '+field,state='draft',
                basis='extracted_sprite_draft96x80_not_runtime_roi',recipe=dict(kind='sprite',
                size=[2,2],source=self.ref)))
        self.w=SimpleNamespace(rows=self.rows,roots=dict(registered=self.root,extracted=self.root),
            image=lambda row:Image.new('RGBA',(2,2),(255,0,0,255)))
        self.m=g.ReadModel(self.w,source_pins=[self.ref])

    def call(self, **params):
        result=g.dispatch(request(**params),lambda:self.m)
        errors=list(g.validator('response' if result['ok'] else 'error').iter_errors(result))
        self.assertFalse(errors,[(list(e.path),e.message[:120]) for e in errors[:2]])
        return result

    def test_contract_fixtures(self):
        v=Draft202012Validator(g.schema());v.check_schema(g.schema())
        f=json.loads((ROOT/'contracts/developer-tools-metadata-generation-v1.fixtures.json').read_text())
        for case in f['valid']:
            with self.subTest(case=case['name']):v.validate(case['instance'])
        for case in f['invalid']:
            with self.subTest(case=case['name']):self.assertFalse(v.is_valid(case['instance']))

    def test_invalid_requests_do_not_load(self):
        invalid=[None,{},dict(request(),version=True),dict(request(),version=1.0),dict(request(),extra=1)]
        for name,value in [('limit',True),('limit',1.0),('limit',201),('query','x'*201),('target_ids',['target.other']),
             ('target_ids',['target.star']*2),('filter_ids',['draft']*2),('cursor',''),('cursor','x'*2049),
             ('preview_id','bad/name'),('preview_id','valid'),('snapshot_id','bad')]:
            invalid.append(request(**{name:value}))
        for req in invalid:
            with self.subTest(req=req):
                r=g.dispatch(req,lambda:self.fail('IO before validation'))
                self.assertEqual(r['error']['type'],'Validation')

    def test_coverage_facets_and_non_mutation(self):
        before=deepcopy(self.w.rows)
        data=self.call()['result']['data']
        self.assertEqual(data['total'],26)
        self.assertEqual(len(data['coverage']),32)
        self.assertEqual(sum(sum(x['counts'].values()) for x in data['coverage']),26)
        self.assertEqual(sum(x['count'] for x in data['filters']),26)
        self.assertFalse(data['apply_supported'])
        self.assertEqual(before,self.w.rows)
        self.assertEqual(list(self.root.iterdir()),[self.root/'source.png'])

    def test_cursor_binds_query_and_snapshot(self):
        first=self.call(limit=2)['result']
        next_page=self.call(limit=2,cursor=first['data']['next_cursor'],snapshot_id=first['snapshot_id'])
        self.assertTrue(next_page['ok'])
        self.assertNotEqual(first['data']['rows'][0]['id'],next_page['result']['data']['rows'][0]['id'])
        changed=self.call(limit=2,cursor=first['data']['next_cursor'],snapshot_id=self.m.snapshot,query='different')
        self.assertEqual(changed['error']['type'],'StaleSnapshot')
        self.assertEqual(self.call(snapshot_id='a'*64)['error']['type'],'StaleSnapshot')
        bad=base64.urlsafe_b64encode(json.dumps(dict(snapshot=self.m.snapshot,scope='x',offset=True)).encode()).decode()
        self.assertEqual(self.call(cursor=bad,snapshot_id=self.m.snapshot)['error']['type'],'Validation')

    def test_nfkc_search_and_cross_filter(self):
        normal=self.call(query='sample.star')['result']['data']
        wide=self.call(query='ｓａｍｐｌｅ．ｓｔａｒ')['result']['data']
        self.assertEqual(normal,wide)
        data=self.call(target_ids=['target.star'],filter_ids=['draft'])['result']['data']
        self.assertEqual(data['total'],1)
        self.assertEqual(data['filters'][2]['count'],1)
        self.assertEqual(sum(c['count'] for c in data['categories']),26)

    def test_preview_is_independent_of_page_and_filter(self):
        chosen=self.rows[-1]['id']
        data=self.call(query='does not match',preview_id=chosen,snapshot_id=self.m.snapshot)['result']['data']
        self.assertEqual(data['rows'],[])
        preview=data['preview'];self.assertEqual(preview['template_id'],chosen)
        raw=base64.b64decode(preview['image']['data'],validate=True)
        self.assertEqual(sha256(raw).hexdigest(),preview['image']['sha256'])
        self.assertEqual(preview['snapshot_id'],self.m.snapshot)
        self.assertEqual(self.call(preview_id='absent',snapshot_id=self.m.snapshot)['error']['type'],'NotFound')

    def test_preview_failure_preserves_listing(self):
        before=self.call()['result']
        self.w.image=lambda row:(_ for _ in ()).throw(ValueError('private path'))
        after=self.call(preview_id=self.rows[0]['id'],snapshot_id=self.m.snapshot)['result']
        self.assertEqual(before['availability'],after['availability'])
        self.assertEqual(before['data']['rows'],after['data']['rows'])
        self.assertIsNone(after['data']['preview']['image'])
        self.assertNotIn('private path',json.dumps(after))

    def test_source_change_rejected_and_new_snapshot(self):
        (self.root/'source.png').write_bytes(b'changed')
        self.assertEqual(self.call()['error']['type'],'StaleSnapshot')
        changed=g.ReadModel(self.w,source_pins=[dict(self.ref,sha256='a'*64)])
        self.assertNotEqual(changed.snapshot,self.m.snapshot)

    def test_duplicate_ids_and_path_rejection(self):
        self.w.rows.append(deepcopy(self.rows[0]))
        with self.assertRaises(ValueError):g.ReadModel(self.w)
        for name in ('../source.png','/source.png','x\\source.png','a//source.png','./source.png'):
            with self.subTest(name=name),self.assertRaises(ValueError):
                g.check_reference(self.w.roots,dict(self.ref,path=name))

    def test_missing_inputs_and_no_absolute_path_disclosure(self):
        model=g.load_model(self.root/'missing',self.root/'missing')
        result=g.dispatch(request(),lambda:model)
        Draft202012Validator(g.schema()).validate(result)
        self.assertEqual(result['result']['availability'],'unavailable')
        self.assertNotIn(str(self.root),json.dumps(result))

    def test_runtime_comparison_equal_different_and_missing(self):
        f=json.loads((ROOT/'contracts/developer-tools-metadata-generation-v1.fixtures.json').read_text())
        raw=next(c['instance'] for c in f['valid'] if c['name']=='all_five_recipe_kinds')['result']['data']['rows'][0]
        row=dict(id='numeric.sample',target=raw['target'].removeprefix('target.'),label='sample',
            state='runtime_renderer',basis='core.student_numeric_renderer',recipe=deepcopy(raw['recipe']))
        row['recipe']['reference']=self.ref
        self.rows.append(row);self.m=g.ReadModel(self.w,source_pins=[self.ref])
        params=dict(query='numeric.sample')
        self.assertEqual(self.call(**params)['result']['data']['rows'][0]['runtime_parity'],'equal')
        self.w.image=lambda row:Image.new('RGBA',(2,2),(0,0,0,255))
        self.m=g.ReadModel(self.w,source_pins=[self.ref])
        self.assertEqual(self.call(**params)['result']['data']['rows'][0]['runtime_parity'],'different')
        self.w.image=lambda row:(_ for _ in ()).throw(ValueError('bad reference'))
        self.m=g.ReadModel(self.w,source_pins=[self.ref])
        self.assertEqual(self.call(**params)['result']['availability'],'unavailable')

    def test_developer_dispatch_uses_read_only_route(self):
        from tools import developer_tools
        with patch.object(g,'dispatch',return_value={'route':'generation'}) as call:
            self.assertEqual(developer_tools.dispatch(request()),{'route':'generation'})
            call.assert_called_once()

    def test_semantic_recipe_bounds(self):
        f=json.loads((ROOT/'contracts/developer-tools-metadata-generation-v1.fixtures.json').read_text())
        rows=next(c['instance'] for c in f['valid'] if c['name']=='all_five_recipe_kinds')['result']['data']['rows']
        for row in rows:g.check_row(row)
        mismatch=deepcopy(rows[0]);mismatch['target']='target.star'
        with self.assertRaises(ValueError):g.check_row(mismatch)
        compose=deepcopy(next(r for r in rows if r['recipe']['kind']=='compose'))
        compose['recipe']['layers'][0]['at']=[200,0]
        with self.assertRaises(ValueError):g.check_row(compose)


if __name__=='__main__':unittest.main()
