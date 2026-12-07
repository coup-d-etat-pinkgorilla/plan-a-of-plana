from copy import deepcopy
import base64
import io
import json
from pathlib import Path
import tempfile
import unittest
import zipfile

import test_student_reconciliation as fixtures
from core.repository_store import JsonRepository
from core.scanner_session import ScannerSessionService, ScannerError, ScanBatchResult
from core.student_candidate_validation import StudentCandidateValidator
from core.student_reconciliation_adapter import StudentReconciliation
from core.student_reconciliation_review import MARKER, SOURCE, reconciliation


class ReconciliationSessionTests(unittest.TestCase):
    candidate = fixtures.ReconciliationTests.candidate
    pair = fixtures.ReconciliationTests.pair

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='synthetic-s6f-')
        self.addCleanup(self.temp.cleanup)
        self.repo = JsonRepository(Path(self.temp.name))
        self.pid = self.repo.create_profile('Synthetic S6', 'fixture')['profile']['profile_id']
        self.engine = StudentReconciliation()

    def service(self, rows=(), mode='full', outcome='completed'):
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=lambda *_: ScanBatchResult(deepcopy(rows), outcome), inventory_matcher=lambda *_: [],
            repository=self.repo, asset_status=lambda: {'ready': True},
            student_validator=StudentCandidateValidator(self.repo),
            candidate_review_hook=lambda *_: self.fail('inferred values must not train recognition'))
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid, student_scan_mode=mode)
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], outcome, snapshot['events'][-1])
        return service, snapshot['candidates']

    def review(self, service, item, payload=None, approve=False, **answers):
        return service.review(item['session_id'], item['generation'], item['candidate_id'], item['revision'],
            payload or item['payload'], approve=approve, reason='edited_and_revalidated_in_scan_page',
            confirmed_fields=[], **answers)

    def enter_alt(self, service, item):
        payload = deepcopy(item['payload'])
        return self.review(service, item, payload, relationship_ranks={'10122': 17}, relationship_unowned_ids=[])

    def persist(self, service, item, defer=True):
        request = {k: item[k] for k in ('session_id', 'generation', 'candidate_id')}
        request.update(candidate_revision=item['revision'], profile_id=self.pid,
            expected_repository_revision=self.repo.get_state(self.pid)['revision'],
            idempotency_key=f'{item["revision"]}-{defer}')
        return service.defer_student(**request) if defer else service.commit(**request)

    def test_full_second_pass_emitted_after_collection(self):
        service, items = self.service(self.pair())
        for item in items:
            self.assertEqual(item['payload']['reconciliation']['status'], 'verified')
            validation = next(e for e in item['evidence'] if e['field'] == 'student_stat_validation')
            self.assertEqual(validation['details']['dependencies'], [])
            self.assertFalse(item['approved'])
        self.assertEqual(self.repo.get_state(self.pid)['students'], [])

    def test_single_missing_alternate_remains_in_review(self):
        _, items = self.service(self.pair()[:1], mode='single')
        self.assertEqual(items[0]['payload']['reconciliation']['proposals'], [])
        self.assertEqual(items[0]['payload']['reconciliation']['reviews'][0]['candidate_values'], [17])
        self.assertFalse(items[0]['approved'])

    def test_fixed_tutorial_validator_does_not_use_real_stat_reconciliation(self):
        from core.tutorial_replay import build_tutorial_scanner
        service = build_tutorial_scanner(self.repo)
        self.addCleanup(service.close)
        service._reconciliation_engine = lambda: self.fail('fixed tutorial is not a combat equation')
        start = service.start('student', 'tutorial:1280x720', self.pid, student_scan_mode='full')
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], 'completed')
        self.assertEqual(len(snapshot['candidates']), 9)
        self.assertEqual(sum(c['review_required'] for c in snapshot['candidates']), 2)
        self.assertTrue(all('reconciliation' not in c['payload'] for c in snapshot['candidates']))

    def test_untrusted_direct_read_never_fills_family_dependency(self):
        rows = self.pair()
        rows[1]['evidence'] = []
        service, items = self.service(rows)
        current = service._session(items[0]['session_id'], items[0]['generation']).candidates[items[0]['candidate_id']]
        self.assertNotIn(10122, current.validation_relationship_ranks)

    def test_own_rank_apply_keeps_b_until_explicit_approval(self):
        rows = self.pair()
        rows[1]['payload']['values']['bond_rank'] = 18
        next(e for e in rows[1]['evidence'] if e['field'] == 'bond_rank')['status'] = 'uncertain'
        service, items = self.service(rows)
        payload = deepcopy(items[1]['payload'])
        payload['values']['bond_rank'] = 17
        payload['provenance']['bond_rank'] = MARKER
        item = self.review(service, items[1], payload)
        self.assertFalse(item['approved'])
        self.assertFalse(item['review_required'])
        self.assertEqual(next(e for e in item['evidence'] if e.get('source') == SOURCE)['details']['grade'], 'B')
        item = self.review(service, item, approve=True)
        self.assertEqual(next(e for e in item['evidence'] if e.get('source') == SOURCE)['details']['grade'], 'A')

    def test_changed_other_input_cannot_reuse_proposal_marker(self):
        service, items = self.service(self.pair()[:1])
        payload = deepcopy(items[0]['payload'])
        payload['provenance']['relationship_ranks.10122'] = MARKER
        payload['values']['level'] = 89
        item = self.review(service, items[0], payload, relationship_ranks={'10122': 17})
        self.assertNotIn(MARKER, item['payload']['provenance'].values())
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))

    def test_restore_manual_rank_has_no_inverse_grade_and_requires_reapproval(self):
        service, items = self.service(self.pair()[:1])
        item = self.enter_alt(service, items[0])
        item = self.review(service, item, approve=True)
        self.persist(service, item)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertFalse(restored['approved'])
        self.assertNotIn(MARKER, restored['payload']['provenance'].values())
        self.assertFalse(any(e.get('source') == SOURCE for e in restored['evidence']))

    def test_own_proposal_cannot_reuse_changed_alternate_context(self):
        rows = self.pair()
        rows[1]['payload']['values']['bond_rank'] = 18
        next(e for e in rows[1]['evidence'] if e['field'] == 'bond_rank')['status'] = 'uncertain'
        service, items = self.service(rows)
        payload = deepcopy(items[1]['payload'])
        payload['values']['bond_rank'] = 17
        payload['provenance']['bond_rank'] = MARKER
        item = self.review(service, items[1], payload, relationship_ranks={'10059': 75})
        self.assertNotIn(MARKER, item['payload']['provenance'].values())
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))
        self.assertNotIn('reconciliation', item['payload'])

    def test_manual_alternate_answer_discards_old_proposal_and_private_context(self):
        service, items = self.service(self.pair()[:1])
        item = self.review(service, items[0], relationship_ranks={'10122': 17})
        self.assertNotIn('reconciliation', item['payload'])
        current = service._session(item['session_id'], item['generation']).candidates[item['candidate_id']]
        self.assertIsNone(current.reconciliation_context)
        self.assertEqual(current.validation_relationship_ranks, {10122: 17})
        self.assertFalse(item['review_required'])

    def test_legacy_applied_inverse_loses_grade_and_remains_in_review(self):
        service, (item,) = self.service(self.pair()[:1])
        self.persist(service, item)
        saved = self.repo.get_student_scan_review(self.pid)
        row = saved['candidates'][0]
        field = 'relationship_ranks.10122'
        proof = deepcopy(item['payload']['reconciliation']['reviews'][0]['receipt'])
        proof['method'] = 'exact_inverse'
        row['payload']['provenance'][field] = MARKER
        row['relationship_inputs']['ranks']['10122'] = 17
        row['evidence'].append({'field': 'student_reconciliation', 'source': SOURCE,
            'status': 'verified', 'confidence': None, 'note': 'historical approved inverse',
            'details': {'version': 1, 'stage': 'approved', 'field': field, 'from': None,
                        'to': 17, 'grade': 'A', 'receipt': proof}})
        self.repo.get_student_scan_review = lambda _: deepcopy(saved)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertTrue(restored['review_required'])
        self.assertFalse(restored['approved'])
        self.assertNotIn(field, restored['payload']['provenance'])
        self.assertFalse(any(e.get('source') == SOURCE for e in restored['evidence']))
        self.assertFalse(restored['payload']['reconciliation']['proposals'])

    def test_restore_changed_catalog_invalidates_proposal(self):
        service, items = self.service(self.pair()[:1])
        self.persist(service, items[0])
        saved = self.repo.get_student_scan_review(self.pid)
        saved['candidates'][0]['reconciliation_context']['pin'] = '0' * 64
        self.repo.get_student_scan_review = lambda _: deepcopy(saved)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertNotIn('reconciliation', restored['payload'])
        self.assertGreater(restored['revision'], items[0]['revision'])
        self.assertTrue(restored['review_required'])

    def test_restore_changed_payload_recomputes_before_apply(self):
        service, items = self.service(self.pair()[:1])
        self.persist(service, items[0])
        saved = self.repo.get_student_scan_review(self.pid)
        saved['candidates'][0]['payload']['values']['combat_def'] += 1
        self.repo.get_student_scan_review = lambda _: deepcopy(saved)
        restored, = service.pending_students(self.pid)['snapshot']['candidates']
        self.assertGreater(restored['revision'], items[0]['revision'])
        self.assertEqual(restored['payload']['reconciliation']['proposals'], [])

    def test_runtime_receipt_rejects_private_text_and_invalid_exact_claim(self):
        service, items = self.service(self.pair()[:1])
        original = items[0]['payload']['reconciliation']
        for mutation in ('private', 'match', 'count', 'bool', 'extra'):
            value = deepcopy(original)
            receipt = value['reviews'][0]['receipt']
            if mutation == 'private':
                receipt['observations'][0]['student_id'] = 'PRIVATE-UID'
            elif mutation == 'match':
                receipt['equations'][0]['expected']['MaxHP'] += 1
            elif mutation == 'count':
                receipt['solution_count'] = 2
            elif mutation == 'bool':
                receipt['domain'][0] = False
            else:
                receipt['image'] = 'PRIVATE-IMAGE'
            with self.subTest(mutation=mutation), self.assertRaises((ValueError, KeyError)):
                reconciliation(value)

    def test_failed_partial_collection_still_analyzes_available_rows(self):
        _, items = self.service(self.pair()[:1], outcome='failed')
        self.assertEqual(items[0]['payload']['reconciliation']['status'], 'review_required')

    def test_apply_revalidate_approve_commit_uses_existing_repository_path(self):
        service, items = self.service(self.pair()[:1])
        item = self.enter_alt(service, items[0])
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))
        self.assertFalse(item['approved'])
        self.assertEqual(item['payload']['values'], items[0]['payload']['values'])
        item = self.review(service, item, approve=True)
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))
        self.persist(service, item, defer=False)
        saved, = self.repo.get_state(self.pid)['students']
        self.assertNotIn('reconciliation', saved)
        self.assertNotIn('relationship_ranks.10122', saved.get('provenance', {}))

    def test_forged_request_receipt_ignored_and_marker_rejected(self):
        service, items = self.service(self.pair()[:1])
        payload = deepcopy(items[0]['payload'])
        payload['reconciliation'] = {'proposals': [{'field': 'relationship_ranks.10122', 'to': 18}], 'raw': 'PRIVATE'}
        payload['provenance']['relationship_ranks.10122'] = MARKER
        item = self.review(service, items[0], payload, relationship_ranks={'10122': 18}, relationship_unowned_ids=[])
        self.assertNotIn(MARKER, item['payload']['provenance'].values())
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))
        self.assertNotIn('PRIVATE', json.dumps(item))

    def test_apply_and_approve_in_one_request_rejected(self):
        service, items = self.service(self.pair()[:1])
        payload = deepcopy(items[0]['payload'])
        payload['provenance']['relationship_ranks.10122'] = MARKER
        with self.assertRaises(ScannerError):
            self.review(service, items[0], payload, approve=True, relationship_ranks={'10122': 17})

    def test_manual_edit_clears_marker_and_receipt(self):
        service, items = self.service(self.pair()[:1])
        item = self.enter_alt(service, items[0])
        item = self.review(service, item, relationship_ranks={'10122': 18}, relationship_unowned_ids=[])
        self.assertNotIn(MARKER, item['payload']['provenance'].values())
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))

    def test_revalidate_changed_relationship_also_clears_marker(self):
        service, items = self.service(self.pair()[:1])
        item = self.enter_alt(service, items[0])
        item = service.revalidate(item['session_id'], item['generation'], item['candidate_id'],
                                  item['revision'], {'10122': 18}, [])
        self.assertNotIn(MARKER, item['payload']['provenance'].values())
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))
        self.assertNotIn('reconciliation', item['payload'])

    def test_family_edit_invalidates_sibling_revision_and_approval(self):
        service, items = self.service(self.pair())
        second = self.review(service, items[1], approve=True)
        payload = deepcopy(items[0]['payload'])
        payload['values']['bond_rank'] = 73
        self.review(service, items[0], payload)
        current = service.snapshot(items[0]['session_id'], items[0]['generation'])['candidates'][1]
        self.assertGreater(current['revision'], second['revision'])
        self.assertFalse(current['approved'])
        with self.assertRaises(ScannerError):
            self.review(service, second)

    def test_family_edit_supports_null_provenance_on_sibling(self):
        rows = self.pair()
        rows[1]['payload']['provenance'] = None
        service, items = self.service(rows)
        payload = deepcopy(items[0]['payload'])
        payload['values']['bond_rank'] = 73
        self.review(service, items[0], payload)
        updated = service.snapshot(items[0]['session_id'], items[0]['generation'])['candidates'][1]
        self.assertGreater(updated['revision'], items[1]['revision'])
        self.assertFalse(updated['approved'])

    def test_pending_roundtrip_restores_family_context(self):
        service, items = self.service(self.pair()[:1])
        self.persist(service, items[0])
        service.close()
        self.repo = JsonRepository(Path(self.temp.name))
        restored = ScannerSessionService(target_provider=lambda: self.fail('no capture'),
            student_matcher=lambda *_: self.fail('no scan'), inventory_matcher=lambda *_: [],
            repository=self.repo, asset_status=lambda: {'ready': True},
            student_validator=StudentCandidateValidator(self.repo))
        self.addCleanup(restored.close)
        item, = restored.pending_students(self.pid)['snapshot']['candidates']
        self.assertEqual(item['payload']['reconciliation'], items[0]['payload']['reconciliation'])
        self.assertFalse(item['approved'])
        item = self.enter_alt(restored, item)
        self.assertFalse(any(e.get('source') == SOURCE for e in item['evidence']))

    def test_report_json_preserves_safe_receipt_without_images(self):
        from core.scan_report import export_session
        service, items = self.service(self.pair()[:1])
        # Public export name/signature is tested through the service below.
        report = export_session(service, items[0]['session_id'], items[0]['generation'],
            candidate_ids=[items[0]['candidate_id']], include_images=False, note='',
            context={k: None for k in ('app_version', 'data_version_id', 'asset_version', 'window_size', 'dpi', 'scan_profile')})
        with zipfile.ZipFile(io.BytesIO(base64.b64decode(report['zip_base64']))) as archive:
            self.assertFalse(any(n.endswith('.png') for n in archive.namelist()))
            diagnostic = json.loads(archive.read('diagnostic.json'))
        exported = diagnostic['candidates'][0]['payload']['reconciliation']
        self.assertEqual(exported, items[0]['payload']['reconciliation'])
        reconciliation(exported)


if __name__ == '__main__':
    unittest.main()
