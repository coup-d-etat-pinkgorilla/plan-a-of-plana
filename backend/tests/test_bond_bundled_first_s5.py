"""㉕-b S5 candidate (user 0.99.0 observation, CM 12-07 20:10 freeze exception; landing waits for the user's answer).

Bond ranks 26 · 19 · 16 went unread after the user confirmed bonds: a confirmed answer sample of another digit gets
+0.08 (session +0.04) and either overturned the bundled top digit (bundled_label_conflict) or cut its margin under the
gate. On the bond field a digit the bundled templates read past the bond gates on their own
(student.relationship.bank.score / .margin) now stands, so a sample of another digit cannot overturn it. Below the gates
samples decide as before, and level, weapon and equipment numbers are unchanged.
Cells are the o0 fixture masks painted in the bond colour (bond) or as light text on a dark cell (level); both give the
same digit masks, so the field is the only difference.
"""
from pathlib import Path
import unittest
from unittest.mock import patch

from PIL import Image

from core import recognition_thresholds as rt
from core.recognition_assets import RecognitionAssetCatalog
from core.student_scan_recognizer import StudentBasicRecognizer
from core.studio_numeric_bank import StudioNumericBank, source_digit_mask

BACKEND = Path(rt.__file__).resolve().parents[1]  # the backend whose core this test reads
CATALOG = BACKEND / "assets/recognition/v1"
FIXTURE = BACKEND / "tests/fixtures/studio_numeric_o0"
ROIS = ("affectionlevel_digit1", "affectionlevel_digit2")
BOND = ((45, 70, 100), (255, 255, 255))   # ink, paper: the bond colour rule of source_digit_mask
LEVEL = ((240, 240, 240), (20, 20, 20))   # ink, paper: the light-text rule of the other fields
REAL_VALUE = rt.value


def cells(rank, colours):
    ink, paper = colours
    result = []
    for position in (1, 2):
        with Image.open(FIXTURE / f"rank{rank}-digit{position}.png") as mask:
            cell = Image.new("RGB", mask.size, paper)
            cell.paste(ink, (0, 0, *mask.size), mask)
            result.append(cell)
    return tuple(result)


def bond_gate_unreachable(name):
    """The bond score gate out of reach: the pre-S5 path, where every sample takes part."""
    return 2 if name == "student.relationship.bank.score" else REAL_VALUE(name)


class BondBundledFirstS5Tests(unittest.TestCase):
    def setUp(self):
        self.bank = StudioNumericBank.from_catalog(RecognitionAssetCatalog(CATALOG))
        self.addCleanup(self.bank.close)
        self.cells = {(rank, name): cells(rank, colours)
                      for rank in (10, 26) for name, colours in (("bond", BOND), ("level", LEVEL))}
        for group in self.cells.values():
            for cell in group:
                self.addCleanup(cell.close)

    def read(self, rank, field="relationship_rank", kind="bond"):
        return self.bank.match(self.cells[(rank, kind)], field=field, roi_names=ROIS)

    def add_wrong_zero(self, kind="user"):
        """The o1 legacy case: rank 10's second digit (a real 0) confirmed as a bond's second digit."""
        with Image.open(FIXTURE / "rank10-digit2.png") as zero:
            if kind == "user":
                self.bank.add_user_template(ROIS[1], "0", zero, sample_id="s5-zero", validated=True)
            else:
                self.bank.add_session_template(ROIS[1], "0", zero, sample_id="s5-zero")

    def clear_samples(self):
        self.bank.clear_user_templates()
        self.bank.clear_session_templates()

    def test_without_samples_the_bond_read_is_the_bundled_read(self):
        for rank in (10, 26):
            with self.subTest(rank=rank):
                now = self.read(rank)
                with patch.object(rt, "value", side_effect=bond_gate_unreachable):
                    before = self.read(rank)
                self.assertEqual(rank, now.value)
                self.assertEqual(before, now)
                self.assertEqual(before.digit_observations, now.digit_observations)
                self.assertFalse(now.used_user_sample or now.used_session_sample or now.bundled_conflict)

    def test_a_sample_of_another_digit_cannot_overturn_a_confident_bundled_bond_digit(self):
        bundled = self.read(26)
        self.assertGreaterEqual(bundled.score, rt.value("student.relationship.bank.score"))
        self.assertGreaterEqual(bundled.margin, rt.value("student.relationship.bank.margin"))
        for kind in ("user", "session"):
            with self.subTest(sample=kind):
                self.add_wrong_zero(kind)
                found = self.read(26)
                self.assertEqual(bundled, found)
                self.assertEqual(bundled.digit_observations, found.digit_observations)
                self.clear_samples()

    def test_the_same_sample_still_overturns_a_level_digit(self):
        for position in (0, 1):
            bond = source_digit_mask(self.cells[(26, "bond")][position], "relationship_rank")
            level = source_digit_mask(self.cells[(26, "level")][position], "student_level")
            self.addCleanup(bond.close)
            self.addCleanup(level.close)
            self.assertEqual((bond.size, bond.tobytes()), (level.size, level.tobytes()), position)
        self.assertEqual(26, self.read(26, field="student_level", kind="level").value)
        self.add_wrong_zero()
        found = self.read(26, field="student_level", kind="level")
        self.assertIsNone(found.value)
        self.assertTrue(found.bundled_conflict)

    def test_below_the_bond_gates_samples_decide_as_before(self):
        with patch.object(rt, "value", side_effect=bond_gate_unreachable):
            self.add_wrong_zero()
            overturned = self.read(26)
            self.assertIsNone(overturned.value)
            self.assertTrue(overturned.bundled_conflict)
            self.clear_samples()
            with Image.open(FIXTURE / "rank26-digit2.png") as six:
                self.bank.add_user_template(ROIS[1], "6", six, sample_id="s5-six", validated=True)
            helped = self.read(26)
        self.assertEqual(26, helped.value)
        self.assertTrue(helped.used_user_sample)

    def test_the_bond_reader_returns_the_bundled_value_beside_a_wrong_sample(self):
        reader = StudentBasicRecognizer(RecognitionAssetCatalog(CATALOG))
        self.addCleanup(reader.studio_numeric_bank.close)
        with Image.open(FIXTURE / "rank10-digit2.png") as zero:
            reader.studio_numeric_bank.add_user_template(ROIS[1], "0", zero, sample_id="s5-zero", validated=True)
        found = reader.read_relationship_rank(None, {2: self.cells[(26, "bond")]})
        self.assertEqual((26, "ok", "relationship_rank_studio_position_bank"), (found.value, found.status, found.source))


if __name__ == "__main__":
    unittest.main()
