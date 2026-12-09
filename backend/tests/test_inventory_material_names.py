"""S5/P5: localize labels while preserving calculation identities and amounts."""
import hashlib
import json
from pathlib import Path
import unittest
from copy import deepcopy
from core.inventory_catalog import BY_KEY, CATALOG_REVISION, catalog_payload, resolve_planning_resource
from core.protocol_v1 import PlanningProtocolV1

ROOT = Path(__file__).resolve().parents[2]
BASE = json.loads((ROOT / 'backend/tests/fixtures/inventory_material_names_baseline.json').read_text(encoding='utf-8'))


def digest(value):
    return hashlib.sha256(json.dumps(value,sort_keys=True,ensure_ascii=False,separators=(',',':')).encode()).hexdigest()


class InventoryMaterialNameTests(unittest.TestCase):
    def test_83_names_are_korean_and_all_other_fields_are_preserved(self):
        self.assertEqual(83,len(BASE['rows']))
        for before in BASE['rows']:
            actual=BY_KEY[before['resource_key']].to_dict()
            self.assertTrue(any('\uac00' <= c <= '\ud7a3' for c in actual['display_name']))
            self.assertNotEqual(before['display_name'],actual['display_name'])
            self.assertEqual({k:v for k,v in before.items() if k!='display_name'},
                             {k:v for k,v in actual.items() if k!='display_name'})
        rows=catalog_payload();ids={r['resource_key'] for r in BASE['rows']}
        self.assertEqual(BASE['all_non_display_fields_sha256'],digest([{k:v for k,v in r.items() if k!='display_name'} for r in rows]))
        self.assertEqual(BASE['unaffected_rows_sha256'],digest([r for r in rows if r['resource_key'] not in ids]))
        self.assertNotEqual(BASE['catalog_revision'],CATALOG_REVISION)

    def test_known_game_names_and_historical_aliases(self):
        for key,name in {'Item_Icon_Material_Nebra_0':'네브라 디스크 조각',
                         'Item_Icon_WorkBook_PotentialMaxHP':'교양 체육 WB',
                         'Item_Icon_WorkBook_PotentialAttack':'교양 사격 WB',
                         'Item_Icon_WorkBook_PotentialHealPower':'교양 위생 WB'}.items():
            self.assertEqual(name,BY_KEY[key].display_name)
        for row in BASE['rows']:
            current=BY_KEY[row['resource_key']]
            for label in (row['display_name'],current.display_name,current.item_id):
                self.assertEqual(current.resource_key,resolve_planning_resource(label).resource_key)

    def test_only_reviewed_workbook_t1_aliases_resolve(self):
        for suffix in ('MaxHP','Attack','HealPower'):
            key=f'Item_Icon_WorkBook_Potential{suffix}'
            self.assertEqual(key,resolve_planning_resource(key+' T1').resource_key)
            self.assertIsNone(resolve_planning_resource(key+' T2'))
        # Gate 25-d U9: the ninth skill row is the secret note, one 비의서 row for all schools (None until 0.99.2).
        self.assertEqual('Item_Icon_SkillBook_Ultimate', resolve_planning_resource('Millennium Note T5').resource_key)
        self.assertIsNone(resolve_planning_resource('Millennium Note T6'))
        self.assertIsNone(resolve_planning_resource('Item_Icon_WorkBook_Unknown T1'))

    def test_source_binding_is_closed_and_reproducible(self):
        sidecar=json.loads((ROOT/'backend/data/inventory/v1/material-names-ko.json').read_text(encoding='utf-8'))
        self.assertEqual({r['item_id'] for r in BASE['rows']},set(sidecar['names']))
        self.assertEqual(set(sidecar['names']),{r['item_id'] for r in sidecar['bindings']})
        self.assertEqual(83,len({r['excel_id'] for r in sidecar['bindings']}))
        self.assertTrue(all(len(r['sha256'])==64 for r in sidecar['source_files']))

    def test_workbook_projection_resolves_icon_and_inventory_without_changing_gross_cost(self):
        fixture=json.loads((ROOT/'contracts/fixtures/planning_student_calculate_v1.json').read_text(encoding='utf-8'))
        request=deepcopy(fixture['cases'][2]['request'])
        key='Item_Icon_WorkBook_PotentialMaxHP'
        protocol=PlanningProtocolV1()
        empty=protocol.handle(request)['payload']
        request['payload']['inventory']={'version':1,'entries':[{'key':key,'item_id':key,'quantity':'2'}]}
        owned=protocol.handle(request)['payload']
        self.assertEqual(empty['totals'],owned['totals'])
        self.assertEqual(empty['credit_breakdown'],owned['credit_breakdown'])
        first=next(r for r in empty['resources'] if r['resource_key']==key)
        second=next(r for r in owned['resources'] if r['resource_key']==key)
        self.assertEqual('workbook',second['category'])
        self.assertEqual(key,second['item_id'])
        self.assertEqual('교양 체육 WB',second['display_name'])
        self.assertEqual(first['required'],second['required'])
        self.assertEqual(2,second['owned'])
        self.assertEqual(max(0,first['required']-2),second['shortage'])


if __name__=='__main__':unittest.main()
