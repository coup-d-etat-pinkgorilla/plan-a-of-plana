"""SF1(a): confirmed pause causes, safe unwind, and published contracts."""
from copy import deepcopy
import json
from pathlib import Path
from threading import Event, RLock
import unittest

from jsonschema import Draft202012Validator
import core.scanner_session as session_module
from core.scanner_session import ScannerError, ScannerSessionService
from core.scanner_pause_control import ScannerPauseControl
from core.cooperative_input import SectionStopped
import test_cooperative_router as router_tests
from test_scanner_session import FakeRepository

ROOT = Path(session_module.__file__).resolve().parents[2]
REASONS = ('input_focus_changed', 'input_geometry_changed')


class FocusPauseTests(unittest.TestCase):
    def setUp(self):
        self.h = router_tests.RouterTests('test_release_precedes_pause_and_resume_never_replays_input')
        self.h.setUp()
        self.addCleanup(self.h.tearDown)
        self.mutate_diagnostic = lambda value: value
        def capture(raw, target, hwnd, action, stage, **kwargs):
            value = dict(version=2, action=action, stage=stage, target_class='unity',
                         foreground=None, hit=None)
            diagnostic = self.mutate_diagnostic(value)
            if self.h.adapter._input_failure_state.value is None:
                self.h.adapter._input_failure_state.value = diagnostic
            code = REASONS[1] if stage == 'geometry' else REASONS[0]
            return ScannerError(code, 'synthetic target changed', details={'input_failure': diagnostic})
        self.h.adapter._input_failure = capture

    def interrupt(self, kind, *, existing=None, physical=True):
        h = self.h
        def drag_path(adapter, target):
            if physical: h.down()
            if existing: h.control.pause(existing)
            if kind == 'geometry': h.raw.origin = (1, 0)
            elif kind == 'occlusion': h.raw.hit = 2
            elif kind == 'input': h.guard.counter += 1
            elif kind == 'no_diagnostic':
                raise SectionStopped('input_section_unavailable', 'target_changed')
            elif kind == 'other_outcome':
                h.router.local.call.diagnostic('focus')
                raise SectionStopped('input_section_unavailable', 'failed')
            elif kind == 'release_failed':
                h.raw.results = [0]
                h.raw.foreground = 2
            else: h.raw.foreground = 2
            proxy = h.router.libraries((h.raw, None))[0]
            if physical: proxy.SetCursorPos(20, 20)
            else: proxy.PostMessageW(1, 0x100, 39, 1)
        h.start(drag_path, physical=physical)
        if physical: h.approve()

    def paused_then_terminal(self, reason, terminal):
        h = self.h
        self.assertTrue(h.paused.wait(2))
        self.assertEqual(reason, h.control.wire()['reason'])
        self.assertEqual([('send', [2]), ('send', [4])], h.raw.calls)
        paused = next(payload for kind, payload in reversed(h.events) if kind == 'paused')
        self.assertEqual(reason, paused['reason'])
        calls = list(h.raw.calls)
        self.assertTrue(h.control.resume(True)['accepted'])
        h.thread.join(2)
        self.assertFalse(h.thread.is_alive())
        self.assertIsInstance(h.results[0], ScannerError)
        self.assertEqual(terminal, h.results[0].code)
        self.assertEqual(calls, h.raw.calls, 'resuming must not replay input')
        self.assertEqual('navigation_required', h.sections.snapshot()['reason'])

    def test_focus_is_known_on_first_pause(self):
        self.interrupt('focus')
        self.paused_then_terminal(REASONS[0], REASONS[0])

    def test_geometry_is_known_on_first_pause(self):
        self.interrupt('geometry')
        self.paused_then_terminal(REASONS[1], REASONS[1])

    def test_occlusion_uses_focus_reason(self):
        self.interrupt('occlusion')
        self.paused_then_terminal(REASONS[0], REASONS[0])

    def test_generic_input_reason_is_unchanged(self):
        self.interrupt('input')
        self.paused_then_terminal('input_detected', 'input_section_unavailable')

    def test_existing_user_pause_is_not_overwritten(self):
        self.interrupt('focus', existing='user')
        self.paused_then_terminal('user', REASONS[0])

    def test_existing_input_pause_is_not_overwritten(self):
        self.interrupt('focus', existing='input_detected')
        self.paused_then_terminal('input_detected', REASONS[0])

    def test_target_changed_without_diagnostic_does_not_guess(self):
        self.interrupt('no_diagnostic')
        self.paused_then_terminal('input_section_unavailable', 'input_section_unavailable')

    def test_diagnostic_for_other_outcome_does_not_change_pause(self):
        self.interrupt('other_outcome')
        self.paused_then_terminal('input_section_unavailable', REASONS[0])

    def test_invalid_diagnostic_does_not_change_pause(self):
        self.mutate_diagnostic = lambda value: dict(value, unexpected=True)
        self.interrupt('focus')
        self.paused_then_terminal('input_section_unavailable', REASONS[0])

    def test_missing_diagnostic_capture_does_not_change_pause(self):
        del self.h.adapter._input_failure
        self.interrupt('focus')
        self.paused_then_terminal('input_section_unavailable', 'input_section_unavailable')

    def test_mismatched_diagnostic_stage_does_not_change_pause(self):
        self.mutate_diagnostic = lambda value: dict(value, stage='geometry')
        self.interrupt('focus')
        self.paused_then_terminal('input_section_unavailable', REASONS[1])

    def test_retained_terminal_diagnostic_is_not_a_new_observation(self):
        capture = self.h.adapter._input_failure
        def no_result(*args, **kwargs): capture(*args, **kwargs)
        self.h.adapter._input_failure = no_result
        self.interrupt('focus')
        self.paused_then_terminal('input_section_unavailable', REASONS[0])

    def test_new_approval_boundary_does_not_reuse_old_geometry(self):
        h = self.h
        def drag_path(adapter, target):
            h.down()
            raise SectionStopped('input_section_unavailable', 'target_changed')
        h.start(drag_path)
        self.assertTrue(h.required.wait(2))
        h.raw.origin = (1, 0)
        self.assertTrue(h.paused.wait(2))
        self.assertEqual(REASONS[1], h.control.reason)
        self.assertEqual([], h.raw.calls)
        old_lease = h.sections.snapshot()['lease_id']
        h.raw.origin = (0, 0)
        h.required.clear(); h.paused.clear()
        self.assertTrue(h.control.resume(True)['accepted'])
        self.assertTrue(h.required.wait(2))
        self.assertNotEqual(old_lease, h.sections.snapshot()['lease_id'])
        h.approve()
        self.paused_then_terminal('input_section_unavailable', REASONS[1])

    def test_cancel_while_paused_does_not_replay(self):
        h = self.h
        self.interrupt('focus')
        self.assertTrue(h.paused.wait(2))
        self.assertEqual(REASONS[0], h.control.reason)
        h.cancel.set(); h.sections.cancel(); h.control.wake(); h.thread.join(2)
        self.assertFalse(h.thread.is_alive())
        self.assertEqual([('send', [2]), ('send', [4])], h.raw.calls)
        self.assertNotIn('resumed', [kind for kind, _ in h.events])

    def test_release_failure_does_not_acknowledge_pause(self):
        h = self.h
        self.interrupt('release_failed')
        h.thread.join(2)
        self.assertFalse(h.thread.is_alive())
        self.assertFalse(h.paused.is_set())
        self.assertEqual('input_release_failed', h.results[0].code)
        self.assertEqual(1, h.raw.calls.count(('send', [2])))

    def test_geometry_before_approval_has_no_native_input(self):
        h = self.h
        h.start(lambda adapter, target: self.fail('input must remain unapproved'))
        self.assertTrue(h.required.wait(2))
        h.raw.origin = (1, 0)
        self.assertTrue(h.paused.wait(2))
        self.assertEqual(REASONS[1], h.control.reason)
        self.assertEqual([], h.raw.calls)
        self.assertEqual('target_changed', h.sections.snapshot()['outcome'])

    def test_passive_geometry_uses_control_pause_without_a_lease(self):
        h = self.h
        self.interrupt('geometry', physical=False)
        self.assertTrue(h.paused.wait(2))
        self.assertEqual(REASONS[1], h.control.reason)
        self.assertFalse(h.required.is_set())
        self.assertEqual([], h.raw.calls)
        h.control.resume(True); h.thread.join(2)
        self.assertEqual(REASONS[1], h.results[0].code)
        self.assertEqual([], h.raw.calls)


class FocusPauseContractTests(unittest.TestCase):
    def test_legacy_control_rejects_new_reasons(self):
        for reason in REASONS:
            control = ScannerPauseControl(RLock(), Event(), lambda *_: None)
            with self.assertRaises(ValueError): control.pause(reason)
            self.assertEqual('running', control.state)

    def test_all_published_timelines_and_unknown_reason(self):
        schema = json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        fixture = json.loads((ROOT/'contracts/fixtures/scanner_focus_pause_v1.json').read_bytes())
        validator = Draft202012Validator(schema)
        self.assertEqual(6, len(fixture['cases']))
        for case in fixture['cases']:
            self.assertEqual(7, len(case['timeline']))
            for message in case['timeline']: validator.validate(message)
            for index in (0, 1, 2):
                bad = deepcopy(case['timeline'][index])
                bad['payload']['reason'] = 'future_unknown'
                self.assertFalse(validator.is_valid(bad))

    def test_diagnostic_uses_snake_case_and_bounded_pause_reason(self):
        schema = json.loads((ROOT/'contracts/student-scan-diagnostic-v1.schema.json').read_bytes())
        validator = Draft202012Validator(schema['properties']['events']['items'])
        fixture = json.loads((ROOT/'contracts/fixtures/student_focus_pause_diagnostic_events_v1.json').read_bytes())
        for event in fixture['events']: validator.validate(event)
        for name in ('input_section_required', 'input_section_active', 'input_section_ended'):
            validator.validate(dict(sequence=1, event_kind=name, payload={}))
        for name in ('inputSectionRequired', 'inputSectionActive', 'inputSectionEnded'):
            self.assertFalse(validator.is_valid(dict(sequence=1, event_kind=name, payload={})))
        for reason in (None, 'future_unknown'):
            self.assertFalse(validator.is_valid(dict(sequence=1, event_kind='paused', payload=dict(reason=reason))))
        self.assertFalse(validator.is_valid(dict(sequence=1, event_kind='resumed', payload=dict(reason=REASONS[0]))))

    def test_session_pause_control_event_snapshot_and_terminal_history(self):
        schema = json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        validator = Draft202012Validator(schema)
        for kind in ('student', 'inventory', 'tactical_lobby'):
            for reason in REASONS:
                with self.subTest(kind=kind, reason=reason):
                    paused = Event(); messages = []
                    def sink(message):
                        messages.append(message)
                        if message['payload']['event_kind'] == 'paused': paused.set()
                    def matcher(target, *args):
                        control = target['_scanner_control']
                        self.assertTrue(control.pause(reason)['accepted'])
                        control.checkpoint()
                        raise ScannerError(reason, 'synthetic target changed')
                    service = ScannerSessionService(target_provider=lambda:[{'target_id':'fixture','status':'ready'}],
                        student_matcher=matcher, inventory_matcher=matcher, tactical_lobby_matcher=matcher,
                        repository=FakeRepository(), asset_status=lambda:{'ready':True}, event_sink=sink)
                    try:
                        started = service.start(kind, 'fixture', input_policy='cooperative_sections_v1')
                        ref = (started['session_id'], started['generation'])
                        self.assertTrue(paused.wait(2))
                        control = service.pause(*ref)
                        self.assertFalse(control['accepted']); self.assertEqual(reason, control['reason'])
                        snapshot = service.snapshot(*ref)
                        self.assertEqual(reason, snapshot['reason'])
                        validator.validate(dict(protocol=1, type='response', id='pause', method='scanner.session.pause', payload=control))
                        validator.validate(dict(protocol=1, type='response', id='snapshot', method='scanner.session.snapshot', payload=snapshot))
                        self.assertTrue(service.resume(*ref)['accepted'])
                        service.wait(ref[0])
                        final = service.snapshot(*ref)
                        self.assertIsNone(final['reason']); self.assertEqual('failed', final['terminal'])
                        self.assertEqual(reason, next(e['payload']['reason'] for e in final['events'] if e['payload']['event_kind']=='paused'))
                        for message in messages: validator.validate(message)
                    finally: service.close()


if __name__ == '__main__': unittest.main()
