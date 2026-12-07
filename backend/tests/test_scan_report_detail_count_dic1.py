"""DIC1 shared Python/Dart summary contract and diagnostic preservation."""
from copy import deepcopy
from io import BytesIO
from pathlib import Path
import base64
import json
import unittest
from unittest.mock import patch
import zipfile

from jsonschema import Draft202012Validator

from core.inventory_catalog import SCAN_PROFILES, CATALOG_REVISION
from core.scan_report import REQUIRED_DETAIL_PROFILES, export_session, replay_zip, summarize
from tests import test_scan_report_x5 as x5

CONTEXT, evidence = x5.CONTEXT, x5.evidence

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = json.loads((ROOT/'contracts/fixtures/scan_report_detail_count_dic1_v1.json').read_bytes())


class DetailCountContractTests(unittest.TestCase):
    def test_profile_set_is_explicit_and_matches_supported_catalog(self):
        self.assertEqual(set(SCAN_PROFILES), REQUIRED_DETAIL_PROFILES)
        self.assertEqual(set(FIXTURE['required_detail_profiles']), REQUIRED_DETAIL_PROFILES)
        self.assertEqual(7, len(REQUIRED_DETAIL_PROFILES))

    def test_fixture_ids_are_unique(self):
        self.assertEqual(len(FIXTURE['cases']), len({case['id'] for case in FIXTURE['cases']}))


def contract_test(case):
    def test(self):
        snapshot = deepcopy(case['snapshot'])
        before = deepcopy(snapshot)
        actual = summarize(snapshot)
        self.assertEqual(case['expected'], {key: actual[key] for key in case['expected']})
        self.assertEqual(before, snapshot)
        self.assertIsNone(actual['limit_exceeded'])
        self.assertEqual('pending', actual['limit_calibration'])
        self.assertFalse(summarize(snapshot, case['expected'])['limit_exceeded'])
    return test


for case in FIXTURE['cases']:
    setattr(DetailCountContractTests, 'test_shared_'+case['id'], contract_test(case))


class DetailCountExportTests(unittest.TestCase):
    service = x5.ScanReportX5Tests.service

    def export_case(self, rows, entries):
        service = self.service('inventory', [{'payload':{'version':1,'catalog_revision':CATALOG_REVISION,'entries':[]},
                                             'evidence':rows}])
        item = service._sessions['session'].candidates['selected']
        item.payload['entries'] = entries
        before = deepcopy(service.snapshot('session',1))
        with patch('core.scan_report._safe_png',side_effect=AssertionError('No image decoding')):
            response = export_session(service,'session',1,['selected'],False,'',CONTEXT)
        raw = base64.b64decode(response['zip_base64'])
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            self.assertTrue(all(name.endswith('.json') for name in archive.namelist()))
            diagnostic = json.loads(archive.read('diagnostic.json'))
            self.assertNotIn(b'SECRET', archive.read('diagnostic.json'))
        self.assertEqual(before, service.snapshot('session',1))
        self.assertEqual(0, response['images_included'])
        self.assertTrue(replay_zip(raw)['same'])
        self.assertEqual(response['summary'], diagnostic['summary'])
        exported = {'terminal':'completed','scan_kind':'inventory','candidates':diagnostic['candidates']}
        self.assertEqual(response['summary']['fallback_cells'],summarize(exported)['fallback_cells'])
        return response, diagnostic

    def test_successful_required_id_keeps_entry_and_evidence_without_fallback(self):
        response, diagnostic = self.export_case(
            [evidence('entries[7].item_id','ok','inventory_detail_template'),
             evidence('entries[7].quantity','ok','inventory_detail_count')],
            [{'item_id':'synthetic_item','key':'synthetic_item','observed_slot':7,
              'inventory_scan_profile':'ooparts','quantity':'42','name':'SECRET_NAME'}])
        self.assertEqual(0,response['summary']['fallback_cells'])
        self.assertEqual(1,len(diagnostic['candidates'][0]['payload']['entries']))
        self.assertEqual(['inventory_detail_template'],[r['source'] for r in diagnostic['candidates'][0]['evidence']])

    def test_quantity_fallback_keeps_entry_even_without_detail_id_evidence(self):
        for source in ('inventory_detail_pitch','inventory_detail_item_bank'):
            with self.subTest(source=source):
                response, diagnostic = self.export_case(
                    [evidence('slots[9].quantity','ok',source)],
                    [{'item_id':'synthetic_item','key':'synthetic_item','observed_slot':9,
                      'inventory_scan_profile':'equipment','quantity':'42'}])
                self.assertEqual(1,response['summary']['fallback_cells'])
                self.assertEqual(1,len(diagnostic['candidates'][0]['payload']['entries']))
                self.assertEqual(source,diagnostic['candidates'][0]['evidence'][0]['source'])

    def test_shared_fixture_summary_responses_keep_strict_wire_schema(self):
        schema=json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        validator=Draft202012Validator(schema)
        for case in FIXTURE['cases']:
            with self.subTest(case=case['id']):
                validator.validate({'protocol':1,'id':'dic1','type':'response',
                    'method':'scanner.report.summary','payload':summarize(case['snapshot'])})


if __name__ == '__main__':
    unittest.main()
