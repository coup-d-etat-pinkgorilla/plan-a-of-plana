from __future__ import annotations

from dataclasses import asdict, dataclass
from functools import lru_cache
import hashlib
from pathlib import Path
import json
from typing import Callable, Iterable

from core.equipment_items import (
    EQUIPMENT_ITEM_ID_TO_NAME,
    EQUIPMENT_ORDERED_ITEM_IDS,
    EQUIPMENT_SERIES,
    EQUIPMENT_EXP_ITEMS,
    EQUIPMENT_USEALL_ITEMS,
    WEAPON_PART_ITEMS,
)
from core.inventory_present_items import PRESENT_ORDERED_ITEMS


@dataclass(frozen=True, slots=True)
class InventoryCatalogRow:
    resource_key: str
    item_id: str | None
    display_name: str
    category: str
    profile_id: str
    order_index: int
    zero_fill_allowed: bool
    school: str | None = None
    family: str | None = None
    tier: int | None = None

    def __post_init__(self) -> None:
        # Only new metadata scalars: do not tighten stored inventory/history/loader validators.
        for name in ("school", "family"):
            value = getattr(self, name)
            if value is not None:
                if not isinstance(value, str):
                    raise ValueError(f"{name} must be a string or null")
                try:
                    value.encode("utf-8")
                except UnicodeEncodeError as exc:
                    raise ValueError(f"{name} must be valid Unicode") from exc
        if self.tier is not None and (type(self.tier) is not int or self.tier < 1):
            raise ValueError("tier must be an exact integer >= 1 or null")

    def to_dict(self) -> dict[str, object]:
        return asdict(self)


_SCHOOLS = (
    "Hyakkiyako", "RedWinter", "Trinity", "Gehenna", "Abydos",
    "Millennium", "Arius", "Shanhaijing", "Valkyrie", "Highlander",
    "Wildhunt", "Odyssey",
)
_SCHOOL_NAMES_KR = {'Hyakkiyako': '백귀야행', 'RedWinter': '붉은겨울', 'Trinity': '트리니티', 'Gehenna': '게헨나', 'Abydos': '아비도스', 'Millennium': '밀레니엄', 'Arius': '아리우스', 'Shanhaijing': '산해경', 'Valkyrie': '발키리', 'Highlander': '하이랜더', 'Wildhunt': '와일드헌트', 'Odyssey': '오디세이아'}
_MATERIAL_TIER_NAMES_KR = ('초급', '일반', '상급', '최상급')
@lru_cache(maxsize=1)
def _material_names_ko() -> dict[str, str]:
    # Versioned Planner-owned projection; never read client/extracted tables at runtime.
    path = Path(__file__).resolve().parents[1] / "data/inventory/v1/material-names-ko.json"
    return json.loads(path.read_text(encoding="utf-8"))["names"]


_OPARTS = (
    ("Nebra Disk", "Nebra"), ("Phaistos Disc", "Phaistos"),
    ("Wolfsegg Steel", "Wolfsegg"), ("Nimrud Lens", "Nimrud"),
    ("Madrake Extract", "Mandragora"), ("Rohonc Codex", "Rohonc"),
    ("Aether Essence", "Ether"), ("Antikythera Mechanism", "Antikythera"),
    ("Voynich Manuscript", "Voynich"), ("Crystal Haniwa", "CrystalHaniwa"),
    ("Totem Pole", "TotemPole"), ("Ancient Battery", "Baghdad"),
    ("Golden Fleece", "GoldenFleece"), ("Okiku Doll", "Kikuko"),
    ("Disco Colgante", "DiscoColgante"), ("Atlantis Medal", "AtlantisMedal"),
    ("Roman Dodecahedron", "RomanDice"), ("Quimbaya Relic", "Quimbaya"),
    ("Istanbul Rocket", "Rocket"), ("Mystery Stone", "WinniStone"),
)
_WORKBOOKS = (
    ("Item_Icon_WorkBook_PotentialMaxHP", "Max HP workbook"),
    ("Item_Icon_WorkBook_PotentialAttack", "Attack workbook"),
    ("Item_Icon_WorkBook_PotentialHealPower", "Heal workbook"),
)
_REPORT_NAMES = ("초급 활동 보고서", "일반 활동 보고서", "상급 활동 보고서", "최상급 활동 보고서")


# Scanner support is reviewed independently of which profiles the catalog contains.
# Keep the existing protocol/session order; equipment uses a separate navigation page.
_SUPPORTED_SCAN_PROFILES = (
    "equipment", "activity_reports", "tech_notes", "tactical_bd",
    "ooparts", "presents", "student_elephs",
)
_SUPPORTED_ITEM_SCAN_PROFILES = tuple(
    profile for profile in _SUPPORTED_SCAN_PROFILES if profile != "equipment"
)


def _scan_profiles_for_catalog(catalog: Iterable[InventoryCatalogRow]) -> tuple[str, ...]:
    """Require catalog rows for supported scans; extra catalog profiles remain unscannable."""
    catalog_profiles = {row.profile_id for row in catalog}
    missing = tuple(profile for profile in _SUPPORTED_SCAN_PROFILES if profile not in catalog_profiles)
    if missing:
        raise RuntimeError("supported scan profiles are missing from catalog: " + ", ".join(missing))
    return _SUPPORTED_SCAN_PROFILES


def ordered_student_eleph_ids(
    student_ids: Iterable[str],
    display_name: Callable[[str], str],
    is_jp_only: Callable[[str], bool],
) -> list[str]:
    """Return the version-scoped in-game order; IDs remain stable identity."""
    return sorted(
        (student_id for student_id in student_ids if not is_jp_only(student_id)),
        key=lambda student_id: (
            f"{display_name(student_id)}의 엘레프".casefold(),
            student_id,
        ),
    )


def _equipment_row_metadata() -> dict[str, tuple[str, int | None]]:
    """Exact reviewed IDs only; labels and arbitrary suffixes never infer metadata."""
    metadata: dict[str, tuple[str, int | None]] = {}
    useall_ids = {item_id for item_id, _name in EQUIPMENT_USEALL_ITEMS}
    for series in EQUIPMENT_SERIES:
        family = f"equipment:{series.icon_key}"
        for tier in range(1, 11):
            metadata[f"Equipment_Icon_{series.icon_key}_Tier{tier}"] = (family, tier)
        useall_id = f"Equipment_Icon_{series.icon_key}_Useall_Piece"
        if useall_id in useall_ids:
            metadata[useall_id] = (family, None)
    exp_ids = {item_id for item_id, _name in EQUIPMENT_EXP_ITEMS}
    for tier in range(1, 5):
        item_id = f"Equipment_Icon_Exp_{tier - 1}"
        if item_id in exp_ids:
            metadata[item_id] = ("equipment_exp", tier)
    for part, _label in WEAPON_PART_ITEMS:
        for tier in range(1, 5):
            metadata[f"Equipment_Icon_WeaponExpGrowth{part}_{tier - 1}"] = (f"weapon_exp:{part}", tier)
    return metadata


def _rows(
    student_ids: Iterable[str],
    student_display_name: Callable[[str], str],
    student_is_jp_only: Callable[[str], bool],
) -> list[InventoryCatalogRow]:
    rows: list[InventoryCatalogRow] = []

    def add(
        item_id: str, name: str, category: str, profile: str, index: int,
        school: str | None = None, family: str | None = None, tier: int | None = None,
    ) -> None:
        rows.append(InventoryCatalogRow(
            item_id, item_id, name, category, profile, index, True, school, family, tier,
        ))

    equipment_metadata = _equipment_row_metadata()
    for index, item_id in enumerate(EQUIPMENT_ORDERED_ITEM_IDS):
        name = EQUIPMENT_ITEM_ID_TO_NAME.get(item_id)
        if name is None and item_id.startswith("Equipment_Icon_WeaponExpGrowth"):
            body = item_id.removeprefix("Equipment_Icon_WeaponExpGrowth")
            part, _, tier = body.rpartition("_")
            label = dict(WEAPON_PART_ITEMS).get(part, part)
            name = f"{label} T{int(tier) + 1}" if tier.isdigit() else item_id
        family, tier = equipment_metadata.get(item_id, (None, None))
        add(item_id, name or item_id, "equipment", "equipment", index, family=family, tier=tier)

    for index, name in enumerate(_REPORT_NAMES):
        add(f"Item_Icon_ExpItem_{index}", name, "activity_report", "activity_reports", index, family="activity_report", tier=index + 1)

    for profile, kind, prefix in (
        ("tech_notes", "Note", "Item_Icon_SkillBook"),
        ("tactical_bd", "BD", "Item_Icon_Material_ExSkill"),
    ):
        index = 0
        for school in _SCHOOLS:
            for tier in range(4):
                add(f"{prefix}_{school}_{tier}", f"{_SCHOOL_NAMES_KR[school]} {'기술 노트' if profile == 'tech_notes' else '전술 교육 BD'} ({_MATERIAL_TIER_NAMES_KR[tier]})", profile, profile, index, school=school, family=profile, tier=tier + 1)
                index += 1
        if profile == "tech_notes":
            add("Item_Icon_SkillBook_Ultimate", "비의서", profile, profile, index)

    index = 0
    for display_base, icon_key in _OPARTS:
        for tier in range(4):
            item_id = f"Item_Icon_Material_{icon_key}_{tier}"
            add(item_id, _material_names_ko()[item_id], "oopart", "ooparts", index, family=f"oopart:{icon_key}", tier=tier + 1)
            index += 1
    for item_id, name in _WORKBOOKS:
        add(item_id, _material_names_ko()[item_id], "workbook", "ooparts", index, family="workbook:" + item_id.removeprefix("Item_Icon_WorkBook_"))
        index += 1

    for index, (item_id, name) in enumerate(PRESENT_ORDERED_ITEMS):
        add(item_id, name, "present", "presents", index)

    eleph_ids = ordered_student_eleph_ids(
        student_ids, student_display_name, student_is_jp_only
    )
    for index, student_id in enumerate(eleph_ids):
        add(
            f"Item_Icon_SecretStone_{student_id}",
            f"{student_display_name(student_id)}의 엘레프",
            "student_eleph", "student_elephs", index,
        )
    # Catalog-only currency rows: scanner admission remains the reviewed seven profiles.
    rows.extend((
        InventoryCatalogRow(
            resource_key="credits", item_id=None, display_name="크레딧",
            category="credits", profile_id="currencies", order_index=0,
            zero_fill_allowed=False, school=None, family=None, tier=None,
        ),
        InventoryCatalogRow(
            resource_key="Item_Icon_SecretStone", item_id="Item_Icon_SecretStone",
            display_name="엘리그마", category="eligma", profile_id="currencies", order_index=1,
            zero_fill_allowed=False, school=None, family=None, tier=None,
        ),
    ))
    return rows


# D18: v6 stored 비의서 (ExcelDB 9999, Item_Icon_SkillBook_Ultimate) under the icon name of
# 비의서 조각 (9998, *_Piece). Stored inventories and v6 imports keep the old key; map it forward.
LEGACY_RESOURCE_KEYS = {"Item_Icon_SkillBook_Ultimate_Piece": "Item_Icon_SkillBook_Ultimate"}


def canonical_resource_key(key: str) -> str:
    """Current catalog key for a stored or imported inventory key."""
    return LEGACY_RESOURCE_KEYS.get(key, key)
def _planning_aliases(catalog: tuple[InventoryCatalogRow, ...]) -> dict[str, str]:
    aliases = {row.resource_key: row.resource_key for row in catalog}
    aliases.update({row.display_name: row.resource_key for row in catalog})
    aliases.update(LEGACY_RESOURCE_KEYS)
    # Keep every historical English material label as an input alias.
    for row in catalog:
        if row.profile_id in {"tech_notes", "tactical_bd"} and row.school is not None and row.tier is not None:
            kind = "Note" if row.profile_id == "tech_notes" else "BD"
            aliases[f"{row.school} {kind} T{row.tier}"] = row.resource_key
    # Gate 25-d U9 (MMC, CM 2026-12-09 00:55): the ninth skill row "<School> Note T5" is the secret note, 비의서
    # (ExcelDB 9999), one item for every school; v6 drew Note tier 5 as it (gui/viewer_shared.py). Until 0.99.2 the
    # label stayed unresolved and the growth calculator showed it raw.
    for school in (*_SCHOOLS, *_PLANNING_ONLY_SCHOOLS):
        aliases[f"{school} Note T5"] = "Item_Icon_SkillBook_Ultimate"
    # Preserve historical calculation/input labels after localizing display names.
    for display_base, icon_key in _OPARTS:
        for tier in range(4):
            aliases[f"{display_base} T{tier + 1}"] = f"Item_Icon_Material_{icon_key}_{tier}"
    for item_id, legacy_name in _WORKBOOKS:
        aliases[legacy_name] = item_id
        # The cost table emits T1 for these single-tier workbooks only.
        aliases[f"{item_id} T1"] = item_id
    for tier in range(1, 5):
        aliases[f"Item_Icon_ExpItem_0 T{tier}"] = f"Item_Icon_ExpItem_{tier - 1}"
        aliases[f"Equipment_Icon_Exp_0 T{tier}"] = f"Equipment_Icon_Exp_{tier - 1}"
        for part, _label in WEAPON_PART_ITEMS:
            aliases[f"Equipment_Icon_WeaponExpGrowth{part}_0 T{tier}"] = (
                f"Equipment_Icon_WeaponExpGrowth{part}_{tier - 1}"
            )
    return aliases


def _planning_only_rows(
    student_ids: Iterable[str],
    student_display_name: Callable[[str], str],
    student_is_jp_only: Callable[[str], bool],
) -> dict[str, InventoryCatalogRow]:
    """㉕ (12-07, CM 2(가)): the eleph of a JP-only student resolves for planning only.

    These rows are not catalog rows: the catalog payload, its revision, the scan order and stored inventories
    stay as they are, so the owned quantity stays unknown. Keyed by resource key and by display name.
    """
    rows: dict[str, InventoryCatalogRow] = {}
    for index, student_id in enumerate(sorted(sid for sid in student_ids if student_is_jp_only(sid))):
        key = f"Item_Icon_SecretStone_{student_id}"
        row = InventoryCatalogRow(
            key, key, f"{student_display_name(student_id)}의 엘레프",
            "student_eleph", "student_elephs", index, False,
        )
        rows[key] = row
        rows.setdefault(row.display_name, row)
    return rows


# MMC 12-08 (U1), 12-10 (B3): a school listed here has notes and BDs that resolve for planning only, like the ㉕
# JP-only elephs: not catalog rows (payload, revision and scan order stay), owned quantity unknown. Empty since B3:
# Odyssey (code 17; Kokoro, Kotone) is a catalog school after Wildhunt (rows 44-47, 비의서 48; ExcelDB 3120, 4120).
_PLANNING_ONLY_SCHOOLS: dict[str, str] = {}


def _planning_only_school_rows() -> dict[str, InventoryCatalogRow]:
    rows: dict[str, InventoryCatalogRow] = {}
    for profile, kind, prefix, noun in (
        ("tech_notes", "Note", "Item_Icon_SkillBook", "기술 노트"),
        ("tactical_bd", "BD", "Item_Icon_Material_ExSkill", "전술 교육 BD"),
    ):
        for school, name in _PLANNING_ONLY_SCHOOLS.items():
            for tier in range(4):
                key = f"{prefix}_{school}_{tier}"
                row = InventoryCatalogRow(
                    key, key, f"{name} {noun} ({_MATERIAL_TIER_NAMES_KR[tier]})",
                    profile, profile, tier, False, school, profile, tier + 1,
                )
                rows[key] = row
                rows[f"{school} {kind} T{tier + 1}"] = row
                rows.setdefault(row.display_name, row)
    return rows


def _catalog_revision(rows: list[dict[str, object]]) -> str:
    content = json.dumps(rows, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
    return hashlib.sha256(content.encode("utf-8")).hexdigest()


@dataclass(frozen=True, slots=True)
class _CatalogState:
    catalog: tuple[InventoryCatalogRow, ...]
    by_key: dict[str, InventoryCatalogRow]
    scan_profiles: tuple[str, ...]
    item_scan_profiles: tuple[str, ...]
    aliases: dict[str, str]
    revision: str
    planning_only: dict[str, InventoryCatalogRow]


@lru_cache(maxsize=1)
def _catalog_state() -> _CatalogState:
    """Build student-derived inventory rows only when catalog data is first requested."""
    from core import student_meta

    catalog = tuple(_rows(
        student_meta.all_ids(), student_meta.display_name, student_meta.is_jp_only,
    ))
    by_key = {row.resource_key: row for row in catalog}
    # Catalog-only profiles do not expand protocol/session/navigation scan support.
    scan_profiles = _scan_profiles_for_catalog(catalog)
    item_scan_profiles = _SUPPORTED_ITEM_SCAN_PROFILES
    payload = [row.to_dict() for row in catalog]
    return _CatalogState(
        catalog=catalog,
        by_key=by_key,
        scan_profiles=scan_profiles,
        item_scan_profiles=item_scan_profiles,
        aliases=_planning_aliases(catalog),
        revision=_catalog_revision(payload),
        planning_only={**_planning_only_school_rows(), **_planning_only_rows(
            student_meta.all_ids(), student_meta.display_name, student_meta.is_jp_only,
        )},
    )


def planning_aliases() -> dict[str, str]:
    return dict(_catalog_state().aliases)


def resolve_planning_resource(label: str) -> InventoryCatalogRow | None:
    state = _catalog_state()
    key = state.aliases.get(label)
    if key is None:
        return state.planning_only.get(label)
    return state.by_key.get(key)


def catalog_payload() -> list[dict[str, object]]:
    return [row.to_dict() for row in _catalog_state().catalog]


_LAZY_EXPORTS = {
    "CATALOG": "catalog",
    "BY_KEY": "by_key",
    "SCAN_PROFILES": "scan_profiles",
    "ITEM_SCAN_PROFILES": "item_scan_profiles",
    "ALIASES": "aliases",
    "CATALOG_REVISION": "revision",
}


def __getattr__(name: str):
    """One-version compatibility for former eager constants."""
    field = _LAZY_EXPORTS.get(name)
    if field is None:
        raise AttributeError(name)
    return getattr(_catalog_state(), field)


def __dir__() -> list[str]:
    return sorted(set(globals()) | set(_LAZY_EXPORTS))
