"""T1 wire/trace contract oracle; no runtime producer is enabled by this slice."""
from copy import deepcopy
import json
from pathlib import Path
import unittest
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = json.loads((ROOT / 'contracts/backend-startup-v1.schema.json').read_text(encoding='utf-8'))
FIXTURE = json.loads((ROOT / 'contracts/fixtures/backend_startup_v1.json').read_text(encoding='utf-8'))
VALIDATOR = Draft202012Validator(SCHEMA)
REPOSITORY = json.loads((ROOT / 'contracts/repository-protocol-v1.schema.json').read_text(encoding='utf-8'))
ENVELOPE = Draft202012Validator(json.loads((ROOT / 'contracts/protocol-envelope-v1.schema.json').read_text()))


class TraceOracle:
    """Reference semantics for CF/producer implementations to match later."""
    def __init__(self, boot):
        self.boot = boot
        self.sequence = 0
        self.units = -1
        self.stage = None
        self.terminal = False
        self.account_ok = False
        self.migrating = False

    def account_response(self, response):
        if (ENVELOPE.is_valid(response) and response.get('type') == 'response'
                and response.get('method') in {'repository.profile.list', 'repository.profile.current'}
                and self.stage == 'reading_accounts'):
            name = 'listPayload' if response['method'].endswith('.list') else 'currentPayload'
            validator = Draft202012Validator({'$defs': REPOSITORY['$defs'], '$ref': f'#/$defs/{name}'})
            if validator.is_valid(response['payload']):
                self.account_ok = True

    def event(self, event):
        VALIDATOR.validate(event)
        p = event['payload']
        if p['boot_id'] != self.boot:
            return False
        if self.terminal or p['sequence'] != self.sequence + 1:
            raise ValueError('sequence or terminal violation')
        if event['id'] != f"startup:{self.boot}:{p['sequence']}":
            raise ValueError('correlation mismatch')
        if p['stage'] == 'failed':
            if p['completed_units'] != self.units or p['failed_stage'] != self.stage:
                raise ValueError('failed stage mismatch')
        elif p['completed_units'] != self.units + 1:
            raise ValueError('unit order violation')
        if p['stage'] == 'ready' and (not self.account_ok or self.migrating):
            raise ValueError('accounts are not ready')
        self.sequence = p['sequence']
        self.units = p['completed_units']
        self.stage = p['stage']
        self.terminal = self.stage in {'ready', 'failed'}
        return True


class BackendStartupContractTests(unittest.TestCase):
    def test_schema_and_shared_events_conform_to_common_envelope(self):
        Draft202012Validator.check_schema(SCHEMA)
        envelope = Draft202012Validator(json.loads((ROOT / 'contracts/protocol-envelope-v1.schema.json').read_text()))
        for event in FIXTURE['normal'] + FIXTURE['failed']:
            with self.subTest(stage=event['payload']['stage']):
                VALIDATOR.validate(event)
                envelope.validate(event)

    def test_empty_accounts_complete_actual_five_units(self):
        trace = TraceOracle(FIXTURE['boot_id'])
        for event in FIXTURE['normal'][:-1]:
            self.assertTrue(trace.event(event))
        trace.account_response(FIXTURE['account_success'])
        self.assertTrue(trace.event(FIXTURE['normal'][-1]))
        self.assertTrue(trace.terminal)

    def test_ready_requires_normal_account_response_and_no_migration_overlay(self):
        for reason in FIXTURE['blocked_reasons'] + ['request_timeout']:
            with self.subTest(reason=reason):
                trace = TraceOracle(FIXTURE['boot_id'])
                for event in FIXTURE['normal'][:-1]:
                    trace.event(event)
                response = deepcopy(FIXTURE['account_success'])
                response['payload'] = {'error': {'code': reason}}
                trace.account_response(response)
                with self.assertRaises(ValueError):
                    trace.event(FIXTURE['normal'][-1])
        trace.account_response(FIXTURE['account_success'])
        trace.migrating = True
        with self.assertRaises(ValueError):
            trace.event(FIXTURE['normal'][-1])

    def test_failure_at_each_stage_preserves_completed_work(self):
        for i, failure in enumerate(FIXTURE['failed']):
            trace = TraceOracle(FIXTURE['boot_id'])
            for event in FIXTURE['normal'][:i + 1]:
                trace.event(event)
            failure = deepcopy(failure)
            failure['payload']['sequence'] += 1
            failure['id'] = f"startup:{trace.boot}:{i+2}"
            self.assertTrue(trace.event(failure))
            self.assertEqual(i, trace.units)
            with self.assertRaises(ValueError):
                trace.event(FIXTURE['normal'][i + 1])

    def test_stale_boot_is_ignored_and_restart_resets_account_success(self):
        old = TraceOracle(FIXTURE['boot_id'])
        for event in FIXTURE['normal'][:-1]:
            old.event(event)
        old.account_response(FIXTURE['account_success'])
        self.assertTrue(old.account_ok)
        fresh_boot = '87654321-4321-4321-8321-cba987654321'
        fresh = TraceOracle(fresh_boot)
        self.assertFalse(fresh.event(FIXTURE['normal'][0]))
        self.assertEqual(0, fresh.sequence)
        self.assertFalse(fresh.account_ok)
        for original in FIXTURE['normal'][:-1]:
            event = deepcopy(original)
            event['payload']['boot_id'] = fresh_boot
            event['id'] = f"startup:{fresh_boot}:{event['payload']['sequence']}"
            fresh.event(event)
        ready = deepcopy(FIXTURE['normal'][-1])
        ready['payload']['boot_id'] = fresh_boot
        ready['id'] = f'startup:{fresh_boot}:6'
        with self.assertRaises(ValueError):
            fresh.event(ready)

    def test_duplicate_skip_regression_and_id_mismatch_do_not_advance(self):
        for mutation in ('duplicate', 'skip', 'regression', 'id'):
            trace = TraceOracle(FIXTURE['boot_id'])
            trace.event(FIXTURE['normal'][0])
            event = deepcopy(FIXTURE['normal'][1])
            if mutation == 'duplicate':
                event = deepcopy(FIXTURE['normal'][0])
            elif mutation == 'skip':
                event = deepcopy(FIXTURE['normal'][2])
            elif mutation == 'regression':
                event['payload'].update(stage='loading_services', completed_units=0, progress=0)
            else:
                event['id'] = f"startup:{trace.boot}:99"
            with self.assertRaises(ValueError):
                trace.event(event)
            self.assertEqual(1, trace.sequence)
            self.assertEqual(0, trace.units)

    def test_closed_payload_counters_and_types(self):
        changes = [('progress', .1), ('total_units', 6), ('completed_units', True),
                   ('sequence', True), ('sequence', 0), ('stage', 'loading'),
                   ('boot_id', 'profile-name'), ('reason', 'raw exception'),
                   ('path', 'private'), ('nickname', 'private'), ('uid', 'private'),
                   ('pid', 123), ('elapsed_ms', 10001)]
        for field, value in changes:
            event = deepcopy(FIXTURE['normal'][0])
            event['payload'][field] = value
            with self.subTest(field=field):
                self.assertFalse(VALIDATOR.is_valid(event))
        event = deepcopy(FIXTURE['normal'][0])
        del event['id']
        self.assertFalse(VALIDATOR.is_valid(event))
        event = deepcopy(FIXTURE['failed'][0])
        del event['payload']['failed_stage']
        self.assertFalse(VALIDATOR.is_valid(event))

    def test_malformed_or_unrelated_account_responses_cannot_complete(self):
        for mutation in ('missing_selection', 'wrong_method', 'wrong_type', 'extra_key'):
            trace = TraceOracle(FIXTURE['boot_id'])
            for event in FIXTURE['normal'][:-1]:
                trace.event(event)
            response = deepcopy(FIXTURE['account_success'])
            if mutation == 'missing_selection':
                del response['payload']['selected_profile_id']
            elif mutation == 'wrong_method':
                response['method'] = 'scanner.targets.list'
            elif mutation == 'wrong_type':
                response['type'] = 'request'
            else:
                response['payload']['extra'] = True
            trace.account_response(response)
            self.assertFalse(trace.account_ok, mutation)
    def test_slow_notice_cannot_supply_fake_progress(self):
        policy = FIXTURE['presentation']
        self.assertEqual(10000, policy['slow_notice_after_ms'])
        self.assertIsNone(policy['before_first_event_progress'])
        self.assertFalse(policy['elapsed_time_changes_progress'])
        self.assertTrue(policy['migration_overlay_precedes_title'])


if __name__ == '__main__':
    unittest.main()
