// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../services/app_service.dart';
import '../../services/asset_preparation_service.dart';
import '../../services/diagnostics_service.dart';
import '../../services/external_link.dart';
import '../development_ui.dart';
import '../../services/idempotency_keys.dart';
import '../../services/repository_service.dart';
import '../../services/slow_start_read.dart';
import '../../services/scan_report_file.dart';
import '../../services/scanner_service.dart';
import '../../services/update_last_result.dart';
import '../../services/update_preferences.dart';
import '../first_run/asset_preparation_controller.dart';
import '../first_run/first_run_folder_picker.dart';
import '../first_run/first_run_modal.dart';
import '../first_run/first_run_rules.dart';
import '../kit/ba_chip.dart';
import '../kit/ba_modal.dart';
import '../kit/buttons.dart';
import '../kit/skew_bar.dart';
import '../kit/skew_controls.dart' show BaSwitch;
import '../kit/tab_section_motion.dart';
import '../plana_auto/plana_auto_controller.dart';
import '../scan/report/scan_report_controller.dart';
import '../kit/ime_caret.dart';
import '../scan/report/scan_report_modal.dart';
import '../settings/license_documents.dart';
import '../settings/settings_sections.dart';
import '../tutorial_host/tutorial_session.dart';
import '../studio/settings_studio_layout.dart';
import '../widgets/empty_backend_overlay.dart'
    show
        EmptyBackendHeaderChip,
        userDataLocationUnsafeTitle,
        userDataMigrationProgressText,
        userDataMigrationReasonText;

// F3e 비활성 이유 · 줄 설명(시안 Settings-Help에 없는 문구는 워커 문구 — CF 검수, status F3e 종료 기록 표).
const settingsFirstRunUnavailableReason = '이 연결에서는 첫 실행 안내를 열 수 없습니다';

/// 도움말 단추가 여는 곳(공개 저장소 설명서, CM 2026-11-24 20:42).
const settingsHelpLink = publicHelpUrl;
const settingsTutorialDescription = '임시 계정에서 처음부터 · 끝나면 지워짐';
const settingsTutorialDisabledReason = '튜토리얼은 아직 다시 시작할 수 없습니다';
const settingsTutorialNoAccountReason = '지금 쓰는 계정이 없습니다';
// F4 자동 업데이트 줄(워커 문구 — CF 검수, status F4 종료 기록 문구 표). 설치 실행이면 설명 뒤에 " · 지금 버전 x".
const settingsAutoUpdateDescription = '켜 두면 앱을 열 때 새 버전을 받습니다';
const settingsAutoUpdateDisabledReason = '개발 실행에서는 자동 업데이트를 쓰지 않습니다';
const settingsAutoUpdateNoFolderReason = '설정 폴더를 찾지 못했습니다';

/// ⑯ AW-56 앱 쪽: 사용자 폴더를 직접 정했고 백엔드가 아직 그 위치를 받아들이지 않았을 때(위치 거절이면 덮개 제목을 쓴다).
const settingsAutoUpdateAwaitingCheckReason = '백엔드가 사용자 폴더 위치를 확인한 뒤 바꿀 수 있습니다';
const settingsAutoUpdateCheckRequested = '다음에 앱을 시작할 때 확인합니다';
const settingsAutoUpdateCheckPending = '다음 시작 때 확인 예정';
const settingsAutoUpdateWriteFailed = '업데이트 설정을 저장하지 못했습니다';
const settingsAutoUpdateVersionLabel = '지금 버전';

/// CM 12-07 10:40: 설정 '일본 서버 선행 학생 초상' 줄(본체 · 자동 업데이트와 따로 받는 팩 — 11-15 · 11-22 결정).
const settingsPortraitPackDisabledReason = '개발 실행에서는 초상 받기를 쓰지 않습니다';
const settingsPortraitPackTitle = '일본 서버 선행 학생 초상 · 엘레프';
const settingsPortraitPackDescription = '한국 서버에 아직 없는 학생 9명의 초상 · 엘레프를 따로 받습니다';
const settingsPortraitPackPending =
    '다음에 앱을 시작할 때 받습니다 · 받은 뒤 그림 다시 준비 전까지 게임 그림이 이름 판으로 보입니다';
const settingsPortraitPackPresent = '받음 · 9명 · 그림 다시 준비 뒤 보입니다';
const settingsPortraitPackFailed = '지난번에 받지 못했습니다 · 다시 받을 수 있습니다';
const settingsPortraitPackWriteFailed = '받기 요청을 저장하지 못했습니다';

/// R7 (EV 12-07 21:24 · ㉕-c): 이 설치의 런처가 초상 받기를 모를 때(앞 판에서 자동 업데이트한 설치 — 런처는 앱 업데이트로
/// 바뀌지 않는다). 계정 · 프로필은 사용자 폴더에 있어 새 폴더의 런처로 열어도 그대로다.
const settingsPortraitPackLauncherTooOld =
    '이 설치의 런처는 초상을 받지 못합니다 · 새 압축 파일을 새 폴더에 모두 풀고 그 폴더의 런처로 열어 주세요(계정 · 프로필은 그대로 남습니다)';

/// R2 (EV 12-07 18:52 · ㉕-c): 런처 결과 파일의 실패 까닭(`reason`)별 글. 까닭이 없거나 모르면 [settingsPortraitPackFailed].
const settingsPortraitPackFailedReasons = <String, String>{
  'none': '받을 초상 팩이 아직 올라와 있지 않습니다 · 나중에 다시 받아 주세요',
  'connection': '연결하지 못해 받지 못했습니다 · 인터넷 연결을 확인하고 다시 받아 주세요',
  'mismatch': '받은 파일이 예상과 달라 쓰지 않았습니다 · 나중에 다시 받아 주세요',
  'save': '사용자 폴더에 저장하지 못했습니다 · 폴더 권한을 확인하고 다시 받아 주세요',
  'channel': '이 판의 초상 팩 정보가 맞지 않습니다 · 앱을 업데이트한 뒤 다시 받아 주세요',
};

/// R2: 실패 줄 글.
String settingsPortraitPackFailedText(String? reason) =>
    settingsPortraitPackFailedReasons[reason] ?? settingsPortraitPackFailed;

// R-33 ① 마지막 업데이트 확인 줄(워커 문구 — CF 검수). 런처 결과 파일(`update/last-result.json`)을 읽어 보인다.
const settingsUpdateResultTitle = '마지막 업데이트 확인';
const settingsUpdateResultAbsent = '확인 기록이 없습니다';
const settingsUpdateResultUnreadable = '확인 기록을 읽을 수 없습니다';
const settingsUpdateResultUpToDate = '최신입니다';
const settingsUpdateResultFailed = '확인하지 못했습니다';

/// 실패 · 되돌림 사유 문구(계약 `reason` 여섯 값 — 원문 · 경로 · 예외는 보이지 않는다).
const settingsUpdateReasonText = <UpdateFailureReason, String>{
  UpdateFailureReason.channelInvalid: '업데이트 주소 설정이 올바르지 않습니다',
  UpdateFailureReason.downloadFailed: '새 버전을 내려받지 못했습니다',
  UpdateFailureReason.verificationFailed: '받은 파일이 검사를 통과하지 못했습니다',
  UpdateFailureReason.installFailed: '새 버전을 설치하지 못했습니다',
  UpdateFailureReason.recoveryFailed: '이전 버전을 복구하지 못했습니다',
  // R9(㉕-c): 확인은 됐지만 이 런처로는 받을 수 없다 — 줄에는 이 글만 보인다('확인하지 못했습니다'를 붙이지 않는다).
  UpdateFailureReason.launcherTooOld:
      '새 런처가 필요합니다 — 릴리스에서 앱 ZIP을 받아 새 폴더에 풀어 주세요',
};

/// 결과 종류 문구. 버전 글자가 있으면 "… 2.0.0 버전으로 …"처럼 넣는다(조사가 '버전'에 붙어 글자에 따라 바뀌지 않는다).
String settingsUpdateOutcomeText(UpdateLastResult result) {
  final version = result.version;
  final reason = result.reason;
  final reasonText = reason == null
      ? ''
      : ' — ${settingsUpdateReasonText[reason]}';
  return switch (result.outcome) {
    UpdateOutcome.upToDate => settingsUpdateResultUpToDate,
    UpdateOutcome.updatedApp =>
      version == null ? '앱을 새 버전으로 바꿨습니다' : '앱을 $version 버전으로 바꿨습니다',
    UpdateOutcome.updatedData =>
      version == null ? '자료를 새 버전으로 바꿨습니다' : '자료를 $version 버전으로 바꿨습니다',
    UpdateOutcome.rolledBack =>
      '새 버전에 문제가 있어 이전 버전${version == null ? '' : '($version)'}으로 '
          '되돌렸습니다$reasonText',
    UpdateOutcome.failed =>
      reason == UpdateFailureReason.launcherTooOld
          ? settingsUpdateReasonText[reason]!
          : '$settingsUpdateResultFailed$reasonText',
  };
}

/// 확인 시각: UTC 초 단위를 이 PC 시간대로 바꿔 `yyyy-MM-dd HH:mm:ss`.
String settingsUpdateCheckedAtText(DateTime checkedAtUtc) {
  final local = checkedAtUtc.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-'
      '${two(local.day)} ${two(local.hour)}:${two(local.minute)}:'
      '${two(local.second)}';
}

/// 줄 설명 한 줄: 기록 없음 · 읽을 수 없음 · "<로컬 시각> · <결과 문구>".
String settingsUpdateResultText(UpdateLastResultRead read) => switch (read) {
  UpdateLastResultAbsent() => settingsUpdateResultAbsent,
  UpdateLastResultUnreadable() => settingsUpdateResultUnreadable,
  UpdateLastResult() =>
    '${settingsUpdateCheckedAtText(read.checkedAtUtc)} · '
        '${settingsUpdateOutcomeText(read)}',
};
const settingsImagesDescription = '② 이미지 준비를 다시 합니다';
const settingsImagesUnavailableReason = '이 연결에서는 그림을 준비할 수 없습니다';
const settingsImagesStatusFailedReason = '준비 상태를 읽지 못했습니다';

/// X4E: 시작 임시 계정 정리 실패일 때 'Backend 연결' 판 상태 줄 부제(워커 문구, 2줄 · ellipsis).
const settingsPracticeCleanupSubtitle =
    "임시 계정 정리를 끝내지 못했습니다 — 진짜 계정은 그대로입니다. 원인을 해결한 뒤 'Backend 재시작'으로 다시 시도합니다.";

/// X3BD: 첫 시작 이관 진행 중일 때 'Backend 연결' 판 상태 줄 부제 뒤 문장(워커 문구 — 앞에 진행 한 줄).
const settingsMigratingSubtitle = '끝나면 저절로 연결됩니다. 원본은 그대로 남습니다.';
const settingsImagesScannerBusyReason = '스캔 중에는 다시 준비할 수 없습니다';
const settingsImagesNoFolderReason = '게임 설치 폴더를 먼저 정해 주십시오';
const settingsImagesBusyReason = '다른 준비 작업이 끝나기를 기다리는 중입니다';

/// R-102: 저장하지 않은 스캔 결과가 있을 때 '그림 다시 준비' 전 확인(백엔드는 준비 중에도 결과를 남긴다 — MMC ㉒-b).
const settingsImagesUnsavedTitle = '저장하지 않은 스캔 결과가 있습니다';
String settingsImagesUnsavedText(int count) =>
    '저장하지 않은 스캔 결과 $count개가 있습니다. 그림을 다시 준비해도 결과는 남아 계속 검토 · 저장할 수 있지만, '
    '준비하는 동안에는 새 스캔을 시작할 수 없습니다. 먼저 저장하려면 취소를 누르세요.';

/// PA1 '프라나 그림만 준비' 줄(워커 문구 — CF 검수, status PA1 종료 기록 문구 표).
const settingsPlanaImagesTitle = '프라나 그림만 준비';
const settingsPlanaImagesDescription = '튜토리얼의 프라나 그림 두 파일만 준비합니다';
const settingsPlanaImagesNoBundleReason = '이 버전에는 프라나 자료가 없습니다';
const settingsScanReportDescription = '최근 스캔의 못 읽은 칸으로 신고 파일을 만듭니다';

/// X5U: 이 실행에서 끝난 학생 · 인벤토리 스캔이 없다(연결이 끊기면 그 세션도 사라진다).
const settingsScanReportDisabledReason = '이번 실행에서 끝난 스캔이 없습니다';
const settingsScanReportUnsupportedReason = '이 연결에서는 스캔을 신고할 수 없습니다';
const settingsScanReportPracticeReason = '튜토리얼 연습 스캔은 신고할 수 없습니다';

/// 탭 입장 · 퇴장 때 섹션마다의 방향(R-41 F8, §1.4 부착면 표 — Studio 면: 머리 띠 · 프로필 · Scanner 준비 상태는 왼쪽
/// 0/180, Backend 연결 · 고급 진단은 오른쪽 180/0). 셸은 설정 탭을 통째로 옮기지 않는다(`app_shell.dart`
/// `_shellHostedSectionMotionTabs`). 모달(첫 실행 · 스캔 신고)은 섹션이 아니라 움직이지 않는다.
TabSectionDirection settingsSectionMotion(String id) =>
    settingsSectionOnLeft(id) ? (intro: 0, outro: 180) : (intro: 180, outro: 0);

/// 설정 탭(FE10-s, FD-179 (a)): 머리 띠 + 2×2 사선 섹션([settingsStudioDocument]). 내용 · 순서 · 문구 · 콜백은 옛 카드
/// 화면(프로필 → Backend 연결 → Scanner 준비 상태 → 고급 진단)과 같다(동작 변화 0).
///
/// F3e(시안 Settings-Help, FD-182, D-ALPHA-SPLIT): 첫 실행 · 안내 줄을 더한다.
/// - 머리 띠 "첫 실행 안내 다시 열기" → F3b [FirstRunPanel] entry full을 지금 화면 위 모달로(③은 F3b 규칙 그대로 새 계정을
///   만든다). "도움말 · GitHub 설명서"는 공개 저장소 설명서를 기본 브라우저로 연다.
/// - Scanner 준비 상태 "그림 다시 준비" → entry imagesOnly(ready여도 다시 시작). 줄에 지금 cache.state와 진행 중이면 진행을
///   보인다. 준비 상태는 이 화면의 [AssetPreparationController] 하나를 줄과 모달이 함께 본다.
/// - 프로필 "튜토리얼 다시 하기"는 [onRestartTutorial](F3c)이 없으면 꺼진다.
/// - X5U: Scanner 준비 상태 "스캔 문제 신고"는 이 실행에서 가장 최근에 끝난 학생 · 인벤토리 세션
///   ([ScannerReportService.lastTerminalScannerSession])이 있으면 스캔 탭과 같은 신고 창을 연다. 없거나 임시 계정이면 꺼진다.
///
/// F4: Backend 연결 "자동 업데이트"는 배포 런처(X2)가 읽는 플래그 파일만 다룬다([UpdatePreferences]) — 스위치 끔 =
/// `auto_update_disabled.flag`, "지금 확인" = `check_now.flag`(다음 런처 시작 때 확인). 런처로 설치된 실행이 아니면 줄을 끈다.
/// R-33 ①: 채널이 있는 설치 실행이면 그 아래 "마지막 업데이트 확인" 줄이 런처 결과 파일을 읽어 보인다(읽기만).
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.service,
    required this.onOpenScan,
    required this.onOpenDiagnostics,
    required this.onProfileChanged,
    required this.onRecoveryCompleted,
    this.onRestartTutorial,
    this.folderPicker = const NativeFirstRunFolderPicker(),
    this.updatePreferences,
    this.reportFiles = const NativeScanReportFileService(),
    this.unsavedScanResults,
  });

  /// R-102: 저장하지 않은 스캔 결과 수(셸의 스캔 세션). 0보다 크면 '그림 다시 준비' 전에 묻는다. null이면 묻지 않는다.
  final int Function()? unsavedScanResults;

  final AppService service;
  final VoidCallback onOpenScan;
  final VoidCallback onOpenDiagnostics;
  final VoidCallback onProfileChanged;
  final VoidCallback onRecoveryCompleted;

  /// "튜토리얼 다시 하기"와 설정에서 다시 연 첫 실행 ③ 뒤에 부르는 자리(F3c가 연결한다). account는 튜토리얼이 끝나면
  /// 돌아올 계정이다 — 줄은 지금 쓰는 계정, ③은 방금 만들고 고른 계정. null이면 "튜토리얼 다시 하기"를 끈다.
  final FirstRunTutorialStarter? onRestartTutorial;

  /// 설정에서 다시 연 첫 실행 ①의 폴더 고르기(시험은 가짜).
  final FirstRunFolderPicker folderPicker;

  /// F4 자동 업데이트 설정. null이면 지금 실행 파일 · 환경 변수로 정한다(시험은 임시 폴더로 만든 것을 넘긴다).
  final UpdatePreferences? updatePreferences;

  /// X5U 신고 ZIP 저장 대화상자(시험은 가짜 저장 위치).
  final ScanReportFileService reportFiles;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  RepositoryService? get _repository => widget.service is RepositoryService
      ? widget.service as RepositoryService
      : null;
  ScannerService? get _scanner => widget.service is ScannerService
      ? widget.service as ScannerService
      : null;
  ScannerReportService? get _reports => widget.service is ScannerReportService
      ? widget.service as ScannerReportService
      : null;
  final ScanReportLauncher _report = ScanReportLauncher();
  DiagnosticsService? get _diagnostics => widget.service is DiagnosticsService
      ? widget.service as DiagnosticsService
      : null;

  List<RepositoryProfile> _profiles = const [];
  List<ScannerTarget> _targets = const [];
  Map<String, dynamic>? _readiness;
  String? _profileError;
  String? _scannerError;
  String? _actionError;
  bool _loading = false;
  bool _profileAction = false;
  bool _recoveryAction = false;
  int _generation = 0;
  int _recoveryGeneration = 0;

  /// F3e: 첫 실행 모달(설정에서 다시 엶)과 준비 상태.
  final _firstRunModal = FirstRunModalController();
  AssetPreparationController? _preparation;

  /// PA1: 앱의 프라나 그림 준비([PlanaAutoScope] — 없으면 줄이 꺼진다). 첫 실행 모달이 열린 동안 자동 시작을 멈춘다.
  PlanaAutoController? _planaAuto;
  FirstRunEntry? _firstRunEntry;
  bool _firstRunRestart = false;

  /// F4: 자동 업데이트 플래그 상태(설치 실행일 때만 읽는다). [_checkRequested]는 이 화면에서 방금 누른 "지금 확인".
  late UpdatePreferences _update =
      widget.updatePreferences ?? UpdatePreferences.resolve();
  bool _autoUpdate = false;
  bool _checkPending = false;
  bool _checkRequested = false;
  bool _updateWriteFailed = false;

  /// R-33 ①: 런처 마지막 결과(설치 실행일 때만 읽는다 — 설정에 들어오거나 다시 읽을 때).
  UpdateLastResultRead _lastResult = const UpdateLastResultAbsent();

  RepositoryProfile? get _selected {
    for (final profile in _profiles) {
      if (profile.selected) return profile;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    widget.service.state.addListener(_connectionChanged);
    _diagnostics?.diagnostics.addListener(_diagnosticsChanged);
    _reports?.lastTerminalScannerSession.addListener(_reportSessionChanged);
    _firstRunModal.addListener(_firstRunModalChanged);
    _attachPreparation();
    _reload();
  }

  void _reportSessionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final planaAuto = PlanaAutoScope.maybeOf(context);
    if (identical(planaAuto, _planaAuto)) return;
    _planaAuto
      ?..removeListener(_preparationChanged)
      ..release(this);
    _planaAuto = planaAuto?..addListener(_preparationChanged);
    if (_firstRunModal.isOpen) planaAuto?.hold(this);
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.updatePreferences != widget.updatePreferences) {
      _update = widget.updatePreferences ?? UpdatePreferences.resolve();
      _readUpdatePreferences();
    }
    if (oldWidget.service == widget.service) return;
    oldWidget.service.state.removeListener(_connectionChanged);
    if (oldWidget.service is DiagnosticsService) {
      (oldWidget.service as DiagnosticsService).diagnostics.removeListener(
        _diagnosticsChanged,
      );
    }
    if (oldWidget.service is ScannerReportService) {
      (oldWidget.service as ScannerReportService).lastTerminalScannerSession
          .removeListener(_reportSessionChanged);
    }
    widget.service.state.addListener(_connectionChanged);
    _diagnostics?.diagnostics.addListener(_diagnosticsChanged);
    _reports?.lastTerminalScannerSession.addListener(_reportSessionChanged);
    _report.close();
    _firstRunModal
      ..locked = false
      ..close();
    _firstRunEntry = null;
    _detachPreparation();
    _attachPreparation();
    _reload();
  }

  @override
  void dispose() {
    _generation++;
    widget.service.state.removeListener(_connectionChanged);
    _diagnostics?.diagnostics.removeListener(_diagnosticsChanged);
    _reports?.lastTerminalScannerSession.removeListener(_reportSessionChanged);
    _report.dispose();
    _firstRunModal
      ..removeListener(_firstRunModalChanged)
      ..dispose();
    _planaAuto
      ?..removeListener(_preparationChanged)
      ..release(this);
    _detachPreparation();
    super.dispose();
  }

  /// 준비를 지원하지 않는 서비스면 컨트롤러를 두지 않는다(그림 다시 준비 · 첫 실행 안내가 꺼진다).
  void _attachPreparation() {
    final service = widget.service.assetPreparation;
    if (service == null) return;
    _preparation = AssetPreparationController(
      service,
      appState: widget.service.state,
    )..addListener(_preparationChanged);
  }

  void _detachPreparation() {
    _preparation
      ?..removeListener(_preparationChanged)
      ..dispose();
    _preparation = null;
  }

  void _preparationChanged() {
    if (mounted) setState(() {});
  }

  void _firstRunModalChanged() {
    if (_firstRunModal.isOpen || _firstRunEntry == null || !mounted) return;
    _planaAuto?.release(this);
    setState(() => _firstRunEntry = null);
  }

  /// 첫 실행 모달을 지금 화면 위에 연다. [restart]면 ②에서 캐시가 ready여도 준비를 다시 시작한다.
  void _openFirstRun(FirstRunEntry entry, {bool restart = false}) {
    if (_preparation == null || _firstRunModal.isOpen) return;
    _planaAuto?.hold(this);
    setState(() {
      _firstRunEntry = entry;
      _firstRunRestart = restart;
    });
    _firstRunModal.open();
  }

  /// 설정에서 다시 연 ③: F3b 규칙대로 새 계정을 만들고 골랐다. 모달을 닫고 목록 · 셸을 새로 읽은 뒤 튜토리얼 시작 자리를
  /// 부른다(없으면 설정 탭에 남는다).
  void _firstRunAccountCreated(RepositoryProfile account) {
    _firstRunModal
      ..locked = false
      ..close();
    unawaited(_reload());
    widget.onProfileChanged();
    widget.onRestartTutorial?.call(context, account);
  }

  /// 튜토리얼 중(임시 계정은 일반 목록에 없다)이면 돌아갈 계정은 튜토리얼 세션의 첫 계정이다(F3c-3).
  RepositoryProfile? get _tutorialAccount =>
      _selected ?? TutorialHostScope.sessionOf(context)?.origin;

  void _restartTutorial() {
    final start = widget.onRestartTutorial;
    final account = _tutorialAccount;
    if (start == null || account == null) return;
    start(context, account);
  }

  void _diagnosticsChanged() {
    if (mounted) setState(() {});
  }

  void _connectionChanged() {
    if (!mounted) return;
    setState(() {});
    if (widget.service.state.value.connection == BackendConnection.connected) {
      _reload();
    } else {
      _generation++;
      setState(() => _loading = false);
    }
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    _readUpdatePreferences();
    if (widget.service.state.value.connection != BackendConnection.connected) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _profileError = null;
      _scannerError = null;
      _actionError = null;
    });
    unawaited(_preparation?.refresh());
    final repository = _repository;
    final scanner = _scanner;
    List<RepositoryProfile>? profiles;
    List<ScannerTarget>? targets;
    Map<String, dynamic>? readiness;
    String? profileError;
    String? scannerError;
    if (repository == null) {
      profileError = 'RepositoryService를 사용할 수 없습니다.';
    } else {
      try {
        // R-100: 느린 첫 시작이면 한 번 더 기다려 묻는다.
        profiles = await listProfilesAfterSlowStart(repository);
      } catch (error) {
        profileError = '$error';
      }
    }
    if (scanner == null) {
      scannerError = 'ScannerService를 사용할 수 없습니다.';
    } else {
      try {
        readiness = await scanner.scannerReadiness();
        targets = await scanner.listScannerTargets();
      } catch (error) {
        scannerError = '$error';
      }
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      if (profiles != null) _profiles = profiles;
      if (targets != null) _targets = targets;
      if (readiness != null) _readiness = readiness;
      _profileError = profileError;
      _scannerError = scannerError;
      _loading = false;
    });
  }

  Future<String?> _textDialog(
    String title,
    String label, [
    String value = '',
  ]) => showDialog<String>(
    context: context,
    // R-41 F2: controller는 대화상자가 떠 있는 동안 [ImeCaretGuard]가 갖는다(builder가 다시 불려도 입력이 남고, 닫히면
    // 버린다). 조합 중에는 커서를 숨긴다.
    builder: (context) => ImeCaretGuard(
      initialText: value,
      builder: (context, controller, showCursor) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          showCursor: showCursor,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (_) => Navigator.pop(context, controller.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('확인'),
          ),
        ],
      ),
    ),
  );

  Future<void> _createProfile() async {
    final name = await _textDialog('새 프로필', '프로필 이름');
    if (name == null || name.isEmpty || _repository == null) return;
    await _profileMutation(() async {
      final created = await _repository!.createProfile(
        name,
        newIdempotencyKey('settings-create'),
      );
      if (!created.selected) {
        await _repository!.selectProfile(
          created.id,
          created.revision,
          'settings-select-${created.id}-${created.revision}',
        );
      }
      return created;
    }, profileChanged: true);
  }

  Future<void> _renameProfile() async {
    final selected = _selected;
    if (selected == null || _repository == null) return;
    final name = await _textDialog('프로필 이름 변경', '새 이름', selected.displayName);
    if (name == null || name.isEmpty || name == selected.displayName) return;
    await _profileMutation(
      () => _repository!.renameProfile(
        selected.id,
        name,
        selected.revision,
        'settings-rename-${selected.id}-${selected.revision}-$name',
      ),
    );
  }

  Future<void> _selectProfile(RepositoryProfile profile) async {
    if (profile.selected || _repository == null) return;
    await _profileMutation(
      () => _repository!.selectProfile(
        profile.id,
        profile.revision,
        'settings-select-${profile.id}-${profile.revision}',
      ),
      profileChanged: true,
    );
  }

  Future<void> _importV6Profile() async {
    final repository = _repository;
    if (repository == null || _profileAction) return;
    setState(() {
      _profileAction = true;
      _actionError = null;
    });
    try {
      final accounts = await repository.previewV6Accounts();
      if (!mounted) return;
      if (accounts.isEmpty) {
        throw StateError('가져올 수 있는 v6 계정을 찾지 못했습니다.');
      }
      final selected = accounts.length == 1
          ? accounts.single
          : await showDialog<RepositoryV6AccountPreview>(
              context: context,
              builder: (context) => SimpleDialog(
                key: const ValueKey('settings-v6-account-dialog'),
                title: const Text('v6 계정 가져오기'),
                children: [
                  for (final account in accounts)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, account),
                      child: ListTile(
                        title: Text(account.displayName),
                        subtitle: Text(
                          '학생 ${account.studentCount}명 · 인벤토리 '
                          '${account.inventoryCount}종 · 계획 '
                          '${account.goalCount}개',
                        ),
                      ),
                    ),
                ],
              ),
            );
      if (selected == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('settings-v6-import-confirm'),
          title: const Text('v6 계정을 v7로 복사'),
          content: Text(
            '${selected.displayName}의 학생·인벤토리·계획 데이터를 '
            '새 v7 계정으로 복사합니다. v6 원본은 변경하지 않습니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('가져오기'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await repository.importV6Account(selected.sourceProfileKey);
      await _reload();
      widget.onProfileChanged();
    } catch (error) {
      if (mounted) setState(() => _actionError = '$error');
    } finally {
      if (mounted) setState(() => _profileAction = false);
    }
  }

  Future<void> _profileMutation(
    Future<Object?> Function() operation, {
    bool profileChanged = false,
  }) async {
    if (_profileAction) return;
    setState(() {
      _profileAction = true;
      _actionError = null;
    });
    try {
      await operation();
      await _reload();
      if (profileChanged) widget.onProfileChanged();
    } catch (error) {
      if (mounted) {
        await _reload();
        if (mounted) setState(() => _actionError = '$error');
      }
    } finally {
      if (mounted) setState(() => _profileAction = false);
    }
  }

  Future<void> _recover(bool restart) async {
    if (_recoveryAction) return;
    final actionGeneration = ++_recoveryGeneration;
    setState(() {
      _recoveryAction = true;
      _actionError = null;
    });
    try {
      if (restart) {
        await widget.service.restartBackend();
      } else {
        await widget.service.reconnect();
      }
      if (!mounted || actionGeneration != _recoveryGeneration) return;
      await _reload();
      widget.onRecoveryCompleted();
    } catch (error) {
      if (mounted && actionGeneration == _recoveryGeneration) {
        setState(() => _actionError = '$error');
      }
    } finally {
      if (mounted && actionGeneration == _recoveryGeneration) {
        setState(() => _recoveryAction = false);
      }
    }
  }

  Future<void> _copyDiagnostics() async {
    final diagnostics = _diagnostics;
    if (diagnostics == null) return;
    final report = diagnostics.buildDiagnosticsReport(
      scannerReady: _readiness?['ready'] as bool?,
      scannerTargetCount: _targets.length,
    );
    await Clipboard.setData(ClipboardData(text: report));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('비밀 정보가 제거된 진단 보고서를 복사했습니다.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final connection = widget.service.state.value.connection;
    final diagnostics = _diagnostics?.diagnostics.value;
    final actionError = _actionError;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        // R-41 F8: 탭에 들고 날 때 섹션마다 제 부착면 방향으로 움직인다(스코프가 없으면 제자리).
        Widget section(String id, Widget child) => Positioned.fill(
          child: TabSectionMotion(
            motionKey: ValueKey('settings-section-motion-$id'),
            direction: settingsSectionMotion(id),
            child: child,
          ),
        );
        // 그리기 순서: 머리 띠 → 위 줄 → 아래 줄(인벤토리 KPI 띠 · 분석 섹션과 같은 순서).
        return Stack(
          children: [
            section(
              settingsHeaderSectionId,
              SettingsHeaderBand(
                size: size,
                caption: 'SETTINGS / RECOVERY',
                title: '프로필과 연결',
                subtitle:
                    '${_selected?.displayName ?? '선택 없음'} · ${connection.name}',
                loading: _loading,
                refreshTooltip: '설정 새로고침',
                onRefresh: _loading ? null : _reload,
                error: actionError == null
                    ? null
                    : SettingsHeaderError(
                        title: '작업을 완료하지 못했습니다.',
                        detail: actionError,
                        actionLabel: '다시 불러오기',
                        onAction: _reload,
                      ),
                actions: [
                  SettingsActionButton(
                    key: const ValueKey('settings-first-run-open'),
                    label: '첫 실행 안내 다시 열기',
                    icon: Icons.replay,
                    onPressed: _preparation == null
                        ? null
                        : () => _openFirstRun(FirstRunEntry.full),
                    disabledReason: settingsFirstRunUnavailableReason,
                  ),
                  SettingsActionButton(
                    key: const ValueKey('settings-help'),
                    label: '도움말 · GitHub 설명서',
                    icon: Icons.menu_book_outlined,
                    onPressed: () =>
                        unawaited(openPublicRepositoryLink(settingsHelpLink)),
                  ),
                ],
              ),
            ),
            section(settingsProfilesSectionId, _profilesSection(size)),
            section(
              settingsBackendSectionId,
              _connectionSection(size, connection),
            ),
            section(settingsScannerSectionId, _scannerSection(size)),
            section(
              settingsDiagnosticsSectionId,
              _diagnosticsSection(size, diagnostics),
            ),
            // F3e: 설정에서 다시 여는 첫 실행 모달(F3b 타이틀 자리와 같이 내용 없는 BaModal).
            Positioned.fill(
              child: BaModal(
                controller: _firstRunModal,
                scrim: BaScrim.scan,
                label: firstRunTitle,
                barrierDismissible: false,
                builder: _buildFirstRun,
              ),
            ),
            // X5U: 스캔 탭과 같은 신고 창.
            Positioned.fill(child: ScanReportModal(launcher: _report)),
          ],
        );
      },
    );
  }

  /// 설정에서 다시 연 첫 실행 패널(F3b 그대로, 모달 · 준비 상태는 이 화면 것).
  Widget _buildFirstRun(BuildContext context) {
    final entry = _firstRunEntry;
    final preparation = _preparation;
    if (entry == null || preparation == null) return const SizedBox.shrink();
    return FirstRunPanel(
      key: ValueKey('settings-first-run-${entry.name}'),
      entry: entry,
      preparation: preparation,
      repository: _repository,
      folderPicker: widget.folderPicker,
      restart: _firstRunRestart,
      onClose: _firstRunModal.close,
      onAccountCreated: _firstRunAccountCreated,
      onLockChanged: (locked) => _firstRunModal.locked = locked,
    );
  }

  Widget _profilesSection(Size size) {
    const id = settingsProfilesSectionId;
    final profileError = _profileError;
    final List<SettingsRowSpec> rows;
    final String kind;
    if (profileError != null) {
      kind = 'error';
      rows = [_errorRow(id, profileError), _tutorialRow()];
    } else if (_profiles.isEmpty) {
      kind = 'empty';
      rows = [
        _textRow(id, '프로필이 없습니다. 새 프로필을 만들어 시작하세요.', muted: false),
        _tutorialRow(),
      ];
    } else {
      kind = 'list';
      rows = [
        for (final profile in _profiles)
          SettingsRowSpec(
            height: SettingsMetrics.profileRowHeight,
            builder: (context) => _profileRow(profile),
          ),
        _tutorialRow(),
        _textRow(
          id,
          'v6 원본은 읽기 전용으로 유지되며 새 v7 계정으로 복사됩니다. '
          '백업은 아직 지원하지 않습니다.',
        ),
      ];
    }
    return SettingsSection(
      size: size,
      sectionId: id,
      title: '프로필',
      listKey: ValueKey('$id-list-$kind'),
      rows: rows,
      actions: [
        TonalButton(
          label: '새 프로필',
          icon: Icons.add,
          variant: TonalButtonVariant.primary,
          onPressed: _profileAction ? null : _createProfile,
        ),
        TonalButton(
          key: const ValueKey('settings-profile-v6-import'),
          label: 'v6 가져오기',
          icon: Icons.drive_file_move_outline,
          variant: TonalButtonVariant.ghost,
          onPressed: _profileAction ? null : _importV6Profile,
        ),
        TonalButton(
          label: '이름 변경',
          icon: Icons.edit_outlined,
          variant: TonalButtonVariant.ghost,
          onPressed: _profileAction || _selected == null
              ? null
              : _renameProfile,
        ),
      ],
    );
  }

  Widget _profileRow(RepositoryProfile profile) => SettingsRow(
    key: ValueKey('settings-profile-${profile.id}'),
    sectionId: settingsProfilesSectionId,
    height: SettingsMetrics.profileRowHeight,
    look: profile.selected ? SettingsRowLook.selected : SettingsRowLook.filled,
    child: Row(
      children: [
        Icon(
          profile.selected
              ? Icons.radio_button_checked
              : Icons.radio_button_off,
          size: 18,
          color: profile.selected ? AppColors.accent : AppColors.textMuted,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profile.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: settingsTextStyle(
                  AppType.bodyPlusSize,
                  weight: AppType.bold,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                'ID ${profile.id} · revision ${profile.revision}',
                maxLines: 1,
                style: settingsTextStyle(
                  AppType.captionPlusSize,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        if (profile.selected)
          const BaChip(label: '현재 적용', tone: AppTones.pink)
        else
          TonalButton(
            label: '전환',
            height: SettingsMetrics.rowButtonHeight,
            fontSize: AppType.bodySmallSize,
            onPressed: _profileAction ? null : () => _selectProfile(profile),
          ),
      ],
    ),
  );

  Widget _connectionSection(Size size, BackendConnection connection) {
    const id = settingsBackendSectionId;
    // SU1: 사용자 데이터 이관 실패면 재연결을 끈다(풀리지 않는다).
    // SU2: 'Backend 재시작'은 켠다 — 원인을 해결한 뒤 새 프로세스로 다시 시도한다(또 실패하면 같은 상태).
    final failure = widget.service.state.value.userDataMigrationFailure;
    // X4E: 시작 임시 계정 정리 실패도 같은 규칙(재연결 끔 · Backend 재시작 켬). 이관 실패가 먼저다.
    final cleanup = failure == null
        ? widget.service.state.value.practiceCleanupFailure
        : null;
    final blocked = failure != null || cleanup != null;
    // X3BD: 이관 진행 중에는 재연결 · 재시작 둘 다 끈다(끊으면 이관이 멈춘다 — 끝나면 저절로 연결된다). 실패가 먼저다.
    final migrating = blocked
        ? null
        : widget.service.state.value.userDataMigrationProgress;
    final recoveryDisabled = _recoveryAction || blocked || migrating != null;
    return SettingsSection(
      size: size,
      sectionId: id,
      title: 'Backend 연결',
      listKey: const ValueKey('$id-list'),
      rows: [
        SettingsRowSpec(
          height: SettingsMetrics.statusRowHeight,
          builder: (context) => SettingsRow(
            key: const ValueKey('settings-backend-status'),
            sectionId: id,
            height: SettingsMetrics.statusRowHeight,
            child: _statusLine(
              icon: blocked
                  ? Icons.error_outline
                  : migrating != null
                  ? Icons.drive_file_move_outline
                  : connection == BackendConnection.connected
                  ? Icons.check_circle_outline
                  : connection == BackendConnection.connecting
                  ? Icons.sync
                  : Icons.cloud_off_outlined,
              ok:
                  !blocked &&
                  migrating == null &&
                  connection == BackendConnection.connected,
              title: failure != null
                  ? EmptyBackendHeaderChip.userDataLabel
                  : cleanup != null
                  ? EmptyBackendHeaderChip.practiceCleanupLabel
                  : migrating != null
                  ? EmptyBackendHeaderChip.migratingLabel
                  : switch (connection) {
                      BackendConnection.connected => '연결됨',
                      BackendConnection.connecting => '연결 중',
                      BackendConnection.disconnected => '연결 끊김',
                    },
              subtitle: failure != null
                  ? '${userDataMigrationReasonText(failure.reason)} '
                        "기존 데이터는 그대로이며, 원인을 해결한 뒤 'Backend 재시작'으로 다시 시도합니다."
                  : cleanup != null
                  ? settingsPracticeCleanupSubtitle
                  : migrating != null
                  ? '${userDataMigrationProgressText(migrating)} '
                        '$settingsMigratingSubtitle'
                  : _recoveryAction
                  ? '복구 작업이 진행 중입니다. 중복 실행은 차단됩니다.'
                  : '재연결과 재시작은 저장되지 않은 draft나 scan 후보를 자동 확정하지 않습니다.',
              subtitleLines: 2,
            ),
          ),
        ),
        _autoUpdateRow(),
        if (_updateUsable) _updateResultRow(),
        _portraitPackRow(),
        _licenseRow(),
      ],
      actions: [
        TonalButton(
          label: '재연결',
          icon: Icons.link,
          variant: TonalButtonVariant.ghost,
          onPressed: recoveryDisabled ? null : () => _recover(false),
        ),
        TonalButton(
          label: 'Backend 재시작',
          icon: Icons.restart_alt,
          onPressed: _recoveryAction || migrating != null
              ? null
              : () => _recover(true),
        ),
      ],
    );
  }

  Widget _scannerSection(Size size) {
    const id = settingsScannerSectionId;
    final ready = _readiness?['ready'] == true;
    final scannerError = _scannerError;
    // F3e 줄(시안 Settings-Help 스캐너 판 순서). 스캐너 서비스 오류와 상관없이 보인다.
    final helpRows = [
      _gameDirRow(),
      _imagesRow(),
      _planaImagesRow(),
      _scanReportRow(),
    ];
    return SettingsSection(
      size: size,
      sectionId: id,
      title: 'Scanner 준비 상태',
      listKey: ValueKey('$id-list-${scannerError == null ? 'state' : 'error'}'),
      rows: scannerError != null
          ? [_errorRow(id, scannerError), ...helpRows]
          : [
              SettingsRowSpec(
                height: SettingsMetrics.lineRowHeight,
                builder: (context) => SettingsRow(
                  key: const ValueKey('settings-scanner-readiness'),
                  sectionId: id,
                  height: SettingsMetrics.lineRowHeight,
                  child: Text(
                    ready ? '인식 asset 준비됨' : '인식 asset 확인 필요',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: settingsTextStyle(
                      AppType.bodyPlusSize,
                      weight: AppType.bold,
                    ),
                  ),
                ),
              ),
              ...helpRows,
              _textRow(id, '감지된 대상 ${_targets.length}개', muted: false),
              for (final target in _targets.take(4))
                SettingsRowSpec(
                  height: SettingsMetrics.targetRowHeight,
                  builder: (context) => SettingsRow(
                    sectionId: id,
                    height: SettingsMetrics.targetRowHeight,
                    child: _statusLine(
                      icon: target.status == ScannerTargetStatus.ready
                          ? Icons.check
                          : Icons.warning_amber,
                      ok: target.status == ScannerTargetStatus.ready,
                      title: target.title,
                      subtitle:
                          '${target.status.name}${target.foreground ? ' · foreground' : ''}',
                    ),
                  ),
                ),
              _textRow(id, '대상 선택과 스캔 시작은 스캔 탭에서만 수행하며 설정에 저장하지 않습니다.'),
            ],
      actions: [
        TonalButton(
          label: '스캔 탭 열기',
          icon: Icons.open_in_new,
          onPressed: widget.onOpenScan,
        ),
      ],
    );
  }

  Widget _diagnosticsSection(Size size, BackendDiagnostics? value) {
    const id = settingsDiagnosticsSectionId;
    return SettingsSection(
      size: size,
      sectionId: id,
      title: '고급 진단',
      listKey: ValueKey('$id-list-${value == null ? 'none' : 'process'}'),
      rows: value == null
          ? [_textRow(id, '이 서비스는 process 진단 정보를 제공하지 않습니다.', muted: false)]
          : [
              SettingsRowSpec(
                height: SettingsMetrics.processRowHeight,
                builder: (context) => SettingsRow(
                  key: const ValueKey('settings-diagnostics-process'),
                  sectionId: id,
                  height: SettingsMetrics.processRowHeight,
                  child: SelectableText(
                    'protocol ${value.protocolVersion} · generation ${value.processGeneration}\n'
                    'launcher ${value.launch.configured ? 'configured' : 'default'} / '
                    '${value.launch.resolved ? 'resolved' : 'unresolved'}\n'
                    '${value.launch.executable} ${value.launch.arguments.join(' ')}\n'
                    '${value.launch.workingDirectory}',
                    maxLines: 4,
                    style: settingsTextStyle(
                      AppType.bodySmallSize,
                      height: 1.35,
                    ),
                  ),
                ),
              ),
              _textRow(
                id,
                '최근 lifecycle ${value.lifecycle.length}건 · stderr ${value.stderr.length}건',
                muted: false,
              ),
              for (final item in value.lifecycle.reversed.take(4))
                _textRow(id, item, height: SettingsMetrics.lifecycleRowHeight),
              _textRow(
                id,
                '진단 보고서는 환경 변수 값, token, 사용자 payload와 프로필 데이터를 포함하지 않습니다.',
              ),
            ],
      actions: [
        TonalButton(
          label: '진단 복사',
          icon: Icons.copy_outlined,
          variant: TonalButtonVariant.ghost,
          onPressed: value == null ? null : _copyDiagnostics,
        ),
        // R-DEV-UI-HIDE ②: Adaptive-Sync 진단은 개발용 화면이라 배포본에서 뺀다(진단 복사는 신고에 쓰여 남긴다).
        if (developmentUiAvailable)
          TonalButton(
            key: const ValueKey('settings-adaptive-sync'),
            label: 'Adaptive-Sync',
            icon: Icons.display_settings_outlined,
            onPressed: widget.onOpenDiagnostics,
          ),
      ],
    );
  }

  // --- F3e 줄 -------------------------------------------------------------

  /// 시안 Settings-Help 프로필 판 "튜토리얼 다시 하기"(F3c가 [SettingsPage.onRestartTutorial]을 넘긴다).
  SettingsRowSpec _tutorialRow() {
    final reason = widget.onRestartTutorial == null
        ? settingsTutorialDisabledReason
        : _tutorialAccount == null
        ? settingsTutorialNoAccountReason
        : null;
    return _lineRow(
      settingsProfilesSectionId,
      key: 'settings-tutorial-restart',
      title: '튜토리얼 다시 하기',
      description: settingsTutorialDescription,
      reason: reason,
      trailing: [
        SettingsActionButton(
          key: const ValueKey('settings-tutorial-restart-button'),
          label: '다시 하기',
          icon: Icons.play_arrow_rounded,
          onPressed: reason == null && !_profileAction
              ? _restartTutorial
              : null,
          disabledReason: reason,
        ),
      ],
    );
  }

  /// 시안 "게임 설치 폴더 · — · 찾음": 지금 폴더와 상태(F3b ① 칩 문구). 모르면 '—'.
  SettingsRowSpec _gameDirRow() {
    final value = _preparation?.value;
    final dir = value?.gameDir;
    var text = '—';
    if (value != null && value.loaded && dir != null) {
      final reason = dir.reason;
      final state = dir.valid
          ? (dir.source == AssetGameDirSource.user ? '지정함' : '찾음 · Steam')
          : reason == null
          ? '찾지 못함'
          : firstRunGameDirReasonTexts[reason]!.chip;
      text = '${dir.path ?? '—'} · $state';
    }
    return SettingsRowSpec(
      height: SettingsMetrics.folderRowHeight,
      builder: (context) => SettingsRow(
        key: const ValueKey('settings-game-dir'),
        sectionId: settingsScannerSectionId,
        height: SettingsMetrics.folderRowHeight,
        child: SettingsInfoLine(
          title: '게임 설치 폴더',
          value: text,
          valueKey: const ValueKey('settings-game-dir-value'),
        ),
      ),
    );
  }

  /// 시안 "그림 다시 준비": 지금 준비 상태 · 진행(번들 단위, 분모가 없으면 숨김). 준비 중이면 "진행 보기"로 같은 모달을 연다.
  SettingsRowSpec _imagesRow() {
    final value = _preparation?.value;
    // PA1: 프라나 그림만 준비가 공유 실행 권한을 갖고 있으면 이 줄은 busy(진행 보기 · 진행 막대 없음)다.
    final planaBusy =
        (_planaAuto?.preparing ?? false) || value?.job?.planaScope == true;
    final preparing = !planaBusy && (value?.preparing ?? false);
    final progress = value?.progress;
    final enabled =
        value != null && !planaBusy && (preparing || value.canStart);
    final reason = enabled
        ? null
        : planaBusy
        ? settingsImagesBusyReason
        : _imagesDisabledReason(value);
    return _lineRow(
      settingsScannerSectionId,
      key: 'settings-images',
      title: '그림 다시 준비',
      description:
          '$settingsImagesDescription · ${_imagesStateText(value, planaBusy: planaBusy)}',
      reason: reason,
      progress: preparing
          ? SizedBox(
              key: const ValueKey('settings-images-progress'),
              width: SettingsMetrics.progressBarWidth,
              height: SettingsMetrics.progressBarHeight,
              child: SkewBar(
                fraction: progress?.fraction,
                color: AppColors.accent,
                height: SettingsMetrics.progressBarHeight,
              ),
            )
          : null,
      trailing: [
        SettingsActionButton(
          key: const ValueKey('settings-images-button'),
          label: preparing ? '진행 보기' : '다시 준비',
          icon: preparing ? Icons.visibility_outlined : Icons.refresh,
          variant: TonalButtonVariant.primary,
          onPressed: !enabled
              ? null
              : preparing
              ? () => _openFirstRun(FirstRunEntry.imagesOnly)
              : () => unawaited(_restartImages()),
          disabledReason: reason,
        ),
      ],
    );
  }

  /// cache.state → 한국어(모르면 '—'). 준비 중이면 단계 · 수(추출은 번들, catalog는 파일). F2N 스위치를 켜면 native 줄을
  /// 뒤에 따로 붙인다(F2 수와 합치지 않는다). 끄면(알파-1) catalog 단계는 '마무리하는 중'으로만 보인다.
  String _imagesStateText(
    AssetPreparationViewState? value, {
    bool planaBusy = false,
  }) {
    if (value == null) return '—';
    final native = firstRunNativeLine(value.native);
    // R-13 2단계 ②: 화면 그림 세대 상태와 다시 준비 안내(빠진 그림은 이름 판으로 보인다).
    final ui = firstRunUiImagesLine(value.uiImages);
    final text = _imagesCacheText(value, planaBusy: planaBusy);
    return [text, ?native, ?ui].join(' · ');
  }

  String _imagesCacheText(
    AssetPreparationViewState value, {
    bool planaBusy = false,
  }) {
    final progress = planaBusy ? null : value.progress;
    if (progress != null) {
      final activity = value.cancelRequested
          ? '취소하는 중'
          : firstRunShownActivity(progress.stage);
      if (!firstRunShowsStageCount(progress.stage)) return '준비 중 · $activity';
      return '준비 중 · $activity · '
          '${firstRunStageCount(progress.done, progress.total)}개 '
          '${firstRunUnitName(progress.unit)}';
    }
    final cache = value.cache;
    if (!value.loaded || cache == null) return '—';
    final failed = cache.failed;
    return switch (cache.state) {
      AssetCacheState.ready => '준비됨',
      AssetCacheState.partial =>
        failed == null || failed <= 0
            ? '일부 준비됨'
            : '만들지 못한 스캔용 그림 ${firstRunGrouped(failed)}개',
      AssetCacheState.missing => '준비 안 됨',
      AssetCacheState.stale => '게임 업데이트로 다시 준비 필요',
      AssetCacheState.invalid => '준비한 그림 확인 실패',
      AssetCacheState.unknown => '—',
    };
  }

  /// R-102: 저장하지 않은 스캔 결과가 있으면 먼저 묻고(취소하면 시작하지 않는다) 그림 다시 준비를 연다.
  Future<void> _restartImages() async {
    final unsaved = widget.unsavedScanResults?.call() ?? 0;
    if (unsaved > 0) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('settings-images-unsaved-confirm'),
          title: const Text(settingsImagesUnsavedTitle),
          content: Text(settingsImagesUnsavedText(unsaved)),
          actions: [
            TextButton(
              key: const ValueKey('settings-images-unsaved-cancel'),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const ValueKey('settings-images-unsaved-proceed'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('다시 준비'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    _openFirstRun(FirstRunEntry.imagesOnly, restart: true);
  }

  /// 그림 다시 준비가 꺼진 이유. status를 읽는 중이면 이유 없이 꺼 둔다.
  String? _imagesDisabledReason(AssetPreparationViewState? value) {
    if (value == null) return settingsImagesUnavailableReason;
    if (value.scannerBusy) return settingsImagesScannerBusyReason;
    if (!value.loaded) {
      return value.loading ? null : settingsImagesStatusFailedReason;
    }
    if (!value.folderValid) return settingsImagesNoFolderReason;
    if (value.busy) return settingsImagesBusyReason;
    return null;
  }

  /// PA1 '프라나 그림만 준비': 프라나 그림 상태 한 줄과(준비 중이면 0/2 · 1/2 파일) 수동 준비 버튼. 공유 작업이 busy이거나
  /// 설치 · 구운 자료가 없으면 꺼진다. 같은 설치로 다시 눌러도 보낸다(자동 시도 기록은 바꾸지 않는다).
  SettingsRowSpec _planaImagesRow() {
    final planaAuto = _planaAuto;
    final preparing = planaAuto?.preparing ?? false;
    final job = planaAuto?.job;
    final reason = _planaImagesDisabledReason(planaAuto);
    final total = job?.total;
    return _lineRow(
      settingsScannerSectionId,
      key: 'settings-plana-images',
      title: settingsPlanaImagesTitle,
      description:
          '$settingsPlanaImagesDescription · ${_planaImagesStateText(planaAuto)}',
      reason: reason,
      progress: preparing && job != null
          ? SizedBox(
              key: const ValueKey('settings-plana-images-progress'),
              width: SettingsMetrics.progressBarWidth,
              height: SettingsMetrics.progressBarHeight,
              child: SkewBar(
                fraction: total == null || total <= 0
                    ? null
                    : (job.done / total).clamp(0.0, 1.0),
                color: AppColors.accent,
                height: SettingsMetrics.progressBarHeight,
              ),
            )
          : null,
      trailing: [
        SettingsActionButton(
          key: const ValueKey('settings-plana-images-button'),
          label: '준비',
          icon: Icons.refresh,
          onPressed: reason == null && planaAuto != null
              ? () => unawaited(planaAuto.startManual())
              : null,
          disabledReason: reason,
        ),
      ],
    );
  }

  /// 프라나 그림 상태 한 줄: 준비 중 n / 2개 파일 · 준비됨 · 없음 · 맞지 않음(+ 마지막 실패 이유 한 줄). 모르면 '—'.
  String _planaImagesStateText(PlanaAutoController? planaAuto) {
    if (planaAuto == null) return '—';
    final job = planaAuto.job;
    if (planaAuto.preparing && job != null) {
      final activity = planaAuto.cancelRequested
          ? '취소하는 중'
          : firstRunShownActivity(AssetPrepareStage.plana);
      return '준비 중 · $activity · '
          '${firstRunStageCount(job.done, job.total)}개 '
          '${firstRunUnitName(job.unit)}';
    }
    final plana = planaAuto.plana;
    if (!planaAuto.loaded || plana == null) return '—';
    final state = switch (plana.state) {
      AssetPlanaState.ready => '준비됨',
      AssetPlanaState.missing => '없음',
      AssetPlanaState.pinMismatch => '맞지 않음',
    };
    if (plana.ready) return state;
    final failure = _planaImagesFailureText(planaAuto);
    return failure == null ? state : '$state · $failure';
  }

  /// 마지막 프라나 준비가 실패 · 취소됐거나 시작이 거절된 이유 한 줄(진단은 이유 코드뿐 — 경로 0).
  String? _planaImagesFailureText(PlanaAutoController planaAuto) {
    final error = planaAuto.startError;
    if (error != null) return firstRunPrepareErrorText(error, null);
    final last = planaAuto.lastResult;
    if (last == null || last.state == AssetPrepareJobState.succeeded) {
      return null;
    }
    for (final code in last.reasonCodes) {
      final text = firstRunReasonTexts[code];
      if (text != null) return text;
    }
    return '준비하지 못함';
  }

  /// '프라나 그림만 준비'가 꺼진 이유. status를 읽는 중이면 이유 없이 꺼 둔다.
  String? _planaImagesDisabledReason(PlanaAutoController? planaAuto) {
    if (planaAuto == null) return settingsImagesUnavailableReason;
    if (planaAuto.scannerBusy) return settingsImagesScannerBusyReason;
    if (planaAuto.preparing) return settingsImagesBusyReason;
    final status = planaAuto.status;
    if (status == null) {
      return planaAuto.loading ? null : settingsImagesStatusFailedReason;
    }
    final plana = status.plana;
    if (plana == null || plana.sourcePinId == null) {
      return settingsPlanaImagesNoBundleReason;
    }
    if (!status.gameDir.valid) return settingsImagesNoFolderReason;
    if (planaAuto.busy || (_preparation?.value.busy ?? false)) {
      return settingsImagesBusyReason;
    }
    return null;
  }

  /// 시안 "스캔 문제 신고"(F4 · X5U): 가장 최근에 끝난 세션의 신고 창을 연다.
  SettingsRowSpec _scanReportRow() {
    final reports = _reports;
    final session = reports?.lastTerminalScannerSession.value;
    final reason = reports == null
        ? settingsScanReportUnsupportedReason
        : _selected?.isPractice == true
        ? settingsScanReportPracticeReason
        : session == null
        ? settingsScanReportDisabledReason
        : null;
    return _lineRow(
      settingsScannerSectionId,
      key: 'settings-scan-report',
      title: '스캔 문제 신고',
      description: settingsScanReportDescription,
      reason: reason,
      trailing: [
        SettingsActionButton(
          key: const ValueKey('settings-scan-report-button'),
          label: '신고하기',
          icon: Icons.flag_outlined,
          onPressed: reason == null && reports != null && session != null
              ? () => _openScanReport(reports, session)
              : null,
          disabledReason: reason,
        ),
      ],
    );
  }

  void _openScanReport(ScannerReportService reports, ScannerSession session) {
    final service = widget.service;
    _report.open(
      ScanReportController(
        service: reports,
        scanner: service is ScannerService ? service as ScannerService : null,
        session: session,
        files: widget.reportFiles,
        context: scanReportContextFor(),
      ),
      scopeLabel: switch (session.kind) {
        ScannerKind.student =>
          session.studentScanMode == StudentScanMode.full ? '학생 전체' : '학생 1명',
        _ => '아이템',
      },
    );
  }

  // --- F4 자동 업데이트 줄 ------------------------------------------------------

  /// ⑯ AW-56 앱 쪽(사용자 11-30): 설정 폴더를 지금 읽고 쓰지 않는 까닭 — 위치 판정은 백엔드 한 곳을 따른다.
  UpdateFolderHold get _updateHold {
    final state = widget.service.state.value;
    return updateFolderHold(
      userDirOverridden: _update.userDirOverridden,
      backendConnected: state.connection == BackendConnection.connected,
      failure: state.userDataMigrationFailure?.reason,
    );
  }

  /// 줄을 켜고 설정 폴더를 읽고 쓰는가(설치 실행 + 설정 폴더를 앎 + 백엔드 판정이 막지 않음).
  bool get _updateUsable =>
      _update.available && _updateHold == UpdateFolderHold.none;

  /// 플래그 파일을 다시 읽는다(설치 실행일 때만 — 개발 실행은 파일을 보지 않는다). 쓰기 오류 · 방금 누름 표시는 지운다.
  void _readUpdatePreferences() {
    _updateWriteFailed = false;
    _checkRequested = false;
    _readUpdateFlags();
    _readLastResult();
  }

  /// R-33 ①: 런처 결과 파일을 읽는다(쓰지 않는다). 개발 실행 · 설정 폴더 모름이면 보지 않는다.
  void _readLastResult() {
    final directory = _update.directory;
    _lastResult = _updateUsable && directory != null
        ? readUpdateLastResult(directory)
        : const UpdateLastResultAbsent();
  }

  void _readUpdateFlags() {
    if (!_updateUsable) return;
    try {
      _autoUpdate = _update.autoUpdateEnabled;
      _checkPending = _update.checkPending;
    } on FileSystemException {
      // 읽지 못하면 이전 값을 둔다(런처도 같은 파일을 있는지만 본다).
    }
  }

  void _setAutoUpdate(bool enabled) {
    if (!_updateUsable) return;
    try {
      _update.setAutoUpdate(enabled);
      setState(() {
        _autoUpdate = enabled;
        _updateWriteFailed = false;
      });
    } on FileSystemException {
      setState(() {
        _updateWriteFailed = true;
        _readUpdateFlags();
      });
    }
  }

  void _requestUpdateCheck() {
    if (!_updateUsable) return;
    try {
      _update.requestCheck();
      setState(() {
        _checkPending = true;
        _checkRequested = true;
        _updateWriteFailed = false;
      });
    } on FileSystemException {
      setState(() {
        _updateWriteFailed = true;
        _readUpdateFlags();
      });
    }
  }

  /// 시안 "자동 업데이트": 스위치(켬 = `auto_update_disabled.flag` 없음) · "지금 확인"(`check_now.flag`) · 지금 버전.
  /// 개발 실행(런처 설치 아님)이면 둘 다 끄고 이유를 붙인다. 쓰기 실패는 설명 자리에 오류 한 줄(경로 · 예외 없이).
  SettingsRowSpec _autoUpdateRow() {
    // ⑯: 설치 실행 + 설정 폴더를 알아도, 백엔드 판정이 막으면 끄고 그 까닭을 붙인다(파일은 읽지도 쓰지도 않는다).
    final hold = _update.available ? _updateHold : UpdateFolderHold.none;
    final available = _update.available && hold == UpdateFolderHold.none;
    final reason = switch (hold) {
      UpdateFolderHold.locationUnsafe => userDataLocationUnsafeTitle,
      UpdateFolderHold.awaitingCheck => settingsAutoUpdateAwaitingCheckReason,
      UpdateFolderHold.none =>
        available
            ? null
            : _update.installed
            ? settingsAutoUpdateNoFolderReason
            : settingsAutoUpdateDisabledReason,
    };
    final pending = available && _checkPending;
    final status = _updateWriteFailed
        ? settingsAutoUpdateWriteFailed
        : _checkRequested
        ? settingsAutoUpdateCheckRequested
        : pending
        ? settingsAutoUpdateCheckPending
        : settingsAutoUpdateDescription;
    return _lineRow(
      settingsBackendSectionId,
      key: 'settings-auto-update',
      title: '자동 업데이트',
      description: available
          ? '$status · $settingsAutoUpdateVersionLabel '
                '${_update.appVersion ?? '—'}'
          : settingsAutoUpdateDescription,
      reason: reason,
      error: available && _updateWriteFailed,
      trailing: [
        BaSwitch(
          key: const ValueKey('settings-auto-update-switch'),
          value: available && _autoUpdate,
          onChanged: available ? _setAutoUpdate : null,
          semanticLabel: '자동 업데이트',
        ),
        SettingsActionButton(
          key: const ValueKey('settings-auto-update-check'),
          label: pending ? '확인 예정' : '지금 확인',
          icon: pending ? Icons.schedule : Icons.refresh,
          onPressed: available && !pending ? _requestUpdateCheck : null,
          disabledReason: reason ?? settingsAutoUpdateCheckRequested,
        ),
      ],
    );
  }

  /// CM 12-07 10:40: '일본 서버 선행 학생 초상' — '받기'는 `portrait_pack.flag`만 둔다(런처가 다음 시작 때 받는다).
  /// 자동 업데이트 줄과 같은 조건(설치 실행 · 설정 폴더 · 백엔드 판정)에서만 켠다. 상태 글: 받음 · 받을 예정 · 지난번 실패 · 처음.
  /// ㉕-c: 런처가 초상 받기를 알릴 때만 켠다(R7) · 실패 글은 런처가 남긴 까닭별(R2).
  SettingsRowSpec _portraitPackRow() {
    final hold = _update.available ? _updateHold : UpdateFolderHold.none;
    final available = _update.available && hold == UpdateFolderHold.none;
    final reason = switch (hold) {
      UpdateFolderHold.locationUnsafe => userDataLocationUnsafeTitle,
      UpdateFolderHold.awaitingCheck => settingsAutoUpdateAwaitingCheckReason,
      UpdateFolderHold.none =>
        available
            ? null
            : _update.installed
            ? settingsAutoUpdateNoFolderReason
            : settingsPortraitPackDisabledReason,
    };
    var present = false, pending = false, supported = false;
    String? last, lastReason;
    if (available) {
      try {
        present = _update.portraitPackPresent;
        pending = _portraitRequested || _update.portraitPackPending;
        last = _update.portraitPackLastOutcome;
        lastReason = _update.portraitPackLastReason;
        supported = _update.portraitPackSupported;
      } on FileSystemException {
        present = false;
      }
    }
    // R7 (EV 12-07 21:24 · ㉕-c): 앞 판 런처(초상 받기를 모름)에는 '받기'를 켜지 않고, 이미 둔 요청도 '받기 예정' 대신
    // 새 폴더 안내를 보인다 — 런처는 앱 업데이트로 바뀌지 않아 그 요청을 읽을 런처가 없다.
    final launcherTooOld = available && !present && !supported;
    final failed = !present && !pending && last == 'failed';
    final status = _portraitWriteFailed
        ? settingsPortraitPackWriteFailed
        : present
        ? settingsPortraitPackPresent
        : launcherTooOld
        ? settingsPortraitPackLauncherTooOld
        : pending
        ? settingsPortraitPackPending
        : failed
        ? settingsPortraitPackFailedText(lastReason)
        : settingsPortraitPackDescription;
    final waiting = pending && !launcherTooOld;
    return _lineRow(
      settingsBackendSectionId,
      key: 'settings-portrait-pack',
      title: settingsPortraitPackTitle,
      description: available ? status : settingsPortraitPackDescription,
      reason: reason,
      error:
          available &&
          (_portraitWriteFailed || (launcherTooOld ? pending : failed)),
      trailing: [
        SettingsActionButton(
          key: const ValueKey('settings-portrait-pack-request'),
          label: present
              ? '받음'
              : waiting
              ? '받기 예정'
              : '받기',
          icon: present
              ? Icons.check
              : waiting
              ? Icons.schedule
              : Icons.download,
          onPressed: available && supported && !present && !pending
              ? _requestPortraitPack
              : null,
          disabledReason:
              reason ??
              (present
                  ? settingsPortraitPackPresent
                  : launcherTooOld
                  ? settingsPortraitPackLauncherTooOld
                  : settingsPortraitPackPending),
        ),
      ],
    );
  }

  bool _portraitRequested = false;
  bool _portraitWriteFailed = false;

  void _requestPortraitPack() {
    try {
      _update.requestPortraitPack();
      setState(() {
        _portraitRequested = true;
        _portraitWriteFailed = false;
      });
    } on FileSystemException {
      setState(() => _portraitWriteFailed = true);
    }
  }

  /// AW-02 ③ (⑭): 앱 안에서 라이선스 전문을 연다(이 앱의 MIT · 함께 배포한 구성요소의 고지 · 전문 · Flutter 라이선스).
  SettingsRowSpec _licenseRow() => _lineRow(
    settingsBackendSectionId,
    key: 'settings-license',
    title: settingsLicenseTitle,
    description: settingsLicenseDescription,
    trailing: [
      SettingsActionButton(
        key: const ValueKey('settings-license-open'),
        label: '보기',
        icon: Icons.description_outlined,
        onPressed: () => showLicenseDocuments(context),
      ),
    ],
  );

  /// R-33 ①: "마지막 업데이트 확인" — 런처 결과 한 줄(설명이 잘려도 마우스를 올리면 전체 문구). 실패만 오류 색이다.
  /// 지금 앱 버전은 바로 위 "자동 업데이트" 줄에 있다.
  SettingsRowSpec _updateResultRow() {
    final read = _lastResult;
    final text = settingsUpdateResultText(read);
    return SettingsRowSpec(
      height: SettingsMetrics.actionRowHeight,
      builder: (context) => SettingsRow(
        key: const ValueKey('settings-update-result'),
        sectionId: settingsBackendSectionId,
        height: SettingsMetrics.actionRowHeight,
        child: Tooltip(
          message: text,
          child: SettingsActionLine(
            title: settingsUpdateResultTitle,
            description: text,
            descriptionKey: const ValueKey(
              'settings-update-result-description',
            ),
            error:
                read is UpdateLastResult &&
                read.outcome == UpdateOutcome.failed,
          ),
        ),
      ),
    );
  }

  /// F3e 줄(제목 · 설명 · 오른쪽 버튼). 꺼진 이유가 있으면 설명 뒤에 " · 이유"로 붙인다(시안 "… · 다음 버전에 들어갑니다").
  SettingsRowSpec _lineRow(
    String sectionId, {
    required String key,
    required String title,
    required String description,
    String? reason,
    bool error = false,
    Widget? progress,
    required List<Widget> trailing,
  }) => SettingsRowSpec(
    height: SettingsMetrics.actionRowHeight,
    builder: (context) => SettingsRow(
      key: ValueKey(key),
      sectionId: sectionId,
      height: SettingsMetrics.actionRowHeight,
      child: SettingsActionLine(
        title: title,
        description: reason == null ? description : '$description · $reason',
        descriptionKey: ValueKey('$key-description'),
        error: error,
        progress: progress,
        trailing: trailing,
      ),
    ),
  );

  /// 아이콘 + 제목 + 흐린 설명 한 줄(옛 `ListTile`).
  Widget _statusLine({
    required IconData icon,
    required bool ok,
    required String title,
    required String subtitle,
    int subtitleLines = 1,
  }) => Row(
    children: [
      Icon(
        icon,
        size: 18,
        color: ok ? AppTones.ok.foreground : AppTones.warn.foreground,
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: settingsTextStyle(
                AppType.bodyPlusSize,
                weight: AppType.bold,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              maxLines: subtitleLines,
              overflow: TextOverflow.ellipsis,
              style: settingsTextStyle(
                AppType.bodySmallSize,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  /// 투명 행 글(각주 · 설명, 두 줄까지).
  SettingsRowSpec _textRow(
    String sectionId,
    String text, {
    bool muted = true,
    double height = SettingsMetrics.noteRowHeight,
  }) => SettingsRowSpec(
    height: height,
    builder: (context) => SettingsRow(
      sectionId: sectionId,
      height: height,
      look: SettingsRowLook.plain,
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: settingsTextStyle(
          muted ? AppType.bodySmallSize : AppType.bodyPlusSize,
          color: muted ? AppColors.textMuted : AppColors.text,
        ),
      ),
    ),
  );

  SettingsRowSpec _errorRow(String sectionId, String message) =>
      SettingsRowSpec(
        height: SettingsMetrics.errorRowHeight,
        builder: (context) => SettingsRow(
          sectionId: sectionId,
          height: SettingsMetrics.errorRowHeight,
          child: SettingsInlineError(message),
        ),
      );
}
