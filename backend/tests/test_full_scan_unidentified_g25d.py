"""㉕-d V1 (MMC, CM 2026-12-09 09:55): a full student scan with an unidentified visit reaches its end in the app.

12-09 09:27 and 09:39 (user, 0.99.2): both full scans of 242 owned students stopped at 242/242. The app logged "Invalid
protocol event envelope", then "Backend process exited unexpectedly with code -1": it ends the backend itself when an
event breaks its rules (planning_protocol_client.dart _fatalProtocolError). A full scan sends its candidates after the
walk, each after family reconciliation, which also wrote its receipt (status not_applicable) into the payload of an
unidentified student: Kokoro, released in Korea on 12-08, has no scan portrait yet. The contract keeps that payload
exactly {version: 1, student_id: null, values: {}, provenance: {}} (contracts/student-scan-review-v1.md), the app takes
no other (scanner_service.dart isUnidentifiedStudentPayload), and the schema leaves a student payload open, so no
backend test saw it. 0.99.0 scanned 240 students, all identified; a one-student scan skips reconciliation.
The app's rules for the event kinds this scan sends are copied below from the 0.99.2 app. Sheet: v1-cause.md.
"""
from __future__ import annotations

from copy import deepcopy
import json
from pathlib import Path
import re
import tempfile
import unittest

import test_student_reconciliation as fixtures
from core import student_meta
from core.repository_store import JsonRepository
from core.scanner_diagnostics import StudentVisitProgress
from core.scanner_session import ScanBatchResult, ScannerError, ScannerSessionService, SessionCandidate
from core.student_candidate_validation import StudentCandidateValidator
from core.student_reconciliation_adapter import StudentReconciliation
from core.student_scan_resilience import unidentified_candidate
from core.student_stats_catalog import student_stat_record

OWNED = 242  # the user's roster on 12-09
UNIDENTIFIED = {'version': 1, 'student_id': None, 'values': {}, 'provenance': {}}

# The 0.99.2 app's event rules (frontend/lib/services), for the kinds a student scan without an input policy sends.
BASE_KEYS = {'session_id', 'generation', 'sequence', 'scan_kind', 'event_kind'}
SCAN_KINDS = {'student', 'inventory', 'tactical_lobby'}
STUDENT_REF = re.compile(r'[a-z0-9_]+(?:#[1-9][0-9]*)?')
REASONS = {'single_complete', 'full_complete', 'identity_review_limit', 'navigation_limit', 'navigation_unconfirmed',
           'cancelled', 'failed', 'restored_review', 'unknown'}
TERMINATION_KEYS = {'version', 'reason', 'last_student_id', 'last_student_index', 'processed_students',
                    'collected_candidates', 'total_students', 'coverage_complete'}


def whole(value) -> bool:
    return type(value) is int


def text(value) -> bool:
    return isinstance(value, str) and bool(value)


def unidentified_payload(payload) -> bool:
    """scanner_service.dart isUnidentifiedStudentPayload: exactly these four keys."""
    return (isinstance(payload, dict) and len(payload) == 4 and 'student_id' in payload
            and payload['student_id'] is None and whole(payload.get('version')) and payload['version'] == 1
            and isinstance(payload.get('values'), dict) and not payload['values']
            and isinstance(payload.get('provenance'), dict) and not payload['provenance'])


def candidate_ok(value) -> bool:
    """planning_protocol_client.dart _validScannerCandidate."""
    if not isinstance(value, dict):
        return False
    payload = value.get('payload')
    if (value.get('scan_kind') == 'student' and isinstance(payload, dict) and 'student_id' in payload
            and not isinstance(payload['student_id'], str) and not unidentified_payload(payload)):
        return False
    return (isinstance(value.get('candidate_id'), str) and isinstance(value.get('session_id'), str)
            and whole(value.get('generation')) and whole(value.get('revision'))
            and value.get('scan_kind') in SCAN_KINDS and isinstance(payload, dict)
            and isinstance(value.get('evidence'), list) and type(value.get('review_required')) is bool
            and type(value.get('approved')) is bool and isinstance(value.get('audit'), list))


def termination_ok(value) -> bool:
    """scanner_service.dart ScannerStudentTermination.fromWire."""
    if (not isinstance(value, dict) or set(value) != TERMINATION_KEYS or not whole(value['version'])
            or value['version'] != 1):
        return False
    sid, index, total, coverage = (value[key] for key in
                                   ('last_student_id', 'last_student_index', 'total_students', 'coverage_complete'))
    if (value['reason'] not in REASONS
            or (sid is not None and not (isinstance(sid, str) and STUDENT_REF.fullmatch(sid)))
            or (index is not None and not (whole(index) and index >= 1))
            or not (whole(value['processed_students']) and value['processed_students'] >= 0)
            or not (whole(value['collected_candidates']) and value['collected_candidates'] >= 0)
            or (total is not None and not (whole(total) and total >= 0))
            or (coverage is not None and type(coverage) is not bool)):
        return False
    if value['reason'] == 'full_complete':
        return coverage is True
    if value['reason'] in {'single_complete', 'restored_review'}:
        return coverage is None
    if value['reason'] == 'unknown':
        return coverage is not True
    return coverage is False


def app_accepts(event) -> bool:
    """planning_protocol_client.dart _validEventEnvelope; False is the app's fatal protocol error."""
    if (not isinstance(event, dict) or set(event) != {'protocol', 'type', 'method', 'payload'}
            or event['protocol'] != 1 or event['type'] != 'event' or event['method'] != 'scanner.session.event'
            or not isinstance(event['payload'], dict)):
        return False
    value = event['payload']
    if not (text(value.get('session_id')) and whole(value.get('generation')) and value['generation'] > 0
            and whole(value.get('sequence')) and value['sequence'] > 0 and value.get('scan_kind') in SCAN_KINDS):
        return False
    extra, kind = set(value) - BASE_KEYS, value.get('event_kind')
    if kind == 'phase':
        return extra <= {'phase'} and text(value.get('phase'))
    if kind == 'progress':
        total = value.get('total')
        return (extra <= {'current', 'total', 'message_key'} and whole(value.get('current'))
                and (total is None or (whole(total) and total >= 0)) and text(value.get('message_key')))
    if kind == 'feedback':
        return (extra <= {'student_id', 'field', 'values'} and text(value.get('student_id'))
                and text(value.get('field')) and isinstance(value.get('values'), dict))
    if kind == 'candidate':
        return extra <= {'candidate'} and candidate_ok(value.get('candidate'))
    if kind == 'diagnostic':
        return extra <= {'code', 'message'} and text(value.get('code')) and isinstance(value.get('message'), str)
    if kind == 'terminal':
        # This scan completes: the app's error and input_failure rules are not copied, so either key fails here.
        return (extra <= {'outcome', 'termination'} and value.get('outcome') in {'completed', 'cancelled', 'failed'}
                and ('termination' not in value
                     or (value['scan_kind'] == 'student' and termination_ok(value['termination']))))
    return False  # pause, input-section and inventory kinds: this scan sends none


class FullScanUnidentifiedEndTests(unittest.TestCase):
    candidate = fixtures.ReconciliationTests.candidate

    @classmethod
    def setUpClass(cls):
        cls.engine = StudentReconciliation()
        cls.roster = cls.owned_roster()

    @classmethod
    def owned_roster(cls) -> list[dict]:
        """OWNED identified rows read as a scan reads them (every field ok), Korean-server catalog students in id order
        (a Korean account owns no Japan-first student). The visited outfits of one family read each other's bond (20)
        and the others count as not owned, so each row's four stats follow the formula."""
        chosen = []
        for student_id in sorted(student_meta.all_ids()):
            if student_meta.is_jp_only(student_id):
                continue
            try:
                record = student_stat_record(student_id, catalog=cls.engine.catalog)
                cls.candidate(cls, student_id, 20, {number: 0 for number in record.relationship.alternate_ids})
            except (KeyError, TypeError, ValueError):
                continue  # no stat record or no formula stats: a scan could not verify it either
            chosen.append((student_id, record))
            if len(chosen) == OWNED:
                break
        if len(chosen) != OWNED:
            raise AssertionError(f'the catalog gives {len(chosen)} students with stats, not {OWNED}')
        numbers = {record.schaledb_id for _, record in chosen}
        return [cls.candidate(cls, student_id, 20, {number: 20 if number in numbers else 0
                                                     for number in record.relationship.alternate_ids})
                for student_id, record in chosen]

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='synthetic-v1-')
        self.addCleanup(temp.cleanup)
        self.repo = JsonRepository(Path(temp.name))
        self.pid = self.repo.create_profile('Synthetic V1', 'fixture')['profile']['profile_id']

    def scan(self, rows):
        """The walk visits rows in order and hands its batch over at the end, as the full walker does (an unidentified
        visit keyed as student_scan_resilience keys it); every event passes through JSON like the stdio line."""
        events = []

        def matcher(_context, _cancel, progress):
            visits = StudentVisitProgress(progress)
            for index, row in enumerate(rows):
                student_id = row['payload']['student_id']
                visits.begin()
                if student_id is None:
                    visits(index, None, 'scanner.student.identify')
                    visits.record(f'__unidentified_visit_{index}', [row])
                    continue
                visits(index, None, 'scanner.student.identify',
                       {'student_id': student_id, 'field': 'student_id', 'values': {}})
                visits(index + 1, None, 'scanner.student.matched')
                visits.record(student_meta.split_form_ref(student_id)[0], [row])
            return visits.finish(ScanBatchResult(deepcopy(rows), 'completed', coverage_complete=True))

        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=matcher, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True}, student_validator=StudentCandidateValidator(self.repo),
            event_sink=lambda event: events.append(json.loads(json.dumps(event, ensure_ascii=False, allow_nan=False))),
            candidate_review_hook=lambda *_: self.fail('the end of a scan must not train recognition'))
        self.addCleanup(service.close)
        # The app starts every student scan with include_diagnostics (scanner_service.dart, X2V).
        start = service.start('student', 'fixture', self.pid, student_scan_mode='full', include_diagnostics=True)
        service.wait(start['session_id'], timeout=120)  # 243 rows and their family reconciliation, not 5 s
        return service, start, events

    def test_the_full_scan_reaches_its_end_with_an_unidentified_visit(self):
        """242 owned students and one unidentified, last or in the middle; the app refuses none of the events."""
        last_identified = self.roster[-1]['payload']['student_id']
        for at, last in ((OWNED, (None, OWNED + 1)), (OWNED // 2, (last_identified, OWNED + 1))):
            with self.subTest(unidentified_at=at):
                self.setUp()
                rows = deepcopy(self.roster)
                rows.insert(at, unidentified_candidate(ScannerError('identity_unconfirmed', 'no candidate')))
                service, start, events = self.scan(rows)
                self.assertEqual([], [(event['payload'].get('sequence'), event['payload'].get('event_kind'))
                                      for event in events if not app_accepts(event)], 'events the app refuses')
                self.assertEqual(list(range(1, len(events) + 1)), [event['payload']['sequence'] for event in events])
                end = events[-1]['payload']
                self.assertEqual(('terminal', 'completed'), (end['event_kind'], end.get('outcome')))
                termination = end['termination']
                self.assertEqual(('full_complete', True, OWNED + 1, OWNED + 1),
                                 (termination['reason'], termination['coverage_complete'],
                                  termination['processed_students'], termination['collected_candidates']))
                self.assertEqual(last, (termination['last_student_id'], termination['last_student_index']))
                cards = [event['payload']['candidate'] for event in events
                         if event['payload']['event_kind'] == 'candidate']
                self.assertEqual(OWNED + 1, len(cards))
                unknown = [card for card in cards if card['payload']['student_id'] is None]
                self.assertEqual(1, len(unknown))
                self.assertEqual(UNIDENTIFIED, unknown[0]['payload'])
                self.assertEqual((True, False), (unknown[0]['review_required'], unknown[0]['approved']))
                # Identified students keep their family receipt, as before.
                self.assertEqual([], [card['payload']['student_id'] for card in cards
                                      if card['payload']['student_id'] is not None
                                      and 'reconciliation' not in card['payload']])
                # The read the app recovers with after an end gives the same exact form.
                snapshot = json.loads(json.dumps(service.snapshot(start['session_id'], start['generation'],
                                                                  include_diagnostics=True)))
                self.assertEqual('completed', snapshot['terminal'])
                self.assertEqual([], [card['candidate_id'] for card in snapshot['candidates']
                                      if not candidate_ok(card)])

    def test_an_unidentified_candidate_takes_no_family_receipt(self):
        """An unidentified row's family result is always not_applicable; the payload keeps its exact form."""
        result = self.engine.analyze([unidentified_candidate(ScannerError('identity_unconfirmed', 'no candidate'))])[0]
        self.assertEqual('not_applicable', result['reconciliation']['status'])
        service = ScannerSessionService(target_provider=lambda: [], student_matcher=lambda *_: [],
                                        inventory_matcher=lambda *_: [], repository=self.repo,
                                        asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        item = SessionCandidate('synthetic-v1', 'synthetic-session', 1, 'student', deepcopy(UNIDENTIFIED), [], True)
        service._attach_reconciliation(item, result, independent_review=True)
        self.assertEqual(UNIDENTIFIED, item.payload)
        self.assertIsNone(item.reconciliation_context)
        self.assertTrue(item.review_required)


if __name__ == '__main__':
    unittest.main()
