import '../../services/app_service.dart';
import '../../services/scanner_service.dart';

/// 학생 스캔 결과 검토의 순수 규칙(FE8-f1). 위젯 상태 없이 후보 · 값만 받아 계산한다.
/// 검토 화면(지금 `ScanStudentReviewWorkspace`, 뒤에 FE8-g4 검토 보드)이 같은 규칙을 쓴다.

/// 문제로 보지 않는 근거 상태.
const Set<String> scanStudentSafeEvidenceStatuses = {
  'ok',
  'inferred',
  'skipped',
  'verified',
  'deferred',
  'shadow',
};

/// 레벨 90 · 5성 이상이면 비교 표에 늘 넣는 잠재 능력 필드.
const Set<String> scanStudentPotentialFields = {
  'stat_hp',
  'stat_atk',
  'stat_heal',
};

/// 확정 학생 값 필드(`backend/core/repository_dto.py` `CONFIRMED_STUDENT_VALUE_FIELDS`).
const Set<String> scanStudentConfirmedValueFields = {
  'level',
  'bond_rank',
  'student_star',
  'weapon_state',
  'weapon_star',
  'weapon_level',
  'ex_skill',
  'skill1',
  'skill2',
  'skill3',
  'equip1',
  'equip2',
  'equip3',
  'equip4',
  'equip1_level',
  'equip2_level',
  'equip3_level',
  'combat_hp',
  'combat_atk',
  'combat_def',
  'combat_heal',
  'form_combat_stats',
  'stat_hp',
  'stat_atk',
  'stat_heal',
};

/// 백엔드가 글자 또는 null로 받는 확정 필드(`_STRING_FIELDS`).
const Set<String> scanStudentStringFields = {
  'weapon_state',
  'equip1',
  'equip2',
  'equip3',
  'equip4',
};

/// 백엔드가 사전으로 받는 확정 필드(`_DICT_FIELDS`).
const Set<String> scanStudentDictFields = {'form_combat_stats'};

/// 원래 값이 정수가 아니어도 정수로만 받는 필드: 글자 · 사전 필드가 아닌 확정 필드(백엔드는 정수 또는 null만 받는다).
final Set<String> scanStudentIntegerFields = Set.unmodifiable(
  scanStudentConfirmedValueFields
      .difference(scanStudentStringFields)
      .difference(scanStudentDictFields),
);

/// 계산값(`student_stat_validation` 근거의 expected · delta 키) → 비교 표 필드.
const Map<String, String> scanStudentStatToField = {
  'MaxHP': 'combat_hp',
  'AttackPower': 'combat_atk',
  'DefensePower': 'combat_def',
  'HealPower': 'combat_heal',
};

/// 상태 글자를 고를 때 앞에 오는 근거 상태(앞일수록 먼저).
const List<String> _statusPriority = [
  'suspicious',
  'dependency_missing',
  'partial',
  'failed',
  'uncertain',
  'region_missing',
];

String scanStudentId(ScannerCandidate candidate) =>
    candidate.payload['student_id'] as String? ?? 'unknown';

/// 후보가 읽은 값(복사본).
Map<String, dynamic> scanStudentValues(ScannerCandidate candidate) =>
    Map<String, dynamic>.from(candidate.payload['values'] as Map? ?? const {});

/// [applyFailed] = 적용 실패 오류가 있다. [invalidEdit] = 화면에서 고친 값에 오류가 있다.
bool scanStudentCandidateHasProblem(
  ScannerCandidate candidate, {
  required bool applyFailed,
  required bool invalidEdit,
}) =>
    candidate.reviewRequired ||
    applyFailed ||
    invalidEdit ||
    candidate.evidence.any(
      (evidence) => !scanStudentSafeEvidenceStatuses.contains(evidence.status),
    );

String scanStudentCandidateStatus(
  ScannerCandidate candidate, {
  required bool applyFailed,
  required bool invalidEdit,
}) {
  if (applyFailed) return 'apply failed';
  if (invalidEdit) return 'invalid edit';
  if (candidate.evidence.any((item) => item.status == 'deferred')) {
    return '다른 의상 랭크 적용 대기';
  }
  for (final priority in _statusPriority) {
    if (candidate.evidence.any((item) => item.status == priority)) {
      return priority.replaceAll('_', ' ');
    }
  }
  return candidate.reviewRequired ? 'review required' : 'verified';
}

Map<String, dynamic>? _statValidationDetail(
  ScannerCandidate candidate,
  String key,
) {
  for (final evidence in candidate.evidence) {
    if (evidence.field != 'student_stat_validation') continue;
    final value = evidence.details?[key];
    if (value is Map) return Map<String, dynamic>.from(value);
  }
  return null;
}

/// 계산한 전투 능력치(`MaxHP` 등 → 값). 없으면 빈 맵.
Map<String, dynamic> scanStudentExpectedStats(ScannerCandidate candidate) =>
    _statValidationDetail(candidate, 'expected') ?? const {};

/// 계산값과 읽은 값의 차이(`MaxHP` 등 → 값). 없으면 빈 맵.
Map<String, dynamic> scanStudentStatDelta(ScannerCandidate candidate) =>
    _statValidationDetail(candidate, 'delta') ?? const {};

/// 다른 의상 인연 보너스 행.
List<Map<String, dynamic>> scanStudentRelationshipContributions(
  ScannerCandidate candidate,
) {
  for (final evidence in candidate.evidence) {
    if (evidence.field != 'student_stat_validation') continue;
    final rows = evidence.details?['relationship_contributions'];
    if (rows is List) {
      return rows
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);
    }
  }
  return const [];
}

/// 보유한 다른 의상 행(X2AC 전 고치기 화면의 판정 — 이제 고치기는 [scanStudentIsAlternate]를 쓴다).
bool scanStudentIsOwnedAlternate(Map<String, dynamic> row) =>
    row['kind'] == 'alternate' && row['owned'] == true;

/// X2AC: 고치기에서 인연 답(랭크 · 보유하지 않음)을 받는 행 — 다른 복장 전부, 보유 여부와 무관
/// (contracts/scanner-relationship-review-v1).
bool scanStudentIsAlternate(Map<String, dynamic> row) =>
    row['kind'] == 'alternate';

/// X2AC: 다른 복장 행의 `ownership`.
enum ScanAlternateOwnership { unknown, owned, unowned }

/// 행의 `ownership`. 모르는 값은 unknown이다. 키가 없는 옛 행(XB R7 전 wire)만 `owned == true`를 owned로 읽는다 —
/// `owned == false`만으로 보유하지 않음을 추론하지 않는다(계약).
ScanAlternateOwnership scanStudentAlternateOwnership(Map<String, dynamic> row) {
  if (!row.containsKey('ownership')) {
    return row['owned'] == true
        ? ScanAlternateOwnership.owned
        : ScanAlternateOwnership.unknown;
  }
  return switch (row['ownership']) {
    'owned' => ScanAlternateOwnership.owned,
    'unowned' => ScanAlternateOwnership.unowned,
    _ => ScanAlternateOwnership.unknown,
  };
}

/// 행의 표시 이름(`display_name`). 문자열이 아니거나 비었으면 null(화면은 카탈로그 이름을 쓴다).
String? scanStudentAlternateDisplayName(Map<String, dynamic> row) {
  final name = row['display_name'];
  return name is String && name.trim().isNotEmpty ? name : null;
}

/// 행의 `confirmed_record`(확정 프로필 기록이 있는가). bool이 아니면 null. 지금 화면은 쓰지 않는다.
bool? scanStudentAlternateConfirmedRecord(Map<String, dynamic> row) {
  final value = row['confirmed_record'];
  return value is bool ? value : null;
}

/// 행의 SchaleDB id(양의 정수). 아니면 null.
int? scanStudentAlternateId(Map<String, dynamic> row) {
  final id = row['schaledb_id'];
  return id is int && id > 0 ? id : null;
}

/// 다른 복장 줄의 처음 값: owned이고 랭크가 정수면 그 랭크, unowned면 보유하지 않음, 그 밖은 빈 칸.
({String rank, bool unowned}) scanStudentAlternateInitialAnswer(
  Map<String, dynamic> row,
) => switch (scanStudentAlternateOwnership(row)) {
  ScanAlternateOwnership.owned => (
    rank: row['rank'] is int ? '${row['rank']}' : '',
    unowned: false,
  ),
  ScanAlternateOwnership.unowned => (rank: '', unowned: true),
  ScanAlternateOwnership.unknown => (rank: '', unowned: false),
};

/// X2AC: 재검증 · review(approve:false)에 함께 보낼 후보 답 전체(계약 "Send both fields").
class ScanRelationshipAnswers {
  const ScanRelationshipAnswers({
    required this.ranks,
    required this.unownedIds,
  });

  final Map<int, int> ranks;
  final Set<int> unownedIds;
}

/// 지금 행 목록 [rows]의 다른 복장 줄마다 [rankOf](칸 글자) · [unownedOf](토글)로 답을 모은다: 토글 켬 → 보유하지 않음,
/// 비지 않은 칸 → 랭크, 빈 칸 · 토글 끔 → 넣지 않음(모름). 행에 없는 id는 보지 않는다. 비지 않은 칸이 1~100 정수가 아니면 null.
ScanRelationshipAnswers? scanStudentRelationshipAnswers(
  List<Map<String, dynamic>> rows, {
  required String Function(Map<String, dynamic> row) rankOf,
  required bool Function(Map<String, dynamic> row) unownedOf,
}) {
  final ranks = <int, int>{};
  final unowned = <int>{};
  for (final row in rows) {
    if (!scanStudentIsAlternate(row)) continue;
    final id = scanStudentAlternateId(row);
    if (id == null) continue;
    if (unownedOf(row)) {
      unowned.add(id);
      continue;
    }
    final raw = rankOf(row).trim();
    if (raw.isEmpty) continue;
    final rank = scanStudentRelationshipRank(raw);
    if (rank == null) return null;
    ranks[id] = rank;
  }
  return ScanRelationshipAnswers(ranks: ranks, unownedIds: unowned);
}

/// 인연 랭크 입력(1~100). 아니면 null.
int? scanStudentRelationshipRank(String raw) {
  final rank = int.tryParse(raw);
  if (rank == null || rank < 1 || rank > 100) return null;
  return rank;
}

/// 비교 표에 보일 필드(이름순): 현재 확정값 · 스캔값의 필드, [missing](MFE1: 백엔드가 계산 검증 근거에 알린 누락
/// 확정 필드 — 값이 없어도 빈 칸으로 보인다), 레벨 90 · 5성 이상이면 잠재 능력, 계산값이 있으면 전투 능력치.
List<String> scanStudentComparisonFields({
  required Map<String, dynamic> current,
  required Map<String, dynamic> scanned,
  required Map<String, dynamic> expected,
  Iterable<String> missing = const [],
}) {
  final fields = <String>{...current.keys, ...scanned.keys, ...missing};
  if ((scanned['level'] as int? ?? 0) >= 90 &&
      (scanned['student_star'] as int? ?? 0) >= 5) {
    fields.addAll(scanStudentPotentialFields);
  }
  fields.addAll(
    scanStudentStatToField.values.where((field) => expected.isNotEmpty),
  );
  return fields.toList()..sort();
}

/// 비교 표 [field]의 계산값.
Object? scanStudentCalculatedValue(
  String field,
  Map<String, dynamic> expected,
) {
  for (final entry in scanStudentStatToField.entries) {
    if (entry.value == field) return expected[entry.key];
  }
  return null;
}

/// 비교 표 [field]의 차이.
Object? scanStudentCalculatedDelta(String field, Map<String, dynamic> delta) {
  for (final entry in scanStudentStatToField.entries) {
    if (entry.value == field) return delta[entry.key];
  }
  return null;
}

/// [field] 입력을 정수로만 받는가([original] = 후보가 읽은 원래 값). 확정 필드는 백엔드 종류로 정하고, 그 밖 필드는 원래
/// 값이 정수일 때만 정수다.
bool scanStudentFieldNeedsInteger(String field, Object? original) =>
    scanStudentIntegerFields.contains(field) ||
    (original is int && !scanStudentConfirmedValueFields.contains(field));

/// 재검증 때 보낼 확인 필드: 화면 확인을 고른 필드 + 원래 값과 다르게 고친 필드.
Set<String> scanStudentConfirmedFields({
  required Map<String, dynamic> original,
  required Map<String, dynamic> draft,
  Set<String>? checked,
}) => <String>{
  ...?checked,
  for (final field in draft.keys)
    if (draft[field] != original[field]) field,
};

/// 전체 스캔 결과 목록 순서: 같은 캐릭터(catalog group)의 의상을 처음 나온 자리에 이어 붙이고,
/// 묶음 안에서는 원래 순서를 지킨다.
List<ScannerCandidate> orderScanResultCandidatesByGroup(
  List<ScannerCandidate> candidates,
  Map<String, StudentCatalogEntry> catalog,
) {
  final groupOrder = <String, int>{};
  final indexed = candidates.indexed.toList(growable: false);
  for (final entry in indexed) {
    final studentId = entry.$2.payload['student_id'] as String? ?? 'unknown';
    final group = catalog[studentId]?.group ?? studentId;
    groupOrder.putIfAbsent(group, () => groupOrder.length);
  }
  indexed.sort((left, right) {
    String group((int, ScannerCandidate) entry) {
      final studentId = entry.$2.payload['student_id'] as String? ?? 'unknown';
      return catalog[studentId]?.group ?? studentId;
    }

    final groupComparison = groupOrder[group(left)]!.compareTo(
      groupOrder[group(right)]!,
    );
    return groupComparison != 0 ? groupComparison : left.$1.compareTo(right.$1);
  });
  return indexed.map((entry) => entry.$2).toList(growable: false);
}
