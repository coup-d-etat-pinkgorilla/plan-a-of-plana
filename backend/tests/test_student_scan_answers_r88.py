"""R-88 (3) (CM 12-02 23:55): a review the user closed is not opened again by the next scan.

12-02 (MMC r88): the reviews that '재검증' could not close were favorites seen only by their orange dot and other
outfits no scan visited. (1) and (2) let the user answer them; this slice keeps the answers. Applying a reviewed
student records, in the same transaction:
- the favorite the user picked on a dot-only read, with a 16 x 16 grey fingerprint of the slot's tier area;
- the other outfits the user said they do not own (and drops that record for an outfit later answered as owned).
The next scan carries the favorite only when its own dot-only read shows the same picture, and counts an unowned
outfit as rank 0 only where it did not visit it and the profile does not hold it. A wrong carried outfit answer
surfaces as a stat conflict, never as a silent value.
All pictures are synthetic; no game image is used.
"""
from copy import deepcopy
from datetime import datetime, timezone
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator
from PIL import Image, ImageDraw

import test_reconciliation_session as sessions
import test_student_favorite_proof_r73 as favorite
from core import student_scan_answers as answers
from core.current_history import HistoryError
from core.repository_store import JsonRepository, RepositoryError
from core.scan_commit_history_context import ScanCommitHistoryContext
from core.scanner_session import ScannerSessionService, ScanBatchResult
from core.student_candidate_validation import StudentCandidateValidator
from core.student_stats_catalog import student_stat_record

ROOT = Path(__file__).resolve().parents[2]
AT = '2026-12-03T00:00:00.000000Z'
SLOT = '28' * 256          # a flat grey 40 tier area
SLOT_AGAIN = '2a' * 256    # the same slot, captured again (grey 42)
OTHER_SLOT = 'c8' * 256    # a tier label drawn over it (grey 200)
HIFUMI, HIFUMI_SWIMSUIT = favorite.HIFUMI, favorite.HIFUMI_SWIMSUIT


def context(student_id, review_answers=None, candidate='candidate-1'):
    raw = {'source': 'scan', 'session_id': 'session-1', 'generation': 1, 'candidate_id': candidate,
           'candidate_revision': 1, 'scan_kind': 'student', 'inventory_scan_profile': None,
           'applied_keys': [student_id], 'excluded_keys': [], 'retry_of': None}
    if review_answers is not None:
        raw['review_answers'] = review_answers
    return raw


def slot_picture(label=False, scale=1):
    image = Image.new('RGB', (18, 15))
    draw = ImageDraw.Draw(image)
    for x in range(18):
        draw.line((x, 0, x, 14), fill=(30 + 2 * x, 30 + 2 * x, 38 + 2 * x))
    if label:
        draw.rectangle((4, 3, 13, 11), fill=(235, 235, 235))
    return image.resize((18 * scale, 15 * scale), Image.Resampling.NEAREST) if scale != 1 else image


class FingerprintTests(unittest.TestCase):
    def test_the_same_slot_matches_at_another_size_and_a_label_does_not(self):
        plain, larger, labelled = slot_picture(), slot_picture(scale=2), slot_picture(label=True)
        try:
            first = answers.slot_fingerprint(plain)
            self.assertTrue(answers.is_fingerprint(first))
            self.assertTrue(answers.same_slot(first, answers.slot_fingerprint(larger)))
            self.assertFalse(answers.same_slot(first, answers.slot_fingerprint(labelled)))
            self.assertIsNone(answers.slot_fingerprint(None))
            self.assertFalse(answers.same_slot(first, None))
            self.assertTrue(answers.same_slot(SLOT, SLOT_AGAIN))
            self.assertFalse(answers.same_slot(SLOT, OTHER_SLOT))
        finally:
            for image in (plain, larger, labelled):
                image.close()


class RecordTests(unittest.TestCase):
    def test_application_answers_fold_into_one_strict_record(self):
        profile = {}
        answers.record(profile, {'student_id': 'kaede', 'unowned_ids': [], 'owned_ids': [],
                                 'favorite': {'value': 'T1', 'slot_fingerprint': SLOT}}, AT)
        answers.record(profile, {'student_id': 'akane', 'unowned_ids': [20019, 20057], 'owned_ids': []}, AT)
        stored = profile['student_scan_answers']
        self.assertEqual(stored, answers.answers_from_wire(stored))
        self.assertEqual([('kaede', 'T1', 'favorite_tier_not_checked')],
                         [(r['student_id'], r['value'], r['reason']) for r in stored['favorites']])
        self.assertEqual([20019, 20057], [r['schaledb_id'] for r in stored['unowned']])
        # A newer answer for the same student replaces the favorite; an owned answer drops the unowned one.
        answers.record(profile, {'student_id': 'kaede', 'unowned_ids': [], 'owned_ids': [],
                                 'favorite': {'value': 'empty', 'slot_fingerprint': OTHER_SLOT}}, AT)
        answers.record(profile, {'student_id': 'akane', 'unowned_ids': [], 'owned_ids': [20019]}, AT)
        stored = profile['student_scan_answers']
        self.assertEqual([('kaede', 'empty', OTHER_SLOT)],
                         [(r['student_id'], r['value'], r['slot_fingerprint']) for r in stored['favorites']])
        self.assertEqual([20057], [r['schaledb_id'] for r in stored['unowned']])
        answers.record(profile, {'student_id': 'akane', 'unowned_ids': [], 'owned_ids': [20057]}, AT)
        self.assertEqual(1, len(profile['student_scan_answers']['favorites']))
        bad = deepcopy(profile['student_scan_answers'])
        for broken in ({**bad, 'extra': 1}, {**bad, 'version': True},
                       {**bad, 'favorites': [{**bad['favorites'][0], 'slot_fingerprint': SLOT[:-2]}]},
                       {**bad, 'favorites': bad['favorites'] * 2},
                       {**bad, 'favorites': [{**bad['favorites'][0], 'value': 'T3'}]},
                       {**bad, 'favorites': [{**bad['favorites'][0], 'answered_at': '2026-12-03'}]},
                       {**bad, 'unowned': [{'schaledb_id': True, 'student_id': 'akane', 'answered_at': AT}]}):
            with self.subTest(broken=broken), self.assertRaises(ValueError):
                answers.answers_from_wire(broken)

    def test_an_empty_record_is_dropped(self):
        profile = {}
        answers.record(profile, {'student_id': 'akane', 'unowned_ids': [20019], 'owned_ids': []}, AT)
        answers.record(profile, {'student_id': 'akane', 'unowned_ids': [], 'owned_ids': [20019]}, AT)
        self.assertNotIn('student_scan_answers', profile)


class ContextTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        schema = json.loads((ROOT / 'contracts/scan-commit-history-context-v1.schema.json').read_text(encoding='utf-8'))
        cls.schema = schema
        cls.validator = Draft202012Validator(schema)

    def test_a_student_application_carries_its_answers_and_matches_the_schema(self):
        review = {'student_id': 'kaede', 'unowned_ids': [], 'owned_ids': [10059],
                  'favorite': {'value': 'empty', 'slot_fingerprint': SLOT}}
        raw = context('kaede', review)
        self.assertEqual([], list(self.validator.iter_errors(raw)))
        built = ScanCommitHistoryContext.from_wire(raw, bucket='students')
        self.assertEqual(raw, built.to_wire())
        self.assertEqual(context('kaede'), ScanCommitHistoryContext.from_wire(context('kaede'), bucket='students').to_wire())
        favorite_values = self.schema['properties']['review_answers']['properties']['favorite']['properties']['value']['enum']
        self.assertEqual(list(answers.favorite_values()), favorite_values)

    def test_answers_are_refused_for_inventory_another_student_or_nothing(self):
        cases = {
            'inventory': (context('kaede', {'student_id': 'kaede', 'unowned_ids': [1], 'owned_ids': []}), 'inventory'),
            'other student': (context('kaede', {'student_id': 'akane', 'unowned_ids': [1], 'owned_ids': []}), 'students'),
            'nothing': (context('kaede', {'student_id': 'kaede', 'unowned_ids': [], 'owned_ids': []}), 'students'),
            'unsorted': (context('kaede', {'student_id': 'kaede', 'unowned_ids': [3, 2], 'owned_ids': []}), 'students'),
            'both': (context('kaede', {'student_id': 'kaede', 'unowned_ids': [2], 'owned_ids': [2]}), 'students'),
            'bad favorite': (context('kaede', {'student_id': 'kaede', 'unowned_ids': [], 'owned_ids': [],
                                               'favorite': {'value': 'empty ', 'slot_fingerprint': SLOT}}), 'students'),
        }
        for name, (raw, bucket) in cases.items():
            with self.subTest(name), self.assertRaises(HistoryError):
                ScanCommitHistoryContext.from_wire(raw, bucket=bucket)


class RepositoryTests(unittest.TestCase):
    def setUp(self):
        import tempfile
        self.temp = tempfile.TemporaryDirectory(prefix='synthetic-r88-3-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        clock = lambda: datetime(2026, 12, 3, 0, 0, tzinfo=timezone.utc)
        self.repo = JsonRepository(self.root, clock=clock)
        self.pid = self.repo.create_profile('Synthetic R88', 'synthetic-r88')['profile']['profile_id']
        self.students = [{'version': 1, 'student_id': 'kaede', 'values': {'level': 1}}]

    def test_answers_are_written_with_the_application_kept_on_restart_and_replayed_once(self):
        review = {'student_id': 'kaede', 'unowned_ids': [], 'owned_ids': [],
                  'favorite': {'value': 'empty', 'slot_fingerprint': SLOT}}
        built = ScanCommitHistoryContext.from_wire(context('kaede', review), bucket='students')
        self.assertEqual({'revision': 1}, self.repo.update_students(self.pid, self.students, 0, 'scan', history_context=built))
        stored = self.repo.get_student_scan_answers(self.pid)
        self.assertEqual([{'student_id': 'kaede', 'value': 'empty', 'reason': 'favorite_tier_not_checked',
                           'slot_fingerprint': SLOT, 'answered_at': AT}], stored['favorites'])
        self.assertEqual(self.students, self.repo.get_state(self.pid)['students'])
        reopened = JsonRepository(self.root)
        self.assertEqual(stored, reopened.get_student_scan_answers(self.pid))
        self.assertEqual({'revision': 1}, reopened.update_students(self.pid, self.students, 0, 'scan', history_context=built))
        self.assertEqual(stored, reopened.get_student_scan_answers(self.pid))
        other = ScanCommitHistoryContext.from_wire(context('kaede', {**review, 'owned_ids': [10059]}), bucket='students')
        with self.assertRaises(RepositoryError) as caught:
            reopened.update_students(self.pid, self.students, 0, 'scan', history_context=other)
        self.assertEqual('idempotency_conflict', caught.exception.code)

    def test_a_profile_without_answers_reads_empty_and_a_broken_record_is_corrupt(self):
        self.assertEqual(answers.EMPTY, self.repo.get_student_scan_answers(self.pid))
        path = self.repo._profile_path(self.pid)
        raw = json.loads(path.read_text(encoding='utf-8'))
        raw['student_scan_answers'] = {'version': 1, 'favorites': [{'student_id': 'kaede'}], 'unowned': []}
        path.write_text(json.dumps(raw), encoding='utf-8')
        with self.assertRaises(RepositoryError) as caught:
            self.repo.get_state(self.pid)
        self.assertEqual('corrupt_data', caught.exception.code)


class MatcherFingerprintTests(unittest.TestCase):
    def test_a_dot_only_favorite_carries_its_slot_fingerprint_and_others_do_not(self):
        from core.scanner_matchers import StudentMatcherAdapter
        from core.student_scan_recognizer import Observation
        from core.student_weapon_unlock_adapter import _WeaponUnlockStudentMatcher
        adapter = _WeaponUnlockStudentMatcher.__new__(_WeaponUnlockStudentMatcher)
        adapter._unlock_evidence = []
        picture = slot_picture()
        crops = SimpleNamespace(images={'basic_favorite_tier_region': picture})
        dot = {'equip4': Observation('empty', 1.0, 'inferred', 'equipment_empty_dot', 'favorite orange dot present')}
        read = {'equip4': Observation('T1', 0.9, 'ok', 'favorite_tier_template', 'tier=T1')}
        assemble = lambda self, identity, ref, observations, checks, specimen, *a, **k: {
            'evidence': list(checks), 'review_required': False}
        try:
            with patch.object(StudentMatcherAdapter, '_resolve_equipment', lambda *a, **k: None), \
                    patch.object(StudentMatcherAdapter, '_assemble_student', assemble):
                adapter._favorite_slot_fingerprint = None
                adapter._resolve_equipment(crops, dot, 'kaede', {}, None, lambda *_: None)
                result = adapter._assemble_student(None, 'kaede', dot, [], {})
                mark, = [e for e in result['evidence'] if e['source'] == 'favorite_tier_not_checked']
                self.assertEqual({'slot_fingerprint': answers.slot_fingerprint(picture)}, mark['details'])
                self.assertTrue(result['review_required'])
                self.assertIsNone(adapter._favorite_slot_fingerprint)
                adapter._resolve_equipment(crops, read, 'kaede', {}, None, lambda *_: None)
                result = adapter._assemble_student(None, 'kaede', read, [], {})
                self.assertEqual([], [e for e in result['evidence'] if e['source'] == 'favorite_tier_not_checked'])
                self.assertIsNone(adapter._favorite_slot_fingerprint)
        finally:
            picture.close()


class CarryOverSessionTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    _dot_only = favorite.FavoriteProofTests.dot_only

    def commit(self, service, item):
        self.commits = getattr(self, 'commits', 0) + 1
        request = {k: item[k] for k in ('session_id', 'generation', 'candidate_id')}
        request.update(candidate_revision=item['revision'], profile_id=self.pid,
                       expected_repository_revision=self.repo.get_state(self.pid)['revision'],
                       idempotency_key=f'r88-3-commit-{self.commits}')
        return service.commit(**request)

    def dot_only(self, sid, bond, fingerprint, ranks=None, **real):
        row = self._dot_only(sid, bond, ranks, **real)
        for entry in row['evidence']:
            if entry['source'] == 'favorite_tier_not_checked':
                entry['details'] = {'slot_fingerprint': fingerprint}
        return row

    def scan(self, rows, mode='full'):
        batch = lambda *_: ScanBatchResult(deepcopy(rows), 'completed', coverage_complete=True)
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=batch, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True}, student_validator=StudentCandidateValidator(self.repo),
            candidate_review_hook=lambda *_: self.fail('the check must not train recognition'))
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid, student_scan_mode=mode)
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], 'completed')
        return service, snapshot['candidates']

    @staticmethod
    def confirm(service, item, value, approve=False):
        payload = deepcopy(item['payload'])
        payload['values']['equip4'] = value
        return service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                              payload, approve=approve, reason='edited_and_revalidated_in_scan_page',
                              confirmed_fields=['equip4'])

    @staticmethod
    def favorite_rows(item):
        return [(e['status'], e['source']) for e in item['evidence'] if e['field'] == 'equip4']

    def store(self, review):
        built = ScanCommitHistoryContext.from_wire(context(review['student_id'], review), bucket='students')
        state = self.repo.get_state(self.pid)
        seed = self.candidate(review['student_id'], 20, {})['payload']
        self.repo.update_students(self.pid, [seed], state['revision'], 'answers-seed', history_context=built)

    def test_a_confirmed_favorite_is_carried_to_the_next_scan_of_the_same_slot_only(self):
        for mode in ('full', 'single'):
            with self.subTest(mode=mode):
                self.setUp()
                service, (item,) = self.scan([self.dot_only('umika', 20, SLOT)], mode)
                self.assertTrue(item['review_required'])
                closed = self.confirm(service, item, 'empty')
                self.assertFalse(closed['review_required'])
                self.commit(service, closed)
                stored, = self.repo.get_student_scan_answers(self.pid)['favorites']
                self.assertEqual(('umika', 'empty', SLOT), (stored['student_id'], stored['value'], stored['slot_fingerprint']))
                _, (again,) = self.scan([self.dot_only('umika', 20, SLOT_AGAIN)], mode)
                self.assertFalse(again['review_required'], again['evidence'])
                self.assertIn(('verified', 'user_carryover'), self.favorite_rows(again))
                self.assertNotIn(('uncertain', 'favorite_tier_not_checked'), self.favorite_rows(again))
                carried, = [e for e in again['evidence'] if e['source'] == 'user_carryover']
                self.assertEqual({'answered_at': stored['answered_at'], 'value': 'empty', 'slot_fingerprint': SLOT_AGAIN},
                                 carried['details'])
                self.assertEqual('user_carryover', again['payload']['provenance']['equip4'])
                _, (changed,) = self.scan([self.dot_only('umika', 20, OTHER_SLOT)], mode)
                self.assertTrue(changed['review_required'])
                self.assertIn(('uncertain', 'favorite_tier_not_checked'), self.favorite_rows(changed))

    def test_without_a_fingerprint_or_a_confirmation_nothing_is_recorded(self):
        # A dot-only read without a fingerprint (a candidate from before this slice): applied, not kept.
        service, (item,) = self.scan([favorite.FavoriteProofTests.dot_only(self, 'umika', 20)])
        self.commit(service, self.confirm(service, item, 'empty'))
        self.assertEqual(answers.EMPTY, self.repo.get_student_scan_answers(self.pid))
        # Approving the scanner's value without confirming slot 4 is not an answer either.
        service, (item,) = self.scan([self.dot_only('umika', 20, SLOT)])
        approved = service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                                  deepcopy(item['payload']), approve=True, reason='approved_in_scan_page',
                                  confirmed_fields=[])
        self.commit(service, approved)
        self.assertEqual(answers.EMPTY, self.repo.get_student_scan_answers(self.pid))

    def test_a_carried_favorite_changed_without_confirming_asks_again_and_a_new_answer_replaces_it(self):
        self.store({'student_id': 'umika', 'unowned_ids': [], 'owned_ids': [],
                    'favorite': {'value': 'empty', 'slot_fingerprint': SLOT}})
        service, (item,) = self.scan([self.dot_only('umika', 20, SLOT_AGAIN)])
        self.assertFalse(item['review_required'])
        payload = deepcopy(item['payload'])
        payload['values']['equip4'] = 'T1'
        edited = service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                                payload, approve=False, reason='edited_and_revalidated_in_scan_page', confirmed_fields=[])
        self.assertTrue(edited['review_required'])
        self.assertIn(('uncertain', 'favorite_tier_not_checked'), self.favorite_rows(edited))
        answered = self.confirm(service, edited, 'T1', approve=True)
        self.assertIn(('verified', 'user_review'), self.favorite_rows(answered))
        self.commit(service, answered)
        stored, = self.repo.get_student_scan_answers(self.pid)['favorites']
        self.assertEqual(('T1', SLOT_AGAIN), (stored['value'], stored['slot_fingerprint']))

    def test_unowned_outfits_the_user_answered_close_the_next_paused_scan(self):
        alternates = sorted(student_stat_record('akane', catalog=self.engine.catalog).relationship.alternate_ids)
        service, (item,) = self.scan([self.candidate('akane', 26, {})])
        self.assertTrue(item['review_required'])
        closed = service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
                                deepcopy(item['payload']), approve=False, reason='edited_and_revalidated_in_scan_page',
                                confirmed_fields=[], relationship_ranks={}, relationship_unowned_ids=alternates)
        self.assertFalse(closed['review_required'])
        self.commit(service, closed)
        self.assertEqual(alternates,[r['schaledb_id'] for r in self.repo.get_student_scan_answers(self.pid)['unowned']])
        _, (again,) = self.scan([self.candidate('akane', 26, {})])
        self.assertFalse(again['review_required'], again['payload']['reconciliation'])
        self.assertEqual([], again['payload']['reconciliation']['reviews'])
        validation = next(e for e in again['evidence'] if e['field'] == 'student_stat_validation')
        self.assertEqual('verified', validation['status'])

    def test_a_visited_outfit_keeps_its_read_rank_and_a_wrong_answer_is_a_conflict(self):
        self.store({'student_id': 'hifumi', 'unowned_ids': [HIFUMI_SWIMSUIT], 'owned_ids': []})
        ranks = {HIFUMI: 30, HIFUMI_SWIMSUIT: 20}
        _, items = self.scan([self.candidate('hifumi', 30, ranks), self.candidate('hifumi_swimsuit', 20, ranks)])
        self.assertEqual([False, False], [item['review_required'] for item in items])
        _, (alone,) = self.scan([self.candidate('hifumi', 30, ranks)])
        self.assertTrue(alone['review_required'])
        self.assertEqual('review_required', alone['payload']['reconciliation']['status'])

    def test_an_outfit_the_profile_holds_is_never_carried_as_unowned(self):
        service, _ = self.scan([])
        carried = {'version': 1, 'favorites': [],
                   'unowned': [{'schaledb_id': HIFUMI_SWIMSUIT, 'student_id': 'hifumi', 'answered_at': AT}]}
        session = SimpleNamespace(profile_id=self.pid)
        self.assertEqual((HIFUMI_SWIMSUIT,), service._carried_unowned(session, carried))
        held = self.candidate('hifumi_swimsuit', 20, {HIFUMI: 30, HIFUMI_SWIMSUIT: 20})['payload']
        self.repo.update_students(self.pid, [held], self.repo.get_state(self.pid)['revision'], 'held', manual=True)
        self.assertEqual((), service._carried_unowned(session, carried))


if __name__ == '__main__':
    unittest.main()
