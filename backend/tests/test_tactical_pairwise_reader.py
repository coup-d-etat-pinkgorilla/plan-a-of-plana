from contextlib import ExitStack
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

import numpy as np
from core.scanner_matching import Match
from core.tactical_portrait_field import PublicPortraitField, UNKNOWN
from core.tactical_portrait_alignment import mean_rgb_error, pairwise_evidence


class GuardedReaderTests(TestCase):
    def test_pixel_major_bank_preserves_each_portraits_exact_channel_error(self):
        rng = np.random.default_rng(712)
        tiles = rng.integers(0, 256, (17, 109, 135, 3), dtype=np.uint8)
        tiles[0] = 255
        tiles[1] = 0
        tiles[2] = tiles[3]
        bank = np.stack(tiles, axis=-1).transpose(3, 0, 1, 2)
        rows = rng.integers(0, 109, size=1600)
        cols = rng.integers(0, 135, size=1600)
        observed = rng.integers(0, 256, (1600, 3), dtype=np.int16)
        for pixels in (observed, np.zeros_like(observed), np.full_like(observed, 255)):
            expected = np.abs(tiles[:, rows, cols] - pixels).mean(axis=(1, 2))
            np.testing.assert_array_equal(mean_rgb_error(bank, rows, cols, pixels), expected)

    def classify(self, ranks, halves, gate=(.88,.08), pair=(0.,0.)):
        field=PublicPortraitField(Mock(),[SimpleNamespace(identity="a"),SimpleNamespace(identity="b")],gate)
        prefix="core.tactical_portrait_field."
        with ExitStack() as stack:
            stack.enter_context(patch(prefix+"card_positions",return_value=((0,0),(0,1))))
            stack.enter_context(patch.object(field,"bank"))
            stack.enter_context(patch(prefix+"score_regions",return_value=[]))
            aligned=stack.enter_context(patch(prefix+"aligned_comparison",return_value=([np.array([1.,0.])]*3,None,None)))
            stack.enter_context(patch(prefix+"pairwise_evidence",return_value=pair))
            sides=stack.enter_context(patch(prefix+"half_scores",return_value=[np.array(s) for s in halves]))
            rank=stack.enter_context(patch.object(field,"_rank",side_effect=ranks))
            match=field._match(None,118)
        return match,(rank.call_count,aligned.call_count,sides.call_count)

    def test_three_agreeing_regions_still_need_two_independent_halves(self):
        clear=Match("a",.94,.09)
        for side in ([.88,.91],[.89,.89]):
            self.assertEqual((UNKNOWN,(1,0,1)),self.classify([clear],[[.91,.88],side]))
        self.assertEqual((clear,(1,0,1)),self.classify([clear],[[.91,.88],[.93,.89]]))
        self.assertEqual((UNKNOWN,(1,0,0)),self.classify([UNKNOWN],[]))

    def test_rechecks_cannot_change_identity_or_weaken_user_thresholds(self):
        weak=Match("a",.90,.09)
        clear=Match("a",.95,.10)
        other=Match("b",.99,.50)
        sides=[[.91,.87],[.96,.88]]
        self.assertEqual((weak,(3,1,0)),self.classify([weak,other,other],sides,(.95,.10)))
        self.assertEqual((weak,(3,1,0)),self.classify([weak,weak,Match("a",.95,.099)],sides,(.95,.10)))
        self.assertEqual((clear,(3,1,1)),self.classify([weak,other,clear],sides,(.95,.10)))
        self.assertEqual((clear,(2,0,1)),self.classify([weak,clear],sides,(.95,.10)))

    def test_pairwise_recovery_obeys_weakest_score_and_requires_two_halves(self):
        weak=Match("a",.94,.03)
        sides=[[.91,.87],[.96,.88]]
        self.assertEqual((weak,(3,1,0)),self.classify([weak]*3,sides,(.95,.10),(.99,.20)))
        self.assertEqual((weak,(3,1,0)),self.classify([weak]*3,sides,(.90,.10),(.899,.20)))
        recovered=Match("a",.94,.10,"public_portrait")
        self.assertEqual((recovered,(3,1,1)),self.classify([weak]*3,sides,(.90,.10),(.99,.10)))
        self.assertEqual((UNKNOWN,(3,1,1)),self.classify([weak]*3,[[.5,.9],[.9,.5]],(.90,.10),(.99,.20)))

    def test_every_competing_form_is_checked_even_when_the_student_has_another_form(self):
        art=np.zeros((4,8,3),dtype=np.uint8)
        art[1]=art[0]   # Same student's other form.
        art[2,:4]=255
        art[3,4:]=10   # Competing form much closer than the easy runner.
        groups=np.array([0,0,1,1])
        target=np.zeros((8,3),dtype=np.int16)
        score,margin=pairwise_evidence(art,target,0,groups)
        self.assertEqual(1.,score)
        self.assertAlmostEqual(10/255,margin)
        art[3]=art[0]
        self.assertEqual((1.,0.),pairwise_evidence(art,target,0,groups))

    def test_target_cannot_choose_the_comparison_mask(self):
        art=np.zeros((2,8,3),dtype=np.uint8)
        art[1,:4]=255
        art[1,4:]=100
        target=np.full((8,3),100,dtype=np.int16)
        target[:4]=0
        self.assertEqual((1.,1.),pairwise_evidence(art,target,0,np.array([0,1])))
        target[:4]=255
        self.assertEqual((0.,-1.),pairwise_evidence(art,target,0,np.array([0,1])))
