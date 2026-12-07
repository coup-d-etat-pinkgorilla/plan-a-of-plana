import hashlib
import json
from pathlib import Path
import unittest

from core.inventory_catalog import BY_KEY, catalog_payload, resolve_planning_resource


class InventoryKoreanNameTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture=json.loads((Path(__file__).parent/'fixtures/inventory_names_kr_v1.json').read_bytes())

    def test_all_88_material_labels_are_korean_and_keep_every_identity_field(self):
        for case in self.fixture['rows']:
            before=case['before'];current=BY_KEY[before['resource_key']].to_dict()
            with self.subTest(key=before['resource_key']):
                self.assertEqual(current['display_name'],case['display_name_kr'])
                self.assertEqual({k:v for k,v in current.items() if k!='display_name'},
                                 {k:v for k,v in before.items() if k!='display_name'})

    def test_historical_english_labels_still_resolve_to_the_same_resource(self):
        for case in self.fixture['rows']:
            before=case['before']
            with self.subTest(label=before['display_name']):
                self.assertEqual(resolve_planning_resource(before['display_name']).resource_key,before['resource_key'])
                self.assertEqual(resolve_planning_resource(case['display_name_kr']).resource_key,before['resource_key'])

    def test_complete_catalog_non_display_payload_is_unchanged(self):
        identity=[{k:v for k,v in row.items() if k!='display_name'} for row in catalog_payload()]
        raw=json.dumps(identity,sort_keys=True,ensure_ascii=False,separators=(',',':')).encode()
        self.assertEqual(hashlib.sha256(raw).hexdigest(),self.fixture['all_non_display_fields_sha256'])
