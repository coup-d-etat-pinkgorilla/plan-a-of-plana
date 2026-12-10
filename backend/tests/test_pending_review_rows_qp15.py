"""Q-P15 (MMC, CM 2026-12-10 10:50): one pending student review row per student, and no row that would apply nothing.

12-10 10:37 (user, UI test account, UA reading): 16 saved pending rows, 15 shown. Rows were keyed by scan candidate only,
so every bulk run that saved a review row added one more for the same student (Nagisa had two), and a row went only
when that exact candidate was applied. Six rows already equalled the confirmed values, so applying them changed
nothing, yet each needed both other outfits answered, a passing re-check and an apply to go (discard is off for a
saved row and the contract has no delete).
Now saving a row replaces the saved rows of its student and drops saved rows that would apply nothing; applying a scan
of a student drops that student's older rows and rows that then apply nothing; the restored review reopens only the
last row of each student that still applies something and writes nothing. Unidentified rows an earlier build saved go
with the next save or commit (A5, CM 12:00). The wire is unchanged.
"""
from __future__ import annotations

from copy import deepcopy
from pathlib import Path
import tempfile
import unittest

import test_student_reconciliation as fixtures
from core.repository_store import JsonRepository
from core.scanner_session import ScanBatchResult, ScannerError, ScannerSessionService
from core.student_candidate_validation import StudentCandidateValidator
from core.student_reconciliation_adapter import StudentReconciliation
from core.student_scan_resilience import unidentified_candidate

AKANE, BUNNY, UNIFORM = 13000, 20019, 20057


def student(student_id, level):
    return {'payload': {'version': 1, 'student_id': student_id, 'values': {'level': level}},
            'review_required': True, 'evidence': []}


class PendingReviewRowsTests(unittest.TestCase):
    engine = StudentReconciliation()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='synthetic-qp15-')
        self.addCleanup(self.temp.cleanup)
        self.repo = JsonRepository(Path(self.temp.name))
        self.pid = self.repo.create_profile('Synthetic QP15', 'qp15-pc')['profile']['profile_id']

    def service(self, rows=(), *, roster=False, validator=False):
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(list(rows)), 'completed', coverage_complete=True,
                                                       roster_complete=roster),
            inventory_matcher=lambda *_: [], repository=self.repo, asset_status=lambda: {'ready': True},
            student_validator=StudentCandidateValidator(self.repo) if validator else None)
        self.addCleanup(service.close)
        return service

    def scan(self, rows, **kwargs):
        service = self.service(rows, **kwargs)
        start = service.start('student', 'fixture', self.pid, student_scan_mode='full')
        service.wait(start['session_id'])
        return service, start, service.snapshot(start['session_id'], start['generation'])['candidates']

    def request(self, start, item, key):
        return dict(session_id=start['session_id'], generation=start['generation'], candidate_id=item['candidate_id'],
                    candidate_revision=item['revision'], profile_id=self.pid,
                    expected_repository_revision=self.repo.get_state(self.pid)['revision'], idempotency_key=key)

    def defer(self, service, start, item, key):
        return service.defer_student(**self.request(start, item, key))

    def apply(self, service, start, item, key):
        if item['review_required'] and not item['approved']:
            item = service.review(start['session_id'], start['generation'], item['candidate_id'], item['revision'],
                                  item['payload'], approve=True, reason='explicit user confirmation')
        return service.commit(**self.request(start, item, key))

    def stored(self):
        return [(row['candidate_id'], row['payload']['student_id'])
                for row in self.repo.get_student_scan_review(self.pid)['candidates']]

    def reopen(self):
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult([], 'completed'), inventory_matcher=lambda *_: [],
            repository=JsonRepository(Path(self.temp.name)), asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        return service.pending_students(self.pid)

    def by_student(self, items, student_id):
        return next(item for item in items if item['payload']['student_id'] == student_id)

    def test_a_later_save_replaces_the_older_row_of_its_student_only(self):
        service, start, items = self.scan([student('shiroko', 80), student('hoshino', 70)])
        for item in items:
            self.defer(service, start, item, 'first-' + item['payload']['student_id'])
        service, start, (later,) = self.scan([student('shiroko', 81)])
        self.defer(service, start, later, 'second')
        hoshino = self.by_student(items, 'hoshino')
        self.assertEqual([(hoshino['candidate_id'], 'hoshino'), (later['candidate_id'], 'shiroko')], self.stored())

    def test_saving_the_same_row_again_keeps_one_row(self):
        service, start, (item,) = self.scan([student('shiroko', 80)])
        self.defer(service, start, item, 'once')
        reviewed = service.review(start['session_id'], start['generation'], item['candidate_id'], item['revision'],
                                  item['payload'], approve=False, reason='edited_and_revalidated_in_scan_page',
                                  confirmed_fields=[])
        self.defer(service, start, reviewed, 'twice')
        row, = self.repo.get_student_scan_review(self.pid)['candidates']
        self.assertEqual((item['candidate_id'], reviewed['revision']), (row['candidate_id'], row['revision']))

    def test_applying_a_scan_drops_the_older_rows_of_that_student(self):
        service, start, items = self.scan([student('shiroko', 80), student('hoshino', 70)])
        for item in items:
            self.defer(service, start, item, 'first-' + item['payload']['student_id'])
        service, start, (newer,) = self.scan([student('shiroko', 85)])
        self.apply(service, start, newer, 'apply-newer')
        self.assertEqual({'shiroko': {'level': 85}},
                         {row['student_id']: row['values'] for row in self.repo.get_state(self.pid)['students']})
        self.assertEqual([(self.by_student(items, 'hoshino')['candidate_id'], 'hoshino')], self.stored())

    def test_a_row_that_would_apply_nothing_is_not_reopened_and_goes_on_the_next_save(self):
        service, start, (item,) = self.scan([student('shiroko', 90)])
        self.apply(service, start, item, 'confirm')
        service, start, (same,) = self.scan([student('shiroko', 90)])
        self.defer(service, start, same, 'hold-same')
        self.assertEqual([(same['candidate_id'], 'shiroko')], self.stored(), 'the saved row is kept as sent')
        before = self.repo.get_student_scan_review(self.pid)
        pending = self.reopen()
        self.assertEqual([], pending['snapshot']['candidates'])
        self.assertEqual(before, self.repo.get_student_scan_review(self.pid), 'reading writes nothing')
        service, start, (other,) = self.scan([student('hoshino', 70)])
        self.defer(service, start, other, 'hold-other')
        self.assertEqual([(other['candidate_id'], 'hoshino')], self.stored())

    def test_rows_saved_before_this_change_reopen_once_per_student_and_stay_stored(self):
        confirmed = [{'version': 1, 'student_id': 'hoshino', 'values': {'level': 70}}]
        revision = self.repo.get_state(self.pid)['revision']
        self.repo.update_students(self.pid, confirmed, revision, 'confirm-hoshino', manual=True)
        unknown = unidentified_candidate(ScannerError('identity_unconfirmed', 'no candidate'))
        service, start, items = self.scan([student('shiroko', 80), student('shiroko', 81), student('hoshino', 70),
                                           unknown])
        # As builds before Q-P15 did: four saves, four rows (two of Shiroko, one that applies nothing, one unidentified).
        rows = [{'candidate_id': item['candidate_id'], 'revision': item['revision'], 'payload': item['payload'],
                 'evidence': item['evidence'], 'audit': item['audit']} for item in items]

        def legacy(_catalog, profile):
            profile['student_scan_review'] = {'version': 1, 'candidates': deepcopy(rows)}
        self.repo._catalog_mutation(self.pid, self.repo.get_state(self.pid)['revision'], 'legacy-rows',
                                    'legacy-rows', legacy)
        before = self.repo.get_student_scan_review(self.pid)
        self.assertEqual(4, len(before['candidates']))
        pending = self.reopen()
        reopened = pending['snapshot']['candidates']
        self.assertEqual([(items[1]['candidate_id'], {'level': 81})],
                         [(row['candidate_id'], row['payload']['values']) for row in reopened])
        self.assertEqual(before, self.repo.get_student_scan_review(self.pid))
        self.assertEqual(before['revision'], pending['revision'])

    def test_unidentified_rows_go_with_the_next_save_or_commit(self):
        unknown = unidentified_candidate(ScannerError('identity_unconfirmed', 'no candidate'))
        service, start, items = self.scan([unknown, student('shiroko', 80)])
        self.defer(service, start, items[0], 'first-unknown')
        self.assertEqual([(items[0]['candidate_id'], None)], self.stored(), 'the saved row itself is kept as sent')
        self.defer(service, start, items[1], 'first-shiroko')
        self.assertEqual([(items[1]['candidate_id'], 'shiroko')], self.stored())
        row = {key: items[0][key] for key in ('candidate_id', 'revision', 'payload', 'evidence', 'audit')}

        def legacy(_catalog, profile):
            profile['student_scan_review'] = {'version': 1, 'candidates': [deepcopy(row)]}
        self.repo._catalog_mutation(self.pid, self.repo.get_state(self.pid)['revision'], 'legacy-unknown',
                                    'legacy-unknown', legacy)
        self.assertEqual([(items[0]['candidate_id'], None)], self.stored(), 'as builds before 1.0.0 left it')
        service, start, (hoshino,) = self.scan([student('hoshino', 70)])
        self.apply(service, start, hoshino, 'apply-hoshino')
        self.assertEqual([], self.stored())

    # The user's case, with the real stat check: Akane's two other outfits unknown without the list proof.

    def akane(self):
        return fixtures.ReconciliationTests.candidate(self, 'akane', 22, {AKANE: 22, BUNNY: 0, UNIFORM: 0})

    def test_akane_without_the_list_proof_keeps_one_row_and_none_once_confirmed(self):
        for n in (1, 2):
            service, start, (item,) = self.scan([self.akane()], validator=True)
            check = next(e for e in item['evidence'] if e['field'] == 'student_stat_validation')
            self.assertEqual((True, 'dependency_missing'), (item['review_required'], check['status']))
            self.defer(service, start, item, f'bulk-{n}')
            self.assertEqual([(item['candidate_id'], 'akane')], self.stored())
        service, start, (proof,) = self.scan([self.akane()], roster=True, validator=True)
        self.assertFalse(proof['review_required'])
        self.apply(service, start, proof, 'apply-proof')
        self.assertEqual([], self.stored())
        service, start, (again,) = self.scan([self.akane()], validator=True)
        self.assertTrue(again['review_required'], 'the stat check rule itself is unchanged here (Q-P15 (3) is CF)')
        self.defer(service, start, again, 'bulk-3')
        self.assertEqual([], self.reopen()['snapshot']['candidates'])


if __name__ == '__main__':
    unittest.main()
