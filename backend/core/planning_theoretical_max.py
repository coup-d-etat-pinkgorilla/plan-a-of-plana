"""M-5 (MMC r-m5 draft, CM 2026-12-10 16:00): the theoretical totals behind the inventory compare seg that FD-097
kept closed ('이론상 전체 요구량'). Two views, both priced by the app's own calculation; nothing new is priced here.

  all_students    every catalog student, JP-first students included. A student in current_students starts from
                  that record, every other one from the gate 25-a unowned start (planning_calc.planning_record ->
                  unowned_start_record), the path the plan totals, the shortages and the document projection use.
  owned_students  the students in current_students only, from their records.

Max is the app's MAX (core/planning.py MAX_TARGET_*; protocol_v1._GOAL_RANGES holds the same numbers, and so does
the frontend planElementTargetMaximums, bond aside): level 90, star 5, unique weapon star 4 and level 60, EX 5, the
three other skills 10, equipment 1-3 tier 10 and level 70, potential (ability release) HP/ATK/HEAL 25, and the
favorite item tier 2 only for a student who has one on the Korean server (the catalog's has_favorite_item; the
growth calculator and the plan MAX set it to 0 without one). Bond is not priced: calculate_goal_cost has no bond and
student_bond gives alternative gift and petting plans, not one amount. Recruiting is priced nowhere in the app.

Rows are plan_shortages.derive_plan_shortages over the max goals (the '계획 요구량' rows, unchanged) plus one credits
row, the way planning_document._resource_requirements lists credits. A student who still needs growth but whose
material rows are incomplete is counted and listed (incomplete_students: its total may be short); a student the
calculation cannot price, or an owned id the catalog does not know, is left out and listed (excluded_students).
Nothing is written: no goal, no plan, no file.

Stale numbers (log 37691-37693): nothing here is cached at import or in a keyless lru_cache. TheoreticalMaxMemo keeps
at most MEMO_SIZE answers per protocol object, keyed by the scope, the request inputs and basis_fingerprint(), which is
computed from the data in memory at every request, so a reloaded catalog or reference table never meets a kept answer.
"""
from __future__ import annotations

from collections import OrderedDict
from copy import deepcopy
import hashlib
import json
from typing import Any, Callable

from core import inventory_catalog, planning_calc, student_meta
from core.plan_shortages import _materials, derive_plan_shortages
from core.planning import (
    MAX_TARGET_EQUIP4_TIER, MAX_TARGET_EQUIP_LEVEL, MAX_TARGET_EQUIP_TIER, MAX_TARGET_EX_SKILL, MAX_TARGET_LEVEL,
    MAX_TARGET_SKILL, MAX_TARGET_STAR, MAX_TARGET_STAT, MAX_TARGET_WEAPON_LEVEL, MAX_TARGET_WEAPON_STAR, GrowthPlan,
    StudentGoal,
)
from core.planning_calc import PlanCostSummary, calculate_goal_cost, planning_record

SCOPE_ALL = "all_students"
SCOPE_OWNED = "owned_students"
THEORY_SCOPES = (SCOPE_ALL, SCOPE_OWNED)
# Part of the fingerprint: raise it when the meaning of the totals changes (targets, counted students, row form).
BASIS_VERSION = 1
MEMO_SIZE = 4
CREDITS_KEY = "credits"
# Check names of tools/student_completeness.CHECKS, limited to the data a price reads.
MISSING_CODES = ("skill_ex_rows", "skill_rows", "growth_materials", "plan_warnings", "plan_unresolved")
EXCLUDED_REASONS = ("not_in_catalog", "calculation_failed")

# core/planning.py MAX_TARGET_*. target_equip4_tier applies only to a student with a favorite item.
MAX_TARGETS: dict[str, int] = {
    "target_level": MAX_TARGET_LEVEL,
    "target_star": MAX_TARGET_STAR,
    "target_weapon_level": MAX_TARGET_WEAPON_LEVEL,
    "target_weapon_star": MAX_TARGET_WEAPON_STAR,
    "target_ex_skill": MAX_TARGET_EX_SKILL,
    "target_skill1": MAX_TARGET_SKILL,
    "target_skill2": MAX_TARGET_SKILL,
    "target_skill3": MAX_TARGET_SKILL,
    "target_equip1_tier": MAX_TARGET_EQUIP_TIER,
    "target_equip2_tier": MAX_TARGET_EQUIP_TIER,
    "target_equip3_tier": MAX_TARGET_EQUIP_TIER,
    "target_equip1_level": MAX_TARGET_EQUIP_LEVEL,
    "target_equip2_level": MAX_TARGET_EQUIP_LEVEL,
    "target_equip3_level": MAX_TARGET_EQUIP_LEVEL,
    "target_equip4_tier": MAX_TARGET_EQUIP4_TIER,
    "target_stat_hp": MAX_TARGET_STAT,
    "target_stat_atk": MAX_TARGET_STAT,
    "target_stat_heal": MAX_TARGET_STAT,
}


def _row_order(row: dict[str, Any]) -> tuple[str, str, str]:
    # The order plan_shortages.derive_plan_shortages gives its rows (its last sort).
    return str(row["category"]), str(row["display_name"]).casefold(), str(row["resource_key"])


def theoretical_max_goal(student_id: str) -> StudentGoal:
    """The app's MAX goal of one student; the favorite item only where the Korean server has one."""
    targets: dict[str, int | None] = dict(MAX_TARGETS)
    if not student_meta.favorite_item_enabled(student_id, server="kr"):
        targets["target_equip4_tier"] = None
    return StudentGoal(student_id=student_id, **targets)


def missing_material_data(student_id: str) -> list[str]:
    """Material data a price reads (planning_calc: the mapped skill rows and growth_material_main only) that the
    student lacks: EX rows (4), normal skill rows (8 + the secret-note row), the main growth material. Same names and
    mapped-row counts as tools/student_completeness, which also reads raw rows, the sub material and display data."""
    missing: list[str] = []
    ex_rows = student_meta.mapped_skill_ex_material_rows(student_id)
    if len(ex_rows) != 4 or not all(ex_rows):
        missing.append("skill_ex_rows")
    rows = student_meta.mapped_skill_material_rows(student_id)
    if len(rows) != 9 or not all(rows):
        missing.append("skill_rows")
    if not student_meta.growth_material_main(student_id):
        missing.append("growth_materials")
    return missing


def _listed(student_id: str, **extra: Any) -> dict[str, Any]:
    # The contract wants a non-empty name: the catalog answer's fallback (protocol_v1._student_catalog).
    return {"student_id": student_id, "display_name": student_meta.display_name(student_id) or student_id, **extra}


def _owned_quantity(inventory_entries: list[dict[str, Any]], resource_key: str) -> int | None:
    # The identity and quantity rule of plan_shortages.derive_plan_shortages, which has already refused a duplicate
    # identity or a non-canonical quantity in these entries before this runs.
    for entry in inventory_entries:
        if str(entry.get("item_id") or entry.get("key") or "").strip() == resource_key:
            quantity = entry.get("quantity")
            return None if quantity is None else int(quantity)
    return None


def _json_default(value: object) -> object:
    if isinstance(value, (set, frozenset)):
        return sorted(value, key=str)
    return str(value)


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), default=_json_default,
    ).encode("utf-8")


def basis_fingerprint() -> str:
    """sha256 of the static basis the totals are priced from, read from memory at each call: this module's version and
    targets, the JP-only and favorite-item sets, the inventory catalog revision, the planning reference tables and
    every catalog student's metadata. Equal fingerprints mean the same basis; user data is not part of it."""
    digest = hashlib.sha256()
    digest.update(_canonical({
        "basis_version": BASIS_VERSION,
        "max_targets": MAX_TARGETS,
        "jp_only": sorted(student_meta.JP_ONLY_STUDENT_IDS),
        "favorite_item": sorted(student_meta.FAVORITE_ITEM_STUDENT_IDS),
        "inventory_catalog_revision": inventory_catalog.CATALOG_REVISION,
    }))
    digest.update(b"\n")
    digest.update(_canonical(planning_calc._load_reference_tables()))
    for student_id in sorted(student_meta.all_ids()):
        digest.update(b"\n")
        digest.update(_canonical([student_id, student_meta.get(student_id)]))
    return digest.hexdigest()


def inputs_digest(records_by_id: dict[str, object], inventory_entries: list[dict[str, Any]]) -> str:
    """sha256 of one request's current students and inventory (records as protocol_v1 builds them: SimpleNamespace).
    The order of students and of inventory entries does not count."""
    students = [vars(records_by_id[student_id]) for student_id in sorted(records_by_id)]
    entries = sorted(inventory_entries, key=lambda entry: str(entry.get("item_id") or entry.get("key") or ""))
    return hashlib.sha256(_canonical({"current_students": students, "inventory": entries})).hexdigest()


def theoretical_max_shortages(
    records_by_id: dict[str, object],
    inventory_entries: list[dict[str, Any]],
    *,
    scope: str,
    catalog_ids: list[str] | None = None,
    fingerprint: str | None = None,
) -> dict[str, Any]:
    """One view. catalog_ids narrows the catalog (tests and EV samples only; the protocol never passes it)."""
    if scope not in THEORY_SCOPES:
        raise ValueError("scope must be all_students or owned_students")
    catalog = list(student_meta.all_ids() if catalog_ids is None else catalog_ids)
    owned_ids = sorted(records_by_id)
    candidates = sorted(set(catalog) | set(owned_ids)) if scope == SCOPE_ALL else owned_ids
    counts = {"catalog": len(catalog), "students": 0, "owned": 0, "unowned": 0, "jp_only": 0, "at_max": 0}
    goals: list[StudentGoal] = []
    total = PlanCostSummary()
    credit_students: list[str] = []
    incomplete: list[dict[str, Any]] = []
    excluded: list[dict[str, Any]] = []
    for student_id in candidates:
        if student_meta.get(student_id) is None:
            excluded.append(_listed(student_id, reason="not_in_catalog"))
            continue
        goal = theoretical_max_goal(student_id)
        try:
            summary = calculate_goal_cost(planning_record(records_by_id, student_id), goal)
        except Exception:  # one student the data cannot price must not hide every other total
            excluded.append(_listed(student_id, reason="calculation_failed"))
            continue
        goals.append(goal)
        total.merge(summary)
        materials = _materials(summary)
        finished = summary.credits == 0 and not materials
        counts["students"] += 1
        counts["owned" if student_id in records_by_id else "unowned"] += 1
        counts["jp_only"] += int(student_meta.is_jp_only(student_id))
        counts["at_max"] += int(finished)
        if summary.credits > 0:
            credit_students.append(student_id)
        if finished:
            continue  # it needs nothing, so data it lacks cannot shorten a total
        missing = missing_material_data(student_id)
        if summary.warnings:
            missing.append("plan_warnings")
        if any(inventory_catalog.resolve_planning_resource(label) is None for label in materials):
            missing.append("plan_unresolved")
        if missing:
            incomplete.append(_listed(student_id, missing=missing))

    # The '계획 요구량' rows of these goals, as planning.plan.shortages answers them (same records, same entries).
    shortages = derive_plan_shortages(records_by_id, GrowthPlan(goals=goals), inventory_entries)
    rows = list(shortages["rows"])
    if total.credits > 0:
        # total.credits is calculate_plan_totals(records_by_id, GrowthPlan(goals)).credits: the same merge of the same
        # per-goal summaries. The row is the inventory catalog's credits row (inventory_catalog._rows).
        credits = inventory_catalog.BY_KEY[CREDITS_KEY]
        owned = _owned_quantity(inventory_entries, CREDITS_KEY)
        rows.append({
            "resource_key": credits.resource_key,
            "item_id": credits.item_id,
            "display_name": credits.display_name,
            "category": credits.category,
            "required": total.credits,
            "owned": owned,
            "shortage": None if owned is None else max(0, total.credits - owned),
            "affected_student_ids": credit_students,
            "resolved": True,
        })
        rows.sort(key=_row_order)
    return {
        "scope": scope,
        "rows": rows,
        "warnings": list(shortages["warnings"]),
        "counts": counts,
        "incomplete_students": incomplete,
        "excluded_students": excluded,
        "basis": {
            "fingerprint": basis_fingerprint() if fingerprint is None else fingerprint,
            "catalog_revision": inventory_catalog.CATALOG_REVISION,
            "memo_hit": False,
        },
    }


class TheoreticalMaxMemo:
    """Reuse of a computed view for the same request on the same basis (at most `size` answers, least recent out).

    The stdio server answers planning requests one at a time (core/stdio_server.py), so there is no lock. A kept
    answer is copied in and out: a caller's change never reaches it."""

    def __init__(
        self, size: int = MEMO_SIZE, compute: Callable[..., dict[str, Any]] = theoretical_max_shortages,
    ) -> None:
        self._size = size
        self._compute = compute
        self._kept: OrderedDict[tuple[str, str, str], dict[str, Any]] = OrderedDict()

    def clear(self) -> None:
        self._kept.clear()

    def __call__(
        self, records_by_id: dict[str, object], inventory_entries: list[dict[str, Any]], *, scope: str,
    ) -> dict[str, Any]:
        if scope not in THEORY_SCOPES:
            raise ValueError("scope must be all_students or owned_students")
        fingerprint = basis_fingerprint()
        key = (scope, inputs_digest(records_by_id, inventory_entries), fingerprint)
        kept = self._kept.get(key)
        if kept is not None:
            self._kept.move_to_end(key)
            answer = deepcopy(kept)
            answer["basis"]["memo_hit"] = True
            return answer
        answer = self._compute(records_by_id, inventory_entries, scope=scope, fingerprint=fingerprint)
        self._kept[key] = deepcopy(answer)
        while len(self._kept) > self._size:
            self._kept.popitem(last=False)
        return answer
