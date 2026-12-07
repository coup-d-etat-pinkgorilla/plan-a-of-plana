// 메타데이터 관리 도구 ⑧ JP 업데이트 감지 · ⑥ 추가 후보 strict 계약(MMC D1b, `contracts/developer-tools-metadata-detect-v1.schema.json`
// wire 1 — CF 대조 2026-11-23 22:28, CM 2026-11-23 23:12 "학생 id 제안 없음").
//
// A · B와 같은 방식이다: 요청은 exact `{version: 1, method, params}`이고 보내기 전에 계약 모양을 검사한다. 응답은 키 집합 · 타입 ·
// null 위치 · 닫힌 enum · 길이 한도 · 패턴 · schema 조건(quick ↔ same · to null ↔ 비교 없음 · 후보 종류별 칸)이 어긋나면
// [MmReadFormatException]이다. Page 사유는 메서드마다 닫힌 목록([MmDetectReason] · [MmCandidatesReason])이고, A · B Page 사유와
// 섞지 않는다(이름이 같아도 뜻이 다르다 — `catalog_unavailable` 등).
// R-39(MMC 감지 계약 개정, 사유 `catalog_gap_only`): `to` null Page에도 예전 학생 행이 올 수 있다 — 사유 `catalog_gap_only`
// (+ `no_new_version`)가 있을 때만 · 학생 행만 · total ≥ 1. 그 밖의 `to` null Page는 전처럼 0행이다.
//
// schema보다 한 걸음 더 보는 것(CF 2026-11-23 22:28 ⑤(a) · 2026-11-24 01:02 학생 id 회신 — 백엔드 `metadata_manager_detect.py`가
// 이미 이렇게 낸다):
// - 감지 파일 이름은 겹치지 않는다(화면은 이름으로 한 줄씩 놓는다).
// - 후보 id는 학생 `cand.student.<character_id>`(원본 행 = character_id), 아이템 `cand.item.<category>.<source_row_id>`이고
//   Page 안에서 겹치지 않는다.
// - `proposed_student_id`는 늘 null이다(schema `{"type":"null"}` — null이 아니면 Page 전체를 거절한다).
// - 제외 counts(학생 · 아이템)의 사유는 겹치지 않고 enum 순서를 따른다. sample의 사유는 counts에 있는 사유다.
// - `counts.item_excluded`는 `item_excluded.counts`의 count 합이다(`item_excluded`가 null이면 0).
// - 분류 facet 2개는 `student` · `item`이 한 번씩이다.
// 규칙 버전 같은 서버 값은 보이기만 하고 분기하지 않는다.
// R-50(MMC 11-28 23:10 · CM 22:20): 감지 data에 필수 칸 `stage`(멈춘 지점 · nullable). quick이면 늘 null이다.
part of 'mm_read_contract.dart';

/// 감지 2 메서드 이름.
abstract final class MmReadMethodDetect {
  static const detect = 'metadata.manager.update.detect';
  static const candidates = 'metadata.manager.update.candidates.get';

  static const all = [detect, candidates];
}

/// JP 버전 id(`jp-…`, 최대 128자).
final _detectVersionId = RegExp(r'^jp-[a-z0-9][a-z0-9._-]{0,125}$');

/// 설치본 client_version(감지가 읽은 값).
final _detectClientVersion = RegExp(r'^[0-9A-Za-z][0-9A-Za-z._-]{0,63}$');

/// 저장소 kind(`exceldb-json` · `exceldb-json.<rev>`).
final _detectExcelKind = RegExp(r'^exceldb-json(?:\.[a-z0-9][a-z0-9._-]*)?$');

/// 표 · 상대 참조 이름(경로 0).
final _detectTableName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

/// 인벤토리 키(아이콘 경로의 마지막 성분).
final _detectItemKey = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_]{0,127}$');

/// 사실 id.
final _detectFactId = RegExp(r'^[a-z0-9_]+$');

/// 후보 id.
final _detectCandidateId = RegExp(r'^cand\.(student|item\.[a-z_]+)\.-?[0-9]+$');

/// 검사 시각(UTC 초 단위).
final _detectCheckedAt = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$');

/// 후보 목록 한 번에 읽는 최대 수(계약 최대).
const mmDetectCandidatesPageLimit = 200;

/// 감지 파일 최대 수(고정 6개).
const mmDetectFileCount = 6;

/// 제외 sample · 빠진 학생 · 사라진 id 최대 수.
const mmDetectSampleMax = 20;

// --- 닫힌 목록(한국어 = `developer-tools-metadata-detect-v1.labels.json`) ---------------------------------------

/// ⑧ 감지 Page 사유 7종.
enum MmDetectReason {
  hashTimeLimit('hash_time_limit', '지문 확인이 시간 상한(120초)에 걸렸습니다.'),
  installReadFailed('install_read_failed', '설치본 파일 일부를 읽지 못했습니다.'),
  installRootUnknown('install_root_unknown', '설치 위치를 정하지 못했습니다.'),
  lockUnavailable('lock_unavailable', '고정 기록(lock)을 읽지 못했습니다.'),
  pinFilesIncomplete('pin_files_incomplete', '고정 기록에 파일 지문이 모두 있지 않습니다.'),
  pinnedManifestUnavailable(
    'pinned_manifest_unavailable',
    '고정 버전의 등록 기록을 읽지 못했습니다.',
  ),
  storeDisconnected(
    'store_disconnected',
    '자료 저장소가 연결되어 있지 않아 크기 · 등록 여부를 비교하지 않았습니다.',
  );

  const MmDetectReason(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// ⑥ 후보 Page 사유 11종.
enum MmCandidatesReason {
  candidateVersionsAmbiguous(
    'candidate_versions_ambiguous',
    '고정되지 않은 JP 버전이 여러 개입니다. 비교할 버전을 고르세요.',
  ),

  /// R-39: 새 버전 없이 고정 버전의 예전 학생(카탈로그 밖)만 후보로 낸 Page. 늘 `no_new_version` 곁에 있고 `to` null · total ≥ 1이다.
  catalogGapOnly(
    'catalog_gap_only',
    '새 JP 버전은 없고, 고정 버전에는 있으나 카탈로그에 아직 없는 예전 학생만 후보로 냈습니다.',
  ),
  catalogUnavailable('catalog_unavailable', '카탈로그 참조를 읽지 못했습니다.'),
  giftSourceNotExtracted(
    'gift_source_not_extracted',
    '선물 원천(gift-affinity)이 한쪽 버전에 없습니다.',
  ),
  identityInvalid('identity_invalid', '원본 표의 id가 비었거나 겹칩니다.'),
  itemTableNotExtracted(
    'item_table_not_extracted',
    'ItemExcel이 한쪽 버전에 없어 일반 아이템 후보를 내지 않았습니다(선물은 키 없이 L2).',
  ),
  lockUnavailable('lock_unavailable', '고정 기록(lock)을 읽지 못했습니다.'),
  noNewVersion('no_new_version', '아직 적재된 새 JP 버전이 없습니다(후보 없음이 아님).'),
  ruleParityFailed('rule_parity_failed', '학생 판정 규칙이 기존 카탈로그 학생을 모두 잡지 못했습니다.'),
  sourceVerificationUnavailable(
    'source_verification_unavailable',
    '저장소 자료 검증에 실패했습니다.',
  ),
  storeDisconnected('store_disconnected', '자료 저장소가 연결되어 있지 않습니다.');

  const MmCandidatesReason(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 감지 방식.
enum MmDetectMode {
  quick('quick', '빠른 확인'),
  full('full', '지문 확인(전체 해시)');

  const MmDetectMode(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 감지 판정.
enum MmDetectVerdict {
  updated('updated', '업데이트됨'),
  same('same', '그대로'),
  noInstall('no_install', '설치본 없음'),
  unconfirmed('unconfirmed', '확인 필요');

  const MmDetectVerdict(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 설치 위치를 정한 근거.
enum MmDetectRootSource {
  env('env', '환경 변수'),
  storeManifest('store_manifest', '고정 버전 등록 기록'),
  none('none', '정하지 못함');

  const MmDetectRootSource(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 감지 파일(논리 이름 6개 — 경로 0).
enum MmDetectFileName {
  gameAssembly('GameAssembly.dll'),
  globalMetadata('global-metadata.dat'),
  excelDb('ExcelDB.db'),
  excelZip('Excel.zip'),
  levelSkillSchema('LevelSkillDataDBSchema.db'),
  logicEffectSchema('LogicEffectDataDBSchema.db');

  const MmDetectFileName(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 감지 파일 상태.
enum MmDetectFileState {
  same('same', '같음'),
  changed('changed', '바뀜'),
  missing('missing', '없음'),
  ambiguous('ambiguous', '여러 개'),
  notHashed('not_hashed', '해시 안 함');

  const MmDetectFileState(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 후보 종류.
enum MmCandidateKind {
  student('student', '학생'),
  item('item', '아이템');

  const MmCandidateKind(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 후보 등급(L1 순수 추가 · L2 사람 확인 필요).
enum MmCandidateLevel {
  l1('L1', '순수 추가'),
  l2('L2', '사람 확인 필요');

  const MmCandidateLevel(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 빈 칸 담당.
enum MmCandidateOwner {
  human('human', '사람'),
  xbPending('xb_pending', 'XB 확인 대기'),
  sourceMissing('source_missing', '원본 칸 없음'),
  afterApproval('after_approval', '승인 뒤 채움');

  const MmCandidateOwner(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 아이템 후보 분류.
enum MmCandidateCategory {
  equipment('equipment', '장비'),
  activityReport('activity_report', '활동 보고서'),
  techNotes('tech_notes', '기술 노트'),
  tacticalBd('tactical_bd', '전술 BD'),
  oopart('oopart', '오파츠'),
  workbook('workbook', '워크북'),
  present('present', '선물');

  const MmCandidateCategory(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 학생 제외 사유(enum 순서 = counts 순서).
enum MmCandidateExclusion {
  formOrVariantRow('form_or_variant_row', '형태 · 변형 행'),
  notPlayable('not_playable', '플레이 불가'),
  npc('npc', 'NPC'),
  notReleased('not_released', '출시 전'),
  notInCollection('not_in_collection', '도감 미표시'),
  dummy('dummy', '시험 개체');

  const MmCandidateExclusion(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 아이템 제외 사유(enum 순서 = counts 순서).
enum MmCandidateItemExclusion {
  notReleased('not_released', '출시 전'),
  iconShapeUnknown('icon_shape_unknown', '아이콘 값 꼴이 다름'),
  event('event', '이벤트 물품(Event_)'),
  collectible('collectible', '수집품(Collectible_)'),
  equipmentIcon('equipment_icon', '아이템 표의 장비 이름(Equipment_)'),
  materialIcon('material_icon', '재료 이름(Material_)'),
  otherPrefix('other_prefix', '그 밖의 아이콘 이름'),
  eleph('eleph', '엘레프(학생에서 만듦)'),
  untrackedItem('untracked_item', '추적하지 않는 아이템'),
  inCatalog('in_catalog', '이미 카탈로그에 있음');

  const MmCandidateItemExclusion(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 검증 수준(⑧ 감지 카드 · ⑥ 후보에 반드시 보인다 — CF 2026-11-23 ⑤(d)).
enum MmCandidateVerification {
  lock('lock', '고정 기록(lock)으로 검증'),
  storeInternal('store_internal', '저장소 자체 기록으로 검증');

  const MmCandidateVerification(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 학생 판정 필터.
enum MmCandidateRuleFilter {
  s1('S1'),
  s2('S2'),
  s3('S3');

  const MmCandidateRuleFilter(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

// --- 모양 검사 도우미 -------------------------------------------------------------------------------------------

String _detectPattern(_Obj object, String key, RegExp pattern, {int? max}) {
  final value = object.string(key);
  if (!pattern.hasMatch(value) || (max != null && mmReadLength(value) > max)) {
    throw MmReadFormatException('${object.at(key)}: 모양이 다릅니다');
  }
  return value;
}

String? _detectNullablePattern(
  _Obj object,
  String key,
  RegExp pattern, {
  int? max,
}) {
  if (object.raw(key) == null) return null;
  return _detectPattern(object, key, pattern, max: max);
}

String _detectText(_Obj object, String key, int max) {
  final value = object.string(key);
  if (mmReadLength(value) > max) {
    throw MmReadFormatException('${object.at(key)}: $max자를 넘습니다');
  }
  return value;
}

String? _detectNullableText(_Obj object, String key, int max) {
  if (object.raw(key) == null) return null;
  return _detectText(object, key, max);
}

int _detectInt(_Obj object, String key) {
  final value = object.raw(key);
  if (value is! int) throw MmReadFormatException('${object.at(key)}: 정수가 아닙니다');
  return value;
}

List<Object?> _detectList(_Obj object, String key, {int? max}) {
  final list = object.list(key);
  if (max != null && list.length > max) {
    throw MmReadFormatException('${object.at(key)}: $max개를 넘습니다');
  }
  return list;
}

// --- ⑧ 감지 --------------------------------------------------------------------------------------------------

/// 고정(lock) 버전.
@immutable
class MmDetectPinned {
  const MmDetectPinned({required this.versionId, required this.clientVersion});

  factory MmDetectPinned.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'version_id', 'client_version'});
    return MmDetectPinned(
      versionId: _detectPattern(object, 'version_id', _detectVersionId),
      clientVersion: _detectNullableText(object, 'client_version', 64),
    );
  }

  final String versionId;
  final String? clientVersion;
}

/// R-50(MMC 11-28 23:10): full 감지가 낸 멈춘 지점 5가지(`labels.stage` — 사용자에게 내는 한 줄).
enum MmDetectStageId {
  dataNotDownloaded(
    'data_not_downloaded',
    '실행기가 클라이언트만 바꿨습니다. 일본판 게임을 한 번 켜서 자료 내려받기를 끝낸 뒤 다시 확인하세요. 끝냈는데도 이 줄이면 Lead에 알립니다.',
  ),
  keyCheckNeeded(
    'key_check_needed',
    '새 자료를 받았습니다. 키 확인이 필요합니다. ㉠ 업데이트 순서표 4번(기존 키 로컬 확인)으로 기존 키를 먼저 봅니다(서버 요청 0) — LOCAL_KEY_OK면 키 단계 없이 Lead에 등록 · 적재를 요청합니다. ㉡ 안 열릴 때만 키 단계 두 줄(data/extracted/README.md, bat 전체 아님)을 합니다. 실패하면 되풀이하지 말고 Lead에 알립니다.',
  ),
  tablesNotRegistered(
    'tables_not_registered',
    '키가 준비됐습니다. Lead에 새 설치본 등록과 표 적재를 요청하세요(등록 → XB 추출 → Lead 적재).',
  ),
  detectable(
    'detectable',
    '새 버전 표가 준비됐습니다. ⑥ 변경 검토 → JP 추가 후보에서 새 학생 · 아이템을 보세요(승인 뒤 XB 재생성 · lock 이동).',
  ),
  done('done', '설치본이 고정 버전과 같습니다. 이번 업데이트는 끝났습니다.');

  const MmDetectStageId(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 키 파일 상태(`labels.key_file` — 키 파일은 감지가 stat만 한다, 경로 · 값 0).
enum MmDetectKeyFile {
  absent('absent', '키 파일 없음'),
  older('older', '키 파일이 새 자료보다 앞섬'),
  newer('newer', '새 자료 뒤에 확인된 키 파일 있음');

  const MmDetectKeyFile(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// `stage`가 null일 때의 한 줄(`labels.stage_unknown`).
abstract final class MmDetectStageUnknown {
  static const quick = '멈춘 지점은 지문 확인(전체 해시)에서 봅니다.';
  static const full = '멈춘 지점을 정하지 못했습니다 — 사유 줄이 있으면 그것부터 보고, 없으면 Lead에 알립니다.';
}

/// `labels.stage_note.key_unverified`.
const mmDetectKeyUnverifiedNote =
    '새 자료 뒤의 키 단계가 설치본을 열지 못했습니다(실패 기록) — 다시 하지 말고 Lead에 알립니다.';

/// R-50 멈춘 지점과 근거(닫힌 객체 7칸 — 근거 칸은 상태에 따라 null).
@immutable
class MmDetectStage {
  const MmDetectStage({
    required this.id,
    required this.tablesOf,
    required this.tablesLoaded,
    required this.keyFile,
    required this.keyUnverified,
    required this.keyCheckedAt,
    required this.tablesWrittenAt,
  });

  factory MmDetectStage.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'tables_of',
      'tables_loaded',
      'key_file',
      'key_unverified',
      'key_checked_at',
      'tables_written_at',
    });
    return MmDetectStage(
      id: object.choice('id', MmDetectStageId.byWire),
      tablesOf: _detectNullablePattern(object, 'tables_of', _detectVersionId),
      tablesLoaded: object.nullableBoolean('tables_loaded'),
      keyFile: object.nullableChoice('key_file', MmDetectKeyFile.byWire),
      keyUnverified: object.nullableBoolean('key_unverified'),
      keyCheckedAt: _detectNullablePattern(
        object,
        'key_checked_at',
        _detectCheckedAt,
      ),
      tablesWrittenAt: _detectNullablePattern(
        object,
        'tables_written_at',
        _detectCheckedAt,
      ),
    );
  }

  final MmDetectStageId id;

  /// ① 설치본 표가 어느 등록본의 표와 같은가(그 버전 id).
  final String? tablesOf;
  final bool? tablesLoaded;
  final MmDetectKeyFile? keyFile;
  final bool? keyUnverified;
  final String? keyCheckedAt;
  final String? tablesWrittenAt;
}

/// 설치본에서 읽은 값.
@immutable
class MmDetectInstalled {
  const MmDetectInstalled({
    required this.clientVersion,
    required this.versionId,
    required this.registered,
  });

  factory MmDetectInstalled.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'client_version',
      'version_id',
      'registered',
    });
    final versionId = _detectNullablePattern(
      object,
      'version_id',
      _detectVersionId,
    );
    final registered = object.nullableBoolean('registered');
    if (versionId == null && registered != null) {
      throw MmReadFormatException(
        '${object.at('registered')}: 등록 여부는 version_id가 있을 때만 있습니다',
      );
    }
    return MmDetectInstalled(
      clientVersion: _detectNullablePattern(
        object,
        'client_version',
        _detectClientVersion,
      ),
      versionId: versionId,
      registered: registered,
    );
  }

  final String? clientVersion;
  final String? versionId;
  final bool? registered;
}

/// 감지 파일 한 줄.
@immutable
class MmDetectFile {
  const MmDetectFile({
    required this.name,
    required this.state,
    required this.size,
    required this.pinnedSize,
  });

  factory MmDetectFile.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'name',
      'state',
      'size',
      'pinned_size',
    });
    return MmDetectFile(
      name: object.choice('name', MmDetectFileName.byWire),
      state: object.choice('state', MmDetectFileState.byWire),
      size: object.nullableInteger('size'),
      pinnedSize: object.nullableInteger('pinned_size'),
    );
  }

  final MmDetectFileName name;
  final MmDetectFileState state;
  final int? size;
  final int? pinnedSize;
}

/// `update.detect` data.
@immutable
class MmDetectResult {
  const MmDetectResult({
    required this.mode,
    required this.verdict,
    required this.rootSource,
    required this.pinned,
    required this.installed,
    required this.files,
    required this.stage,
    required this.checkedAt,
    required this.durationMs,
  });

  factory MmDetectResult.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'server',
      'mode',
      'verdict',
      'root_source',
      'pinned',
      'installed',
      'files',
      'stage',
      'checked_at',
      'duration_ms',
    });
    object.constant('server', 'jp');
    final mode = object.choice('mode', MmDetectMode.byWire);
    final verdict = object.choice('verdict', MmDetectVerdict.byWire);
    final installed = MmDetectInstalled.fromJson(
      object.raw('installed'),
      object.at('installed'),
    );
    _detectList(object, 'files', max: mmDetectFileCount);
    final files = object.objects('files', MmDetectFile.fromJson);
    if ({for (final file in files) file.name}.length != files.length) {
      throw MmReadFormatException('${object.at('files')}: 파일 이름이 겹칩니다');
    }
    final stage = object.raw('stage') == null
        ? null
        : MmDetectStage.fromJson(object.raw('stage'), object.at('stage'));
    if (mode == MmDetectMode.quick) {
      if (verdict == MmDetectVerdict.same) {
        throw MmReadFormatException(
          '${object.at('verdict')}: quick은 해시하지 않으므로 same을 말하지 않습니다',
        );
      }
      if (installed.versionId != null || installed.registered != null) {
        throw MmReadFormatException(
          '${object.at('installed')}: quick은 설치본 version_id · 등록 여부를 정하지 않습니다',
        );
      }
      if (files.any((file) => file.state == MmDetectFileState.same)) {
        throw MmReadFormatException(
          '${object.at('files')}: quick의 파일 상태에 same은 없습니다',
        );
      }
      if (stage != null) {
        throw MmReadFormatException(
          '${object.at('stage')}: quick은 멈춘 지점을 정하지 않습니다(null)',
        );
      }
    }
    if (verdict == MmDetectVerdict.same &&
        (files.length != mmDetectFileCount ||
            files.any((file) => file.state != MmDetectFileState.same))) {
      throw MmReadFormatException(
        '${object.at('files')}: 그대로(same)는 파일 6개가 모두 same입니다',
      );
    }
    return MmDetectResult(
      mode: mode,
      verdict: verdict,
      rootSource: object.choice('root_source', MmDetectRootSource.byWire),
      pinned: MmDetectPinned.fromJson(
        object.raw('pinned'),
        object.at('pinned'),
      ),
      installed: installed,
      files: List.unmodifiable(files),
      stage: stage,
      checkedAt: _detectPattern(object, 'checked_at', _detectCheckedAt),
      durationMs: object.integer('duration_ms'),
    );
  }

  final MmDetectMode mode;
  final MmDetectVerdict verdict;
  final MmDetectRootSource rootSource;
  final MmDetectPinned pinned;
  final MmDetectInstalled installed;
  final List<MmDetectFile> files;

  /// R-50 멈춘 지점(full에서만 · 판정 못 하면 null).
  final MmDetectStage? stage;
  final String checkedAt;
  final int durationMs;
}

// --- ⑥ 추가 후보 ----------------------------------------------------------------------------------------------

/// 비교 기준(고정 버전 — lock 검증).
@immutable
class MmCandidatesFrom {
  const MmCandidatesFrom({required this.versionId});

  factory MmCandidatesFrom.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'version_id', 'verification'});
    object.constant('verification', MmCandidateVerification.lock.wire);
    return MmCandidatesFrom(
      versionId: _detectPattern(object, 'version_id', _detectVersionId),
    );
  }

  final String versionId;

  MmCandidateVerification get verification => MmCandidateVerification.lock;
}

/// 비교 대상(새 버전 — 저장소 자체 기록 검증).
@immutable
class MmCandidatesTo {
  const MmCandidatesTo({required this.versionId});

  factory MmCandidatesTo.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'version_id', 'verification'});
    object.constant('verification', MmCandidateVerification.storeInternal.wire);
    return MmCandidatesTo(
      versionId: _detectPattern(object, 'version_id', _detectVersionId),
    );
  }

  final String versionId;

  MmCandidateVerification get verification =>
      MmCandidateVerification.storeInternal;
}

/// 저장소에 있는 고정되지 않은 JP 버전.
@immutable
class MmCandidatesVersion {
  const MmCandidatesVersion({
    required this.versionId,
    required this.clientVersion,
  });

  factory MmCandidatesVersion.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'version_id', 'client_version'});
    return MmCandidatesVersion(
      versionId: _detectPattern(object, 'version_id', _detectVersionId),
      clientVersion: _detectNullableText(object, 'client_version', 64),
    );
  }

  final String versionId;
  final String? clientVersion;
}

/// 전체 수(목록 · 검색과 무관한 비교 전체).
@immutable
class MmCandidatesCounts {
  const MmCandidatesCounts({
    required this.students,
    required this.items,
    required this.excluded,
    required this.itemExcluded,
    required this.removed,
  });

  factory MmCandidatesCounts.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'students',
      'items',
      'excluded',
      'item_excluded',
      'removed',
    });
    return MmCandidatesCounts(
      students: object.integer('students'),
      items: object.integer('items'),
      excluded: object.integer('excluded'),
      itemExcluded: object.integer('item_excluded'),
      removed: object.integer('removed'),
    );
  }

  final int students;
  final int items;
  final int excluded;
  final int itemExcluded;
  final int removed;
}

/// 학생 판정 규칙과 기존 카탈로그 대조.
@immutable
class MmCandidatesRule {
  const MmCandidatesRule({
    required this.filters,
    required this.s3Fallback,
    required this.catalogStudents,
    required this.covered,
    required this.missing,
    required this.catalogGap,
  });

  factory MmCandidatesRule.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'filters', 's3_fallback', 'parity'});
    final filters = [
      for (final (index, item) in object.list('filters').indexed)
        if (item is String && MmCandidateRuleFilter.byWire[item] != null)
          MmCandidateRuleFilter.byWire[item]!
        else
          throw MmReadFormatException(
            '${object.at('filters')}[$index]: S1 / S2 / S3 중 하나가 아닙니다',
          ),
    ];
    if (filters.length < 2 || filters.toSet().length != filters.length) {
      throw MmReadFormatException(
        '${object.at('filters')}: 2개 이상이고 겹치지 않아야 합니다',
      );
    }
    final parity = _Obj(object.raw('parity'), object.at('parity'), const {
      'catalog_students',
      'covered',
      'missing',
      'catalog_gap',
    });
    _detectList(parity, 'missing', max: mmDetectSampleMax);
    final missing = parity.strings('missing');
    for (final (index, name) in missing.indexed) {
      if (mmReadLength(name) > 256) {
        throw MmReadFormatException(
          '${parity.at('missing')}[$index]: 256자를 넘습니다',
        );
      }
    }
    return MmCandidatesRule(
      filters: List.unmodifiable(filters),
      s3Fallback: object.boolean('s3_fallback'),
      catalogStudents: parity.integer('catalog_students'),
      covered: parity.integer('covered'),
      missing: List.unmodifiable(missing),
      catalogGap: parity.integer('catalog_gap'),
    );
  }

  final List<MmCandidateRuleFilter> filters;
  final bool s3Fallback;
  final int catalogStudents;
  final int covered;
  final List<String> missing;
  final int catalogGap;
}

/// 제외 counts 한 줄을 읽고, 사유가 겹치지 않고 enum 순서인지 본다.
List<(T, int)> _detectExclusionCounts<T extends Enum>(
  _Obj object,
  Map<String, T> byWire,
) {
  final counts = [
    for (final (index, item) in object.list('counts').indexed)
      () {
        final row = _Obj(item, '${object.at('counts')}[$index]', const {
          'reason',
          'count',
        });
        return (row.choice('reason', byWire), row.integer('count', min: 1));
      }(),
  ];
  for (var index = 1; index < counts.length; index += 1) {
    if (counts[index].$1.index <= counts[index - 1].$1.index) {
      throw MmReadFormatException(
        '${object.at('counts')}[$index]: 사유가 겹치거나 enum 순서가 아닙니다',
      );
    }
  }
  return counts;
}

void _detectSampleReasons<T>(
  _Obj object,
  List<(T, int)> counts,
  List<T> sampleReasons,
) {
  final known = {for (final (reason, _) in counts) reason};
  for (final (index, reason) in sampleReasons.indexed) {
    if (!known.contains(reason)) {
      throw MmReadFormatException(
        '${object.at('sample')}[$index].reason: counts에 없는 사유입니다',
      );
    }
  }
}

/// 제외된 학생 행(사유별 수와 최대 20개 표본).
@immutable
class MmCandidatesExcluded {
  const MmCandidatesExcluded({required this.counts, required this.sample});

  factory MmCandidatesExcluded.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'counts', 'sample'});
    final counts = _detectExclusionCounts(object, MmCandidateExclusion.byWire);
    _detectList(object, 'sample', max: mmDetectSampleMax);
    final sample = object.objects('sample', (raw, path) {
      final row = _Obj(raw, path, const {'character_id', 'dev_name', 'reason'});
      return (
        characterId: _detectInt(row, 'character_id'),
        devName: _detectNullableText(row, 'dev_name', 256),
        reason: row.choice('reason', MmCandidateExclusion.byWire),
      );
    });
    _detectSampleReasons(object, counts, [
      for (final row in sample) row.reason,
    ]);
    return MmCandidatesExcluded(
      counts: List.unmodifiable(counts),
      sample: List.unmodifiable(sample),
    );
  }

  final List<(MmCandidateExclusion, int)> counts;
  final List<({int characterId, String? devName, MmCandidateExclusion reason})>
  sample;
}

/// 제외된 아이템 행(사유별 수와 최대 20개 표본).
@immutable
class MmCandidatesItemExcluded {
  const MmCandidatesItemExcluded({required this.counts, required this.sample});

  factory MmCandidatesItemExcluded.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'counts', 'sample'});
    final counts = _detectExclusionCounts(
      object,
      MmCandidateItemExclusion.byWire,
    );
    _detectList(object, 'sample', max: mmDetectSampleMax);
    final sample = object.objects('sample', (raw, path) {
      final row = _Obj(raw, path, const {'item_id', 'key', 'reason'});
      return (
        itemId: _detectInt(row, 'item_id'),
        key: _detectNullablePattern(row, 'key', _detectItemKey),
        reason: row.choice('reason', MmCandidateItemExclusion.byWire),
      );
    });
    _detectSampleReasons(object, counts, [
      for (final row in sample) row.reason,
    ]);
    return MmCandidatesItemExcluded(
      counts: List.unmodifiable(counts),
      sample: List.unmodifiable(sample),
    );
  }

  final List<(MmCandidateItemExclusion, int)> counts;
  final List<({int itemId, String? key, MmCandidateItemExclusion reason})>
  sample;

  /// 사유별 수의 합.
  int get total => counts.fold(0, (sum, row) => sum + row.$2);
}

/// ItemExcel 한쪽(kind 이름과 검증 수준).
@immutable
class MmCandidatesItemSide {
  const MmCandidatesItemSide({required this.kind, required this.verification});

  final String kind;
  final MmCandidateVerification verification;
}

/// 아이템 비교 출처(ItemExcel 양쪽 — 새 쪽은 늘 저장소 자체 기록 검증).
@immutable
class MmCandidatesItemSource {
  const MmCandidatesItemSource({required this.from, required this.to});

  factory MmCandidatesItemSource.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'from', 'to'});
    MmCandidatesItemSide? side(String key, {required bool newSide}) {
      if (object.raw(key) == null) return null;
      final row = _Obj(object.raw(key), object.at(key), const {
        'kind',
        'verification',
      });
      final verification = row.choice(
        'verification',
        MmCandidateVerification.byWire,
      );
      if (newSide && verification != MmCandidateVerification.storeInternal) {
        throw MmReadFormatException(
          '${row.at('verification')}: 새 쪽 ItemExcel은 lock으로 검증되지 않습니다',
        );
      }
      return MmCandidatesItemSide(
        kind: _detectPattern(row, 'kind', _detectExcelKind, max: 128),
        verification: verification,
      );
    }

    return MmCandidatesItemSource(
      from: side('from', newSide: false),
      to: side('to', newSide: true),
    );
  }

  final MmCandidatesItemSide? from;
  final MmCandidatesItemSide? to;
}

/// 채워진 사실(원본 표 이름과 값).
@immutable
class MmCandidateFact {
  const MmCandidateFact({
    required this.id,
    required this.label,
    required this.value,
    required this.table,
  });

  factory MmCandidateFact.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'id', 'label', 'value', 'table'});
    return MmCandidateFact(
      id: _detectPattern(object, 'id', _detectFactId),
      label: _detectText(object, 'label', 256),
      value: _detectText(object, 'value', 200),
      table: _detectPattern(object, 'table', _detectTableName, max: 128),
    );
  }

  final String id;
  final String label;
  final String value;
  final String table;
}

/// 빈 칸과 담당.
@immutable
class MmCandidateEmpty {
  const MmCandidateEmpty({
    required this.id,
    required this.label,
    required this.owner,
  });

  factory MmCandidateEmpty.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'id', 'label', 'owner'});
    return MmCandidateEmpty(
      id: _detectPattern(object, 'id', _detectFactId),
      label: _detectText(object, 'label', 256),
      owner: object.choice('owner', MmCandidateOwner.byWire),
    );
  }

  final String id;
  final String label;
  final MmCandidateOwner owner;
}

/// 후보 출처(저장소 표 이름 · 버전 — 경로 0).
@immutable
class MmCandidateSource {
  const MmCandidateSource({
    required this.kind,
    required this.versionId,
    required this.sha256,
    required this.relativeRef,
  });

  factory MmCandidateSource.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'state',
      'kind',
      'version_id',
      'sha256',
      'relative_ref',
    });
    object.constant('state', 'store');
    final kind = object.string('kind');
    if (kind != 'gift-affinity' &&
        (!_detectExcelKind.hasMatch(kind) || mmReadLength(kind) > 128)) {
      throw MmReadFormatException('${object.at('kind')}: 모양이 다릅니다');
    }
    return MmCandidateSource(
      kind: kind,
      versionId: _detectPattern(object, 'version_id', _detectVersionId),
      sha256: object.nullableSha('sha256'),
      relativeRef: _detectPattern(
        object,
        'relative_ref',
        _detectTableName,
        max: 128,
      ),
    );
  }

  final String kind;
  final String versionId;
  final String? sha256;
  final String relativeRef;
}

/// 추가 후보 한 줄. 학생 후보는 보기 전용이다(새 학생 id 제안 0 — 사람이 승인 때 정한다).
@immutable
class MmCandidate {
  const MmCandidate({
    required this.candidateId,
    required this.kind,
    required this.level,
    required this.label,
    required this.characterId,
    required this.devName,
    required this.itemKey,
    required this.category,
    required this.sourceRowId,
    required this.filled,
    required this.empty,
    required this.source,
  });

  factory MmCandidate.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'candidate_id',
      'kind',
      'level',
      'label',
      'character_id',
      'dev_name',
      'proposed_student_id',
      'server_state',
      'item_key',
      'category',
      'source_row_id',
      'filled',
      'empty',
      'source',
    });
    final candidateId = _detectPattern(
      object,
      'candidate_id',
      _detectCandidateId,
      max: 128,
    );
    if (object.raw('proposed_student_id') != null) {
      throw MmReadFormatException(
        '${object.at('proposed_student_id')}: 감지는 새 학생 id를 만들지 않습니다(null)',
      );
    }
    final kind = object.choice('kind', MmCandidateKind.byWire);
    final level = object.choice('level', MmCandidateLevel.byWire);
    final characterIdRaw = object.raw('character_id');
    if (characterIdRaw != null && characterIdRaw is! int) {
      throw MmReadFormatException(
        '${object.at('character_id')}: 정수 또는 null이 아닙니다',
      );
    }
    final characterId = characterIdRaw as int?;
    final devName = _detectNullableText(object, 'dev_name', 256);
    final serverState = object.raw('server_state');
    if (serverState != null && serverState != 'jp_only') {
      throw MmReadFormatException(
        '${object.at('server_state')}: jp_only 또는 null이 아닙니다',
      );
    }
    final itemKey = _detectNullablePattern(object, 'item_key', _detectItemKey);
    final category = object.nullableChoice(
      'category',
      MmCandidateCategory.byWire,
    );
    final sourceRowId = _detectInt(object, 'source_row_id');
    switch (kind) {
      case MmCandidateKind.student:
        if (characterId == null ||
            serverState != 'jp_only' ||
            itemKey != null ||
            category != null) {
          throw MmReadFormatException(
            '$path: 학생 후보는 character_id · jp_only가 있고 아이템 키 · 분류가 없습니다',
          );
        }
        if (level == MmCandidateLevel.l1 && devName == null) {
          throw MmReadFormatException(
            '${object.at('dev_name')}: L1 학생은 dev_name이 있습니다',
          );
        }
        if (sourceRowId != characterId ||
            candidateId != 'cand.student.$characterId') {
          throw MmReadFormatException(
            '${object.at('candidate_id')}: 학생 후보 id는 cand.student.<character_id>입니다',
          );
        }
      case MmCandidateKind.item:
        if (characterId != null ||
            devName != null ||
            serverState != null ||
            category == null) {
          throw MmReadFormatException(
            '$path: 아이템 후보는 분류가 있고 character_id · dev_name · server_state가 없습니다',
          );
        }
        if (itemKey == null && level != MmCandidateLevel.l2) {
          throw MmReadFormatException(
            '${object.at('level')}: 키가 빈 아이템 후보는 L2입니다',
          );
        }
        if (candidateId != 'cand.item.${category.wire}.$sourceRowId') {
          throw MmReadFormatException(
            '${object.at('candidate_id')}: 아이템 후보 id는 cand.item.<category>.<source_row_id>입니다',
          );
        }
    }
    return MmCandidate(
      candidateId: candidateId,
      kind: kind,
      level: level,
      label: _detectText(object, 'label', 256),
      characterId: characterId,
      devName: devName,
      itemKey: itemKey,
      category: category,
      sourceRowId: sourceRowId,
      filled: List.unmodifiable(
        object.objects('filled', MmCandidateFact.fromJson),
      ),
      empty: List.unmodifiable(
        object.objects('empty', MmCandidateEmpty.fromJson),
      ),
      source: MmCandidateSource.fromJson(
        object.raw('source'),
        object.at('source'),
      ),
    );
  }

  final String candidateId;
  final MmCandidateKind kind;
  final MmCandidateLevel level;
  final String label;
  final int? characterId;
  final String? devName;
  final String? itemKey;
  final MmCandidateCategory? category;
  final int sourceRowId;
  final List<MmCandidateFact> filled;
  final List<MmCandidateEmpty> empty;
  final MmCandidateSource source;

  /// 학생 후보는 승인 · 보류 단추가 없다(⑥ 보기 전용 — 사용자 결정 2026-11-24 00:3x).
  bool get approvable => kind == MmCandidateKind.item;
}

/// `update.candidates.get` data.
@immutable
class MmCandidates {
  const MmCandidates({
    required this.from,
    required this.versions,
    required this.to,
    required this.counts,
    required this.rule,
    required this.excluded,
    required this.removed,
    required this.itemSource,
    required this.itemExcluded,
    required this.candidates,
    required this.nextCursor,
    required this.total,
    required this.categories,
    required this.checkedAt,
    required this.durationMs,
  });

  factory MmCandidates.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'server',
      'from',
      'versions',
      'to',
      'counts',
      'rule',
      'excluded',
      'removed',
      'item_source',
      'item_excluded',
      'candidates',
      'next_cursor',
      'total',
      'categories',
      'checked_at',
      'duration_ms',
    });
    object.constant('server', 'jp');
    final to = object.raw('to') == null
        ? null
        : MmCandidatesTo.fromJson(object.raw('to'), object.at('to'));
    final counts = object.raw('counts') == null
        ? null
        : MmCandidatesCounts.fromJson(
            object.raw('counts'),
            object.at('counts'),
          );
    final rule = object.raw('rule') == null
        ? null
        : MmCandidatesRule.fromJson(object.raw('rule'), object.at('rule'));
    final excluded = object.raw('excluded') == null
        ? null
        : MmCandidatesExcluded.fromJson(
            object.raw('excluded'),
            object.at('excluded'),
          );
    List<int>? removed;
    if (object.raw('removed') != null) {
      _detectList(object, 'removed', max: mmDetectSampleMax);
      removed = [
        for (final (index, item) in object.list('removed').indexed)
          if (item is int)
            item
          else
            throw MmReadFormatException(
              '${object.at('removed')}[$index]: 정수가 아닙니다',
            ),
      ];
    }
    final itemSource = object.raw('item_source') == null
        ? null
        : MmCandidatesItemSource.fromJson(
            object.raw('item_source'),
            object.at('item_source'),
          );
    final itemExcluded = object.raw('item_excluded') == null
        ? null
        : MmCandidatesItemExcluded.fromJson(
            object.raw('item_excluded'),
            object.at('item_excluded'),
          );
    _detectList(object, 'candidates', max: mmDetectCandidatesPageLimit);
    final candidates = object.objects('candidates', MmCandidate.fromJson);
    final total = object.integer('total');
    // R-39: `to` null이어도 예전 학생 행은 있을 수 있다(행 · total은 Page 사유와 함께 [parseMmCandidatesResponse]가 잰다).
    if (to == null &&
        (counts != null ||
            rule != null ||
            excluded != null ||
            removed != null ||
            itemSource != null ||
            itemExcluded != null)) {
      throw MmReadFormatException(
        '${object.at('to')}: 비교 대상이 없으면 수 · 규칙 · 제외가 모두 없습니다',
      );
    }
    if (to == null &&
        candidates.any((row) => row.kind != MmCandidateKind.student)) {
      throw MmReadFormatException(
        '${object.at('candidates')}: 비교 대상이 없으면 후보는 학생뿐입니다',
      );
    }
    if (itemExcluded != null &&
        (itemSource == null ||
            itemSource.from == null ||
            itemSource.to == null)) {
      throw MmReadFormatException(
        '${object.at('item_excluded')}: 아이템 감사는 양쪽 ItemExcel이 있을 때만 있습니다',
      );
    }
    if (counts != null && counts.itemExcluded != (itemExcluded?.total ?? 0)) {
      throw MmReadFormatException(
        '${object.at('counts')}.item_excluded: item_excluded.counts의 합과 다릅니다',
      );
    }
    if ({for (final row in candidates) row.candidateId}.length !=
        candidates.length) {
      throw MmReadFormatException('${object.at('candidates')}: 후보 id가 겹칩니다');
    }
    final categoriesRaw = _detectList(object, 'categories');
    if (categoriesRaw.length != 2) {
      throw MmReadFormatException('${object.at('categories')}: 2개가 아닙니다');
    }
    final categories = object.objects('categories', MmReadFacet.fromJson);
    if ({for (final facet in categories) facet.id}.length != 2 ||
        categories.any((facet) => MmCandidateKind.byWire[facet.id] == null)) {
      throw MmReadFormatException(
        '${object.at('categories')}: student · item이 한 번씩이어야 합니다',
      );
    }
    final nextCursor = object.nullableString('next_cursor');
    if (nextCursor != null &&
        mmReadLength(nextCursor) > mmReadCursorMaxLength) {
      throw MmReadFormatException('${object.at('next_cursor')}: 2048자를 넘습니다');
    }
    return MmCandidates(
      from: MmCandidatesFrom.fromJson(object.raw('from'), object.at('from')),
      versions: List.unmodifiable(
        object.objects('versions', MmCandidatesVersion.fromJson),
      ),
      to: to,
      counts: counts,
      rule: rule,
      excluded: excluded,
      removed: removed == null ? null : List.unmodifiable(removed),
      itemSource: itemSource,
      itemExcluded: itemExcluded,
      candidates: List.unmodifiable(candidates),
      nextCursor: nextCursor,
      total: total,
      categories: List.unmodifiable(categories),
      checkedAt: _detectPattern(object, 'checked_at', _detectCheckedAt),
      durationMs: object.integer('duration_ms'),
    );
  }

  final MmCandidatesFrom from;
  final List<MmCandidatesVersion> versions;

  /// null = 비교할 새 버전 없음(또는 고를 수 없음).
  final MmCandidatesTo? to;
  final MmCandidatesCounts? counts;
  final MmCandidatesRule? rule;
  final MmCandidatesExcluded? excluded;
  final List<int>? removed;
  final MmCandidatesItemSource? itemSource;
  final MmCandidatesItemExcluded? itemExcluded;
  final List<MmCandidate> candidates;
  final String? nextCursor;
  final int total;
  final List<MmReadFacet> categories;
  final String checkedAt;
  final int durationMs;
}

// --- Page ---------------------------------------------------------------------------------------------------

/// 감지 · 후보 Page: available(사유 0) · partial(사유 1 이상, data 있음) · unavailable(data null, 사유 1 이상).
/// `state_revision`은 늘 null이고, 사유는 메서드의 닫힌 목록에서 겹치지 않게 온다.
@immutable
class MmDetectPage<T, R extends Enum> {
  const MmDetectPage({
    required this.availability,
    required this.snapshotId,
    required this.data,
    required this.reasons,
  });

  final MmReadAvailability availability;
  final String? snapshotId;

  /// unavailable이면 null.
  final T? data;
  final List<R> reasons;
}

MmDetectPage<T, R> _parseDetectResponse<T, R extends Enum>(
  Object? message,
  T Function(Object? raw, String path) parse,
  Map<String, R> reasonsByWire,
) {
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
  final reasons = [
    for (final (index, item) in object.list('unavailable_reasons').indexed)
      if (item is String && reasonsByWire[item] != null)
        reasonsByWire[item]!
      else
        throw MmReadFormatException(
          '${object.at('unavailable_reasons')}[$index]: 이 Page의 닫힌 사유 ${reasonsByWire.length}종이 아닙니다',
        ),
  ];
  if (reasons.toSet().length != reasons.length) {
    throw MmReadFormatException(
      '${object.at('unavailable_reasons')}: 사유가 겹칩니다',
    );
  }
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
  return MmDetectPage(
    availability: availability,
    snapshotId: object.nullableSha('snapshot_id'),
    data: data,
    reasons: List.unmodifiable(reasons),
  );
}

/// `update.detect` 응답 envelope를 읽는다. `ok: false`면 [MmReadRemoteError].
MmDetectPage<MmDetectResult, MmDetectReason> parseMmDetectResponse(
  Object? message,
) => _parseDetectResponse(
  message,
  MmDetectResult.fromJson,
  MmDetectReason.byWire,
);

/// `update.candidates.get` 응답 envelope를 읽는다. `ok: false`면 [MmReadRemoteError].
///
/// `to` null 규칙(R-39 — schema Page `allOf`):
/// - 사유에 `catalog_gap_only`가 있으면 data가 있고 `to` null · total ≥ 1이며, 사유에 `no_new_version`도 있다.
/// - 없으면 `to` null Page는 전처럼 후보 0 · total 0이다.
MmDetectPage<MmCandidates, MmCandidatesReason> parseMmCandidatesResponse(
  Object? message,
) {
  final page = _parseDetectResponse(
    message,
    MmCandidates.fromJson,
    MmCandidatesReason.byWire,
  );
  final data = page.data;
  if (page.reasons.contains(MmCandidatesReason.catalogGapOnly)) {
    if (data == null || data.to != null || data.total < 1) {
      throw const MmReadFormatException(
        'result.data: catalog_gap_only는 비교 대상 없이(to null) 예전 학생이 1명 이상일 때만입니다',
      );
    }
    if (!page.reasons.contains(MmCandidatesReason.noNewVersion)) {
      throw const MmReadFormatException(
        'result.unavailable_reasons: catalog_gap_only 곁에는 no_new_version이 있습니다',
      );
    }
  } else if (data != null &&
      data.to == null &&
      (data.candidates.isNotEmpty || data.total != 0)) {
    throw const MmReadFormatException(
      'result.data.to: 비교 대상이 없으면 후보가 없습니다(catalog_gap_only 제외)',
    );
  }
  return page;
}

// --- 요청 ---------------------------------------------------------------------------------------------------

/// 감지 · 후보 요청(exact `{version: 1, method, params}`). 보내기 전에 계약 모양을 검사한다.
@immutable
class MmReadRequestDetect {
  const MmReadRequestDetect._(this.method, this.params);

  /// ⑧ 감지(경로 인자 0 — 방식 하나만).
  factory MmReadRequestDetect.detect(MmDetectMode mode) =>
      MmReadRequestDetect._(MmReadMethodDetect.detect, {'mode': mode.wire});

  /// ⑥ 추가 후보. [cursor]가 있으면 [snapshotId]도 있어야 한다(목록 첫 Page의 snapshot).
  factory MmReadRequestDetect.candidates({
    required String? toVersionId,
    required List<MmCandidateKind> kinds,
    required String query,
    required String? cursor,
    required int limit,
    required String? snapshotId,
  }) {
    if (toVersionId != null && !_detectVersionId.hasMatch(toVersionId)) {
      throw const MmReadFormatException('params.to_version_id: JP 버전 이름이 아닙니다');
    }
    if (kinds.toSet().length != kinds.length) {
      throw const MmReadFormatException('params.kind_ids: 겹칩니다');
    }
    if (mmReadLength(query) > mmReadQueryMaxLength) {
      throw const MmReadFormatException('params.query: 200자를 넘습니다');
    }
    if (cursor != null &&
        (cursor.isEmpty || mmReadLength(cursor) > mmReadCursorMaxLength)) {
      throw const MmReadFormatException('params.cursor: 1 ~ 2048자가 아닙니다');
    }
    if (limit < 1 || limit > mmDetectCandidatesPageLimit) {
      throw const MmReadFormatException('params.limit: 1 ~ 200이 아닙니다');
    }
    if (snapshotId != null && !_sha256.hasMatch(snapshotId)) {
      throw const MmReadFormatException('params.snapshot_id: 모양이 다릅니다');
    }
    if (cursor != null && snapshotId == null) {
      throw const MmReadFormatException(
        'params.snapshot_id: cursor에는 snapshot이 필요합니다',
      );
    }
    return MmReadRequestDetect._(MmReadMethodDetect.candidates, {
      'to_version_id': toVersionId,
      'kind_ids': List<String>.unmodifiable([
        for (final kind in kinds) kind.wire,
      ]),
      'query': query,
      'cursor': cursor,
      'limit': limit,
      'snapshot_id': snapshotId,
    });
  }

  final String method;
  final Map<String, Object?> params;

  Map<String, Object?> toJson() => {
    'version': mmReadProtocolVersion,
    'method': method,
    'params': params,
  };
}
