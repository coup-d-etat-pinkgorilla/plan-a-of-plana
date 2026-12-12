"""M-5 (MMC r-m5 draft, CM 2026-12-10 16:00; NOT RUN): the inventory compare seg '이론상 전체 요구량', two views.

Target path backend/tests/test_theoretical_max_m5.py. Both views must be the app's own prices: calculate_goal_cost per
student from its record or the gate 25-a unowned start, and the planning.plan.shortages rows of the same MAX goals,
plus one credits row. Student ids and their metadata are the static catalog; every current record and inventory is
synthetic (no account is read).
"""
from __future__ import annotations

from copy import deepcopy
from dataclasses import asdict, replace
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from core import inventory_catalog, planning_theoretical_max as theory, student_meta
from core.plan_shortages import _materials, derive_plan_shortages
from core.planning import MAX_TARGET_EQUIP4_TIER, GrowthPlan
from core.planning_calc import calculate_goal_cost, calculate_plan_totals, unowned_start_record
from core.protocol_v1 import _GOAL_RANGES, KNOWN_METHODS, METHOD_THEORY_SHORTAGES, PlanningProtocolV1

ROOT = Path(__file__).resolve().parents[2]
SECRET = "Item_Icon_SkillBook_Ultimate"  # 비의서, the ninth normal-skill row (gate 25-d U9)
FAVOR_BOX = "Item_Icon_Favor_Selection"  # favorite item tier 2 (planning_calc._calculate_favorite_item_cost)
# Their ninth skill row is empty (1.0.1 decision, test_secret_note_u9_g25d.COLLAB).
COLLAB = ("hatsune_miku", "misaka_mikoto", "saten_ruiko", "shoukouhou_misaki")
UNKNOWN = "m5-unknown-student"
FIXED = "0" * 64  # a fixed basis fingerprint where a test does not look at it (the real one hashes every student)


def ninth(student_id: str) -> dict | None:
    rows = student_meta.mapped_skill_material_rows(student_id) or []
    return rows[8] if len(rows) == 9 else None


def released(*, favorite: bool) -> str:
    """The first released, complete, non-collab student with or without a Korean-server favorite item."""
    return next(sid for sid in sorted(student_meta.all_ids())
                if not student_meta.is_jp_only(sid) and sid not in COLLAB
                and student_meta.favorite_item_enabled(sid, server="kr") == favorite
                and not theory.missing_material_data(sid))


def jp_only() -> str:
    ids = sorted(student_meta.JP_ONLY_STUDENT_IDS)
    assert ids, "no JP-only student left: update this test"
    return ids[0]


def wire(student_id: str, **values) -> dict:
    """A synthetic current student as the screen sends it (planning-types-v1 currentStudent)."""
    record = {"student_id": student_id, "level": 50, "student_star": 3, "weapon_state": "weapon_locked",
              "weapon_star": 0, "weapon_level": 0, "ex_skill": 2, "skill1": 4, "skill2": 4, "skill3": 3,
              "equip1": "T3", "equip2": "T2", "equip3": None, "equip4": None,
              "equip1_level": 25, "equip2_level": 15, "equip3_level": 0,
              "stat_hp": 0, "stat_atk": 0, "stat_heal": 0}
    record.update(values)
    return record


def at_max(student_id: str) -> dict:
    favorite = student_meta.favorite_item_enabled(student_id, server="kr")
    return wire(student_id, level=90, student_star=5, weapon_state="weapon_equipped", weapon_star=4,
                weapon_level=60, ex_skill=5, skill1=10, skill2=10, skill3=10, equip1="T10", equip2="T10",
                equip3="T10", equip4="T2" if favorite else None, equip1_level=70, equip2_level=70,
                equip3_level=70, stat_hp=25, stat_atk=25, stat_heal=25)


def records(*wires: dict) -> dict[str, SimpleNamespace]:
    """The records protocol_v1._current_students_from_wire builds."""
    return {item["student_id"]: SimpleNamespace(**item) for item in wires}


def inventory(quantities: dict[str, str | None]) -> list[dict]:
    """InventoryEntry.to_dict() rows; the identity is item_id or key (the credits row has no item id)."""
    return [{"key": key, "quantity": quantity, "item_id": None if key == "credits" else key, "name": None,
             "index": None, "profile_id": None} for key, quantity in quantities.items()]


def view(records_by_id, entries=(), *, scope, catalog_ids=None):
    return theory.theoretical_max_shortages(records_by_id, list(entries), scope=scope, catalog_ids=catalog_ids,
                                            fingerprint=FIXED)


def by_key(result) -> dict[str, dict]:
    return {row["resource_key"]: row for row in result["rows"]}


def without_credits(result) -> list[dict]:
    return [row for row in result["rows"] if row["resource_key"] != "credits"]


def listed(student_id: str, missing: list[str]) -> dict:
    return {"student_id": student_id, "display_name": student_meta.display_name(student_id), "missing": missing}


def emptied_ninth_row(student_id: str) -> dict:
    """A copy of the student's metadata whose ninth normal-skill row is empty, as the collab students' are."""
    meta = deepcopy(student_meta.STUDENTS[student_id])
    meta["mapped_skill_material_rows"] = [*meta["mapped_skill_material_rows"][:8], {}]
    return meta


def hand_sum(records_by_id, student_ids) -> dict[str, int]:
    """What EV adds by hand: one calculate_goal_cost per student (its record, else the 25-a start) to the app MAX,
    material labels resolved to inventory rows, credits apart."""
    required = {"credits": 0}
    for sid in student_ids:
        record = records_by_id.get(sid) or unowned_start_record(sid)
        summary = calculate_goal_cost(record, theory.theoretical_max_goal(sid))
        required["credits"] += summary.credits
        for label, amount in _materials(summary).items():
            row = inventory_catalog.resolve_planning_resource(label)
            key = f"unresolved:{label}" if row is None else row.resource_key
            required[key] = required.get(key, 0) + amount
    return {key: amount for key, amount in required.items() if amount > 0}


class TheoreticalMaxGoalTests(unittest.TestCase):
    def test_max_goal_is_the_app_max(self):
        self.assertEqual(_GOAL_RANGES, theory.MAX_TARGETS)  # the wire ranges are the MAX constants
        for favorite in (True, False):
            sid = released(favorite=favorite)
            with self.subTest(student=sid):
                self.assertEqual({"student_id": sid, "favorite": True, "notes": "", **_GOAL_RANGES,
                                  "target_equip4_tier": MAX_TARGET_EQUIP4_TIER if favorite else None},
                                 asdict(theory.theoretical_max_goal(sid)))

    def test_favorite_item_only_where_the_kr_server_has_one(self):
        fav, nofav = released(favorite=True), released(favorite=False)
        box = inventory_catalog.resolve_planning_resource(FAVOR_BOX).resource_key
        self.assertEqual(4, by_key(view({}, scope=theory.SCOPE_ALL, catalog_ids=[fav]))[box]["required"])
        self.assertNotIn(box, by_key(view({}, scope=theory.SCOPE_ALL, catalog_ids=[nofav])))
        # The completeness tool's max goal (tools/, not shipped) prices the item for everyone; this view does not.
        priced = calculate_goal_cost(unowned_start_record(nofav), replace(
            theory.theoretical_max_goal(nofav), target_equip4_tier=MAX_TARGET_EQUIP4_TIER))
        self.assertTrue(priced.favorite_item_materials)


class ViewTotalsTests(unittest.TestCase):
    def test_owned_view_is_plan_shortages_of_max_goals_plus_one_credits_row(self):
        fav, nofav = released(favorite=True), released(favorite=False)
        owned = records(wire(fav), wire(nofav, level=70, ex_skill=3))
        before = {sid: dict(vars(record)) for sid, record in owned.items()}
        entries = inventory({"credits": "1000000", SECRET: "2"})
        result = view(owned, entries, scope=theory.SCOPE_OWNED)
        plan = GrowthPlan(goals=[theory.theoretical_max_goal(sid) for sid in sorted(owned)])
        expected = derive_plan_shortages(owned, plan, entries)
        self.assertEqual(expected["rows"], without_credits(result))
        self.assertEqual(expected["warnings"], result["warnings"])
        required = calculate_plan_totals(owned, plan).credits
        credits = inventory_catalog.BY_KEY["credits"]
        self.assertEqual({
            "resource_key": "credits", "item_id": None, "display_name": credits.display_name, "category": "credits",
            "required": required, "owned": 1_000_000, "shortage": max(0, required - 1_000_000),
            "affected_student_ids": sorted(owned), "resolved": True,
        }, by_key(result)["credits"])
        self.assertEqual(sorted(result["rows"], key=theory._row_order), result["rows"])
        self.assertEqual({"catalog": len(student_meta.all_ids()), "students": 2, "owned": 2, "unowned": 0,
                          "jp_only": 0, "at_max": 0}, result["counts"])
        self.assertEqual(([], []), (result["incomplete_students"], result["excluded_students"]))
        self.assertEqual(before, {sid: dict(vars(record)) for sid, record in owned.items()})  # nothing written

    def test_all_view_is_the_hand_sum_of_every_student(self):
        fav, nofav, jp = released(favorite=True), released(favorite=False), jp_only()
        catalog = [fav, nofav, jp]
        owned = records(wire(fav))
        result = view(owned, scope=theory.SCOPE_ALL, catalog_ids=catalog)
        self.assertEqual(hand_sum(owned, catalog), {row["resource_key"]: row["required"] for row in result["rows"]})
        self.assertEqual({"catalog": 3, "students": 3, "owned": 1, "unowned": 2, "jp_only": 1, "at_max": 0},
                         result["counts"])
        self.assertEqual(sorted(catalog), by_key(result)["credits"]["affected_student_ids"])
        mine = view(owned, scope=theory.SCOPE_OWNED, catalog_ids=catalog)
        self.assertEqual(hand_sum(owned, [fav]), {row["resource_key"]: row["required"] for row in mine["rows"]})
        for row in mine["rows"]:  # view 2 never needs more than view 1
            with self.subTest(resource=row["resource_key"]):
                self.assertLessEqual(row["required"], by_key(result)[row["resource_key"]]["required"])

    def test_unowned_start_is_the_25a_start(self):
        for sid in (released(favorite=True), jp_only()):
            with self.subTest(student=sid):
                missing = view({}, scope=theory.SCOPE_ALL, catalog_ids=[sid])
                explicit = view({sid: unowned_start_record(sid)}, scope=theory.SCOPE_OWNED)
                self.assertEqual(explicit["rows"], missing["rows"])
                self.assertEqual(explicit["warnings"], missing["warnings"])
                self.assertEqual((0, 1), (missing["counts"]["owned"], missing["counts"]["unowned"]))
                plan = GrowthPlan(goals=[theory.theoretical_max_goal(sid)])
                self.assertEqual(derive_plan_shortages({}, plan, [])["rows"], without_credits(missing))
                self.assertEqual(calculate_plan_totals({}, plan).credits, by_key(missing)["credits"]["required"])

    def test_owned_students_at_max_need_nothing(self):
        fav, nofav = released(favorite=True), released(favorite=False)
        owned = records(at_max(fav), at_max(nofav))
        for scope, catalog in ((theory.SCOPE_OWNED, None), (theory.SCOPE_ALL, [fav, nofav])):
            with self.subTest(scope=scope):
                result = view(owned, inventory({"credits": "0"}), scope=scope, catalog_ids=catalog)
                self.assertEqual(([], []), (result["rows"], result["warnings"]))
                self.assertEqual((2, 2, 2), (result["counts"]["students"], result["counts"]["owned"],
                                             result["counts"]["at_max"]))

    def test_jp_first_students_are_in_the_all_view_only(self):
        fav, jp = released(favorite=True), jp_only()
        owned = records(wire(fav))
        every = view(owned, scope=theory.SCOPE_ALL, catalog_ids=[fav, jp])
        mine = view(owned, scope=theory.SCOPE_OWNED)
        eleph = by_key(every)[f"Item_Icon_SecretStone_{jp}"]
        # A planning-only row (gate 25-a): owned and shortage stay unknown, never 0.
        self.assertEqual(("student_eleph", None, None, [jp], True), (
            eleph["category"], eleph["owned"], eleph["shortage"], eleph["affected_student_ids"], eleph["resolved"]))
        self.assertEqual((1, 0), (every["counts"]["jp_only"], mine["counts"]["jp_only"]))
        self.assertFalse([row["resource_key"] for row in mine["rows"] if jp in row["affected_student_ids"]])


class LeftOutStudentTests(unittest.TestCase):
    def test_collab_students_are_counted_and_listed(self):
        collab = [sid for sid in COLLAB if student_meta.get(sid) is not None and theory.missing_material_data(sid)]
        if not collab:
            self.skipTest("the collab ninth rows are filled: nothing is incomplete")
        result = view({}, scope=theory.SCOPE_ALL, catalog_ids=collab)
        self.assertEqual([listed(sid, ["skill_rows"]) for sid in sorted(collab)], result["incomplete_students"])
        self.assertEqual((len(collab), []), (result["counts"]["students"], result["excluded_students"]))
        self.assertNotIn(SECRET, by_key(result))  # their only gap: no 비의서 (at most 3 each)

    def test_an_empty_ninth_row_is_listed_and_still_counted(self):
        sid = released(favorite=True)
        whole = view({}, scope=theory.SCOPE_ALL, catalog_ids=[sid])
        with patch.dict(student_meta.STUDENTS, {sid: emptied_ninth_row(sid)}):
            gap = view({}, scope=theory.SCOPE_ALL, catalog_ids=[sid])
            done = view(records(at_max(sid)), scope=theory.SCOPE_OWNED)
        self.assertEqual([], whole["incomplete_students"])
        self.assertEqual([listed(sid, ["skill_rows"])], gap["incomplete_students"])
        self.assertEqual(1, gap["counts"]["students"])
        self.assertEqual(3, by_key(whole)[SECRET]["required"])
        self.assertNotIn(SECRET, by_key(gap))
        # At max it needs nothing, so the gap cannot shorten a total: counted, not listed.
        self.assertEqual(([], 1, []), (done["rows"], done["counts"]["at_max"], done["incomplete_students"]))

    def test_a_listed_student_always_has_a_name(self):
        sid = released(favorite=False)
        meta = emptied_ninth_row(sid)
        meta["display_name"] = ""
        with patch.dict(student_meta.STUDENTS, {sid: meta}):
            result = view({}, scope=theory.SCOPE_ALL, catalog_ids=[sid])
        self.assertEqual([{"student_id": sid, "display_name": sid, "missing": ["skill_rows"]}],
                         result["incomplete_students"])

    def test_an_owned_id_the_catalog_does_not_know_is_excluded(self):
        fav = released(favorite=True)
        known = view(records(wire(fav)), scope=theory.SCOPE_OWNED)
        for scope, catalog in ((theory.SCOPE_OWNED, None), (theory.SCOPE_ALL, [fav])):
            with self.subTest(scope=scope):
                result = view(records(wire(fav), wire(UNKNOWN)), scope=scope, catalog_ids=catalog)
                self.assertEqual([{"student_id": UNKNOWN, "display_name": UNKNOWN, "reason": "not_in_catalog"}],
                                 result["excluded_students"])
                self.assertEqual((1, 1), (result["counts"]["students"], result["counts"]["owned"]))
                self.assertEqual(known["rows"], result["rows"])

    def test_a_student_the_calculation_cannot_price_is_excluded(self):
        fav, nofav = released(favorite=True), released(favorite=False)
        real = theory.calculate_goal_cost

        def failing(record, goal, **kwargs):
            if goal.student_id == nofav:
                raise KeyError("m5 synthetic failure")
            return real(record, goal, **kwargs)

        with patch.object(theory, "calculate_goal_cost", side_effect=failing):
            result = view({}, scope=theory.SCOPE_ALL, catalog_ids=[fav, nofav])
        self.assertEqual([{"student_id": nofav, "display_name": student_meta.display_name(nofav),
                           "reason": "calculation_failed"}], result["excluded_students"])
        self.assertEqual(1, result["counts"]["students"])
        self.assertEqual(view({}, scope=theory.SCOPE_ALL, catalog_ids=[fav])["rows"], result["rows"])


class MemoAndBasisTests(unittest.TestCase):
    def setUp(self):
        self.fav = released(favorite=True)
        self.calls: list[str] = []

        def compute(records_by_id, entries, *, scope, fingerprint):
            self.calls.append(scope)
            return theory.theoretical_max_shortages(records_by_id, entries, scope=scope, catalog_ids=[self.fav],
                                                    fingerprint=fingerprint)

        self.memo = theory.TheoreticalMaxMemo(size=2, compute=compute)

    def test_the_same_request_on_the_same_basis_is_reused_and_copied(self):
        entries = inventory({"credits": "5", SECRET: "1"})
        first = self.memo(records(wire(self.fav)), entries, scope=theory.SCOPE_ALL)
        second = self.memo(records(wire(self.fav)), list(reversed(entries)), scope=theory.SCOPE_ALL)
        self.assertEqual([theory.SCOPE_ALL], self.calls)
        self.assertEqual((False, True), (first["basis"]["memo_hit"], second["basis"]["memo_hit"]))
        second["rows"].clear()  # a caller's change never reaches the kept answer
        third = self.memo(records(wire(self.fav)), entries, scope=theory.SCOPE_ALL)
        first["basis"]["memo_hit"] = True
        self.assertEqual(first, third)

    def test_other_inputs_scope_or_basis_compute_again(self):
        owned = records(wire(self.fav))
        self.memo(owned, [], scope=theory.SCOPE_ALL)
        self.memo(records(wire(self.fav, level=60)), [], scope=theory.SCOPE_ALL)
        self.memo(owned, [], scope=theory.SCOPE_OWNED)
        self.assertEqual(3, len(self.calls))
        self.memo(owned, [], scope=theory.SCOPE_ALL)  # pushed out: two answers are kept
        self.assertEqual(4, len(self.calls))
        with patch.object(theory, "basis_fingerprint", return_value="f" * 64):  # a reloaded basis
            answer = self.memo(owned, [], scope=theory.SCOPE_ALL)
        self.assertEqual((5, "f" * 64, False), (len(self.calls), answer["basis"]["fingerprint"],
                                                answer["basis"]["memo_hit"]))
        with self.assertRaises(ValueError):
            self.memo(owned, [], scope="everyone")

    def test_fingerprint_is_stable_and_follows_the_basis_in_memory(self):
        first = theory.basis_fingerprint()
        self.assertRegex(first, r"^[0-9a-f]{64}$")
        self.assertEqual(first, theory.basis_fingerprint())
        meta = deepcopy(student_meta.STUDENTS[self.fav])
        meta["growth_material_main"] = "m5 synthetic"
        with patch.dict(student_meta.STUDENTS, {self.fav: meta}):
            self.assertNotEqual(first, theory.basis_fingerprint())
        if student_meta.JP_ONLY_STUDENT_IDS:
            with patch.object(student_meta, "JP_ONLY_STUDENT_IDS", frozenset()):
                self.assertNotEqual(first, theory.basis_fingerprint())
        with patch.object(theory.planning_calc, "_load_reference_tables", return_value={}):
            self.assertNotEqual(first, theory.basis_fingerprint())
        self.assertEqual(first, theory.basis_fingerprint())

    def test_inputs_digest_ignores_order_and_follows_values(self):
        nofav = released(favorite=False)
        entries = inventory({"credits": "1", SECRET: "2"})
        digest = theory.inputs_digest(records(wire(self.fav), wire(nofav)), entries)
        self.assertEqual(digest, theory.inputs_digest(records(wire(nofav), wire(self.fav)), list(reversed(entries))))
        self.assertNotEqual(digest, theory.inputs_digest(records(wire(self.fav), wire(nofav, level=51)), entries))
        self.assertNotEqual(digest, theory.inputs_digest(records(wire(self.fav), wire(nofav)),
                                                         inventory({"credits": "2", SECRET: "2"})))


class TheoryProtocolTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.schemas = {path.name: json.loads(path.read_text(encoding="utf-8"))
                       for path in (ROOT / "contracts").glob("*.schema.json")}
        registry = Registry().with_resources([(schema["$id"], Resource.from_contents(schema))
                                              for schema in cls.schemas.values()])
        cls.protocol = Draft202012Validator(cls.schemas["planning-protocol-v1.schema.json"], registry=registry)
        cls.errors = Draft202012Validator(cls.schemas["protocol-error-v1.schema.json"], registry=registry)
        cls.fav, cls.nofav = released(favorite=True), released(favorite=False)

    def handler(self, **kwargs) -> PlanningProtocolV1:
        catalog = [self.fav, self.nofav, jp_only()]

        def compute(records_by_id, entries, *, scope, fingerprint):
            return theory.theoretical_max_shortages(records_by_id, entries, scope=scope, catalog_ids=catalog,
                                                    fingerprint=fingerprint)

        return PlanningProtocolV1(theory_deriver=theory.TheoreticalMaxMemo(compute=compute), **kwargs)

    @staticmethod
    def request(payload: dict, request_id: str = "theory") -> dict:
        return {"protocol": 1, "id": request_id, "type": "request", "method": METHOD_THEORY_SHORTAGES,
                "payload": payload}

    def payload(self, **changes) -> dict:
        payload = {"scope": "all_students", "current_students": [wire(self.fav)],
                   "inventory": {"version": 1, "entries": [{"key": "credits", "quantity": "1000"},
                                                           {"key": SECRET, "item_id": SECRET, "quantity": "2"}]}}
        payload.update(changes)
        return payload

    def test_both_scopes_answer_by_the_contract(self):
        self.assertIn(METHOD_THEORY_SHORTAGES, KNOWN_METHODS)
        handler = self.handler()
        for scope, students in (("all_students", 3), ("owned_students", 1)):
            with self.subTest(scope=scope):
                request = self.request(self.payload(scope=scope), scope)
                self.protocol.validate(request)
                response = handler.handle(request)
                self.protocol.validate(response)
                self.assertEqual((scope, "response", METHOD_THEORY_SHORTAGES),
                                 (response["id"], response["type"], response["method"]))
                payload = response["payload"]
                self.assertEqual((scope, students), (payload["scope"], payload["counts"]["students"]))
                credits = by_key(payload)["credits"]
                self.assertEqual((1000, max(0, credits["required"] - 1000)), (credits["owned"], credits["shortage"]))
                self.assertEqual(2, by_key(payload)[SECRET]["owned"])
        not_unknown = (self.schemas["protocol-error-v1.schema.json"]["$defs"]["unknownMethod"]["allOf"][1]
                       ["properties"]["method"]["not"]["enum"])
        self.assertIn(METHOD_THEORY_SHORTAGES, not_unknown)

    def test_the_same_request_is_answered_from_the_memo(self):
        handler = self.handler()
        first = handler.handle(self.request(self.payload(), "first"))["payload"]
        second = handler.handle(self.request(self.payload(), "second"))["payload"]
        self.assertEqual((False, True), (first["basis"]["memo_hit"], second["basis"]["memo_hit"]))
        second["basis"]["memo_hit"] = False
        self.assertEqual(first, second)

    def test_bad_requests_answer_invalid_payload(self):
        cases = {
            "scope": self.payload(scope="every_student"),
            "scope-type": self.payload(scope=["all_students"]),
            "plan": {**self.payload(), "plan": {"version": 1, "goals": []}},
            "no-inventory": {key: value for key, value in self.payload().items() if key != "inventory"},
            "bond": self.payload(current_students=[{**wire(self.fav), "bond_rank": 20}]),
            "quantity": self.payload(inventory={"version": 1, "entries": [{"key": "credits", "quantity": "-1"}]}),
            "duplicate": self.payload(inventory={"version": 1, "entries": [
                {"key": SECRET, "quantity": "1"}, {"key": "other", "item_id": SECRET, "quantity": "2"}]}),
        }
        handler = self.handler()
        for name, payload in cases.items():
            with self.subTest(case=name):
                response = handler.handle(self.request(payload, name))
                self.assertEqual("invalid_payload", response["payload"]["error"]["code"])
                self.protocol.validate(response)
                self.errors.validate(response)

    def test_a_failing_calculation_is_a_structured_error(self):
        diagnostics: list[str] = []

        def boom(_records, _entries, *, scope):
            raise RuntimeError("theory boom")

        def refused(_records, _entries, *, scope):
            raise ValueError("inventory entries must have unique canonical identity")

        failed = PlanningProtocolV1(theory_deriver=boom, diagnostic=diagnostics.append).handle(
            self.request(self.payload(), "failed"))
        invalid = PlanningProtocolV1(theory_deriver=refused).handle(self.request(self.payload(), "invalid"))
        self.assertEqual(("shortage_calculation_failed", "invalid_payload"),
                         (failed["payload"]["error"]["code"], invalid["payload"]["error"]["code"]))
        self.assertIn("theory boom", diagnostics[0])
        for response in (failed, invalid):
            self.protocol.validate(response)
            self.errors.validate(response)

    def test_every_catalog_student_through_the_default_protocol(self):
        """View 1 with nothing owned, as the app would ask it on an empty account (full catalog, real memo)."""
        response = PlanningProtocolV1().handle(self.request(
            {"scope": "all_students", "current_students": [], "inventory": {"version": 1, "entries": []}}, "all"))
        self.protocol.validate(response)
        payload = response["payload"]
        ids = sorted(student_meta.all_ids())
        counts = payload["counts"]
        self.assertEqual([], payload["excluded_students"])
        self.assertEqual((len(ids), len(ids), 0, len(ids), len(student_meta.JP_ONLY_STUDENT_IDS & set(ids)), 0),
                         (counts["catalog"], counts["students"], counts["owned"], counts["unowned"],
                          counts["jp_only"], counts["at_max"]))
        # 비의서: three skills 9 -> 10, one note each, for every student whose ninth row has it (3 x 277 = 831 on ㉗).
        with_note = [sid for sid in ids if ninth(sid)]
        secret = by_key(payload)[SECRET]
        self.assertEqual((3 * len(with_note), with_note), (secret["required"], secret["affected_student_ids"]))
        self.assertFalse(set(COLLAB) & set(secret["affected_student_ids"]))
        # The incomplete list is the empty ninth rows (the four collab students on ㉗), each still counted.
        self.assertEqual({sid: ["skill_rows"] for sid in ids if ninth(sid) == {}},
                         {row["student_id"]: row["missing"] for row in payload["incomplete_students"]})
        plan = GrowthPlan(goals=[theory.theoretical_max_goal(sid) for sid in ids])
        self.assertEqual(derive_plan_shortages({}, plan, [])["rows"], without_credits(payload))
        credits = by_key(payload)["credits"]
        self.assertEqual((calculate_plan_totals({}, plan).credits, ids, None),
                         (credits["required"], credits["affected_student_ids"], credits["owned"]))


if __name__ == "__main__":
    unittest.main()
