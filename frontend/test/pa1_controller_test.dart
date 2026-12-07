// PA1 자동 준비 컨트롤러(contracts/asset-preparation-v1.md "Automatic-start consumer policy (CF)").
// - 자격 표([planaAutoCheck]): missing + assets_not_prepared · installation_changed만, 다른 reason 6종 · ready · pin_mismatch ·
//   구운 자료 없음 · 설치 없음 · pin 모름 · 첫 실행 열림 · 기본 준비 안 끝남 · 전체 준비 plana 실패 · busy.
// - identity 1회(앱 재시작 = 새 컨트롤러 + 같은 파일), 기록 상한 16, 망가진 파일, 경로 원문 0.
// - busy → 예약 풀림 → idle 전환에서 시작(타이머 반복 0), 실패 · 취소 뒤 자동 재시도 0, 수동 재시도, 응답 잃음 → status 확인,
//   취소 응답 뒤에도 busy, 성공 뒤 plana status 다시 읽음, `{}` 대신 0.
// 사용자 폴더는 시험마다 임시 폴더(실제 `%LOCALAPPDATA%\BA Planner` 0 — 마지막 시험이 확인한다).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/plana_assets_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_controller.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_record.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _pin = '5f2b8c1d9e0a4b3c7d6e5f4a3b2c1d0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a5b4c';
const _catalog =
    '0b6cc9486b251fc25a063376c8759aaf2a88d9f254de1a03fae427308e00dd99';
const _gamePath = r'C:\Synthetic\Steam\steamapps\common\BlueArchive';

AssetPrepareStatus _status({
  AssetPlanaState? plana = AssetPlanaState.missing,
  String? reason = 'assets_not_prepared',
  String? pin = _pin,
  bool valid = true,
  String? path = _gamePath,
  String? catalog = _catalog,
  String? revision = '123',
  AssetCacheState cache = AssetCacheState.ready,
  bool busy = false,
  bool scannerBusy = false,
  AssetPrepareJob? job,
  AssetPrepareJob? lastResult,
}) => AssetPrepareStatus(
  gameDir: AssetGameDir(
    path: path,
    source: AssetGameDirSource.auto,
    valid: valid,
    reason: valid ? null : AssetGameDirReason.gameDirNotFound,
    catalogSha256: catalog,
    bundleRevision: revision,
  ),
  cache: AssetCacheStatus(
    state: cache,
    catalogSha256: null,
    bundleRevision: null,
    icons: 0,
    sprites: 0,
    fonts: 0,
    failed: null,
  ),
  busy: busy,
  scannerBusy: scannerBusy,
  job: job,
  lastResult: lastResult,
  metadata: const AssetPrepareMetadata(
    dataVersionId: null,
    dataSnapshotSha256: null,
    steamBundleRevision: null,
    steamMatchesSnapshot: null,
  ),
  plana: plana == null
      ? null
      : AssetPlanaStatus(
          state: plana,
          required: 2,
          available: plana == AssetPlanaState.ready ? 2 : 0,
          failed: plana == AssetPlanaState.pinMismatch ? 2 : null,
          reason: reason,
          sourcePinId: pin,
        ),
);

AssetPrepareJob _planaJob(
  AssetPrepareJobRef ref, {
  int sequence = 1,
  AssetPrepareJobState state = AssetPrepareJobState.running,
  int done = 0,
  List<AssetPrepareReasonCode> reasons = const [],
}) {
  final terminal = state.isTerminal;
  final ok = state == AssetPrepareJobState.succeeded;
  final failed = state == AssetPrepareJobState.failed;
  return AssetPrepareJob(
    jobId: ref.jobId,
    generation: ref.generation,
    sequence: sequence,
    state: state,
    stage: terminal ? AssetPrepareStage.complete : AssetPrepareStage.plana,
    done: done,
    total: 2,
    created: ok ? 2 : (failed ? 0 : null),
    available: ok ? 2 : 0,
    reused: ok || failed ? 0 : null,
    failed: ok ? 0 : (failed ? 2 : null),
    reasonCodes: reasons,
    unit: AssetPrepareUnit.files,
    scope: AssetPrepareScope.plana,
  );
}

AssetPrepareJob _fullJob(
  String id, {
  AssetPrepareJobState state = AssetPrepareJobState.running,
  List<AssetPrepareReasonCode> reasons = const [],
}) => AssetPrepareJob(
  jobId: id,
  generation: 1,
  sequence: state.isTerminal ? 6 : 1,
  state: state,
  stage: state.isTerminal
      ? AssetPrepareStage.complete
      : AssetPrepareStage.icons,
  done: 0,
  total: null,
  created: null,
  available: 0,
  reused: null,
  failed: null,
  reasonCodes: reasons,
);

/// 상태 · start 결과를 시험이 정하는 가짜 서비스.
class _Script implements AssetPreparationService {
  _Script(this.status);

  AssetPrepareStatus status;
  final StreamController<AssetPrepareEvent> events =
      StreamController.broadcast();
  final List<AssetPrepareScope> starts = [];
  int statusReads = 0;
  int cancels = 0;

  /// 다음 start 결과(없으면 새 작업을 받아들인다).
  Object? Function()? nextStart;
  int _generation = 0;

  AssetPrepareJobRef? lastRef;

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => events.stream;

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async {
    statusReads++;
    return status;
  }

  @override
  Future<AssetPrepareStatus> setAssetGameDir(String? path) =>
      throw UnimplementedError();

  @override
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  }) async {
    starts.add(scope);
    final next = nextStart;
    nextStart = null;
    final result = next?.call();
    if (result is Object && result is! AssetPrepareJobRef) throw result;
    final ref =
        (result as AssetPrepareJobRef?) ??
        AssetPrepareJobRef(
          jobId: 'a${(++_generation).toRadixString(16).padLeft(31, '0')}',
          generation: _generation,
        );
    lastRef = ref;
    return ref;
  }

  @override
  Future<AssetPrepareCancelResult> cancelAssetPreparation(
    AssetPrepareJobRef job,
  ) async {
    cancels++;
    return AssetPrepareCancelResult(job: job, cancelRequested: true);
  }

  @override
  Future<AssetPrepareJob> assetPrepareSnapshot(AssetPrepareJobRef job) async =>
      status.job!;

  void emit(AssetPrepareJob job) => events.add(
    AssetPrepareEvent(
      kind: job.state.isTerminal
          ? AssetPrepareEventKind.terminal
          : AssetPrepareEventKind.progress,
      job: job,
    ),
  );
}

class _Plana implements PlanaAssetsService {
  int reads = 0;
  PlanaAssetsState state = PlanaAssetsState.ready;

  @override
  Future<PlanaAssetsStatus> planaAssetsStatus() async {
    reads++;
    return PlanaAssetsStatus(
      state: state,
      reason: state == PlanaAssetsState.ready ? 'ready' : 'assets_not_prepared',
      sourcePinId: _pin,
      bundle: null,
      texture: null,
    );
  }
}

class _Busy extends BackendRemoteException {
  _Busy(String code) : super(code: code, message: code);
}

Future<void> _settle() => pumpEventQueue(times: 40);

/// 완료 대기(파일 입출력이 끝날 때까지 — 고정 시간 대기가 아니다).
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('timed out waiting for the condition');
}

AppServiceState _connection(BackendConnection connection) => AppServiceState(
  connection: connection,
  scanPhase: ScanPhase.idle,
  imageLoadState: ImageLoadState.loaded,
  studentCount: 0,
  inventoryItemCount: 0,
  hasData: true,
  scanAvailable: true,
  useLongNames: false,
  hasMissingMetadata: false,
);

void main() {
  late Directory temp;
  late PlanaAutoAttemptFile file;

  /// 논리 시험의 기록(같은 저장소 = 같은 파일 — 앱 재시작은 새 컨트롤러 + 이 저장소).
  late MemoryPlanaAutoAttemptStore record;
  final logs = <String>[];

  setUp(() {
    temp = Directory.systemTemp.createTempSync('ba_planner_pa1_');
    file = PlanaAutoAttemptFile.resolve({planaAutoUserDirVariable: temp.path})!;
    record = MemoryPlanaAutoAttemptStore();
    logs.clear();
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  PlanaAutoController controller(
    _Script service, {
    PlanaAssetsService? plana,
    PlanaAutoAttemptStore? store,
    ValueListenable<AppServiceState>? appState,
    FirstRunLaunch launch = FirstRunLaunch.off,
    Future<bool?> Function()? hasAccount,
  }) {
    final value = PlanaAutoController(
      service,
      planaAssets: plana,
      appState: appState,
      store: store ?? record,
      firstRunLaunch: launch,
      hasAccount: hasAccount,
      log: logs.add,
    );
    addTearDown(value.dispose);
    return value;
  }

  group('자격 표', () {
    test('missing + assets_not_prepared · installation_changed만 시작한다', () {
      expect(planaAutoCheck(_status()).eligible, isTrue);
      expect(
        planaAutoCheck(_status(reason: 'installation_changed')).eligible,
        isTrue,
      );
      for (final reason in const [
        'bundle_missing',
        'installation_missing',
        'cache_invalid',
        'cache_unowned',
        'preparation_failed',
        'cancelled',
      ]) {
        expect(
          planaAutoCheck(_status(reason: reason)).skip,
          'reason_$reason',
          reason: reason,
        );
      }
      final cases = <String, (AssetPrepareStatus?, String)>{
        'status 없음': (null, PlanaAutoSkip.statusUnread),
        'ready': (
          _status(plana: AssetPlanaState.ready, reason: 'ready'),
          PlanaAutoSkip.ready,
        ),
        'pin_mismatch': (
          _status(
            plana: AssetPlanaState.pinMismatch,
            reason: 'installed_source_mismatch',
          ),
          PlanaAutoSkip.pinMismatch,
        ),
        '구운 자료 없음': (_status(plana: null), PlanaAutoSkip.bundleAbsent),
        '설치 없음': (
          _status(valid: false, path: null, catalog: null, revision: null),
          PlanaAutoSkip.installationInvalid,
        ),
        'catalog 모름': (
          _status(catalog: null),
          PlanaAutoSkip.installationUnknown,
        ),
        'pin 모름': (_status(pin: null), PlanaAutoSkip.pinUnknown),
        '기본 준비 missing': (
          _status(cache: AssetCacheState.missing),
          PlanaAutoSkip.baseNotReady,
        ),
        '기본 준비 stale': (
          _status(cache: AssetCacheState.stale),
          PlanaAutoSkip.baseNotReady,
        ),
        '기본 준비 invalid': (
          _status(cache: AssetCacheState.invalid),
          PlanaAutoSkip.baseNotReady,
        ),
        '전체 준비 plana 실패': (
          _status(
            lastResult: _fullJob(
              'b' * 32,
              state: AssetPrepareJobState.partial,
              reasons: const [AssetPrepareReasonCode.planaAssetsMissing],
            ),
          ),
          PlanaAutoSkip.fullPlanaFailed,
        ),
        'status busy': (_status(busy: true), PlanaAutoSkip.busy),
        '스캔 중': (_status(scannerBusy: true), PlanaAutoSkip.busy),
        '작업 진행 중': (_status(job: _fullJob('c' * 32)), PlanaAutoSkip.busy),
      };
      for (final entry in cases.entries) {
        expect(
          planaAutoCheck(entry.value.$1).skip,
          entry.value.$2,
          reason: entry.key,
        );
      }
      expect(
        planaAutoCheck(_status(), firstRunOpen: true).skip,
        PlanaAutoSkip.firstRunOpen,
      );
      expect(
        planaAutoCheck(_status(cache: AssetCacheState.partial)).eligible,
        isTrue,
      );
    });

    test('identity는 경로 대소문자 · 구분자만 다르면 같고, 넷 중 하나가 다르면 다르다', () {
      String id({
        String path = _gamePath,
        String catalog = _catalog,
        String revision = '123',
        String pin = _pin,
      }) => planaAutoIdentity(
        gameDir: path,
        catalogSha256: catalog,
        bundleRevision: revision,
        sourcePinId: pin,
      );
      expect(id(), matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(id(path: '${_gamePath.toUpperCase()}\\'), id());
      expect(id(path: _gamePath.replaceAll(r'\', '/')), id());
      expect(id(revision: '124'), isNot(id()));
      expect(id(catalog: 'e' * 64), isNot(id()));
      expect(id(pin: 'd' * 64), isNot(id()));
      expect(id(path: r'D:\Other'), isNot(id()));
    });
  });

  group('기록', () {
    test('identity당 자동 시작 1회 — 앱 재시작(새 컨트롤러 + 같은 파일)도 다시 보내지 않는다', () async {
      final service = _Script(_status());
      final first = controller(service);
      first.activate();
      await _settle();
      expect(service.starts, [AssetPrepareScope.plana]);
      expect(first.preparing, isTrue);
      expect(first.jobAutomatic, isTrue);
      expect(first.autoStarts.value, 1);
      expect(logs, contains('PLANA_AUTO start'));
      // 실패로 끝남 → idle 전환에서 다시 판단해도 보내지 않는다.
      service.status = _status(lastResult: null);
      service.emit(
        _planaJob(
          service.lastRef!,
          sequence: 2,
          state: AssetPrepareJobState.failed,
          done: 2,
          reasons: const [AssetPrepareReasonCode.planaAssetsMissing],
        ),
      );
      await _settle();
      expect(first.preparing, isFalse);
      expect(first.lastResult!.state, AssetPrepareJobState.failed);
      expect(
        logs,
        contains('PLANA_AUTO done=failed reason=plana_assets_missing'),
      );
      expect(logs, contains('PLANA_AUTO skip=attempted'));
      expect(service.starts, hasLength(1));
      first.dispose();

      final second = controller(_Script(_status()));
      second.activate();
      await _settle();
      expect(second.lastSkip, PlanaAutoSkip.attempted);
      expect((await record.read()), hasLength(1));
    });

    test('다른 identity(게임 업데이트로 revision이 바뀜)면 다시 한 번', () async {
      final service = _Script(_status());
      final value = controller(service);
      value.activate();
      await _settle();
      service.emit(
        _planaJob(
          service.lastRef!,
          sequence: 2,
          state: AssetPrepareJobState.failed,
          done: 2,
          reasons: const [AssetPrepareReasonCode.planaAssetsMissing],
        ),
      );
      await _settle();
      service.status = _status(revision: '124', reason: 'installation_changed');
      await value.refresh();
      await _settle();
      expect(service.starts, hasLength(2));
      expect(await record.read(), hasLength(2));
    });

    test('기록 상한 16 · 망가진 파일은 빈 기록 · 경로 원문 0 · 재시작은 같은 파일', () async {
      final disk = File(file.path);
      final many = [
        for (var i = 0; i < 20; i++) i.toRadixString(16).padLeft(64, '0'),
      ];
      await file.write(many);
      final kept = await file.read();
      expect(kept, many.sublist(4));
      expect(kept, hasLength(planaAutoRecordLimit));

      disk.writeAsStringSync('{not json');
      expect(await file.read(), isEmpty);
      disk.writeAsStringSync(jsonEncode({'format_version': 2, 'attempts': []}));
      expect(await file.read(), isEmpty);
      disk.writeAsStringSync(
        jsonEncode({
          'format_version': 1,
          'attempts': [_gamePath],
        }),
      );
      expect(await file.read(), isEmpty);

      // 망가진 파일 위에서 시작 → 덮어쓴다.
      final service = _Script(_status());
      final value = controller(service, store: file);
      value.activate();
      await _until(() => service.starts.isNotEmpty);
      expect(service.starts, [AssetPrepareScope.plana]);
      final text = disk.readAsStringSync();
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      expect(decoded['format_version'], 1);
      expect(decoded['attempts'], hasLength(1));
      for (final secret in [
        _gamePath,
        _gamePath.toLowerCase(),
        'BlueArchive',
        'bluearchive',
        _catalog,
        _pin,
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      for (final line in logs) {
        expect(line, isNot(contains('BlueArchive')));
        expect(line, isNot(contains(decoded['attempts'][0] as String)));
      }
      value.dispose();

      // 앱 재시작: 새 컨트롤러가 같은 파일을 읽고 보내지 않는다.
      final again = _Script(_status());
      final next = controller(again, store: file);
      next.activate();
      await _until(() => next.lastSkip == PlanaAutoSkip.attempted);
      expect(again.starts, isEmpty);
      expect(disk.parent.path, temp.path);
    });
  });

  group('busy · idle 전환', () {
    test('확실한 busy면 예약을 풀고, 타이머 없이 다음 idle 전환에서 시작한다', () async {
      final service = _Script(_status())
        ..nextStart = () => _Busy('asset_prepare_busy');
      final value = controller(service);
      value.activate();
      await _settle();
      expect(service.starts, hasLength(1));
      expect(value.lastSkip, PlanaAutoSkip.busy);
      expect(logs, contains('PLANA_AUTO deferred=busy'));
      expect(await record.read(), isEmpty, reason: '예약이 풀린다');
      // 시간이 지나도(이벤트 없이) 다시 보내지 않는다.
      for (var i = 0; i < 5; i++) {
        await _settle();
      }
      expect(service.starts, hasLength(1));
      expect(service.statusReads, 1);

      // 다른 준비 작업의 진행 · 끝(idle 전환) → status → 시작.
      service.emit(_fullJob('e' * 32));
      await _settle();
      expect(value.busy, isTrue);
      service.emit(_fullJob('e' * 32, state: AssetPrepareJobState.succeeded));
      await _settle();
      expect(service.starts, hasLength(2));
      expect(value.preparing, isTrue);
      expect(await record.read(), hasLength(1));
    });

    test('scanner_busy도 같다 — 스캔 terminal 이벤트 대신 연결됨도 idle 전환', () async {
      final state = ValueNotifier(_connection(BackendConnection.connected));
      addTearDown(state.dispose);
      final service = _Script(_status())
        ..nextStart = () => _Busy('scanner_busy');
      final value = controller(service, appState: state);
      value.activate();
      await _settle();
      expect(service.starts, hasLength(1));
      expect(await record.read(), isEmpty);
      state.value = _connection(BackendConnection.disconnected);
      await _settle();
      expect(value.loaded, isFalse);
      state.value = _connection(BackendConnection.connected);
      await _settle();
      expect(service.starts, hasLength(2));
      expect(value.preparing, isTrue);
    });

    test('status가 busy면 보내지 않는다(예약 0)', () async {
      final service = _Script(_status(busy: true, job: _fullJob('f' * 32)));
      final value = controller(service);
      value.activate();
      await _settle();
      expect(service.starts, isEmpty);
      expect(value.lastSkip, PlanaAutoSkip.busy);
      expect(await record.read(), isEmpty);
    });
  });

  group('끝 · 재시도', () {
    test('취소 응답 뒤에도 terminal까지 busy, 취소 뒤 자동 재시도 0, 수동은 된다', () async {
      final service = _Script(_status());
      final value = controller(service);
      value.activate();
      await _settle();
      final ref = service.lastRef!;
      expect(await value.cancel(), isTrue);
      expect(value.busy, isTrue);
      expect(value.preparing, isTrue);
      expect(value.cancelRequested, isTrue);
      await _settle();
      expect(value.busy, isTrue, reason: '취소 요청만으로 idle이 아니다');
      service.emit(
        _planaJob(
          ref,
          sequence: 2,
          state: AssetPrepareJobState.cancelled,
          reasons: const [AssetPrepareReasonCode.cancelled],
        ),
      );
      await _settle();
      expect(value.busy, isFalse);
      expect(value.lastResult!.state, AssetPrepareJobState.cancelled);
      expect(service.starts, hasLength(1), reason: '자동 재시도 0');
      final before = await record.read();

      expect(value.canStartManual, isTrue);
      expect(await value.startManual(), isTrue);
      expect(service.starts, [
        AssetPrepareScope.plana,
        AssetPrepareScope.plana,
      ]);
      expect(value.jobAutomatic, isFalse);
      expect(value.autoStarts.value, 1, reason: '수동은 구석 알림 0');
      expect(await record.read(), before, reason: '자동 기록은 그대로');
    });

    test('성공하면 plana.assets.status를 다시 읽어 ready를 확인한다', () async {
      final service = _Script(_status());
      final plana = _Plana();
      final value = controller(service, plana: plana);
      value.activate();
      await _settle();
      final ref = service.lastRef!;
      service.emit(_planaJob(ref, sequence: 1));
      service.emit(_planaJob(ref, sequence: 2, done: 1));
      await _settle();
      expect(value.job!.done, 1);
      service.status = _status(plana: AssetPlanaState.ready, reason: 'ready');
      service.emit(
        _planaJob(
          ref,
          sequence: 3,
          state: AssetPrepareJobState.succeeded,
          done: 2,
        ),
      );
      await _settle();
      expect(plana.reads, 1);
      expect(value.planaReady, isTrue);
      expect(logs, contains('PLANA_AUTO done=succeeded'));
      expect(logs, contains('PLANA_AUTO plana=ready'));
      expect(value.lastSkip, PlanaAutoSkip.ready);
      expect(service.starts, everyElement(AssetPrepareScope.plana));
    });

    test('응답을 잃으면 status로 확인한다 — 받아들여졌으면 예약을 두고 붙는다', () async {
      final service = _Script(_status());
      late AssetPrepareJobRef accepted;
      service.nextStart = () {
        accepted = AssetPrepareJobRef(jobId: 'd' * 32, generation: 7);
        service.status = _status(
          busy: true,
          job: _planaJob(accepted, sequence: 1),
        );
        return TimeoutException('lost');
      };
      final value = controller(service);
      value.activate();
      await _settle();
      expect(logs, contains('PLANA_AUTO lost_response'));
      expect(value.preparing, isTrue);
      expect(value.jobRef, accepted);
      expect(value.jobAutomatic, isTrue);
      expect(await record.read(), hasLength(1));
      expect(service.starts, hasLength(1));
    });

    test('응답을 잃고 status에 작업이 없으면 예약을 풀고 다음 idle 전환을 기다린다', () async {
      final service = _Script(_status())
        ..nextStart = () => const FormatException('garbled');
      final value = controller(service);
      value.activate();
      await _settle();
      expect(logs, contains('PLANA_AUTO lost_response'));
      expect(value.preparing, isFalse);
      expect(await record.read(), isEmpty);
      expect(service.starts, hasLength(1));
      expect(service.statusReads, 2, reason: '확인 한 번 — 재시도 루프 0');
    });

    test('계약 거절(invalid_game_dir · unavailable)은 예약을 두고 자동 재시도 0', () async {
      final service = _Script(_status())
        ..nextStart = () => _Busy('asset_prepare_unavailable');
      final value = controller(service);
      value.activate();
      await _settle();
      expect(value.startError, AssetPrepareErrorCode.unavailable);
      expect(await record.read(), hasLength(1));
      await value.refresh();
      await _settle();
      expect(service.starts, hasLength(1));
      expect(value.lastSkip, PlanaAutoSkip.attempted);
    });

    test('`{}`로 대신하지 않는다 — 모든 start가 plana 범위', () async {
      final service = _Script(_status())
        ..nextStart = () => _Busy('invalid_game_dir');
      final value = controller(service);
      value.activate();
      await _settle();
      await value.startManual();
      await _settle();
      expect(service.starts, isNotEmpty);
      expect(service.starts, everyElement(AssetPrepareScope.plana));
    });
  });

  group('첫 실행', () {
    test('첫 실행 모달이 열린 동안 멈추고, 닫히면 다시 판단한다', () async {
      final service = _Script(_status());
      final value = controller(service);
      final holder = Object();
      value.hold(holder);
      value.activate();
      await _settle();
      expect(value.lastSkip, PlanaAutoSkip.firstRunOpen);
      expect(service.starts, isEmpty);
      value.release(holder);
      await _settle();
      expect(service.starts, [AssetPrepareScope.plana]);
    });

    test('앱 시작 때 첫 실행이 뜰 사용자(계정 없음 · 읽기 실패 · full)면 시작하지 않는다', () async {
      for (final (launch, account) in <(FirstRunLaunch, bool?)>[
        (FirstRunLaunch.auto, false),
        (FirstRunLaunch.auto, null),
        (FirstRunLaunch.full, true),
      ]) {
        final service = _Script(_status());
        final value = controller(
          service,
          launch: launch,
          hasAccount: () async => account,
        );
        value.activate();
        await _settle();
        expect(value.lastSkip, PlanaAutoSkip.firstRunOpen, reason: '$launch');
        expect(service.starts, isEmpty);
      }
      final service = _Script(_status());
      final value = controller(
        service,
        launch: FirstRunLaunch.auto,
        hasAccount: () async => true,
      );
      value.activate();
      await _settle();
      expect(service.starts, [AssetPrepareScope.plana]);
    });
  });

  test('실제 사용자 폴더에 기록이 생기지 않는다', () {
    expect(PlanaAutoAttemptFile.resolve(), isNull);
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) return;
    final real = File(
      '$local${Platform.pathSeparator}BA Planner${Platform.pathSeparator}'
      'v7${Platform.pathSeparator}$planaAutoRecordFileName',
    );
    expect(real.existsSync(), isFalse);
  });
}
