"""Read-only comparison-location facets, based on production manifest purposes.

These describe template banks, not proof that a live session selected a bank.
No path/name heuristics, image transformations, or recognition settings.
"""

from tools.metadata_manager_student_templates import student_template_label

PREFIX = 'target.'
TARGETS = {
    'student_portrait': '학생 식별 · 초상',
    'student_level': '학생 기본 정보 · 레벨',
    'relationship_rank': '학생 기본 정보 · 인연 랭크',
    'weapon_level': '학생 기본 정보 · 전용무기 레벨',
    'combat': '학생 기본 정보 · HP / ATK / DEF / HEAL',
    'basic_skill': '학생 기본 정보 · 스킬',
    'level_menu': '학생 성장 창 · 레벨',
    'skill_menu': '학생 스킬 창 · 레벨 / 확인',
    'star': '학생 성급',
    'potential': '학생 잠재력',
    'attributes': '학생 속성',
    'entry': '학생 정보 진입 확인',
    'panel': '학생 패널 상태',
    'weapon_menu_level': '전용무기 창 · 레벨',
    'weapon_menu_star': '전용무기 창 · 성급',
    'weapon_state': '전용무기 · 보유 상태 / 잠금',
    'equipment_level': '학생 장비 창 · 레벨',
    'equipment_tier': '학생 장비 창 · 티어',
    'equipment_flag': '학생 장비 창 · 상태',
    'equipment_favorite': '학생 애용품',
    'equipment_control': '학생 장비 창 · 조작 확인',
    'equipment_background': '학생 장비 카드 · 배경',
    'inventory_grid': '인벤토리 목록 · 아이콘',
    'inventory_count': '인벤토리 목록 · 수량',
    'inventory_detail_icon': '인벤토리 상세 · 아이콘',
    'inventory_detail_name': '인벤토리 상세 · 이름',
    'inventory_detail_count': '인벤토리 상세 · 수량',
    'inventory_page': '인벤토리 페이지 확인',
    'inventory_navigation': '인벤토리 이동 확인',
    'tactical_student': '전술대항전 · 학생',
    'tactical_rank': '전술대항전 · 순위',
    'tactical_name': '전술대항전 · 이름',
    'other': '비교 위치 미확인',
}

# The read contract discovers facets from the installed catalog. The generation
# contract lists its supported targets explicitly and consumes TARGETS.
READ_TARGETS = {**TARGETS, 'weapon_basic_star': '학생 기본 정보 · 전용무기 성급'}

# Purpose names are consumed by RecognitionAssetCatalog.assets(). Synthetic
# digits share one purpose; numeric_field identifies their separate ROI bank.
PURPOSE_TARGET = {
    'student-template': 'student_portrait',
    'student-basic-level-digit-template': 'student_level',
    'student-relationship-rank-digit-template': 'relationship_rank',
    'student-relationship-rank-template': 'relationship_rank',
    'student-basic-weapon-level-digit-template': 'weapon_level',
    'student-basic-combat-digit-template': 'combat',
    'student-basic-skill-template': 'basic_skill',
    'student-basic-skill-sheet': 'basic_skill',
    'student-level-template': 'level_menu',
    'student-skill-template': 'skill_menu',
    'student-skill-menu-sheet': 'skill_menu',
    'student-skill-check-template': 'skill_menu',
    'student-star-template': 'star',
    'student-potential-template': 'potential',
    'student-attribute-template': 'attributes',
    'student-attribute-render-sheet': 'attributes',
    'student-entry-template': 'entry',
    'student-panel-template': 'panel',
    'student-weapon-menu-level-template': 'weapon_menu_level',
    'student-weapon-menu-star-template': 'weapon_menu_star',
    'student-weapon-basic-star-template': 'weapon_basic_star',
    'student-weapon-menu-star-rejection': 'weapon_menu_star',
    'student-weapon-state-template': 'weapon_state',
    'student-weapon-lock-template': 'weapon_state',
    'student-equipment-menu-digit-template': 'equipment_level',
    'student-equipment-menu-tier-template': 'equipment_tier',
    'student-equipment-generated-tier-sheet': 'equipment_tier',
    'student-equipment-generated-card-glyphs': 'equipment_tier',
    'student-equipment-basic-tier-roi-atlas': 'equipment_tier',
    'student-equipment-combined-cards': 'equipment_tier',
    'student-equipment-menu-flag-template': 'equipment_flag',
    'student-equipment-favorite-template': 'equipment_favorite',
    'student-equipment-control-template': 'equipment_control',
    'student-equipment-card-background': 'equipment_background',
    'inventory-template': 'inventory_grid',
    'inventory-count-template': 'inventory_count',
    'inventory-detail-icon': 'inventory_detail_icon',
    'inventory-detail-name': 'inventory_detail_name',
    'inventory-detail-count': 'inventory_detail_count',
    'inventory-page-template': 'inventory_page',
    'inventory-navigation-template': 'inventory_navigation',
    'tactical-student-template': 'tactical_student',
    'tactical-rank-template': 'tactical_rank',
    'tactical-rank-glyph-sheet': 'tactical_rank',
    'tactical-name-template': 'tactical_name',
}


def target_for(entry):
    if entry['kind'] == 'count_reference':
        return PREFIX + 'inventory_count'
    if entry['kind'] == 'synth':
        return PREFIX + ('inventory_grid' if entry['representation'] == 'normalized_grid'
                         else 'inventory_detail_icon')
    raw = entry['raw']
    if raw.get('purpose') == 'student-synthetic-digit-template':
        field = raw.get('numeric_field')
        return PREFIX + (field if field in ('student_level', 'weapon_level', 'relationship_rank') else 'other')
    return PREFIX + PURPOSE_TARGET.get(raw.get('purpose'), 'other')


ATTRIBUTE_LABELS = {
    'attack_type': {'explosive':'폭발','piercing':'관통','mystic':'신비','sonic':'진동'},
    'defense_type': {'light':'경장갑','heavy':'중장갑','special':'특수장갑','elastic':'탄력장갑','composite':'복합장갑'},
    'position': {'front':'전열','middle':'중열','back':'후열'},
    'role': {'dealer':'딜러','healer':'힐러','supporter':'서포터','tanker':'탱커','t_s':'T.S'},
    'combat_class': {'striker':'스트라이커','special':'스페셜'},
}

def attribute_render_label(raw):
    if raw.get('source_path')!='generated:jp-student-attribute-renders-v1' or raw.get('scan_kind')!='student':
        return None
    identity=raw.get('identity_value')
    if not isinstance(identity,str):
        return None
    if raw.get('purpose')=='student-attribute-render-sheet' and identity in ('1280','1600','1920'):
        if raw.get('path')==f'templates/student_identity/attribute_renders/{identity}.png':
            return f'학생 속성 19종 · {identity}×{int(identity)*9//16}'
    axis,_,value=identity.partition(':')
    if raw.get('purpose')=='student-attribute-template' and raw.get('path')==f'templates/student_identity/attributes/{axis}/{value}.png':
        return ATTRIBUTE_LABELS.get(axis,{}).get(value)
    return None

def is_synthetic(entry):
    if 'basic_tier_box' in entry:
        return True
    if entry.get('card') and entry.get('raw',{}).get('purpose') == 'student-equipment-combined-cards':
        return True
    if entry['kind'] in ('synth', 'count_reference'):
        return True
    raw = entry['raw']
    if attribute_render_label(raw) is not None or student_template_label(raw) is not None:
        return True
    if raw.get('purpose') == 'tactical-name-template':
        return raw.get('source_path') == 'generated:tactical-name-layout-v1'
    if raw.get('purpose') in ('tactical-rank-template', 'tactical-rank-glyph-sheet'):
        return raw.get('source_path') == 'generated:tactical-rank-gyeonggi-bold-v1'
    return (raw.get('purpose') == 'student-synthetic-digit-template'
            or generated_inventory_detail(raw) or generated_grid_icon(raw))


def generated_grid_icon(raw):
    if generated_notebook_padding(raw):
        return True
    if (raw.get('purpose'), raw.get('scan_kind')) != ('inventory-template', 'inventory'):
        return False
    category, key = raw.get('category'), raw.get('item_id')
    prefix = {'ooparts': 'Item_Icon_Material_', 'equipment': 'Equipment_Icon_'}.get(category) if isinstance(category, str) else None
    if isinstance(category, str) and isinstance(key, str):
        regions = {"equipment": ("jp", "Equipment_Icon_"),
                   "skill_db": ("jp", "Item_Icon_Material_ExSkill_"), "skill_book": ("jp", "Item_Icon_SkillBook_"),
                   "ooparts": ("jp", "Item_Icon_Material_")}
        region, start = regions.get(category, (None, None))
        if region and raw.get("source_path") == f"generated/public-inventory-art-v1/{region}/{key}":
            return (key.startswith(start) and key.isascii() and key.replace("_", "").isalnum()
                    and raw.get("path") == f"templates/inventory/{category}/{key}.png")
    if isinstance(key, str) and raw.get("source_path") == f"generated/jp-public-item-texture-v1/{key}":
        groups = {"Item_Icon_Material_Ether_3": "ooparts", "Item_Icon_SkillBook_Selection_0": "skill_book",
                  "Item_Icon_SkillBook_Selection_1": "skill_book"}
        return key in groups and groups[key] == category and raw.get("path") == f"templates/inventory/{category}/{key}.png"
    if isinstance(key, str) and raw.get("source_path") == f"generated/public-icon-local-texture-v1/{key}":
        prefixes = {"equipment": "Equipment_Icon_", "skill_book": "Item_Icon_SkillBook_", "ooparts": "Item_Icon_Material_"}
        expected = prefixes.get(category) if isinstance(category, str) else None
        return (expected is not None and key.startswith(expected) and key.isascii()
                and key.replace("_", "").isalnum() and raw.get("path") == f"templates/inventory/{category}/{key}.png")
    if category == "equipment" and isinstance(key, str) and raw.get("source_path") == f"generated/public-icon-blueprint-texture-v1/{key}":
        from core.equipment_items import EQUIPMENT_USEALL_ITEMS
        return key in dict(EQUIPMENT_USEALL_ITEMS) and raw.get("path") == f"templates/inventory/equipment/{key}.png"
    return (prefix is not None and isinstance(key, str) and key.startswith(prefix) and key.isascii()
            and key.replace('_', '').isalnum() and raw.get('path') == f'templates/inventory/{category}/{key}.png'
            and raw.get('source_path') in (f'generated/public-icon-opaque-unsharp-r065-p50/{key}',
                                            f'generated/public-icon-opaque-colour-v1/{key}',
                                            f'generated/public-icon-edge-colour-v1/{key}'))


def generated_notebook_padding(raw):
    if (raw.get('purpose'), raw.get('scan_kind'), raw.get('category')) != ('inventory-template', 'inventory', 'skill_book'):
        return False
    key, source = raw.get('item_id'), raw.get('source_path')
    if not isinstance(key, str) or not isinstance(source, str):
        return False
    prefix = f'generated/public-icon-transparent-padding/{key}/'
    if not source.startswith(prefix) or raw.get('path') != f'templates/inventory/skill_book/{key}.png':
        return False
    donor = source[len(prefix):]
    return all(name.startswith('Item_Icon_SkillBook_') and name.isascii() and name.replace('_', '').isalnum()
               for name in (key, donor))


def generated_inventory_detail(raw):
    sources = {'inventory-detail-icon': 'generated:inventory-detail/linear-alpha_over-order21',
               'inventory-detail-name': 'generated:inventory-name-background-v2'}
    purpose = raw.get('purpose')
    return purpose in sources and raw.get('source_path') == sources[purpose]


def matches_categories(row, selected, targets, parent_categories=None):
    locations = {key for key in selected if key.startswith(PREFIX)}
    categories = selected - locations
    return (not locations or targets[row['id']] in locations) and (
        not categories or row['category_id'] in categories or
        (parent_categories is not None and parent_categories.get(row['id']) in categories))


def facet_selection(selected, facet):
    """Replace only the facet's dimension; retain the other dimension's scope."""
    return {facet} | {key for key in selected if key.startswith(PREFIX) != facet.startswith(PREFIX)}
