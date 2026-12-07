// X5U: 신고 창을 여는 자리(스캔 탭 검토 화면 · 설정 '스캔 문제 신고'가 같이 쓴다). 열 때마다 끝난 세션 하나의
// [ScanReportController]를 새로 만들고 읽기 시작한다. 이전 상태는 다음에 열 때 · 자리가 사라질 때 버린다(닫는 동안에도
// 패널이 그려질 수 있어 닫자마자 버리지 않는다).
import 'dart:async';
import 'dart:io' show FileSystemException, Platform;

import 'package:flutter/material.dart';

import '../../../services/scanner_service.dart';
import '../../../services/update_preferences.dart' show UpdateInstall;
import '../../kit/ba_modal.dart';
import 'scan_report_controller.dart';
import 'scan_report_panel.dart';

/// export `context`(모르는 값은 null): 설치 실행이면 앱 버전, 게임 창 client 크기를 알면 그 크기. 데이터 · 그림 버전 ·
/// DPI는 이 화면이 모르므로 null이고, scan_profile은 백엔드가 세션의 실제 값으로 바꾼다. X2V: 선택 키
/// `scanner_diagnostics`(인식 준비 요약)를 더한다. DG1(사용자 결정 1): [scannerDiagnostics]가 null이면 `readiness: null`로
/// 싣는다 — 백엔드는 이 키가 있어야 인식 진단 · 진단 ROI를 신고에 넣는다(설정 '스캔 문제 신고' 경로도 같게). 거절되면
/// 패널의 '진단 없이 다시 만들기'가 이 키를 뺀다.
ScannerReportContext scanReportContextFor({
  ScannerTarget? target,
  String? appVersion,
  ScannerReportClientDiagnostics? scannerDiagnostics,
}) {
  final width = target?.clientWidth;
  final height = target?.clientHeight;
  bool extent(int? value) => value != null && value >= 1 && value <= 16384;
  return ScannerReportContext(
    appVersion: ScannerReportContext.token(
      appVersion ?? _installedAppVersion(),
    ),
    windowSize: extent(width) && extent(height) ? (width!, height!) : null,
    scannerDiagnostics:
        scannerDiagnostics ?? const ScannerReportClientDiagnostics(),
  );
}

String? _installedAppVersion() {
  try {
    return UpdateInstall.detect(Platform.resolvedExecutable)?.appVersion;
  } on FileSystemException {
    return null;
  }
}

class ScanReportLauncher extends ChangeNotifier {
  final BaModalController modal = BaModalController();

  ScanReportController? _controller;
  ScanReportController? get controller => _controller;

  String? _scopeLabel;
  String? _timeLabel;
  String Function(ScannerCandidate candidate) _labelFor =
      scanReportCandidateLabel;

  bool get isOpen => modal.isOpen;

  void open(
    ScanReportController controller, {
    String? scopeLabel,
    String? timeLabel,
    String Function(ScannerCandidate candidate)? labelFor,
  }) {
    _controller?.dispose();
    _controller = controller;
    _scopeLabel = scopeLabel;
    _timeLabel = timeLabel;
    _labelFor = labelFor ?? scanReportCandidateLabel;
    unawaited(controller.load());
    notifyListeners();
    modal.open();
  }

  void close() => modal.close();

  @override
  void dispose() {
    _controller?.dispose();
    _controller = null;
    modal.dispose();
    super.dispose();
  }
}

/// [launcher]의 신고 창(스크림 `scan`, 바깥 누르기로 닫지 않음 — 저장 중 실수로 닫히지 않게).
class ScanReportModal extends StatelessWidget {
  const ScanReportModal({super.key, required this.launcher});

  final ScanReportLauncher launcher;

  @override
  Widget build(BuildContext context) => BaModal(
    controller: launcher.modal,
    scrim: BaScrim.scan,
    label: '스캔 문제 신고',
    barrierDismissible: false,
    builder: (context) => ListenableBuilder(
      listenable: launcher,
      builder: (context, _) {
        final controller = launcher.controller;
        if (controller == null) return const SizedBox.shrink();
        return ScanReportPanel(
          controller: controller,
          onClose: launcher.close,
          scopeLabel: launcher._scopeLabel,
          timeLabel: launcher._timeLabel,
          labelFor: launcher._labelFor,
        );
      },
    ),
  );
}
