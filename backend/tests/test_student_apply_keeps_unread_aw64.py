"""AW-64 (audit 2026-11-29): applying a reviewed student scan keeps the saved values the scan did not read.

The gate-10 apply replaced the saved record with the candidate, so an EX skill whose observation was skipped and the
per-form stats a scan never reads vanished, although the review says the rest stays as it is
(frontend/lib/ui/scan/review/scan_review_board_logic.dart). The audit's case is Hoshino (battle): saved level 89,
scanned level 90, the review showing that one change. Real JsonRepository and the real ScannerSessionService review
and commit path on a synthetic temporary profile; the student and stat values are test values (the level-90 form-1
stats are the in-game capture test_student_candidate_validation_s4 verifies).
"""
from copy import deepcopy
from datetime import datetime, timezone
from pathlib import Path
import tempfile
import unittest

from core.repository_store import JsonRepository
from core.scanner_session import ScannerSessionService, _Session
from core.student_candidate_validation import StudentCandidateValidator

AT = datetime(2026, 11, 29, 12, 0, tzinfo=timezone.utc)
SCANNED = {'level': 90, 'bond_rank': 24, 'student_star': 5, 'skill2': 10, 'weapon_state': 'weapon_equipped',
           'weapon_star': 4, 'weapon_level': 60, 'stat_hp': 25, 'stat_atk': 25, 'stat_heal': 0,
           'equip1': 'T10', 'equip1_level': 70, 'equip2': 'T10', 'equip2_level': 70, 'equip3': 'T10',
           'equip3_level': 70, 'combat_hp': 106747, 'combat_atk': 3383, 'combat_def': 2771, 'combat_heal': 4538}
SAVED = dict(SCANNED, level=89)
FORMS = {'1': {'combat_hp': 106000, 'combat_atk': 3370, 'combat_def': 2760, 'combat_heal': 4520},
         '2': {'combat_hp': 48500, 'combat_atk': 8600, 'combat_def': 1940, 'combat_heal': 5650}}
# The alternates the validator needs for Hoshino (battle), and the "other students" that must stay as they are.
OTHERS = [{'version': 1, 'student_id': 'hoshino', 'values': {'bond_rank': 29}},
          {'version': 1, 'student_id': 'hoshino_swimsuit', 'values': {'bond_rank': 37, 'ex_skill': 3}}]


class NoWorker:
    def submit(self, *args, **kwargs):
        raise AssertionError('no scanner worker in this test')


def hoshino(values, provenance=None):
    record = {'version': 1, 'student_id': 'hoshino_battle', 'values': values}
    if provenance is not None:
        record['provenance'] = provenance
    return record


class ApplyKeepsWhatTheScanDidNotReadTests(unittest.TestCase):
    def prepare(self, saved, candidate, *, validate=False):
        """A profile holding OTHERS + Hoshino (battle) `saved`, and a finished student session with one candidate."""
        tmp = tempfile.TemporaryDirectory(prefix='ba-aw64-')
        self.addCleanup(tmp.cleanup)
        repo = JsonRepository(Path(tmp.name), clock=lambda: AT)
        pid = repo.create_profile('Synthetic AW-64', 'aw64')['profile']['profile_id']
        repo.update_students(pid, deepcopy(OTHERS) + [saved], 0, 'seed', manual=True)
        ids = iter(['session', 'candidate'])
        service = ScannerSessionService(
            target_provider=lambda: [], student_matcher=lambda *_: [], inventory_matcher=lambda *_: [],
            repository=repo, asset_status=lambda: {'ready': True}, id_factory=lambda: next(ids),
            student_validator=StudentCandidateValidator(repo) if validate else None, executor=NoWorker())
        self.addCleanup(service.close)
        session = _Session('session', 1, 'student', {}, pid, terminal='completed')
        item = service._make_candidate(session, {'candidate_id': 'candidate', 'payload': candidate, 'evidence': []})
        session.candidates[item.candidate_id] = item
        service._sessions[session.session_id] = session
        return repo, pid, service, item

    @staticmethod
    def request(pid, revision, key='scan'):
        return dict(session_id='session', generation=1, candidate_id='candidate', candidate_revision=revision,
                    profile_id=pid, expected_repository_revision=1, idempotency_key=key)

    @staticmethod
    def saved(repo, pid):
        rows = {row['student_id']: row for row in repo.get_state(pid)['students']}
        events = repo._profile(pid)['current_history']['events']
        return rows.pop('hoshino_battle'), sorted(rows.values(), key=lambda row: row['student_id']), len(events)

    def apply(self, saved, candidate, review=None, *, reason='applied_in_scan_page', validate=False):
        repo, pid, service, item = self.prepare(saved, candidate, validate=validate)
        _, _, events_before = self.saved(repo, pid)
        revision = item.revision
        if review is not None:
            revision = service.review('session', 1, 'candidate', revision, review, approve=True,
                                      reason=reason)['revision']
        service.commit(**self.request(pid, revision))
        after, others, events = self.saved(repo, pid)
        self.assertEqual(others, OTHERS)  # every other student stays as saved
        self.assertEqual(events - events_before, 1)  # one history event per apply
        return after, (repo, pid, service, revision, events)

    def test_the_audits_three_cases_keep_what_the_scan_did_not_read(self):
        # (1) the two forms' stats (2) EX 4 whose observation was skipped (3) both; the review shows one change.
        for name, extra in (('form stats', {'form_combat_stats': FORMS}), ('EX 4', {'ex_skill': 4}),
                            ('both', {'form_combat_stats': FORMS, 'ex_skill': 4})):
            with self.subTest(saved=name):
                after, _ = self.apply(hoshino({**SAVED, **extra}), hoshino(dict(SCANNED)))
                self.assertEqual(after['values'], {**SCANNED, **extra})

    def test_the_audits_controls_are_unchanged(self):
        # Nothing extra saved: the scan's record. EX read again as 4: the read value.
        after, _ = self.apply(hoshino(dict(SAVED)), hoshino(dict(SCANNED)))
        self.assertEqual(after['values'], SCANNED)
        after, _ = self.apply(hoshino({**SAVED, 'ex_skill': 4}), hoshino({**SCANNED, 'ex_skill': 4}))
        self.assertEqual(after['values'], {**SCANNED, 'ex_skill': 4})

    def test_skipped_cleared_changed_and_kept_ex_are_told_apart_and_the_forms_stay(self):
        # The four gate-13 acceptance cases (audit 11-29 19:46): saved EX 4 and both forms' stats in every case.
        saved = hoshino({**SAVED, 'ex_skill': 4, 'form_combat_stats': FORMS})
        cases = (('observation skipped', dict(SCANNED), None, 4),
                 ('cleared to unknown in the review', {**SCANNED, 'ex_skill': 4}, {**SCANNED, 'ex_skill': None}, None),
                 ('read as 5', {**SCANNED, 'ex_skill': 5}, None, 5),
                 ('read as 4 again', {**SCANNED, 'ex_skill': 4}, None, 4))
        for name, candidate, review, ex in cases:
            with self.subTest(ex=name):
                after, _ = self.apply(saved, hoshino(candidate), review and hoshino(review),
                                      reason='edited_and_revalidated_in_scan_page')
                self.assertEqual(after['values']['ex_skill'], ex)
                self.assertIn('ex_skill', after['values'])  # a cleared value is an explicit null, not a lost key
                self.assertEqual(after['values']['form_combat_stats'], FORMS)
                self.assertEqual(after['values']['level'], 90)

    def test_provenance_follows_its_value(self):
        saved = hoshino({**SAVED, 'ex_skill': 4, 'form_combat_stats': FORMS},
                        {'ex_skill': 'scanner', 'form_combat_stats': 'v6_migration', 'level': 'scanner'})
        after, _ = self.apply(saved, hoshino({**SCANNED, 'ex_skill': 4}, {'level': 'user_review'}),
                              hoshino({**SCANNED, 'ex_skill': None}, {'level': 'user_review'}),
                              reason='edited_and_revalidated_in_scan_page')
        # Kept values keep theirs; the cleared EX drops its old source; the new level takes the candidate's.
        self.assertEqual(after['provenance'], {'form_combat_stats': 'v6_migration', 'level': 'user_review'})

    def test_the_same_request_again_replays_without_a_second_write(self):
        after, (repo, pid, service, revision, events) = self.apply(
            hoshino({**SAVED, 'ex_skill': 4, 'form_combat_stats': FORMS}), hoshino(dict(SCANNED)))
        service.commit(**self.request(pid, revision))
        again, others, events_again = self.saved(repo, pid)
        self.assertEqual((again, others, events_again), (after, OTHERS, events))

    def test_the_real_stat_check_and_approval_keep_them_too(self):
        # The audit's second path: the product validator verifies the level-90 stats, the review approves
        # (revision 2), and the apply still keeps EX 4 and both forms.
        saved = hoshino({**SAVED, 'ex_skill': 4, 'form_combat_stats': FORMS})
        after, (repo, pid, service, revision, _) = self.apply(saved, hoshino(dict(SCANNED)), hoshino(dict(SCANNED)),
                                                              validate=True)
        item = service._sessions['session'].candidates['candidate']
        self.assertEqual(revision, 2)
        self.assertTrue(any(row.get('field') == 'student_stat_validation' and row.get('status') == 'verified'
                            for row in item.evidence), item.evidence)
        self.assertEqual(after['values'], {**SCANNED, 'ex_skill': 4, 'form_combat_stats': FORMS})


if __name__ == '__main__':
    unittest.main()
