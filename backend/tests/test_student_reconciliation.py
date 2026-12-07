from copy import deepcopy
import json
from pathlib import Path
import unittest

from core.student_reconciliation_adapter import StudentReconciliation
from core.student_candidate_validation import STAT_FIELDS
from core.student_stats_catalog import student_stat_record


class ReconciliationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = StudentReconciliation()
        cls.schema = json.loads((Path(__file__).resolve().parents[2] /
                                'contracts/student-reconciliation-v1.schema.json').read_text())

    def candidate(self, sid, bond, ranks):
        payload = {'version': 1, 'student_id': sid, 'provenance': {}, 'values': {
            'level': 90, 'student_star': 5, 'bond_rank': bond, 'skill2': 10,
            'equip1': 'empty', 'equip2': 'empty', 'equip3': 'empty', 'equip4': 'empty',
            'weapon_state': 'weapon_unlocked_not_equipped', 'stat_hp': 0,
            'stat_atk': 0, 'stat_heal': 0}}
        record = student_stat_record(sid, catalog=self.engine.catalog)
        unowned = frozenset(n for n, rank in ranks.items() if rank == 0 and n in record.relationship.alternate_ids)
        expected = self.engine.validator(payload, None, {n: v for n, v in ranks.items() if v}, unowned)['details']['expected']
        payload['values'].update({f: expected[s] for s, f in STAT_FIELDS.items()})
        evidence = [{'field': f, 'status': 'ok', 'source': 'primary_scan', 'confidence': .8}
                    for f in ['student_id', *payload['values']]]
        return {'payload': payload, 'evidence': evidence, 'approved': False}

    def pair(self, second=17):
        ranks = {10059: 74, 10122: second}
        return [self.candidate('mika', 74, ranks), self.candidate('mika_swimsuit', max(second, 1), ranks)]

    def analyze(self, rows):
        from jsonschema import Draft202012Validator
        original = deepcopy(rows)
        results = self.engine.analyze(rows)
        self.assertEqual(rows, original, 'no candidate mutation or implicit approval')
        for result in results:
            Draft202012Validator(self.schema).validate(result['reconciliation'])
        return results

    def test_direct_family_clears_dependencies_without_edit(self):
        rows = self.pair()
        results = self.analyze(rows)
        for row, result in zip(rows, results):
            self.assertEqual(result['reconciliation']['status'], 'verified')
            detail = self.engine.validator(row['payload'], None, result['ranks'])['details']
            self.assertEqual(detail['dependencies'], [])
            self.assertEqual(detail['expected'], detail['observed'])

    def test_unique_missing_sibling_is_review_only(self):
        result = self.analyze(self.pair()[:1])[0]
        self.assertEqual(result['reconciliation']['proposals'], [])
        proposal, = result['reconciliation']['reviews']
        self.assertEqual((proposal['field'], proposal['candidate_values']), ('relationship_ranks.10122', [17]))
        self.assertEqual(proposal['receipt']['solution_values'], [17])
        self.assertEqual(result['ranks'], {})
        self.assertTrue(all(e['matches'] for e in proposal['receipt']['equations']))

    def test_duplicate_visits_do_not_create_independent_constraints(self):
        row = self.pair()[0]
        for result in self.analyze([row, deepcopy(row)]):
            rec = result['reconciliation']
            self.assertEqual(rec['proposals'], [])
            self.assertEqual(rec['reviews'][0]['candidate_values'], [17])
            self.assertEqual(len(rec['reviews'][0]['receipt']['equations']), 2)

    def test_zero_one_is_ambiguous_and_never_unowned_guess(self):
        result = self.analyze(self.pair(0)[:1])[0]['reconciliation']
        self.assertEqual(result['proposals'], [])
        review, = result['reviews']
        self.assertEqual(review['candidate_values'], [0, 1])

    def test_visit_resolves_zero_one_when_siblings_stats_prove_rank_one(self):
        rows = self.pair(1)
        # The owned second costume was identified, but its badge and stats
        # could not be read. Only the first costume supplies an equation.
        for observation in rows[1]['evidence']:
            if observation['field'] in {'bond_rank', 'combat_atk'}:
                observation['status'] = 'uncertain'
        result = self.analyze(rows)[0]['reconciliation']
        self.assertEqual(result['proposals'], [])
        proposal, = result['reviews']
        self.assertEqual(proposal['candidate_values'], [1])
        self.assertIn(0, proposal['receipt']['invalid_values'])
        next(e for e in rows[1]['evidence'] if e['field']=='student_id')['status'] = 'uncertain'
        result = self.analyze(rows)[0]['reconciliation']
        self.assertFalse(result['proposals'])
        self.assertEqual(result['reviews'][0]['candidate_values'], [0, 1])

    def test_saturated_interval_never_guesses_fifty(self):
        result = self.analyze(self.pair(74)[:1])[0]['reconciliation']
        self.assertEqual(result['proposals'], [])
        self.assertEqual(result['reviews'][0]['reason'], 'saturated_interval')
        self.assertEqual(result['reviews'][0]['candidate_values'], list(range(50, 101)))

    def test_direct_high_rank_remains_exact_and_not_inverse_guess(self):
        result = self.analyze(self.pair(74))
        self.assertEqual(result[0]['ranks'], {10122: 74})
        self.assertEqual(result[0]['reconciliation']['status'], 'verified')

    def test_direct_disagreement_never_last_wins_or_majority(self):
        rows = self.pair()
        extra = deepcopy(rows[1])
        extra['payload']['values']['bond_rank'] = 18
        results = self.analyze(rows + [extra, deepcopy(rows[1])])
        self.assertNotIn(10122, results[0]['ranks'])
        review = next(r for r in results[0]['reconciliation']['reviews'] if r['field'].endswith('10122'))
        self.assertEqual(review['reason'], 'direct_conflict')
        self.assertEqual(review['candidate_values'], [17, 18])
        ranks = [o for o in review['receipt']['observations'] if o['field'] == 'bond_rank']
        self.assertEqual(len(ranks), 4)

    def test_equation_conflict_blocks_direct_context(self):
        rows = self.pair()
        rows[0]['payload']['values']['combat_atk'] += 2  # legacy tolerance is NOT exact.
        result = self.analyze(rows)[0]
        self.assertEqual(result['ranks'], {})
        self.assertEqual(result['reconciliation']['proposals'], [])
        self.assertTrue(any(r['reason'] == 'equation_conflict' for r in result['reconciliation']['reviews']))

    def test_no_solution_is_review_not_output_correction(self):
        rows = self.pair()[:1]
        rows[0]['payload']['values']['combat_def'] += 1
        result = self.analyze(rows)[0]['reconciliation']
        self.assertEqual(result['proposals'], [])
        self.assertEqual(result['reviews'][0]['receipt']['solution_count'], 0)

    def test_low_confidence_direct_does_not_override_inverse(self):
        rows = self.pair()
        rows[1]['payload']['values']['bond_rank'] = 18
        next(e for e in rows[1]['evidence'] if e['field'] == 'bond_rank')['status'] = 'uncertain'
        result = self.analyze(rows)[1]['reconciliation']
        p = next(p for p in result['proposals'] if p['field'] == 'bond_rank')
        self.assertEqual((p['from'], p['to']), (18, 17))

    def test_low_confidence_output_cannot_prove_inverse(self):
        rows = self.pair()[:1]
        next(e for e in rows[0]['evidence'] if e['field'] == 'combat_atk')['status'] = 'uncertain'
        result = self.analyze(rows)[0]['reconciliation']
        self.assertEqual(result['proposals'], [])

    def test_multiple_unknowns_no_joint_search(self):
        ranks = {10015: 33, 10066: 17, 10134: 20}
        row = self.candidate('aris', 33, ranks)
        result = self.analyze([row])[0]['reconciliation']
        self.assertEqual(result['proposals'], [])
        self.assertTrue(any(r['reason'] == 'multiple_unknowns' for r in result['reviews']))

    def test_order_invariance(self):
        rows = self.pair()
        self.assertEqual(self.analyze(rows), list(reversed(self.analyze(list(reversed(rows))))))

    def test_privacy_raw_metadata_never_enters_receipt(self):
        rows = self.pair()[:1]
        rows[0]['candidate_id'] = 'PRIVATE-CANDIDATE'
        rows[0]['payload']['nickname'] = 'PRIVATE-NICKNAME'
        for e in rows[0]['evidence']:
            e.update(note='PRIVATE-NOTE C:/private.png UID PRIVATE-UID', image='PRIVATE-IMAGE')
        result = json.dumps(self.analyze(rows))
        self.assertNotIn('PRIVATE', result)
        self.assertNotIn('private.png', result)

    def test_alias_forms_share_one_variable(self):
        self.assertEqual(self.engine.alias[10098], self.engine.alias[10099])

    def test_optional_null_provenance_is_valid_input(self):
        rows = self.pair()
        expected = self.analyze(rows)
        for row in rows:
            row['payload']['provenance'] = None
        self.assertEqual(expected, self.analyze(rows))

    def test_cf_approved_synthetic_wire_fixtures(self):
        from jsonschema import Draft202012Validator
        root = Path(__file__).resolve().parents[2] / 'contracts'
        for stem in ('student-reconciliation-v1', 'student-reconciliation-applied-v1'):
            schema = json.loads((root / f'{stem}.schema.json').read_text())
            cases = json.loads((root / 'fixtures' / f'{stem}.json').read_text())
            for case in cases:
                value = case.get('reconciliation', case.get('details', case))
                Draft202012Validator(schema).validate(value)


if __name__ == '__main__':
    unittest.main()
