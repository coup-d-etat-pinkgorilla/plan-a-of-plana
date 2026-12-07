// ㉓ 피드백 2(사용자 12-05): 튜토리얼 7-5에서 '마키 2단계'가 '나중에' 칸으로 가끔 옮겨지지 않는다.
// F3c-3 · F3c-12 한 바퀴는 7-5를 편집기 move로 대신해 실제 끌어 놓기가 검증된 적이 없다. 이 시험은 F3c-3 한 바퀴를 7-5까지
// 그대로 돌고(두 크기), 마키 2단계를 '나중에' 칸의 보이는 여러 자리에 실제로 끌어 놓아 모든 자리에서 옮겨지는지 보고, 마지막에
// 네루(교복)도 실제로 끌어 놓아 단계가 끝나는지 본다.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_dialogue.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_step_card.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_tutorial_entry.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_header_chip_slot.dart';
import 'package:flutter/gestures.dart' show HitTestResult, PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _hold = Duration(milliseconds: 60);

Future<TutorialSession> _pumpApp(
  WidgetTester tester,
  MockAppService service, {
  Size size = const Size(2560, 1392),
  bool showTitle = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // 대사 띠 · 도는 표시의 반복 움직임을 멈춘다(F3a 시험과 같이 움직임 줄이기).
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  addTearDown(service.dispose);
  final session = TutorialSession(service: service, completeHold: _hold);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    BAPlannerApp(
      service: service,
      showTitle: showTitle,
      tutorial: true,
      tutorialSession: session,
    ),
  );
  await tester.pumpAndSettle();
  return session;
}

/// [count] × 100ms를 10ms씩 넘긴다(움직임 줄이기로 탭 전환이 약 50ms라, 100ms 한 번에 넘기면 셸이 들어오는 탭을 켜는
/// 중간 시점(`onIncomingReady`)을 지나친다 — 계획 탭 흐름 화면이 꺼진 채 남는다).
Future<void> _frames(WidgetTester tester, [int count = 8]) async {
  for (var index = 0; index < count * 10; index++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<RepositoryProfile> _origin(MockAppService service) async =>
    (await service.listProfiles()).singleWhere((profile) => profile.selected);

Future<void> _start(
  WidgetTester tester,
  TutorialSession session,
  RepositoryProfile origin,
) async {
  unawaited(session.start(origin));
  await _frames(tester, 4);
}

/// 지금 대사 장면을 끝까지 넘긴다(대사 띠의 클릭과 같은 [TutorialFlowController.advanceLine]).
Future<void> _finishScene(WidgetTester tester, TutorialSession session) async {
  final flow = session.flow!;
  expect(flow.phase, TutorialPhase.dialogue, reason: '${flow.currentItem}');
  final index = flow.flowIndex;
  while (session.flow?.phase == TutorialPhase.dialogue &&
      session.flow?.flowIndex == index) {
    session.flow!.advanceLine();
    await tester.pump();
  }
  await _frames(tester);
}

/// 단계 완료 체크 뒤 다음 칸으로.
Future<void> _afterComplete(WidgetTester tester, String doneTitle) async {
  await tester.pump();
  expect(find.text(doneTitle), findsOneWidget);
  await tester.pump(_hold * 2);
  await _frames(tester);
}

/// 지금 단계가 완료 체크([doneTitle])가 될 때까지 짧게 넘기고(실제 Mock 스캔 · 적용), 다음 칸으로.
Future<void> _waitDone(
  WidgetTester tester,
  TutorialSession session,
  String doneTitle,
) async {
  for (
    var round = 0;
    round < 200 && session.flow!.phase == TutorialPhase.step;
    round++
  ) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  // 신호가 누르는 순간 났으면(루프가 돌지 않음) 완료 카드를 한 번 그린다.
  await tester.pump();
  final scan = session.scanSession.value;
  expect(
    session.flow!.phase,
    TutorialPhase.stepComplete,
    reason:
        'stage ${scan?.stage} ${scan?.progressCurrent}/${scan?.progressTotal}',
  );
  expect(find.text(doneTitle), findsOneWidget);
  await tester.pump(_hold * 2);
  await _frames(tester);
}

String? _stepId(TutorialSession session) => session.flow?.step?.id;

/// 지금 대사 장면(덧그림이 채운 글 — F3c-11).
List<PlanaLine> _shownLines(WidgetTester tester) => tester
    .widget<PlanaDialogueOverlay>(find.byType(PlanaDialogueOverlay))
    .scene
    .lines;

PlanFlowController _planFlow(WidgetTester tester) =>
    tester.widget<PlanFlowWorkspace>(find.byType(PlanFlowWorkspace)).flow;

/// 학생 [studentId]의 [step]번째 단계 id.
String _stageId(WidgetTester tester, String studentId, [int step = 1]) =>
    _planFlow(tester).draft.stages
        .singleWhere(
          (stage) => stage.studentId == studentId && stage.step == step,
        )
        .id;

/// 스킬 넷(EX · 기본 · 강화 · 서브)을 편집기로 맞춘다(스테퍼 대신).
Future<void> _setSkills(
  WidgetTester tester,
  String stageId,
  List<int> values,
) async {
  final editor = tester
      .widget<PlanFlowGoalBody>(find.byType(PlanFlowGoalBody))
      .editor;
  for (final (index, key) in const [
    'ex_skill',
    'skill1',
    'skill2',
    'skill3',
  ].indexed) {
    editor.setTarget(stageId, key, values[index]);
    await tester.pump();
  }
}

/// 대사 장면이 끝나고 [stepId] 단계 카드가 될 때까지 넘긴다.
Future<void> _toStep(
  WidgetTester tester,
  TutorialSession session,
  String stepId,
) async {
  while (session.flow!.phase == TutorialPhase.dialogue) {
    await _finishScene(tester, session);
  }
  await _frames(tester, 6);
  expect(_stepId(session), stepId);
}

/// 지금 단계 카드 사각형.
Rect _cardRect(WidgetTester tester) =>
    tester.getRect(find.byType(TutorialStepCard));

/// 카드가 [key] 대상(조각마다)을 가리지 않는다(F3c-6 카드 자리 규칙 7, F3c-8 규칙 8 — 1280×720도). 기준 viewport의
/// 카드는 줄이지 않는다.
void _expectCardAvoids(
  WidgetTester tester,
  TutorialSession session,
  String key,
) {
  final card = _cardRect(tester);
  if (_walkthroughSizes.currentValue == const Size(2560, 1392)) {
    expect(card.width, session.flow!.step!.cardWidth);
  }
  final rects = session.hooks.registry.rectsOf(key);
  expect(rects, isNotEmpty, reason: key);
  for (final rect in rects) {
    expect(card.overlaps(rect), isFalse, reason: '$key $rect · card $card');
  }
}

/// 단계 순서 보드 카드 [stageId]를 끌어 [phaseId] 칸에 놓는다(실제 끌기). 놓는 곳은 칸 가운데 줄에서 단계 카드 · 보드
/// 카드에 가리지 않은 첫 자리(칸 오른쪽부터 — 사람이 보이는 칸 빈 곳에 놓듯이).
Future<void> _dragToLane(
  WidgetTester tester,
  String stageId,
  String phaseId,
) async {
  final card = find.byKey(ValueKey('plan-flow-order-card-$stageId'));
  final lane = tester.getRect(
    find.byKey(ValueKey('plan-flow-order-lane-$phaseId')),
  );
  final covered = [
    _cardRect(tester),
    for (final element
        in find
            .byWidgetPredicate(
              (widget) =>
                  widget.key is ValueKey<String> &&
                  RegExp(
                    r'^plan-flow-order-card-[^-]+-stage-\d+$',
                  ).hasMatch((widget.key! as ValueKey<String>).value),
            )
            .evaluate())
      tester.getRect(find.byWidget(element.widget)),
  ];
  final drop = [
    for (final fraction in const [0.8, 0.65, 0.5, 0.35, 0.2])
      Offset(lane.left + lane.width * fraction, lane.center.dy),
  ].firstWhere((point) => !covered.any((rect) => rect.contains(point)));
  final gesture = await tester.startGesture(
    tester.getCenter(card),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(const Offset(0, 30));
  await tester.pump();
  await gesture.moveTo(drop);
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

/// 한 바퀴 크기(F3c-6): 기준 viewport · 1280×720.
final _walkthroughSizes = ValueVariant<Size>({
  const Size(2560, 1392),
  const Size(1920, 1080),
  const Size(1280, 720),
});

void main() {
  testWidgets(
    'Mock walkthrough: start → 1~10 → done → back to the first account',
    (tester) async {
      final service = MockAppService();
      final session = await _pumpApp(
        tester,
        service,
        size: _walkthroughSizes.currentValue!,
      );
      final origin = await _origin(service);
      final hooks = session.hooks;
      await _start(tester, session, origin);

      expect(session.status, TutorialSessionStatus.running);
      expect(session.practiceProfile!.isPractice, isTrue);
      expect(find.byKey(PlanaDialogueOverlay.overlayKey), findsOneWidget);
      expect(find.byKey(tutorialHeaderChipKey), findsOneWidget);
      expect(hooks.signals.listener, isNotNull);

      // 프라나 01 → 02(바탕: 홈 연결 패널).
      await _finishScene(tester, session);
      expect(session.flow!.scene!.id, 'plana-02');
      expect(find.byKey(const ValueKey('home-connect-panel')), findsOneWidget);
      await _finishScene(tester, session);

      // 1단계: 가상 게임 창 고르기 → 선택한 창 사용(실제 화면 동작).
      expect(_stepId(session), '1');
      expect(find.text(tutorialSteps['1']!.title!), findsOneWidget);
      expect(
        hooks.registry.geometryOf(TutorialTargets.connectUseSelectedWindow),
        isNotNull,
      );
      expect(find.byType(TutorialHighlightRing), findsOneWidget);
      await tester.tap(
        find.byKey(
          const ValueKey('home-connect-panel-row-$practiceVirtualTargetId'),
        ),
      );
      await tester.pump();
      expect(session.flow!.checkStates.first, TutorialCheckState.done);
      await tester.tap(find.byKey(const ValueKey('home-connect-panel-use')));
      await _afterComplete(tester, '연결했습니다');

      // 프라나 03(바탕: 스캔 탭) → 2단계: 학생 전체 → 스캔 시작 → 기다림(진행 수) → 끝.
      expect(session.flow!.scene!.id, 'plana-03');
      await _finishScene(tester, session);
      expect(_stepId(session), '2');
      // 바탕 장면이 이미 스캔 탭을 열었다 → '스캔 탭 열기' 체크.
      expect(session.flow!.checkStates.first, TutorialCheckState.done);
      expect(
        hooks.registry.geometryOf(TutorialTargets.scanStudentStartFullScan),
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('scan-pick-student-full')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(session.flow!.cardMode, TutorialCardMode.waiting);
      expect(find.text(tutorialSteps['2']!.waitTitle!), findsOneWidget);
      await _waitDone(tester, session, '스캔을 마쳤습니다');

      // 프라나 04(바탕: 학생 결과 검토) — 대사 2가 확인 필요 묶음을 밝힌다.
      expect(session.flow!.scene!.id, 'plana-04');
      // F3c-11: 대사 1 · 2 · 5의 수 = 검토 보드 분류 버튼 · 일괄 행이 그린 수(치환자 없음).
      int reviewCount(String filter) => int.parse(
        tester
            .widget<Text>(find.byKey(ValueKey('scan-review-count-$filter')))
            .data!,
      );
      final reviewCounts = TutorialStudentReviewCounts(
        changed: reviewCount('changed'),
        newStudents: reviewCount('newStudent'),
        uncertain: reviewCount('needsReview'),
        applicable: reviewCount('changed'),
      );
      expect(hooks.facts.values.studentReview, reviewCounts);
      expect(find.text('${reviewCounts.applicable}명 한 번에 적용'), findsOneWidget);
      final reviewValues = TutorialScriptValues(studentReview: reviewCounts);
      for (final (index, template) in const [
        (0, tutorialLineReviewCounts),
        (1, tutorialLineReviewUncertain),
        (4, tutorialLineReviewApply),
      ]) {
        final text = _shownLines(tester)[index].text;
        expect(text, tutorialScriptText(template, reviewValues));
        expect(text, isNot(contains('{')));
      }
      expect(
        _shownLines(tester)[0].text,
        contains('달라진 학생은 ${reviewCounts.changed}명'),
      );
      session.flow!.advanceLine();
      await _frames(tester, 3);
      expect(
        session.flow!.revealKeys,
        contains(TutorialTargets.studentReviewUncertainGroup),
      );
      expect(
        hooks.registry.geometryOf(TutorialTargets.studentReviewUncertainGroup),
        isNotNull,
      );
      // F3c-9: 대사 4가 유우카 폴백 확인 칸을 밝힌다 — v2 합성 crop이 그 칸에 그려진다.
      while (session.flow!.lineIndex < 3) {
        session.flow!.advanceLine();
        await tester.pump();
      }
      await _frames(tester, 3);
      expect(
        session.flow!.revealKeys,
        contains(TutorialTargets.studentReviewFallbackCheck),
      );
      expect(
        hooks.registry.geometryOf(TutorialTargets.studentReviewFallbackCheck),
        isNotNull,
      );
      expect(
        find.byKey(const ValueKey('scan-review-fallback-crop')),
        findsOneWidget,
      );
      await _finishScene(tester, session);

      // 3단계: 6명 한 번에 적용(F3c-11: 카드의 수 = 일괄 행 버튼의 수).
      expect(_stepId(session), '3');
      expect(
        find.text("'${reviewCounts.applicable}명 한 번에 적용'을 눌러 주십시오."),
        findsOneWidget,
      );
      expect(
        hooks.registry.geometryOf(TutorialTargets.studentReviewApplyChanged),
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('scan-review-bulk-apply')));
      await _waitDone(tester, session, '적용했습니다');
      // F3c-5: 남은 후보(새 학생 1 · 확인 필요 2)는 튜토리얼이 임시 계정에서 폐기 경로로 정리한다(CF 결정 (a)).
      await _frames(tester, 3);
      final scan = session.scanSession.value!;
      expect(scan.profile!.id, session.practice!.profileId);
      expect(session.clearedCandidates, 3);
      expect(
        scan.candidates.values.where(
          (candidate) => scan.candidateResolution(candidate) == null,
        ),
        isEmpty,
      );

      // 프라나 05(바탕: 학생 탭) → 4단계: 학생 · 상세 · 계산기 · 목표 +.
      expect(session.flow!.scene!.id, 'plana-05');
      await _finishScene(tester, session);
      expect(_stepId(session), '4');
      expect(find.byKey(const ValueKey('tutorial-card-note')), findsOneWidget);
      expect(find.text(tutorialCandidatesClearedNote), findsOneWidget);
      // 학생 · 상세 · 계산기 · 목표 신호는 hooks 출구로(실제 화면 신호는 tutorial_targets_f3c2_test의 계산기 시험이 본다 —
      // 임시 계정 그리드는 전체 카탈로그라 첫 화면에 보유 학생 카드가 없다).
      for (final signal in const [
        TutorialSignals.studentOpened,
        TutorialSignals.studentDetailOpened,
        TutorialSignals.studentCalculatorOpened,
      ]) {
        hooks.signals.emit(signal);
        await tester.pump();
      }
      expect(
        session.flow!.checkStates.take(3),
        everyElement(TutorialCheckState.done),
      );
      hooks.signals.emit(TutorialSignals.studentCalculatorTargetChanged);
      await _afterComplete(tester, '목표를 바꿨습니다');

      // 프라나 06(바탕: 스캔 탭) → 5단계: 카드(아이템 2종 고르기 · 시작 강조) → 진행 창 한 줄 → 끝.
      expect(session.flow!.scene!.id, 'plana-06');
      await _finishScene(tester, session);
      expect(_stepId(session), '5');
      expect(find.text('아이템 2종을 고르고 스캔을 시작해 주십시오'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-pick-item-tech_notes')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('scan-pick-item-tactical_bd')),
      );
      await _frames(tester, 2);
      expect(
        hooks.registry.geometryOf(TutorialTargets.scanItemStart),
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(session.flow!.cardMode, TutorialCardMode.waiting);
      expect(find.byKey(TutorialOverlay.inlineKey), findsOneWidget);
      await _waitDone(tester, session, '아이템 스캔을 마쳤습니다');
      expect(session.flow!.scene?.id, 'plana-07');
      await _finishScene(tester, session);

      // 6단계: 승인한 칸 적용(확인 필요 2칸 승인은 hooks 출구 — 칸 고르기 · 승인 순서는 아이템 검토 시험 몫).
      expect(_stepId(session), '6');
      // F3c-11: 카드의 수 = 주 버튼의 지금 수 + 승인할 수 있는 확인 필요 칸(v2: 기본 승인 54 + 확인 필요 2 = 56).
      final items = hooks.facts.values.itemReview!;
      final approvedNow = int.parse(
        RegExp(r'\d+')
            .firstMatch(
              tester
                  .widget<Text>(
                    find.byKey(const ValueKey('scan-item-apply-title')),
                  )
                  .data!,
            )!
            .group(0)!,
      );
      expect(items.reviewCells, 2);
      expect(items.approvedAfterReview, approvedNow + items.reviewCells);
      expect(items.approvedAfterReview, 56);
      expect(
        find.text("'승인한 ${items.approvedAfterReview}칸 인벤토리에 적용'을 눌러 주십시오."),
        findsOneWidget,
      );
      expect(find.text('확인 필요 ${items.reviewCells}칸 승인'), findsOneWidget);
      hooks.signals.emit(TutorialSignals.itemReviewUncertainApproved);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-item-apply')));
      await _waitDone(tester, session, '적용했습니다');

      // 프라나 08(바탕: 계획 만들기 1 — 계획 탭이 임시 계정을 읽고 대본 7명을 고른 흐름).
      expect(find.byKey(const ValueKey('tutorial-card-note')), findsNothing);
      await _toStep(tester, session, '7-1');
      expect(_planFlow(tester).step, PlanFlowStep.students);
      expect(_planFlow(tester).draft.studentIds.toSet(), {
        'akane',
        'kanna_swimsuit',
        'maki',
        'mika',
        'himari_battle',
        'shiroko_swimsuit',
        'neru_school_uniform',
      });
      expect(
        _planFlow(tester).context.repositoryState.profileId,
        session.practice!.profileId,
      );
      // 7-1: '다음 · 목표 정하기'(실제).
      await tester.tap(find.byKey(const ValueKey('plan-flow-next')));
      await _waitDone(tester, session, '학생을 골랐습니다');

      // 프라나 08c → 7-2: 한 번에 MAX를 고르고 '고른 7명 모두 한 번에 MAX로'(실제). F3c-10: 두 하위 단계 — ① 지금 학생의
      // '한 번에 MAX' 강조 → ② '고른 7명 모두' 강조.
      await _toStep(tester, session, '7-2');
      expect(_planFlow(tester).step, PlanFlowStep.goals);
      expect(session.flow!.highlightKey, TutorialTargets.planStudentMaxPreset);
      expect(find.byType(TutorialHighlightRing), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plan-flow-goal-mode-max')));
      await tester.pump();
      expect(session.flow!.highlightKey, TutorialTargets.planAllMaxPreset);
      expect(session.flow!.phase, TutorialPhase.step);
      await tester.tap(find.byKey(const ValueKey('plan-flow-goal-apply-all')));
      await _waitDone(tester, session, 'MAX로 맞췄습니다');

      // 프라나 08g(바탕: 마키 탭) → 7-2b: 1단계 M/M/1/1(편집기).
      await _toStep(tester, session, '7-2b');
      final goalEditor = tester
          .widget<PlanFlowGoalBody>(find.byType(PlanFlowGoalBody))
          .editor;
      expect(goalEditor.studentId, 'maki');
      await _setSkills(tester, _stageId(tester, 'maki'), [5, 10, 1, 1]);
      await _waitDone(tester, session, '1단계를 정했습니다');

      // 7-2c: '단계 추가'(실제) → 2단계 M/M/7/7(편집기).
      expect(_stepId(session), '7-2c');
      await tester.tap(find.byKey(const ValueKey('plan-flow-goal-add-stage')));
      await tester.pump();
      final makiStage2 = goalEditor.stagesOf('maki').last.id;
      await _setSkills(tester, makiStage2, [5, 10, 7, 7]);
      await _waitDone(tester, session, '2단계를 더했습니다');

      // 프라나 08d(바탕: 계획 만들기 3) → 7-3: 보드는 칸 3개로 시작(사용자 결정 ⑥), 카드는 보드 카드 · 순위 칸을 가리지
      // 않는다(F3c-8: 두 크기 모두).
      // 시로코(수영복) · 히마리(무장) → 2순위, 아카네 → 3순위(실제 끌어 놓기 — 칸나(수영복) · 마키 · 미카는 이미 1순위).
      await _toStep(tester, session, '7-3');
      expect(_planFlow(tester).step, PlanFlowStep.order);
      final orderEditor = tester
          .widget<PlanFlowOrderBody>(find.byType(PlanFlowOrderBody))
          .editor;
      final lanes = _planFlow(tester).draft.phases;
      expect(lanes, hasLength(planTutorialOrderSlots));
      expect(lanes[2].stageIds, isEmpty);
      for (final studentId in const ['kanna_swimsuit', 'maki', 'mika']) {
        expect(lanes[0].stageIds, contains(_stageId(tester, studentId)));
      }
      _expectCardAvoids(tester, session, TutorialTargets.planOrderCards);
      _expectCardAvoids(tester, session, TutorialTargets.planOrderRankColumns);
      for (final (studentId, rank) in const [
        ('shiroko_swimsuit', 2),
        ('himari_battle', 2),
        ('akane', 3),
      ]) {
        await _dragToLane(
          tester,
          _stageId(tester, studentId),
          _planFlow(tester).draft.phases[rank - 1].id,
        );
        expect(
          _planFlow(tester).draft.laneIndexById[_stageId(tester, studentId)],
          rank - 1,
          reason: '$studentId · ${orderEditor.message}',
        );
        if (session.flow!.phase == TutorialPhase.step) {
          await _frames(tester, 2);
          _expectCardAvoids(tester, session, TutorialTargets.planOrderCards);
          _expectCardAvoids(
            tester,
            session,
            TutorialTargets.planOrderRankColumns,
          );
        }
      }
      await _waitDone(tester, session, '순위를 정했습니다');

      // 프라나 08e → 7-4: 칸나(수영복) 카드 아래 점을 아카네 카드로 끌어 놓기(실제 끌기).
      await _toStep(tester, session, '7-4');
      _expectCardAvoids(tester, session, TutorialTargets.planOrderCards);
      final kanna = _stageId(tester, 'kanna_swimsuit');
      final akane = _stageId(tester, 'akane');
      final dot = find.byKey(ValueKey('plan-flow-order-card-$kanna-dot'));
      final target = find.byKey(ValueKey('plan-flow-order-card-$akane'));
      final gesture = await tester.startGesture(tester.getCenter(dot));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, 24));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(target));
      await tester.pump();
      await gesture.up();
      await _waitDone(tester, session, '이어 붙였습니다');

      // 프라나 08f → 7-5: 네루(교복) · 마키 2단계를 나중에 칸으로(끌어 놓기 대신 편집기 move).
      await _toStep(tester, session, '7-5');
      _expectCardAvoids(tester, session, TutorialTargets.planOrderCards);
      _expectCardAvoids(tester, session, TutorialTargets.planOrderLaterLane);

      // ㉓ 2: 마키 2단계를 '나중에' 칸의 보이는 자리마다 실제로 끌어 놓는다(네루는 아직 칸에 — 단계가 끝나지 않는다).
      final makiLater = _stageId(tester, 'maki', 2);
      final neru = _stageId(tester, 'neru_school_uniform');
      final homeLane = _planFlow(tester).draft.laneIndexById[makiLater]!;
      final homePhaseId = _planFlow(tester).draft.phases[homeLane].id;
      final viewport = tester.getRect(
        find.byKey(const ValueKey('plan-flow-order-scroll')),
      );
      final failures = <String>[];
      var tried = 0;
      for (final fy in const [0.3, 0.55, 0.8]) {
        for (final fx in const [0.15, 0.3, 0.45, 0.6, 0.75, 0.9]) {
          final lane = tester.getRect(
            find.byKey(
              const ValueKey('plan-flow-order-lane-$planFlowDeferredLaneId'),
            ),
          );
          final visible = lane.intersect(viewport);
          if (visible.isEmpty) continue;
          final point = Offset(
            visible.left + visible.width * fx,
            visible.top + visible.height * fy,
          );
          if (_cardRect(tester).contains(point)) continue;
          tried += 1;
          await _dragTo(tester, makiLater, point);
          final draft = _planFlow(tester).draft;
          if (!draft.deferredStageIds.contains(makiLater)) {
            failures.add(
              '($fx, $fy) $point lane=${draft.laneIndexById[makiLater]} '
              'message=${orderEditor.message} hits=${_hitPath(tester, point)}',
            );
            continue;
          }
          expect(
            orderEditor.move(makiLater, phaseId: homePhaseId),
            isTrue,
            reason: orderEditor.message,
          );
          await tester.pump();
        }
      }
      expect(tried, greaterThan(6));
      expect(failures, isEmpty, reason: failures.join('\n'));

      // 네루(교복)를 먼저 실제로 옮기고, 마키 2단계는 '나중에' 칸에 놓인 네루 카드 위에 놓는다(사람이 흔히 놓는 자리).
      await _dragToLane(tester, neru, planFlowDeferredLaneId);
      expect(
        _planFlow(tester).draft.deferredStageIds,
        contains(neru),
        reason: orderEditor.message,
      );
      final neruCard = tester.getCenter(
        find.byKey(ValueKey('plan-flow-order-card-$neru')),
      );
      final onNeru = _hitPath(tester, neruCard);
      await _dragTo(tester, makiLater, neruCard);
      expect(
        _planFlow(tester).draft.deferredStageIds,
        contains(makiLater),
        reason: 'on neru $neruCard: ${orderEditor.message} · $onNeru',
      );
      await _waitDone(tester, session, '나중으로 옮겼습니다');
      expect(tester.takeException(), isNull);
    },
    variant: _walkthroughSizes,
  );
}

/// 단계 순서 보드 카드 [stageId]를 [point]에 실제로 끌어 놓는다.
Future<void> _dragTo(WidgetTester tester, String stageId, Offset point) async {
  final card = find.byKey(ValueKey('plan-flow-order-card-$stageId'));
  final gesture = await tester.startGesture(
    tester.getCenter(card),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(const Offset(0, 30));
  await tester.pump();
  await gesture.moveTo(point);
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

/// [point]의 hit 경로에서 위젯 쪽 대상 이름(진단용, 앞 8개).
String _hitPath(WidgetTester tester, Offset point) {
  final result = HitTestResult();
  WidgetsBinding.instance.hitTestInView(result, point, tester.view.viewId);
  return [
    for (final entry in result.path.take(8)) entry.target.runtimeType,
  ].join(' > ');
}
