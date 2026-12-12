// F3c-12: 사용자 USB Mock 빌드 피드백(2026-10-26, CM 분류 12:20 — 번호는 원문 번호).
// - ⑦ 7명 고르기: `design-review` 시나리오도 임시 계정이면 전체 카탈로그라 대본 7명이 모두 목록에 있고 미리 골라진다.
// - ① 대사 수 = 일괄 버튼 수 = 적용한 학생 수 = 임시 계정에서 이름을 읽을 수 있는 학생 수(전에는 시로코(수영복)가 목록 밖이라
//   화면에 5명). ② 의상 변형 학생 이름이 한국어(목록 밖이면 id 그대로 영문이었다).
// - ③ 4단계: 학생을 고른 뒤 '성장 계산기 열기' 동안 그 버튼 강조(외곽 = 버튼 모양), 열면 '+' 강조 · 섹션 보조 강조.
// - ④ 08 대사 3: 단계 목록 밝히기가 한 덩어리(줄 사이 틈도 밝다). ⑤ 08 대사 4: 그리드 칸 그대로 밝힌다(작업 공간 전체가
//   아니다). ⑥ 7-1 · 7-6: 사다리꼴 레일 버튼은 사다리꼴 외곽(왼쪽 위 모서리가 평행사변형처럼 잘리지 않는다).
// - ⑪ 계산기 뒤로가기 문구, ⑫⑭ '선택한 학생' 행: 초상이 늘 행 안(1280 · 2560), 축소는 밉맵(`FilterQuality.medium`).
// - 한 바퀴: `design-review` 시나리오로 처음부터 끝까지(2560 · 1280), 넘침 예외 0.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/focus_ring.dart';
import 'package:ba_planner_v7/ui/kit/stat_chart.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_history_charts.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_dialogue.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_step_card.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_tutorial_entry.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart'
    show StudentDiagonalGrid;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/synthetic_game_art.dart';

const _hold = Duration(milliseconds: 60);

/// 대본 7명(프라나 08 대사 4 순서).
const _scriptStudents = {
  'akane': '아카네',
  'kanna_swimsuit': '칸나(수영복)',
  'maki': '마키',
  'mika': '미카',
  'himari_battle': '히마리(무장)',
  'shiroko_swimsuit': '시로코(수영복)',
  'neru_school_uniform': '네루(교복)',
};

/// 두 크기(기준 viewport · 1280×720).
final _sizes = ValueVariant<Size>({
  const Size(2560, 1392),
  const Size(1280, 720),
});

/// 시나리오 × 크기(⑦ · ① · ② · ③ · ④ · ⑤ · ⑥ — 7-1까지).
final _scenarios = ValueVariant<(String, Size)>({
  for (final name in const ['default', 'design-review'])
    for (final size in const [Size(2560, 1392), Size(1280, 720)]) (name, size),
});

MockAppService _service(String scenario) =>
    createMockAppService(scenario: scenario == 'default' ? '' : scenario);

Future<TutorialSession> _pumpApp(
  WidgetTester tester,
  MockAppService service,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  addTearDown(service.dispose);
  final session = TutorialSession(service: service, completeHold: _hold);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    BAPlannerApp(
      service: service,
      showTitle: false,
      tutorial: true,
      tutorialSession: session,
    ),
  );
  await tester.pumpAndSettle();
  return session;
}

/// [count] × 100ms를 10ms씩 넘긴다(F3c-3 한 바퀴 시험과 같음 — 탭 전환 중간 시점을 지나치지 않게).
Future<void> _frames(WidgetTester tester, [int count = 8]) async {
  for (var index = 0; index < count * 10; index++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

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

Future<void> _afterComplete(WidgetTester tester, String doneTitle) async {
  await tester.pump();
  expect(find.text(doneTitle), findsOneWidget);
  await tester.pump(_hold * 2);
  await _frames(tester);
}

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
  await tester.pump();
  expect(session.flow!.phase, TutorialPhase.stepComplete);
  expect(find.text(doneTitle), findsOneWidget);
  // 4단계는 실제 계산기가 있으면 완료 체크를 3배 보인다(F3c-10).
  await tester.pump(_hold * 4);
  await _frames(tester);
}

Future<void> _toStep(
  WidgetTester tester,
  TutorialSession session,
  String stepId,
) async {
  while (session.flow!.phase == TutorialPhase.dialogue) {
    await _finishScene(tester, session);
  }
  await _frames(tester, 6);
  expect(session.flow?.step?.id, stepId);
}

/// 대사 [lineIndex]까지 넘긴다(지금 장면 안).
Future<void> _toLine(
  WidgetTester tester,
  TutorialSession session,
  int lineIndex,
) async {
  while (session.flow!.lineIndex < lineIndex) {
    session.flow!.advanceLine();
    await tester.pump();
  }
  await _frames(tester, 3);
}

List<PlanaLine> _shownLines(WidgetTester tester) => tester
    .widget<PlanaDialogueOverlay>(find.byType(PlanaDialogueOverlay))
    .scene
    .lines;

/// 지금 대사 구멍 경로(덧그림이 넘긴 밝힐 곳의 합).
Path _revealHoles(WidgetTester tester) => planaRevealHoles(
  tester
      .widget<PlanaDialogueOverlay>(find.byType(PlanaDialogueOverlay))
      .reveals,
)!;

/// 지금 주 강조 테두리 경로(조각 합 · 등록 외곽이면 [TutorialPathRing], 아니면 K1 사각형 테두리).
Path _mainRingPath(WidgetTester tester) {
  final paths = find.byWidgetPredicate(
    (widget) =>
        widget is TutorialPathRing &&
        widget.key != TutorialOverlay.sectionRingKey,
  );
  if (paths.evaluate().isNotEmpty) {
    return tester.widget<TutorialPathRing>(paths).path;
  }
  final ring = tester.widget<TutorialHighlightRing>(
    find.byType(TutorialHighlightRing),
  );
  return kitFocusRingPath(
    ring.target,
    shape: ring.shape,
    targetRadius: ring.targetRadius,
  );
}

/// 경로가 한 덩어리인가(닫힌 윤곽 하나).
int _contours(Path path) => path.computeMetrics().length;

PlanFlowController _planFlow(WidgetTester tester) =>
    tester.widget<PlanFlowWorkspace>(find.byType(PlanFlowWorkspace)).flow;

String _stageId(WidgetTester tester, String studentId, [int step = 1]) =>
    _planFlow(tester).draft.stages
        .singleWhere(
          (stage) => stage.studentId == studentId && stage.step == step,
        )
        .id;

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

Rect _cardRect(WidgetTester tester) =>
    tester.getRect(find.byType(TutorialStepCard));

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
  final gesture = await tester.startGesture(tester.getCenter(card));
  await tester.pump(const Duration(milliseconds: 20));
  await gesture.moveBy(const Offset(0, 30));
  await tester.pump();
  await gesture.moveTo(drop);
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

/// 학생 그리드에서 지금 눌리는 첫 카드(화면 안 · 튜토리얼 카드에 가리지 않은 것)를 누른다.
Future<void> _tapVisibleStudent(WidgetTester tester) async {
  final cards = find
      .descendant(
        of: find.byType(StudentDiagonalGrid),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              RegExp(
                r'^student-[a-z0-9_]+$',
              ).hasMatch((widget.key! as ValueKey<String>).value),
        ),
      )
      .hitTestable();
  expect(cards, findsWidgets);
  await tester.tap(cards.first);
  await tester.pump();
}

/// 레일 버튼 [key]의 사다리꼴 외곽 검사(⑥): 테두리가 버튼을 5px 바깥으로 감싸고(오른쪽은 사선 + 법선 5), 왼쪽 변은 세로라
/// 가운데 높이의 왼쪽 3.5px 바깥이 안이다 — K1 평행사변형이면 그 자리는 사선 밖이다(두 크기 모두).
void _expectTrapezoidRing(WidgetTester tester, String key) {
  final button = tester.getRect(find.byKey(ValueKey(key)));
  final ring = _mainRingPath(tester);
  final bounds = ring.getBounds();
  expect(
    bounds.left,
    closeTo(button.left - kitFocusRingOffset, 1),
    reason: key,
  );
  expect(bounds.top, closeTo(button.top - kitFocusRingOffset, 1), reason: key);
  expect(
    bounds.right,
    closeTo(
      button.right +
          diagonalCutDepth(kitFocusRingOffset) +
          diagonalNormalInset(kitFocusRingOffset),
      1,
    ),
    reason: key,
  );
  expect(bounds.bottom, closeTo(button.bottom + kitFocusRingOffset, 1));
  final leftMiddle = Offset(button.left - 3.5, button.center.dy);
  expect(ring.contains(leftMiddle), isTrue, reason: key);
  expect(kitFocusRingPath(button).contains(leftMiddle), isFalse, reason: key);
  expect(ring.contains(button.bottomRight + const Offset(3, 0)), isFalse);
}

/// K2 #27: '시나리오로 저장'은 우측 트림 버튼(오른쪽 세로 · 왼쪽 `/`)이라 외곽은 [_expectTrapezoidRing]을 180° 돌린
/// 모양이다 — 왼쪽은 사선 + 법선 5, 오른쪽 변은 세로라 가운데 높이의 오른쪽 3.5px 바깥이 안이다.
void _expectTrimRightRing(WidgetTester tester, String key) {
  final button = tester.getRect(find.byKey(ValueKey(key)));
  final ring = _mainRingPath(tester);
  final bounds = ring.getBounds();
  expect(
    bounds.left,
    closeTo(
      button.left -
          diagonalCutDepth(kitFocusRingOffset) -
          diagonalNormalInset(kitFocusRingOffset),
      1,
    ),
    reason: key,
  );
  expect(bounds.top, closeTo(button.top - kitFocusRingOffset, 1), reason: key);
  expect(
    bounds.right,
    closeTo(button.right + kitFocusRingOffset, 1),
    reason: key,
  );
  expect(bounds.bottom, closeTo(button.bottom + kitFocusRingOffset, 1));
  final rightMiddle = Offset(button.right + 3.5, button.center.dy);
  expect(ring.contains(rightMiddle), isTrue, reason: key);
  expect(kitFocusRingPath(button).contains(rightMiddle), isFalse, reason: key);
  expect(ring.contains(button.topLeft - const Offset(3, 0)), isFalse);
}

/// 넘침 · 예외가 없는지 [where]에서 본다(찾기 쉽게 자리 이름을 붙인다).
void _expectClean(WidgetTester tester, String where) {
  final error = tester.takeException();
  if (error is FlutterError) {
    debugPrint('[$where] ${error.toStringDeep()}');
  }
  expect(error, isNull, reason: where);
}

/// 1~6단계(③ 4단계는 실제 화면 동작)를 지나 프라나 08 앞까지. ① · ② · ③을 단언하고 검토 수를 돌려준다.
Future<int> _walkToPlan(
  WidgetTester tester,
  TutorialSession session,
  MockAppService service,
) async {
  final hooks = session.hooks;
  await _finishScene(tester, session);
  await _finishScene(tester, session);
  // 1단계.
  await tester.tap(
    find.byKey(
      const ValueKey('home-connect-panel-row-$practiceVirtualTargetId'),
    ),
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('home-connect-panel-use')));
  await _afterComplete(tester, '연결했습니다');
  _expectClean(tester, 'walk 1');
  // 2단계.
  await _finishScene(tester, session);
  await tester.tap(find.byKey(const ValueKey('scan-pick-student-full')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
  await tester.pump();
  await _waitDone(tester, session, '스캔을 마쳤습니다');
  _expectClean(tester, 'walk 2');

  // 프라나 04 · 3단계(①): 대사 5의 수 = 분류 버튼 '바뀐 학생' = 일괄 버튼.
  expect(session.flow!.scene!.id, 'plana-04');
  final changed = int.parse(
    tester
        .widget<Text>(find.byKey(const ValueKey('scan-review-count-changed')))
        .data!,
  );
  expect(
    _shownLines(tester)[0].text,
    '스캔이 완료되면, 다음과 같이 기록과 달라진 학생, 새로 인식된 학생이 표시됩니다.',
  );
  expect(_shownLines(tester)[4].text, contains('맞는 $changed명만'));
  expect(find.text('$changed명 한 번에 적용'), findsOneWidget);
  await _finishScene(tester, session);
  expect(session.flow!.step!.id, '3');
  expect(find.text("'$changed명 한 번에 적용'을 눌러 주십시오."), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('scan-review-bulk-apply')));
  await _waitDone(tester, session, '적용했습니다');
  _expectClean(tester, 'walk 3');
  // ①: 적용한 학생 수 = 대사 수, 그 학생 모두 지금 목록에서 이름을 읽는다(② 한국어).
  final practiceId = session.practice!.profileId;
  final applied = (await service.loadRepositoryState(practiceId)).students;
  expect(applied, hasLength(changed));
  final catalog = {
    for (final entry in await service.listStudents()) entry.studentId: entry,
  };
  for (final student in applied) {
    final name = catalog[student.studentId]?.displayName;
    expect(name, isNotNull, reason: student.studentId);
    expect(RegExp(r'[가-힣]').hasMatch(name!), isTrue, reason: name);
  }

  // 프라나 05 · 4단계(③): 학생 → 계산기 열기 버튼 강조 → '+' 강조 · 섹션 보조 강조.
  await _finishScene(tester, session);
  expect(session.flow!.step!.id, '4');
  expect(session.flow!.highlightKey, TutorialTargets.studentOpenCalculator);
  await _tapVisibleStudent(tester);
  await _frames(tester, 3);
  expect(session.flow!.checkStates[2], TutorialCheckState.current);
  final button = tester.getRect(
    find.byKey(const ValueKey('student-open-calculator')),
  );
  final calculatorRing = _mainRingPath(tester).getBounds();
  expect(calculatorRing.left, closeTo(button.left, 1));
  expect(calculatorRing.top, closeTo(button.top, 1));
  expect(calculatorRing.right, closeTo(button.right, 1));
  expect(calculatorRing.bottom, closeTo(button.bottom, 1));
  expect(find.byKey(TutorialOverlay.sectionRingKey), findsNothing);
  await tester.tap(find.byKey(const ValueKey('student-open-calculator')));
  await _frames(tester, 6);
  expect(session.flow!.highlightKey, TutorialTargets.calculatorLevelTargetPlus);
  expect(find.byType(TutorialHighlightRing), findsOneWidget);
  expect(find.byKey(TutorialOverlay.sectionRingKey), findsOneWidget);
  // ⑪: 머리말 뒤로가기 칩.
  expect(
    find.descendant(
      of: find.byKey(const ValueKey('page-header-back-chip')),
      matching: find.text('← 학생 목록으로 돌아가기'),
    ),
    findsOneWidget,
  );
  final plus = find.byKey(const ValueKey('calculator-row-level-increase'));
  await tester.ensureVisible(plus);
  await tester.tap(plus);
  await _waitDone(tester, session, '목표를 바꿨습니다');
  _expectClean(tester, 'walk 4');

  // 5단계(실제).
  await _finishScene(tester, session);
  expect(session.flow!.step!.id, '5');
  await tester.tap(find.byKey(const ValueKey('scan-pick-item-tech_notes')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('scan-pick-item-tactical_bd')));
  await _frames(tester, 2);
  await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
  await tester.pump();
  await _waitDone(tester, session, '아이템 스캔을 마쳤습니다');
  _expectClean(tester, 'walk 5');
  await _finishScene(tester, session);
  // 6단계(확인 필요 승인은 hooks 출구 — F3c-3 한 바퀴와 같음, '적용'은 실제).
  expect(session.flow!.step!.id, '6');
  hooks.signals.emit(TutorialSignals.itemReviewUncertainApproved);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('scan-item-apply')));
  await _waitDone(tester, session, '적용했습니다');
  _expectClean(tester, 'walk 6');
  return changed;
}

/// 프라나 08(④ 대사 3 단계 목록 · ⑤ 대사 4 그리드)과 7-1(⑦ 7명 · ⑥ '다음' 사다리꼴)을 본다.
Future<void> _checkPlanStudents(
  WidgetTester tester,
  TutorialSession session,
) async {
  expect(session.flow!.scene!.id, 'plana-08');
  final registry = session.hooks.registry;
  // ④: 대사 3 — 단계 목록 4줄이 한 대상(외곽 하나)이고, 구멍은 한 덩어리라 줄 사이 틈도 밝다.
  await _toLine(tester, session, 2);
  expect(session.flow!.revealKeys, [TutorialTargets.planStepList]);
  final list = registry.geometriesOf(TutorialTargets.planStepList);
  expect(list, hasLength(1));
  expect(list.single.outline, isNotNull);
  final steps = [
    for (var number = 1; number <= 4; number++)
      tester.getRect(find.byKey(ValueKey('plan-flow-step-$number'))),
  ];
  final holes = _revealHoles(tester);
  expect(_contours(holes), 1);
  for (final step in steps) {
    expect(holes.contains(step.center), isTrue);
    expect(holes.contains(step.topLeft + const Offset(2, 2)), isTrue);
  }
  for (var index = 0; index < 3; index++) {
    final gap = Offset(
      steps[index].left + 40,
      (steps[index].bottom + steps[index + 1].top) / 2,
    );
    expect(holes.contains(gap), isTrue, reason: '줄 사이 틈 $index');
  }
  // 오른쪽 사선 바깥은 어둡다(끝 줄 아래 오른쪽).
  expect(holes.contains(steps.last.bottomRight + const Offset(8, 2)), isFalse);

  // ⑤: 대사 4 — 그리드 칸 그대로(사선 판), 고른 학생 판 · 작업 공간 전체가 아니다.
  await _toLine(tester, session, 3);
  expect(session.flow!.revealKeys, [TutorialTargets.planStudentGrid]);
  final grid = tester.getRect(
    find.byKey(const ValueKey('plan-flow-student-grid-container')),
  );
  final reveal = _revealHoles(tester);
  final bounds = reveal.getBounds();
  expect(bounds.left, closeTo(grid.left, 1));
  expect(bounds.top, closeTo(grid.top, 1));
  expect(bounds.right, closeTo(grid.right, 1));
  expect(bounds.bottom, closeTo(grid.bottom, 1));
  expect(reveal.contains(grid.center), isTrue);
  // 사선 판: 왼쪽 위 · 오른쪽 아래 모서리는 밖.
  expect(reveal.contains(grid.topLeft + const Offset(3, 3)), isFalse);
  expect(reveal.contains(grid.bottomRight - const Offset(3, 3)), isFalse);
  final aside = tester.getRect(
    find.byKey(const ValueKey('plan-flow-group-info')),
  );
  expect(reveal.contains(aside.center), isFalse);
  // 고른 학생 판 키도 작업 공간 전체가 아니라 'C 보조' 섹션이다.
  final selected = registry.geometryOf(TutorialTargets.planSelectedStudents)!;
  expect(selected.rect.left, greaterThan(grid.right - grid.width * 0.1));

  // 7-1(⑦ · ⑥).
  await _finishScene(tester, session);
  expect(session.flow!.step!.id, '7-1');
  expect(_planFlow(tester).step, PlanFlowStep.students);
  expect(
    _planFlow(tester).draft.studentIds.toSet(),
    _scriptStudents.keys.toSet(),
  );
  expect(find.text('7명 골랐습니다'), findsOneWidget);
  final catalog = _planFlow(tester).context.catalog;
  for (final MapEntry(key: id, value: name) in _scriptStudents.entries) {
    expect(catalog[id]?.displayName, name);
  }
  expect(session.flow!.highlightKey, TutorialTargets.planNextToGoals);
  _expectTrapezoidRing(tester, 'plan-flow-next');
}

void main() {
  test('rail ring path: trapezoid 5px outside, K1 offsets on each edge', () {
    const size = Size(358, 56);
    final path = tutorialRailRingPath(size);
    final bounds = path.getBounds();
    expect(bounds.left, closeTo(-5, 0.01));
    expect(bounds.top, closeTo(-5, 0.01));
    expect(bounds.bottom, closeTo(61, 0.01));
    expect(
      bounds.right,
      closeTo(358 + diagonalCutDepth(5) + diagonalNormalInset(5), 0.01),
    );
    // 왼쪽 세로 변: 위 · 아래 모두 x = −5 근처가 안.
    expect(path.contains(const Offset(-3, 5)), isTrue);
    expect(path.contains(const Offset(-3, 50)), isTrue);
    // 오른쪽 사선: 아래 오른쪽은 밖.
    expect(path.contains(const Offset(357, 55)), isFalse);
    expect(path.contains(const Offset(357, 1)), isTrue);
    // 기울기를 주면(레일 섹션 사선 묶음) 아래 오른쪽이 그만큼 들어간다.
    final steep = tutorialRailRingPath(const Size(500, 372), bottomCut: 80);
    final metric = steep.computeMetrics().single;
    final points = <Offset>[
      for (var d = 0.0; d < metric.length; d += 4)
        metric.getTangentForOffset(d)?.position ?? Offset.zero,
    ];
    final rightAtBottom = points
        .where((point) => point.dy > 370)
        .map((point) => point.dx)
        .reduce((a, b) => a > b ? a : b);
    expect(rightAtBottom, lessThan(500 - 80 + 8));
    expect(rightAtBottom, greaterThan(500 - 80));
  });

  test('step 4 highlight: open-calculator button until it opens, then "+"', () {
    final flow = TutorialFlowController(
      flow: const [TutorialStepItem('4')],
      completeHold: _hold,
    );
    addTearDown(flow.dispose);
    flow.start();
    expect(flow.highlightKey, TutorialTargets.studentOpenCalculator);
    flow.signal(TutorialSignals.studentOpened);
    flow.signal(TutorialSignals.studentDetailOpened);
    expect(flow.highlightKey, TutorialTargets.studentOpenCalculator);
    flow.signal(TutorialSignals.studentCalculatorOpened);
    expect(flow.highlightKey, TutorialTargets.calculatorLevelTargetPlus);
    // 08 대사 4는 그리드를 밝힌다.
    expect(tutorialScenes['plana-08']!.lines[3].revealKeys, [
      TutorialTargets.planStudentGrid,
    ]);
  });

  testWidgets(
    '1-6 + plana-08 + 7-1: 7 students, counts, step 4/08/7-1 highlights',
    (tester) async {
      final (scenario, size) = _scenarios.currentValue!;
      final service = _service(scenario);
      final session = await _pumpApp(tester, service, size);
      final origin = (await service.listProfiles()).singleWhere(
        (profile) => profile.selected,
      );
      unawaited(session.start(origin));
      await _frames(tester, 4);
      await _walkToPlan(tester, session, service);
      // ⑦: 임시 계정 학생 목록에 대본 7명(이름 한국어).
      final students = {
        for (final entry in await service.listStudents())
          entry.studentId: entry.displayName,
      };
      for (final MapEntry(key: id, value: name) in _scriptStudents.entries) {
        expect(students[id], name, reason: '$scenario $id');
      }
      await _checkPlanStudents(tester, session);
      expect(tester.takeException(), isNull);
    },
    variant: _scenarios,
  );

  testWidgets(
    'design-review walkthrough: start → 1~10 → done → back to the review account',
    (tester) async {
      final size = _sizes.currentValue!;
      final service = MockDesignReviewScenario();
      final session = await _pumpApp(tester, service, size);
      final hooks = session.hooks;
      final origin = (await service.listProfiles()).singleWhere(
        (profile) => profile.selected,
      );
      expect(origin.displayName, designReviewAccountName);
      // 일반 계정에서는 검수 데이터 그대로(170명).
      expect(await service.listStudents(), hasLength(170));
      unawaited(session.start(origin));
      await _frames(tester, 4);
      expect(session.status, TutorialSessionStatus.running);

      await _walkToPlan(tester, session, service);
      // 임시 계정 동안은 전체 카탈로그.
      expect((await service.listStudents()).length, greaterThan(170));
      await _checkPlanStudents(tester, session);
      await tester.tap(find.byKey(const ValueKey('plan-flow-next')));
      await _waitDone(tester, session, '학생을 골랐습니다');
      _expectClean(tester, 'lap 1');

      // 7-2: 지금 학생 '한 번에 MAX' → '고른 7명 모두'(실제).
      await _toStep(tester, session, '7-2');
      await tester.tap(find.byKey(const ValueKey('plan-flow-goal-mode-max')));
      await tester.pump();
      expect(session.flow!.highlightKey, TutorialTargets.planAllMaxPreset);
      expect(find.text('고른 7명 모두 한 번에 MAX로'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plan-flow-goal-apply-all')));
      await _waitDone(tester, session, 'MAX로 맞췄습니다');
      _expectClean(tester, 'lap 2');

      // 7-2b · 7-2c(편집기 · '단계 추가' 실제).
      await _toStep(tester, session, '7-2b');
      final goalEditor = tester
          .widget<PlanFlowGoalBody>(find.byType(PlanFlowGoalBody))
          .editor;
      await _setSkills(tester, _stageId(tester, 'maki'), [5, 10, 1, 1]);
      await _waitDone(tester, session, '1단계를 정했습니다');
      _expectClean(tester, 'lap 3');
      await tester.tap(find.byKey(const ValueKey('plan-flow-goal-add-stage')));
      await tester.pump();
      await _setSkills(tester, goalEditor.stagesOf('maki').last.id, [
        5,
        10,
        7,
        7,
      ]);
      await _waitDone(tester, session, '2단계를 더했습니다');
      _expectClean(tester, 'lap 4');

      // 7-3: 시로코(수영복) · 히마리(무장) → 2순위, 아카네 → 3순위(실제 끌어 놓기).
      await _toStep(tester, session, '7-3');
      final orderEditor = tester
          .widget<PlanFlowOrderBody>(find.byType(PlanFlowOrderBody))
          .editor;
      expect(_planFlow(tester).draft.phases, hasLength(planTutorialOrderSlots));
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
        if (session.flow!.phase == TutorialPhase.step) await _frames(tester, 2);
      }
      await _waitDone(tester, session, '순위를 정했습니다');
      _expectClean(tester, 'lap 5');

      // 7-4: 칸나(수영복) 점 → 아카네(실제 끌기).
      await _toStep(tester, session, '7-4');
      final kanna = _stageId(tester, 'kanna_swimsuit');
      final akane = _stageId(tester, 'akane');
      final gesture = await tester.startGesture(
        tester.getCenter(
          find.byKey(ValueKey('plan-flow-order-card-$kanna-dot')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, 24));
      await tester.pump();
      await gesture.moveTo(
        tester.getCenter(find.byKey(ValueKey('plan-flow-order-card-$akane'))),
      );
      await tester.pump();
      await gesture.up();
      await _waitDone(tester, session, '이어 붙였습니다');
      _expectClean(tester, 'lap 6');

      // 7-5: 네루(교복) · 마키 2단계 → 나중에(편집기 move).
      await _toStep(tester, session, '7-5');
      for (final stageId in [
        _stageId(tester, 'neru_school_uniform'),
        _stageId(tester, 'maki', 2),
      ]) {
        expect(
          orderEditor.move(stageId, phaseId: planFlowDeferredLaneId),
          isTrue,
          reason: orderEditor.message,
        );
        await tester.pump();
      }
      await _waitDone(tester, session, '나중으로 옮겼습니다');
      _expectClean(tester, 'lap 7');

      // 7-6: '시나리오로 저장'(⑥ 같은 종류 — 버튼 모양 외곽, 실제 누르기). K2 #27: 우측 트림이라 외곽도 우측 트림.
      await _toStep(tester, session, '7-6');
      expect(_planFlow(tester).step, PlanFlowStep.save);
      _expectTrimRightRing(tester, 'plan-flow-save-confirm');
      await tester.tap(find.byKey(const ValueKey('plan-flow-save-confirm')));
      await _waitDone(tester, session, '시나리오로 저장했습니다');
      _expectClean(tester, 'lap 8');

      // 8: '나란히 비교'(창 아래로 나가면 hooks 출구 — F3c-3과 같음).
      await _toStep(tester, session, '8');
      final compare = find.byKey(const ValueKey('plan-scenario-compare-run'));
      if (tester.getRect(compare).bottom <= tester.view.physicalSize.height) {
        await tester.tap(compare);
      } else {
        hooks.signals.emit(TutorialSignals.scenarioCompareOpened);
      }
      await _waitDone(tester, session, '나란히 비교했습니다');
      _expectClean(tester, 'lap 9');
      expect(session.flow!.scene!.id, 'plana-09d');
      session.flow!.advanceLine();
      await _frames(tester, 2);
      expect(_shownLines(tester)[1].text, isNot(contains('{')));
      await _finishScene(tester, session);

      // 프라나 10 → 9: 임시 계정 활성 계획 = 7-6 시나리오, 부족 1위 행(실제).
      expect(session.flow!.scene!.id, 'plana-10');
      await _frames(tester, 4);
      expect(session.planApplied, isTrue, reason: session.notice);
      await _toStep(tester, session, '9');
      final top = hooks.registry.geometryOf(
        TutorialTargets.inventoryShortageTopRow,
      );
      expect(top, isNotNull);
      expect(session.shortageEmpty, isFalse);
      await tester.tapAt(top!.rect.center);
      await _waitDone(tester, session, '확인했습니다');
      _expectClean(tester, 'lap 10');

      // 10: 통계 성장 추이 점(실제).
      await _toStep(tester, session, '10');
      expect(session.shellSection, AppSection.statistics);
      const chart = ValueKey('statistics-a6-chart');
      await tester.ensureVisible(find.byKey(chart));
      await _frames(tester, 2);
      final frame = tester.widget<StatChartFrame>(find.byKey(chart));
      final points =
          (frame.painter as StatisticsGrowthTrendPainter).points.length;
      expect(points, greaterThanOrEqualTo(2));
      await tester.tapAt(
        tester.getTopLeft(find.byKey(chart)) +
            frame.toLocal(
              Offset(
                StatisticsA6Geometry.xOf(points - 1, points),
                StatisticsA6Geometry.baseline - 30,
              ),
            ),
      );
      await tester.pump();
      await _waitDone(tester, session, '확인했습니다');
      _expectClean(tester, 'lap 11');

      // 프라나 11 → 끝 화면 → 검수 계정으로.
      expect(session.flow!.scene!.id, 'plana-11');
      await _finishScene(tester, session);
      expect(session.flow!.phase, TutorialPhase.doneScreen);
      // 끝 화면: 긴 검수 계정 이름은 버튼 칸에 맞게 '…'로 줄인다(넘침 0, 전체 이름은 안내 줄).
      final finishLabel = tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('tutorial-done-finish')),
              matching: find.byType(Text),
            ),
          )
          .data!;
      expect(finishLabel, contains('…'));
      expect(finishLabel, endsWith('돌아가기'));
      expect(
        find.textContaining(designReviewAccountName),
        findsOneWidget,
        reason: '안내 줄',
      );
      _expectClean(tester, 'done screen');
      await tester.tap(find.byKey(const ValueKey('tutorial-done-finish')));
      await _frames(tester, 6);
      expect(session.status, TutorialSessionStatus.idle);
      expect((await service.currentPractice()).practice, isNull);
      expect(
        (await service.listProfiles())
            .singleWhere((profile) => profile.selected)
            .id,
        origin.id,
      );
      // 임시 계정이 끝나면 다시 검수 데이터(170명).
      expect(await service.listStudents(), hasLength(170));
      expect(tester.takeException(), isNull);
    },
    variant: _sizes,
  );

  testWidgets('calculator back chip reads "학생 목록으로 돌아가기"', (tester) async {
    final size = _sizes.currentValue!;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = MockAppService(fullStudentCatalog: true);
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service, showTitle: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('top-tab-students')));
    await tester.pumpAndSettle();
    await _tapVisibleStudent(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('student-open-calculator')));
    await tester.pumpAndSettle();
    final chip = find.byKey(const ValueKey('page-header-back-chip'));
    expect(
      find.descendant(of: chip, matching: find.text('← 학생 목록으로 돌아가기')),
      findsOneWidget,
    );
    expect(find.textContaining('← 학생'), findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _sizes);

  testWidgets('selected-student row: portrait inside the row, mipmapped', (
    tester,
  ) async {
    final size = _sizes.currentValue!;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = MockAppService(fullStudentCatalog: true);
    addTearDown(service.dispose);
    final profile = (await service.listProfiles()).firstWhere(
      (profile) => profile.selected,
    );
    final catalog = await service.listStudents();
    final flow = PlanFlowController(
      purpose: PlanFlowPurpose.newScenario,
      context: PlanFlowContext(
        repositoryState: await service.loadRepositoryState(profile.id),
        catalog: {for (final entry in catalog) entry.studentId: entry},
      ),
      service: service,
    );
    addTearDown(flow.dispose);
    await tester.pumpWidget(
      withSyntheticGameArt(
        MaterialApp(
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: PlanFlowWorkspace(
              flow: flow,
              service: service,
              onClosed: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(AppMotion.section);
    flow.toggleStudent('nagusa');
    await tester.pumpAndSettle();
    final row = tester.getRect(
      find.byKey(const ValueKey('plan-flow-one-student')),
    );
    final portrait = tester.getRect(
      find.byKey(const ValueKey('plan-flow-one-student-portrait')),
    );
    expect(portrait.height, lessThan(row.height));
    expect(portrait.top, greaterThanOrEqualTo(row.top));
    expect(portrait.bottom, lessThanOrEqualTo(row.bottom));
    expect(portrait.width / portrait.height, closeTo(52 / 42, 0.01));
    if (size == const Size(2560, 1392)) {
      expect(portrait.size, const Size(52, 42));
    }
    final images = tester.widgetList<Image>(
      find.descendant(
        of: find.byKey(const ValueKey('plan-flow-one-student-portrait')),
        matching: find.byType(Image),
      ),
    );
    expect(images, hasLength(2));
    for (final image in images) {
      expect(image.filterQuality, FilterQuality.medium);
    }
    expect(tester.takeException(), isNull);
  }, variant: _sizes);
}
