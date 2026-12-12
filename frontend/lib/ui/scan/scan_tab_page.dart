// 새 스캔 탭(FE8-g1, 시안 Scan · Scan-Items, FD-140 · FD-149 · FD-151 · FD-155).
//
// 시작 전에는 3섹션 고르기 화면([ScanPickWorkspace])이고, 진행(시작 중 · 진행 · 일시정지 · 중지 요청 중)과 검토 대기(끝났고
// 적용하지 않은 후보)에는 지금 [ScanPage]의 진행 · 검토 화면을 그대로 보인다(FE8-g3~g5 전까지, 내부 동작 변경 0). 판단은
// 머리글 칩 · 탭 점과 같은 [ScanHeaderStatus]라서 칩 · 토스트를 누르면 같은 화면이 열린다(FE8-f2). 검토까지 마치면 고르기로
// 돌아온다. 학생 진행만은 새 진행 3섹션([ScanRunWorkspace], FE8-g2 · 시안 Scan-Student-Run)이다 — 세션은 셸 소유라 다른 탭에
// 다녀와도 같은 진행 화면이고, 끝나면 위 규칙대로 검토 대기(결과 있음) 또는 고르기(결과 없음)다.
// 학생 검토 대기(끝났고 적용 · 폐기하지 않은 학생 후보)는 학생 결과 검토 보드([ScanStudentReviewBoard], FE8-g4 · 시안
// Scan-Student-Review)다. 보드는 가운데 · 오른쪽 섹션만 그리므로 왼쪽 레일([ScanRailWorkspace])은 고르기 · 진행과 같은
// 자리에 이 화면이 둔다. 보드의 적용 · 재검증 · 보류 · 폐기는 셸 소유 컨트롤러로 간다([ScanReviewBoardControllerActions]).
// 이 탭의 [ScanPage]는 학생 검토(기존 workspace)를 그리지 않는다(마운트 해제, FE8-g4b).
// 아이템 검토 대기(끝난 아이템 세션 · 큐에 적용 · 폐기하지 않은 후보)는 아이템 결과 검토 보드([ScanItemReviewBoard], FE8-g5 ·
// 시안 Scan-Item-Review)다. 보드는 큐의 모든 종류를 종류 탭으로 합쳐 보이고(FD-143 (a)), 부분 적용 · 미식별 지정은 셸 소유
// 컨트롤러로 간다([ScanItemReviewBoardControllerActions], FD-146 · FD-153). 이 탭의 [ScanPage]는 아이템 검토도 그리지 않는다
// (FE8-g5b) — 전술 로비 검토만 남는다. 학생 · 아이템 보드가 함께 남으면 지금 보이는 세션(가장 최근에 끝난 실행, 또는 레일 최근
// 스캔 행으로 연 기록)의 보드를 보이고, 다른 쪽은 레일 행으로 연다. 보이는 기록에 남은 후보가 없고 끝난 아이템 큐에 남았으면 아이템
// 보드다. 두 보드 옆 레일에는 `다시 스캔` · `결과 다시 읽기`(예전 Retry · Recover snapshot)를 둔다.
// SEV1: 세션 화면인데 남은 후보가 없는 끝난 아이템 · 학생 세션(모두 적용한 기록을 다시 열었다 등)도 그 보드의 끝 상태(종류 칩 ·
// 신고 · 빈 목록)다. 이 탭의 [ScanPage]가 보이는 것은 전술 로비 · 아이템 진행 · 종류를 만들 수 없는 아이템 기록뿐이다.
//
// [ScanPage]는 고르기 화면 동안에도 Offstage로 붙여 둔다: 계정 패널이 컨트롤러에 계정을 넘기고(시작 전제), 셸 · 테스트가
// 컨트롤러를 그 화면에서 찾는다(FE8-f1 · f2와 같은 경로). 고르기 화면은 컨트롤러의 고르기 값만 바꾸고, 시작은
// [ScanSessionController.startPick](지금 시작 동작 그대로)이다.
//
// 아이템 차례 스캔(FE8-g3, FD-143 (a))은 큐가 끝날 때까지 진행이다(진행 창이 플래너를 덮는다 — 그동안은 [ScanPage]).
//
// 미연결이면(앱 전역 게임 창 연결이 없으면) 시작이 막히고 오른쪽 섹션 자리에 홈과 같은 창 선택 패널이 붙는다(FD-155).
// 취소하면 접고, 연결이 다시 끊기면 다시 붙인다. `게임 창 다시 선택` · 준비 상태 게임 창 행도 같은 패널을 연다.
// 종류별 마지막 스캔은 FB-2b `repository.history.scan_latest`(by_kind)를 고르기 화면이 보일 때 읽는다(실패하면 '—').
//
// X5U 스캔 신고(시안 Scan-Report-Band · Scan-Report-Dialog, contracts/scan-report-v1): 학생 · 아이템 결과 검토 보드가 보이고
// 지금 세션(가장 최근에 끝난 실행 또는 레일로 연 기록)이 끝난 학생 · 인벤토리 세션이면 `scanner.report.summary`를 한 번 읽는다.
// 문제 칸(폴백 + 확정 못 함 + 못 읽은 칸)이 있으면 보드 위에 띠를, 읽기만 성공하면 머리 `스캔 문제 신고` 버튼을 둔다(0칸 =
// 조용한 진입). 요약을 읽지 못하면(모르는 세션 · 연결 끊김) 둘 다 없다. 튜토리얼 임시 계정이면 띄우지 않는다. 버튼은 신고
// 창을 연다. 아이템 큐 여러 종류는 지금 세션(마지막 종류) 하나만 신고한다.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/app_clock.dart';
import '../../services/app_service.dart';
import '../../services/asset_preparation_service.dart';
import '../../services/repository_service.dart';
import '../../services/scan_report_file.dart';
import '../../services/scanner_service.dart';
import '../pages/scan_page.dart';
import 'connected_target_controller.dart';
import 'item_review/scan_item_review_board.dart';
import 'report/scan_report_band.dart';
import 'report/scan_report_controller.dart';
import 'report/scan_report_modal.dart';
import 'report/scan_report_panel.dart' show scanReportCandidateLabel;
import 'review/scan_student_review_board.dart';
import 'scan_header_progress.dart' show scanCandidateKey;
import 'scan_item_review_board_adapter.dart';
import 'scan_pick_logic.dart';
import 'scan_reasons.dart' show scanEndReasonFor, scanReadinessDiagnosticFor;
import 'scan_resolution_prepare.dart';
import 'scan_review_board_adapter.dart';
import 'scan_run_logic.dart';
import 'scan_section_motion.dart';
import 'scan_session_controller.dart';
import 'scan_tab_sections.dart';
import '../tutorial/tutorial_script.dart';
import '../tutorial_targets/tutorial_hooks.dart';

/// FB-2b by_kind 한 쪽 최대 행 수와 따라갈 쪽 수(넘으면 거기까지 읽은 값으로 그린다).
const _lastScanPageLimit = 200;
const _lastScanMaxPages = 10;

/// FB-2b `resource_keys` 한 번 상한(아이템 결과 검토 보드의 `n일 전 스캔`, FD-147).
const _itemLastScanChunk = 256;

class ScanTabPage extends StatefulWidget {
  const ScanTabPage({
    super.key,
    required this.service,
    required this.controller,
    required this.onCandidateHandoff,
    this.connectedTarget,
    this.active = true,
    this.appliedElsewhere = const {},
    this.onOpenStudents,
    this.reportFiles = const NativeScanReportFileService(),
  });

  final AppService service;

  /// 셸 소유 스캔 세션(FE8-f1). 이 화면은 dispose하지 않는다.
  final ScanSessionController controller;

  /// 진행 · 검토 화면([ScanPage])의 후보 인계(셸 콜백).
  final void Function(ScannerSession session, ScannerCandidate candidate)
  onCandidateHandoff;

  /// 앱 전역 게임 창 연결(FE8-d). 없으면 창 선택 패널을 붙이지 않는다.
  final ConnectedTargetController? connectedTarget;

  /// 스캔 탭이 보이는가. 보일 때만 창 선택 패널을 붙이고 마지막 스캔을 읽는다.
  final bool active;

  /// 학생 · 인벤토리 탭에서 적용한 후보(`scanCandidateKey`). 검토 대기 판단에서 뺀다.
  final Set<String> appliedElsewhere;

  /// 진행 화면 `학생 탭으로 이동`. 없으면 그 버튼을 끈다(셸 연결은 app_shell 몫, FE8-g2 status 요청).
  final VoidCallback? onOpenStudents;

  /// X5U 신고 ZIP 저장 대화상자(시험은 가짜 저장 위치).
  final ScanReportFileService reportFiles;

  @override
  State<ScanTabPage> createState() => _ScanTabPageState();
}

class _ScanTabPageState extends State<ScanTabPage>
    with SingleTickerProviderStateMixin {
  late ScanSessionController _controller;

  /// SC1 C1: 섹션 입장 · 퇴장(셸은 이 탭을 통째로 옮기지 않는다, [ScanSectionMotion]).
  late final AnimationController _motion = AnimationController(
    vsync: this,
    value: 1,
  )..addStatusListener(_motionStatusChanged);
  var _motionPhase = ScanSectionMotionPhase.settled;

  /// ㉓ 피드백 5: 고르기 화면 학생 칸 그림 씨앗. 탭에 들어올 때마다 올린다(홈 스캔 팝업이 열 때마다 바꾸는 것과 같다).
  var _pictureSeed = 0;

  /// `게임 창 다시 선택` 등으로 연 창 선택 패널.
  bool _panelRequested = false;

  /// 미연결일 때 저절로 붙은 패널을 취소로 접었다. 연결이 다시 끊기면 푼다.
  bool _panelDismissed = false;
  bool _wasConnected = false;

  /// "학생 스캔 시작" 신호를 낸 세션(F3c-2 — 세션마다 한 번).
  String? _startedSignalSession;
  ScanTabView? _lastView;

  ({ScanLastScan student, Map<InventoryScanProfile, ScanLastScan> items})?
  _lastScans;
  String? _lastScansProfileId;
  bool _lastScansStale = true;
  var _lastScansGeneration = 0;

  /// 아이템 결과 검토 보드의 resource key → `n일 전 스캔`(FB-2b by_resource_key). 읽기 전 · 실패 · 스캔 없음이면 없음('—').
  Map<String, String> _itemLastScans = const {};
  String? _itemLastScansFor;
  var _itemLastScansGeneration = 0;

  /// X5U: 지금 끝난 세션의 신고 요약(`id:generation` 열쇠). 읽기 전 · 실패면 null. 닫은 띠는 세션마다 기억한다.
  ScannerReportSummary? _reportSummary;
  String? _reportSummaryFor;
  var _reportSummaryGeneration = 0;
  final Set<String> _reportBandDismissed = {};
  final ScanReportLauncher _report = ScanReportLauncher();

  /// R-28: 이미 띄운 해상도 차단(같은 차단은 한 번만 묻는다) · 대화상자가 열려 있는가.
  ScanResolutionBlock? _shownResolutionBlock;
  bool _resolutionDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller..addListener(_controllerChanged);
    _controller.ensureStarted();
    _wasConnected = _connected;
    // 처음부터 보이는 탭이면 제자리, 숨은 채 만들어졌으면 들어올 때까지 화면 밖이다.
    if (!widget.active) _motionPhase = ScanSectionMotionPhase.exiting;
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadLastScans());
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeLoadItemLastScans(),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeLoadReportSummary(),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeLoadPendingReview(),
    );
  }

  @override
  void didUpdateWidget(covariant ScanTabPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_controllerChanged);
      _controller = widget.controller..addListener(_controllerChanged);
      _controller.ensureStarted();
      _lastScansStale = true;
    }
    if (widget.active && !oldWidget.active) {
      _lastScansStale = true;
      _panelRequested = false;
      _pictureSeed += 1;
      // R-28: 홈 팝업 등 탭 밖에서 시작이 막혔으면 탭에 들어올 때 묻는다.
      _maybeShowResolutionDialog();
    }
    if (widget.active != oldWidget.active) {
      _startMotion(entering: widget.active);
    }
    _trackView();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadLastScans());
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeLoadItemLastScans(),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeLoadReportSummary(),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeLoadPendingReview(),
    );
  }

  /// C1: 탭에 들어오면 섹션이 제 방향에서 들어오고, 떠나면 반대 방향으로 빠진다. 애니메이션 끄기면 바로.
  void _startMotion({required bool entering}) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      _motion.value = 1;
      _motionPhase = entering
          ? ScanSectionMotionPhase.settled
          : ScanSectionMotionPhase.exiting;
      return;
    }
    _motionPhase = entering
        ? ScanSectionMotionPhase.entering
        : ScanSectionMotionPhase.exiting;
    _motion
      ..duration = entering
          ? ScanSectionMotionTimeline.entryTotal
          : ScanSectionMotionTimeline.exit
      ..forward(from: 0);
  }

  void _motionStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    if (_motionPhase == ScanSectionMotionPhase.entering) {
      setState(() => _motionPhase = ScanSectionMotionPhase.settled);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _lastScansGeneration += 1;
    _itemLastScansGeneration += 1;
    _reportSummaryGeneration += 1;
    _controller.removeListener(_controllerChanged);
    _report.dispose();
    super.dispose();
  }

  bool get _connected =>
      widget.connectedTarget?.isConnected ?? _controller.selectedTarget != null;

  void _controllerChanged() {
    if (!mounted) return;
    final connected = _connected;
    setState(() {
      // 연결이 끊기면 저절로 붙는 패널을 다시 허락한다.
      if (_wasConnected && !connected) _panelDismissed = false;
      _wasConnected = connected;
      _trackView();
    });
    _maybeLoadLastScans();
    _maybeLoadItemLastScans();
    _maybeLoadReportSummary();
    _maybeLoadPendingReview();
    _emitStudentStarted();
    _maybeShowResolutionDialog();
  }

  /// R-28: 시작이 해상도 때문에 막히면(인식 자료 미준비 · 16:9 아님) 준비 대화상자를 한 번 띄운다. 준비가 끝나 '다시 스캔'을
  /// 누르면 같은 대상 · 옵션으로 다시 시작한다(자동 재시도 없음). 닫으면 차단 문구는 진행 각주에 그대로 남는다.
  /// R-46: 1.0 미지원 크기면 준비 단추 · 진행 줄 없이 안내 · '다시 스캔'(늘 켬) · '닫기'만 둔다.
  void _maybeShowResolutionDialog() {
    final block = _controller.resolutionBlock;
    if (block == null) {
      _shownResolutionBlock = null;
      return;
    }
    if (!widget.active ||
        _resolutionDialogOpen ||
        identical(block, _shownResolutionBlock)) {
      return;
    }
    _shownResolutionBlock = block;
    _resolutionDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _resolutionDialogOpen = false;
        return;
      }
      final service = widget.service;
      final events = service.assetPreparation;
      // R-46: 1.0 미지원 크기는 준비할 것이 없다 — 준비 컨트롤러 · 제목 없이 안내 문구 · '다시 스캔' · '닫기'만 둔다.
      // R-101: 배율 거절도 준비할 것이 없다 — 같은 꼴.
      final sizeOnly =
          block.kind == ScanResolutionBlockKind.unsupportedSize ||
          block.kind == ScanResolutionBlockKind.unsupportedScale;
      final prepare =
          !sizeOnly &&
              events != null &&
              service is AssetInventoryTitlesPreparation
          ? ScanResolutionPrepareController(
              events,
              service as AssetInventoryTitlesPreparation,
            )
          : null;
      final retry = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('scan-resolution-dialog'),
          title: sizeOnly ? null : const Text('인식 자료 준비'),
          content: SizedBox(
            width: 520,
            child: ScanResolutionPreparePanel(
              block: block,
              controller: prepare,
              onRetryScan: () => Navigator.pop(context, true),
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('scan-resolution-close'),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('닫기'),
            ),
          ],
        ),
      );
      prepare?.dispose();
      _resolutionDialogOpen = false;
      if (retry == true && mounted) {
        unawaited(_controller.retryAfterResolutionPrepared());
      }
    });
  }

  /// X2S D2: 고르기 화면이 보이면 지금 계정의 검토 대기 수를 읽는다(읽기 · 재사용 · 늦은 응답 규칙은 컨트롤러 몫).
  void _maybeLoadPendingReview() {
    if (!mounted || !widget.active) return;
    if (scanTabViewFor(
          _controller,
          appliedElsewhere: widget.appliedElsewhere,
        ) !=
        ScanTabView.pick) {
      return;
    }
    _controller.maybeLoadPendingReview();
  }

  /// X5U: 신고할 수 있는 지금 세션(끝난 학생 · 인벤토리, 신고 서비스 있음, 임시 계정 아님). 아니면 null. X2S 복원 세션은
  /// 스캔 실행이 아니라 신고하지 않는다.
  ScannerSession? get _reportSession {
    final session = _controller.session;
    if (session == null ||
        _controller.stage != ScanSessionStage.terminal ||
        session.kind == ScannerKind.tacticalLobby ||
        widget.service is! ScannerReportService ||
        _controller.profile?.isPractice == true ||
        _controller.pendingReviewShown) {
      return null;
    }
    return session;
  }

  /// 지금 세션이 바뀌면 신고 요약을 한 번 읽는다(늦은 응답은 generation으로 버린다).
  void _maybeLoadReportSummary() {
    if (!mounted) return;
    final session = _reportSession;
    final key = session == null ? null : '${session.id}:${session.generation}';
    if (key == _reportSummaryFor) return;
    _reportSummaryFor = key;
    final generation = ++_reportSummaryGeneration;
    if (_reportSummary != null) setState(() => _reportSummary = null);
    if (session == null) return;
    final service = widget.service as ScannerReportService;
    unawaited(() async {
      try {
        final summary = await service.scannerReportSummary(session);
        if (!mounted || generation != _reportSummaryGeneration) return;
        setState(() => _reportSummary = summary);
      } catch (_) {
        // 요약을 읽지 못하면 띠 · 버튼을 두지 않는다(설정 '스캔 문제 신고'는 그대로 열 수 있다).
      }
    }());
  }

  void _openReport() {
    final session = _reportSession;
    final service = widget.service;
    if (session == null || service is! ScannerReportService) return;
    final labels = _reviewLabels();
    final catalog = _controller.studentCatalog;
    _report.open(
      ScanReportController(
        service: service as ScannerReportService,
        scanner: service is ScannerService ? service as ScannerService : null,
        session: session,
        files: widget.reportFiles,
        context: scanReportContextFor(
          target: _controller.selectedTarget,
          scannerDiagnostics: ScannerReportClientDiagnostics(
            readiness: scanReadinessDiagnosticFor(_controller),
          ),
        ),
      ),
      scopeLabel: session.kind == ScannerKind.student ? labels.scope : '아이템',
      timeLabel: labels.time,
      labelFor: (candidate) {
        final id = candidate.payload['student_id'];
        final name = id is String ? catalog[id]?.displayName : null;
        return name ?? scanReportCandidateLabel(candidate);
      },
    );
  }

  /// 보드에 넘길 신고 띠 · 머리 버튼(요약을 읽은 지금 세션만). X2R: 학생 스캔이 실패 · 중지로 끝났으면 요약을 읽기 전에도
  /// 끝 사유 띠('신고 파일 만들기')를 문제 칸 띠 대신 둔다.
  ({Widget? band, Widget? action}) _reportEntry() {
    final summary = _reportSummary;
    final key = _reportSummaryFor;
    if (key == null || _reportSession == null) {
      return (band: null, action: null);
    }
    final end = scanEndReasonFor(_controller);
    if (end != null) {
      return (
        band: _reportBandDismissed.contains(key)
            ? null
            : ScanReportBand(
                key: const ValueKey('scan-end-reason-band'),
                failedSlots: summary?.failedSlots ?? 0,
                unconfirmedCells: summary?.unconfirmedCells ?? 0,
                fallbackCells: summary?.fallbackCells ?? 0,
                message: end.line,
                actionLabel: '신고 파일 만들기',
                maxLines: 2,
                detail: end.inputStopLine,
                onReport: _openReport,
                onDismiss: () => setState(() => _reportBandDismissed.add(key)),
              ),
        action: summary == null
            ? null
            : ScanReportHeaderButton(onPressed: _openReport),
      );
    }
    if (summary == null) return (band: null, action: null);
    return (
      band: summary.problemCells > 0 && !_reportBandDismissed.contains(key)
          ? ScanReportBand(
              key: const ValueKey('scan-report-band'),
              failedSlots: summary.failedSlots,
              unconfirmedCells: summary.unconfirmedCells,
              fallbackCells: summary.fallbackCells,
              onReport: _openReport,
              onDismiss: () => setState(() => _reportBandDismissed.add(key)),
            )
          : null,
      action: ScanReportHeaderButton(onPressed: _openReport),
    );
  }

  /// F3c-2: 학생 스캔 세션이 실제로 돌기 시작했다(시작 요청이 받아들여진 뒤 running).
  void _emitStudentStarted() {
    final session = _controller.session;
    if (session == null ||
        session.kind != ScannerKind.student ||
        _controller.stage != ScanSessionStage.running ||
        _startedSignalSession == session.id) {
      return;
    }
    _startedSignalSession = session.id;
    TutorialHooksScope.emit(context, TutorialSignals.scanStudentStarted);
  }

  /// 진행 · 검토를 마치고 고르기로 돌아오면 마지막 스캔을 다시 읽게 표시한다(적용으로 바뀌었을 수 있다).
  void _trackView() {
    final view = scanTabViewFor(
      _controller,
      appliedElsewhere: widget.appliedElsewhere,
    );
    if (_lastView == ScanTabView.session && view == ScanTabView.pick) {
      _lastScansStale = true;
    }
    _lastView = view;
  }

  /// 스캔 기록 0회(F3d): FB-2b 종류별 마지막 스캔을 읽었는데 학생 · 아이템 모두 스캔 없음이고, 이 실행에서도 스캔하지 않았다.
  /// 읽기 전 · 실패(null)면 지금 화면 그대로다.
  bool get _firstScan {
    final scans = _lastScans;
    if (scans == null || _controller.recent.isNotEmpty) return false;
    bool none(ScanLastScan scan) => scan.known && scan.at == null;
    return none(scans.student) && scans.items.values.every(none);
  }

  /// 빈 상태 '스캔 시작': 사용자가 고른 종류 · 모드(오른쪽 전환의 학생 1명 등)로 시작한다. 아무것도 고르지 않았을 때만
  /// 기본 학생 전체 스캔이다(SF1 — XB 실기 01:32).
  void _startFirstScan() {
    if (_controller.pick.isNone) {
      _controller.pickStudent(StudentScanMode.full);
    }
    unawaited(_controller.startPick());
  }

  void _openPanel() {
    if (widget.connectedTarget == null) return;
    setState(() => _panelRequested = true);
  }

  void _closePanel() => setState(() {
    _panelRequested = false;
    _panelDismissed = true;
  });

  void _useTarget(ScannerTarget target) {
    final connectedTarget = widget.connectedTarget;
    if (connectedTarget != null) {
      connectedTarget.connect(target);
    } else {
      _controller.chooseTarget(target.id);
    }
    setState(() => _panelRequested = false);
  }

  /// 고르기 화면이 보이고 계정을 알면 FB-2b by_kind를 읽는다(계정이 바뀌었거나 다시 읽을 때만).
  void _maybeLoadLastScans() {
    if (!mounted || !widget.active) return;
    if (scanTabViewFor(
          _controller,
          appliedElsewhere: widget.appliedElsewhere,
        ) !=
        ScanTabView.pick) {
      return;
    }
    final profile = _controller.profile;
    if (profile == null) return;
    if (!_lastScansStale && _lastScansProfileId == profile.id) return;
    _lastScansStale = false;
    _lastScansProfileId = profile.id;
    unawaited(_loadLastScans(profile.id));
  }

  Future<void> _loadLastScans(String profileId) async {
    final generation = ++_lastScansGeneration;
    final service = widget.service;
    if (service is! RepositoryService) {
      setState(() => _lastScans = null);
      return;
    }
    final repository = service as RepositoryService;
    try {
      final rows = <({String kind, String? profile, String at})>[];
      var request = RepositoryHistoryScanLatestRequest(
        profileId: profileId,
        includeByKind: true,
        byKindLimit: _lastScanPageLimit,
      );
      for (var page = 0; page < _lastScanMaxPages; page += 1) {
        final result = await repository.loadRepositoryHistoryScanLatest(
          request,
        );
        if (!mounted || generation != _lastScansGeneration) return;
        rows.addAll([
          for (final scan in result.byKind)
            (
              kind: scan.scanKind,
              profile: scan.inventoryScanProfile,
              at: scan.recordedAt,
            ),
        ]);
        if (result.byKindNextAfterSequence == null) break;
        request = request.nextKindPage(result);
      }
      setState(() => _lastScans = scanLastScansFrom(rows));
    } catch (_) {
      if (!mounted || generation != _lastScansGeneration) return;
      setState(() => _lastScans = null);
    }
  }

  /// 아이템 결과 검토 보드가 보이면 보드 후보가 읽은 아이템의 마지막 스캔(FB-2b by_resource_key)을 읽는다(계정 · 아이템 묶음이
  /// 바뀔 때만).
  void _maybeLoadItemLastScans() {
    if (!mounted || !widget.active) return;
    final profile = _controller.profile;
    if (profile == null) return;
    final keys = scanItemReviewResourceKeys(_itemReviewKinds()).toList()
      ..sort();
    if (keys.isEmpty) return;
    final signature = [profile.id, ...keys].join('|');
    if (signature == _itemLastScansFor) return;
    _itemLastScansFor = signature;
    unawaited(_loadItemLastScans(profile.id, keys));
  }

  Future<void> _loadItemLastScans(String profileId, List<String> keys) async {
    final generation = ++_itemLastScansGeneration;
    final service = widget.service;
    if (service is! RepositoryService) {
      setState(() => _itemLastScans = const {});
      return;
    }
    final repository = service as RepositoryService;
    final now = appClockNow(widget.service);
    try {
      final labels = <String, String>{};
      for (var start = 0; start < keys.length; start += _itemLastScanChunk) {
        final end = start + _itemLastScanChunk < keys.length
            ? start + _itemLastScanChunk
            : keys.length;
        final result = await repository.loadRepositoryHistoryScanLatest(
          RepositoryHistoryScanLatestRequest(
            profileId: profileId,
            resourceKeys: keys.sublist(start, end),
          ),
        );
        if (!mounted || generation != _itemLastScansGeneration) return;
        for (final row in result.byResourceKey) {
          final recordedAt = row.latestScan?.recordedAt;
          final at = recordedAt == null ? null : DateTime.tryParse(recordedAt);
          if (at == null) continue;
          labels[row.resourceKey] = '${scanWhenText(at, now, clock: false)} 스캔';
        }
      }
      setState(() => _itemLastScans = labels);
    } catch (_) {
      if (!mounted || generation != _itemLastScansGeneration) return;
      setState(() => _itemLastScans = const {});
    }
  }

  /// 아이템 결과 검토 보드의 종류(고르기 · 진행이거나 학생 보드가 보이면 빈 목록).
  List<ScanItemReviewKind> _itemReviewKinds() {
    final view = scanTabViewFor(
      _controller,
      appliedElsewhere: widget.appliedElsewhere,
    );
    if (view != ScanTabView.session ||
        scanRunVisible(_controller) ||
        scanReviewStudentCandidates(
          _controller,
          appliedElsewhere: widget.appliedElsewhere,
        ).isNotEmpty) {
      return const [];
    }
    return scanItemReviewKindsFor(
      _controller,
      appliedElsewhere: widget.appliedElsewhere,
    );
  }

  /// 학생 결과 검토 보드 제목 칩의 범위 · 시각(시각은 이 컨트롤러로 시작한 세션만, 아니면 '—').
  ({String scope, String? time}) _reviewLabels() {
    final session = _controller.namedReadParent ?? _controller.session;
    final mode = session?.studentScanMode ?? _controller.studentScanMode;
    final startedAt = session == null
        ? null
        : _controller.recentDetail(session)?.startedAt;
    return (
      scope: mode == StudentScanMode.full ? '학생 전체' : '학생 1명',
      time: startedAt == null
          ? null
          : scanWhenText(startedAt, appClockNow(widget.service)),
    );
  }

  @override
  Widget build(BuildContext context) => ScanSectionMotionScope(
    animation: _motion,
    phase: _motionPhase,
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    final view = scanTabViewFor(
      _controller,
      appliedElsewhere: widget.appliedElsewhere,
    );
    final sessionShown = view == ScanTabView.session;
    final namedRows = _controller.namedReadRows;
    final needsControl =
        _controller.control == ScannerControlState.paused ||
        _controller.canAnswerInputSection;
    final runShown =
        sessionShown &&
        scanRunVisible(_controller) &&
        (namedRows == null || needsControl);
    final studentReview = sessionShown && !runShown
        ? namedRows
                  ?.where(
                    (c) =>
                        !widget.appliedElsewhere.contains(scanCandidateKey(c)),
                  )
                  .toList() ??
              scanReviewStudentCandidates(
                _controller,
                appliedElsewhere: widget.appliedElsewhere,
              )
        : const <ScannerCandidate>[];
    final reviewShown = studentReview.isNotEmpty;
    // R-89 ②: 신청한 아이템 세션이 게임 입력을 끝냈고(`input_finished`) 아직 끝나지 않았으면 옛 개발 화면 대신 '분석 중' 보드다.
    // ㉓ B4: 진행 창이 떠 있으면(분석이 끝날 때까지 그대로다) 보드를 띄우지 않는다 — 진행 창을 붙이지 못한 때만 보인다.
    final analyzing = _controller.inventoryInputFinished;
    final analyzingShown =
        sessionShown &&
        !runShown &&
        !_controller.companionActive &&
        _controller.inventoryAnalyzing &&
        analyzing != null;
    final itemKinds = sessionShown && !runShown && !reviewShown
        ? _itemReviewKinds()
        : const <ScanItemReviewKind>[];
    // SEV1: 남은 후보가 없는 끝난 세션(모두 적용 · 후보 0)도 옛 개발용 ScanPage 대신 그 종류의 보드 끝 상태다. 아이템 세션은
    // 종류 칩 · 신고와 빈 목록, 학생 세션은 빈 후보 학생 보드다. 전술 로비 · 진행 중 아이템은 지금처럼 ScanPage다.
    final shownKind = _controller.session?.kind;
    final itemReviewShown =
        itemKinds.any((kind) => kind.candidates.isNotEmpty) ||
        (itemKinds.isNotEmpty && shownKind == ScannerKind.inventory);
    final studentEndShown =
        sessionShown &&
        !runShown &&
        !reviewShown &&
        !itemReviewShown &&
        shownKind == ScannerKind.student &&
        _controller.stage == ScanSessionStage.terminal;
    final pageShown =
        sessionShown &&
        !runShown &&
        !reviewShown &&
        !itemReviewShown &&
        !studentEndShown &&
        !analyzingShown;
    final connectedTarget = widget.connectedTarget;
    final firstScan = !sessionShown && _firstScan;
    // 빈 상태에서는 창 선택 패널이 저절로 붙지 않는다('창 찾기'가 연다, 시안 Empty-Scan).
    final panelVisible =
        widget.active &&
        connectedTarget != null &&
        (_panelRequested || (!_connected && !_panelDismissed && !firstScan));
    ScanPickView pickView({required bool panel}) => ScanPickView(
      controller: _controller,
      service: widget.service,
      now: appClockNow(widget.service),
      lastScans: _lastScans,
      appliedElsewhere: widget.appliedElsewhere,
      connectedTarget: connectedTarget,
      panelVisible: panel && panelVisible,
      onOpenPanel: panel && connectedTarget != null ? _openPanel : null,
      onClosePanel: _closePanel,
      onUseTarget: _useTarget,
      firstScan: panel && firstScan,
      onStartFirstScan:
          scanStartBlock(
                _controller,
                pick: _controller.pick.isNone
                    ? const ScanPick.student(StudentScanMode.full)
                    : null,
              ) ==
              ScanStartBlock.none
          ? _startFirstScan
          : null,
      onReport: _reportSession == null ? null : _openReport,
      pictureSeed: _pictureSeed,
    );
    return Stack(
      key: const ValueKey('scan-tab-page'),
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: !pageShown,
          child: TickerMode(
            enabled: pageShown,
            child: ScanSectionMotion(
              slot: ScanSectionSlot.center,
              child: ScanPage(
                service: widget.service,
                onCandidateHandoff: widget.onCandidateHandoff,
                controller: _controller,
                active: widget.active,
                connectedTarget: connectedTarget,
                showStudentReview: false,
                showItemReview: false,
              ),
            ),
          ),
        ),
        if (runShown)
          ScanRunWorkspace(
            key: const ValueKey('scan-run'),
            onOpenStudents: widget.onOpenStudents,
            view: pickView(panel: false),
          ),
        if (reviewShown || studentEndShown) ...[
          _reviewBoard(studentReview),
          ScanRailWorkspace(
            key: const ValueKey('scan-review-rail'),
            view: pickView(panel: false),
            sessionActions: true,
          ),
        ],
        if (analyzingShown)
          ScanItemAnalyzingBoard(
            key: const ValueKey('scan-item-analyzing'),
            kindLabel: _analyzingLabel(analyzing.profile),
            inputFinished: analyzing,
            reads: _controller.inventorySlotReads,
            catalog: _controller.inventoryCatalog,
          ),
        if (analyzingShown)
          ScanRailWorkspace(
            key: const ValueKey('scan-item-analyzing-rail'),
            view: pickView(panel: false),
          ),
        if (itemReviewShown) ...[
          _itemReviewBoard(itemKinds),
          ScanRailWorkspace(
            key: const ValueKey('scan-item-review-rail'),
            view: pickView(panel: false),
            sessionActions: true,
          ),
        ],
        if (!sessionShown)
          ScanPickWorkspace(
            key: const ValueKey('scan-pick'),
            view: pickView(panel: true),
          ),
        Positioned.fill(child: ScanReportModal(launcher: _report)),
      ],
    );
  }

  /// R-89 ②: '분석 중' 보드 제목의 종류 이름(모르는 분류 이름이면 `아이템`).
  static String _analyzingLabel(String profile) {
    for (final item in InventoryScanProfile.values) {
      if (item.wireName == profile) return scanInventoryProfileLabel(item);
    }
    return '아이템';
  }

  /// 학생 결과 검토 보드(FE8-g4b 값 연결 — 모르는 값은 보드가 '—').
  Widget _reviewBoard(List<ScannerCandidate> candidates) {
    final labels = _reviewLabels();
    final report = _reportEntry();
    final restored = _controller.pendingReviewShown;
    // X2S: 복원 보드와 스캔 보드는 같은 후보 id를 가질 수 있다 — 오가면 보드 상태(적용 · 저장 표시)를 새로 시작한다.
    return KeyedSubtree(
      key: ValueKey(restored ? 'scan-review-restored' : 'scan-review-scan'),
      child: _studentBoard(candidates, labels, report, restored),
    );
  }

  Widget _studentBoard(
    List<ScannerCandidate> candidates,
    ({String scope, String? time}) labels,
    ({Widget? band, Widget? action}) report,
    bool restored,
  ) {
    return ScanStudentReviewBoard(
      key: const ValueKey('scan-review'),
      candidates: candidates,
      currentStudents: {
        for (final student
            in _controller.repositoryState?.students ??
                const <ConfirmedStudentState>[])
          student.studentId: student,
      },
      catalog: _controller.studentCatalog,
      repositoryRevision: _controller.repositoryRevision,
      // X2S: 검토 대기를 쓸 수 있는 계정이면 보류 · 일괄 실행이 검토 대기로 저장한다(튜토리얼 임시 계정은 지금 그대로).
      actions: _controller.pendingReviewAvailable
          ? ScanReviewBoardControllerDeferActions(_controller)
          : ScanReviewBoardControllerActions(_controller),
      onNamedRead: !restored && _controller.supportsNamedRead
          ? _controller.readNamedStudent
          : null,
      canReadNamed: _controller.canReadNamedStudent,
      namedReadSource: _controller.namedReadSource,
      namedStudentId: _controller.namedStudentId,
      namedFailure: _controller.namedFailure,
      busyCandidateIds: _controller.busyCandidateIds,
      // R-102: 끊긴 엔진의 세션 후보는 잠그고 만료 안내를 보인다(아이템 보드 R-25b-UI1과 같은 글자).
      candidateErrors: {
        ..._controller.candidateErrors,
        for (final candidate in candidates)
          if (_controller.sessionExpiredOf(candidate))
            candidate.id: scanSessionExpiredText,
      },
      expiredCandidateIds: {
        for (final candidate in candidates)
          if (_controller.sessionExpiredOf(candidate)) candidate.id,
      },
      scopeLabel: restored ? '검토 대기' : labels.scope,
      timeLabel: restored ? null : labels.time,
      reportBand: report.band,
      reportAction: report.action,
      pendingReviewIds: {
        for (final candidate in candidates)
          if (_controller.isPendingReviewSaved(candidate)) candidate.id,
      },
      discardLockedIds: {
        for (final candidate in candidates)
          if (_controller.isPendingReviewLocked(candidate)) candidate.id,
      },
      // ㉕-c S4: 다시 연 결과의 이미 다룬 후보는 읽기 전용(칩 글자만).
      resolvedLabels: scanReviewResolvedLabels(_controller, candidates),
      // W1(㉖): 복원한 검토 대기 보드는 '검토 마침' 대신 레일 `검토 대기 닫기`.
      finishEnabled: !restored && _controller.namedReadSource == null,
    );
  }

  /// 아이템 결과 검토 보드(FE8-g5b 값 연결 — 모르는 값은 보드가 '—'). 계획 필요량은 스캔 탭에 활성 계획 계산이 없어 넘기지
  /// 않는다('—'). 범위 칩 시각은 이 컨트롤러로 시작한 첫 종류의 시작 시각(큐 시작)이다.
  Widget _itemReviewBoard(List<ScanItemReviewKind> kinds) {
    final slots = scanItemReviewSlotStateFor(_controller, kinds);
    final startedAt = [
      for (final kind in kinds)
        if (kind.queue.session case final session?)
          ?_controller.recentDetail(session)?.startedAt,
    ].firstOrNull;
    final report = _reportEntry();
    return ScanItemReviewBoard(
      key: const ValueKey('scan-item-review'),
      kinds: kinds,
      currentInventory: _controller.repositoryState?.inventory,
      catalog: _controller.inventoryCatalog,
      repositoryRevision: _controller.repositoryRevision,
      actions: ScanItemReviewBoardControllerActions(_controller),
      onReadDetail: _controller.readInventoryDetail,
      // B-3①: 식별된 줄의 수량 조각 그림(지원하는 서비스만).
      onLoadQuantityCrop: _controller.quantityCropAvailable
          ? _controller.loadQuantityCrop
          : null,
      unresolvedSlots: slots.slots,
      identityBusy: slots.busy,
      identityErrors: slots.errors,
      identitySkipped: slots.skipped,
      candidateErrors: slots.candidateErrors,
      lastScanLabels: _itemLastScans,
      timeLabel: startedAt == null
          ? null
          : scanWhenText(startedAt, appClockNow(widget.service)),
      reportBand: report.band,
      reportAction: report.action,
    );
  }
}

/// ㉕-c S4(CM 12-07 20:10): [candidates] 가운데 이 실행에서 이미 적용 · 폐기 · 그대로 둔 후보 → 칩 글자(보드가 그 행을 읽기
/// 전용으로 그린다). 결과 다시 읽기 · 최근 결과 다시 열기가 그 후보를 되살려도 다시 승인 · 검증 대상이 되지 않는다.
Map<String, String> scanReviewResolvedLabels(
  ScanSessionController controller,
  Iterable<ScannerCandidate> candidates,
) => {
  for (final candidate in candidates)
    if (controller.candidateResolution(candidate) case final applied?)
      candidate.id: controller.candidateKept(candidate)
          ? scanReviewResolvedKeptLabel
          : applied
          ? scanReviewResolvedAppliedLabel
          : scanReviewResolvedDiscardedLabel,
};

/// 학생 결과 검토 보드에 넘길 후보: 끝난 세션의 학생 후보 중 적용 · 폐기하지 않았고 다른 탭이 적용하지 않은 것(정렬은
/// 보드 몫). 끝나지 않았으면 빈 목록이다.
List<ScannerCandidate> scanReviewStudentCandidates(
  ScanSessionController controller, {
  Set<String> appliedElsewhere = const {},
}) {
  if (controller.stage != ScanSessionStage.terminal) return const [];
  return [
    for (final candidate in controller.candidates.values)
      if (candidate.kind == ScannerKind.student &&
          !appliedElsewhere.contains(scanCandidateKey(candidate)))
        candidate,
  ];
}
