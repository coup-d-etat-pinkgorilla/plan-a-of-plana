// PA1 화면: 자동 시작 때 구석 알림('프라나가 나올 준비를 하는 중', 약 4초), 튜토리얼 시작 대기 줄 · '목소리만 들으면서
// 시작', 설정 '프라나 그림만 준비' 줄과 '그림 다시 준비' busy 연동. 시간은 모두 가짜 시간(tester.pump)이다.
// 가짜 rig v1(시험 안에서 만든 바이트)와 2×2 시험 이미지만 쓴다 — 게임 자료 0. 기록은 메모리(사용자 폴더 0).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/plana_assets_service.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_folder_picker.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/plana/plana_baked.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_controller.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_notice.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_record.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_dialogue.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_expression_clips.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_plana_figure.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/plana_v1_fake_rig.dart';

const _hold = Duration(milliseconds: 60);
const _choice = PlanaExpressionChoice(
  sourceClips: {PlanaExpression.neutral: '00', PlanaExpression.troubled: '01'},
  blink: false,
);

PlanaAssetsStatus _readyStatus() {
  final fixture =
      jsonDecode(
            File(
              '../contracts/fixtures/plana_assets_v1.json',
            ).readAsStringSync(),
          )
          as Map<String, Object?>;
  final response = (fixture['responses'] as List<Object?>)
      .cast<Map<String, Object?>>()
      .singleWhere((r) => r['id'] == 'fixture-ready');
  return PlanaAssetsStatus.fromWire(
    jsonDecode(jsonEncode(response['payload'])) as Map<String, Object?>,
  );
}

class _Loaders {
  _Loaders(this.image);

  final ui.Image image;
  int models = 0;

  Future<PlanaModel> model(PlanaBundlePaths bundle, List<String> ids) async {
    models++;
    return FakeV1Bundle().read().model(ids);
  }

  Future<ui.Image> texture(PlanaTextureFile file) async => image;

  TutorialPlanaFigure figure(MockAppService service) => TutorialPlanaFigure(
    service: service,
    choice: _choice,
    modelLoader: model,
    textureLoader: texture,
  );
}

Future<ui.Image> _image(WidgetTester tester) async => (await tester.runAsync(
  () => createTestImage(width: 2, height: 2, cache: false),
))!;

/// 기본 준비는 끝났고(캐시 ready) 프라나만 준비하지 않은 이전 알파 사용자(Mock).
MockAppService _service({
  Duration step = const Duration(seconds: 1),
  MockPlanaScopeOutcome outcome = MockPlanaScopeOutcome.succeeds,
  MockPlanaAssets plana = MockPlanaAssets.notPrepared,
}) {
  final service = MockAppService(
    assetPreparationScenario: MockAssetPreparationScenario.ready,
    assetPreparationStep: step,
  );
  service.assetPreparationMock
    ..planaAssets = plana
    ..planaScopeOutcome = outcome;
  return service;
}

PlanaAutoController _controller(
  MockAppService service, {
  bool automatic = false,
  PlanaAutoAttemptStore? store,
}) => PlanaAutoController.forService(
  service,
  store: store ?? MemoryPlanaAutoAttemptStore(),
  automatic: automatic,
)!;

void main() {
  group('구석 알림', () {
    testWidgets('자동 시작 때 4초 동안 문구, 그 뒤 사라짐 · 실패는 조용히', (tester) async {
      final service = _service(
        step: const Duration(milliseconds: 200),
        outcome: MockPlanaScopeOutcome.assetsMissing,
      );
      addTearDown(service.dispose);
      final controller = _controller(service, automatic: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const SizedBox.expand(),
              PlanaAutoNotice(controller: controller),
            ],
          ),
        ),
      );
      expect(find.byKey(PlanaAutoNotice.noticeKey), findsNothing);
      controller.activate();
      await tester.pump();
      await tester.pump();
      expect(controller.preparing, isTrue);
      await tester.pump();
      expect(find.byKey(PlanaAutoNotice.noticeKey), findsOneWidget);
      expect(find.text(planaAutoNoticeText), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text(planaAutoNoticeText), findsOneWidget);
      await tester.pump(const Duration(seconds: 1, milliseconds: 100));
      expect(find.byKey(PlanaAutoNotice.noticeKey), findsNothing);
      // 실패로 끝나도 알림 · 대화 창 0.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(controller.lastResult?.state, AssetPrepareJobState.failed);
      expect(find.byKey(PlanaAutoNotice.noticeKey), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('앱 루트: 넘긴 컨트롤러를 시작하고 구석 알림을 셸 위에 띄운다', (tester) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = _service(step: const Duration(milliseconds: 200));
      addTearDown(service.dispose);
      final controller = _controller(service, automatic: true);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        BAPlannerApp(service: service, planaAuto: controller),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(controller.jobAutomatic, isTrue);
      expect(find.byKey(PlanaAutoNotice.noticeKey), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byKey(PlanaAutoNotice.noticeKey), findsNothing);
      expect(controller.lastResult?.state, AssetPrepareJobState.succeeded);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('busy로 미룬 뒤 시간이 흘러도 다시 보내지 않는다(타이머 반복 0)', (tester) async {
      final service = _service(step: const Duration(milliseconds: 200));
      addTearDown(service.dispose);
      // 다른 준비가 실행 권한을 갖고 있다.
      await service.assetPreparationMock.startAssetPreparation();
      final controller = _controller(service, automatic: true);
      addTearDown(controller.dispose);
      controller.activate();
      await tester.pump();
      expect(controller.lastSkip, PlanaAutoSkip.busy);
      expect(service.assetPreparationMock.startedScopes, [
        AssetPrepareScope.full,
      ]);
      // 전체 준비가 끝나면(idle 전환) 그때 한 번 판단한다 — 그 뒤 10분 동안 더 보내지 않는다.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await tester.pump(const Duration(minutes: 10));
      expect(service.assetPreparationMock.startedScopes, [
        AssetPrepareScope.full,
      ]);
      expect(controller.lastSkip, PlanaAutoSkip.ready);
    });
  });

  group('튜토리얼 대기', () {
    Future<(TutorialSession, PlanaAutoController)> start(
      WidgetTester tester,
      MockAppService service, {
      bool prepare = true,
    }) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      service.mockPlanaAssetsStatus = _readyStatus();
      final controller = _controller(service);
      addTearDown(controller.dispose);
      await controller.refresh();
      if (prepare) expect(await controller.startManual(), isTrue);
      final session = TutorialSession(service: service, completeHold: _hold);
      addTearDown(session.dispose);
      final origin = (await service.listProfiles()).singleWhere(
        (profile) => profile.selected,
      );
      unawaited(session.start(origin));
      await tester.pump(_hold);
      return (session, controller);
    }

    Widget host(
      TutorialSession session,
      PlanaAutoController controller,
      _Loaders loaders, {
      Duration limit = tutorialPlanaWaitLimit,
    }) => MediaQuery(
      data: const MediaQueryData(size: Size(2560, 1392)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: PlanaAutoScope(
          notifier: controller,
          child: TutorialHost(
            session: session,
            planaWaitLimit: limit,
            figureFactory: (service) =>
                loaders.figure(service as MockAppService),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );

    Finder wait() => find.byKey(TutorialOverlay.planaWaitKey);
    Finder band() => find.byKey(PlanaDialogueOverlay.bandKey);
    Finder figure() => find.byKey(TutorialPlanaFigureView.playerKey);

    testWidgets('준비가 돌면 첫 대사 자리에서 기다리고, 성공하면 프라나와 첫 대사부터', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final service = _service();
      addTearDown(service.dispose);
      final (session, controller) = await start(tester, service);
      await tester.pumpWidget(host(session, controller, loaders));
      await tester.pump();
      expect(controller.preparing, isTrue);
      expect(wait(), findsOneWidget);
      expect(find.text(tutorialPlanaWaitText), findsOneWidget);
      expect(find.byKey(TutorialOverlay.planaWaitSkipKey), findsOneWidget);
      expect(find.text(tutorialPlanaWaitSkipLabel), findsOneWidget);
      expect(band(), findsNothing);
      expect(loaders.models, 0);
      // Mock 작업: 0/2 · 1/2 · 2/2 · 끝(1초씩).
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump();
      expect(controller.preparing, isFalse);
      expect(wait(), findsNothing);
      expect(band(), findsOneWidget);
      expect(figure(), findsOneWidget);
      expect(session.flow!.lineIndex, 0);
      expect(session.flow!.phase, TutorialPhase.dialogue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('목소리만 들으면서 시작 → 대사 띠만, 준비가 끝나도 도중에 그림 0', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final service = _service();
      addTearDown(service.dispose);
      final (session, controller) = await start(tester, service);
      await tester.pumpWidget(host(session, controller, loaders));
      await tester.pump();
      await tester.tap(find.byKey(TutorialOverlay.planaWaitSkipKey));
      await tester.pump();
      expect(wait(), findsNothing);
      expect(band(), findsOneWidget);
      expect(figure(), findsNothing);
      expect(controller.preparing, isTrue, reason: '준비는 뒤에서 계속');
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(controller.lastResult?.state, AssetPrepareJobState.succeeded);
      expect(figure(), findsNothing);
      expect(loaders.models, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('기다리던 준비가 실패 · 취소되면 바로 대사 띠만', (tester) async {
      for (final cancel in [false, true]) {
        final loaders = _Loaders(await _image(tester));
        final service = _service(
          outcome: cancel
              ? MockPlanaScopeOutcome.succeeds
              : MockPlanaScopeOutcome.pinMismatch,
        );
        addTearDown(service.dispose);
        final (session, controller) = await start(tester, service);
        await tester.pumpWidget(host(session, controller, loaders));
        await tester.pump();
        expect(wait(), findsOneWidget);
        if (cancel) {
          await controller.cancel();
          await tester.pump();
          expect(wait(), findsOneWidget, reason: '취소 요청만으로는 끝이 아니다');
        }
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(
          controller.lastResult?.state,
          cancel ? AssetPrepareJobState.cancelled : AssetPrepareJobState.failed,
        );
        expect(wait(), findsNothing);
        expect(band(), findsOneWidget);
        expect(figure(), findsNothing);
        expect(loaders.models, 0);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('60초를 넘기면 대사 띠만(준비는 뒤에서 계속)', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final service = _service(step: const Duration(seconds: 30));
      addTearDown(service.dispose);
      final (session, controller) = await start(tester, service);
      await tester.pumpWidget(host(session, controller, loaders));
      await tester.pump();
      await tester.pump(const Duration(seconds: 59));
      expect(wait(), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(wait(), findsNothing);
      expect(band(), findsOneWidget);
      expect(controller.preparing, isTrue);
      await tester.pump(const Duration(seconds: 90));
      expect(controller.lastResult?.state, AssetPrepareJobState.succeeded);
      expect(figure(), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('준비가 안 돌면 대기 줄 0 — 그림을 바로 읽는다', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final service = _service();
      addTearDown(service.dispose);
      final (session, controller) = await start(
        tester,
        service,
        prepare: false,
      );
      await tester.pumpWidget(host(session, controller, loaders));
      await tester.pump();
      await tester.pump();
      expect(wait(), findsNothing);
      expect(band(), findsOneWidget);
      expect(figure(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('기다리는 동안 그만두기는 그대로 — 확인 창을 닫으면 다시 기다림', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final service = _service();
      addTearDown(service.dispose);
      final (session, controller) = await start(tester, service);
      await tester.pumpWidget(host(session, controller, loaders));
      await tester.pump();
      await tester.tap(find.byKey(TutorialOverlay.planaWaitQuitKey));
      await tester.pump();
      expect(session.flow!.phase, TutorialPhase.confirmingQuit);
      session.flow!.cancelQuit();
      await tester.pump();
      expect(wait(), findsOneWidget);
      session.flow!.requestQuit();
      await tester.pump();
      session.flow!.confirmQuit();
      await tester.pump();
      expect(session.flow!.phase, TutorialPhase.quitDialogue);
      expect(wait(), findsNothing);
      expect(band(), findsOneWidget);
      // 준비는 뒤에서 끝난다(그림은 끼워 넣지 않는다).
      await tester.pump(const Duration(seconds: 6));
      expect(figure(), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('설정 줄', () {
    Future<PlanaAutoController> pump(
      WidgetTester tester,
      MockAppService service,
    ) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = _controller(service);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: PlanaAutoScope(
              notifier: controller,
              child: SettingsPage(
                service: service,
                onOpenScan: () {},
                onOpenDiagnostics: () {},
                onProfileChanged: () {},
                onRecoveryCompleted: () {},
                folderPicker: _NoPicker(),
              ),
            ),
          ),
        ),
      );
      await controller.refresh();
      await tester.pump();
      await tester.pump();
      return controller;
    }

    String description(WidgetTester tester, String key) =>
        tester.widget<Text>(find.byKey(ValueKey('$key-description'))).data!;

    bool enabled(WidgetTester tester, String key) {
      for (final item in tester.widgetList<Semantics>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Semantics),
        ),
      )) {
        final value = item.properties.enabled;
        if (value != null) return value;
      }
      return true;
    }

    testWidgets('상태 줄 · 수동 준비 0/2 → 준비됨, 도는 동안 두 줄 모두 busy', (tester) async {
      final service = _service(step: const Duration(milliseconds: 500));
      addTearDown(service.dispose);
      final controller = await pump(tester, service);
      expect(
        find.byKey(const ValueKey('settings-plana-images')),
        findsOneWidget,
      );
      expect(description(tester, 'settings-plana-images'), endsWith(' · 없음'));
      expect(enabled(tester, 'settings-plana-images-button'), isTrue);
      expect(enabled(tester, 'settings-images-button'), isTrue);

      await tester.tap(
        find.byKey(const ValueKey('settings-plana-images-button')),
      );
      await tester.pump();
      await tester.pump();
      expect(controller.preparing, isTrue);
      expect(
        description(tester, 'settings-plana-images'),
        contains('준비 중 · 프라나가 나올 준비를 하는 중 · 0 / 2개 파일'),
      );
      expect(enabled(tester, 'settings-plana-images-button'), isFalse);
      expect(enabled(tester, 'settings-images-button'), isFalse);
      expect(
        description(tester, 'settings-images'),
        endsWith(settingsImagesBusyReason),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        description(tester, 'settings-plana-images'),
        contains('1 / 2개 파일'),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pump();
      expect(controller.preparing, isFalse);
      expect(description(tester, 'settings-plana-images'), endsWith(' · 준비됨'));
      expect(enabled(tester, 'settings-plana-images-button'), isTrue);
      expect(enabled(tester, 'settings-images-button'), isTrue);
      expect(service.assetPreparationMock.startedScopes, [
        AssetPrepareScope.plana,
      ]);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('실패 이유 한 줄 · 구운 자료 없음 · 스캔 중이면 꺼짐', (tester) async {
      final failing = _service(
        step: const Duration(milliseconds: 100),
        outcome: MockPlanaScopeOutcome.pinMismatch,
      );
      addTearDown(failing.dispose);
      final controller = await pump(tester, failing);
      expect(await controller.startManual(), isTrue);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
      expect(
        description(tester, 'settings-plana-images'),
        endsWith(' · 맞지 않음 · 게임 버전과 프라나 자료가 맞지 않음'),
      );
      expect(
        enabled(tester, 'settings-plana-images-button'),
        isTrue,
        reason: '수동은 다시 보낼 수 있다',
      );
      await tester.pumpWidget(const SizedBox());

      final none = _service(plana: MockPlanaAssets.none);
      addTearDown(none.dispose);
      await pump(tester, none);
      expect(
        description(tester, 'settings-plana-images'),
        endsWith(settingsPlanaImagesNoBundleReason),
      );
      expect(enabled(tester, 'settings-plana-images-button'), isFalse);
      await tester.pumpWidget(const SizedBox());

      final scanning = _ScannerBusy();
      addTearDown(scanning.dispose);
      await pump(tester, scanning);
      expect(
        description(tester, 'settings-plana-images'),
        endsWith(settingsImagesScannerBusyReason),
      );
      expect(enabled(tester, 'settings-plana-images-button'), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('scope가 없으면(자동 준비가 꺼진 실행) 줄은 꺼지고 이유 한 줄', (tester) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = _service();
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: SettingsPage(
              service: service,
              onOpenScan: () {},
              onOpenDiagnostics: () {},
              onProfileChanged: () {},
              onRecoveryCompleted: () {},
              folderPicker: _NoPicker(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        description(tester, 'settings-plana-images'),
        endsWith(settingsImagesUnavailableReason),
      );
      expect(enabled(tester, 'settings-plana-images-button'), isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

class _NoPicker implements FirstRunFolderPicker {
  @override
  Future<String?> pick({String? initialDirectory}) async => null;
}

/// 스캔(일시정지 포함)이 실행 권한을 가진 백엔드(status `scanner_busy`).
class _ScannerBusy extends MockAppService {
  _ScannerBusy()
    : super(assetPreparationScenario: MockAssetPreparationScenario.ready) {
    assetPreparationMock.planaAssets = MockPlanaAssets.notPrepared;
  }

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async {
    final status = await super.assetPrepareStatus();
    return AssetPrepareStatus(
      gameDir: status.gameDir,
      cache: status.cache,
      busy: status.busy,
      scannerBusy: true,
      job: status.job,
      lastResult: status.lastResult,
      metadata: status.metadata,
      native: status.native,
      plana: status.plana,
    );
  }
}
