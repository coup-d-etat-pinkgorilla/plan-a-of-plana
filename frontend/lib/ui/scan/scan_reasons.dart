// X2R 스캔이 막힌 이유 · 끝난 이유(알파-1.1 X6 실기, CF 로그 2026-10-31 13:20 · 13:40).
//
// - 인식 준비(`scanner.recognition.status`): 응답 `ready:false`면 빠진(`missing`) · 손상된(`corrupt`) 항목 수와 처음 몇 개
//   이름을, 요청이 실패하면 짧은 사유를 시작 줄 아래에 쓴다. 이름은 자료 목록의 상대 경로에서 마지막 조각(파일 이름)만 쓴다 —
//   폴더 · 경로는 화면 · 진단 기록에 남기지 않는다. 이름이 없으면 종류 · 수만 쓴다.
// - 끝난 이유: 학생 스캔이 실패 · 중지로 끝나면 terminal `error.code`(계약에 있는 유일한 끝 사유)와 마지막으로 관측한 학생
//   (`feedback` field `student_id`, 끝날 때 세션마다 기억)을 한 줄로 쓴다. terminal에는 학생이 없어(계약) "멈춘 학생"이 아니라 "마지막 학생"이다.
//   백엔드 `message`(영어 자유 글)는 경로가 섞일 수 있어 화면 · 진단 기록에 쓰지 않는다. 사유가 없으면 '이유를 받지 못했습니다'.
// - 진단 기록 한 줄: 경로 · 계정 이름 · 창 제목 · UID를 넣지 않는다(학생 id · 오류 코드 · 수만).
//
// X2V(contracts/scanner-diagnostics-v1, XB `e2a518889`):
// - 학생 terminal `termination`이 있으면 끝 줄은 그것을 쓴다 — 한국어 까닭 + 멈춘 곳(`last_student_index`번째 = 방문 순번,
//   학생 id → 표시 이름, 모르면 순번만, id가 null이면 '읽지 못한 화면에서'). x2r의 마지막 feedback 학생은 termination이 없을
//   때만 쓴다. `completed`인데 `coverage_complete: false`(조기 종료)면 '전체를 다 돌지 못하고 끝났습니다' 줄을 둔다.
// - 신고 context `scanner_diagnostics.readiness`: 마지막 인식 준비 결과의 상태 · 수 · 이름(자료 목록 파일 이름 조각만, 확실하지
//   않으면 이름은 비운다) · 허용 목록 오류 코드. 경로 · 원문 오류 글은 넣지 않는다.
import 'dart:async' show TimeoutException;

import '../../services/app_service.dart' show StudentCatalogEntry;
import '../../services/foreground_grant_service.dart';
import '../../services/planning_protocol_client.dart'
    show BackendDisconnectedException, BackendRemoteException;
import '../../services/scanner_error_codes.dart'
    show
        scanStartDisconnectedHint,
        scanStartTimeoutHint,
        scannerDisplayScaleText,
        scannerTargetElevatedText;
import '../../services/scanner_service.dart';
import '../../services/student_reconciliation_wire.dart';
import 'scan_pick_logic.dart';
import 'scan_session_controller.dart';

/// 화면 · 진단 기록에 이름을 보이는 최대 개수(종류마다).
const scanReadinessNameLimit = 3;

/// DG1: 신고 진단 ROI 이미지가 빠진 까닭(contracts/recognition-diagnostics-v1 `unavailable_reason`).
String scanRecognitionRoiReasonText(ScannerRecognitionRoiReason reason) =>
    switch (reason) {
      ScannerRecognitionRoiReason.notCaptured => '캡처하지 않음',
      ScannerRecognitionRoiReason.notSupported => '지원하지 않는 칸',
      ScannerRecognitionRoiReason.consentOff => '포함 동의 꺼짐',
      ScannerRecognitionRoiReason.limitExceeded => '크기 · 개수 한도 넘음',
      ScannerRecognitionRoiReason.unsafeRegion => '등록 영역 밖',
      ScannerRecognitionRoiReason.expired => '이미 지움(새 스캔 · 삭제 · 적용)',
    };

/// 오류 코드처럼 보이는 글자만 쓴다(그 밖은 버린다).
final _codePattern = RegExp(r'^[a-z][a-z0-9_.]{0,63}$');

/// [value]가 오류 코드 꼴이면 그대로, 아니면 null.
String? scanReasonCode(Object? value) =>
    value is String && _codePattern.hasMatch(value) ? value : null;

/// 자료 목록 항목 하나의 보이는 이름: 상대 경로의 마지막 조각. 드라이브 · 자리표시(`{account_id}`) · 빈 이름이면 null.
String? scanReadinessItemName(Object? raw) {
  if (raw is! String) return null;
  final name = raw.split(RegExp(r'[\\/]')).last.trim();
  if (name.isEmpty || name.length > 80 || RegExp(r'[:{}]').hasMatch(name)) {
    return null;
  }
  return name;
}

/// 인식 준비 응답 요약(`ready` · `missing` · `corrupt`). 이름은 [scanReadinessItemName]으로 줄인 것.
class ScanReadinessSummary {
  const ScanReadinessSummary({
    required this.ready,
    required this.missingCount,
    required this.corruptCount,
    required this.missingNames,
    required this.corruptNames,
  });

  /// 응답 꼴이 맞을 때만 만든다(컨트롤러가 이미 검사한 값).
  static ScanReadinessSummary? of(Map<String, dynamic>? readiness) {
    if (readiness == null) return null;
    final ready = readiness['ready'];
    final missing = readiness['missing'];
    final corrupt = readiness['corrupt'];
    if (ready is! bool || missing is! List || corrupt is! List) return null;
    List<String> names(List values) => [
      for (final value in values) ?scanReadinessItemName(value),
    ];
    return ScanReadinessSummary(
      ready: ready,
      missingCount: missing.length,
      corruptCount: corrupt.length,
      missingNames: names(missing),
      corruptNames: names(corrupt),
    );
  }

  final bool ready;
  final int missingCount;
  final int corruptCount;
  final List<String> missingNames;
  final List<String> corruptNames;

  /// 시작 줄 아래 한 줄(`빠진 항목 2개(a.png, b.png) · 손상된 항목 1개`).
  String get detail {
    if (missingCount == 0 && corruptCount == 0) {
      return '빠진 · 손상된 항목 목록을 받지 못했습니다.';
    }
    String part(String label, int count, List<String> names) {
      if (names.isEmpty) return '$label $count개';
      final shown = names.take(scanReadinessNameLimit).toList();
      final rest = count - shown.length;
      return '$label $count개(${shown.join(', ')}${rest > 0 ? ' 외 $rest개' : ''})';
    }

    return [
      if (missingCount > 0) part('빠진 항목', missingCount, missingNames),
      if (corruptCount > 0) part('손상된 항목', corruptCount, corruptNames),
    ].join(' · ');
  }

  /// 진단 기록 한 줄.
  String get diagnosticLine {
    String names(List<String> values) =>
        values.take(scanReadinessNameLimit).join(',');
    return 'readiness ready=$ready missing=$missingCount corrupt=$corruptCount'
        ' missing_names=[${names(missingNames)}]'
        ' corrupt_names=[${names(corruptNames)}]';
  }
}

/// 인식 준비 요청 실패의 짧은 사유(앱 문구).
String scanReadinessFailureText(Object error) {
  if (error is BackendRemoteException) {
    final code = scanReasonCode(error.code);
    return code == null ? '계산 엔진이 오류를 알렸습니다' : '계산 엔진이 오류를 알렸습니다 ($code)';
  }
  if (error is BackendDisconnectedException) return '계산 엔진 연결이 끊겼습니다';
  if (error is TimeoutException) return '응답이 시간 안에 오지 않았습니다';
  if (error is FormatException) return '응답 꼴이 맞지 않습니다';
  return '알 수 없는 오류입니다';
}

/// 진단 기록용 실패 종류(앱 문구 대신 짧은 영어 낱말 + 코드).
String scanReadinessFailureDiagnostic(Object error) => switch (error) {
  BackendRemoteException(:final code) =>
    'remote(${scanReasonCode(code) ?? 'unknown'})',
  BackendDisconnectedException() => 'disconnected',
  TimeoutException() => 'timeout',
  FormatException() => 'invalid_response',
  _ => 'unknown',
};

/// X2V: 인식 준비 요청 실패의 신고용 오류 코드(schema `scannerReadinessDiagnostic.error_code` 허용 목록 안 값만, 아니면 null).
String? scanReadinessFailureCode(Object error) => switch (error) {
  BackendRemoteException(:final code) =>
    scannerReadinessDiagnosticErrorCodes.contains(code) ? code : null,
  BackendDisconnectedException() => 'backend_disconnected',
  TimeoutException() => 'request_timeout',
  FormatException() => 'invalid_response',
  _ => null,
};

/// X2V: 신고 context `scanner_diagnostics.readiness` — 컨트롤러의 마지막 인식 준비 결과. 마지막 읽기가 실패했으면
/// request_failed(수 · ready null), 응답이 없거나 꼴이 어긋나면 unknown.
ScannerReadinessDiagnostic scanReadinessDiagnosticFor(
  ScanSessionController controller,
) => controller.readinessFailure != null
    ? ScannerReadinessDiagnostic.requestFailed(
        errorCode: controller.readinessFailureCode,
      )
    : scanReadinessDiagnosticOf(controller.readiness);

/// 인식 준비 응답([readiness])의 신고용 요약. 이름은 항목마다 파일 이름 조각이 [scanReadinessItemName]을 그대로 통과하고
/// schema 이름 꼴일 때만 보낸다(목록당 [scannerReadinessDiagnosticNameLimit]개) — 하나라도 확실하지 않으면 수만 보낸다.
ScannerReadinessDiagnostic scanReadinessDiagnosticOf(
  Map<String, dynamic>? readiness,
) {
  final ready = readiness?['ready'];
  final missing = readiness?['missing'];
  final corrupt = readiness?['corrupt'];
  if (ready is! bool || missing is! List || corrupt is! List) {
    return ScannerReadinessDiagnostic.unknown();
  }
  if (ready) {
    return missing.isEmpty && corrupt.isEmpty
        ? ScannerReadinessDiagnostic.ready()
        : ScannerReadinessDiagnostic.unknown();
  }
  final missingNames = _certainReadinessNames(missing);
  final corruptNames = _certainReadinessNames(corrupt);
  final certain = missingNames != null && corruptNames != null;
  return ScannerReadinessDiagnostic.notReady(
    missingCount: missing.length,
    corruptCount: corrupt.length,
    missingNames: certain ? missingNames : const [],
    corruptNames: certain ? corruptNames : const [],
  );
}

List<String>? _certainReadinessNames(List values) {
  final names = <String>[];
  for (final raw in values) {
    if (raw is! String) return null;
    final name = scanReadinessItemName(raw);
    if (name == null ||
        name != raw.split(RegExp(r'[\\/]')).last ||
        !isValidScannerReadinessDiagnosticName(name)) {
      return null;
    }
    names.add(name);
  }
  return names.take(scannerReadinessDiagnosticNameLimit).toList();
}

/// 시작 줄 아래 상세(X2R). 인식 준비로 막혔을 때만 있다.
String? scanStartDetail(
  ScanStartBlock block,
  ScanSessionController controller,
) => switch (block) {
  ScanStartBlock.recognition => ScanReadinessSummary.of(
    controller.readiness,
  )?.detail,
  ScanStartBlock.recognitionUnchecked =>
    '사유: ${controller.readinessFailure ?? '알 수 없는 오류입니다'}',
  _ => null,
};

/// '다시 확인'을 둘 판정인가.
bool scanStartRecheckable(ScanStartBlock block) =>
    block == ScanStartBlock.recognition ||
    block == ScanStartBlock.recognitionUnchecked;

/// 스캔 시작 거절 문구. 사용자가 고칠 길이 있는 코드는 한국어 안내, 그 밖은 오류 그대로.
String scanStartErrorText(Object error) => switch (error) {
  BackendRemoteException(code: 'target_elevated') => scannerTargetElevatedText,
  BackendRemoteException(code: 'unsupported_display_scale', :final details) =>
    scannerDisplayScaleText(_scalePercent(details)),
  _ => 'Could not start scan: $error',
};

/// ㉓(CF 12-05 · CM 18:40): 시작 거절 한 줄(스캔 탭 고르기 화면 · 홈 스캔 팝업). 엔진이 알린 코드는 끝 사유와 같은
/// 앱 문구([scanEndCodeText] — 모르는 코드는 '알 수 없는 이유 (코드)'), 그 밖은 요청 실패 사유. 엔진 `message`(영어 자유 글)는
/// 쓰지 않는다. 거절이 없으면 null([ScanSessionController.startRefusal]).
String? scanStartRefusalFor(ScanSessionController controller) {
  final error = controller.startRefusal;
  return error == null ? null : scanStartRefusalText(error);
}

/// [scanStartRefusalFor]의 문장(오류만으로 정해진다). EV 12-06 16:56 1-5: 시간 초과 · 끊김은 사유 뒤에 할 일을 붙인다
/// (인식 준비 사유 [scanReadinessFailureText]는 그대로).
String scanStartRefusalText(Object error) {
  final reason = switch (error) {
    BackendRemoteException(:final code) => switch (scanReasonCode(code)) {
      final known? => scanEndCodeText(known) ?? '알 수 없는 이유 ($known)',
      null => '알 수 없는 이유',
    },
    TimeoutException() =>
      '${scanReadinessFailureText(error)}. $scanStartTimeoutHint',
    BackendDisconnectedException() =>
      '${scanReadinessFailureText(error)}. $scanStartDisconnectedHint',
    _ => scanReadinessFailureText(error),
  };
  return '스캔을 시작하지 못했습니다 — $reason';
}

int? _scalePercent(Object? details) {
  final value = details is Map ? details['scale_percent'] : null;
  return value is int && value > 0 ? value : null;
}

/// 학생 스캔 끝 사유 코드(백엔드 스캐너 · 학생 matcher가 내는 것)의 앱 문구. 모르는 코드는 null(코드만 보인다).
String? scanEndCodeText(String code) => switch (code) {
  'identity_unconfirmed' => '학생이 누구인지 확정하지 못했습니다',
  'navigation_unconfirmed' => '다음 학생으로 넘어갔는지 확인하지 못했습니다',
  'navigation_limit' => '학생 넘기기 횟수 한도에 닿았습니다',
  'input_unavailable' => '게임 창에 클릭을 보낼 수 없습니다',
  'input_failed' => '게임 창에 입력을 보내지 못했습니다',
  'input_partial' => '입력이 일부만 전달되었습니다',
  'input_busy' => '다른 입력이 진행 중이었습니다',
  'input_focus_changed' => '스캔 중 다른 창이 앞으로 나왔습니다',
  'input_geometry_changed' => '스캔 중 게임 창 크기나 위치가 바뀌었습니다',
  'input_restore_failed' => '원래 창으로 되돌리지 못했습니다',
  'capture_failed' => '게임 창을 캡처하지 못했습니다',
  'capture_timeout' => '게임 창 캡처가 시간 안에 끝나지 않았습니다',
  'target_not_found' => '게임 창을 찾지 못했습니다',
  // R-42(XB 회신 11-26 18:04 #8): `session_input_v1` 세션은 아래 경우 재승인 없이 실패로 끝난다.
  'input_guard_unavailable' => '게임 창 입력 감시를 쓸 수 없습니다',
  'target_closed' => '게임 창이 닫혔습니다',
  'target_unsupported' => '지원하지 않는 게임 창입니다',
  'target_elevated' => scannerTargetElevatedText,
  'unsupported_display_scale' => scannerDisplayScaleText(null),
  'input_transition_unverified' => '멈춘 사이 화면이 바뀌었거나 입력 전달을 확인하지 못했습니다',
  'input_release_failed' => '마우스 단추나 키를 놓지 못했습니다',
  'region_missing' => '인식 영역 자료가 없습니다',
  'template_missing' => '인식 그림이 없습니다',
  'asset_manifest_invalid' => '인식 자료 목록이 올바르지 않습니다',
  'panel_wrong_start' => '학생 정보의 기본 탭에서 시작하지 않았습니다',
  // R-74(⑯, MMC r74-design · CM 19:25): 전체 스캔은 학생 목록(또는 로비)에서, 목록을 줄이는 것 없이 시작한다. 셋 다 첫 학생을 누르기 전에 멈춘다(로비 시작이면 목록 단추 1번 뒤). 검색은 이 사유를 내지 않는다(MMC 22:13).
  'student_list_required' => '학생 목록이나 로비에서 시작하지 않았습니다',
  'student_list_filtered' => '학생 목록에 탭이나 필터가 걸려 있습니다',
  'student_list_unread' => '학생 목록의 필터 상태를 읽지 못했습니다',
  'panel_read_failed' => '학생 정보 화면을 읽지 못했습니다',
  'panel_restore_failed' => '학생 정보 화면을 되돌리지 못했습니다',
  'form_read_failed' => '다른 옷 정보를 읽지 못했습니다',
  'form_restore_failed' => '다른 옷에서 원래 옷으로 되돌리지 못했습니다',
  'form_student_changed' => '다른 옷을 읽는 중 학생이 바뀌었습니다',
  'form_unconfirmed' => '다른 옷을 확정하지 못했습니다',
  'invalid_candidate' => '읽은 결과의 꼴이 맞지 않습니다',
  'matcher_failed' => '인식 중 내부 오류가 났습니다',
  // ㉕-d V4: 스캔 중 계산 엔진이 끊겨 화면이 세션을 끝냈다(백엔드 코드가 아니다).
  'backend_disconnected' => '계산 엔진 연결이 끊겨 끝나지 못했습니다 — 다시 스캔해 주십시오',
  _ => null,
};

/// X2V: 끝 기록 까닭([ScannerTerminationReason])의 앱 문구.
String scanTerminationReasonText(ScannerTerminationReason reason) =>
    switch (reason) {
      ScannerTerminationReason.singleComplete => '학생 한 명을 읽었습니다',
      ScannerTerminationReason.fullComplete => '전체 학생을 다 돌았습니다',
      ScannerTerminationReason.identityReviewLimit =>
        '누구인지 확정하지 못한 학생이 한도만큼 이어졌습니다',
      ScannerTerminationReason.navigationLimit => '학생 넘기기 횟수 한도에 닿았습니다',
      ScannerTerminationReason.navigationUnconfirmed =>
        '다음 학생으로 넘어갔는지 확인하지 못했습니다',
      ScannerTerminationReason.cancelled => '사용자가 중지했습니다',
      ScannerTerminationReason.failed => '스캔 중 오류로 멈췄습니다',
      ScannerTerminationReason.restoredReview => '검토 대기를 다시 열었습니다',
      ScannerTerminationReason.unknown => '이유를 받지 못했습니다',
    };

/// CP1b · SF1: 입력 전용 구간에서 하려는 동작(확인 패널 본문). 문구는 enum 이름이 아니라 백엔드가 실제로 그 값을 쓰는
/// 경우에 맞춘다(사용자 결정 3, `backend/core/cooperative_native.py`): click은 학생 넘기기 버튼 · 상세 패널 열고 닫기를
/// 가리지 않고 모두 `panel_transaction`이다.
String scanInputSectionOperationText(ScannerInputSectionOperation operation) =>
    switch (operation) {
      ScannerInputSectionOperation.keyFallback => '게임 창을 앞에 두고 키 입력을 보냅니다',
      ScannerInputSectionOperation.panelTransaction =>
        '게임 창을 클릭합니다(학생 넘기기 · 상세 패널 열고 닫기 등)',
      ScannerInputSectionOperation.scroll => '게임 창 목록을 스크롤합니다',
      ScannerInputSectionOperation.drag => '게임 창 목록을 끌어서 넘깁니다',
      ScannerInputSectionOperation.captureForeground =>
        '게임 창을 앞으로 가져와 화면을 읽습니다',
      ScannerInputSectionOperation.recovery => '스캔이 바꾼 게임 화면을 원래대로 되돌립니다',
    };

/// CP1b · SF1: 입력 전용 구간이 필요한 까닭(확인 패널 본문, 백엔드 실제 사용 기준 — `detail_required`는 모든 click의 까닭).
String scanInputSectionReasonText(
  ScannerInputSectionReason reason,
) => switch (reason) {
  ScannerInputSectionReason.backgroundUnavailable =>
    '게임 창을 뒤에 둔 채로는 할 수 없는 동작입니다',
  ScannerInputSectionReason.detailRequired => '클릭은 게임 창을 앞에 두고 보내야 합니다',
  ScannerInputSectionReason.navigationRequired => '목록을 넘기려면 게임 창을 직접 조작해야 합니다',
  ScannerInputSectionReason.recoveryRequired => '화면을 되돌리려면 게임 창을 직접 조작해야 합니다',
};

/// SF1: 일시정지 이유 줄의 동작 이름(짧게).
String scanInputSectionOperationShortText(
  ScannerInputSectionOperation operation,
) => switch (operation) {
  ScannerInputSectionOperation.keyFallback => '키 입력',
  ScannerInputSectionOperation.panelTransaction => '클릭',
  ScannerInputSectionOperation.scroll => '스크롤',
  ScannerInputSectionOperation.drag => '끌기',
  ScannerInputSectionOperation.captureForeground => '앞 창 캡처',
  ScannerInputSectionOperation.recovery => '화면 되돌리기',
};

/// SF1: 끝난 입력 전용 구간의 결과(일시정지 이유 줄).
String scanInputSectionOutcomeText(ScannerInputSectionOutcome outcome) =>
    switch (outcome) {
      ScannerInputSectionOutcome.completed => '마침',
      ScannerInputSectionOutcome.declined => '거절함',
      ScannerInputSectionOutcome.expired => '시간이 지남',
      ScannerInputSectionOutcome.interrupted => '입력이 감지되어 중단됨',
      ScannerInputSectionOutcome.cancelled => '취소됨',
      ScannerInputSectionOutcome.targetChanged => '게임 창 상태가 바뀌어 중단됨',
      ScannerInputSectionOutcome.failed => '안전 조건을 확인하지 못해 중단됨',
    };

/// SF1: 일시정지 사유 코드(wire)의 뜻. 백엔드가 그 값을 내는 경우 그대로(추측 0) — `input_detected`는 전역 마우스 · 키보드
/// 감지(`user_input_guard`)다. SF1 (a): opt-in(C안) 세션에서는 pause 요청 전에 입력 경계가 확인한 다른 창 · 가림
/// (`input_focus_changed`)과 창 크기 · 위치 변경(`input_geometry_changed`)도 일시정지 사유로 온다. 같은 문자열의 terminal
/// 끝 사유(`scanEndCodeText`)와는 별개 enum이다. 진단이 없으면 백엔드가 기존 사유를 낸다(여기서 추측하지 않는다).
String scanPauseReasonCodeText(ScannerPauseReason reason) => switch (reason) {
  ScannerPauseReason.user => '일시정지 요청',
  ScannerPauseReason.inputDetected => '마우스 · 키보드 입력 감지',
  ScannerPauseReason.targetMinimized => '게임 창 최소화',
  ScannerPauseReason.inputSectionDeclined => '입력 전용 구간 거절',
  ScannerPauseReason.inputSectionExpired => '입력 전용 구간 시간 초과',
  ScannerPauseReason.inputSectionUnavailable => '입력 전용 구간 안전 조건 확인 실패',
  ScannerPauseReason.inputFocusChanged => '다른 창이 앞으로 나옴',
  ScannerPauseReason.inputGeometryChanged => '게임 창 크기 · 위치 바뀜',
  ScannerPauseReason.gameInputDetected => '게임 창 입력 감지 · 입력 대기',
};

// ---- ⑥-c 재개 문구: 학생 스캔 · 인벤토리 스캔을 따로 둔다(CM 11-28 15:32 · 16:50 ④-2) ----
//
// R-52(학생 스캔을 게임 창 뒤에 둔 채로)가 되면 학생 쪽 문구만 바뀐다. 지금은 둘 다 1.0의 약속 문장이다(CM 15:00 ②).

/// 학생 스캔 자동 대기의 재개 문장(학생 진행 화면 각주).
///
/// R-86(CM 12-02 21:00): 언제 이어 가는지를 말한다 — 백엔드 `scanner_session_input.IDLE_SECONDS`(3초) 동안 마우스 ·
/// 키보드가 조용해야 이어 간다(README '입력이 3초간 없으면 다시 진행합니다'와 같은 약속).
const scanStudentResumeOnIdleBody = '손을 떼고 3초가 지나면 자동으로 이어 갑니다.';

/// 인벤토리(아이템 · 장비) 스캔 자동 대기의 재개 문장(아이템 진행 창 카드).
const scanInventoryResumeOnIdleBody = '손을 떼고 3초가 지나면 자동으로 이어 갑니다.';

/// R-86(CM 12-02 21:00, 사용자 20:53 '일시정지됐는데 일시정지 단추가 남는다'): 자동 대기 중 첫 단추 글자. 이미 멈춘
/// 상태에서 '일시정지'라고 쓰지 않는다 — 누르면 자동으로 이어 가지 않고 '이어서'를 누를 때까지 멈춰 둔다(사용자 일시정지).
const scanAutoResumeHoldLabel = '멈춘 채 두기';

/// 스캔 종류별 재개 문장 — 학생이면 [scanStudentResumeOnIdleBody], 그 밖(인벤토리 · 모름)은 [scanInventoryResumeOnIdleBody].
String scanResumeOnIdleBody(ScannerKind? kind) => kind == ScannerKind.student
    ? scanStudentResumeOnIdleBody
    : scanInventoryResumeOnIdleBody;

/// 자동 대기 각주 한 줄(제목 · 재개 문장 · 남는 칸) — [title]은 대기 종류별 제목, [kind]는 스캔 종류.
String scanResumeWaitText(String title, ScannerKind? kind) =>
    '$title. ${scanResumeOnIdleBody(kind)} 읽은 칸은 그대로 남습니다.';

// ---- R-42 자동 재개 대기(XB 계약안 `debug/g526/r42-wire.md`, `session_input_v1` 세션의 `game_input_detected`) ----
//
// 입력이 그치면 백엔드가 스스로 이어 가므로 '이어서'를 말하지 않는다. ⑥-c(CM 11-28 15:00 ②): 1.0의 약속에 맞춰
// '손을 떼면 스스로 이어갑니다'라고 말한다(입력이 계속되는 동안은 기다린다). 유휴 기준(500ms)은 wire 값이 아니고 재개에는 감시 가용 ·
// 같은 대상 · 화면 확인도 함께 걸리므로 시간을 약속하지 않는다(남은 시간 · 초 단위 진행도 오지 않는다).

/// 자동 재개 대기 카드 제목(아이템 진행 창).
const scanAutoResumeWaitTitle = '게임 창에 입력이 있어 잠시 멈췄습니다';

/// 자동 재개 대기 카드 본문 앞(아이템 진행 창 = 인벤토리, 뒤에 `읽은 n칸은 그대로 남습니다.`가 붙는다).
const scanAutoResumeWaitBody = scanInventoryResumeOnIdleBody;

/// 자동 재개 대기 상태 줄(진행 창 칩 · 학생 진행 화면 칩).
const scanAutoResumeWaitStatus = '잠시 멈춤 · 입력 대기';

/// 학생 진행 화면 각주 첫 줄(카드 제목 · 학생 재개 문장을 한 문장씩).
const scanAutoResumeWaitText =
    '$scanAutoResumeWaitTitle. $scanStudentResumeOnIdleBody 읽은 칸은 그대로 남습니다.';

// ---- ⑥-b 게임 창 초점 자동 대기(R-42-G6B-WIRE, `session_input_v1` 세션의 `input_focus_changed`) ----
//
// 백엔드는 다음 입력 전에 게임 창을 다시 앞으로 가져오고(상한 3회, wire에 안 나온다), 그래도 안 되면 이 사유로 멈춘다.
// 게임 창이 앞으로 돌아오면 스스로 이어 가므로(`game_focus_restored`) '이어서'를 말하지 않는다. 시간을 약속하지 않는다.
// ⑥-c: 입력이 멎으면 백엔드가 게임 창을 앞으로 가져오므로 사용자가 창을 옮길 일이 없다 — 문구는 입력 대기와 같다.

/// 초점 자동 대기 카드 제목(아이템 진행 창).
const scanFocusResumeWaitTitle = '게임 창이 뒤로 가 잠시 멈췄습니다';

/// 초점 자동 대기 카드 본문 앞(아이템 진행 창 = 인벤토리, 뒤에 `읽은 n칸은 그대로 남습니다.`가 붙는다).
const scanFocusResumeWaitBody = scanInventoryResumeOnIdleBody;

/// 초점 자동 대기 상태 줄(진행 창 칩 · 학생 진행 화면 칩 · 머리글 · 도크).
const scanFocusResumeWaitStatus = '잠시 멈춤 · 게임 창 대기';

/// 학생 진행 화면 각주 첫 줄.
const scanFocusResumeWaitText =
    '$scanFocusResumeWaitTitle. $scanStudentResumeOnIdleBody 읽은 칸은 그대로 남습니다.';

// ---- ⑥-c 게임 창 최소화 자동 대기(R-42-G6C-PAIR, `session_input_v1` 세션의 `target_minimized`) ----
//
// 백엔드가 창을 정상 배치로 되돌려 이어 간다(OS가 아직 복원하지 않았으면 기다린다 · `game_focus_restored`로 재개). 실패가
// 아니고 '이어서'도 없다. 상태 줄은 초점 대기와 같은 [scanFocusResumeWaitStatus]다. C안 · 옛 세션의 같은 사유는 그대로다.

/// 최소화 자동 대기 카드 제목(아이템 진행 창) · 학생 진행 화면 각주 제목.
const scanMinimizedResumeWaitTitle = '게임 창이 최소화되어 잠시 멈췄습니다';

/// 학생 진행 화면 각주 첫 줄.
const scanMinimizedResumeWaitText =
    '$scanMinimizedResumeWaitTitle. $scanStudentResumeOnIdleBody 읽은 칸은 그대로 남습니다.';

/// 자동 재개 대기 상태 줄 — 게임 창 대기(초점 · ⑥-c 최소화)면 [scanFocusResumeWaitStatus], 아니면 [scanAutoResumeWaitStatus].
String scanAutoResumeStatusText({required bool focus}) =>
    focus ? scanFocusResumeWaitStatus : scanAutoResumeWaitStatus;

/// SF1: 일시정지 이유 줄(`scan-pause-reason-detail`) — 아는 사실만: 받은 사유 코드와, 마지막 이어서 · 시작 뒤에 끝난(마치지
/// 못한) 입력 전용 구간의 동작 · 결과. 사유가 없으면 '사유 코드를 받지 못했습니다'.
String scanPauseDetailText(
  ScannerPauseReason? reason,
  ScannerInputSection? endedSection,
) {
  final outcome = endedSection?.outcome;
  return [
    reason == null
        ? '사유 코드를 받지 못했습니다'
        : '사유: ${scanPauseReasonCodeText(reason)}(${reason.wireName})',
    if (endedSection != null && outcome != null)
      '직전 입력 전용 구간(${scanInputSectionOperationShortText(endedSection.operation)}): '
          '${scanInputSectionOutcomeText(outcome)}(${outcome.wireName})',
  ].join(' · ');
}

/// SF1: 승인 직전 전경 권한 전달 결과(확인 패널 진단 줄 `scan-input-section-foreground-grant`). 성공이 아니어도 승인은 그대로
/// 보냈다. PID 값은 쓰지 않는다.
String scanForegroundGrantText(ForegroundGrantResult result) {
  final code = result.code;
  return switch (code) {
    ForegroundGrantCode.granted =>
      result.target == ForegroundGrantTarget.child
          ? '전경 권한 전달: 성공(스캐너 프로세스)'
          : '전경 권한 전달: 성공(계산 엔진 프로세스)',
    ForegroundGrantCode.allowFailed =>
      '전경 권한 전달: 실패(오류 ${result.lastError}) · 승인은 그대로 보냈습니다',
    ForegroundGrantCode.notForeground =>
      '전경 권한 전달 안 함: 플래너가 앞 창이 아닙니다 · 승인은 그대로 보냈습니다',
    ForegroundGrantCode.noProcess =>
      '전경 권한 전달 안 함: 계산 엔진 프로세스를 모릅니다 · 승인은 그대로 보냈습니다',
    ForegroundGrantCode.invalidPid ||
    ForegroundGrantCode.notChild ||
    ForegroundGrantCode.interpreterNotFound ||
    ForegroundGrantCode.interpreterAmbiguous ||
    ForegroundGrantCode.queryFailed =>
      '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(${code.wireName}) · 승인은 그대로 보냈습니다',
    ForegroundGrantCode.unavailable =>
      '전경 권한 전달 안 함: 권한 채널을 쓸 수 없습니다 · 승인은 그대로 보냈습니다',
    ForegroundGrantCode.timeout =>
      '전경 권한 전달 안 함: 권한 채널이 답하지 않았습니다 · 승인은 그대로 보냈습니다',
    ForegroundGrantCode.invalidResponse =>
      '전경 권한 전달 안 함: 권한 채널 응답 꼴이 맞지 않습니다 · 승인은 그대로 보냈습니다',
  };
}

/// CP1b: 받아들여지지 않은 결정의 까닭(확인 패널 상태 글).
String scanInputReceiptText(ScannerInputReceiptReason reason) =>
    switch (reason) {
      ScannerInputReceiptReason.approved => '승인했습니다',
      ScannerInputReceiptReason.declined => '거절했습니다',
      ScannerInputReceiptReason.policyNotEnabled => '이 스캔은 입력 전용 구간을 쓰지 않습니다',
      ScannerInputReceiptReason.unknownSession => '스캔 세션을 찾지 못했습니다',
      ScannerInputReceiptReason.staleGeneration => '이전 스캔의 요청이라 받지 않았습니다',
      ScannerInputReceiptReason.unknownLease => '알 수 없는 요청이라 받지 않았습니다',
      ScannerInputReceiptReason.expired => '승인 시간이 지났습니다',
      ScannerInputReceiptReason.cancelled => '스캔이 중지되었습니다',
      ScannerInputReceiptReason.ended => '이미 끝난 구간입니다',
      ScannerInputReceiptReason.decisionConflict => '이미 다른 결정을 보냈습니다',
    };

/// X2AD: 입력 실패 관측의 창 종류 문구. 관측이 없으면(null) '알 수 없는 창', 같은 프로세스(`same_process == true`)면
/// ' (게임 안의 창)'을 붙인다. 원래 class 이름 · 제목 · PID · HWND는 받지도 보이지도 않는다.
String scanInputFailureWindowText(ScannerInputFailureWindow? window) {
  final kind = switch (window?.windowClass) {
    ScannerWindowClass.unity => '게임 창',
    ScannerWindowClass.dialog => '대화상자',
    ScannerWindowClass.chromium => '브라우저 창',
    ScannerWindowClass.appFrame => '앱 창',
    ScannerWindowClass.shell => '작업 표시줄 · 바탕화면',
    ScannerWindowClass.other => '다른 프로그램 창',
    ScannerWindowClass.planner => '플래너 창',
    ScannerWindowClass.unknown || null => '알 수 없는 창',
  };
  return window?.sameProcess == true ? '$kind (게임 안의 창)' : kind;
}

/// X2AD: 입력 문제로 멈춘 스캔의 안내 한 줄(focus는 앞 창, occlusion은 대상 위치 창의 종류, geometry는 종류 없음).
String scanInputStopText(ScannerInputFailure failure) =>
    switch (failure.stage) {
      ScannerInputFailureStage.focus =>
        '다른 창이 앞으로 나와 입력을 멈췄습니다 — '
            '${scanInputFailureWindowText(failure.foreground)}',
      ScannerInputFailureStage.occlusion =>
        '다른 창이 게임을 가려 입력을 멈췄습니다 — '
            '${scanInputFailureWindowText(failure.hit)}',
      ScannerInputFailureStage.geometry => '클릭 위치가 게임 화면 밖이라 입력을 멈췄습니다',
    };

/// 학생 id(canonical ref, 옷은 `id#n`)의 표시 이름. 카탈로그에 없으면 null(순번만 쓴다).
String? scanStudentDisplayName(
  Map<String, StudentCatalogEntry> catalog,
  String id,
) => catalog[id]?.displayName ?? catalog[id.split('#').first]?.displayName;

/// X2V: 멈춘 곳(`last_student_index`번째 = 방문 순번 · 학생 이름). id가 null이면 '읽지 못한 화면에서', 한 명도 방문하지
/// 않았으면(순번 null · 처리 0) null.
String? scanStopPlaceText(
  ScannerStudentTermination termination,
  Map<String, StudentCatalogEntry> catalog,
) {
  final index = termination.lastStudentIndex;
  final id = termination.lastStudentId;
  if (id == null) {
    if (index == null) {
      return termination.processedStudents == 0 ? null : '읽지 못한 화면에서';
    }
    return '$index번째 · 읽지 못한 화면에서';
  }
  final name = scanStudentDisplayName(catalog, id);
  if (index == null) return name == null ? null : '학생 $name에서';
  return name == null ? '$index번째 학생에서' : '$index번째 학생 $name에서';
}

/// 처리한 학생 수(전체 수를 알면 'N명 중').
String scanProcessedText(ScannerStudentTermination termination) {
  final total = termination.totalStudents;
  final processed = termination.processedStudents;
  return total == null ? '$processed명 처리' : '$total명 중 $processed명 처리';
}

/// 학생 스캔이 끝난 이유 한 줄(X2R). [line]이 화면 문구다.
class ScanEndReason {
  const ScanEndReason({
    required this.outcome,
    required this.line,
    this.code,
    this.lastStudentId,
    this.termination,
    this.incomplete = false,
    this.inputStopLine,
  });

  /// `failed` · `cancelled` · (X2V 조기 종료) `completed`.
  final String outcome;
  final String line;

  /// terminal `error.code`(코드 꼴일 때만).
  final String? code;

  /// 멈춘 학생: termination이 있으면 그 `last_student_id`, 없으면 마지막으로 관측한 학생(`feedback` field `student_id`).
  final String? lastStudentId;

  /// X2V: 백엔드 끝 기록(없으면 x2r 동작).
  final ScannerStudentTermination? termination;

  /// X2V: `completed`인데 `coverage_complete: false`(전체를 다 돌지 못함).
  final bool incomplete;

  /// X2AD: 입력 문제(`input_*` 코드)로 끝났고 백엔드 입력 실패 관측이 있으면 [line] 아래 안내 한 줄. 없으면 null(줄 없음).
  final String? inputStopLine;

  /// 경고 색으로 보일 줄인가(실패 · 조기 종료).
  bool get warn => outcome == 'failed' || incomplete;
}

/// 지금 세션이 실패 · 중지로 끝났거나(X2V) 전체를 다 돌지 못하고 끝난 학생 스캔이면 그 이유. 정상 끝 · 진행 중 · 아이템 ·
/// 복원한 검토 대기면 null.
ScanEndReason? scanEndReasonFor(ScanSessionController controller) {
  final session = controller.session;
  final outcome = controller.outcome;
  if (session == null ||
      session.kind != ScannerKind.student ||
      controller.stage != ScanSessionStage.terminal ||
      controller.pendingReviewShown) {
    return null;
  }
  final termination = controller.terminationFor(session);
  final code = scanReasonCode(controller.terminalError?['code']);
  final catalog = controller.studentCatalog;
  if (outcome == 'completed') {
    // coverage true(전체) · null(한 명 · 복원 검토)은 줄이 없다(x2r 그대로).
    if (termination == null || termination.coverageComplete != false) {
      return null;
    }
    return ScanEndReason(
      outcome: 'completed',
      code: code,
      lastStudentId: termination.lastStudentId,
      termination: termination,
      incomplete: true,
      line: [
        '전체를 다 돌지 못하고 끝났습니다 — '
            '${scanTerminationReasonText(termination.reason)}',
        ?scanStopPlaceText(termination, catalog),
        scanProcessedText(termination),
      ].join(' · '),
    );
  }
  if (outcome != 'failed' && outcome != 'cancelled') return null;
  final failed = outcome == 'failed';
  final codeReason = code == null || (!failed && code == 'cancelled')
      ? null
      : '${scanEndCodeText(code) ?? '알 수 없는 이유'} ($code)';
  final headline = failed ? '학생 스캔이 실패로 끝났습니다' : '학생 스캔을 중지했습니다';
  final inputFailure = code != null && code.startsWith('input_')
      ? controller.inputFailureFor(session)
      : null;
  final inputStopLine = inputFailure == null
      ? null
      : scanInputStopText(inputFailure);
  if (termination == null) {
    final studentId = controller.lastStudentFor(session);
    final name = studentId == null
        ? null
        : catalog[studentId]?.displayName ?? studentId;
    return ScanEndReason(
      outcome: outcome!,
      code: code,
      lastStudentId: studentId,
      inputStopLine: inputStopLine,
      line: [
        headline,
        if (name != null) '마지막 학생 $name',
        ?(codeReason ?? (failed ? '이유를 받지 못했습니다' : null)),
      ].join(' · '),
    );
  }
  // X2V: 오류 코드가 있으면 그 문구, 없으면 끝 기록 까닭(실패 · 모름은 '이유를 받지 못했습니다', 중지는 덧붙이지 않는다).
  final reason =
      codeReason ??
      switch (termination.reason) {
        ScannerTerminationReason.cancelled => null,
        ScannerTerminationReason.failed ||
        ScannerTerminationReason.unknown => failed ? '이유를 받지 못했습니다' : null,
        final other => scanTerminationReasonText(other),
      };
  return ScanEndReason(
    outcome: outcome!,
    code: code,
    lastStudentId: termination.lastStudentId,
    termination: termination,
    inputStopLine: inputStopLine,
    line: [
      headline,
      ?scanStopPlaceText(termination, catalog),
      ?reason,
    ].join(' · '),
  );
}

/// SEV2: 지금 세션이 실패 · 중지로 끝난 아이템 스캔이면 그 이유(고르기 화면 끝 사유 줄, 학생 줄과 같은 꼴). 완료 · 진행 중 ·
/// 학생 · 전술 로비 · 복원한 검토 대기면 null. [scanEndReasonFor](학생 · 아이템 보드 띠)와는 따로 둔다.
/// 줄: 머리말 · 종류 이름(알 때만, 종류 칩과 같은 말) · 코드 사유(학생과 같은 [scanEndCodeText] 규칙, 실패인데 코드가 없으면
/// '이유를 받지 못했습니다'). 입력 문제(`input_*`)로 끝났고 백엔드 입력 실패 관측이 있으면 안내 한 줄을 더한다.
ScanEndReason? scanItemEndReasonFor(ScanSessionController controller) {
  final session = controller.session;
  final outcome = controller.outcome;
  if (session == null ||
      session.kind != ScannerKind.inventory ||
      controller.stage != ScanSessionStage.terminal ||
      controller.pendingReviewShown ||
      (outcome != 'failed' && outcome != 'cancelled')) {
    return null;
  }
  final failed = outcome == 'failed';
  final code = scanReasonCode(controller.terminalError?['code']);
  final codeReason = code == null || (!failed && code == 'cancelled')
      ? null
      : '${scanEndCodeText(code) ?? '알 수 없는 이유'} ($code)';
  final queue = controller.itemQueue;
  final queueIndex = queue?.indexOf(session);
  final profile =
      controller.recentDetail(session)?.inventoryScanProfile ??
      (queueIndex == null ? null : queue!.kinds[queueIndex].profile);
  final inputFailure = code != null && code.startsWith('input_')
      ? controller.inputFailureFor(session)
      : null;
  return ScanEndReason(
    outcome: outcome!,
    code: code,
    inputStopLine: inputFailure == null
        ? null
        : scanInputStopText(inputFailure),
    line: [
      failed ? '아이템 스캔이 실패로 끝났습니다' : '아이템 스캔을 중지했습니다',
      if (profile != null) scanInventoryProfileLabel(profile),
      ?(codeReason ?? (failed ? '이유를 받지 못했습니다' : null)),
    ].join(' · '),
  );
}

/// 끝난 세션의 진단 기록 한 줄(학생 · 아이템 모두). 백엔드 message는 넣지 않는다. X2V: 끝 기록이 있으면 까닭 · 방문 순번 ·
/// 처리 수 · 전체 수 · coverage · 멈춘 학생 ref를 더한다(ref는 canonical — 닉네임 · 경로 아님).
String scanEndDiagnosticLine({
  required ScannerSession session,
  required String? outcome,
  required Map<String, dynamic>? terminalError,
  required String? lastStudentId,
  required int? progressCurrent,
  required String? messageKey,
  ScannerStudentTermination? termination,
}) {
  final mode = session.kind == ScannerKind.student
      ? ' mode=${session.studentScanMode.name}'
      : '';
  final end = termination == null
      ? ''
      : ' reason=${termination.reason.wireName}'
            ' index=${termination.lastStudentIndex ?? '-'}'
            ' processed=${termination.processedStudents}'
            ' total=${termination.totalStudents ?? '-'}'
            ' coverage=${termination.coverageComplete ?? '-'}'
            ' end_student=${termination.lastStudentId ?? '-'}';
  return 'end kind=${session.kind.name}$mode outcome=${outcome ?? 'unknown'}'
      ' code=${scanReasonCode(terminalError?['code']) ?? '-'}'
      ' last_student=${scanReasonStudentId(lastStudentId) ?? '-'}'
      ' progress=${progressCurrent ?? '-'}'
      ' message_key=${scanReasonCode(messageKey) ?? '-'}$end';
}

/// 학생 id 꼴(소문자 · 숫자 · 밑줄)만 진단 기록에 쓴다.
String? scanReasonStudentId(String? value) =>
    value != null && RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(value)
    ? value
    : null;

// --- S6F 학생 reconciliation(XB wire v1, CF 대조 2026-11-04 09:40) -------------------------------------------

/// S6F review reason 한 줄(버튼 없이 이유만). 후보 값이 정확히 0 · 1이면 reason과 상관없이
/// [scanReconciliationUnownedOrOneText]를 쓴다([scanReconciliationReviewText]).
String scanReconciliationReasonText(
  StudentReconciliationReason reason,
) => switch (reason) {
  StudentReconciliationReason.missingDirect =>
    '직접 판독 없음 — 직접 입력 또는 해당 학생 화면 스캔',
  StudentReconciliationReason.lowConfidence => '판독 신뢰도 낮음 — 화면 숫자를 확인해 직접 입력',
  StudentReconciliationReason.multipleUnknowns =>
    '모르는 값 둘 이상 — 한 칸을 직접 입력한 뒤 재검증',
  StudentReconciliationReason.ambiguous => '가능한 값 여럿 — 직접 입력 또는 해당 학생 화면 스캔',
  StudentReconciliationReason.saturatedInterval =>
    '50 이상 — 직접 입력 또는 해당 학생 화면 스캔',
  StudentReconciliationReason.directConflict =>
    '직접 판독끼리 값이 다름 — 화면 숫자를 확인해 직접 입력',
  StudentReconciliationReason.equationConflict =>
    '직접 판독과 계산이 맞지 않음 — 화면 숫자를 확인해 직접 입력',
  StudentReconciliationReason.noExactSolution => '정확히 맞는 값 없음 — 다른 칸의 오독을 확인',
  StudentReconciliationReason.incompleteInputs => '계산 입력 부족 — 빠진 값을 입력한 뒤 재검증',
  StudentReconciliationReason.incompleteOutputs => '화면 능력치를 다 읽지 못함 — 다시 스캔',
  StudentReconciliationReason.structuralAmbiguity => '계산으로 구분할 수 없는 칸 — 직접 입력',
};

/// 후보 값 [0, 1]: '보유하지 않음'과 인연 랭크 1을 계산으로 구분할 수 없다.
const scanReconciliationUnownedOrOneText = '보유하지 않음 / 1 구분 불가';

/// review 한 줄: 후보 값이 정확히 [0, 1]이면 [scanReconciliationUnownedOrOneText], 아니면 reason 문구.
String scanReconciliationReviewText(StudentReconciliationReview review) {
  final values = review.candidateValues;
  if (values.length == 2 && values.contains(0) && values.contains(1)) {
    return scanReconciliationUnownedOrOneText;
  }
  return scanReconciliationReasonText(review.reason);
}

/// receipt method(근거 팝오버).
String scanReconciliationMethodText(StudentReconciliationMethod method) =>
    switch (method) {
      StudentReconciliationMethod.directCrossScan => '다른 화면 직접 판독',
      StudentReconciliationMethod.exactInverse => '계산 역산(유일해)',
      StudentReconciliationMethod.constraintReview => '제약 대조 검토',
    };

/// 상세 status 한 줄. not_applicable은 그리지 않는다(null).
String? scanReconciliationStatusText(StudentReconciliation reconciliation) {
  final proposals = reconciliation.proposals.length;
  final reviews = reconciliation.reviews.length;
  return switch (reconciliation.status) {
    StudentReconciliationStatus.notApplicable => null,
    StudentReconciliationStatus.verified => '보정 대조 일치 — 바꿀 제안이 없습니다',
    StudentReconciliationStatus.proposed =>
      '보정 제안 $proposals건 — 적용하면 그 값으로 재검증합니다(등급 B)',
    StudentReconciliationStatus.reviewRequired =>
      proposals > 0
          ? '보정 검토 필요 $reviews건 · 제안 $proposals건'
          : '보정 검토 필요 $reviews건 — 직접 입력 또는 해당 학생 화면 스캔',
  };
}

/// 목록 행 status 짧은 글. not_applicable은 그리지 않는다(null).
String? scanReconciliationRowText(StudentReconciliation reconciliation) =>
    switch (reconciliation.status) {
      StudentReconciliationStatus.notApplicable => null,
      StudentReconciliationStatus.verified => '보정 일치',
      StudentReconciliationStatus.proposed =>
        '보정 제안 ${reconciliation.proposals.length}건',
      StudentReconciliationStatus.reviewRequired =>
        '보정 검토 ${reconciliation.reviews.length}건',
    };

/// 적용 evidence 한 줄 뒤 글(서버 등급 그대로 — applied = B 승인 전, approved = A).
String scanReconciliationAppliedText(StudentReconciliationApplied applied) =>
    switch (applied.stage) {
      StudentReconciliationStage.applied =>
        '적용함 · 등급 ${applied.grade.wireName} — 확정은 아래 적용에서 따로 승인합니다',
      StudentReconciliationStage.approved =>
        '승인함 · 등급 ${applied.grade.wireName}',
    };

/// 적용 버튼이 없는 제안의 까닭(툴팁).
const scanReconciliationNotApplicableText =
    '이 제안은 계산만으로 정확한 값을 정할 수 없어 적용할 수 없습니다 — 직접 입력하세요';

/// 편집 중에는 적용하지 않는다(편집을 마치거나 취소한 뒤).
const scanReconciliationEditingText = '고치기를 마치거나 취소한 뒤 적용하세요';

/// 낡은 제안 버튼 요청이 `candidate_revision_conflict`로 거절됐다(형제 후보 답이 바뀌어 서버가 다시 계산).
const scanReconciliationRevisionConflictText =
    '다른 복장 답이 바뀌어 제안을 다시 계산했습니다 — 새 제안을 확인하세요';

/// review 응답 뒤 같은 세션 학생 후보를 다시 읽지 못했다(화면은 이전 값 그대로).
String scanReconciliationRereadFailedText(Object error) =>
    '형제 후보를 다시 읽지 못했습니다 — 화면은 이전 값 그대로입니다 (${scanReconciliationErrorCode(error)})';

/// 오류 코드(백엔드 · Mock). 모르면 '연결 오류'.
String scanReconciliationErrorCode(Object error) => switch (error) {
  BackendRemoteException(:final code) => code,
  StateError(:final message) => message,
  TimeoutException() => 'timeout',
  BackendDisconnectedException() => 'disconnected',
  _ => '연결 오류',
};
