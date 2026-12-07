from pathlib import Path
import json,tempfile,unittest
from unittest.mock import Mock
from jsonschema import Draft202012Validator
from core.application_protocol_v1 import ApplicationProtocolV1
from core.plana_assets import PlanaAssetsService

ROOT=Path(__file__).resolve().parents[2]


class PlanaProtocolTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(prefix='synthetic-plana-protocol-');self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        self.validator=Draft202012Validator(json.loads((ROOT/'contracts/plana-assets-v1.schema.json').read_bytes()))
        self.factory=Mock(return_value=None)
        service=PlanaAssetsService(self.root/'cache',game_finder=self.factory)
        self.app=ApplicationProtocolV1(storage_root=self.root/'repo',plana_service=service);self.addCleanup(self.app.close)

    def call(self,payload):
        request={'protocol':1,'type':'request','id':'plana','method':'plana.assets.status','payload':payload}
        response=self.app.handle(request);self.validator.validate(response);return response['payload']

    def test_status_is_read_only_and_missing_installation_is_an_explicit_fallback(self):
        before={p:p.read_bytes() for p in self.root.rglob('*') if p.is_file()}
        status=self.call({});self.assertEqual(('missing','installation_missing'),(status['state'],status['reason']))
        self.assertIsNone(status['texture']);self.assertIsNone(status['bundle']);self.assertIsNotNone(status['source_pin_id'])
        self.factory.assert_called();self.assertFalse((self.root/'cache').exists())
        for p,b in before.items():self.assertEqual(b,p.read_bytes())

    def test_payload_is_exact_and_unconfigured_application_is_bounded(self):
        self.assertEqual('invalid_payload',self.call({'path':'forbidden'})['error']['code'])
        app=ApplicationProtocolV1(storage_root=self.root/'other');self.addCleanup(app.close)
        response=app.handle({'protocol':1,'type':'request','id':'none','method':'plana.assets.status','payload':{}})
        self.validator.validate(response);self.assertEqual('plana_unavailable',response['payload']['error']['code'])

    def test_synthetic_producer_fixture_covers_all_three_states(self):
        fixture=json.loads((ROOT/'contracts/fixtures/plana_assets_v1.json').read_bytes())
        self.validator.validate(fixture['request'])
        for response in fixture['responses']:self.validator.validate(response)
        self.assertEqual({'missing','ready','pin_mismatch'},{r['payload']['state'] for r in fixture['responses']})


if __name__=='__main__':unittest.main()
