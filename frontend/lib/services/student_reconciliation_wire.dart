// S6-F 학생 후보 reconciliation strict 디코더(XB wire v1, contracts/student-reconciliation-v1.schema.json ·
// student-reconciliation-applied-v1.schema.json, CF 대조 2026-11-04 09:40).
//
// - `candidate.payload['reconciliation']` = {version:1, status, proposals[], reviews[]}를 schema 그대로 읽는다(키 집합 ·
//   enum · 정수 범위 · receipt 필드 · status별 배열 조건). 모르는 꼴 · 모르는 enum · 범위 밖이면 [StudentReconciliation.tryParse]
//   가 null을 돌려준다 — 화면은 제안 영역만 숨기고 후보 화면은 그대로 둔다(예외를 위로 던지지 않는다).
// - 적용 evidence(`field=student_reconciliation`, `source=student_reconciliation_v1`)의 details도 같은 규칙으로 읽는다
//   ([StudentReconciliationApplied]). 등급은 서버 값 그대로다 — 프론트가 등급을 만들지 않는다.
// - `field` 해석은 [StudentReconciliationField.parse] 한 곳에 모은다. 지금은 `bond_rank` · `relationship_ranks.<학생 id>`만
//   받는다(S7이 같은 `proposals[]`에 `student_id`를 더하면 [StudentReconciliationFieldKind]와 `_exactFields`에 한 줄씩).
// - 요청 쪽: 보드 · 컨트롤러가 보내는 모든 학생 review 요청의 `candidate_payload`에서 `reconciliation`을 뺀다
//   ([studentReviewRequestPayload]). 서버는 있어도 버리지만 프론트는 보내지 않는다.
import 'scanner_service.dart';

/// 적용 의사 표지(`provenance[field]`). 서버는 현재 revision의 proposal field · to와 맞을 때만 인정한다.
const studentReconciliationMarker = 'inferred_by_reconciliation';

/// payload 키.
const studentReconciliationPayloadKey = 'reconciliation';

/// 적용 evidence의 field · source.
const studentReconciliationEvidenceField = 'student_reconciliation';
const studentReconciliationEvidenceSource = 'student_reconciliation_v1';

enum StudentReconciliationStatus {
  notApplicable('not_applicable'),
  verified('verified'),
  proposed('proposed'),
  reviewRequired('review_required');

  const StudentReconciliationStatus(this.wireName);
  final String wireName;
}

enum StudentReconciliationMethod {
  directCrossScan('direct_cross_scan'),
  exactInverse('exact_inverse'),
  constraintReview('constraint_review');

  const StudentReconciliationMethod(this.wireName);
  final String wireName;
}

enum StudentReconciliationReason {
  missingDirect('missing_direct'),
  lowConfidence('low_confidence'),
  multipleUnknowns('multiple_unknowns'),
  ambiguous('ambiguous'),
  saturatedInterval('saturated_interval'),
  directConflict('direct_conflict'),
  equationConflict('equation_conflict'),
  noExactSolution('no_exact_solution'),
  incompleteInputs('incomplete_inputs'),
  incompleteOutputs('incomplete_outputs'),
  structuralAmbiguity('structural_ambiguity');

  const StudentReconciliationReason(this.wireName);
  final String wireName;
}

enum StudentReconciliationStage {
  applied('applied'),
  approved('approved');

  const StudentReconciliationStage(this.wireName);
  final String wireName;
}

/// 적용 evidence 등급(proposal은 늘 B).
enum StudentReconciliationGrade {
  b('B'),
  a('A');

  const StudentReconciliationGrade(this.wireName);
  final String wireName;
}

/// 관측 status(schema observation.status).
const _observationStatuses = {
  'ok',
  'verified',
  'inferred',
  'uncertain',
  'missing',
  'invalid',
  'conflict',
  'skipped',
};

/// 관측 field(schema observation.field).
const _observationFields = {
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
  'stat_hp',
  'stat_atk',
  'stat_heal',
};

/// 관측 value 문자열 enum.
const _observationValueEnums = {
  'empty',
  'locked',
  'level_locked',
  'no_weapon_system',
  'weapon_unlocked',
  'weapon_unlocked_not_equipped',
  'weapon_equipped',
  'unknown',
  'T1',
  'T2',
  'T3',
  'T4',
  'T5',
  'T6',
  'T7',
  'T8',
  'T9',
  'T10',
};

const _statAxes = ['MaxHP', 'AttackPower', 'DefensePower', 'HealPower'];

final _referencePattern = RegExp(r'^[a-zA-Z0-9_:#.-]+$');
final _shaPattern = RegExp(r'^[0-9a-f]{64}$');
final _positiveDigits = RegExp(r'^[1-9][0-9]*$');

/// field 종류. S7 `student_id`는 여기와 [StudentReconciliationField._exactFields]에 한 줄씩 더한다(지금은 받지 않는다).
enum StudentReconciliationFieldKind { bondRank, relationshipRank }

/// proposal · review · 적용 evidence의 `field`. 해석은 [parse] 한 곳이다.
final class StudentReconciliationField {
  const StudentReconciliationField._(
    this.kind,
    this.wireName,
    this.studentNumber,
  );

  final StudentReconciliationFieldKind kind;

  /// 원래 wire 글자(`bond_rank`, `relationship_ranks.10122`). provenance 표지 키이자 ValueKey 조각이다.
  final String wireName;

  /// `relationship_ranks.<id>`의 정적 숫자 학생 id. 그 밖은 null.
  final int? studentNumber;

  static const bondRank = StudentReconciliationField._(
    StudentReconciliationFieldKind.bondRank,
    'bond_rank',
    null,
  );

  /// 접두 없이 정확히 맞는 field.
  static const _exactFields = <String, StudentReconciliationField>{
    'bond_rank': bondRank,
  };

  /// `<접두><양의 정수>` field.
  static const _prefixedFields = <String, StudentReconciliationFieldKind>{
    'relationship_ranks.': StudentReconciliationFieldKind.relationshipRank,
  };

  /// 모르는 꼴이면 null.
  static StudentReconciliationField? parse(Object? wire) {
    if (wire is! String) return null;
    final exact = _exactFields[wire];
    if (exact != null) return exact;
    for (final MapEntry(key: prefix, value: kind) in _prefixedFields.entries) {
      if (!wire.startsWith(prefix)) continue;
      final digits = wire.substring(prefix.length);
      if (!_positiveDigits.hasMatch(digits)) return null;
      final number = int.tryParse(digits);
      if (number == null || '$number' != digits) return null;
      return StudentReconciliationField._(kind, wire, number);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is StudentReconciliationField && other.wireName == wireName;

  @override
  int get hashCode => wireName.hashCode;

  @override
  String toString() => wireName;
}

class StudentReconciliationObservation {
  const StudentReconciliationObservation({
    required this.observationRef,
    required this.studentId,
    required this.field,
    required this.value,
    required this.status,
    required this.sourceKind,
    required this.confidence,
    required this.margin,
  });

  final String observationRef;
  final String studentId;
  final String field;

  /// 정수 · enum 문자열 · null.
  final Object? value;
  final String status;
  final String sourceKind;
  final double? confidence;
  final double? margin;
}

class StudentReconciliationEquation {
  const StudentReconciliationEquation({
    required this.observationRef,
    required this.studentId,
    required this.targetValue,
    required this.expected,
    required this.observed,
    required this.matches,
  });

  final String observationRef;
  final String studentId;
  final int? targetValue;
  final Map<String, int?> expected;
  final Map<String, int?> observed;
  final bool matches;
}

class StudentReconciliationReceipt {
  const StudentReconciliationReceipt({
    required this.method,
    required this.familyIds,
    required this.targetId,
    required this.contextSha256,
    required this.solutionValues,
    required this.solutionCount,
    required this.invalidValues,
    required this.observations,
    required this.equations,
  });

  final StudentReconciliationMethod method;
  final List<int> familyIds;
  final int targetId;

  /// 화면에 그리지 않는다(디코더 검사용).
  final String contextSha256;

  /// 탐색 정의역은 schema const `[0..100]`이라 따로 담지 않는다([domainMin] · [domainMax]).
  static const domainMin = 0;
  static const domainMax = 100;
  static const tolerance = 0;

  final List<int> solutionValues;

  /// 탐색하지 않았으면 null.
  final int? solutionCount;
  final List<int> invalidValues;
  final List<StudentReconciliationObservation> observations;
  final List<StudentReconciliationEquation> equations;
}

class StudentReconciliationProposal {
  const StudentReconciliationProposal({
    required this.field,
    required this.from,
    required this.to,
    required this.receipt,
  });

  final StudentReconciliationField field;

  /// 원 판독값. null이면 누락.
  final int? from;
  final int to;
  final StudentReconciliationReceipt receipt;

  /// proposal 등급은 schema const B다.
  StudentReconciliationGrade get grade => StudentReconciliationGrade.b;

  /// 화면 "적용" 버튼을 둘 수 있는가(사용자 결정 2026-11-04 — method 기준). `direct_cross_scan`은 직접 판독값이라
  /// 50 이상도 허용, `exact_inverse`는 유일해(`solution_values == [to]`, `solution_count == 1`)이고 50 미만일 때만,
  /// `constraint_review`는 버튼 없음. 지금 받는 field 종류(인연 랭크 · 다른 복장 인연 랭크)만.
  bool get applicable {
    final kindSupported = switch (field.kind) {
      StudentReconciliationFieldKind.bondRank ||
      StudentReconciliationFieldKind.relationshipRank => true,
    };
    if (!kindSupported) return false;
    return switch (receipt.method) {
      StudentReconciliationMethod.directCrossScan => true,
      StudentReconciliationMethod.exactInverse =>
        receipt.solutionCount == 1 &&
            receipt.solutionValues.length == 1 &&
            receipt.solutionValues.single == to &&
            to < 50,
      StudentReconciliationMethod.constraintReview => false,
    };
  }
}

class StudentReconciliationReview {
  const StudentReconciliationReview({
    required this.field,
    required this.reason,
    required this.candidateValues,
    required this.receipt,
  });

  final StudentReconciliationField field;
  final StudentReconciliationReason reason;
  final List<int> candidateValues;
  final StudentReconciliationReceipt receipt;
}

/// `candidate.payload['reconciliation']`.
class StudentReconciliation {
  const StudentReconciliation({
    required this.status,
    required this.proposals,
    required this.reviews,
  });

  final StudentReconciliationStatus status;
  final List<StudentReconciliationProposal> proposals;
  final List<StudentReconciliationReview> reviews;

  /// schema 그대로 읽는다. 어긋나면 [FormatException].
  factory StudentReconciliation.fromWire(Object? wire) {
    final map = _object(wire, const {
      'version',
      'status',
      'proposals',
      'reviews',
    });
    _version(map['version']);
    final status = _enum(
      map['status'],
      StudentReconciliationStatus.values,
      (item) => item.wireName,
      'status',
    );
    final proposals = [
      for (final row in _array(map['proposals'], 100, 'proposals'))
        _proposal(row),
    ];
    final reviews = [
      for (final row in _array(map['reviews'], 100, 'reviews')) _review(row),
    ];
    switch (status) {
      case StudentReconciliationStatus.notApplicable ||
          StudentReconciliationStatus.verified:
        _require(proposals.isEmpty && reviews.isEmpty, 'status arrays');
      case StudentReconciliationStatus.proposed:
        _require(proposals.isNotEmpty && reviews.isEmpty, 'status arrays');
      case StudentReconciliationStatus.reviewRequired:
        _require(reviews.isNotEmpty, 'status arrays');
    }
    return StudentReconciliation(
      status: status,
      proposals: List.unmodifiable(proposals),
      reviews: List.unmodifiable(reviews),
    );
  }

  /// 어긋나면 null(제안 영역만 숨긴다).
  static StudentReconciliation? tryParse(Object? wire) {
    try {
      return StudentReconciliation.fromWire(wire);
    } on FormatException {
      return null;
    }
  }
}

/// 적용 evidence details(contracts/student-reconciliation-applied-v1).
class StudentReconciliationApplied {
  const StudentReconciliationApplied({
    required this.stage,
    required this.field,
    required this.from,
    required this.to,
    required this.grade,
    required this.receipt,
  });

  final StudentReconciliationStage stage;
  final StudentReconciliationField field;
  final int? from;
  final int to;

  /// 서버 값 그대로(applied = B, approved = A).
  final StudentReconciliationGrade grade;
  final StudentReconciliationReceipt receipt;

  factory StudentReconciliationApplied.fromWire(Object? wire) {
    final map = _object(wire, const {
      'version',
      'stage',
      'field',
      'from',
      'to',
      'grade',
      'receipt',
    });
    _version(map['version']);
    final stage = _enum(
      map['stage'],
      StudentReconciliationStage.values,
      (item) => item.wireName,
      'stage',
    );
    final field = _field(map['field']);
    final from = _rankOrNull(map['from'], 'from');
    final to = _rank(map['to'], 'to');
    final grade = _enum(
      map['grade'],
      StudentReconciliationGrade.values,
      (item) => item.wireName,
      'grade',
    );
    _require(
      (stage == StudentReconciliationStage.applied &&
              grade == StudentReconciliationGrade.b) ||
          (stage == StudentReconciliationStage.approved &&
              grade == StudentReconciliationGrade.a),
      'stage grade',
    );
    _require(field.wireName != 'bond_rank' || to >= 1, 'bond_rank to');
    return StudentReconciliationApplied(
      stage: stage,
      field: field,
      from: from,
      to: to,
      grade: grade,
      receipt: _receipt(map['receipt']),
    );
  }

  static StudentReconciliationApplied? tryParse(Object? wire) {
    try {
      return StudentReconciliationApplied.fromWire(wire);
    } on FormatException {
      return null;
    }
  }
}

/// 후보의 reconciliation. 키가 없거나 꼴이 어긋나면 null.
StudentReconciliation? studentReconciliationOf(ScannerCandidate candidate) {
  if (candidate.kind != ScannerKind.student ||
      !candidate.payload.containsKey(studentReconciliationPayloadKey)) {
    return null;
  }
  return StudentReconciliation.tryParse(
    candidate.payload[studentReconciliationPayloadKey],
  );
}

/// 후보의 적용 evidence(field · source가 맞고 details가 strict로 읽히는 것만, 순서 그대로). 어긋난 것은 뺀다.
List<StudentReconciliationApplied> studentReconciliationAppliedOf(
  ScannerCandidate candidate,
) => [
  if (candidate.kind == ScannerKind.student)
    for (final evidence in candidate.evidence)
      if (evidence.field == studentReconciliationEvidenceField &&
          evidence.source == studentReconciliationEvidenceSource)
        ?StudentReconciliationApplied.tryParse(evidence.details),
];

/// 학생 review 요청에 보낼 `candidate_payload`: [payload] 얕은 사본에서 `reconciliation`을 뺀다(다른 키는 그대로).
Map<String, dynamic> studentReviewRequestPayload(
  Map<String, dynamic> payload,
) =>
    Map<String, dynamic>.from(payload)..remove(studentReconciliationPayloadKey);

/// [provenance]에서 [fields] 칸의 적용 표지만 뺀 사본(표지가 아닌 값 · 다른 칸은 그대로). 원래 값이 Map이 아니면 null.
Map<String, dynamic>? studentProvenanceWithoutMarkers(
  Object? provenance,
  Set<String> fields,
) {
  if (provenance is! Map) return null;
  return {
    for (final MapEntry(:key, :value) in provenance.entries)
      if (!(fields.contains(key) && value == studentReconciliationMarker))
        '$key': value,
  };
}

// --- strict 읽기 ----------------------------------------------------------------------

Never _fail(String what) =>
    throw FormatException('Invalid student reconciliation: $what');

void _require(bool condition, String what) {
  if (!condition) _fail(what);
}

Map<String, Object?> _object(Object? wire, Set<String> keys) {
  if (wire is! Map) _fail('object');
  final result = <String, Object?>{};
  for (final MapEntry(:key, :value) in wire.entries) {
    if (key is! String) _fail('key');
    result[key] = value;
  }
  _require(
    result.length == keys.length && keys.every(result.containsKey),
    'keys ${keys.join(',')}',
  );
  return result;
}

void _version(Object? value) => _require(value is int && value == 1, 'version');

T _enum<T>(
  Object? value,
  List<T> values,
  String Function(T item) name,
  String what,
) {
  for (final item in values) {
    if (value is String && name(item) == value) return item;
  }
  _fail(what);
}

List<Object?> _array(Object? value, int maxItems, String what) {
  if (value is! List) _fail(what);
  _require(value.length <= maxItems, '$what maxItems');
  return value;
}

int _int(Object? value, String what, {int? min, int? max}) {
  if (value is! int) _fail(what);
  _require(min == null || value >= min, '$what minimum');
  _require(max == null || value <= max, '$what maximum');
  return value;
}

int _rank(Object? value, String what) => _int(value, what, min: 0, max: 100);

int? _rankOrNull(Object? value, String what) =>
    value == null ? null : _rank(value, what);

double? _numberOrNull(Object? value, String what, double min, double max) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) _fail(what);
  _require(value >= min && value <= max, '$what range');
  return value.toDouble();
}

String _reference(Object? value, String what) {
  if (value is! String) _fail(what);
  _require(
    value.length <= 128 && _referencePattern.hasMatch(value),
    '$what pattern',
  );
  return value;
}

StudentReconciliationField _field(Object? value) =>
    StudentReconciliationField.parse(value) ?? _fail('field');

/// 0..100 정수 목록(중복 없음, [maxItems]).
List<int> _rankList(Object? value, String what) {
  final items = _array(value, 101, what);
  final result = [for (final item in items) _rank(item, what)];
  _require(result.toSet().length == result.length, '$what uniqueItems');
  return List.unmodifiable(result);
}

StudentReconciliationProposal _proposal(Object? wire) {
  final map = _object(wire, const {'field', 'from', 'to', 'grade', 'receipt'});
  final field = _field(map['field']);
  final from = _rankOrNull(map['from'], 'from');
  final to = _rank(map['to'], 'to');
  _require(map['grade'] == 'B', 'grade');
  _require(field.wireName != 'bond_rank' || to >= 1, 'bond_rank to');
  return StudentReconciliationProposal(
    field: field,
    from: from,
    to: to,
    receipt: _receipt(map['receipt']),
  );
}

StudentReconciliationReview _review(Object? wire) {
  final map = _object(wire, const {
    'field',
    'reason',
    'candidate_values',
    'receipt',
  });
  return StudentReconciliationReview(
    field: _field(map['field']),
    reason: _enum(
      map['reason'],
      StudentReconciliationReason.values,
      (item) => item.wireName,
      'reason',
    ),
    candidateValues: _rankList(map['candidate_values'], 'candidate_values'),
    receipt: _receipt(map['receipt']),
  );
}

StudentReconciliationReceipt _receipt(Object? wire) {
  final map = _object(wire, const {
    'method',
    'family_ids',
    'target_id',
    'context_sha256',
    'domain',
    'solution_values',
    'solution_count',
    'invalid_values',
    'tolerance',
    'observations',
    'equations',
  });
  final method = _enum(
    map['method'],
    StudentReconciliationMethod.values,
    (item) => item.wireName,
    'method',
  );
  final familyRaw = _array(map['family_ids'], 1000, 'family_ids');
  final family = [for (final id in familyRaw) _int(id, 'family_ids', min: 1)];
  _require(family.isNotEmpty, 'family_ids minItems');
  _require(family.toSet().length == family.length, 'family_ids uniqueItems');
  final targetId = _int(map['target_id'], 'target_id', min: 1);
  final sha = map['context_sha256'];
  _require(sha is String && _shaPattern.hasMatch(sha), 'context_sha256');
  final domain = map['domain'];
  _require(
    domain is List &&
        domain.length == 101 &&
        [
          for (var index = 0; index < domain.length; index += 1)
            domain[index] is int && domain[index] == index,
        ].every((ok) => ok),
    'domain',
  );
  final solutions = _rankList(map['solution_values'], 'solution_values');
  final count = map['solution_count'] == null
      ? null
      : _int(map['solution_count'], 'solution_count', min: 0, max: 101);
  final invalid = _rankList(map['invalid_values'], 'invalid_values');
  _require(map['tolerance'] is int && map['tolerance'] == 0, 'tolerance');
  final observations = [
    for (final row in _array(map['observations'], 1000, 'observations'))
      _observation(row),
  ];
  final equations = [
    for (final row in _array(map['equations'], 1000, 'equations'))
      _equation(row),
  ];
  return StudentReconciliationReceipt(
    method: method,
    familyIds: List.unmodifiable(family),
    targetId: targetId,
    contextSha256: sha as String,
    solutionValues: solutions,
    solutionCount: count,
    invalidValues: invalid,
    observations: List.unmodifiable(observations),
    equations: List.unmodifiable(equations),
  );
}

StudentReconciliationObservation _observation(Object? wire) {
  final map = _object(wire, const {
    'observation_ref',
    'student_id',
    'field',
    'value',
    'status',
    'source_kind',
    'confidence',
    'margin',
  });
  final field = map['field'];
  _require(field is String && _observationFields.contains(field), 'field');
  final value = map['value'];
  _require(
    value == null ||
        value is int ||
        (value is String && _observationValueEnums.contains(value)),
    'value',
  );
  final status = map['status'];
  _require(status is String && _observationStatuses.contains(status), 'status');
  final source = map['source_kind'];
  _require(
    source == 'direct_scan' || source == 'user_confirmed',
    'source_kind',
  );
  return StudentReconciliationObservation(
    observationRef: _reference(map['observation_ref'], 'observation_ref'),
    studentId: _reference(map['student_id'], 'student_id'),
    field: field as String,
    value: value,
    status: status as String,
    sourceKind: source as String,
    confidence: _numberOrNull(map['confidence'], 'confidence', 0, 1),
    margin: _numberOrNull(map['margin'], 'margin', -1, 1),
  );
}

Map<String, int?> _stats(Object? wire, String what) {
  final map = _object(wire, _statAxes.toSet());
  return Map.unmodifiable({
    for (final axis in _statAxes)
      axis: map[axis] == null ? null : _int(map[axis], '$what $axis', min: 0),
  });
}

StudentReconciliationEquation _equation(Object? wire) {
  final map = _object(wire, const {
    'observation_ref',
    'student_id',
    'target_value',
    'expected',
    'observed',
    'matches',
  });
  final matches = map['matches'];
  _require(matches is bool, 'matches');
  return StudentReconciliationEquation(
    observationRef: _reference(map['observation_ref'], 'observation_ref'),
    studentId: _reference(map['student_id'], 'student_id'),
    targetValue: _rankOrNull(map['target_value'], 'target_value'),
    expected: _stats(map['expected'], 'expected'),
    observed: _stats(map['observed'], 'observed'),
    matches: matches as bool,
  );
}
