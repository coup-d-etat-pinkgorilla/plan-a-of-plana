// 학생 결과 검토 보드(FE8-g4a, 시안 Scan-Student-Review, I-scan §4, FD-144 · FD-145 · FD-152).
//
// - 가운데 목록(S2): 제목 `학생 스캔 결과 검토` + (i) + 범위 칩, 분류 버튼 5개(전체 / 확인 필요 / 바뀐 학생 / 새 학생 / 그대로,
//   숫자는 CF 비교값), 분류별 소제목 · 학생 행(초상 · 이름 · 바뀐 값 칩 · 건수 · 분류 칩 · 고치기/보류), 바뀐 학생의 일괄 행
//   `n명 한 번에 적용`(FD-144 프론트 순차 — approve → commit, 반환 revision으로 다음을 잇고 실패하면 멈춰 나머지를 둔다).
// - 오른쪽 학생 상세(S3): 머리 `이름 · 학생 정보` + 분류 칩, seg `스캔 결과 / 현재 확정값` + 표시 범례, 값 카드(이전값 →
//   새 값 주석 · `확인 필요` 표시), 고치기 = 편집 칸 + `화면 확인` 토글 + 다른 의상 인연 랭크 입력(FD-152, 기존 workspace
//   기능 그대로), 폴백 캡처 카드(FD-145: weapon_level/star_fallback의 crop만, 그 밖은 '—'), `보류 · 폐기 · 다음`, 주 버튼.
// 보드는 서비스를 모른다. 바깥 일은 [ScanStudentReviewBoardActions]로 받고(연결은 FE8-g4b), 후보 · 확정값 · revision은
// 위젯 인자로 받는다. 배치는 [scanReviewStudioDocument] 섹션 path와 [ScanReviewMetrics](시안 좌표)에서 계산한다.
// 보드는 스캔 탭 콘텐츠 영역 전체(헤더 아래, 기준 2560×1208)를 받는다. 왼쪽 레일은 스캔 탭이 그린다.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../services/app_service.dart';
import '../../../services/repository_service.dart' show ConfirmedStudentState;
import '../../../services/scanner_service.dart';
import '../../../services/student_reconciliation_wire.dart';
import '../../geometry/diagonal_geometry.dart';
import '../../kit/ba_chip.dart';
import '../../kit/ba_modal.dart';
import '../../kit/buttons.dart';
import '../../kit/diagonal_row.dart';
import '../../kit/diagonal_scroll_viewport.dart';
import '../../kit/hatch.dart';
import '../../kit/ime_caret.dart';
import '../../kit/info_popover.dart';
import '../../kit/kit_pressable.dart';
import '../../kit/section_frame.dart';
import '../../kit/section_morph.dart' show sectionCanvasElementPolygon;
import '../../kit/skew_controls.dart';
import '../../kit/titles.dart';
import '../../studio/scan_review_studio_layout.dart';
import '../../tutorial/tutorial_script.dart';
import '../../tutorial_targets/tutorial_hooks.dart';
import '../../widgets/asset_image_grid.dart';
import '../../models/growth_calculator_rules.dart' show GrowthCalculatorRow;
import '../../widgets/bond_rank_portrait.dart';
import '../../widgets/student_form_cycle.dart';
import '../../widgets/student_section_layout.dart'
    show
        StudentGridCardOverlayPainter,
        StudentSectionFoundationPainter,
        StudentStatusIndicators,
        studentContainerPath,
        studentFeaturePath,
        studentGridCardPath,
        studentSectionPath;
import '../report/scan_report_band.dart';
import '../scan_reasons.dart';
import '../scan_section_motion.dart';
import '../scan_student_review_logic.dart';
import 'scan_review_board_actions.dart';
import 'scan_review_board_logic.dart';
import '../../models/student_form_rows.dart';

export 'scan_review_board_actions.dart';
export 'scan_review_board_logic.dart';

part 'scan_review_detail_section.dart';
part 'scan_named_student_picker.dart';
part 'scan_review_list_section.dart';
part 'scan_review_reconciliation_section.dart';

const _muted = AppColors.textMuted;

/// 시안 글자색: 일치 아이콘 `#7fe3bd`, 확인 필요 숫자 `#ffd08a`, `.plain` 링크 `#a8e0ff`.
const _okIcon = Color(0xff7fe3bd);
const _warnNumber = Color(0xffffd08a);
const _link = Color(0xffa8e0ff);

/// 고른 행 바탕(시안 `rgba(242,179,239,.12)`).
const _selectedFill = Color.fromRGBO(242, 179, 239, 0.12);

/// 값 칩 바탕(시안 `rgba(255,255,255,.05)`).
const _chipFill = Color.fromRGBO(255, 255, 255, 0.05);

/// 값 주석 바탕(시안 `이전 85` = `#f2b3ef`, `확인 필요` = `#ffc66d`, 글자 `#2a1330`).
const _notePink = AppColors.accent;
const _noteWarn = AppColors.warning;

TextStyle _body(
  double size, {
  FontWeight weight = AppType.regular,
  Color color = AppColors.text,
  double height = 1.25,
}) => TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: height,
  fontWeight: weight,
  color: color,
);

/// 두 꼭짓점 [a] → [b] 변 위 [y]의 x.
double _edgeX(Offset a, Offset b, double y) {
  final span = b.dy - a.dy;
  if (span == 0) return a.dx;
  final t = ((y - a.dy) / span).clamp(0.0, 1.0).toDouble();
  return a.dx + (b.dx - a.dx) * t;
}

List<Offset> _polygon(Size size, String id) =>
    sectionCanvasElementPolygon(size, scanReviewSection(id));

/// 상세 seg(`스캔 결과` / `현재 확정값`).
enum ScanReviewDetailView { scanned, current }

/// 학생 결과 검토 보드.
class ScanStudentReviewBoard extends StatefulWidget {
  const ScanStudentReviewBoard({
    super.key,
    required this.candidates,
    required this.currentStudents,
    required this.catalog,
    required this.repositoryRevision,
    required this.actions,
    this.busyCandidateIds = const {},
    this.candidateErrors = const {},
    this.scopeLabel = '학생 전체',
    this.timeLabel,
    this.initialFilter = ScanReviewFilter.all,
    this.reportBand,
    this.reportAction,
    this.pendingReviewIds = const {},
    this.discardLockedIds = const {},
    this.expiredCandidateIds = const {},
    this.resolvedLabels = const {},
    this.finishEnabled = true,
    this.onNamedRead,
    this.canReadNamed,
    this.namedReadSource,
    this.namedStudentId,
    this.namedFailure,
  });

  /// W1(㉖): 남은 할 일이 없을 때 '검토 마침' 줄을 단다(actions가 [ScanStudentReviewFinishActions]일 때만). 복원한 검토 대기
  /// 보드는 저장된 행이 곧 할 일이고 레일에 `검토 대기 닫기`가 있어 끈다.
  final bool finishEnabled;
  final Future<void> Function(ScannerCandidate, String)? onNamedRead;
  final bool Function(ScannerCandidate)? canReadNamed;
  final String? namedReadSource;
  final String? namedStudentId;
  final String? Function(ScannerCandidate)? namedFailure;

  /// R-102: 끊긴 엔진의 세션 후보(보내면 `session_not_found`). 아이템 보드의 R-25b-UI1처럼 고치기 · 재검증 · 직접 고르기 ·
  /// 적용 · 보류를 끈다(처리 중과 같은 잠금). 안내 글자는 바깥이 [candidateErrors]로 넘긴다(그래서 일괄 대상에서도 빠진다).
  final Set<String> expiredCandidateIds;

  /// X2S: 지금 revision 그대로 검토 대기에 저장된 후보(행 · 머리 칩 `검토 대기`, 일괄 실행 · 보류가 다시 저장하지 않는다).
  final Set<String> pendingReviewIds;

  /// X2S: 검토 대기에 저장된 적이 있는 후보(복원 행 포함). 폐기는 대기 행을 지우지 못하므로(계약에 지우는 방법 없음) 끈다.
  final Set<String> discardLockedIds;

  /// ㉕-c S4(CM 12-07 20:10): 이 실행에서 이미 적용 · 폐기 · 그대로 둔 후보(결과 다시 읽기 · 최근 결과로 다시 연 것) → 칩 글자.
  /// 그 행은 읽기 전용이다 — 칩에 이 글자를 보이고 고치기 · 재검증 · 적용 · 보류 · 폐기 · 일괄 대상에서 뺀다.
  final Map<String, String> resolvedLabels;

  /// 검토할 학생 후보(끝난 세션, 적용 · 폐기하지 않은 것).
  final List<ScannerCandidate> candidates;

  /// 지금 확정값(학생 id → 상태). 없으면 새 학생.
  final Map<String, ConfirmedStudentState> currentStudents;
  final Map<String, StudentCatalogEntry> catalog;

  /// 지금 repository revision. null이면 적용할 수 없다(버튼 꺼짐).
  final int? repositoryRevision;
  final ScanStudentReviewBoardActions actions;

  /// 바깥에서 처리 중인 후보(버튼 꺼짐).
  final Set<String> busyCandidateIds;

  /// 바깥이 기록한 후보 오류(적용 실패 · 재검증 실패). 있으면 확인 필요.
  final Map<String, String> candidateErrors;

  /// 제목 칩 `학생 전체 · 방금 · 128명`의 범위 · 시각. 시각을 모르면 '—'.
  final String scopeLabel;
  final String? timeLabel;
  final ScanReviewFilter initialFilter;

  /// X5U 신고 띠(시안 Scan-Report-Band). 있으면 가운데 목록 위에 두고 제목 · 분류 · 목록을 [scanReportBandShift] 내린다.
  /// null이면 배치는 그대로다.
  final Widget? reportBand;

  /// X5U 머리 `스캔 문제 신고` 버튼(제목 줄 범위 칩 앞). null이면 없다.
  final Widget? reportAction;

  @override
  State<ScanStudentReviewBoard> createState() => _ScanStudentReviewBoardState();
}

/// 순차 적용 진행(일괄 · 한 명).
class _ApplyProgress {
  const _ApplyProgress({
    required this.bulk,
    required this.total,
    required this.done,
    int? commits,
    this.verified = false,
  }) : commits = commits ?? total;

  final bool bulk;

  /// R-91: `검증된 n명 모두 저장`의 진행(새 학생 묶음 일괄 행에 보인다).
  final bool verified;

  /// 바뀐 학생 일괄 행(`n명 한 번에 적용`)의 진행.
  bool get changedBulk => bulk && !verified;
  final int total;
  final int done;

  /// 그중 적용(approve → commit)할 학생 수(나머지는 검토 대기 저장, X2S).
  final int commits;
}

/// 마지막 순차 적용 결과(일괄 행 · 상세 알림).
class _ApplyOutcome {
  const _ApplyOutcome({
    required this.bulk,
    required this.applied,
    required this.remaining,
    this.deferred = 0,
    this.failedName,
    this.error,
    this.verified = false,
    this.rejected = 0,
  });

  final bool bulk;
  final int applied;
  final int remaining;

  /// R-91: `검증된 n명 모두 저장`의 결과(새 학생 묶음 일괄 행에 보인다).
  final bool verified;

  /// R-91: 저장 전 재검증에서 확인 필요로 바뀌어 저장하지 않은 수.
  final int rejected;

  /// 바뀐 학생 일괄 행의 결과.
  bool get changedBulk => bulk && !verified;

  /// 검토 대기로 저장한 수(X2S D1).
  final int deferred;
  final String? failedName;
  final String? error;

  bool get stopped => failedName != null;

  /// X2S 결과 줄: `적용 n명 · 검토 대기 n명 · 실패 n명`(적용은 늘, 대기 · 실패는 0이면 뺀다). 대기 없이 모두 적용했으면 기존
  /// 문구(`n명을 적용했습니다` — 튜토리얼 화면 그대로), 멈췄으면 앞에 멈춘 학생 · 사유, 뒤에 남은 수.
  String get text {
    if (verified) return _verifiedText;
    if (!stopped && deferred == 0) return '$applied명을 적용했습니다';
    final counts = [
      '적용 $applied명',
      if (deferred > 0) '검토 대기 $deferred명',
      if (stopped) '실패 1명',
    ].join(' · ');
    return stopped
        ? '$failedName에서 멈췄습니다: $error · $counts · 남은 $remaining명은 그대로 둡니다'
        : counts;
  }
}

extension on _ApplyOutcome {
  /// R-91 결과 줄: 모두 저장했으면 `n명을 저장했습니다`, 아니면 `저장 n명 · 재검증에서 확인 필요로 바뀐 m명 · 실패 1명`(0은 뺀다),
  /// 멈췄으면 앞에 멈춘 학생 · 사유, 뒤에 남은 수.
  String get _verifiedText {
    if (!stopped && rejected == 0) return '$applied명을 저장했습니다';
    final counts = [
      '저장 $applied명',
      if (rejected > 0) '재검증에서 확인 필요로 바뀐 $rejected명',
      if (stopped) '실패 1명',
    ].join(' · ');
    return stopped
        ? '$failedName에서 멈췄습니다: $error · $counts · 남은 $remaining명은 그대로 둡니다'
        : counts;
  }
}

/// 한 번 그릴 때의 목록 상태.
class _BoardView {
  _BoardView({
    required this.entries,
    required this.items,
    required this.rowOrder,
    required this.selected,
    this.resolved = const {},
    this.keepTargets = const [],
    this.unidentified = const [],
    this.finishable = false,
  });

  final List<ScanReviewEntry> entries;

  /// W1(㉖): 미식별 학생(읽기 전용 제외) — '확인 필요'와 따로 묶는다.
  final List<ScanReviewEntry> unidentified;

  /// W1: '검토 마침' 줄을 단다 — finish actions가 있고 남은 할 일이 없다([_ScanStudentReviewBoardState._openEntry]).
  final bool finishable;

  /// ㉕-c S4: 읽기 전용(이미 다룬) 후보 id.
  final Set<String> resolved;

  /// ㉕-c S6: '그대로 n명 확인' 대상(지금 그대로 둘 수 있는 그대로 학생).
  final List<ScanReviewEntry> keepTargets;

  /// ㉕-c S4: 일괄 · 검토 대기 대상이 될 수 있는 행(읽기 전용 행 제외).
  late final List<ScanReviewEntry> active = [
    for (final entry in entries)
      if (!resolved.contains(entry.id)) entry,
  ];
  final List<_ListItem> items;

  /// 목록에 보이는 학생 행 순서(`다음`).
  final List<String> rowOrder;
  final ScanReviewEntry? selected;

  late final Map<ScanReviewFilter, int> counts = scanReviewCounts(entries);
  late final List<ScanReviewEntry> bulkTargets = scanReviewBulkTargets(active);

  /// R-91: `검증된 n명 모두 저장` 대상(검증된 새 학생).
  late final List<ScanReviewEntry> verifiedNew = scanReviewVerifiedNewTargets(
    active,
  );
}

class _ScanStudentReviewBoardState extends State<ScanStudentReviewBoard> {
  late ScanReviewFilter _filter = widget.initialFilter;
  ScanReviewDetailView _detailView = ScanReviewDetailView.scanned;
  String? _selectedId;

  // 편집(기존 workspace와 같은 규칙, FD-152).
  final Set<String> _editing = {};
  final Map<String, Map<String, dynamic>> _drafts = {};
  final Map<String, String> _localErrors = {};
  final Map<String, Map<int, String>> _rankInputs = {};

  /// X2AC: 다른 복장 줄의 '보유하지 않음'(후보 id → schaledb id → 켬/끔). [_rankInputs]와 함께 "사용자가 건드린 줄"이다.
  final Map<String, Map<int, bool>> _unownedInputs = {};

  /// ㉓ 피드백 6: 다른 복장 review 줄이 둘 이상일 때 `미보유`로 고른 칸(`후보 id@revision` → schaledb id). 한 칸씩 보내면
  /// 남은 칸이 다시 풀려(예: 아카네 3벌 중 2벌 미보유) 둘째 `미보유`를 누를 수 없었다 — 골라 두고 한 번에 보낸다.
  final Map<String, Set<int>> _unownedPicks = {};
  final Map<String, Set<String>> _checked = {};
  final Map<String, Set<String>> _invalid = {};

  /// 이 보드에서 재검증해 받은 revision(새 학생 적용 조건).
  final Map<String, int> _revalidated = {};

  /// 펼친 바뀐 학생 행.
  final Set<String> _expanded = {};

  /// 이 보드가 적용에 성공한 후보(바깥 목록에서 빠질 때까지 숨긴다).
  final Set<String> _applied = {};

  /// 이 보드가 기록한 적용 실패(같은 후보의 새 revision · 새 적용에서 지운다).
  final Map<String, String> _applyErrors = {};
  final Set<String> _busyLocal = {};

  /// 이 보드가 검토 대기로 저장한 후보(id → 저장한 revision, X2S). 바깥 [ScanStudentReviewBoard.pendingReviewIds]가 따라오기
  /// 전에도 `검토 대기`로 보이고 폐기를 끈다.
  final Map<String, int> _deferredLocal = {};

  /// ㉕-c S6: '그대로 n명 확인'이 도는 중 · 마지막 결과 줄.
  bool _keepRunning = false;
  String? _keepOutcome;

  /// 마지막 commit 응답 revision(바깥 revision이 따라오기 전에 다음 적용이 쓴다).
  int? _chainRevision;
  _ApplyProgress? _progress;
  _ApplyOutcome? _outcome;
  String? _notice;

  final BaModalController _discardModal = BaModalController();
  ScanReviewEntry? _discardTarget;

  @override
  void didUpdateWidget(ScanStudentReviewBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSource = oldWidget.namedReadSource;
    if (oldSource != null &&
        widget.namedReadSource == null &&
        _selectedId == oldSource) {
      final added = widget.candidates
          .where(
            (c) =>
                c.selectedIdentity != null &&
                !oldWidget.candidates.any((old) => old.id == c.id),
          )
          .firstOrNull;
      if (added != null) _selectedId = added.id;
    }
    final ids = widget.candidates.map((item) => item.id).toSet();
    for (final state in <Map<String, Object?>>[
      _drafts,
      _localErrors,
      _rankInputs,
      _unownedInputs,
      _checked,
      _invalid,
      _revalidated,
      _applyErrors,
      _deferredLocal,
    ]) {
      state.removeWhere((id, _) => !ids.contains(id));
    }
    _editing.removeWhere((id) => !ids.contains(id));
    _expanded.removeWhere((id) => !ids.contains(id));
    _applied.removeWhere((id) => !ids.contains(id));
    for (final candidate in widget.candidates) {
      final previous = oldWidget.candidates
          .where((item) => item.id == candidate.id)
          .firstOrNull;
      // 적용 실패 표시는 남긴다: approve가 만든 새 revision이 실패한 commit보다 늦게 도착할 수 있다. 실패 표시는
      // 다음 적용 · 재검증 성공에서 지운다.
      if (previous != null && previous.revision != candidate.revision) {
        _resetEdit(candidate.id);
        // ㉕-c S3: 형제 다시 읽기로 revision만 올랐으면(학생 id · values 같음 · 검토 요구 없음) 이 보드의 검증 표시를 옮긴다.
        if (_revalidated[candidate.id] == previous.revision &&
            scanReviewSameAfterSiblingBump(previous, candidate)) {
          _revalidated[candidate.id] = candidate.revision;
        }
      }
    }
    final chain = _chainRevision;
    final revision = widget.repositoryRevision;
    if (chain != null && revision != null && revision >= chain) {
      _chainRevision = null;
    }
  }

  @override
  void dispose() {
    _discardModal.dispose();
    super.dispose();
  }

  /// 같은 후보의 새 revision: 고친 값 · 체크 · 오류 · 인연 입력 · 편집 모드를 모두 지운다(FE8-f1 버그 표 5 — 편집 모드도).
  void _resetEdit(String id) {
    _editing.remove(id);
    _drafts.remove(id);
    _checked.remove(id);
    _invalid.remove(id);
    _localErrors.remove(id);
    _rankInputs.remove(id);
    _unownedInputs.remove(id);
  }

  int? get _startRevision {
    final revision = widget.repositoryRevision;
    final chain = _chainRevision;
    if (revision == null) return chain;
    if (chain == null) return revision;
    return math.max(revision, chain);
  }

  bool get _applying => _progress != null || widget.namedReadSource != null;

  bool _busy(String id) =>
      _applying ||
      _busyLocal.contains(id) ||
      widget.busyCandidateIds.contains(id) ||
      widget.expiredCandidateIds.contains(id) ||
      widget.resolvedLabels.containsKey(id);

  /// ㉕-c S4 · X2S: 행 · 상세 칩 글자 — 이미 다룬 후보는 그 글자(`적용함` · `폐기함` · `그대로 둠`), 아니면 지금 규칙.
  String _rowChip(ScanReviewEntry entry) =>
      widget.resolvedLabels[entry.id] ??
      scanReviewRowChipLabel(entry, saved: _saved(entry));

  /// ㉕-c S6: '그대로 두기' actions(없으면 null — 그대로 행은 지금처럼 할 일이 없다).
  ScanStudentReviewKeepActions? get _keepActions {
    final actions = widget.actions;
    return actions is ScanStudentReviewKeepActions
        ? actions as ScanStudentReviewKeepActions
        : null;
  }

  /// ㉕-c S6: 그대로 둘 수 있는 행 — 그대로 분류 · 미식별 아님 · 읽기 전용 · 만료 아님 · 검토 대기에 저장된 적 없음(대기 행은
  /// 적용만 지운다 — 폐기와 같은 잠금).
  bool _keepable(ScanReviewEntry entry) =>
      _keepActions != null &&
      entry.category == ScanReviewCategory.unchanged &&
      !entry.candidate.unidentifiedStudent &&
      !widget.resolvedLabels.containsKey(entry.id) &&
      !widget.expiredCandidateIds.contains(entry.id) &&
      !_saved(entry) &&
      _discardLockReason(entry) == null;

  /// W1(㉖): '검토 마침' actions(없으면 null — 보드에 마침 줄이 없다).
  ScanStudentReviewFinishActions? get _finishActions {
    final actions = widget.actions;
    return actions is ScanStudentReviewFinishActions
        ? actions as ScanStudentReviewFinishActions
        : null;
  }

  /// W1: 아직 할 일이 남은 행 — 이미 다룬(읽기 전용) · 검토 대기에 저장한 · 끊긴 엔진의 · 미식별 행이 아니다. 이런 행이
  /// 하나도 없으면 '검토 마침'을 단다(미식별 행은 저장하지 않고 닫는다 — CF · MMC (가)).
  bool _openEntry(ScanReviewEntry entry) =>
      !widget.resolvedLabels.containsKey(entry.id) &&
      !_saved(entry) &&
      !entry.candidate.unidentifiedStudent &&
      !widget.expiredCandidateIds.contains(entry.id);

  bool get _canFinishNow => !_applying && !_keepRunning && _busyLocal.isEmpty;

  bool _canKeepNow(ScanReviewEntry entry) =>
      _keepable(entry) &&
      !_busy(entry.id) &&
      !_editing.contains(entry.id) &&
      !_keepRunning;

  String _name(String studentId) =>
      widget.catalog[studentId]?.displayName ??
      studentFormRowName(studentId, (id) => widget.catalog[id]?.displayName) ??
      studentId;

  /// U5(㉕-c): 결과 줄의 학생 수 — 둘째 꼴 후보는 기본 학생 후보와 함께면 한 명이다.
  int _studentCount(
    Iterable<String> candidateIds,
    List<ScanReviewEntry> targets,
  ) {
    final studentOf = {for (final entry in targets) entry.id: entry.studentId};
    return studentRowCount([
      for (final id in candidateIds) studentOf[id] ?? id,
    ]);
  }

  /// 행 · 상세에 보일 이름. 미식별 학생(X2S D3)은 `미식별`이다(카탈로그에서 추측하지 않는다).
  String _entryName(ScanReviewEntry entry) =>
      entry.candidate.unidentifiedStudent ? '미식별' : _name(entry.studentId);

  /// X2S 검토 대기 저장을 지원하는 actions. 없으면 보류 · 일괄 실행은 지금 그대로다.
  ScanStudentReviewDeferActions? get _deferActions {
    final actions = widget.actions;
    return actions is ScanStudentReviewDeferActions
        ? actions as ScanStudentReviewDeferActions
        : null;
  }

  /// 지금 revision 그대로 검토 대기에 저장된 후보인가.
  bool _saved(ScanReviewEntry entry) =>
      widget.pendingReviewIds.contains(entry.id) ||
      _deferredLocal[entry.id] == entry.candidate.revision;

  /// 폐기를 끄는 이유(검토 대기에 저장된 적이 있음 · 미식별). 없으면 null.
  /// W1(㉖ · MMC 12-10): 백엔드는 미식별 후보의 폐기를 `invalid_candidate`로 거절한다 — 누르기 전에 끄고 까닭을 보인다.
  String? _discardLockReason(ScanReviewEntry entry) =>
      widget.discardLockedIds.contains(entry.id) ||
          _deferredLocal.containsKey(entry.id)
      ? '검토 대기에 저장된 후보는 폐기로 지울 수 없습니다. 적용하거나 검토 대기로 두십시오.'
      : entry.candidate.unidentifiedStudent
      ? scanReviewUnidentifiedDiscardReason
      : null;

  Map<String, dynamic> _draft(ScannerCandidate candidate) =>
      _drafts.putIfAbsent(candidate.id, () => scanStudentValues(candidate));

  bool _revalidatedNow(ScanReviewEntry entry) =>
      _revalidated[entry.id] == entry.candidate.revision;

  _BoardView _view() {
    final errors = {...widget.candidateErrors, ..._applyErrors};
    final resolved = widget.resolvedLabels.keys.toSet();
    final entries = scanReviewEntries(
      candidates: [
        for (final candidate in widget.candidates)
          if (!_applied.contains(candidate.id)) candidate,
      ],
      currentStudents: widget.currentStudents,
      catalog: widget.catalog,
      candidateErrors: errors,
      invalidEditIds: {
        for (final MapEntry(key: id, value: fields) in _invalid.entries)
          if (fields.isNotEmpty) id,
        ..._localErrors.keys,
      },
    );
    final keepTargets = [
      for (final entry in scanReviewKeepTargets(entries))
        if (_keepable(entry)) entry,
    ];
    final unidentified = [
      for (final entry in entries)
        if (entry.candidate.unidentifiedStudent && !resolved.contains(entry.id))
          entry,
    ];
    final finishable =
        widget.finishEnabled &&
        _finishActions != null &&
        !entries.any(_openEntry);
    final items = _listItems(
      entries,
      keepTargets,
      unidentified: unidentified,
      finishable: finishable,
    );
    final rowOrder = [
      for (final item in items)
        if (item is _RowItem) item.entry.id,
    ];
    ScanReviewEntry? selected;
    final selectedId = _selectedId;
    for (final item in items) {
      if (item is! _RowItem) continue;
      if (item.entry.id == selectedId) selected = item.entry;
    }
    if (selected == null) {
      for (final item in items) {
        if (item is _RowItem) {
          selected = item.entry;
          break;
        }
      }
    }
    return _BoardView(
      entries: entries,
      items: items,
      rowOrder: rowOrder,
      selected: selected,
      resolved: resolved,
      keepTargets: keepTargets,
      unidentified: unidentified,
      finishable: finishable,
    );
  }

  /// 목록 항목: 전체 = 확인 필요 · 바뀐 학생(일괄 행, 4행 + `나머지`) · 새 학생(시안 — 그대로는 그대로 버튼에서),
  /// 분류 버튼 = 그 분류 전부(바뀐 학생은 일괄 행 포함).
  /// W1(㉖ · CM 12-10 00:40): 미식별 학생은 '확인 필요' 묶음에서 빼 따로 묶는다(머리 한 줄 + 그 행, 전체 · 확인 필요
  /// 보기에서 확인 필요 묶음 바로 뒤). 남은 할 일이 없으면([finishable]) 어느 보기든 맨 위에 '검토 마침' 줄을 둔다.
  List<_ListItem> _listItems(
    List<ScanReviewEntry> entries,
    List<ScanReviewEntry> keepTargets, {
    List<ScanReviewEntry> unidentified = const [],
    bool finishable = false,
  }) {
    final items = <_ListItem>[if (finishable) const _FinishItem()];
    void unidentifiedGroup() {
      if (unidentified.isEmpty) return;
      items.add(_UnidentifiedHeaderItem(unidentified));
      for (final entry in unidentified) {
        items.add(_RowItem(entry, expanded: false));
      }
    }

    void group(ScanReviewCategory category, {bool always = false, int? cap}) {
      final rows = [
        for (final entry in scanReviewEntriesIn(entries, category))
          if (!entry.candidate.unidentifiedStudent) entry,
      ];
      final bulk =
          category == ScanReviewCategory.changed &&
          (rows.isNotEmpty ||
              _outcome?.changedBulk == true ||
              _progress?.changedBulk == true);
      // R-91: 새 학생 묶음은 검증된 학생이 있거나 그 저장이 진행 중 · 끝났을 때 일괄 행을 단다.
      final verifiedBulk =
          category == ScanReviewCategory.newStudent &&
          (rows.any(scanReviewVerifiedNew) ||
              _outcome?.verified == true ||
              _progress?.verified == true);
      // ㉕-c S6: 그대로 묶음은 그대로 둘 학생이 있거나 그 일괄이 진행 중 · 끝났을 때 일괄 행을 단다(그대로 보기에서만 보인다).
      final keepBulk =
          category == ScanReviewCategory.unchanged &&
          (keepTargets.isNotEmpty || _keepRunning || _keepOutcome != null);
      if (category == ScanReviewCategory.needsReview) {
        final manual = {
          for (final row in rows)
            if (row.candidate.selectedIdentity != null) row.id: row,
        };
        if (manual.isNotEmpty) {
          rows.removeWhere((row) => manual.containsKey(row.id));
          for (final candidate in widget.candidates) {
            if (manual[candidate.id] case final row?) rows.add(row);
          }
        }
      }
      if (rows.isEmpty && !always && !bulk && !verifiedBulk) return;
      items.add(_HeaderItem(category, rows));
      if (bulk) items.addAll(const [_BulkItem(), _CalcScopeItem()]);
      if (verifiedBulk) items.add(const _VerifiedBulkItem());
      if (keepBulk) items.add(const _KeepBulkItem());
      final shown = cap == null ? rows : rows.take(cap).toList();
      for (final entry in shown) {
        items.add(_RowItem(entry, expanded: _expanded.contains(entry.id)));
      }
      final hidden = rows.skip(shown.length).toList(growable: false);
      if (hidden.isNotEmpty) items.add(_MoreItem(hidden));
    }

    switch (_filter) {
      case ScanReviewFilter.all:
        group(ScanReviewCategory.needsReview);
        unidentifiedGroup();
        group(
          ScanReviewCategory.changed,
          cap: ScanReviewMetrics.allViewChangedRows,
        );
        group(ScanReviewCategory.newStudent);
      case ScanReviewFilter.needsReview:
        group(ScanReviewCategory.needsReview, always: true);
        unidentifiedGroup();
      case ScanReviewFilter.changed:
        group(ScanReviewCategory.changed, always: true);
      case ScanReviewFilter.newStudent:
        group(ScanReviewCategory.newStudent, always: true);
      case ScanReviewFilter.unchanged:
        group(ScanReviewCategory.unchanged, always: true);
    }
    return items;
  }

  // --- 동작 ----------------------------------------------------------------------

  void _setFilter(ScanReviewFilter filter) => setState(() {
    _filter = filter;
    _detailView = ScanReviewDetailView.scanned;
  });

  void _setDetailView(ScanReviewDetailView view) =>
      setState(() => _detailView = view);

  void _select(String id) => setState(() {
    _selectedId = id;
    _detailView = ScanReviewDetailView.scanned;
  });

  bool _namedRow(ScanReviewEntry entry) =>
      (entry.candidate.selectedIdentity != null &&
          !(entry.candidate.selectedIdentity!.status == 'verified' &&
              (entry.candidate.reviewRequired ||
                  entry.lowConfidence ||
                  !entry.calcMatched))) ||
      (entry.candidate.unidentifiedStudent && widget.onNamedRead != null);

  bool _canPick(ScanReviewEntry entry) =>
      widget.onNamedRead != null &&
      !_busy(entry.id) &&
      !_keepRunning &&
      _busyLocal.isEmpty &&
      !widget.discardLockedIds.contains(entry.id) &&
      (widget.canReadNamed?.call(entry.candidate) ?? true);

  Future<void> _pickStudent(ScanReviewEntry entry) async {
    if (!_canPick(entry)) return;
    _select(entry.id);
    final student = await showDialog<StudentCatalogEntry>(
      context: context,
      builder: (context) => _NamedStudentPicker(catalog: widget.catalog),
    );
    if (!mounted ||
        student == null ||
        !_canPick(entry) ||
        !widget.candidates.any(
          (c) =>
              c.id == entry.id &&
              c.sessionId == entry.candidate.sessionId &&
              c.generation == entry.candidate.generation &&
              c.revision == entry.candidate.revision,
        )) {
      return;
    }
    await widget.onNamedRead!(entry.candidate, student.studentId);
  }

  void _toggleExpanded(String id) => setState(() {
    if (!_expanded.remove(id)) _expanded.add(id);
  });

  void _startEdit(ScanReviewEntry entry) => setState(() {
    _selectedId = entry.id;
    _detailView = ScanReviewDetailView.scanned;
    _draft(entry.candidate);
    _editing.add(entry.id);
  });

  void _cancelEdit(String id) => setState(() => _resetEdit(id));

  void _selectNext(_BoardView view, String id) {
    final index = view.rowOrder.indexOf(id);
    if (index < 0 || index + 1 >= view.rowOrder.length) return;
    _select(view.rowOrder[index + 1]);
  }

  /// 보류. 검토 대기 저장을 지원하면(X2S D1 (b)) 그 학생을 defer한다 — 성공하면 `검토 대기`로 보이고 다음 학생으로, 실패하면
  /// 사유를 행 오류에 둔다(다시 시도하지 않는다). 이미 이 revision을 저장했으면 다시 보내지 않는다.
  Future<void> _hold(_BoardView view, ScanReviewEntry entry) async {
    final id = entry.id;
    if (entry.candidate.unidentifiedStudent && !_saved(entry)) {
      // W1(㉖ · CF · MMC (가)): 미식별 학생은 저장하지 않는다 — 보류는 안내 + 다음 학생(넘어간 것으로 보인다).
      setState(
        () => _notice = scanReviewUnidentifiedSkipNotice(_entryName(entry)),
      );
      _selectNext(view, id);
      return;
    }
    final defer = _deferActions;
    if (defer != null) {
      await _deferOne(view, entry, defer);
      return;
    }
    setState(() => _busyLocal.add(id));
    try {
      await widget.actions.hold(entry.candidate);
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
    if (!mounted) return;
    setState(() => _notice = '${_name(entry.studentId)} 후보를 보류했습니다.');
    _selectNext(view, id);
  }

  Future<void> _deferOne(
    _BoardView view,
    ScanReviewEntry entry,
    ScanStudentReviewDeferActions defer,
  ) async {
    final id = entry.id;
    final name = _entryName(entry);
    if (_saved(entry)) {
      // W1(㉖): 이미 저장한 행의 보류는 넘어간 것으로 보인다(안내 + 다음 학생).
      setState(
        () => _notice = '$name 후보는 이미 검토 대기에 저장되어 있습니다 · 이 검토에서는 넘어갑니다.',
      );
      _selectNext(view, id);
      return;
    }
    if (_startRevision == null) {
      setState(() => _notice = '검토 대기 저장에 필요한 저장소 상태가 없습니다.');
      return;
    }
    setState(() => _notice = null);
    if (!await _deferEntry(entry, defer) || !mounted) return;
    setState(() => _notice = '$name 후보를 검토 대기로 저장했습니다.');
    _selectNext(view, id);
  }

  /// 한 학생을 검토 대기로 저장한다(X2S). 실패하면 사유를 행 오류에 두고 false(다시 시도하지 않는다).
  Future<bool> _deferEntry(
    ScanReviewEntry entry,
    ScanStudentReviewDeferActions defer,
  ) async {
    final id = entry.id;
    final start = _startRevision;
    if (start == null) return false;
    final candidate = entry.candidate;
    setState(() {
      _busyLocal.add(id);
      _applyErrors.remove(id);
    });
    int? revision;
    String? failure;
    try {
      revision = await defer.defer(
        candidate,
        expectedRepositoryRevision: start,
      );
    } catch (error) {
      failure = scanReviewWriteErrorText(error);
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
    if (!mounted) return false;
    final saved = revision;
    if (saved == null) {
      setState(() => _applyErrors[id] = '검토 대기 저장 실패: $failure');
      return false;
    }
    setState(() {
      _deferredLocal[id] = candidate.revision;
      _chainRevision = saved;
    });
    return true;
  }

  /// W1(㉖ · CM 12-10 00:40): '검토 마침' — 보드를 닫고 스캔 고르기로 돌아간다. 미식별 학생은 저장하지 않는다(CF · MMC (가)).
  void _finish(_BoardView view) {
    final finish = _finishActions;
    if (finish == null || !view.finishable || !_canFinishNow) return;
    setState(() => _notice = null);
    finish.finishReview();
  }

  /// ㉕-c S6: 한 명을 그대로 둔다(성공하면 바깥 목록에서 빠질 때까지 숨긴다). 실패하면 행 오류에 두고 false.
  Future<bool> _keepEntry(
    ScanReviewEntry entry,
    ScanStudentReviewKeepActions keep,
  ) async {
    final id = entry.id;
    setState(() {
      _busyLocal.add(id);
      _applyErrors.remove(id);
      _notice = null;
    });
    String? failure;
    try {
      await keep.keepUnchanged(entry.candidate);
    } catch (error) {
      failure = scanReviewWriteErrorText(error);
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
    if (!mounted) return false;
    if (failure != null) {
      setState(() => _applyErrors[id] = '그대로 두기 실패: $failure');
      return false;
    }
    setState(() => _applied.add(id));
    return true;
  }

  /// ㉕-c S6: 상세 주 버튼 '그대로 두기'.
  Future<void> _keepOne(_BoardView view, ScanReviewEntry entry) async {
    final keep = _keepActions;
    if (keep == null || !_canKeepNow(entry)) return;
    final name = _entryName(entry);
    if (!await _keepEntry(entry, keep) || !mounted) return;
    setState(() => _notice = '$name 결과를 그대로 두었습니다. 확정된 현재값은 변경되지 않았습니다.');
    _selectNext(view, entry.id);
  }

  /// ㉕-c S6: '그대로 n명 확인' — 그대로 둘 학생을 목록 순서로 하나씩, 실패하면 그 학생에서 멈춘다.
  Future<void> _keepAll(_BoardView view) async {
    final keep = _keepActions;
    final targets = [
      for (final entry in view.keepTargets)
        if (_canKeepNow(entry)) entry,
    ];
    if (keep == null || targets.isEmpty || _applying) return;
    setState(() {
      _keepRunning = true;
      _keepOutcome = null;
    });
    var done = 0;
    String? stoppedAt;
    for (final entry in targets) {
      if (!mounted) return;
      if (await _keepEntry(entry, keep)) {
        done += 1;
      } else {
        stoppedAt = _entryName(entry);
        break;
      }
    }
    if (!mounted) return;
    setState(() {
      _keepRunning = false;
      _keepOutcome = stoppedAt == null
          ? '$done명을 그대로 두었습니다'
          : '$stoppedAt에서 멈췄습니다 · 그대로 둠 $done명';
    });
  }

  void _askDiscard(ScanReviewEntry entry) {
    setState(() => _discardTarget = entry);
    _discardModal.open();
  }

  Future<void> _confirmDiscard() async {
    final entry = _discardTarget;
    _discardModal.close();
    if (entry == null) return;
    final id = entry.id;
    setState(() {
      _discardTarget = null;
      _busyLocal.add(id);
    });
    try {
      await widget.actions.discard(entry.candidate);
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
  }

  void _edit(ScannerCandidate candidate, String field, String text) {
    final original = scanStudentValues(candidate)[field];
    Object? value = text;
    if (scanStudentFieldNeedsInteger(field, original) && text.trim().isEmpty) {
      // R-SCAN-EMPTY-NULL(사용자 결정 2026-11-24 22:16): 비운 정수 칸은 null(모름)로 보낸다. 재검증이 빠진 값을 다시 확인 필요로 표시한다.
      value = null;
    } else if (scanStudentFieldNeedsInteger(field, original)) {
      final parsed = int.tryParse(text);
      if (parsed == null) {
        setState(() {
          _invalid.putIfAbsent(candidate.id, () => <String>{}).add(field);
          _localErrors[candidate.id] =
              '${scanReviewFieldLabel(field)} 값은 정수여야 합니다.';
        });
        return;
      }
      value = parsed;
    }
    setState(() {
      _draft(candidate)[field] = value;
      _invalid[candidate.id]?.remove(field);
      if (_invalid[candidate.id]?.isNotEmpty ?? false) {
        _localErrors[candidate.id] = '입력 오류를 수정한 뒤 재검증하세요.';
      } else {
        _localErrors.remove(candidate.id);
      }
    });
  }

  void _confirm(ScannerCandidate candidate, String field, bool checked) {
    if (!_draft(candidate).containsKey(field)) return;
    setState(() {
      final fields = _checked.putIfAbsent(candidate.id, () => <String>{});
      if (checked) {
        fields.add(field);
      } else {
        fields.remove(field);
      }
    });
  }

  /// 다른 복장 줄의 지금 '보유하지 않음'(건드리지 않았으면 행의 처음 값).
  bool _alternateUnowned(String candidateId, Map<String, dynamic> row) {
    final schaledbId = scanStudentAlternateId(row);
    final touched = schaledbId == null
        ? null
        : _unownedInputs[candidateId]?[schaledbId];
    return touched ?? scanStudentAlternateInitialAnswer(row).unowned;
  }

  /// 다른 복장 줄의 지금 랭크 칸 글자(보유하지 않음이면 빈 칸, 건드리지 않았으면 행의 처음 값).
  String _alternateRank(String candidateId, Map<String, dynamic> row) {
    if (_alternateUnowned(candidateId, row)) return '';
    final schaledbId = scanStudentAlternateId(row);
    final typed = schaledbId == null
        ? null
        : _rankInputs[candidateId]?[schaledbId];
    return typed ?? scanStudentAlternateInitialAnswer(row).rank;
  }

  /// 랭크를 입력하면 '보유하지 않음'이 꺼진다(두 답은 함께 있지 않다). 글자만 바뀌면 다시 그리지 않는다.
  void _rankChanged(String candidateId, int schaledbId, String value) {
    _rankInputs.putIfAbsent(candidateId, () => {})[schaledbId] = value;
    final unowned = _unownedInputs.putIfAbsent(candidateId, () => {});
    if (value.trim().isEmpty || unowned[schaledbId] == false) return;
    setState(() => unowned[schaledbId] = false);
  }

  /// '보유하지 않음' 토글. 켜든 끄든 랭크 칸은 비운다(켬 = 비활성 · 빈 표시, 끔 = 모름).
  void _unownedChanged(String candidateId, int schaledbId, bool unowned) =>
      setState(() {
        _unownedInputs.putIfAbsent(candidateId, () => {})[schaledbId] = unowned;
        _rankInputs.putIfAbsent(candidateId, () => {})[schaledbId] = '';
      });

  /// 재검증(기존 workspace와 같은 payload · 확인 필드 구성). X2AC: 이 후보에서 다른 복장 줄을 하나라도 건드렸으면 지금 행 목록
  /// 기준 답 전체(랭크 + 보유하지 않음)를 함께 보내고, 건드리지 않았으면 두 칸 모두 보내지 않는다.
  Future<void> _revalidate(ScanReviewEntry entry) async {
    final candidate = entry.candidate;
    final id = candidate.id;
    if (_invalid[id]?.isNotEmpty ?? false) return;
    // S6F: 읽기 전용 reconciliation은 보내지 않는다(서버는 있어도 버린다).
    final payload = studentReviewRequestPayload(candidate.payload);
    payload['values'] = Map<String, dynamic>.from(_draft(candidate));
    final alternates = [
      for (final row in scanStudentRelationshipContributions(candidate))
        if (scanStudentIsAlternate(row)) row,
    ];
    final touched = {...?_rankInputs[id]?.keys, ...?_unownedInputs[id]?.keys};
    ScanRelationshipAnswers? answers;
    if (alternates.any(
      (row) => touched.contains(scanStudentAlternateId(row)),
    )) {
      answers = scanStudentRelationshipAnswers(
        alternates,
        rankOf: (row) => _alternateRank(id, row),
        unownedOf: (row) => _alternateUnowned(id, row),
      );
      if (answers == null) {
        setState(() => _localErrors[id] = scanReviewAlternateRankError);
        return;
      }
    }
    final confirmed = scanStudentConfirmedFields(
      original: scanStudentValues(candidate),
      draft: _draft(candidate),
      checked: _checked[id],
    );
    // S6F: 사용자가 직접 고친 칸(값을 바꾼 칸 · 보낸 다른 복장 답의 줄)에는 적용 표지를 남기지 않는다(일반 수정 경로).
    final original = scanStudentValues(candidate);
    final edited = <String>{
      for (final MapEntry(:key, :value) in _draft(candidate).entries)
        if (original[key] != value) key,
      if (answers != null)
        for (final row in alternates)
          if (scanStudentAlternateId(row) case final number?
              when touched.contains(number))
            'relationship_ranks.$number',
    };
    final provenance = studentProvenanceWithoutMarkers(
      payload['provenance'],
      edited,
    );
    if (provenance != null) payload['provenance'] = provenance;
    setState(() {
      _localErrors.remove(id);
      _busyLocal.add(id);
    });
    ScannerCandidate? revised;
    try {
      revised = await widget.actions.revalidate(
        candidate,
        payload,
        answers?.ranks,
        confirmed,
        relationshipUnownedIds: answers?.unownedIds,
      );
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
    if (!mounted) return;
    final result = revised;
    setState(() {
      if (result != null) {
        _revalidated[id] = result.revision;
        _applyErrors.remove(id);
        _resetEdit(id);
      }
    });
  }

  /// S6F proposal "적용": 그 칸에 `to`를 넣고(`bond_rank`는 values, 다른 복장은 relationship 답 — to=0은 '보유하지 않음')
  /// `provenance[field] = inferred_by_reconciliation` 표지를 붙여 기존 재검증(approve:false, confirmed_fields 빈 목록)으로
  /// 보낸다. 승인은 하지 않는다(주 버튼이 따로 approve:true를 보낸다). 원 후보 값 기준이라 편집 중에는 부르지 않는다.
  /// 다른 복장 답은 행의 처음 답 전체에서 그 칸만 바꾼다(다른 줄 답을 바꾸면 서버가 제안 적용으로 인정하지 않는다).
  Future<void> _applyReconciliation(
    ScanReviewEntry entry,
    StudentReconciliationProposal proposal,
  ) async {
    final candidate = entry.candidate;
    final id = candidate.id;
    if (_busy(id) || _editing.contains(id) || !proposal.applicable) return;
    final payload = studentReviewRequestPayload(candidate.payload);
    final values = scanStudentValues(candidate);
    Map<int, int>? ranks;
    Set<int>? unowned;
    switch (proposal.field.kind) {
      case StudentReconciliationFieldKind.bondRank:
        values['bond_rank'] = proposal.to;
      case StudentReconciliationFieldKind.relationshipRank:
        final target = proposal.field.studentNumber!;
        final answers = scanReviewInitialRelationshipAnswers(candidate);
        final nextRanks = Map<int, int>.of(answers.ranks)..remove(target);
        final nextUnowned = Set<int>.of(answers.unownedIds)..remove(target);
        if (proposal.to == 0) {
          nextUnowned.add(target);
        } else {
          nextRanks[target] = proposal.to;
        }
        ranks = nextRanks;
        unowned = nextUnowned;
    }
    payload['values'] = values;
    final provenance = payload['provenance'];
    payload['provenance'] = {
      if (provenance is Map)
        for (final MapEntry(:key, :value) in provenance.entries) '$key': value,
      proposal.field.wireName: studentReconciliationMarker,
    };
    final label = scanReviewReconciliationFieldLabel(
      proposal.field,
      candidate: candidate,
      name: _name,
    );
    setState(() {
      _busyLocal.add(id);
      _localErrors.remove(id);
      _notice = null;
    });
    ScannerCandidate? revised;
    try {
      revised = await widget.actions.revalidate(
        candidate,
        payload,
        ranks,
        const <String>{},
        relationshipUnownedIds: unowned,
      );
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
    if (!mounted) return;
    final result = revised;
    if (result == null) return;
    setState(() {
      _revalidated[id] = result.revision;
      _applyErrors.remove(id);
      _resetEdit(id);
      _notice = '$label 제안을 넣고 재검증했습니다(등급 B). 확정은 아래 적용에서 따로 승인합니다.';
    });
  }

  /// R-88 직접 고르기(계약 r88 2절): 애장품에 [value]를 넣고 `confirmed_fields: ['equip4']`로 재검증한다. provenance는
  /// 바꾸지 않는다(사용자 확인 표지는 confirmed_fields). 승인은 하지 않는다. 편집 중에는 부르지 않는다.
  Future<void> _pickFavorite(ScanReviewEntry entry, String value) {
    final values = scanStudentValues(entry.candidate)..['equip4'] = value;
    return _sendDirectAnswer(
      entry,
      values: values,
      confirmed: const {'equip4'},
      notice:
          '${scanReviewFieldLabel('equip4')} ${scanReviewFavoriteValueText(value)}(으)로 재검증했습니다. 확정은 아래 적용에서 따로 승인합니다.',
    );
  }

  /// R-88 직접 고르기: 다른 복장 [number]를 미보유로 답한다. 행의 처음 답 전체에서 그 칸만 바꿔 랭크 · 미보유를 함께
  /// 보낸다(계약 r88 2절 — 답 전체 교체). 그 칸의 적용 표지는 뺀다(사용자 답).
  Future<void> _markAlternateUnowned(ScanReviewEntry entry, int number) =>
      _markAlternatesUnowned(entry, {number});

  /// ㉓ 피드백 6: [numbers] 칸을 한 번에 미보유로 답한다(답 전체 교체라 한 요청에 모두 넣는다).
  Future<void> _markAlternatesUnowned(ScanReviewEntry entry, Set<int> numbers) {
    final candidate = entry.candidate;
    final answers = scanReviewInitialRelationshipAnswers(candidate);
    final sorted = numbers.toList()..sort();
    final names = [
      for (final number in sorted)
        '${scanReviewStudentNumberName(candidate, number, name: _name) ?? number}',
    ];
    final label = '${names.join(' · ')} 인연 랭크';
    return _sendDirectAnswer(
      entry,
      values: scanStudentValues(candidate),
      ranks: Map<int, int>.of(answers.ranks)
        ..removeWhere((number, _) => numbers.contains(number)),
      unowned: {...answers.unownedIds, ...numbers},
      markerFree: {for (final number in sorted) 'relationship_ranks.$number'},
      notice: '$label: 보유하지 않음으로 재검증했습니다. 확정은 아래 적용에서 따로 승인합니다.',
    );
  }

  String _unownedPickKey(ScannerCandidate candidate) =>
      '${candidate.id}@${candidate.revision}';

  /// ㉓ 피드백 6: 고른 미보유 칸(이 revision 것만).
  Set<int> _unownedPicksOf(ScannerCandidate candidate) =>
      _unownedPicks[_unownedPickKey(candidate)] ?? const {};

  void _toggleUnownedPick(ScannerCandidate candidate, int number) {
    final key = _unownedPickKey(candidate);
    setState(() {
      _unownedPicks.removeWhere(
        (other, _) => other != key && other.startsWith('${candidate.id}@'),
      );
      final picks = _unownedPicks.putIfAbsent(key, () => <int>{});
      if (!picks.remove(number)) picks.add(number);
      if (picks.isEmpty) _unownedPicks.remove(key);
    });
  }

  /// 고른 미보유 칸을 한 번에 보낸다. 보내면 고른 것은 지운다(새 revision이 온다).
  Future<void> _sendUnownedPicks(ScanReviewEntry entry) {
    final picks = Set<int>.of(_unownedPicksOf(entry.candidate));
    if (picks.isEmpty) return Future.value();
    setState(() => _unownedPicks.remove(_unownedPickKey(entry.candidate)));
    return _markAlternatesUnowned(entry, picks);
  }

  Future<void> _sendDirectAnswer(
    ScanReviewEntry entry, {
    required Map<String, dynamic> values,
    Set<String> confirmed = const {},
    Map<int, int>? ranks,
    Set<int>? unowned,
    Set<String> markerFree = const {},
    required String notice,
  }) async {
    final candidate = entry.candidate;
    final id = candidate.id;
    if (_busy(id) || _editing.contains(id)) return;
    final payload = studentReviewRequestPayload(candidate.payload);
    payload['values'] = values;
    if (markerFree.isNotEmpty) {
      final provenance = studentProvenanceWithoutMarkers(
        payload['provenance'],
        markerFree,
      );
      if (provenance != null) payload['provenance'] = provenance;
    }
    setState(() {
      _busyLocal.add(id);
      _localErrors.remove(id);
      _notice = null;
    });
    ScannerCandidate? revised;
    try {
      revised = await widget.actions.revalidate(
        candidate,
        payload,
        ranks,
        confirmed,
        relationshipUnownedIds: unowned,
      );
    } finally {
      if (mounted) setState(() => _busyLocal.remove(id));
    }
    if (!mounted) return;
    final result = revised;
    if (result == null) return;
    setState(() {
      _revalidated[id] = result.revision;
      _applyErrors.remove(id);
      _resetEdit(id);
      _notice = notice;
    });
  }

  /// `n명 한 번에 적용`(X2S D1 (a)): 바뀐 학생은 approve → commit, 이 보드의 승인되지 않은 확인 필요 학생(미식별 제외 —
  /// W1 · CF · MMC (가))은 검토 대기 저장(지원할 때만, 이미 저장한 revision은 빼고) — 목록 순서로 하나씩 하고 실패하면 그 학생에서 멈춘다.
  Future<void> _applyBulk(_BoardView view) {
    final defer = _deferActions;
    final commitIds = {for (final entry in view.bulkTargets) entry.id};
    final deferIds = defer == null
        ? const <String>{}
        : {
            for (final entry in scanReviewDeferTargets(
              view.active,
              saved: {
                for (final entry in view.entries)
                  if (_saved(entry)) entry.id,
              },
            ))
              entry.id,
          };
    return _applyEntries(
      [
        for (final entry in view.entries)
          if (commitIds.contains(entry.id) || deferIds.contains(entry.id))
            entry,
      ],
      true,
      deferIds: deferIds,
    );
  }

  /// R-91 `검증된 n명 모두 저장`: 검증된 새 학생을 목록 순서로 하나씩 승인 → commit 한다(보드가 따로 재검증하지 않는다 —
  /// 승인이 백엔드에서 다시 검증한다, MMC 12-03 23:54 · CM 12-04 00:50). 이 단추가 사용자 확인이다(11-26 F9와 같은 잣대).
  /// 승인 응답이 검증되지 않은 학생은 저장하지 않고 확인 필요로 남기며, 실패하면 그 학생에서 멈춘다.
  Future<void> _saveVerified(_BoardView view) async {
    final targets = view.verifiedNew;
    if (targets.isEmpty || _applying) return;
    final start = _startRevision;
    if (start == null) {
      setState(() => _notice = '적용에 필요한 저장소 상태가 없습니다.');
      return;
    }
    final ids = [for (final entry in targets) entry.id];
    final names = {for (final entry in targets) entry.id: _entryName(entry)};
    setState(() {
      _progress = _ApplyProgress(
        bulk: true,
        verified: true,
        total: targets.length,
        done: 0,
      );
      _outcome = null;
      _notice = null;
      _busyLocal.addAll(ids);
      for (final id in ids) {
        _applyErrors.remove(id);
      }
    });
    Future<ScanReviewApplyRun> save() => runScanReviewVerifiedSave(
      candidates: [for (final entry in targets) entry.candidate],
      startRevision: start,
      actions: widget.actions,
      stillVerified: (candidate) => scanReviewVerifiedNew(
        scanReviewEntryFor(
          candidate,
          current: widget.currentStudents[scanStudentId(candidate)],
        ),
      ),
      isActive: () => mounted,
      onStep: (done, _) {
        if (!mounted) return;
        setState(
          () => _progress = _ApplyProgress(
            bulk: true,
            verified: true,
            total: targets.length,
            done: done,
          ),
        );
      },
    );
    // ㉓ 7 D: 묶음 동안 현재값 다시 읽기는 끝에 한 번만(actions가 지원할 때).
    final Object actions = widget.actions;
    final run = actions is ScanStudentReviewBatchActions
        ? await actions.batch(save)
        : await save();
    if (!mounted) return;
    final failed = run.failed;
    setState(() {
      _progress = null;
      _busyLocal.removeAll(ids);
      _applied.addAll(run.appliedIds);
      if (run.appliedIds.isNotEmpty) _chainRevision = run.repositoryRevision;
      if (failed != null) {
        _applyErrors[failed.id] = '저장 실패: ${run.error}';
      }
      _outcome = _ApplyOutcome(
        bulk: true,
        verified: true,
        applied: _studentCount(run.appliedIds, targets),
        remaining: _studentCount(run.remainingIds, targets),
        rejected: _studentCount(run.rejectedIds, targets),
        failedName: failed == null ? null : names[failed.id],
        error: run.error,
      );
    });
  }

  Future<void> _applyEntries(
    List<ScanReviewEntry> targets,
    bool bulk, {
    Set<String> deferIds = const {},
  }) async {
    if (targets.isEmpty || _applying) return;
    final start = _startRevision;
    if (start == null) {
      setState(() => _notice = '적용에 필요한 저장소 상태가 없습니다.');
      return;
    }
    final ids = [for (final entry in targets) entry.id];
    final names = {for (final entry in targets) entry.id: _entryName(entry)};
    final revisions = {
      for (final entry in targets) entry.id: entry.candidate.revision,
    };
    final commits = targets.length - deferIds.length;
    setState(() {
      _progress = _ApplyProgress(
        bulk: bulk,
        total: targets.length,
        done: 0,
        commits: commits,
      );
      _outcome = null;
      _notice = null;
      _busyLocal.addAll(ids);
      for (final id in ids) {
        _applyErrors.remove(id);
      }
    });
    final run = await runScanReviewSequentialApply(
      candidates: [for (final entry in targets) entry.candidate],
      startRevision: start,
      actions: widget.actions,
      deferIds: deferIds,
      deferActions: _deferActions,
      isActive: () => mounted,
      onStep: (done, _) {
        if (!mounted) return;
        setState(
          () => _progress = _ApplyProgress(
            bulk: bulk,
            total: targets.length,
            done: done,
            commits: commits,
          ),
        );
      },
    );
    if (!mounted) return;
    final failed = run.failed;
    setState(() {
      _progress = null;
      _busyLocal.removeAll(ids);
      _applied.addAll(run.appliedIds);
      for (final id in run.deferredIds) {
        final revision = revisions[id];
        if (revision != null) _deferredLocal[id] = revision;
      }
      if (run.appliedIds.isNotEmpty || run.deferredIds.isNotEmpty) {
        _chainRevision = run.repositoryRevision;
      }
      if (failed != null) {
        _applyErrors[failed.id] = deferIds.contains(failed.id)
            ? '검토 대기 저장 실패: ${run.error}'
            : '적용 실패: ${run.error}';
      }
      _outcome = _ApplyOutcome(
        bulk: bulk,
        applied: _studentCount(run.appliedIds, targets),
        remaining: _studentCount(run.remainingIds, targets),
        deferred: _studentCount(run.deferredIds, targets),
        failedName: failed == null ? null : names[failed.id],
        error: run.error,
      );
    });
    // F3c-2: 한 번에 적용(3단계)이 실패 없이 끝났다.
    if (bulk && failed == null && run.appliedIds.isNotEmpty) {
      TutorialHooksScope.emit(context, TutorialSignals.studentReviewApplied);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view();
    // F3c-11: 프라나 04 · 3단계 카드가 이 보드가 그린 수를 쓴다(분류 버튼 · 일괄 행과 같은 값).
    TutorialHooksScope.factsOf(context)?.reportStudentReview(
      TutorialStudentReviewCounts(
        changed: view.counts[ScanReviewFilter.changed] ?? 0,
        newStudents: view.counts[ScanReviewFilter.newStudent] ?? 0,
        uncertain: view.counts[ScanReviewFilter.needsReview] ?? 0,
        applicable: view.bulkTargets.length,
      ),
    );
    return BaModal(
      controller: _discardModal,
      scrim: BaScrim.scan,
      label: '후보 폐기',
      builder: (context) => _DiscardPanel(
        name: _discardTarget == null ? '—' : _name(_discardTarget!.studentId),
        onCancel: () {
          _discardModal.close();
          setState(() => _discardTarget = null);
        },
        onConfirm: _confirmDiscard,
      ),
      child: Semantics(
        container: true,
        label: '학생 스캔 결과 검토',
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            // 시안 그리기 순서: 가운데 → 오른쪽.
            return Stack(
              key: const ValueKey('scan-review-board'),
              children: [
                Positioned.fill(
                  child: ScanSectionMotion(
                    slot: ScanSectionSlot.center,
                    child: _ListSection(size: size, board: this, view: view),
                  ),
                ),
                Positioned.fill(
                  child: ScanSectionMotion(
                    slot: ScanSectionSlot.right,
                    child: _DetailSection(size: size, board: this, view: view),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 폐기 확인(시안에 그림이 없어 기존 workspace 문구 그대로, 키트 모달).
class _DiscardPanel extends StatelessWidget {
  const _DiscardPanel({
    required this.name,
    required this.onCancel,
    required this.onConfirm,
  });

  final String name;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => BaModalPanel.dialog(
    width: 380,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '후보 폐기',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: kitDisplayStyle(AppType.titleSize),
        ),
        const SizedBox(height: 10),
        Text(
          '$name 스캔 후보를 폐기합니다. 확정된 현재값은 변경되지 않습니다.',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.bodySize, color: _muted, height: 1.4),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TonalButton(
              key: const ValueKey('scan-review-discard-cancel'),
              label: '취소',
              variant: TonalButtonVariant.ghost,
              height: 34,
              onPressed: onCancel,
            ),
            const SizedBox(width: 8),
            TonalButton(
              key: const ValueKey('scan-review-discard-confirm'),
              label: '폐기',
              variant: TonalButtonVariant.danger,
              height: 34,
              onPressed: onConfirm,
            ),
          ],
        ),
      ],
    ),
  );
}

/// 학생 카드(시안 `.stucard`): 사선 카드 바탕 + 초상. 초상이 없으면 바탕만.
class _StudentCard extends StatelessWidget {
  const _StudentCard({
    required this.studentId,
    required this.size,
    this.portrait = true,
  });

  final String studentId;
  final Size size;

  /// false면 초상 없이 바탕만(미식별 학생, X2S D3 — 초상이 없는 학생과 같은 모양).
  final bool portrait;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: AssetImageGrid(
      items: [
        const AssetImageGridItem(
          asset: 'assets/studio_features/square.png',
          column: 0,
          row: 0,
          edgeCropFraction: 0.11,
          clipPathBuilder: studentGridCardPath,
          outlineColor: Colors.white,
          outlineWidthFraction: 1 / 84,
        ),
        if (portrait)
          AssetImageGridItem(
            asset: 'assets/student_portraits/$studentId.png',
            column: 0,
            row: 0,
            scale: 0.98,
            clipRadiusFraction: 0.12,
            alphaThreshold: 0.04,
          ),
      ],
    ),
  );
}

/// 값 칩(시안 `레벨 85 → 90`, 바탕 흰 .05).
class _ValueChip extends StatelessWidget {
  const _ValueChip({required this.chip, this.prefix});

  final ScanReviewChip chip;

  /// 첫 칩 앞 글자(시안 `같이 바뀜 · `).
  final String? prefix;

  @override
  Widget build(BuildContext context) => Container(
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: const BoxDecoration(
      color: _chipFill,
      borderRadius: BorderRadius.all(Radius.circular(5)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${prefix ?? ''}${chip.label}',
          maxLines: 1,
          style: _body(AppType.popoverBodySize, color: _muted),
        ),
        const SizedBox(width: 6),
        Text(
          chip.beforeText,
          maxLines: 1,
          style: _body(AppType.popoverBodySize, color: _muted),
        ),
        const SizedBox(width: 4),
        Text('→', style: _body(AppType.captionSize, color: _muted)),
        const SizedBox(width: 4),
        Text(
          chip.afterText,
          maxLines: 1,
          style: _body(AppType.popoverBodySize, weight: AppType.bold),
        ),
      ],
    ),
  );
}

/// 자리가 [minWidth]보다 좁으면 그 폭으로 배치하고 넘친 부분을 자른다(스캔 탭 `_MinBox`와 같은 규칙).
class _MinBox extends StatelessWidget {
  const _MinBox({required this.minWidth, required this.child});

  final double minWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (!constraints.hasBoundedWidth || constraints.maxWidth >= minWidth) {
        return child;
      }
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: minWidth,
          maxWidth: minWidth,
          child: child,
        ),
      );
    },
  );
}

/// 폴백 crop PNG(base64). 없거나 읽을 수 없으면 null.
Uint8List? _cropBytes(ScannerFieldEvidence evidence) {
  final encoded = evidence.details?['crop_png_base64'];
  if (encoded is! String || encoded.isEmpty) return null;
  try {
    return base64Decode(encoded);
  } on FormatException {
    return null;
  }
}
