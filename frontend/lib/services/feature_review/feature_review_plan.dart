// MD2: feature-review 검수 시나리오의 활성 계획 문서와 비용 규칙.
//
// 계획 학생 12명(보유 학생, 9개 학교) · 페이즈 4 · 단계 19. 단계 목표는 학생마다 누적이다(뒤 단계가 앞 단계 목표를
// 그대로 들고 간다 — 문서 검사 "stage regresses"). 비용은 아래 단계별 규칙으로 정한다: 값 하나를 올릴 때마다 그 값의
// 비용을 더하므로, 단계 비용의 합 = 현재 → 마지막 목표 비용이다. 그래서 인벤토리 · 통계의 부족 계산(goals v1 →
// [featureReviewShortages])과 활성 문서 계산([featureReviewProjection])이 같은 재화 · 같은 필요량을 준다(문서를 바꿔도
// 같다). 규칙 값은 게임 수치처럼 보이게 고른 검수 값이지 백엔드 `planning_calc`의 실제 비용표가 아니다.
// - 레벨: 단계마다 크레딧 · 활동 보고서(40 이하 일반, 70 이하 상급, 그 위 최상급).
// - EX: 학교 BD(레벨 v → 티어 v−1) · 학생 오파츠 두 계열 · 크레딧. 스킬: 학교 기술 노트(2 · 3 초급 … 8 · 9 최상급,
//   10 비의서) · 오파츠 · 크레딧(5천 ~ 400만).
// - 장비 티어: 부위 설계도(그 티어) · 강화석 · 크레딧. 성급: 엘레프 30 · 80 · 100 · 120. 전용무기 ★: 엘레프 120 · 180 · 250.
//   무기 레벨: 학생 무기 부품. 잠재(HP): Max HP 교본.
// - 현재 값을 모르는 항목은 비용을 세지 않는다(Mock MC1 규칙과 같은 원칙).
import '../../ui/models/planning_models.dart';
import 'feature_review_catalog.dart';

/// 계획 학생 메타(번들 학생 목록과 같은 값 — 시험이 확인한다): 학교 key, 장비 부위 3, 오파츠 두 계열, 무기 부품.
typedef FeatureReviewPlanStudent = ({
  String school,
  List<String> equipment,
  (String, String) ooparts,
  String weaponPart,
});

const featureReviewPlanStudents = <String, FeatureReviewPlanStudent>{
  'hoshino': (
    school: 'Abydos',
    equipment: ['Shoes', 'Bag', 'Charm'],
    ooparts: ('Nebra', 'Phaistos'),
    weaponPart: 'C',
  ),
  'aru': (
    school: 'Gehenna',
    equipment: ['Hat', 'Hairpin', 'Watch'],
    ooparts: ('Wolfsegg', 'Nimrud'),
    weaponPart: 'B',
  ),
  'iori': (
    school: 'Gehenna',
    equipment: ['Hat', 'Hairpin', 'Watch'],
    ooparts: ('Nebra', 'Rohonc'),
    weaponPart: 'A',
  ),
  'kaho': (
    school: 'Hyakkiyako',
    equipment: ['Hat', 'Hairpin', 'Watch'],
    ooparts: ('Ether', 'Antikythera'),
    weaponPart: 'Z',
  ),
  'azusa_swimsuit': (
    school: 'Trinity',
    equipment: ['Gloves', 'Hairpin', 'Watch'],
    ooparts: ('Voynich', 'CrystalHaniwa'),
    weaponPart: 'A',
  ),
  'hiyori': (
    school: 'Arius',
    equipment: ['Gloves', 'Bag', 'Watch'],
    ooparts: ('TotemPole', 'Baghdad'),
    weaponPart: 'C',
  ),
  'kanna': (
    school: 'Valkyrie',
    equipment: ['Gloves', 'Badge', 'Watch'],
    ooparts: ('GoldenFleece', 'Kikuko'),
    weaponPart: 'B',
  ),
  'aoba': (
    school: 'Highlander',
    equipment: ['Shoes', 'Bag', 'Charm'],
    ooparts: ('DiscoColgante', 'AtlantisMedal'),
    weaponPart: 'Z',
  ),
  'akane': (
    school: 'Millennium',
    equipment: ['Shoes', 'Hairpin', 'Necklace'],
    ooparts: ('Rocket', 'WinniStone'),
    weaponPart: 'A',
  ),
  'cherino': (
    school: 'RedWinter',
    equipment: ['Shoes', 'Badge', 'Watch'],
    ooparts: ('Nebra', 'Wolfsegg'),
    weaponPart: 'C',
  ),
  'juri_part_timer': (
    school: 'Gehenna',
    equipment: ['Shoes', 'Bag', 'Charm'],
    ooparts: ('Nebra', 'Mandragora'),
    weaponPart: 'Z',
  ),
  'eimi_swimsuit': (
    school: 'Millennium',
    equipment: ['Shoes', 'Bag', 'Necklace'],
    ooparts: ('Phaistos', 'Nimrud'),
    weaponPart: 'B',
  ),
};

/// 단계 하나: 학생, 단계 이름, 이 단계에서 올리는 목표(앞 단계 목표 위에 덮는다).
typedef FeatureReviewStage = (
  String student,
  String name,
  Map<String, int> targets,
);

Map<String, int> _same(List<String> keys, int value) => {
  for (final key in keys) key: value,
};

const _skills = ['skill1', 'skill2', 'skill3'];
const _equipment = ['equip1_tier', 'equip2_tier', 'equip3_tier'];

/// 페이즈 4(이름, 단계).
final featureReviewPhases = <(String, List<FeatureReviewStage>)>[
  (
    '기초 다지기',
    [
      ('hoshino', '레벨 70', {'level': 70}),
      ('azusa_swimsuit', '레벨 70', {'level': 70}),
      ('juri_part_timer', '레벨 70', {'level': 70}),
      ('iori', '레벨 80', {'level': 80}),
    ],
  ),
  (
    '스킬 올리기',
    [
      ('aru', '스킬 7 · EX 4', {..._same(_skills, 7), 'ex_skill': 4}),
      ('kaho', '스킬 7', _same(_skills, 7)),
      (
        'hiyori',
        'EX 5 · 스킬 7',
        {'ex_skill': 5, 'skill1': 9, 'skill2': 7, 'skill3': 7},
      ),
      (
        'kanna',
        'EX 4 · 스킬 7',
        {'ex_skill': 4, 'skill1': 9, 'skill2': 7, 'skill3': 7},
      ),
      ('hoshino', '스킬 6', {..._same(_skills, 6), 'ex_skill': 3}),
    ],
  ),
  (
    '장비 · 성급',
    [
      ('cherino', '장비 T8 · 스킬 7', {..._same(_equipment, 8), 'skill2': 7}),
      ('aoba', '장비 T7 · 성급 3', {..._same(_equipment, 7), 'student_star': 3}),
      (
        'akane',
        '장비 T7 · 스킬 7',
        {..._same(_equipment, 7), 'skill2': 7, 'skill3': 7},
      ),
      (
        'iori',
        '성급 3 · 장비 T6',
        {..._same(_equipment, 6), 'student_star': 3, 'skill1': 5},
      ),
      (
        'azusa_swimsuit',
        '성급 3 · 스킬 5',
        {..._same(_skills, 5), 'ex_skill': 3, 'student_star': 3},
      ),
      ('juri_part_timer', '장비 T6', {..._same(_equipment, 6), 'ex_skill': 3}),
    ],
  ),
  (
    '마무리',
    [
      (
        'hoshino',
        '레벨 90 · 스킬 M',
        {
          'level': 90,
          ..._same(_skills, 10),
          'ex_skill': 5,
          ..._same(_equipment, 8),
          'student_star': 5,
        },
      ),
      (
        'aru',
        '레벨 90 · 성급 5',
        {'level': 90, ..._same(_skills, 10), 'student_star': 5},
      ),
      (
        'eimi_swimsuit',
        '전용무기 ★3 · 잠재',
        {'weapon_star': 3, 'weapon_level': 50, 'stat_hp': 10},
      ),
      ('kaho', '성급 4 · 장비 T7', {..._same(_equipment, 7), 'student_star': 4}),
    ],
  ),
];

/// 활성 계획 문서(v2 · kind=plan). 단계 id는 `fr-<학생>-<페이즈 번호>`다.
PlanningDocument featureReviewPlanDocument() {
  final carried = <String, Map<String, int>>{};
  final phases = <PlanningDocumentPhase>[];
  for (final (index, (name, stages)) in featureReviewPhases.indexed) {
    phases.add(
      PlanningDocumentPhase(
        id: 'fr-phase-${index + 1}',
        name: name,
        stages: [
          for (final (student, stageName, targets) in stages)
            () {
              final next = carried[student] = {
                ...?carried[student],
                ...targets,
              };
              return PlanningDocumentStage(
                id: 'fr-$student-${index + 1}',
                studentId: student,
                name: stageName,
                targets: {
                  for (final key in planningDocumentTargetKeys) key: next[key],
                },
              );
            }(),
        ],
      ),
    );
  }
  return PlanningDocument(
    id: 'active-plan',
    name: '활성 계획',
    kind: PlanningDocumentKind.plan,
    version: 2,
    goalMetadata: {
      for (final student in carried.keys)
        student: PlanningGoalMetadata(
          favorite: student == 'hoshino' || student == 'aru',
          notes: '',
        ),
    },
    phases: phases,
  );
}

const _skillCredits = {
  2: 5000,
  3: 7500,
  4: 60000,
  5: 90000,
  6: 300000,
  7: 450000,
  8: 1500000,
  9: 2400000,
  10: 4000000,
};
const _skillNotes = {
  2: (0, 5),
  3: (0, 8),
  4: (1, 5),
  5: (1, 8),
  6: (2, 5),
  7: (2, 8),
  8: (3, 12),
  9: (3, 15),
};
// 스킬 레벨 → 오파츠(계열 0 · 1, 티어 0 ~ 3, 수량).
const _skillOoparts = <int, List<(int, int, int)>>{
  3: [(0, 0, 5)],
  4: [(0, 0, 8), (1, 0, 5)],
  5: [(0, 1, 5), (1, 0, 8)],
  6: [(0, 1, 8), (1, 1, 5)],
  7: [(0, 2, 5), (1, 1, 8)],
  8: [(0, 2, 8), (1, 2, 5)],
  9: [(0, 3, 8), (1, 2, 8)],
};
const _exCredits = {2: 80000, 3: 500000, 4: 3000000, 5: 10000000};
const _exOoparts = <int, List<(int, int, int)>>{
  3: [(0, 1, 12)],
  4: [(0, 2, 12), (1, 1, 12)],
  5: [(0, 3, 8), (1, 2, 12)],
};
const _blueprints = {
  2: 5,
  3: 10,
  4: 15,
  5: 20,
  6: 25,
  7: 30,
  8: 40,
  9: 45,
  10: 50,
};
const _starElephs = {2: 30, 3: 80, 4: 100, 5: 120};
const _starCredits = {2: 10000, 3: 40000, 4: 200000, 5: 1000000};
const _weaponElephs = {2: 120, 3: 180, 4: 250};
const _weaponCredits = {2: 1500000, 3: 2000000, 4: 3000000};

/// 학생 상태 값(`equip1: "T5"` 등)을 목표 key 공간으로 옮긴다. 모르는 값은 넣지 않는다.
Map<String, int> featureReviewProgress(Map<String, dynamic> current) {
  final progress = <String, int>{};
  for (final key in planningDocumentTargetKeys) {
    final tier = key.endsWith('_tier') && key != 'equip4_tier';
    final raw = tier ? current[key.substring(0, key.length - 5)] : current[key];
    if (tier) {
      final match = RegExp(r'^T(\d+)$').firstMatch('${raw ?? ''}');
      if (match != null) progress[key] = int.parse(match.group(1)!);
    } else if (raw is int) {
      progress[key] = raw;
    }
  }
  return progress;
}

/// [student]의 값을 [from]에서 [to]로 올리는 비용(재화 key → 수량, 크레딧 포함). 계획 학생이 아니면 빈 표.
Map<String, int> featureReviewStepCost(
  String student,
  Map<String, int> from,
  Map<String, int?> to,
) {
  final meta = featureReviewPlanStudents[student];
  final cost = <String, int>{};
  if (meta == null) return cost;
  void add(String key, int amount) => cost[key] = (cost[key] ?? 0) + amount;
  void oopart(int family, int tier, int amount) => add(
    'Item_Icon_Material_${family == 0 ? meta.ooparts.$1 : meta.ooparts.$2}_$tier',
    amount,
  );
  void steps(String key, void Function(int value) price) {
    final start = from[key];
    final end = to[key];
    if (start == null || end == null) return;
    for (var value = start + 1; value <= end; value++) {
      price(value);
    }
  }

  steps('level', (value) {
    add('credits', 1500 * value);
    add(
      'Item_Icon_ExpItem_${value <= 40
          ? 1
          : value <= 70
          ? 2
          : 3}',
      value <= 70 ? 2 : 3,
    );
  });
  steps('ex_skill', (value) {
    add('credits', _exCredits[value]!);
    add(
      'Item_Icon_Material_ExSkill_${meta.school}_${value - 2}',
      value == 5 ? 8 : 12,
    );
    for (final (family, tier, amount)
        in _exOoparts[value] ?? const <(int, int, int)>[]) {
      oopart(family, tier, amount);
    }
  });
  for (final skill in _skills) {
    steps(skill, (value) {
      add('credits', _skillCredits[value]!);
      final notes = _skillNotes[value];
      if (notes == null) {
        add('Item_Icon_SkillBook_Ultimate', 1);
      } else {
        add('Item_Icon_SkillBook_${meta.school}_${notes.$1}', notes.$2);
      }
      for (final (family, tier, amount)
          in _skillOoparts[value] ?? const <(int, int, int)>[]) {
        oopart(family, tier, amount);
      }
    });
  }
  for (final (slot, key) in _equipment.indexed) {
    steps(key, (value) {
      add('credits', 5000 * value * value);
      add(
        'Equipment_Icon_${meta.equipment[slot]}_Tier$value',
        _blueprints[value]!,
      );
      if (value <= 3) {
        add('Equipment_Icon_Exp_1', 10 * value);
      } else if (value <= 5) {
        add('Equipment_Icon_Exp_2', 4 * value);
      } else {
        add('Equipment_Icon_Exp_3', 3 * value);
      }
    });
  }
  steps('student_star', (value) {
    add('credits', _starCredits[value]!);
    add(featureReviewElephKey(student), _starElephs[value]!);
  });
  steps('weapon_star', (value) {
    add('credits', _weaponCredits[value]!);
    add(featureReviewElephKey(student), _weaponElephs[value]!);
  });
  steps('weapon_level', (value) {
    add('credits', 10000 * value);
    final tier = value <= 20
        ? 0
        : value <= 30
        ? 1
        : value <= 40
        ? 2
        : 3;
    add('Equipment_Icon_WeaponExpGrowth${meta.weaponPart}_$tier', 2);
  });
  steps('stat_hp', (value) {
    add('credits', 50000 * value);
    add(
      'Item_Icon_WorkBook_PotentialMaxHP',
      value <= 10
          ? 1
          : value <= 20
          ? 2
          : 3,
    );
  });
  return cost;
}

/// 재화 이름 · 분류 찾기(카탈로그에 없으면 key 그대로 · `unresolved`).
typedef FeatureReviewResourceMeta =
    (String name, String category) Function(String key);

int? _owned(Map<String, dynamic> inventory, String key) {
  for (final raw in inventory['entries'] as List? ?? const []) {
    final entry = raw as Map;
    if ((entry['item_id'] ?? entry['key']) == key) {
      final quantity = entry['quantity'];
      return quantity == null ? null : int.parse(quantity as String);
    }
  }
  return null;
}

Map<String, Map<String, int>> _progressByStudent(
  List<Map<String, dynamic>> currentStudents,
) => {
  for (final student in currentStudents)
    student['student_id'] as String: featureReviewProgress(student),
};

/// 계획 전체 필요량(goals v1 [goals]의 목표 → 재화 → 학생별 수량). 부족 계산 · 시험이 쓴다.
Map<String, Map<String, int>> featureReviewGoalRequirements({
  required List<Map<String, dynamic>> currentStudents,
  required Map<String, dynamic> goals,
}) {
  final progress = _progressByStudent(currentStudents);
  final result = <String, Map<String, int>>{};
  for (final raw in goals['goals'] as List? ?? const []) {
    final goal = Map<String, dynamic>.from(raw as Map);
    final student = goal['student_id'] as String;
    final targets = <String, int?>{
      for (final key in planningDocumentTargetKeys)
        key:
            goal[key == 'student_star' ? 'target_star' : 'target_$key'] as int?,
    };
    final cost = featureReviewStepCost(
      student,
      progress[student] ?? const {},
      targets,
    );
    for (final MapEntry(:key, :value) in cost.entries) {
      if (value > 0) (result[key] ??= {})[student] = value;
    }
  }
  return result;
}

/// 부족 계산(`calculateShortages`) 행 wire 재료: 재화 key → (필요, 보유, 부족, 학생).
List<
  ({String key, int required, int? owned, int? shortage, List<String> students})
>
featureReviewShortages({
  required List<Map<String, dynamic>> currentStudents,
  required Map<String, dynamic> goals,
  required Map<String, dynamic> inventory,
}) => [
  for (final MapEntry(:key, value: students) in featureReviewGoalRequirements(
    currentStudents: currentStudents,
    goals: goals,
  ).entries)
    () {
      final required = students.values.fold<int>(0, (a, b) => a + b);
      final owned = _owned(inventory, key);
      return (
        key: key,
        required: required,
        owned: owned,
        shortage: owned == null
            ? null
            : (owned >= required ? 0 : required - owned),
        students: students.keys.toList(),
      );
    }(),
];

/// 문서 계산 응답(백엔드 `calculate_document_projection`과 같은 키 · 같은 차감 규칙: 단계 순서대로 보유량을 깎고,
/// 재화마다 처음 모자라는 단계가 병목이다). 단계 비용은 학생의 앞 단계(없으면 현재 값)에서 이 단계 목표까지다.
Map<String, dynamic> featureReviewProjection({
  required List<Map<String, dynamic>> currentStudents,
  required Map<String, dynamic> inventory,
  required Map<String, dynamic> document,
  required FeatureReviewResourceMeta meta,
}) {
  final progress = _progressByStudent(currentStudents);
  final remaining = <String, int?>{};
  final known = <String>{};
  int? ownedAt(String key) {
    if (known.add(key)) remaining[key] = _owned(inventory, key);
    return remaining[key];
  }

  Map<String, dynamic> resource(String key, int required) {
    final (name, category) = meta(key);
    return {
      'resource_key': key,
      'item_id': key == 'credits' ? null : key,
      'display_name': name,
      'category': category,
      'required': required,
    };
  }

  final stageResults = <Map<String, dynamic>>[];
  final phaseResults = <Map<String, dynamic>>[];
  final bottlenecks = <Map<String, dynamic>>[];
  final affected = <String, List<String>>{};
  final totals = <String, int>{};
  final phases = document['phases'] as List? ?? const [];
  for (final (index, rawPhase) in phases.indexed) {
    final phase = Map<String, dynamic>.from(rawPhase as Map);
    final phaseRequired = <String, int>{};
    final phaseAffected = <String, List<String>>{};
    final entry = <String, int?>{};
    final stageIds = <String>[];
    var phaseCredits = 0;
    final stages = phase['stages'] as List? ?? const [];
    for (final (step, rawStage) in stages.indexed) {
      final stage = Map<String, dynamic>.from(rawStage as Map);
      final stageId = stage['stage_id'] as String;
      final student = stage['student_id'] as String;
      stageIds.add(stageId);
      final targets = Map<String, int?>.from(stage['targets'] as Map);
      final before = progress[student] ?? const <String, int>{};
      final cost = featureReviewStepCost(student, before, targets);
      progress[student] = {
        ...before,
        for (final MapEntry(:key, :value) in targets.entries)
          if (value != null && before.containsKey(key) && value > before[key]!)
            key: value,
      };
      final rows = <Map<String, dynamic>>[];
      for (final MapEntry(:key, value: required) in cost.entries) {
        if (required <= 0) continue;
        affected.putIfAbsent(key, () => []).add(stageId);
        phaseAffected.putIfAbsent(key, () => []).add(stageId);
        phaseRequired[key] = (phaseRequired[key] ?? 0) + required;
        totals[key] = (totals[key] ?? 0) + required;
        final have = ownedAt(key);
        entry.putIfAbsent(key, () => have);
        final shortage = have == null
            ? null
            : (required - have).clamp(0, required);
        rows.add({
          ...resource(key, required),
          'owned_at_entry': have,
          'shortage_at_entry': shortage,
        });
        if (have != null) {
          remaining[key] = (have - required).clamp(0, have);
          if ((shortage ?? 0) > 0 &&
              !bottlenecks.any((row) => row['resource_key'] == key)) {
            final (name, category) = meta(key);
            bottlenecks.add({
              'resource_key': key,
              'item_id': key == 'credits' ? null : key,
              'display_name': name,
              'category': category,
              'remaining_at_entry': have,
              'required_at_entry': required,
              'shortage': shortage,
              'phase_id': phase['phase_id'],
              'phase_number': index + 1,
              'stage_id': stageId,
              'student_id': student,
              'student_step': step + 1,
              'stage_name': stage['name'],
            });
          }
        }
      }
      final credits = cost['credits'] ?? 0;
      phaseCredits += credits;
      stageResults.add({
        'stage_id': stageId,
        'phase_id': phase['phase_id'],
        'student_id': student,
        'name': stage['name'],
        'cost': {'credits': credits},
        'resources': rows,
      });
    }
    phaseResults.add({
      'phase_id': phase['phase_id'],
      'name': phase['name'],
      'stage_ids': stageIds,
      'cost': {'credits': phaseCredits},
      'resources': [
        for (final MapEntry(:key, value: required) in phaseRequired.entries)
          {
            ...resource(key, required),
            'owned': entry[key],
            'shortage': entry[key] == null
                ? null
                : (required - entry[key]!).clamp(0, required),
            'affected_stage_ids': phaseAffected[key],
          },
      ],
    });
  }
  for (final row in bottlenecks) {
    row['affected_stage_ids'] = affected[row['resource_key']];
  }
  return {
    'document_id': document['document_id'],
    'kind': document['kind'],
    'stage_results': stageResults,
    'phase_results': phaseResults,
    'overall': {
      'cost': {'credits': totals['credits'] ?? 0},
      'resources': [
        for (final MapEntry(:key, value: required) in totals.entries)
          () {
            final owned = _owned(inventory, key);
            return {
              ...resource(key, required),
              'owned': owned,
              'shortage': owned == null
                  ? null
                  : (required - owned).clamp(0, required),
              'affected_stage_ids': affected[key],
            };
          }(),
      ],
    },
    'bottlenecks': bottlenecks,
    'warnings': <String>[],
  };
}
