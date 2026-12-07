// 아이템 배경 규칙(K0, 알파-1.1 사진 피드백 2026-10-31 #11 · #30).
//
// v6 `gui/viewer_shared.py` 997~1052 `_item_icon_background_path`를 옮긴다(런타임 import 0, 기대 표
// `test/fixtures/k0_item_background_parity.json`이 v6 규칙에서 뽑은 id → 배경을 고정한다). 순서도 v6와 같다.
// 1. T3 선물(`Item_Icon_Favor_SSR*` · `Item_Icon_Favor_Lv2_*` · `Item_Icon_Favor_Random_Lv2`) → 보라.
// 2. 그 밖 선물(`Item_Icon_Favor_*`) · 워크북(`Item_Icon_WorkBook_*`, v6 옛 이름 "교양 … WB") → 노랑.
// 3. 티어 배경 품목 — 오파츠 · 활동 보고서(`report_*` · `Item_Icon_ExpItem_*`) · 기술 노트(`Item_Icon_SkillBook_*`) ·
//    BD(`Item_Icon_Material_ExSkill_*`) · 장비 경험치(`Equipment_Icon_Exp_*`) · 무기 경험치(`Equipment_Icon_WeaponExpGrowth*`) →
//    끝 `_숫자` 0 · 1 · 2 · 3 = 기본 · 파랑 · 노랑 · 보라(그 밖 숫자 · 숫자 없음은 기본). `Item_Icon_SkillBook_Ultimate`
//    · `_Ultimate_Piece` · `Item_Icon_SkillBook_Ultimated`는 3(보라).
// 4. 나머지(일반 장비 `Equipment_Icon_*_TierN` · 크레딧 · 엘레프 · 모르는 id · 빈 id) → 기본.
// v7 확장 하나: v6는 오파츠를 당시 20계열 목록(`core/oparts.py` `OPART_ORDERED_ITEM_IDS`)으로만 알아봤다. v7 카탈로그 ·
// 아이콘 폴더(`assets/item_icons/ooparts/`)에는 그 뒤 계열(Jamhsid · Lyra · Vajra · compass 등 11)이 더 있으므로
// `Item_Icon_Material_` 접두 전체를 오파츠(티어 배경)로 본다. v6 목록 안의 id는 결과가 같다(parity 표 v6 절).
// v7 아이템 id(`InventoryCatalogEntry.itemId` 등)는 v6 icon id와 같은 체계다 — `planningResourceIconAsset`이 그 id를
// 그대로 그림 파일 이름으로 쓴다.
import 'game_assets.dart';

/// [itemId](v6 icon id 체계)의 아이템 배경.
ItemBackground itemBackgroundFor(String? itemId) {
  final id = itemId ?? '';
  if (_isT3Present(id)) return ItemBackground.purple;
  if (_usesYellow(id)) return ItemBackground.yellow;
  if (_usesTiered(id)) {
    return switch (_tierIndex(id)) {
      1 => ItemBackground.blue,
      2 => ItemBackground.yellow,
      3 => ItemBackground.purple,
      _ => ItemBackground.basic,
    };
  }
  return ItemBackground.basic;
}

/// 아이콘 그림 경로(`…/<id>.png`)의 파일 이름으로 고른 배경. 경로가 없으면 기본.
ItemBackground itemBackgroundForIconAsset(String? iconAsset) {
  if (iconAsset == null) return ItemBackground.basic;
  final name = iconAsset.split('/').last;
  final dot = name.lastIndexOf('.');
  return itemBackgroundFor(dot < 0 ? name : name.substring(0, dot));
}

// v6 `_WB_ITEM_IDS`에 함께 든 옛 이름 id(`core/oparts.py` `OPART_LEGACY_WB_ITEM_IDS`).
const _legacyWorkbookIds = {'교양 체육 WB', '교양 사격 WB', '교양 위생 WB'};

const _ultimateSkillBookIds = {
  'Item_Icon_SkillBook_Ultimate',
  'Item_Icon_SkillBook_Ultimate_Piece',
  'Item_Icon_SkillBook_Ultimated',
};

final _trailingNumber = RegExp(r'_(\d+)$');

bool _isPresent(String id) => id.startsWith('Item_Icon_Favor_');

bool _isT3Present(String id) =>
    id.startsWith('Item_Icon_Favor_SSR') ||
    id.startsWith('Item_Icon_Favor_Lv2_') ||
    id == 'Item_Icon_Favor_Random_Lv2';

bool _usesYellow(String id) =>
    (_isPresent(id) && !_isT3Present(id)) ||
    id.startsWith('Item_Icon_WorkBook_') ||
    _legacyWorkbookIds.contains(id);

bool _usesTiered(String id) =>
    id.startsWith('Item_Icon_Material_') ||
    id.startsWith('Item_Icon_ExpItem_') ||
    id.startsWith('report_') ||
    id.startsWith('Item_Icon_SkillBook_') ||
    id.startsWith('Equipment_Icon_Exp_') ||
    id.startsWith('Equipment_Icon_WeaponExpGrowth');

int? _tierIndex(String id) {
  if (_ultimateSkillBookIds.contains(id)) return 3;
  final match = _trailingNumber.firstMatch(id);
  return match == null ? null : int.tryParse(match.group(1)!);
}
