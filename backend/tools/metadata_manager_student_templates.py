"""Provenance and Korean labels for the student's generated, registered PNGs."""
import re


SKILLS = {"ex_skill": "EX", "skill1": "기본", "skill2": "강화", "skill3": "서브"}
STATS = {"hp": "체력", "atk": "공격력", "heal": "치유력"}
STUDENT_GROUPS = {
    "student-template": ("generated:static-00-idle-zero-v1", r"generated/student_static/v1/images/([a-z0-9_]+)"),
    "student-basic-skill-template": ("generated:student-basic-skills-v1", r"student_basic/basic_skill/(ex|normal)/([1-9]|max(?:_[23])?)"),
    "student-basic-skill-sheet": ("generated:student-basic-skills-v1", r"generated/student_basic_skills/levels"),
    "student-skill-template": ("generated:student-skill-menu-v1", r"student_skill/(ex_skill|skill[1-3])/([1-9]|10)"),
    "student-skill-menu-sheet": ("generated:student-skill-menu-v1", r"generated/student_skill_menu/(ex_skill|skill[1-3])"),
    "student-level-template": ("generated:student-growth-digits-v1", r"generated/student_growth/([12])_([0-9])"),
    "student-weapon-menu-level-template": ("generated:weapon-growth-digits-v1", r"generated/weapon_growth/([12])_([0-9]|null)"),
    "student-star-template": ("generated:student-star-slots-v1", r"generated/student_stars/grade_([1-5])"),
    "student-weapon-menu-star-template": ("generated:weapon-growth-stars-v1", r"generated/weapon_growth/stars/([1-4])"),
    "student-weapon-menu-star-rejection": ("generated:weapon-growth-stars-v1", r"generated/weapon_growth/stars/5"),
    "student-equipment-menu-tier-template": ("templates/generated/student_equipment/menu_tiers.png", r"student_equipment/menu/equip([1-4])/equip\1_T([1-9]|10)"),
}
# These generated source sheets predate manifest provenance. Verify the exact reviewed files.
SHEETS = {
    "student-equipment-generated-tier-sheet": ("menu_tiers", "e133eddd4ba5d5aa7d9f073831f6086d029568a8dcff110c72ae4f08798d169f", "장비 티어 · 전체 비교표"),
    "student-equipment-generated-card-glyphs": ("menu_card_glyphs", "34a2f455a2836b01f073cb04274096ebfc7a743049e66a9fb8b284b71c42fa47", "장비 카드 티어 · 비교 글자"),
}


def student_template_label(raw, portraits=None):
    if raw.get("scan_kind") != "student":
        return None
    purpose, path, source = raw.get("purpose"), raw.get("path"), raw.get("source_path")
    if not isinstance(path, str):
        return None
    if purpose == "student-weapon-basic-star-template":
        if (source == "generated:weapon-basic-star-v1" and raw.get("weapon_value") == "reference"
                and path == "templates/generated/weapon_basic/star.png"
                and raw.get("sha256") == "570b752c96c78244bcba3458a558ad919084a05681b95b93239e2213cdbdfeed"):
            return "전용무기 성급 · 기본창 비교용 별"
        return None
    if purpose in SHEETS:
        stem, pin, label = SHEETS[purpose]
        if path == f"templates/generated/student_equipment/{stem}.png" and raw.get("sha256") == pin:
            return label
        return None
    if purpose == "student-potential-template":
        value = raw.get("potential_value")
        if not isinstance(value, str):
            return None
        kind, _, level = value.partition(":")
        if not re.fullmatch(r"[1-9]|1[0-9]|2[0-5]|0", level):
            return None
        if (kind == "basic" and level != "0" and source == f"generated:jp-potential-basic-v2/hp-2560-{level}"
                and path == f"templates/student_potential/basic_additional_stat_values/{level}.png"):
            return f"기본 배지 · 레벨 {level}"
        if (kind in STATS and source == f"generated:jp-potential-growth-reflow-v2/{kind}-{level}-2560.png"
                and path == f"templates/student_potential/stat_{kind}/{level}.png"):
            return f"{STATS[kind]} · 레벨 {level}" + (" (MAX)" if level == "25" else "")
        return None
    rule = STUDENT_GROUPS.get(purpose)
    if not rule or rule[0] != source:
        return None
    matched = re.fullmatch(r"templates/" + rule[1] + r"\.png", path)
    if not matched:
        return None
    parts = matched.groups()
    if purpose == "student-template":
        sid, = parts
        return (portraits or {}).get(sid, sid) if raw.get("student_id") == sid else None
    if purpose == "student-basic-skill-sheet":
        return "기본 정보 스킬 · 전체 비교표" if raw.get("student_value") == "sheet" else None
    if purpose == "student-skill-menu-sheet":
        if raw.get("skill_value") == parts[0]:
            return f"{SKILLS[parts[0]]} 스킬 · 성장창 비교표"
        return None
    if purpose == "student-basic-skill-template":
        slot, value = parts
        if raw.get("student_value") != value.partition("_")[0]:
            return None
        return ("EX" if slot == "ex" else "일반") + " 스킬 · " + value.upper().replace("_", " · 변형 ")
    if purpose == "student-skill-template":
        if raw.get("skill_value") != ":".join(parts):
            return None
        return f"{SKILLS[parts[0]]} 스킬 · 레벨 {parts[1]}"
    if purpose in ("student-level-template", "student-weapon-menu-level-template"):
        value_key = "level_value" if purpose == "student-level-template" else "weapon_value"
        if raw.get(value_key) != ":".join(parts):
            return None
        return f"{parts[0]}번 자리 · " + ("빈칸" if parts[1] == "null" else parts[1])
    if purpose == "student-equipment-menu-tier-template":
        if raw.get("equipment_value") != f"{parts[0]}:T{parts[1]}":
            return None
        return f"장비 {parts[0]}번 칸 · T{parts[1]}"
    if purpose == "student-weapon-menu-star-rejection":
        return "5성 모양 · 오인 방지 대조용" if raw.get("weapon_value") == "5" else None
    value_key = "star_value" if purpose == "student-star-template" else "weapon_value"
    return f"{parts[0]}성" if raw.get(value_key) == parts[0] else None


def portrait_labels(catalog):
    labels = {}
    if catalog is None:
        return labels
    for sid, student in catalog.students.items():
        name = student.get("display_name") or sid
        labels[sid] = name
        forms = catalog.forms.get(sid, ())
        if len(forms) > 1:
            for form in forms:
                file = form.get("template_name")
                if isinstance(file, str) and re.fullmatch(r"[a-z0-9_]+\.png", file) and form.get("label"):
                    labels[file[:-4]] = f"{name} · 형태 {form['label']}"
    return labels
