"""R-108 draft tests (MMC 12-10 M-3; synthetic pictures only, no game art; written without running them).

Goes into the isolated fix tree as backend/tests/test_student_skill_plus_r108.py (runbook step 1). The synthetic
bands paint the kind label as one block of the #496F8F tint with sub-pixel coverage at both ends, at the expected
edges of core.student_skill_plus.EDGES_1280; the favorite places paint 'T1' in #0F88BC on white, dimmed art or the
dark Empty_Gear plate. What the drawn game frames look like is measured by eval_r108.py, not here.
"""
from types import SimpleNamespace
from unittest.mock import patch
import re
import unittest

import numpy as np
from PIL import Image

from core import recognition_thresholds as rt
from core import student_favorite_tier_reader as favorite
from core import student_skill_plus as plus
from core.scanner_matchers import StudentMatcherAdapter
from core.student_scan_recognizer import Observation
from core.student_weapon_unlock_adapter import _WeaponUnlockStudentMatcher

WHITE = (255, 255, 255)
NEW_MODULES = ("core/student_skill_plus.py", "core/student_favorite_tier_reader.py")


def obs(value, status="ok", source="fixture"):
    return Observation(value, 1.0 if value is not None else 0.0, status, source, "")


def dot_only():
    return Observation("empty", 1.0, "inferred", "equipment_empty_dot", "favorite orange dot present")


def band(name, left, right, *, rows=(6, 17)):
    """A white band of card `name` with label ink from frame x `left` to `right` (sub-pixel coverage at the ends)."""
    x0, y0, x1, y1 = plus.BANDS_1280[name]
    paper, tint = np.asarray(WHITE, dtype=np.float64), np.asarray(plus.TINT, dtype=np.float64)
    image = np.empty((y1 - y0, x1 - x0, 3), dtype=np.float64)
    image[:] = paper
    start, stop = left - x0, right - x0
    for column in range(x1 - x0):
        cover = min(column + 1, stop) - max(column, start)
        if cover > 0:
            image[rows[0]:rows[1], column] = paper - min(cover, 1) * (paper - tint)
    return Image.fromarray(np.rint(image).astype(np.uint8))


def labelled(name, state):
    left, right = plus.EDGES_1280[name][state]
    return band(name, left, right)


def place(*, label=False, dim=False, dark=False, white_art=False, scale=1):
    """An 18 x 15 favorite tier area: 'T1' on white, art (optionally dimmed or partly white) or the dark plate."""
    width, height = favorite.NATIVE_SIZE
    if label:
        pixels = np.full((height, width, 3), 255, dtype=np.uint8)
        for x0, y0, x1, y1 in ((2, 2, 10, 5), (5, 5, 7, 13), (12, 2, 14, 13), (10, 11, 16, 13)):
            pixels[y0:y1, x0:x1] = favorite.LETTERS
    elif dark:
        pixels = np.empty((height, width, 3), dtype=np.uint8)
        pixels[:] = (21, 55, 87)                                   # Empty_Gear plate #153757 at 80 %
    else:
        y, x = np.indices((height, width))
        pixels = np.stack(((x * 37 + y * 11) % 256, (x * 13 + y * 41) % 256, (x * 7 + y * 23 + 90) % 256),
                          axis=-1).astype(np.uint8)
        if white_art:
            pixels[:, :8] = 250
        if dim:
            pixels = pixels // 2                                   # Normal_NotEquip/Dim #00000080
    image = Image.fromarray(pixels)
    if scale == 1:
        return image
    try:
        return image.resize((width * scale, height * scale), Image.Resampling.NEAREST)
    finally:
        image.close()


def crops_for(skill1=None, skill2=None, place_kwargs=None):
    images = {}
    for name, state in (("skill1", skill1), ("skill2", skill2)):
        if state is not None:
            images[plus.CROP_KEYS[name]] = labelled(name, state)
    if place_kwargs is not None:
        images[favorite.PLACE_KEY] = place(**place_kwargs)
    return SimpleNamespace(images=images)


def close_all(crops):
    for image in crops.images.values():
        image.close()


class Broken:
    size = (82, 24)

    def convert(self, *_):
        raise OSError("broken picture")


class SkillPlusReaderTests(unittest.TestCase):
    def test_both_states_of_both_cards(self):
        for name in ("skill1", "skill2"):
            for state, value in (("plus", True), ("none", False)):
                with self.subTest(card=name, state=state), labelled(name, state) as image:
                    read = plus.read_label(name, image)
                    self.assertIs(value, read.value)
                    self.assertEqual(state, read.reason)
                    self.assertTrue(read.lit)
                    self.assertAlmostEqual(plus.EDGES_1280[name][state][1], read.right, delta=0.4)

    def test_edges_that_disagree_or_a_label_of_another_length_are_unknown(self):
        left, right = plus.EDGES_1280["skill1"]["plus"][0], plus.EDGES_1280["skill1"]["none"][1]
        for low, high in ((left, right), (810.0, 885.5)):
            with self.subTest(left=low, right=high), band("skill1", low, high) as image:
                read = plus.read_label("skill1", image)
                self.assertIsNone(read.value)
                self.assertEqual("edges_disagree", read.reason)

    def test_dimmed_covered_empty_or_missing_cards_are_unknown(self):
        x0, y0, x1, y1 = plus.BANDS_1280["skill2"]
        with labelled("skill2", "plus") as image, image.point(lambda v: v // 2) as dim:
            self.assertEqual(("no_card", False), (plus.read_label("skill2", dim).reason, plus.read_label("skill2", dim).lit))
        with Image.new("RGB", (x1 - x0, y1 - y0), (10, 10, 12)) as cover:
            self.assertEqual("no_card", plus.read_label("skill2", cover).reason)
        with Image.new("RGB", (x1 - x0, y1 - y0), WHITE) as blank:
            self.assertEqual(("no_label", True), (plus.read_label("skill2", blank).reason, plus.read_label("skill2", blank).lit))
        self.assertEqual("crop_missing", plus.read_label("skill2", None).reason)

    def test_a_stray_mark_or_ink_across_the_border_is_unknown(self):
        with labelled("skill1", "none") as image:
            marked, crossing = image.copy(), image.copy()
        marked.paste((150, 20, 20), (40, 2, 47, 9))                # 49 dark red pixels: not label ink
        crossing.paste(plus.TINT, (0, 8, 3, 12))                   # label-coloured ink in the left border
        with marked, crossing:
            self.assertEqual("stray_ink", plus.read_label("skill1", marked).reason)
            self.assertEqual("crosses_band", plus.read_label("skill1", crossing).reason)

    def test_a_2560_frame_reads_like_1280(self):
        for state, value in (("plus", True), ("none", False)):
            with self.subTest(state=state), labelled("skill1", state) as image, \
                    image.resize((image.width * 2, image.height * 2), Image.Resampling.NEAREST) as big:
                self.assertIs(value, plus.read_label("skill1", big).value)

    def test_bands_are_cut_at_the_native_boxes_and_never_raise(self):
        with Image.new("RGB", (1280, 720), WHITE) as frame:
            bands = plus.crop_bands(frame)
        try:
            self.assertEqual({"r108_skill1_label": (82, 24), "r108_skill2_label": (82, 24)},
                             {key: image.size for key, image in bands.items()})
        finally:
            for image in bands.values():
                image.close()
        self.assertEqual({}, plus.crop_bands(object()))


class FavoriteLabelPlaceTests(unittest.TestCase):
    def test_label_present_absent_and_unknown(self):
        cases = ((dict(label=True), "label"), (dict(label=True, scale=2), "label"), (dict(dim=True), "no_label"),
                 (dict(dark=True), "no_label"), (dict(white_art=True), None))
        for kwargs, value in cases:
            with self.subTest(**kwargs), place(**kwargs) as image:
                self.assertEqual(value, favorite.read_place(image).value)
        self.assertIsNone(favorite.read_place(None))


class DecideEmptyTests(unittest.TestCase):
    NONE = favorite.PlaceRead("no_label", 0.0, 0.0, 0.0)

    @patch.object(favorite, "DECIDES_EMPTY", True)
    def test_only_a_lit_dot_only_empty_with_an_opened_bond_and_no_label_becomes_a_read_empty(self):
        decided = favorite.decide_empty(dot_only(), obs(20), self.NONE, True)
        self.assertEqual(("empty", "ok", "favorite_label_absent"), (decided.value, decided.status, decided.source))
        self.assertTrue(decided.confirmed)
        refused = ((dot_only(), obs(14), self.NONE, True), (dot_only(), obs(None, "uncertain"), self.NONE, True),
                   (dot_only(), None, self.NONE, True), (dot_only(), obs(20), self.NONE, False),
                   (dot_only(), obs(20), favorite.PlaceRead("label", 1.0, 0.7, 0.3), True),
                   (dot_only(), obs(20), favorite.PlaceRead(None, 0.4, 0.3, 0.0), True),
                   (dot_only(), obs(20), None, True), (obs("T1"), obs(20), self.NONE, True),
                   (None, obs(20), self.NONE, True))
        for index, args in enumerate(refused):
            with self.subTest(case=index):
                self.assertIsNone(favorite.decide_empty(*args))
        with patch.object(favorite, "DECIDES_EMPTY", False):
            self.assertIsNone(favorite.decide_empty(dot_only(), obs(20), self.NONE, True))


class R83CrossCheckTests(unittest.TestCase):
    def apply(self, crops, observations):
        try:
            return plus.apply_r108(crops, observations)
        finally:
            close_all(crops)

    def test_what_r83_expects(self):
        self.assertIs(False, plus.expected_plus("skill1", {"equip4": obs(None, "skipped", "favorite_metadata")}))
        self.assertIs(True, plus.expected_plus("skill1", {"equip4": obs("T2")}))
        self.assertIs(False, plus.expected_plus("skill1", {"equip4": dot_only()}))
        self.assertIsNone(plus.expected_plus("skill1", {"equip4": obs(None, "uncertain")}))
        self.assertIsNone(plus.expected_plus("skill1", {}))
        self.assertIs(True, plus.expected_plus("skill2", {"weapon_state": obs("weapon_equipped"), "weapon_star": obs(2)}))
        self.assertIs(False, plus.expected_plus("skill2", {"weapon_state": obs("weapon_locked")}))
        self.assertIsNone(plus.expected_plus("skill2", {"weapon_state": obs("weapon_unlocked_not_equipped")}))
        self.assertIsNone(plus.expected_plus("skill2", {"weapon_state": obs("weapon_equipped"),
                                                        "weapon_star": obs(None, "uncertain")}))

    def test_basic_plus_against_the_favorite_tier(self):
        for tier, state, clash in (("T2", "plus", False), ("T2", "none", True), ("T1", "none", False),
                                   ("T1", "plus", True), ("empty", "plus", True), ("empty", "none", False)):
            with self.subTest(tier=tier, state=state):
                rows = self.apply(crops_for(skill1=state), {"equip4": obs(tier)})
                self.assertEqual(clash, bool(rows))
                for row in rows:
                    self.assertEqual(("equip4", "uncertain", "r83_skill_plus_mismatch"),
                                     (row["field"], row["status"], row["source"]))

    def test_enhanced_plus_against_the_weapon(self):
        cases = (("weapon_equipped", 1, "plus", "weapon_star"), ("weapon_equipped", 2, "none", "weapon_star"),
                 ("weapon_equipped", 3, "plus", None), ("weapon_equipped", 1, "none", None),
                 ("weapon_locked", None, "plus", "weapon_state"), ("weapon_locked", None, "none", None))
        for state, star, read, field in cases:
            with self.subTest(state=state, star=star, read=read):
                rows = self.apply(crops_for(skill2=read), {"weapon_state": obs(state), "weapon_star": obs(star)})
                self.assertEqual([field] if field else [], [row["field"] for row in rows])

    def test_unknown_reads_missing_crops_and_failures_add_nothing(self):
        self.assertEqual([], self.apply(SimpleNamespace(images={}), {"equip4": obs("T2")}))
        self.assertEqual([], plus.apply_r108(SimpleNamespace(), {"equip4": obs("T2")}))
        odd = SimpleNamespace(images={plus.CROP_KEYS["skill1"]: band("skill1", 810.0, 885.5)})
        self.assertEqual([], self.apply(odd, {"equip4": obs("T2")}))
        observations = {"equip4": dot_only(), "bond_rank": obs(20)}
        self.assertEqual([], plus.apply_r108(SimpleNamespace(images={plus.CROP_KEYS["skill1"]: Broken()}),
                                             observations))
        self.assertEqual("equipment_empty_dot", observations["equip4"].source)

    @patch.object(favorite, "DECIDES_EMPTY", True)
    def test_a_dot_only_empty_becomes_a_read_empty_unless_the_basic_name_shows_plus(self):
        observations = {"equip4": dot_only(), "bond_rank": obs(20)}
        self.assertEqual([], self.apply(crops_for(skill1="none", place_kwargs=dict(dim=True)), observations))
        read = observations["equip4"]
        self.assertEqual(("empty", "ok", "favorite_label_absent"), (read.value, read.status, read.source))
        observations = {"equip4": dot_only(), "bond_rank": obs(20)}
        rows = self.apply(crops_for(skill1="plus", place_kwargs=dict(dim=True)), observations)
        self.assertEqual(["r83_skill_plus_mismatch"], [row["source"] for row in rows])
        self.assertEqual("equipment_empty_dot", observations["equip4"].source)
        for crops in (crops_for(place_kwargs=dict(dim=True)), crops_for(skill1="none", place_kwargs=dict(label=True))):
            observations = {"equip4": dot_only(), "bond_rank": obs(20)}
            self.assertEqual([], self.apply(crops, observations))
            self.assertEqual("equipment_empty_dot", observations["equip4"].source)

    def test_shadow_rows_only_on_request_and_never_primary(self):
        with patch.object(plus, "SHADOW_ROWS", True):
            rows = self.apply(crops_for(skill1="plus", skill2="none", place_kwargs=dict(label=True)),
                              {"equip4": obs("T2")})
        self.assertEqual(3, len(rows))
        self.assertEqual({"shadow"}, {row["status"] for row in rows})
        self.assertTrue(all("shadow" in row["source"] for row in rows))


class AdapterTests(unittest.TestCase):
    def adapter(self):
        adapter = _WeaponUnlockStudentMatcher.__new__(_WeaponUnlockStudentMatcher)
        adapter._unlock_evidence = []
        adapter._favorite_slot_fingerprint = None
        return adapter

    @staticmethod
    def equipment(adapter, crops, observations):
        try:
            with patch.object(StudentMatcherAdapter, "_resolve_equipment", lambda *a, **k: None):
                adapter._resolve_equipment(crops, observations, "kaede", {}, None, lambda *_: None)
        finally:
            close_all(crops)

    @staticmethod
    def assemble(adapter, observations):
        base = lambda self, identity, ref, values, checks, specimen, *a, **k: {
            "evidence": list(checks), "review_required": False}
        with patch.object(StudentMatcherAdapter, "_assemble_student", base):
            return adapter._assemble_student(None, "kaede", observations, [], {})

    def test_a_clash_reaches_the_candidate_as_a_review_and_the_rows_are_spent(self):
        adapter = self.adapter()
        observations = {"equip4": obs("T2")}
        self.equipment(adapter, crops_for(skill1="none"), observations)
        result = self.assemble(adapter, observations)
        self.assertEqual(["r83_skill_plus_mismatch"], [row["source"] for row in result["evidence"]])
        self.assertTrue(result["review_required"])
        self.assertEqual([], adapter._r108_rows)

    @patch.object(favorite, "DECIDES_EMPTY", True)
    def test_a_label_absent_empty_needs_no_review_and_no_fingerprint(self):
        adapter = self.adapter()
        observations = {"equip4": dot_only(), "bond_rank": obs(20)}
        self.equipment(adapter, crops_for(skill1="none", place_kwargs=dict(dim=True)), observations)
        self.assertIsNone(adapter._favorite_slot_fingerprint)
        result = self.assemble(adapter, observations)
        self.assertEqual([], [row for row in result["evidence"] if row["source"] == "favorite_tier_not_checked"])
        self.assertFalse(result["review_required"])

    def test_default_does_not_clear_the_dot_only_review(self):
        self.assertFalse(favorite.DECIDES_EMPTY)
        adapter = self.adapter()
        observations = {"equip4": dot_only(), "bond_rank": obs(20)}
        before = observations["equip4"]
        self.equipment(adapter, crops_for(skill1="none", place_kwargs=dict(dim=True)), observations)
        self.assertIs(before, observations["equip4"])
        self.assertTrue(self.assemble(adapter, observations)["review_required"])

    def test_without_r108_crops_the_dot_only_review_is_unchanged(self):
        adapter = self.adapter()
        observations = {"equip4": dot_only(), "bond_rank": obs(20)}
        self.equipment(adapter, SimpleNamespace(images={favorite.PLACE_KEY: place(dim=True)}), observations)
        result = self.assemble(adapter, observations)
        mark, = [row for row in result["evidence"] if row["source"] == "favorite_tier_not_checked"]
        self.assertEqual("uncertain", mark["status"])
        self.assertTrue(result["review_required"])

    def test_basic_crops_carry_the_two_bands_and_close_them_on_failure(self):
        adapter = self.adapter()
        adapter.weapon_recognizer = SimpleNamespace(regions={})

        def inherited(self, frame):
            frame.close()
            return SimpleNamespace(images={})

        with patch.object(StudentMatcherAdapter, "_basic_crops", inherited):
            crops = adapter._basic_crops(Image.new("RGB", (1280, 720), WHITE))
        try:
            self.assertEqual({(82, 24)}, {crops.images[key].size for key in plus.CROP_KEYS.values()})
        finally:
            close_all(crops)
        made = {key: Image.new("RGB", (82, 24)) for key in plus.REGIONS}

        def failing(self, frame):
            raise RuntimeError("panel_wrong_start")

        with patch.object(plus, "crop_bands", lambda frame: made), \
                patch.object(StudentMatcherAdapter, "_basic_crops", failing), self.assertRaises(RuntimeError):
            adapter._basic_crops(Image.new("RGB", (1280, 720)))
        for image in made.values():
            with self.assertRaises((ValueError, AttributeError)):
                image.getpixel((0, 0))


class RegistryTests(unittest.TestCase):
    def test_new_modules_are_migrated_and_free_of_threshold_literals(self):
        import test_recognition_thresholds_c4 as policy
        for path in NEW_MODULES:
            with self.subTest(path=path):
                self.assertIn(path, policy.MIGRATED)
                self.assertEqual([], [(value, detector, line) for file, value, detector, line
                                      in policy.threshold_literals(path) if (file, value, detector) not in policy.ALLOWLIST])

    def test_every_name_the_readers_use_is_registered_with_its_kind(self):
        import test_recognition_thresholds_c4 as policy
        used = set()
        for path in NEW_MODULES:
            used |= set(re.findall(r'rt\.value\("([^"]+)"\)', (policy.BACKEND / path).read_text(encoding="utf-8")))
        self.assertEqual(15, len(used))
        self.assertEqual(used, {name for name in rt.THRESHOLDS
                                if name.startswith(("student.skill_plus.", "student.favorite_label."))})
        for name in sorted(used):
            entry = rt.THRESHOLDS[name]
            with self.subTest(name=name):
                self.assertEqual(("C5", "native1280"), (entry.phase, entry.resolution))
                self.assertIn(entry.kind, {"intensity", "ratio", "pixels"})


if __name__ == "__main__":
    unittest.main()
