// F2 Mock: 첫 실행 인식 캐시 준비(backend `core/asset_preparation.py`와 같은 의미, 합성 값만).
//
// - 실행 권한 하나: 준비 중이면 새 준비 · 폴더 변경 · 스캔 시작이 `asset_prepare_busy`, 스캔(일시정지 포함) 중이면
//   준비 · 폴더 변경이 `scanner_busy`.
// - start 응답 뒤에 이벤트가 온다(타이머). 진행 단위는 번들: validating(0/null) → icons(0/2 · 2/2) → sprites(1/null) →
//   fonts(1/1) → terminal. 캐시가 이미 ready면 validating 뒤 바로 succeeded(created 0 · reused 전부).
// - 취소는 요청 접수일 뿐이다(state cancelling, 이벤트 없음). 다음 단계에서 cancelled terminal이 오고 수는 null이다.
// - 실패 · 취소는 이전 캐시를 그대로 둔다. partial은 선택 아이콘 일부가 없는 결과이고, 다시 start하면 재시도해 채운다.
// - 폴더: 자동 탐색 폴더 또는 [MockAssetPreparation.validGameDirs]만 쓸 수 있고, 그 밖은 `game_dir_not_found`(또는
//   지정한 이유). 쓸 수 없는 폴더는 저장하지 않는다. null은 자동 탐색으로 되돌린다.
// - [MockAssetPreparation.simulatePatch]는 게임 BundleRevision을 올린다 → 캐시 stale.
// - [MockAssetPreparation.handleBackendRestart]: 진행 중 작업은 사라지고(되살리지 않음) 폴더 설정 · 마지막 저장 결과 ·
//   캐시는 남는다. generation은 새 백엔드처럼 1부터 다시 센다.
// - F2N [MockAssetPreparation.nativeCatalog]: status `native`(스캐너 필수 인식 자료)를 흉내 낸다. 기본 ready는 알파-1 번들
//   pack 상태(CM D-ALPHA-RECOG)이고 작업에 catalog 단계가 없다(이벤트 순서는 F2 그대로). partial은 fonts 뒤에 catalog 단계
//   (`unit: files`, 명세 항목 점검 수)를 거쳐 F2 수는 그대로 둔 채 `native_assets_missing` partial로 끝난다 — 다시 준비해도
//   같은 명세라 채워지지 않는다(XB 합성 trial 3,046 · 620 · 2,426 · 602). unknown은 네 수가 모두 null이다.
// - X2AA [MockAssetPreparation.planaAssets]: 기본 none은 status에 `plana`가 없고 작업에 plana 단계가 없다(예전 모양). 켜면
//   status `plana`(상태 · 수)가 붙고, 추출 뒤(catalog 앞) plana 단계(`unit: files`, ready는 0/2 · 1/2 · 2/2, 그 밖은 0/2)를
//   거쳐 그림 두 파일을 끝 합계에 더한다. missing · pinMismatch는 failed 2와 `plana_assets_missing` ·
//   `plana_pin_mismatch` partial이다.
// - PA1 프라나 범위(`startAssetPreparation(scope: plana)`): [MockAssetPreparation.planaAssets]가 none이면
//   `asset_prepare_unavailable`(구운 자료 없음 — 작업 없음). 그 밖은 plana 단계(0/2 →)만 거쳐 끝난다(인식 캐시 · native는
//   그대로, partial 없음). 결과는 [MockAssetPreparation.planaScopeOutcome]: succeeds(1/2 · 2/2 → succeeded, 그림 상태 ready),
//   pinMismatch(failed + `plana_pin_mismatch`, failed 2, 상태 pinMismatch), assetsMissing(failed + `plana_assets_missing`,
//   failed 2, 상태 그대로). 취소 · busy · 폴더 규칙은 전체 준비와 같다. 기본 Mock(none)은 예전 그대로다.
import 'dart:async';

import 'asset_preparation_service.dart';
import 'planning_protocol_client.dart' show BackendRemoteException;

enum MockAssetPreparationScenario {
  /// 자동 탐색 폴더가 있고 캐시가 없다(첫 실행 기본).
  firstRun,

  /// 자동 탐색이 폴더를 찾지 못한다(source none) — 폴더 지정이 필요하다.
  noGameDir,

  /// 지난 준비가 끝나 캐시가 ready다.
  ready,

  /// 지난 준비가 일부만 됐다(partial, 선택 아이콘 2개 없음) — 재시도할 수 있다.
  partial,

  /// 패치 전 캐시가 남아 있다(BundleRevision 다름 → stale).
  stale,

  /// 첫 실행 + 다음 준비 한 번이 실패한다(`asset_extract_failed`).
  extractFails,

  /// 첫 실행 + 다음 준비 한 번이 partial로 끝난다(`assets_missing`).
  extractPartial,
}

/// F2N Mock status `native`.
enum MockNativeCatalog {
  /// 필수 자료가 다 있다(알파-1 번들 pack — 기본).
  ready,

  /// 필수 자료 일부가 없다(합성 3,046 중 2,426 없음).
  partial,

  /// 백엔드가 판단하지 않았다(수 모두 null).
  unknown,
}

/// X2AA Mock status `plana`.
enum MockPlanaAssets {
  /// 구운 manifest가 없다(status에 `plana` 없음, plana 단계 없음 — 기본).
  none,

  /// 프라나 그림 두 파일이 준비된다.
  ready,

  /// 설치본 원본을 찾지 못한다(`plana_assets_missing`).
  missing,

  /// 설치본 원본이 pin과 맞지 않는다(`plana_pin_mismatch`).
  pinMismatch,

  /// PA1: 구운 자료는 있고 아직 준비하지 않았다(status missing · `assets_not_prepared` — 알파-1.2 이전 준비 사용자). 준비하면
  /// ready가 된다.
  notPrepared,

  /// PA1: 준비했지만 게임 설치 파일이 바뀌었다(status missing · `installation_changed`). 준비하면 ready가 된다.
  installationChanged,
}

/// PA1 Mock 프라나 범위 준비의 결과.
enum MockPlanaScopeOutcome {
  /// 그림 두 파일을 만든다(이미 ready면 다시 쓴다).
  succeeds,

  /// 설치본 원본이 pin과 맞지 않는다(failed · `plana_pin_mismatch`).
  pinMismatch,

  /// 설치본 원본을 찾지 못한다(failed · `plana_assets_missing`).
  assetsMissing,
}

/// Mock 구운 자료의 expected source pin id(합성 sha256).
const mockPlanaSourcePinId =
    '5f2b8c1d9e0a4b3c7d6e5f4a3b2c1d0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a5b4c';

/// Mock native 수(합성). partial은 XB 합성 trial과 같은 값이다.
const mockNativeRequired = 3046;
const mockNativePartialAvailable = 620;
const mockNativePartialGenerated = 602;

/// Mock catalog 단계가 점검하는 명세 항목 수(필수 + 선택, 합성).
const mockNativeCatalogEntries = 3100;

const mockAssetAutoGameDir = 'C:/Synthetic/Steam/steamapps/common/BlueArchive';
const mockAssetUserGameDir = 'C:/Synthetic/BlueArchive';
const mockAssetCatalogSha256 =
    '0b6cc9486b251fc25a063376c8759aaf2a88d9f254de1a03fae427308e00dd99';

typedef _MockCache = ({
  String bundleRevision,
  int icons,
  int sprites,
  int fonts,
  int failed,
});

BackendRemoteException _error(
  String code,
  String message, [
  Map<String, dynamic> details = const {},
]) => BackendRemoteException(code: code, message: message, details: details);

AssetPrepareJob _copyJob(
  AssetPrepareJob job, {
  int? sequence,
  AssetPrepareJobState? state,
  AssetPrepareStage? stage,
  int? done,
  int? total,
  bool keepTotal = false,
  ({int? created, int available, int? reused, int? failed})? counts,
  List<AssetPrepareReasonCode>? reasonCodes,
}) => AssetPrepareJob(
  scope: job.scope,
  jobId: job.jobId,
  generation: job.generation,
  sequence: sequence ?? job.sequence,
  state: state ?? job.state,
  stage: stage ?? job.stage,
  done: done ?? job.done,
  total: keepTotal ? job.total : total,
  created: counts == null ? job.created : counts.created,
  available: counts == null ? job.available : counts.available,
  reused: counts == null ? job.reused : counts.reused,
  failed: counts == null ? job.failed : counts.failed,
  reasonCodes: reasonCodes ?? job.reasonCodes,
  unit: AssetPrepareUnit.forStage(stage ?? job.stage, job.unit),
);

class MockAssetPreparation implements AssetPreparationService {
  MockAssetPreparation({
    this.scenario = MockAssetPreparationScenario.firstRun,
    this.step = const Duration(milliseconds: 250),
    bool Function()? scannerActive,
    Set<String> validGameDirs = const {mockAssetUserGameDir},
    Map<String, AssetGameDirReason> gameDirReasons = const {},
    this.nativeCatalog = MockNativeCatalog.ready,
    this.planaAssets = MockPlanaAssets.none,
    this.planaScopeOutcome = MockPlanaScopeOutcome.succeeds,
  }) : _scannerActive = scannerActive ?? (() => false),
       validGameDirs = Set.unmodifiable(validGameDirs),
       gameDirReasons = Map.of(gameDirReasons) {
    _filter = AssetPrepareEventFilter(_snapshotOf);
    _autoAvailable = scenario != MockAssetPreparationScenario.noGameDir;
    _failNext = scenario == MockAssetPreparationScenario.extractFails;
    _partialNext = scenario == MockAssetPreparationScenario.extractPartial;
    switch (scenario) {
      case MockAssetPreparationScenario.ready:
        _cache = _fullCache(_bundleRevision);
        _lastResult = _initialResult(AssetPrepareJobState.succeeded, 16, 0);
      case MockAssetPreparationScenario.partial:
        _cache = _partialCache(_bundleRevision);
        _lastResult = _initialResult(AssetPrepareJobState.partial, 14, 2);
      case MockAssetPreparationScenario.stale:
        _cache = _fullCache('122');
        _lastResult = _initialResult(AssetPrepareJobState.succeeded, 16, 0);
      case MockAssetPreparationScenario.firstRun ||
          MockAssetPreparationScenario.noGameDir ||
          MockAssetPreparationScenario.extractFails ||
          MockAssetPreparationScenario.extractPartial:
        break;
    }
  }

  final MockAssetPreparationScenario scenario;

  /// 이벤트 사이 간격(테스트는 짧게).
  final Duration step;
  final bool Function() _scannerActive;

  /// 사용자가 지정할 수 있는 합성 폴더.
  final Set<String> validGameDirs;

  /// 폴더별 이유(예: `bundle_revision_mismatch`). 바꾸면 다음 status부터 반영된다.
  final Map<String, AssetGameDirReason> gameDirReasons;

  /// F2N status `native`. 바꾸면 다음 status · 다음 start부터 반영된다(진행 중 작업은 시작 때 값을 쓴다).
  MockNativeCatalog nativeCatalog;

  /// X2AA status `plana`. 바꾸면 다음 status · 다음 start부터 반영된다.
  MockPlanaAssets planaAssets;

  /// PA1 프라나 범위 준비의 결과. 바꾸면 다음 start부터 반영된다.
  MockPlanaScopeOutcome planaScopeOutcome;

  /// PA1: 받아들인 start의 범위(시험이 `{}` · `{"scope":"plana"}`를 센다).
  final List<AssetPrepareScope> startedScopes = [];

  late final AssetPrepareEventFilter _filter;
  late bool _autoAvailable;
  late bool _failNext;
  late bool _partialNext;
  String? _userPath;
  String _bundleRevision = '123';
  _MockCache? _cache;
  AssetPrepareJob? _job;
  AssetPrepareJob? _lastResult;
  bool _cancelRequested = false;
  int _generation = 0;
  int _restarts = 0;
  int _dropProgress = 0;
  Timer? _timer;
  bool _closed = false;

  /// 준비가 실행 권한을 갖고 있다(running · cancelling).
  bool get busy => _job != null && !_job!.state.isTerminal;

  /// 다음 progress 이벤트 [count]개를 보내지 않는다(sequence는 오른다) — 백엔드 큐 합치기로 생기는 빈틈.
  void dropNextProgressEvents(int count) => _dropProgress = count;

  /// 게임 패치: BundleRevision이 오른다(캐시가 있으면 stale).
  void simulatePatch() => _bundleRevision = '${int.parse(_bundleRevision) + 1}';

  /// 자동 탐색 결과를 바꾼다(Steam 설치 제거 · 재설치 흉내).
  set autoGameDirAvailable(bool value) => _autoAvailable = value;

  /// 백엔드 재시작: 진행 중 작업은 사라지고 되살리지 않는다.
  void handleBackendRestart() {
    _timer?.cancel();
    _timer = null;
    _job = null;
    _cancelRequested = false;
    _generation = 0;
    _restarts += 1;
    _filter.reset();
  }

  String _jobId(int generation) =>
      'f2d${_restarts.toRadixString(16).padLeft(5, '0')}'
      '${generation.toRadixString(16).padLeft(24, '0')}';

  static _MockCache _fullCache(String revision) =>
      (bundleRevision: revision, icons: 12, sprites: 3, fonts: 1, failed: 0);

  static _MockCache _partialCache(String revision) =>
      (bundleRevision: revision, icons: 10, sprites: 3, fonts: 1, failed: 2);

  AssetPrepareJob _initialResult(
    AssetPrepareJobState state,
    int available,
    int failed,
  ) => AssetPrepareJob(
    jobId: 'f2dfffff${'1'.padLeft(24, '0')}',
    generation: 1,
    sequence: 6,
    state: state,
    stage: AssetPrepareStage.complete,
    done: 1,
    total: 1,
    created: available,
    available: available,
    reused: 0,
    failed: failed,
    reasonCodes: failed > 0
        ? const [AssetPrepareReasonCode.assetsMissing]
        : const [],
  );

  AssetGameDir _identity(String path, AssetGameDirSource source) {
    final reason =
        gameDirReasons[path] ??
        (path == mockAssetAutoGameDir || validGameDirs.contains(path)
            ? null
            : AssetGameDirReason.gameDirNotFound);
    final catalogRead =
        reason == null ||
        reason == AssetGameDirReason.bundleRevisionMissing ||
        reason == AssetGameDirReason.bundleRevisionInvalid ||
        reason == AssetGameDirReason.bundleRevisionMismatch;
    return AssetGameDir(
      path: path,
      source: source,
      valid: reason == null,
      reason: reason,
      catalogSha256: catalogRead ? mockAssetCatalogSha256 : null,
      bundleRevision: reason == null ? _bundleRevision : null,
    );
  }

  AssetGameDir _game() {
    final user = _userPath;
    if (user != null) return _identity(user, AssetGameDirSource.user);
    if (_autoAvailable) {
      return _identity(mockAssetAutoGameDir, AssetGameDirSource.auto);
    }
    return const AssetGameDir(
      path: null,
      source: AssetGameDirSource.none,
      valid: false,
      reason: AssetGameDirReason.gameDirNotFound,
      catalogSha256: null,
      bundleRevision: null,
    );
  }

  AssetCacheStatus _cacheStatus(AssetGameDir game) {
    AssetCacheStatus empty(AssetCacheState state) => AssetCacheStatus(
      state: state,
      catalogSha256: null,
      bundleRevision: null,
      icons: 0,
      sprites: 0,
      fonts: 0,
      failed: null,
    );
    if (!game.valid) return empty(AssetCacheState.unknown);
    final cache = _cache;
    if (cache == null) return empty(AssetCacheState.missing);
    if (cache.bundleRevision != game.bundleRevision) {
      return empty(AssetCacheState.stale);
    }
    return AssetCacheStatus(
      state: cache.failed > 0 ? AssetCacheState.partial : AssetCacheState.ready,
      catalogSha256: game.catalogSha256,
      bundleRevision: game.bundleRevision,
      icons: cache.icons,
      sprites: cache.sprites,
      fonts: cache.fonts,
      failed: cache.failed,
    );
  }

  AssetNativeStatus _nativeStatus() => switch (nativeCatalog) {
    MockNativeCatalog.ready => AssetNativeStatus(
      state: AssetNativeState.ready,
      required: mockNativeRequired,
      available: mockNativeRequired,
      missing: 0,
      generated: 0,
    ),
    MockNativeCatalog.partial => AssetNativeStatus(
      state: AssetNativeState.partial,
      required: mockNativeRequired,
      available: mockNativePartialAvailable,
      missing: mockNativeRequired - mockNativePartialAvailable,
      generated: mockNativePartialGenerated,
    ),
    MockNativeCatalog.unknown => const AssetNativeStatus.unknown(),
  };

  AssetPlanaStatus? _planaStatus() => switch (planaAssets) {
    MockPlanaAssets.none => null,
    MockPlanaAssets.ready => const AssetPlanaStatus(
      state: AssetPlanaState.ready,
      required: 2,
      available: 2,
      failed: 0,
      reason: 'ready',
      sourcePinId: mockPlanaSourcePinId,
    ),
    // 설치본 원본을 찾지 못한 준비 뒤에도 pointer가 없어 이유는 `assets_not_prepared`다(backend `plana_assets.status`).
    MockPlanaAssets.missing || MockPlanaAssets.notPrepared => AssetPlanaStatus(
      state: AssetPlanaState.missing,
      required: 2,
      available: 0,
      failed: null,
      reason: _game().valid ? 'assets_not_prepared' : 'installation_missing',
      sourcePinId: mockPlanaSourcePinId,
    ),
    MockPlanaAssets.installationChanged => AssetPlanaStatus(
      state: AssetPlanaState.missing,
      required: 2,
      available: 0,
      failed: null,
      reason: _game().valid ? 'installation_changed' : 'installation_missing',
      sourcePinId: mockPlanaSourcePinId,
    ),
    MockPlanaAssets.pinMismatch => const AssetPlanaStatus(
      state: AssetPlanaState.pinMismatch,
      required: 2,
      available: 0,
      failed: 2,
      reason: 'installed_source_mismatch',
      sourcePinId: mockPlanaSourcePinId,
    ),
  };

  AssetPrepareStatus _status() {
    final game = _game();
    return AssetPrepareStatus(
      native: _nativeStatus(),
      plana: _planaStatus(),
      gameDir: game,
      cache: _cacheStatus(game),
      busy: busy,
      scannerBusy: _scannerActive(),
      job: _job,
      lastResult: _lastResult,
      metadata: const AssetPrepareMetadata(
        dataVersionId: null,
        dataSnapshotSha256: null,
        steamBundleRevision: null,
        steamMatchesSnapshot: null,
      ),
    );
  }

  void _acquire() {
    if (_closed) {
      throw _error(
        'asset_prepare_unavailable',
        'asset preparation service is closed',
      );
    }
    if (_scannerActive()) {
      throw _error(
        'scanner_busy',
        'another scanner or asset preparation operation is active',
      );
    }
    if (busy) {
      throw _error(
        'asset_prepare_busy',
        'another scanner or asset preparation operation is active',
      );
    }
  }

  AssetPrepareJob _require(AssetPrepareJobRef ref) {
    final job = _job;
    if (job == null || !ref.matches(job)) {
      throw _error(
        'asset_prepare_job_not_found',
        'asset preparation job was not found',
      );
    }
    return job;
  }

  Future<AssetPrepareJob> _snapshotOf(AssetPrepareJobRef ref) async =>
      _require(ref);

  void _emit(AssetPrepareEventKind kind) {
    final job = _copyJob(_job!, sequence: _job!.sequence + 1, keepTotal: true);
    _job = job;
    if (kind == AssetPrepareEventKind.progress && _dropProgress > 0) {
      _dropProgress -= 1;
      return;
    }
    _filter.add(AssetPrepareEvent(kind: kind, job: job));
  }

  void _schedule(List<void Function()> steps) {
    if (steps.isEmpty) return;
    _timer = Timer(step, () {
      _timer = null;
      if (_closed || _job == null) return;
      if (_cancelRequested) {
        _finish(AssetPrepareJobState.cancelled, null, const [
          AssetPrepareReasonCode.cancelled,
        ]);
        return;
      }
      steps.first();
      if (_job != null && !_job!.state.isTerminal) _schedule(steps.sublist(1));
    });
  }

  void _progress(AssetPrepareStage stage, int done, int? total) {
    _job = _copyJob(_job!, stage: stage, done: done, total: total);
    _emit(AssetPrepareEventKind.progress);
  }

  void _finish(
    AssetPrepareJobState state,
    ({int? created, int available, int? reused, int? failed})? counts,
    List<AssetPrepareReasonCode> reasons,
  ) {
    _job = _copyJob(
      _job!,
      state: state,
      stage: AssetPrepareStage.complete,
      keepTotal: true,
      counts:
          counts ?? (created: null, available: 0, reused: null, failed: null),
      reasonCodes: reasons,
    );
    _cancelRequested = false;
    _lastResult = _copyJob(
      _job!,
      sequence: _job!.sequence + 1,
      keepTotal: true,
    );
    _emit(AssetPrepareEventKind.terminal);
  }

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => _filter.events;

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async => _status();

  @override
  Future<AssetPrepareStatus> setAssetGameDir(String? path) async {
    final request = AssetGameDirRequest(path);
    _acquire();
    final value = request.path;
    if (value != null) {
      final game = _identity(value, AssetGameDirSource.user);
      if (!game.valid) {
        throw _error('invalid_game_dir', 'game folder is invalid', {
          'reason': game.reason!.wireName,
        });
      }
    }
    _userPath = value;
    return _status();
  }

  @override
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  }) async {
    _acquire();
    if (scope == AssetPrepareScope.plana &&
        planaAssets == MockPlanaAssets.none) {
      throw _error(
        'asset_prepare_unavailable',
        'Plana preparation is unavailable',
      );
    }
    final game = _game();
    if (!game.valid) {
      throw _error('invalid_game_dir', 'game folder is invalid', {
        'reason': game.reason!.wireName,
      });
    }
    startedScopes.add(scope);
    if (scope == AssetPrepareScope.plana) return _startPlana();
    _filter.beginStart();
    final ref = AssetPrepareJobRef(
      jobId: _jobId(_generation + 1),
      generation: ++_generation,
    );
    _job = AssetPrepareJob.started(ref);
    _cancelRequested = false;
    final revision = game.bundleRevision!;
    final previous = _cache;
    final cacheHit =
        previous != null &&
        previous.bundleRevision == revision &&
        previous.failed == 0;
    // F2N: 시작 때의 native 값. partial이면 fonts(또는 캐시 확인) 뒤 catalog 단계를 거치고 native_assets_missing을 덧붙인다.
    final nativePartial = nativeCatalog == MockNativeCatalog.partial;
    final catalogSteps = <void Function()>[
      if (nativePartial) ...[
        () => _progress(AssetPrepareStage.catalog, 0, mockNativeCatalogEntries),
        () => _progress(
          AssetPrepareStage.catalog,
          mockNativeCatalogEntries,
          mockNativeCatalogEntries,
        ),
      ],
    ];
    // X2AA: 시작 때의 plana 값. none이 아니면 추출 뒤(catalog 앞) plana 단계를 거친다.
    final plana = planaAssets;
    // PA1: 아직 준비하지 않았거나 설치가 바뀐 그림도 전체 준비의 plana 단계가 만든다.
    final planaReady =
        plana == MockPlanaAssets.ready ||
        plana == MockPlanaAssets.notPrepared ||
        plana == MockPlanaAssets.installationChanged;
    final planaWasReady = plana == MockPlanaAssets.ready;
    final planaReason = switch (plana) {
      MockPlanaAssets.missing => AssetPrepareReasonCode.planaAssetsMissing,
      MockPlanaAssets.pinMismatch => AssetPrepareReasonCode.planaPinMismatch,
      _ => null,
    };
    final planaSteps = <void Function()>[
      if (plana != MockPlanaAssets.none)
        () => _progress(AssetPrepareStage.plana, 0, 2),
      if (planaReady) ...[
        () => _progress(AssetPrepareStage.plana, 1, 2),
        () => _progress(AssetPrepareStage.plana, 2, 2),
      ],
    ];
    // 추출 결과(F2 수)에 plana 두 파일을 더하고 plana · native 사유를 덧붙인다. 추출이 다 됐으면 plana · native 때문에
    // partial이 된다.
    void finishExtraction(
      ({int? created, int available, int? reused, int? failed}) counts,
      List<AssetPrepareReasonCode> reasons,
    ) {
      final planaCreated = planaReady && !(cacheHit && planaWasReady) ? 2 : 0;
      final planaReused = planaReady && cacheHit && planaWasReady ? 2 : 0;
      if (planaReady) planaAssets = MockPlanaAssets.ready;
      final planaFailed = planaReason == null ? 0 : 2;
      final created = counts.created;
      final reused = counts.reused;
      final failed = counts.failed;
      _finish(
        nativePartial || planaReason != null || reasons.isNotEmpty
            ? AssetPrepareJobState.partial
            : AssetPrepareJobState.succeeded,
        (
          created: created == null ? null : created + planaCreated,
          available: counts.available + (planaReady ? 2 : 0),
          reused: reused == null ? null : reused + planaReused,
          failed: failed == null ? null : failed + planaFailed,
        ),
        [
          ...reasons,
          ?planaReason,
          if (nativePartial) AssetPrepareReasonCode.nativeAssetsMissing,
        ],
      );
    }

    if (cacheHit) {
      final available = previous.icons + previous.sprites + previous.fonts;
      _schedule([
        () => _progress(AssetPrepareStage.validating, 0, null),
        ...planaSteps,
        ...catalogSteps,
        () => finishExtraction((
          created: 0,
          available: available,
          reused: available,
          failed: 0,
        ), const []),
      ]);
    } else {
      _schedule([
        () => _progress(AssetPrepareStage.validating, 0, null),
        () => _progress(AssetPrepareStage.icons, 0, 2),
        () => _progress(AssetPrepareStage.icons, 2, 2),
        () {
          if (_failNext) {
            _failNext = false;
            _finish(AssetPrepareJobState.failed, null, const [
              AssetPrepareReasonCode.assetExtractFailed,
            ]);
            return;
          }
          _progress(AssetPrepareStage.sprites, 1, null);
        },
        () => _progress(AssetPrepareStage.fonts, 1, 1),
        ...planaSteps,
        ...catalogSteps,
        () {
          if (_partialNext) {
            _partialNext = false;
            _cache = _partialCache(revision);
            finishExtraction(
              (created: 14, available: 14, reused: 0, failed: 2),
              const [AssetPrepareReasonCode.assetsMissing],
            );
            return;
          }
          // partial 재시도는 있던 파일을 다시 쓰고 빠진 것만 새로 만든다.
          final reused =
              previous != null &&
                  previous.bundleRevision == revision &&
                  previous.failed > 0
              ? previous.icons + previous.sprites + previous.fonts
              : 0;
          _cache = _fullCache(revision);
          finishExtraction((
            created: 16 - reused,
            available: 16,
            reused: reused,
            failed: 0,
          ), const []);
        },
      ]);
    }
    _filter.endStart(ref);
    return ref;
  }

  /// PA1 프라나 범위: plana 단계(0/2 →)만 거쳐 [planaScopeOutcome]대로 끝난다. 인식 캐시 · native는 보지 않는다.
  AssetPrepareJobRef _startPlana() {
    _filter.beginStart();
    final ref = AssetPrepareJobRef(
      jobId: _jobId(_generation + 1),
      generation: ++_generation,
    );
    _job = AssetPrepareJob.started(ref, scope: AssetPrepareScope.plana);
    _cancelRequested = false;
    final outcome = planaScopeOutcome;
    final wasReady = planaAssets == MockPlanaAssets.ready;
    void failWith(AssetPrepareReasonCode reason, MockPlanaAssets? next) {
      _job = _copyJob(_job!, done: 2, total: 2);
      if (next != null) planaAssets = next;
      _finish(
        AssetPrepareJobState.failed,
        (created: 0, available: 0, reused: 0, failed: 2),
        [reason],
      );
    }

    _schedule([
      () => _progress(AssetPrepareStage.plana, 0, 2),
      ...switch (outcome) {
        MockPlanaScopeOutcome.succeeds => [
          () => _progress(AssetPrepareStage.plana, 1, 2),
          () => _progress(AssetPrepareStage.plana, 2, 2),
          () {
            planaAssets = MockPlanaAssets.ready;
            _finish(AssetPrepareJobState.succeeded, (
              created: wasReady ? 0 : 2,
              available: 2,
              reused: wasReady ? 2 : 0,
              failed: 0,
            ), const []);
          },
        ],
        MockPlanaScopeOutcome.pinMismatch => [
          () => failWith(
            AssetPrepareReasonCode.planaPinMismatch,
            MockPlanaAssets.pinMismatch,
          ),
        ],
        MockPlanaScopeOutcome.assetsMissing => [
          () => failWith(AssetPrepareReasonCode.planaAssetsMissing, null),
        ],
      },
    ]);
    _filter.endStart(ref);
    return ref;
  }

  @override
  Future<AssetPrepareCancelResult> cancelAssetPreparation(
    AssetPrepareJobRef job,
  ) async {
    final current = _require(job);
    final active = !current.state.isTerminal;
    if (active) {
      _cancelRequested = true;
      _job = _copyJob(
        current,
        state: AssetPrepareJobState.cancelling,
        keepTotal: true,
      );
    }
    return AssetPrepareCancelResult(job: job, cancelRequested: active);
  }

  @override
  Future<AssetPrepareJob> assetPrepareSnapshot(AssetPrepareJobRef job) async {
    final snapshot = _require(job);
    _filter.adopt(snapshot);
    return snapshot;
  }

  Future<void> dispose() async {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    await _filter.close();
  }
}
