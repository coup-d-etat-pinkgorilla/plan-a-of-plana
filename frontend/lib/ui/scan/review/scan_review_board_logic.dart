import '../../../services/app_service.dart';
import '../../../services/planning_protocol_client.dart'
    show BackendRemoteException;
import '../../../services/repository_service.dart';
import '../../../services/scanner_service.dart';
import '../scan_student_review_logic.dart';
import '../../models/student_form_rows.dart';
import 'scan_review_board_actions.dart' show scanReviewWriteErrorText;

/// 학생 결과 검토 보드의 순수 규칙(FE8-g4a, 시안 Scan-Student-Review, FD-144). 분류는 종료 후보 · 지금 확정값 ·
/// 실제 evidence를 비교한 CF 투영이다(FB-10 고정 선언 — 백엔드 분류 enum · 진행 중 집계를 가정하지 않는다).
/// 문제 판정 · 계산값 · 인연 행은 FE8-f1 `scan_student_review_logic.dart`를 그대로 쓴다.

/// 학생 한 명의 분류.
enum ScanReviewCategory { needsReview, changed, newStudent, unchanged }

/// 분류 버튼(시안 `전체 / 확인 필요 / 바뀐 학생 / 새 학생 / 그대로`).
enum ScanReviewFilter {
  all('전체'),
  needsReview('확인 필요'),
  changed('바뀐 학생'),
  newStudent('새 학생'),
  unchanged('그대로');

  const ScanReviewFilter(this.label);

  final String label;

  bool includes(ScanReviewCategory category) => switch (this) {
    ScanReviewFilter.all => true,
    ScanReviewFilter.needsReview => category == ScanReviewCategory.needsReview,
    ScanReviewFilter.changed => category == ScanReviewCategory.changed,
    ScanReviewFilter.newStudent => category == ScanReviewCategory.newStudent,
    ScanReviewFilter.unchanged => category == ScanReviewCategory.unchanged,
  };
}

/// 확인 필요로 둔 이유(앞일수록 먼저).
enum ScanReviewReason {
  /// 적용 실패 오류가 있다.
  applyFailed,

  /// 화면에서 고친 값에 오류가 있다.
  invalidEdit,

  /// 안전하지 않은 근거 상태(신뢰도 낮음 · 계산 불일치 · 부분 판독 등)가 있다.
  lowConfidence,

  /// 백엔드가 검토를 요구했다(`review_required`).
  reviewRequired,

  /// 값이 바뀌었지만 계산 검증(`student_stat_validation` = `verified`)이 없다. FD-144의 바뀐 학생은 계산 일치가 조건이다.
  calcUnconfirmed,
}

/// 계산 검증 근거 필드(백엔드 `student_candidate_validation`).
const scanReviewStatValidationField = 'student_stat_validation';

/// B-5(CF R-32 회신 문구 그대로): 계산 일치가 맞춰 보는 칸과 화면에서 따로 확인할 칸. 상세의 `일치` 표시 옆 · 일괄
/// 적용 행 아래 두 곳에 같은 한 줄을 둔다(동작 변화 없음). '바뀐 학생' 묶음 머리는 같은 문장이 두 번 보이지 않게
/// ⑤ 전 짧은 문구를 쓴다(사용자 결정 11-26).
const scanReviewCalcScopeNote =
    '계산 일치는 레벨 · 인연(50 미만) · 장비 레벨 · 능력치만 맞춰 봅니다 — '
    '스킬 · 전용무기 성급 · 장비 티어(부적 · 시계 · 애장품)는 화면에서 따로 확인하세요.';

/// 폴백 crop을 싣는 근거 필드(FB-10c, FD-145 — 이 두 필드의 원 BasicInfo ROI에만 있다).
const scanReviewFallbackFields = {
  'weapon_level_fallback',
  'weapon_star_fallback',
};

/// 값 필드 표시 순서(목록 칩 · 상세 · 요약이 같은 순서를 쓴다). 여기에 없는 필드는 뒤에 이름순.
const scanReviewFieldOrder = <String>[
  'level',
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
  'equip1_level',
  'equip2_level',
  'equip3_level',
  'equip4',
  'bond_rank',
  'stat_hp',
  'stat_atk',
  'stat_heal',
  'combat_hp',
  'combat_atk',
  'combat_def',
  'combat_heal',
];

/// 필드 이름(시안 칩 글자: `레벨` · `EX 스킬` · `스킬 2` · `장비 2` · `인연` · `전용무기 레벨`).
const scanReviewFieldLabels = <String, String>{
  'level': '레벨',
  'student_star': '성급',
  'weapon_state': '전용무기',
  'weapon_star': '전용무기 성급',
  'weapon_level': '전용무기 레벨',
  'ex_skill': 'EX 스킬',
  'skill1': '스킬 1',
  'skill2': '스킬 2',
  'skill3': '스킬 3',
  'equip1': '장비 1',
  'equip2': '장비 2',
  'equip3': '장비 3',
  'equip1_level': '장비 1 레벨',
  'equip2_level': '장비 2 레벨',
  'equip3_level': '장비 3 레벨',
  'equip4': '애장품',
  'bond_rank': '인연',
  'stat_hp': '능력 개방 HP',
  'stat_atk': '능력 개방 ATK',
  'stat_heal': '능력 개방 HEAL',
  'combat_hp': 'HP',
  'combat_atk': '공격력',
  'combat_def': '방어력',
  'combat_heal': '치유력',
};

/// 주 버튼 부제에 쓰는 짧은 이름(시안 `전용무기 Lv.30 · 레벨 90 · EX 4`).
const _shortLabels = <String, String>{'weapon_level': '전용무기', 'ex_skill': 'EX'};

/// 값 묶음(일괄 행 요약 `레벨 4 · 스킬 7 · 장비 4 · 인연 1`, 새 학생 칩 `레벨 · 성급 · 스킬`).
const scanReviewValueGroups = <(String, Set<String>)>[
  ('레벨', {'level'}),
  ('성급', {'student_star'}),
  ('전용무기', {'weapon_state', 'weapon_star', 'weapon_level'}),
  ('스킬', {'ex_skill', 'skill1', 'skill2', 'skill3'}),
  (
    '장비',
    {
      'equip1',
      'equip2',
      'equip3',
      'equip1_level',
      'equip2_level',
      'equip3_level',
      'equip4',
    },
  ),
  ('인연', {'bond_rank'}),
  ('능력 개방', {'stat_hp', 'stat_atk', 'stat_heal'}),
  ('능력치', {'combat_hp', 'combat_atk', 'combat_def', 'combat_heal'}),
];

String scanReviewFieldLabel(String field) =>
    scanReviewFieldLabels[field] ?? field;

String scanReviewGroupOf(String field) {
  for (final (label, fields) in scanReviewValueGroups) {
    if (fields.contains(field)) return label;
  }
  return '기타';
}

int _fieldRank(String field) {
  final index = scanReviewFieldOrder.indexOf(field);
  return index < 0 ? scanReviewFieldOrder.length : index;
}

/// [fields]를 표시 순서로 정렬한다.
List<String> scanReviewOrderedFields(Iterable<String> fields) =>
    fields.toSet().toList()..sort((left, right) {
      final rank = _fieldRank(left).compareTo(_fieldRank(right));
      return rank != 0 ? rank : left.compareTo(right);
    });

/// 천 단위 쉼표(시안 `52,480`).
String scanReviewGroupedInt(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var index = 0; index < digits.length; index += 1) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return buffer.toString();
}

/// 값 글자. 모르는 값은 '—'.
String scanReviewValueText(String field, Object? value) {
  if (value == null) return '—';
  if (value is int) {
    return switch (field) {
      'student_star' || 'weapon_star' => '★$value',
      'weapon_level' ||
      'equip1_level' ||
      'equip2_level' ||
      'equip3_level' => 'Lv.$value',
      'combat_hp' ||
      'combat_atk' ||
      'combat_def' ||
      'combat_heal' => scanReviewGroupedInt(value),
      _ => '$value',
    };
  }
  if (field == 'weapon_state') {
    return switch (value) {
      'weapon_unlocked' => '해금',
      'weapon_locked' => '잠김',
      _ => '$value',
    };
  }
  final text = '$value';
  return text.isEmpty ? '—' : text;
}

/// 목록 · 상세에 비교할 수 있는 값(숫자 · 글자). 지도 · 목록 값(`form_combat_stats`)과 모르는 값은 뺀다.
bool _comparable(Object? value) => value is num || value is String;

/// 바뀐 값 하나. [newStudent]면 이전 값은 `없음`이다(시안 `레벨 없음 → 85`).
class ScanReviewChange {
  const ScanReviewChange({
    required this.field,
    required this.before,
    required this.after,
    this.newStudent = false,
  });

  final String field;
  final Object? before;
  final Object? after;
  final bool newStudent;

  String get label => scanReviewFieldLabel(field);
  String get beforeText =>
      newStudent ? '없음' : scanReviewValueText(field, before);
  String get afterText => scanReviewValueText(field, after);
}

/// 후보 값과 확정값의 차이(표시 순서). [current]가 null이면 새 학생 — 읽은 값 전부가 바뀐 값이다.
/// 읽지 못한 값(null)은 바뀐 값이 아니다(0이나 지움으로 바꾸지 않는다).
List<ScanReviewChange> scanReviewChanges({
  required Map<String, dynamic> scanned,
  required Map<String, dynamic>? current,
}) => [
  for (final field in scanReviewOrderedFields(scanned.keys))
    if (_comparable(scanned[field]) &&
        (current == null || current[field] != scanned[field]))
      ScanReviewChange(
        field: field,
        before: current?[field],
        after: scanned[field],
        newStudent: current == null,
      ),
];

/// 목록 칩 하나(시안 `같이 바뀜 · 레벨 85 → 90`, 새 학생 `스킬 없음 → 5 · 7 · 7 · 4`).
class ScanReviewChip {
  const ScanReviewChip({
    required this.label,
    required this.beforeText,
    required this.afterText,
  });

  final String label;
  final String beforeText;
  final String afterText;
}

/// 근거 필드 → 값 필드(`weapon_level_fallback` → `weapon_level`). 계산 검증 근거는 값 필드가 아니다(null).
String? scanReviewEvidenceValueField(String evidenceField) {
  if (evidenceField == scanReviewStatValidationField) return null;
  const suffix = '_fallback';
  return evidenceField.endsWith(suffix)
      ? evidenceField.substring(0, evidenceField.length - suffix.length)
      : evidenceField;
}

/// 학생 한 명의 검토 항목.
class ScanReviewEntry {
  const ScanReviewEntry({
    required this.candidate,
    required this.category,
    required this.changes,
    required this.flaggedFields,
    required this.calcMatched,
    required this.lowConfidence,
    this.reason,
  });

  final ScannerCandidate candidate;
  final ScanReviewCategory category;
  final List<ScanReviewChange> changes;

  /// 안전하지 않은 근거가 붙은 값 필드(상세의 `확인 필요` 표시).
  final Set<String> flaggedFields;

  /// 계산 검증 근거가 `verified`다(백엔드 기준: 화면과 ±2 안 — 시안 `계산값이 화면과 일치`).
  final bool calcMatched;

  /// 안전하지 않은 근거가 있다(행 칩 `신뢰도 낮음`).
  final bool lowConfidence;

  /// 확인 필요인 이유(그 밖의 분류는 null).
  final ScanReviewReason? reason;

  String get id => candidate.id;
  String get studentId => scanStudentId(candidate);

  /// 확인 필요 행 첫 줄에 크게 보이는 값: 확인이 필요한 필드 중 처음, 없으면 첫 바뀐 값.
  ScanReviewChange? get primary {
    for (final change in changes) {
      if (flaggedFields.contains(change.field)) return change;
    }
    return changes.isEmpty ? null : changes.first;
  }

  /// 행 칩 글자 · 색 이름(시안 `.chip.wn 신뢰도 낮음` · `.chip.ok 일치` · `.chip.wn 재검증 필요`).
  String get chipLabel => switch (category) {
    ScanReviewCategory.needsReview => lowConfidence ? '신뢰도 낮음' : '확인 필요',
    ScanReviewCategory.changed => '일치',
    ScanReviewCategory.newStudent => '재검증 필요',
    ScanReviewCategory.unchanged => '그대로',
  };

  /// 폴백 crop 근거(FD-145). 없으면 null.
  ScannerFieldEvidence? get fallbackEvidence {
    for (final evidence in candidate.evidence) {
      if (scanReviewFallbackFields.contains(evidence.field)) return evidence;
    }
    return null;
  }
}

/// [candidate]를 분류한다(FD-144). 문제(확인 필요) > 새 학생 > 그대로 > 바뀐 학생(계산 일치) > 확인 필요(계산 미확인).
ScanReviewEntry scanReviewEntryFor(
  ScannerCandidate candidate, {
  required ConfirmedStudentState? current,
  bool applyFailed = false,
  bool invalidEdit = false,
}) {
  final changes = scanReviewChanges(
    scanned: scanStudentValues(candidate),
    current: current?.values,
  );
  final unsafe = [
    for (final evidence in candidate.evidence)
      if (!scanStudentSafeEvidenceStatuses.contains(evidence.status)) evidence,
  ];
  final flagged = <String>{
    for (final evidence in unsafe)
      ?scanReviewEvidenceValueField(evidence.field),
  };
  final calcMatched = candidate.evidence.any(
    (evidence) =>
        evidence.field == scanReviewStatValidationField &&
        evidence.status == 'verified',
  );
  final problem = scanStudentCandidateHasProblem(
    candidate,
    applyFailed: applyFailed,
    invalidEdit: invalidEdit,
  );
  ScanReviewEntry entry(ScanReviewCategory category, [ScanReviewReason? why]) =>
      ScanReviewEntry(
        candidate: candidate,
        category: category,
        changes: changes,
        flaggedFields: flagged,
        calcMatched: calcMatched,
        lowConfidence: unsafe.isNotEmpty,
        reason: why,
      );
  if (problem) {
    return entry(
      ScanReviewCategory.needsReview,
      applyFailed
          ? ScanReviewReason.applyFailed
          : invalidEdit
          ? ScanReviewReason.invalidEdit
          : unsafe.isNotEmpty
          ? ScanReviewReason.lowConfidence
          : ScanReviewReason.reviewRequired,
    );
  }
  if (candidate.selectedIdentity != null) {
    return entry(ScanReviewCategory.needsReview);
  }
  if (current == null) return entry(ScanReviewCategory.newStudent);
  if (changes.isEmpty) return entry(ScanReviewCategory.unchanged);
  if (calcMatched) return entry(ScanReviewCategory.changed);
  return entry(
    ScanReviewCategory.needsReview,
    ScanReviewReason.calcUnconfirmed,
  );
}

/// 보드 목록(같은 캐릭터의 의상을 이어 붙인 순서, FE8-f1 규칙).
List<ScanReviewEntry> scanReviewEntries({
  required List<ScannerCandidate> candidates,
  required Map<String, ConfirmedStudentState> currentStudents,
  required Map<String, StudentCatalogEntry> catalog,
  Map<String, String> candidateErrors = const {},
  Set<String> invalidEditIds = const {},
}) => [
  for (final candidate in orderScanResultCandidatesByGroup(candidates, catalog))
    scanReviewEntryFor(
      candidate,
      current: currentStudents[scanStudentId(candidate)],
      applyFailed: candidateErrors.containsKey(candidate.id),
      invalidEdit: invalidEditIds.contains(candidate.id),
    ),
];

/// 분류 버튼 숫자. W1(㉖ · CM 12-10 00:40): 미식별 학생은 '확인 필요'로 세지 않는다(따로 묶음 —
/// [scanReviewUnidentifiedTitle]). '전체'에는 든다.
Map<ScanReviewFilter, int> scanReviewCounts(List<ScanReviewEntry> entries) => {
  for (final filter in ScanReviewFilter.values)
    filter: scanReviewStudentCount(
      entries.where(
        (entry) =>
            filter.includes(entry.category) &&
            (filter != ScanReviewFilter.needsReview ||
                !entry.candidate.unidentifiedStudent),
      ),
    ),
};

/// W1(㉖ · CM 12-10 00:40 권장안): 미식별 학생 묶음 머리. '확인 필요'와 따로 한 줄로 알리고, 검토 마침 · 다시 스캔을 막지
/// 않는다. 미식별 후보는 학생 id가 없어 [scanReviewStudentCount]로 세면 한 명으로 합쳐지므로 줄 수를 그대로 쓴다.
/// 미식별 후보는 검토 대기에 저장하지 않는다(MMC 12-10: 학생 id가 없어 승인도 폐기도 거절되므로, 저장하면 켤 때마다
/// '검토 대기'로 남고 스캔마다 늘어난다 — CF · MMC (가)).
String scanReviewUnidentifiedTitle(int count) => '학생 $count명을 알아보지 못했습니다';
const scanReviewUnidentifiedNote = '플래너 업데이트 뒤 다시 스캔하세요 · 저장하지 않으며 검토를 마치는 데 걸리지 않습니다';

/// W1: 미식별 행의 폐기를 끈 까닭(백엔드가 `invalid_candidate`로 거절한다 — MMC 12-10).
const scanReviewUnidentifiedDiscardReason =
    '알아보지 못한 학생은 폐기할 수 없습니다. 저장되지 않으며 검토 마침으로 닫으면 됩니다.';

/// W1: 미식별 행의 '보류' — 저장하지 않고 넘어간다.
String scanReviewUnidentifiedSkipNotice(String name) =>
    '$name 후보는 저장하지 않습니다 · 플래너 업데이트 뒤 다시 스캔하세요. 이 검토에서는 넘어갑니다.';

/// W1: 남은 할 일이 없을 때(적용 · 폐기 · 그대로 둠 · 검토 대기 · 미식별만 남음) 목록 맨 위 '검토 마침' 줄.
const scanReviewFinishTitle = '검토를 마쳤습니다';
const scanReviewFinishLabel = '검토 마침';
String scanReviewFinishNote(int unidentified) => unidentified > 0
    ? '알아보지 못한 학생 $unidentified명은 저장하지 않고 닫습니다 · 플래너 업데이트 뒤 다시 스캔하세요'
    : '남은 학생이 없습니다 · 닫으면 스캔 고르기로 돌아갑니다';

/// U5(㉕-c): 학생 수 — 둘째 꼴 후보(`hoshino_battle#2`)는 기본 학생 후보와 함께 있으면 한 명으로 센다.
int scanReviewStudentCount(Iterable<ScanReviewEntry> entries) =>
    studentRowCount([for (final entry in entries) entry.studentId]);

List<ScanReviewEntry> scanReviewEntriesIn(
  List<ScanReviewEntry> entries,
  ScanReviewCategory category,
) => [
  for (final entry in entries)
    if (entry.category == category) entry,
];

/// 일괄 적용 대상: 바뀐 학생(문제 없음 · 계산 일치) 전부, 목록 순서.
List<ScanReviewEntry> scanReviewBulkTargets(List<ScanReviewEntry> entries) =>
    scanReviewEntriesIn(entries, ScanReviewCategory.changed);

/// R-91(사용자 12-03 22:46 · CM 23:00): 검증된 새 학생 — 확정값이 없어 '새 학생'으로 분류됐지만 문제(검토 요구 · 안전 밖
/// 근거 · 적용 실패 · 고친 값 오류)가 없고 계산 검증이 `verified`인 학생. 처음 스캔한 계정은 모든 학생이 여기 든다(⑳ 실기
/// '새 학생 234명'). `검증된 n명 모두 저장`이 이 학생들을 재검증 → 승인 → commit 한다. 미식별 학생은 넣지 않는다.
bool scanReviewVerifiedNew(ScanReviewEntry entry) =>
    entry.category == ScanReviewCategory.newStudent &&
    entry.calcMatched &&
    !entry.candidate.unidentifiedStudent;

/// R-91: `검증된 n명 모두 저장` 대상(목록 순서).
List<ScanReviewEntry> scanReviewVerifiedNewTargets(
  List<ScanReviewEntry> entries,
) => [
  for (final entry in entries)
    if (scanReviewVerifiedNew(entry)) entry,
];

/// R-91: 일괄 저장 단추 글자.
String scanReviewVerifiedSaveLabel(int count) => '검증된 $count명 모두 저장';

/// R-91: 일괄 저장 행 아래 줄(누르기 전).
const scanReviewVerifiedSaveNote = '검토할 까닭이 없는 학생만 · 저장 전에 한 번 더 재검증합니다';

/// ㉕-c S6: '그대로 두기' 대상 — 그대로(확정값과 같은 값 · 문제 없음) 학생, 미식별 제외, 목록 순서.
List<ScanReviewEntry> scanReviewKeepTargets(List<ScanReviewEntry> entries) => [
  for (final entry in entries)
    if (entry.category == ScanReviewCategory.unchanged &&
        !entry.candidate.unidentifiedStudent)
      entry,
];

/// ㉕-c S6: 한 명 '그대로 두기'(상세 주 버튼 자리) 글자.
({String title, String subtitle}) scanReviewKeepLabel(String name) =>
    (title: '$name 그대로 두기', subtitle: '확정값과 같습니다 · 저장하지 않고 이 결과를 닫습니다');

/// ㉕-c S6: '그대로' 묶음 일괄 단추 글자 · 아래 줄(아이템 보드 '그대로 n줄'과 짝).
String scanReviewKeepAllLabel(int count) => '그대로 $count명 확인';
const scanReviewKeepAllNote = '확정값과 같은 학생 · 저장하지 않고 결과만 닫습니다(값은 바뀌지 않습니다)';

/// ㉕-c S4: 이 실행에서 이미 다룬 후보(결과 다시 읽기 · 최근 결과로 다시 연 것)의 칩 글자.
const scanReviewResolvedAppliedLabel = '적용함';
const scanReviewResolvedDiscardedLabel = '폐기함';
const scanReviewResolvedKeptLabel = '그대로 둠';

/// ㉕-c S3: 형제 다시 읽기로 revision만 오른 같은 후보인가 — 학생 id · values가 같고 새 revision이 검토를 요구하지 않는다.
/// 이때만 보드의 '이 보드에서 검증함' 표시를 새 revision으로 옮긴다(X2SL 검토 대기 저장 표시 옮기기와 같은 잣대 · 계산 일치
/// 여부는 주 버튼 규칙 [scanReviewCanApply]가 따로 본다).
bool scanReviewSameAfterSiblingBump(
  ScannerCandidate previous,
  ScannerCandidate next,
) =>
    next.id == previous.id &&
    next.sessionId == previous.sessionId &&
    next.generation == previous.generation &&
    next.revision > previous.revision &&
    !next.reviewRequired &&
    previous.payload['student_id'] == next.payload['student_id'] &&
    historyCanonicalJson(previous.payload['values']) ==
        historyCanonicalJson(next.payload['values']);

/// X2S D3: 미식별 학생의 승인 · 적용 · 재검증 버튼을 끈 이유(툴팁).
const scanReviewUnidentifiedReason =
    '학생을 알아보지 못해 고치거나 적용할 수 없습니다. 플래너 업데이트 뒤 다시 스캔하세요.';

/// 행 칩 글자(X2S): 지금 revision 그대로 검토 대기에 저장했으면 `검토 대기`, 저장 전 미식별 학생은 `미식별`, 그 밖은 분류 칩.
String scanReviewRowChipLabel(ScanReviewEntry entry, {required bool saved}) {
  if (saved) return '검토 대기';
  if (entry.candidate.unidentifiedStudent) return '미식별';
  return entry.chipLabel;
}

/// X2S D1 (a): 일괄 실행이 검토 대기로 저장할 학생 — 백엔드가 검토를 요구했고(`review_required`) 승인되지 않았으며, 이 revision을
/// 아직 저장하지 않은 후보, 목록 순서. [saved]는 이미 검토 대기에 저장된 후보 id(같은 revision)다.
/// W1(㉖ · CF · MMC (가)): 미식별 학생은 넣지 않는다(저장하면 지울 길이 없다 — [scanReviewUnidentifiedTitle]).
List<ScanReviewEntry> scanReviewDeferTargets(
  List<ScanReviewEntry> entries, {
  Set<String> saved = const {},
}) => [
  for (final entry in entries)
    if (entry.candidate.reviewRequired &&
        !entry.candidate.approved &&
        !entry.candidate.unidentifiedStudent &&
        !saved.contains(entry.id))
      entry,
];

/// 값 묶음별 건수 요약(시안 `값 16건 · 레벨 4 · 스킬 7 · 장비 4 · 인연 1`).
String scanReviewChangeSummary(Iterable<ScanReviewChange> changes) {
  final list = changes.toList(growable: false);
  final counts = <String, int>{};
  for (final change in list) {
    counts.update(
      scanReviewGroupOf(change.field),
      (value) => value + 1,
      ifAbsent: () => 1,
    );
  }
  final order = [for (final (label, _) in scanReviewValueGroups) label, '기타'];
  return [
    '값 ${list.length}건',
    for (final label in order)
      if (counts[label] case final count?) '$label $count',
  ].join(' · ');
}

/// 행 칩. 새 학생은 값 묶음별로 합쳐 `없음 → 값 · 값`, 그 밖은 필드마다.
List<ScanReviewChip> scanReviewChips(ScanReviewEntry entry) {
  if (entry.category != ScanReviewCategory.newStudent) {
    return [
      for (final change in entry.changes)
        ScanReviewChip(
          label: change.label,
          beforeText: change.beforeText,
          afterText: change.afterText,
        ),
    ];
  }
  final grouped = <String, List<ScanReviewChange>>{};
  for (final change in entry.changes) {
    grouped.putIfAbsent(scanReviewGroupOf(change.field), () => []).add(change);
  }
  return [
    for (final MapEntry(key: label, value: changes) in grouped.entries)
      ScanReviewChip(
        label: label,
        beforeText: '없음',
        afterText: changes.map((change) => change.afterText).join(' · '),
      ),
  ];
}

/// 새 학생 행 첫 줄 설명(시안 `레벨 · 성급 · 스킬 · 장비 전체`).
String scanReviewNewStudentScope(ScanReviewEntry entry) {
  final groups = <String>[];
  for (final change in entry.changes) {
    final group = scanReviewGroupOf(change.field);
    if (!groups.contains(group)) groups.add(group);
  }
  return groups.isEmpty ? '—' : '${groups.join(' · ')} 전체';
}

/// 주 버튼 글자(시안 `노아 3건 적용` / `전용무기 Lv.30 · 레벨 90 · EX 4 → 확정값 · 나머지 값은 그대로`).
({String title, String subtitle}) scanReviewApplyLabel(
  String name,
  ScanReviewEntry entry,
) {
  final shown = entry.changes.take(3).map((change) {
    final label = _shortLabels[change.field] ?? change.label;
    return '$label ${change.afterText}';
  }).toList();
  final more = entry.changes.length - shown.length;
  final values = shown.isEmpty
      ? '—'
      : '${shown.join(' · ')}${more > 0 ? ' 외 $more건' : ''}';
  return (
    title: '$name ${entry.changes.length}건 적용',
    subtitle: '$values → 확정값 · 나머지 값은 그대로',
  );
}

/// 상세 주 버튼을 누를 수 있는가. 바뀐 학생은 바로, 새 학생은 이 보드에서 재검증한 revision이 계산 일치일 때만
/// (시안 `확정값이 없어 먼저 재검증합니다`), 확인 필요 · 그대로는 누를 수 없다(고쳐서 재검증하면 분류가 바뀐다).
bool scanReviewCanApply(ScanReviewEntry entry, {required bool revalidated}) =>
    entry.candidate.selectedIdentity != null
    ? entry.candidate.selectedIdentity!.status == 'verified' &&
          entry.calcMatched &&
          !entry.candidate.reviewRequired &&
          !entry.lowConfidence &&
          entry.reason != ScanReviewReason.invalidEdit
    : switch (entry.category) {
        ScanReviewCategory.changed => true,
        ScanReviewCategory.newStudent => revalidated && entry.calcMatched,
        ScanReviewCategory.needsReview || ScanReviewCategory.unchanged => false,
      };

/// X2AB: 계산 검증이 다른 복장 인연 랭크를 몰라 멈춘 확인 필요 행의 이유(X2AC: 고치기에 입력 길이 생겨 할 일을 적는다).
const scanReviewAlternateRankReason =
    '고치기에서 다른 복장 인연 랭크를 입력하거나 보유하지 않음을 고른 뒤 재검증하세요';

/// R-68(CM 11-30): 같은 행이 왜 확인 필요인지 한 줄. 위 이유('어떻게 푸는가')와 짝으로, 상태 줄이 비어 있을 때 그 자리에 둔다.
const scanReviewAlternateRankWhy = '다른 복장의 인연을 알 수 없어 능력치를 확인하지 못했습니다';

/// R-88: 애장품 칸에 강화 점만 보여 티어를 정하지 못한 근거의 source(백엔드 `student_weapon_unlock_adapter`).
const scanReviewFavoriteNotCheckedSource = 'favorite_tier_not_checked';

/// R-88: 직접 고르기 카드의 애장품 값(wire 값, 글자). 계약 r88 1절 — 화면에 고정이고 wire에는 목록이 없다.
const scanReviewFavoritePickOptions = <(String, String)>[
  ('empty', '없음'),
  ('T1', 'T1'),
  ('T2', 'T2'),
];

/// R-88: 직접 고르기 카드 한 줄 안내(칸 그림 없이 띄운다 — CM 12-03 10:20).
const scanReviewFavoritePickNote = '게임 화면에서 확인해 주세요';

/// R-88: 애장품이 사용자 답으로 닫힌 줄 — 이번 검토(`verified · user_review`) · 지난 검토 답 이어받음(`verified · user_carryover`).
const scanReviewUserConfirmedText = '직접 확인함';
const scanReviewUserCarryoverText = '지난번 직접 확인함';

/// R-88: 애장품 티어를 사용자에게 물어야 하는가 — 근거 `{equip4 · uncertain · favorite_tier_not_checked}`.
bool scanReviewNeedsFavoritePick(ScannerCandidate candidate) =>
    candidate.evidence.any(
      (evidence) =>
          evidence.field == 'equip4' &&
          evidence.status == 'uncertain' &&
          evidence.source == scanReviewFavoriteNotCheckedSource,
    );

/// R-88: 애장품이 사용자 답으로 닫혔으면 그 줄 글자(`직접 확인함` · `지난번 직접 확인함`), 아니면 null.
String? scanReviewFavoriteAnswerText(ScannerCandidate candidate) {
  for (final evidence in candidate.evidence) {
    if (evidence.field != 'equip4' || evidence.status != 'verified') continue;
    if (evidence.source == 'user_carryover') return scanReviewUserCarryoverText;
    if (evidence.source == 'user_review') return scanReviewUserConfirmedText;
  }
  return null;
}

/// R-88: 애장품 값 글자(`empty` = 없음, 그 밖은 받은 그대로, 없으면 —).
String scanReviewFavoriteValueText(Object? value) {
  for (final (wire, label) in scanReviewFavoritePickOptions) {
    if (value == wire) return label;
  }
  return value == null ? '—' : '$value';
}

/// 재검증 실패 문구. R-88: 장비 값이 허용 집합 밖이라는 `invalid_payload`에 `details.field`가 있으면 그 칸 이름과
/// 다시 고르라는 말을 둔다(계약 r88 3절). R-102: 저장 쪽 문구 표에 있는 코드(`session_not_found` 등)와 응답을 못 받은
/// 경우(시간 초과 · 끊김)는 그 한국어 안내다([scanReviewWriteErrorText]). 그 밖은 원문 그대로다.
String scanReviewRevalidateErrorText(Object error) {
  if (error case BackendRemoteException(
    code: 'invalid_payload',
    :final details?,
  ) when details['field'] is String) {
    final field = scanReviewFieldLabel(details['field'] as String);
    return '재검증 실패: $field 값을 받을 수 없습니다. 그 칸을 다시 골라 주십시오 (invalid_payload)';
  }
  return '재검증 실패: ${scanReviewWriteErrorText(error)}';
}

/// X2AC: 다른 복장 줄의 비지 않은 랭크 칸이 1~100 정수가 아닐 때의 행 오류(요청을 보내지 않는다).
const scanReviewAlternateRankError =
    '다른 복장 인연 랭크는 1~100으로 입력하거나 보유하지 않음을 고르세요.';

/// X2AB: 재검증 전인 확인 필요 행의 이유.
const scanReviewRevalidateFirstReason = '고치기에서 값을 확인하고 재검증하면 적용할 수 있습니다';

/// X2AB: 재검증 뒤에도 확인 필요인 행의 이유(뒤에 머리 칩과 같은 이유를 붙일 수 있다).
const scanReviewRevalidateFailedReason = '재검증을 통과하지 못했습니다';

/// 재검증 요청의 reason(백엔드 audit에 남는다).
const _revalidateAuditReason = 'edited_and_revalidated_in_scan_page';

/// 계산 검증 근거가 `dependency_missing`이고 details `dependencies`에 `alternate_relationship`가 있다.
bool scanReviewNeedsAlternateRank(ScannerCandidate candidate) =>
    candidate.evidence.any((evidence) {
      if (evidence.field != scanReviewStatValidationField ||
          evidence.status != 'dependency_missing') {
        return false;
      }
      final dependencies = evidence.details?['dependencies'];
      return dependencies is List &&
          dependencies.any(
            (row) => row is Map && row['kind'] == 'alternate_relationship',
          );
    });

/// MFE1: 계산 검증 근거(상태 무관)의 details `dependencies` 중 `kind == 'candidate_field'`이고 `key`가 확정 값 필드인
/// key. 고치기는 판독값이 없는 이 필드도 빈 입력칸으로 보인다. 어떤 필드가 누락인지는 백엔드 목록만 따른다(프론트는
/// 무기 등 적용 여부를 판단하지 않는다). 다른 kind · 모르는 key · 잘못된 모양은 건너뛴다.
Set<String> scanReviewMissingCandidateFields(ScannerCandidate candidate) => {
  for (final evidence in candidate.evidence)
    if (evidence.field == scanReviewStatValidationField)
      if (evidence.details?['dependencies'] case final List dependencies)
        for (final row in dependencies)
          if (row case {
            'kind': 'candidate_field',
            'key': final String key,
          } when scanStudentConfirmedValueFields.contains(key))
            key,
};

/// 지금 revision이 재검증 응답이다: 마지막 audit가 바로 앞 revision의 재검증이다(검토 대기에서 복원한 행처럼 이 보드가
/// 재검증하지 않았어도).
bool scanReviewRevisionRevalidated(ScannerCandidate candidate) {
  final last = candidate.audit.lastOrNull;
  return last != null &&
      last['reason'] == _revalidateAuditReason &&
      last['from_revision'] == candidate.revision - 1;
}

/// X2AB: 확인 필요 행의 상세 주 버튼이 꺼진 이유 한 줄. 확인 필요가 아니거나 미식별(툴팁이 따로 있다)이면 null.
/// [revalidated] = 이 보드에서 지금 revision을 재검증해 받았다. 다른 복장 인연 > 재검증 전 > 재검증 뒤에도 막힘 순서이고,
/// 마지막은 머리 칩과 같은 이유(`확인 필요 · 묶음` · `신뢰도 낮음`)가 있으면 붙인다(새 이유는 만들지 않는다).
String? scanReviewApplyBlockedReason(
  ScanReviewEntry entry, {
  required bool revalidated,
}) {
  final candidate = entry.candidate;
  if (entry.category != ScanReviewCategory.needsReview ||
      candidate.unidentifiedStudent ||
      (candidate.selectedIdentity != null &&
          (candidate.selectedIdentity!.status != 'verified' ||
              scanReviewCanApply(entry, revalidated: revalidated)))) {
    return null;
  }
  if (scanReviewNeedsAlternateRank(candidate)) {
    return scanReviewAlternateRankReason;
  }
  if (!revalidated && !scanReviewRevisionRevalidated(candidate)) {
    return scanReviewRevalidateFirstReason;
  }
  final flagged = scanReviewOrderedFields(entry.flaggedFields);
  final detail = flagged.isNotEmpty
      ? '확인 필요 · ${scanReviewGroupOf(flagged.first)}'
      : entry.lowConfidence
      ? entry.chipLabel
      : null;
  return detail == null
      ? scanReviewRevalidateFailedReason
      : '$scanReviewRevalidateFailedReason · $detail';
}

/// R-68: 주 버튼이 꺼진 이유가 다른 복장 인연일 때만 '왜' 한 줄([scanReviewAlternateRankWhy]), 아니면 null.
/// 상태 줄은 오류 · 적용 결과 · 보드 알림이 없을 때만 이 줄을 쓴다(이유 칸은 두 줄 그대로).
String? scanReviewApplyBlockedWhy(
  ScanReviewEntry entry, {
  required bool revalidated,
}) =>
    scanReviewApplyBlockedReason(entry, revalidated: revalidated) ==
        scanReviewAlternateRankReason
    ? scanReviewAlternateRankWhy
    : null;

/// 계산 검증 근거의 `details[key]`(expected · observed · delta). 없으면 빈 맵.
Map<String, dynamic> scanReviewStatDetail(
  ScannerCandidate candidate,
  String key,
) {
  for (final evidence in candidate.evidence) {
    if (evidence.field != scanReviewStatValidationField) continue;
    final value = evidence.details?[key];
    if (value is Map) return Map<String, dynamic>.from(value);
  }
  return const {};
}

/// 폴백 카드 계산 줄(시안 `계산 공격력 5,812 = 화면 5,812`). 계산값 · 화면값이 실제 근거에 있을 때만, 없으면 null.
/// 같음/다름은 백엔드 판정(`verified` = 화면과 ±2 안)을 따른다.
({String text, bool matched})? scanReviewAttackLine(ScanReviewEntry entry) {
  final expected = scanReviewStatDetail(entry.candidate, 'expected');
  final observed = scanReviewStatDetail(entry.candidate, 'observed');
  final calculated = expected['AttackPower'];
  final screen = observed['AttackPower'];
  if (calculated is! num || screen is! num) return null;
  final matched = entry.calcMatched;
  return (
    text:
        '계산 공격력 ${scanReviewGroupedInt(calculated.round())} '
        '${matched ? '=' : '≠'} 화면 ${scanReviewGroupedInt(screen.round())}',
    matched: matched,
  );
}
