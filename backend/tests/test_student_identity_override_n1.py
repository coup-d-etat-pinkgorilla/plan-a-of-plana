"""N1 (next version after 1.0.1): the user names the student of one unidentified single-scan card (synthetic).

Lands as backend/tests/test_student_identity_override_n1.py. Written read-only (MMC r-n1b) against the gate 27 backend
(HEAD e63a34f7d + MMC seals landing-qp15u, landing-w3, landing-v7 and landing-b1b3) plus the 22-hunk n1 patch and
core/student_identity_override.py; never run by its author. It reuses the existing helpers: X2 setUp / service /
request (test_x2_scan_recovery), the F8 adapter on the miyu-1280 fixture (test_student_identity_f8), the F2 scripted
panel machine (test_student_panel_f2) and the X8 weapon-recapture doubles (test_student_weapon_unlock_x8). The flow
tests patch the five expected axes; only AxisCheckTests reads a canonical catalog, a temporary one. The student is a
real KR-released single-form student from the runtime metadata, so the tests skip (not pass) when none is found.
Gate 27 rules checked here too: Q-P15 reopens one held row per student (student_scan_review.open_rows), and the wire
candidates and evidence rows validate against contracts/scanner-protocol-v1.schema.json the way
test_scanner_protocol_contract and test_student_fallback_crop_fb10c validate them.
"""
from __future__ import annotations

from copy import deepcopy
from functools import lru_cache
import json
from pathlib import Path
import tempfile
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import Image
from jsonschema import Draft202012Validator

from core import student_meta
from core import student_identity_override as override
from core.recognition_assets import RecognitionAssetCatalog
from core.repository_store import JsonRepository
from core.scanner_matchers import Match, StudentMatcherAdapter
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScanBatchResult, ScannerError, ScannerSessionService
from core.student_attribute_filter import AXES, VALUES, normalized
from core.student_identity_recovery import StudentIdentity
from core.student_panel_recovery import PanelIdentity, StudentPanelRecognizer, StudentPanelRecovery
from core.student_scan_resilience import StudentScanResilience
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from input_guard_stub import patch_input_guard
import test_student_identity_f8 as f8
from test_student_panel_f2 import FakeRecognizer, FastEvent, ScriptedUI
from test_student_weapon_unlock_x8 import Cancel, basic, obs
import test_x2_scan_recovery as x2
from test_scanner_fallback_f1 import TARGET

ROOT = Path(__file__).resolve().parents[2]
REVALIDATE = 'edited_and_revalidated_in_scan_page'
BUTTON = dict(x1=.8, x2=.9, y1=.6, y2=.7)
_GUARD = patch_input_guard()


def setUpModule():
    _GUARD.start()


def tearDownModule():
    _GUARD.stop()


@lru_cache(maxsize=1)
def _student():
    for student_id in sorted(student_meta.all_ids()):
        if (student_id in {'mika', 'miyu', 'shiroko'} or student_meta.is_jp_only(student_id)
                or student_meta.is_multi_form(student_id)):
            continue
        axes = {axis: normalized(axis, student_meta.field_for_form(student_id, axis, 1)) for axis in AXES}
        if all(value is not None for value in axes.values()):
            return student_id, tuple(sorted(axes.items()))
    return None


def pick_student():
    """A KR-released single-form student whose runtime metadata names all five axes (not the F8 or X2 students)."""
    found = _student()
    if found is None:
        raise unittest.SkipTest('no KR-released single-form student with five known axes')
    return found[0], dict(found[1])


def other_value(axis, value):
    return sorted(VALUES[axis] - {value})[0]


def observed(values, **changes):
    """last_attribute_observations as StudentIdentityRecognizer.attributes leaves them; None = an unread axis."""
    rows = {axis: {'value': value, 'accepted': True, 'score': 0.9, 'margin': 0.2} for axis, value in values.items()}
    for axis, value in changes.items():
        rows[axis] = {'value': value, 'accepted': value is not None, 'score': 0.4, 'margin': 0.0}
    return rows


def same_metadata(expected):
    """Runtime and canonical metadata agree on these five axes (AxisCheckTests covers the canonical file)."""
    return patch('core.student_identity_override.expected_axes', return_value=dict(expected))


def n1_row(student_id, **extra):
    """An N1 candidate as the adapter assembles it: one uncertain user_selected_student row."""
    return {'payload': {'version': 1, 'student_id': student_id, 'values': {'level': 90},
                        'provenance': {'student_id': override.SOURCE}},
            'evidence': [override.evidence_row(student_id, {'portrait_ref': None, 'axes': {}})],
            'review_required': True, **extra}


def selected_rows(candidate):
    return [row for row in candidate['evidence'] if override.is_selected_row(row)]


def start_request(payload):
    return {'protocol': 1, 'id': 'n1', 'type': 'request', 'method': 'scanner.session.start', 'payload': payload}


def protocol_schema():
    return json.loads((ROOT / 'contracts/scanner-protocol-v1.schema.json').read_bytes())


def def_validator(name):
    """One $defs entry, wrapped the way test_scanner_protocol_contract builds its candidate validator."""
    return Draft202012Validator({'$ref': '#/$defs/' + name, '$defs': protocol_schema()['$defs']})


def start_definition(schema):
    return next(item for item in schema['$defs']['request']['allOf'][1]['oneOf']
                if item['properties']['method'].get('const') == 'scanner.session.start')


def multi_form_student():
    return next(sid for sid in sorted(student_meta.all_ids())
                if student_meta.is_multi_form(sid) and not student_meta.is_jp_only(sid))


def jp_only_student():
    return next((sid for sid in sorted(student_meta.JP_ONLY_STUDENT_IDS) if student_meta.get(sid)), None)


class OverridePayloadTests(unittest.TestCase):
    def test_only_a_known_kr_released_single_form_base_student(self):
        student, _ = pick_student()
        self.assertEqual(student, override.override_payload({'student_id': student}))
        for value in (None, [], {}, {'student_id': student, 'form': 1}, {'student_id': 7},
                      {'student_id': 'Not An ID'}, {'student_id': 'a' * 129}, {'student_id': student + '#2'}):
            with self.subTest(value=value):
                with self.assertRaises(ScannerError) as refused:
                    override.override_payload(value)
                self.assertEqual('invalid_payload', refused.exception.code)
        cases = [('n1_unknown_student', 'unknown_student'), (multi_form_student(), 'multi_form')]
        if jp_only_student() is not None:
            cases.append((jp_only_student(), 'not_kr_released'))
        for student_id, reason in cases:
            with self.subTest(student_id=student_id):
                with self.assertRaises(ScannerError) as refused:
                    override.override_payload({'student_id': student_id})
                self.assertEqual(('identity_override_not_allowed', {'reason': reason, 'student_id': student_id}),
                                 (refused.exception.code, refused.exception.details))


class AxisCheckTests(unittest.TestCase):
    def canonical(self, students, forms=None):
        """A temporary canonical catalog (version 1) in place of the real one."""
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        path = Path(temp.name) / 'catalog.json'
        path.write_text(json.dumps({'version': 1, 'students': students, 'forms': forms or {}}), encoding='utf-8')
        return patch('core.student_identity_override.resolve_metadata_catalog_path', return_value=path)

    def test_expected_axes_need_runtime_and_canonical_to_agree(self):
        student, expected = pick_student()
        axis = AXES[0]
        with self.canonical({student: dict(expected)}):
            self.assertEqual(expected, override.expected_axes(student))
        with self.canonical({student: {**expected, axis: other_value(axis, expected[axis])}}):
            self.assertEqual({**expected, axis: None}, override.expected_axes(student))
        with self.canonical({student: {}}, {student: [dict(expected)]}):
            self.assertEqual(expected, override.expected_axes(student))
        with self.canonical({student: dict(expected)}, {student: 'not a list'}):
            self.assertEqual(dict.fromkeys(AXES), override.expected_axes(student))
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        with patch('core.student_identity_override.resolve_metadata_catalog_path',
                   return_value=Path(temp.name) / 'missing.json'):
            self.assertEqual(dict.fromkeys(AXES), override.expected_axes(student))

    def test_a_difference_wins_over_an_unread_axis(self):
        student, expected = pick_student()
        first, second = AXES[0], AXES[1]
        with same_metadata(expected):
            self.assertEqual('match', override.check_axes(student, observed(expected))[0])
            self.assertEqual('unverified', override.check_axes(student, observed(expected, **{first: None}))[0])
            loose = observed(expected)
            loose[first]['accepted'] = 1
            self.assertEqual('unverified', override.check_axes(student, loose)[0])
            result, axes = override.check_axes(
                student, observed(expected, **{first: None, second: other_value(second, expected[second])}))
            self.assertEqual('mismatch', result)
            self.assertEqual((None, expected[first]), (axes[first]['observed'], axes[first]['expected']))
        with patch('core.student_identity_override.expected_axes', return_value={**expected, first: None}):
            self.assertEqual('unverified', override.check_axes(student, observed(expected))[0])

    def test_selected_identity_keeps_the_same_portrait_and_refuses_another(self):
        student, expected = pick_student()
        with same_metadata(expected):
            identity, details = override.selected_identity(student, None, observed(expected))
            self.assertEqual((student, None, None, override.SOURCE),
                             (identity.student_ref, identity.score, identity.margin, identity.source))
            self.assertIsNone(details['portrait_ref'])
            _, same = override.selected_identity(student, StudentIdentity(student, .9, .1), observed(expected))
            self.assertEqual(student, same['portrait_ref'])
            with self.assertRaises(ScannerError) as conflict:
                override.selected_identity(student, StudentIdentity('mika', .99, .5), observed(expected))
        self.assertEqual(('identity_override_conflict', 'mika'),
                         (conflict.exception.code, conflict.exception.details['recognized_ref']))

    def test_confirmation_keeps_the_source_and_leaves_other_rows(self):
        row = override.evidence_row('n1_fixture', {'portrait_ref': None, 'axes': {}})
        other = {'field': 'level', 'status': 'uncertain', 'source': 'fixture'}
        confirmed = override.confirm_selected([row, other])
        self.assertEqual(('verified', override.SOURCE, 1.0),
                         (confirmed[0]['status'], confirmed[0]['source'], confirmed[0]['confidence']))
        self.assertIs(other, confirmed[1])
        self.assertEqual('uncertain', row['status'])


class SessionStartOverrideTests(unittest.TestCase):
    setUp = x2.X2ScanPersistenceTests.setUp

    def recording(self, targets=None):
        seen = []

        def matcher(context, _cancel, _progress):
            seen.append(context.get('student_identity_override'))
            return ScanBatchResult([], 'completed')

        service = ScannerSessionService(
            target_provider=lambda: deepcopy(targets or [{'target_id': 'fixture', 'status': 'ready'}]),
            student_matcher=matcher, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        return service, seen

    def test_the_named_student_reaches_the_matcher(self):
        student, _ = pick_student()
        service, seen = self.recording()
        start = service.start('student', 'fixture', self.pid, student_identity_override={'student_id': student})
        service.wait(start['session_id'])
        self.assertEqual([{'student_id': student}], seen)

    def test_target_discovery_cannot_name_a_student(self):
        service, seen = self.recording([{'target_id': 'fixture', 'status': 'ready',
                                         'student_identity_override': {'student_id': 'n1_fixture'}}])
        start = service.start('student', 'fixture', self.pid)
        service.wait(start['session_id'])
        self.assertEqual([None], seen)

    def test_refusals_come_before_any_session(self):
        student, _ = pick_student()
        named = {'student_id': student}
        service, seen = self.recording()
        cases = [
            (('student', 'fixture', self.pid, 'full'), {'student_identity_override': named}, 'invalid_payload', None),
            (('inventory', 'fixture', self.pid), {'student_identity_override': named}, 'invalid_payload', None),
            (('student', 'fixture', self.pid),
             {'student_identity_override': named, 'student_identity_filters': {'school': 'trinity'}},
             'invalid_payload', None),
            (('student', 'fixture', self.pid), {'student_identity_override': {**named, 'form': 1}},
             'invalid_payload', None),
            (('student', 'fixture', self.pid), {'student_identity_override': {'student_id': 'n1_unknown_student'}},
             'identity_override_not_allowed', 'unknown_student'),
            (('student', 'fixture', self.pid), {'student_identity_override': {'student_id': multi_form_student()}},
             'identity_override_not_allowed', 'multi_form'),
        ]
        if jp_only_student() is not None:
            cases.append((('student', 'fixture', self.pid),
                          {'student_identity_override': {'student_id': jp_only_student()}},
                          'identity_override_not_allowed', 'not_kr_released'))
        for args, kwargs, code, reason in cases:
            with self.subTest(args=args, kwargs=kwargs):
                with self.assertRaises(ScannerError) as refused:
                    service.start(*args, **kwargs)
                self.assertEqual((code, reason), (refused.exception.code, refused.exception.details.get('reason')))
        self.assertEqual([], seen)
        start = service.start('student', 'fixture', self.pid)  # nothing was left running
        service.wait(start['session_id'])
        self.assertEqual([None], seen)

    def test_protocol_passes_the_object_and_refuses_null(self):
        service = Mock()
        service.start.return_value = {'session_id': 'n1', 'generation': 1}
        protocol = ScannerProtocolV1(service)
        named = {'student_id': 'n1_fixture'}
        protocol.handle(start_request({'scan_kind': 'student', 'target_id': 'fixture',
                                       'student_identity_override': named}))
        self.assertEqual(named, service.start.call_args.kwargs['student_identity_override'])
        service.start.reset_mock()
        base = {'scan_kind': 'student', 'target_id': 'fixture'}
        for payload in ({**base, 'student_identity_override': None},
                        {**base, 'student_identity_override': named, 'student_identity_filters': None}):
            with self.subTest(payload=payload):
                refused = protocol.handle(start_request(payload))
                self.assertEqual('invalid_payload', refused['payload']['error']['code'])
        service.start.assert_not_called()

    def test_schema_takes_the_object_only_for_a_single_student_scan(self):
        validator = Draft202012Validator(protocol_schema())
        named = {'student_id': 'n1_fixture'}
        base = {'scan_kind': 'student', 'target_id': 'fixture', 'student_scan_mode': 'single'}
        filtered = {**base, 'student_identity_filters': {'school': 'trinity'}}
        self.assertTrue(validator.is_valid(start_request({**base, 'student_identity_override': named})))
        self.assertTrue(validator.is_valid(start_request({'scan_kind': 'student', 'target_id': 'fixture',
                                                          'student_identity_override': named})))
        self.assertTrue(validator.is_valid(start_request(filtered)))  # the filters alone stay valid
        for payload in ({**base, 'student_identity_override': None},
                        {**base, 'student_identity_override': {}},
                        {**base, 'student_identity_override': {**named, 'form': 1}},
                        {**base, 'student_identity_override': {'student_id': 'Not An ID'}},
                        {**base, 'student_scan_mode': 'full', 'student_identity_override': named},
                        {'scan_kind': 'inventory', 'target_id': 'fixture', 'student_identity_override': named},
                        {**filtered, 'student_identity_override': named},
                        {**base, 'student_identity_filters': None, 'student_identity_override': named}):
            with self.subTest(payload=payload):
                self.assertFalse(validator.is_valid(start_request(payload)))

    def test_the_schema_change_is_additive(self):
        payload = start_definition(protocol_schema())['properties']['payload']
        self.assertEqual({'$ref': '#/$defs/studentIdentityOverride'},
                         payload['properties']['student_identity_override'])
        self.assertNotIn('student_identity_override', payload['required'])
        # The earlier start conditions keep their places; the N1 condition comes right after them.
        required = [entry['if'].get('required') for entry in payload['allOf']]
        self.assertEqual([['inventory_events_version'], ['resume_effect_version'], ['input_policy']], required[:3])
        self.assertEqual(['student_identity_override'], required[3])


class _Resilient(StudentScanResilience, StudentMatcherAdapter):
    """The single-scan identity handling: StudentScanResilience over the matcher."""


class AdapterOverrideTests(unittest.TestCase):
    """F8 fixture (miyu-1280 frame): a portrait that does not identify, plus the user's choice."""

    @classmethod
    def setUpClass(cls):
        cls.catalog = RecognitionAssetCatalog()

    adapter = f8.IdentityF8Tests.adapter

    def resilient(self):
        path = Path(f8.__file__).parent / 'fixtures/student_equipment_f7_favorite/miyu-1280.png'
        capture = SimpleNamespace(wait_stable=Mock(side_effect=lambda *_a: Image.open(path).convert('RGB')))
        adapter = _Resilient(capture, self.catalog)
        self.addCleanup(adapter.identity_recognizer.close)
        return adapter, capture

    def test_the_named_student_replaces_only_a_failed_portrait(self):
        student, expected = pick_student()
        adapter, capture = self.adapter()
        target = {'student_identity_override': {'student_id': student}}
        with (same_metadata(expected),
              patch.object(adapter.matcher, 'match', return_value=Match('mika', .3, .01)),
              patch.object(adapter.matcher, 'rank', return_value=[]),
              patch.object(adapter.identity_recognizer, 'attributes', return_value=dict(expected))):
            frame, identity = adapter._capture_identified(target, Event())
            frame.close()
        self.assertEqual((student, None, None, override.SOURCE),
                         (identity.student_ref, identity.score, identity.margin, identity.source))
        self.assertEqual(1, capture.wait_stable.call_count)
        self.assertIsNone(adapter.last_selected_identity['portrait_ref'])
        self.assertEqual(expected, {axis: row['observed']
                                    for axis, row in adapter.last_selected_identity['axes'].items()})

    def test_a_differing_axis_fails_the_scan_instead_of_an_unidentified_card(self):
        student, expected = pick_student()
        adapter, capture = self.resilient()
        axis = AXES[0]
        wrong = {**expected, axis: other_value(axis, expected[axis])}
        with (same_metadata(expected),
              patch.object(adapter.matcher, 'match', return_value=Match('mika', .3, .01)),
              patch.object(adapter.matcher, 'rank', return_value=[]),
              patch.object(adapter.identity_recognizer, 'attributes', return_value=wrong),
              patch.object(adapter.basic_recognizer, 'recognize') as basic_read):
            with self.assertRaises(ScannerError) as failed:
                adapter._scan_with_forms({'student_identity_override': {'student_id': student}}, Event(),
                                         lambda *_a: None)
        self.assertEqual('identity_override_mismatch', failed.exception.code)
        self.assertEqual(wrong[axis], failed.exception.details['axes'][axis]['observed'])
        self.assertEqual(2, capture.wait_stable.call_count)
        basic_read.assert_not_called()

    def test_a_confident_portrait_of_another_student_is_refused(self):
        student, expected = pick_student()
        adapter, capture = self.adapter()
        with (same_metadata(expected),
              patch.object(adapter.matcher, 'match', return_value=Match('mika', .99, .5)),
              patch.object(adapter.identity_recognizer, 'attributes', return_value=dict(expected))):
            with self.assertRaises(ScannerError) as refused:
                adapter._capture_identified({'student_identity_override': {'student_id': student}}, Event())
        self.assertEqual(('identity_override_conflict', 'mika'),
                         (refused.exception.code, refused.exception.details['recognized_ref']))
        self.assertEqual(2, capture.wait_stable.call_count)

    def test_no_entry_input_for_a_named_student(self):
        student, _ = pick_student()
        adapter, capture = self.adapter()
        entry = Mock()
        entry.classify.return_value = 'student_list'
        adapter.entry_recovery = entry
        with self.assertRaises(ScannerError) as refused:
            adapter._capture_identified({'student_identity_override': {'student_id': student}}, Event())
        self.assertEqual('panel_wrong_start', refused.exception.code)
        entry.recover.assert_not_called()
        self.assertEqual(1, capture.wait_stable.call_count)

    def test_the_candidate_keeps_an_uncertain_user_selected_row(self):
        student, expected = pick_student()
        adapter, _ = self.adapter()
        with same_metadata(expected):
            identity, details = override.selected_identity(student, None, observed(expected))
        adapter.last_selected_identity = details
        row = adapter._assemble_student(identity, student, {}, [], {})
        evidence = row['evidence'][0]
        self.assertEqual(('student_id', 'uncertain', override.SOURCE, None),
                         (evidence['field'], evidence['status'], evidence['source'], evidence['confidence']))
        self.assertEqual(student, evidence['details']['selected_student_id'])
        self.assertTrue(row['review_required'])
        self.assertEqual({'student_id': override.SOURCE}, row['payload']['provenance'])
        validator = def_validator('fieldEvidence')
        for item in row['evidence']:
            with self.subTest(field=item.get('field'), source=item.get('source')):
                self.assertEqual([], [error.message for error in validator.iter_errors(item)])
        json.dumps(row['evidence'], allow_nan=False)


class ReviewConfirmationTests(unittest.TestCase):
    """X2 session and repository helpers with an N1 candidate."""

    setUp = x2.X2ScanPersistenceTests.setUp
    service = x2.X2ScanPersistenceTests.service
    request = x2.X2ScanPersistenceTests.request

    def review(self, s, session, item, payload=None, **kwargs):
        return s.review(session['session_id'], session['generation'], item['candidate_id'], item['revision'],
                        deepcopy(item['payload'] if payload is None else payload), **kwargs)

    def assert_wire_candidate(self, candidate):
        """The candidate as the protocol sends it (SessionCandidate.to_wire) is a valid $defs/candidate."""
        self.assertEqual([], [error.message for error in def_validator('candidate').iter_errors(candidate)])

    def hooked(self, rows):
        hook = Mock(return_value=0)
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(rows), 'completed'),
            inventory_matcher=lambda *_: [], repository=self.repo, asset_status=lambda: {'ready': True},
            candidate_review_hook=hook)
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid)
        service.wait(start['session_id'])
        return service, start, service.snapshot(start['session_id'], start['generation'])['candidates'], hook

    def test_confirming_the_named_student_then_approving_commits_it(self):
        student, _ = pick_student()
        s, start, items = self.service([n1_row(student)])
        self.assertTrue(items[0]['review_required'])
        self.assert_wire_candidate(items[0])
        confirmed = self.review(s, start, items[0], approve=False, reason=REVALIDATE, confirmed_fields=['student_id'])
        row, = selected_rows(confirmed)
        self.assertEqual(('verified', override.SOURCE, 1.0), (row['status'], row['source'], row['confidence']))
        self.assertFalse(confirmed['review_required'])
        self.assertEqual([], confirmed['audit'][-1]['confirmed_fields'])
        self.assert_wire_candidate(confirmed)
        approved = self.review(s, start, confirmed, approve=True, reason='applied_in_scan_page')
        self.assertTrue(approved['approved'])
        self.assert_wire_candidate(approved)
        revision = self.repo.get_state(self.pid)['revision']
        s.commit(**self.request(start, approved, revision, 'n1-apply'))
        self.assertEqual([student], [r['student_id'] for r in self.repo.get_state(self.pid)['students']])

    def test_approval_waits_for_the_confirmation(self):
        student, _ = pick_student()
        s, start, items = self.service([n1_row(student)])
        with self.assertRaises(ScannerError) as refused:
            self.review(s, start, items[0], approve=True, reason='applied_in_scan_page')
        self.assertEqual('review_required', refused.exception.code)
        after = s.snapshot(start['session_id'], start['generation'])['candidates'][0]
        self.assertEqual((items[0]['revision'], False, items[0]['evidence']),
                         (after['revision'], after['approved'], after['evidence']))
        revision = self.repo.get_state(self.pid)['revision']
        with self.assertRaises(ScannerError) as blocked:
            s.commit(**self.request(start, after, revision, 'n1-unconfirmed'))
        self.assertEqual('review_required', blocked.exception.code)

    def test_student_id_stays_refused_elsewhere(self):
        student, _ = pick_student()
        other = next(sid for sid in sorted(student_meta.all_ids()) if sid not in {student, x2.STUDENT['student_id']})
        s, start, items = self.service([{'payload': x2.STUDENT, 'evidence': []}, n1_row(student)])
        by_student = {item['payload']['student_id']: item for item in items}
        named = by_student[student]
        once, twice = ['student_id'], ['student_id', 'student_id']
        cases = [
            (by_student[x2.STUDENT['student_id']], None, REVALIDATE, once),
            (named, None, 'applied_in_scan_page', once),
            (named, {**named['payload'], 'student_id': other, 'provenance': {}}, REVALIDATE, once),
            (named, None, REVALIDATE, twice),
        ]
        for item, payload, reason, confirmed in cases:
            with self.subTest(student=item['payload']['student_id'], changed=payload is not None, reason=reason,
                              confirmed=confirmed):
                with self.assertRaises(ScannerError) as refused:
                    self.review(s, start, item, payload, approve=False, reason=reason, confirmed_fields=confirmed)
                self.assertEqual('invalid_payload', refused.exception.code)
        after = {item['payload']['student_id']: item
                 for item in s.snapshot(start['session_id'], start['generation'])['candidates']}
        self.assertEqual('uncertain', selected_rows(after[student])[0]['status'])

    def test_the_named_student_is_never_a_training_label(self):
        student, _ = pick_student()
        s, start, items, hook = self.hooked([n1_row(student, _answer_specimen={'fixture': 'synthetic'})])
        confirmed = self.review(s, start, items[0], approve=False, reason=REVALIDATE, confirmed_fields=['student_id'])
        hook.assert_not_called()
        edited = deepcopy(confirmed['payload'])
        edited['values']['level'] = 80
        self.review(s, start, confirmed, edited, approve=False, reason=REVALIDATE,
                    confirmed_fields=['student_id', 'level'])
        hook.assert_called_once()
        self.assertEqual(('level',), hook.call_args.args[7])

    def test_a_held_named_student_reopens_once_unconfirmed(self):
        student, _ = pick_student()
        s, start, items = self.service([n1_row(student)])
        s.defer_student(**self.request(start, items[0], 0, 'n1-hold'))
        # New repository and service instances, as X2 proves restart persistence.
        self.repo = JsonRepository(Path(self.temp.name))
        restored, _, _ = self.service([])
        pending = restored.pending_students(self.pid)
        # Q-P15 (gate 27): one saved row per student, and this one still applies a value, so it reopens once.
        self.assertEqual(1, len(pending['snapshot']['candidates']))
        session, item = pending['session'], pending['snapshot']['candidates'][0]
        self.assertEqual(student, item['payload']['student_id'])
        self.assertTrue(item['review_required'])
        self.assertEqual('uncertain', selected_rows(item)[0]['status'])
        self.assert_wire_candidate(item)
        with self.assertRaises(ScannerError) as refused:
            self.review(restored, session, item, approve=True, reason='explicit user confirmation')
        self.assertEqual('review_required', refused.exception.code)
        confirmed = self.review(restored, session, item, approve=False, reason=REVALIDATE,
                                confirmed_fields=['student_id'])
        self.assertEqual('verified', selected_rows(confirmed)[0]['status'])
        # Applying the reopened row drops the saved one (Q-P15 prune), as X2 shows for an ordinary held student.
        approved = self.review(restored, session, confirmed, approve=True, reason='applied_in_scan_page')
        revision = self.repo.get_state(self.pid)['revision']
        restored.commit(**self.request(session, approved, revision, 'n1-apply-held'))
        self.assertEqual([], self.repo.get_student_scan_review(self.pid)['candidates'])
        self.assertEqual([student], [r['student_id'] for r in self.repo.get_state(self.pid)['students']])


class _NamedRecognizer(FakeRecognizer):
    """F2's scripted recognizer, recording the named student the recovery passes on."""

    def __init__(self):
        super().__init__()
        self.selected_refs = []

    def identity(self, frame, selected_ref=None):
        self.selected_refs.append(selected_ref)
        return PanelIdentity(selected_ref, {'role': 'dealer'}, frame.copy(), True)


class _AttributeReader:
    """Stands in for StudentIdentityRecognizer.attributes (the five basic-tab reads)."""

    def __init__(self, values):
        self.values, self.error = dict(values), None
        self.last_attributes, self.last_attribute_observations = {}, {}

    def attributes(self, frame):
        if self.error is not None:
            raise self.error
        self.last_attributes = dict(self.values)
        self.last_attribute_observations = observed(self.values)
        return dict(self.values)

    def close(self):
        pass


class PanelOverrideTests(unittest.TestCase):
    def test_open_starts_from_the_named_student(self):
        ui = ScriptedUI(['basic', 'weapon', 'basic'])
        recognizer = _NamedRecognizer()
        machine = StudentPanelRecovery(ui, None, recognizer=recognizer)
        self.addCleanup(machine.close)
        target = {**TARGET, 'student_identity_override': {'student_id': 'n1_fixture'}}
        with patch('core.student_panel_recovery.Event', FastEvent):
            machine.open(target, FastEvent(), 'weapon', BUTTON).close()
            self.assertTrue(machine.baseline.selected)
            machine.restore(target)
        self.assertEqual(['n1_fixture'], recognizer.selected_refs)
        self.assertIsNone(machine.baseline)
        self.assertEqual(1, len(ui.actions))

    def recognizer(self, values):
        recognizer = StudentPanelRecognizer(RecognitionAssetCatalog())
        self.addCleanup(recognizer.close)
        recognizer._identity_reader = _AttributeReader(values)
        recognizer._canonical_ref = lambda ref: ref
        return recognizer

    def test_the_named_baseline_and_return_check_read_the_five_attributes(self):
        student, expected = pick_student()
        recognizer = self.recognizer(expected)
        axis = AXES[0]
        with same_metadata(expected), Image.new('RGB', (1280, 720), 'white') as frame:
            baseline = recognizer.identity(frame, selected_ref=student)
            self.addCleanup(baseline.portrait.close)
            self.assertEqual((student, True, expected), (baseline.student_ref, baseline.selected, baseline.attributes))
            self.assertTrue(recognizer.same_student(frame, baseline))
            recognizer._identity_reader.values[axis] = other_value(axis, expected[axis])
            self.assertFalse(recognizer.same_student(frame, baseline))
            recognizer._identity_reader.error = OSError('synthetic read failure')
            with self.assertRaises(ScannerError) as stopped:
                recognizer.identity(frame, selected_ref=student)
        self.assertEqual('panel_student_changed', stopped.exception.code)


class WeaponRecaptureOverrideTests(unittest.TestCase):
    """X8 doubles: the one weapon-unlock recapture of a named student."""

    def adapter(self, observations):
        adapter = WeaponUnlockStudentMatcher.__new__(WeaponUnlockStudentMatcher)
        adapter.capture = SimpleNamespace(wait_stable=Mock(return_value=Mock()))
        adapter.identity_recognizer = SimpleNamespace(identify=Mock(return_value=None),
                                                      last_attribute_observations=observations)
        adapter.matcher, adapter.texture_region, adapter.threshold, adapter.margin = None, None, 0.9, 0.1
        adapter.basic_recognizer = SimpleNamespace(recognize=Mock(return_value=basic(5, 60, 4)))
        return adapter

    def test_the_recapture_keeps_the_named_student(self):
        student, expected = pick_student()
        adapter = self.adapter(observed(expected))
        original = SimpleNamespace(images={}, close=Mock())
        replacement = SimpleNamespace(images={}, close=Mock())
        target = {'student_identity_override': {'student_id': student}}
        with (same_metadata(expected),
              patch.object(adapter, '_weapon_basic_state', side_effect=[obs('weapon_locked'), obs('weapon_equipped')]),
              patch.object(adapter, '_basic_crops', return_value=replacement)):
            result, values, evidence = adapter._recapture_weapon_unlock(
                original, basic(5, 60, None), SimpleNamespace(student_ref=student), target, Cancel())
        self.assertIs(result, replacement)
        self.assertEqual(4, values['weapon_star'].value)
        self.assertEqual('ok', evidence[0]['status'])

    def test_a_differing_axis_on_the_recapture_ends_the_scan(self):
        student, expected = pick_student()
        axis = AXES[0]
        adapter = self.adapter(observed(expected, **{axis: other_value(axis, expected[axis])}))
        original = SimpleNamespace(images={}, close=Mock())
        target = {'student_identity_override': {'student_id': student}}
        with (same_metadata(expected),
              patch.object(adapter, '_weapon_basic_state', return_value=obs('weapon_locked'))):
            with self.assertRaises(ScannerError) as stopped:
                adapter._recapture_weapon_unlock(original, basic(5, 60, None), SimpleNamespace(student_ref=student),
                                                 target, Cancel())
        self.assertEqual('identity_override_mismatch', stopped.exception.code)
        original.close.assert_not_called()


if __name__ == '__main__':
    unittest.main()
