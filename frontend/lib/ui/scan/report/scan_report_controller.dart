// X5U 스캔 문제 신고 상태(contracts/scan-report-v1 "UI handoff", XB cf-x5-handoff 1~5단계).
//
// 끝난 세션 하나에 대해 요약(`scanner.report.summary`) → 후보 목록(snapshot) → 사용자가 고른 후보 · 그림 조각 포함 ·
// 한 줄 메모 → export → 크기 · SHA-256 확인(DTO) → 저장 대화상자([ScanReportFileService]) → 저장. 취소하면 아무것도 쓰지
// 않는다. 업로드 · 메시지 · 이슈 자동 생성 · 폴더 열기 없음. 늦은 응답은 [_generation]으로 버린다.
import 'package:flutter/foundation.dart';

import '../../../services/planning_protocol_client.dart'
    show BackendDisconnectedException, BackendRemoteException;
import '../../../services/scan_report_cell_rules.dart';
import '../../../services/scan_report_file.dart';
import '../../../services/scanner_service.dart';

/// 패널 단계.
enum ScanReportPhase { loading, failed, ready, exporting, saving, saved }

/// 백엔드 `NON_REVIEW_EVIDENCE_STATUSES` — 검토 불필요 상태(contracts/scan-report-v1 — 후보 미리 고르기에만 쓴다).
const _settledStatuses = {
  'ok',
  'inferred',
  'skipped',
  'verified',
  'deferred',
  'shadow',
};

/// 문제 칸이 있는 후보인가(검토 필요, 또는 폴백 · 확정 못 한 근거). 패널은 이 후보만 처음에 골라 둔다 — "다른 학생 정보"는
/// 사용자가 직접 고르지 않으면 넣지 않는다(시안 Scan-Report-Dialog "들어가지 않는 것"). RPC1: 폴백 근거는 Mock 요약과 같은
/// 공용 칸 규칙 [scanReportFallbackCell]이다(inventory 여부는 후보 kind) — 성공한 필수 상세 ID만 있는 후보는 문제 후보가 아니다.
bool scanReportProblemCandidate(ScannerCandidate candidate) {
  final inventory = candidate.kind == ScannerKind.inventory;
  final slotEntries = inventory
      ? scanReportUniqueSlotEntries(candidate)
      : const <int, Map<dynamic, dynamic>?>{};
  return candidate.reviewRequired ||
      candidate.evidence.any(
        (row) =>
            !const {'shadow', 'deferred', 'skipped'}.contains(row.status) &&
            row.field != 'student_stat_validation' &&
            (!_settledStatuses.contains(row.status) ||
                scanReportFallbackCell(
                  row,
                  inventory: inventory,
                  slotEntries: slotEntries,
                )),
      );
}

/// 신고 오류 문구(앱 문구 — 코드 이름을 그대로 보이지 않는다). 모르는 코드는 일반 문구다.
String scanReportErrorText(Object error) {
  if (error is BackendRemoteException) {
    return switch (error.code) {
      'report_not_ready' => '스캔이 끝난 뒤에만 신고 파일을 만들 수 있습니다',
      'report_unsupported' => '이 스캔 종류는 신고 파일을 지원하지 않습니다',
      'report_too_large' => '신고 파일이 너무 큽니다 — 그림 조각을 빼거나 고른 후보를 줄여 주십시오',
      'invalid_report_image' => '그림 조각을 넣지 못했습니다 — 그림 조각을 빼고 다시 만들어 주십시오',
      'practice_profile_required' => '튜토리얼 연습 스캔은 신고할 수 없습니다',
      'session_not_found' ||
      'stale_generation' => '이 스캔 기록이 더 이상 없습니다 — 다시 스캔한 뒤 신고해 주십시오',
      'candidate_not_found' => '고른 후보를 찾지 못했습니다 — 패널을 닫고 다시 열어 주십시오',
      'unknown_method' => '이 계산 엔진은 스캔 신고를 지원하지 않습니다',
      _ => '신고 파일을 만들지 못했습니다',
    };
  }
  if (error is BackendDisconnectedException) {
    return '계산 엔진 연결이 끊겨 신고 파일을 만들지 못했습니다';
  }
  if (error is FormatException) {
    return '받은 신고 파일이 손상되었습니다 — 다시 만들어 주십시오';
  }
  return '신고 파일을 만들지 못했습니다';
}

/// X2V: 진단과 무관한 신고 오류(세션 · 후보 · 크기 · 그림 · 종류). 이 코드면 진단을 빼도 같은 결과라 다시 보내기 길을 두지
/// 않는다.
const _reportOwnErrorCodes = {
  'report_not_ready',
  'report_unsupported',
  'report_too_large',
  'invalid_report_image',
  'practice_profile_required',
  'session_not_found',
  'stale_generation',
  'candidate_not_found',
  'unknown_method',
};

/// X2V: 백엔드가 `scanner_diagnostics`를 담은 export를 거절했을 때의 문구(코드 꼴만 보인다 — 원문 글은 쓰지 않는다).
String scanReportDiagnosticsRejectedText(String code) {
  final shown = RegExp(r'^[a-z][a-z0-9_.]{0,63}$').hasMatch(code)
      ? ' ($code)'
      : '';
  final reason = code == 'invalid_payload'
      ? '계산 엔진이 진단 요약의 꼴을 받지 않았습니다'
      : '계산 엔진이 진단 요약을 받지 않았습니다';
  return '$reason$shown — 진단 없이 다시 만들 수 있습니다';
}

/// DG1: 신고의 진단 ROI 이미지 수(contracts/recognition-diagnostics-v1 "Images"). [planned]면 저장 전 예상치다 — summary는
/// 동의를 모르므로 보관 중인 이미지가 모두 `consent_off`로 오고, 고른 학생 · 마지막 시도만 넣는 백엔드 규칙과 지금 동의로
/// 센 **최대** 수다(내보낼 때 한도 · 만료로 줄 수 있다). 아니면 export 응답의 실제 값이다.
@immutable
class ScanReportDiagnosticImages {
  ScanReportDiagnosticImages({
    required this.planned,
    required this.included,
    required Map<ScannerRecognitionRoiReason, int> omitted,
    required this.attempts,
    required this.discarded,
  }) : omitted = Map.unmodifiable(omitted);

  final bool planned;
  final int included;

  /// 이미지가 빠진 ROI 수(까닭별, enum 순서).
  final Map<ScannerRecognitionRoiReason, int> omitted;

  /// 신고에 들어가는 시도 수.
  final int attempts;

  /// 최근 [scannerRecognitionMaxAttempts]번을 넘어 지운 오래된 시도 수.
  final int discarded;
}

/// 끝난 세션 하나의 신고 패널 상태.
class ScanReportController extends ChangeNotifier {
  ScanReportController({
    required this.service,
    required this.session,
    required this.files,
    this.scanner,
    this.context = const ScannerReportContext(),
  });

  final ScannerReportService service;

  /// 후보 목록(snapshot). null이면 후보를 고를 수 없다(후보 없는 세션처럼 빈 선택만).
  final ScannerService? scanner;
  final ScannerSession session;
  final ScanReportFileService files;
  final ScannerReportContext context;

  var _generation = 0;
  var _disposed = false;

  ScanReportPhase _phase = ScanReportPhase.loading;
  ScanReportPhase get phase => _phase;

  ScannerReportSummary? _summary;

  /// 세션 요약(읽기 전 · 실패면 null).
  ScannerReportSummary? get summary => _summary;

  List<ScannerCandidate> _candidates = const [];

  /// 세션의 후보(문제 있는 후보 먼저, 그 안은 받은 순서).
  List<ScannerCandidate> get candidates => _candidates;

  final Set<String> _selected = {};
  Set<String> get selected => Set.unmodifiable(_selected);

  /// "기존 칸 이미지 포함"(시안 기본 켜짐).
  bool _includeImages = true;
  bool get includeImages => _includeImages;

  String _note = '';
  String get note => _note;

  /// 남은 글자(code point 기준, schema `maxLength`).
  int get noteRemaining => scannerReportNoteMaxLength - _note.runes.length;

  /// 요약 · export · 저장 실패 문구(없으면 null).
  String? _error;
  String? get error => _error;

  /// 마지막 실패의 오류 코드(원격 오류만).
  String? _errorCode;
  String? get errorCode => _errorCode;

  /// 저장 취소 같은 조용한 안내.
  String? _notice;
  String? get notice => _notice;

  ScannerReportExport? _export;
  ScannerReportExport? get export => _export;

  String? _savedPath;
  String? get savedPath => _savedPath;

  /// X2V: 이번 export에 `scanner_diagnostics`를 넣는가(진단 없이 다시 만들기를 고르면 false).
  bool _sendDiagnostics = true;

  /// X2V: 백엔드가 진단을 담은 export를 오류 코드로 거절했다 — '진단 없이 다시 만들기'를 둔다.
  bool _diagnosticsRejected = false;
  bool get diagnosticsRejected => _diagnosticsRejected;

  /// 이번 export에 보낼 context(진단을 빼기로 했으면 6키만).
  ScannerReportContext get exportContext =>
      _sendDiagnostics ? context : context.withoutScannerDiagnostics();

  /// X2V: 창 배율 줄의 DPI — 요약 `diagnostics.dpi`(실측 48~960)가 있으면 그것, 없으면 context 값(보통 null = 모름).
  int? get measuredDpi => _summary?.diagnostics?.dpi ?? context.dpi;

  /// DG1: 진단 ROI 이미지 수 · 빠진 까닭. 저장했으면 export 응답의 실제 값, 아니면 summary · 고른 후보 · 동의로 센
  /// 예상치. 인식 진단이 없으면(옛 백엔드 · 진단을 뺀 export) null.
  ScanReportDiagnosticImages? get diagnosticImages {
    final export = _export;
    if (_phase == ScanReportPhase.saved && export != null) {
      final exported = export.summary.diagnostics?.recognitionObservations;
      if (exported == null) return null;
      return ScanReportDiagnosticImages(
        planned: false,
        included: exported.includedImages,
        omitted: exported.omittedReasons,
        attempts: exported.attempts.length,
        discarded: exported.discardedCount,
      );
    }
    final observations = _summary?.diagnostics?.recognitionObservations;
    if (observations == null) return null;
    // 백엔드 export 규칙: 고른 후보의 학생과 마지막 시도(후보가 없어도)만 넣는다.
    final students = {
      for (final candidate in _candidates)
        if (_selected.contains(candidate.id)) candidate.payload['student_id'],
    };
    final last = observations.attempts.isEmpty
        ? null
        : observations.attempts.last.visitIndex;
    final attempts = [
      for (final attempt in observations.attempts)
        if (attempt.visitIndex == last ||
            (attempt.studentId != null && students.contains(attempt.studentId)))
          attempt,
    ];
    var included = 0;
    final omitted = <ScannerRecognitionRoiReason, int>{};
    for (final attempt in attempts) {
      for (final roi in attempt.rois) {
        final reason = roi.unavailableReason;
        final retained =
            roi.cropAvailable ||
            reason == ScannerRecognitionRoiReason.consentOff;
        if (retained && _includeImages) {
          included += 1;
        } else {
          final key = retained
              ? ScannerRecognitionRoiReason.consentOff
              : reason!;
          omitted[key] = (omitted[key] ?? 0) + 1;
        }
      }
    }
    return ScanReportDiagnosticImages(
      planned: true,
      included: included,
      omitted: {
        for (final reason in ScannerRecognitionRoiReason.values)
          reason: ?omitted[reason],
      },
      attempts: attempts.length,
      discarded: observations.discardedCount,
    );
  }

  bool get busy =>
      _phase == ScanReportPhase.exporting || _phase == ScanReportPhase.saving;

  /// ZIP 저장을 못 하는 이유(null = 저장 가능). 빈 선택은 후보가 없던 세션에서만 받는다.
  String? get saveBlockedReason {
    if (_phase != ScanReportPhase.ready) return null;
    if (_candidates.isNotEmpty && _selected.isEmpty) {
      return '신고에 넣을 후보를 하나 이상 골라 주십시오';
    }
    if (_selected.length > scannerReportMaxCandidates) {
      return '후보는 한 번에 $scannerReportMaxCandidates개까지 넣을 수 있습니다';
    }
    if (!isValidScannerReportNote(_note)) {
      return '메모는 한 줄 $scannerReportNoteMaxLength자까지입니다';
    }
    return null;
  }

  bool get canSave =>
      _phase == ScanReportPhase.ready && saveBlockedReason == null;

  void _set(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  /// 요약 → 후보 목록을 읽는다. 실패하면 [ScanReportPhase.failed].
  Future<void> load() async {
    final generation = ++_generation;
    _set(() {
      _phase = ScanReportPhase.loading;
      _error = null;
      _errorCode = null;
      _notice = null;
    });
    try {
      final summary = await service.scannerReportSummary(session);
      if (_disposed || generation != _generation) return;
      final scanner = this.scanner;
      final snapshot = scanner == null
          ? null
          : await scanner.scannerSnapshot(session);
      if (_disposed || generation != _generation) return;
      final all = snapshot?.candidates ?? const <ScannerCandidate>[];
      final problems = [
        for (final candidate in all)
          if (scanReportProblemCandidate(candidate)) candidate,
      ];
      _set(() {
        _summary = summary;
        _candidates = List.unmodifiable([
          ...problems,
          for (final candidate in all)
            if (!problems.contains(candidate)) candidate,
        ]);
        _selected
          ..clear()
          ..addAll(problems.map((candidate) => candidate.id));
        _phase = ScanReportPhase.ready;
      });
    } catch (error) {
      if (_disposed || generation != _generation) return;
      _fail(error, ScanReportPhase.failed);
    }
  }

  void _fail(Object error, ScanReportPhase phase) => _set(() {
    _phase = phase;
    _error = scanReportErrorText(error);
    _errorCode = error is BackendRemoteException ? error.code : null;
  });

  void setSelected(String candidateId, bool selected) {
    if (_phase != ScanReportPhase.ready) return;
    _set(() {
      _notice = null;
      selected ? _selected.add(candidateId) : _selected.remove(candidateId);
    });
  }

  void setIncludeImages(bool value) {
    if (_phase != ScanReportPhase.ready) return;
    _set(() => _includeImages = value);
  }

  void setNote(String value) {
    if (_phase != ScanReportPhase.ready) return;
    _set(() => _note = value);
  }

  /// export → 크기 · SHA-256 확인 → 저장 대화상자. 취소면 아무것도 쓰지 않고 ready로 돌아간다.
  Future<void> save() async {
    if (!canSave) return;
    final generation = ++_generation;
    _set(() {
      _phase = ScanReportPhase.exporting;
      _error = null;
      _errorCode = null;
      _notice = null;
      _diagnosticsRejected = false;
    });
    final ScannerReportExport export;
    try {
      export = await service.exportScannerReport(
        ScannerReportRequest(
          session: session,
          candidateIds: [
            for (final candidate in _candidates)
              if (_selected.contains(candidate.id)) candidate.id,
          ],
          includeImages: _includeImages,
          note: _note,
          context: exportContext,
        ),
      );
    } catch (error) {
      if (_disposed || generation != _generation) return;
      // X2V: 진단을 담은 요청이 원격 오류로 거절되면 이유를 보이고 진단 없이 다시 보내는 길을 둔다(신고는 막지 않는다).
      if (error is BackendRemoteException &&
          !_reportOwnErrorCodes.contains(error.code) &&
          _sendDiagnostics &&
          context.scannerDiagnostics != null) {
        _set(() {
          _phase = ScanReportPhase.ready;
          _diagnosticsRejected = true;
          _errorCode = error.code;
          _error = scanReportDiagnosticsRejectedText(error.code);
        });
        return;
      }
      _fail(error, ScanReportPhase.ready);
      return;
    }
    if (_disposed || generation != _generation) return;
    _set(() {
      _export = export;
      _phase = ScanReportPhase.saving;
    });
    final String? path;
    try {
      path = await files.save(
        suggestedName: scannerReportFilename,
        bytes: export.zip,
      );
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _set(() {
        _phase = ScanReportPhase.ready;
        _error = '파일을 저장하지 못했습니다 — 다른 폴더를 골라 주십시오';
      });
      return;
    }
    if (_disposed || generation != _generation) return;
    _set(() {
      if (path == null) {
        _phase = ScanReportPhase.ready;
        _notice = '저장을 취소했습니다 — 아무것도 쓰지 않았습니다';
      } else {
        _phase = ScanReportPhase.saved;
        _savedPath = path;
      }
    });
  }

  /// X2V: 진단(`scanner_diagnostics`)을 빼고 같은 선택으로 다시 만든다.
  Future<void> saveWithoutDiagnostics() async {
    if (!_diagnosticsRejected || !canSave) return;
    _sendDiagnostics = false;
    await save();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation += 1;
    super.dispose();
  }
}
