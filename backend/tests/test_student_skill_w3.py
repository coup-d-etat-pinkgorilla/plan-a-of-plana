"""W3 (MMC 12-10, CM 12:00 A7): a certain star 1 or 2 accepts a locked passive/sub skill without the skill panel.

The basic sheet has no locked tile, so a locked skill2/skill3 reads there as a confirmed Lv.1. When that lock check is
the only reason to open the skill panel, resolve() writes the star gate (menu=not_opened) and opens nothing; when
another field opens the panel anyway, the panel still reads the locked tile. Reuses the Menu/obs helpers of
test_student_skill_f6 (tests/ on sys.path, as `unittest discover -s tests` runs it).
"""
from pathlib import Path
from threading import Event
import unittest
from unittest.mock import patch

from PIL import Image

from core.recognition_assets import RecognitionAssetCatalog
from core.student_scan_recognizer import Observation, StudentBasicRecognizer
from core.student_skill_recognizer import SKILL_REGIONS, SKILL_UNLOCKS, StudentSkillRecognizer
from test_student_skill_f6 import Menu, obs

# Star sources that resolve() accepts for a lock check (student_skill_recognizer.py, the lock_checks condition).
# basic_student_star_slots is accepted too but has no producer at HEAD.
CERTAIN_STAR_SOURCES = ("basic_star_color", "star_tab_template")
NOT_OPENED = "student_star={star};unlock={unlock};basic_level=1;menu=not_opened"


def star(value, source="basic_star_color", status="ok", confidence=0.9):
    return Observation(value, confidence, status, source, f"fixture star {value}")


def basic(value):
    # Shape of a confirmed BasicSkillSheet.read result.
    return Observation(value, 1, "ok", "basic_skill_combined",
                       f"group=normal;label={value};margin=0.080000;number=confirmed")


def unreadable():
    return Observation(None, 0, "uncertain", "basic_skill_combined", "group=normal;label=1;number=uncertain")


def panel_locked(field):
    # Shape of SkillMenuNumbers.read(include_lock=True) on a locked tile.
    return Observation("locked", 1, "ok", "skill_menu_template", f"field={field};label=locked;bank=generated")


class _W3Case(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = RecognitionAssetCatalog()

    def setUp(self):
        self.reader = StudentSkillRecognizer(self.catalog)
        self.addCleanup(self.reader.close)

    @staticmethod
    def observations(star_value, source="basic_star_color", **fields):
        values = {"student_star": star(star_value, source), "ex_skill": basic(3), "skill1": basic(4),
                  "skill2": basic(1), "skill3": basic(1)}
        values.update(fields)
        return values

    def resolve_without_panel(self, observations):
        menu = Menu()
        with patch.object(self.reader, "recognize_menu", side_effect=AssertionError("skill panel read")):
            result = self.reader.resolve(observations, menu, {}, Event())
        self.assertEqual((0, 0), (menu.opens, menu.closes))
        return result


class SkillW3Tests(_W3Case):
    def test_basic_sheet_has_no_locked_tile_and_reads_lv1_as_a_confirmed_one(self):
        # Precondition of every lock check: the basic sheet can only answer 1..9 or MAX,
        # and a clean Lv.1 tile is a confirmed basic_skill_combined 1.
        normal = [a for a in self.catalog.assets("student", "student-basic-skill-template")
                  if "/normal/" in a.path]
        names = {Path(a.path).stem for a in normal}
        self.assertNotIn("locked", names)
        self.assertTrue({*map(str, range(1, 10)), "max"}.issubset(names))
        reader = StudentBasicRecognizer(self.catalog)
        reference, = [a for a in normal if Path(a.path).name == "1.png"]
        with Image.open(self.catalog.resolve(reference.path)) as original:
            for size in ((44, 25), (66, 38), (88, 50)):
                with self.subTest(size=size), original.resize(size, Image.Resampling.LANCZOS) as tile:
                    got = reader.read_skill(tile, is_ex=False)
                    self.assertEqual((1, "ok", "basic_skill_combined"), (got.value, got.status, got.source))
                    self.assertIn("number=confirmed", got.note)

    def test_certain_star_one_or_two_skips_locked_fields_without_the_panel(self):
        for source in CERTAIN_STAR_SOURCES:
            for star_value, locked in ((1, ("skill2", "skill3")), (2, ("skill3",))):
                with self.subTest(source=source, star=star_value):
                    result = self.resolve_without_panel(self.observations(star_value, source))
                    self.assertNotIn("skill_panel", result)
                    for field in locked:
                        got = result[field]
                        self.assertEqual((None, "skipped", "skill_star_gate"),
                                         (got.value, got.status, got.source))
                        self.assertEqual(NOT_OPENED.format(star=star_value, unlock=SKILL_UNLOCKS[field]),
                                         got.note)
                        self.assertEqual(0.9, got.confidence)
                    for field in set(SKILL_REGIONS) - set(locked):
                        self.assertEqual((True, "basic_skill_combined"),
                                         (result[field].confirmed, result[field].source))

    def test_lock_check_still_reads_the_panel_when_another_field_opens_it(self):
        observations = self.observations(1, skill1=unreadable())
        menu = Menu()
        answer = {"skill1": obs(6), "skill2": panel_locked("skill2"), "skill3": panel_locked("skill3")}
        with patch.object(self.reader, "recognize_menu", return_value=answer) as read:
            result = self.reader.resolve(observations, menu, {}, Event())
        self.assertEqual((1, 1), (menu.opens, menu.closes))
        self.assertEqual(("skill1", "skill2", "skill3"), read.call_args.args[1])
        self.assertEqual({"skill2", "skill3"}, set(read.call_args.kwargs["lock_checks"]))
        self.assertEqual(6, result["skill1"].value)
        for field in ("skill2", "skill3"):
            self.assertEqual(("skipped", "skill_star_gate"), (result[field].status, result[field].source))
            self.assertTrue(result[field].note.endswith(";menu=locked"))
        self.assertNotIn("skill_panel", result)

    def test_a_panel_number_keeps_the_conflict_for_review(self):
        observations = self.observations(1, skill1=unreadable())
        answer = {"skill1": obs(6), "skill2": obs(1), "skill3": panel_locked("skill3")}
        with patch.object(self.reader, "recognize_menu", return_value=answer):
            result = self.reader.resolve(observations, Menu(), {}, Event())
        self.assertEqual((1, "uncertain", "panel_value_conflict"),
                         (result["skill2"].value, result["skill2"].status, result["skill2"].source))
        self.assertEqual("skipped", result["skill3"].status)

    def test_only_a_certain_star_and_a_confirmed_basic_one_skip_the_panel(self):
        # skill3 is unreadable here (the star-only skip that exists already), so skill2 alone is checked.
        # Every case keeps today's sticky conflict and never opens the panel.
        cases = {
            "star source not certain": self.observations(1, "fixture", skill3=unreadable()),
            "star inferred": self.observations(1, skill3=unreadable(), student_star=star(1, status="inferred")),
            "basic value two": self.observations(1, skill2=basic(2), skill3=unreadable()),
            "value from another reader": self.observations(
                1, skill2=Observation(1, 1, "ok", "skill_menu_template", ""), skill3=unreadable()),
        }
        for name, observations in cases.items():
            with self.subTest(name):
                result = self.resolve_without_panel(observations)
                self.assertEqual(("uncertain", "panel_value_conflict"),
                                 (result["skill2"].status, result["skill2"].source))
                self.assertEqual(("skipped", "skill_star_gate"),
                                 (result["skill3"].status, result["skill3"].source))

    def test_without_a_panel_port_the_conflict_is_kept(self):
        result = self.reader.resolve(self.observations(1), None, {}, Event())
        for field in ("skill2", "skill3"):
            self.assertEqual((1, "uncertain", "panel_value_conflict"),
                             (result[field].value, result[field].status, result[field].source))

    def test_star_three_keeps_a_basic_lv1_sub_skill(self):
        result = self.resolve_without_panel(self.observations(3))
        for field in ("skill2", "skill3"):
            self.assertEqual((1, "ok", "basic_skill_combined"),
                             (result[field].value, result[field].status, result[field].source))


if __name__ == "__main__":
    unittest.main()
