// PA1 서비스(XB R8 `assets.prepare.start {"scope":"plana"}`): 가짜 JSONL 프로세스로 wire를, Mock으로 프라나 범위 시나리오를 본다.
// - start: 프라나는 정확히 `{"scope":"plana"}`, 전체는 `{}` 그대로. 요청 검사는 null · "all" · 다른 값 · 다른 키를 거부한다.
// - job · snapshot · event · status `last_result`의 선택 키 `scope`("plana"만)와 프라나 작업 모양(plana → complete · files ·
//   total 2 · partial 없음 · 0/2 수).
// - Mock 프라나 범위: 성공 · pin_mismatch · plana_assets_missing · busy · 취소, 기본 Mock은 그대로.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _jobId = 'bafb93c56923472e9473be277ae35cd3';
const _pin = '5f2b8c1d9e0a4b3c7d6e5f4a3b2c1d0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a5b4c';

Map<String, dynamic> _planaJob({
  int sequence = 1,
  String state = 'running',
  String stage = 'plana',
  int done = 0,
  int? total = 2,
  int? created,
  int available = 0,
  int? reused,
  int? failed,
  List<String> reasons = const [],
  Object? scope = 'plana',
  bool withScope = true,
}) => {
  'job_id': _jobId,
  'generation': 1,
  'sequence': sequence,
  'state': state,
  'stage': stage,
  'done': done,
  'total': total,
  'unit': 'files',
  'created': created,
  'available': available,
  'reused': reused,
  'failed': failed,
  'reason_codes': reasons,
  if (withScope) 'scope': scope,
};

Map<String, dynamic> _succeeded({int sequence = 4}) => _planaJob(
  sequence: sequence,
  state: 'succeeded',
  stage: 'complete',
  done: 2,
  created: 2,
  available: 2,
  reused: 0,
  failed: 0,
);

Map<String, dynamic> _status({
  Map<String, dynamic>? job,
  Map<String, dynamic>? lastResult,
  Map<String, dynamic>? plana,
}) => {
  'game_dir': {
    'path': 'Z:/Synthetic/BlueArchive',
    'source': 'user',
    'valid': true,
    'reason': null,
    'catalog_sha256': 'a' * 64,
    'bundle_revision': '123',
  },
  'cache': {
    'state': 'ready',
    'catalog_sha256': 'a' * 64,
    'bundle_revision': '123',
    'icons': 12,
    'sprites': 3,
    'fonts': 1,
    'failed': 0,
  },
  'busy': job != null,
  'scanner_busy': false,
  'job': job,
  'last_result': lastResult,
  'metadata': {
    'data_version_id': null,
    'data_snapshot_sha256': null,
    'steam_bundle_revision': null,
    'steam_matches_snapshot': null,
    'jp_update_required': null,
  },
  'native': {
    'state': 'ready',
    'required': 3046,
    'available': 3046,
    'missing': 0,
    'generated': 0,
  },
  'plana': ?plana,
};

Map<String, dynamic> _planaMissing(String reason) => {
  'format_version': 1,
  'state': 'missing',
  'reason': reason,
  'source_pin_id': _pin,
  'expected_source': null,
  'actual_source': null,
  'required': 2,
  'available': 0,
  'failed': null,
  'bundle': null,
  'texture': null,
  'atlas': null,
};

Future<void> _flush() => Future<void>.delayed(Duration.zero);

class _FakeProcess implements BackendProcessHandle {
  final StreamController<String> stdout = StreamController();
  final StreamController<String> stderr = StreamController();
  final Completer<int> exited = Completer();
  final List<Map<String, dynamic>> requests = [];

  @override
  Stream<String> get stdoutLines => stdout.stream;

  @override
  Stream<String> get stderrLines => stderr.stream;

  @override
  Future<int> get exitCode => exited.future;

  @override
  void writeLine(String line) =>
      requests.add(jsonDecode(line) as Map<String, dynamic>);

  @override
  Future<void> closeInput() async {
    if (!exited.isCompleted) exited.complete(0);
  }

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!exited.isCompleted) exited.complete(-1);
    return true;
  }

  Map<String, dynamic> last(String method) =>
      requests.lastWhere((item) => item['method'] == method);

  void respond(Map<String, dynamic> request, Map<String, dynamic> payload) =>
      stdout.add(
        jsonEncode({
          'protocol': 1,
          'id': request['id'],
          'type': 'response',
          'method': request['method'],
          'payload': payload,
        }),
      );

  void event(Map<String, dynamic> payload) => stdout.add(
    jsonEncode({
      'protocol': 1,
      'type': 'event',
      'method': 'assets.prepare.event',
      'payload': payload,
    }),
  );
}

void main() {
  group('PA1 wire', () {
    late _FakeProcess process;
    late PlanningProtocolClient transport;
    late AssetPreparationProtocolClient client;
    late List<AssetPrepareEvent> accepted;
    late StreamSubscription<AssetPrepareEvent> subscription;

    setUp(() async {
      process = _FakeProcess();
      transport = PlanningProtocolClient(() async => process);
      client = AssetPreparationProtocolClient(transport);
      accepted = [];
      subscription = client.assetPrepareEvents.listen(accepted.add);
      await transport.start();
    });

    tearDown(() async {
      await subscription.cancel();
      await client.dispose();
      await transport.dispose();
    });

    test('프라나 start는 정확히 {"scope":"plana"}, 전체는 {} 그대로', () async {
      final full = client.startAssetPreparation();
      await _flush();
      expect(
        process.last(assetPrepareStartMethod)['payload'],
        <String, dynamic>{},
      );
      process.respond(process.last(assetPrepareStartMethod), {
        'job_id': 'f' * 32,
        'generation': 1,
      });
      await full;

      final plana = client.startAssetPreparation(
        scope: AssetPrepareScope.plana,
      );
      await _flush();
      final request = process.last(assetPrepareStartMethod);
      expect(request['payload'], {'scope': 'plana'});
      expect(jsonEncode(request['payload']), '{"scope":"plana"}');
      process.respond(request, {'job_id': _jobId, 'generation': 2});
      final ref = await plana;
      expect(ref, AssetPrepareJobRef(jobId: _jobId, generation: 2));
    });

    test('프라나 작업 이벤트(진행 0/2 · 1/2 · 끝)를 그대로 읽는다', () async {
      final started = client.startAssetPreparation(
        scope: AssetPrepareScope.plana,
      );
      await _flush();
      process.respond(process.last(assetPrepareStartMethod), {
        'job_id': _jobId,
        'generation': 1,
      });
      await started;
      process.event({'event_kind': 'progress', ..._planaJob(sequence: 1)});
      process.event({
        'event_kind': 'progress',
        ..._planaJob(sequence: 2, done: 1),
      });
      process.event({'event_kind': 'terminal', ..._succeeded(sequence: 3)});
      await _flush();
      await _flush();
      expect(accepted, hasLength(3));
      expect(accepted.every((event) => event.job.planaScope), isTrue);
      expect(accepted[0].job.stage, AssetPrepareStage.plana);
      expect(accepted[0].job.unit, AssetPrepareUnit.files);
      expect(accepted[0].job.total, 2);
      expect(accepted[1].job.done, 1);
      final end = accepted[2];
      expect(end.isTerminal, isTrue);
      expect(end.job.state, AssetPrepareJobState.succeeded);
      expect(end.job.available, 2);
      expect(end.job.created, 2);
      expect(end.toWire()['scope'], 'plana');
    });
  });

  group('PA1 strict shapes', () {
    test('start 요청 검사: {} · {"scope":"plana"}만', () {
      expect(parseAssetPrepareStartPayload(const {}), AssetPrepareScope.full);
      expect(
        parseAssetPrepareStartPayload(const {'scope': 'plana'}),
        AssetPrepareScope.plana,
      );
      for (final bad in <Object?>[
        {'scope': null},
        {'scope': 'all'},
        {'scope': 'Plana'},
        {'scope': 1},
        {'scope': 'plana', 'extra': 1},
        {'other': 'plana'},
        null,
        const [],
      ]) {
        expect(
          () =>
              validateAssetPrepareRequestPayload(assetPrepareStartMethod, bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
      validateAssetPrepareRequestPayload(assetPrepareStartMethod, const {});
      validateAssetPrepareRequestPayload(assetPrepareStartMethod, const {
        'scope': 'plana',
      });
      // status는 여전히 빈 payload만.
      expect(
        () => validateAssetPrepareRequestPayload(assetPrepareStatusMethod, {
          'scope': 'plana',
        }),
        throwsFormatException,
      );
      expect(AssetPrepareScope.full.toStartPayload(), isEmpty);
      expect(AssetPrepareScope.plana.toStartPayload(), {'scope': 'plana'});
    });

    test('job · event의 선택 키 scope: "plana"만 받는다', () {
      final job = AssetPrepareJob.fromWire(_planaJob());
      expect(job.scope, AssetPrepareScope.plana);
      expect(job.toWire()['scope'], 'plana');
      final legacy = AssetPrepareJob.fromWire(
        _planaJob(withScope: false, stage: 'plana'),
      );
      expect(legacy.scope, AssetPrepareScope.full);
      expect(legacy.toWire().containsKey('scope'), isFalse);
      for (final bad in <Object?>[null, 'all', 'full', 1]) {
        expect(
          () => AssetPrepareJob.fromWire(_planaJob(scope: bad)),
          throwsFormatException,
          reason: '$bad',
        );
      }
      expect(
        () => AssetPrepareJob.fromWire({..._planaJob(), 'extra': 1}),
        throwsFormatException,
      );
      final event = AssetPrepareEvent.fromWire({
        'event_kind': 'terminal',
        ..._succeeded(),
      });
      expect(event.job.planaScope, isTrue);
      expect(
        () => AssetPrepareEvent.fromWire({
          'event_kind': 'progress',
          ..._planaJob(scope: 'all'),
        }),
        throwsFormatException,
      );
    });

    test('프라나 작업 모양: plana · complete, files, total 2, partial 없음, 0/2 수', () {
      final cases = <String, Map<String, dynamic>>{
        'stage icons': {..._planaJob(), 'stage': 'icons', 'unit': 'bundles'},
        'stage catalog': {..._planaJob(), 'stage': 'catalog'},
        'partial': _planaJob(
          state: 'partial',
          stage: 'complete',
          done: 2,
          available: 0,
          failed: 2,
          created: 0,
          reused: 0,
        ),
        'total null': _planaJob(total: null),
        'total 3': _planaJob(total: 3),
        'done 3': _planaJob(done: 3),
        'available 1': _planaJob(available: 1),
        'created 1': _planaJob(created: 1),
        'failed 1': _planaJob(failed: 1),
        'unit bundles': {..._planaJob(), 'unit': 'bundles'},
      };
      for (final entry in cases.entries) {
        expect(
          () => AssetPrepareJob.fromWire(entry.value),
          throwsFormatException,
          reason: entry.key,
        );
      }
      final failed = AssetPrepareJob.fromWire(
        _planaJob(
          state: 'failed',
          stage: 'complete',
          done: 2,
          created: 0,
          available: 0,
          reused: 0,
          failed: 2,
          reasons: const ['plana_pin_mismatch'],
        ),
      );
      expect(failed.reasonCodes, [AssetPrepareReasonCode.planaPinMismatch]);
      final cancelled = AssetPrepareJob.fromWire(
        _planaJob(
          state: 'cancelled',
          stage: 'complete',
          reasons: const ['cancelled'],
        ),
      );
      expect(cancelled.created, isNull);
      expect(cancelled.failed, isNull);
    });

    test('status last_result · job의 scope와 plana reason · pin', () {
      final status = AssetPrepareStatus.fromWire(
        _status(
          job: _planaJob(),
          lastResult: _succeeded(),
          plana: _planaMissing('installation_changed'),
        ),
      );
      expect(status.job!.planaScope, isTrue);
      expect(status.lastResult!.planaScope, isTrue);
      expect(status.lastResult!.state, AssetPrepareJobState.succeeded);
      expect(status.plana!.state, AssetPlanaState.missing);
      expect(status.plana!.reason, 'installation_changed');
      expect(status.plana!.sourcePinId, _pin);
      expect(
        () => AssetPrepareStatus.fromWire(
          _status(lastResult: _planaJob(scope: 'all')),
        ),
        throwsFormatException,
      );
      expect(
        isValidAssetPrepareSuccessPayload(
          assetPrepareStatusMethod,
          _status(lastResult: _succeeded()),
        ),
        isTrue,
      );
      expect(
        isValidAssetPreparationProtocolMessage({
          'protocol': 1,
          'id': 'req-1',
          'method': assetPrepareStartMethod,
          'type': 'request',
          'payload': {'scope': 'plana'},
        }),
        isTrue,
      );
      expect(
        isValidAssetPreparationProtocolMessage({
          'protocol': 1,
          'id': 'req-1',
          'method': assetPrepareStartMethod,
          'type': 'request',
          'payload': {'scope': null},
        }),
        isFalse,
      );
      final started = AssetPrepareJob.started(
        AssetPrepareJobRef(jobId: _jobId, generation: 1),
        scope: AssetPrepareScope.plana,
      );
      expect(started.stage, AssetPrepareStage.plana);
      expect(started.unit, AssetPrepareUnit.files);
      expect(started.total, 2);
    });
  });

  group('PA1 Mock 프라나 범위', () {
    Future<List<AssetPrepareEvent>> run(
      MockAssetPreparation mock,
      Future<void> Function(AssetPrepareJobRef ref) during,
    ) async {
      final events = <AssetPrepareEvent>[];
      final subscription = mock.assetPrepareEvents.listen(events.add);
      final ref = await mock.startAssetPreparation(
        scope: AssetPrepareScope.plana,
      );
      await during(ref);
      for (var i = 0; i < 20 && !events.any((e) => e.isTerminal); i++) {
        await Future<void>.delayed(mock.step);
      }
      await subscription.cancel();
      return events;
    }

    MockAssetPreparation mock({
      MockPlanaAssets plana = MockPlanaAssets.notPrepared,
      MockPlanaScopeOutcome outcome = MockPlanaScopeOutcome.succeeds,
      bool Function()? scanner,
    }) => MockAssetPreparation(
      scenario: MockAssetPreparationScenario.ready,
      step: Duration.zero,
      planaAssets: plana,
      planaScopeOutcome: outcome,
      scannerActive: scanner,
    );

    test(
      '성공: plana 0/2 · 1/2 · 2/2 → succeeded, 그림 ready, 인식 캐시 그대로',
      () async {
        final service = mock();
        addTearDown(service.dispose);
        final before = await service.assetPrepareStatus();
        expect(before.plana!.reason, 'assets_not_prepared');
        expect(before.plana!.sourcePinId, mockPlanaSourcePinId);
        final events = await run(service, (_) async {});
        expect([for (final e in events) e.job.done], [0, 1, 2, 2]);
        expect(events.every((e) => e.job.planaScope), isTrue);
        expect(
          events.every((e) => e.job.unit == AssetPrepareUnit.files),
          isTrue,
        );
        final end = events.last.job;
        expect(end.state, AssetPrepareJobState.succeeded);
        expect(end.available, 2);
        expect(end.failed, 0);
        final after = await service.assetPrepareStatus();
        expect(after.plana!.state, AssetPlanaState.ready);
        expect(after.cache.toWire(), before.cache.toWire());
        expect(after.lastResult!.planaScope, isTrue);
        expect(after.busy, isFalse);
        expect(service.startedScopes, [AssetPrepareScope.plana]);
      },
    );

    test('pin_mismatch · plana_assets_missing은 failed 2, partial 없음', () async {
      final mismatch = mock(outcome: MockPlanaScopeOutcome.pinMismatch);
      addTearDown(mismatch.dispose);
      final a = (await run(mismatch, (_) async {})).last.job;
      expect(a.state, AssetPrepareJobState.failed);
      expect(a.reasonCodes, [AssetPrepareReasonCode.planaPinMismatch]);
      expect(a.failed, 2);
      expect(a.available, 0);
      expect(
        (await mismatch.assetPrepareStatus()).plana!.state,
        AssetPlanaState.pinMismatch,
      );

      final missing = mock(outcome: MockPlanaScopeOutcome.assetsMissing);
      addTearDown(missing.dispose);
      final b = (await run(missing, (_) async {})).last.job;
      expect(b.state, AssetPrepareJobState.failed);
      expect(b.reasonCodes, [AssetPrepareReasonCode.planaAssetsMissing]);
      final status = await missing.assetPrepareStatus();
      expect(status.plana!.state, AssetPlanaState.missing);
      expect(status.plana!.reason, 'assets_not_prepared');
    });

    test('busy: 준비 중 · 스캔 중이면 거절, 구운 자료 없으면 unavailable', () async {
      var scanning = false;
      final service = mock(scanner: () => scanning);
      addTearDown(service.dispose);
      await service.startAssetPreparation(scope: AssetPrepareScope.plana);
      await expectLater(
        service.startAssetPreparation(scope: AssetPrepareScope.plana),
        throwsA(
          isA<BackendRemoteException>().having(
            (e) => e.code,
            'code',
            'asset_prepare_busy',
          ),
        ),
      );
      await expectLater(
        service.startAssetPreparation(),
        throwsA(
          isA<BackendRemoteException>().having(
            (e) => e.code,
            'code',
            'asset_prepare_busy',
          ),
        ),
      );
      for (var i = 0; i < 50 && service.busy; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      scanning = true;
      await expectLater(
        service.startAssetPreparation(scope: AssetPrepareScope.plana),
        throwsA(
          isA<BackendRemoteException>().having(
            (e) => e.code,
            'code',
            'scanner_busy',
          ),
        ),
      );
      final none = MockAssetPreparation(step: Duration.zero);
      addTearDown(none.dispose);
      await expectLater(
        none.startAssetPreparation(scope: AssetPrepareScope.plana),
        throwsA(
          isA<BackendRemoteException>().having(
            (e) => e.code,
            'code',
            'asset_prepare_unavailable',
          ),
        ),
      );
      expect(none.busy, isFalse);
      expect(none.startedScopes, isEmpty);
    });

    test('취소: 요청 접수 뒤 cancelling(busy), 다음 단계에서 cancelled · 수 null', () async {
      final service = MockAssetPreparation(
        scenario: MockAssetPreparationScenario.ready,
        step: Duration.zero,
        planaAssets: MockPlanaAssets.notPrepared,
      );
      addTearDown(service.dispose);
      final events = await run(service, (ref) async {
        final result = await service.cancelAssetPreparation(ref);
        expect(result.cancelRequested, isTrue);
        expect(service.busy, isTrue);
        expect(
          (await service.assetPrepareStatus()).job!.state,
          AssetPrepareJobState.cancelling,
        );
      });
      final end = events.last.job;
      expect(end.state, AssetPrepareJobState.cancelled);
      expect(end.reasonCodes, [AssetPrepareReasonCode.cancelled]);
      expect(end.created, isNull);
      expect(end.failed, isNull);
      expect(service.busy, isFalse);
      expect(
        (await service.assetPrepareStatus()).plana!.state,
        AssetPlanaState.missing,
      );
    });

    test('기본 Mock은 그대로: status에 plana 없음, 전체 start는 {} 작업', () async {
      final service = MockAssetPreparation(step: Duration.zero);
      addTearDown(service.dispose);
      final status = await service.assetPrepareStatus();
      expect(status.plana, isNull);
      final ref = await service.startAssetPreparation();
      final snapshot = await service.assetPrepareSnapshot(ref);
      expect(snapshot.planaScope, isFalse);
      expect(snapshot.stage, AssetPrepareStage.validating);
      expect(service.startedScopes, [AssetPrepareScope.full]);
    });
  });
}
