// RA03(독립 리뷰 RA-03): 튜토리얼 스캔 단계(2 학생 · 5 아이템)에서 '그만두기' 확인 창이 떠 있는 동안 스캔 완료 신호가
// 오면 흐름이 그 신호를 보관했다가 '계속하기'에서 처리한다. 셸은 끝난 세션마다 신호를 한 번만 보내므로(같은 세션 키는
// 다시 보내지 않는다) 버리면 진행이 멈춘다. '그만두기'를 확정하면 보관한 신호는 버린다.
// - 상태 기계: 학생 · 아이템 재현, 확정 → 버림, 확인 창 없는 기존 흐름(회귀), 같은 신호 두 번 → 한 번만 진행.
// - 앱(Windows 변형, 1280×720): 실제 누르기로 스캔 시작 → 그만두기 → 스캔 끝을 기다림 → 계속하기 → 다음 단계, 넘침 0.
// 실제 시간에 기대지 않는다(testWidgets 가짜 시간, 끝은 스캔 끝 알림을 기다린다).
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_end_toast.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_quit_dialog.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_step_card.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 스캔 단계 하나(시작 신호 · 끝 신호 · 다음 단계).
typedef _ScanStep = ({
  String id,
  String started,
  String finished,
  String other,
  String nextId,
});

const _student = (
  id: '2',
  started: TutorialSignals.scanStudentStarted,
  finished: TutorialSignals.scanStudentFinished,
  other: TutorialSignals.scanItemFinished,
  nextId: '3',
);

const _item = (
  id: '5',
  started: TutorialSignals.scanItemStarted,
  finished: TutorialSignals.scanItemFinished,
  other: TutorialSignals.scanStudentFinished,
  nextId: '6',
);

/// [scan] 단계 → 다음 단계 → 끝 화면 흐름을 시작하고 스캔을 시작(기다림)까지 둔다.
TutorialFlowController _scanFlow(_ScanStep scan) {
  final controller = TutorialFlowController(
    flow: [
      TutorialStepItem(scan.id),
      TutorialStepItem(scan.nextId),
      const TutorialDoneItem(),
    ],
  )..start();
  controller.signal(scan.started);
  expect(controller.step!.id, scan.id);
  expect(controller.cardMode, TutorialCardMode.waiting);
  return controller;
}

void main() {
  group('상태 기계', () {
    for (final scan in [_student, _item]) {
      testWidgets('${scan.id}단계: 확인 창 중 스캔 끝 → 계속하기 → 완료 체크 → 다음 단계', (
        tester,
      ) async {
        final controller = _scanFlow(scan);
        addTearDown(controller.dispose);
        controller.requestQuit();
        controller.signal(scan.finished);
        expect(controller.phase, TutorialPhase.confirmingQuit);
        await tester.pump(controller.completeHold * 3);
        expect(
          controller.phase,
          TutorialPhase.confirmingQuit,
          reason: '확인 창 동안은 시간이 흘러도 그대로',
        );
        controller.cancelQuit();
        expect(controller.phase, TutorialPhase.stepComplete);
        expect(controller.cardMode, TutorialCardMode.complete);
        await tester.pump(controller.completeHold);
        expect(controller.phase, TutorialPhase.step);
        expect(controller.step!.id, scan.nextId);
      });

      testWidgets('${scan.id}단계: 확인 창 중 스캔 끝 → 그만두기 확정 → 신호 버림 · 진행 없음', (
        tester,
      ) async {
        final controller = _scanFlow(scan);
        addTearDown(controller.dispose);
        final phases = <TutorialPhase>[];
        controller.addListener(() => phases.add(controller.phase));
        controller.requestQuit();
        controller.signal(scan.finished);
        controller.confirmQuit();
        expect(controller.phase, TutorialPhase.quitDialogue);
        await tester.pump(controller.completeHold * 3);
        expect(controller.phase, TutorialPhase.quitDialogue);
        while (controller.phase == TutorialPhase.quitDialogue) {
          controller.advanceLine();
        }
        expect(controller.outcome, TutorialOutcome.quit);
        expect(phases, isNot(contains(TutorialPhase.stepComplete)));
        expect(controller.flowIndex, 0, reason: '다음 단계로 가지 않았다');
      });

      testWidgets('${scan.id}단계: 확인 창 없이 스캔 끝 → 기존 흐름 그대로(회귀)', (tester) async {
        final controller = _scanFlow(scan);
        addTearDown(controller.dispose);
        controller.signal(scan.finished);
        expect(controller.phase, TutorialPhase.stepComplete);
        await tester.pump(controller.completeHold);
        expect(controller.step!.id, scan.nextId);

        // 확인 창을 열었다 신호 없이 닫으면 기다림 그대로, 그 뒤 끝 신호로 진행.
        final again = _scanFlow(scan);
        addTearDown(again.dispose);
        again
          ..requestQuit()
          ..cancelQuit();
        expect(again.phase, TutorialPhase.step);
        expect(again.cardMode, TutorialCardMode.waiting);
        again.signal(scan.finished);
        expect(again.phase, TutorialPhase.stepComplete);
        await tester.pump(again.completeHold);
        expect(again.step!.id, scan.nextId);
      });

      testWidgets('${scan.id}단계: 같은 끝 신호 두 번 → 한 번만 진행', (tester) async {
        // 확인 창 중 두 번.
        final controller = _scanFlow(scan);
        addTearDown(controller.dispose);
        controller.requestQuit();
        controller
          ..signal(scan.finished)
          ..signal(scan.finished);
        controller.cancelQuit();
        expect(controller.phase, TutorialPhase.stepComplete);
        controller.signal(scan.finished);
        await tester.pump(controller.completeHold);
        expect(controller.step!.id, scan.nextId);
        await tester.pump(controller.completeHold * 3);
        expect(controller.phase, TutorialPhase.step);
        expect(controller.step!.id, scan.nextId, reason: '두 칸을 건너뛰지 않는다');

        // 확인 창 중 한 번 + 계속한 뒤 완료 체크 중 확인 창 → 또 한 번.
        final again = _scanFlow(scan);
        addTearDown(again.dispose);
        again.requestQuit();
        again.signal(scan.finished);
        again.cancelQuit();
        again.requestQuit();
        again.signal(scan.finished);
        again.cancelQuit();
        expect(again.phase, TutorialPhase.stepComplete);
        await tester.pump(again.completeHold);
        expect(again.step!.id, scan.nextId);
        await tester.pump(again.completeHold * 3);
        expect(again.step!.id, scan.nextId);
      });

      testWidgets('${scan.id}단계: 확인 창 중 다른 신호는 보관하지 않는다', (tester) async {
        final controller = _scanFlow(scan);
        addTearDown(controller.dispose);
        controller.requestQuit();
        controller
          ..signal(scan.other)
          ..signal(TutorialSignals.planLaterMoved);
        controller.cancelQuit();
        expect(controller.phase, TutorialPhase.step);
        expect(controller.cardMode, TutorialCardMode.waiting);
        await tester.pump(controller.completeHold * 3);
        expect(controller.step!.id, scan.id);
      });
    }

    testWidgets('대사 중 확인 창에 온 신호는 보관하지 않는다', (tester) async {
      final controller = TutorialFlowController(
        flow: const [
          TutorialSceneItem('plana-04'),
          TutorialStepItem('2'),
          TutorialDoneItem(),
        ],
      )..start();
      addTearDown(controller.dispose);
      controller.requestQuit();
      controller.signal(TutorialSignals.scanStudentFinished);
      controller.cancelQuit();
      expect(controller.phase, TutorialPhase.dialogue);
      while (controller.phase == TutorialPhase.dialogue) {
        controller.advanceLine();
      }
      expect(controller.step!.id, '2');
      expect(controller.phase, TutorialPhase.step);
      expect(controller.cardMode, TutorialCardMode.progress);
    });

    testWidgets('보관한 채 dispose해도 늦은 진행이 없다', (tester) async {
      final controller = _scanFlow(_student);
      controller.requestQuit();
      controller.signal(_student.finished);
      controller.dispose();
      await tester.pump(const Duration(seconds: 5));
      expect(controller.phase, TutorialPhase.confirmingQuit);
    });
  });

  testWidgets(
    '앱 1280×720: 2 · 5단계 스캔 중 그만두기 → 스캔 끝 → 계속하기 → 다음 단계(실제 셸 신호)',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final service = MockAppService();
      addTearDown(service.dispose);
      const hold = Duration(milliseconds: 60);
      final session = TutorialSession(service: service, completeHold: hold);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          tutorial: true,
          tutorialSession: session,
        ),
      );
      await tester.pumpAndSettle();
      Future<void> frames([int count = 8]) async {
        for (var index = 0; index < count * 10; index++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
      }

      Future<void> toStep(String id) async {
        while (session.flow!.phase == TutorialPhase.dialogue) {
          final index = session.flow!.flowIndex;
          while (session.flow?.phase == TutorialPhase.dialogue &&
              session.flow?.flowIndex == index) {
            session.flow!.advanceLine();
            await tester.pump();
          }
          await frames();
        }
        await frames(4);
        expect(session.flow!.step!.id, id);
      }

      Future<void> waitDone() async {
        for (
          var round = 0;
          round < 200 && session.flow!.phase == TutorialPhase.step;
          round++
        ) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump();
        expect(session.flow!.phase, TutorialPhase.stepComplete);
        await tester.pump(hold * 2);
        await frames();
      }

      /// 스캔 시작 직후(기다림) 그만두기 → 그 [kind] 스캔이 끝날 때까지 기다림 → 계속하기.
      Future<void> quitWhileScanning(Key quitKey, ScannerKind kind) async {
        expect(session.flow!.cardMode, TutorialCardMode.waiting);
        await tester.tap(find.byKey(quitKey));
        await tester.pump();
        expect(session.flow!.phase, TutorialPhase.confirmingQuit);
        expect(find.byKey(TutorialQuitPanel.continueKey), findsOneWidget);
        ScanEndNotice? notice;
        for (var round = 0; round < 200; round++) {
          final scan = session.scanSession.value;
          notice = scan == null ? null : ScanEndNotice.of(scan);
          if (notice != null && notice.kind == kind) break;
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(notice?.kind, kind);
        expect(notice?.outcome, 'completed');
        await frames(2);
        expect(
          session.flow!.phase,
          TutorialPhase.confirmingQuit,
          reason: '스캔이 끝나도 확인 창은 그대로',
        );
        await tester.tap(find.byKey(TutorialQuitPanel.continueKey));
        await tester.pump();
        await waitDone();
      }

      final origin = (await service.listProfiles()).singleWhere(
        (RepositoryProfile profile) => profile.selected,
      );
      unawaited(session.start(origin));
      await frames(4);
      await toStep('1');
      await tester.tap(
        find.byKey(
          const ValueKey('home-connect-panel-row-$practiceVirtualTargetId'),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('home-connect-panel-use')));
      await waitDone();

      // 2: 학생 스캔 중 그만두기 → 계속하기.
      await toStep('2');
      await tester.tap(find.byKey(const ValueKey('scan-pick-student-full')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await quitWhileScanning(TutorialStepCard.quitKey, ScannerKind.student);
      await toStep('3');
      await tester.tap(find.byKey(const ValueKey('scan-review-bulk-apply')));
      await waitDone();
      await toStep('4');
      session.hooks.signals.emit(
        TutorialSignals.studentCalculatorTargetChanged,
      );
      await waitDone();

      // 5: 아이템 스캔 중(진행 창 한 줄) 그만두기 → 계속하기.
      await toStep('5');
      await tester.tap(find.byKey(const ValueKey('scan-pick-item-tech_notes')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('scan-pick-item-tactical_bd')),
      );
      await frames(2);
      await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await quitWhileScanning(
        TutorialInlineStepLine.quitKey,
        ScannerKind.inventory,
      );
      expect(session.flow!.scene?.id, 'plana-07');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
