// R-28-UI overlay(XB 2차 초안 11-24 01:20 `debug/xb_r28_resolution_20261123/wire-examples.json`의 꼴을 옮김 — 계약 자리 확정
// 전이라 contracts를 읽지 않는다):
// - 해상도 판정식(정수 16:9 · 픽셀 상한), start payload, 작업 scope · resolution 짝과 범위 규칙, status last_result 거절, 준비
//   오류 details `{width, height}`.
// - 스캔 시작 오류 → 차단 문구, 준비 진행 0~4/4 → 성공이면 '다시 스캔' 단추, 실패면 사유 문구. 다른 작업 이벤트는 무시한다.
import 'dart:async';

import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/ui/scan/scan_resolution_prepare.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _job({
  String state = 'running',
  String stage = 'catalog',
  int done = 2,
  int available = 0,
  int? created,
  int? reused,
  int? failed,
  List<String> reasons = const [],
  Object? scope = 'inventory_titles',
  Object? resolution = const {'width': 1600, 'height': 900},
}) => {
  'job_id': 'bafb93c56923472e9473be277ae35cd3',
  'generation': 1,
  'sequence': 3,
  'state': state,
  'stage': stage,
  'done': done,
  'total': 4,
  'unit': 'files',
  'created': created,
  'available': available,
  'reused': reused,
  'failed': failed,
  'reason_codes': reasons,
  'scope': ?scope,
  'resolution': ?resolution,
};

void main() {
  group('resolution rules', () {
    test('정수 16:9 · 오차 0 · 픽셀 상한 16,777,216', () {
      expect(const AssetPrepareResolution(1600, 900).isSupported, isTrue);
      expect(const AssetPrepareResolution(1280, 720).isSupported, isTrue);
      expect(const AssetPrepareResolution(1276, 718).isSupported, isFalse);
      expect(const AssetPrepareResolution(1366, 768).isSupported, isFalse);
      expect(const AssetPrepareResolution(5456, 3069).isSupported, isTrue);
      expect(const AssetPrepareResolution(5472, 3078).isSupported, isFalse);
    });

    test('start payload: inventory_titles는 resolution과 함께만', () {
      const size = AssetPrepareResolution(1600, 900);
      expect(AssetPrepareScope.inventoryTitles.toStartPayload(size), {
        'scope': 'inventory_titles',
        'resolution': {'width': 1600, 'height': 900},
      });
      expect(
        () => AssetPrepareScope.inventoryTitles.toStartPayload(),
        throwsArgumentError,
      );
      expect(
        () => AssetPrepareScope.full.toStartPayload(size),
        throwsArgumentError,
      );
      final parsed = parseAssetPrepareStartRequest({
        'scope': 'inventory_titles',
        'resolution': {'width': 1600, 'height': 900},
      });
      expect(parsed.scope, AssetPrepareScope.inventoryTitles);
      expect(parsed.resolution, size);
      for (final bad in [
        {'scope': 'inventory_titles'},
        {
          'scope': 'plana',
          'resolution': {'width': 1600, 'height': 900},
        },
        {
          'scope': 'inventory_titles',
          'resolution': {'width': 1600.0, 'height': 900},
        },
        {
          'scope': 'inventory_titles',
          'resolution': {'width': true, 'height': 900},
        },
        {
          'scope': 'inventory_titles',
          'resolution': {'width': 1600},
        },
        {
          'scope': 'inventory_titles',
          'resolution': {'width': 1600, 'height': 900, 'dpi': 1},
        },
      ]) {
        expect(
          () => parseAssetPrepareStartRequest(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });

    test('job: XB 예시 진행 · 종료는 받고 범위 밖은 거절', () {
      final running = AssetPrepareJob.fromWire(_job());
      expect(running.inventoryTitlesScope, isTrue);
      expect(running.resolution, const AssetPrepareResolution(1600, 900));
      expect(running.toWire(), _job());
      final done = AssetPrepareJob.fromWire(
        _job(
          state: 'succeeded',
          stage: 'complete',
          done: 4,
          available: 4,
          created: 4,
          reused: 0,
          failed: 0,
        ),
      );
      expect(done.state, AssetPrepareJobState.succeeded);
      for (final bad in [
        _job(resolution: null),
        _job(scope: null),
        _job(scope: 'plana'),
        _job(stage: 'icons'),
        _job(done: 5),
        _job(available: 2),
        _job(created: 5),
        _job(state: 'partial', stage: 'complete'),
        _job(reasons: ['assets_missing']),
        _job(state: 'failed', stage: 'complete'),
        _job(state: 'failed', stage: 'complete', reasons: ['cancelled']),
        _job(state: 'cancelled', stage: 'complete', reasons: const []),
        _job(
          state: 'failed',
          stage: 'complete',
          reasons: ['ui_assets_missing'],
        ),
      ]) {
        expect(
          () => AssetPrepareJob.fromWire(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
      expect(
        AssetPrepareJob.fromWire(
          _job(state: 'failed', stage: 'complete', reasons: ['assets_missing']),
        ).reasonCodes,
        [AssetPrepareReasonCode.assetsMissing],
      );
    });

    test(
      'error payload: unsupported_window_aspect_ratio details는 {width, height}만',
      () {
        Map<String, dynamic> error(Object details) => {
          'error': {
            'code': 'unsupported_window_aspect_ratio',
            'message': '16:9 창 크기가 필요합니다.',
            'details': details,
          },
        };
        expect(
          isValidAssetPrepareErrorPayload(
            error({'width': 1276, 'height': 718}),
          ),
          isTrue,
        );
        expect(isValidAssetPrepareErrorPayload(error(const {})), isFalse);
        expect(
          isValidAssetPrepareErrorPayload(
            error({'reason': 'game_dir_not_found'}),
          ),
          isFalse,
        );
        final failure = AssetPrepareFailure.fromError(
          BackendRemoteException(
            code: 'unsupported_window_aspect_ratio',
            message: 'x',
            details: {'width': 1276, 'height': 718},
          ),
        );
        expect(failure?.code, AssetPrepareErrorCode.unsupportedAspectRatio);
        expect(failure?.resolution, const AssetPrepareResolution(1276, 718));
      },
    );
  });

  group('scan block and prepare', () {
    test('시작 오류 두 종만 차단이 되고 문구는 코드 · 크기로 만든다', () {
      final missing = ScanResolutionBlock.fromError(
        BackendRemoteException(
          code: 'recognition_resolution_not_prepared',
          message: '원문은 보이지 않는다',
          details: {'width': 1600, 'height': 900},
        ),
      )!;
      expect(missing.kind, ScanResolutionBlockKind.notPrepared);
      expect(
        scanResolutionBlockText(missing),
        '이 창 크기(1600×900)에 맞는 인식 자료를 먼저 준비해야 합니다',
      );
      final ratio = ScanResolutionBlock.fromError(
        BackendRemoteException(
          code: 'unsupported_window_aspect_ratio',
          message: 'x',
          details: {'width': 1276, 'height': 718},
        ),
      )!;
      expect(scanResolutionBlockText(ratio), contains('16:9가 아닙니다(1276×718)'));
      expect(
        ScanResolutionBlock.fromError(
          BackendRemoteException(code: 'capture_failed', message: 'x'),
        ),
        isNull,
      );
      expect(
        ScanResolutionBlock.fromError(
          BackendRemoteException(
            code: 'recognition_resolution_not_prepared',
            message: 'x',
          ),
        ),
        isNull,
      );
    });

    testWidgets('준비 → 진행 0~4/4 → 성공이면 다시 스캔, 다른 작업 이벤트는 무시', (tester) async {
      final service = _FakePreparation();
      final controller = ScanResolutionPrepareController(service, service);
      addTearDown(controller.dispose);
      var retried = 0;
      const block = ScanResolutionBlock(
        ScanResolutionBlockKind.notPrepared,
        AssetPrepareResolution(1600, 900),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResolutionPreparePanel(
              block: block,
              controller: controller,
              onRetryScan: () => retried += 1,
            ),
          ),
        ),
      );
      FilledButton button(String key) =>
          tester.widget<FilledButton>(find.byKey(ValueKey(key)));
      expect(button('scan-resolution-retry').onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('scan-resolution-prepare')));
      await tester.pump();
      expect(service.started, [const AssetPrepareResolution(1600, 900)]);
      // 다른 작업(전체 준비)의 이벤트는 무시한다.
      service.emit(
        _job(scope: null, resolution: null, stage: 'icons', done: 1)
          ..['unit'] = 'bundles'
          ..['job_id'] = 'other',
      );
      service.emit(_job(done: 3)..['sequence'] = 4);
      await tester.pump();
      expect(find.text('제목 자료 3 / 4'), findsOneWidget);
      service.emit(
        _job(
          state: 'succeeded',
          stage: 'complete',
          done: 4,
          available: 4,
          created: 4,
          reused: 0,
          failed: 0,
        )..['sequence'] = 6,
        terminal: true,
      );
      await tester.pump();
      expect(button('scan-resolution-retry').onPressed, isNotNull);
      await tester.tap(find.byKey(const ValueKey('scan-resolution-retry')));
      expect(retried, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('실패면 사유 문구와 다시 준비, 16:9가 아니면 준비 단추 없음', (tester) async {
      final service = _FakePreparation();
      final controller = ScanResolutionPrepareController(service, service);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ScanResolutionPreparePanel(
                  block: const ScanResolutionBlock(
                    ScanResolutionBlockKind.notPrepared,
                    AssetPrepareResolution(1600, 900),
                  ),
                  controller: controller,
                  onRetryScan: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('scan-resolution-prepare')));
      await tester.pump();
      service.emit(
        _job(
          state: 'failed',
          stage: 'complete',
          done: 1,
          available: 0,
          reasons: ['assets_missing'],
        )..['sequence'] = 5,
        terminal: true,
      );
      await tester.pump();
      expect(
        find.text(
          scanResolutionReasonTexts[AssetPrepareReasonCode.assetsMissing]!,
        ),
        findsOneWidget,
      );
      expect(find.text('다시 준비'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResolutionPreparePanel(
              block: const ScanResolutionBlock(
                ScanResolutionBlockKind.unsupportedRatio,
                AssetPrepareResolution(1276, 718),
              ),
              controller: controller,
              onRetryScan: () {},
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('scan-resolution-prepare')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}

/// 준비 서비스 대역: start만 기록하고 이벤트는 시험이 보낸다.
class _FakePreparation
    implements AssetPreparationService, AssetInventoryTitlesPreparation {
  final _events = StreamController<AssetPrepareEvent>.broadcast();
  final started = <AssetPrepareResolution>[];

  void emit(Map<String, dynamic> job, {bool terminal = false}) => _events.add(
    AssetPrepareEvent.fromWire({
      ...job,
      'event_kind': terminal ? 'terminal' : 'progress',
    }),
  );

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => _events.stream;

  @override
  Future<AssetPrepareJobRef> startInventoryTitlesPreparation(
    AssetPrepareResolution resolution,
  ) async {
    started.add(resolution);
    return AssetPrepareJobRef(
      jobId: 'bafb93c56923472e9473be277ae35cd3',
      generation: 1,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
