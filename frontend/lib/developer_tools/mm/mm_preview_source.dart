// XB 계약 전 임시 꼴 — wire 해석 아님, 계약이 오면 바뀐다.
//
// 메타데이터 관리 도구(MM1, FD-184)에서 지금 백엔드에 없는 자료(배포 점검 묶음 대부분 · 게임 설치 찾음 여부 · 별명 · 학생별
// 선물 · 성장 재화 표 · 학생 상세의 출처 · 폼 묶음 · 자산 판정 · 변경 기록)를 그리기 위한 Dart 클래스와 읽기 인터페이스
// [MetadataPreviewSource]다. 이 꼴은 JSON을 읽지 않는다(`fromJson` 없음). 자료는 Mock 미리보기([MockMetadataPreviewSource],
// `mm_preview_mock.dart`)만 채운다. 실제 백엔드 모드는 [PendingMetadataPreviewSource]로, 모든 읽기가 null(= "백엔드 준비 전")이고
// 쓰기는 [MetadataPreviewReadOnly]를 던진다 — 실제 모드에 예시 자료를 섞지 않는다.
// XB 계약이 오면 이 인터페이스 뒤에 계약 구현을 끼우고, 클래스는 계약 필드에 맞춰 바꾼다(필요 자료 목록은 MM1 output.md).
// MM2는 ③ 아이템 카탈로그 상태 · ④ 게임 폴더 연결 판정 · ⑤ 인식 템플릿 커버리지 · ⑥ 필드 수준 변경 · 등급 · 승인 · ⑦ 저장소 요약 중
// 기존 메서드에 없는 것 · ⑧ 업데이트 단계 · ⑨ 스냅샷 · 산출물 · 동봉물 · 릴리스 노트를 같은 규칙으로 더한다(XB 계약 요청 14번부터).
// MMA: XB MM A 읽기 9 메서드가 생긴 자료(도구 머리 · 쓰기 꺼짐 사유 · ② 목록 · 기본 · 폼 · 별명 · ③ 목록 · ⑦ 요약)는 [MmRead]
// (availability · 닫힌 사유 · data)로 감싼다. 실제 모드 구현은 `mm_contract_source.dart`(A 자료만, 나머지는 null = 준비 전)이고, 목록은
// 서버 facet · 이어 읽기 꼴([MmStudentPage] · [MmItemPage])이다. Mock은 같은 꼴을 Mock 안에서 계산한다.
// MMB: 나머지 9 자료(① 점검 · ② 상세 보충 · 선물 · 성장 · ④ · ⑤ · ⑥ · ⑧ · ⑨)도 XB MM B 읽기 9 메서드로 채운다. 꼴은 unknown ·
// null을 그대로 담고(0 · false · 빈 목록으로 바꾸지 않는다), 열린 status는 (kind, text) 그대로 둔다. ④ · ⑤ · ⑥은 서버 목록(검색 ·
// 필터 · 분류 + 더 보기) 한 페이지 꼴이다. ① [MmOverview]는 페이지가 그 꼴로 읽으므로 availability · 사유를 안에 담는다.
// MTW: ⑤ 세 번째 보기 "생성 검수(초안)"는 [MmGeneration](`generation.get` 한 페이지 — 서버 목록 · 위치별 커버리지 · 미리보기)으로
// 읽는다. 상태 · parity · basis · 사유는 계약 enum을 그대로 담는다(상태가 늘면 enum 값 하나와 화면 문구 · 분기만 더한다).
import 'package:flutter/foundation.dart';

import 'mm_parts.dart';
import 'mm_read_contract.dart';
import 'mm_tabs.dart';

export 'mm_read_contract.dart'
    show
        MmCandidate,
        MmCandidateCategory,
        MmCandidateKind,
        MmCandidateLevel,
        MmCandidateVerification,
        MmCandidates,
        MmCandidatesItemSide,
        MmCandidatesItemSource,
        MmDetectFile,
        MmDetectFileName,
        MmDetectFileState,
        MmDetectKeyFile,
        MmDetectMode,
        MmDetectResult,
        MmDetectRootSource,
        MmDetectStage,
        MmDetectStageId,
        MmDetectStageUnknown,
        MmDetectVerdict,
        MmReadAvailability,
        MmReadCapability,
        MmReadErrorType,
        MmReadFormatException,
        MmReadGenerationBasis,
        MmReadGenerationCoverageReason,
        MmReadGenerationCoverageState,
        MmReadGenerationParity,
        MmReadGenerationPreviewReason,
        MmReadGenerationRecipeKind,
        MmReadGenerationState,
        MmReadRemoteError,
        MmUnavailableReason,
        MmWriteCapability,
        MmWriteStorage,
        MmWriteStorageKind,
        mmDetectKeyUnverifiedNote,
        mmGenerationIsTarget,
        mmGenerationPageLimit,
        mmGenerationTargets,
        mmReadLength,
        mmReadPageLimit,
        mmReadQueryMaxLength;
export 'mm_template_png.dart';

/// 미리보기 자료에 쓰기를 할 수 없다(실제 모드 · 계약 전).
class MetadataPreviewReadOnly implements Exception {
  const MetadataPreviewReadOnly(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 찾음 / 못 찾음 / 모름.
enum MmFound { found, missing, unknown }

/// 읽은 자료 하나와 그 availability(MMA). available = 그대로, partial = 자료 + "일부 확인 전" 사유, unavailable = data null + 사유.
@immutable
class MmRead<T> {
  const MmRead({
    required this.availability,
    required this.data,
    this.reasons = const [],
    this.snapshotId,
  });

  /// 다 읽었다(Mock 미리보기는 늘 이것).
  const MmRead.available(T this.data, {this.snapshotId})
    : availability = MmReadAvailability.available,
      reasons = const [];

  final MmReadAvailability availability;

  /// unavailable이면 null.
  final T? data;
  final List<MmUnavailableReason> reasons;

  /// 이 자료를 읽은 Page의 snapshot(MMC — 쓰기 · 미리보기가 "본 자료"로 싣는다). Mock은 null.
  final String? snapshotId;

  bool get partial => availability == MmReadAvailability.partial;
}

/// MMC D1 감지 · 후보 읽기 결과. 사유는 메서드마다 닫힌 목록(detect-v1)이라 A · B 사유([MmUnavailableReason])와 섞지 않고
/// 한국어 문구(labels.json)로 옮겨 싣는다.
@immutable
class MmDetectRead<T> {
  const MmDetectRead({
    required this.availability,
    required this.data,
    this.reasons = const [],
    this.snapshotId,
  });

  final MmReadAvailability availability;

  /// unavailable이면 null.
  final T? data;
  final List<String> reasons;
  final String? snapshotId;

  bool get partial => availability == MmReadAvailability.partial;
}

/// 쓰기 표(실제 모드 = 서버 `write.capabilities` 13키): 꺼진 사유 · 켜진 쓰기 · 쓰기가 남는 자리.
@immutable
class MmCapabilities {
  const MmCapabilities(
    this.disabledReasons, {
    this.enabled = const {},
    this.storage = const {},
  });

  final Map<MmWriteCapability, String> disabledReasons;
  final Set<MmWriteCapability> enabled;
  final Map<MmWriteCapability, MmWriteStorage> storage;

  String? reason(MmWriteCapability capability) => disabledReasons[capability];

  bool isEnabled(MmWriteCapability capability) => enabled.contains(capability);
}

/// 서버가 쓰기를 거절했다(종류 + 서버 한국어 문구 — 표시만 하고 문구로 나누지 않는다).
class MmWriteRejected implements Exception {
  const MmWriteRejected(this.type, this.message);

  final MmReadErrorType type;
  final String message;

  @override
  String toString() => '$message (${type.wire})';
}

/// 미리보기 한 줄(자리 · 대상 · 설명).
@immutable
class MmDryRunEntry {
  const MmDryRunEntry(this.label, this.target, this.note);

  final String label;
  final String? target;
  final String note;
}

/// 미리보기 실행 결과(⑧ 단계 · ⑨ 배포본). 아무것도 쓰지 않았고, 실제 실행은 사용자 PC에서 따로 승인한 뒤에만 한다.
@immutable
class MmDryRunPlan {
  const MmDryRunPlan({
    required this.title,
    required this.ready,
    required this.blockedBy,
    required this.wouldRun,
    this.artifacts = const [],
    required this.changes,
  });

  final String title;
  final bool ready;
  final List<String> blockedBy;

  /// 실제 실행 때 쓸 도구(도구 이름 + 인자 한 줄씩).
  final List<String> wouldRun;
  final List<MmDryRunEntry> artifacts;
  final List<MmDryRunEntry> changes;
}

/// 필터 · 분류 한 칸(id는 받은 그대로 돌려보낸다, count는 서버 값 — 모르면 null).
@immutable
class MmFacet {
  const MmFacet(this.id, this.label, this.count);

  final String id;
  final String label;
  final int? count;
}

// --- 도구 머리 · 레일 -------------------------------------------------------------

/// 레일 탭 옆 작은 배지.
@immutable
class MmRailBadge {
  const MmRailBadge(this.kind, [this.label]);

  final MmBadgeKind kind;

  /// 글자(예 "막힘 2" · "4/7" · "잠김"). 없으면 모양만.
  final String? label;
}

/// 도구 머리(저장소 · 데이터 버전 · 게임 설치 · 마지막 점검 · 배포 준비)와 레일 배지.
@immutable
class MmToolStatus {
  const MmToolStatus({
    required this.storeConnected,
    required this.lockVersion,
    required this.installJp,
    required this.installSteam,
    required this.lastChecked,
    required this.railBadges,
    this.releaseReadiness,
  });

  /// 저장소 연결(모르면 null).
  final bool? storeConnected;

  /// 데이터 잠금(ba-data.lock) 고정 버전.
  final String? lockVersion;
  final MmFound installJp;
  final MmFound installSteam;

  /// 마지막 점검 시각(표시 글자, 예 "11-03 21:12").
  final String? lastChecked;
  final Map<MetadataManagerTab, MmRailBadge> railBadges;

  /// 배포 준비(실제 모드 = 서버 `release_readiness`의 kind · text). Mock은 null(① 점검 결과에서 센다).
  final (MmBadgeKind, String)? releaseReadiness;
}

// --- ① 배포 점검 ------------------------------------------------------------------

/// 점검 줄 하나.
@immutable
class MmCheckItem {
  const MmCheckItem({
    required this.id,
    required this.kind,
    required this.name,
    this.note,
    this.value,
    this.valueNote,
    this.diffFrom,
    this.diffTo,
    this.mono = false,
    this.source,
    this.badgeLabel,
  });

  /// 점검 id(경고 "확인함" 기록의 열쇠).
  final String id;
  final MmBadgeKind kind;
  final String name;

  /// 이름 뒤 회색 보충(예 "(잠금과 일치)").
  final String? note;
  final String? value;

  /// 값 뒤 회색 보충.
  final String? valueNote;

  /// 값이 전 → 후 차이면.
  final String? diffFrom;
  final String? diffTo;

  /// 값이 고유 식별자(고정폭)인가.
  final bool mono;
  final MmSource? source;

  /// 배지 글자(없으면 상태 이름). 실제 모드 = 서버 `status.text`.
  final String? badgeLabel;
}

/// 커버리지 막대 한 줄(e 묶음).
@immutable
class MmCoverage {
  const MmCoverage(this.label, this.percent);

  final String label;

  /// 0 ~ 100. 모르면 null('—' — 0으로 그리지 않는다).
  final double? percent;
}

/// 점검 묶음 하나(타일).
@immutable
class MmCheckGroup {
  const MmCheckGroup({
    required this.id,
    required this.title,
    required this.target,
    required this.items,
    this.topIssue,
    this.footNote,
    this.kpis = const [],
    this.coverage = const [],
  });

  /// 글자 a ~ f.
  final String id;
  final String title;

  /// "해당 탭으로 가기" 버튼의 탭.
  final MetadataManagerTab target;
  final List<MmCheckItem> items;

  /// 가장 큰 문제 한 줄(없으면 그리지 않는다).
  final (MmBadgeKind, String)? topIssue;
  final String? footNote;

  /// 숫자 타일(d 묶음: 학생 · 스탯 · 선물 · 재화 · 이름). 값을 모르면 null('—').
  final List<(String, String?)> kpis;
  final List<MmCoverage> coverage;
}

/// 점검 기록 한 줄. 모르는 칸은 null('—' — 막힘 · 경고 수를 0으로 채우지 않는다).
@immutable
class MmCheckRun {
  const MmCheckRun({
    required this.at,
    required this.dataVersion,
    required this.blocked,
    required this.warned,
    required this.change,
    required this.duration,
  });

  final String? at;
  final String? dataVersion;
  final int? blocked;
  final int? warned;
  final String? change;
  final String? duration;
}

/// ① 배포 점검 전체.
///
/// 실제 모드(MMB `overview.get`)는 [availability] · [reasons]를 함께 담는다(페이지가 `overview()`를 이 꼴로 읽으므로
/// `MmRead`로 감싸지 않는다). unavailable이면 [groups]가 비어 있다.
@immutable
class MmOverview {
  const MmOverview({
    required this.groups,
    required this.runs,
    required this.baseRelease,
    required this.checkedAt,
    required this.duration,
    this.acknowledged = const {},
    this.availability = MmReadAvailability.available,
    this.reasons = const [],
    this.fromServer = false,
    this.snapshotId,
  });

  /// 이 점검을 읽은 Page의 snapshot(MMC 경고 확인이 싣는다). Mock은 null.
  final String? snapshotId;

  final List<MmCheckGroup> groups;
  final List<MmCheckRun> runs;

  /// 기준 배포(예 "v7.0.3 (jp-1.72.1)"). 모르면 null.
  final String? baseRelease;
  final String? checkedAt;
  final String? duration;

  /// 경고 "확인함" 기록: 점검 id → 사유 한 줄.
  final Map<String, String> acknowledged;
  final MmReadAvailability availability;
  final List<MmUnavailableReason> reasons;

  /// 실제 모드(서버 판정)인가. 그러면 레일 ① · ⑨ 배지는 서버 `status`의 것을 그대로 둔다.
  final bool fromServer;

  Iterable<MmCheckItem> get items => groups.expand((group) => group.items);
}

// --- ② 학생 ----------------------------------------------------------------------

/// 출시 상태.
enum MmRelease {
  released('출시', MmBadgeKind.ok),
  unreleased('미출시', MmBadgeKind.manual),
  unknown('—', MmBadgeKind.unknown);

  const MmRelease(this.label, this.kind);

  final String label;
  final MmBadgeKind kind;
}

/// Mock 미리보기 학생 목록 필터 칩(시안 순서 · Mock facet id = 이름). 실제 모드 칩은 서버 `filters`다.
enum MmStudentFilter {
  missing('누락 있음'),
  changed('변경됨'),
  added('신규'),
  krUnreleased('KR 미출시'),
  hasForms('폼 있음'),
  sharedAlias('같이 쓰는 별명');

  const MmStudentFilter(this.label);

  final String label;
}

/// 학생 이름 옆 꼬리표.
enum MmStudentTag {
  added('신규'),
  changed('변경');

  const MmStudentTag(this.label);

  final String label;
}

/// ② 학생 표 한 줄. 실제 모드는 기존 `metadata.debug.list`로 채우고(`mm_student_rows.dart`), 없는 칸은 null(= '—').
@immutable
class MmStudentSummary {
  const MmStudentSummary({
    required this.studentId,
    required this.name,
    required this.completeness,
    required this.status,
    this.tag,
    this.school,
    this.aliases,
    this.attack,
    this.defense,
    this.formCount,
    this.kr = MmRelease.unknown,
    this.jp = MmRelease.unknown,
    this.lastChange,
    this.portraitAsset,
    this.groupLabel,
    this.source,
    this.flags = const {},
    this.problems = const [],
    this.statusText,
    this.completenessText,
  });

  final String studentId;

  /// 이름(서버가 null이면 '—').
  final String name;
  final MmStudentTag? tag;
  final String? school;

  /// 별명(모르면 null — 실제 모드).
  final List<String>? aliases;
  final String? attack;
  final String? defense;
  final int? formCount;
  final MmRelease kr;
  final MmRelease jp;

  /// [mmCompletenessNames] 순서 6칸.
  final List<MmBadgeKind> completeness;

  /// 칸별 서버 문구(실제 모드). Mock은 null.
  final List<String>? completenessText;
  final String? lastChange;
  final MmBadgeKind status;

  /// 상태 글(실제 모드 = 서버 `status.text`). Mock은 null(상태 이름).
  final String? statusText;
  final String? portraitAsset;

  /// 폼 묶음 이름(예 "레이사 묶음").
  final String? groupLabel;

  /// 학생 메타데이터의 출처.
  final MmSource? source;

  /// Mock 필터 칩에 걸리는가(Mock 안에서만 쓴다 — 실제 모드 필터는 서버가 거른다).
  final Set<MmStudentFilter> flags;
  final List<MmStudentProblem> problems;
}

/// 학생 요약의 문제 한 줄과 가는 곳.
@immutable
class MmStudentProblem {
  const MmStudentProblem(this.kind, this.text, this.target);

  final MmBadgeKind kind;
  final String text;

  /// 버튼 글자 · 가는 곳(실제 모드에서 갈 곳을 모르면 null — 버튼 없음).
  final MmJump? target;
}

/// 학생 화면에서 가는 곳.
enum MmJump {
  detail('학생 상세'),
  aliases('별명 편집'),
  gifts('선물 리스트'),
  growth('성장 재화'),
  installLinks('④ 게임 폴더 연결'),
  recognition('⑤ 인식 템플릿'),
  items('③ 아이템 · 재화'),
  diff('⑥ 변경 검토');

  const MmJump(this.label);

  final String label;
}

/// 학생 목록 서버 범위(`server` 인자).
enum MmServerScope {
  all(MmReadServer.all, '전체'),
  kr(MmReadServer.kr, 'KR'),
  jp(MmReadServer.jp, 'JP');

  const MmServerScope(this.wire, this.label);

  final MmReadServer wire;
  final String label;
}

/// 학생 목록 조건(바뀌면 처음부터 읽는다).
@immutable
class MmStudentQuery {
  const MmStudentQuery({
    this.query = '',
    this.server = MmServerScope.all,
    this.filterIds = const [],
    this.categoryIds = const [],
  });

  final String query;
  final MmServerScope server;
  final List<String> filterIds;
  final List<String> categoryIds;

  @override
  bool operator ==(Object other) =>
      other is MmStudentQuery &&
      other.query == query &&
      other.server == server &&
      listEquals(other.filterIds, filterIds) &&
      listEquals(other.categoryIds, categoryIds);

  @override
  int get hashCode => Object.hash(
    query,
    server,
    Object.hashAll(filterIds),
    Object.hashAll(categoryIds),
  );
}

/// 학생 목록 한 페이지. [total] · facet 수는 서버 값(Mock은 예시 전체 수 — 지금 화면 그대로).
@immutable
class MmStudentPage {
  const MmStudentPage({
    required this.rows,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.categories,
  });

  final List<MmStudentSummary> rows;

  /// 다음 페이지(없으면 null).
  final String? nextCursor;
  final int total;
  final List<MmFacet> filters;
  final List<MmFacet> categories;
}

/// 상세 기본 정보 한 칸.
@immutable
class MmBasicField {
  const MmBasicField({
    required this.label,
    required this.source,
    this.value,
    this.badge,
    this.attributes,
    this.note,
    this.mono = false,
    this.origin = const [],
  });

  final String label;

  /// 값 글자(없고 [badge] · [attributes]도 없으면 '—').
  final String? value;

  /// 값을 배지로 그릴 때(출시 · 있음 등).
  final (MmBadgeKind, String)? badge;

  /// 속성 칩.
  final String? attributes;
  final String? note;
  final bool mono;
  final MmSource source;

  /// "이 값은 어디서 왔나" (i) 줄(저장소 kind · 버전 · 원본 위치 · 추출 시각 · 지난 배포와 비교).
  final List<String> origin;
}

/// 폼 묶음 구성원.
@immutable
class MmFormMember {
  const MmFormMember({
    required this.name,
    required this.label,
    required this.studentId,
    required this.kr,
    required this.status,
    this.attack,
    this.defense,
    this.tag,
    this.portraitAsset,
    this.statusText,
  });

  /// 이름(서버가 null이면 '—').
  final String name;

  /// 폼 이름(예 "기본", 모르면 '—').
  final String label;
  final String studentId;
  final String? attack;
  final String? defense;
  final MmRelease kr;
  final MmBadgeKind status;

  /// 상태 글(실제 모드 = 서버 `status.text`). Mock은 null(상태 이름).
  final String? statusText;
  final MmStudentTag? tag;
  final String? portraitAsset;
}

/// 폼끼리 공유하는 값 한 줄(인연 · 선물 선호 · 애장품 · 엘레프).
@immutable
class MmFormShare {
  const MmFormShare({
    required this.label,
    required this.shared,
    required this.source,
    this.note,
  });

  final String label;

  /// 공유하는가(모르면 null — "확인되지 않음").
  final bool? shared;
  final MmSource source;
  final String? note;
}

/// ② 상세 폼 묶음 · 공유(실제 모드 = `students.forms.get`).
@immutable
class MmStudentForms {
  const MmStudentForms({
    required this.groupId,
    required this.members,
    required this.shares,
  });

  final String? groupId;
  final List<MmFormMember> members;
  final List<MmFormShare> shares;
}

/// 상태 한 칸(색 종류, 글자). 실제 모드 = 서버 `status`의 kind · text 그대로(판정 이름으로 다시 만들지 않는다).
typedef MmStatus = (MmBadgeKind, String);

/// 판정 8종(Mock 예시) → 상태 칸(같은 색 · 글자).
MmStatus mmVerdictStatus(MmVerdict verdict) => (verdict.kind, verdict.label);

/// 자산 상태 타일 하나(초상 · 엘레프 · 전신 일러스트 · 학교 로고).
@immutable
class MmAssetTile {
  const MmAssetTile({
    required this.label,
    required this.status,
    required this.addressKey,
    this.note,
    this.previewAsset,
  });

  final String label;

  /// 판정(Mock = 판정 8종의 글자, 실제 모드 = 서버 status).
  final MmStatus status;

  /// 주소 키(고유 식별자). 모르면 null('—').
  final String? addressKey;
  final String? note;
  final String? previewAsset;
}

/// 자산 번들 표 한 줄.
@immutable
class MmAssetBundle {
  const MmAssetBundle({
    required this.label,
    required this.status,
    this.bundle,
    this.texture,
    this.note,
  });

  final String label;
  final String? bundle;
  final String? texture;
  final String? note;
  final MmStatus status;
}

/// 변경 기록 한 줄. 모르는 칸은 null('—').
@immutable
class MmHistoryRow {
  const MmHistoryRow({
    required this.at,
    required this.field,
    required this.before,
    required this.after,
    required this.source,
    required this.level,
    required this.state,
    this.kind = MmBadgeKind.ok,
  });

  final String? at;
  final String field;
  final String? before;
  final String? after;
  final MmSource source;

  /// L1 · L2 · L3(모르면 null).
  final String? level;

  /// 승인 · 승인 대기 · 막힘 등(실제 모드 = 서버 `status.text`).
  final String state;
  final MmBadgeKind kind;
}

/// ② 상세 중 `students.detail.get`이 주는 몫(MMB 실제 모드): 머리 보충 · 자산 타일 · 번들 · 변경 기록.
/// 기본 정보 · 폼은 A `students.basic.get` · `students.forms.get` 그대로(사용자 결정 2026-11-13 1).
@immutable
class MmStudentRecord {
  const MmStudentRecord({
    required this.headline,
    required this.assets,
    required this.bundles,
    required this.assetScope,
    required this.assetNote,
    required this.history,
  });

  final String? headline;
  final List<MmAssetTile> assets;
  final List<MmAssetBundle> bundles;
  final String? assetScope;
  final String? assetNote;
  final List<MmHistoryRow> history;
}

/// ② 학생 상세.
@immutable
class MmStudentDetail {
  const MmStudentDetail({
    required this.studentId,
    required this.basic,
    required this.members,
    required this.shares,
    required this.assets,
    required this.bundles,
    required this.history,
    this.groupId,
    this.headline,
    this.assetScope,
    this.assetNote,
    this.historyBase,
  });

  final String studentId;
  final String? groupId;

  /// 머리 카드 보충 한 줄.
  final String? headline;

  /// 변경 기록의 기준 배포(Mock 예시 "jp-1.72.1"). 모르면 null('—').
  final String? historyBase;
  final List<MmBasicField> basic;
  final List<MmFormMember> members;
  final List<MmFormShare> shares;
  final List<MmAssetTile> assets;
  final List<MmAssetBundle> bundles;

  /// 자산 점검 범위(예 "설치본 Steam · 읽기 전용 점검 11-03 21:10").
  final String? assetScope;
  final String? assetNote;
  final List<MmHistoryRow> history;
}

/// 학생 한 명의 별명(저장된 값).
@immutable
class MmStudentAliases {
  const MmStudentAliases({
    required this.studentId,
    required this.aliases,
    required this.storePath,
    required this.schema,
    this.revision,
    this.source,
    this.sharedWith,
  });

  final String studentId;
  final List<String> aliases;

  /// 저장 위치(예 `metadata/aliases/student-aliases.json`).
  final String storePath;
  final int schema;

  /// 별명 파일 revision(실제 모드).
  final int? revision;
  final MmSource? source;

  /// 같은 별명을 가진 학생(실제 모드 = 서버 `shared_with`, 정규화 비교는 서버 몫). Mock은 null(색인에서 찾는다).
  final List<MmAliasShare>? sharedWith;
}

/// 같은 별명을 가진 학생들(겹침은 허용 — 태그).
@immutable
class MmAliasShare {
  const MmAliasShare({
    required this.alias,
    required this.studentIds,
    required this.rule,
  });

  final String alias;
  final List<String> studentIds;

  /// 엑셀 맞추기 규칙 설명.
  final String rule;
}

/// 별명 전체 색인(같은 별명 · 학생 이름).
@immutable
class MmAliasIndex {
  const MmAliasIndex({
    required this.names,
    required this.aliases,
    required this.rules,
    this.blockedStandalone = const [],
    this.blockedVerified,
    this.sharedStudents,
  });

  /// 학생 id → 이름.
  final Map<String, String> names;

  /// 학생 id → 저장된 별명.
  final Map<String, List<String>> aliases;

  /// 별명 → 엑셀 맞추기 규칙(시안 예).
  final Map<String, String> rules;

  /// 단독 사용 제한어(실제 모드 = 서버 `blocked_standalone`).
  final List<String> blockedStandalone;

  /// 제한어 검토 끝남(실제 모드는 CM 검토 전 false). Mock은 null.
  final bool? blockedVerified;

  /// 다른 학생과 같은 별명을 가진 학생 id(실제 모드 = 서버 `by_alias`의 학생 둘 이상 줄). Mock은 null(색인에서 찾는다).
  final Set<String>? sharedStudents;

  /// 같은 별명을 가진 다른 학생 id(자기 제외).
  List<String> sharing(String alias, String exceptId) => [
    for (final entry in aliases.entries)
      if (entry.key != exceptId && entry.value.contains(alias)) entry.key,
  ];

  /// 이름이 정확히 [alias]인 학생 id.
  List<String> namedExactly(String alias) => [
    for (final entry in names.entries)
      if (entry.value == alias) entry.key,
  ];
}

/// 선물 하나. 모르는 값은 null(개인/공통 · 경험치 · 아이콘 · 좋아하는 학생).
@immutable
class MmGift {
  const MmGift({
    required this.itemId,
    required this.personal,
    required this.favor,
    required this.source,
    this.name,
    this.icon = MmFound.found,
    this.iconAsset,
    this.likedBy = const [],
    this.status,
    this.jpName,
    this.jpSource,
  });

  final String itemId;

  /// 한글명(없으면 id 그대로 보인다).
  final String? name;

  /// 아이콘: 있음 · 없음(알려진 누락) · 모름.
  final MmFound icon;
  final String? iconAsset;

  /// 개인 선물인가(아니면 공통). 모르면 null.
  final bool? personal;

  /// 친화도 경험치(화면은 "+60"). 모르면 null.
  final int? favor;
  final MmSource source;

  /// 이 선물을 좋아하는 학생 이름. 모르면 null(빈 목록 = 없음).
  final List<String>? likedBy;

  /// 상태(실제 모드 = 서버 status). null이면 Mock 규칙(이름 · 아이콘 없음 = 경고).
  final MmStatus? status;

  /// 원본 이름(JP) 칸(Mock 예시). 실제 모드는 근거가 없어 null('—').
  final String? jpName;
  final MmSource? jpSource;

  bool get iconMissing => icon == MmFound.missing;

  MmBadgeKind get state =>
      status?.$1 ??
      (name == null || iconMissing ? MmBadgeKind.warn : MmBadgeKind.ok);
}

/// 선물 4단(고정 순서 · 보통만 접힘).
enum MmGiftTierKind {
  favorite('최애', false),
  liked('좋아함', false),
  okay('괜찮음', false),
  normal('보통', true);

  const MmGiftTierKind(this.label, this.collapsed);

  final String label;
  final bool collapsed;
}

/// 선호 등급 묶음.
@immutable
class MmGiftTier {
  const MmGiftTier({required this.kind, required this.gifts});

  final MmGiftTierKind kind;
  final List<MmGift> gifts;

  String get label => kind.label;

  /// 처음에 접혀 있는가(보통만).
  bool get collapsed => kind.collapsed;

  /// 막대 색(0 최애 분홍 · 1 좋아함 하늘 · 2 괜찮음 초록 · 3 보통 회색).
  int get tone => kind.index;
}

/// ② 선물 리스트. [tiers]는 늘 4단(고정 순서), [unclassified]는 분류 근거가 없는 선물.
@immutable
class MmStudentGifts {
  const MmStudentGifts({
    required this.studentId,
    required this.tiers,
    required this.source,
    required this.calcVersion,
    this.unclassified = const [],
    this.sharedWith,
    this.groupId,
    this.groupSource,
    this.manualCount,
  });

  final String studentId;
  final List<MmGiftTier> tiers;
  final List<MmGift> unclassified;
  final MmSource source;

  /// 친화도 표 버전. 모르면 null('—').
  final String? calcVersion;

  /// 같은 선호 목록을 쓰는 다른 폼 · 학생. null = 모름, 빈 목록 = 없음.
  final List<String>? sharedWith;
  final String? groupId;

  /// 공유 기준의 출처(Mock 예시). 실제 모드는 근거가 없어 null('—').
  final MmSource? groupSource;

  /// 수동 값 수. 모르면 null('—').
  final int? manualCount;

  Iterable<MmGift> get gifts => [
    ...tiers.expand((tier) => tier.gifts),
    ...unclassified,
  ];
}

/// 성장 재화 표 한 열(재화).
@immutable
class MmGrowthColumn {
  const MmGrowthColumn(this.label, {this.itemId, this.iconMissing = false});

  /// 한글명(없으면 null — id로 보인다).
  final String? label;
  final String? itemId;
  final bool iconMissing;
}

/// 성장 표 칸 3상태.
sealed class MmGrowthCell {
  const MmGrowthCell();
}

/// 값(확인된 0은 "0").
final class MmGrowthAmount extends MmGrowthCell {
  const MmGrowthAmount(this.text);

  final String text;
}

/// 쓰지 않음.
final class MmGrowthNotUsed extends MmGrowthCell {
  const MmGrowthNotUsed();
}

/// 원천 빈칸('—' + 행 강조).
final class MmGrowthMissing extends MmGrowthCell {
  const MmGrowthMissing();
}

/// 성장 재화 표 한 줄.
@immutable
class MmGrowthRow {
  const MmGrowthRow({
    required this.stage,
    required this.credit,
    required this.cells,
  });

  final String stage;
  final MmGrowthCell credit;

  /// [MmGrowthTable.columns] 순서의 칸.
  final List<MmGrowthCell> cells;

  bool get hasBlank =>
      credit is MmGrowthMissing || cells.any((cell) => cell is MmGrowthMissing);
}

/// 성장 재화 표 하나.
@immutable
class MmGrowthTable {
  const MmGrowthTable({
    required this.title,
    required this.range,
    required this.columns,
    required this.rows,
    this.sum,
    this.note,
    this.source,
  });

  final String title;
  final String range;
  final List<MmGrowthColumn> columns;
  final List<MmGrowthRow> rows;

  /// 합계 줄(표가 준 값 그대로 — 화면이 더하지 않는다).
  final MmGrowthRow? sum;
  final String? note;

  /// 표의 출처(실제 모드 = 서버 `source`).
  final MmSource? source;
}

/// 성장 8종(분류는 이 종류로만 — 표시 글자 `segment`로 나누지 않는다). [chip]은 위 표 고르기 칸(EX와 일반 스킬은 같은 "스킬").
enum MmGrowthKind {
  level('레벨'),
  exSkill('스킬'),
  normalSkills('스킬'),
  equipment('장비'),
  weapon('전용무기'),
  potential('잠재'),
  star('성급'),
  bond('인연');

  const MmGrowthKind(this.chip);

  final String chip;

  /// 표 고르기 칸 7개(순서).
  static const chips = ['레벨', '스킬', '장비', '전용무기', '잠재', '성급', '인연'];
}

/// 성장 항목 하나(레벨 · 스킬 · 장비 · 전용무기 · 잠재 · 성급 · 인연).
@immutable
class MmGrowthCategory {
  const MmGrowthCategory({
    required this.kind,
    required this.label,
    required this.segment,
    required this.status,
    required this.note,
    required this.tables,
    this.statusText,
  });

  final MmGrowthKind kind;
  final String label;

  /// 표시용 글자(서버 `segment` 그대로 — 분류에 쓰지 않는다).
  final String segment;
  final MmBadgeKind status;

  /// 상태 글(실제 모드 = 서버 `status.text`). Mock은 null(상태 이름).
  final String? statusText;
  final String? note;
  final List<MmGrowthTable> tables;
}

/// 재화별 합계 한 줄.
@immutable
class MmGrowthTotal {
  const MmGrowthTotal({
    required this.itemId,
    required this.total,
    required this.source,
    required this.status,
    this.name,
    this.iconMissing = false,
    this.note,
    this.statusLabel,
  });

  final String? name;
  final String itemId;
  final bool iconMissing;

  /// 서버 합계(모르면 null — 화면이 더하지 않는다).
  final String? total;
  final String? note;
  final MmSource source;
  final MmBadgeKind status;
  final String? statusLabel;
}

/// ② 성장 재화.
@immutable
class MmStudentGrowth {
  const MmStudentGrowth({
    required this.studentId,
    required this.calcVersion,
    required this.categories,
    required this.totals,
    this.source,
  });

  final String studentId;

  /// 계산 데이터 버전. 모르면 null('—').
  final String? calcVersion;

  /// 표 전체 출처 칩(Mock 예시 `growth_cost`). 실제 모드는 표마다 출처가 있어 null.
  final MmSource? source;

  /// 성장 항목 요약(시안 8칸: 레벨 · EX · 일반/패시브/서브 · 장비 · 전용무기 · 잠재 · 성급 · 인연).
  final List<MmGrowthCategory> categories;
  final List<MmGrowthTotal> totals;
}

// --- MM2 공통 --------------------------------------------------------------------

/// 키 · 값 한 줄(상세 · 요약 타일). 값이 없으면 '—'.
@immutable
class MmFact {
  const MmFact(
    this.label, {
    this.value,
    this.note,
    this.mono = false,
    this.badge,
    this.source,
    this.diffFrom,
    this.diffTo,
  });

  final String label;
  final String? value;

  /// 값 뒤 회색 보충.
  final String? note;

  /// 값이 고유 식별자(고정폭)인가.
  final bool mono;
  final (MmBadgeKind, String)? badge;
  final MmSource? source;

  /// 값이 전 → 후면.
  final String? diffFrom;
  final String? diffTo;
}

/// 로그 한 줄(시각 · 꼬리표 · 글).
@immutable
class MmLogLine {
  const MmLogLine(this.at, this.text, {this.tag});

  /// 시각(모르면 null — '—').
  final String? at;
  final String text;

  /// 꼬리표(정상 · 경고 · 실패 색).
  final (MmBadgeKind, String)? tag;
}

// --- ③ 아이템 · 재화 ----------------------------------------------------------------

/// 아이템 분류(시안 순서).
enum MmItemCategory {
  equipment('장비'),
  material('강화석 · 무기 부품'),
  blueprint('설계도'),
  report('보고서'),
  note('기술 노트'),
  bd('전술 교육 BD'),
  ooparts('오파츠'),
  workbook('워크북'),
  gift('선물'),
  eleph('엘레프'),
  currency('재화');

  const MmItemCategory(this.label);

  final String label;
}

/// 한글명 상태.
enum MmNameState {
  korean('한글', MmBadgeKind.ok),
  english('영문', MmBadgeKind.warn),
  idOnly('id 그대로', MmBadgeKind.warn),
  unknown('확인되지 않음', MmBadgeKind.unknown);

  const MmNameState(this.label, this.kind);

  final String label;
  final MmBadgeKind kind;
}

/// 아이콘(화면 그림) 상태.
enum MmIconState {
  present('있음', MmBadgeKind.ok),
  missing('없음', MmBadgeKind.warn),
  installMissing('그림 없음 (설치본)', MmBadgeKind.blocked),
  unknown('확인되지 않음', MmBadgeKind.unknown);

  const MmIconState(this.label, this.kind);

  final String label;
  final MmBadgeKind kind;
}

/// 인벤토리 스캔 인식.
enum MmScanState {
  /// 템플릿 구성 · 검증됨(OCR 성공이 아니다 — CF 11-04 21:57 조건 3).
  recognized('인식 템플릿 있음', MmBadgeKind.ok),
  noTemplate('템플릿 없음', MmBadgeKind.warn),
  notScanned('스캔 대상 아님', MmBadgeKind.unknown),
  unknown('확인되지 않음', MmBadgeKind.unknown);

  const MmScanState(this.label, this.kind);

  final String label;
  final MmBadgeKind kind;
}

/// ③ 카탈로그 한 줄.
@immutable
class MmItemRow {
  const MmItemRow({
    required this.itemId,
    required this.category,
    required this.nameState,
    required this.iconState,
    required this.scan,
    required this.source,
    this.name,
    this.usedBy,
    this.isNew = false,
    this.manual = false,
    this.categoryNote,
    this.usage,
    this.addressKey,
    this.jpName,
    this.krNote,
    this.lineLabel,
    this.line = const [],
    this.previews = const [],
    this.iconAsset,
  });

  final String itemId;
  final MmItemCategory category;

  /// 보이는 이름(한글 · 영문). null이면 Mock은 id가 보이고, 실제 모드는 이름 칸이 '—'(id를 이름처럼 복제하지 않는다).
  final String? name;
  final MmNameState nameState;
  final MmIconState iconState;
  final MmScanState scan;
  final MmSource source;

  /// 쓰는 학생 수(모르면 null).
  final int? usedBy;
  final bool isNew;

  /// 값 중 수동으로 넣은 것이 있는가.
  final bool manual;

  /// 상세 분류 글자(예 "무기 부품 · 강화 재료").
  final String? categoryNote;

  /// 쓰는 곳(예 "전용무기 강화 · 학생 120").
  final String? usage;
  final String? addressKey;

  /// 원본 이름(JP) 상태 글자.
  final String? jpName;

  /// KR 이름 보충.
  final String? krNote;

  /// 같은 줄 안 표시(예 "T1").
  final String? lineLabel;

  /// 같은 줄 아이템 id(자기 포함, 순서대로).
  final List<String> line;

  /// 미리보기 · 쓰이는 화면(보이는 글자, 화면).
  final List<(String, String)> previews;

  /// 아이템 그림의 상대 경로(그림 키, MMP2 ④). 실제 모드는 `icon.relative_path` 그대로, 모르면 null(자리 표시자).
  final String? iconAsset;
}

/// ③ 아이템 목록 조건(바뀌면 처음부터 읽는다). 분류는 하나만(0 또는 1개).
@immutable
class MmItemQuery {
  const MmItemQuery({
    this.query = '',
    this.filterIds = const [],
    this.categoryId,
  });

  final String query;
  final List<String> filterIds;
  final String? categoryId;

  List<String> get categoryIds => [?categoryId];

  @override
  bool operator ==(Object other) =>
      other is MmItemQuery &&
      other.query == query &&
      listEquals(other.filterIds, filterIds) &&
      other.categoryId == categoryId;

  @override
  int get hashCode => Object.hash(query, Object.hashAll(filterIds), categoryId);
}

/// ③ "상태별" 한 줄(Mock = 예시 상태 수, 실제 모드 = 서버 `filters` 그대로 — 배지 없음).
@immutable
class MmItemStateCount {
  const MmItemStateCount(this.label, this.count, {this.kind});

  final String label;
  final int? count;
  final MmBadgeKind? kind;
}

/// ③ 아이템 목록 한 페이지. [total] · facet 수는 서버 값(Mock은 예시 전체 수 — 지금 화면 그대로).
@immutable
class MmItemPage {
  const MmItemPage({
    required this.rows,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.categories,
    required this.newCount,
    required this.states,
    this.source,
  });

  final List<MmItemRow> rows;
  final String? nextCursor;
  final int total;
  final List<MmFacet> filters;
  final List<MmFacet> categories;

  /// 신규 수(모르면 null).
  final int? newCount;
  final List<MmItemStateCount> states;

  /// 카탈로그 전체 출처(Mock). 실제 모드는 행마다 출처가 있어 null.
  final MmSource? source;
}

// --- ④ 게임 폴더 연결 ---------------------------------------------------------------

/// 게임 설치 폴더 하나(읽기 전용 설정값).
@immutable
class MmInstallFolder {
  const MmInstallFolder({
    required this.label,
    required this.found,
    this.path,
    this.note,
  });

  /// 예 "Steam (KR) 설치".
  final String label;
  final String? path;
  final MmFound found;

  /// 예 "첫 실행 추출 기준".
  final String? note;
}

/// 점검 진행.
@immutable
class MmLinkRun {
  const MmLinkRun({
    required this.kind,
    required this.label,
    required this.text,
    required this.progress,
    this.failed = 0,
    this.counts = const [],
  });

  /// 진행 상태 배지(완료 · 점검 중 · 일부 실패 · 시작할 수 없음).
  final MmBadgeKind kind;
  final String label;
  final String text;

  /// 0 ~ 1. null = 실행 안 함(막대를 0으로 그리지 않는다).
  final double? progress;

  /// 실패 몫(빨강, 0 ~ 1). 모르면 null.
  final double? failed;
  final List<(MmBadgeKind, String)> counts;
}

/// ④ 결과 표 한 줄(플래너 그림 ↔ 주소 키 ↔ 번들 ↔ 텍스처 · 판정).
@immutable
class MmLinkRow {
  const MmLinkRow({
    required this.id,
    required this.label,
    required this.plannerPath,
    required this.status,
    this.meaning,
    this.addressKey,
    this.addressNote,
    this.bundle,
    this.bundleNote,
    this.texture,
    this.detailNote,
    this.facts = const [],
    this.explanation,
  });

  /// 행 key(실제 모드 = wire `id`, Mock = 플래너 경로).
  final String id;

  /// 예 "엘레프 · 레이사(매지컬)".
  final String label;

  /// 모르면 null('—').
  final String? plannerPath;

  /// 판정(Mock = 판정 8종의 글자, 실제 모드 = 서버 status 그대로).
  final MmStatus status;

  /// 판정 뜻 한 줄(Mock 판정 8종). 실제 모드는 null.
  final String? meaning;
  final String? addressKey;

  /// 주소 키 대신 보이는 회색 글(예 "— (Spine 묶음)").
  final String? addressNote;
  final String? bundle;
  final String? bundleNote;
  final String? texture;

  /// 상세 머리 보충(예 "KR에 없음 · JP 보충 팩에 없음").
  final String? detailNote;
  final List<MmFact> facts;
  final String? explanation;
}

/// "설치 폴더 못 찾음" 상태.
@immutable
class MmFolderSearch {
  const MmFolderSearch({
    required this.headline,
    required this.searched,
    required this.effects,
    this.note,
  });

  final String headline;
  final String? note;

  /// 찾아본 곳(위치 · 결과 배지).
  final List<MmFact> searched;

  /// 다른 탭에 주는 영향.
  final List<MmFact> effects;
}

/// 실패 · 건너뜀 한 줄.
@immutable
class MmLinkFailure {
  const MmLinkFailure({
    required this.kind,
    required this.label,
    required this.bundle,
    required this.reason,
    this.retry = false,
  });

  final MmBadgeKind kind;
  final String label;

  /// 모르면 null('—').
  final String? bundle;
  final String reason;
  final bool retry;
}

/// "점검 중 일부 실패" 상태.
@immutable
class MmLinkFailures {
  const MmLinkFailures({
    required this.headline,
    required this.note,
    required this.failures,
    required this.log,
  });

  final String headline;
  final String note;
  final List<MmLinkFailure> failures;
  final List<MmLogLine> log;
}

/// 서버 목록 조건(④ · ⑥ — 바뀌면 처음부터 읽는다). 필터는 여러 개(AND), 분류는 0 또는 1개.
@immutable
class MmListQuery {
  const MmListQuery({
    this.query = '',
    this.filterIds = const [],
    this.categoryIds = const [],
  });

  final String query;
  final List<String> filterIds;
  final List<String> categoryIds;

  @override
  bool operator ==(Object other) =>
      other is MmListQuery &&
      other.query == query &&
      listEquals(other.filterIds, filterIds) &&
      listEquals(other.categoryIds, categoryIds);

  @override
  int get hashCode => Object.hash(
    query,
    Object.hashAll(filterIds),
    Object.hashAll(categoryIds),
  );
}

/// ④ 게임 폴더 연결 점검 한 페이지(MMB `installations.links.get`). [rows] · [nextCursor] · [total] · facet은 서버 목록이다.
@immutable
class MmInstallLinks {
  const MmInstallLinks({
    required this.folders,
    required this.run,
    required this.scope,
    required this.rows,
    required this.impact,
    this.nextCursor,
    this.total,
    this.filters = const [],
    this.categories = const [],
    this.impactNote,
    this.impactFacts = const [],
    this.supplementTitle,
    this.supplement = const [],
    this.folderSearch,
    this.failures,
  });

  final List<MmInstallFolder> folders;
  final MmLinkRun run;

  /// 결과 범위(예 "Steam 설치본 · 카탈로그 r418"). 모르면 null.
  final String? scope;
  final List<MmLinkRow> rows;

  /// 다음 페이지(없으면 null).
  final String? nextCursor;

  /// 서버 전체 수(모르면 null — 배열 크기로 세지 않는다).
  final int? total;
  final List<MmFacet> filters;
  final List<MmFacet> categories;

  /// 첫 실행 추출 목록에 주는 영향 요약 줄.
  final (MmBadgeKind, String) impact;
  final String? impactNote;
  final List<MmFact> impactFacts;
  final String? supplementTitle;
  final List<MmFact> supplement;

  /// 설치 폴더를 못 찾았을 때만.
  final MmFolderSearch? folderSearch;

  /// 점검 중 일부 실패일 때만.
  final MmLinkFailures? failures;
}

// --- ⑤ 인식 템플릿 ----------------------------------------------------------------

/// 분류별 커버리지 한 줄. 모르는 수는 null('—' — 0으로 그리지 않는다).
@immutable
class MmCoverageCategory {
  const MmCoverageCategory({
    required this.label,
    required this.usage,
    required this.kind,
    required this.percent,
    required this.found,
    required this.total,
    required this.byResolution,
    this.statusText,
  });

  final String label;

  /// 쓰는 곳(예 "학생 탭 · 스캔 결과 검토").
  final String usage;
  final MmBadgeKind kind;

  /// 상태 글(실제 모드 = 서버 `status.text`).
  final String? statusText;

  /// 0 ~ 100(백엔드 값 — 화면이 나누지 않는다).
  final double? percent;
  final int? found;
  final int? total;

  /// 해상도 ID → %(배열 위치가 아니라 ID로 잇는다 — 없거나 모르면 '—').
  final Map<String, double?> byResolution;
}

/// 빠진 템플릿 상세(오른쪽).
@immutable
class MmTemplateDetail {
  const MmTemplateDetail({
    required this.title,
    required this.uiAsset,
    required this.uiAssetKey,
    required this.resolutions,
    required this.paths,
    required this.method,
    required this.scanEffect,
    this.uiAssetPreview,
  });

  final String title;
  final MmStatus uiAsset;
  final String? uiAssetKey;
  final String? uiAssetPreview;

  /// 해상도별 템플릿(해상도 표시 이름, 배지).
  final List<(String, MmBadgeKind, String)> resolutions;
  final List<MmFact> paths;
  final String? method;
  final String? scanEffect;
}

/// 빠진 템플릿 표 한 줄. 판정 · 체크(새 항목 · 빠짐 · 다시 만들기)를 모르면 null.
@immutable
class MmTemplateGap {
  const MmTemplateGap({
    required this.id,
    required this.category,
    required this.target,
    required this.template,
    required this.templateCount,
    required this.uiAsset,
    required this.method,
    required this.status,
    this.statusLabel,
    this.isNew = false,
    this.missing = true,
    this.rebuild = false,
    this.mono = false,
    this.portraitAsset,
    this.detail,
  });

  final String id;
  final String category;
  final String target;
  final MmStatus template;

  /// 예 "0 / 3". 모르면 null.
  final String? templateCount;
  final MmStatus uiAsset;
  final String? method;
  final MmBadgeKind status;
  final String? statusLabel;
  final bool? isNew;

  /// 템플릿이 빠졌는가(아니면 화면 그림만 없음 · 다시 만들기 권장).
  final bool? missing;
  final bool? rebuild;

  /// 대상이 id(고정폭)인가.
  final bool mono;
  final String? portraitAsset;
  final MmTemplateDetail? detail;
}

/// 만든 기록 한 줄.
@immutable
class MmTemplateRun {
  const MmTemplateRun({
    required this.at,
    required this.category,
    required this.count,
    required this.resolutions,
    required this.method,
    required this.check,
  });

  final String? at;
  final String category;
  final String? count;
  final String resolutions;
  final String? method;
  final MmStatus check;
}

/// 템플릿 만든 조건(recipe). 값은 서버 그대로(분홍 C 배경 등 보정 0). 모르면 null('—').
@immutable
class MmTemplateRecipe {
  const MmTemplateRecipe({
    required this.generatorId,
    required this.status,
    this.generatorSha256,
    this.specSha256,
    this.inputFingerprint,
    this.backgroundKey,
    this.iconKey,
    this.iconScale,
    this.offsetUnits,
    this.alpha,
    this.cropPx,
    this.normalization,
  });

  final String generatorId;
  final String? generatorSha256;
  final String? specSha256;
  final String? inputFingerprint;
  final String? backgroundKey;
  final String? iconKey;
  final double? iconScale;
  final (double, double)? offsetUnits;
  final double? alpha;

  /// (left, top, right, bottom).
  final (int, int, int, int)? cropPx;

  /// (너비, 높이).
  final (int, int)? normalization;
  final MmStatus status;
}

/// 템플릿 목록 한 줄(MMB `templates`). 역할은 인식 · 런타임 고정.
@immutable
class MmTemplateRow {
  const MmTemplateRow({
    required this.id,
    required this.identity,
    required this.categoryId,
    required this.representation,
    required this.resolutionId,
    required this.status,
    required this.source,
    this.label,
    this.dimensions,
    this.pixelSha256,
    this.versionId,
    this.recipe,
  });

  final String id;
  final String identity;
  final String? label;
  final String categoryId;

  /// 표현(정규화 격자 · 상세 · 등록 템플릿).
  final String representation;
  final String resolutionId;

  /// (너비, 높이). 모르면 null.
  final (int, int)? dimensions;

  /// 목록 행은 생성 전이라 보통 null('—').
  final String? pixelSha256;
  final MmStatus status;
  final MmSource source;

  /// 출처 `source.version_id`(생성기 버전 · 파생 묶음 revision). 모르면 null.
  final String? versionId;
  final MmTemplateRecipe? recipe;
}

/// 메모리 PNG(base64). 화면이 그리기 전에 SHA · 크기 · 한도를 다시 대조한다.
@immutable
class MmTemplatePng {
  const MmTemplatePng({
    required this.data,
    required this.sha256,
    required this.pixelSha256,
    required this.width,
    required this.height,
  });

  final String data;
  final String sha256;
  final String pixelSha256;
  final int width;
  final int height;
}

/// 고른 템플릿 미리보기(목록 availability와 따로 — 실패는 이 칸에만 보인다).
@immutable
class MmTemplatePreview {
  const MmTemplatePreview({
    required this.templateId,
    required this.snapshotId,
    required this.image,
    required this.status,
    this.reasons = const [],
  });

  final String templateId;
  final String snapshotId;
  final MmTemplatePng? image;
  final MmStatus status;
  final List<MmUnavailableReason> reasons;
}

/// ⑤ 템플릿 목록 조건(바뀌면 처음부터 읽는다). 해상도는 ID로 보낸다.
@immutable
class MmRecognitionQuery {
  const MmRecognitionQuery({
    required this.resolutionId,
    this.query = '',
    this.filterIds = const [],
    this.categoryIds = const [],
  });

  final String resolutionId;
  final String query;
  final List<String> filterIds;
  final List<String> categoryIds;

  @override
  bool operator ==(Object other) =>
      other is MmRecognitionQuery &&
      other.resolutionId == resolutionId &&
      other.query == query &&
      listEquals(other.filterIds, filterIds) &&
      listEquals(other.categoryIds, categoryIds);

  @override
  int get hashCode => Object.hash(
    resolutionId,
    query,
    Object.hashAll(filterIds),
    Object.hashAll(categoryIds),
  );
}

/// 해상도 3종 ID(요청 기본은 1920 × 1080).
const mmResolutionIds = ['1280x720', '1920x1080', '2560x1440'];

/// ⑤ 인식 템플릿 한 페이지(MMB `recognition.get`). 커버리지 · 빠진 것 · 기록은 한도 안 요약(검색 · 필터와 무관)이고,
/// [templates] · [nextCursor] · [total] · facet만 서버 목록이다.
@immutable
class MmRecognition {
  const MmRecognition({
    required this.resolutions,
    required this.categories,
    required this.gaps,
    required this.runs,
    required this.bundleVersion,
    this.templates = const [],
    this.nextCursor,
    this.total,
    this.filters = const [],
    this.templateCategories = const [],
    this.preview,
    this.snapshotId,
    this.truncatedGaps = false,
    this.truncatedCategories = false,
    this.truncatedRuns = false,
  });

  /// 해상도(ID, 표시 이름 — 예 ("1280x720", "1280 × 720")).
  final List<(String, String)> resolutions;
  final List<MmCoverageCategory> categories;
  final List<MmTemplateGap> gaps;
  final List<MmTemplateRun> runs;

  /// 템플릿 묶음 버전(예 "tpl-2026.11.03"). 모르면 null.
  final String? bundleVersion;
  final List<MmTemplateRow> templates;
  final String? nextCursor;
  final int? total;
  final List<MmFacet> filters;
  final List<MmFacet> templateCategories;
  final MmTemplatePreview? preview;

  /// 이 Page의 snapshot(미리보기 요청에 쓴다). 모르면 null.
  final String? snapshotId;

  /// 요약이 한도 때문에 일부만 왔는가(그러면 배열 크기를 전체 수로 보이지 않는다).
  final bool truncatedGaps;
  final bool truncatedCategories;
  final bool truncatedRuns;

  bool get truncated => truncatedGaps || truncatedCategories || truncatedRuns;

  /// 해상도 ID의 표시 이름(없으면 ID 그대로).
  String resolutionLabel(String id) {
    for (final (resolution, label) in resolutions) {
      if (resolution == id) return label;
    }
    return id;
  }
}

// --- ⑤ 생성 검수(초안) — MTW ------------------------------------------------------

/// 생성 검수 목록 조건(바뀌면 처음부터 읽는다). [targetIds]는 생성 검수 계약의 비교 위치 32종만(`target.other`는 화면이 뺀다).
@immutable
class MmGenerationQuery {
  const MmGenerationQuery({
    this.query = '',
    this.filterIds = const [],
    this.targetIds = const [],
  });

  final String query;

  /// 행 상태 facet id(서버 `filters` id 그대로).
  final List<String> filterIds;
  final List<String> targetIds;

  @override
  bool operator ==(Object other) =>
      other is MmGenerationQuery &&
      other.query == query &&
      listEquals(other.filterIds, filterIds) &&
      listEquals(other.targetIds, targetIds);

  @override
  int get hashCode =>
      Object.hash(query, Object.hashAll(filterIds), Object.hashAll(targetIds));
}

/// 경로 핀(root · 상대 경로 · SHA-256 — 화면은 SHA 앞 12자만 보인다).
@immutable
class MmGenerationPin {
  const MmGenerationPin({
    required this.root,
    required this.path,
    required this.sha256,
  });

  final String root;
  final String path;
  final String sha256;
}

/// 생성 정의(recipe): 종류 · 키 · 값(받은 그대로) · 경로 핀. 화면은 해석 · 실행하지 않는다.
@immutable
class MmGenerationRecipe {
  const MmGenerationRecipe({
    required this.kind,
    required this.entries,
    required this.pins,
  });

  final MmReadGenerationRecipeKind kind;
  final List<(String, String)> entries;
  final List<(String, MmGenerationPin)> pins;
}

/// 생성 검수 목록 한 행. 상태(생성 출처)와 [parity](실행 그림과 같은가)는 따로다.
@immutable
class MmGenerationRow {
  const MmGenerationRow({
    required this.id,
    required this.target,
    required this.label,
    required this.state,
    required this.parity,
    required this.basis,
    required this.recipe,
    required this.status,
    this.dimensions,
    this.pngSha256,
    this.pixelSha256,
  });

  final String id;

  /// 비교 위치(`target.*`).
  final String target;
  final String label;
  final MmReadGenerationState state;
  final MmReadGenerationParity parity;
  final MmReadGenerationBasis basis;
  final MmGenerationRecipe recipe;

  /// (너비, 높이). 모르면 null.
  final (int, int)? dimensions;

  /// 생성 전이면 null('—').
  final String? pngSha256;
  final String? pixelSha256;
  final MmStatus status;
}

/// 비교 위치 하나의 커버리지(검색 · 필터 · 페이지와 무관한 고정 요약).
@immutable
class MmGenerationCoverage {
  const MmGenerationCoverage({
    required this.target,
    required this.label,
    required this.state,
    required this.reason,
    required this.counts,
  });

  final String target;
  final String label;
  final MmReadGenerationCoverageState state;
  final MmReadGenerationCoverageReason reason;

  /// 행 상태 → 수(화면은 [MmReadGenerationState.values] 순서로 보인다 — 상태가 늘어도 그대로).
  final Map<MmReadGenerationState, int> counts;
}

/// 고른 생성 정의 미리보기(목록 availability와 따로 — 실패는 미리보기 칸에만 보인다).
@immutable
class MmGenerationPreview {
  const MmGenerationPreview({
    required this.templateId,
    required this.snapshotId,
    required this.image,
    required this.status,
    this.reasons = const [],
  });

  final String templateId;
  final String snapshotId;
  final MmTemplatePng? image;
  final MmStatus status;
  final List<MmReadGenerationPreviewReason> reasons;
}

/// ⑤ 생성 검수 한 페이지(MTW `generation.get`). [rows] · [nextCursor] · [total] · facet만 서버 목록이고, [coverage]는 고정 요약이다.
@immutable
class MmGeneration {
  const MmGeneration({
    required this.snapshotId,
    required this.rows,
    required this.total,
    required this.nextCursor,
    required this.filters,
    required this.targets,
    required this.coverage,
    this.preview,
  });

  /// 이 Page의 snapshot(미리보기 · 더 보기 요청에 쓴다).
  final String snapshotId;
  final List<MmGenerationRow> rows;
  final int total;
  final String? nextCursor;

  /// 행 상태 facet(서버 `filters` 그대로).
  final List<MmFacet> filters;

  /// 비교 위치 facet(서버 `categories` 그대로).
  final List<MmFacet> targets;
  final List<MmGenerationCoverage> coverage;
  final MmGenerationPreview? preview;

  /// 비교 위치 표시 이름(facet → 커버리지 → id 그대로).
  String targetLabel(String id) {
    for (final facet in targets) {
      if (facet.id == id) return facet.label;
    }
    for (final item in coverage) {
      if (item.target == id) return item.label;
    }
    return id;
  }
}

// --- ⑥ 변경 검토 -------------------------------------------------------------------

/// 변경 등급.
enum MmChangeLevel {
  l1('L1', '값만 바뀜'),
  l2('L2', '새 항목 · 이름'),
  l3('L3', '구조 · 연결 · 삭제');

  const MmChangeLevel(this.label, this.meaning);

  final String label;
  final String meaning;
}

/// 승인 상태(unknown = 기록 없음).
enum MmChangeState {
  pending('승인 대기', MmBadgeKind.warn),
  approved('승인', MmBadgeKind.ok),
  held('보류', MmBadgeKind.unknown),
  unknown('확인되지 않음', MmBadgeKind.unknown);

  const MmChangeState(this.label, this.kind);

  final String label;
  final MmBadgeKind kind;
}

/// 변경 분류(필터 칩). `item`은 서버 ⑥ 아이템 후보 투영(read-b revision 3)에서만 온다.
enum MmChangeKind {
  student('학생'),
  stat('스탯'),
  gift('선물'),
  currency('재화'),
  name('이름'),
  item('아이템');

  const MmChangeKind(this.label);

  final String label;

  /// Mock 자료가 쓰는 분류 5종(Mock 부제 · 필터 칩 — 아이템 후보 투영은 Mock에 없다).
  static const mock = [student, stat, gift, currency, name];
}

/// 변경 한 줄.
@immutable
class MmChange {
  const MmChange({
    required this.id,
    required this.level,
    required this.state,
    required this.kind,
    required this.target,
    required this.field,
    required this.source,
    this.before,
    this.after,
    this.deleted = false,
    this.targetMono = false,
    this.subject,
    this.reason,
    this.noteLine,
    this.portraitAsset,
    this.iconMissing = false,
    this.facts = const [],
    this.related = const [],
    this.status,
  });

  final String id;

  /// 등급(모르면 null — '—').
  final MmChangeLevel? level;
  final MmChangeState state;

  /// 상태 칸(실제 모드 = 서버 status 그대로). null이면 [state]의 이름 · 색(Mock).
  final MmStatus? status;
  final MmChangeKind kind;

  /// 대상(학생 이름 · item id).
  final String target;
  final bool targetMono;

  /// 대상 뒤 회색 보충(예 "공통 선물에서 삭제").
  final String? subject;
  final String field;
  final String? before;
  final String? after;

  /// 뒤 값이 삭제인가.
  final bool deleted;

  /// 승인 · 보류 사유(일괄 승인이면 "일괄").
  final String? reason;
  final MmSource source;

  /// 변경 기록(릴리스 노트) 초안에 들어갈 줄.
  final String? noteLine;
  final String? portraitAsset;
  final bool iconMissing;

  /// 상세(전 · 후 · 함께 바뀌는 것 · 영향).
  final List<MmFact> facts;

  /// 같은 대상의 다른 변경.
  final List<MmFact> related;
}

/// 기준 배포.
@immutable
class MmReleaseBase {
  const MmReleaseBase(this.id, this.label);

  final String id;

  /// 예 "v7.0.3 · jp-1.72.1 (11-01)".
  final String label;
}

/// ⑥ 변경 조건(바뀌면 처음부터 읽는다). [baseId] null = 서버 기본 기준.
@immutable
class MmDiffQuery {
  const MmDiffQuery({
    this.query = '',
    this.filterIds = const [],
    this.categoryIds = const [],
    this.baseId,
  });

  final String query;
  final List<String> filterIds;
  final List<String> categoryIds;
  final String? baseId;

  @override
  bool operator ==(Object other) =>
      other is MmDiffQuery &&
      other.query == query &&
      listEquals(other.filterIds, filterIds) &&
      listEquals(other.categoryIds, categoryIds) &&
      other.baseId == baseId;

  @override
  int get hashCode => Object.hash(
    query,
    Object.hashAll(filterIds),
    Object.hashAll(categoryIds),
    baseId,
  );
}

/// ⑥ 변경 검토 한 페이지(MMB `changes.get`). 기준이 없으면 [bases] 빈 목록 · [baseId] null · [total] null.
@immutable
class MmDiffReview {
  const MmDiffReview({
    required this.bases,
    required this.baseId,
    required this.changes,
    this.nextCursor,
    this.total,
    this.filters = const [],
    this.categories = const [],
  });

  final List<MmReleaseBase> bases;
  final String? baseId;
  final List<MmChange> changes;
  final String? nextCursor;
  final int? total;
  final List<MmFacet> filters;
  final List<MmFacet> categories;
}

// --- ⑦ 출처(기존 메서드에 없는 것) -------------------------------------------------------

/// 자료 종류 한 줄.
@immutable
class MmKindRow {
  const MmKindRow({
    required this.kind,
    required this.locked,
    required this.latest,
    required this.items,
    required this.state,
  });

  final String kind;
  final String locked;
  final String latest;
  final String items;
  final (MmBadgeKind, String) state;
}

/// ⑦ 출처 요약(저장소 최신과 차이 · 키 상태 · 자료 종류 · 검증 결과 · 생성 파일 일치).
@immutable
class MmSourcesOverview {
  const MmSourcesOverview({
    required this.storeRoot,
    required this.lockVersion,
    required this.latestVersion,
    required this.keyPresent,
    required this.kinds,
    required this.checkedVersion,
    required this.checks,
    required this.generated,
    this.behind,
  });

  /// 저장소 위치(Mock = 일반 예시 경로, 실제 모드 = 가린 표시 · 모르면 null).
  final String? storeRoot;
  final String? lockVersion;
  final String? latestVersion;

  /// 고정 버전이 최신보다 뒤인가(예 "1단계 뒤").
  final (MmBadgeKind, String)? behind;

  /// 복호화 키가 있는가 — **값은 받지 않는다**. 모르면 null.
  final bool? keyPresent;
  final List<MmKindRow> kinds;

  /// 검증한 버전 · snapshot(모르면 null).
  final String? checkedVersion;
  final List<MmFact> checks;
  final List<MmFact> generated;
}

// --- ⑧ 업데이트 -------------------------------------------------------------------

/// 단계 상태(unknown = 실행 기록 없음).
enum MmStepState {
  done('완료', MmBadgeKind.ok),
  current('할 차례', MmBadgeKind.warn),
  locked('잠김', MmBadgeKind.unknown),
  failed('실패', MmBadgeKind.blocked),
  unknown('확인되지 않음', MmBadgeKind.unknown);

  const MmStepState(this.label, this.kind);

  final String label;
  final MmBadgeKind kind;
}

/// 업데이트 단계 하나(고정 순서).
@immutable
class MmUpdateStep {
  const MmUpdateStep({
    required this.number,
    required this.title,
    required this.state,
    this.when,
    this.output,
    this.hash,
    this.log = const [],
    this.facts = const [],
    this.status,
    this.executable = true,
  });

  /// 1 ~ 99(서버 계획 그대로 — 단계 수를 고정하지 않는다).
  final int number;
  final String title;
  final MmStepState state;

  /// 상태 칸(실제 모드 = 서버 status 그대로). null이면 [state]의 이름 · 색(Mock).
  final MmStatus? status;

  /// 실행할 수 있는 단계인가(실제 모드는 늘 false — 계약 `executable: false`).
  final bool executable;

  /// 시각 · 보충 글(예 "JP 1.74.0 · 11-03 18:55").
  final String? when;

  /// 결과 한 줄.
  final String? output;

  /// 산출물 해시(줄임 글자).
  final String? hash;
  final List<MmLogLine> log;

  /// 이 단계 상세(미리보기 · 함께 바뀌는 것 · 되돌리기).
  final List<MmFact> facts;
}

/// 지난 업데이트 한 줄.
@immutable
class MmUpdateRun {
  const MmUpdateRun({
    required this.version,
    required this.game,
    required this.period,
    required this.steps,
    required this.release,
  });

  final String? version;
  final String? game;
  final String? period;
  final String? steps;
  final (MmBadgeKind, String) release;
}

/// ⑧ 업데이트 체크리스트.
@immutable
class MmUpdatePlan {
  const MmUpdatePlan({
    required this.title,
    required this.steps,
    required this.history,
  });

  /// 예 "게임 패치 뒤 · JP 1.73.0 → 1.74.0".
  final String title;
  final List<MmUpdateStep> steps;
  final List<MmUpdateRun> history;
}

// --- ⑨ 배포 -----------------------------------------------------------------------

/// 동봉물 확인 한 줄.
@immutable
class MmBundleCheck {
  const MmBundleCheck({
    required this.id,
    required this.label,
    required this.state,
    required this.checked,
  });

  final String id;
  final String label;
  final (MmBadgeKind, String) state;

  /// 확인했는가. null = 모름(false = 확인된 미체크와 구분).
  final bool? checked;
}

/// 만든 산출물 한 줄(이름 · 크기 · 해시). 모르면 null('—').
@immutable
class MmArtifact {
  const MmArtifact({
    required this.label,
    required this.name,
    required this.size,
    required this.hash,
    required this.state,
  });

  final String label;
  final String? name;
  final String? size;
  final String? hash;
  final (MmBadgeKind, String) state;
}

/// 배포 기록 한 줄.
@immutable
class MmReleaseRecord {
  const MmReleaseRecord({
    required this.version,
    required this.data,
    required this.at,
    required this.check,
    required this.acknowledged,
  });

  final String? version;
  final String? data;
  final String? at;
  final (MmBadgeKind, String) check;
  final String? acknowledged;
}

/// ⑨ 배포.
@immutable
class MmReleasePlan {
  const MmReleasePlan({
    required this.version,
    required this.dataVersion,
    required this.snapshot,
    required this.firstRun,
    required this.history,
    required this.bundles,
    required this.noteTitle,
    required this.noteLines,
    required this.planned,
    this.noteAcknowledged = const [],
    this.artifacts,
    this.builtAt,
  });

  /// 앱 버전(예 "v7.0.4"). 모르면 null.
  final String? version;
  final String? dataVersion;
  final List<MmFact> snapshot;
  final List<MmFact> firstRun;
  final List<MmReleaseRecord> history;
  final List<MmBundleCheck> bundles;

  /// 릴리스 노트 초안 머리 · 줄(⑥에서 승인된 변경).
  final String? noteTitle;
  final List<String> noteLines;

  /// 확인한 경고 줄(① 확인함 사유).
  final List<String> noteAcknowledged;

  /// 만들 산출물 이름 · 자리(만들기 전). 크기 · 해시는 '—'.
  final List<MmArtifact> planned;

  /// 만든 뒤 산출물(만들기 전이면 null).
  final List<MmArtifact>? artifacts;
  final String? builtAt;
}

// --- 읽기 인터페이스 ----------------------------------------------------------------

/// 지금 백엔드에 없는 자료의 읽기 자리. 바뀌면 [Listenable]로 알린다(Mock의 메모리 쓰기 · 장면 바꿈).
abstract interface class MetadataPreviewSource implements Listenable {
  /// Mock 미리보기인가(화면이 "Mock 미리보기 · 예시 자료" 칩을 붙인다). 실제 모드는 false.
  bool get isPreview;

  /// 모든 쓰기를 메모리에서 할 수 있는가(Mock 미리보기). 실제 모드는 false — 쓰기마다 [capabilities]의 쓰기 표가 켰을 때만
  /// 할 수 있다(MMC).
  bool get writable;

  Future<MmRead<MmToolStatus>?> toolStatus();

  /// 쓰기 표(실제 모드 = 서버 `write.capabilities` — 켜진 쓰기 · 꺼짐 사유 · 남는 자리). 없으면 null(화면이 지금 사유를 쓴다).
  Future<MmRead<MmCapabilities>?> capabilities();
  Future<MmOverview?> overview();

  /// 경고 확인함(사유 한 줄). 실제 모드는 [snapshotId](= 본 ① Page)가 필요하고, 성공하면 알려서 화면이 다시 읽는다.
  Future<void> acknowledgeWarning(
    String checkId,
    String reason, {
    String? snapshotId,
  });

  /// 학생 목록 한 페이지([cursor] null = 첫 페이지). 이어 읽기 · 재시작은 화면이 한다. 조건이 바뀌어 cursor가 맞지 않으면
  /// [MmReadRemoteError](`StaleSnapshot`).
  Future<MmRead<MmStudentPage>?> studentPage(
    MmStudentQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  });

  /// Mock 미리보기 상세 전체(예시). 실제 모드는 null — 묶음마다 아래 읽기를 쓴다.
  Future<MmStudentDetail?> studentDetail(String studentId);

  /// 상세 기본 정보(실제 모드 = `students.basic.get`).
  Future<MmRead<List<MmBasicField>>?> studentBasic(String studentId);

  /// 상세 폼 묶음 · 공유(실제 모드 = `students.forms.get`).
  Future<MmRead<MmStudentForms>?> studentForms(String studentId);

  /// 상세 머리 보충 · 자산 · 번들 · 변경 기록(실제 모드 = MMB `students.detail.get`). Mock은 null([studentDetail]이 전체).
  Future<MmRead<MmStudentRecord>?> studentRecord(String studentId);
  Future<MmRead<MmStudentAliases>?> aliases(String studentId);
  Future<MmRead<MmAliasIndex>?> aliasIndex();

  /// 별명 저장([snapshotId] = 본 별명 Page). 실제 모드는 단독 금지 목록 검토 전이라 꺼져 있다(D4).
  Future<void> applyAliases(
    String studentId,
    List<String> aliases, {
    String? snapshotId,
  });

  /// 선물 4단 + 분류 안 됨(실제 모드 = `students.gifts.get`).
  Future<MmRead<MmStudentGifts>?> gifts(String studentId);

  /// 성장 재화(실제 모드 = `students.growth.get`).
  Future<MmRead<MmStudentGrowth>?> growth(String studentId);

  // MM2.
  /// ③ 아이템 목록 한 페이지(학생 목록과 같은 이어 읽기 규칙).
  Future<MmRead<MmItemPage>?> itemPage(
    MmItemQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  });

  /// ③ 한글명 채우기(수동). 빈 값은 거부한다. 실제 모드는 수동 저장 경로가 없어 꺼져 있다(D3).
  Future<void> saveItemName(String itemId, String name, {String? snapshotId});

  /// ④ 게임 폴더 연결 한 페이지([cursor] null = 첫 페이지 — 더 보기는 화면이 누를 때 한 페이지씩).
  Future<MmRead<MmInstallLinks>?> installLinkPage(
    MmListQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  });

  /// ⑤ 인식 템플릿 한 페이지. [previewId]를 주면 그 템플릿 미리보기도 함께 온다([snapshotId] = 목록 첫 Page의 snapshot).
  Future<MmRead<MmRecognition>?> recognitionPage(
    MmRecognitionQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmReadPageLimit,
  });

  /// ⑤ 생성 검수(초안) 한 페이지(MTW — 실제 모드 = `generation.get`). [previewId]를 주면 그 생성 정의 미리보기도 함께 오고,
  /// [previewId] · [cursor]에는 [snapshotId](= 목록 첫 Page의 snapshot)가 필요하다. 조건 · 자료가 바뀌어 cursor · snapshot이 맞지
  /// 않으면 [MmReadRemoteError](`StaleSnapshot`), 모르는 [previewId]는 `NotFound`. 준비 전이면 null.
  Future<MmRead<MmGeneration>?> generationPage(
    MmGenerationQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmGenerationPageLimit,
  });

  /// ⑥ 변경 한 페이지(기준 · 검색 · 필터 · 분류는 [query]).
  Future<MmRead<MmDiffReview>?> diffPage(
    MmDiffQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  });

  /// 승인. 여러 개면 모두 L1이어야 한다(일괄 승인). L3는 [reason]이 비면 거부한다. [snapshotId] = 본 ⑥ 목록 Page.
  Future<void> approveChanges(
    List<String> ids, {
    String? reason,
    String? snapshotId,
  });
  Future<void> holdChange(String id, {String? reason, String? snapshotId});
  Future<MmRead<MmSourcesOverview>?> sourcesOverview();

  /// ⑧ 업데이트 계획(실제 모드 = `update.plan.get` — 단계 수 · 이름은 서버 그대로).
  Future<MmRead<MmUpdatePlan>?> updatePlan();

  /// ⑧ JP 업데이트 감지(MMC D1 `update.detect`). null = 이 연결은 감지를 모른다(자리 표시).
  Future<MmDetectRead<MmDetectResult>?> updateDetect(MmDetectMode mode);

  /// ⑥ JP 추가 후보(MMC D1 `update.candidates.get` — 학생은 보기 전용, 아이템만 변경 행과 잇는다). null = 모른다.
  Future<MmDetectRead<MmCandidates>?> updateCandidates({
    required String query,
    required List<MmCandidateKind> kinds,
    String? cursor,
    String? snapshotId,
  });

  /// 단계 실행(Mock 미리보기만 메모리에서 진행). 실제 실행은 사용자 PC 전용 · 별도 승인이라 실제 모드는 거부한다.
  Future<void> runUpdateStep(int number);

  /// ⑧ 단계 미리보기 실행: 아무것도 쓰지 않고 그 단계가 실제로 쓸 도구와 바꿀 것을 돌려준다([snapshotId] = 본 ⑧ Page).
  Future<MmDryRunPlan> previewUpdateStep(int number, {String? snapshotId});

  /// ⑨ 배포 계획(실제 모드 = `release.plan.get`).
  Future<MmRead<MmReleasePlan>?> releasePlan();

  /// 동봉물 확인 체크([snapshotId] = 본 ⑨ Page).
  Future<void> setBundleCheck(
    String id, {
    required bool checked,
    String? snapshotId,
  });

  /// 배포본 만들기(Mock 미리보기만 메모리에서). ① 통과(막힘 0 + 경고 모두 확인함) · 동봉물 모두 확인일 때만 된다. 실제 빌드는
  /// 사용자 PC 전용 · 별도 승인이라 실제 모드는 거부한다.
  Future<void> buildRelease();

  /// ⑨ 배포본 미리보기 실행: 아무것도 쓰지 않고 준비 상태 · 산출물 · 바뀔 것을 돌려준다([snapshotId] = 본 ⑨ Page).
  Future<MmDryRunPlan> previewRelease({String? snapshotId});
}

/// 실제 백엔드 모드 · 스위치 없는 Mock: 아무 자료도 없다(모두 "백엔드 준비 전"). 쓰기는 꺼져 있다.
class PendingMetadataPreviewSource implements MetadataPreviewSource {
  const PendingMetadataPreviewSource();

  static const reason = '이 자료는 아직 백엔드 계약이 없습니다(XB 계약 전). 저장하지 않습니다.';

  @override
  bool get isPreview => false;

  @override
  bool get writable => false;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  Future<MmRead<MmToolStatus>?> toolStatus() async => null;

  @override
  Future<MmRead<MmCapabilities>?> capabilities() async => null;

  @override
  Future<MmOverview?> overview() async => null;

  @override
  Future<void> acknowledgeWarning(
    String checkId,
    String reason, {
    String? snapshotId,
  }) => Future.error(
    const MetadataPreviewReadOnly(PendingMetadataPreviewSource.reason),
  );

  @override
  Future<MmRead<MmStudentPage>?> studentPage(
    MmStudentQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => null;

  @override
  Future<MmStudentDetail?> studentDetail(String studentId) async => null;

  @override
  Future<MmRead<List<MmBasicField>>?> studentBasic(String studentId) async =>
      null;

  @override
  Future<MmRead<MmStudentForms>?> studentForms(String studentId) async => null;

  @override
  Future<MmRead<MmStudentRecord>?> studentRecord(String studentId) async =>
      null;

  @override
  Future<MmRead<MmStudentAliases>?> aliases(String studentId) async => null;

  @override
  Future<MmRead<MmAliasIndex>?> aliasIndex() async => null;

  @override
  Future<void> applyAliases(
    String studentId,
    List<String> aliases, {
    String? snapshotId,
  }) => Future.error(
    const MetadataPreviewReadOnly(PendingMetadataPreviewSource.reason),
  );

  @override
  Future<MmRead<MmStudentGifts>?> gifts(String studentId) async => null;

  @override
  Future<MmRead<MmStudentGrowth>?> growth(String studentId) async => null;

  static Future<void> _readOnly() => Future.error(
    const MetadataPreviewReadOnly(PendingMetadataPreviewSource.reason),
  );

  @override
  Future<MmRead<MmItemPage>?> itemPage(
    MmItemQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => null;

  @override
  Future<void> saveItemName(String itemId, String name, {String? snapshotId}) =>
      _readOnly();

  @override
  Future<MmRead<MmInstallLinks>?> installLinkPage(
    MmListQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => null;

  @override
  Future<MmRead<MmRecognition>?> recognitionPage(
    MmRecognitionQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmReadPageLimit,
  }) async => null;

  @override
  Future<MmRead<MmGeneration>?> generationPage(
    MmGenerationQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmGenerationPageLimit,
  }) async => null;

  @override
  Future<MmRead<MmDiffReview>?> diffPage(
    MmDiffQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => null;

  @override
  Future<void> approveChanges(
    List<String> ids, {
    String? reason,
    String? snapshotId,
  }) => _readOnly();

  @override
  Future<void> holdChange(String id, {String? reason, String? snapshotId}) =>
      _readOnly();

  @override
  Future<MmRead<MmSourcesOverview>?> sourcesOverview() async => null;

  @override
  Future<MmRead<MmUpdatePlan>?> updatePlan() async => null;

  @override
  Future<MmDetectRead<MmDetectResult>?> updateDetect(MmDetectMode mode) async =>
      null;

  @override
  Future<MmDetectRead<MmCandidates>?> updateCandidates({
    required String query,
    required List<MmCandidateKind> kinds,
    String? cursor,
    String? snapshotId,
  }) async => null;

  @override
  Future<void> runUpdateStep(int number) => _readOnly();

  @override
  Future<MmDryRunPlan> previewUpdateStep(int number, {String? snapshotId}) =>
      Future.error(
        const MetadataPreviewReadOnly(PendingMetadataPreviewSource.reason),
      );

  @override
  Future<MmRead<MmReleasePlan>?> releasePlan() async => null;

  @override
  Future<void> setBundleCheck(
    String id, {
    required bool checked,
    String? snapshotId,
  }) => _readOnly();

  @override
  Future<void> buildRelease() => _readOnly();

  @override
  Future<MmDryRunPlan> previewRelease({String? snapshotId}) => Future.error(
    const MetadataPreviewReadOnly(PendingMetadataPreviewSource.reason),
  );
}

/// 별명 형식 정리(저장할 때): 앞뒤 공백 · 연속 공백 → 한 칸, 빈 값 빼기, 같은 학생 안 중복 → 하나.
/// 결과와, 정리된 원래 값마다 이유를 돌려준다. 겹침(다른 학생과 같은 별명)은 막지 않는다.
({List<String> aliases, List<(String, String)> fixes}) mmNormalizeAliases(
  List<String> raw,
) {
  final result = <String>[];
  final fixes = <(String, String)>[];
  for (final value in raw) {
    final collapsed = value.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (collapsed.isEmpty) {
      fixes.add((value, '빈 별명 → 저장하지 않음'));
      continue;
    }
    if (collapsed != value) fixes.add((value, '공백 정리 → "$collapsed"로 저장'));
    if (result.contains(collapsed)) {
      fixes.add((value, '같은 학생 안 중복 → 하나만 저장'));
      continue;
    }
    result.add(collapsed);
  }
  return (aliases: result, fixes: fixes);
}
