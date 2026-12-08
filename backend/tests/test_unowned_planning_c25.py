"""㉕ (12-07): unowned students are priced from the unowned start values, the eleph of a JP-only student resolves
for planning only, and a display-recipe row wins over the JP portrait pack for the same key."""
from __future__ import annotations

from dataclasses import asdict
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from core import inventory_catalog, jp_portrait_supplement as jp, student_meta
from core.plan_shortages import derive_plan_shortages
from core.planning import GrowthPlan, StudentGoal
from core.planning_calc import calculate_plan_totals, planning_record, unowned_start_record
from core.planning_document import calculate_document_projection, planning_document_from_wire
from core.repository_dto import InventorySnapshot
from core.ui_art_generation import DisplayArt, PNG_SIGNATURE

UNKNOWN = "c25-unknown-student"
EMPTY = InventorySnapshot.from_dict({"version": 1, "entries": []})
V1_TARGETS = {
    "level": 40, "bond_rank": 1, "student_star": 5, "weapon_level": 0, "weapon_star": 0, "ex_skill": 3,
    "skill1": 4, "skill2": 4, "skill3": 4, "equip1_tier": 2, "equip2_tier": 0, "equip3_tier": 0,
    "equip1_level": 20, "equip2_level": 0, "equip3_level": 0, "equip4_tier": 0,
    "stat_hp": 0, "stat_atk": 0, "stat_heal": 0,
}
V2_TARGETS = {**dict.fromkeys(V1_TARGETS), "level": 40, "student_star": 5, "skill1": 4}


def jp_only_student() -> str:
    ids = sorted(student_meta.JP_ONLY_STUDENT_IDS)
    assert ids, "no JP-only student left: update this test"
    return ids[0]


def released_student() -> str:
    return next(sid for sid in sorted(student_meta.all_ids()) if not student_meta.is_jp_only(sid))


def document(version: int, student_ids: list[str], targets: dict):
    stages = [{"stage_id": f"s-{index}", "student_id": sid, "name": f"Step {index}", "targets": dict(targets)}
              for index, sid in enumerate(student_ids)]
    wire = {"version": version, "document_id": f"c25-v{version}", "name": "c25", "kind": "plan",
            "phases": [{"phase_id": "p", "name": "Phase", "stages": stages}]}
    if version == 2:
        wire["goal_metadata"] = {sid: {"favorite": False, "notes": ""} for sid in dict.fromkeys(student_ids)}
    return planning_document_from_wire(wire)


class UnownedStartValuesTests(unittest.TestCase):
    def test_start_record_is_the_screen_unowned_current(self):
        for sid in (jp_only_student(), released_student()):
            with self.subTest(student=sid):
                rarity = student_meta.rarity(sid)
                digits = re.search(r"[0-9]+", rarity) if isinstance(rarity, str) else None
                star = min(5, max(1, int(digits.group()))) if digits else 1
                self.assertEqual(vars(unowned_start_record(sid)), {
                    "student_id": sid, "level": 1, "student_star": star,
                    "weapon_state": "weapon_locked", "weapon_star": 0, "weapon_level": 0,
                    "ex_skill": 1, "skill1": 1, "skill2": 1, "skill3": 1,
                    "equip1": None, "equip2": None, "equip3": None, "equip4": None,
                    "equip1_level": 0, "equip2_level": 0, "equip3_level": 0,
                    "stat_hp": 0, "stat_atk": 0, "stat_heal": 0, "bond_rank": 1,
                })
        self.assertIsNone(unowned_start_record(UNKNOWN))

    def test_planning_record_prefers_the_current_state(self):
        sid, current = released_student(), object()
        self.assertIs(current, planning_record({sid: current}, sid))
        self.assertEqual(vars(unowned_start_record(sid)), vars(planning_record({}, sid)))
        self.assertIsNone(planning_record({}, UNKNOWN))

    def test_document_projection_prices_an_unowned_student_from_the_start_values(self):
        for version, targets in ((1, V1_TARGETS), (2, V2_TARGETS)):
            for sid in (jp_only_student(), released_student()):
                with self.subTest(version=version, student=sid):
                    doc = document(version, [sid, sid], targets)
                    missing = calculate_document_projection({}, doc, EMPTY)
                    explicit = calculate_document_projection({sid: unowned_start_record(sid)}, doc, EMPTY)
                    self.assertEqual(explicit, missing)
                    self.assertGreater(missing["stage_results"][0]["cost"]["credits"], 0)
                    # The second stage has the same targets: it continues from the first stage's projected record.
                    self.assertEqual(0, missing["stage_results"][1]["cost"]["credits"])
                    self.assertFalse([w for w in missing["warnings"] if "현재 상태가 없는" in w])

    def test_unknown_student_is_still_left_out(self):
        projection = calculate_document_projection({}, document(1, [UNKNOWN], V1_TARGETS), EMPTY)
        self.assertEqual([f"현재 상태가 없는 학생 단계 제외: {UNKNOWN}/s-0", "Current student state is missing."],
                         projection["warnings"])
        self.assertEqual(["Current student state is missing."], projection["stage_results"][0]["cost"]["warnings"])
        self.assertEqual(0, projection["overall"]["cost"]["credits"])
        plan = GrowthPlan(version=1, goals=[StudentGoal(student_id=UNKNOWN, target_level=40)])
        self.assertEqual(0, calculate_plan_totals({}, plan).credits)
        self.assertEqual([], derive_plan_shortages({}, plan, [])["rows"])

    def test_plan_totals_and_shortages_count_an_unowned_student(self):
        sid = jp_only_student()
        plan = GrowthPlan(version=1, goals=[StudentGoal(student_id=sid, target_level=40, target_star=5)])
        missing = calculate_plan_totals({}, plan)
        self.assertEqual(asdict(calculate_plan_totals({sid: unowned_start_record(sid)}, plan)), asdict(missing))
        self.assertGreater(missing.credits, 0)
        rows = {row["resource_key"]: row for row in derive_plan_shortages({}, plan, [])["rows"]}
        eleph = rows[f"Item_Icon_SecretStone_{sid}"]
        self.assertEqual((True, "student_eleph", None, None, [sid]), (
            eleph["resolved"], eleph["category"], eleph["owned"], eleph["shortage"], eleph["affected_student_ids"]))
        self.assertFalse([key for key in rows if key.startswith("unresolved:Item_Icon_SecretStone_")])


class JpOnlyElephPlanningRowTests(unittest.TestCase):
    def test_jp_only_eleph_resolves_for_planning_only(self):
        sid = jp_only_student()
        key = f"Item_Icon_SecretStone_{sid}"
        name = f"{student_meta.display_name(sid)}의 엘레프"
        row = inventory_catalog.resolve_planning_resource(key)
        self.assertEqual((key, key, name, "student_eleph", "student_elephs"),
                         (row.resource_key, row.item_id, row.display_name, row.category, row.profile_id))
        self.assertIs(row, inventory_catalog.resolve_planning_resource(name))
        self.assertNotIn(key, inventory_catalog.BY_KEY)
        self.assertNotIn(key, inventory_catalog.planning_aliases())
        self.assertNotIn(key, {item["resource_key"] for item in inventory_catalog.catalog_payload()})

    def test_every_eleph_has_exactly_one_home(self):
        state = inventory_catalog._catalog_state()
        for sid in student_meta.all_ids():
            key = f"Item_Icon_SecretStone_{sid}"
            with self.subTest(student=sid):
                if student_meta.is_jp_only(sid):
                    self.assertIn(key, state.planning_only)
                    self.assertNotIn(key, state.by_key)
                else:
                    self.assertNotIn(key, state.planning_only)
        catalog = [row.to_dict() for row in state.catalog]
        self.assertEqual(inventory_catalog._catalog_revision(catalog), inventory_catalog.CATALOG_REVISION)

    def test_projection_eleph_row_of_a_jp_only_student(self):
        sid = jp_only_student()
        projection = calculate_document_projection({}, document(1, [sid], V1_TARGETS), EMPTY)
        rows = {row["resource_key"]: row for row in projection["overall"]["resources"]}
        eleph = rows[f"Item_Icon_SecretStone_{sid}"]
        self.assertEqual(("student_eleph", f"{student_meta.display_name(sid)}의 엘레프", None, None),
                         (eleph["category"], eleph["display_name"], eleph["owned"], eleph["shortage"]))
        stage = {row["resource_key"]: row for row in projection["stage_results"][0]["resources"]}
        self.assertIsNone(stage[f"Item_Icon_SecretStone_{sid}"]["owned_at_entry"])
        self.assertGreater(eleph["required"], 0)
        self.assertFalse([key for key in rows if key.startswith("unresolved:Item_Icon_SecretStone_")])


class RecipeOverPackTests(unittest.TestCase):
    def test_recipe_row_wins_over_the_pack_for_the_same_key(self):
        first_cid, first_sid = sorted(jp.STUDENTS.items())[0]
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            recipe = root / "recipe.json"
            entries = {"assets/student_portraits/test.png": "uis/test",
                       f"assets/student_portraits/{first_sid}.png": "uis/recipe-first"}
            recipe.write_text(json.dumps({"version": 1, "entries": entries}))
            archive = BytesIO()
            with ZipFile(archive, "w") as z:
                for cid in jp.STUDENTS:
                    z.writestr(f"portraits/{cid}.png", PNG_SIGNATURE + str(cid).encode())
            data = archive.getvalue()

            def render(_game, _cache, addresses, _checkpoint):
                self.assertEqual(["uis/test", "uis/recipe-first"], list(addresses))
                for address in addresses:
                    yield address, PNG_SIGNATURE + address.encode(), None

            art = DisplayArt(root, recipe, render)
            game = dict(path="sample", valid=True, catalog_sha256="a" * 64, bundle_revision="1")
            (root / jp.PACK).parent.mkdir(parents=True)
            (root / jp.PACK).write_bytes(data)
            with patch.object(jp, "SIZE", len(data)), patch.object(jp, "SHA256", sha256(data).hexdigest()):
                result = art.prepare(game, None, lambda *_: None, lambda: False, lambda: game)
                self.assertEqual((2 + len(jp.STUDENTS) - 1, 0), (result["available"], result["failed"]))
                folder = root / "ui-assets/v1" / result["generation_sha256"] / "assets/student_portraits"
                self.assertEqual(PNG_SIGNATURE + b"uis/recipe-first", (folder / f"{first_sid}.png").read_bytes())
                for cid, sid in jp.STUDENTS.items():
                    if sid != first_sid:
                        self.assertEqual(PNG_SIGNATURE + str(cid).encode(), (folder / f"{sid}.png").read_bytes())
                self.assertEqual("ready", art.status(game)["state"])

    def test_pack_adds_nothing_when_the_recipe_has_every_pack_key(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            recipe = root / "recipe.json"
            # Different case in the recipe still counts as the same key (one file on Windows).
            entries = {f"assets/student_portraits/{sid.upper()}.png": f"uis/{sid}" for sid in jp.STUDENTS.values()}
            raw = json.dumps({"version": 1, "entries": entries}).encode()
            recipe.write_bytes(raw)
            archive = BytesIO()
            with ZipFile(archive, "w") as z:
                for cid in jp.STUDENTS:
                    z.writestr(f"portraits/{cid}.png", PNG_SIGNATURE + str(cid).encode())
            data = archive.getvalue()
            (root / jp.PACK).parent.mkdir(parents=True)
            (root / jp.PACK).write_bytes(data)
            with patch.object(jp, "SIZE", len(data)), patch.object(jp, "SHA256", sha256(data).hexdigest()):
                rules, fingerprint = DisplayArt(root, recipe).rules()
            self.assertEqual(entries, rules)
            self.assertEqual(sha256(raw).hexdigest(), fingerprint)


if __name__ == "__main__":
    unittest.main()
