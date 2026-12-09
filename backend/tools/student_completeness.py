"""Student completeness check (MMC 12-08, CM 02:10 item 3; candidate for backend/tools/student_completeness.py).

One pass over every catalog student for the fields a student needs to be planned, searched, drawn and priced:
skill materials (raw and mapped rows, EX 4 and normal 8 + the secret-note row), growth materials, Korean name and
search tags, the display-art recipe rows (portrait, eleph), the inventory eleph identity, base stats, and a plan from
the unowned start to every maximum: its warnings, empty material groups and material names (each one resolves to an
inventory row, gate 25-d U9). --materials also lists, per student, the materials of the growth calculator raised to
every maximum from the unowned start (the list the user reads on that screen, new-student step 7), and the resolved
names that are not Korean (raw_names: the screens show them as they are; reported, not a check).
Read-only. From backend/: python -B -m tools.student_completeness [--json <out>] [--student <id> ...] [--materials]
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path

from core import student_meta
from core.inventory_catalog import resolve_planning_resource
from core.plan_shortages import _MATERIAL_FIELDS as SHORTAGE_FIELDS  # the groups a shortage resolves
from core.plan_shortages import derive_plan_shortages
from core.planning import (
    MAX_TARGET_EQUIP4_TIER, MAX_TARGET_EQUIP_LEVEL, MAX_TARGET_EQUIP_TIER, MAX_TARGET_EX_SKILL, MAX_TARGET_LEVEL,
    MAX_TARGET_SKILL, MAX_TARGET_STAR, MAX_TARGET_STAT, MAX_TARGET_WEAPON_LEVEL, MAX_TARGET_WEAPON_STAR, GrowthPlan,
    StudentGoal,
)
from core.planning_calc import calculate_goal_cost, unowned_start_record
from core.skill_material_labels import is_skill_book_label

BACKEND = Path(student_meta.__file__).resolve().parents[1]  # the backend whose core is imported
DISPLAY_ART = BACKEND / 'assets/ui/display-art-v1.json'
STATS = BACKEND / 'data/student_stats/v1/catalog.json'
REFS = BACKEND / 'data/metadata/v1/client-character-refs.json'
HANGUL = re.compile('[가-힣]')
# Gate 25-d U9 (CM 2026-12-09 00:55): no material name is exempt. Until 0.99.2 the secret-note row
# ("<School> Note T5": 1) was skipped here as unresolved by decision, and Erina's raw label reached the calculator.

# Checks a student must pass. The value names who reads the field when it is empty.
CHECKS = {
    'skill_ex_rows': 'plan: EX ooparts and BD (empty -> warning "No ooparts metadata", BD 0)',
    'skill_rows': 'plan: skill ooparts and notes (empty -> notes and secret note 0)',
    'growth_materials': 'plan: potential (stat) materials (empty -> 0, credits only)',
    'name_kr': 'every screen: Korean display name',
    'search_tags_kr': 'student search (empty -> only the name matches)',
    'portrait_recipe': 'release first prep: portrait art (empty -> name plate)',
    'eleph_recipe': 'release first prep: eleph icon (empty -> blank icon)',
    'eleph_identity': 'shortage: eleph row (empty -> unresolved eleph)',
    'base_stats': 'statistics: base stats (empty -> no stat rows)',
    'plan_warnings': 'plan from the unowned start to every maximum: warnings',
    'plan_unresolved': 'material names: each resolves to an inventory row (재료 이름이 모두 풀린다, U9)',
    'plan_error': 'plan: the calculation raised',
}


def max_goal(student_id: str) -> StudentGoal:
    return StudentGoal(
        student_id=student_id, target_level=MAX_TARGET_LEVEL, target_star=MAX_TARGET_STAR,
        target_weapon_level=MAX_TARGET_WEAPON_LEVEL, target_weapon_star=MAX_TARGET_WEAPON_STAR,
        target_ex_skill=MAX_TARGET_EX_SKILL, target_skill1=MAX_TARGET_SKILL, target_skill2=MAX_TARGET_SKILL,
        target_skill3=MAX_TARGET_SKILL, target_equip1_tier=MAX_TARGET_EQUIP_TIER,
        target_equip2_tier=MAX_TARGET_EQUIP_TIER, target_equip3_tier=MAX_TARGET_EQUIP_TIER,
        target_equip1_level=MAX_TARGET_EQUIP_LEVEL, target_equip2_level=MAX_TARGET_EQUIP_LEVEL,
        target_equip3_level=MAX_TARGET_EQUIP_LEVEL, target_equip4_tier=MAX_TARGET_EQUIP4_TIER,
        target_stat_hp=MAX_TARGET_STAT, target_stat_atk=MAX_TARGET_STAT, target_stat_heal=MAX_TARGET_STAT,
    )


def _rows_ok(raw: list, amounts: list, mapped: list, count: int, mapped_count: int) -> bool:
    return (len(raw) == count and len(amounts) == count and len(mapped) == mapped_count
            and all(len(a) == len(b) and a for a, b in zip(raw, amounts)) and all(mapped))


def oopart_free(student_id: str) -> bool:
    """Skill rows present and every label a BD or a note: the student's skills use no oopart (the four collab students
    on 12-08, JP 1.73.0 recipes). Their potential levels still use one, so growth_material_main stays required."""
    rows = [*(student_meta.mapped_skill_ex_material_rows(student_id) or []),
            *(student_meta.mapped_skill_material_rows(student_id) or [])]
    labels = [label for row in rows for label in row]
    return bool(labels) and all(is_skill_book_label(label) for label in labels)


def material_labels(student_id: str, summary) -> list[str]:
    """Every label of the student's skill rows and of the plan to every maximum (summary), sorted."""
    rows = [*(student_meta.mapped_skill_ex_material_rows(student_id) or []),
            *(student_meta.mapped_skill_material_rows(student_id) or [])]
    labels = {label for row in rows for label in row}
    labels |= {label for group in SHORTAGE_FIELDS for label, amount in (getattr(summary, group) or {}).items()
               if amount > 0}
    return sorted(labels)


def material_names(student_id: str, summary) -> list[str]:
    """Gate 25-d U9, '재료 이름이 모두 풀린다': every material label resolves to an inventory row, with no exemption. An
    unresolved label reaches the growth calculator and the plan screens raw (CF 2026-12-09 01:41: they have no safety
    net), as Erina's "RedWinter Note T5" did in 0.99.2."""
    return [label for label in material_labels(student_id, summary) if resolve_planning_resource(label) is None]


def raw_names(student_id: str) -> list[str]:
    """'label -> name' for each material that resolves but whose inventory name is not Korean: the screens show that
    name as it is. Reported apart, not a check (gate 25-d first run, 12-09: the one is the gift selection box of the
    favorite item tier 2, Item_Icon_Favor_Selection, with no Korean name in the inventory catalog; 1.0.1 candidate)."""
    try:
        summary = calculate_goal_cost(unowned_start_record(student_id), max_goal(student_id))
    except Exception:  # check_student reports it as plan_error
        return []
    texts = []
    for label in material_labels(student_id, summary):
        row = resolve_planning_resource(label)
        if row is not None and not HANGUL.search(row.display_name):
            texts.append(f'{label} -> {row.display_name}')
    return texts


def max_materials(student_id: str) -> list[dict]:
    """The growth calculator raised to every maximum from the unowned start (the same start values as the screen,
    planning_calc.unowned_start_record): name, amount and category of each material; resolved false keeps the raw
    label, as the screen shows it."""
    result = derive_plan_shortages({}, GrowthPlan(goals=[max_goal(student_id)]), [])
    return [{'name': row['display_name'], 'required': row['required'], 'category': row['category'],
             'resolved': row['resolved']} for row in result['rows']]


def check_student(student_id: str, *, art: dict[str, str], stats_ids: set[int], refs: dict[str, list[int]]) -> dict:
    """{check: problem text} for one student; an empty dict means complete."""
    problems: dict[str, str] = {}
    no_skill_oopart = oopart_free(student_id)
    if not _rows_ok(student_meta.raw_skill_ex_material(student_id), student_meta.raw_skill_ex_material_amount(student_id),
                    student_meta.mapped_skill_ex_material_rows(student_id), 4, 4):
        problems['skill_ex_rows'] = 'EX rows are not 4 raw + 4 mapped'
    if not _rows_ok(student_meta.raw_skill_material(student_id), student_meta.raw_skill_material_amount(student_id),
                    student_meta.mapped_skill_material_rows(student_id), 8, 9):
        problems['skill_rows'] = 'normal rows are not 8 raw + 9 mapped'
    main, sub = student_meta.growth_material_main(student_id), student_meta.growth_material_sub(student_id)
    sub_ok = no_skill_oopart or (sub and resolve_planning_resource(f'{sub} T1') is not None)
    if not main or resolve_planning_resource(f'{main} T1') is None or not sub_ok:
        problems['growth_materials'] = f'main {main!r} / sub {sub!r}'
    name = student_meta.display_name(student_id)
    if not isinstance(name, str) or not HANGUL.search(name):
        problems['name_kr'] = f'display name {name!r}'
    tags = student_meta.field(student_id, 'kr_search_tags', []) or []
    if not tags:
        problems['search_tags_kr'] = 'no Korean search tags'
    # A JP-only student's art comes from the optional JP portrait pack (㉕-a), not from the KR install recipe.
    if not student_meta.is_jp_only(student_id):
        if f'assets/student_portraits/{student_id}.png' not in art:
            problems['portrait_recipe'] = 'no display-art portrait row'
        if f'assets/student_elephs/Item_Icon_SecretStone_{student_id}.png' not in art:
            problems['eleph_recipe'] = 'no display-art eleph row'
    if resolve_planning_resource(f'Item_Icon_SecretStone_{student_id}') is None:
        problems['eleph_identity'] = 'eleph does not resolve'
    char_ids = refs.get(student_id) or []
    if not char_ids or not any(number in stats_ids for number in char_ids):
        problems['base_stats'] = f'no stats row for {char_ids}'
    try:
        summary = calculate_goal_cost(unowned_start_record(student_id), max_goal(student_id))
    except Exception as error:  # a student the plan cannot price at all
        problems['plan_error'] = f'{type(error).__name__}: {error}'
        return problems
    if summary.warnings:
        problems['plan_warnings'] = '; '.join(summary.warnings)
    groups = ('skill_books', 'stat_materials') if no_skill_oopart else (
        'skill_books', 'ex_ooparts', 'skill_ooparts', 'stat_materials')
    empty_groups = [group for group in groups if not getattr(summary, group)]
    if empty_groups:
        problems['plan_warnings'] = '; '.join(filter(None, [problems.get('plan_warnings'), 'empty: ' + ', '.join(empty_groups)]))
    unresolved = material_names(student_id, summary)
    if unresolved:
        problems['plan_unresolved'] = ', '.join(unresolved)
    return problems


def check_all(student_ids: list[str] | None = None) -> dict[str, dict[str, str]]:
    art = json.loads(DISPLAY_ART.read_text(encoding='utf-8'))['entries']
    stats_ids = {row['id'] for row in json.loads(STATS.read_text(encoding='utf-8'))['students']}
    refs = json.loads(REFS.read_text(encoding='utf-8'))['students']
    ids = student_ids or sorted(student_meta.all_ids())
    return {sid: check_student(sid, art=art, stats_ids=stats_ids, refs=refs) for sid in ids}


def summarise(report: dict[str, dict[str, str]]) -> dict:
    by_check = Counter(check for problems in report.values() for check in problems)
    texts = Counter((check, text) for problems in report.values() for check, text in problems.items()
                    if check in ('plan_unresolved', 'plan_warnings'))
    return {
        'students': len(report), 'complete': sum(1 for problems in report.values() if not problems),
        'by_check': {check: by_check.get(check, 0) for check in CHECKS},
        'common_plan_texts': [[check, text, count] for (check, text), count in texts.most_common(8)],
    }


def main() -> int:
    sys.stdout.reconfigure(encoding='utf-8')
    parser = argparse.ArgumentParser()
    parser.add_argument('--json', type=Path)
    parser.add_argument('--student', nargs='*')
    parser.add_argument('--materials', action='store_true',
                        help='also list the growth calculator materials at every maximum (new-student step 7, U9)')
    args = parser.parse_args()
    report = check_all(args.student)
    summary = summarise(report)
    ids = args.student or sorted(report)
    materials = {sid: max_materials(sid) for sid in ids} if args.materials else None
    raw = dict(Counter(text for sid in ids for text in raw_names(sid))) if args.materials else None
    if args.json:
        body = {'summary': summary, 'checks': CHECKS, 'students': report}
        if materials is not None:
            body['materials'] = materials
            body['raw_names'] = raw  # names the screens show as they are, with how many students' plans hold each
        args.json.write_text(json.dumps(body, ensure_ascii=False, indent=1) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps(summary, ensure_ascii=False))
    for sid, problems in report.items():
        if problems:
            print(sid, '|', ' | '.join(f'{check}: {text}' for check, text in problems.items()))
    for sid, rows in (materials or {}).items():
        print(sid, '| 재화 계산기 최대 |', ' · '.join(
            f"{row['name']} {row['required']}" + ('' if row['resolved'] else ' (풀리지 않음)') for row in rows))
    for text, count in (raw or {}).items():
        print('한글이 아닌 이름 |', text, '|', count, 'students')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
