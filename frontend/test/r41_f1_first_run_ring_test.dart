// R-41 F1 회귀: 첫 실행 ② 준비 중 '만드는 중' 줄의 고리는 진행 알림이 한동안 오지 않아도 계속 돌아야 한다
// (피드백 사용자 폴더: 필수 인식 자료 쓰기 사이 65.7초 동안 새 파일 0 — 백엔드는 그룹 하나를 만드는 동안 진행을 내지
// 않는다). 예전 고리는 정지 그림(`_GlyphKind.ring` — 270° 호 한 번 그림)이라 알림이 없으면 화면 전체가 같은 그림으로
// 멈췄다. 지금은 `_ActiveRing`이 1초에 한 바퀴 돈다. 움직임 줄이기면 회전 없이 정지 그림이다.
// 합성 값만(실제 게임 · 사용자 폴더 0).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _baseStatus() {
  final fixture =
      jsonDecode(
            File(
              '../contracts/fixtures/asset_preparation_v1.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final status = (fixture['cases'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((item) => item['id'] == 'assets.prepare.status-response');
  return Map<String, dynamic>.from(
    jsonDecode(jsonEncode((status['message'] as Map)['payload'])) as Map,
  );
}

/// 진행 알림을 시험이 직접 보내는 대역.
class _HandFedPreparation implements AssetPreparationService {
  final _events = StreamController<AssetPrepareEvent>.broadcast(sync: true);
  int _sequence = 1;
  bool started = false;

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => _events.stream;

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async =>
      AssetPrepareStatus.fromWire(_baseStatus());

  @override
  Future<AssetPrepareStatus> setAssetGameDir(String? path) async =>
      AssetPrepareStatus.fromWire(_baseStatus());

  @override
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  }) async {
    started = true;
    return AssetPrepareJobRef(jobId: 'job-1', generation: 1);
  }

  void progress(String stage, int done, int? total, {String unit = 'files'}) {
    _sequence += 1;
    _events.add(
      AssetPrepareEvent.fromWire({
        'event_kind': 'progress',
        'job_id': 'job-1',
        'generation': 1,
        'sequence': _sequence,
        'state': 'running',
        'stage': stage,
        'done': done,
        'total': total,
        'unit': unit,
        'created': null,
        'available': 0,
        'reused': null,
        'failed': null,
        'reason_codes': <String>[],
      }),
    );
  }

  @override
  Future<AssetPrepareCancelResult> cancelAssetPreparation(
    AssetPrepareJobRef job,
  ) => throw UnimplementedError();

  @override
  Future<AssetPrepareJob> assetPrepareSnapshot(AssetPrepareJobRef job) =>
      throw UnimplementedError();

  Future<void> close() => _events.close();
}

Future<(AssetPreparationController, _HandFedPreparation)> _pumpPanel(
  WidgetTester tester,
) async {
  await tester.binding.setSurfaceSize(const Size(1920, 1080));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = _HandFedPreparation();
  addTearDown(service.close);
  final controller = AssetPreparationController(service);
  addTearDown(controller.dispose);
  await controller.refresh();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Center(
          child: FirstRunPanel(
            entry: FirstRunEntry.full,
            initialStep: FirstRunStep.images,
            preparation: controller,
            repository: null,
            onClose: () {},
            onAccountCreated: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  expect(service.started, isTrue, reason: 'panel starts preparation');
  expect(controller.value.preparing, isTrue);
  return (controller, service);
}

String _rowLabel(WidgetTester tester, String stage) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey('first-run-stage-$stage')),
        matching: find.byType(Text),
      ),
    )
    .elementAt(1)
    .data!;

void main() {
  testWidgets(
    'F1: the active stage ring keeps animating while no progress event arrives',
    (tester) async {
      final (_, service) = await _pumpPanel(tester);
      // 추출 세 줄을 지나 필수 인식 자료(catalog) 그룹 하나를 만드는 중 — 다음 알림은 65초 뒤다.
      service.progress('icons', 1406, 1406, unit: 'bundles');
      service.progress('catalog', 1200, 3379);
      await tester.pump();
      expect(_rowLabel(tester, 'catalog'), '만드는 중');
      // 알림 없이 0.5초가 지난다.
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      final transient = SchedulerBinding.instance.transientCallbackCount;
      final scheduled = SchedulerBinding.instance.hasScheduledFrame;
      // 고리가 돌면(AnimationController · Ticker) 다음 프레임이 늘 예약돼 있다.
      expect(
        transient > 0 && scheduled,
        isTrue,
        reason:
            'nothing on the first-run panel animates while a stage is active '
            '(transientCallbacks=$transient, hasScheduledFrame=$scheduled) — '
            'the ring is a static 270° arc, so a 65 s gap between progress '
            'events looks like a frozen screen',
      );
    },
  );

  testWidgets(
    'F1: with reduced motion the active ring stays the still 270° arc',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final (_, service) = await _pumpPanel(tester);
      service.progress('icons', 1406, 1406, unit: 'bundles');
      service.progress('catalog', 1200, 3379);
      await tester.pump();
      expect(_rowLabel(tester, 'catalog'), '만드는 중');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('first-run-stage-catalog')),
          matching: find.byType(RotationTransition),
        ),
        findsNothing,
      );
      expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);
    },
  );

  testWidgets('F1: the ring turns (rotation changes between frames)', (
    tester,
  ) async {
    final (_, service) = await _pumpPanel(tester);
    service.progress('icons', 1406, 1406, unit: 'bundles');
    service.progress('catalog', 1200, 3379);
    await tester.pump();
    final rotation = find.descendant(
      of: find.byKey(const ValueKey('first-run-stage-catalog')),
      matching: find.byType(RotationTransition),
    );
    expect(rotation, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    final first = tester.widget<RotationTransition>(rotation).turns.value;
    await tester.pump(const Duration(milliseconds: 300));
    final second = tester.widget<RotationTransition>(rotation).turns.value;
    expect(second, isNot(first));
    // 단계가 끝나면 고리 대신 완료 표시가 되고 회전도 사라진다.
    service.progress('ui_images', 0, 10);
    await tester.pump();
    expect(_rowLabel(tester, 'catalog'), isNot('만드는 중'));
    expect(rotation, findsNothing);
  });

  testWidgets(
    'F1: reduced motion turned on mid-run stops the ring and lets the scene '
    'settle (f3b first-run-images golden path)',
    (tester) async {
      final (_, service) = await _pumpPanel(tester);
      service.progress('icons', 1406, 1406, unit: 'bundles');
      service.progress('catalog', 1200, 3379);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final rotation = find.descendant(
        of: find.byKey(const ValueKey('first-run-stage-catalog')),
        matching: find.byType(RotationTransition),
      );
      expect(rotation, findsOneWidget);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      expect(rotation, findsNothing);
      // 고리가 멈추면 장면이 정착한다(golden의 settleGoldenScene = pumpAndSettle).
      await tester.pumpAndSettle();
      expect(_rowLabel(tester, 'catalog'), '만드는 중');
    },
  );
}
