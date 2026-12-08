// PA1: 프라나 그림만 자동 · 수동 준비(`assets.prepare.start {"scope":"plana"}`, contracts/asset-preparation-v1.md "R8" ·
// "Automatic-start consumer policy (CF)"). 앱 루트가 하나 만들고([PlanaAutoScope]) 튜토리얼 · 설정이 같은 것을 본다.
//
// - 자격([planaAutoCheck]): status `plana.state == missing` ∧ reason ∈ {`assets_not_prepared`, `installation_changed`} ∧ 올바른
//   설치(`game_dir.valid` · 경로 · catalog SHA · revision) ∧ 알려진 expected `source_pin_id` ∧ 공유 작업 idle(status `busy` ·
//   `scanner_busy` · 진행 중 job 없음). CF 결정(PA1): 첫 실행 안내가 열려 있거나(설정에서 다시 연 것 · 앱 시작 때 뜰 것) 기본
//   인식 준비가 안 끝났으면(`cache.state` ∉ {ready, partial} — 전체 준비에 plana가 들어갈 사용자) 시작하지 않는다. 지난 전체
//   준비가 plana 사유(`plana_assets_missing` · `plana_pin_mismatch`)로 끝났어도 시작하지 않는다(같은 설치에서 이미 실패).
// - identity([planaAutoIdentity])당 받아들여진 자동 시작 1회 — 기록은 [PlanaAutoAttemptStore](경로 원문 0). 보내기 전에
//   기록에 예약하고, 확실한 `scanner_busy` · `asset_prepare_busy`면 예약을 풀고 다음 idle 전환에서 다시 판단한다(타이머 0).
//   응답을 잃으면(시간 초과 · 계약 밖 오류) status를 한 번 읽어 작업이 받아들여졌는지 본 뒤에만 예약을 푼다. 실패 · 취소는 같은
//   identity로 자동 재시도하지 않는다. 전체 `{}`로 대신하지 않는다.
// - idle 전환 = 연결됨 · 준비 이벤트 terminal(이 작업이든 다른 작업이든) · 스캔 terminal 이벤트 · 첫 실행 안내 닫힘. 그때만
//   status를 다시 읽고 판단한다.
// - 수동([startManual])은 같은 identity도 다시 보낸다(자동 기록은 바꾸지 않는다).
// - busy는 terminal(또는 되살린 status)까지 유지한다 — 취소 응답만으로 idle로 보지 않는다. 연결 끊김 · dispose는
//   `AssetPreparationController`처럼 epoch로 늦은 응답 · 이벤트를 버린다.
// - 성공하면 `plana.assets.status`를 다시 읽어 ready를 확인한다([planaReady]).
// - 진단은 이유 코드 한 줄(`PLANA_AUTO skip=<code>` · `start` · `deferred=busy` · `done=<state>` · `plana=<state>`)만 — 경로 ·
//   identity · 닉네임은 남기지 않는다.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../services/app_service.dart';
import '../../services/asset_preparation_service.dart';
import '../../services/plana_assets_service.dart';
import '../../services/scanner_service.dart';
import '../first_run/first_run_rules.dart';
import 'plana_auto_record.dart';

/// 자동 시작을 받는 status `plana.reason`.
const planaAutoReasons = {'assets_not_prepared', 'installation_changed'};

/// 기본 인식 준비가 끝났다고 보는 `cache.state`.
const planaAutoBaseReadyCacheStates = {
  AssetCacheState.ready,
  AssetCacheState.partial,
};

/// 판단 결과의 이유 코드(진단 한 줄 · 시험).
abstract final class PlanaAutoSkip {
  static const statusUnread = 'status_unread';
  static const bundleAbsent = 'plana_bundle_absent';
  static const ready = 'plana_ready';
  static const pinMismatch = 'plana_pin_mismatch';
  static const installationInvalid = 'installation_invalid';
  static const installationUnknown = 'installation_identity_unknown';
  static const pinUnknown = 'pin_unknown';
  static const firstRunOpen = 'first_run_open';
  static const baseNotReady = 'base_not_ready';
  static const fullPlanaFailed = 'full_plana_failed';
  static const busy = 'busy';
  static const attempted = 'attempted';
  static const disabled = 'disabled';

  /// 그 밖의 missing 이유는 `reason_<status reason>`.
  static String reason(String? reason) => 'reason_${reason ?? 'unknown'}';
}

/// 자격 판단. [skip]이 null이면 시작할 수 있고 [identity]가 있다.
@immutable
class PlanaAutoCheck {
  const PlanaAutoCheck.skip(String this.skip) : identity = null;
  const PlanaAutoCheck.eligible(String this.identity) : skip = null;

  final String? skip;
  final String? identity;

  bool get eligible => skip == null;
}

/// status만으로 판단한다(첫 실행이 앱 시작 때 뜰지 · 기록은 [PlanaAutoController]가 더 본다).
PlanaAutoCheck planaAutoCheck(
  AssetPrepareStatus? status, {
  bool firstRunOpen = false,
  bool localBusy = false,
}) {
  if (status == null) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.statusUnread);
  }
  final plana = status.plana;
  if (plana == null) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.bundleAbsent);
  }
  switch (plana.state) {
    case AssetPlanaState.ready:
      return const PlanaAutoCheck.skip(PlanaAutoSkip.ready);
    case AssetPlanaState.pinMismatch:
      return const PlanaAutoCheck.skip(PlanaAutoSkip.pinMismatch);
    case AssetPlanaState.missing:
      break;
  }
  if (!planaAutoReasons.contains(plana.reason)) {
    return PlanaAutoCheck.skip(PlanaAutoSkip.reason(plana.reason));
  }
  final game = status.gameDir;
  final path = game.path;
  if (!game.valid || path == null) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.installationInvalid);
  }
  final catalog = game.catalogSha256;
  final revision = game.bundleRevision;
  if (catalog == null || revision == null) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.installationUnknown);
  }
  final pin = plana.sourcePinId;
  if (pin == null) return const PlanaAutoCheck.skip(PlanaAutoSkip.pinUnknown);
  if (firstRunOpen) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.firstRunOpen);
  }
  if (!planaAutoBaseReadyCacheStates.contains(status.cache.state)) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.baseNotReady);
  }
  final last = status.lastResult;
  if (last != null &&
      !last.planaScope &&
      last.reasonCodes.any(firstRunPlanaReasons.contains)) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.fullPlanaFailed);
  }
  final job = status.job;
  if (localBusy ||
      status.busy ||
      status.scannerBusy ||
      (job != null && !job.state.isTerminal)) {
    return const PlanaAutoCheck.skip(PlanaAutoSkip.busy);
  }
  return PlanaAutoCheck.eligible(
    planaAutoIdentity(
      gameDir: path,
      catalogSha256: catalog,
      bundleRevision: revision,
      sourcePinId: pin,
    ),
  );
}

class PlanaAutoController extends ChangeNotifier {
  PlanaAutoController(
    this._service, {
    this.planaAssets,
    ValueListenable<AppServiceState>? appState,
    Stream<ScannerEvent>? scannerEvents,
    PlanaAutoAttemptStore? store,
    this.automatic = true,
    this.firstRunLaunch = FirstRunLaunch.off,
    this.hasAccount,
    void Function(String line)? log,
  }) : _appState = appState,
       _store = store ?? MemoryPlanaAutoAttemptStore(),
       _log = log ?? debugPrint,
       _connected =
           appState == null ||
           appState.value.connection == BackendConnection.connected {
    _subscription = _service.assetPrepareEvents.listen(
      _onEvent,
      onError: (_) => _idleTransition(),
    );
    _scannerSubscription = scannerEvents?.listen((event) {
      if (event.eventKind == ScannerEventKind.terminal) _idleTransition();
    }, onError: (_) {});
    _appState?.addListener(_onAppState);
  }

  /// 앱 서비스에서 만든다(준비를 지원하지 않으면 null).
  static PlanaAutoController? forService(
    AppService service, {
    PlanaAutoAttemptStore? store,
    bool automatic = true,
    FirstRunLaunch firstRunLaunch = FirstRunLaunch.off,
    Future<bool?> Function()? hasAccount,
  }) {
    final preparation = service.assetPreparation;
    if (preparation == null) return null;
    return PlanaAutoController(
      preparation,
      planaAssets: service.planaAssets,
      appState: service.state,
      scannerEvents: service is ScannerService
          ? (service as ScannerService).scannerEvents
          : null,
      store: store,
      automatic: automatic,
      firstRunLaunch: firstRunLaunch,
      hasAccount: hasAccount,
    );
  }

  final AssetPreparationService _service;

  /// 성공 뒤 다시 읽는 `plana.assets.status`(없으면 확인하지 않는다 — [planaReady] null).
  final PlanaAssetsService? planaAssets;
  final ValueListenable<AppServiceState>? _appState;
  final PlanaAutoAttemptStore _store;

  /// 계정이 있는가(첫 실행 안내가 앱 시작 때 뜰지 — 읽지 못하면 null).
  final Future<bool?> Function()? hasAccount;
  final void Function(String line) _log;

  /// 자동 시작을 한다(false면 수동 줄만).
  final bool automatic;

  /// 앱 시작 때 첫 실행 안내를 띄우는 방식(뜰 것이면 자동 시작하지 않는다).
  final FirstRunLaunch firstRunLaunch;

  late final StreamSubscription<AssetPrepareEvent> _subscription;
  StreamSubscription<ScannerEvent>? _scannerSubscription;
  bool _connected;
  bool _disposed = false;
  int _epoch = 0;

  AssetPrepareStatus? _status;
  bool _loading = false;
  bool _refreshAgain = false;
  AssetPrepareJobRef? _jobRef;
  AssetPrepareJob? _job;
  bool _jobAutomatic = false;
  bool _cancelRequested = false;
  bool _requestInFlight = false;
  bool _evaluating = false;
  final List<AssetPrepareEvent> _startBuffer = [];

  /// 다른(전체) 준비 작업의 진행 이벤트를 봤다(그 terminal · status까지 busy).
  bool _foreignBusy = false;

  /// 이번 연결에서 끝난 프라나 작업(없으면 status `last_result`의 프라나 작업).
  AssetPrepareJob? _sessionResult;
  AssetPrepareErrorCode? _startError;
  bool? _planaReady;
  String? _lastSkip;
  final Set<Object> _holds = {};
  final ValueNotifier<int> _autoStarts = ValueNotifier(0);

  /// 받아들여진 자동 시작마다 하나씩 오른다(구석 알림이 듣는다).
  ValueListenable<int> get autoStarts => _autoStarts;

  AssetPrepareStatus? get status => _status;
  bool get loaded => _status != null;
  bool get loading => _loading;

  /// status `plana`(없으면 null — 구운 자료 없음 · status를 읽지 못함).
  AssetPlanaStatus? get plana => _status?.plana;

  /// 지금 프라나 작업(running · cancelling). 끝나면 null이고 결과는 [lastResult].
  AssetPrepareJob? get job => _job;
  AssetPrepareJobRef? get jobRef => _jobRef;

  /// 지금 작업이 자동 시작이다.
  bool get jobAutomatic => _jobAutomatic;

  /// 프라나 준비가 돌고 있다(terminal까지 — 취소 요청 뒤에도).
  bool get preparing {
    final job = _job;
    return job != null && !job.state.isTerminal;
  }

  bool get cancelRequested => _cancelRequested;
  bool get scannerBusy => _status?.scannerBusy ?? false;

  /// 공유 작업이 busy다(프라나 준비 · 보내는 중 · 다른 준비 · status busy · 스캔).
  bool get busy {
    final status = _status;
    final remote = status?.job;
    return preparing ||
        _requestInFlight ||
        _cancelRequested ||
        _foreignBusy ||
        (status?.busy ?? false) ||
        (status?.scannerBusy ?? false) ||
        (remote != null && !remote.state.isTerminal);
  }

  /// 마지막으로 끝난 프라나 작업(이번 연결 것, 없으면 status `last_result`가 프라나 작업일 때).
  AssetPrepareJob? get lastResult {
    final session = _sessionResult;
    if (session != null) return session;
    final saved = _status?.lastResult;
    return saved != null && saved.planaScope ? saved : null;
  }

  /// 마지막 start 거절 코드(다음 start가 받아들여지면 지운다).
  AssetPrepareErrorCode? get startError => _startError;

  /// 성공 뒤 `plana.assets.status`를 다시 읽은 결과(읽기 전 · 읽지 못함은 null).
  bool? get planaReady => _planaReady;

  /// 마지막 자동 판단의 이유 코드(시작했으면 null).
  String? get lastSkip => _lastSkip;

  /// 수동 시작을 할 수 있다: status를 읽었고 · 구운 자료와 pin이 있고 · 설치가 맞고 · 공유 작업이 idle.
  bool get canStartManual {
    final status = _status;
    final plana = status?.plana;
    return status != null &&
        plana != null &&
        plana.sourcePinId != null &&
        status.gameDir.valid &&
        !busy;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 앱 루트가 만든 뒤 한 번(연결돼 있으면 status를 읽는다).
  void activate() {
    if (_connected) unawaited(refresh());
  }

  /// 첫 실행 안내가 열려 있는 동안 자동 시작을 멈춘다([holder]마다). 마지막 holder가 풀면 다시 판단한다.
  void hold(Object holder) => _holds.add(holder);

  void release(Object holder) {
    if (_holds.remove(holder) && _holds.isEmpty) _idleTransition();
  }

  void _idleTransition() {
    if (_disposed || !_connected) return;
    unawaited(refresh());
  }

  /// status를 다시 읽고(진행 중 프라나 작업이면 붙는다) 자동 시작을 판단한다.
  Future<void> refresh() async {
    if (_disposed) return;
    if (_loading) {
      _refreshAgain = true;
      return;
    }
    final epoch = _epoch;
    _loading = true;
    try {
      final AssetPrepareStatus status;
      try {
        status = await _service.assetPrepareStatus();
      } catch (_) {
        if (epoch != _epoch) return;
        _lastSkip = PlanaAutoSkip.statusUnread;
        _log('PLANA_AUTO skip=${PlanaAutoSkip.statusUnread}');
        _notify();
        return;
      }
      if (epoch != _epoch) return;
      _applyStatus(status);
      await _evaluate(epoch);
    } finally {
      if (epoch == _epoch) {
        _loading = false;
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(refresh());
        }
      }
    }
  }

  void _applyStatus(AssetPrepareStatus status) {
    _status = status;
    _foreignBusy = false;
    final remote = status.job;
    if (remote != null && !remote.state.isTerminal && remote.planaScope) {
      if (_jobRef != remote.ref) {
        // 다른 연결 · 이전 실행에서 시작한 프라나 작업에 붙는다(snapshot cursor).
        _jobRef = remote.ref;
        _jobAutomatic = false;
        _job = remote;
        unawaited(_attach(remote.ref));
      } else {
        final current = _job;
        if (current == null || remote.sequence >= current.sequence) {
          _job = remote;
        }
        if (remote.state == AssetPrepareJobState.cancelling) {
          _cancelRequested = true;
        }
      }
    } else if (_job != null) {
      // 이벤트보다 status가 먼저 끝남을 알렸다(또는 작업이 사라졌다 — 백엔드 재시작).
      final saved = status.lastResult;
      if (remote != null && remote.ref == _jobRef) {
        _finishJob(remote);
        return;
      }
      if (saved != null && saved.ref == _jobRef) {
        _finishJob(saved);
        return;
      }
      _job = null;
      _cancelRequested = false;
    }
    _notify();
  }

  Future<void> _attach(AssetPrepareJobRef ref) async {
    final epoch = _epoch;
    try {
      final job = await _service.assetPrepareSnapshot(ref);
      if (epoch != _epoch || _jobRef != ref) return;
      _applyJob(job);
    } catch (_) {
      if (epoch == _epoch && _jobRef == ref) unawaited(refresh());
    }
  }

  Future<void> _evaluate(int epoch) async {
    if (!automatic) {
      _skip(PlanaAutoSkip.disabled);
      return;
    }
    if (_evaluating) return;
    _evaluating = true;
    try {
      final check = planaAutoCheck(
        _status,
        firstRunOpen: _holds.isNotEmpty,
        localBusy: busy,
      );
      final identity = check.identity;
      if (identity == null) {
        _skip(check.skip!);
        return;
      }
      if (await _firstRunWouldOpen()) {
        if (epoch != _epoch) return;
        _skip(PlanaAutoSkip.firstRunOpen);
        return;
      }
      if (epoch != _epoch) return;
      final attempts = await _store.read();
      if (epoch != _epoch) return;
      if (attempts.contains(identity)) {
        _skip(PlanaAutoSkip.attempted);
        return;
      }
      // 보내기 전에 예약한다(다른 호출 · 다음 실행이 같은 identity를 다시 보내지 않게).
      await _store.write([...attempts, identity]);
      if (epoch != _epoch || busy) {
        // 예약 사이에 연결이 끊겼거나 다른 작업이 시작됐다: 보내지 않았으므로 푼다.
        await _unreserve(identity);
        if (epoch == _epoch) _skip(PlanaAutoSkip.busy);
        return;
      }
      _lastSkip = null;
      await _start(automatic: true, identity: identity);
    } finally {
      _evaluating = false;
    }
  }

  /// 앱 시작 때 첫 실행 안내가 뜰 사용자인가([decideFirstRun]과 같은 규칙). 계정 목록을 읽지 못하면 뜰 것으로 본다.
  Future<bool> _firstRunWouldOpen() async {
    if (firstRunLaunch == FirstRunLaunch.off) return false;
    if (firstRunLaunch == FirstRunLaunch.full) return true;
    final read = hasAccount;
    bool? account;
    try {
      account = read == null ? true : await read();
    } catch (_) {
      account = null;
    }
    if (account == null) return true;
    return decideFirstRun(
          launch: firstRunLaunch,
          hasAccount: account,
          cache: _status?.cache.state,
          uiImages: _status?.uiImages?.state,
        ) !=
        null;
  }

  void _skip(String code) {
    final changed = code != _lastSkip;
    _lastSkip = code;
    if (changed) {
      _log('PLANA_AUTO skip=$code');
      _notify();
    }
  }

  Future<void> _unreserve(String identity) async {
    final attempts = await _store.read();
    if (!attempts.contains(identity)) return;
    await _store.write([
      for (final item in attempts)
        if (item != identity) item,
    ]);
  }

  /// 설정 '프라나 그림만 준비': 같은 identity여도 보낸다(자동 기록은 바꾸지 않는다). 받아들여지면 true.
  Future<bool> startManual() async {
    if (_disposed || !canStartManual) return false;
    return _start(automatic: false);
  }

  Future<bool> _start({required bool automatic, String? identity}) async {
    final epoch = _epoch;
    final before = _status?.lastResult?.ref;
    _requestInFlight = true;
    _notify();
    try {
      final ref = await _service.startAssetPreparation(
        scope: AssetPrepareScope.plana,
      );
      if (epoch != _epoch) return false;
      _jobRef = ref;
      _job = AssetPrepareJob.started(ref, scope: AssetPrepareScope.plana);
      _jobAutomatic = automatic;
      _sessionResult = null;
      _planaReady = null;
      _startError = null;
      _cancelRequested = false;
      _log(automatic ? 'PLANA_AUTO start' : 'PLANA_AUTO start=manual');
      if (automatic) _autoStarts.value += 1;
      return true;
    } catch (error) {
      if (epoch != _epoch) return false;
      final failure = AssetPrepareFailure.fromError(error);
      final code = failure?.code;
      if (code == AssetPrepareErrorCode.scannerBusy ||
          code == AssetPrepareErrorCode.busy) {
        // 확실한 busy: 받아들여진 시도가 없다. 예약을 풀고 다음 idle 전환에서 다시 판단한다.
        if (automatic && identity != null) await _unreserve(identity);
        if (epoch != _epoch) return false;
        if (!automatic) _startError = code;
        _lastSkip = PlanaAutoSkip.busy;
        _log('PLANA_AUTO deferred=busy');
        return false;
      }
      if (failure != null) {
        // 그 밖의 확실한 거절(설치 · 자료 없음 · 입출력): 같은 identity로 자동 재시도하지 않는다.
        _startError = code;
        _log('PLANA_AUTO rejected=${code!.wireName}');
        return false;
      }
      // 응답을 잃었다: status로 받아들여졌는지 본 뒤에만 예약을 푼다.
      _log('PLANA_AUTO lost_response');
      if (automatic && identity != null) {
        await _recoverLost(epoch, identity, before);
      }
      return false;
    } finally {
      if (epoch == _epoch) {
        _requestInFlight = false;
        final buffered = List<AssetPrepareEvent>.of(_startBuffer);
        _startBuffer.clear();
        buffered.forEach(_onEvent);
        _notify();
      }
    }
  }

  Future<void> _recoverLost(
    int epoch,
    String identity,
    AssetPrepareJobRef? before,
  ) async {
    final AssetPrepareStatus status;
    try {
      status = await _service.assetPrepareStatus();
    } catch (_) {
      // 확인하지 못했다: 예약을 남긴다(자동 재시도 0 — 수동은 된다).
      return;
    }
    if (epoch != _epoch) return;
    final remote = status.job;
    final saved = status.lastResult;
    final accepted =
        (remote != null && remote.planaScope) ||
        (saved != null && saved.planaScope && saved.ref != before);
    if (!accepted) await _unreserve(identity);
    if (epoch != _epoch) return;
    _applyStatus(status);
    if (accepted && remote != null && !remote.state.isTerminal) {
      // 받아들여진 자동 시작이었다(구석 알림도 그때 띄운다).
      _jobAutomatic = true;
      _log('PLANA_AUTO start=recovered');
      _autoStarts.value += 1;
    }
  }

  /// 취소를 요청한다. 접수돼도 terminal까지 busy가 남는다.
  Future<bool> cancel() async {
    final ref = _jobRef;
    if (_disposed || ref == null || !preparing) return false;
    final epoch = _epoch;
    _cancelRequested = true;
    _notify();
    try {
      final result = await _service.cancelAssetPreparation(ref);
      if (epoch != _epoch || _jobRef != ref) return false;
      if (!result.cancelRequested) unawaited(refresh());
      return result.cancelRequested;
    } catch (_) {
      if (epoch == _epoch && _jobRef == ref) unawaited(refresh());
      return false;
    }
  }

  void _onEvent(AssetPrepareEvent event) {
    if (_disposed) return;
    if (_requestInFlight) {
      _startBuffer.add(event);
      return;
    }
    final ref = _jobRef;
    if (ref != null && ref.matches(event.job)) {
      _applyJob(event.job);
      return;
    }
    // 다른 준비 작업(전체 준비 · 폴더 변경 뒤 작업): 진행 동안 busy, 끝나면 idle 전환.
    if (event.isTerminal) {
      _foreignBusy = false;
      _notify();
      _idleTransition();
    } else if (!_foreignBusy) {
      _foreignBusy = true;
      _notify();
    }
  }

  void _applyJob(AssetPrepareJob job) {
    final current = _job;
    if (current != null && job.sequence < current.sequence) return;
    if (job.state.isTerminal) {
      if (current == null) return;
      _finishJob(job);
      return;
    }
    _job = job;
    if (job.state == AssetPrepareJobState.cancelling) _cancelRequested = true;
    _notify();
  }

  void _finishJob(AssetPrepareJob job) {
    final epoch = _epoch;
    _job = null;
    _cancelRequested = false;
    _sessionResult = job;
    final reason = job.reasonCodes.isEmpty
        ? ''
        : ' reason=${job.reasonCodes.first.wireName}';
    _log('PLANA_AUTO done=${job.state.wireName}$reason');
    _notify();
    unawaited(_afterTerminal(epoch, job));
  }

  Future<void> _afterTerminal(int epoch, AssetPrepareJob job) async {
    if (job.state == AssetPrepareJobState.succeeded) {
      final assets = planaAssets;
      bool? ready;
      String state = 'unsupported';
      if (assets != null) {
        try {
          final status = await assets.planaAssetsStatus().timeout(
            planaAssetsStatusTimeout,
          );
          ready = status.ready;
          state = status.state.wireName;
        } catch (_) {
          state = 'status_failed';
        }
      }
      if (epoch != _epoch) return;
      _planaReady = ready;
      _log('PLANA_AUTO plana=$state');
      _notify();
    }
    // status로 실행 권한 해제 · 그림 상태를 확인한다(자동 판단도 이때 — 같은 identity는 기록이 막는다).
    if (epoch == _epoch) _idleTransition();
  }

  void _onAppState() {
    final appState = _appState;
    if (appState == null || _disposed) return;
    final connected = appState.value.connection == BackendConnection.connected;
    if (connected == _connected) return;
    _connected = connected;
    _epoch += 1;
    _jobRef = null;
    _job = null;
    _cancelRequested = false;
    _requestInFlight = false;
    _foreignBusy = false;
    _loading = false;
    _refreshAgain = false;
    _evaluating = false;
    _startBuffer.clear();
    _status = null;
    _notify();
    if (connected) unawaited(refresh());
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _epoch += 1;
    _appState?.removeListener(_onAppState);
    unawaited(_subscription.cancel());
    unawaited(_scannerSubscription?.cancel());
    _autoStarts.dispose();
    super.dispose();
  }
}

/// 앱 루트의 [PlanaAutoController]를 튜토리얼 · 설정에 건넨다.
class PlanaAutoScope extends InheritedNotifier<PlanaAutoController> {
  const PlanaAutoScope({
    super.key,
    required PlanaAutoController super.notifier,
    required super.child,
  });

  /// 없으면 null(자동 준비가 꺼진 실행 · 시험).
  static PlanaAutoController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlanaAutoScope>()?.notifier;
}
