import unittest

from core.native_level_digits import decide


class ScoreRanges:
    def ranges(self, cell):
        return cell


class LevelDecisionTests(unittest.TestCase):
    def decision(self, *cells):
        return decide(ScoreRanges(), cells, 60, .7, .1)

    def test_two_positions_both_have_to_clear_the_original_cutoffs(self):
        left = {'5': (.85,.9), '6': (.31,.55)}
        right = {'2': (.7,.72), '7': (.3,.4)}
        self.assertEqual(self.decision(left, right).value, 52)
        right['2'] = (.69,.72)
        result = self.decision(left, right)
        self.assertIsNone(result.value)
        self.assertEqual(result.candidates, {52})

    def test_competing_rankings_stay_available_for_cross_reader_conflict(self):
        result = self.decision({'2': (.66,.93), '3': (.68,.98)})
        self.assertIsNone(result.value)
        self.assertEqual(result.candidates, {2,3})

    def test_empty_or_unqualified_input_never_supplies_a_level(self):
        for cells in [(), (None,), ({'9': (.3,.4)},), ({'7': (.9,.95)}, {'4': (.9,.99)})]:
            self.assertEqual(self.decision(*cells).candidates, set())
            self.assertIsNone(self.decision(*cells).value)
