"""㉕-b S3 · S4 (user 0.99.0 observations, CM 12-07 18:45): a family edit reopens a sibling only when its review changes.

S3: verifying one outfit (a level 89 -> 90 fix) no longer sends the outfits verified before it back to review.
S4: a candidate already saved (commit) is not reopened by a later edit of another outfit, even one that changes the
ranks its stat check used. The family rows it keeps privately still move on, so a later edit of it starts from them.
A real change on an unsaved sibling still reopens it (test_reconciliation_session keeps the Mika bond 74 -> 73 case).
Boundary (CM 12-07 20:10, MMC option (나)): when the scan proved its roster and one outfit is not owned, a fix that
keeps the student keeps that proof (context v3), so the outfit just verified is not asked the unowned outfit's bond.
Synthetic temporary profiles only; stats are the stat catalog's values for the given ranks at level 90.
"""
from copy import deepcopy
from pathlib import Path
import tempfile
import unittest

from core.repository_dto import canonical_json
from core.repository_store import JsonRepository
from core.scanner_session import ScanBatchResult, ScannerSessionService
from core.student_candidate_validation import STAT_FIELDS, StudentCandidateValidator
from core.student_reconciliation_adapter import StudentReconciliation
from core.student_stats_catalog import student_stat_record

REVALIDATE = 'edited_and_revalidated_in_scan_page'
ENGINE = StudentReconciliation()


def number(sid):
    return student_stat_record(sid, catalog=ENGINE.catalog).schaledb_id


def scanned(sid, ranks, misread=None, *, bond_read=True):
    """One scanned row whose stats are the game's for the true `ranks` (schaledb id -> bond rank) at level 90.

    misread {field: value} puts a wrong read in with an uncertain evidence row; bond_read False leaves the bond unread.
    """
    payload = {'version': 1, 'student_id': sid, 'provenance': {}, 'values': {
        'level': 90, 'student_star': 5, 'bond_rank': ranks[number(sid)], 'skill2': 10,
        'equip1': 'empty', 'equip2': 'empty', 'equip3': 'empty', 'equip4': 'empty',
        'weapon_state': 'weapon_unlocked_not_equipped', 'stat_hp': 0, 'stat_atk': 0, 'stat_heal': 0}}
    record = student_stat_record(sid, catalog=ENGINE.catalog)
    alternates = {n: v for n, v in ranks.items() if n in record.relationship.alternate_ids}
    expected = ENGINE.validator(payload, None, {n: v for n, v in alternates.items() if v},
                                frozenset(n for n, v in alternates.items() if v == 0))['details']['expected']
    payload['values'].update({f: expected[s] for s, f in STAT_FIELDS.items()})
    evidence = [{'field': f, 'status': 'ok', 'source': 'primary_scan', 'confidence': .8}
                for f in ['student_id', *payload['values']]]
    if not bond_read:
        del payload['values']['bond_rank']
        evidence = [e for e in evidence if e['field'] != 'bond_rank']
        evidence.append({'field': 'bond_rank', 'status': 'uncertain', 'source': 'primary_scan', 'confidence': 0.0})
    for field, value in (misread or {}).items():
        payload['values'][field] = value
        next(e for e in evidence if e['field'] == field).update(status='uncertain', confidence=.2)
    return {'payload': payload, 'evidence': evidence, 'approved': False}


def board_verified(candidate):
    """The board's rule (frontend scan_review_board_logic.dart scanReviewRevisionRevalidated)."""
    audit = candidate.get('audit') or []
    return (bool(audit) and audit[-1].get('reason') == REVALIDATE
            and audit[-1].get('from_revision') == candidate['revision'] - 1)


def wire(candidate):
    return canonical_json({key: candidate[key] for key in
                           ('revision', 'payload', 'evidence', 'review_required', 'approved', 'audit')})


class FamilySiblingReviewTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='synthetic-s34-')
        self.addCleanup(temp.cleanup)
        self.repo = JsonRepository(Path(temp.name))
        self.pid = self.repo.create_profile('Synthetic S34', 'fixture')['profile']['profile_id']

    def start(self, rows, *, roster=False):
        """roster: the scan covered a list showing every owned student (R-68 row 2)."""
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(rows), 'completed', coverage_complete=roster,
                                                        roster_complete=roster),
            inventory_matcher=lambda *_: [], repository=self.repo, asset_status=lambda: {'ready': True},
            student_validator=StudentCandidateValidator(self.repo))
        self.addCleanup(service.close)
        started = service.start('student', 'fixture', self.pid, student_scan_mode='full')
        service.wait(started['session_id'])
        self.session = (started['session_id'], started['generation'])
        snapshot = service.snapshot(*self.session)
        self.assertEqual(snapshot['terminal'], 'completed', snapshot['events'][-1])
        return service

    def now(self, service, sid):
        return next(c for c in service.snapshot(*self.session)['candidates'] if c['payload']['student_id'] == sid)

    def verify(self, service, sid, fix, alternates=None):
        """고치기 → 재검증: correct `fix` (and, when given, type other outfits' bonds) and revalidate."""
        item = self.now(service, sid)
        payload = deepcopy(item['payload'])
        payload['values'].update(fix)
        answers = {} if alternates is None else {
            'relationship_ranks': {str(number(k)): v for k, v in alternates.items()}, 'relationship_unowned_ids': []}
        return service.review(*self.session, item['candidate_id'], item['revision'], payload, approve=False,
                              reason=REVALIDATE, confirmed_fields=sorted(fix), **answers)

    def approve(self, service, sid):
        item = self.now(service, sid)
        return service.review(*self.session, item['candidate_id'], item['revision'], item['payload'],
                              approve=True, reason=REVALIDATE, confirmed_fields=[])

    def save(self, service, item):
        return service.commit(session_id=self.session[0], generation=self.session[1],
                              candidate_id=item['candidate_id'], candidate_revision=item['revision'],
                              profile_id=self.pid,
                              expected_repository_revision=self.repo.get_state(self.pid)['revision'],
                              idempotency_key=f"save-{item['candidate_id']}-{item['revision']}")

    def hare_pair(self, misread=None, bond_read=True):
        ranks = {number('hare'): 26, number('hare_camping'): 16}
        return self.start([scanned('hare', ranks, misread, bond_read=bond_read),
                           scanned('hare_camping', ranks, misread, bond_read=bond_read)])

    def test_verified_outfits_stay_verified_when_a_sibling_level_is_corrected(self):
        """S3: pajama -> sportswear -> yuuka, each a level 89 -> 90 fix; none reopens the ones verified before."""
        ids = ('yuuka', 'yuuka_sportswear', 'yuuka_pajama')
        ranks = {number('yuuka'): 26, number('yuuka_sportswear'): 19, number('yuuka_pajama'): 16}
        service = self.start([scanned(sid, ranks, {'level': 89}) for sid in ids])
        verified = {}
        for sid in ('yuuka_pajama', 'yuuka_sportswear', 'yuuka'):
            self.verify(service, sid, {'level': 90})
            verified[sid] = wire(self.now(service, sid))
        for sid in ids:
            current = self.now(service, sid)
            self.assertTrue(board_verified(current), sid)
            self.assertFalse(current['review_required'], sid)
            # The revision the user verified, byte for byte: no new revision or audit, same evidence order.
            self.assertEqual(wire(current), verified[sid], sid)

    def test_saved_outfit_stays_saved_when_a_sibling_level_is_corrected(self):
        """S4: hare_camping verified, approved and saved; hare's level fix leaves it saved and approved."""
        service = self.hare_pair({'level': 89})
        self.verify(service, 'hare_camping', {'level': 90})
        self.save(service, self.approve(service, 'hare_camping'))
        saved = wire(self.now(service, 'hare_camping'))
        self.verify(service, 'hare', {'level': 90})
        camping = self.now(service, 'hare_camping')
        self.assertTrue(camping['approved'])
        self.assertEqual(wire(camping), saved)
        self.assertTrue(board_verified(self.now(service, 'hare')))
        self.assertEqual([row['student_id'] for row in self.repo.get_state(self.pid)['students']], ['hare_camping'])

    def test_saved_outfit_stays_saved_when_a_sibling_bond_changes(self):
        """S4: even an edit that changes the ranks its stat check used leaves a saved outfit saved; its private
        family rows move on, so a later edit of it starts from the corrected bond."""
        service = self.hare_pair()
        self.save(service, self.approve(service, 'hare_camping'))
        saved = wire(self.now(service, 'hare_camping'))
        self.verify(service, 'hare', {'bond_rank': 25})
        camping = self.now(service, 'hare_camping')
        self.assertTrue(camping['approved'])
        self.assertEqual(wire(camping), saved)
        private = service._session(*self.session).candidates[camping['candidate_id']].reconciliation_context
        self.assertIn(25, [row['values'].get('bond_rank') for row in private['rows']])

    def test_unsaved_sibling_reopens_when_its_ranks_change(self):
        """The same bond edit still reopens an approved outfit that was not saved: its stat check changed."""
        service = self.hare_pair()
        approved = self.approve(service, 'hare_camping')
        self.verify(service, 'hare', {'bond_rank': 25})
        camping = self.now(service, 'hare_camping')
        self.assertFalse(camping['approved'])
        self.assertGreater(camping['revision'], approved['revision'])
        self.assertEqual(camping['audit'][-1].get('source'), 'family_reconciliation_changed')

    def test_unsaved_approved_sibling_stays_approved_when_its_review_is_unchanged(self):
        """A value-equal answer is not a family change: hare's level fix leaves an approved hare_camping as it was."""
        ranks = {number('hare'): 26, number('hare_camping'): 16}
        service = self.start([scanned('hare', ranks, {'level': 89}), scanned('hare_camping', ranks)])
        approved = self.approve(service, 'hare_camping')
        self.verify(service, 'hare', {'level': 90})
        camping = self.now(service, 'hare_camping')
        self.assertTrue(camping['approved'])
        self.assertEqual(wire(camping), wire(approved))

    def test_hand_answered_other_outfit_stays_saved(self):
        """Boundary kept: typing the other outfit's bond by hand drops that row's family context."""
        service = self.hare_pair(bond_read=False)
        self.verify(service, 'hare_camping', {'bond_rank': 16}, alternates={'hare': 26})
        self.save(service, self.approve(service, 'hare_camping'))
        saved = wire(self.now(service, 'hare_camping'))
        self.verify(service, 'hare', {'bond_rank': 26})
        self.assertEqual(wire(self.now(service, 'hare_camping')), saved)

    def unowned_yuuka_family(self):
        ranks = {number('yuuka'): 0, number('yuuka_sportswear'): 19, number('yuuka_pajama'): 16}
        return self.start([scanned(sid, ranks, {'level': 89}) for sid in ('yuuka_sportswear', 'yuuka_pajama')],
                          roster=True)

    def contexts(self, service):
        return {c.payload['student_id']: (c.reconciliation_context or {}).get('version')
                for c in service._session(*self.session).candidates.values()}

    def test_verified_outfit_beside_an_unowned_outfit_stays_verified(self):
        """Boundary (나): yuuka is not owned and the scan proved it. Pajama's level fix keeps that proof, so pajama is
        not asked yuuka's bond; sportswear's fix then leaves pajama's verified revision byte for byte."""
        service = self.unowned_yuuka_family()
        self.assertEqual(self.contexts(service), {'yuuka_sportswear': 3, 'yuuka_pajama': 3})
        self.verify(service, 'yuuka_pajama', {'level': 90})
        pajama = self.now(service, 'yuuka_pajama')
        self.assertFalse(pajama['review_required'])
        self.assertEqual(pajama['payload']['reconciliation']['reviews'], [])
        self.assertTrue(board_verified(pajama))
        verified = wire(pajama)
        self.verify(service, 'yuuka_sportswear', {'level': 90})
        for sid in ('yuuka_pajama', 'yuuka_sportswear'):
            current = self.now(service, sid)
            self.assertTrue(board_verified(current), sid)
            self.assertFalse(current['review_required'], sid)
        self.assertEqual(wire(self.now(service, 'yuuka_pajama')), verified)
        self.assertEqual(self.contexts(service), {'yuuka_sportswear': 3, 'yuuka_pajama': 3})

    def test_a_student_change_still_drops_the_proven_roster(self):
        """Boundary (나) is for fixes that keep the student: changing pajama's student analyzes the family without
        the proof (more review, not less), so sportswear's private rows go back to context v1."""
        service = self.unowned_yuuka_family()
        item = self.now(service, 'yuuka_pajama')
        payload = deepcopy(item['payload'])
        payload['student_id'] = 'yuuka'
        service.review(*self.session, item['candidate_id'], item['revision'], payload, approve=False,
                       reason=REVALIDATE, confirmed_fields=[])
        self.assertEqual(self.contexts(service)['yuuka_sportswear'], 1)


if __name__ == '__main__':
    unittest.main()
