"""Real F2 jobs + synthetic NP0035 extraction, no installed game or native runtime."""
from pathlib import Path
import json,unittest
from tests import test_asset_preparation_native as native
from tests import test_plana_assets as assets


class PlanaPreparationTests(unittest.TestCase):
    extract=native.NativePreparationTests.extract
    start=native.NativePreparationTests.start

    def setUp(self):
        native.NativePreparationTests.setUp(self)
        self.actor=assets.PlanaAssetsTests();self.actor.setUp();self.addCleanup(self.actor.doCleanups)
        self.actor.game=self.game
        self.actor.file=self.game/'np0035-inert.bundle';self.actor.file.write_bytes(b'synthetic actor installation')
        self.actor.game_finder.return_value=self.game
        self.service.plana_assets=self.actor.service
        self.service.native_builder=None

    def validate_wire(self):
        from jsonschema import Draft202012Validator
        from referencing import Registry,Resource
        contracts=Path(__file__).resolve().parents[2]/'contracts'
        plana=json.loads((contracts/'plana-assets-v1.schema.json').read_bytes())
        registry=Registry().with_resource(plana['$id'],Resource.from_contents(plana))
        schema=json.loads((contracts/'asset-preparation-v1.schema.json').read_bytes())
        validator=Draft202012Validator(schema,registry=registry)
        validator.validate({'protocol':1,'id':'s','type':'response','method':'assets.prepare.status','payload':self.service.status()})
        for event in self.events:validator.validate(event)

    def test_preparation_counts_stage_reuse_and_status_include_actor(self):
        first=self.start();self.assertEqual('succeeded',first['state'])
        status=self.service.status();self.assertEqual('ready',status['plana']['state'])
        base=sum(status['cache'][key] for key in ('icons','sprites','fonts'))
        self.assertEqual(base+2,first['available']);self.assertEqual(base+2,first['created'])
        events=[e['payload'] for e in self.events if e['payload']['stage']=='plana']
        self.assertEqual([0,1,2],[e['done'] for e in events]);self.assertTrue(all(e['unit']=='files' and e['total']==2 for e in events))
        self.validate_wire()
        self.actor.extract.reset_mock();second=self.start()
        self.assertEqual((0,base+2,0),(second['created'],second['reused'],second['failed']))
        self.actor.extract.assert_not_called();self.validate_wire()

    def test_pin_mismatch_is_partial_with_two_failed_files_and_no_texture_decode(self):
        actual={**self.actor.source,'skel_sha256':'f'*64}
        self.actor.extract.side_effect=lambda _game:{**self.actor.extracted(self.game),'source':actual}
        job=self.start();self.assertEqual('partial',job['state']);self.assertEqual(2,job['failed'])
        self.assertEqual(['plana_pin_mismatch'],job['reason_codes']);self.actor.decode.assert_not_called()
        self.assertEqual('pin_mismatch',self.service.status()['plana']['state']);self.validate_wire()

    def test_no_plana_service_preserves_legacy_shape_and_cancel_releases_gate(self):
        # R-44: with no shipped bundle the service is always enabled; only an unconfigured service omits `plana`.
        self.service.plana_assets=None
        self.assertNotIn('plana',self.service.status());job=self.start()
        self.assertEqual('succeeded',job['state']);self.actor.extract.assert_not_called()
        self.service.plana_assets=self.actor.service
        self.assertEqual('assets_not_prepared',self.service.status()['plana']['reason'])
        def sink(event):
            self.events.append(event)
            if event['payload']['stage']=='plana' and event['payload']['done']==1:self.service._cancel.set()
        self.service.set_event_sink(sink);job=self.start()
        self.assertEqual('cancelled',job['state']);self.assertEqual(['cancelled'],job['reason_codes'])
        self.assertIsNone(self.service.gate.owner());self.assertFalse((self.actor.cache/'current.json').exists())
        self.assertFalse(list(self.actor.cache.glob('.plana-stage-*')));self.validate_wire()

if __name__=='__main__':unittest.main()
