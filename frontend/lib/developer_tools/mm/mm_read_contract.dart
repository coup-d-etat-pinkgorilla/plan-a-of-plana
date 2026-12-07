// 메타데이터 관리 도구 읽기 9 메서드 strict 계약(MMA, XB MM A `contracts/developer-tools-metadata-read-v1.schema.json`,
// 커밋 `1b1040138`, 표시 규칙 `debug/xb_mma_20261105/wire-contract.md`).
//
// - 요청은 exact `{version: 1, method, params}`이다. params도 계약의 키만 보낸다(검색어 200자 · student id 모양 · limit 1 ~ 200 ·
//   cursor 2048자를 보내기 전에 막는다).
// - 응답은 exact `{version: 1, ok: true, result: Page}` 또는 `{version: 1, ok: false, error: {type, message}}`이다. 키가 더 있거나
//   빠지거나, 타입 · null 위치 · 닫힌 enum(availability 3 · status.kind 5 · unavailable_reason 10 · error.type 10 · 출시 3 · tag ·
//   완결성 칸 6 · source.state 5 · capability 9키 `enabled:false` …)이 어긋나면 [MmReadFormatException](= [FormatException])이다.
// - `status.code` · facet `id`는 열린 문자열이다 — 프론트는 code로 나누지 않고, facet id는 받은 그대로 돌려보내기만 한다.
// - 오류 응답은 [MmReadRemoteError.type]으로만 나눈다(message는 파싱하지 않는다).
// - 이 파일은 화면을 모른다(색 · 문구 판정 없음). 사유 10종의 한국어 뜻만 wire 문서 표 그대로 고정한다.
// - MMB: XB MM B 읽기 9 메서드(`contracts/developer-tools-metadata-read-b-v1.schema.json`, 커밋 `97f016f05`)는 같은 방식으로
//   `mm_read_contract_b.dart`(part)에 있다. 사유 목록은 A 10 + B 14 = 24종이고, A Page는 A 10종만, B Page는 미리보기 전용
//   `template_preview_unavailable`을 뺀 23종만 받는다.
// - MTW: ⑤ 생성 검수(초안) 읽기 1 메서드(`contracts/developer-tools-metadata-generation-v1.schema.json`, 커밋 `18a8718ae`)는
//   `mm_read_contract_generation.dart`(part)에 있다. 사유 목록에 생성 검수 Page 3종을 더해 27종이고, 생성 검수 Page는 그 3종만,
//   A · B Page는 그 3종을 받지 않는다.
// - MMC: 쓰기 표 1 + 쓰기 6 + 미리보기 2(`contracts/developer-tools-metadata-write-v1.schema.json`)는
//   `mm_read_contract_write.dart`(part)에 있다. 쓰기 Page의 사유는 바뀐 보기가 A면 A 10종, B면 B 23종이다.
// - R-39: 학생 추가 승인 읽기 2 + 쓰기 2(MMC `developer-tools-metadata-additions-v1` 초안 5)는 `mm_read_contract_additions.dart`
//   (part)에 있다. Page 사유는 그 계약의 닫힌 9종([MmAdditionReason])만 받는다.
import 'package:flutter/foundation.dart';

part 'mm_read_contract_additions.dart';
part 'mm_read_contract_b.dart';
part 'mm_read_contract_detect.dart';
part 'mm_read_contract_generation.dart';
part 'mm_read_contract_write.dart';

/// 계약 버전.
const mmReadProtocolVersion = 1;

/// 한 번에 읽는 행 수(계약 최대).
const mmReadPageLimit = 200;

/// 검색어 최대 길이(코드 포인트).
const mmReadQueryMaxLength = 200;

/// cursor 최대 길이.
const mmReadCursorMaxLength = 2048;

/// 읽기 9 메서드 이름.
abstract final class MmReadMethod {
  static const capabilities = 'metadata.manager.capabilities';
  static const status = 'metadata.manager.status';
  static const studentsList = 'metadata.manager.students.list';
  static const studentsBasicGet = 'metadata.manager.students.basic.get';
  static const studentsFormsGet = 'metadata.manager.students.forms.get';
  static const studentsAliasesGet = 'metadata.manager.students.aliases.get';
  static const studentsAliasesIndex = 'metadata.manager.students.aliases.index';
  static const itemsList = 'metadata.manager.items.list';
  static const sourcesGet = 'metadata.manager.sources.get';

  static const all = [
    capabilities,
    status,
    studentsList,
    studentsBasicGet,
    studentsFormsGet,
    studentsAliasesGet,
    studentsAliasesIndex,
    itemsList,
    sourcesGet,
  ];
}

/// 응답(또는 보내려는 요청)이 계약 모양과 다르다.
class MmReadFormatException extends FormatException {
  const MmReadFormatException(super.message);

  @override
  String toString() => '메타데이터 읽기 응답이 계약과 다릅니다: $message';
}

/// 닫힌 오류 10종(r3).
enum MmReadErrorType {
  revisionConflict('RevisionConflict', '다른 곳에서 먼저 바뀌었습니다.'),
  staleSnapshot('StaleSnapshot', '읽는 사이 자료가 바뀌었습니다. 처음부터 다시 읽어야 합니다.'),
  idempotencyConflict('IdempotencyConflict', '같은 요청이 다른 내용으로 이미 처리되었습니다.'),
  previewExpired('PreviewExpired', '미리보기가 만료되었습니다.'),
  validation('Validation', '요청 형식이 올바르지 않습니다.'),
  unavailable('Unavailable', '지금 이 자료를 읽을 수 없습니다.'),
  notFound('NotFound', '대상을 찾을 수 없습니다.'),
  busy('Busy', '다른 작업이 진행 중입니다.'),
  cancelled('Cancelled', '작업이 취소되었습니다.'),
  internal('Internal', '백엔드 내부 오류입니다.');

  const MmReadErrorType(this.wire, this.text);

  final String wire;

  /// 화면 안내(종류별 고정 — 서버 message를 해석하지 않는다).
  final String text;

  static final byWire = {for (final type in values) type.wire: type};
}

/// 서버가 `ok: false`로 알린 실패.
class MmReadRemoteError implements Exception {
  const MmReadRemoteError({required this.type, required this.message});

  final MmReadErrorType type;

  /// 서버 문구(표시 보충용, 분기 0).
  final String message;

  @override
  String toString() => '${type.text} (${type.wire})';
}

/// Page availability 3종.
enum MmReadAvailability {
  available('available'),
  partial('partial'),
  unavailable('unavailable');

  const MmReadAvailability(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 닫힌 unavailable_reasons 33종(A 10 + B 14 + 생성 검수 3 + B ⑥ 후보 투영 6)과 한국어 뜻(A = wire-contract.md 표, B = XB
/// `unavailable-reasons-ko.json` 표, 생성 검수 = XB `labels.json` `page_reasons` 표 그대로 프론트에 고정, ⑥ 후보 투영 = 아래 주석).
enum MmUnavailableReason {
  catalogUnavailable('catalog_unavailable', '학생 카탈로그를 읽을 수 없습니다.'),
  inventoryUnavailable('inventory_unavailable', '아이템 카탈로그를 읽을 수 없습니다.'),
  aliasesUnavailable('aliases_unavailable', '별명 자료를 읽을 수 없습니다.'),
  storeStatusUnavailable('store_status_unavailable', '저장소 상태를 확인할 수 없습니다.'),
  blockedStandaloneReviewPending(
    'blocked_standalone_review_pending',
    '단독 사용 제한어 검토가 끝나지 않았습니다.',
  ),
  checksNotImplemented('checks_not_implemented', '배포 점검 기능이 아직 준비되지 않았습니다.'),
  fieldProvenanceUnverified(
    'field_provenance_unverified',
    '필드별 출처가 아직 검증되지 않았습니다.',
  ),
  sharedRelationsUnverified(
    'shared_relations_unverified',
    '공유 관계 일부가 아직 검증되지 않았습니다.',
  ),
  sourceVerificationUnavailable(
    'source_verification_unavailable',
    '출처 검증 결과를 확인할 수 없습니다.',
  ),
  verificationIncomplete('verification_incomplete', '일부 항목의 검증이 끝나지 않았습니다.'),

  // --- B 14종(MMB) ---
  checkHistoryUnavailable('check_history_unavailable', '점검 기록을 읽을 수 없습니다.'),
  assetMappingUnverified('asset_mapping_unverified', '자산 원본 연결을 검증하지 않았습니다.'),
  giftModelUnavailable('gift_model_unavailable', '선물 계산 자료를 읽을 수 없습니다.'),
  giftTierUnverified('gift_tier_unverified', '선물 네 단계 분류 근거를 확인하지 못했습니다.'),
  growthTableUnavailable('growth_table_unavailable', '성장 재화 표를 읽을 수 없습니다.'),
  installationNotProbed('installation_not_probed', '현재 게임 설치본 점검을 실행하지 않았습니다.'),
  recognitionAssetsUnavailable(
    'recognition_assets_unavailable',
    '인식용 파생 자산을 읽을 수 없습니다.',
  ),
  recognitionCoverageUnverified(
    'recognition_coverage_unverified',
    '실제 인식 가능 범위를 검증하지 않았습니다.',
  ),

  /// 미리보기 전용(Page 사유로 오면 계약 위반).
  templatePreviewUnavailable(
    'template_preview_unavailable',
    '이 템플릿의 실제 이미지를 준비하지 못했습니다.',
  ),
  generationReceiptUnavailable(
    'generation_receipt_unavailable',
    '템플릿 생성 근거를 확인하지 못했습니다.',
  ),
  baselineUnavailable('baseline_unavailable', '비교할 기준 자료를 읽을 수 없습니다.'),
  changeHistoryUnavailable(
    'change_history_unavailable',
    '변경·승인 기록을 읽을 수 없습니다.',
  ),
  updateExecutionUnavailable(
    'update_execution_unavailable',
    '업데이트 실행 기록이 없습니다.',
  ),
  releaseEvidenceUnavailable(
    'release_evidence_unavailable',
    '배포 산출물의 검증 근거가 없습니다.',
  ),

  // --- 생성 검수 Page 3종(MTW) ---
  draftLayoutUnverified(
    'draft_layout_unverified',
    '합성 초안의 게임 배치와 ROI를 검증하지 않았습니다.',
  ),
  generationSourceMissing(
    'generation_source_missing',
    '일부 비교 위치에 필요한 원본 자료가 없습니다.',
  ),
  generationInputsUnavailable(
    'generation_inputs_unavailable',
    '생성 검수 입력 자료를 읽을 수 없습니다.',
  ),

  // --- B ⑥ 후보 투영 6종(MMC D1b — read-b revision 3) ---
  // 문구: detect-v1 `labels.json` `candidates_reason`과 같은 이름은 그 뜻을 따르고(CF 2026-11-23 22:28 ②), lock · 저장소를 못 읽은
  // 두 경우를 묶은 `candidates_unavailable`만 CF가 정했다.
  candidateVersionsAmbiguous(
    'candidate_versions_ambiguous',
    '고정되지 않은 JP 버전이 여러 개라 비교할 버전을 정하지 못했습니다.',
  ),
  candidatesUnavailable(
    'candidates_unavailable',
    '새 버전 후보를 만들지 못했습니다(고정 기록이나 자료 저장소를 읽지 못함).',
  ),
  giftSourceNotExtracted(
    'gift_source_not_extracted',
    '선물 원천(gift-affinity)이 한쪽 버전에 없습니다.',
  ),
  identityInvalid('identity_invalid', '원본 표의 id가 비었거나 겹칩니다.'),
  itemTableNotExtracted(
    'item_table_not_extracted',
    'ItemExcel이 한쪽 버전에 없어 일반 아이템 후보를 내지 않았습니다.',
  ),
  ruleParityFailed('rule_parity_failed', '학생 판정 규칙이 기존 카탈로그 학생을 모두 잡지 못했습니다.');

  const MmUnavailableReason(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};

  /// A Page가 받는 10종(A 계약).
  static final aPage = Set<MmUnavailableReason>.unmodifiable(values.take(10));

  /// 생성 검수 Page가 받는 3종(MTW `generation.get` Page 사유).
  static final generationPage = Set<MmUnavailableReason>.unmodifiable(const {
    draftLayoutUnverified,
    generationSourceMissing,
    generationInputsUnavailable,
  });

  /// B Page가 받는 29종(`b_page_reason` — 미리보기 전용 사유 · 생성 검수 3종 제외, ⑥ 후보 투영 6종 포함).
  static final bPage = Set<MmUnavailableReason>.unmodifiable(
    values.where(
      (reason) =>
          reason != templatePreviewUnavailable &&
          !generationPage.contains(reason),
    ),
  );
}

/// status.kind 5종(색을 정한다 — 화면이 기존 배지 문법으로 옮긴다).
enum MmReadStatusKind {
  ok('ok'),
  warn('warn'),
  blocked('blocked'),
  unknown('unknown'),
  manual('manual');

  const MmReadStatusKind(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 출시 3종.
enum MmReadRelease {
  released('released'),
  unreleased('unreleased'),
  unknown('unknown');

  const MmReadRelease(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 학생 · 폼 꼬리표(null 포함).
enum MmReadTag {
  added('added'),
  changed('changed');

  const MmReadTag(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 완결성 칸 6종(순서는 응답 그대로).
enum MmReadSlot {
  stats('stats'),
  gifts('gifts'),
  growth('growth'),
  portrait('portrait'),
  eleph('eleph'),
  recognition('recognition');

  const MmReadSlot(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// source.state 5종.
enum MmReadSourceState {
  store('store'),
  manual('manual'),
  generated('generated'),
  none('none'),
  unverified('unverified');

  const MmReadSourceState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 학생 목록 서버 범위.
enum MmReadServer {
  all('all'),
  kr('kr'),
  jp('jp');

  const MmReadServer(this.wire);

  final String wire;
}

/// 쓰기 capability 9키(계약 고정 순서).
enum MmReadCapability {
  aliasesEdit('aliases_edit'),
  itemNamesEdit('item_names_edit'),
  installationsEdit('installations_edit'),
  assetsCheck('assets_check'),
  checksStart('checks_start'),
  changesReview('changes_review'),
  updateExecute('update_execute'),
  releaseBuild('release_build'),
  formsEdit('forms_edit');

  const MmReadCapability(this.wire);

  final String wire;
}

/// 아이템 분류 11종.
enum MmReadItemCategory {
  equipment('equipment'),
  material('material'),
  blueprint('blueprint'),
  report('report'),
  note('note'),
  bd('bd'),
  ooparts('ooparts'),
  workbook('workbook'),
  gift('gift'),
  eleph('eleph'),
  currency('currency');

  const MmReadItemCategory(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadNameState {
  korean('korean'),
  english('english'),
  idOnly('id_only'),
  unknown('unknown');

  const MmReadNameState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadIconState {
  present('present'),
  missing('missing'),
  installMissing('install_missing'),
  unknown('unknown');

  const MmReadIconState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadScanState {
  recognized('recognized'),
  noTemplate('no_template'),
  notScanned('not_scanned'),
  unknown('unknown');

  const MmReadScanState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadInstall {
  found('found'),
  missing('missing'),
  unknown('unknown');

  const MmReadInstall(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadAssetRole {
  ui('ui'),
  recognition('recognition');

  const MmReadAssetRole(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadAssetAvailability {
  present('present'),
  missing('missing'),
  unverified('unverified');

  const MmReadAssetAvailability(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadValueState {
  present('present'),
  unknown('unknown'),
  notApplicable('not_applicable');

  const MmReadValueState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadShareKind {
  bond('bond'),
  giftPreference('gift_preference'),
  favoriteGear('favorite_gear'),
  eleph('eleph');

  const MmReadShareKind(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

enum MmReadVersionServer {
  jp('jp'),
  steam('steam');

  const MmReadVersionServer(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

// --- 모양 검사 ------------------------------------------------------------------

final _sha256 = RegExp(r'^[a-f0-9]{64}$');
final _studentId = RegExp(r'^[a-z0-9_]{1,128}$');

/// 계약 relative 경로: 역슬래시 · 콜론 · `.` / `..` 구간 없음, `[a-zA-Z0-9_./-]+`.
final _relativeRef = RegExp(r'^[a-zA-Z0-9_./-]+$');
bool _isRelativeRef(String value) {
  if (!_relativeRef.hasMatch(value)) return false;
  return !value.split('/').any((part) => part == '.' || part == '..');
}

/// RFC 3339 날짜 · 시각(계약 `format: date-time`).
final _dateTime = RegExp(
  r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])[Tt]([01]\d|2[0-3]):[0-5]\d:[0-5]\d(\.\d+)?([Zz]|[+-]([01]\d|2[0-3]):[0-5]\d)$',
);

/// [studentId]가 계약 모양(`[a-z0-9_]{1,128}`)인가.
bool mmReadIsStudentId(String studentId) => _studentId.hasMatch(studentId);

/// 코드 포인트 길이(계약 maxLength 기준).
int mmReadLength(String value) => value.runes.length;

/// JSON 객체 하나를 계약대로 읽는다. 키 집합이 정확히 [keys]여야 한다.
class _Obj {
  _Obj(Object? raw, this.path, Set<String> keys)
    : _map = _exact(raw, path, keys);

  final String path;
  final Map<String, Object?> _map;

  static Map<String, Object?> _exact(
    Object? raw,
    String path,
    Set<String> keys,
  ) {
    if (raw is! Map) throw MmReadFormatException('$path: 객체가 아닙니다');
    final map = <String, Object?>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) throw MmReadFormatException('$path: 문자열이 아닌 키');
      map[key] = entry.value;
    }
    final extra = map.keys.toSet().difference(keys);
    final missing = keys.difference(map.keys.toSet());
    if (extra.isNotEmpty || missing.isNotEmpty) {
      throw MmReadFormatException(
        '$path: 키가 다릅니다(더 있음 ${extra.toList()..sort()}, 빠짐 ${missing.toList()..sort()})',
      );
    }
    return map;
  }

  Object? raw(String key) => _map[key];

  String at(String key) => '$path.$key';

  String string(String key, {bool nonEmpty = false}) {
    final value = _map[key];
    if (value is! String || (nonEmpty && value.isEmpty)) {
      throw MmReadFormatException('${at(key)}: 문자열이 아닙니다');
    }
    return value;
  }

  String? nullableString(String key) {
    final value = _map[key];
    if (value == null) return null;
    if (value is! String) {
      throw MmReadFormatException('${at(key)}: 문자열 또는 null이 아닙니다');
    }
    return value;
  }

  bool boolean(String key) {
    final value = _map[key];
    if (value is! bool) throw MmReadFormatException('${at(key)}: bool이 아닙니다');
    return value;
  }

  bool? nullableBoolean(String key) {
    final value = _map[key];
    if (value == null) return null;
    if (value is! bool) {
      throw MmReadFormatException('${at(key)}: bool 또는 null이 아닙니다');
    }
    return value;
  }

  /// 값이 정확히 [expected]여야 한다(정수는 bool과 구별한다).
  void constant(String key, Object expected) {
    final value = _map[key];
    final same = switch (expected) {
      int() => value is int && value == expected,
      bool() => value is bool && value == expected,
      _ => value == expected,
    };
    if (!same) throw MmReadFormatException('${at(key)}: $expected 이어야 합니다');
  }

  int integer(String key, {int min = 0, int? max}) {
    final value = _map[key];
    if (value is! int || value < min || (max != null && value > max)) {
      throw MmReadFormatException('${at(key)}: $min 이상 정수가 아닙니다');
    }
    return value;
  }

  int? nullableInteger(String key, {int min = 0}) {
    final value = _map[key];
    if (value == null) return null;
    if (value is! int || value < min) {
      throw MmReadFormatException('${at(key)}: $min 이상 정수 또는 null이 아닙니다');
    }
    return value;
  }

  T choice<T>(String key, Map<String, T> values) {
    final value = _map[key];
    final picked = value is String ? values[value] : null;
    if (picked == null) {
      throw MmReadFormatException(
        '${at(key)}: ${values.keys.join(' / ')} 중 하나가 아닙니다',
      );
    }
    return picked;
  }

  T? nullableChoice<T>(String key, Map<String, T> values) {
    if (_map[key] == null) return null;
    return choice(key, values);
  }

  String? nullableSha(String key) {
    final value = nullableString(key);
    if (value != null && !_sha256.hasMatch(value)) {
      throw MmReadFormatException('${at(key)}: SHA-256 모양이 아닙니다');
    }
    return value;
  }

  String studentId(String key) {
    final value = string(key);
    if (!_studentId.hasMatch(value)) {
      throw MmReadFormatException('${at(key)}: student id 모양이 아닙니다');
    }
    return value;
  }

  String relativeRef(String key) {
    final value = string(key);
    if (!_isRelativeRef(value)) {
      throw MmReadFormatException('${at(key)}: 상대 경로 모양이 아닙니다');
    }
    return value;
  }

  String? nullableRelativeRef(String key) {
    if (_map[key] == null) return null;
    return relativeRef(key);
  }

  String? nullableDateTime(String key) {
    final value = nullableString(key);
    if (value != null && !_dateTime.hasMatch(value)) {
      throw MmReadFormatException('${at(key)}: 날짜 · 시각 모양이 아닙니다');
    }
    return value;
  }

  List<Object?> list(String key) {
    final value = _map[key];
    if (value is! List) throw MmReadFormatException('${at(key)}: 배열이 아닙니다');
    return value;
  }

  List<Object?>? nullableList(String key) {
    if (_map[key] == null) return null;
    return list(key);
  }

  List<String> strings(String key) => _stringsOf(list(key), at(key));

  List<String>? nullableStrings(String key) {
    final value = nullableList(key);
    return value == null ? null : _stringsOf(value, at(key));
  }

  List<String> studentIds(String key) {
    final values = strings(key);
    for (final (index, value) in values.indexed) {
      if (!_studentId.hasMatch(value)) {
        throw MmReadFormatException('${at(key)}[$index]: student id 모양이 아닙니다');
      }
    }
    return values;
  }

  List<T> objects<T>(String key, T Function(Object? raw, String path) parse) =>
      [
        for (final (index, item) in list(key).indexed)
          parse(item, '${at(key)}[$index]'),
      ];

  List<T>? nullableObjects<T>(
    String key,
    T Function(Object? raw, String path) parse,
  ) {
    if (_map[key] == null) return null;
    return objects(key, parse);
  }
}

List<String> _stringsOf(List<Object?> values, String path) => [
  for (final (index, item) in values.indexed)
    if (item is String)
      item
    else
      throw MmReadFormatException('$path[$index]: 문자열이 아닙니다'),
];

// --- 공통 꼴 --------------------------------------------------------------------

/// `{kind, code, text}`. kind만 색, text는 서버 한국어 문구, code는 열린 문자열(분기 0).
@immutable
class MmReadStatus {
  const MmReadStatus({
    required this.kind,
    required this.code,
    required this.text,
  });

  factory MmReadStatus.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'code', 'text'});
    return MmReadStatus(
      kind: object.choice('kind', MmReadStatusKind.byWire),
      code: object.string('code'),
      text: object.string('text'),
    );
  }

  final MmReadStatusKind kind;
  final String code;
  final String text;
}

@immutable
class MmReadSource {
  const MmReadSource({
    required this.state,
    required this.kind,
    required this.versionId,
    required this.sha256,
    required this.relativeRef,
  });

  factory MmReadSource.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'state',
      'kind',
      'version_id',
      'sha256',
      'relative_ref',
    });
    return MmReadSource(
      state: object.choice('state', MmReadSourceState.byWire),
      kind: object.nullableString('kind'),
      versionId: object.nullableString('version_id'),
      sha256: object.nullableSha('sha256'),
      relativeRef: object.nullableRelativeRef('relative_ref'),
    );
  }

  static MmReadSource? nullable(Object? raw, String path) =>
      raw == null ? null : MmReadSource.fromJson(raw, path);

  final MmReadSourceState state;
  final String? kind;
  final String? versionId;
  final String? sha256;
  final String? relativeRef;
}

@immutable
class MmReadAsset {
  const MmReadAsset({
    required this.id,
    required this.role,
    required this.relativePath,
    required this.availability,
  });

  factory MmReadAsset.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'role',
      'relative_path',
      'availability',
    });
    return MmReadAsset(
      id: object.string('id'),
      role: object.choice('role', MmReadAssetRole.byWire),
      relativePath: object.nullableRelativeRef('relative_path'),
      availability: object.choice(
        'availability',
        MmReadAssetAvailability.byWire,
      ),
    );
  }

  static MmReadAsset? nullable(Object? raw, String path) =>
      raw == null ? null : MmReadAsset.fromJson(raw, path);

  final String id;
  final MmReadAssetRole role;
  final String? relativePath;
  final MmReadAssetAvailability availability;
}

@immutable
class MmReadVersion {
  const MmReadVersion({
    required this.server,
    required this.versionId,
    required this.sha256,
  });

  factory MmReadVersion.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'server', 'version_id', 'sha256'});
    return MmReadVersion(
      server: object.choice('server', MmReadVersionServer.byWire),
      versionId: object.string('version_id'),
      sha256: object.nullableSha('sha256'),
    );
  }

  final MmReadVersionServer server;
  final String versionId;
  final String? sha256;
}

@immutable
class MmReadFact {
  const MmReadFact({
    required this.id,
    required this.label,
    required this.value,
    required this.status,
    required this.source,
  });

  factory MmReadFact.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'label',
      'value',
      'status',
      'source',
    });
    return MmReadFact(
      id: object.string('id'),
      label: object.string('label'),
      value: object.nullableString('value'),
      status: MmReadStatus.fromJson(object.raw('status'), object.at('status')),
      source: MmReadSource.nullable(object.raw('source'), object.at('source')),
    );
  }

  final String id;
  final String label;
  final String? value;
  final MmReadStatus status;
  final MmReadSource? source;
}

/// 필터 · 분류 한 칸. id는 열린 문자열(받은 그대로 돌려보낸다), label은 한국어 표시 문구, count는 서버 값만.
@immutable
class MmReadFacet {
  const MmReadFacet({
    required this.id,
    required this.label,
    required this.count,
  });

  factory MmReadFacet.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'id', 'label', 'count'});
    return MmReadFacet(
      id: object.string('id'),
      label: object.string('label'),
      count: object.nullableInteger('count'),
    );
  }

  final String id;
  final String label;
  final int? count;
}

/// 쓰기 capability 9키. 모두 `enabled: false` + 사유(A는 읽기 전용 — `enabled: true`는 계약 위반).
@immutable
class MmReadCapabilities {
  const MmReadCapabilities(this.disabledReasons);

  factory MmReadCapabilities.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, {
      for (final capability in MmReadCapability.values) capability.wire,
    });
    return MmReadCapabilities({
      for (final capability in MmReadCapability.values)
        capability: () {
          final entry = _Obj(
            object.raw(capability.wire),
            object.at(capability.wire),
            const {'enabled', 'disabled_reason'},
          );
          entry.constant('enabled', false);
          return entry.string('disabled_reason', nonEmpty: true);
        }(),
    });
  }

  /// capability → 꺼진 사유(서버 한국어 문구).
  final Map<MmReadCapability, String> disabledReasons;
}

/// 스칼라 값(문자열 · 수 · bool · null) 하나 또는 그 배열.
Object? _fieldValue(Object? raw, String path) {
  bool scalar(Object? value) =>
      value == null || value is String || value is num || value is bool;
  if (scalar(raw)) return raw;
  if (raw is List) {
    for (final (index, item) in raw.indexed) {
      if (!scalar(item)) {
        throw MmReadFormatException('$path[$index]: 스칼라가 아닙니다');
      }
    }
    return List<Object?>.unmodifiable(raw);
  }
  throw MmReadFormatException('$path: 스칼라 또는 스칼라 배열이 아닙니다');
}

@immutable
class MmReadField {
  const MmReadField({
    required this.value,
    required this.valueState,
    required this.source,
    required this.note,
  });

  factory MmReadField.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'value',
      'value_state',
      'source',
      'note',
    });
    return MmReadField(
      value: _fieldValue(object.raw('value'), object.at('value')),
      valueState: object.choice('value_state', MmReadValueState.byWire),
      source: MmReadSource.fromJson(object.raw('source'), object.at('source')),
      note: object.nullableString('note'),
    );
  }

  static MmReadField? nullable(Object? raw, String path) =>
      raw == null ? null : MmReadField.fromJson(raw, path);

  final Object? value;
  final MmReadValueState valueState;
  final MmReadSource source;
  final String? note;
}

// --- Page ---------------------------------------------------------------------

/// `Page<T>`: available(사유 0) · partial(사유 1 이상, data 있음) · unavailable(data null, 사유 1 이상).
@immutable
class MmReadPage<T> {
  const MmReadPage({
    required this.availability,
    required this.snapshotId,
    required this.stateRevision,
    required this.data,
    required this.reasons,
  });

  /// [allowed]: 이 Page가 받는 사유(기본 A 10종, B는 [MmUnavailableReason.bPage]).
  factory MmReadPage.fromJson(
    Object? raw,
    String path,
    T Function(Object? raw, String path) parse, {
    Set<MmUnavailableReason>? allowed,
  }) {
    final reasonSet = allowed ?? MmUnavailableReason.aPage;
    final object = _Obj(raw, path, const {
      'schema_version',
      'availability',
      'snapshot_id',
      'state_revision',
      'data',
      'unavailable_reasons',
    });
    object.constant('schema_version', 1);
    final availability = object.choice(
      'availability',
      MmReadAvailability.byWire,
    );
    final reasons = [
      for (final (index, item) in object.list('unavailable_reasons').indexed)
        if (item is String &&
            reasonSet.contains(MmUnavailableReason.byWire[item]))
          MmUnavailableReason.byWire[item]!
        else
          throw MmReadFormatException(
            '${object.at('unavailable_reasons')}[$index]: 이 Page의 닫힌 사유 ${reasonSet.length}종이 아닙니다',
          ),
    ];
    final T? data;
    switch (availability) {
      case MmReadAvailability.available:
        if (reasons.isNotEmpty) {
          throw MmReadFormatException(
            '${object.at('unavailable_reasons')}: available은 사유가 없어야 합니다',
          );
        }
        data = parse(object.raw('data'), object.at('data'));
      case MmReadAvailability.partial:
        if (reasons.isEmpty) {
          throw MmReadFormatException(
            '${object.at('unavailable_reasons')}: partial은 사유가 있어야 합니다',
          );
        }
        data = parse(object.raw('data'), object.at('data'));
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
        data = null;
    }
    return MmReadPage(
      availability: availability,
      snapshotId: object.nullableSha('snapshot_id'),
      stateRevision: object.nullableInteger('state_revision'),
      data: data,
      reasons: List.unmodifiable(reasons),
    );
  }

  final MmReadAvailability availability;
  final String? snapshotId;
  final int? stateRevision;

  /// unavailable이면 null.
  final T? data;
  final List<MmUnavailableReason> reasons;
}

/// 응답 envelope를 읽는다. `ok: false`면 [MmReadRemoteError], 모양이 다르면 [MmReadFormatException].
MmReadPage<T> parseMmReadResponse<T>(
  Object? message,
  T Function(Object? raw, String path) parse, {
  Set<MmUnavailableReason>? allowed,
}) {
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
  if (!ok) {
    final error = _Obj(envelope.raw('error'), 'envelope.error', const {
      'type',
      'message',
    });
    throw MmReadRemoteError(
      type: error.choice('type', MmReadErrorType.byWire),
      message: error.string('message'),
    );
  }
  return MmReadPage.fromJson(
    envelope.raw('result'),
    'result',
    parse,
    allowed: allowed,
  );
}

// --- 요청 ---------------------------------------------------------------------

/// exact 요청 `{version: 1, method, params}`. 보내기 전에 계약 모양을 검사한다.
@immutable
class MmReadRequest {
  const MmReadRequest._(this.method, this.params);

  const MmReadRequest.capabilities()
    : this._(MmReadMethod.capabilities, const {});

  const MmReadRequest.status() : this._(MmReadMethod.status, const {});

  const MmReadRequest.studentsAliasesIndex()
    : this._(MmReadMethod.studentsAliasesIndex, const {});

  const MmReadRequest.sourcesGet() : this._(MmReadMethod.sourcesGet, const {});

  factory MmReadRequest.studentsList({
    required String query,
    required MmReadServer server,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    int limit = mmReadPageLimit,
  }) {
    _checkList(query, cursor, limit);
    return MmReadRequest._(MmReadMethod.studentsList, {
      'query': query,
      'server': server.wire,
      'filter_ids': List<String>.unmodifiable(filterIds),
      'category_ids': List<String>.unmodifiable(categoryIds),
      'cursor': cursor,
      'limit': limit,
    });
  }

  factory MmReadRequest.itemsList({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    int limit = mmReadPageLimit,
  }) {
    _checkList(query, cursor, limit);
    return MmReadRequest._(MmReadMethod.itemsList, {
      'query': query,
      'filter_ids': List<String>.unmodifiable(filterIds),
      'category_ids': List<String>.unmodifiable(categoryIds),
      'cursor': cursor,
      'limit': limit,
    });
  }

  factory MmReadRequest.studentsBasicGet(String studentId) =>
      MmReadRequest._(MmReadMethod.studentsBasicGet, _student(studentId));

  factory MmReadRequest.studentsFormsGet(String studentId) =>
      MmReadRequest._(MmReadMethod.studentsFormsGet, _student(studentId));

  factory MmReadRequest.studentsAliasesGet(String studentId) =>
      MmReadRequest._(MmReadMethod.studentsAliasesGet, _student(studentId));

  static Map<String, Object?> _student(String studentId) {
    if (!_studentId.hasMatch(studentId)) {
      throw const MmReadFormatException('params.student_id: 모양이 다릅니다');
    }
    return {'student_id': studentId};
  }

  static void _checkList(String query, String? cursor, int limit) {
    if (mmReadLength(query) > mmReadQueryMaxLength) {
      throw const MmReadFormatException('params.query: 200자를 넘습니다');
    }
    if (cursor != null && mmReadLength(cursor) > mmReadCursorMaxLength) {
      throw const MmReadFormatException('params.cursor: 2048자를 넘습니다');
    }
    if (limit < 1 || limit > mmReadPageLimit) {
      throw const MmReadFormatException('params.limit: 1 ~ 200이 아닙니다');
    }
  }

  final String method;
  final Map<String, Object?> params;

  Map<String, Object?> toJson() => {
    'version': mmReadProtocolVersion,
    'method': method,
    'params': params,
  };
}

// --- data 꼴 -------------------------------------------------------------------

@immutable
class MmReadRailBadge {
  const MmReadRailBadge({
    required this.tabId,
    required this.status,
    required this.count,
    required this.completed,
    required this.total,
  });

  factory MmReadRailBadge.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'tab_id',
      'status',
      'count',
      'completed',
      'total',
    });
    return MmReadRailBadge(
      tabId: object.integer('tab_id', min: 1, max: 9),
      status: MmReadStatus.fromJson(object.raw('status'), object.at('status')),
      count: object.nullableInteger('count'),
      completed: object.nullableInteger('completed'),
      total: object.nullableInteger('total'),
    );
  }

  final int tabId;
  final MmReadStatus status;
  final int? count;
  final int? completed;
  final int? total;
}

/// `status` data(도구 머리 · 레일 배지).
@immutable
class MmReadStatusData {
  const MmReadStatusData({
    required this.storeConnected,
    required this.lockVersions,
    required this.installJp,
    required this.installSteam,
    required this.lastCheckedAt,
    required this.releaseReadiness,
    required this.railBadges,
    required this.capabilities,
  });

  factory MmReadStatusData.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'store_connected',
      'lock_versions',
      'install_jp',
      'install_steam',
      'last_checked_at',
      'release_readiness',
      'rail_badges',
      'capabilities',
    });
    return MmReadStatusData(
      storeConnected: object.nullableBoolean('store_connected'),
      lockVersions: object.nullableObjects(
        'lock_versions',
        MmReadVersion.fromJson,
      ),
      installJp: object.choice('install_jp', MmReadInstall.byWire),
      installSteam: object.choice('install_steam', MmReadInstall.byWire),
      lastCheckedAt: object.nullableDateTime('last_checked_at'),
      releaseReadiness: MmReadStatus.fromJson(
        object.raw('release_readiness'),
        object.at('release_readiness'),
      ),
      railBadges: object.objects('rail_badges', MmReadRailBadge.fromJson),
      capabilities: MmReadCapabilities.fromJson(
        object.raw('capabilities'),
        object.at('capabilities'),
      ),
    );
  }

  final bool? storeConnected;
  final List<MmReadVersion>? lockVersions;
  final MmReadInstall installJp;
  final MmReadInstall installSteam;
  final String? lastCheckedAt;
  final MmReadStatus releaseReadiness;
  final List<MmReadRailBadge> railBadges;
  final MmReadCapabilities capabilities;
}

@immutable
class MmReadCompleteness {
  const MmReadCompleteness(this.slot, this.status);

  final MmReadSlot slot;
  final MmReadStatus status;
}

@immutable
class MmReadProblem {
  const MmReadProblem({
    required this.id,
    required this.status,
    required this.text,
    required this.targetTabId,
    required this.targetId,
  });

  final String id;
  final MmReadStatus status;
  final String text;
  final int targetTabId;
  final String? targetId;
}

@immutable
class MmReadStudent {
  const MmReadStudent({
    required this.studentId,
    required this.name,
    required this.tag,
    required this.school,
    required this.aliases,
    required this.attack,
    required this.defense,
    required this.formCount,
    required this.kr,
    required this.jp,
    required this.completeness,
    required this.lastChangeAt,
    required this.lastChangeFields,
    required this.status,
    required this.portrait,
    required this.groupLabel,
    required this.source,
    required this.flags,
    required this.problems,
  });

  factory MmReadStudent.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'student_id',
      'name',
      'tag',
      'school',
      'aliases',
      'attack',
      'defense',
      'form_count',
      'kr',
      'jp',
      'completeness',
      'last_change_at',
      'last_change_fields',
      'status',
      'portrait',
      'group_label',
      'source',
      'flags',
      'problems',
    });
    return MmReadStudent(
      studentId: object.studentId('student_id'),
      name: object.nullableString('name'),
      tag: object.nullableChoice('tag', MmReadTag.byWire),
      school: object.nullableString('school'),
      aliases: object.nullableStrings('aliases'),
      attack: object.nullableString('attack'),
      defense: object.nullableString('defense'),
      formCount: object.nullableInteger('form_count'),
      kr: object.choice('kr', MmReadRelease.byWire),
      jp: object.choice('jp', MmReadRelease.byWire),
      completeness: object.objects('completeness', (raw, path) {
        final slot = _Obj(raw, path, const {'slot', 'status'});
        return MmReadCompleteness(
          slot.choice('slot', MmReadSlot.byWire),
          MmReadStatus.fromJson(slot.raw('status'), slot.at('status')),
        );
      }),
      lastChangeAt: object.nullableDateTime('last_change_at'),
      lastChangeFields: object.nullableStrings('last_change_fields'),
      status: MmReadStatus.fromJson(object.raw('status'), object.at('status')),
      portrait: MmReadAsset.nullable(
        object.raw('portrait'),
        object.at('portrait'),
      ),
      groupLabel: object.nullableString('group_label'),
      source: MmReadSource.fromJson(object.raw('source'), object.at('source')),
      flags: object.strings('flags'),
      problems: object.objects('problems', (raw, path) {
        final problem = _Obj(raw, path, const {
          'id',
          'status',
          'text',
          'target_tab_id',
          'target_id',
        });
        return MmReadProblem(
          id: problem.string('id'),
          status: MmReadStatus.fromJson(
            problem.raw('status'),
            problem.at('status'),
          ),
          text: problem.string('text'),
          targetTabId: problem.integer('target_tab_id'),
          targetId: problem.nullableString('target_id'),
        );
      }),
    );
  }

  final String studentId;
  final String? name;
  final MmReadTag? tag;
  final String? school;
  final List<String>? aliases;
  final String? attack;
  final String? defense;
  final int? formCount;
  final MmReadRelease kr;
  final MmReadRelease jp;
  final List<MmReadCompleteness> completeness;
  final String? lastChangeAt;
  final List<String>? lastChangeFields;
  final MmReadStatus status;
  final MmReadAsset? portrait;
  final String? groupLabel;
  final MmReadSource source;
  final List<String> flags;
  final List<MmReadProblem> problems;
}

/// `students.list` data.
@immutable
class MmReadStudentList {
  const MmReadStudentList({
    required this.rows,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.categories,
  });

  factory MmReadStudentList.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'rows',
      'next_cursor',
      'total',
      'filters',
      'categories',
    });
    return MmReadStudentList(
      rows: object.objects('rows', MmReadStudent.fromJson),
      nextCursor: object.nullableString('next_cursor'),
      total: object.integer('total'),
      filters: object.objects('filters', MmReadFacet.fromJson),
      categories: object.objects('categories', MmReadFacet.fromJson),
    );
  }

  final List<MmReadStudent> rows;
  final String? nextCursor;
  final int total;
  final List<MmReadFacet> filters;
  final List<MmReadFacet> categories;
}

@immutable
class MmReadItem {
  const MmReadItem({
    required this.itemId,
    required this.category,
    required this.name,
    required this.nameState,
    required this.iconState,
    required this.scanState,
    required this.source,
    required this.usedBy,
    required this.isNew,
    required this.manual,
    required this.categoryNote,
    required this.usage,
    required this.addressKey,
    required this.jpName,
    required this.krNote,
    required this.lineLabel,
    required this.line,
    required this.previews,
    required this.icon,
  });

  factory MmReadItem.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'item_id',
      'category',
      'name',
      'name_state',
      'icon_state',
      'scan_state',
      'source',
      'used_by',
      'is_new',
      'manual',
      'category_note',
      'usage',
      'address_key',
      'jp_name',
      'kr_note',
      'line_label',
      'line',
      'previews',
      'icon',
    });
    return MmReadItem(
      itemId: object.string('item_id'),
      category: object.choice('category', MmReadItemCategory.byWire),
      name: object.nullableString('name'),
      nameState: object.choice('name_state', MmReadNameState.byWire),
      iconState: object.choice('icon_state', MmReadIconState.byWire),
      scanState: object.choice('scan_state', MmReadScanState.byWire),
      source: MmReadSource.fromJson(object.raw('source'), object.at('source')),
      usedBy: object.nullableInteger('used_by'),
      isNew: object.nullableBoolean('is_new'),
      manual: object.boolean('manual'),
      categoryNote: object.nullableString('category_note'),
      usage: object.nullableString('usage'),
      addressKey: object.nullableString('address_key'),
      jpName: object.nullableString('jp_name'),
      krNote: object.nullableString('kr_note'),
      lineLabel: object.nullableString('line_label'),
      line: object.strings('line'),
      previews: object.objects('previews', (raw, path) {
        final preview = _Obj(raw, path, const {'label', 'screen_id'});
        return (preview.string('label'), preview.string('screen_id'));
      }),
      icon: MmReadAsset.nullable(object.raw('icon'), object.at('icon')),
    );
  }

  final String itemId;
  final MmReadItemCategory category;
  final String? name;
  final MmReadNameState nameState;
  final MmReadIconState iconState;
  final MmReadScanState scanState;
  final MmReadSource source;
  final int? usedBy;
  final bool? isNew;
  final bool manual;
  final String? categoryNote;
  final String? usage;
  final String? addressKey;
  final String? jpName;
  final String? krNote;
  final String? lineLabel;
  final List<String> line;

  /// (보이는 글자, screen_id).
  final List<(String, String)> previews;
  final MmReadAsset? icon;
}

/// `items.list` data.
@immutable
class MmReadItemList {
  const MmReadItemList({
    required this.rows,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.categories,
    required this.newCount,
  });

  factory MmReadItemList.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'rows',
      'next_cursor',
      'total',
      'filters',
      'categories',
      'new_count',
    });
    return MmReadItemList(
      rows: object.objects('rows', MmReadItem.fromJson),
      nextCursor: object.nullableString('next_cursor'),
      total: object.integer('total'),
      filters: object.objects('filters', MmReadFacet.fromJson),
      categories: object.objects('categories', MmReadFacet.fromJson),
      newCount: object.nullableInteger('new_count'),
    );
  }

  final List<MmReadItem> rows;
  final String? nextCursor;
  final int total;
  final List<MmReadFacet> filters;
  final List<MmReadFacet> categories;
  final int? newCount;
}

@immutable
class MmReadOrigin {
  const MmReadOrigin({
    required this.kind,
    required this.versionId,
    required this.relativeRef,
    required this.extractedAt,
  });

  final String? kind;
  final String? versionId;
  final String? relativeRef;
  final String? extractedAt;
}

@immutable
class MmReadComparison {
  const MmReadComparison({
    required this.baseReleaseId,
    required this.changed,
    required this.before,
    required this.after,
  });

  final String baseReleaseId;
  final bool? changed;
  final MmReadField? before;
  final MmReadField? after;
}

/// 기본 정보 한 줄(label = 한국어 표시 문구).
@immutable
class MmReadBasicRow {
  const MmReadBasicRow({
    required this.id,
    required this.label,
    required this.field,
    required this.badge,
    required this.attributes,
    required this.mono,
    required this.origin,
    required this.comparisons,
  });

  factory MmReadBasicRow.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'label',
      'field',
      'badge',
      'attributes',
      'mono',
      'origin',
      'comparisons',
    });
    final badge = object.raw('badge');
    return MmReadBasicRow(
      id: object.string('id'),
      label: object.string('label'),
      field: MmReadField.fromJson(object.raw('field'), object.at('field')),
      badge: badge == null
          ? null
          : MmReadStatus.fromJson(badge, object.at('badge')),
      attributes: object.nullableStrings('attributes'),
      mono: object.boolean('mono'),
      origin: object.objects('origin', (raw, path) {
        final origin = _Obj(raw, path, const {
          'kind',
          'version_id',
          'relative_ref',
          'extracted_at',
        });
        return MmReadOrigin(
          kind: origin.nullableString('kind'),
          versionId: origin.nullableString('version_id'),
          relativeRef: origin.nullableRelativeRef('relative_ref'),
          extractedAt: origin.nullableDateTime('extracted_at'),
        );
      }),
      comparisons: object.objects('comparisons', (raw, path) {
        final comparison = _Obj(raw, path, const {
          'base_release_id',
          'changed',
          'before',
          'after',
        });
        return MmReadComparison(
          baseReleaseId: comparison.string('base_release_id'),
          changed: comparison.nullableBoolean('changed'),
          before: MmReadField.nullable(
            comparison.raw('before'),
            comparison.at('before'),
          ),
          after: MmReadField.nullable(
            comparison.raw('after'),
            comparison.at('after'),
          ),
        );
      }),
    );
  }

  final String id;
  final String label;
  final MmReadField field;
  final MmReadStatus? badge;
  final List<String>? attributes;
  final bool mono;
  final List<MmReadOrigin> origin;
  final List<MmReadComparison> comparisons;
}

/// `students.basic.get` data.
@immutable
class MmReadStudentBasic {
  const MmReadStudentBasic({required this.studentId, required this.fields});

  factory MmReadStudentBasic.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'student_id', 'fields'});
    return MmReadStudentBasic(
      studentId: object.studentId('student_id'),
      fields: object.objects('fields', MmReadBasicRow.fromJson),
    );
  }

  final String studentId;
  final List<MmReadBasicRow> fields;
}

@immutable
class MmReadFormMember {
  const MmReadFormMember({
    required this.studentId,
    required this.formId,
    required this.name,
    required this.formLabel,
    required this.attack,
    required this.defense,
    required this.kr,
    required this.status,
    required this.tag,
  });

  final String studentId;
  final String? formId;
  final String? name;
  final String? formLabel;
  final String? attack;
  final String? defense;
  final MmReadRelease kr;
  final MmReadStatus status;
  final MmReadTag? tag;
}

@immutable
class MmReadFormShare {
  const MmReadFormShare({
    required this.kind,
    required this.shared,
    required this.source,
    required this.note,
  });

  final MmReadShareKind kind;
  final bool? shared;
  final MmReadSource source;
  final String? note;
}

/// `students.forms.get` data.
@immutable
class MmReadStudentForms {
  const MmReadStudentForms({
    required this.groupId,
    required this.members,
    required this.shares,
  });

  factory MmReadStudentForms.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'group_id', 'members', 'shares'});
    return MmReadStudentForms(
      groupId: object.nullableString('group_id'),
      members: object.objects('members', (raw, path) {
        final member = _Obj(raw, path, const {
          'student_id',
          'form_id',
          'name',
          'form_label',
          'attack',
          'defense',
          'kr',
          'status',
          'tag',
        });
        return MmReadFormMember(
          studentId: member.studentId('student_id'),
          formId: member.nullableString('form_id'),
          name: member.nullableString('name'),
          formLabel: member.nullableString('form_label'),
          attack: member.nullableString('attack'),
          defense: member.nullableString('defense'),
          kr: member.choice('kr', MmReadRelease.byWire),
          status: MmReadStatus.fromJson(
            member.raw('status'),
            member.at('status'),
          ),
          tag: member.nullableChoice('tag', MmReadTag.byWire),
        );
      }),
      shares: object.objects('shares', (raw, path) {
        final share = _Obj(raw, path, const {
          'kind',
          'shared',
          'source',
          'note',
        });
        return MmReadFormShare(
          kind: share.choice('kind', MmReadShareKind.byWire),
          shared: share.nullableBoolean('shared'),
          source: MmReadSource.fromJson(
            share.raw('source'),
            share.at('source'),
          ),
          note: share.nullableString('note'),
        );
      }),
    );
  }

  final String? groupId;
  final List<MmReadFormMember> members;
  final List<MmReadFormShare> shares;
}

@immutable
class MmReadAliasShare {
  const MmReadAliasShare(this.alias, this.studentIds);

  final String alias;
  final List<String> studentIds;
}

/// `students.aliases.get` data.
@immutable
class MmReadStudentAliases {
  const MmReadStudentAliases({
    required this.studentId,
    required this.aliases,
    required this.revision,
    required this.storageRef,
    required this.sharedWith,
    required this.source,
  });

  factory MmReadStudentAliases.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'student_id',
      'aliases',
      'revision',
      'schema_version',
      'storage_ref',
      'shared_with',
      'source',
    });
    object.constant('schema_version', 1);
    return MmReadStudentAliases(
      studentId: object.studentId('student_id'),
      aliases: object.strings('aliases'),
      revision: object.integer('revision'),
      storageRef: object.relativeRef('storage_ref'),
      sharedWith: object.objects('shared_with', (raw, path) {
        final share = _Obj(raw, path, const {'alias', 'student_ids'});
        return MmReadAliasShare(
          share.string('alias'),
          share.studentIds('student_ids'),
        );
      }),
      source: MmReadSource.fromJson(object.raw('source'), object.at('source')),
    );
  }

  final String studentId;
  final List<String> aliases;
  final int revision;
  final String storageRef;
  final List<MmReadAliasShare> sharedWith;
  final MmReadSource source;
}

@immutable
class MmReadAliasStudent {
  const MmReadAliasStudent(this.studentId, this.name, this.aliases);

  final String studentId;
  final String? name;
  final List<String> aliases;
}

/// `students.aliases.index` data. `blocked_standalone_verified`는 CM 검토 전 `false` 고정.
@immutable
class MmReadAliasIndex {
  const MmReadAliasIndex({
    required this.byStudent,
    required this.byAlias,
    required this.blockedStandalone,
    required this.revision,
    required this.blockedStandaloneSource,
  });

  factory MmReadAliasIndex.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'by_student',
      'by_alias',
      'blocked_standalone',
      'revision',
      'blocked_standalone_source',
      'blocked_standalone_verified',
    });
    object.constant('blocked_standalone_verified', false);
    return MmReadAliasIndex(
      byStudent: object.objects('by_student', (raw, path) {
        final row = _Obj(raw, path, const {'student_id', 'name', 'aliases'});
        return MmReadAliasStudent(
          row.studentId('student_id'),
          row.nullableString('name'),
          row.strings('aliases'),
        );
      }),
      byAlias: object.objects('by_alias', (raw, path) {
        final row = _Obj(raw, path, const {'normalized', 'student_ids'});
        return MmReadAliasShare(
          row.string('normalized'),
          row.studentIds('student_ids'),
        );
      }),
      blockedStandalone: object.strings('blocked_standalone'),
      revision: object.integer('revision'),
      blockedStandaloneSource: MmReadSource.fromJson(
        object.raw('blocked_standalone_source'),
        object.at('blocked_standalone_source'),
      ),
    );
  }

  final List<MmReadAliasStudent> byStudent;

  /// 정규화한 별명 → 학생 id(서버 규칙: NFC · 공백 · casefold).
  final List<MmReadAliasShare> byAlias;
  final List<String> blockedStandalone;
  final int revision;
  final MmReadSource blockedStandaloneSource;
}

@immutable
class MmReadKindRow {
  const MmReadKindRow({
    required this.kind,
    required this.lockedVersion,
    required this.latestVersion,
    required this.itemCount,
    required this.status,
  });

  final String kind;
  final String? lockedVersion;
  final String? latestVersion;
  final int? itemCount;
  final MmReadStatus status;
}

/// `sources.get` data. 경로는 가린다(`path_redacted: true` 고정).
@immutable
class MmReadSources {
  const MmReadSources({
    required this.storePathDisplay,
    required this.locked,
    required this.latest,
    required this.behindCount,
    required this.keyPresent,
    required this.kinds,
    required this.checkedSnapshotId,
    required this.checks,
    required this.generated,
  });

  factory MmReadSources.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'store_path_display',
      'path_redacted',
      'locked',
      'latest',
      'behind_count',
      'key_present',
      'kinds',
      'checked_snapshot_id',
      'checks',
      'generated',
    });
    object.constant('path_redacted', true);
    return MmReadSources(
      storePathDisplay: object.nullableString('store_path_display'),
      locked: object.objects('locked', MmReadVersion.fromJson),
      latest: object.nullableObjects('latest', MmReadVersion.fromJson),
      behindCount: object.nullableInteger('behind_count'),
      keyPresent: object.nullableBoolean('key_present'),
      kinds: object.objects('kinds', (raw, path) {
        final row = _Obj(raw, path, const {
          'kind',
          'locked_version',
          'latest_version',
          'item_count',
          'status',
        });
        return MmReadKindRow(
          kind: row.string('kind'),
          lockedVersion: row.nullableString('locked_version'),
          latestVersion: row.nullableString('latest_version'),
          itemCount: row.nullableInteger('item_count'),
          status: MmReadStatus.fromJson(row.raw('status'), row.at('status')),
        );
      }),
      checkedSnapshotId: object.nullableSha('checked_snapshot_id'),
      checks: object.objects('checks', MmReadFact.fromJson),
      generated: object.objects('generated', MmReadFact.fromJson),
    );
  }

  final String? storePathDisplay;
  final List<MmReadVersion> locked;
  final List<MmReadVersion>? latest;
  final int? behindCount;

  /// 키가 있는가(값은 받지 않는다). 모르면 null.
  final bool? keyPresent;
  final List<MmReadKindRow> kinds;
  final String? checkedSnapshotId;
  final List<MmReadFact> checks;
  final List<MmReadFact> generated;
}
