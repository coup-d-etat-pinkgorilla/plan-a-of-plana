import 'dart:async';
import 'dart:collection';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';

import '../../services/app_service.dart';
import '../../services/foreground_grant_service.dart';
import '../../services/planning_protocol_client.dart'
    show BackendRemoteException;
import '../../services/repository_service.dart';
import '../../services/scanner_review_images.dart';
import '../../services/scanner_service.dart';
import '../../services/student_reconciliation_wire.dart'
    show studentReconciliationPayloadKey, studentReviewRequestPayload;
import '../../services/student_scan_diagnostic.dart';
import '../../services/window_dock_service.dart';
import '../widgets/account_section_cluster.dart'
    show repositoryLoadErrorText, repositoryProfileWithRevision;
import '../widgets/scan_companion_dock.dart';
import 'connected_target_controller.dart';
import 'review/scan_review_board_actions.dart' show scanReviewWriteErrorText;
import 'review/scan_review_board_logic.dart' show scanReviewRevalidateErrorText;
import 'scan_item_queue.dart';
import 'scan_student_companion.dart';
import 'scan_pick_logic.dart'
    show
        scanPickCompatibleProfiles,
        scanPickOrderedProfiles,
        scanPickToggledProfiles;
import 'scan_reasons.dart';
import 'scan_repository_sync.dart';
import 'scan_resolution_prepare.dart' show ScanResolutionBlock;

part 'scan_named_student_read.dart';

/// F2N(XB cf-handoff-v2 · wire-trace): 무이미지 배포에서 스캐너 필수 인식 자료(native catalog)가 불완전하면 백엔드가
/// 실제 스캐너를 만들기 전에 기존 스캐너 오류 `asset_manifest_invalid`로 막는다(`scanner.target.list` · 시작 등).
const scannerRecognitionAssetsMissingCode = 'asset_manifest_invalid';

/// X2R: 컨트롤러 진단 기록 줄 수.
const scanDiagnosticRecordLimit = 30;

/// X2AB: 학생 재검증을 보낼 서비스 · 세션이 없을 때 그 행 오류.
const scanRevalidateUnavailableText = '지금은 재검증할 수 없습니다 — 백엔드 연결을 확인하세요';

/// X2AB: 재검증 뒤 후보 revision이 그대로일 때 그 행 오류.
const scanRevalidateUnchangedText = '재검증 결과가 바뀌지 않았습니다';

/// R-25b-UI1: 계산 엔진(백엔드) 연결이 끊기면 그때까지의 스캔 세션은 새 엔진에 없다(`session_not_found`). 그 세션 후보의
/// 칸 지정 · 상세 확인 · 적용은 보내지 않고 이 글자를 보인다. 검토 대기에 넣은 학생은 저장소에 있어 검토 대기에서 다시 연다.
const scanSessionExpiredText =
    '계산 엔진이 다시 연결되어 이 스캔 결과는 더 바꿀 수 없습니다. 다시 스캔해 주십시오(검토 대기에 넣은 학생은 검토 대기에서 다시 엽니다)';

/// ㉕-d V4: 스캔 중 계산 엔진 연결이 끊겼을 때의 세션 글. 끊긴 엔진의 세션은 다시 뜬 엔진에 없다(R-25b-UI1). 끝의 영어 표지는
/// 진단 · 옛 시험이 찾는 말이다.
const scanBackendLostText =
    '계산 엔진 연결이 끊겨 이번 스캔은 끝나지 못했습니다. 다시 연결되면 처음부터 다시 스캔해 주십시오 (Backend disconnected)';

/// ㉕-d V4: 위 경우 학생 세션을 끝낼 때 쓰는 끝 코드([scanEndCodeText]).
const scanBackendLostCode = 'backend_disconnected';

/// 스캔 세션 단계. 이름(`name`)은 스캔 화면 칩과 dock 단계 글자로 그대로 보인다.
enum ScanSessionStage { idle, starting, running, cancelling, terminal }

/// CP1b: 학생 진행 화면 확인 패널이 보이는 입력 전용 구간 단계. 구간이 없거나 끝났으면 패널은 닫힌다(null).
enum ScanInputSectionPhase {
  /// 승인 요청(event). 승인 · 거절을 아직 보내지 않았으면 버튼이 살아 있다.
  requested,

  /// 승인 receipt(같은 lease, 아직 requested일 때만) 또는 snapshot의 arming — 손을 떼고 기다린다.
  arming,

  /// 입력 전용 구간 진행(event · snapshot만).
  active,
}

/// 스캔 탭 고르기(FE8-g1, 시안 Scan · Scan-Items). 학생 칸(전체/1명)과 아이템 칸은 상호 배타이고, 아이템은 여러 종류를
/// 고를 수 있다(FD-151 선물 포함). 아무것도 고르지 않은 상태도 있다(고른 종류 해제 · 마지막 아이템 칸 풀기).
@immutable
class ScanPick {
  const ScanPick.none()
    : studentScanMode = null,
      inventoryScanProfiles = const {};

  const ScanPick.student(StudentScanMode this.studentScanMode)
    : inventoryScanProfiles = const {};

  ScanPick.inventory(Iterable<InventoryScanProfile> profiles)
    : studentScanMode = null,
      inventoryScanProfiles = Set.unmodifiable(profiles);

  /// 학생 칸을 골랐으면 그 모드, 아니면 null.
  final StudentScanMode? studentScanMode;

  /// 고른 아이템 종류(학생 칸을 골랐으면 비어 있다).
  final Set<InventoryScanProfile> inventoryScanProfiles;

  bool get isNone => studentScanMode == null && inventoryScanProfiles.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is ScanPick &&
      other.studentScanMode == studentScanMode &&
      setEquals(other.inventoryScanProfiles, inventoryScanProfiles);

  @override
  int get hashCode => Object.hash(
    studentScanMode,
    Object.hashAllUnordered(inventoryScanProfiles),
  );
}

/// 검토 보드의 결과 적용(학생 [ScanSessionController.approveStudentCandidate] ·
/// [ScanSessionController.commitApprovedStudentCandidate], 아이템
/// [ScanSessionController.approveInventoryCandidateSubset] · [ScanSessionController.commitApprovedInventoryCandidate])을
/// 시작할 수 없을 때 던진다. [message]가 그대로 보인다.
class ScanApplyException implements Exception {
  const ScanApplyException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 최근 스캔 행이 쓰는 앱 실행 기록 보탬(FD-149 (a)): 시작 시각과 아이템 종류. [ScannerRecentSummary]에는 없는 값이라
/// 세션(id + generation)마다 컨트롤러가 기억한다.
@immutable
class ScanRecentDetail {
  const ScanRecentDetail({required this.startedAt, this.inventoryScanProfile});

  final DateTime startedAt;
  final InventoryScanProfile? inventoryScanProfile;
}

/// 스캔 세션 하나의 상태와 흐름(FE8-f1). 예전 `_ScanPageState`가 갖던 준비(창 · 인식 준비),
/// 세션 시작 · 이벤트 커서(session id + generation) · 후보(revision) · 최근 스캔 · companion dock ·
/// 학생/인벤토리 검토 흐름을 그대로 옮겼다. 화면은 이 값을 읽고 메서드를 부른다.
///
/// 셸([AppShell])이 하나를 소유해 탭을 옮겨도 세션이 살아 있다. [ScanPage]를 단독으로 쓰면 화면이 자기 것을 만든다.
/// 첫 화면이 붙을 때 [ensureStarted]로 이벤트 구독과 준비 읽기를 시작한다. [dispose] 뒤에는 알리지 않고,
/// 늦게 온 응답 · 이벤트는 버린다(다른 세션 · generation의 이벤트도 버린다).
class ScanSessionController extends ChangeNotifier {
  ScanSessionController({
    required this._service,
    this._connectedTarget,
    this.windowDockService = const WindowsWindowDockService(),
    this.studentScanDiagnosticFileService =
        const NativeStudentScanDiagnosticFileService(),
    this.now = DateTime.now,
    this.onRecentChanged,
    this.onCompanionChanged,
    this.foregroundGrantService = const WindowsForegroundGrantService(),
    this.plannerLifecycle = defaultPlannerLifecycle,
  });

  AppService _service;
  ConnectedTargetController? _connectedTarget;
  WindowDockService windowDockService;
  StudentScanDiagnosticFileService studentScanDiagnosticFileService;
  DateTime Function() now;

  /// SF1 · IFG1 · IFG2: 입력 전용 구간 승인 직전 · 아이템 세션 시작 앞(창 붙이기보다 먼저) 전경 권한을 넘길 곳(앱 = runner 채널, 시험 = 가짜).
  ForegroundGrantService foregroundGrantService;

  /// IFG3: 지금 앱 상태(진단 줄 `foreground_start` · `foreground_grant`의 `lifecycle`에만 쓴다, 시험 = 가짜). IFG4: 전경 판정에는
  /// 쓰지 않는다(runner 하나로 정한다).
  AppLifecycleState? Function() plannerLifecycle;

  /// 최근 스캔이 바뀌면 부른다(셸의 홈 최근 스캔).
  ValueChanged<List<ScannerRecentSummary>>? onRecentChanged;

  /// 아이템 진행 창(dock) 상태(FE8-g3). 진행 창을 닫으면 null.
  ValueChanged<ScanCompanionState?>? onCompanionChanged;

  AppService get service => _service;
  ConnectedTargetController? get connectedTarget => _connectedTarget;

  ScannerService? get _scanner =>
      _service is ScannerService ? _service as ScannerService : null;
  ScannerReviewQueueService? get _reviewQueue =>
      _service is ScannerReviewQueueService
      ? _service as ScannerReviewQueueService
      : null;
  RepositoryService? get _repository =>
      _service is RepositoryService ? _service as RepositoryService : null;

  /// CP1b: 입력 전용 구간 승인 · 거절을 보낼 서비스(실제 백엔드만). Mock · 튜토리얼이면 null.
  ScannerInputSectionService? get _inputSections =>
      _service is ScannerInputSectionService
      ? _service as ScannerInputSectionService
      : null;

  bool _started = false;
  bool _disposed = false;
  StreamSubscription<ScannerEvent>? _subscription;
  List<ScannerTarget> _targets = const [];
  Map<String, dynamic>? _readiness;
  RepositoryProfile? _profile;
  RepositoryState? _repositoryState;

  /// 다음 적용의 expected revision(권위값). state 응답과 commit 응답에서만 받는다. catalog summary(목록)
  /// revision은 legacy 첫 이관(+1) 전 값일 수 있으므로 쓰지 않는다(FB-1b).
  int? _repositoryRevision;
  final Map<String, ScanPendingApply> _pendingApplies = {};
  int _applyIntentSequence = 0;
  Future<void> _applyQueue = Future<void>.value();

  /// ㉓ 7 D: [deferringStateReload] 안이면 commit 성공 뒤 state를 바로 다시 읽지 않고 계정만 적어 둔다(끝에 한 번 읽는다).
  int _deferStateReloadDepth = 0;
  String? _deferredReloadProfileId;
  Map<String, StudentCatalogEntry> _studentCatalog = const {};
  List<InventoryCatalogEntry> _inventoryCatalog = const [];
  String? _targetId;
  ScannerKind _kind = ScannerKind.student;
  StudentScanMode _studentScanMode = StudentScanMode.single;
  InventoryScanProfile _inventoryScanProfile = InventoryScanProfile.techNotes;
  bool _targetsLoading = true;
  bool _readinessLoading = true;
  bool _recognitionAssetsMissing = false;

  /// R-28: 마지막 시작이 게임 창 크기 때문에 멈췄다(준비 안내 · 16:9 안내). 다음 시작에서 지운다.
  ScanResolutionBlock? _resolutionBlock;

  /// R-28: 그 시작이 아이템 차례였다면 차례 전체(다시 스캔은 같은 종류 · 순서로 다시 시작한다).
  List<InventoryScanProfile>? _resolutionQueueProfiles;
  bool _recovering = false;
  String? _targetError;
  String? _readinessError;

  /// X2R: 마지막 인식 준비 요청 실패의 짧은 사유(앱 문구). 응답을 받으면 null.
  String? _readinessFailure;

  /// X2V: 같은 실패의 신고용 오류 코드(schema 허용 목록 안 값만, 아니면 null).
  String? _readinessFailureCode;

  /// X2R: 인식 준비 읽기 차례. 늦게 온 응답은 버린다(새 읽기가 이긴다).
  int _readinessGeneration = 0;

  /// X2R: 진단 기록(인식 준비 요약 · 끝 사유, 최근 [scanDiagnosticRecordLimit]줄). 경로 · 계정 이름 · 창 제목은 넣지 않는다.
  final List<String> _diagnosticRecord = [];

  /// 진단 기록에 끝 사유를 남긴 마지막 세션(같은 끝을 두 번 남기지 않는다).
  String? _diagnosedEndKey;

  /// X2R: 끝난 세션(`id#generation`)마다 끝날 때 마지막으로 관측한 학생. 최근 기록을 바꿔 열어도 그 세션 값을 쓴다.
  final Map<String, String> _endStudents = {};

  /// X2V: 끝난 학생 세션(`id#generation`)마다 백엔드 끝 기록(`termination`). [_endStudents]와 함께 버린다.
  final Map<String, ScannerStudentTermination> _endTerminations = {};

  /// X2AD: 끝난 세션(`id#generation`)마다 백엔드 입력 실패 관측(`input_failure`). [_endTerminations]와 함께 버린다.
  final Map<String, ScannerInputFailure> _endInputFailures = {};

  /// X2V: 지금 세션 terminal 이벤트(또는 snapshot)의 끝 기록.
  ScannerStudentTermination? _termination;

  /// X2AD: 지금 세션 terminal 이벤트(또는 snapshot)의 입력 실패 관측.
  ScannerInputFailure? _inputFailure;
  String? _sessionError;

  /// ㉓(CF 12-05): 시작을 거절한 오류(고르기 화면 · 홈 팝업 한 줄 — [startRefusal]). 다음 시작에서 지운다.
  Object? _startError;

  ScanSessionStage _stage = ScanSessionStage.idle;
  ScannerSession? _session;
  final List<ScannerEvent> _pendingStartEvents = [];
  String? _phase;
  int? _progressCurrent;
  int? _progressTotal;
  String? _messageKey;
  String? _diagnostic;
  String? _outcome;
  Map<String, dynamic>? _terminalError;
  final Map<String, ScannerCandidate> _candidates = {};
  _NamedRead? _namedRead;
  final _namedRows = <String, _NamedResult>{};
  final _namedFailures = <String, String>{};
  final List<ScannerRecentSummary> _recent = [];
  final Set<String> _busyCandidateIds = {};
  final Map<String, String> _candidateErrors = {};

  /// 인벤토리 미식별 슬롯 · identity 지정 상태(FE8-g5b). 후보 열쇠(세션 · generation · id, 슬롯은 `<후보 열쇠>:<slot>`)로
  /// 둔다 — 아이템 결과 검토 보드가 큐의 모든 종류(세션이 다른 후보)를 한 번에 보이므로 지금 보이는 세션만이 아니다.
  /// 같은 후보 id가 다른 세션에 있어도 섞이지 않는다. 새 세션을 시작하면 지금 큐 밖 세션의 것은 버린다.
  final Map<String, List<ScannerUnresolvedSlot>> _unresolvedSlots = {};
  final Set<String> _unresolvedLoading = {};
  final Map<String, String> _unresolvedErrors = {};
  final Set<String> _identityBusy = {};
  final Set<String> _identitySkipped = {};
  final Map<String, String> _identityErrors = {};

  /// 아이템 부분 승인 review(FD-146)가 만든 승인 revision(후보 열쇠 → 후보, payload는 승인한 칸만). 지금 후보 · 최근 기록에는
  /// 넣지 않는다 — 다른 화면(최근 스캔 행 칩 · 투영 · 보드 칸)은 원 결과 payload로 계속 본다(FE8-g5a 발견 4). 다음 부분 승인은
  /// 이 revision에서 다시 review하고, 같은 칸이면 다시 review하지 않고 이 후보를 그대로 쓴다(같은 의도 재전송). 적용에 성공하면 버린다.
  final Map<String, ScannerCandidate> _approvedSubsets = {};
  String? _candidateNotice;
  bool _companionActive = false;
  bool _exportingStudentDiagnostic = false;
  String? _liveFeedbackStudentId;

  /// FB-10 `feedback`(field `student_id`)로 관측한 학생(최근 먼저, 같은 학생은 한 번).
  final List<String> _observedStudentIds = [];

  /// ㉕-d V2: 같은 관측의 처음 본 순서(오래된 것 먼저, 같은 학생은 한 번 — 다시 봐도 자리를 옮기지 않는다).
  final List<String> _visitedStudentIds = [];
  ScannerSession? _lastEndedSession;
  ScanPick _pick = const ScanPick.student(StudentScanMode.full);
  final Map<String, ScanRecentDetail> _recentDetails = {};

  /// 아이템 차례 스캔(FE8-g3, FD-143 (a)). 아이템 시작은 모두 큐다(한 종류면 1종 큐). 새 시작 전까지 끝난 큐를 남겨 둔다.
  ScanItemQueue? _itemQueue;
  int _itemQueueSequence = 0;

  /// 끝을 처리한(검토 열기 · 진행 창 닫기 예약) 마지막 큐 번호. 같은 큐를 두 번 처리하지 않는다.
  int? _finishedQueueId;

  /// 진행 창 끝 카드를 닫는 예약([scanItemDockCloseDelay]).
  Timer? _dockCloseTimer;

  /// 스캔 화면에서 적용(true) · 폐기(false)한 후보(세션 · generation · id). 최근 스캔 행의 "확정"을 판단한다.
  final Map<String, bool> _resolvedCandidates = {};

  /// ㉕-c S6: '그대로 두기'로 닫은 후보(세션 · generation · id). [_resolvedCandidates]에는 true(확정값 그대로 = 확정)로 같이
  /// 둔다 — 최근 스캔 행은 '확정', 다시 연 결과는 '그대로 둠'으로 보인다. 백엔드 쓰기는 없다.
  final Set<String> _keptCandidates = {};

  /// 세션 id → 시작할 때의 profile_id(X4 임시 계정 범위, [discardProfileScope]).
  final Map<String, String?> _sessionProfiles = {};

  /// FB-10a 세션 제어(진행 단계 안의 하위 상태). pause 응답의 `pauseRequested`는 수락일 뿐이고,
  /// `paused` 이벤트를 받아야 멈춘 것으로 본다.
  ScannerControlState _control = ScannerControlState.running;
  ScannerPauseReason? _pauseReason;
  bool _controlBusy = false;

  // ---- CP1b 입력 전용 구간(C안 wire v1, 학생 opt-in 세션) ----

  /// 지금 또는 가장 최근 구간. event · snapshot만 바꾼다(receipt로는 바꾸지 않는다).
  ScannerInputSection? _inputSection;

  /// 승인 receipt(accepted · arming)를 받은 lease. 같은 lease가 아직 requested일 때만 arming 문구로 보인다.
  String? _armingLeaseId;

  /// 지금 구간 단계를 처음 본 시각(참고 countdown 기준, [now]).
  DateTime? _inputSectionSince;

  /// 승인 · 거절을 이미 보낸 lease(한 lease에 한 번 — 연타 · 늦은 승인 방지). 세션이 바뀌어도 남겨 둔다(lease는 재사용 0).
  final Set<String> _answeredLeases = {};
  bool _inputAnswerBusy = false;

  /// 보낸 결정이 받아들여지지 않았거나 요청이 실패했을 때 패널 상태 글. 다음 구간 event에서 지운다.
  String? _inputSectionNotice;

  /// SF1: 승인 직전 전경 권한 전달 결과와 그 lease(같은 lease의 arming · active 패널에만 보인다).
  ({String leaseId, ForegroundGrantResult result})? _foregroundGrant;

  /// SF1: 마지막 시작 · 이어서 뒤에 마치지 못하고 끝난 입력 전용 구간(일시정지 이유 줄). `resumed`에서 지운다.
  ScannerInputSection? _endedSectionSinceRun;

  /// SF1R: 지금 세션 · generation의 최신 이어서 뒤 결과(paused event · control · snapshot). resumed · terminal · 새 시작에서
  /// 지운다. opt-in 안 한 세션은 늘 null이다.
  ScannerResumeEffect? _resumeEffect;

  // ---- X2S 학생 검토 대기(contracts/student-scan-review-v1) ----

  /// 검토 대기에 저장한 후보(후보 열쇠 → 저장한 revision). 복원 세션의 후보는 받은 revision으로 넣는다. 같은 revision이면
  /// `검토 대기`(일괄 실행 · 보류가 다시 저장하지 않고, 검토 대기 판단에서 뺀다), 열쇠가 있으면 폐기를 끈다.
  final Map<String, int> _deferredRevisions = {};

  /// 같은 의도의 검토 대기 저장 재전송(후보 자리 → 고정 요청 — 적용과 같은 규칙, 따로 둔다).
  final Map<String, ScanPendingApply> _pendingDefers = {};

  /// 마지막으로 읽은 `scanner.review.pending`(지금 계정). 백엔드는 부를 때마다 새 세션을 만들므로, 대기 행이 바뀌지 않았으면
  /// 다시 부르지 않고 이 세션을 다시 연다.
  ScannerPendingReview? _pendingReview;

  /// 복원 세션 후보의 지금 사본(id → 후보, 보드에서 고친 revision을 닫았다 다시 열어도 잃지 않는다).
  final Map<String, ScannerCandidate> _pendingReviewCandidates = {};

  /// `scanner.review.pending`으로 받은 세션(`id#generation`).
  final Set<String> _restoredSessionKeys = {};

  /// R-25b-UI1: 연결이 끊긴 때 알고 있던 세션과 `session_not_found`를 돌려받은 세션(`id#generation`). 새 엔진에는 없으므로
  /// [_sessionFor]가 null을 주고, 보드는 그 후보 칸을 잠그고 [scanSessionExpiredText]를 보인다. 새로 시작 · 복원한 세션은
  /// 새 id라 겹치지 않는다.
  final Set<String> _expiredSessionKeys = {};

  /// 대기 행이 바뀌어(이 실행의 다른 세션에서 저장 · 계정 변경 · 연결 끊김) 다시 읽어야 한다.
  bool _pendingReviewStale = true;
  bool _pendingReviewLoading = false;
  String? _pendingReviewError;
  int _pendingReviewGeneration = 0;

  /// 마지막으로 읽기를 시작한 계정. 실패해도 남겨 둬 같은 계정을 저절로 다시 읽지 않는다(알림 → 다시 읽기 → 실패 → 알림 고리).
  String? _pendingReviewReadProfileId;

  late final Map<String, ScannerCandidate> _candidatesView =
      UnmodifiableMapView(_candidates);
  late final List<ScannerRecentSummary> _recentView = UnmodifiableListView(
    _recent,
  );
  late final Set<String> _busyCandidateIdsView = UnmodifiableSetView(
    _busyCandidateIds,
  );
  late final Map<String, String> _candidateErrorsView = UnmodifiableMapView(
    _candidateErrors,
  );
  late final List<String> _observedStudentIdsView = UnmodifiableListView(
    _observedStudentIds,
  );
  late final List<String> _visitedStudentIdsView = UnmodifiableListView(
    _visitedStudentIds,
  );

  // ---- 읽기 ----

  bool get scannerAvailable => _scanner != null;
  bool get repositoryAvailable => _repository != null;
  bool get connected =>
      _service.state.value.connection == BackendConnection.connected;
  bool get recognitionReady => _readiness?['ready'] == true;

  /// F2N: 마지막 준비 읽기 · 시작이 [scannerRecognitionAssetsMissingCode]로 막혔다(필수 인식 자료가 준비되지 않아 스캐너를
  /// 만들지 않음). 다음 [refreshPreparation]이 다시 정한다.
  bool get recognitionAssetsMissing => _recognitionAssetsMissing;

  /// R-28: 창 크기 때문의 시작 차단(없으면 null).
  ScanResolutionBlock? get resolutionBlock => _resolutionBlock;

  /// ㉓(CF 12-05 · CM 18:40): 시작이 거절돼 고르기 화면에 남은 오류. 시작하지 않았거나 지금 세션이 있거나, 창 크기 ·
  /// 배율(대화상자) · 인식 자료 없음(시작 줄 상세)처럼 따로 보이는 거절이면 null.
  Object? get startRefusal {
    final error = _startError;
    if (error == null ||
        _stage != ScanSessionStage.idle ||
        _session != null ||
        _sessionError == null ||
        _isRecognitionAssetsMissing(error) ||
        ScanResolutionBlock.fromError(error) != null) {
      return null;
    }
    return error;
  }

  /// R-28: 준비가 끝난 뒤 같은 대상 · 옵션으로 다시 시작한다(XB가 그 시점의 창 크기를 다시 읽는다 — 자동 재시도 없음).
  Future<void> retryAfterResolutionPrepared() async {
    final profiles = _resolutionQueueProfiles;
    _update(() {
      _resolutionBlock = null;
      _resolutionQueueProfiles = null;
    });
    if (profiles != null && profiles.isNotEmpty) {
      await startItemQueue(profiles);
    } else {
      await start();
    }
  }

  Map<String, dynamic>? get readiness => _readiness;
  bool get readinessLoading => _readinessLoading;
  String? get readinessError => _readinessError;

  /// X2R: 인식 준비 요청 실패의 짧은 사유(앱 문구). 실패가 아니면 null.
  String? get readinessFailure => _readinessFailure;

  /// X2V: 인식 준비 요청 실패의 신고용 오류 코드(허용 목록 밖 · 실패 아님이면 null).
  String? get readinessFailureCode => _readinessFailureCode;

  /// X2R: 진단 기록(오래된 것 먼저).
  List<String> get diagnosticRecord => List.unmodifiable(_diagnosticRecord);
  List<ScannerTarget> get targets => _targets;
  bool get targetsLoading => _targetsLoading;
  String? get targetError => _targetError;
  String? get targetId => _targetId;
  ScannerTarget? get selectedTarget {
    for (final target in _targets) {
      if (target.id == _targetId) return target;
    }
    return null;
  }

  RepositoryProfile? get profile => _profile;
  RepositoryState? get repositoryState => _repositoryState;

  /// 다음 적용의 expected repository revision(권위값, FB-1b). state를 아직 읽지 못했으면 null(적용할 수 없다).
  /// commit 응답 revision을 state 다시 읽기보다 먼저 받는다.
  int? get repositoryRevision =>
      _repositoryState == null ? null : _repositoryRevision;
  Map<String, StudentCatalogEntry> get studentCatalog => _studentCatalog;
  List<InventoryCatalogEntry> get inventoryCatalog => _inventoryCatalog;
  ScannerKind get kind => _kind;
  StudentScanMode get studentScanMode => _studentScanMode;
  InventoryScanProfile get inventoryScanProfile => _inventoryScanProfile;

  ScanSessionStage get stage => _stage;
  ScannerSession? get session => _session;
  String? get sessionError => _sessionError;
  bool get recovering => _recovering;
  String? get phase => _phase;
  int? get progressCurrent => _progressCurrent;
  int? get progressTotal => _progressTotal;
  String? get messageKey => _messageKey;
  String? get diagnostic => _diagnostic;
  String? get outcome => _outcome;
  Map<String, dynamic>? get terminalError => _terminalError;
  ScannerControlState get control => _control;
  ScannerPauseReason? get pauseReason => _pauseReason;

  /// R-42: 게임 창 입력으로 잠시 멈춘 자동 재개 대기(`game_input_detected`, `session_input_v1` 세션만)인가. 이 대기에는
  /// '이어서'가 없고(입력이 그치면 백엔드가 스스로 이어 간다), '일시정지'를 누르면 사용자 일시정지로 바뀐다(수동 우선).
  /// ⑥-b: 게임 창이 뒤로 가 잠시 멈춘 자동 재개 대기(`session_input_v1` 세션의 `input_focus_changed`)도 같다 — 게임 창이
  /// 앞으로 돌아오면 백엔드가 스스로 이어 간다(`game_focus_restored`). C안 세션의 같은 사유는 '이어서' 일시정지 그대로다.
  bool get autoResumeWait =>
      _stage == ScanSessionStage.running &&
      _control == ScannerControlState.paused &&
      (_pauseReason == ScannerPauseReason.gameInputDetected || _focusWait);

  /// ⑥-b: 지금 자동 재개 대기가 게임 창 대기(`session_input_v1`의 `input_focus_changed`, ⑥-c부터 `target_minimized`도)인가.
  /// 문구가 입력 대기와 다르다.
  bool get autoResumeFocusWait => autoResumeWait && _focusWait;

  /// ⑥-c(R-42-G6C-PAIR): `session_input_v1`의 최소화는 실패도 '이어서' 일시정지도 아니다 — 백엔드가 창을 되돌려 이어 간다
  /// (`game_focus_restored`). C안 · 옛 세션의 최소화는 지금 그대로 '이어서' 일시정지다.
  bool get _focusWait =>
      (_pauseReason == ScannerPauseReason.inputFocusChanged ||
          _pauseReason == ScannerPauseReason.targetMinimized) &&
      _session?.sessionInput == true;

  /// SF1R: 지금 이어서 뒤 결과(일시정지 자리에서 받은 값). opt-in 안 한 세션 · 진행 · 끝이면 null.
  ScannerResumeEffect? get resumeEffect => _resumeEffect;
  bool get controlBusy => _controlBusy;

  /// CP1b: 지금 또는 가장 최근 입력 전용 구간(event · snapshot 권위값). 없으면 null.
  ScannerInputSection? get inputSection => _inputSection;

  /// CP1b: 확인 패널 단계. 진행 중 학생 세션에서 끝나지 않은 구간이 있을 때만 값이 있다.
  ScanInputSectionPhase? get inputSectionPhase {
    final section = _inputSection;
    if (section == null ||
        _stage != ScanSessionStage.running ||
        _session?.kind != ScannerKind.student) {
      return null;
    }
    return switch (section.state) {
      ScannerInputSectionState.requested =>
        _armingLeaseId == section.leaseId
            ? ScanInputSectionPhase.arming
            : ScanInputSectionPhase.requested,
      ScannerInputSectionState.arming => ScanInputSectionPhase.arming,
      ScannerInputSectionState.active => ScanInputSectionPhase.active,
      ScannerInputSectionState.ended => null,
    };
  }

  /// CP1b: 지금 단계를 처음 본 시각(참고 countdown). 패널이 없으면 null.
  DateTime? get inputSectionSince =>
      inputSectionPhase == null ? null : _inputSectionSince;

  /// CP1b: 참고 countdown의 전체 제한(요청 60초 · 구간 30초). arming · 패널 없음이면 null. 권한 · 만료는 서버가 정한다.
  Duration? get inputSectionLimit => switch (inputSectionPhase) {
    ScanInputSectionPhase.requested => const Duration(
      milliseconds: ScannerInputSection.requestTimeoutMs,
    ),
    ScanInputSectionPhase.active => const Duration(
      milliseconds: ScannerInputSection.maxActiveMs,
    ),
    ScanInputSectionPhase.arming || null => null,
  };

  /// CP1b: 승인 · 거절을 지금 보낼 수 있다(요청 단계 · 이 lease에 아직 안 보냄 · 지원 서비스).
  bool get canAnswerInputSection {
    final section = _inputSection;
    return section != null &&
        inputSectionPhase == ScanInputSectionPhase.requested &&
        !_answeredLeases.contains(section.leaseId) &&
        !_inputAnswerBusy &&
        _session?.cooperativeInput == true &&
        _inputSections != null;
  }

  bool get inputAnswerBusy => _inputAnswerBusy;

  /// CP1b: 보낸 결정이 받아들여지지 않았을 때 패널 상태 글. 없으면 null.
  String? get inputSectionNotice =>
      inputSectionPhase == null ? null : _inputSectionNotice;

  /// SF1: 지금 구간(arming · active)의 승인 직전 전경 권한 전달 결과. 요청 단계 · 다른 lease · 패널 없음이면 null.
  ForegroundGrantResult? get inputSectionForegroundGrant {
    final grant = _foregroundGrant;
    final phase = inputSectionPhase;
    if (grant == null ||
        phase == null ||
        phase == ScanInputSectionPhase.requested ||
        _inputSection?.leaseId != grant.leaseId) {
      return null;
    }
    return grant.result;
  }

  /// 이 컨트롤러에서 마지막으로 끝난 세션(실시간 terminal 이벤트 · 스냅숏 복구로 최근 기록에 넣을 때). 최근 기록
  /// 열기로는 바뀌지 않는다. 셸의 완료 토스트가 같은 세션(id + generation)에 한 번만 뜨도록 읽는다(FE8-f2).
  ScannerSession? get lastEndedSession => _lastEndedSession;

  /// 지금 세션에서 마지막으로 관측한 학생(FB-10 `feedback` field `student_id`, 진행 화면 `지금 읽는 학생`). 관측값일 뿐
  /// 후보 · 저장 기록이 아니다. 모르면 null.
  String? get liveFeedbackStudentId => _liveFeedbackStudentId;

  /// X2R: [session]이 끝날 때 마지막으로 관측한 학생(`feedback` field `student_id`). 모르면 null.
  String? lastStudentFor(ScannerSession session) =>
      _endStudents[_sessionKey(session.id, session.generation)];

  /// X2V: [session]의 백엔드 끝 기록(`termination`). 예전 백엔드 · Mock 기본 · 진행 중이면 null.
  ScannerStudentTermination? terminationFor(ScannerSession session) =>
      _endTerminations[_sessionKey(session.id, session.generation)];

  /// X2AD: [session]의 백엔드 입력 실패 관측(`input_failure`). 관측이 없으면(예전 백엔드 · Mock 기본 · 진행 중) null —
  /// '정상'이라는 뜻이 아니다.
  ScannerInputFailure? inputFailureFor(ScannerSession session) =>
      _endInputFailures[_sessionKey(session.id, session.generation)];

  /// 지금 세션에서 관측한 학생 id(최근 먼저, 같은 학생은 한 번 — 진행 화면 `방금 읽은 학생`). 관측값일 뿐이다.
  List<String> get observedStudentIds => _observedStudentIdsView;

  /// ㉕-d V2: 지금 세션에서 관측한 학생 id(처음 본 순서 · 오래된 것 먼저, 같은 학생은 한 번). 진행 창 읽은 목록이 쓴다.
  List<String> get visitedStudentIds => _visitedStudentIdsView;

  /// 지금 세션(또는 연 최근 기록)의 후보. id → 가장 높은 revision.
  Map<String, ScannerCandidate> get candidates => _candidatesView;

  /// 이 앱 실행의 최근 세션(최신 먼저, 최대 8).
  List<ScannerRecentSummary> get recent => _recentView;

  /// 스캔 탭 고르기(FE8-g1). 시작 전 화면만 쓴다.
  ScanPick get pick => _pick;

  /// 지금(또는 마지막) 아이템 차례 스캔. 학생 · 전술 로비를 시작하면 비운다.
  ScanItemQueue? get itemQueue => _itemQueue;

  /// 아이템 차례 스캔이 아직 끝나지 않았다(종류 사이 포함). 머리글 · 스캔 탭은 이 동안을 진행으로 본다.
  bool get itemQueueRunning => _itemQueue?.running ?? false;

  /// 큐 종류 [kind]의 끝난 기록. 최근 기록에 남아 있으면 그 최신본(후보 revision · crop 정리 반영), 없으면 큐가 기억한 값.
  ScannerRecentSummary? itemQueueResult(ScanQueueKind kind) {
    final result = kind.result;
    if (result == null) return null;
    for (final item in _recent) {
      if (item.sessionId == result.sessionId &&
          item.generation == result.generation) {
        return item;
      }
    }
    return result;
  }

  /// 끝난 큐에서 아직 적용 · 폐기하지 않은 후보(지금 보이는 세션은 [candidates]가 따로 센다). [appliedElsewhere]는 다른 탭이
  /// 적용한 후보 열쇠(세션 · generation · id).
  List<ScannerCandidate> itemQueuePendingCandidates({
    Set<String> appliedElsewhere = const {},
  }) {
    final queue = _itemQueue;
    if (queue == null || queue.running) return const [];
    final shown = _session;
    return [
      for (final kind in queue.kinds)
        if (itemQueueResult(kind) case final result?)
          if (shown == null ||
              result.sessionId != shown.id ||
              result.generation != shown.generation)
            for (final candidate in result.candidates)
              if (_resolvedCandidates[_candidateKey(candidate)] == null &&
                  !appliedElsewhere.contains(_candidateKey(candidate)))
                candidate,
    ];
  }

  /// [session]을 시작한 시각 · 아이템 종류(이 컨트롤러로 시작한 세션만, 아니면 null).
  ScanRecentDetail? recentDetail(ScannerSession session) =>
      _recentDetails[_sessionKey(session.id, session.generation)];

  /// 스캔 화면에서 적용했으면 true, 폐기했으면 false, 아직이면 null.
  bool? candidateResolution(ScannerCandidate candidate) =>
      _resolvedCandidates[_candidateKey(candidate)];

  /// ㉕-c S6: [candidate]를 '그대로 두기'로 닫았다(그때 [candidateResolution]은 true).
  bool candidateKept(ScannerCandidate candidate) =>
      _keptCandidates.contains(_candidateKey(candidate));
  Set<String> get busyCandidateIds => _busyCandidateIdsView;
  Map<String, String> get candidateErrors => _candidateErrorsView;
  String? get candidateNotice => _candidateNotice;
  bool get companionActive => _companionActive;
  bool get exportingStudentDiagnostic => _exportingStudentDiagnostic;

  /// X2S: 검토 대기 저장 · 복원을 쓸 수 있다(서비스 지원 · 계정 있음 · 튜토리얼 임시 계정 아님).
  bool get pendingReviewAvailable =>
      _reviewQueue != null &&
      _repository != null &&
      _profile != null &&
      _profile?.isPractice != true;

  /// X2S D2 `검토 대기 N명`의 N(지금 계정). 읽기 전 · 실패 · 쓸 수 없으면 null.
  int? get pendingReviewCount {
    final review = _pendingReview;
    if (!pendingReviewAvailable ||
        review == null ||
        review.profileId != _profile?.id) {
      return null;
    }
    return _pendingReviewCandidates.values
        .where(
          (candidate) => _resolvedCandidates[_candidateKey(candidate)] == null,
        )
        .length;
  }

  bool get pendingReviewLoading => _pendingReviewLoading;
  String? get pendingReviewError => _pendingReviewError;

  /// 지금 보이는 세션이 `scanner.review.pending` 복원 세션이다(학생 결과 검토 보드로 연다).
  bool get pendingReviewShown {
    final session = _session;
    return session != null &&
        _stage == ScanSessionStage.terminal &&
        _restoredSessionKeys.contains(
          _sessionKey(session.id, session.generation),
        );
  }

  /// 스캔이 돌고 있다(시작 중 · 진행 · 중지 요청 중 · 아이템 차례). 이때는 `scanner.review.pending`을 부르지 않는다(백엔드
  /// `scanner_busy`).
  bool get scanBusy =>
      _stage == ScanSessionStage.starting ||
      _stage == ScanSessionStage.running ||
      _stage == ScanSessionStage.cancelling ||
      itemQueueRunning;

  /// R-102: 저장하지 않은 스캔 결과 수 — 지금 보이는 세션의 후보와 아이템 차례 스캔 종류마다 남은 후보 중, 적용 ·
  /// 폐기하지 않았고 검토 대기에 지금 revision으로 저장하지 않았으며 끊긴 엔진의 것이 아닌 것. 설정의 '그림 다시 준비'가
  /// 시작 전에 묻는 데 쓴다.
  int get unsavedResultCount {
    final keys = <String>{};
    void add(ScannerCandidate candidate) {
      if (_resolvedCandidates[_candidateKey(candidate)] != null ||
          isPendingReviewSaved(candidate) ||
          sessionExpiredOf(candidate)) {
        return;
      }
      keys.add(_candidateKey(candidate));
    }

    _candidates.values.forEach(add);
    for (final kind in _itemQueue?.kinds ?? const <ScanQueueKind>[]) {
      itemReviewCandidates(itemQueueResult(kind)).forEach(add);
    }
    return keys.length;
  }

  /// [candidate]의 지금 revision이 검토 대기에 저장되어 있다(복원 세션에서 고치지 않은 후보 포함).
  bool isPendingReviewSaved(ScannerCandidate candidate) =>
      _deferredRevisions[_candidateKey(candidate)] == candidate.revision;

  /// [candidate]가 검토 대기에 저장된 적이 있다(복원 후보 포함). 폐기로는 대기 행을 지우지 못한다.
  bool isPendingReviewLocked(ScannerCandidate candidate) =>
      _deferredRevisions.containsKey(_candidateKey(candidate));

  // 지금 보이는 세션의 후보 id로 읽는다(예전 스캔 화면).
  bool unresolvedLoading(String candidateId) =>
      _unresolvedLoading.contains(_shownKey(candidateId));
  List<ScannerUnresolvedSlot>? unresolvedSlots(String candidateId) =>
      _unresolvedSlots[_shownKey(candidateId)];
  bool identitySkipped(String candidateId, int slot) =>
      _identitySkipped.contains(_shownSlotKey(candidateId, slot));
  bool identityBusy(String candidateId, int slot) =>
      _identityBusy.contains(_shownSlotKey(candidateId, slot));
  String? identityError(String candidateId, int slot) =>
      _identityErrors[_shownSlotKey(candidateId, slot)];

  // 후보(세션 · generation · id)로 읽는다(아이템 결과 검토 보드 — 지금 보이는 세션이 아니어도 된다).
  List<ScannerUnresolvedSlot>? unresolvedSlotsOf(ScannerCandidate candidate) =>
      _unresolvedSlots[_candidateKey(candidate)];
  String? unresolvedErrorOf(ScannerCandidate candidate) =>
      _unresolvedErrors[_candidateKey(candidate)];
  bool identitySkippedOf(ScannerCandidate candidate, int slot) =>
      _identitySkipped.contains(_slotKey(candidate, slot));
  bool identityBusyOf(ScannerCandidate candidate, int slot) =>
      _identityBusy.contains(_slotKey(candidate, slot));
  String? identityErrorOf(ScannerCandidate candidate, int slot) =>
      _identityErrors[_slotKey(candidate, slot)];

  /// 아이템 결과 검토 보드(FE8-g5b)에 넘길 [result] 세션의 남은 후보(최신 revision): 적용 · 폐기한 후보와 다른 탭이 적용한
  /// 후보([appliedElsewhere])는 뺀다. 지금 보이는 세션이면 지금 후보, 아니면 최근 기록(미식별 지정으로 오른 revision 포함)이다.
  /// 부분 승인 review가 만든 revision(승인한 칸만 남은 payload)은 넣지 않는다 — 원 결과 그대로다.
  List<ScannerCandidate> itemReviewCandidates(
    ScannerRecentSummary? result, {
    Set<String> appliedElsewhere = const {},
  }) {
    if (result == null || result.kind != ScannerKind.inventory) {
      return const [];
    }
    final shown = _session;
    final source =
        shown != null &&
            shown.id == result.sessionId &&
            shown.generation == result.generation
        ? _candidates.values.where(
            (candidate) =>
                candidate.sessionId == result.sessionId &&
                candidate.generation == result.generation,
          )
        : result.candidates;
    return [
      for (final candidate in source)
        if (candidate.kind == ScannerKind.inventory &&
            _resolvedCandidates[_candidateKey(candidate)] == null &&
            !appliedElsewhere.contains(_candidateKey(candidate)))
          candidate,
    ];
  }

  bool get canStart =>
      connected &&
      _scanner != null &&
      _repository != null &&
      _profile != null &&
      recognitionReady &&
      selectedTarget?.status == ScannerTargetStatus.ready &&
      (_stage == ScanSessionStage.idle || _stage == ScanSessionStage.terminal);

  bool get canExportStudentDiagnostic =>
      !_exportingStudentDiagnostic &&
      _stage == ScanSessionStage.terminal &&
      _outcome == 'completed' &&
      _session?.kind == ScannerKind.student &&
      _repository != null &&
      _profile != null &&
      _candidates.values.any((item) => item.kind == ScannerKind.student);

  /// 일시정지 중일 때 보일 문구(FD-142). 진행 중이 아니면 null.
  String? get pausedLabel {
    if (_stage != ScanSessionStage.running ||
        _control != ScannerControlState.paused) {
      return null;
    }
    final reason = switch (_pauseReason) {
      ScannerPauseReason.gameInputDetected => scanAutoResumeWaitText,
      ScannerPauseReason.inputDetected => '마우스·키보드 입력이 감지되어 일시정지했습니다.',
      ScannerPauseReason.targetMinimized =>
        '게임 창이 최소화되어 일시정지했습니다. 창을 다시 연 뒤 이어서를 누르십시오.',
      // R-86: 멈춘 까닭(직접 누름). '이어서' 안내는 아래 꼬리가 붙인다. 사유 코드가 없으면 까닭을 짐작하지 않는다.
      ScannerPauseReason.user => '직접 일시정지했습니다.',
      null => '일시정지했습니다.',
      ScannerPauseReason.inputSectionDeclined => '입력 전용 구간을 거절해 일시정지했습니다.',
      ScannerPauseReason.inputSectionExpired => '입력 전용 구간 시간이 지나 일시정지했습니다.',
      ScannerPauseReason.inputSectionUnavailable =>
        '입력 전용 구간을 안전하게 시작하지 못해 일시정지했습니다.',
      ScannerPauseReason.inputFocusChanged =>
        '스캔 중 다른 창이 앞으로 나와 일시정지했습니다. 게임 창을 앞으로 둔 뒤 이어서를 누르십시오.',
      ScannerPauseReason.inputGeometryChanged =>
        '스캔 중 게임 창 크기나 위치가 바뀌어 일시정지했습니다. 게임 창을 확인한 뒤 이어서를 누르십시오.',
    };
    // ⑥-b: 게임 창 자동 대기는 C안 '이어서' 문구 대신 스스로 이어 간다는 문구다. ⑥-c: 최소화도 같다(제목만 다르다).
    // 재개 문장은 스캔 종류별이다(학생 · 인벤토리 — R-52가 되면 학생 쪽만 바뀐다).
    if (_focusWait) {
      return scanResumeWaitText(
        _pauseReason == ScannerPauseReason.targetMinimized
            ? scanMinimizedResumeWaitTitle
            : scanFocusResumeWaitTitle,
        _session?.kind,
      );
    }
    // R-42: 자동 재개 대기는 이어서 꼬리가 없다(누를 '이어서'가 없다 — 입력이 그치면 스스로 이어 간다).
    if (_pauseReason == ScannerPauseReason.gameInputDetected) {
      return scanResumeWaitText(scanAutoResumeWaitTitle, _session?.kind);
    }
    // SF1R: 꼬리는 백엔드가 알린 이어서 뒤 결과만 본다(사유 · 구간 이력으로 추측 0). 값이 없으면(opt-in 안 한 세션) 지금 꼬리.
    final tail = switch (_resumeEffect) {
      ScannerResumeEffect.terminal =>
        '이어서를 누르면 끊긴 동작을 다시 하지 않고 스캔을 끝냅니다. 읽은 칸은 남아 있습니다. Esc를 누르면 지금 중지합니다.',
      ScannerResumeEffect.reapprove =>
        '읽은 칸은 남아 있습니다. 이어서를 누르면 입력 전용 구간 승인을 다시 요청합니다. Esc를 누르면 중지합니다.',
      ScannerResumeEffect.unknown =>
        '읽은 칸은 남아 있습니다. 이어서를 누르면 상태를 다시 확인합니다. Esc를 누르면 중지합니다.',
      ScannerResumeEffect.continues ||
      null => '읽은 칸은 남아 있습니다. 이어서를 누르면 계속하고, Esc를 누르면 중지합니다.',
    };
    return '$reason $tail';
  }

  /// SF1: 일시정지 이유 줄(받은 사유 코드 · 직전에 마치지 못하고 끝난 입력 전용 구간). 일시정지가 아니면 null.
  String? get pausedDetail => pausedLabel == null
      ? null
      : scanPauseDetailText(_pauseReason, _endedSectionSinceRun);

  // ---- 수명 ----

  /// 첫 화면이 붙을 때 한 번: 연결 · 전역 창 리스너, 이벤트 구독, 준비 읽기. 두 번째부터는 아무것도 하지 않는다.
  void ensureStarted() {
    if (_started || _disposed) return;
    _started = true;
    _service.state.addListener(_connectionChanged);
    final connectedTarget = _connectedTarget;
    if (connectedTarget != null) {
      connectedTarget.addListener(_connectedTargetChanged);
      _adoptConnectedTarget();
    }
    final scanner = _scanner;
    if (scanner != null) {
      _subscription = scanner.scannerEvents.listen(
        _handleEvent,
        onError: _handleStreamError,
      );
    }
    refreshPreparation(reloadProfile: false);
  }

  /// 호출 대상 서비스만 바꾼다. 이벤트 구독과 연결 리스너는 처음 서비스에 남는다(FE8-f1 이전 화면과 같다).
  void updateService(AppService service) => _service = service;

  /// 앱 전역 연결(FE8-d)을 바꾼다. 알리지 않는다(화면의 didUpdateWidget에서 부른다).
  void updateConnectedTarget(ConnectedTargetController? connectedTarget) {
    if (identical(_connectedTarget, connectedTarget)) return;
    _connectedTarget?.removeListener(_connectedTargetChanged);
    _connectedTarget = connectedTarget;
    connectedTarget?.addListener(_connectedTargetChanged);
    if (connectedTarget != null) _adoptConnectedTarget();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final token in _detailReadTokens) {
      token.cancel();
    }
    _dockCloseTimer?.cancel();
    if (_companionActive) {
      // 진행 창이 열린 채 버려지면(계정 변경 · 셸 종료) 창을 되돌리고 셸 덮개도 내린다(FE8-f1 버그 표 4).
      _companionActive = false;
      unawaited(windowDockService.restore());
      onCompanionChanged?.call(null);
    }
    _service.state.removeListener(_connectionChanged);
    _connectedTarget?.removeListener(_connectedTargetChanged);
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _update(VoidCallback change) {
    change();
    if (!_disposed) notifyListeners();
  }

  // ---- 대상 창 ----

  /// 앱 전역 연결 대상(FE8-d)을 이 세션의 선택으로 받는다. 목록에 없으면 넣고, 같은 id면 새 창 정보로 바꾼다.
  void _adoptConnectedTarget() {
    final connected = _connectedTarget?.target;
    _targetId = connected?.id;
    if (connected == null) return;
    final index = _targets.indexWhere((item) => item.id == connected.id);
    if (index < 0) {
      _targets = [..._targets, connected];
    } else {
      _targets = [..._targets]..[index] = connected;
    }
  }

  void _connectedTargetChanged() {
    if (_disposed) return;
    _update(_adoptConnectedTarget);
    unawaited(_reloadMissingProfile());
  }

  /// 드롭다운에서 고른 창. 앱 전역 연결이 있으면 그 창에 연결하고, 세션 선택은 리스너가 맞춘다.
  void chooseTarget(String? targetId) {
    final connectedTarget = _connectedTarget;
    final target = _targets.where((item) => item.id == targetId).firstOrNull;
    if (connectedTarget == null || target == null) {
      _update(() => _targetId = targetId);
      return;
    }
    connectedTarget.connect(target);
  }

  /// 최근 기록을 열 때 고를 창. 앱 전역 연결이 있으면 기록의 창이 목록에 있을 때 그 창에 연결하고,
  /// 없으면 지금 연결을 그대로 둔다(기록의 창이 사라졌다고 지금 연결을 끊지 않는다).
  String? _recentTargetId(ScannerRecentSummary item) {
    final target = _targets
        .where((candidate) => candidate.id == item.targetId)
        .firstOrNull;
    final connectedTarget = _connectedTarget;
    if (connectedTarget == null) return target?.id;
    if (target != null) connectedTarget.connect(target);
    return connectedTarget.target?.id;
  }

  /// 스캔 종류. 학생이면 [studentScanMode]로 한 명/전체를 고른다(재고를 고를 때는 학생 모드를 그대로 둔다).
  void selectKind(ScannerKind kind, {StudentScanMode? studentScanMode}) {
    _update(() {
      _kind = kind;
      if (kind == ScannerKind.student && studentScanMode != null) {
        _studentScanMode = studentScanMode;
      }
    });
  }

  void selectInventoryScanProfile(InventoryScanProfile profile) =>
      _update(() => _inventoryScanProfile = profile);

  // ---- 스캔 탭 고르기(FE8-g1) ----

  /// 학생 칸(전체/1명). 아이템 선택은 풀린다.
  void pickStudent(StudentScanMode mode) =>
      _update(() => _pick = ScanPick.student(mode));

  /// 아이템 칸 하나를 넣거나 뺀다. 학생 선택은 풀린다. 마지막 칸을 빼면 아무것도 고르지 않은 상태다. ㉓ 피드백 9: 장비와
  /// 다른 종류는 함께 고르지 않는다(새로 고른 쪽이 남는다 — [scanPickToggledProfiles]).
  void toggleInventoryPick(InventoryScanProfile profile) => _update(() {
    final picked = scanPickToggledProfiles(
      _pick.inventoryScanProfiles,
      profile,
    );
    _pick = picked.isEmpty ? const ScanPick.none() : ScanPick.inventory(picked);
  });

  /// 아이템 [profiles]를 모두 고른다(`모두 선택`). ㉓ 피드백 9: 장비가 다른 종류와 섞이면 장비를 뺀다.
  void pickInventory(Iterable<InventoryScanProfile> profiles) => _update(() {
    final picked = scanPickCompatibleProfiles(profiles);
    _pick = picked.isEmpty ? const ScanPick.none() : ScanPick.inventory(picked);
  });

  /// 고른 종류를 모두 푼다(`고른 종류 해제`).
  void clearPick() => _update(() => _pick = const ScanPick.none());

  /// 고른 것으로 시작한다. 학생 칸이면 그 모드로 [start], 아이템이면 고른 종류를 칸 순서대로 차례 스캔한다
  /// ([startItemQueue], FE8-g3 · FD-143 (a)). 아무것도 고르지 않았으면 시작하지 않는다.
  Future<void> startPick() async {
    final pick = _pick;
    final studentScanMode = pick.studentScanMode;
    if (studentScanMode != null) {
      selectKind(ScannerKind.student, studentScanMode: studentScanMode);
      await start();
      return;
    }
    final profiles = scanPickOrderedProfiles(pick);
    if (profiles.isEmpty) return;
    await startItemQueue(profiles);
  }

  /// 아이템 [profiles]를 이 순서대로 한 세션씩 읽는다(FD-143 (a) 프론트 큐). 시작할 수 없으면 아무것도 하지 않는다.
  Future<void> startItemQueue(List<InventoryScanProfile> profiles) async {
    if (profiles.isEmpty || !canStart) return;
    _itemQueueSequence += 1;
    final queue = ScanItemQueue.start(_itemQueueSequence, profiles);
    _update(() {
      _itemQueue = queue;
      _kind = ScannerKind.inventory;
      _inventoryScanProfile = queue.current.profile;
    });
    await start();
  }

  /// 진행 창 끝 카드의 `결과 검토 열기`: 예약을 기다리지 않고 지금 플래너를 되돌린다.
  void closeItemDock() {
    _dockCloseTimer?.cancel();
    _dockCloseTimer = null;
    unawaited(_closeCompanion());
  }

  void _connectionChanged() {
    if (_disposed) return;
    if (connected) unawaited(_reloadMissingProfile());
    // EV 12-06 16:56 1-1: ㉓ B4로 진행 창이 분석 끝까지 남는다. 엔진이 끊기면 진행 창(항상 위 · 창 전체)이 다시 연결 덮개와
    // 복구 단추를 가리고 중지도 보낼 곳이 없으므로, 끊기면 진행 창을 닫고 플래너를 되돌린다(세션 오류 글은 그대로 남는다).
    final closeCompanion = !connected && _companionActive;
    if (closeCompanion) {
      _dockCloseTimer?.cancel();
      _dockCloseTimer = null;
    }
    _update(() {
      // X2S: 백엔드가 바뀌면 읽어 둔 복원 세션은 없다 — 다음에 다시 읽는다.
      if (!connected) {
        _pendingReviewStale = true;
        _expireKnownSessions();
      }
      if (!connected &&
          (_stage == ScanSessionStage.running ||
              _stage == ScanSessionStage.cancelling)) {
        // ㉕-d V4(UA 12-09 B2): 끊긴 엔진의 세션은 다시 뜬 엔진에 없다(R-25b-UI1 — 스냅숏 · 일시정지가 `session_not_found`).
        // '다시 연결한 뒤 복구'는 될 수 없으므로 학생 세션은 여기서 실패로 끝낸다(끊김 덮개 · 되풀이 대신 끝 줄과 다시 스캔).
        // 아이템 큐는 큐 정리 길이 따로라 글만 바꾼다.
        _sessionError = scanBackendLostText;
        if (_session?.kind == ScannerKind.student && !itemQueueRunning) {
          _endLostSession();
        }
      }
    });
    if (closeCompanion) unawaited(_closeCompanion());
  }

  /// ㉕-d V4: 끊긴 엔진의 학생 세션을 실패(`backend_disconnected`)로 끝낸다(_update 안에서). 받은 후보 · 진행 수는 그대로 두고
  /// 최근 스캔에 실패로 남긴다(진행 중으로 남지 않는다).
  void _endLostSession() {
    _outcome = 'failed';
    _terminalError = const {'code': scanBackendLostCode};
    _inputSection = null;
    _armingLeaseId = null;
    _resumeEffect = null;
    _stage = ScanSessionStage.terminal;
    _recordRecent();
  }

  /// R-25b-UI1: 끊긴 엔진이 들고 있던 세션(지금 · 최근 · 아이템 큐 · 복원)을 만료로 적는다(_update 안에서).
  void _expireKnownSessions() {
    if (_session case final session?) {
      _expiredSessionKeys.add(_sessionKey(session.id, session.generation));
    }
    for (final item in _recent) {
      _expiredSessionKeys.add(_sessionKey(item.sessionId, item.generation));
    }
    for (final kind in _itemQueue?.kinds ?? const <ScanQueueKind>[]) {
      if (kind.session case final session?) {
        _expiredSessionKeys.add(_sessionKey(session.id, session.generation));
      }
    }
    for (final result in _namedRows.values) {
      _expiredSessionKeys.add(
        _sessionKey(result.session.id, result.session.generation),
      );
    }
    _expiredSessionKeys.addAll(_restoredSessionKeys);
  }

  /// R-25b-UI1: [candidate]의 세션이 끊긴 엔진의 것이라 더 보낼 수 없다.
  bool sessionExpiredOf(ScannerCandidate candidate) => _expiredSessionKeys
      .contains(_sessionKey(candidate.sessionId, candidate.generation));

  /// R-25b-UI1: 백엔드가 그 세션을 모른다고 답했으면 만료로 적는다. 적었으면 true.
  bool _expireIfMissing(ScannerCandidate candidate, Object error) {
    if (error is! BackendRemoteException || error.code != 'session_not_found') {
      if (!(error is StateError && error.message == 'session_not_found')) {
        return false;
      }
    }
    _expiredSessionKeys.add(
      _sessionKey(candidate.sessionId, candidate.generation),
    );
    return true;
  }

  String _missingSessionText(ScannerCandidate candidate) =>
      sessionExpiredOf(candidate)
      ? scanSessionExpiredText
      : '적용에 필요한 프로필 또는 세션 상태가 없습니다.';

  static bool _isRecognitionAssetsMissing(Object error) =>
      error is BackendRemoteException &&
      error.code == scannerRecognitionAssetsMissingCode;

  /// [reloadProfile]: 계정이 비어 있으면 고른 계정도 다시 읽는다(R-60 · 준비 새로고침 단추). 첫 화면의 준비 읽기
  /// ([ensureStarted])는 계정 패널이 같은 때 읽으므로 다시 읽지 않는다.
  Future<void> refreshPreparation({bool reloadProfile = true}) async {
    if (reloadProfile) unawaited(_reloadMissingProfile());
    final scanner = _scanner;
    if (scanner == null) {
      _update(() {
        _targetsLoading = false;
        _readinessLoading = false;
        _targetError = 'Scanner service is unavailable.';
        _readinessError = 'Scanner service is unavailable.';
        _readinessFailure = '스캐너를 쓸 수 없습니다';
      });
      return;
    }
    final generation = ++_readinessGeneration;
    _update(() {
      _targetsLoading = true;
      _readinessLoading = true;
      _targetError = null;
      _readinessError = null;
      _readinessFailure = null;
      _readinessFailureCode = null;
      _recognitionAssetsMissing = false;
    });
    try {
      final readiness = await scanner.scannerReadiness();
      if (readiness['ready'] is! bool ||
          readiness['missing'] is! List ||
          readiness['corrupt'] is! List) {
        throw const FormatException('Invalid recognition readiness');
      }
      if (_disposed || generation != _readinessGeneration) return;
      _update(() => _readiness = readiness);
      final summary = ScanReadinessSummary.of(readiness);
      if (summary != null) _recordDiagnostic(summary.diagnosticLine);
    } catch (error) {
      if (_disposed || generation != _readinessGeneration) return;
      _update(() {
        _readinessError = 'Readiness failed: $error';
        _readinessFailure = scanReadinessFailureText(error);
        _readinessFailureCode = scanReadinessFailureCode(error);
        if (_isRecognitionAssetsMissing(error)) {
          _recognitionAssetsMissing = true;
        }
      });
      _recordDiagnostic(
        'readiness request failed: ${scanReadinessFailureDiagnostic(error)}',
      );
    } finally {
      if (!_disposed && generation == _readinessGeneration) {
        _update(() => _readinessLoading = false);
      }
    }
    if (generation != _readinessGeneration) return;
    try {
      final targets = await scanner.listScannerTargets();
      if (_disposed) return;
      _connectedTarget?.updateTargets(targets);
      _update(() {
        _targets = targets;
        if (!targets.any((item) => item.id == _targetId)) _targetId = null;
      });
    } catch (error) {
      if (!_disposed) {
        _update(() {
          _targetError = 'Target list failed: $error';
          if (_isRecognitionAssetsMissing(error)) {
            _recognitionAssetsMissing = true;
          }
        });
      }
    } finally {
      if (!_disposed) _update(() => _targetsLoading = false);
    }
  }

  // ---- 계정 · 저장소 revision ----

  int _profileReloadGeneration = 0;

  /// R-60(⑩ · XB P0 11-29): 스캔 탭의 계정은 숨은 계정 패널(`RepositoryProfilePanel`)이 처음 한 번만 넘긴다. 그 읽기가
  /// 연결 전이거나 늦어 실패하면(인식 확인 중 10초 만료) 홈에는 계정이 있어도 스캔 화면은 '—'로 남고 시작이 막혔다(⑧ 실기
  /// 3/5). 계정이 비어 있을 때만 연결 성립 · 게임 창 연결 · 준비 새로고침마다 고른 계정을 다시 읽는다. 늦게 온 응답은 그 사이
  /// 다른 곳에서 계정이 정해졌으면(튜토리얼 임시 계정 포함) 버린다. 실패는 조용히 둔다(다음 기회에 다시 읽는다).
  Future<void> _reloadMissingProfile() async {
    final repository = _repository;
    if (_disposed || _profile != null || repository == null || !connected) {
      return;
    }
    final generation = ++_profileReloadGeneration;
    try {
      final profiles = await repository.listProfiles();
      if (_disposed ||
          generation != _profileReloadGeneration ||
          _profile != null) {
        return;
      }
      final selected = profiles
          .where((profile) => profile.selected)
          .firstOrNull;
      if (selected != null) await selectProfile(selected);
    } catch (_) {
      // 다음 연결 · 새로고침에서 다시 읽는다.
    }
  }

  Future<void> selectProfile(RepositoryProfile profile) async {
    final repository = _repository;
    final profileChanged = _profile?.id != profile.id;
    // 위 계정 패널은 목록(ListView)이 화면 밖으로 밀어내면 버려졌다가 다시 만들어지며, 그때마다 같은 계정을 다시
    // 넘긴다. 이미 이 계정의 state와 그 이상인 권위 revision이 있으면 다시 읽지 않는다(이름 등 표시만 받는다).
    // 목록 revision이 더 높을 때(다른 곳의 저장·이름 변경)만 다시 읽는다.
    final known = profileChanged ? null : _repositoryRevision;
    final current =
        !profileChanged &&
        _repositoryState != null &&
        known != null &&
        profile.revision <= known;
    _update(() {
      if (profileChanged) {
        // X2S: 복원 세션은 저장한 계정 것이다 — 보고 있었으면 닫고, 새 계정의 검토 대기는 다시 읽는다(늦은 응답은 버린다).
        if (pendingReviewShown) {
          _session = null;
          _stage = ScanSessionStage.idle;
          _resetProjection();
        }
        _pendingReview = null;
        _pendingReviewCandidates.clear();
        _pendingReviewStale = true;
        _pendingReviewLoading = false;
        _pendingReviewError = null;
        _pendingReviewGeneration += 1;
        _pendingDefers.clear();
        _profile = profile;
        _repositoryRevision = null;
        _repositoryState = null;
        _pendingApplies.clear();
        _candidateNotice = null;
      } else {
        // 같은 계정을 목록이 다시 넘기면 이름 등 표시만 받고 revision은 권위값(state·commit 응답)을 유지한다.
        // 목록 값이 더 높으면 아래에서 state를 다시 읽어 맞춘다.
        _profile = known != null
            ? repositoryProfileWithRevision(profile, known)
            : profile;
      }
    });
    if (repository == null) return;
    if (current) {
      // ㉕-d D3: state는 있어도 이름 목록을 놓쳤으면(바쁜 백엔드의 시간 초과) 빈 목록만 다시 읽는다.
      if (_studentCatalog.isEmpty || _inventoryCatalog.isEmpty) {
        await _loadNameLists(profile.id, onlyMissing: true);
      }
      return;
    }
    try {
      final state = await retryRepositoryBusy(
        () => repository.loadRepositoryState(profile.id),
      );
      if (_disposed || _profile?.id != profile.id) return;
      _update(() {
        _acceptRepositoryState(state);
      });
    } catch (error) {
      if (!_disposed && _profile?.id == profile.id) {
        final failure =
            '프로필 현재값을 다시 읽지 못했습니다: ${repositoryLoadErrorText(error)}';
        _update(() {
          final previous = _candidateNotice;
          // 같은 계정 재선택의 실패는 직전 안내(적용 결과 등)를 지우지 않고 뒤에 덧붙인다. 처음 고른 계정이면
          // 기존 문구 그대로 바꾼다. 이미 같은 실패를 덧붙였으면 다시 붙이지 않는다.
          _candidateNotice = profileChanged || previous == null
              ? '프로필 현재값을 불러오지 못했습니다: ${repositoryLoadErrorText(error)}'
              : previous.endsWith(failure)
              ? previous
              : '$previous\n$failure';
        });
      }
      return;
    }
    await _loadNameLists(profile.id, onlyMissing: false);
  }

  /// ㉕-d D3(CF 12-08 21:20): 학생 · 아이템 이름 목록은 프로필 현재값(state)과 따로 읽는다. 예전에는 셋을 한 `Future.wait`로
  /// 읽어 목록 하나가 시간 초과면 받은 state까지 버려졌다. 목록마다 따로 받고, 못 받은 목록은 가진 값을 그대로 둔다 —
  /// 같은 계정이 다시 넘어올 때([selectProfile]의 current 길) 빈 목록만 다시 읽는다. [onlyMissing]이면 빈 목록만 읽는다.
  Future<void> _loadNameLists(
    String profileId, {
    required bool onlyMissing,
  }) async {
    Future<T?> attempt<T>(Future<T> Function() read) async {
      try {
        return await read();
      } catch (_) {
        return null;
      }
    }

    final students = !onlyMissing || _studentCatalog.isEmpty
        ? attempt(_service.listStudents)
        : Future<List<StudentCatalogEntry>?>.value(null);
    final items = !onlyMissing || _inventoryCatalog.isEmpty
        ? attempt(_service.listInventoryItems)
        : Future<InventoryCatalogResult?>.value(null);
    final catalog = await students;
    final inventoryCatalog = await items;
    if (_disposed || _profile?.id != profileId) return;
    if (catalog == null && inventoryCatalog == null) return;
    _update(() {
      if (catalog != null) {
        _studentCatalog = {for (final item in catalog) item.studentId: item};
      }
      if (inventoryCatalog != null) {
        _inventoryCatalog = inventoryCatalog.items;
      }
    });
  }

  /// state 응답을 cache·권위 revision·profile 표시에 반영한다(_update 안에서 부른다). 같은 계정의 더 낮은
  /// revision 응답(늦게 도착한 이전 읽기)은 버린다. 반영했으면 true.
  bool _acceptRepositoryState(RepositoryState state) {
    final profile = _profile;
    if (profile == null || state.profileId != profile.id) return false;
    final known = _repositoryRevision;
    if (known != null && state.revision < known) return false;
    _repositoryState = state;
    _repositoryRevision = state.revision;
    _profile = repositoryProfileWithRevision(profile, state.revision);
    return true;
  }

  /// X4 임시 계정 reset · end 뒤(계약: 프론트의 대기 후보 · 이벤트 cursor를 비운다). [profileId]로 시작한 세션의 후보
  /// 사본 · 최근 기록 · 적용 대기 · 아이템 검토 상태를 버리고, 그 세션을 보고 있었으면 시작 전으로 돌린다. 그 계정의
  /// 저장소 revision도 버린다(reset이 revision을 바꾼다 — 다음 시작 · 적용 전에 다시 읽는다). 그 세션의 늦은 이벤트는
  /// 지금 세션이 아니므로 버려진다. 실제 검토 · 적용 화면 흐름은 그대로다.
  void discardProfileScope(String profileId) {
    final sessions = {
      for (final entry in _sessionProfiles.entries)
        if (entry.value == profileId) entry.key,
    };
    _sessionProfiles.removeWhere((key, _) => sessions.contains(key));
    bool owned(String key) => sessions.any((id) => key.startsWith('$id#'));
    final shown = _session;
    final shownOwned = shown != null && sessions.contains(shown.id);
    final closeCompanion = _companionActive && shownOwned;
    _update(() {
      _namedRows.removeWhere((_, result) => result.profileId == profileId);
      _namedFailures.removeWhere((key, _) => owned(key));
      if (_namedRead?.profileId == profileId) {
        _namedRead = null;
        if (_stage == ScanSessionStage.starting) _stage = ScanSessionStage.idle;
      }
      _recent.removeWhere((item) => sessions.contains(item.sessionId));
      _recentDetails.removeWhere((key, _) => owned(key));
      _resolvedCandidates.removeWhere((key, _) => owned(key));
      _keptCandidates.removeWhere(owned);
      _approvedSubsets.removeWhere((key, _) => owned(key));
      _unresolvedSlots.removeWhere((key, _) => owned(key));
      _unresolvedLoading.removeWhere(owned);
      _unresolvedErrors.removeWhere((key, _) => owned(key));
      _identityBusy.removeWhere(owned);
      _identitySkipped.removeWhere(owned);
      _identityErrors.removeWhere((key, _) => owned(key));
      _pendingApplies.removeWhere((_, apply) => apply.profileId == profileId);
      _deferredRevisions.removeWhere((key, _) => owned(key));
      _pendingDefers.removeWhere((_, apply) => apply.profileId == profileId);
      if (sessions.contains(_lastEndedSession?.id)) _lastEndedSession = null;
      if (shownOwned) {
        _session = null;
        _stage = ScanSessionStage.idle;
        _itemQueue = null;
        _pendingStartEvents.clear();
        _resetProjection();
        _control = ScannerControlState.running;
        _pauseReason = null;
        _sessionError = null;
      }
      if (_profile?.id == profileId) {
        _repositoryRevision = null;
        _repositoryState = null;
      }
    });
    onRecentChanged?.call(List<ScannerRecentSummary>.unmodifiable(_recent));
    if (closeCompanion) unawaited(_closeCompanion());
  }

  /// commit 응답 revision을 권위값으로 받는다(_update 안에서 부른다). state를 다시 읽지 못해도 다음 순차
  /// 적용이 이 값을 expected로 쓴다(FD-144).
  void _acceptCommittedRevision(String profileId, int revision) {
    final profile = _profile;
    if (profile == null || profile.id != profileId) return;
    final known = _repositoryRevision;
    if (known != null && revision <= known) return;
    _repositoryRevision = revision;
    _profile = repositoryProfileWithRevision(profile, revision);
  }

  /// [profileId]의 state를 다시 읽어 반영한다(busy면 같은 읽기를 backoff 재시도). 실패하면 오류를 던진다.
  Future<RepositoryState?> _reloadRepositoryState(String profileId) async {
    final repository = _repository;
    if (repository == null) return null;
    final state = await retryRepositoryBusy(
      () => repository.loadRepositoryState(profileId),
    );
    if (!_disposed && _profile?.id == profileId) {
      _update(() => _acceptRepositoryState(state));
    }
    return state;
  }

  // ---- 세션 ----

  Future<void> start() => _start();

  Future<void> _start({_NamedRead? named}) async {
    final scanner = _scanner;
    final target = selectedTarget;
    if (!canStart || scanner == null || target == null) return;
    final mode = named == null ? _studentScanMode : StudentScanMode.single;
    // IFG3: 아이템 시작 버튼 시점 앱 상태(grant 시점과 비교하려고 상태 갱신 · 현재값 다시 읽기보다 먼저 남긴다).
    if (_kind == ScannerKind.inventory) {
      _recordDiagnostic(
        'foreground_start lifecycle='
        '${foregroundLifecycleName(plannerLifecycle())}',
      );
    }
    final startedAt = now();
    _update(() {
      // 아이템 시작은 모두 큐다: 큐 밖에서 부른 아이템 시작(예전 스캔 화면)은 1종 큐로 감싼다. 다른 종류를 시작하면 끝난
      // 큐를 비운다(그 큐의 기록은 최근 스캔에 남는다).
      if (_kind == ScannerKind.inventory) {
        if (!itemQueueRunning) {
          _itemQueueSequence += 1;
          _itemQueue = ScanItemQueue.start(_itemQueueSequence, [
            _inventoryScanProfile,
          ]);
        }
      } else if (!itemQueueRunning) {
        _itemQueue = null;
      }
      _stashPendingReview();
      _namedRead = named;
      _stage = ScanSessionStage.starting;
      _session = null;
      _sessionError = null;
      _startError = null;
      _resolutionBlock = null;
      _pendingStartEvents.clear();
      _resetProjection();
      _control = ScannerControlState.running;
      _pauseReason = null;
    });
    // 세션의 첫 적용 base revision: 시작 직전 state를 다시 읽어 권위값을 맞춘다. 읽지 못하면 이미 받은 값을
    // 그대로 쓰고 알린다(적용은 revision_conflict 재조회로 다시 맞춘다).
    final baseProfileId = _profile?.id;
    if (baseProfileId != null) {
      try {
        await _reloadRepositoryState(baseProfileId);
      } catch (error) {
        if (!_disposed && _profile?.id == baseProfileId) {
          _update(
            () => _candidateNotice =
                '스캔 시작 전 현재값을 다시 읽지 못했습니다: ${repositoryLoadErrorText(error)}',
          );
        }
      }
      if (_disposed) return;
    }
    // IFG1 · IFG2: 아이템 세션은 시작할 때마다 전경 권한을 한 번 요청한다(시작 버튼을 동의로 본다). 창 붙이기가 게임을 앞으로
    // 보내므로 그 앞에서 요청한다. 결과와 상관없이 이어 간다. R-60(⑩): 학생 전체 스캔도 옆 창을 붙이고 게임을 앞에 둬야
    // 읽으므로 같은 자리에서 요청한다(⑧ 실기: 세션은 시작됐는데 게임 전경 대기 0명). 학생 1명 · 전술 로비는 여기서 요청하지
    // 않는다. 대기 중 dispose면 창 붙이기도 세션 시작도 하지 않는다(큐 첫 종류는 아직 붙이지 않았고, 이미 붙어 있으면 복귀는
    // dispose가 했다).
    final fullStudent =
        _kind == ScannerKind.student && mode == StudentScanMode.full;
    if (_kind == ScannerKind.inventory || fullStudent) {
      try {
        await _grantForeground();
      } catch (_) {
        if (!_disposed) {
          _recordDiagnostic(
            const ForegroundGrantResult(
              ForegroundGrantCode.unavailable,
            ).diagnosticLine,
          );
        }
      }
      if (_disposed) return;
    }
    // 아이템은 포그라운드(FE8-g3, 시안 Scan-Item-Run, FD-141 (a)): 큐의 첫 종류에서 한 번 플래너 창을 게임 창 옆
    // 진행 창으로 줄이고, 큐가 끝날 때 되돌린다. R-56(사용자 11-28 17:28): 학생 스캔도 게임을 앞에 두고 하므로 같은 진행 창을
    // 붙인다 — 학생 전체 스캔만(약 8분 · 1명 스캔은 10초라 창을 줄였다 펴지 않는다). 끝나면(완료 · 실패 · 중지) 바로
    // 되돌린다([scanStudentCompanionStateFor]). 줄이지 못하면(네이티브 실패 · 가상
    // 대상) 진행 창 없이 스캔을 계속한다 — 진행은 스캔 탭 · 머리글 칩에 남는다.
    var queueEnded = false;
    final queue = _itemQueue;
    final dockStudent =
        _kind == ScannerKind.student && mode == StudentScanMode.full;
    final dockInventory =
        _kind == ScannerKind.inventory && queue != null && queue.index == 0;
    if ((dockStudent || dockInventory) && !_companionActive && _dockAvailable) {
      _dockCloseTimer?.cancel();
      _dockCloseTimer = null;
      try {
        await windowDockService
            .dockBeside(target.id)
            .timeout(scanItemDockTimeout);
        if (_disposed) {
          await windowDockService.restore();
          return;
        }
        _companionActive = true;
        _publishCompanion();
      } catch (_) {
        // 진행 창 없이 계속한다.
      }
      if (_disposed) return;
    }
    try {
      final profileId = _profile?.id;
      if (named != null &&
          (!identical(_namedRead, named) ||
              _profile?.id != named.profileId ||
              !connected ||
              selectedTarget?.id != target.id)) {
        _update(() => _finishNamedRead(named));
        return;
      }
      final session = named != null
          ? await (_service as NamedStudentScanner).startNamedStudentScan(
              target.id,
              named.studentId,
              profileId: named.profileId,
            )
          : await scanner.startScannerSession(
              _kind,
              target.id,
              profileId: profileId,
              studentScanMode: mode,
              inventoryScanProfile: _kind == ScannerKind.inventory
                  ? _inventoryScanProfile
                  : null,
            );
      if (named != null && (_disposed || !identical(_namedRead, named))) {
        await scanner.cancelScannerSession(session);
        return;
      }
      if (_disposed) return;
      _update(() {
        _session = session;
        _sessionProfiles[session.id] = profileId;
        _recentDetails[_sessionKey(
          session.id,
          session.generation,
        )] = ScanRecentDetail(
          startedAt: startedAt,
          inventoryScanProfile: session.kind == ScannerKind.inventory
              ? _inventoryScanProfile
              : null,
        );
        final current = _itemQueue;
        if (session.kind == ScannerKind.inventory &&
            current != null &&
            current.running) {
          _itemQueue = current.withSession(session);
        }
        _stage = ScanSessionStage.running;
        final buffered = List<ScannerEvent>.from(_pendingStartEvents);
        _pendingStartEvents.clear();
        for (final event in buffered) {
          if (event.sessionId == session.id &&
              event.generation == session.generation) {
            _applyEvent(event);
          }
        }
        queueEnded = _settleQueueOnTerminal();
      });
      _publishCompanion();
      if (queueEnded) await _continueQueue();
    } catch (error) {
      if (_disposed) return;
      if (named != null) {
        _update(() => _finishNamedRead(named, startError: error));
        return;
      }
      var queueFailed = false;
      final resolution = ScanResolutionBlock.fromError(error);
      _update(() {
        _stage = ScanSessionStage.idle;
        _sessionError = scanStartErrorText(error);
        _startError = error;
        if (_isRecognitionAssetsMissing(error)) {
          _recognitionAssetsMissing = true;
        }
        if (resolution != null) {
          _resolutionBlock = resolution;
          final queue = _itemQueue;
          _resolutionQueueProfiles = queue == null
              ? null
              : [for (final kind in queue.kinds) kind.profile];
        }
        // 차례 스캔: 이 종류만 실패로 두고 다음 종류로 간다.
        final current = _itemQueue;
        if (current != null &&
            current.running &&
            current.current.session == null) {
          _itemQueue = current.ended(ScanQueueStatus.failed);
          queueFailed = true;
        }
      });
      if (queueFailed) {
        await _continueQueue();
      } else if (_companionActive && !itemQueueRunning) {
        await _closeCompanion();
      }
    }
  }

  /// 네이티브 창 붙이기(`ba_planner/window_dock`)는 Windows 러너에만 있다. 기본 서비스면 Windows에서만 부르고, 다른 플랫폼
  /// (시험 기본 플랫폼 포함)에서는 진행 창 없이 진행한다. 주입한 서비스는 언제나 부른다.
  bool get _dockAvailable =>
      windowDockService is! WindowsWindowDockService ||
      defaultTargetPlatform == TargetPlatform.windows;

  /// 큐의 지금 종류가 끝난 뒤: 다음 종류가 있으면 시작하고, 시작할 수 없으면 남은 종류를 `읽지 않음`으로 끝낸다. 큐가
  /// 끝났으면 [_finishQueue].
  Future<void> _continueQueue() async {
    final queue = _itemQueue;
    if (_disposed || queue == null) return;
    if (!queue.running) {
      _finishQueue();
      return;
    }
    if (queue.current.session != null ||
        (_stage != ScanSessionStage.idle &&
            _stage != ScanSessionStage.terminal)) {
      return;
    }
    if (!canStart) {
      _update(() => _itemQueue = queue.stopped());
      _finishQueue();
      return;
    }
    _update(() {
      _kind = ScannerKind.inventory;
      _inventoryScanProfile = queue.current.profile;
    });
    _publishCompanion();
    await start();
  }

  /// 지금 세션이 terminal이고 그것이 큐의 지금 종류면 큐에 결과를 적는다(_update 안에서, [_recordRecent] 뒤에 부른다).
  /// 큐가 바뀌었으면 true.
  bool _settleQueueOnTerminal() {
    final queue = _itemQueue;
    final session = _session;
    if (queue == null ||
        !queue.running ||
        session == null ||
        _stage != ScanSessionStage.terminal ||
        queue.indexOf(session) != queue.index) {
      return false;
    }
    final status = switch (_outcome) {
      'completed' => ScanQueueStatus.completed,
      'cancelled' => ScanQueueStatus.cancelled,
      _ => ScanQueueStatus.failed,
    };
    final result = _recent
        .where(
          (item) =>
              item.sessionId == session.id &&
              item.generation == session.generation,
        )
        .firstOrNull;
    _itemQueue = queue.ended(status, count: _progressCurrent, result: result);
    return true;
  }

  /// 큐가 끝났다(한 번만): 여러 종류면 후보가 남은 첫 종류를 검토 화면에 열고, 진행 창은 중지면 바로, 아니면 끝 카드를 잠시
  /// 보인 뒤 닫는다(시안 `곧 플래너가 앞으로 오고 결과 검토가 열립니다`).
  void _finishQueue() {
    final queue = _itemQueue;
    if (_disposed || queue == null || queue.running) return;
    if (_finishedQueueId == queue.id) return;
    _finishedQueueId = queue.id;
    if (queue.length > 1) {
      final first = queue.kinds
          .map(itemQueueResult)
          .where((result) => result != null && result.candidates.isNotEmpty)
          .firstOrNull;
      final shown = _session;
      if (first != null &&
          (shown == null ||
              first.sessionId != shown.id ||
              first.generation != shown.generation)) {
        _update(() => _showSummary(first));
      }
    }
    // 아이템 결과 검토 보드는 모든 종류를 한 번에 보인다: 보이지 않는 종류 후보의 미식별 슬롯도 읽는다(FE8-g5b).
    for (final kind in queue.kinds) {
      for (final candidate in itemQueueResult(kind)?.candidates ?? const []) {
        _ensureUnresolvedSlots(candidate);
      }
    }
    if (!_companionActive) return;
    if (queue.end == ScanQueueEnd.cancelled) {
      unawaited(_closeCompanion());
      return;
    }
    _publishCompanion();
    _dockCloseTimer?.cancel();
    _dockCloseTimer = Timer(scanItemDockCloseDelay, () {
      _dockCloseTimer = null;
      unawaited(_closeCompanion());
    });
  }

  Future<void> cancel() async {
    final scanner = _scanner;
    final session = _session;
    if (scanner == null ||
        session == null ||
        _stage != ScanSessionStage.running) {
      return;
    }
    _update(() {
      _stage = ScanSessionStage.cancelling;
      _sessionError = null;
    });
    _publishCompanion();
    try {
      await scanner.cancelScannerSession(session);
      if (!_disposed) _update(() {});
    } catch (error) {
      if (!_disposed) {
        _update(() {
          _stage = ScanSessionStage.running;
          _sessionError = 'Cancel request failed: $error';
        });
      }
    }
  }

  /// CP1b: 지금 구간을 승인한다. 한 lease에 한 번만 보낸다(이미 보냈거나 · 끝났거나 · arming 이후면 보내지 않는다).
  /// 승인 receipt는 같은 lease가 아직 requested일 때만 `손을 떼 주세요`로 바꾸고, active는 event · snapshot만 따른다.
  Future<void> approveInputSection() =>
      _answerInputSection(ScannerInputDecision.approve);

  /// CP1b: 지금 구간을 거절한다(한 lease에 한 번). 거절 뒤 `ended` · `paused` event가 패널을 닫고 사유를 보인다.
  Future<void> declineInputSection() =>
      _answerInputSection(ScannerInputDecision.decline);

  Future<void> _answerInputSection(ScannerInputDecision decision) async {
    final session = _session;
    final section = _inputSection;
    final service = _inputSections;
    if (!canAnswerInputSection ||
        session == null ||
        section == null ||
        service == null) {
      return;
    }
    final leaseId = section.leaseId;
    _update(() {
      _answeredLeases.add(leaseId);
      _inputAnswerBusy = true;
      _inputSectionNotice = null;
    });
    try {
      if (decision == ScannerInputDecision.approve) {
        // SF1: 승인을 보내기 직전에 현재 backend 자식 프로세스에만 전경 권한을 넘긴다(결과와 상관없이 승인은 보낸다).
        final grant = await _grantForeground();
        if (_disposed || !identical(_session, session)) return;
        final current = _inputSection;
        if (current == null ||
            current.leaseId != leaseId ||
            current.state != ScannerInputSectionState.requested ||
            _stage != ScanSessionStage.running) {
          // 권한을 묻는 동안 구간이 끝났다(만료 · 취소 · 끝) — 늦은 승인은 보내지 않는다(CP1b 규칙).
          return;
        }
        _update(() => _foregroundGrant = (leaseId: leaseId, result: grant));
      }
      final receipt = await service.answerScannerInputSection(
        session,
        leaseId: leaseId,
        decision: decision,
      );
      if (_disposed || !identical(_session, session)) return;
      _update(() {
        final current = _inputSection;
        final sameRequested =
            current != null &&
            current.leaseId == leaseId &&
            current.state == ScannerInputSectionState.requested;
        if (receipt.accepted &&
            receipt.reason == ScannerInputReceiptReason.approved &&
            receipt.state == ScannerInputSectionState.arming &&
            sameRequested) {
          _armingLeaseId = leaseId;
          _inputSectionSince = now();
        } else if (!receipt.accepted && sameRequested) {
          _inputSectionNotice = scanInputReceiptText(receipt.reason);
        }
      });
    } catch (error) {
      if (!_disposed && identical(_session, session)) {
        _update(() => _inputSectionNotice = '결정을 보내지 못했습니다: $error');
      }
    } finally {
      if (!_disposed) _update(() => _inputAnswerBusy = false);
    }
  }

  /// SF1 · IFG1 · IFG2 · RFG1 · R-25b: 전경 권한 요청 한 번(입력 구간 승인 직전 · 아이템 세션 시작 앞의 창 붙이기보다 먼저 ·
  /// 아이템 이어서 직전 · 아이템 상세 확인 직전 — 부르는 때 넷은 `foreground_grant_service.dart` 머리 주석, 현재 PID가 없으면 채널
  /// 호출 0). 결과는 진단 기록에 남긴다. IFG3: 같은 순간의 앱 상태를 함께 넘긴다. IFG4: 앞 창 판정은 runner 하나(앱 상태는 기록만).
  Future<ForegroundGrantResult> _grantForeground() async {
    final service = _service;
    final result = await requestBackendForeground(
      identity: service is BackendProcessIdentityService
          ? service as BackendProcessIdentityService
          : null,
      grants: foregroundGrantService,
      lifecycle: plannerLifecycle(),
    );
    if (!_disposed) _recordDiagnostic(result.diagnosticLine);
    return result;
  }

  /// FB-10a 일시정지 요청. 응답이 `pauseRequested`면 "멈추는 중"으로 두고, 실제 멈춤은 `paused` 이벤트로 바꾼다.
  /// `paused` 이벤트가 응답보다 먼저 와도 상태를 되돌리지 않는다.
  ///
  /// R-42(XB 계약안): 자동 재개 대기([autoResumeWait]) 중에도 보낸다 — 수동이 우선해 백엔드가 같은 멈춤의 사유를 `user`로
  /// 바꾸고 `paused` 사건 · snapshot으로 알린다. 응답이 `paused`면 그 사유를 바로 쓰고, 그 밖 응답은 사건을 기다린다.
  Future<void> pause() async {
    final scanner = _scanner;
    final session = _session;
    final fromAutoWait = autoResumeWait;
    if (scanner == null ||
        session == null ||
        _stage != ScanSessionStage.running ||
        (_control != ScannerControlState.running && !fromAutoWait) ||
        _controlBusy) {
      return;
    }
    _update(() {
      _controlBusy = true;
      _sessionError = null;
    });
    _publishCompanion();
    try {
      final control = await scanner.pauseScannerSession(session);
      if (_disposed || !identical(_session, session)) return;
      _update(() {
        if (_stage != ScanSessionStage.running) return;
        if (_control == ScannerControlState.running) {
          if (control.controlState == ScannerControlState.pauseRequested ||
              control.controlState == ScannerControlState.paused) {
            _control = control.controlState;
            _pauseReason = control.reason;
            _resumeEffect = control.resumeEffect;
          }
          return;
        }
        // R-42: 자동 재개 대기에서 보낸 일시정지 — 멈춤은 그대로고 사유만 응답을 따른다(멈춘 상태를 요청 중으로 되돌리지 않는다).
        if (fromAutoWait &&
            _control == ScannerControlState.paused &&
            control.controlState == ScannerControlState.paused) {
          _pauseReason = control.reason;
          _resumeEffect = control.resumeEffect;
        }
      });
    } catch (error) {
      if (!_disposed) {
        _update(() => _sessionError = '일시정지 요청이 실패했습니다: $error');
      }
    } finally {
      if (!_disposed) {
        _update(() => _controlBusy = false);
        _publishCompanion();
      }
    }
  }

  /// FB-10a 이어서. 받아들여지면 `resumed` 이벤트와 함께 진행으로 돌아간다. 대상 창이 준비되지 않아 거절되면
  /// 일시정지에 남고 사유만 바꾼다(이벤트 없이 응답으로만 온다).
  /// RFG1(XB ISD1 재실기 2026-11-09 15:16 · 15:19, 사용자 결정 2026-11-09): 이어서를 누르면 플래너가 앞 창이 되므로, 아이템
  /// 세션은 이어서를 보내기 직전에 전경 권한을 한 번 요청한다. 시작 앞 요청과 같은 규칙이다 — 결과와 상관없이 이어 가고, 예외면
  /// `unavailable` 진단 줄을 남긴다. 학생 · 전술 로비는 요청하지 않는다(학생은 재승인 때 승인 직전 요청이 있다). 누름 잠금은 요청보다
  /// 먼저 켠다(이중 누름 방지). 기다린 뒤 dispose · 같은 세션 · 진행 중 · 일시정지가 하나라도 아니면 이어서를 보내지 않는다.
  ///
  /// R-42: 자동 재개 대기([autoResumeWait])에는 보내지 않는다 — '이어서'가 없고 백엔드가 스스로 이어 간다.
  Future<void> resume() async {
    final scanner = _scanner;
    final session = _session;
    if (scanner == null ||
        session == null ||
        _stage != ScanSessionStage.running ||
        _control != ScannerControlState.paused ||
        autoResumeWait ||
        _controlBusy) {
      return;
    }
    _update(() {
      _controlBusy = true;
      _sessionError = null;
    });
    _publishCompanion();
    try {
      if (_kind == ScannerKind.inventory) {
        try {
          await _grantForeground();
        } catch (_) {
          if (!_disposed) {
            _recordDiagnostic(
              const ForegroundGrantResult(
                ForegroundGrantCode.unavailable,
              ).diagnosticLine,
            );
          }
        }
        if (_disposed ||
            !identical(_session, session) ||
            _stage != ScanSessionStage.running ||
            _control != ScannerControlState.paused) {
          return;
        }
      }
      final control = await scanner.resumeScannerSession(session);
      if (_disposed || !identical(_session, session)) return;
      _update(() {
        // 받아들여졌으면 백엔드가 `resumed` 이벤트를 응답보다 먼저 낸다. 진행으로의 전환은 그 이벤트만 따른다
        // (그 사이 새 `paused`가 왔다면 응답으로 덮지 않는다).
        if (_stage != ScanSessionStage.running || control.accepted) return;
        if (control.controlState == ScannerControlState.paused &&
            _control == ScannerControlState.paused) {
          _pauseReason = control.reason;
          _resumeEffect = control.resumeEffect;
        }
      });
    } catch (error) {
      if (!_disposed) {
        _update(() => _sessionError = '이어서 요청이 실패했습니다: $error');
      }
    } finally {
      if (!_disposed) {
        _update(() => _controlBusy = false);
        _publishCompanion();
      }
    }
  }

  Future<void> recoverSnapshot() async {
    final scanner = _scanner;
    final session = _session;
    if (scanner == null || session == null || _recovering) return;
    _update(() {
      _recovering = true;
      _sessionError = null;
    });
    var queueEnded = false;
    try {
      final snapshot = await scanner.scannerSnapshot(session);
      if (_disposed || !identical(_session, session)) return;
      // R-42(XB 회신 #9): 입력 제어 집계는 화면에 보이지 않고 진단 기록에만 남긴다.
      if (snapshot.inputControlDiagnostics case final diagnostics?) {
        _recordDiagnostic(diagnostics.diagnosticLine);
      }
      _update(() {
        _resetProjection();
        _stage = ScanSessionStage.running;
        for (final candidate in snapshot.candidates) {
          _keepCandidate(candidate);
        }
        for (final event in snapshot.events) {
          _applyEvent(event, recordRecent: false);
        }
        if (snapshot.terminal != null && _stage != ScanSessionStage.terminal) {
          _outcome = snapshot.terminal;
          _stage = ScanSessionStage.terminal;
        }
        // X2V: terminal 이벤트를 놓쳤으면 snapshot의 끝 기록을 쓴다.
        _termination ??= snapshot.termination;
        _inputFailure ??= snapshot.inputFailure;
        // FB-10a: 이벤트 틈·거절된 이어서의 사유 변경은 snapshot의 제어 상태가 권위값이다.
        _control = snapshot.controlState == ScannerControlState.terminal
            ? ScannerControlState.running
            : snapshot.controlState;
        _pauseReason = snapshot.reason;
        _resumeEffect = snapshot.resumeEffect;
        // CP1b: 구간도 snapshot이 권위값이다(arming은 snapshot 값으로만 — 화면 복구가 권한을 다시 내주지 않는다).
        if (snapshot.hasInputSection) {
          final section = snapshot.inputSection;
          if (section?.leaseId != _inputSection?.leaseId ||
              section?.state != _inputSection?.state) {
            _inputSectionSince = now();
          }
          _inputSection = _stage == ScanSessionStage.terminal ? null : section;
          _armingLeaseId = null;
        }
        if (_stage == ScanSessionStage.terminal) {
          final named = _namedRead != null;
          _recordRecent();
          if (!named) {
            // The snapshot belongs to the original scan. Reapply its review-only
            // substitutions after recording the unmodified session history.
            for (final source in _candidates.values.toList()) {
              final replacement = _namedRows[_candidateKey(source)]?.candidate;
              if (replacement != null) {
                _candidates.remove(source.id);
                _keepCandidate(replacement);
              }
            }
          }
        }
        queueEnded = _settleQueueOnTerminal();
      });
      // 스냅숏으로 바뀐 진행 · 일시정지를 진행 창에도 보인다(FE8-f1 버그 표 3).
      _publishCompanion();
      if (queueEnded) await _continueQueue();
    } catch (error) {
      if (!_disposed) {
        _update(() {
          _sessionError =
              'Snapshot recovery failed; the previous projection was kept: $error';
        });
      }
    } finally {
      if (!_disposed) _update(() => _recovering = false);
    }
  }

  Future<void> exportStudentDiagnostic() async {
    final scanner = _scanner;
    final repository = _repository;
    final profile = _profile;
    final session = _session;
    if (!canExportStudentDiagnostic ||
        scanner == null ||
        repository == null ||
        profile == null ||
        session == null) {
      return;
    }
    _update(() {
      _exportingStudentDiagnostic = true;
      _candidateNotice = null;
    });
    try {
      final results = await Future.wait<Object>([
        scanner.scannerSnapshot(session),
        retryRepositoryBusy(() => repository.loadRepositoryState(profile.id)),
      ]);
      final generatedAt = now();
      // CP1b(CF 15:13 ⑦): 학생 완료 진단 JSON에는 첫 C안 slice에서 구간 event를 넣지 않는다(event enum 그대로).
      final snapshot = results[0] as ScannerSessionSnapshot;
      final document = buildStudentScanDiagnosticDocument(
        session: session,
        snapshot: snapshot.withEvents([
          for (final event in snapshot.events)
            if (!event.eventKind.isInputSection) event,
        ]),
        repositoryState: results[1] as RepositoryState,
        generatedAt: generatedAt,
      );
      final path = await studentScanDiagnosticFileService.save(
        suggestedName: defaultStudentScanDiagnosticFileName(
          session,
          generatedAt,
        ),
        contents: encodeStudentScanDiagnosticDocument(document),
      );
      if (_disposed || path == null) return;
      _update(() {
        _acceptRepositoryState(results[1] as RepositoryState);
        _candidateNotice = '학생 스캔 진단 파일을 저장했습니다.';
      });
    } catch (error) {
      if (!_disposed) {
        _update(() => _candidateNotice = '학생 스캔 진단 추출 실패: $error');
      }
    } finally {
      if (!_disposed) _update(() => _exportingStudentDiagnostic = false);
    }
  }

  // ---- 이벤트 ----

  void _handleStreamError(Object error, StackTrace stackTrace) {
    if (_disposed || _session == null) return;
    _update(
      () => _sessionError = 'Scanner event stream needs recovery: $error',
    );
    unawaited(recoverSnapshot());
  }

  void _handleEvent(ScannerEvent event) {
    if (_disposed) return;
    if (_stage == ScanSessionStage.starting && _session == null) {
      _pendingStartEvents.add(event);
      return;
    }
    final session = _session;
    if (session == null ||
        event.sessionId != session.id ||
        event.generation != session.generation ||
        _stage == ScanSessionStage.terminal) {
      return;
    }
    var queueEnded = false;
    _update(() {
      _applyEvent(event);
      queueEnded = _settleQueueOnTerminal();
    });
    _publishCompanion();
    // R-60(⑩): 옆 창 클릭 · 키는 게임 밖 입력이라 자동 대기가 되고, 손을 떼면 백엔드가 게임을 앞으로 되돌린다. 그때 플래너가
    // 앞이므로 여기서 전경 권한을 다시 넘긴다 — 그러지 않으면 되돌리기가 거절돼 게임이 앞으로 오지 않았다(⑧ 실기: 클릭 뒤
    // 50초 · 키 뒤 44초 복귀 0). 플래너가 앞이 아니면 runner가 `not_foreground`로 답하고 그대로다.
    if (_companionActive &&
        event.eventKind == ScannerEventKind.paused &&
        event.pauseReason == ScannerPauseReason.inputFocusChanged) {
      unawaited(_regrantForeground());
    }
    if (queueEnded) {
      unawaited(_continueQueue());
    } else if (_companionActive &&
        event.eventKind == ScannerEventKind.terminal &&
        !itemQueueRunning) {
      unawaited(_closeCompanion());
    }
    // ㉓ B4(사용자 12-06 14:18 · CM 15:05 — 13번의 뜻): `input_finished`에서 진행 창을 닫지 않는다(장비 · 아이템 모두).
    // 분석이 끝날 때(`terminal`)까지 작은 진행 창이 그대로 있고, '분석 중' 보드는 진행 창이 없을 때만 보인다.
  }

  /// 진행 창 값을 셸에 다시 낸다(진행 창이 열려 있을 때만). 값은 큐 · 세션으로 만든다([scanCompanionStateFor]).
  void _publishCompanion() {
    if (!_companionActive || _disposed) return;
    final state =
        scanCompanionStateFor(this) ?? scanStudentCompanionStateFor(this);
    if (state != null) onCompanionChanged?.call(state);
  }

  Future<void> _regrantForeground() async {
    try {
      await _grantForeground();
    } catch (_) {
      if (!_disposed) {
        _recordDiagnostic(
          const ForegroundGrantResult(
            ForegroundGrantCode.unavailable,
          ).diagnosticLine,
        );
      }
    }
  }

  Future<void> _closeCompanion() async {
    if (!_companionActive) return;
    _companionActive = false;
    try {
      await windowDockService.restore();
    } finally {
      if (!_disposed) onCompanionChanged?.call(null);
    }
  }

  // ---- R-89 아이템 결과 이벤트 ----

  /// R-89: 지금 세션의 `input_finished`(마지막 게임 입력 뒤 한 번). 오기 전이면 null.
  ScannerInventoryInputFinished? _inputFinished;

  /// R-89: 지금 세션의 칸 결과(`slot_read`) — 칸 번호마다 revision이 큰 것. 최종 후보가 오면 화면은 최종 후보만 쓴다.
  final Map<int, ScannerInventorySlotRead> _slotReads = {};

  ScannerInventoryInputFinished? get inventoryInputFinished => _inputFinished;

  /// R-89: 받은 칸 결과(칸 번호 순).
  List<ScannerInventorySlotRead> get inventorySlotReads {
    final reads = _slotReads.values.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    return List.unmodifiable(reads);
  }

  /// R-89: 게임 입력은 끝났고 분석이 아직 끝나지 않았다(`input_finished` 뒤 `terminal` 전) — 결과 창 머리의 '분석 중' 띠.
  bool get inventoryAnalyzing =>
      _kind == ScannerKind.inventory &&
      _inputFinished != null &&
      _stage == ScanSessionStage.running;

  void _applyEvent(ScannerEvent event, {bool recordRecent = true}) {
    switch (event.eventKind) {
      case ScannerEventKind.inputFinished:
        _inputFinished = event.inputFinished;
        break;
      case ScannerEventKind.slotRead:
        final read = event.slotRead;
        if (read != null &&
            (_slotReads[read.index]?.revision ?? 0) < read.revision) {
          _slotReads[read.index] = read;
        }
        break;
      case ScannerEventKind.phase:
        _phase = event.payload['phase'] as String?;
        break;
      case ScannerEventKind.progress:
        _progressCurrent = event.payload['current'] as int?;
        _progressTotal = event.payload['total'] as int?;
        _messageKey = event.payload['message_key'] as String?;
        break;
      case ScannerEventKind.feedback:
        final studentId = event.payload['student_id'];
        final field = event.payload['field'];
        if (field == 'student_id' && studentId is String) {
          _liveFeedbackStudentId = studentId;
          _observedStudentIds
            ..remove(studentId)
            ..insert(0, studentId);
          if (!_visitedStudentIds.contains(studentId)) {
            _visitedStudentIds.add(studentId);
          }
        }
        break;
      case ScannerEventKind.diagnostic:
        final code = event.payload['code'];
        final message = event.payload['message'];
        _diagnostic = [
          code,
          message,
        ].where((item) => item is String && item.isNotEmpty).join(': ');
        break;
      case ScannerEventKind.candidate:
        final raw = event.payload['candidate'];
        if (raw is Map) {
          _keepCandidate(
            ScannerCandidate.fromWire(Map<String, dynamic>.from(raw)),
          );
        }
        break;
      case ScannerEventKind.paused:
        _control = ScannerControlState.paused;
        _pauseReason = event.pauseReason;
        _resumeEffect = event.resumeEffect;
        break;
      case ScannerEventKind.resumed:
        _control = ScannerControlState.running;
        _pauseReason = null;
        _resumeEffect = null;
        _endedSectionSinceRun = null;
        break;
      case ScannerEventKind.inputSectionRequired ||
          ScannerEventKind.inputSectionActive ||
          ScannerEventKind.inputSectionEnded:
        // CP1b: 구간은 event가 권위값이다. 끝난 구간은 패널을 닫는다(ended 보관은 권한 보관이 아니다).
        final section = event.inputSection;
        if (section != null) {
          _inputSection = section;
          _armingLeaseId = null;
          _inputSectionNotice = null;
          _inputSectionSince = now();
          // SF1: 마치지 못하고 끝난 구간은 다음 일시정지 이유 줄의 사실이다.
          if (section.state == ScannerInputSectionState.ended &&
              section.outcome != ScannerInputSectionOutcome.completed) {
            _endedSectionSinceRun = section;
          }
        }
        break;
      case ScannerEventKind.terminal:
        _outcome = event.payload['outcome'] as String?;
        final error = event.payload['error'];
        _terminalError = error is Map ? Map<String, dynamic>.from(error) : null;
        _termination = event.termination;
        _inputFailure = event.inputFailure;
        _inputSection = null;
        _armingLeaseId = null;
        _resumeEffect = null;
        _stage = ScanSessionStage.terminal;
        if (recordRecent) _recordRecent();
        break;
    }
  }

  void _keepCandidate(ScannerCandidate candidate) {
    final child = _namedResultOf(candidate);
    if (child != null && child.candidate.revision < candidate.revision) {
      child.candidate = candidate;
    }
    final current = _candidates[candidate.id];
    if (current == null || candidate.revision > current.revision) {
      _candidates[candidate.id] = candidate;
      _ensureUnresolvedSlots(candidate);
    }
  }

  /// 미식별 지정 · 학생 승인 등으로 오른 [candidate] revision을 둔다: 지금 보이는 세션이면 지금 후보로, 그리고 그 세션의
  /// 최근 기록에도 적어 둔다(아이템 결과 검토 보드의 다른 종류 후보 · 다른 기록을 열었다 돌아와도, 적용으로 지금 후보에서
  /// 빠진 뒤 최근 결과를 다시 열어도 잃지 않는다). 최근 기록을 바꿨으면 true. _update 안에서 부른다.
  bool _keepRevised(ScannerCandidate candidate) {
    final child = _namedResultOf(candidate);
    if (child != null && child.candidate.revision < candidate.revision) {
      child.candidate = candidate;
      if (_isShownCandidate(candidate)) _keepCandidate(candidate);
    }
    final shown = _session;
    if (shown != null &&
        shown.id == candidate.sessionId &&
        shown.generation == candidate.generation) {
      _keepCandidate(candidate);
    }
    var recentChanged = false;
    for (var index = 0; index < _recent.length; index += 1) {
      final item = _recent[index];
      if (item.sessionId != candidate.sessionId ||
          item.generation != candidate.generation) {
        continue;
      }
      if (!item.candidates.any(
        (old) => old.id == candidate.id && old.revision < candidate.revision,
      )) {
        continue;
      }
      _recent[index] = _recentWithCandidates(item, [
        for (final old in item.candidates)
          old.id == candidate.id ? candidate : old,
      ]);
      recentChanged = true;
    }
    return recentChanged;
  }

  // ---- 인벤토리 미식별 칸 ----

  /// 지금 보이는 세션의 후보 id → 후보 열쇠(없으면 null).
  String? _shownKey(String candidateId) {
    final shown = _candidates[candidateId];
    return shown == null ? null : _candidateKey(shown);
  }

  String? _shownSlotKey(String candidateId, int slot) {
    final key = _shownKey(candidateId);
    return key == null ? null : '$key:$slot';
  }

  static String _slotKey(ScannerCandidate candidate, int slot) =>
      '${_candidateKey(candidate)}:$slot';

  /// 인벤토리 후보의 미식별 슬롯을 아직 읽지 않았으면 읽는다(지금 보이는 세션이 아니어도 된다).
  void _ensureUnresolvedSlots(ScannerCandidate candidate) {
    final key = _candidateKey(candidate);
    if (candidate.kind != ScannerKind.inventory ||
        _unresolvedSlots.containsKey(key) ||
        _unresolvedLoading.contains(key)) {
      return;
    }
    unawaited(Future<void>.microtask(() => _loadUnresolvedSlots(candidate)));
  }

  /// [candidate]와 같은 후보(세션 · generation · id)의 지금 아는 최신본: 지금 보이는 세션이면 지금 후보, 아니면 최근 기록 · 큐.
  ScannerCandidate? _knownCandidate(ScannerCandidate candidate) {
    if (_isShownCandidate(candidate)) return _candidates[candidate.id];
    final sources = [
      ..._recent,
      for (final kind in _itemQueue?.kinds ?? const <ScanQueueKind>[])
        ?kind.result,
    ];
    for (final item in sources) {
      if (item.sessionId != candidate.sessionId ||
          item.generation != candidate.generation) {
        continue;
      }
      for (final known in item.candidates) {
        if (known.id == candidate.id) return known;
      }
    }
    return null;
  }

  Future<void> _loadUnresolvedSlots(ScannerCandidate candidate) async {
    final scanner = _scanner;
    final session = _sessionFor(candidate);
    if (scanner == null || session == null || _disposed) return;
    final key = _candidateKey(candidate);
    if (_unresolvedLoading.contains(key)) return;
    _update(() {
      _unresolvedLoading.add(key);
      _unresolvedErrors.remove(key);
      if (_isShownCandidate(candidate)) _candidateErrors.remove(candidate.id);
    });
    try {
      final result = await scanner.scannerUnresolvedSlots(session, candidate);
      if (_disposed) return;
      final current = _knownCandidate(candidate);
      if (current == null || current.revision != result.candidateRevision) {
        return;
      }
      _update(() => _unresolvedSlots[key] = result.slots);
    } catch (error) {
      if (!_disposed) {
        final message = _expireIfMissing(candidate, error)
            ? scanSessionExpiredText
            : '미식별 슬롯을 불러오지 못했습니다: $error';
        _update(() {
          _unresolvedErrors[key] = message;
          if (_isShownCandidate(candidate)) {
            _candidateErrors[candidate.id] = message;
          }
        });
      }
    } finally {
      if (!_disposed) _update(() => _unresolvedLoading.remove(key));
    }
  }

  /// R-25b-UI4: [token]을 넘기면 그 표지가 취소될 때(카드가 빠짐) 기다림을 그만둔다. 컨트롤러가 닫히면 넘겨받은 표지를
  /// 모두 취소한다.
  Future<String> readInventoryDetail(
    ScannerCandidate candidate,
    ScannerUnresolvedSlot slot, [
    ScannerDetailReadToken? token,
  ]) async {
    if (sessionExpiredOf(candidate)) throw StateError(scanSessionExpiredText);
    final session = _sessionFor(candidate);
    final scanner = _scanner;
    if (scanner is! ScannerInventoryDetailService ||
        session == null ||
        _disposed ||
        _knownCandidate(candidate)?.revision != candidate.revision) {
      throw StateError('현재 검토 중인 스캔에서 상세 확인을 시작할 수 없습니다.');
    }
    await _grantForeground();
    if (_disposed ||
        _knownCandidate(candidate)?.revision != candidate.revision) {
      throw StateError('검토 중인 후보가 바뀌었습니다.');
    }
    final read = token ?? ScannerDetailReadToken();
    _detailReadTokens.add(read);
    try {
      return await (scanner as ScannerInventoryDetailService)
          .readInventoryDetail(session, candidate, slot.slot, token: read);
    } finally {
      _detailReadTokens.remove(read);
    }
  }

  /// R-25b-UI4: 기다리는 중인 상세 확인 표지(닫힐 때 취소).
  final Set<ScannerDetailReadToken> _detailReadTokens = {};

  /// B-3①: 식별된 줄의 수량 조각 그림을 받을 수 있는가(서비스가 [ScannerQuantityCropService]).
  bool get quantityCropAvailable => _service is ScannerQuantityCropService;

  /// B-3①(R-32, XB 확정 2026-11-25): [candidate]의 현재 revision에서 식별된 칸 [observedSlot]의 수량 조각 그림
  /// (`scanner.review.quantity_crop`). 만료된 세션 · 모르는 후보 · 바뀐 revision이면 보내지 않는다([StateError]).
  Future<ScannerQuantityCrop> loadQuantityCrop(
    ScannerCandidate candidate,
    int observedSlot,
  ) async {
    final service = _service;
    if (service is! ScannerQuantityCropService || observedSlot < 0) {
      throw StateError('수량 조각 그림을 요청할 수 없습니다.');
    }
    final session = _sessionFor(candidate);
    if (session == null ||
        _disposed ||
        _knownCandidate(candidate)?.revision != candidate.revision) {
      throw StateError('검토 중인 후보가 바뀌었습니다.');
    }
    return (service as ScannerQuantityCropService).scannerQuantityCrop(
      session,
      candidate,
      observedSlot,
    );
  }

  Future<void> assignInventoryIdentity(
    ScannerCandidate candidate,
    ScannerUnresolvedSlot slot,
    String identity,
    bool persist,
  ) async {
    final scanner = _scanner;
    final key = _slotKey(candidate, slot.slot);
    if (sessionExpiredOf(candidate)) {
      _update(() => _identityErrors[key] = scanSessionExpiredText);
      return;
    }
    final session = _sessionFor(candidate);
    if (scanner == null || session == null) return;
    _update(() {
      _identityBusy.add(key);
      _identityErrors.remove(key);
      _candidateNotice = null;
    });
    try {
      final result = await scanner.assignScannerIdentity(
        session,
        candidate,
        slot: slot.slot,
        identity: identity,
        persist: persist,
      );
      if (_disposed) return;
      _update(() {
        _keepRevised(result.candidate);
        _unresolvedSlots[_candidateKey(candidate)] = result.slots;
        _identitySkipped.remove(key);
        _identityErrors.remove(key);
        _candidateNotice = persist
            ? '슬롯 ${slot.slot + 1} identity를 영구 승인 샘플로 저장했습니다.'
            : '슬롯 ${slot.slot + 1} identity를 이번 실행의 세션 은행에 추가했습니다.';
      });
    } catch (error) {
      if (!_disposed) {
        _update(() {
          _identityErrors[key] = _expireIfMissing(candidate, error)
              ? scanSessionExpiredText
              : 'identity 지정 실패: $error';
        });
      }
    } finally {
      if (!_disposed) _update(() => _identityBusy.remove(key));
    }
  }

  Future<void> skipInventoryIdentity(
    ScannerCandidate candidate,
    ScannerUnresolvedSlot slot,
  ) async {
    _update(() {
      _identitySkipped.add(_slotKey(candidate, slot.slot));
      _candidateNotice = '슬롯 ${slot.slot + 1}을 건너뛰었습니다. 후보는 partial 상태로 유지됩니다.';
    });
  }

  ScannerSession? _sessionFor(ScannerCandidate candidate) {
    if (sessionExpiredOf(candidate)) return null;
    final named = _namedResultOf(candidate);
    if (named != null) {
      return named.profileId == _profile?.id ? named.session : null;
    }
    final active = _session;
    if (active != null &&
        active.id == candidate.sessionId &&
        active.generation == candidate.generation) {
      return active;
    }
    for (final item in _recent) {
      if (item.sessionId == candidate.sessionId &&
          item.generation == candidate.generation) {
        return item.session;
      }
    }
    return null;
  }

  // ---- 학생 검토 ----

  /// 학생 재검증(`scanner.candidate.review` approve:false). X2AC: [relationshipUnownedIds]가 있으면 다른 복장 인연 답 전체를
  /// [relationshipRanks]와 함께 보낸다([ScannerRelationshipReviewService], contracts/scanner-relationship-review-v1). 둘 다
  /// null이면 두 칸을 보내지 않는다. [relationshipUnownedIds]만 null이면 예전처럼 랭크만 보낸다(옛 workspace).
  Future<void> revalidateStudentCandidate(
    ScannerCandidate candidate,
    Map<String, dynamic> payload,
    Map<int, int>? relationshipRanks,
    Set<String> confirmedFields, {
    Set<int>? relationshipUnownedIds,
  }) async {
    final scanner = _scanner;
    final session = _sessionFor(candidate);
    if (scanner == null || session == null) {
      // X2AB: 조용히 끝내지 않는다 — 그 행에 이유를 둔다(busy는 켜지 않았다). R-102: 끊긴 엔진의 세션이면 만료 안내.
      final text = sessionExpiredOf(candidate)
          ? scanSessionExpiredText
          : scanRevalidateUnavailableText;
      _update(() {
        _candidateErrors[candidate.id] = text;
        _candidateNotice = text;
      });
      return;
    }
    _update(() {
      _busyCandidateIds.add(candidate.id);
      _candidateErrors.remove(candidate.id);
      _candidateNotice = null;
    });
    // S6F: 가족 문맥이 있는 세션이면 응답 뒤(거절 포함) 형제 후보를 snapshot으로 다시 읽는다.
    final family = _hasReconciliationFamily(candidate);
    // S6F: 요청에는 읽기 전용 reconciliation을 넣지 않는다(서버는 있어도 버린다).
    final request = studentReviewRequestPayload(payload);
    try {
      final unowned = relationshipUnownedIds;
      final revised = await switch (scanner) {
        _ when unowned == null => scanner.reviewScannerCandidate(
          session,
          candidate,
          request,
          approve: false,
          reason: 'edited_and_revalidated_in_scan_page',
          relationshipRanks: relationshipRanks,
          confirmedFields: confirmedFields,
        ),
        final ScannerRelationshipReviewService relationships =>
          relationships.reviewScannerCandidateRelationships(
            session,
            candidate,
            request,
            approve: false,
            reason: 'edited_and_revalidated_in_scan_page',
            relationshipRanks: relationshipRanks ?? const {},
            relationshipUnownedIds: unowned,
            confirmedFields: confirmedFields,
          ),
        _ => throw StateError('relationship_unowned_ids_unsupported'),
      };
      if (_disposed) return;
      _update(() {
        _keepCandidate(revised);
        _candidateErrors.remove(candidate.id);
        _candidateNotice = '수정값을 revision ${revised.revision}에서 재검증했습니다.';
      });
      if (family) {
        final failure = await _rereadReconciliationFamily(scanner, session);
        if (failure != null && !_disposed) {
          _update(() {
            _candidateErrors[candidate.id] = failure;
            _candidateNotice = failure;
          });
        }
      }
    } catch (error) {
      if (!_disposed) {
        final conflict =
            family &&
            scanReconciliationErrorCode(error) == 'candidate_revision_conflict';
        // R-102: 백엔드가 세션을 모른다고 하면 만료로 적고(보드가 그 행을 잠근다) 만료 안내를 보인다.
        var message = conflict
            ? scanReconciliationRevisionConflictText
            : _expireIfMissing(candidate, error)
            ? scanSessionExpiredText
            : scanReviewRevalidateErrorText(error);
        if (conflict) {
          final failure = await _rereadReconciliationFamily(scanner, session);
          if (failure != null) message = '$message · $failure';
        }
        final text = message;
        if (!_disposed) {
          _update(() {
            _candidateErrors[candidate.id] = text;
            _candidateNotice = text;
          });
        }
      }
    } finally {
      if (!_disposed) _update(() => _busyCandidateIds.remove(candidate.id));
    }
  }

  /// S6F: [candidate] 세션이 전체 스캔 가족 문맥(reconciliation)을 가진 세션인가 — 요청 후보 또는 같은 세션 · generation의
  /// 지금 학생 후보 중 하나라도 payload에 `reconciliation` 키가 있다. 이때만 review 응답 뒤 snapshot을 다시 읽는다(기존 세션의
  /// 호출 수는 그대로).
  bool _hasReconciliationFamily(ScannerCandidate candidate) {
    bool has(ScannerCandidate item) =>
        item.kind == ScannerKind.student &&
        item.sessionId == candidate.sessionId &&
        item.generation == candidate.generation &&
        item.payload.containsKey(studentReconciliationPayloadKey);
    return has(candidate) || _candidates.values.any(has);
  }

  /// S6F: 가족 입력이 바뀌면 서버는 형제 후보의 receipt · 승인 상태를 무효화하고 revision을 올리지만 새 scanner event를 내지
  /// 않는다. 그래서 review 응답 뒤 [session] snapshot을 한 번 읽어 같은 세션 학생 후보의 revision · payload를 갱신한다. 지금
  /// 후보 · 최근 기록에 이미 있는 후보만, snapshot revision이 더 클 때만 바꾼다(응답보다 낡은 snapshot으로 덮지 않고, 적용 ·
  /// 폐기로 빠진 후보를 되살리지 않는다). 실패하면 화면은 그대로 두고 행 오류 문구를 돌려준다.
  Future<String?> _rereadReconciliationFamily(
    ScannerService scanner,
    ScannerSession session,
  ) async {
    final ScannerSessionSnapshot snapshot;
    try {
      snapshot = await scanner.scannerSnapshot(session);
    } catch (error) {
      return scanReconciliationRereadFailedText(error);
    }
    if (_disposed) return null;
    _update(() {
      for (final candidate in snapshot.candidates) {
        if (candidate.kind != ScannerKind.student ||
            candidate.sessionId != session.id ||
            candidate.generation != session.generation) {
          continue;
        }
        _keepNewerFamilyCandidate(candidate);
      }
    });
    return null;
  }

  /// [_rereadReconciliationFamily] 한 후보: 지금 후보 · 최근 기록에 있는 같은 id의 낮은 revision만 바꾼다. _update 안에서 부른다.
  /// X2SL: 검토 대기에 저장한 revision 그대로였던 후보가 가족 다시 읽기로만 revision이 올랐고 학생 id · values가 같으면 저장
  /// 표시를 새 revision으로 옮긴다(형제 입력이 바뀌어 서버가 올린 revision으로 다시 잠그지 않는다). 저장 뒤 고쳐 재검증한
  /// 후보는 지금 revision이 이미 저장 revision과 달라 옮기지 않는다('다시 저장 필요' 그대로).
  void _keepNewerFamilyCandidate(ScannerCandidate candidate) {
    final key = _candidateKey(candidate);
    final savedRevision = _deferredRevisions[key];
    ScannerCandidate? saved;
    final shown = _candidates[candidate.id];
    if (shown != null &&
        shown.sessionId == candidate.sessionId &&
        shown.generation == candidate.generation &&
        candidate.revision > shown.revision) {
      if (shown.revision == savedRevision) saved = shown;
      _candidates[candidate.id] = candidate;
    }
    for (var index = 0; index < _recent.length; index += 1) {
      final item = _recent[index];
      if (item.sessionId != candidate.sessionId ||
          item.generation != candidate.generation ||
          !item.candidates.any(
            (old) =>
                old.id == candidate.id && old.revision < candidate.revision,
          )) {
        continue;
      }
      saved ??= item.candidates
          .where(
            (old) => old.id == candidate.id && old.revision == savedRevision,
          )
          .firstOrNull;
      _recent[index] = _recentWithCandidates(item, [
        for (final old in item.candidates)
          old.id == candidate.id ? candidate : old,
      ]);
    }
    if (saved != null && _sameStudentValues(saved, candidate)) {
      _deferredRevisions[key] = candidate.revision;
    }
  }

  /// X2SL: 두 학생 후보의 학생 id · values가 같다(형제 다시 읽기의 reconciliation · evidence · 승인 변화는 보지 않는다).
  static bool _sameStudentValues(ScannerCandidate a, ScannerCandidate b) =>
      a.payload['student_id'] == b.payload['student_id'] &&
      historyCanonicalJson(a.payload['values']) ==
          historyCanonicalJson(b.payload['values']);

  /// X2AB: 재검증 뒤 [candidate]의 revision이 오르지 않았다(보드 어댑터가 부른다). 이번 재검증이 이미 이유를 남겼으면
  /// (실패 · 보낼 수 없음) 그대로 두고, 아니면 그 행에 [scanRevalidateUnchangedText]를 둔다.
  void noteStudentRevalidateUnchanged(ScannerCandidate candidate) {
    if (_disposed || _candidateErrors.containsKey(candidate.id)) return;
    _update(() {
      _candidateErrors[candidate.id] = scanRevalidateUnchangedText;
      _candidateNotice = scanRevalidateUnchangedText;
    });
  }

  Future<void> holdStudentCandidate(ScannerCandidate candidate) async {
    _update(() {
      _candidateNotice = '후보를 보류했습니다. 확정된 현재값은 변경되지 않았습니다.';
    });
  }

  /// ㉕-c S6(CM 12-07 20:10 · CF 권장안): '그대로'(확정값과 같은 값) 학생 후보를 저장 없이 다룬 것으로 닫는다. 백엔드 쓰기 0 —
  /// 확정값이 이미 이 값이라 적용할 것이 없고, 폐기(`discarded_in_scan_page`)와 달리 '그대로 둠'으로 남긴다. 후보는 지금
  /// 목록에서 빼고(적용 · 폐기와 같다) 받은 이미지 사본을 지운다. 검토 대기에 저장된 적이 있는 후보는 보드가 막는다(대기 행은
  /// 적용만 지운다).
  Future<void> keepStudentCandidateUnchanged(ScannerCandidate candidate) async {
    if (_disposed) return;
    _update(() {
      final key = _candidateKey(candidate);
      if (_isShownCandidate(candidate)) {
        _candidates.remove(candidate.id);
        _candidateErrors.remove(candidate.id);
      }
      _resolvedCandidates[key] = true;
      _keptCandidates.add(key);
      _releaseStudentCandidateImages(candidate);
      _candidateNotice = '그대로 두었습니다. 확정된 현재값은 변경되지 않았습니다.';
    });
  }

  Future<void> discardStudentCandidate(ScannerCandidate candidate) async {
    final scanner = _scanner;
    final session = _sessionFor(candidate);
    if (scanner == null || session == null) return;
    _update(() {
      _busyCandidateIds.add(candidate.id);
      _candidateNotice = null;
    });
    try {
      await scanner.reviewScannerCandidate(
        session,
        candidate,
        studentReviewRequestPayload(candidate.payload),
        approve: false,
        reason: 'discarded_in_scan_page',
      );
      if (_disposed) return;
      _update(() {
        _candidates.remove(candidate.id);
        _candidateErrors.remove(candidate.id);
        _resolvedCandidates[_candidateKey(candidate)] = false;
        _releaseStudentCandidateImages(candidate);
        _candidateNotice = '후보를 폐기했습니다. 확정된 현재값은 변경되지 않았습니다.';
      });
    } catch (error) {
      if (!_disposed) {
        final message = '후보 폐기 실패: $error';
        _update(() {
          _candidateErrors[candidate.id] = message;
          _candidateNotice = message;
        });
      }
    } finally {
      if (!_disposed) _update(() => _busyCandidateIds.remove(candidate.id));
    }
  }

  /// FB-10c: 승인·폐기·적용 성공 뒤 그 학생 후보의 검토 이미지(crop)를 이 세션의 보관물(지금 후보, 최근 스캔 요약,
  /// 시작 전 버퍼 이벤트)에서 지운다. 백엔드는 같은 시점에 자기 사본만 지우고 이미 보낸 사본은 회수하지 못한다.
  /// 보류·수정·재검증·적용 실패 동안과 다른 후보의 crop은 그대로 둔다. 최근 기록을 바꿔 [onRecentChanged]를 불렀으면
  /// true. _update 안에서 부른다.
  bool _releaseStudentCandidateImages(ScannerCandidate candidate) {
    if (candidate.kind != ScannerKind.student) return false;
    final child = _namedResultOf(candidate);
    if (child != null) {
      child.candidate = scannerCandidateWithoutReviewImages(child.candidate);
    }
    bool sameSession(String sessionId, int generation) =>
        sessionId == candidate.sessionId && generation == candidate.generation;
    final shown = _candidates[candidate.id];
    if (shown != null && sameSession(shown.sessionId, shown.generation)) {
      _candidates[candidate.id] = scannerCandidateWithoutReviewImages(shown);
    }
    for (var index = 0; index < _pendingStartEvents.length; index += 1) {
      final event = _pendingStartEvents[index];
      if (sameSession(event.sessionId, event.generation)) {
        _pendingStartEvents[index] = scannerEventWithoutCandidateImages(
          event,
          candidate.id,
        );
      }
    }
    var recentChanged = false;
    for (var index = 0; index < _recent.length; index += 1) {
      final item = _recent[index];
      if (!sameSession(item.sessionId, item.generation)) continue;
      final released = scannerRecentWithoutCandidateImages(item, candidate.id);
      if (identical(released, item)) continue;
      _recent[index] = released;
      recentChanged = true;
    }
    if (recentChanged) {
      onRecentChanged?.call(List<ScannerRecentSummary>.unmodifiable(_recent));
    }
    return recentChanged;
  }

  String _newApplyKey(ScannerCandidate approved) {
    _applyIntentSequence += 1;
    final stamp = now().microsecondsSinceEpoch.toRadixString(36);
    return 'scan-apply-${approved.id}-${approved.revision}-'
        '$stamp-$_applyIntentSequence';
  }

  /// 학생 결과 적용은 한 번에 하나씩 차례로 한다(FD-144 순차 적용). 뒤 적용은 앞 commit 응답 revision을
  /// expected로 쓴다. 기다리는 동안에도 후보 버튼은 바쁨으로 표시한다.
  Future<void> applyStudentCandidate(ScannerCandidate candidate) {
    final tappedProfileId = _profile?.id;
    _update(() => _busyCandidateIds.add(candidate.id));
    final run = _applyQueue.then((_) async {
      try {
        if (!_disposed) {
          await _applyStudentCandidateInOrder(candidate, tappedProfileId);
        }
      } finally {
        if (!_disposed) _update(() => _busyCandidateIds.remove(candidate.id));
      }
    });
    _applyQueue = run.catchError((Object _) {});
    return run;
  }

  /// [candidate]가 아직 지금 보이는 후보(같은 세션·generation)인가. 차례를 기다리거나 재시도하는 사이 새 스캔이
  /// 시작되면 이전 세션의 결과로 새 후보를 지우거나 빨갛게 만들지 않는다.
  bool _isShownCandidate(ScannerCandidate candidate) {
    final shown = _candidates[candidate.id];
    return shown != null &&
        shown.sessionId == candidate.sessionId &&
        shown.generation == candidate.generation;
  }

  Future<void> _applyStudentCandidateInOrder(
    ScannerCandidate candidate,
    String? tappedProfileId,
  ) async {
    final scanner = _scanner;
    final repository = _repository;
    final profile = _profile;
    final session = _sessionFor(candidate);
    if (profile != null &&
        tappedProfileId != null &&
        profile.id != tappedProfileId) {
      _update(() => _candidateNotice = '적용 차례를 기다리는 동안 계정이 바뀌어 적용하지 않았습니다.');
      return;
    }
    // 같은 의도의 재시도: 고정한 요청을 그대로 다시 보낸다(review 재호출·새 expected 없음). 고정한 expected를
    // 쓰므로 지금 state cache가 비어 있어도 보낼 수 있다.
    final retry = session == null || profile == null
        ? null
        : _pinnedRetryFor(session, candidate, profile.id);
    final expected = retry != null
        ? retry.expectedRepositoryRevision
        : (_repositoryState == null ? null : _repositoryRevision);
    if (scanner == null ||
        repository == null ||
        profile == null ||
        expected == null ||
        session == null) {
      _recordMissingApplyState(candidate);
      return;
    }
    try {
      await _commitCandidate(
        candidate,
        scanner: scanner,
        session: session,
        profileId: profile.id,
        expected: expected,
        retry: retry,
        approve: () => _approveStudentCandidate(candidate),
      );
    } catch (_) {
      // 실패는 _commitCandidate가 후보 오류 · 안내에 적었다(한 명 적용은 던지지 않는다).
    }
  }

  /// [session]의 [candidate]에 고정해 둔 같은 의도의 요청(같은 세션 · 후보 revision · 계정). 없으면 null.
  ScanPendingApply? _pinnedRetryFor(
    ScannerSession session,
    ScannerCandidate candidate,
    String profileId,
  ) {
    final pinned = _pendingApplies[scanPendingApplySlot(session, candidate.id)];
    return pinned != null && pinned.isRetryOf(session, candidate, profileId)
        ? pinned
        : null;
  }

  /// 적용에 필요한 계정 · 세션 · 저장소 상태가 없을 때(한 명 적용 · 보드 commit 공용 문구).
  String _recordMissingApplyState(ScannerCandidate candidate) {
    const message = '적용에 필요한 프로필 또는 세션 상태가 없습니다.';
    _update(() {
      _candidateErrors[candidate.id] = message;
      _candidateNotice = message;
    });
    return message;
  }

  /// FD-144 순차 적용 1단계(학생 결과 검토 보드 · 한 명 적용 공용): `scanner.candidate.review`(approve = true)로
  /// 승인한 새 revision 후보를 돌려준다. 이미 승인된 후보는 그대로 돌려준다. 받은 후보를 지금 후보(같은 세션일 때)와 같은
  /// 세션 · generation 최근 기록에 둔다 — 더 높은 revision일 때만(S6FA: commit으로 지금 후보에서 빠진 뒤 최근 결과를 다시
  /// 열어도 승인 revision · 등급 A), 백엔드가 승인 때 지운 crop을 이미 받은 사본에서도 지운다(FB-10c). 실패하면 던진다
  /// (후보 오류는 적지 않는다 — 보드가 그 학생에서 멈추고 표시한다). 처리하는 동안 후보는 바쁨이다.
  Future<ScannerCandidate> approveStudentCandidate(
    ScannerCandidate candidate,
  ) async {
    _update(() => _busyCandidateIds.add(candidate.id));
    try {
      return await _approveStudentCandidate(candidate);
    } catch (error) {
      // R-102: 백엔드가 세션을 모른다고 하면 만료로 적어 보드가 그 행을 잠그게 하고 만료 안내로 멈춘다.
      if (!_disposed && _expireIfMissing(candidate, error)) {
        throw const ScanApplyException(scanSessionExpiredText);
      }
      rethrow;
    } finally {
      if (!_disposed) _update(() => _busyCandidateIds.remove(candidate.id));
    }
  }

  Future<ScannerCandidate> _approveStudentCandidate(
    ScannerCandidate candidate,
  ) async {
    final scanner = _scanner;
    final session = _sessionFor(candidate);
    if (scanner == null || session == null) {
      throw ScanApplyException(_missingSessionText(candidate));
    }
    final approved = candidate.approved
        ? candidate
        : await scanner.reviewScannerCandidate(
            session,
            candidate,
            studentReviewRequestPayload(candidate.payload),
            approve: true,
            reason: 'applied_in_scan_page',
          );
    if (!_disposed) {
      _update(() {
        final recentRevised = _keepRevised(approved);
        // 백엔드는 승인 때 자기 crop을 지웠다. 이미 받은 사본도 같은 시점에 지운다.
        final notified = _releaseStudentCandidateImages(approved);
        if (recentRevised && !notified) {
          onRecentChanged?.call(
            List<ScannerRecentSummary>.unmodifiable(_recent),
          );
        }
      });
    }
    return approved;
  }

  /// FD-144 순차 적용 2단계(학생 결과 검토 보드): 승인한 후보 [approved]를 `scanner.candidate.commit`으로 적용하고
  /// 응답 repository revision을 돌려준다. 한 명 적용과 같은 규칙이다 — 새 idempotency key, 같은 의도(같은 세션 · 후보
  /// revision · 계정)의 재시도는 고정한 요청(key · expected)을 그대로 다시 보내고 [expectedRepositoryRevision]은 쓰지
  /// 않는다, 저장소 busy는 다시 시도, 실패는 분류해 후보 오류 · 안내에 적고, 성공하면 revision을 받고 후보를 빼고 state를
  /// 다시 읽는다. 실패하면 던진다(보드가 그 학생에서 멈추고 나머지를 남긴다). 다른 적용과 차례로 한다.
  Future<int> commitApprovedStudentCandidate(
    ScannerCandidate approved, {
    required int expectedRepositoryRevision,
  }) => _commitApproved(approved, expectedRepositoryRevision);

  /// ㉓ 7 D(CM 12-06 06:50 · MMC 02:13 측정): [body](학생 보드의 `검증된 n명 모두 저장`) 동안 commit 성공마다 하던
  /// state 다시 읽기(`state.get`)를 건너뛰고, 끝에 저장한 계정을 한 번만 다시 읽는다. 한 명마다 백엔드 전체 읽기 하나 ·
  /// RPC 하나 · 화면 갱신 하나가 빠진다. 실패한 commit은 지금처럼 그 자리에서 다시 읽는다. 끝 읽기가 실패하면 안내에 적는다.
  Future<T> deferringStateReload<T>(Future<T> Function() body) async {
    _deferStateReloadDepth += 1;
    try {
      return await body();
    } finally {
      _deferStateReloadDepth -= 1;
      final profileId = _deferredReloadProfileId;
      if (_deferStateReloadDepth == 0 && profileId != null) {
        _deferredReloadProfileId = null;
        if (!_disposed) {
          try {
            await _reloadRepositoryState(profileId);
          } catch (error) {
            if (!_disposed) {
              _update(
                () => _candidateNotice =
                    '결과를 저장했습니다. 현재값을 다시 읽지 못했습니다: '
                    '${repositoryLoadErrorText(error)}',
              );
            }
          }
        }
      }
    }
  }

  /// FD-146 부분 적용 1단계(아이템 결과 검토 보드, FE8-g5b): 승인한 칸만 남긴 [candidatePayload]로
  /// `scanner.candidate.review`(approve = true)를 보내고 승인한 새 revision 후보를 돌려준다. 보드는 원 결과 후보([candidate],
  /// 지금 후보 · 최근 기록의 revision)를 넘긴다 — 앞 부분 승인이 만든 revision이 더 높으면 그 revision에서 다시 review한다
  /// (후보 revision 검사). 앞 부분 승인과 같은 칸(같은 payload)이면 review를 다시 보내지 않고 그 승인 후보를 그대로 돌려준다
  /// (같은 의도의 commit 재전송이 같은 요청을 쓴다). 받은 후보는 지금 후보 · 최근 기록에 넣지 않는다([_approvedSubsets]).
  /// 실패하면 던진다(보드가 그 종류에서 멈춘다).
  Future<ScannerCandidate> approveInventoryCandidateSubset(
    ScannerCandidate candidate,
    Map<String, dynamic> candidatePayload,
  ) async {
    final scanner = _scanner;
    final session = _sessionFor(candidate);
    if (scanner == null ||
        session == null ||
        candidate.kind != ScannerKind.inventory) {
      throw ScanApplyException(_missingSessionText(candidate));
    }
    final key = _candidateKey(candidate);
    final previous = _approvedSubsets[key];
    if (previous != null &&
        previous.revision >= candidate.revision &&
        historyCanonicalJson(previous.payload) ==
            historyCanonicalJson(candidatePayload)) {
      return previous;
    }
    final base = previous != null && previous.revision > candidate.revision
        ? previous
        : candidate;
    final approved = await scanner.reviewScannerCandidate(
      session,
      base,
      candidatePayload,
      approve: true,
      reason: 'approved_subset_in_scan_item_review',
    );
    if (!_disposed) _approvedSubsets[key] = approved;
    return approved;
  }

  /// FD-146 부분 적용 2단계(아이템 결과 검토 보드): 부분 승인한 후보 [approved]를 적용하고 응답 repository revision을
  /// 돌려준다. 규칙은 [commitApprovedStudentCandidate]와 같다(새 idempotency key, 같은 의도의 재시도는 고정한 요청 그대로,
  /// 실패 분류 · 후보 오류 · 안내, 성공하면 revision을 받고 후보를 해결로 두고 state를 다시 읽는다, 실패하면 던진다).
  Future<int> commitApprovedInventoryCandidate(
    ScannerCandidate approved, {
    required int expectedRepositoryRevision,
  }) => _commitApproved(approved, expectedRepositoryRevision);

  /// 보드 commit 공용 본체(학생 · 아이템): 같은 차례 큐, 후보 바쁨, 상태 없음이면 오류를 적고 던짐, 같은 의도 재시도면
  /// 고정 요청(key · expected)을 그대로 보내고 [expectedRepositoryRevision]은 쓰지 않음, 성공 = 응답 revision(정수가 아니면
  /// 다시 읽은 [repositoryRevision], 그것도 없으면 [StateError]).
  Future<int> _commitApproved(
    ScannerCandidate approved,
    int expectedRepositoryRevision,
  ) {
    _update(() => _busyCandidateIds.add(approved.id));
    final run = _applyQueue.then((_) async {
      try {
        if (_disposed) throw StateError('scan session disposed');
        final scanner = _scanner;
        final profile = _profile;
        final session = _sessionFor(approved);
        if (scanner == null ||
            _repository == null ||
            profile == null ||
            session == null) {
          throw ScanApplyException(_recordMissingApplyState(approved));
        }
        final retry = _pinnedRetryFor(session, approved, profile.id);
        final committed = await _commitCandidate(
          approved,
          scanner: scanner,
          session: session,
          profileId: profile.id,
          expected:
              retry?.expectedRepositoryRevision ?? expectedRepositoryRevision,
          retry: retry,
        );
        final revision = committed ?? repositoryRevision;
        if (revision == null) {
          throw StateError('commit response has no repository revision');
        }
        return revision;
      } finally {
        if (!_disposed) _update(() => _busyCandidateIds.remove(approved.id));
      }
    });
    _applyQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// 적용 본체(한 명 적용 · 보드 commit 공용). [retry]가 있으면 고정한 요청을 그대로 다시 보내고, 없으면 [approve]
  /// (없으면 [candidate]가 이미 승인된 후보)로 승인한 뒤 새 key · [expected]로 보낸다. 성공하면 commit 응답 revision
  /// (정수가 아니거나 dispose 뒤면 null), 실패하면 분류해 후보 오류 · 안내에 적은 뒤 다시 던진다.
  Future<int?> _commitCandidate(
    ScannerCandidate candidate, {
    required ScannerService scanner,
    required ScannerSession session,
    required String profileId,
    required int expected,
    required ScanPendingApply? retry,
    Future<ScannerCandidate> Function()? approve,
  }) async {
    final slot = scanPendingApplySlot(session, candidate.id);
    if (retry == null) _pendingApplies.remove(slot);
    // 안내 문구는 지우지 않는다: 앞 적용의 "다시 적용하면 같은 요청을…" 안내가 이 적용의 결과가 나올 때까지 남는다.
    _update(() => _busyCandidateIds.add(candidate.id));
    ScanPendingApply? sent;
    try {
      final ScanPendingApply request;
      if (retry != null) {
        request = retry;
      } else {
        final approved = approve == null ? candidate : await approve();
        if (_disposed) return null;
        final created = ScanPendingApply(
          session: session,
          candidate: approved,
          profileId: profileId,
          expectedRepositoryRevision: expected,
          idempotencyKey: _newApplyKey(approved),
        );
        _pendingApplies[slot] = created;
        request = created;
      }
      sent = request;
      final committed = await retryRepositoryBusy(
        () => scanner.commitScannerCandidate(
          request.session,
          request.candidate,
          profileId: request.profileId,
          expectedRepositoryRevision: request.expectedRepositoryRevision,
          idempotencyKey: request.idempotencyKey,
        ),
      );
      if (identical(_pendingApplies[slot], request)) {
        _pendingApplies.remove(slot);
      }
      if (_disposed) return null;
      final committedRevision = committed['revision'];
      _update(() {
        if (committedRevision is int) {
          _acceptCommittedRevision(request.profileId, committedRevision);
        }
        if (_isShownCandidate(candidate)) {
          _candidates.remove(candidate.id);
          _candidateErrors.remove(candidate.id);
        }
        _resolvedCandidates[_candidateKey(candidate)] = true;
        _approvedSubsets.remove(_candidateKey(candidate));
        _releaseStudentCandidateImages(candidate);
        _candidateNotice =
            '결과를 repository revision $committedRevision에 적용했습니다.';
        // X2S: 적용이 그 후보의 검토 대기 행을 같이 지웠다. 이 실행의 스캔 세션에서 저장했던 후보면 개수를 다시 읽고, 복원
        // 세션의 마지막 후보면 복원 보드를 닫는다.
        if (_deferredRevisions.containsKey(_candidateKey(candidate)) &&
            !_isRestoredSession(request.session)) {
          _pendingReviewStale = true;
        }
        if (pendingReviewShown && _candidates.isEmpty) {
          _session = null;
          _stage = ScanSessionStage.idle;
          _resetProjection();
        }
      });
      // ㉓ 7 D: 묶음 저장 중이면 다시 읽기를 끝으로 미룬다(응답 revision은 위에서 이미 받았다).
      if (_deferStateReloadDepth > 0) {
        _deferredReloadProfileId = request.profileId;
        return committedRevision is int ? committedRevision : null;
      }
      try {
        await _reloadRepositoryState(request.profileId);
      } catch (error) {
        if (!_disposed) {
          _update(
            () => _candidateNotice =
                '결과를 repository revision $committedRevision에 적용했습니다. '
                '현재값을 다시 읽지 못했습니다: ${repositoryLoadErrorText(error)}',
          );
        }
      }
      return committedRevision is int ? committedRevision : null;
    } catch (error) {
      final request = sent;
      final failure = request == null
          ? ScanApplyFailure.rejected
          : classifyScanApplyFailure(error);
      // 저장 여부를 모르거나(busy를 다 쓴 경우 포함) 아직 저장되지 않은 같은 의도만 고정해 둔다. 거절·충돌은
      // 저장되지 않았으므로 버린다. 다음 적용은 새 key·새 expected다.
      if (request != null &&
          failure != ScanApplyFailure.unknownOutcome &&
          failure != ScanApplyFailure.busy &&
          identical(_pendingApplies[slot], request)) {
        _pendingApplies.remove(slot);
      }
      if (_disposed) rethrow;
      try {
        await _reloadRepositoryState(profileId);
      } catch (_) {}
      if (_disposed) rethrow;
      final wasRetry = retry != null;
      _update(() {
        final shown = _isShownCandidate(candidate);
        switch (failure) {
          case ScanApplyFailure.unknownOutcome:
            // 후보를 빨간 상태로 바꾸지 않는다: "적용"을 다시 누르면 같은 요청을 다시 보낸다.
            if (shown) _candidateErrors.remove(candidate.id);
            _candidateNotice =
                '적용 결과를 확인하지 못했습니다: $error. '
                '다시 적용하면 같은 요청을 다시 보냅니다.';
          case ScanApplyFailure.busy:
            if (shown) _candidateErrors.remove(candidate.id);
            _candidateNotice =
                '저장소가 다른 작업을 하고 있어 '
                '${scanRepositoryBusyRetryDelays.length}번 다시 시도한 뒤 멈췄습니다. '
                '잠시 뒤 다시 적용하면 같은 요청을 다시 보냅니다.';
          case ScanApplyFailure.revisionConflict:
            {
              final message = wasRetry
                  ? '적용 실패: 같은 요청을 다시 보냈지만 그사이 저장소가 바뀌어 적용되지 '
                        '않았습니다. 현재값을 다시 읽었습니다. 재검증한 뒤 다시 적용해 주십시오.'
                  : '적용 실패: $error. 현재값을 다시 읽었습니다. 후보와 수정값을 유지했습니다.';
              if (shown) _candidateErrors[candidate.id] = message;
              _candidateNotice = message;
            }
          case ScanApplyFailure.rejected:
            {
              final message = '적용 실패: $error. 후보와 수정값을 유지했습니다.';
              if (shown) _candidateErrors[candidate.id] = message;
              _candidateNotice = message;
            }
        }
      });
      rethrow;
    } finally {
      if (!_disposed) _update(() => _busyCandidateIds.remove(candidate.id));
    }
  }

  // ---- X2S 검토 대기 저장 · 복원 ----

  bool _isRestoredSession(ScannerSession session) => _restoredSessionKeys
      .contains(_sessionKey(session.id, session.generation));

  String _newDeferKey(ScannerCandidate candidate) {
    _applyIntentSequence += 1;
    final stamp = now().microsecondsSinceEpoch.toRadixString(36);
    return 'scan-defer-${candidate.id}-${candidate.revision}-'
        '$stamp-$_applyIntentSequence';
  }

  /// X2S D1: [candidate]를 승인 없이 검토 대기로 저장하고(`scanner.candidate.defer`) 응답 repository revision을 돌려준다.
  /// 적용과 같은 차례 큐 · 같은 규칙이다 — 후보 · 행동마다 새 key, 같은 의도(같은 세션 · 후보 revision · 계정)의 재시도는 고정한
  /// 요청(key · expected)을 그대로 다시 보내고 [expectedRepositoryRevision]은 쓰지 않는다, 저장소 busy는 [retryRepositoryBusy].
  /// 실패하면 사유를 후보 오류 · 안내에 적고 던진다(보드가 그 학생에서 멈춘다 — D4).
  Future<int> deferStudentCandidate(
    ScannerCandidate candidate, {
    required int expectedRepositoryRevision,
  }) {
    _update(() => _busyCandidateIds.add(candidate.id));
    final run = _applyQueue.then((_) async {
      try {
        if (_disposed) throw StateError('scan session disposed');
        final queue = _reviewQueue;
        final profile = _profile;
        final session = _sessionFor(candidate);
        if (queue == null ||
            _repository == null ||
            profile == null ||
            session == null ||
            candidate.kind != ScannerKind.student) {
          throw ScanApplyException(_recordMissingApplyState(candidate));
        }
        return await _deferCandidate(
          candidate,
          queue: queue,
          session: session,
          profileId: profile.id,
          expected: expectedRepositoryRevision,
        );
      } finally {
        if (!_disposed) _update(() => _busyCandidateIds.remove(candidate.id));
      }
    });
    _applyQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<int> _deferCandidate(
    ScannerCandidate candidate, {
    required ScannerReviewQueueService queue,
    required ScannerSession session,
    required String profileId,
    required int expected,
  }) async {
    final slot = scanPendingApplySlot(session, candidate.id);
    final pinned = _pendingDefers[slot];
    final retry =
        pinned != null && pinned.isRetryOf(session, candidate, profileId)
        ? pinned
        : null;
    final request =
        retry ??
        ScanPendingApply(
          session: session,
          candidate: candidate,
          profileId: profileId,
          expectedRepositoryRevision: expected,
          idempotencyKey: _newDeferKey(candidate),
        );
    _pendingDefers[slot] = request;
    try {
      final result = await retryRepositoryBusy(
        () => queue.deferScannerCandidate(
          request.session,
          request.candidate,
          profileId: request.profileId,
          expectedRepositoryRevision: request.expectedRepositoryRevision,
          idempotencyKey: request.idempotencyKey,
        ),
      );
      if (identical(_pendingDefers[slot], request)) _pendingDefers.remove(slot);
      if (_disposed) return result.revision;
      _update(() {
        _acceptCommittedRevision(request.profileId, result.revision);
        _deferredRevisions[_candidateKey(candidate)] = candidate.revision;
        if (_isShownCandidate(candidate)) _candidateErrors.remove(candidate.id);
        if (!_isRestoredSession(session)) _pendingReviewStale = true;
        _candidateNotice = '후보를 검토 대기로 저장했습니다. 확정된 현재값은 변경되지 않았습니다.';
      });
      try {
        await _reloadRepositoryState(request.profileId);
      } catch (_) {
        // revision은 응답으로 받았다. 현재값은 바뀌지 않았으므로 다시 읽지 못해도 알리지 않는다.
      }
      return result.revision;
    } catch (error) {
      final failure = classifyScanApplyFailure(error);
      // 저장 여부를 모르거나 busy를 다 쓴 경우만 같은 의도로 고정해 둔다(다음 보류 · 일괄 실행이 같은 요청을 다시 보낸다).
      if (failure != ScanApplyFailure.unknownOutcome &&
          failure != ScanApplyFailure.busy &&
          identical(_pendingDefers[slot], request)) {
        _pendingDefers.remove(slot);
      }
      if (_disposed) rethrow;
      if (failure == ScanApplyFailure.revisionConflict) {
        try {
          await _reloadRepositoryState(profileId);
        } catch (_) {}
        if (_disposed) rethrow;
      }
      final message = '검토 대기 저장 실패: ${scanReviewWriteErrorText(error)}';
      _update(() {
        final pinnedAgain =
            failure == ScanApplyFailure.unknownOutcome ||
            failure == ScanApplyFailure.busy;
        if (_isShownCandidate(candidate) && !pinnedAgain) {
          _candidateErrors[candidate.id] = message;
        }
        _candidateNotice = message;
      });
      rethrow;
    }
  }

  /// X2S D2: 스캔 탭 고르기 화면이 보일 때 부른다. 지금 계정의 검토 대기를 읽는다 — 읽은 뒤 대기 행이 바뀌지 않았으면 다시
  /// 부르지 않는다(백엔드가 부를 때마다 새 세션을 만든다). 스캔이 돌고 있거나(`scanner_busy`를 부르지 않는다) 복원 세션을 보고
  /// 있거나 연결이 없으면 읽지 않는다. 실패하면 저절로 다시 읽지 않는다(계정 변경 · 대기 저장 · 재연결 뒤에 다시 읽는다).
  void maybeLoadPendingReview() {
    final profile = _profile;
    if (_disposed ||
        !pendingReviewAvailable ||
        profile == null ||
        !connected ||
        scanBusy ||
        pendingReviewShown ||
        _pendingReviewLoading) {
      return;
    }
    if (!_pendingReviewStale && _pendingReviewReadProfileId == profile.id) {
      return;
    }
    unawaited(_loadPendingReview(profile.id));
  }

  /// `scanner.review.pending`을 읽어 둔다. 늦은 응답(계정이 바뀌었거나 다시 읽기 시작)은 generation · 계정 id로 버린다.
  Future<ScannerPendingReview?> _loadPendingReview(String profileId) async {
    final queue = _reviewQueue;
    if (queue == null) return null;
    final generation = ++_pendingReviewGeneration;
    // 알리지 않는다: 화면의 리스너(빌드 뒤 · 다른 알림 안)에서 불린다. 결과가 오면 알린다.
    _pendingReviewLoading = true;
    _pendingReviewStale = false;
    _pendingReviewReadProfileId = profileId;
    try {
      final review = await queue.pendingScannerReview(profileId);
      if (_disposed ||
          generation != _pendingReviewGeneration ||
          _profile?.id != profileId) {
        return null;
      }
      _update(() {
        _pendingReview = review;
        _pendingReviewError = null;
        _pendingReviewCandidates
          ..clear()
          ..addEntries([
            for (final candidate in review.candidates)
              MapEntry(candidate.id, candidate),
          ]);
        _restoredSessionKeys.add(
          _sessionKey(review.session.id, review.session.generation),
        );
        _sessionProfiles[review.session.id] = profileId;
        for (final candidate in review.candidates) {
          _deferredRevisions[_candidateKey(candidate)] = candidate.revision;
        }
      });
      return review;
    } catch (error) {
      if (_disposed || generation != _pendingReviewGeneration) return null;
      _update(
        () => _pendingReviewError =
            '검토 대기를 읽지 못했습니다: ${scanReviewWriteErrorText(error)}',
      );
      return null;
    } finally {
      if (!_disposed && generation == _pendingReviewGeneration) {
        _update(() => _pendingReviewLoading = false);
      }
    }
  }

  /// X2S D2 `검토 대기 N명`: 읽어 둔 복원 세션을 학생 결과 검토 보드로 연다. 대기 행이 바뀌었을 때만 먼저 다시 읽고, 아니면
  /// 같은 세션을 다시 쓴다. 현재 학생 · 계산과 섞지 않는다(최근 스캔에도 넣지 않는다). 스캔이 돌고 있으면 열지 않는다.
  Future<void> openPendingReview() async {
    final profile = _profile;
    if (_disposed ||
        !pendingReviewAvailable ||
        profile == null ||
        scanBusy ||
        pendingReviewShown) {
      return;
    }
    var review = _pendingReview;
    if (review == null ||
        review.profileId != profile.id ||
        _pendingReviewStale) {
      review = await _loadPendingReview(profile.id);
    }
    final shown = review;
    if (_disposed ||
        shown == null ||
        _profile?.id != profile.id ||
        scanBusy ||
        pendingReviewShown) {
      return;
    }
    _update(() {
      _syncShownToRecent();
      _session = shown.session;
      _kind = ScannerKind.student;
      _stage = ScanSessionStage.terminal;
      _resetProjection();
      _outcome = 'completed';
      _control = ScannerControlState.running;
      _pauseReason = null;
      _resumeEffect = null;
      _sessionError = null;
      for (final candidate in _pendingReviewCandidates.values) {
        if (_resolvedCandidates[_candidateKey(candidate)] == null) {
          _keepCandidate(candidate);
        }
      }
    });
  }

  /// 복원 보드를 닫고 고르기로 돌아간다(레일 `검토 대기 닫기`). 고친 revision은 남겨 둔다.
  void closePendingReview() {
    if (!pendingReviewShown) return;
    _update(() {
      _stashPendingReview();
      _session = null;
      _stage = ScanSessionStage.idle;
      _resetProjection();
      _sessionError = null;
    });
  }

  /// W1(㉖ · CM 12-10 00:40): 학생 결과 검토 보드의 '검토 마침'. 끝난 학생 세션을 닫고 고르기로 돌아간다 — 남은 후보가
  /// 적용 · 폐기 · 그대로 둠 · 검토 대기 저장 · 미식별뿐일 때 보드가 부른다(이 실행에서 이미 다룬 후보가 다시 보여
  /// 스캔 탭이 검토 화면에 머무는 경우도). 최근 스캔 기록은 그대로라 다시 열 수 있다. 복원한 검토 대기 보드는
  /// [closePendingReview]와 같다. 스캔 · 아이템 차례가 돌고 있으면 아무것도 하지 않는다.
  void finishStudentReview() {
    if (pendingReviewShown) {
      closePendingReview();
      return;
    }
    final session = _session;
    if (_disposed ||
        session == null ||
        session.kind != ScannerKind.student ||
        _stage != ScanSessionStage.terminal ||
        itemQueueRunning) {
      return;
    }
    _update(() {
      _syncShownToRecent();
      _session = null;
      _stage = ScanSessionStage.idle;
      _resetProjection();
      _sessionError = null;
    });
  }

  /// 복원 세션을 보고 있으면 지금 후보 사본을 남겨 둔다(_update 안에서 — 세션을 바꾸기 전에 부른다).
  void _stashPendingReview() {
    final session = _session;
    if (session == null || !_isRestoredSession(session)) return;
    for (final candidate in _candidates.values) {
      if (candidate.sessionId == session.id &&
          candidate.generation == session.generation) {
        _pendingReviewCandidates[candidate.id] = candidate;
      }
    }
  }

  // ---- 투영 · 최근 ----

  void _resetProjection() {
    _phase = null;
    _inputFinished = null;
    _slotReads.clear();
    _progressCurrent = null;
    _progressTotal = null;
    _messageKey = null;
    _diagnostic = null;
    _outcome = null;
    _terminalError = null;
    _termination = null;
    _inputFailure = null;
    _inputSection = null;
    _armingLeaseId = null;
    _inputSectionSince = null;
    _inputSectionNotice = null;
    _foregroundGrant = null;
    _endedSectionSinceRun = null;
    _resumeEffect = null;
    _candidates.clear();
    _liveFeedbackStudentId = null;
    _observedStudentIds.clear();
    _visitedStudentIds.clear();
    _candidateErrors.clear();
    _pruneItemReviewState();
  }

  /// 미식별 슬롯 · identity 상태와 부분 승인 후보에서 지금 아이템 큐 밖 세션의 것을 버린다(새 세션 시작). 큐의 앞 종류 것은
  /// 아이템 결과 검토 보드가 끝까지 쓰므로 남긴다.
  void _pruneItemReviewState() {
    final kept = {
      for (final kind in _itemQueue?.kinds ?? const <ScanQueueKind>[])
        if (kind.session case final session?)
          '${_sessionKey(session.id, session.generation)}#',
    };
    bool stale(String key) => !kept.any(key.startsWith);
    _unresolvedSlots.removeWhere((key, _) => stale(key));
    _unresolvedLoading.removeWhere(stale);
    _unresolvedErrors.removeWhere((key, _) => stale(key));
    _identityBusy.removeWhere(stale);
    _identitySkipped.removeWhere(stale);
    _identityErrors.removeWhere((key, _) => stale(key));
    _approvedSubsets.removeWhere((key, _) => stale(key));
  }

  void _recordRecent() {
    final named = _namedRead;
    if (named != null) {
      _finishNamedRead(named);
      return;
    }
    final session = _session;
    final target = selectedTarget;
    if (session == null) return;
    // X2S: 복원 세션은 스캔 실행이 아니다 — 최근 스캔에 넣지 않는다.
    if (_restoredSessionKeys.contains(
      _sessionKey(session.id, session.generation),
    )) {
      return;
    }
    _lastEndedSession = session;
    final endKey = _sessionKey(session.id, session.generation);
    final lastStudent = _liveFeedbackStudentId;
    if (lastStudent != null) _endStudents[endKey] = lastStudent;
    final termination = _termination;
    if (termination != null) _endTerminations[endKey] = termination;
    final inputFailure = _inputFailure;
    if (inputFailure != null) _endInputFailures[endKey] = inputFailure;
    if (_diagnosedEndKey != endKey) {
      _diagnosedEndKey = endKey;
      _recordDiagnostic(
        scanEndDiagnosticLine(
          session: session,
          outcome: _outcome,
          terminalError: _terminalError,
          lastStudentId: _liveFeedbackStudentId,
          progressCurrent: _progressCurrent,
          messageKey: _messageKey,
          termination: termination,
        ),
      );
    }
    _recent.removeWhere(
      (item) =>
          item.sessionId == session.id && item.generation == session.generation,
    );
    _recent.insert(
      0,
      ScannerRecentSummary(
        session: session,
        targetId: target?.id ?? _targetId ?? '',
        targetTitle: target?.title ?? _targetId ?? 'Unknown target',
        outcome: _outcome ?? 'unknown',
        phase: _phase,
        diagnostic: _diagnostic ?? _terminalError?['message'] as String?,
        candidateCount: _candidates.length,
        reviewRequired: _candidates.values.any((item) => item.reviewRequired),
        progressCurrent: _progressCurrent,
        progressTotal: _progressTotal,
        messageKey: _messageKey,
        terminalError: _terminalError,
        candidates: _candidates.values.toList(growable: false),
      ),
    );
    if (_recent.length > 8) _recent.removeRange(8, _recent.length);
    // 최근 기록에서 밀려난 세션의 보탬은 버린다(지금 세션은 남긴다).
    final kept = {
      _sessionKey(session.id, session.generation),
      for (final item in _recent) _sessionKey(item.sessionId, item.generation),
    };
    final sourceKeys = {
      for (final item in _recent)
        for (final row in item.candidates) _candidateKey(row),
    };
    _namedRows.removeWhere((key, _) => !sourceKeys.contains(key));
    _namedFailures.removeWhere((key, _) => !sourceKeys.contains(key));
    _recentDetails.removeWhere((key, _) => !kept.contains(key));
    _endStudents.removeWhere((key, _) => !kept.contains(key));
    _endTerminations.removeWhere((key, _) => !kept.contains(key));
    _endInputFailures.removeWhere((key, _) => !kept.contains(key));
    onRecentChanged?.call(List<ScannerRecentSummary>.unmodifiable(_recent));
  }

  /// X2R: 진단 기록에 한 줄을 남긴다(최근 [scanDiagnosticRecordLimit]줄, 개발 실행에서는 debugPrint도).
  void _recordDiagnostic(String line) {
    _diagnosticRecord.add(line);
    if (_diagnosticRecord.length > scanDiagnosticRecordLimit) {
      _diagnosticRecord.removeRange(
        0,
        _diagnosticRecord.length - scanDiagnosticRecordLimit,
      );
    }
    debugPrint('[scan] $line');
  }

  static String _sessionKey(String sessionId, int generation) =>
      '$sessionId#$generation';

  static String _candidateKey(ScannerCandidate candidate) =>
      '${candidate.sessionId}#${candidate.generation}#${candidate.id}';

  /// 지금 보이는 세션의 후보(revision이 오른 것)를 그 세션의 최근 기록에 적어 둔다(_update 안에서). 종류를 바꿔 봐도
  /// 미식별 칸 지정 등으로 오른 revision을 잃지 않는다. 적용 · 폐기로 빠진 후보는 기록에 그대로 둔다(결과 칩 판단).
  void _syncShownToRecent() {
    final session = _session;
    if (session == null) return;
    final index = _recent.indexWhere(
      (item) =>
          item.sessionId == session.id && item.generation == session.generation,
    );
    if (index < 0) return;
    final item = _recent[index];
    var changed = false;
    final merged = <ScannerCandidate>[];
    for (final candidate in item.candidates) {
      final shown = _candidates[candidate.id];
      if (shown != null &&
          shown.sessionId == candidate.sessionId &&
          shown.generation == candidate.generation &&
          shown.revision > candidate.revision) {
        changed = true;
        merged.add(shown);
      } else {
        merged.add(candidate);
      }
    }
    if (!changed) return;
    _recent[index] = _recentWithCandidates(item, merged);
  }

  /// [item]의 후보만 [candidates]로 바꾼 기록(후보 수 · 검토 필요 표시는 끝났을 때 값 그대로).
  static ScannerRecentSummary _recentWithCandidates(
    ScannerRecentSummary item,
    List<ScannerCandidate> candidates,
  ) => ScannerRecentSummary(
    session: item.session,
    targetId: item.targetId,
    targetTitle: item.targetTitle,
    outcome: item.outcome,
    phase: item.phase,
    diagnostic: item.diagnostic,
    candidateCount: item.candidateCount,
    reviewRequired: item.reviewRequired,
    progressCurrent: item.progressCurrent,
    progressTotal: item.progressTotal,
    messageKey: item.messageKey,
    terminalError: item.terminalError,
    candidates: candidates,
  );

  /// 끝난 기록 [item]을 지금 검토 화면에 연다(_update 안에서). 대상 창은 바꾸지 않는다(큐 종류는 같은 창). 이미 적용 ·
  /// 폐기한 후보는 다시 보이지 않는다.
  void _showSummary(ScannerRecentSummary item) {
    _syncShownToRecent();
    final latest =
        _recent
            .where(
              (entry) =>
                  entry.sessionId == item.sessionId &&
                  entry.generation == item.generation,
            )
            .firstOrNull ??
        item;
    _session = latest.session;
    _kind = latest.kind;
    _stage = ScanSessionStage.terminal;
    _phase = latest.phase;
    _diagnostic = latest.diagnostic;
    _progressCurrent = latest.progressCurrent;
    _progressTotal = latest.progressTotal;
    _messageKey = latest.messageKey;
    _outcome = latest.outcome;
    _terminalError = latest.terminalError;
    // 미식별 슬롯 · identity 상태는 후보 열쇠로 두므로 기록을 바꿔 열어도 지우지 않는다(FE8-g5b).
    _candidateErrors.clear();
    _candidates.clear();
    for (final original in latest.candidates) {
      final candidate =
          _namedRows[_candidateKey(original)]?.candidate ?? original;
      if (_resolvedCandidates[_candidateKey(candidate)] == null) {
        _keepCandidate(candidate);
      }
    }
    _sessionError = null;
  }

  /// 최근 기록을 지금 화면에 연다. 지금 보이는 세션의 오른 revision을 먼저 그 기록에 적어 두고, 여는 기록도 최신본을 쓴다
  /// (FE8-g5b: 레일 최근 스캔 행으로 학생 · 아이템 검토를 오가도 미식별 지정으로 오른 revision을 잃지 않는다).
  void openRecent(ScannerRecentSummary item) {
    if (_namedRead != null) return;
    final recentTargetId = _recentTargetId(item);
    _update(() {
      _stashPendingReview();
      _syncShownToRecent();
      final latest =
          _recent
              .where(
                (entry) =>
                    entry.sessionId == item.sessionId &&
                    entry.generation == item.generation,
              )
              .firstOrNull ??
          item;
      _session = latest.session;
      _kind = latest.kind;
      _targetId = recentTargetId;
      _stage = ScanSessionStage.terminal;
      _phase = latest.phase;
      _diagnostic = latest.diagnostic;
      _progressCurrent = latest.progressCurrent;
      _progressTotal = latest.progressTotal;
      _messageKey = latest.messageKey;
      _outcome = latest.outcome;
      _terminalError = latest.terminalError;
      _candidateErrors.clear();
      _candidates.clear();
      for (final original in latest.candidates) {
        _keepCandidate(
          _namedRows[_candidateKey(original)]?.candidate ?? original,
        );
      }
      _sessionError = null;
    });
  }

  // ---- 인계 ----

  /// 후보를 다른 탭(학생 · 인벤토리 · 전술 로비)으로 넘길 세션. 후보가 지금 세션 · 종류 · payload 형식과 맞지 않으면
  /// 세션 오류를 띄우고 null.
  ScannerSession? handoffSession(ScannerCandidate candidate) {
    final session = _session;
    if (session == null ||
        candidate.sessionId != session.id ||
        candidate.generation != session.generation ||
        candidate.kind != session.kind ||
        !_payloadMatchesKind(candidate)) {
      _update(() => _sessionError = 'Candidate kind or payload mismatch.');
      return null;
    }
    return session;
  }

  bool _payloadMatchesKind(ScannerCandidate candidate) {
    if (candidate.payload['version'] != 1) return false;
    return switch (candidate.kind) {
      ScannerKind.student =>
        candidate.payload['student_id'] is String &&
            candidate.payload['values'] is Map,
      ScannerKind.inventory => candidate.payload['entries'] is List,
      ScannerKind.tacticalLobby =>
        candidate.payload['current_rank'] is Map &&
            candidate.payload['rows'] is List &&
            (candidate.payload['rows'] as List).length == 3,
    };
  }
}
