// 메타데이터 관리 도구 학생 추가 승인 strict 계약(MMC `developer-tools-metadata-additions-v1` 초안 5, 2026-11-25 —
// `debug/mm_complete_20261117/regen/contract/`, CF 대조 `debug/cf_additions_contract_20261124/reply-draft5.md`).
//
// 읽기 2(`form.get` · `approvals.get`)와 쓰기 2(`approve` · `hold`)다. A · B · 감지와 같은 방식이다.
// - 요청은 exact `{version: 1, method, params}`이고 보내기 전에 계약 모양을 검사한다([MmAdditionRequest]). 받은 요청 문서도
//   같은 규칙으로 읽는다([MmAdditionRequest.fromJson] — Mock 출처와 시험이 쓴다).
// - 읽기 응답은 `response_<method>` 또는 `error`(details 없음)다. 쓰기 응답은 `response_<method>`(쓰기 Page — available ·
//   partial만) 또는 `error_write`다. `error_write`의 Validation은 늘 `details.problems`(문제 코드 닫힌 13종 · 표 순서 · 겹침
//   없음)를 달고, 다른 오류 종류는 details가 없다. 서버 message는 로그용이라 화면이 보이지 않는다.
// - 닫힌 enum: phase 3 · 승인 상태 2 · 문제 13 · 안내 4 · 사유 9 · counts 5 · 애장품 2 · `kr_release`(YYYY-MM-DD ·
//   `released` · null).
// - `rules`: 상수 칸(정규식 · 길이 · 거둔 꼴 · `screen_checkable` 9코드 순서까지)과 목록 한도 · 겹침 없음을 잰다. schema보다 한
//   걸음 더(계약 `$comment`의 해석기 규칙): `students`의 id 집합 = `taken_ids`(students_ids_equal_taken_ids), `students`에 같은 id
//   없음(students_ids_unique). 행 전체 같음(uniqueItems)은 따로 잰다.
// - 화면 검사([mmAdditionScreenCheck])는 계약 B대로 앞뒤 공백 제거 + ASCII 소문자 + 전체 일치만 한다. NFC · casefold를 포함한
//   최종 판정은 백엔드 `approve`가 하고, 거절이면 [MmAdditionWriteError.problems]로 돌아온다.
// - 한국어 문구는 계약 labels 파일(`developer-tools-metadata-additions-v1.labels.json`) 그대로 고정한다(시험이 대조한다).
part of 'mm_read_contract.dart';

/// 학생 추가 4 메서드 이름.
abstract final class MmAdditionsMethod {
  static const formGet = 'metadata.manager.update.candidates.student.form.get';
  static const approvalsGet =
      'metadata.manager.update.candidates.student.approvals.get';
  static const approve = 'metadata.manager.update.candidates.student.approve';
  static const hold = 'metadata.manager.update.candidates.student.hold';

  static const all = [formGet, approvalsGet, approve, hold];

  /// 화면에서 사람만 하는 쓰기(MCP에는 없다).
  static const writes = {approve, hold};
}

// --- 모양 ---------------------------------------------------------------------------------------------------

final _addSha = RegExp(r'^[a-f0-9]{64}$');
final _addDateTime = RegExp(
  r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(\.\d+)?Z$',
);
final _addShortText = RegExp(r'^[^\x00-\x1f\x7f]+$');
final _addControl = RegExp(r'[\x00-\x1f\x7f]');
final _addCandidateId = RegExp(r'^cand\.student\.[0-9]+$');
final _addStudentId = RegExp(r'^[a-z0-9_]{1,128}$');
final _addVersionId = RegExp(r'^jp-[a-z0-9][a-z0-9._-]*$');
final _addSegment = RegExp(r'^[a-z][a-z0-9]*(_[a-z0-9]+)*$');
final _addKrDate = RegExp(
  r'^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$',
);

/// 표시 이름 · 사유 최대 길이(코드 포인트).
const mmAdditionShortTextMax = 100;

/// `kr_release`의 "날짜 모름" 값.
const mmAdditionKrReleased = 'released';

/// 계약 `rules`의 상수 칸.
abstract final class MmAdditionRuleConst {
  static const idPattern = r'^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$';
  static const idMinLength = 2;
  static const idMaxLength = 32;
  static const machinePattern = r'^(jp|ch|cand)_[0-9]+$';
}

/// `short_text`(1 ~ 100자, 제어 문자 없음)인가.
bool mmAdditionIsShortText(String value) =>
    _addShortText.hasMatch(value) &&
    mmReadLength(value) <= mmAdditionShortTextMax;

/// `kr_release` 값(YYYY-MM-DD · released · null)인가.
bool mmAdditionIsKrRelease(String? value) =>
    value == null ||
    value == mmAdditionKrReleased ||
    _addKrDate.hasMatch(value);

/// `kr_release` 날짜(YYYY-MM-DD) 꼴인가.
bool mmAdditionIsKrDate(String value) => _addKrDate.hasMatch(value);

/// 학생 추가 후보 id(`cand.student.<n>`, 최대 128자)인가.
bool mmAdditionIsCandidateId(String value) =>
    _addCandidateId.hasMatch(value) && value.length <= 128;

// --- 닫힌 목록(한국어 = labels.json) -------------------------------------------------------------------------

/// 문제 코드 13종(표 순서 — labels `problem_code`).
enum MmAdditionProblem {
  idShape('id_shape', '영어 소문자로 시작하고 소문자 · 숫자 · 밑줄 한 개씩만 씁니다(2~32자).'),
  idMachineForm('id_machine_form', '감지 번호로 만든 id는 쓰지 않습니다. 학생 이름으로 정해 주세요.'),
  idTaken('id_taken', '이미 있는 학생 id입니다.'),
  idAlias('id_alias', '다른 학생의 별명과 같습니다.'),
  idBlocked('id_blocked', '옷 이름만으로는 id를 만들 수 없습니다.'),
  idCostumeOnly('id_costume_only', '옷 이름만으로는 id를 만들 수 없습니다.'),
  idBatchDuplicate('id_batch_duplicate', '이 업데이트의 다른 학생에게 이미 쓴 id입니다.'),
  idDerivedTaken('id_derived_taken', '같은 이름의 그림 · 아이템이 이미 있습니다.'),
  idLocked('id_locked', '승인한 id는 바꾸지 않습니다. 바꾸려면 먼저 보류로 승인을 풉니다.'),
  nameShape('name_shape', '표시 이름을 확인해 주세요.'),
  nameTaken('name_taken', '이미 있는 학생 이름입니다.'),
  alreadyInstalled('already_installed', '설치된 학생은 바꾸지 않습니다.'),
  requestShape('request_shape', '요청 꼴이 맞지 않습니다(화면 오류). 화면을 다시 열어 주세요.');

  const MmAdditionProblem(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 화면이 스스로 재는 9코드(계약 `rules.screen_checkable` const — 순서까지).
const mmAdditionScreenCheckable = [
  MmAdditionProblem.idShape,
  MmAdditionProblem.idMachineForm,
  MmAdditionProblem.idTaken,
  MmAdditionProblem.idAlias,
  MmAdditionProblem.idBlocked,
  MmAdditionProblem.idCostumeOnly,
  MmAdditionProblem.idBatchDuplicate,
  MmAdditionProblem.nameShape,
  MmAdditionProblem.nameTaken,
];

/// 안내 코드 4종(labels `notice_code`).
enum MmAdditionNotice {
  idCostumeHint(
    'id_costume_hint',
    "'{base_id}'({base_name})의 다른 옷으로 보입니다. 묶음은 '{group}'입니다.",
  ),
  costumeNew('costume_new', '처음 쓰는 옷 이름입니다.'),
  costumeMismatch('costume_mismatch', 'id의 옷 이름과 표시 이름의 옷이 다릅니다.'),
  digitSegment('digit_segment', '숫자만인 부분은 지금 카탈로그에 없습니다.');

  const MmAdditionNotice(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 묶음이 null일 때의 옷 안내(labels `notice_code_group_null.id_costume_hint`).
const mmAdditionCostumeHintGroupNull = "'{base_id}'({base_name})의 다른 옷으로 보입니다.";

/// 학생이 어디에 있는가(labels `phase`).
enum MmAdditionPhase {
  candidate('candidate', '승인 대기 · 고칠 수 있음'),
  awaitingInstall('awaiting_install', '재생성 · 설치 대기 · 보류로 풀 수 있음'),
  installed('installed', '설치됨 · 바꾸지 않음');

  const MmAdditionPhase(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 승인 행 상태(labels `state`).
enum MmAdditionState {
  approved('approved', '승인'),
  held('held', '보류');

  const MmAdditionState(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// Page 사유 9종(labels `reason`).
enum MmAdditionReason {
  lockUnavailable('lock_unavailable', '고정 기록(lock)을 읽지 못했습니다.'),
  storeDisconnected('store_disconnected', '자료 저장소가 연결되어 있지 않습니다.'),
  catalogUnavailable('catalog_unavailable', '카탈로그를 읽지 못했습니다.'),
  noNewVersion('no_new_version', '아직 적재된 새 JP 버전이 없습니다(후보 없음이 아님).'),
  candidateVersionsAmbiguous(
    'candidate_versions_ambiguous',
    '고정되지 않은 JP 버전이 여러 개입니다.',
  ),
  sourceVerificationUnavailable(
    'source_verification_unavailable',
    '저장소 자료 검증에 실패했습니다.',
  ),
  recordsUnavailable('records_unavailable', '검토 기록 파일을 읽지 못했습니다(사용자 폴더).'),
  aliasesUnavailable('aliases_unavailable', '별명 색인을 읽지 못해 별명 검사를 하지 못했습니다.'),
  blockedStandaloneReviewPending(
    'blocked_standalone_review_pending',
    '단독 금지 목록이 아직 검토 전입니다.',
  );

  const MmAdditionReason(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 승인 목록 counts 5칸(labels `counts`).
enum MmAdditionCount {
  approved('approved', '승인'),
  held('held', '보류'),
  invalid('invalid', '후보가 바뀌어 풀림'),
  awaitingInstall('awaiting_install', '설치 대기'),
  installed('installed', '설치됨');

  const MmAdditionCount(this.wire, this.label);

  final String wire;
  final String label;
}

/// 애장품 칸.
enum MmAdditionFavorite {
  yes('yes'),
  no('no');

  const MmAdditionFavorite(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// labels의 나머지 문구(`check_note` · `input_help` · `kr_release`).
abstract final class MmAdditionText {
  /// 화면이 못 재는 코드에 붙는 줄(`check_note.at_approve`).
  static const checkAtApprove = '승인할 때 한 번 더 확인합니다.';

  static const helpStudentId =
      '학생 id는 영어 소문자 · 숫자 · 밑줄로 씁니다(예: hoshino). 다른 옷 학생은 <기본 id>_<옷> 꼴입니다(예: hoshino_swimsuit). '
      '설치된 뒤에는 id를 바꾸지 않습니다.';
  static const helpDisplayName =
      "다른 옷 학생은 '이름(옷)' 꼴로 씁니다(예: 호시노(수영복)). 묶음과 옷은 여기서 나눠 보입니다.";
  static const helpKrRelease =
      "한국 서버 출시일입니다. 날짜를 모르면 '출시됨', 아직이면 비워 둡니다 — 비우면 'JP 전용'으로 표시됩니다.";

  /// `kr_release.released`.
  static const krReleased = '출시됨(날짜 모름)';

  /// `kr_release.null`.
  static const krNull = 'JP 전용(한국 미출시)';
}

/// `kr_release` 표시 글(날짜는 그대로).
String mmAdditionKrReleaseLabel(String? value) => switch (value) {
  null => MmAdditionText.krNull,
  mmAdditionKrReleased => MmAdditionText.krReleased,
  final date => date,
};

// --- 읽기 도움 --------------------------------------------------------------------------------------------------

String _addShort(_Obj object, String key) {
  final value = object.string(key);
  if (!mmAdditionIsShortText(value)) {
    throw MmReadFormatException(
      '${object.at(key)}: 1 ~ 100자 · 제어 문자 없는 글이 아닙니다',
    );
  }
  return value;
}

String? _addNullableShort(_Obj object, String key) =>
    object.raw(key) == null ? null : _addShort(object, key);

String _addText(_Obj object, String key, int max) {
  final value = object.string(key);
  if (mmReadLength(value) > max) {
    throw MmReadFormatException('${object.at(key)}: $max자를 넘습니다');
  }
  return value;
}

String? _addNullableText(_Obj object, String key, int max) =>
    object.raw(key) == null ? null : _addText(object, key, max);

String _addPattern(_Obj object, String key, RegExp pattern, {int? max}) {
  final value = object.string(key);
  if (!pattern.hasMatch(value) || (max != null && value.length > max)) {
    throw MmReadFormatException('${object.at(key)}: 모양이 다릅니다');
  }
  return value;
}

String? _addNullablePattern(_Obj object, String key, RegExp pattern) =>
    object.raw(key) == null ? null : _addPattern(object, key, pattern);

int _addInt(_Obj object, String key, {int? min, int? max}) {
  final value = object.raw(key);
  if (value is! int ||
      (min != null && value < min) ||
      (max != null && value > max)) {
    throw MmReadFormatException('${object.at(key)}: 범위 안 정수가 아닙니다');
  }
  return value;
}

String? _addKrRelease(_Obj object, String key) {
  final value = object.raw(key);
  if (value == null) return null;
  if (value is! String || !mmAdditionIsKrRelease(value)) {
    throw MmReadFormatException(
      '${object.at(key)}: YYYY-MM-DD · released · null이 아닙니다',
    );
  }
  return value;
}

/// 문자열 목록: 개수 한도 · 항목 검사 · (필요하면) 겹침 없음.
List<String> _addStrings(
  _Obj object,
  String key, {
  required int maxItems,
  required bool Function(String value) valid,
  bool unique = false,
}) {
  final values = object.strings(key);
  if (values.length > maxItems) {
    throw MmReadFormatException('${object.at(key)}: $maxItems개를 넘습니다');
  }
  for (final (index, value) in values.indexed) {
    if (!valid(value)) {
      throw MmReadFormatException('${object.at(key)}[$index]: 모양이 다릅니다');
    }
  }
  if (unique && values.toSet().length != values.length) {
    throw MmReadFormatException('${object.at(key)}: 값이 겹칩니다');
  }
  return List.unmodifiable(values);
}

/// 닫힌 코드 목록(겹침 없음 · 개수 한도).
List<T> _addCodes<T>(
  _Obj object,
  String key,
  Map<String, T> byWire, {
  required int maxItems,
  int minItems = 0,
}) {
  final raw = object.list(key);
  final values = [
    for (final (index, item) in raw.indexed)
      if (item is String && byWire[item] != null)
        byWire[item] as T
      else
        throw MmReadFormatException(
          '${object.at(key)}[$index]: 닫힌 목록 ${byWire.length}종이 아닙니다',
        ),
  ];
  if (values.length > maxItems || values.length < minItems) {
    throw MmReadFormatException(
      '${object.at(key)}: $minItems ~ $maxItems개가 아닙니다',
    );
  }
  if (values.toSet().length != values.length) {
    throw MmReadFormatException('${object.at(key)}: 코드가 겹칩니다');
  }
  return List.unmodifiable(values);
}

// --- 자료 꼴 --------------------------------------------------------------------------------------------------

/// 옷 마디 하나(`swimsuit` → `수영복`).
@immutable
class MmAdditionCostume {
  const MmAdditionCostume({
    required this.segment,
    required this.variant,
    required this.count,
  });

  factory MmAdditionCostume.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'segment', 'variant', 'count'});
    return MmAdditionCostume(
      segment: _addPattern(object, 'segment', _addSegment, max: 32),
      variant: _addShort(object, 'variant'),
      count: _addInt(object, 'count', min: 0),
    );
  }

  final String segment;
  final String variant;
  final int count;
}

/// 카탈로그 학생 한 명(옷 안내 표시에만 쓴다 — 비교는 `taken_ids` · `taken_display_names`).
@immutable
class MmAdditionStudent {
  const MmAdditionStudent({
    required this.id,
    required this.displayName,
    required this.group,
  });

  factory MmAdditionStudent.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'id', 'display_name', 'group'});
    return MmAdditionStudent(
      id: _addPattern(object, 'id', _addStudentId),
      displayName: _addShort(object, 'display_name'),
      group: _addNullableShort(object, 'group'),
    );
  }

  final String id;

  /// 카탈로그 표시 꼴 그대로(정규화 전).
  final String displayName;

  /// null이면 묶음 없는 안내 문구를 쓴다.
  final String? group;
}

/// 화면 검사 · 백엔드 검사가 함께 쓰는 규칙표(설계 2.2).
@immutable
class MmAdditionRules {
  MmAdditionRules._({
    required this.takenIds,
    required this.takenDisplayNames,
    required this.aliases,
    required this.blocked,
    required this.blockedVerified,
    required this.costumes,
    required this.batchIds,
    required this.screenCheckable,
    required this.students,
  }) : _taken = takenIds.toSet(),
       _names = takenDisplayNames.toSet(),
       _aliases = aliases.toSet(),
       _blocked = blocked.toSet(),
       _segments = {for (final costume in costumes) costume.segment},
       _batch = batchIds.toSet(),
       _students = {for (final student in students) student.id: student};

  factory MmAdditionRules.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id_pattern',
      'id_min_length',
      'id_max_length',
      'machine_pattern',
      'taken_ids',
      'taken_display_names',
      'aliases',
      'blocked',
      'blocked_verified',
      'costumes',
      'batch_ids',
      'screen_checkable',
      'students',
    });
    object.constant('id_pattern', MmAdditionRuleConst.idPattern);
    object.constant('id_min_length', MmAdditionRuleConst.idMinLength);
    object.constant('id_max_length', MmAdditionRuleConst.idMaxLength);
    object.constant('machine_pattern', MmAdditionRuleConst.machinePattern);
    final screenCheckable = object.list('screen_checkable');
    if (screenCheckable.length != mmAdditionScreenCheckable.length ||
        [
          for (final (index, code) in mmAdditionScreenCheckable.indexed)
            screenCheckable[index] == code.wire,
        ].contains(false)) {
      throw MmReadFormatException(
        '${object.at('screen_checkable')}: 계약의 9코드(순서까지)가 아닙니다',
      );
    }
    final takenIds = _addStrings(
      object,
      'taken_ids',
      maxItems: 4096,
      valid: _addStudentId.hasMatch,
      unique: true,
    );
    final costumesRaw = object.list('costumes');
    if (costumesRaw.length > 256) {
      throw MmReadFormatException('${object.at('costumes')}: 256개를 넘습니다');
    }
    final studentsRaw = object.list('students');
    if (studentsRaw.length > 4096) {
      throw MmReadFormatException('${object.at('students')}: 4096개를 넘습니다');
    }
    final students = object.objects('students', MmAdditionStudent.fromJson);
    // uniqueItems(행 전체 같음)와 해석기 규칙 students_ids_unique(id 같음)를 따로 잰다.
    final rows = {
      for (final student in students)
        (student.id, student.displayName, student.group),
    };
    if (rows.length != students.length) {
      throw MmReadFormatException('${object.at('students')}: 같은 행이 겹칩니다');
    }
    final ids = {for (final student in students) student.id};
    if (ids.length != students.length) {
      throw MmReadFormatException(
        '${object.at('students')}: 같은 id가 두 번 있습니다(students_ids_unique)',
      );
    }
    if (ids.length != takenIds.length || !ids.containsAll(takenIds)) {
      throw MmReadFormatException(
        '${object.at('students')}: id 집합이 taken_ids와 다릅니다(students_ids_equal_taken_ids)',
      );
    }
    return MmAdditionRules._(
      takenIds: takenIds,
      takenDisplayNames: _addStrings(
        object,
        'taken_display_names',
        maxItems: 4096,
        valid: mmAdditionIsShortText,
        unique: true,
      ),
      aliases: _addStrings(
        object,
        'aliases',
        maxItems: 8192,
        valid: (value) => mmReadLength(value) <= 200,
      ),
      blocked: _addStrings(
        object,
        'blocked',
        maxItems: 256,
        valid: (value) => mmReadLength(value) <= 100,
      ),
      blockedVerified: object.boolean('blocked_verified'),
      costumes: List.unmodifiable(
        object.objects('costumes', MmAdditionCostume.fromJson),
      ),
      batchIds: _addStrings(
        object,
        'batch_ids',
        maxItems: 512,
        valid: _addStudentId.hasMatch,
        unique: true,
      ),
      screenCheckable: mmAdditionScreenCheckable,
      students: List.unmodifiable(students),
    );
  }

  final List<String> takenIds;

  /// 정규화(NFC · 공백 정리 · casefold)된 표시 이름.
  final List<String> takenDisplayNames;
  final List<String> aliases;
  final List<String> blocked;

  /// false = 단독 금지 목록이 검토 대기(바뀔 수 있음). 목록에 있는 이름은 지금도 금지라 화면도 그대로 잰다.
  final bool blockedVerified;
  final List<MmAdditionCostume> costumes;
  final List<String> batchIds;
  final List<MmAdditionProblem> screenCheckable;
  final List<MmAdditionStudent> students;

  final Set<String> _taken;
  final Set<String> _names;
  final Set<String> _aliases;
  final Set<String> _blocked;
  final Set<String> _segments;
  final Set<String> _batch;
  final Map<String, MmAdditionStudent> _students;

  /// 화면이 못 재는 코드(승인할 때 백엔드가 잰다).
  List<MmAdditionProblem> get atApprove => [
    for (final problem in MmAdditionProblem.values)
      if (!screenCheckable.contains(problem)) problem,
  ];

  MmAdditionStudent? student(String id) => _students[id];
}

/// 사람이 학생을 알아보게 하는 도움 표시(제안 id 없음).
@immutable
class MmAdditionHelper {
  const MmAdditionHelper({
    required this.label,
    required this.devName,
    required this.schoolRaw,
    required this.schoolLabel,
  });

  factory MmAdditionHelper.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'label',
      'dev_name',
      'school_raw',
      'school_label',
      'portrait',
    });
    if (object.raw('portrait') != null) {
      throw MmReadFormatException('${object.at('portrait')}: null이어야 합니다');
    }
    return MmAdditionHelper(
      label: _addText(object, 'label', 256),
      devName: _addNullableText(object, 'dev_name', 256),
      schoolRaw: _addNullableText(object, 'school_raw', 200),
      schoolLabel: _addNullableText(object, 'school_label', 100),
    );
  }

  /// 일본어 이름.
  final String label;
  final String? devName;
  final String? schoolRaw;
  final String? schoolLabel;
}

/// 승인 행(검토 기록 한 줄 + 근거가 아직 맞는지 + phase).
@immutable
class MmAdditionApproval {
  const MmAdditionApproval({
    required this.candidateId,
    required this.characterId,
    required this.state,
    required this.studentId,
    required this.displayName,
    required this.group,
    required this.variant,
    required this.hasFavoriteItem,
    required this.reason,
    required this.recordedAt,
    required this.subjectValid,
    required this.krRelease,
    required this.phase,
  });

  factory MmAdditionApproval.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'candidate_id',
      'character_id',
      'state',
      'student_id',
      'display_name',
      'group',
      'variant',
      'has_favorite_item',
      'reason',
      'recorded_at',
      'subject_valid',
      'kr_release',
      'phase',
    });
    final state = object.choice('state', MmAdditionState.byWire);
    final studentId = _addNullablePattern(object, 'student_id', _addStudentId);
    final displayName = _addNullableShort(object, 'display_name');
    final group = _addNullableShort(object, 'group');
    final favorite = object.nullableChoice(
      'has_favorite_item',
      MmAdditionFavorite.byWire,
    );
    if (state == MmAdditionState.approved &&
        (studentId == null ||
            displayName == null ||
            group == null ||
            favorite == null)) {
      throw MmReadFormatException(
        '$path: 승인 행에는 id · 표시 이름 · 묶음 · 애장품 칸이 있습니다',
      );
    }
    final phase = object.choice('phase', MmAdditionPhase.byWire);
    final subjectValid = object.boolean('subject_valid');
    if (phase == MmAdditionPhase.installed &&
        (state != MmAdditionState.approved || !subjectValid)) {
      throw MmReadFormatException('$path: 설치된 학생은 맞는 승인 행으로만 남습니다');
    }
    return MmAdditionApproval(
      candidateId: _addPattern(
        object,
        'candidate_id',
        _addCandidateId,
        max: 128,
      ),
      characterId: _addInt(object, 'character_id'),
      state: state,
      studentId: studentId,
      displayName: displayName,
      group: group,
      variant: _addNullableShort(object, 'variant'),
      hasFavoriteItem: favorite,
      reason: _addNullableShort(object, 'reason'),
      recordedAt: _addPattern(object, 'recorded_at', _addDateTime),
      subjectValid: subjectValid,
      krRelease: _addKrRelease(object, 'kr_release'),
      phase: phase,
    );
  }

  final String candidateId;
  final int characterId;
  final MmAdditionState state;
  final String? studentId;
  final String? displayName;
  final String? group;
  final String? variant;
  final MmAdditionFavorite? hasFavoriteItem;
  final String? reason;
  final String recordedAt;

  /// false = 새 버전 행이 승인과 더는 맞지 않음(승인으로 세지 않는다).
  final bool subjectValid;
  final String? krRelease;
  final MmAdditionPhase phase;

  /// 맞는 승인인가(보류 · 풀림이 아님).
  bool get approved => state == MmAdditionState.approved && subjectValid;
}

/// 단추 하나가 켜졌는가 + 꺼진 이유(서버 표시 글).
@immutable
class MmAdditionCapability {
  const MmAdditionCapability({
    required this.enabled,
    required this.disabledReason,
  });

  factory MmAdditionCapability.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'enabled', 'disabled_reason'});
    return MmAdditionCapability(
      enabled: object.boolean('enabled'),
      disabledReason: _addNullableShort(object, 'disabled_reason'),
    );
  }

  final bool enabled;
  final String? disabledReason;
}

/// `form.get` data: 후보 하나의 도움 표시 · 규칙표 · 지금 승인 · 단추.
@immutable
class MmAdditionForm {
  const MmAdditionForm({
    required this.candidateId,
    required this.characterId,
    required this.toVersionId,
    required this.helper,
    required this.rules,
    required this.approval,
    required this.canApprove,
    required this.phase,
    required this.canHold,
  });

  factory MmAdditionForm.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'candidate_id',
      'character_id',
      'to_version_id',
      'helper',
      'rules',
      'approval',
      'can_approve',
      'phase',
      'can_hold',
    });
    final phase = object.choice('phase', MmAdditionPhase.byWire);
    final canApprove = MmAdditionCapability.fromJson(
      object.raw('can_approve'),
      object.at('can_approve'),
    );
    final canHold = MmAdditionCapability.fromJson(
      object.raw('can_hold'),
      object.at('can_hold'),
    );
    if (phase == MmAdditionPhase.installed &&
        (canApprove.enabled || canHold.enabled)) {
      throw MmReadFormatException('$path: 설치된 학생은 승인 · 보류 단추가 꺼져 있습니다');
    }
    final approvalRaw = object.raw('approval');
    return MmAdditionForm(
      candidateId: _addPattern(
        object,
        'candidate_id',
        _addCandidateId,
        max: 128,
      ),
      characterId: _addInt(object, 'character_id'),
      toVersionId: _addPattern(
        object,
        'to_version_id',
        _addVersionId,
        max: 128,
      ),
      helper: MmAdditionHelper.fromJson(
        object.raw('helper'),
        object.at('helper'),
      ),
      rules: MmAdditionRules.fromJson(object.raw('rules'), object.at('rules')),
      approval: approvalRaw == null
          ? null
          : MmAdditionApproval.fromJson(approvalRaw, object.at('approval')),
      canApprove: canApprove,
      phase: phase,
      canHold: canHold,
    );
  }

  final String candidateId;
  final int characterId;
  final String toVersionId;
  final MmAdditionHelper helper;
  final MmAdditionRules rules;
  final MmAdditionApproval? approval;
  final MmAdditionCapability canApprove;
  final MmAdditionPhase phase;
  final MmAdditionCapability canHold;
}

/// 승인 목록 counts.
@immutable
class MmAdditionCounts {
  const MmAdditionCounts(this.values);

  factory MmAdditionCounts.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, {
      for (final count in MmAdditionCount.values) count.wire,
    });
    return MmAdditionCounts({
      for (final count in MmAdditionCount.values)
        count: _addInt(object, count.wire, min: 0),
    });
  }

  final Map<MmAdditionCount, int> values;

  int operator [](MmAdditionCount count) => values[count] ?? 0;
}

/// `approvals.get` data.
@immutable
class MmAdditionApprovals {
  const MmAdditionApprovals({
    required this.toVersionId,
    required this.approvals,
    required this.counts,
  });

  factory MmAdditionApprovals.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'to_version_id',
      'approvals',
      'counts',
    });
    final rows = object.list('approvals');
    if (rows.length > 512) {
      throw MmReadFormatException('${object.at('approvals')}: 512개를 넘습니다');
    }
    final toVersion = object.raw('to_version_id') == null
        ? null
        : _addPattern(object, 'to_version_id', _addVersionId, max: 128);
    return MmAdditionApprovals(
      toVersionId: toVersion,
      approvals: List.unmodifiable(
        object.objects('approvals', MmAdditionApproval.fromJson),
      ),
      counts: MmAdditionCounts.fromJson(
        object.raw('counts'),
        object.at('counts'),
      ),
    );
  }

  final String? toVersionId;
  final List<MmAdditionApproval> approvals;
  final MmAdditionCounts counts;
}

/// 쓰기 영수증(저장 자리는 계약 상수 — 사용자 폴더의 검토 기록 파일).
@immutable
class MmAdditionReceipt {
  const MmAdditionReceipt({required this.revision, required this.recordedAt});

  /// 저장 자리(계약 상수, 사용자 폴더 기준 상대 경로).
  static const storageDisplay =
      'developer-tools/metadata-manager/review-records.json';

  factory MmAdditionReceipt.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'capability',
      'storage',
      'revision',
      'recorded_at',
    });
    object.constant('capability', 'student_additions_review');
    final storage = _Obj(object.raw('storage'), object.at('storage'), const {
      'kind',
      'display',
    });
    storage.constant('kind', 'user_folder');
    storage.constant('display', storageDisplay);
    return MmAdditionReceipt(
      revision: _addInt(object, 'revision', min: 1, max: 2147483647),
      recordedAt: _addPattern(object, 'recorded_at', _addDateTime),
    );
  }

  final int revision;
  final String recordedAt;
}

/// 쓰기 data: 영수증 · 바뀐 승인 행 · 안내.
@immutable
class MmAdditionWrite {
  const MmAdditionWrite({
    required this.receipt,
    required this.view,
    required this.notices,
  });

  factory MmAdditionWrite.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'receipt', 'view', 'notices'});
    return MmAdditionWrite(
      receipt: MmAdditionReceipt.fromJson(
        object.raw('receipt'),
        object.at('receipt'),
      ),
      view: MmAdditionApproval.fromJson(object.raw('view'), object.at('view')),
      notices: _addCodes(
        object,
        'notices',
        MmAdditionNotice.byWire,
        maxItems: 4,
      ),
    );
  }

  final MmAdditionReceipt receipt;
  final MmAdditionApproval view;
  final List<MmAdditionNotice> notices;
}

// --- Page · 오류 ------------------------------------------------------------------------------------------------

/// 읽기 Page: available(사유 0) · partial(사유 1 이상, data 있음) · unavailable(data null, 사유 1 이상).
@immutable
class MmAdditionPage<T> {
  const MmAdditionPage({
    required this.availability,
    required this.snapshotId,
    required this.data,
    required this.reasons,
  });

  final MmReadAvailability availability;
  final String? snapshotId;

  /// unavailable이면 null.
  final T? data;
  final List<MmAdditionReason> reasons;

  bool get partial => availability == MmReadAvailability.partial;
}

/// 쓰기 Page(available · partial만, `previous_snapshot_id` = 보낸 snapshot).
@immutable
class MmAdditionWritePage {
  const MmAdditionWritePage({
    required this.availability,
    required this.snapshotId,
    required this.previousSnapshotId,
    required this.data,
    required this.reasons,
  });

  final MmReadAvailability availability;
  final String snapshotId;
  final String previousSnapshotId;
  final MmAdditionWrite data;
  final List<MmAdditionReason> reasons;
}

/// `approve` · `hold`의 실패(`error_write`). Validation이면 [problems]가 1개 이상이다. [message]는 로그용(화면 0).
class MmAdditionWriteError extends MmReadRemoteError {
  const MmAdditionWriteError({
    required super.type,
    required super.message,
    required this.problems,
  });

  final List<MmAdditionProblem> problems;
}

_Obj _addEnvelope(Object? message, {required bool write}) {
  if (message is! Map) {
    throw const MmReadFormatException('envelope: 객체가 아닙니다');
  }
  final ok = message['ok'];
  if (ok is! bool) {
    throw const MmReadFormatException('envelope.ok: bool이 아닙니다');
  }
  final envelope = _Obj(
    message,
    'envelope',
    ok ? const {'version', 'ok', 'result'} : const {'version', 'ok', 'error'},
  );
  envelope.constant('version', mmReadProtocolVersion);
  if (ok) return envelope;
  final errorRaw = envelope.raw('error');
  final hasDetails = errorRaw is Map && errorRaw.containsKey('details');
  final error = _Obj(
    errorRaw,
    'envelope.error',
    write && hasDetails
        ? const {'type', 'message', 'details'}
        : const {'type', 'message'},
  );
  final type = error.choice('type', MmReadErrorType.byWire);
  final text = error.string('message');
  if (!write) throw MmReadRemoteError(type: type, message: text);
  if (type == MmReadErrorType.validation && !hasDetails) {
    throw const MmReadFormatException(
      'envelope.error.details: Validation에는 문제 코드가 있습니다',
    );
  }
  if (type != MmReadErrorType.validation && hasDetails) {
    throw const MmReadFormatException(
      'envelope.error.details: Validation에만 있습니다',
    );
  }
  final problems = hasDetails
      ? _addCodes(
          _Obj(error.raw('details'), error.at('details'), const {'problems'}),
          'problems',
          MmAdditionProblem.byWire,
          maxItems: 13,
          minItems: 1,
        )
      : const <MmAdditionProblem>[];
  if (hasDetails) {
    final indexes = [for (final problem in problems) problem.index];
    for (var index = 1; index < indexes.length; index++) {
      if (indexes[index] <= indexes[index - 1]) {
        throw const MmReadFormatException(
          'envelope.error.details.problems: 표 순서가 아닙니다',
        );
      }
    }
  }
  throw MmAdditionWriteError(type: type, message: text, problems: problems);
}

List<MmAdditionReason> _addReasons(_Obj object) => _addCodes(
  object,
  'unavailable_reasons',
  MmAdditionReason.byWire,
  maxItems: 9,
);

void _addPageRules(
  _Obj object,
  MmReadAvailability availability,
  List<MmAdditionReason> reasons,
) {
  switch (availability) {
    case MmReadAvailability.available:
      if (reasons.isNotEmpty) {
        throw MmReadFormatException(
          '${object.at('unavailable_reasons')}: available은 사유가 없어야 합니다',
        );
      }
    case MmReadAvailability.partial:
      if (reasons.isEmpty) {
        throw MmReadFormatException(
          '${object.at('unavailable_reasons')}: partial은 사유가 있어야 합니다',
        );
      }
    case MmReadAvailability.unavailable:
      if (reasons.isEmpty) {
        throw MmReadFormatException(
          '${object.at('unavailable_reasons')}: unavailable은 사유가 있어야 합니다',
        );
      }
      if (object.raw('data') != null) {
        throw MmReadFormatException(
          '${object.at('data')}: unavailable은 null이어야 합니다',
        );
      }
  }
}

MmAdditionPage<T> _addParseRead<T>(
  Object? message,
  T Function(Object? raw, String path) parse,
) {
  final envelope = _addEnvelope(message, write: false);
  final object = _Obj(envelope.raw('result'), 'result', const {
    'schema_version',
    'availability',
    'snapshot_id',
    'state_revision',
    'data',
    'unavailable_reasons',
  });
  object.constant('schema_version', 1);
  if (object.raw('state_revision') != null) {
    throw MmReadFormatException('${object.at('state_revision')}: null이어야 합니다');
  }
  final availability = object.choice('availability', MmReadAvailability.byWire);
  final reasons = _addReasons(object);
  _addPageRules(object, availability, reasons);
  final dataRaw = object.raw('data');
  return MmAdditionPage(
    availability: availability,
    snapshotId: object.nullableSha('snapshot_id'),
    data: dataRaw == null ? null : parse(dataRaw, object.at('data')),
    reasons: reasons,
  );
}

/// `form.get` 응답. `ok: false`면 [MmReadRemoteError](details 없음).
MmAdditionPage<MmAdditionForm> parseMmAdditionFormResponse(Object? message) =>
    _addParseRead(message, MmAdditionForm.fromJson);

/// `approvals.get` 응답. `ok: false`면 [MmReadRemoteError](details 없음).
MmAdditionPage<MmAdditionApprovals> parseMmAdditionApprovalsResponse(
  Object? message,
) => _addParseRead(message, MmAdditionApprovals.fromJson);

/// `approve` · `hold` 응답. `ok: false`면 [MmAdditionWriteError].
MmAdditionWritePage parseMmAdditionWriteResponse(Object? message) {
  final envelope = _addEnvelope(message, write: true);
  final object = _Obj(envelope.raw('result'), 'result', const {
    'schema_version',
    'availability',
    'snapshot_id',
    'previous_snapshot_id',
    'state_revision',
    'data',
    'unavailable_reasons',
  });
  object.constant('schema_version', 1);
  if (object.raw('state_revision') != null) {
    throw MmReadFormatException('${object.at('state_revision')}: null이어야 합니다');
  }
  final availability = object.choice('availability', MmReadAvailability.byWire);
  if (availability == MmReadAvailability.unavailable) {
    throw MmReadFormatException(
      '${object.at('availability')}: 쓰기 응답은 available · partial입니다',
    );
  }
  final reasons = _addReasons(object);
  _addPageRules(object, availability, reasons);
  return MmAdditionWritePage(
    availability: availability,
    snapshotId: _addPattern(object, 'snapshot_id', _addSha),
    previousSnapshotId: _addPattern(object, 'previous_snapshot_id', _addSha),
    data: MmAdditionWrite.fromJson(object.raw('data'), object.at('data')),
    reasons: reasons,
  );
}

// --- 요청 ---------------------------------------------------------------------------------------------------

/// 학생 추가 요청(exact `{version: 1, method, params}`). 보내기 전에 계약 모양을 검사한다.
@immutable
class MmAdditionRequest {
  const MmAdditionRequest._(this.method, this.params);

  factory MmAdditionRequest.formGet(String candidateId) {
    _addCheckCandidate(candidateId);
    return MmAdditionRequest._(MmAdditionsMethod.formGet, {
      'candidate_id': candidateId,
    });
  }

  /// 승인 목록(인자 0 — MCP에도 있는 유일한 메서드).
  factory MmAdditionRequest.approvalsGet() => MmAdditionRequest._(
    MmAdditionsMethod.approvalsGet,
    const <String, Object?>{},
  );

  /// 승인. [expectedSnapshotId] = 그 후보 `form.get` Page의 snapshot. [krRelease]는 늘 보낸다(모르면 null).
  factory MmAdditionRequest.approve({
    required String candidateId,
    required String studentId,
    required String displayName,
    required String group,
    required String? variant,
    required MmAdditionFavorite hasFavoriteItem,
    required String? reason,
    required String expectedSnapshotId,
    required String? krRelease,
  }) {
    _addCheckCandidate(candidateId);
    if (!_addStudentId.hasMatch(studentId)) {
      throw const MmReadFormatException('params.student_id: 모양이 다릅니다');
    }
    _addCheckShort('display_name', displayName);
    _addCheckShort('group', group);
    if (variant != null) _addCheckShort('variant', variant);
    if (reason != null) _addCheckShort('reason', reason);
    _addCheckSha(expectedSnapshotId);
    if (!mmAdditionIsKrRelease(krRelease)) {
      throw const MmReadFormatException(
        'params.kr_release: YYYY-MM-DD · released · null이 아닙니다',
      );
    }
    return MmAdditionRequest._(MmAdditionsMethod.approve, {
      'candidate_id': candidateId,
      'student_id': studentId,
      'display_name': displayName,
      'group': group,
      'variant': variant,
      'has_favorite_item': hasFavoriteItem.wire,
      'reason': reason,
      'expected_snapshot_id': expectedSnapshotId,
      'kr_release': krRelease,
    });
  }

  /// 보류(= 승인 풀기). 사유는 필수다.
  factory MmAdditionRequest.hold({
    required String candidateId,
    required String reason,
    required String expectedSnapshotId,
  }) {
    _addCheckCandidate(candidateId);
    _addCheckShort('reason', reason);
    _addCheckSha(expectedSnapshotId);
    return MmAdditionRequest._(MmAdditionsMethod.hold, {
      'candidate_id': candidateId,
      'reason': reason,
      'expected_snapshot_id': expectedSnapshotId,
    });
  }

  /// 받은 요청 문서를 계약대로 읽는다(키 · 타입 · 모양이 어긋나면 [MmReadFormatException]).
  factory MmAdditionRequest.fromJson(Object? raw) {
    final envelope = _Obj(raw, 'request', const {
      'version',
      'method',
      'params',
    });
    envelope.constant('version', mmReadProtocolVersion);
    final method = envelope.string('method');
    final paramsRaw = envelope.raw('params');
    const path = 'request.params';
    switch (method) {
      case MmAdditionsMethod.formGet:
        final params = _Obj(paramsRaw, path, const {'candidate_id'});
        return MmAdditionRequest.formGet(params.string('candidate_id'));
      case MmAdditionsMethod.approvalsGet:
        _Obj(paramsRaw, path, const <String>{});
        return MmAdditionRequest.approvalsGet();
      case MmAdditionsMethod.approve:
        final params = _Obj(paramsRaw, path, const {
          'candidate_id',
          'student_id',
          'display_name',
          'group',
          'variant',
          'has_favorite_item',
          'reason',
          'expected_snapshot_id',
          'kr_release',
        });
        final krRelease = params.raw('kr_release');
        if (krRelease != null && krRelease is! String) {
          throw const MmReadFormatException(
            'request.params.kr_release: 문자열 또는 null이 아닙니다',
          );
        }
        return MmAdditionRequest.approve(
          candidateId: params.string('candidate_id'),
          studentId: params.string('student_id'),
          displayName: params.string('display_name'),
          group: params.string('group'),
          variant: params.nullableString('variant'),
          hasFavoriteItem: params.choice(
            'has_favorite_item',
            MmAdditionFavorite.byWire,
          ),
          reason: params.nullableString('reason'),
          expectedSnapshotId: params.string('expected_snapshot_id'),
          krRelease: krRelease as String?,
        );
      case MmAdditionsMethod.hold:
        final params = _Obj(paramsRaw, path, const {
          'candidate_id',
          'reason',
          'expected_snapshot_id',
        });
        return MmAdditionRequest.hold(
          candidateId: params.string('candidate_id'),
          reason: params.string('reason'),
          expectedSnapshotId: params.string('expected_snapshot_id'),
        );
      default:
        throw MmReadFormatException('request.method: 학생 추가 메서드가 아닙니다($method)');
    }
  }

  final String method;
  final Map<String, Object?> params;

  /// 쓰기 요청이면 보낸 snapshot.
  String? get expectedSnapshotId => params['expected_snapshot_id'] as String?;

  String? get candidateId => params['candidate_id'] as String?;

  Map<String, Object?> toJson() => {
    'version': mmReadProtocolVersion,
    'method': method,
    'params': params,
  };
}

void _addCheckCandidate(String candidateId) {
  if (!mmAdditionIsCandidateId(candidateId)) {
    throw const MmReadFormatException(
      'params.candidate_id: cand.student.<번호>가 아닙니다',
    );
  }
}

void _addCheckShort(String key, String value) {
  if (!mmAdditionIsShortText(value)) {
    throw MmReadFormatException('params.$key: 1 ~ 100자 · 제어 문자 없는 글이 아닙니다');
  }
}

void _addCheckSha(String value) {
  if (!_addSha.hasMatch(value)) {
    throw const MmReadFormatException('params.expected_snapshot_id: 모양이 다릅니다');
  }
}

// --- 화면 검사(계약 B · C) -----------------------------------------------------------------------------------------

/// ASCII 글자만 소문자로 바꾼다(한글 · 그 밖의 글자는 그대로).
String mmAdditionAsciiLower(String value) => String.fromCharCodes([
  for (final unit in value.codeUnits)
    unit >= 0x41 && unit <= 0x5a ? unit + 0x20 : unit,
]);

/// 표시 이름 `X(Y)` → 묶음 X · 옷 Y. 그 꼴이 아니면 묶음 = 표시 이름, 옷 = null(설계 1.1).
({String group, String? variant}) mmAdditionSplitName(String displayName) {
  final name = displayName.trim();
  final match = RegExp(r'^(.*[^\s(])\s*\(([^()]+)\)$').firstMatch(name);
  if (match == null) return (group: name, variant: null);
  final group = match.group(1)!.trim();
  final variant = match.group(2)!.trim();
  if (group.isEmpty || variant.isEmpty) return (group: name, variant: null);
  return (group: group, variant: variant);
}

/// 옷 안내 자료: 기본 id · 그 학생의 표시 이름 · 묶음(null = 묶음 없는 문구).
typedef MmAdditionHint = ({String baseId, String baseName, String? group});

/// 옷 안내 문구를 채운다(labels `notice_code.id_costume_hint` · `notice_code_group_null.id_costume_hint`).
String mmAdditionHintText(MmAdditionHint hint) {
  final group = hint.group;
  final template = group == null
      ? mmAdditionCostumeHintGroupNull
      : MmAdditionNotice.idCostumeHint.text;
  return template
      .replaceAll('{base_id}', hint.baseId)
      .replaceAll('{base_name}', hint.baseName)
      .replaceAll('{group}', group ?? '');
}

/// 화면 검사 결과.
@immutable
class MmAdditionCheck {
  const MmAdditionCheck({required this.problems, required this.hint});

  /// 걸린 문제(표 순서, `screen_checkable` 안에서만).
  final List<MmAdditionProblem> problems;

  /// 다른 옷 안내(없으면 null).
  final MmAdditionHint? hint;

  bool get ok => problems.isEmpty;
}

/// 입력하는 대로 [rules]로 잰다(계약 B: 앞뒤 공백 제거 + ASCII 소문자 + 전체 일치). `screen_checkable`의 9코드만 낸다.
/// id 꼴(`id_shape`)은 앞뒤 공백만 뺀 글자로 잰다 — 대문자는 꼴에서 걸린다(보낼 때 바꾸지 않는다).
MmAdditionCheck mmAdditionScreenCheck(
  MmAdditionRules rules, {
  required String studentId,
  required String displayName,
}) {
  final id = studentId.trim();
  final key = mmAdditionAsciiLower(id);
  final name = displayName.trim();
  final nameKey = mmAdditionAsciiLower(name);
  final length = id.length;
  final shapeOk =
      RegExp(MmAdditionRuleConst.idPattern).hasMatch(id) &&
      length >= MmAdditionRuleConst.idMinLength &&
      length <= MmAdditionRuleConst.idMaxLength;
  final found = <MmAdditionProblem>{
    if (!shapeOk) MmAdditionProblem.idShape,
    if (RegExp(MmAdditionRuleConst.machinePattern).hasMatch(key))
      MmAdditionProblem.idMachineForm,
    if (rules._taken.contains(key)) MmAdditionProblem.idTaken,
    if (rules._aliases.contains(key)) MmAdditionProblem.idAlias,
    if (rules._blocked.contains(key)) MmAdditionProblem.idBlocked,
    if (rules._segments.contains(key)) MmAdditionProblem.idCostumeOnly,
    if (rules._batch.contains(key)) MmAdditionProblem.idBatchDuplicate,
    if (name.isEmpty ||
        mmReadLength(name) > mmAdditionShortTextMax ||
        _addControl.hasMatch(name))
      MmAdditionProblem.nameShape,
    if (rules._names.contains(nameKey)) MmAdditionProblem.nameTaken,
  };
  final problems = [
    for (final problem in MmAdditionProblem.values)
      if (found.contains(problem) && rules.screenCheckable.contains(problem))
        problem,
  ];
  MmAdditionHint? hint;
  final underscore = key.indexOf('_');
  if (shapeOk && underscore > 0) {
    final baseId = key.substring(0, underscore);
    final base = rules._taken.contains(baseId) ? rules.student(baseId) : null;
    if (base != null) {
      hint = (baseId: baseId, baseName: base.displayName, group: base.group);
    }
  }
  return MmAdditionCheck(problems: List.unmodifiable(problems), hint: hint);
}
