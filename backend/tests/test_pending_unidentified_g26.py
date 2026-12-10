"""Gate 26 W1 (MMC, CM 2026-12-10 00:40): an unidentified pending row is not reopened after a restart.

12-10 00:07 (user, 0.99.3, UA photo w1-review-unidentified): after a full scan of 242 students, Kokoro's unidentified row
stayed under '확인 필요 1' with the chip '검토 대기'. The review board's bulk run saves every unapproved review row, the
unidentified one included, with scanner.candidate.defer. Only committing that candidate (or deleting the profile)
removes a pending row (contracts/student-scan-review-v1.md), discard cannot, and an unidentified candidate cannot be
committed. So after a restart '검토 대기 1명' came back for good, and each later full scan that met an unidentified
student and saved it added one more. The row holds no values (an unidentified visit reads none).
scanner.review.pending now leaves such rows out. They stay stored as they are and the read writes nothing, so what
becomes of them stays open for 1.0.1 (N1: the user picks the student).
"""
from __future__ import annotations

from copy import deepcopy
import json
from pathlib import Path
import tempfile
import unittest

from jsonschema import Draft202012Validator

from core.repository_store import JsonRepository
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScanBatchResult, ScannerError, ScannerSessionService
from core.student_scan_resilience import unidentified_candidate

ROOT = Path(__file__).resolve().parents[2]
STUDENT = {'version': 1, 'student_id': 'shiroko', 'values': {'level': 90}}
UNIDENTIFIED = {'version': 1, 'student_id': None, 'values': {}, 'provenance': {}}


class PendingUnidentifiedTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.repo = JsonRepository(Path(self.temp.name))
        self.pid = self.repo.create_profile('Synthetic W1', 'w1-pc')['profile']['profile_id']

    def make_service(self, rows=()):
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(list(rows)), 'completed'),
            inventory_matcher=lambda *_: [], repository=self.repo, asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        return service

    def scan(self, rows):
        service = self.make_service(rows)
        start = service.start('student', 'fixture', self.pid)
        service.wait(start['session_id'])
        return service, start, service.snapshot(start['session_id'], start['generation'])['candidates']

    def defer(self, service, start, item, key):
        revision = self.repo.get_state(self.pid)['revision']
        return service.defer_student(
            session_id=start['session_id'], generation=start['generation'], candidate_id=item['candidate_id'],
            candidate_revision=item['revision'], profile_id=self.pid, expected_repository_revision=revision,
            idempotency_key=key)

    def restart(self):
        """New repository and service instances, as the app starts a new backend after it was closed."""
        self.repo = JsonRepository(Path(self.temp.name))
        return self.make_service()

    @staticmethod
    def unknown():
        return unidentified_candidate(ScannerError('identity_unconfirmed', 'no candidate'))

    def test_the_unidentified_candidate_is_saved_as_before(self):
        """The defer itself is unchanged (contract: it can be deferred) and keeps the exact scanner-only payload."""
        service, start, items = self.scan([self.unknown()])
        self.assertEqual(UNIDENTIFIED, items[0]['payload'])
        self.assertTrue(items[0]['review_required'])
        self.assertEqual('pending_review', self.defer(service, start, items[0], 'defer-unknown')['disposition'])
        stored, = self.repo.get_student_scan_review(self.pid)['candidates']
        self.assertEqual(UNIDENTIFIED, stored['payload'])

    def test_an_unidentified_pending_row_stays_stored_but_is_not_reopened(self):
        rows = [{'payload': STUDENT, 'review_required': True, 'evidence': []}, self.unknown()]
        service, start, items = self.scan(rows)
        known = next(item for item in items if item['payload']['student_id'] == 'shiroko')
        unknown = next(item for item in items if item['payload']['student_id'] is None)
        self.defer(service, start, known, 'defer-known')
        self.defer(service, start, unknown, 'defer-unknown')
        restored = self.restart()
        before = self.repo.get_student_scan_review(self.pid)
        self.assertEqual({known['candidate_id'], unknown['candidate_id']},
                         {row['candidate_id'] for row in before['candidates']})
        pending = restored.pending_students(self.pid)
        reopened = pending['snapshot']['candidates']
        self.assertEqual([known['candidate_id']], [item['candidate_id'] for item in reopened])
        self.assertTrue(reopened[0]['review_required'])
        self.assertFalse(reopened[0]['approved'])
        # The read writes nothing: the unidentified row stays stored as it was, and the revision stays.
        self.assertEqual(before, self.repo.get_student_scan_review(self.pid))
        self.assertEqual(before['revision'], pending['revision'])
        # The identified row goes on as before: approve and commit remove its pending row. Since A5 (MMC 12-10)
        # the unidentified row goes in the same commit (it carries no values and can never be applied).
        session = pending['session']
        reviewed = restored.review(session['session_id'], session['generation'], reopened[0]['candidate_id'],
                                   reopened[0]['revision'], reopened[0]['payload'], approve=True,
                                   reason='explicit user confirmation')
        restored.commit(session_id=session['session_id'], generation=session['generation'],
                        candidate_id=reviewed['candidate_id'], candidate_revision=reviewed['revision'],
                        profile_id=self.pid, expected_repository_revision=before['revision'],
                        idempotency_key='apply-known')
        self.assertEqual(['shiroko'], [row['student_id'] for row in self.repo.get_state(self.pid)['students']])
        self.assertEqual([], self.repo.get_student_scan_review(self.pid)['candidates'])
        self.assertEqual([], self.restart().pending_students(self.pid)['snapshot']['candidates'])

    def test_only_unidentified_rows_reopen_an_empty_review_and_a_new_scan_starts(self):
        service, start, items = self.scan([self.unknown()])
        self.defer(service, start, items[0], 'defer-unknown')
        restored = self.restart()
        pending = restored.pending_students(self.pid)
        self.assertEqual([], pending['snapshot']['candidates'])
        self.assertEqual(1, len(self.repo.get_student_scan_review(self.pid)['candidates']))
        # Nothing pending blocks a scan: the backend refuses a start only while another session runs.
        started = restored.start('student', 'fixture', self.pid)
        restored.wait(started['session_id'])
        self.assertEqual([], restored.snapshot(started['session_id'], started['generation'])['candidates'])

    def test_the_wire_answer_without_the_unidentified_row_matches_the_schema(self):
        service, start, items = self.scan([self.unknown()])
        self.defer(service, start, items[0], 'defer-unknown')
        schema = Draft202012Validator(json.loads((ROOT / 'contracts/scanner-protocol-v1.schema.json').read_bytes()))
        request = {'protocol': 1, 'id': 'w1', 'type': 'request', 'method': 'scanner.review.pending',
                   'payload': {'profile_id': self.pid}}
        schema.validate(request)
        response = ScannerProtocolV1(self.restart()).handle(request)
        self.assertNotIn('error', response['payload'])
        schema.validate(response)
        self.assertEqual([], response['payload']['snapshot']['candidates'])


if __name__ == '__main__':
    unittest.main()
