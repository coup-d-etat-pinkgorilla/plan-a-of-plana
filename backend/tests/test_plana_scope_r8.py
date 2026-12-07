"""R8 real job lifecycle with synthetic installed NP0035 files; no game IO."""
from contextlib import ExitStack
from copy import deepcopy
from io import StringIO
from pathlib import Path
from threading import Event
import json
import unittest
from unittest.mock import Mock, patch

from jsonschema import Draft202012Validator, ValidationError
from referencing import Registry, Resource
from core.asset_preparation import AssetPreparationService
from core.asset_preparation_protocol_v1 import AssetPreparationProtocolV1
from core.jsonl_multiplexer import JsonlMultiplexer
from core.scanner_session import ScannerError
from tests import test_plana_preparation as integrated


class PlanaScopeTests(unittest.TestCase):
    extract = integrated.PlanaPreparationTests.extract

    def setUp(self):
        integrated.PlanaPreparationTests.setUp(self)
        self.protocol = AssetPreparationProtocolV1(self.service)
        root = Path(__file__).resolve().parents[2] / 'contracts'
        plana = json.loads((root / 'plana-assets-v1.schema.json').read_bytes())
        registry = Registry().with_resource(plana['$id'], Resource.from_contents(plana))
        self.validator = Draft202012Validator(json.loads((root / 'asset-preparation-v1.schema.json').read_bytes()), registry=registry)

    def call(self, suffix, payload):
        request = {'protocol': 1, 'type': 'request', 'id': suffix, 'method': 'assets.prepare.' + suffix, 'payload': payload}
        response = self.protocol.handle(request)
        self.validator.validate(response)
        return response

    def start_scope(self):
        response = self.call('start', {'scope': 'plana'})
        self.assertNotIn('error', response['payload'])
        self.service.wait()
        job = self.call('snapshot', response['payload'])['payload']['job']
        self.assertEqual('plana', job['scope'])
        self.assertIsNone(self.service.gate.owner())
        self.assertEqual(job, self.service._last_result())
        for event in self.events:
            self.validator.validate(event)
        return job

    def test_scope_never_touches_recognition_native_or_scanner_and_reuses_two_files(self):
        self.service.native_builder = Mock()
        with ExitStack() as stack:
            for name in ('_cache', 'extractor', 'catalog_changed'):
                stack.enter_context(patch.object(self.service, name, side_effect=AssertionError(name)))
            stack.enter_context(patch('core.asset_preparation.validated_cache', side_effect=AssertionError('recognition validation')))
            first = self.start_scope()
            self.assertEqual(('succeeded', 2, 2, 0, 0), tuple(first[k] for k in ('state','created','available','reused','failed')))
            self.actor.extract.reset_mock(); self.actor.decode.reset_mock()
            second = self.start_scope()
            self.assertEqual((0, 2, 2, 0), tuple(second[k] for k in ('created','available','reused','failed')))
            self.actor.extract.assert_not_called(); self.actor.decode.assert_not_called()
        self.assertEqual([], self.service.native_builder.mock_calls)
        self.assertFalse(self.service.cache_root.exists())
        self.assertTrue(all(e['payload']['stage'] in ('plana', 'complete') and e['payload']['unit'] == 'files' for e in self.events))

    def test_empty_payload_keeps_full_preparation_and_legacy_job_shape(self):
        cursor = self.call('start', {})['payload']; self.service.wait()
        job = self.call('snapshot', cursor)['payload']['job']
        self.assertNotIn('scope', job)
        self.assertGreater(job['available'], 2)
        self.assertEqual(1, self.extract_calls)
        self.assertTrue(any(e['payload']['stage'] == 'fonts' for e in self.events))
        for e in self.events: self.validator.validate(e)

    def test_scope_request_is_exact_and_old_status_payload_does_not_accept_scope(self):
        for payload in ({'scope': None}, {'scope': 'all'}, {'scope': False}, {'scope': []},
                        {'scope': 'plana', 'force': True}, {'scope': 'plana', 'path': 'PRIVATE'}):
            with self.subTest(payload=payload):
                with self.assertRaises(ValidationError):
                    self.validator.validate({'protocol':1,'type':'request','id':'bad','method':'assets.prepare.start','payload':payload})
                self.assertEqual('invalid_payload', self.call('start', payload)['payload']['error']['code'])
        self.assertEqual('invalid_payload', self.call('status', {'scope': 'plana'})['payload']['error']['code'])
        self.assertIsNone(self.service._job)

    def test_schema_scoped_request_and_jobs_reject_recognition_stages_and_counts(self):
        self.validator.validate({'protocol':1,'type':'request','id':'good','method':'assets.prepare.start','payload':{'scope':'plana'}})
        job=self.start_scope()
        for field,value in [('scope','all'),('stage','catalog'),('unit','bundles'),('available',3),('total',20),('state','partial')]:
            with self.subTest(field=field),self.assertRaises(ValidationError):
                self.validator.validate({'protocol':1,'type':'response','id':'snapshot','method':'assets.prepare.snapshot',
                    'payload':{'job':{**job,field:value}}})

    def test_game_identity_change_at_completion_fails_and_releases_gate(self):
        original=self.service._game; calls=0
        def changed():
            nonlocal calls
            calls+=1
            return original() if calls==1 else {**original(),'bundle_revision':'999'}
        with patch.object(self.service,'_game',side_effect=changed):
            job=self.start_scope()
        self.assertEqual('failed',job['state']);self.assertEqual(['asset_cache_invalid'],job['reason_codes'])

    def test_terminal_write_failure_keeps_terminal_cursor_and_release(self):
        with patch('core.asset_preparation._atomic_json',side_effect=OSError('PRIVATE synthetic path')):
            cursor=self.call('start',{'scope':'plana'})['payload'];self.service.wait()
        job=self.call('snapshot',cursor)['payload']['job']
        self.assertEqual('succeeded',job['state']);self.assertEqual(['result_not_saved'],job['reason_codes'])
        self.assertEqual(job,{k:v for k,v in self.events[-1]['payload'].items() if k!='event_kind'})
        self.assertNotIn('PRIVATE',json.dumps(self.events));self.assertIsNone(self.service.gate.owner())

    def test_pin_mismatch_never_decodes_and_never_claims_partial_recognition_success(self):
        self.actor.extract.side_effect = lambda game: {**self.actor.extracted(game), 'source': {**self.actor.source, 'skel_sha256': 'f'*64}}
        job = self.start_scope()
        self.assertEqual(('failed', 0, 2), (job['state'],job['available'],job['failed']))
        self.assertEqual(['plana_pin_mismatch'], job['reason_codes'])
        self.actor.decode.assert_not_called()
        self.assertFalse((self.actor.cache/'current.json').exists())

    def test_gate_rejects_scanner_prepare_and_folder_changes_until_cancel_cleanup_finishes(self):
        entered, release = Event(), Event()
        self.addCleanup(release.set)
        def decode():
            entered.set(); self.assertTrue(release.wait(5)); return self.actor.png
        self.actor.decode.side_effect = decode
        cursor = self.call('start', {'scope': 'plana'})['payload']
        self.assertTrue(entered.wait(2))
        for suffix, payload in [('start', {}), ('start', {'scope':'plana'}), ('game_dir.set', {'path':None})]:
            self.assertEqual('asset_prepare_busy', self.call(suffix, payload)['payload']['error']['code'])
        with self.assertRaises(ScannerError) as caught: self.service.gate.acquire('scanner','scan')
        self.assertEqual('asset_prepare_busy', caught.exception.code)
        self.assertTrue(self.call('cancel', cursor)['payload']['cancel_requested'])
        self.assertEqual('prepare', self.service.gate.owner())
        self.assertEqual('cancelling', self.call('snapshot', cursor)['payload']['job']['state'])
        release.set(); self.service.wait()
        job = self.call('snapshot', cursor)['payload']['job']
        self.assertEqual('cancelled', job['state']); self.assertIsNone(self.service.gate.owner())
        self.assertFalse((self.actor.cache/'current.json').exists())
        self.assertFalse(list(self.actor.cache.glob('.plana-stage-*')))
        self.assertEqual(1, sum(e['payload']['event_kind']=='terminal' for e in self.events))

    def test_busy_scan_rejects_before_game_lookup_or_attempt_and_allows_later_idle(self):
        self.service.gate.acquire('scanner', 'held')
        with patch.object(self.service, '_game', side_effect=AssertionError('busy must not inspect')):
            error = self.call('start', {'scope':'plana'})['payload']['error']
            self.assertEqual('scanner_busy', error['code'])
        self.assertIsNone(self.service._job)
        self.service.gate.release('held')
        self.assertEqual('succeeded', self.start_scope()['state'])

    def test_cancel_after_second_staged_file_keeps_previous_pointer_and_cleans_stage(self):
        self.start_scope(); previous = (self.actor.cache/'current.json').read_bytes()
        # Corruption makes a repair generation necessary; original generation is preserved.
        texture = Path(self.actor.service.status()['texture']['path']); texture.write_bytes(b'corrupt')
        def sink(e):
            self.events.append(e)
            if e['payload']['stage']=='plana' and e['payload']['done']==2: self.service._cancel.set()
        self.service.set_event_sink(sink)
        job = self.start_scope()
        self.assertEqual('cancelled', job['state'])
        self.assertEqual(previous, (self.actor.cache/'current.json').read_bytes())
        self.assertEqual(b'corrupt', texture.read_bytes())
        self.assertFalse(list(self.actor.cache.glob('.plana-stage-*')))

    def test_cancel_while_reusing_generation_does_not_publish_changed_installation_receipt(self):
        self.start_scope(); old = (self.actor.cache/'current.json').read_bytes()
        self.actor.file.write_bytes(b'updated installation but identical pinned source')
        cached = self.actor.service._cached
        def cancel_before_publish(*args):
            value = cached(*args); self.service._cancel.set(); return value
        with patch.object(self.actor.service, '_cached', side_effect=cancel_before_publish):
            job = self.start_scope()
        self.assertEqual('cancelled', job['state'])
        self.assertEqual(old, (self.actor.cache/'current.json').read_bytes())

    def test_source_change_after_decode_does_not_publish_or_modify_unknown_cache(self):
        unknown = self.actor.cache/'unowned'; unknown.parent.mkdir(); unknown.write_bytes(b'keep')
        job = self.start_scope()
        self.assertEqual('failed', job['state']); self.actor.decode.assert_not_called()
        self.assertEqual(b'keep', unknown.read_bytes())
        unknown.unlink(); self.actor.cache.rmdir()
        def changed():
            self.actor.file.write_bytes(b'changed while decoding'); return self.actor.png
        self.actor.decode.side_effect = changed
        job = self.start_scope()
        self.assertEqual('failed', job['state']); self.assertFalse((self.actor.cache/'current.json').exists())

    def test_persisted_scope_survives_restart_but_job_cursor_does_not(self):
        job = self.start_scope()
        other = AssetPreparationService(storage_root=self.service.storage_root, cache_root=self.service.cache_root,
            rarity_path=self.rarity, gate=self.service.gate, game_finder=lambda:self.game, plana_assets=self.actor.service)
        self.addCleanup(other.close)
        self.assertEqual(job, other._last_result())
        with self.assertRaises(ScannerError): other.snapshot(job['job_id'],job['generation'])
        for field, value in [('scope','all'),('available',3),('failed',True)]:
            bad={**job,field:value}; self.service.last_path.write_text(json.dumps(bad))
            self.assertIsNone(other._last_result())

    def test_start_response_precedes_immediate_cached_terminal_on_actual_jsonl_writer(self):
        self.start_scope(); stream = StringIO(); mux = JsonlMultiplexer(stream)
        self.service.set_event_sink(mux.publish_event)
        try:
            response = self.call('start', {'scope':'plana'})
            self.service.wait(); self.assertEqual('', stream.getvalue())
            mux.publish_response(response)
        finally: mux.close()
        messages = [json.loads(row) for row in stream.getvalue().splitlines()]
        self.assertEqual('response', messages[0]['type'])
        self.assertEqual('terminal', messages[-1]['payload']['event_kind'])
        self.assertEqual('succeeded', messages[-1]['payload']['state'])
        for row in messages: self.validator.validate(row)

    def test_unavailable_service_or_installation_returns_bounded_error_and_releases_gate(self):
        for plana in (None, Mock(enabled=lambda:False)):
            self.service.plana_assets=plana
            self.assertEqual('asset_prepare_unavailable', self.call('start', {'scope':'plana'})['payload']['error']['code'])
            self.assertIsNone(self.service.gate.owner())
        self.service.plana_assets=self.actor.service
        self.service.find_game=lambda:None
        self.assertEqual('invalid_game_dir', self.call('start', {'scope':'plana'})['payload']['error']['code'])
        self.assertIsNone(self.service.gate.owner())
