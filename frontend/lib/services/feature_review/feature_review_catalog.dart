// MD2: feature-review 검수 시나리오의 인벤토리 카탈로그.
//
// 백엔드 `core/inventory_catalog.py`의 `_rows`와 같은 순서 · id · 이름 · 분류 · family · tier로 만든다(장비 →
// 활동 보고서 → 기술 노트 · 비의서 → BD → 오파츠 · 교본 → 선물 → 엘레프 → 재화). 이름 표는 백엔드
// `core/equipment_items.py` · `core/inventory_present_items.py` 그대로고, 오파츠 · 교본은 백엔드
// `data/inventory/v1/material-names-ko.json` 한글명이다(NM2). 엘레프는 번들 학생 목록에서 JP 전용이 아닌 학생마다 한 줄이고 순서는
// "<이름>의 엘레프"(casefold) → id다. 없는 id를 만들지 않는다.
import '../app_service.dart';

/// 검수 카탈로그 revision(백엔드 revision과 겹치지 않는 고정 값).
const featureReviewCatalogRevision =
    'feedfacefeedfacefeedfacefeedfacefeedfacefeedfacefeedfacefeedface';

/// 백엔드 `_SCHOOLS` 순서와 한글 이름.
const featureReviewSchools = <String, String>{
  'Hyakkiyako': '백귀야행',
  'RedWinter': '붉은겨울',
  'Trinity': '트리니티',
  'Gehenna': '게헨나',
  'Abydos': '아비도스',
  'Millennium': '밀레니엄',
  'Arius': '아리우스',
  'Shanhaijing': '산해경',
  'Valkyrie': '발키리',
  'Highlander': '하이랜더',
  'Wildhunt': '와일드헌트',
};

const featureReviewTierNames = ['초급', '일반', '상급', '최상급'];

/// 백엔드 `_OPARTS`의 아이콘 key(순서 그대로).
const featureReviewOoparts = <String>[
  'Nebra',
  'Phaistos',
  'Wolfsegg',
  'Nimrud',
  'Mandragora',
  'Rohonc',
  'Ether',
  'Antikythera',
  'Voynich',
  'CrystalHaniwa',
  'TotemPole',
  'Baghdad',
  'GoldenFleece',
  'Kikuko',
  'DiscoColgante',
  'AtlantisMedal',
  'RomanDice',
  'Quimbaya',
  'Rocket',
  'WinniStone',
];

/// 백엔드 `_WORKBOOKS` item id(순서 그대로).
const _workbooks = <String>[
  'Item_Icon_WorkBook_PotentialMaxHP',
  'Item_Icon_WorkBook_PotentialAttack',
  'Item_Icon_WorkBook_PotentialHealPower',
];

/// 오파츠 80 · 교본 3 표시명 = 백엔드 `data/inventory/v1/material-names-ko.json` `names`(XB `85b4b032f`).
/// 글자 그대로 옮겼고 `test/nm2_feature_review_names_test.dart`가 원천과 같음을 지킨다(런타임에 원천을 읽지 않는다).
const featureReviewMaterialNamesKo = <String, String>{
  'Item_Icon_Material_Nebra_0': '네브라 디스크 조각',
  'Item_Icon_Material_Nebra_1': '파손된 네브라 디스크',
  'Item_Icon_Material_Nebra_2': '마모된 네브라 디스크',
  'Item_Icon_Material_Nebra_3': '온전한 네브라 디스크',
  'Item_Icon_Material_Phaistos_0': '파에스토스 원반 조각',
  'Item_Icon_Material_Phaistos_1': '파손된 파에스토스 원반',
  'Item_Icon_Material_Phaistos_2': '마모된 파에스토스 원반',
  'Item_Icon_Material_Phaistos_3': '온전한 파에스토스 원반',
  'Item_Icon_Material_Wolfsegg_0': '볼프세크 철광석',
  'Item_Icon_Material_Wolfsegg_1': '볼프세크 철조각',
  'Item_Icon_Material_Wolfsegg_2': '저순도 볼프세크 강철',
  'Item_Icon_Material_Wolfsegg_3': '고순도 볼프세크 강철',
  'Item_Icon_Material_Nimrud_0': '님루드 렌즈 조각',
  'Item_Icon_Material_Nimrud_1': '파손된 님루드 렌즈',
  'Item_Icon_Material_Nimrud_2': '마모된 님루드 렌즈',
  'Item_Icon_Material_Nimrud_3': '온전한 님루드 렌즈',
  'Item_Icon_Material_Mandragora_0': '만드라고라 씨앗',
  'Item_Icon_Material_Mandragora_1': '만드라고라 새싹',
  'Item_Icon_Material_Mandragora_2': '만드라고라 주스',
  'Item_Icon_Material_Mandragora_3': '만드라고라 농축액',
  'Item_Icon_Material_Rohonc_0': '로혼치 사본 페이지',
  'Item_Icon_Material_Rohonc_1': '훼손된 로혼치 사본',
  'Item_Icon_Material_Rohonc_2': '편집된 로혼치 사본',
  'Item_Icon_Material_Rohonc_3': '온전한 로혼치 사본',
  'Item_Icon_Material_Ether_0': '에테르 가루',
  'Item_Icon_Material_Ether_1': '에테르 조각',
  'Item_Icon_Material_Ether_2': '에테르 결정',
  'Item_Icon_Material_Ether_3': '에테르 정수',
  'Item_Icon_Material_Antikythera_0': '안티키테라 장치 조각',
  'Item_Icon_Material_Antikythera_1': '파손된 안티키테라 장치',
  'Item_Icon_Material_Antikythera_2': '마모된 안티키테라 장치',
  'Item_Icon_Material_Antikythera_3': '온전한 안티키테라 장치',
  'Item_Icon_Material_Voynich_0': '보이니치 사본 페이지',
  'Item_Icon_Material_Voynich_1': '훼손된 보이니치 사본',
  'Item_Icon_Material_Voynich_2': '편집된 보이니치 사본',
  'Item_Icon_Material_Voynich_3': '온전한 보이니치 사본',
  'Item_Icon_Material_CrystalHaniwa_0': '수정 하니와 파편',
  'Item_Icon_Material_CrystalHaniwa_1': '파손된 수정 하니와',
  'Item_Icon_Material_CrystalHaniwa_2': '수리된 수정 하니와',
  'Item_Icon_Material_CrystalHaniwa_3': '온전한 수정 하니와',
  'Item_Icon_Material_TotemPole_0': '토템폴 조각',
  'Item_Icon_Material_TotemPole_1': '파손된 토템폴',
  'Item_Icon_Material_TotemPole_2': '수리된 토템폴',
  'Item_Icon_Material_TotemPole_3': '온전한 토템폴',
  'Item_Icon_Material_Baghdad_0': '고대 전지 조각',
  'Item_Icon_Material_Baghdad_1': '파손된 고대 전지',
  'Item_Icon_Material_Baghdad_2': '마모된 고대 전지',
  'Item_Icon_Material_Baghdad_3': '온전한 고대 전지',
  'Item_Icon_Material_GoldenFleece_0': '황금 양털',
  'Item_Icon_Material_GoldenFleece_1': '황금 털실',
  'Item_Icon_Material_GoldenFleece_2': '황금 양모',
  'Item_Icon_Material_GoldenFleece_3': '황금 드레스',
  'Item_Icon_Material_Kikuko_0': '머리가 자라는 인형 조각',
  'Item_Icon_Material_Kikuko_1': '파손된 머리가 자라는 인형',
  'Item_Icon_Material_Kikuko_2': '수리된 머리가 자라는 인형',
  'Item_Icon_Material_Kikuko_3': '온전한 머리가 자라는 인형',
  'Item_Icon_Material_DiscoColgante_0': '디스코 콜간테 조각',
  'Item_Icon_Material_DiscoColgante_1': '파손된 디스코 콜간테',
  'Item_Icon_Material_DiscoColgante_2': '수리된 디스코 콜간테',
  'Item_Icon_Material_DiscoColgante_3': '온전한 디스코 콜간테',
  'Item_Icon_Material_AtlantisMedal_0': '아틀란티스 메달 조각',
  'Item_Icon_Material_AtlantisMedal_1': '파손된 아틀란티스 메달',
  'Item_Icon_Material_AtlantisMedal_2': '마모된 아틀란티스 메달',
  'Item_Icon_Material_AtlantisMedal_3': '온전한 아틀란티스 메달',
  'Item_Icon_Material_RomanDice_0': '로마 12면체 조각',
  'Item_Icon_Material_RomanDice_1': '파손된 로마 12면체',
  'Item_Icon_Material_RomanDice_2': '수리된 로마 12면체',
  'Item_Icon_Material_RomanDice_3': '온전한 로마 12면체',
  'Item_Icon_Material_Quimbaya_0': '킴바야 유물 조각',
  'Item_Icon_Material_Quimbaya_1': '파손된 킴바야 유물',
  'Item_Icon_Material_Quimbaya_2': '수리된 킴바야 유물',
  'Item_Icon_Material_Quimbaya_3': '온전한 킴바야 유물',
  'Item_Icon_Material_Rocket_0': '이스탄불 로켓 조각',
  'Item_Icon_Material_Rocket_1': '파손된 이스탄불 로켓',
  'Item_Icon_Material_Rocket_2': '수리된 이스탄불 로켓',
  'Item_Icon_Material_Rocket_3': '온전한 이스탄불 로켓',
  'Item_Icon_Material_WinniStone_0': '위니페소키 스톤 조각',
  'Item_Icon_Material_WinniStone_1': '파손된 위니페소키 스톤',
  'Item_Icon_Material_WinniStone_2': '마모된 위니페소키 스톤',
  'Item_Icon_Material_WinniStone_3': '온전한 위니페소키 스톤',
  'Item_Icon_WorkBook_PotentialMaxHP': '교양 체육 WB',
  'Item_Icon_WorkBook_PotentialAttack': '교양 사격 WB',
  'Item_Icon_WorkBook_PotentialHealPower': '교양 위생 WB',
};

const _reportNames = ['초급 활동 보고서', '일반 활동 보고서', '상급 활동 보고서', '최상급 활동 보고서'];

const _expItems = <(String, String)>[
  ('Equipment_Icon_Exp_3', '최상급 강화석'),
  ('Equipment_Icon_Exp_2', '상급 강화석'),
  ('Equipment_Icon_Exp_1', '일반 강화석'),
  ('Equipment_Icon_Exp_0', '하급 강화석'),
];

/// 백엔드 `WEAPON_PART_ITEMS`(부위 key, 이름).
const featureReviewWeaponParts = <String, String>{
  'Z': '공이',
  'C': '총열',
  'B': '해머',
  'A': '스프링',
};

/// 백엔드 `EQUIPMENT_SERIES`(아이콘 key → 티어 1~10 이름).
const featureReviewEquipmentSeries = <String, List<String>>{
  'Necklace': [
    '블루투스 목걸이',
    '눈꽃 펜던트',
    '니콜라이 로켓',
    '십자가 초커',
    '도그택',
    '펑크 초커',
    '체인 목걸이',
    '그린리프 목걸이',
    '옥토퍼스 홀더',
    '메모리 네클리스',
  ],
  'Watch': [
    '방수 디지털 시계',
    '가죽 손목 시계',
    '웨이브캣 손목 시계',
    '앤티크 회중 시계',
    '방진 손목 시계',
    '고딕풍 손목 시계',
    '스트릿 패션 시계',
    '로렐라이 손목 시계',
    '다이버 워치',
    '스크린 워치',
  ],
  'Charm': [
    '교통안전 부적',
    '발열팩',
    '페로로의 깃털',
    '십자가',
    '카모 달마',
    '저주 인형',
    '휴대용 탈취제',
    '드림캐쳐 부적',
    '상어 이빨 부적',
    '키캡 토이',
  ],
  'Hairpin': [
    '테니스 헤어밴드',
    '헤어 슈슈',
    '모모 헤어핀',
    '날개 헤어핀',
    '다목적 헤어핀',
    '박쥐 헤어핀',
    '캘리그라피 헤어핀',
    '나뭇잎 헤어핀',
    '앵커 헤어핀',
    '전자파 차단 헤어핀',
  ],
  'Badge': [
    '서벌 금속 배지',
    '마나슬루 펠트 배지',
    '앵그리 아델리 원형 배지',
    '베로니카 자수 배지',
    '카제야마 벨크로 패치',
    '코코데빌 실버 배지',
    '스트릿 배지',
    '로렐라이 배지',
    '하르피아 플렉시블 배지',
    '코인 배지',
  ],
  'Bag': [
    '방수 스포츠백',
    '방한용 크로스백',
    '페로로 백팩',
    '감색 스쿨백',
    '전술 란도셀',
    '데빌 윙 토트백',
    '스트릿 백',
    '버터플라이 숄더백',
    '슬링 드라이백',
    '메탈 케이스',
  ],
  'Shoes': [
    '핑크 스니커즈',
    '어그 부츠',
    '핑키파카 슬리퍼',
    '앤티크 에나멜 로퍼',
    '전술 부츠',
    '펌프스 힐',
    '캐주얼 스니커즈',
    '방수 등산 부츠',
    '아쿠아 샌들',
    '게이밍 슬리퍼',
  ],
  'Gloves': [
    '스포츠용 장갑',
    '니트 벙어리 장갑',
    '페로로 오븐 장갑',
    '가죽 글러브',
    '택티컬 글러브',
    '레이스 글러브',
    '팔 토시 워머',
    '진주 털실 장갑',
    '세일링 글러브',
    '슈퍼 글러브',
  ],
  'Hat': [
    '무지 캡모자',
    '니트 털모자',
    '빅 브라더 페도라',
    '리본 베레모',
    '방탄 헬멧',
    '프릴 미니 햇',
    '버킷 햇',
    '리프 리본 페도라',
    '세일러 햇',
    '게이밍 헬멧',
  ],
};

const _useallNames = <String, String>{
  'Necklace': '목걸이 만능 설계도',
  'Watch': '손목시계 만능 설계도',
  'Charm': '부적 만능 설계도',
  'Hairpin': '헤어핀 만능 설계도',
  'Badge': '배지 만능 설계도',
  'Bag': '가방 만능 설계도',
  'Shoes': '신발 만능 설계도',
  'Gloves': '장갑 만능 설계도',
  'Hat': '모자 만능 설계도',
};

/// 백엔드 `PRESENT_ORDERED_ITEMS`(생성 표, 손대지 않은 순서).
const featureReviewPresents = <(String, String)>[
  ('Item_Icon_Favor_0', '웨이브캣 배게'),
  ('Item_Icon_Favor_1', '페로로 휠 슬라이드'),
  ('Item_Icon_Favor_2', '에이~팟 프로'),
  ('Item_Icon_Favor_3', '금단의 연애 ~허락되지 않아서, 더욱 아름다운 사랑~'),
  ('Item_Icon_Favor_4', '게임 잡지 『히트걸즈』'),
  ('Item_Icon_Favor_5', '체리로즈 립글로즈'),
  ('Item_Icon_Favor_6', '피부까지 투명해지는 BB크림'),
  ('Item_Icon_Favor_7', '밀리터리 3종 위장용 파운데이션'),
  ('Item_Icon_Favor_8', '고급 쿠키 세트'),
  ('Item_Icon_Favor_9', '<총, 귀여움, 청춘>'),
  ('Item_Icon_Favor_10', '천체망원경'),
  ('Item_Icon_Favor_11', '게임걸 컬러 복각판'),
  ('Item_Icon_Favor_12', 'MX-레이션 C형 디저트 맛'),
  ('Item_Icon_Favor_13', '말차맛 라무네'),
  ('Item_Icon_Favor_14', '젤리즈 쿠션'),
  ('Item_Icon_Favor_15', '초절 토끼 탐정 ~안개로 가려진 온천 미끄덩 사건~'),
  ('Item_Icon_Favor_16', 'O-오피트'),
  ('Item_Icon_Favor_17', '매장금의 지도'),
  ('Item_Icon_Favor_18', '코스프레용 뱅뱅이 안경'),
  ('Item_Icon_Favor_19', '세상에서 가장 쓸데없는 기계'),
  ('Item_Icon_Favor_20', '리본이 달린 곰인형'),
  ('Item_Icon_Favor_21', '영화 예매권'),
  ('Item_Icon_Favor_22', '30색 물감 세트'),
  ('Item_Icon_Favor_23', '고전 시집'),
  ('Item_Icon_Favor_24', '귀여운 그릇 세트'),
  ('Item_Icon_Favor_25', '두뇌개발용 퍼즐 큐브'),
  ('Item_Icon_Favor_26', '대형 홀 케이크'),
  ('Item_Icon_Favor_27', '고급 뷔페 초대권'),
  ('Item_Icon_Favor_28', '식충식물 화분'),
  ('Item_Icon_Favor_29', '비싸보이는 금박 욕망의 항아리'),
  ('Item_Icon_Favor_30', '태엽장치 오르골'),
  ('Item_Icon_Favor_31', '자수가 놓인 손수건'),
  ('Item_Icon_Favor_32', '백과사전'),
  ('Item_Icon_Favor_33', '건강보조식품'),
  ('Item_Icon_Favor_34', '여름용 튜브'),
  ('Item_Icon_Favor_Lv2_0', '레이스 베개'),
  ('Item_Icon_Favor_Lv2_1', '스트리트 오브 불량배 1권'),
  ('Item_Icon_Favor_Lv2_2', '사무엘라 <더 비욘드>'),
  ('Item_Icon_Favor_Lv2_3', '고풍스러운 달걀 공예품'),
  ('Item_Icon_Favor_Lv2_4', '밀피유의 정통 파르페'),
  ('Item_Icon_Favor_Lv2_5', '에이~북 레어'),
  ('Item_Icon_Favor_Lv2_6', '세련된 머리빗'),
  ('Item_Icon_Favor_Lv2_7', '영양가득 종합 비타민 젤리'),
  ('Item_Icon_Favor_Lv2_8', '최고급 단풍나무 분재'),
  ('Item_Icon_Favor_Lv2_9', '반짇고리 키트'),
  ('Item_Icon_Favor_Lv2_10', '음악 연주회 입장권'),
  ('Item_Icon_Favor_Lv2_11', '하루 세 번 덤벨 세트'),
  ('Item_Icon_Favor_Lv2_12', '보드 게임 <더 인생>'),
  ('Item_Icon_Favor_Lv2_Special', '싱그러운 꽃다발'),
  ('Item_Icon_Favor_Lv2_Package', '아름다운 꽃다발'),
  ('Item_Icon_Favor_SSR_2', '하츠네 미쿠의 포토 카드'),
  ('Item_Icon_Favor_SSR_1', '반짝이는 꽃다발'),
  ('Item_Icon_Favor_Random', 'Item_Icon_Favor_Random'),
  ('Item_Icon_Favor_Selection', 'Item_Icon_Favor_Selection'),
  ('Item_Icon_Favor_Random_Lv2', 'Item_Icon_Favor_Random_Lv2'),
  ('Item_Icon_Favor_SSR_GL_1', '프랭크 버거 기념카드'),
  ('Item_Icon_Favor_SSR_GL_2', '달콤 커피 기념카드'),
  ('Item_Icon_Favor_SSR_GL_3', '현대백화점 PEER 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_4', '오케스트라 기념 티켓'),
  ('Item_Icon_Favor_SSR_GL_5', '맘스터치 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_6', '이디야커피 기념 티켓'),
  ('Item_Icon_Favor_SSR_GL_7', 'GS25 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_8', '파파존스 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_9', '넥슨 30주년 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_12', '대한적십자사 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_11', '무신사 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_10', '사운드 아카이브 기념 티켓'),
  ('Item_Icon_Favor_SSR_GL_13', 'GS25 기념 도시락'),
  ('Item_Icon_Favor_SSR_GL_14', 'VE WONG 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_15', 'BEARHOUSE 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_16', '맘스터치 기념 세트'),
  ('Item_Icon_Favor_SSR_GL_17', 'CuteBoy 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_18', '롯데시네마 기념 콤보'),
  ('Item_Icon_Favor_SSR_GL_20', 'Anime Expo 기념 카드'),
  ('Item_Icon_Favor_SSR_GL_19', '피크닉 기념 스위트 드링크'),
];

/// 학생 [studentId]의 엘레프 key.
String featureReviewElephKey(String studentId) =>
    'Item_Icon_SecretStone_$studentId';

/// 번들 학생 목록 [students]로 만든 전체 카탈로그(백엔드 순서).
List<InventoryCatalogEntry> featureReviewCatalog(
  List<StudentCatalogEntry> students,
) {
  final rows = <InventoryCatalogEntry>[];
  void add(
    String id,
    String name,
    String category,
    String profile,
    int index, {
    String? school,
    String? family,
    int? tier,
  }) => rows.add(
    InventoryCatalogEntry(
      resourceKey: id,
      itemId: id,
      displayName: name,
      category: category,
      profileId: profile,
      orderIndex: index,
      zeroFillAllowed: true,
      school: school,
      family: family,
      tier: tier,
    ),
  );

  // 장비: 강화석 → 만능 설계도 → 부위별 T10 ~ T2 → 부위별 T1 → 무기 부품(부위마다 T4 ~ T1).
  final equipment = <(String, String, String?, int?)>[
    for (final (id, name) in _expItems)
      (id, name, 'equipment_exp', 4 - int.parse(id.substring(id.length - 1))),
    for (final MapEntry(:key, :value) in _useallNames.entries)
      ('Equipment_Icon_${key}_Useall_Piece', value, 'equipment:$key', null),
    for (final MapEntry(:key, :value) in featureReviewEquipmentSeries.entries)
      for (var tier = 10; tier > 1; tier--)
        (
          'Equipment_Icon_${key}_Tier$tier',
          value[tier - 1],
          'equipment:$key',
          tier,
        ),
    for (final MapEntry(:key, :value) in featureReviewEquipmentSeries.entries)
      ('Equipment_Icon_${key}_Tier1', value[0], 'equipment:$key', 1),
    for (final MapEntry(:key, :value) in featureReviewWeaponParts.entries)
      for (var tier = 4; tier > 0; tier--)
        (
          'Equipment_Icon_WeaponExpGrowth${key}_${tier - 1}',
          '$value T$tier',
          'weapon_exp:$key',
          tier,
        ),
  ];
  for (final (index, (id, name, family, tier)) in equipment.indexed) {
    add(id, name, 'equipment', 'equipment', index, family: family, tier: tier);
  }

  for (final (index, name) in _reportNames.indexed) {
    add(
      'Item_Icon_ExpItem_$index',
      name,
      'activity_report',
      'activity_reports',
      index,
      family: 'activity_report',
      tier: index + 1,
    );
  }

  for (final (profile, prefix, label) in const [
    ('tech_notes', 'Item_Icon_SkillBook', '기술 노트'),
    ('tactical_bd', 'Item_Icon_Material_ExSkill', '전술 교육 BD'),
  ]) {
    var index = 0;
    for (final MapEntry(key: school, value: schoolName)
        in featureReviewSchools.entries) {
      for (var tier = 0; tier < 4; tier++) {
        add(
          '${prefix}_${school}_$tier',
          '$schoolName $label (${featureReviewTierNames[tier]})',
          profile,
          profile,
          index++,
          school: school,
          family: profile,
          tier: tier + 1,
        );
      }
    }
    if (profile == 'tech_notes') {
      add('Item_Icon_SkillBook_Ultimate', '비의서', profile, profile, index);
    }
  }

  var index = 0;
  for (final key in featureReviewOoparts) {
    for (var tier = 0; tier < 4; tier++) {
      final id = 'Item_Icon_Material_${key}_$tier';
      add(
        id,
        featureReviewMaterialNamesKo[id]!,
        'oopart',
        'ooparts',
        index++,
        family: 'oopart:$key',
        tier: tier + 1,
      );
    }
  }
  for (final id in _workbooks) {
    add(
      id,
      featureReviewMaterialNamesKo[id]!,
      'workbook',
      'ooparts',
      index++,
      family: 'workbook:${id.substring('Item_Icon_WorkBook_'.length)}',
    );
  }

  for (final (index, (id, name)) in featureReviewPresents.indexed) {
    add(id, name, 'present', 'presents', index);
  }

  final elephs =
      [
        for (final student in students)
          if (!student.jpOnly)
            ('${student.displayName}의 엘레프', student.studentId),
      ]..sort((a, b) {
        final byName = a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
        return byName != 0 ? byName : a.$2.compareTo(b.$2);
      });
  for (final (index, (name, id)) in elephs.indexed) {
    add(
      featureReviewElephKey(id),
      name,
      'student_eleph',
      'student_elephs',
      index,
    );
  }

  rows
    ..add(
      const InventoryCatalogEntry(
        resourceKey: 'credits',
        itemId: null,
        displayName: '크레딧',
        category: 'credits',
        profileId: 'currencies',
        orderIndex: 0,
        zeroFillAllowed: false,
        school: null,
        family: null,
        tier: null,
      ),
    )
    ..add(
      const InventoryCatalogEntry(
        resourceKey: 'Item_Icon_SecretStone',
        itemId: 'Item_Icon_SecretStone',
        displayName: '엘리그마',
        category: 'eligma',
        profileId: 'currencies',
        orderIndex: 1,
        zeroFillAllowed: false,
        school: null,
        family: null,
        tier: null,
      ),
    );
  return rows;
}
