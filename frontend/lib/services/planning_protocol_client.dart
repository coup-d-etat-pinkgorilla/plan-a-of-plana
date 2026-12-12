import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_service.dart';
import 'theory_shortages.dart';
import 'asset_preparation_service.dart';
import 'backend_process.dart';
import 'diagnostics_service.dart';
import 'plana_assets_service.dart';
import 'repository_service.dart';
import 'scanner_error_codes.dart';
import 'scanner_service.dart';
import 'scenario_service.dart';
import 'tactical_service.dart';
import 'tactical_v2_service.dart';

/// ㉕-d V1(UA 12-09 B2): 거절한 이벤트의 모양 — 메서드 · 이벤트 종류 · (후보면) 후보 payload 키 이름만 적는다. 값 · 문구 ·
/// id는 남기지 않는다(닫힌 이름 꼴이 아니면 `?`). 진단 기록 한 줄에 쓴다.
String rejectedEventShape(Map<String, dynamic> message) {
  String name(Object? value) =>
      value is String && _shapeNamePattern.hasMatch(value) ? value : '?';
  final parts = [name(message['method'])];
  final payload = message['payload'];
  if (payload is Map) {
    parts.add(name(payload['event_kind']));
    final candidate = payload['candidate'];
    final inner = candidate is Map ? candidate['payload'] : null;
    if (inner is Map) {
      final keys = [for (final key in inner.keys) name(key)]..sort();
      parts.add('payload keys ${keys.join(',')}');
    }
  }
  return parts.join(' ');
}

final _shapeNamePattern = RegExp(r'^[a-z][a-z0-9_.]{0,47}$');

class BackendProtocolException implements Exception {
  BackendProtocolException(this.message);

  final String message;

  @override
  String toString() => 'BackendProtocolException: $message';
}

class BackendRemoteException implements Exception {
  BackendRemoteException({
    required this.code,
    required this.message,
    this.details,
    this.retryable = false,
  });

  final String code;
  final String message;
  final Map<String, dynamic>? details;
  final bool retryable;

  @override
  String toString() => 'BackendRemoteException($code): $message';
}

class BackendDisconnectedException implements Exception {
  BackendDisconnectedException(this.message);

  final String message;

  @override
  String toString() => 'BackendDisconnectedException: $message';
}

/// R-103: 받아들이지 못한 오류 응답의 꼴. 코드는 `[A-Za-z0-9_.:-]` 64자 이하일 때만 그대로, 아니면 종류만 적는다.
/// 오류 객체의 키 이름과, payload에 `error` 말고 다른 키가 있으면 그 이름을(식별자 꼴만, 8개까지) 덧붙인다. 값은 적지 않는다.
@visibleForTesting
String invalidErrorResponseShape(Object? error, Map<String, dynamic> payload) {
  final safeCode = RegExp(r'^[A-Za-z0-9_.:\-]{1,64}$');
  final String code;
  if (error is! Map) {
    code = 'error=${error == null ? 'null' : error.runtimeType}';
  } else if (!error.containsKey('code')) {
    code = 'code missing';
  } else if (error['code'] is! String) {
    code = 'code=<${error['code'] == null ? 'null' : error['code'].runtimeType}>';
  } else if (safeCode.hasMatch(error['code'] as String)) {
    code = 'code=${error['code']}';
  } else {
    code = 'code=<unsafe string>';
  }
  final name = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
  String names(Iterable<Object?> keys) {
    final sorted = [for (final key in keys) '$key']..sort();
    return [
      for (final key in sorted.take(8)) name.hasMatch(key) ? key : '?',
      if (sorted.length > 8) '…',
    ].join(', ');
  }

  final parts = [code];
  if (error is Map) parts.add('error keys=[${names(error.keys)}]');
  final extra = payload.keys.where((key) => key != 'error');
  if (extra.isNotEmpty) parts.add('extra keys=[${names(extra)}]');
  return parts.join('; ');
}

class PlanningProtocolClient {
  PlanningProtocolClient(
    this._startProcess, {
    this.defaultTimeout = const Duration(seconds: 10),
    this.stopGracePeriod = const Duration(milliseconds: 750),
    this.waitForStartupProbe = false,
    this.startupProbeTimeout = const Duration(seconds: 30),
    this.startupMigrationPollInterval = const Duration(milliseconds: 500),
    BackendLaunchInfo launchInfo = const BackendLaunchInfo.unresolved(),
  }) : diagnostics = ValueNotifier(
         BackendDiagnostics(
           protocolVersion: 1,
           connection: BackendConnection.disconnected,
           processGeneration: 0,
           launch: launchInfo.redacted(),
           lifecycle: const [],
           stderr: const [],
         ),
       ) {
    connection.addListener(_syncDiagnosticsConnection);
  }

  final BackendProcessStarter _startProcess;
  final Duration defaultTimeout;
  final Duration stopGracePeriod;
  final bool waitForStartupProbe;
  final Duration startupProbeTimeout;

  /// X3BD: 시작 probe가 `user_data_migrating`을 받은 뒤 새 요청으로 다시 묻기까지의 간격(계약 "about 500ms").
  final Duration startupMigrationPollInterval;
  final ValueNotifier<BackendDiagnostics> diagnostics;
  final ValueNotifier<BackendConnection> connection = ValueNotifier(
    BackendConnection.disconnected,
  );
  final StreamController<BackendProtocolException> _protocolErrors =
      StreamController<BackendProtocolException>.broadcast();
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _assetPreparationEvents =
      StreamController<Map<String, dynamic>>.broadcast();
  final Map<String, _PendingRequest> _pending = {};

  /// CP1b: 이 프로세스에서 `input_policy`를 실어 시작한 scanner 세션 id. 이 세션만 입력 전용 구간 event · 새 pause reason ·
  /// `input_failure` version 2 · answer receipt를 받는다(그 밖 세션은 지금처럼 protocol 오류). echo 확인 · 취소는
  /// [ScannerProtocolClient]가 한다.
  final Set<String> _cooperativeScannerSessions = {};

  /// SF1R: 이 프로세스에서 `resume_effect_version`을 실어 시작한 scanner 세션 id. 이 세션의 일시정지 자리에는 `resume_effect`가
  /// 꼭 있고, 그 밖 세션에는 있으면 protocol 오류다. echo 확인 · 취소는 [ScannerProtocolClient]가 한다.
  final Set<String> _resumeEffectScannerSessions = {};

  /// R-42: 이 프로세스에서 `input_policy = session_input_v1`을 실어 시작한 scanner 세션 id. 이 세션만 게임 창 입력 대기 사유
  /// (`game_input_detected`)와 자동 재개 사유(`resumed.reason = game_input_idle`)를 받는다. C안 전용 값은 받지 않는다.
  final Set<String> _sessionInputScannerSessions = {};

  /// R-89: 이 프로세스에서 `inventory_events_version`을 실어 시작한 아이템 세션 id. 이 세션만 `input_finished` · `slot_read`
  /// event를 받는다(그 밖 세션은 protocol 오류). echo 확인 · 취소는 [ScannerProtocolClient]가 한다.
  final Set<String> _inventoryEventsScannerSessions = {};

  /// SU1: 받은 전역 시작 오류(`user_data_migration_failed`). 잡혀 있으면 [start](재연결)가 새 프로세스를 띄우지 않는다.
  /// SU2: 명시적 [restart]만 비우고 새 프로세스로 다시 시도한다(새 프로세스도 실패하면 다시 잡힌다).
  final ValueNotifier<UserDataMigrationFailure?> startupFailure = ValueNotifier(
    null,
  );

  /// X4E: 받은 전역 시작 정리 실패(`practice_cleanup_failed`, practice 아닌 요청). [startupFailure]와 같은 규칙 — [start]
  /// (재연결)는 막고 명시적 [restart]만 비운다. practice 메서드의 같은 오류는 잡지 않는다(튜토리얼 화면의 다시 시도).
  final ValueNotifier<PracticeCleanupFailure?> practiceCleanupFailure =
      ValueNotifier(null);

  /// X3BD: 시작 probe가 받은 마지막 이관 진행(`user_data_migrating`). 정상 응답 · 실제 실패 · 연결 끊김 · 정지에서 비운다.
  final ValueNotifier<UserDataMigrationProgress?> migrationProgress =
      ValueNotifier(null);

  BackendProcessHandle? _process;
  Future<void>? _starting;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  var _nextRequestId = 0;
  var _generation = 0;
  bool _stopping = false;
  bool _disposed = false;
  Timer? _migrationPollTimer;
  Completer<void>? _migrationPollWake;

  /// B-3①(R-32, XB 확정 2026-11-25) `scanner.review.quantity_crop` 오류: 계약 6종 + 모든 scanner 요청의 공통 3종(세션 없음 ·
  /// 요청 꼴 · 옛 백엔드 — scanner_service.dart `scannerQuantityCropCommonErrorCodes`). 그 밖의 코드는 계약 위반이다.
  static const _quantityCropErrorCodes = {
    'quantity_crop_unavailable',
    'candidate_not_found',
    'candidate_revision_conflict',
    'stale_generation',
    'slot_not_found',
    'quantity_crop_too_large',
    'session_not_found',
    'invalid_payload',
    'unknown_method',
  };

  static const _methodErrorCodes = <String, Set<String>>{
    'planning.student.get': {'invalid_payload', 'metadata_lookup_failed'},
    'planning.student.catalog': {'invalid_payload', 'metadata_lookup_failed'},
    'planning.student.calculate': {'invalid_payload', 'calculation_failed'},
    'planning.plan.validate': {'invalid_payload'},
    'planning.plan.calculate': {'invalid_payload', 'calculation_failed'},
    'planning.document.calculate': {'invalid_payload', 'calculation_failed'},
    'planning.scenario.compare': {'invalid_payload', 'calculation_failed'},
    'planning.inventory.catalog': {
      'invalid_payload',
      'inventory_catalog_failed',
    },
    'planning.theory.shortages': {
      'invalid_payload',
      'shortage_calculation_failed',
    },
    'planning.plan.shortages': {
      'invalid_payload',
      'shortage_calculation_failed',
    },
    // FB-3: 획득처 조회 오류 집합(protocol-error-v1 `inventoryAcquisition`). unknown_method는 받지 않는다.
    'planning.inventory.acquisition.get': {
      'invalid_payload',
      'resource_not_found',
      'resource_acquisition_failed',
    },
    'repository': {
      'invalid_payload',
      'profile_not_found',
      'profile_name_conflict',
      'revision_conflict',
      'idempotency_conflict',
      'legacy_goals_conflict',
      'plan_lossy_write',
      'repository_busy',
      'corrupt_data',
      'migration_required',
      'migration_not_supported',
      'migration_source_invalid',
      'scenario_not_found',
      'persistence_failed',
      'import_source_unreadable',
      'import_source_invalid',
      'import_source_corrupt',
      'import_source_changed',
      'import_review_required',
      'import_batch_conflict',
      // X4D(contracts/tutorial-practice-v1 · repository-protocol-v1): 임시 계정 범위 위반 · 활성 임시 계정.
      'practice_profile_required',
      'practice_session_active',
      'unknown_method',
    },
    // F2(contracts/asset-preparation-v1 `$defs.error`): assets.prepare.* 오류 7개.
    'assets.prepare': assetPrepareErrorWireCodes,
    // X2Z(contracts/plana-assets-v1): plana.assets.status 오류 2개 + 옛 백엔드 미지원.
    planaAssetsStatusMethod: planaAssetsErrorWireCodes,
    'tactical': {
      'invalid_payload',
      'profile_not_found',
      'revision_conflict',
      'idempotency_conflict',
      'repository_busy',
      'record_not_found',
      'candidate_not_found',
      'match_not_found',
      'opponent_not_found',
      'identity_ambiguous',
      'link_review_required',
      'link_conflict',
      'review_required',
      'corrupt_data',
      'migration_required',
      'persistence_failed',
      // FB-6(backend 2026-10-14 08:36): v2 기록·족보 쓰기·v7-v1 이관·v1 read-only typed 오류.
      'import_review_required',
      'import_source_changed',
      'legacy_already_migrated',
      'legacy_migration_required',
      'lineage_conflict',
      'migration_conflict',
      'opponent_alias_required',
      'tactical_v1_read_only',
      // FB-7(XB `810a15f2`, dart-handoff-final.md): 엑셀·CSV 해석 맥락 변경 · 원본 읽기 실패(details.reason).
      'import_interpretation_changed',
      'import_source_unreadable',
      'unknown_method',
    },
    'scanner': {
      'invalid_payload',
      'target_not_found',
      'target_provider_failed',
      'scanner_busy',
      'scanner_unavailable',
      'session_not_found',
      'stale_generation',
      'candidate_not_found',
      'candidate_revision_conflict',
      'profile_not_found',
      'revision_conflict',
      'idempotency_conflict',
      'repository_busy',
      'corrupt_data',
      'migration_required',
      'persistence_failed',
      'session_not_committable',
      'review_required',
      'invalid_candidate',
      'capture_failed',
      'capture_timeout',
      // R-28(XB 2차 초안 — 계약 자리 확정 대기): 스캔 시작 전 창 크기 판정. details `{width, height}`.
      'recognition_resolution_not_prepared',
      'unsupported_window_aspect_ratio',
      'target_closed',
      'target_minimized',
      'matcher_failed',
      'template_missing',
      'region_missing',
      'asset_manifest_invalid',
      'asset_version_mismatch',
      'unresolved_slot_not_found',
      'invalid_identity',
      'identity_conflict',
      'assignment_unavailable',
      'sample_storage_failed',
      // F2(contracts/asset-preparation-v1): 준비 · 폴더 변경이 실행 권한을 가진 동안의 스캔 시작 거절.
      'asset_prepare_busy',
      // X4D(contracts/tutorial-practice-v1): 가상 대상 · 임시 계정 범위 위반, 활성 임시 계정.
      'practice_profile_required',
      'practice_session_active',
      // X5U(contracts/scan-report-v1 "New errors"): scanner.report.* 오류 4종.
      'report_not_ready',
      'report_unsupported',
      'report_too_large',
      'invalid_report_image',
      // X2S(contracts/student-scan-review-v1): 검토 대기 저장 한도 · 복원 세션의 다른 계정 · 저장 경로 없음.
      'review_queue_full',
      'profile_mismatch',
      'persistence_deferred',
      'unknown_method',
      // R-99: 백엔드가 낼 수 있는 나머지 스캐너 코드(`test/r99_scanner_error_codes_test.dart`가 백엔드 소스와 견준다).
      ...scannerBackendErrorCodes,
    },
  };

  /// R-99: 목록 밖 코드를 일반 오류로 받을 때 코드 이름의 꼴(계약 코드는 모두 snake_case다).
  static final _unlistedErrorCodePattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

  /// R-99: [method]의 오류 응답에서 아는 코드. 목록 밖 코드도 꼴이 맞으면 끊지 않는다([_validRemoteError]).
  static Set<String> knownErrorCodes(String method) =>
      practiceMethods.contains(method)
      ? {...practiceErrorWireCodes, 'unknown_method'}
      : method.startsWith('repository.')
      ? _methodErrorCodes['repository']!
      : method == 'scanner.review.quantity_crop'
      ? _quantityCropErrorCodes
      : method.startsWith('scanner.')
      ? _methodErrorCodes['scanner']!
      : method.startsWith('tactical.')
      ? _methodErrorCodes['tactical']!
      : method.startsWith('assets.prepare.')
      ? _methodErrorCodes['assets.prepare']!
      : (_methodErrorCodes[method] ?? const {'unknown_method'});

  Stream<BackendProtocolException> get protocolErrors => _protocolErrors.stream;
  Stream<Map<String, dynamic>> get events => _events.stream;

  /// F2 `assets.prepare.event` 봉투(엄격 검사 뒤). 스캐너 이벤트([events])와 섞지 않는다.
  Stream<Map<String, dynamic>> get assetPreparationEvents =>
      _assetPreparationEvents.stream;

  Future<void> start() async {
    if (_disposed) {
      throw StateError('PlanningProtocolClient is disposed');
    }
    final blocked = startupFailure.value;
    if (blocked != null) {
      // restart_required: 재연결로는 이관을 다시 시도하지 않는다(SU2: [restart] · 앱 재시작만).
      throw BackendRemoteException(
        code: userDataMigrationFailedCode,
        message: blocked.message,
        details: blocked.toWireDetails(),
      );
    }
    final practiceBlocked = practiceCleanupFailure.value;
    if (practiceBlocked != null) {
      // X4E: 시작 정리 실패도 재연결로는 다시 시도하지 않는다([restart] · 앱 재시작만).
      throw BackendRemoteException(
        code: practiceCleanupFailedCode,
        message: practiceBlocked.message,
        retryable: true,
      );
    }
    if (_process != null) {
      return;
    }
    final activeStart = _starting;
    if (activeStart != null) {
      return activeStart;
    }
    final operation = _startNewProcess();
    _starting = operation;
    try {
      await operation;
    } finally {
      if (identical(_starting, operation)) {
        _starting = null;
      }
    }
  }

  Future<void> _startNewProcess() async {
    connection.value = BackendConnection.connecting;
    final generation = ++_generation;
    _cooperativeScannerSessions.clear();
    _resumeEffectScannerSessions.clear();
    _sessionInputScannerSessions.clear();
    _inventoryEventsScannerSessions.clear();
    _recordLifecycle('start requested', generation: generation);
    try {
      final process = await _startProcess();
      if (_disposed || _stopping || generation != _generation) {
        await process.closeInput();
        process.terminate();
        return;
      }
      _process = process;
      _stdoutSubscription = process.stdoutLines.listen(
        (line) => _handleLine(line, generation),
        onError: (Object error, StackTrace stackTrace) {
          _disconnect('Backend stdout failed: $error', generation);
        },
        cancelOnError: true,
      );
      _stderrSubscription = process.stderrLines.listen((line) {
        final safe = redactDiagnosticText(line);
        _appendDiagnostic(stderr: safe);
        debugPrint('[backend] $safe');
      });
      unawaited(
        process.exitCode.then(
          (code) => _handleExit(code, generation),
          onError: (Object error, StackTrace stackTrace) {
            _disconnect('Backend exit status failed: $error', generation);
          },
        ),
      );
      if (waitForStartupProbe) {
        _recordLifecycle('startup probe requested', generation: generation);
        await _runStartupProbe(generation);
        _recordLifecycle('startup probe completed', generation: generation);
      }
      // X3BD: 진행을 먼저 비운다 — 연결됨을 듣는 화면이 이관 중으로 보지 않게.
      if (migrationProgress.value != null) {
        _recordLifecycle(
          'user data migration finished',
          generation: generation,
        );
        migrationProgress.value = null;
      }
      connection.value = BackendConnection.connected;
      _recordLifecycle('process connected', generation: generation);
    } catch (error) {
      final process = _process;
      _process = null;
      _failPending(BackendDisconnectedException('Backend start failed'));
      _wakeMigrationPoll();
      migrationProgress.value = null;
      await _cancelSubscriptions();
      process?.terminate();
      connection.value = BackendConnection.disconnected;
      _recordLifecycle(
        'start failed: ${redactDiagnosticText('$error')}',
        generation: generation,
      );
      rethrow;
    }
  }

  /// X3BD: 시작 probe(`repository.profile.list`). `user_data_migrating`이면 [startupMigrationPollInterval] 뒤 **새 요청**으로
  /// 다시 묻고 정상 응답까지 같은 프로세스를 유지한다 — 이관 전체 시간으로는 끊지 않는다. 각 요청의 무응답 제한
  /// ([startupProbeTimeout]) · 프로세스 종료 · 실제 실패(`user_data_migration_failed` 등)는 그대로 실패다. 일반 요청([send])은
  /// 다시 보내지 않는다.
  Future<void> _runStartupProbe(int generation) async {
    while (true) {
      final UserDataMigrationProgress? progress;
      try {
        await _send(
          'repository.profile.list',
          const {},
          timeout: startupProbeTimeout,
          allowConnecting: true,
        );
        return;
      } on BackendRemoteException catch (error) {
        progress = error.code == userDataMigratingCode
            ? UserDataMigrationProgress.fromWireError({
                'code': error.code,
                'message': error.message,
                'retryable': error.retryable,
                'details': error.details,
              })
            : null;
        if (progress == null) rethrow;
      }
      _requireStartupCurrent(generation);
      if (migrationProgress.value?.phase != progress.phase) {
        _recordLifecycle(
          'user data migration in progress: ${progress.phase.wire}',
          generation: generation,
        );
      }
      migrationProgress.value = progress;
      final wake = Completer<void>();
      _migrationPollWake = wake;
      _migrationPollTimer = Timer(
        startupMigrationPollInterval,
        _wakeMigrationPoll,
      );
      await wake.future;
      _requireStartupCurrent(generation);
    }
  }

  /// 재요청 대기 중 정지 · 연결 끊김 · 폐기가 있었으면 시작을 끝낸다(늦은 응답은 세대로 버린다).
  void _requireStartupCurrent(int generation) {
    if (_disposed ||
        _stopping ||
        generation != _generation ||
        _process == null) {
      throw BackendDisconnectedException(
        'Backend stopped during user data migration',
      );
    }
  }

  /// 재요청 대기를 끝낸다(간격이 지남 · 정지 · 연결 끊김). 깨어난 쪽이 세대를 다시 확인한다.
  void _wakeMigrationPoll() {
    _migrationPollTimer?.cancel();
    _migrationPollTimer = null;
    final wake = _migrationPollWake;
    _migrationPollWake = null;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  Future<Map<String, dynamic>> send(
    String method,
    Map<String, dynamic> payload, {
    Duration? timeout,
  }) => _send(method, payload, timeout: timeout);

  Future<Map<String, dynamic>> _send(
    String method,
    Map<String, dynamic> payload, {
    Duration? timeout,
    bool allowConnecting = false,
  }) async {
    if (_disposed) {
      throw StateError('PlanningProtocolClient is disposed');
    }
    final process = _process;
    final connectionReady =
        connection.value == BackendConnection.connected ||
        (allowConnecting && connection.value == BackendConnection.connecting);
    if (process == null || !connectionReady) {
      throw BackendDisconnectedException('Backend process is not connected');
    }
    final id = '$_generation-${++_nextRequestId}';
    final completer = Completer<Map<String, dynamic>>();
    final timer = Timer(timeout ?? defaultTimeout, () {
      final pending = _pending.remove(id);
      // F1R2: 화면은 시간 초과 원문 대신 한국어 안내를 보이므로 원문은 진단 기록에 남긴다.
      if (pending != null) {
        _recordLifecycle(
          'request timed out: $method after '
          '${(timeout ?? defaultTimeout).inMilliseconds}ms',
        );
      }
      pending?.completer.completeError(
        TimeoutException(
          'Backend request timed out: $method',
          timeout ?? defaultTimeout,
        ),
      );
    });
    _pending[id] = _PendingRequest(
      method,
      completer,
      timer,
      scannerSessionId:
          method.startsWith('scanner.') && payload['session_id'] is String
          ? payload['session_id'] as String
          : null,
      scannerInputPolicy: method == 'scanner.session.start'
          ? payload['input_policy']
          : null,
      scannerResumeEffectVersion: method == 'scanner.session.start'
          ? payload['resume_effect_version']
          : null,
      scannerInventoryEventsVersion: method == 'scanner.session.start'
          ? payload['inventory_events_version']
          : null,
    );
    try {
      process.writeLine(
        jsonEncode({
          'protocol': 1,
          'id': id,
          'type': 'request',
          'method': method,
          'payload': payload,
        }),
      );
    } catch (error) {
      process.terminate();
      _disconnect('Backend stdin failed: $error', _generation);
    }
    return completer.future;
  }

  Future<void> restart() async {
    _recordLifecycle('restart requested');
    await stop();
    // SU2(XB 2026-10-24 12:40): 원인을 해결한 뒤의 명시적 재시작은 새 프로세스로 이관을 다시 시도한다.
    if (!_disposed && startupFailure.value != null) {
      _recordLifecycle('user data migration retry requested');
      startupFailure.value = null;
    }
    // X4E: 같은 길로 시작 정리를 다시 시도한다(새 프로세스의 시작 복구가 다시 돈다).
    if (!_disposed && practiceCleanupFailure.value != null) {
      _recordLifecycle('tutorial cleanup retry requested');
      practiceCleanupFailure.value = null;
    }
    await start();
  }

  Future<void> stop() async {
    _recordLifecycle('stop requested');
    _stopping = true;
    _generation += 1;
    _wakeMigrationPoll();
    final activeStart = _starting;
    if (activeStart != null) {
      try {
        await activeStart;
      } catch (_) {
        // start() already restored the disconnected state.
      }
    }
    final process = _process;
    if (process == null) {
      _failPending(BackendDisconnectedException('Backend process stopped'));
      await _cancelSubscriptions();
      connection.value = BackendConnection.disconnected;
      _stopping = false;
      return;
    }
    _process = null;
    _failPending(BackendDisconnectedException('Backend process stopped'));
    try {
      await process.closeInput();
      final exited = await Future.any<bool>([
        process.exitCode.then((_) => true, onError: (_) => true),
        Future<bool>.delayed(stopGracePeriod, () => false),
      ]);
      if (!exited) {
        process.terminate();
        final terminated = await Future.any<bool>([
          process.exitCode.then((_) => true, onError: (_) => true),
          Future<bool>.delayed(stopGracePeriod, () => false),
        ]);
        if (!terminated) {
          process.terminate(ProcessSignal.sigkill);
        }
      }
    } finally {
      await _cancelSubscriptions();
      _stopping = false;
      connection.value = BackendConnection.disconnected;
    }
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await stop();
    connection.removeListener(_syncDiagnosticsConnection);
    connection.dispose();
    startupFailure.dispose();
    practiceCleanupFailure.dispose();
    migrationProgress.dispose();
    diagnostics.dispose();
    await _protocolErrors.close();
    await _events.close();
    await _assetPreparationEvents.close();
  }

  void _handleLine(String line, int generation) {
    if (generation != _generation || _stopping) {
      return;
    }
    Object decoded;
    try {
      decoded = jsonDecode(line);
    } catch (_) {
      _fatalProtocolError('Malformed JSON response from backend', generation);
      return;
    }
    if (decoded is! Map<String, dynamic>) {
      _fatalProtocolError('Invalid protocol response envelope', generation);
      return;
    }
    if (decoded['type'] == 'event') {
      if (decoded['method'] == assetPrepareEventMethod) {
        if (!isValidAssetPrepareEventEnvelope(decoded)) {
          _fatalProtocolError('Invalid protocol event envelope', generation);
          return;
        }
        if (!_assetPreparationEvents.isClosed) {
          _assetPreparationEvents.add(Map<String, dynamic>.from(decoded));
        }
        return;
      }
      if (!_validEventEnvelope(decoded)) {
        // ㉕-d V1: 어느 이벤트를 거절했는지 진단에 남긴다(닫힌 이름 · 키 이름만).
        _recordLifecycle(
          'rejected event: ${rejectedEventShape(decoded)}',
          generation: generation,
        );
        _fatalProtocolError('Invalid protocol event envelope', generation);
        return;
      }
      if (!_events.isClosed) _events.add(Map<String, dynamic>.from(decoded));
      return;
    }
    if (!_validEnvelope(decoded)) {
      _fatalProtocolError('Invalid protocol response envelope', generation);
      return;
    }
    final id = decoded['id'] as String;
    final pending = _pending[id];
    if (pending == null) {
      _emitProtocolError('Unknown or duplicate response id: $id');
      return;
    }
    if (decoded['method'] != pending.method) {
      _fatalProtocolError(
        'Response method mismatch for $id: ${decoded['method']}',
        generation,
      );
      return;
    }
    _pending.remove(id);
    pending.timer.cancel();
    final payload = Map<String, dynamic>.from(decoded['payload'] as Map);
    final error = payload['error'];
    if (error != null) {
      final validated = _validRemoteError(error, pending.method);
      if (validated == null || payload.length != 1) {
        // R-103: 메서드와 코드(꼴이 안전할 때만 — 아니면 그 종류)를 남긴다. 값 · 메시지 · details는 남기지 않는다.
        final message =
            'Invalid error response for ${pending.method} $id '
            '(${invalidErrorResponseShape(error, payload)})';
        pending.completer.completeError(BackendProtocolException(message));
        _fatalProtocolError(message, generation);
        return;
      }
      final wireError = validated.error;
      if (!validated.known) {
        // R-99: 목록 밖 코드로 백엔드를 끊지 않는다 — 일반 오류로 넘기고 메서드 · 코드를 진단에 남긴다.
        _recordLifecycle(
          'unlisted error code: ${pending.method} ${wireError['code']}',
          generation: generation,
        );
      }
      final blocked = wireError['code'] == userDataMigrationFailedCode
          ? UserDataMigrationFailure.fromWireError(wireError)
          : null;
      if (blocked != null && startupFailure.value == null) {
        _recordLifecycle('user data migration failed: ${blocked.reason.wire}');
        startupFailure.value = blocked;
      }
      final cleanup =
          wireError['code'] == practiceCleanupFailedCode &&
              !practiceMethods.contains(pending.method)
          ? PracticeCleanupFailure.fromWireError(wireError)
          : null;
      if (cleanup != null && practiceCleanupFailure.value == null) {
        _recordLifecycle('tutorial cleanup failed');
        practiceCleanupFailure.value = cleanup;
      }
      pending.completer.completeError(
        BackendRemoteException(
          code: wireError['code'] as String,
          message: wireError['message'] as String,
          details: wireError['details'] is Map
              ? Map<String, dynamic>.from(wireError['details'] as Map)
              : null,
          retryable: wireError['retryable'] == true,
        ),
      );
      return;
    }
    if (!_validSuccessPayload(pending.method, payload, pending)) {
      pending.completer.completeError(
        BackendProtocolException(
          'Invalid success response for ${pending.method} $id '
          '(keys: ${payload.keys.toList()..sort()})',
        ),
      );
      _fatalProtocolError('Invalid success response for $id', generation);
      return;
    }
    // CP1b: `input_policy`를 실어 시작한 세션은 이 다음 event부터 구간 event를 받는다(echo가 없어도 — 취소 전 event 대비).
    if (pending.method == 'scanner.session.start' &&
        pending.scannerInputPolicy == scannerCooperativeInputPolicy) {
      _cooperativeScannerSessions.add(payload['session_id'] as String);
    }
    // R-42: `session_input_v1`을 실어 시작한 세션도 같은 방식이다(echo 확인 · 취소는 [ScannerProtocolClient]).
    if (pending.method == 'scanner.session.start' &&
        pending.scannerInputPolicy == scannerSessionInputPolicy) {
      _sessionInputScannerSessions.add(payload['session_id'] as String);
    }
    if (pending.method == 'scanner.session.start' &&
        pending.scannerResumeEffectVersion == scannerResumeEffectVersion) {
      _resumeEffectScannerSessions.add(payload['session_id'] as String);
    }
    if (pending.method == 'scanner.session.start' &&
        pending.scannerInventoryEventsVersion ==
            scannerInventoryEventsVersion) {
      _inventoryEventsScannerSessions.add(payload['session_id'] as String);
    }
    pending.completer.complete(payload);
  }

  bool _validSuccessPayload(
    String method,
    Map<String, dynamic> payload, [
    _PendingRequest? pending,
  ]) {
    return switch (method) {
      'planning.student.get' =>
        payload.keys.toSet().length == 1 &&
            payload.containsKey('student') &&
            (payload['student'] == null || payload['student'] is Map),
      'planning.student.catalog' => _validStudentCatalog(payload),
      'planning.student.calculate' => _validStudentCalculation(payload),
      'planning.plan.validate' =>
        payload.keys.toSet().length == 2 &&
            payload['valid'] == true &&
            payload['plan'] is Map,
      'planning.plan.calculate' =>
        payload.keys.toSet().length == 1 && payload['totals'] is Map,
      'planning.document.calculate' =>
        payload.keys.toSet().length == 1 && payload['projection'] is Map,
      'planning.scenario.compare' => _validScenarioComparison(payload),
      _ when method.startsWith('repository.scenario.') =>
        isValidScenarioSuccessPayload(method, payload),
      'planning.inventory.catalog' => _validInventoryCatalog(payload),
      'planning.theory.shortages' => _validInventoryShortages(
        payload,
        theory: true,
      ),
      'planning.plan.shortages' => _validInventoryShortages(payload),
      'planning.inventory.acquisition.get' => _validResourceAcquisition(
        payload,
      ),
      _ when method.startsWith('repository.') =>
        isValidRepositorySuccessPayload(method, payload),
      _ when method.startsWith('scanner.') => _validScannerSuccessPayload(
        method,
        payload,
        cooperative: _cooperativeScannerSessions.contains(
          pending?.scannerSessionId,
        ),
        resumeEffect: _resumeEffectScannerSessions.contains(
          pending?.scannerSessionId,
        ),
        sessionInput: _sessionInputScannerSessions.contains(
          pending?.scannerSessionId,
        ),
        startedResumeEffect:
            pending?.scannerResumeEffectVersion == scannerResumeEffectVersion,
        inventoryEvents: _inventoryEventsScannerSessions.contains(
          pending?.scannerSessionId,
        ),
        startedInventoryEvents:
            pending?.scannerInventoryEventsVersion ==
            scannerInventoryEventsVersion,
      ),
      _ when method.startsWith('assets.prepare.') =>
        isValidAssetPrepareSuccessPayload(method, payload),
      planaAssetsStatusMethod => isValidPlanaAssetsStatusPayload(payload),
      _ when method.startsWith('tactical.') => _validTacticalSuccessPayload(
        method,
        payload,
      ),
      _ => false,
    };
  }

  bool _validStudentCalculation(Map<String, dynamic> payload) {
    try {
      StudentCalculationResult.fromWire(payload);
      return true;
    } on Object {
      return false;
    }
  }

  bool _validScenarioComparison(Map<String, dynamic> payload) {
    try {
      PlanningScenarioComparisonResult.fromWire(payload);
      return true;
    } on Object {
      return false;
    }
  }

  bool _validStudentCatalog(Map<String, dynamic> payload) {
    if (payload.keys.toSet().length != 2 ||
        payload['sort'] != 'display_name_then_id' ||
        payload['students'] is! List) {
      return false;
    }
    try {
      for (final item in payload['students'] as List) {
        StudentCatalogEntry.fromWire(Map<String, dynamic>.from(item as Map));
      }
      return true;
    } on Object {
      return false;
    }
  }

  bool _validInventoryCatalog(Map<String, dynamic> payload) {
    try {
      InventoryCatalogResult.fromWire(payload);
      return true;
    } on Object {
      return false;
    }
  }

  bool _validResourceAcquisition(Map<String, dynamic> payload) {
    try {
      ResourceAcquisitionResult.fromWire(payload);
      return true;
    } on Object {
      return false;
    }
  }

  bool _validInventoryShortages(
    Map<String, dynamic> payload, {
    bool theory = false,
  }) {
    try {
      if (theory) {
        TheoryShortages.fromWire(payload);
      } else {
        InventoryShortageResult.fromWire(payload);
      }
      return true;
    } on Object {
      return false;
    }
  }

  bool _validTacticalSuccessPayload(
    String method,
    Map<String, dynamic> payload,
  ) {
    try {
      if (method.startsWith('tactical.v2.')) {
        final message = {
          'protocol': 1,
          'id': 'validation',
          'type': 'response',
          'method': method,
          'payload': payload,
        };
        return isValidTacticalV2ProtocolMessage(message);
      }
      if (method == 'tactical.state.get') {
        TacticalState.fromWire(payload);
        return true;
      }
      return payload.keys.length == 1 &&
          payload['revision'] is int &&
          (payload['revision'] as int) > 0;
    } on Object {
      return false;
    }
  }

  /// 꼴이 맞는 오류 응답과 그 코드가 [knownErrorCodes]에 있는지. 꼴이 틀리면 null(치명 오류).
  ({Map<String, dynamic> error, bool known})? _validRemoteError(
    Object value,
    String method,
  ) {
    if (value is! Map) {
      return null;
    }
    final error = Map<String, dynamic>.from(value);
    const requiredKeys = {'code', 'message'};
    const allowedKeys = {'code', 'message', 'details', 'retryable'};
    final code = error['code'];
    // SU1: 전역 시작 오류는 method별 허용 목록보다 먼저, 모든 method에서 받는다(키 · details 정확히).
    if (code == userDataMigrationFailedCode) {
      return UserDataMigrationFailure.fromWireError(error) == null
          ? null
          : (error: error, known: true);
    }
    // X3BD: 전역 이관 진행도 같은 자리(code · message · retryable:true · details 7키 정확히 — startup_migration.dart).
    if (code == userDataMigratingCode) {
      return UserDataMigrationProgress.fromWireError(error) == null
          ? null
          : (error: error, known: true);
    }
    // X4D: 전역 임시 계정 정리 실패도 같은 자리(contracts/startup-practice-v1 — code · message · retryable:true 정확히).
    if (code == practiceCleanupFailedCode) {
      return isPracticeCleanupFailedError(error)
          ? (error: error, known: true)
          : null;
    }
    // practice 메서드는 계약 오류 9개 + 옛 백엔드의 unknown_method(미지원으로 해독).
    if (!error.keys.toSet().containsAll(requiredKeys) ||
        !allowedKeys.containsAll(error.keys) ||
        code is! String ||
        error['message'] is! String ||
        (error['message'] as String).isEmpty ||
        (error.containsKey('details') && error['details'] is! Map) ||
        (error.containsKey('retryable') && error['retryable'] is! bool)) {
      return null;
    }
    if (knownErrorCodes(method).contains(code)) {
      return (error: error, known: true);
    }
    // R-99: 목록 밖 코드는 이름 꼴만 맞으면 일반 오류다(전역 시작 코드는 위에서 정확히 검사했다).
    return _unlistedErrorCodePattern.hasMatch(code)
        ? (error: error, known: false)
        : null;
  }

  bool _validEnvelope(Map<String, dynamic> message) {
    const keys = {'protocol', 'id', 'type', 'method', 'payload'};
    return message.keys.toSet().containsAll(keys) &&
        keys.containsAll(message.keys) &&
        message['protocol'] == 1 &&
        message['type'] == 'response' &&
        message['id'] is String &&
        (message['id'] as String).isNotEmpty &&
        message['method'] is String &&
        (message['method'] as String).isNotEmpty &&
        message['payload'] is Map;
  }

  bool _validEventEnvelope(Map<String, dynamic> message) {
    const keys = {'protocol', 'type', 'method', 'payload'};
    final payload = message['payload'];
    if (!message.keys.toSet().containsAll(keys) ||
        !keys.containsAll(message.keys) ||
        message['protocol'] != 1 ||
        message['type'] != 'event' ||
        message['method'] != 'scanner.session.event' ||
        payload is! Map) {
      return false;
    }
    final value = Map<String, dynamic>.from(payload);
    // CP1b: opt-in 세션(시작 요청에 `input_policy`)만 새 event · pause reason · input_failure version 2를 받는다.
    final cooperative = _cooperativeScannerSessions.contains(
      value['session_id'],
    );
    const baseKeys = {
      'session_id',
      'generation',
      'sequence',
      'scan_kind',
      'event_kind',
    };
    final baseValid =
        value['session_id'] is String &&
        (value['session_id'] as String).isNotEmpty &&
        value['generation'] is int &&
        (value['generation'] as int) > 0 &&
        value['sequence'] is int &&
        (value['sequence'] as int) > 0 &&
        (value['scan_kind'] == 'student' ||
            value['scan_kind'] == 'inventory' ||
            value['scan_kind'] == 'tactical_lobby') &&
        const {
          'phase',
          'progress',
          'feedback',
          'candidate',
          'diagnostic',
          'terminal',
          'paused',
          'resumed',
          'input_section_required',
          'input_section_active',
          'input_section_ended',
          'input_finished',
          'slot_read',
        }.contains(value['event_kind']);
    if (!baseValid) return false;
    // SF1R: `resume_effect`는 paused에만(opt-in 세션은 꼭 있다).
    if (value['event_kind'] != 'paused' && value.containsKey('resume_effect')) {
      return false;
    }
    final resumeEffect = _resumeEffectScannerSessions.contains(
      value['session_id'],
    );
    // R-42: `session_input_v1` 세션만 게임 창 입력 대기 · 자동 재개 사유를 받는다.
    final sessionInput = _sessionInputScannerSessions.contains(
      value['session_id'],
    );
    // R-89: 신청한 아이템 세션만 결과 이벤트 둘을 받는다.
    final inventoryEvents = _inventoryEventsScannerSessions.contains(
      value['session_id'],
    );
    return switch (value['event_kind']) {
      'input_finished' =>
        inventoryEvents &&
            value['scan_kind'] == 'inventory' &&
            value.length == baseKeys.length + 1 &&
            ScannerInventoryInputFinished.isValidWire(value['input_finished']),
      'slot_read' =>
        inventoryEvents &&
            value['scan_kind'] == 'inventory' &&
            value.length == baseKeys.length + 1 &&
            ScannerInventorySlotRead.isValidWire(value['slot']),
      'phase' =>
        value.keys.toSet().difference({...baseKeys, 'phase'}).isEmpty &&
            value['phase'] is String &&
            (value['phase'] as String).isNotEmpty,
      // ㉘ (MMC 12-11 19:11): N1 — 학생 전체 스캔의 미식별 방문은 `scanner.student.full.collected` 진행에
      // `student_id: null` · `outcome: 'unidentified'` 두 열쇠를 더한다(화면에는 쓰지 않는다).
      'progress' =>
        (value.keys.toSet().difference({
                  ...baseKeys,
                  'current',
                  'total',
                  'message_key',
                }).isEmpty ||
            (value.keys.toSet().difference({
                  ...baseKeys,
                  'current',
                  'total',
                  'message_key',
                  'student_id',
                  'outcome',
                }).isEmpty &&
                value.containsKey('student_id') &&
                value['student_id'] == null &&
                value['outcome'] == 'unidentified' &&
                value['scan_kind'] == 'student' &&
                value['message_key'] == 'scanner.student.full.collected')) &&
            value['current'] is int &&
            ((value['total'] is int && (value['total'] as int) >= 0) ||
                value['total'] == null) &&
            value['message_key'] is String &&
            (value['message_key'] as String).isNotEmpty,
      'feedback' =>
        value.keys.toSet().difference({
              ...baseKeys,
              'student_id',
              'field',
              'values',
            }).isEmpty &&
            value['student_id'] is String &&
            (value['student_id'] as String).isNotEmpty &&
            value['field'] is String &&
            (value['field'] as String).isNotEmpty &&
            value['values'] is Map,
      'candidate' =>
        value.keys.toSet().difference({...baseKeys, 'candidate'}).isEmpty &&
            _validScannerCandidate(value['candidate']),
      'diagnostic' =>
        value.keys.toSet().difference({
              ...baseKeys,
              'code',
              'message',
            }).isEmpty &&
            value['code'] is String &&
            (value['code'] as String).isNotEmpty &&
            value['message'] is String,
      'terminal' =>
        value.keys.toSet().difference({
              ...baseKeys,
              'outcome',
              'error',
              'termination',
              'input_failure',
            }).isEmpty &&
            const {
              'completed',
              'cancelled',
              'failed',
            }.contains(value['outcome']) &&
            (!value.containsKey('error') ||
                _validScannerTerminalError(value['error'])) &&
            // X2V: 학생 terminal만, schema `studentTermination` 그대로.
            (!value.containsKey('termination') ||
                (value['scan_kind'] == 'student' &&
                    isValidScannerTerminationWire(value['termination']))) &&
            // X2AD: failed · cancelled terminal만(학생 · 인벤토리), schema `inputFailure` 그대로.
            (!value.containsKey('input_failure') ||
                (value['outcome'] != 'completed' &&
                    _validScannerInputFailure(
                      value['input_failure'],
                      cooperative: cooperative || sessionInput,
                    ))),
      // FB-10a: 기본 키 + `reason` 정확히. paused는 사유 셋 중 하나(CP1b · SF1 (a) opt-in 세션은 여덟), resumed는 null.
      // SF1R: opt-in 세션은 `resume_effect`도 정확히(그 밖 세션은 키 개수에서 거절).
      'paused' =>
        value.length == baseKeys.length + (resumeEffect ? 2 : 1) &&
            value.containsKey('reason') &&
            _validScannerPauseReason(
              value['reason'],
              cooperative: cooperative,
              sessionInput: sessionInput,
            ) &&
            (!resumeEffect ||
                _validScannerResumeEffect(
                  value['resume_effect'],
                  sessionInput: sessionInput,
                )),
      // R-42: 이어서는 사유 null, `session_input_v1` 세션의 자동 재개는 `game_input_idle` · `game_focus_restored`(⑥-b).
      'resumed' =>
        value.length == baseKeys.length + 1 &&
            value.containsKey('reason') &&
            (value['reason'] == null ||
                (sessionInput &&
                    const {
                      'game_input_idle',
                      'game_focus_restored',
                    }.contains(value['reason']))),
      // CP1b(C안 wire v1 §3): 기본 키 + `input_section` 하나, state가 종류와 짝(opt-in 세션만).
      'input_section_required' ||
      'input_section_active' ||
      'input_section_ended' =>
        cooperative &&
            value.length == baseKeys.length + 1 &&
            ScannerInputSection.isValidWire(value['input_section']) &&
            (value['input_section'] as Map)['state'] ==
                switch (value['event_kind']) {
                  'input_section_required' => 'requested',
                  'input_section_active' => 'active',
                  _ => 'ended',
                },
      _ => false,
    };
  }

  /// FB-10a 사유 셋, CP1b opt-in 세션이면 입력 전용 구간 사유 셋과 SF1 (a) 입력 경계 사유 둘을 더한다.
  /// (terminal `error.code`의 `input_focus_changed` · `input_geometry_changed`와는 별개 enum.)
  /// R-42(XB 회신 11-26 18:04 #7): `session_input_v1` 세션의 pause 사유는 `user` · `game_input_detected` · `target_minimized`
  /// 셋뿐이다. `input_detected` · 구간 사유는 쓰지 않고, 기하 실패는 terminal error다.
  /// ⑥-b(XB 후보 11-27 16:38): 게임 창이 뒤로 가면 `input_focus_changed`로 자동 대기한다(넷째 사유).
  bool _validScannerPauseReason(
    Object? reason, {
    required bool cooperative,
    bool sessionInput = false,
  }) => sessionInput
      ? const {
          'user',
          'game_input_detected',
          'input_focus_changed',
          'target_minimized',
        }.contains(reason)
      : const {'user', 'input_detected', 'target_minimized'}.contains(reason) ||
            (cooperative &&
                const {
                  'input_section_declined',
                  'input_section_expired',
                  'input_section_unavailable',
                  'input_focus_changed',
                  'input_geometry_changed',
                }.contains(reason));

  /// X2AD `inputFailure` 꼴. CP1b: version 2(planner)는 opt-in 세션만(R-42 #11: `session_input_v1` 세션 포함).
  bool _validScannerInputFailure(Object? value, {required bool cooperative}) {
    final failure = ScannerInputFailure.tryParse(value);
    return failure != null && (failure.version == 1 || cooperative);
  }

  bool _validScannerTerminalError(Object? value) {
    if (value is! Map) return false;
    return value.keys.toSet().difference(const {'code', 'message'}).isEmpty &&
        value.length == 2 &&
        value['code'] is String &&
        (value['code'] as String).isNotEmpty &&
        value['message'] is String;
  }

  /// SF1R: `resume_effect` 닫힌 4값(null 없음). R-42(XB 회신 #3): `session_input_v1` 세션은 재승인 상태를 만들지 않으므로
  /// `reapprove`를 받지 않는다.
  bool _validScannerResumeEffect(Object? value, {bool sessionInput = false}) =>
      (sessionInput
              ? const {'continue', 'terminal', 'unknown'}
              : const {'continue', 'reapprove', 'terminal', 'unknown'})
          .contains(value);

  /// SF1R: control · snapshot 최상위 `resume_effect`. opt-in 세션의 pause_requested · paused에만 꼭 있고, pause_requested는
  /// `unknown`만.
  bool _validScannerResumeEffectField(
    Map<String, dynamic> value, {
    required bool resumeEffect,
    bool sessionInput = false,
  }) {
    final state = value['control_state'];
    final pausing = state == 'pause_requested' || state == 'paused';
    if (!value.containsKey('resume_effect')) return !(resumeEffect && pausing);
    if (!resumeEffect || !pausing) return false;
    return state == 'pause_requested'
        ? value['resume_effect'] == 'unknown'
        : _validScannerResumeEffect(
            value['resume_effect'],
            sessionInput: sessionInput,
          );
  }

  /// SF1R: snapshot의 버전 echo · `resume_effect` · events 안 paused. opt-in 세션인데 echo가 없으면 여기서 막지 않는다 —
  /// [ScannerProtocolClient]가 협상 실패로 취소한다(값이 함께 오면 틀린 꼴이라 막는다).
  bool _validScannerSnapshotResumeEffect(
    Map<String, dynamic> payload, {
    required bool resumeEffect,
    bool sessionInput = false,
  }) {
    final events = [
      for (final item in payload['events'] as List)
        if (item is Map) item['payload'] is Map ? item['payload'] as Map : item,
    ];
    final hasVersion = payload.containsKey('resume_effect_version');
    if (!resumeEffect || !hasVersion) {
      return !hasVersion &&
          !payload.containsKey('resume_effect') &&
          !events.any((event) => event.containsKey('resume_effect'));
    }
    final version = payload['resume_effect_version'];
    return version is int &&
        version == scannerResumeEffectVersion &&
        _validScannerResumeEffectField(
          payload,
          resumeEffect: true,
          sessionInput: sessionInput,
        ) &&
        events.every(
          (event) => event['event_kind'] == 'paused'
              ? _validScannerResumeEffect(
                  event['resume_effect'],
                  sessionInput: sessionInput,
                )
              : !event.containsKey('resume_effect'),
        );
  }

  /// FB-10a `sessionControl`(pause·resume 응답): 네 키 정확히, 끝난 세션은 accepted=false. SF1R: opt-in 세션은 `resume_effect`
  /// 키를 더한다.
  bool _validScannerSessionControl(
    Map<String, dynamic> payload, {
    required bool cooperative,
    required bool resumeEffect,
    bool sessionInput = false,
  }) =>
      payload.length == (payload.containsKey('resume_effect') ? 5 : 4) &&
      payload.containsKey('accepted') &&
      payload['accepted'] is bool &&
      _validScannerControlFields(
        payload,
        cooperative: cooperative,
        sessionInput: sessionInput,
      ) &&
      _validScannerResumeEffectField(
        payload,
        resumeEffect: resumeEffect,
        sessionInput: sessionInput,
      ) &&
      !(payload['control_state'] == 'terminal' && payload['accepted'] == true);

  /// FB-10a control_state·reason·terminal의 짝(schema `allOf`). 세 키가 모두 있어야 한다. running·terminal이면
  /// reason이 null이고 그 밖에는 사유 셋 중 하나, terminal 값은 terminal 상태에서만 있다.
  bool _validScannerControlFields(
    Map<String, dynamic> value, {
    bool cooperative = false,
    bool sessionInput = false,
  }) {
    if (!value.containsKey('control_state') ||
        !value.containsKey('reason') ||
        !value.containsKey('terminal')) {
      return false;
    }
    final state = value['control_state'];
    final reason = value['reason'];
    final terminal = value['terminal'];
    if (!const {
      'running',
      'pause_requested',
      'paused',
      'terminal',
    }.contains(state)) {
      return false;
    }
    final reasonValid = state == 'running' || state == 'terminal'
        ? reason == null
        : _validScannerPauseReason(
            reason,
            cooperative: cooperative,
            sessionInput: sessionInput,
          );
    final terminalValid = state == 'terminal'
        ? const {'completed', 'cancelled', 'failed'}.contains(terminal)
        : terminal == null;
    return reasonValid && terminalValid;
  }

  /// FB-4 optional target metadata. 키가 없거나 null이면 "모름"으로 통과하고, 값이 있으면
  /// `client_width`·`client_height`는 양의 정수, `game`은 `blue_archive`만 받는다.
  /// 그 밖의 추가 키는 지금처럼 허용한다(schema `additionalProperties: true`).
  bool _validScannerTargetMetadata(Map<dynamic, dynamic> item) {
    bool optionalPositiveInt(String key) {
      final value = item[key];
      return value == null || (value is int && value > 0);
    }

    final game = item['game'];
    final dpi = item['dpi'];
    return optionalPositiveInt('client_width') &&
        optionalPositiveInt('client_height') &&
        (game == null || game == 'blue_archive') &&
        // X2V: 측정 DPI는 48~960 정수 또는 null(scanner-diagnostics-v1).
        (dpi == null || scannerMeasuredDpi(dpi) != null);
  }

  bool _validScannerSuccessPayload(
    String method,
    Map<String, dynamic> payload, {
    bool cooperative = false,
    bool resumeEffect = false,
    bool sessionInput = false,
    bool startedResumeEffect = false,
    bool inventoryEvents = false,
    bool startedInventoryEvents = false,
  }) {
    return switch (method) {
      'scanner.target.list' =>
        payload.keys.toSet().containsAll({'targets'}) &&
            payload['targets'] is List &&
            (payload['targets'] as List).every(
              (item) =>
                  item is Map &&
                  item['target_id'] is String &&
                  item['title'] is String &&
                  const {
                    'ready',
                    'minimized',
                    'closed',
                    'unsupported',
                  }.contains(item['status']) &&
                  _validScannerTargetMetadata(item),
            ),
      'scanner.recognition.status' =>
        payload['ready'] is bool &&
            payload['manifest_version'] is int &&
            payload['missing'] is List,
      'scanner.session.start' =>
        payload['session_id'] is String &&
            payload['generation'] is int &&
            const {
              'student',
              'inventory',
              'tactical_lobby',
            }.contains(payload['scan_kind']) &&
            // SF1R: 보낸 세션만 echo, 값은 1(echo가 없으면 협상 실패 — 취소는 세션 쪽).
            (!payload.containsKey('resume_effect_version') ||
                (startedResumeEffect &&
                    payload['resume_effect_version'] is int &&
                    payload['resume_effect_version'] ==
                        scannerResumeEffectVersion)) &&
            // R-89: 보낸 아이템 세션만 echo, 값은 1.
            (!payload.containsKey('inventory_events_version') ||
                (startedInventoryEvents &&
                    payload['scan_kind'] == 'inventory' &&
                    payload['inventory_events_version'] ==
                        scannerInventoryEventsVersion)),
      'scanner.session.cancel' => payload['accepted'] is bool,
      'scanner.session.pause' ||
      'scanner.session.resume' => _validScannerSessionControl(
        payload,
        cooperative: cooperative,
        resumeEffect: resumeEffect,
        sessionInput: sessionInput,
      ),
      'scanner.session.snapshot' =>
        payload['session_id'] is String &&
            payload['generation'] is int &&
            payload['events'] is List &&
            payload['candidates'] is List &&
            // R-89: 신청한 아이템 세션 snapshot만 버전 echo(값 1).
            (!payload.containsKey('inventory_events_version') ||
                (inventoryEvents &&
                    payload['inventory_events_version'] ==
                        scannerInventoryEventsVersion)) &&
            _validScannerControlFields(
              payload,
              cooperative: cooperative,
              sessionInput: sessionInput,
            ) &&
            _validScannerSnapshotResumeEffect(
              payload,
              resumeEffect: resumeEffect,
              sessionInput: sessionInput,
            ) &&
            // R-42(XB 회신 #9): `input_control_diagnostics`는 `session_input_v1` 세션 snapshot만, schema 꼴 그대로.
            (!payload.containsKey('input_control_diagnostics') ||
                (sessionInput &&
                    ScannerInputControlDiagnostics.isValidWire(
                      payload['input_control_diagnostics'],
                    ))) &&
            // X2V: 끝난 학생 세션만 `termination`(schema allOf).
            (!payload.containsKey('termination') ||
                (payload['scan_kind'] == 'student' &&
                    payload['control_state'] == 'terminal' &&
                    isValidScannerTerminationWire(payload['termination']))) &&
            // X2AD: failed · cancelled로 끝난 세션만 `input_failure`(schema allOf).
            (!payload.containsKey('input_failure') ||
                ((payload['terminal'] == 'failed' ||
                        payload['terminal'] == 'cancelled') &&
                    _validScannerInputFailure(
                      payload['input_failure'],
                      cooperative: cooperative || sessionInput,
                    ))) &&
            // CP1b: `input_section`은 null 또는 schema 꼴(정책 echo 확인은 세션 쪽).
            (payload['input_section'] == null ||
                ScannerInputSection.isValidWire(payload['input_section'])),
      'scanner.candidate.get' ||
      'scanner.candidate.review' ||
      'scanner.candidate.revalidate' => _validScannerCandidate(
        payload['candidate'],
      ),
      'scanner.review.unresolved_slots' =>
        payload.keys.toSet().length == 3 &&
            payload['candidate_id'] is String &&
            payload['candidate_revision'] is int &&
            _validScannerUnresolvedSlots(payload['slots']),
      // B-3①(R-32, XB 확정 2026-11-25): 모양(키 5개 · 타입)만 본다. 요청 대조 · PNG · 상한은 DTO
      // (`ScannerQuantityCrop.fromWire`)가 본다(그 요청만 실패).
      'scanner.review.quantity_crop' =>
        payload.length == 5 &&
            payload['candidate_id'] is String &&
            payload['candidate_revision'] is int &&
            payload['observed_slot'] is int &&
            payload['resolution'] is Map &&
            payload['crop_png_base64'] is String,
      'scanner.review.assign_identity' =>
        payload.keys.toSet().length == 3 &&
            _validScannerCandidate(payload['candidate']) &&
            payload['candidate_revision'] is int &&
            (payload['candidate'] as Map)['revision'] ==
                payload['candidate_revision'] &&
            _validScannerUnresolvedSlots(payload['slots']),
      // R-25b-UI4-XB(a97de2dc9): 상세 확인 한 건만 멈춘다 — 두 키 정확히.
      'scanner.review.cancel_detail' =>
        payload.length == 2 &&
            payload['check_id'] is String &&
            (payload['check_id'] as String).isNotEmpty &&
            payload['cancel_requested'] is bool,
      'scanner.review.read_detail' =>
        payload.length == 1 &&
            (payload['identity'] is String &&
                    (payload['identity'] as String).isNotEmpty ||
                payload['check_id'] is String &&
                    (payload['check_id'] as String).isNotEmpty),
      'scanner.candidate.commit' =>
        payload['candidate_id'] is String &&
            payload['candidate_revision'] is int &&
            payload['profile_id'] is String &&
            payload['revision'] is int,
      // X2S: 다섯 키 정확히, disposition은 pending_review만.
      'scanner.candidate.defer' => isValidScannerDeferWire(payload),
      // X2S: 네 키 정확히(session 네 키 · 학생 한 명 방식), snapshot 후보는 하나씩 같은 후보 검사.
      'scanner.review.pending' =>
        isValidScannerPendingReviewWire(payload) &&
            (payload['snapshot'] as Map)['events'] is List &&
            ((payload['snapshot'] as Map)['candidates'] as List).every(
              _validScannerCandidate,
            ) &&
            _validScannerControlFields(
              Map<String, dynamic>.from(payload['snapshot'] as Map),
            ) &&
            _validScannerSnapshotResumeEffect(
              Map<String, dynamic>.from(payload['snapshot'] as Map),
              resumeEffect: false,
            ),
      // X5U: 모양(키 · 타입 · 범위)만 본다. ZIP 크기 · SHA-256은 DTO가 해독 뒤 확인한다(그 요청만 실패).
      'scanner.report.summary' => isValidScannerReportSummaryWire(payload),
      'scanner.report.export' => isValidScannerReportExportWire(payload),
      // CP1b: receipt 정확 3필드(opt-in 세션만 보낸다).
      'scanner.session.input.answer' =>
        cooperative && ScannerInputReceipt.isValidWire(payload),
      _ => false,
    };
  }

  bool _validScannerCandidate(Object? value) {
    if (value is! Map) return false;
    // X2S: 학생 후보의 `student_id`가 문자열이 아니면 미식별의 정확한 꼴({version:1, student_id:null, values:{},
    // provenance:{}})만 받는다. 키가 없는 payload는 지금처럼 둔다.
    final payload = value['payload'];
    if (value['scan_kind'] == 'student' &&
        payload is Map &&
        payload.containsKey('student_id') &&
        payload['student_id'] is! String &&
        !isUnidentifiedStudentPayload(payload)) {
      return false;
    }
    return value['candidate_id'] is String &&
        value['session_id'] is String &&
        value['generation'] is int &&
        value['revision'] is int &&
        const {
          'student',
          'inventory',
          'tactical_lobby',
        }.contains(value['scan_kind']) &&
        value['payload'] is Map &&
        value['evidence'] is List &&
        value['review_required'] is bool &&
        value['approved'] is bool &&
        value['audit'] is List;
  }

  bool _validScannerUnresolvedSlots(Object? value) {
    if (value is! List || value.length > 500) return false;
    const profiles = {
      'equipment',
      'activity_reports',
      'tech_notes',
      'tactical_bd',
      'ooparts',
      'presents',
      'student_elephs',
    };
    return value.every((raw) {
      if (raw is! Map ||
          raw.keys.toSet().difference(const {
            'slot',
            'profile',
            'resolution',
            'crop_png_base64',
            'candidates',
            'order_choices',
            'detail_available',
            'order_proposal',
          }).isNotEmpty) {
        return false;
      }
      // R-45(나): `order_proposal`은 장비 줄 · 순서 후보 정확히 하나일 때만, 꼴은 {item_id, source: catalog_order}.
      if (!scannerOrderProposalLineValid(raw)) return false;
      if (raw.containsKey('order_choices') ||
          raw.containsKey('detail_available')) {
        if (!const {'equipment', 'ooparts'}.contains(raw['profile'])) {
          return false;
        }
        if (raw.containsKey('detail_available') &&
            raw['detail_available'] != true) {
          return false;
        }
        if (raw.containsKey('order_choices')) {
          final choices = raw['order_choices'];
          if (choices is! List ||
              choices.isEmpty ||
              choices.toSet().length != choices.length ||
              choices.any((id) => id is! String || id.isEmpty)) {
            return false;
          }
        }
      }
      final resolution = raw['resolution'];
      final candidates = raw['candidates'];
      if (raw['slot'] is! int ||
          (raw['slot'] as int) < 0 ||
          !profiles.contains(raw['profile']) ||
          resolution is! Map ||
          resolution.keys.toSet().difference(const {
            'width',
            'height',
          }).isNotEmpty ||
          resolution['width'] is! int ||
          (resolution['width'] as int) < 1 ||
          resolution['height'] is! int ||
          (resolution['height'] as int) < 1 ||
          raw['crop_png_base64'] is! String ||
          (raw['crop_png_base64'] as String).isEmpty ||
          candidates is! List ||
          candidates.length > 3) {
        return false;
      }
      try {
        base64Decode(raw['crop_png_base64'] as String);
      } on FormatException {
        return false;
      }
      return candidates.every(
        (candidate) =>
            candidate is Map &&
            candidate.keys.toSet().length == 2 &&
            candidate['identity'] is String &&
            (candidate['identity'] as String).isNotEmpty &&
            candidate['score'] is num &&
            (candidate['score'] as num) >= 0 &&
            (candidate['score'] as num) <= 1,
      );
    });
  }

  void _fatalProtocolError(String message, int generation) {
    final error = BackendProtocolException(message);
    _emitProtocolError(message);
    _failPending(error);
    _process?.terminate();
    _disconnect(message, generation);
  }

  void _emitProtocolError(String message) {
    _recordLifecycle('protocol error: ${redactDiagnosticText(message)}');
    if (!_protocolErrors.isClosed) {
      _protocolErrors.add(BackendProtocolException(message));
    }
  }

  void _handleExit(int code, int generation) {
    if (generation != _generation || _stopping) {
      return;
    }
    _disconnect(
      'Backend process exited unexpectedly with code $code',
      generation,
    );
    _recordLifecycle('process exited with code $code', generation: generation);
  }

  void _disconnect(String message, int generation) {
    if (generation != _generation) {
      return;
    }
    _process = null;
    _cooperativeScannerSessions.clear();
    _resumeEffectScannerSessions.clear();
    _sessionInputScannerSessions.clear();
    _inventoryEventsScannerSessions.clear();
    _failPending(BackendDisconnectedException(message));
    _wakeMigrationPoll();
    connection.value = BackendConnection.disconnected;
    _recordLifecycle(
      'disconnected: ${redactDiagnosticText(message)}',
      generation: generation,
    );
    unawaited(_cancelSubscriptions());
  }

  void updateLaunchInfo(BackendLaunchInfo value) {
    if (_disposed) return;
    diagnostics.value = diagnostics.value.copyWith(launch: value.redacted());
  }

  void _syncDiagnosticsConnection() {
    if (_disposed) return;
    diagnostics.value = diagnostics.value.copyWith(
      connection: connection.value,
      processGeneration: _generation,
    );
  }

  void _recordLifecycle(String value, {int? generation}) {
    if (_disposed) return;
    final item =
        'g${generation ?? _generation}: ${redactDiagnosticText(value)}';
    _appendDiagnostic(lifecycle: item, generation: generation);
  }

  void _appendDiagnostic({String? lifecycle, String? stderr, int? generation}) {
    if (_disposed) return;
    List<String> append(List<String> values, String? item, int maximum) {
      if (item == null || item.isEmpty) return values;
      final next = [
        ...values,
        item.length > 300 ? '${item.substring(0, 300)}…' : item,
      ];
      return List.unmodifiable(
        next.length > maximum ? next.sublist(next.length - maximum) : next,
      );
    }

    diagnostics.value = diagnostics.value.copyWith(
      processGeneration: generation ?? _generation,
      lifecycle: append(diagnostics.value.lifecycle, lifecycle, 30),
      stderr: append(diagnostics.value.stderr, stderr, 50),
    );
  }

  void _failPending(Object error) {
    final requests = _pending.values.toList();
    _pending.clear();
    for (final pending in requests) {
      pending.timer.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(error);
      }
    }
  }

  Future<void> _cancelSubscriptions() async {
    final stdoutSubscription = _stdoutSubscription;
    final stderrSubscription = _stderrSubscription;
    _stdoutSubscription = null;
    _stderrSubscription = null;
    await stdoutSubscription?.cancel();
    await stderrSubscription?.cancel();
  }
}

class _PendingRequest {
  _PendingRequest(
    this.method,
    this.completer,
    this.timer, {
    this.scannerSessionId,
    this.scannerInputPolicy,
    this.scannerResumeEffectVersion,
    this.scannerInventoryEventsVersion,
  });

  final String method;
  final Completer<Map<String, dynamic>> completer;
  final Timer timer;

  /// CP1b: scanner 요청의 `session_id`(opt-in 세션 응답 검사용). 없으면 null.
  final String? scannerSessionId;

  /// CP1b: `scanner.session.start` 요청의 `input_policy`. 없으면 null.
  final Object? scannerInputPolicy;

  /// SF1R: `scanner.session.start` 요청의 `resume_effect_version`. 없으면 null.
  final Object? scannerResumeEffectVersion;

  /// R-89: `scanner.session.start` 요청의 `inventory_events_version`. 없으면 null.
  final Object? scannerInventoryEventsVersion;
}
