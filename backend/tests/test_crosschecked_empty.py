import unittest
from copy import deepcopy
from core.student_candidate_validation import STAT_FIELDS
from core.student_reconciliation_adapter import StudentReconciliation
from core.student_stats_catalog import student_stat_record


class CrosscheckedEmptyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = StudentReconciliation()
        cls.record = student_stat_record('yuuka_pajama', catalog=cls.engine.catalog)

    def observation(self, equipped=False):
        values = dict(level=1, student_star=3, bond_rank=1, weapon_state='no_weapon_system',
                      equip1='T1' if equipped else 'empty', equip2='level_locked', equip3='level_locked')
        if equipped:
            values['equip1_level'] = 1
        ranks = {number:1 for number in self.record.relationship.alternate_ids}
        actual = self.engine.validator({'student_id':'yuuka_pajama','values':values},None,ranks)['details']
        self.assertFalse(actual['dependencies'])
        values.update({field:actual['expected'][stat] for stat,field in STAT_FIELDS.items()})
        # The matcher reports empty. The simulated game may actually have worn T1 level 1.
        values['equip1'] = 'empty'
        values.pop('equip1_level', None)
        evidence = [dict(field=field,status='ok',source='primary_scan') for field in ('student_id',*values)
                    if field != 'equip1']
        # R-75 trusts the orange dot itself (test_student_dot_proof_r75); an inferred empty read from any
        # other source still needs this stat cross-check.
        evidence.append(dict(field='equip1',status='inferred',source='equipment_icon_absent'))
        row, = self.engine.normalize([{'payload':{'student_id':'yuuka_pajama','values':values},'evidence':evidence}])
        return row, {**ranks,self.record.schaledb_id:1}

    def test_empty_not_inferred_until_all_bonds_and_four_stats_agree(self):
        row,direct = self.observation()
        before = deepcopy(row)
        self.assertTrue(self.engine.verifies_empty_slot(row,self.record,direct))
        self.assertEqual(row,before)
        self.assertFalse(self.engine.verifies_empty_slot(row,self.record,{}))
        row['trusted'].remove('equip2')
        self.assertFalse(self.engine.verifies_empty_slot(row,self.record,direct))

    def test_real_equipped_stats_veto_an_empty_read(self):
        row,direct = self.observation(equipped=True)
        self.assertFalse(self.engine.verifies_empty_slot(row,self.record,direct))

    def test_missing_stat_or_non_exact_value_stays_under_review(self):
        row,direct = self.observation()
        field = STAT_FIELDS['AttackPower']
        row['values'][field] += 1
        self.assertFalse(self.engine.verifies_empty_slot(row,self.record,direct))
        row['values'].pop(field)
        self.assertFalse(self.engine.verifies_empty_slot(row,self.record,direct))
