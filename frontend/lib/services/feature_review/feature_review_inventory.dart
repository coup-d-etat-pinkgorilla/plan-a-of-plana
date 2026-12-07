// MD2: feature-review 검수 시나리오의 계정 상태(학생 · 목표 · 인벤토리)와 7주 스캔 이력.
//
// - 학생: 학생 성장 데이터(보유 128, `design_review/statistics_growth_data.dart`를 import해 재사용) + 에이미(수영복)의 무기
//   레벨 40 · 잠재 HP 0(계획 "전용무기 ★3 · 잠재"의 현재 값).
// - 목표: 활성 계획 문서([featureReviewPlanDocument])에서 Mock 규칙(`mockGoalsFromDocument`)으로 만든 goals v1 —
//   그래서 저장 뒤의 goals와 처음 goals가 같다.
// - 인벤토리: 계획이 쓰는 재화는 필요량 × 비율 표([_ratios], 부족 · 충족 · 과잉이 섞인다), 크레딧은 필요량의 55%.
//   [featureReviewUnknownKeys]는 계획이 쓰지만 항목이 없다(보유 모름). 안 쓰는 품목은 key 해시로 정한 수량(0 포함),
//   엘레프는 계획 학생 + [featureReviewElephOwners]만(JP 전용 학생 · 미보유 학생 엘레프는 항목이 없다).
// - 이력: 지금 기준 47 · 40 · 33 · 26 · 19 · 12 · 5 · 1일 전 인벤토리 스캔 회차(scan profile마다 다른 회차, 모두 47일 전에
//   처음 스캔)와 44 · 30 · 16 · 2일 전 학생 스캔 4회. 재화마다 추세(늘어남 · 줄어듦 · 그대로 · 최근 급감 · 오르내림)를 키
//   해시로 고르고, 소진 예상 · 곧 충분 · 부족이 커지는 중이 보이도록 몇 개를 정해 둔다. 마지막 값 = 지금 수량.
import '../mock_repository_plan.dart';
import '../repository_service.dart';
import '../design_review/statistics_growth_data.dart';
import 'feature_review_catalog.dart';
import 'feature_review_plan.dart';

/// 계획이 쓰지만 보유를 모르는 재화(항목 없음).
const featureReviewUnknownKeys = {
  'Item_Icon_Material_Kikuko_0',
  'Equipment_Icon_Badge_Tier7',
};

/// 확인 필요 표시가 붙은 재화(정렬된 정규 key).
const featureReviewNeedsReviewKeys = [
  'Item_Icon_Favor_12',
  'Item_Icon_Material_Nebra_2',
  'Item_Icon_SkillBook_Abydos_3',
];

/// 엘레프 항목이 있는 계획 밖 보유 학생.
const featureReviewElephOwners = [
  'hina',
  'haruna',
  'izuna',
  'kayoko',
  'hibiki',
  'ayane',
  'ako',
  'hanae',
  'aris',
  'kazusa',
  'koyuki',
  'himari',
  'hare',
  'iroha',
  'makoto',
  'mari',
  'hifumi',
  'ichika',
  'chise',
  'junko',
];

const _ratios = [
  0.42,
  1.1,
  0.78,
  1.8,
  1.0,
  0.25,
  1.3,
  2.4,
  0.6,
  1.05,
  0.9,
  1.6,
];
const _eligma = '1240';

/// 인벤토리 스캔 회차(며칠 전) — scan profile마다.
const featureReviewInventoryScanDays = <String, List<int>>{
  'equipment': [47, 33, 19, 5],
  'activity_reports': [47, 40, 26, 12, 1],
  'tech_notes': [47, 40, 33, 26, 19, 12, 5, 1],
  'tactical_bd': [47, 33, 19, 5, 1],
  'ooparts': [47, 40, 26, 19, 12, 1],
  'presents': [47, 26, 5],
  'student_elephs': [47, 33, 19, 12, 5, 1],
};

/// 학생 스캔(며칠 전, 그 스캔 앞의 값). 스캔 범위에는 값이 바뀌지 않은 학생 둘을 더한다.
const featureReviewStudentScans =
    <(int, Map<String, Map<String, Object>>, List<String>)>[
      (
        44,
        {
          'juri_part_timer': {'level': 30},
          'kaho': {'skill1': 4},
          'akari': {'level': 60},
          'hina': {'skill2': 7},
        },
        ['ako', 'iroha'],
      ),
      (
        30,
        {
          'iori': {'level': 40},
          'azusa_swimsuit': {'level': 20},
          'cherino': {'equip1': 'T5'},
          'koharu_swimsuit': {'level': 75},
          'kasumi': {'level': 78},
        },
        ['hifumi', 'koharu'],
      ),
      (
        16,
        {
          'akane': {'level': 50},
          'aoba': {'ex_skill': 2},
          'kanna': {'level': 50, 'skill1': 7},
          'eimi_swimsuit': {'weapon_star': 1, 'weapon_level': 30},
          'hiyori': {'skill1': 6},
          'aris_maid': {'level': 40},
        },
        ['aris', 'izuna'],
      ),
      (
        2,
        {
          'aru': {'level': 52, 'skill1': 4},
          'hoshino': {'level': 20, 'skill1': 3},
          'chise': {'equip1': 'T6'},
          'izumi': {'level': 68},
          'hasumi': {'student_star': 2},
        },
        ['hina', 'haruka'],
      ),
    ];

int _hash(String text) {
  var value = 0x811c9dc5;
  for (final unit in text.codeUnits) {
    value = ((value ^ unit) * 0x01000193) & 0xffffffff;
  }
  return value;
}

/// 계정 상태의 학생 wire(지금 값).
List<Map<String, dynamic>> featureReviewStudentsWire() => [
  for (final student in statisticsGrowthFixtureStudentsWire())
    if (student['student_id'] == 'eimi_swimsuit')
      {
        ...student,
        'values': {
          ...student['values'] as Map<String, dynamic>,
          'weapon_level': 40,
          'stat_hp': 0,
        },
      }
    else
      student,
];

/// 계획 계산이 받는 현재 학생(`student_id` + 값).
List<Map<String, dynamic>> featureReviewCurrentStudents([
  List<Map<String, dynamic>>? students,
]) => [
  for (final student in students ?? featureReviewStudentsWire())
    {
      'student_id': student['student_id'],
      ...Map<String, dynamic>.from(student['values'] as Map),
    },
];

/// 활성 계획 문서에서 나온 goals v1.
Map<String, dynamic> featureReviewGoalsWire() =>
    mockGoalsFromDocument(featureReviewPlanDocument());

/// 계획 전체 필요량(재화 → 합).
Map<String, int> featureReviewRequiredTotals() => {
  for (final MapEntry(:key, value: students) in featureReviewGoalRequirements(
    currentStudents: featureReviewCurrentStudents(),
    goals: featureReviewGoalsWire(),
  ).entries)
    key: students.values.fold<int>(0, (a, b) => a + b),
};

int _unplanned(String key) {
  final h = _hash(key);
  if (key.startsWith('Item_Icon_Favor_')) return h % 38;
  if (key.startsWith('Item_Icon_WorkBook_')) return h % 14;
  if (key.startsWith('Item_Icon_Material_ExSkill_')) return h % 55;
  if (key.startsWith('Item_Icon_SkillBook_')) return h % 70;
  if (key.startsWith('Item_Icon_Material_')) return h % 90;
  if (key.startsWith('Item_Icon_SecretStone_')) return h % 240;
  if (key.startsWith('Equipment_Icon_WeaponExpGrowth')) return h % 60;
  if (key.startsWith('Equipment_Icon_Exp_')) return 50 + h % 400;
  if (key.endsWith('_Useall_Piece')) return h % 5;
  if (key.startsWith('Equipment_Icon_')) return h % 48;
  if (key.startsWith('Item_Icon_ExpItem_')) return 200 + h % 900;
  return h % 30;
}

/// 지금 인벤토리(key → 수량 문자열, 카탈로그 순서와 무관한 key 순).
Map<String, String> featureReviewOwned() {
  final required = featureReviewRequiredTotals();
  final planned = required.keys.where((key) => key != 'credits').toList()
    ..sort();
  final owned = <String, String>{};
  for (final item in featureReviewCatalog(const [])) {
    final key = item.resourceKey;
    if (key == 'credits' || featureReviewUnknownKeys.contains(key)) continue;
    if (key == 'Item_Icon_SecretStone') {
      owned[key] = _eligma;
    } else if (required.containsKey(key)) {
      owned[key] =
          '${(required[key]! * _ratios[planned.indexOf(key) % _ratios.length]).round()}';
    } else {
      owned[key] = '${_unplanned(key)}';
    }
  }
  for (final student in [
    ...featureReviewPlanStudents.keys,
    ...featureReviewElephOwners,
  ]) {
    final key = featureReviewElephKey(student);
    if (featureReviewUnknownKeys.contains(key)) continue;
    owned[key] = required.containsKey(key)
        ? '${(required[key]! * _ratios[planned.indexOf(key) % _ratios.length]).round()}'
        : '${_unplanned(key)}';
  }
  owned['credits'] =
      '${((required['credits'] ?? 0) * 0.55 / 10000).round() * 10000}';
  return owned;
}

String _profile(String key) {
  if (key.startsWith('Equipment_Icon_')) return 'equipment';
  if (key.startsWith('Item_Icon_ExpItem_')) return 'activity_reports';
  if (key.startsWith('Item_Icon_SkillBook_')) return 'tech_notes';
  if (key.startsWith('Item_Icon_Material_ExSkill_')) return 'tactical_bd';
  if (key.startsWith('Item_Icon_Material_') ||
      key.startsWith('Item_Icon_WorkBook_')) {
    return 'ooparts';
  }
  if (key.startsWith('Item_Icon_Favor_')) return 'presents';
  if (key.startsWith('Item_Icon_SecretStone_')) return 'student_elephs';
  return 'currencies';
}

/// 정해 둔 추세: 소진 예상(3주 안에 0) 두 개.
const featureReviewDepletingKeys = {
  'Item_Icon_SkillBook_Gehenna_2',
  'Item_Icon_Material_Nebra_1',
};

/// 재화 하나의 회차별 수량(오래된 것부터, 마지막 = [current]).
List<int> _series(
  String key,
  int current,
  int? required,
  int rounds,
  String pattern,
) {
  final step = switch (pattern) {
    'deplete' => (current / 3).ceil().clamp(1, 1 << 30),
    'catchup' => (((required ?? current) - current) / 3).ceil().clamp(
      1,
      1 << 30,
    ),
    _ => (current * 0.07).round().clamp(1, 1 << 30),
  };
  return [
    for (var i = 0; i < rounds; i++)
      () {
        final back = rounds - 1 - i;
        final value = switch (pattern) {
          'farm' || 'catchup' => current - step * back,
          'spend' || 'deplete' => current + step * back,
          'drop' => back == 0 ? current : current + (current * 0.6).round() + 5,
          'zigzag' =>
            back == 0 ? current : current + (back.isEven ? step : -step),
          _ => current,
        };
        return value < 0 ? 0 : value;
      }(),
  ];
}

/// 재화마다 추세 이름. 부족한 계획 재화 중 앞 두 개는 곧 충분(늘어남), 다음 두 개는 부족이 커지는 중(줄어듦)이다.
Map<String, String> featureReviewPatterns(Map<String, String> owned) {
  final required = featureReviewRequiredTotals();
  const cycle = [
    'farm',
    'spend',
    'flat',
    'farm',
    'zigzag',
    'drop',
    'flat',
    'farm',
  ];
  final patterns = <String, String>{
    for (final key in owned.keys)
      key: featureReviewDepletingKeys.contains(key)
          ? 'deplete'
          : cycle[_hash(key) % cycle.length],
  };
  final short = [
    for (final key in (required.keys.toList()..sort()))
      if (key != 'credits' &&
          owned.containsKey(key) &&
          !featureReviewDepletingKeys.contains(key) &&
          int.parse(owned[key]!) < required[key]!)
        key,
  ];
  for (final (index, key) in short.take(4).indexed) {
    patterns[key] = index < 2 ? 'catchup' : 'spend';
  }
  return patterns;
}

/// 시나리오 "지금"에서 [days]일 전 [hour]:[minute](지역 시각).
DateTime _at(DateTime now, int days, int hour, int minute) {
  final day = now.subtract(Duration(days: days));
  return DateTime(day.year, day.month, day.day, hour, minute);
}

/// 계정 상태 wire.
Map<String, dynamic> featureReviewStateWire({
  required String profileId,
  required int revision,
  required Map<String, String> owned,
  List<Map<String, dynamic>>? students,
}) => {
  'profile_id': profileId,
  'revision': revision,
  'students': students ?? featureReviewStudentsWire(),
  'inventory': {
    'version': 1,
    'entries': [
      for (final MapEntry(:key, :value) in owned.entries)
        {
          'key': key,
          'item_id': key == 'credits' ? null : key,
          'quantity': value,
        },
    ],
  },
  'goals': featureReviewGoalsWire(),
};

/// 이력과 그 끝 revision(= 계정 상태 revision).
({RepositoryCurrentHistory history, int revision}) featureReviewHistory({
  required String profileId,
  required DateTime now,
}) {
  final current = featureReviewOwned();
  final required = featureReviewRequiredTotals();
  final patterns = featureReviewPatterns(current);

  // 재화마다 그 profile 회차의 수량.
  final series = <String, Map<int, int>>{};
  for (final MapEntry(:key, :value) in current.entries) {
    final days = featureReviewInventoryScanDays[_profile(key)];
    if (days == null) continue;
    final values = _series(
      key,
      int.parse(value),
      required[key],
      days.length,
      patterns[key]!,
    );
    series[key] = {for (final (index, day) in days.indexed) day: values[index]};
  }

  // 학생: 뒤에서부터 각 스캔 앞의 값을 덮어 쓴다.
  final studentsNow = featureReviewStudentsWire();
  final studentStates = <List<Map<String, dynamic>>>[studentsNow];
  for (final (_, before, _) in featureReviewStudentScans.reversed) {
    final after = studentStates.first;
    studentStates.insert(0, [
      for (final student in after)
        before.containsKey(student['student_id'])
            ? {
                ...student,
                'values': {
                  ...student['values'] as Map<String, dynamic>,
                  ...before[student['student_id']]!,
                },
              }
            : student,
    ]);
  }

  // 시간 순 사건: (시각, 며칠 전, 인벤토리 profile 또는 학생 스캔 번호).
  final events = <(DateTime, int, String?, int?)>[
    for (final (index, MapEntry(key: profile, value: days))
        in featureReviewInventoryScanDays.entries.indexed)
      for (final day in days)
        (_at(now, day, 21, index * 3), day, profile, null),
    for (final (index, (day, _, _)) in featureReviewStudentScans.indexed)
      (_at(now, day, 20 + index % 3, 10 + index * 7), day, null, index),
  ]..sort((a, b) => a.$1.compareTo(b.$1));

  final owned = <String, String>{
    for (final MapEntry(:key, :value) in current.entries)
      key: series[key] == null ? value : '${series[key]!.values.first}',
  };
  var students = studentStates.first;
  var before = RepositoryState.fromWire(
    featureReviewStateWire(
      profileId: profileId,
      revision: 0,
      owned: owned,
      students: students,
    ),
  );
  var history = RepositoryCurrentHistory.empty(legacy: before);
  for (final (at, day, profile, studentScan) in events) {
    final List<String> keys;
    final List<String> studentIds;
    if (profile != null) {
      keys = [
        for (final MapEntry(:key, value: values) in series.entries)
          if (_profile(key) == profile && values.containsKey(day)) key,
      ];
      for (final key in keys) {
        owned[key] = '${series[key]![day]}';
      }
      studentIds = const [];
    } else {
      final (_, changed, unchanged) = featureReviewStudentScans[studentScan!];
      students = studentStates[studentScan + 1];
      keys = const [];
      studentIds = [...changed.keys, ...unchanged];
    }
    final after = RepositoryState.fromWire(
      featureReviewStateWire(
        profileId: profileId,
        revision: before.revision + 1,
        owned: owned,
        students: students,
      ),
    );
    history = history.appendScan(
      before,
      after,
      at,
      rawScanKind: profile == null ? 'student' : 'inventory',
      rawInventoryScanProfile: profile,
      scanContext: {
        'session_id':
            'feature-review-${profile ?? 'student'}-${before.revision + 1}',
        'generation': 1,
        'candidate_id': 'feature-review-candidate-${before.revision + 1}',
        'candidate_revision': 0,
      },
      studentIds: studentIds,
      resourceKeys: keys,
    );
    before = after;
  }
  for (final MapEntry(:key, :value) in current.entries) {
    if (owned[key] != value) {
      throw StateError('feature-review history must end at $key=$value');
    }
  }
  return (history: history, revision: before.revision);
}
