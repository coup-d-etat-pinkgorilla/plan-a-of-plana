// K2(알파-1.1 사진 피드백 2026-10-31 계획 만들기 2 목표 정하기): #21 지금 상태 머리와 카드 사선 테두리 간격(사용자 답:
// 테두리와의 간격), #22 '단계 추가' 판 모서리, #23 학생 띠 좌우 흐림 · 가로 막대 · 스크롤, #24 단계 카드 가로 막대가 B
// 본문 안, #25 '다른 학생에도 적용' 목록 효과가 목록 상자 안, 단계 카드 부품 이동(키 · 자리 그대로).
// 계산 디바운스는 가짜 시간 pump이고, 끝에서 화면을 내리고 남은 Timer를 흘린다.
import 'dart:math' as math;

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/studio/plan_flow_studio_layout.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_rail.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_student_one.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_student_step.dart'
    show planFlowAsideLeftAt;
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_goal_stage_card.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 기준 창에서 계획 만들기를 열고 학생 [count]명을 고른 뒤 2단계로 간다. [size]가 있으면 흐름에 들어간 뒤 그 창으로
/// 바꾼다.
Future<void> _openGoals(
  WidgetTester tester, {
  required int count,
  Size? size,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = MockAppService(fullStudentCatalog: true);
  addTearDown(service.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(body: PlanningPage(service: service)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('plan-scenario-create-launch')));
  await tester.pumpAndSettle();
  if (size != null) {
    tester.view.physicalSize = size;
    await tester.pumpAndSettle();
  }
  final grid = tester.widget<StudentDiagonalGrid>(
    find.byKey(const ValueKey('plan-flow-student-grid')),
  );
  _flow(tester).addStudents([
    for (final student in grid.students.take(count)) student.studentId,
  ]);
  await tester.pump(planFlowOneModeDuration);
  await tester.pumpAndSettle();
  await _tap(tester, 'plan-flow-next');
  expect(_flow(tester).step, PlanFlowStep.goals);
}

PlanFlowController _flow(WidgetTester tester) =>
    tester.widget<PlanFlowWorkspace>(find.byType(PlanFlowWorkspace)).flow;

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
  await tester.pump(planFlowCalculationDebounce);
  await tester.pumpAndSettle();
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(planFlowCalculationDebounce);
  await tester.pump(const Duration(seconds: 1));
}

/// 콘텐츠 캔버스(B 본문 Stack은 캔버스 크기다).
Rect _canvas(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey('plan-flow-goal-body')));

/// [key] 스크롤 뷰 자신의 위치(안쪽 입력칸 등의 Scrollable이 아니라 가장 바깥).
ScrollPosition _position(WidgetTester tester, String key) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

void main() {
  testWidgets('#21: 지금 상태 머리 두 줄은 카드 왼쪽 위 사선 테두리에서 20 이상 떨어진다', (tester) async {
    await _openGoals(tester, count: 2);
    expect(
      tester
          .widget<Positioned>(
            find.byKey(const ValueKey('plan-flow-goal-current-header')),
          )
          .left,
      planFlowGoalCurrentHeaderLeft,
    );
    final card = tester.getRect(
      find.byKey(const ValueKey('plan-flow-goal-current-card')),
    );
    final scale = card.width / planFlowGoalCurrentCardWidth;
    final depth = math.min(
      planFlowGoalCurrentCardWidth * 0.45,
      diagonalCutDepth(planFlowGoalCardSize.height),
    );
    for (final text in ['지금 상태', '스캔 기준 · 고칠 수 없습니다']) {
      final finder = find.descendant(
        of: find.byKey(const ValueKey('plan-flow-goal-current-card')),
        matching: find.text(text),
      );
      if (finder.evaluate().isEmpty) continue;
      final rect = tester.getRect(finder);
      final top = (rect.top - card.top) / scale;
      final left = (rect.left - card.left) / scale;
      // 카드 왼쪽 사선 변(윗변 [depth]에서 80°로 내려간다)의 그 높이 x.
      final edge = depth - top / diagonalTan80;
      expect(left - edge, greaterThanOrEqualTo(20), reason: text);
      // 옛 자리(128)였다면 윗줄은 테두리에서 약 4였다.
      expect(128 - (depth - 12 / diagonalTan80), lessThan(6));
    }
    await _finish(tester);
  });

  testWidgets('#22: 단계 추가 판은 모서리가 둥글다(r12, 그리기 · 자르기 같은 path)', (tester) async {
    const size = Size(planFlowGoalAddWidth, 716);
    final sharp = Path()
      ..addPolygon(const [
        Offset(126, 0),
        Offset(190, 0),
        Offset(64, 716),
        Offset(0, 716),
      ], true);
    final rounded = planFlowGoalAddPath(size);
    expect(planFlowGoalAddRadius, 12);
    for (final corner in const [
      Offset(189.4, 0.6),
      Offset(127.6, 0.6),
      Offset(0.6, 715.4),
      Offset(63.2, 715.4),
    ]) {
      expect(sharp.contains(corner), isTrue, reason: '$corner');
      expect(rounded.contains(corner), isFalse, reason: '$corner');
    }
    expect(rounded.contains(const Offset(95, 358)), isTrue);

    await _openGoals(tester, count: 2);
    final add = find.byKey(const ValueKey('plan-flow-goal-add-stage'));
    final clip = find.ancestor(of: add, matching: find.byType(ClipPath)).first;
    final clipSize = tester.getSize(clip);
    final path = tester.widget<ClipPath>(clip).clipper!.getClip(clipSize);
    expect(
      path.contains(Offset(clipSize.width - 0.6, 0.6)),
      isFalse,
      reason: '오른쪽 위 모서리',
    );
    expect(path.contains(clipSize.center(Offset.zero)), isTrue);
    await _finish(tester);
  });

  testWidgets('#23: 학생 띠가 넘치면 좌우 흐림 · 가로 막대가 보이고 막대로 넘긴다', (tester) async {
    await _openGoals(tester, count: 8, size: const Size(1280, 720));
    const scrollKey = 'plan-flow-goal-tabs-scroll';
    final position = _position(tester, scrollKey);
    expect(position.maxScrollExtent, greaterThan(0));
    final bar = find.byKey(const ValueKey('plan-flow-goal-tabs-scrollbar'));
    expect(bar, findsOneWidget);
    const left = ValueKey('plan-flow-goal-tabs-fog-viewport-top');
    const right = ValueKey('plan-flow-goal-tabs-fog-viewport-bottom');
    expect(find.byKey(left), findsNothing);
    expect(find.byKey(right), findsOneWidget);
    final strip = tester.getRect(
      find.byKey(const ValueKey('plan-flow-goal-tabs')),
    );
    // 흐림은 90° 돌린 키트 포그라 오른쪽 끝에 세로로 선다.
    final rightFog = tester.getRect(
      find.descendant(of: find.byKey(right), matching: find.byType(Container)),
    );
    expect(rightFog.center.dx, greaterThan(strip.center.dx));
    // PL1 P9: 흐림 높이 = 탭 높이(44) = 포그 폭(44)이라 정사각형이다. 세로로 선 것은 스크롤 뷰 오른쪽 끝에 붙은 것으로 본다.
    expect(rightFog.height, greaterThanOrEqualTo(rightFog.width - 0.5));
    expect(
      rightFog.right,
      closeTo(tester.getRect(find.byKey(const ValueKey(scrollKey))).right, 0.5),
    );
    // 막대는 띠 바로 아래.
    final barRect = tester.getRect(bar);
    expect(barRect.top, greaterThanOrEqualTo(strip.bottom - 0.5));

    // 막대 오른쪽 끝을 누르면 끝까지 넘어가고, 왼쪽 흐림이 생기며 오른쪽 흐림은 사라진다.
    await tester.tapAt(barRect.centerRight - const Offset(1, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
    expect(find.byKey(left), findsOneWidget);
    expect(find.byKey(right), findsNothing);
    final leftFog = tester.getRect(
      find.descendant(of: find.byKey(left), matching: find.byType(Container)),
    );
    expect(leftFog.center.dx, lessThan(strip.center.dx));

    // 띠를 끌어도 넘어간다.
    await tester.drag(
      find.byKey(const ValueKey(scrollKey)),
      const Offset(400, 0),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(0, 0.5));
    expect(tester.takeException(), isNull);
    await _finish(tester);
  });

  for (final size in const [
    Size(2560, 1392),
    Size(1920, 1080),
    Size(1280, 720),
  ]) {
    testWidgets('#24: 단계 카드 가로 막대는 B 본문 오른쪽 사선 안(${size.width.toInt()})', (
      tester,
    ) async {
      await _openGoals(tester, count: 2, size: size);
      await _tap(tester, 'plan-flow-goal-mode-direct');
      for (var index = 0; index < 4; index++) {
        await _tap(tester, 'plan-flow-goal-add-stage');
      }
      final bar = find.byKey(const ValueKey('plan-flow-goal-stage-scrollbar'));
      expect(bar, findsOneWidget);
      final canvas = _canvas(tester);
      final section = planFlowSectionPath(canvas.size, planFlowBodySectionId);
      final rect = tester.getRect(bar).shift(-canvas.topLeft);
      for (final corner in [
        rect.topLeft + const Offset(0.5, 0.5),
        rect.topRight + const Offset(-0.5, 0.5),
        rect.bottomLeft + const Offset(0.5, -0.5),
        rect.bottomRight + const Offset(-0.5, -0.5),
      ]) {
        expect(section.contains(corner), isTrue, reason: '$corner');
      }
      expect(
        rect.right,
        lessThan(
          planFlowSectionRightAt(
            canvas.size,
            planFlowBodySectionId,
            rect.bottom,
          ),
        ),
      );
      // 옛 막대는 카드 열 끝까지였다 — 그 끝은 B 오른쪽 사선 밖이다.
      final cards = tester
          .getRect(find.byKey(const ValueKey('plan-flow-goal-stage-scroll')))
          .shift(-canvas.topLeft);
      expect(
        cards.right,
        greaterThan(
          planFlowSectionRightAt(
            canvas.size,
            planFlowBodySectionId,
            rect.bottom,
          ),
        ),
      );
      // 막대로 끝까지 넘긴다.
      final position = _position(tester, 'plan-flow-goal-stage-scroll');
      await tester.tapAt(tester.getRect(bar).centerRight - const Offset(1, 0));
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });
  }

  testWidgets('#25: 다른 학생에도 적용 목록의 흐림 · 막대 · 행은 목록 상자(C 사선 안)로 잘린다', (
    tester,
  ) async {
    await _openGoals(tester, count: 7);
    final list = find.byKey(const ValueKey('plan-flow-goal-others-list'));
    expect(list, findsOneWidget);
    final clipFinder = find.byKey(const ValueKey('plan-flow-goal-others-clip'));
    final clip = tester.widget<ClipPath>(clipFinder);
    final clipper = clip.clipper! as PlanFlowGoalAsideListClipper;
    expect(clipper.topLeft, greaterThan(clipper.bottomLeft));
    // 흐림 · 사선 스크롤바는 그 자르기 안에 있다.
    expect(
      find.descendant(
        of: clipFinder,
        matching: find.byKey(const ValueKey('plan-flow-goal-others-fog')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: clipFinder, matching: find.byType(DiagonalScrollbar)),
      findsOneWidget,
    );
    final canvas = tester.getRect(
      find.byKey(const ValueKey('plan-flow-goal-aside')),
    );
    final listRect = tester.getRect(list);
    final topY = listRect.top - canvas.top;
    final asideEdgeAtTop = planFlowAsideLeftAt(canvas.size, topY) + canvas.left;
    // 자르기 왼쪽 위는 C 사선 안이다. 목록 사각형 왼쪽(옛 흐림 왼쪽 끝)은 위쪽에서 C 사선 밖이었다.
    expect(listRect.left + clipper.topLeft, greaterThan(asideEdgeAtTop));
    expect(listRect.left, lessThan(asideEdgeAtTop));
    final path = clipper.getClip(listRect.size);
    expect(path.contains(const Offset(1, 1)), isFalse);
    expect(path.contains(Offset(listRect.width - 2, 2)), isTrue);
    // 맨 아래까지 넘겨도 자르기는 그대로다.
    final position = _position(tester, 'plan-flow-goal-others-scroll');
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(
      find.byKey(const ValueKey('plan-flow-goal-others-scroll')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(position.maxScrollExtent, 0.5));
    expect(
      find.descendant(of: clipFinder, matching: find.byType(DiagonalScrollbar)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _finish(tester);
  });

  testWidgets('단계 카드 부품 이동: 자리 · 키 · 편집 동작이 그대로다', (tester) async {
    expect(
      PlanGoalCardLayout.stage.main,
      const Rect.fromLTWH(108.9, 86, 335.2, 92),
    );
    expect(
      PlanGoalCardLayout.current.cost,
      const Rect.fromLTWH(20.7, 538, 269, 140),
    );
    // 사선 path는 목표 정하기 파일 이름으로도 그대로 쓴다(export).
    expect(
      planFlowGoalSkewPath(const Size(100, 40)).getBounds(),
      const Rect.fromLTWH(0, 0, 100, 40),
    );
    await _openGoals(tester, count: 1);
    await _tap(tester, 'plan-flow-goal-mode-direct');
    final editor = tester
        .widget<PlanFlowGoalBody>(find.byType(PlanFlowGoalBody))
        .editor;
    final studentId = editor.studentId!;
    final stageId = editor.stagesOf(studentId).single.id;
    for (final key in [
      'plan-flow-goal-$stageId-level-value',
      'plan-flow-goal-$stageId-level-nudge',
      'plan-flow-goal-$stageId-student-star-3',
      'plan-flow-goal-$stageId-more',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    await _tap(tester, 'plan-flow-goal-$stageId-student-star-3');
    expect(editor.stagesOf(studentId).single.targets['student_star'], 3);
    await _tap(tester, 'plan-flow-goal-$stageId-more');
    expect(
      find.byKey(ValueKey('plan-flow-goal-$stageId-less')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('plan-flow-goal-$stageId-equip1_level')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _finish(tester);
  });
}
