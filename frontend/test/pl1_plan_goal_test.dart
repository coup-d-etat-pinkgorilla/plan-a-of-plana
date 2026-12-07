// PL1(사용자 피드백 2026-11-02 계획 P8 · P9~P16): 계획 만들기 1단계 그룹 행 · 2단계 목표 정하기.
//
// - P8: 그룹 행 초상 줄에 올리면 그룹 학생 그리드 팝업, 누르기는 지금처럼 그룹 학생 고르기.
// - P9: 학생 띠 흐림 높이 ≤ 탭 높이. P10: 흐림 없는 맨 왼쪽 · 오른쪽 탭의 사선 바탕이 스크롤 뷰 안.
// - P11: '다른 학생에도 적용' · 단계 프리셋 목록에 키트 우측 트림 틀(하나, 자르기에 가리지 않음).
// - P12: 장비 머리 "더 보기"(`…-equipment-more`). P13: 더 보기 칸 줄 x 차이 = −줄 y 차이 / tan80.
// - P14: 프리셋 바 스크롤 오른쪽 끝 80° 사선 자르기 + 흐림. P15: '단계 추가'는 '+'만. P16: COST 자리 흐린 '심상개화'.
// - 1280×720 · 1920×1080 목표 단계 넘침 0.
// 계산 디바운스는 가짜 시간 pump이고, 끝에서 화면을 내리고 남은 Timer를 흘린다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/kit/kit_overlay.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_goal_editor.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/models/repository_presets_controller.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_student_one.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_student_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _profileId = '000000000000000000000001';

// --- 계획 화면에서 2단계까지(K2 시험과 같은 길) ---------------------------------

Future<void> _openGoals(
  WidgetTester tester, {
  required int count,
  Size? size,
  bool ownedFirst = false,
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
  final ids = [for (final student in grid.students) student.studentId];
  _flow(tester).addStudents(
    [
      if (ownedFirst) ...ids.where(grid.ownedIds.contains),
      ...ids.where((id) => !ownedFirst || !grid.ownedIds.contains(id)),
    ].take(count).toList(),
  );
  await tester.pump(planFlowOneModeDuration);
  await tester.pumpAndSettle();
  await _tap(tester, 'plan-flow-next');
  expect(_flow(tester).step, PlanFlowStep.goals);
}

PlanFlowController _flow(WidgetTester tester) =>
    tester.widget<PlanFlowWorkspace>(find.byType(PlanFlowWorkspace)).flow;

PlanFlowGoalEditor _editor(WidgetTester tester) =>
    tester.widget<PlanFlowGoalBody>(find.byType(PlanFlowGoalBody)).editor;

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

/// 지금 학생 첫 단계 id.
String _firstStage(WidgetTester tester) {
  final editor = _editor(tester);
  return editor.stagesOf(editor.studentId!).first.id;
}

// --- 캔버스에 단계 위젯만(저장소 그룹 · 프리셋) -----------------------------------

Future<int> _saveElsewhere(
  MockAppService service, {
  List<RepositoryStagePreset> presets = const [],
  List<RepositoryStudentGroup> groups = const [],
}) async {
  final current = await service.loadRepositoryPresets(_profileId);
  return service.saveRepositoryPresets(
    RepositoryPresetsSaveRequest(
      profileId: _profileId,
      expectedRevision: current.revision,
      idempotencyKey: 'pl1-${current.revision}',
      stagePresets: [...current.stagePresets, ...presets],
      studentGroups: [...current.studentGroups, ...groups],
    ),
  );
}

Future<RepositoryPresetsController> _store(MockAppService service) async {
  final store = RepositoryPresetsController(
    service: service,
    profileId: _profileId,
  );
  addTearDown(store.dispose);
  await store.load();
  return store;
}

Future<PlanFlowController> _canvasFlow(MockAppService service) async {
  final state = await service.loadRepositoryState(_profileId);
  final catalog = await service.listStudents();
  final flow = PlanFlowController(
    purpose: PlanFlowPurpose.newScenario,
    context: PlanFlowContext(
      repositoryState: state,
      catalog: {for (final entry in catalog) entry.studentId: entry},
    ),
    service: service,
  );
  addTearDown(flow.dispose);
  return flow;
}

Future<void> _pumpCanvas(WidgetTester tester, List<Widget> layers) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 2560,
            height: 1208,
            child: Stack(
              children: [
                for (final layer in layers) Positioned.fill(child: layer),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(planFlowCalculationDebounce);
  await tester.pump(planFlowGoalPropagationHighlight);
  await tester.pump();
}

/// 이름이 긴 단계 프리셋 [count]개.
List<RepositoryStagePreset> _presets(int count) => [
  for (var i = 0; i < count; i++)
    RepositoryStagePreset(
      presetId: 'pl1-$i',
      name: '긴 이름의 단계 프리셋 $i',
      stages: [
        RepositoryPresetStage(
          name: '1단계',
          targets: {
            for (final key in planningDocumentTargetKeys)
              key: key == 'level' ? 60 + i : null,
          },
        ),
      ],
    ),
];

/// 키트 사선 스크롤바 [keyPrefix] 목록의 틀: 하나, 우측 트림, 자르기 왼쪽 변 = 틀 왼쪽 변(틀 테두리가 가리지 않음).
void _expectFrame(WidgetTester tester, String keyPrefix, String listKey) {
  final list = find.byKey(ValueKey(listKey));
  final bar = tester.widget<DiagonalScrollbar>(
    find.descendant(of: list, matching: find.byType(DiagonalScrollbar)),
  );
  expect(bar.frame, DiagonalScrollbarFrame.trimRight);
  expect(
    find.byKey(ValueKey('$keyPrefix-diagonal-scrollbar-frame')),
    findsOneWidget,
  );
  // 이중 테두리 0: 목록 안 틀 painter는 하나뿐이다.
  expect(
    find.descendant(
      of: list,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter is DiagonalScrollbarFramePainter,
      ),
    ),
    findsOneWidget,
  );
  final size = tester.getSize(list);
  final clipper =
      tester.widget<ClipPath>(find.byKey(ValueKey('$keyPrefix-clip'))).clipper!
          as PlanFlowGoalAsideListClipper;
  expect(clipper.bottomLeft, closeTo(0, 0.5));
  expect(clipper.topLeft, closeTo(diagonalCutDepth(size.height), 0.5));
  // 틀 왼쪽 변 바로 안(가운데 높이)은 자르기 안이다.
  final mid = size.height / 2;
  final inside = Offset(diagonalCutDepth(size.height - mid) + 1.5, mid);
  expect(clipper.getClip(size).contains(inside), isTrue);
  expect(
    diagonalScrollbarFramePath(
      size,
      DiagonalScrollbarFrame.trimRight,
    )!.contains(inside),
    isTrue,
  );
}

void main() {
  group('P8 그룹 행 그리드 팝업', () {
    testWidgets('초상 줄에 올리면 그룹 학생 전체, 누르기는 그룹 고르기', (tester) async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      const ids = ['ayane', 'aru', 'hoshino', 'shiroko', 'hina', 'maki'];
      await _saveElsewhere(
        service,
        groups: [
          RepositoryStudentGroup(groupId: 'g1', name: '총력전 조', studentIds: ids),
        ],
      );
      final flow = await _canvasFlow(service);
      final picker = PlanFlowStudentPicker(context: flow.context);
      addTearDown(picker.dispose);
      final store = await _store(service);
      await _pumpCanvas(tester, [
        PlanFlowStudentAside(flow: flow, picker: picker, presets: store),
      ]);
      final grid = find.byKey(const ValueKey('plan-flow-group-g1-grid'));
      expect(grid, findsOneWidget);
      final popup = find.byKey(const ValueKey('plan-student-grid-popup'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1, 1));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(grid));
      await tester.pump();
      expect(popup, findsOneWidget);
      expect(find.text('총력전 조 · 6명'), findsOneWidget);
      for (final id in ids) {
        expect(
          find.byKey(ValueKey('plan-student-grid-popup-student-$id')),
          findsOneWidget,
        );
      }
      final panel = tester.getRect(popup);
      expect(const Rect.fromLTWH(0, 0, 2560, 1392).intersect(panel), panel);
      // 누르기는 팝업을 고정하지 않고 행(그룹 학생 고르기)이 받는다.
      await tester.tap(grid);
      await tester.pump();
      expect(flow.selectedStudentIds, ids);
      await mouse.moveTo(const Offset(5, 1300));
      await tester.pump(kitOverlayHoverExitDelay * 2);
      expect(popup, findsNothing);
    });
  });

  group('P9 · P10 학생 띠', () {
    testWidgets('흐림 높이 ≤ 탭 높이, 흐림 없는 끝 탭이 잘리지 않는다', (tester) async {
      await _openGoals(tester, count: 8, size: const Size(1280, 720));
      const scrollKey = 'plan-flow-goal-tabs-scroll';
      final position = _position(tester, scrollKey);
      expect(position.maxScrollExtent, greaterThan(0));
      final ids = _editor(tester).studentIds;
      Rect tab(String id) =>
          tester.getRect(find.byKey(ValueKey('plan-flow-goal-tab-$id')));
      final first = tab(ids.first);
      final scale = first.height / planFlowGoalTabHeight;
      final overhang = planFlowGoalTabOverhang * scale;
      final scroll = tester.getRect(find.byKey(const ValueKey(scrollKey)));
      // P9: 오른쪽 흐림(띠 바탕색 Container)은 탭 높이 안.
      final fog = tester.getRect(
        find.descendant(
          of: find.byKey(
            const ValueKey('plan-flow-goal-tabs-fog-viewport-bottom'),
          ),
          matching: find.byType(Container),
        ),
      );
      expect(fog.height, lessThanOrEqualTo(first.height + 0.01));
      expect(fog.top, greaterThanOrEqualTo(first.top - 0.01));
      expect(fog.bottom, lessThanOrEqualTo(first.bottom + 0.01));
      // P10: 맨 왼쪽 탭 사선 바탕(왼쪽 아래 꼭짓점 = 상자 − 삐져나감)이 스크롤 뷰 안.
      expect(first.left - overhang, greaterThanOrEqualTo(scroll.left - 0.01));
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      final last = tab(ids.last);
      expect(last.right + overhang, lessThanOrEqualTo(scroll.right + 0.01));
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });
  });

  group('P11 목록 틀', () {
    testWidgets('다른 학생에도 적용 목록: 우측 트림 틀 하나', (tester) async {
      await _openGoals(tester, count: 7);
      _expectFrame(
        tester,
        'plan-flow-goal-others',
        'plan-flow-goal-others-list',
      );
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });

    testWidgets('단계 프리셋 목록(5개 이상): 같은 틀', (tester) async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      final flow = await _canvasFlow(service);
      flow.addStudents(['aru']);
      flow.goTo(PlanFlowStep.goals);
      final editor = PlanFlowGoalEditor(
        flow: flow,
        presets: [
          for (final preset in _presets(8))
            planElementPresetFromRepository(preset),
        ],
      );
      addTearDown(editor.dispose);
      await _pumpCanvas(tester, [
        PlanFlowGoalBody(flow: flow, editor: editor),
        PlanFlowGoalAside(flow: flow, editor: editor),
      ]);
      _expectFrame(
        tester,
        'plan-flow-goal-aside-presets',
        'plan-flow-goal-aside-presets-list',
      );
      expect(tester.takeException(), isNull);
      await _settle(tester);
    });
  });

  group('P14 프리셋 바', () {
    testWidgets('넘치면 오른쪽 끝 80° 사선으로 잘리고 흐림으로 사라진다', (tester) async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      final flow = await _canvasFlow(service);
      flow.addStudents(['aru']);
      flow.goTo(PlanFlowStep.goals);
      final editor = PlanFlowGoalEditor(
        flow: flow,
        presets: [
          for (final preset in _presets(12))
            planElementPresetFromRepository(preset),
        ],
      );
      addTearDown(editor.dispose);
      await _pumpCanvas(tester, [PlanFlowGoalBody(flow: flow, editor: editor)]);
      final clip = find.byKey(const ValueKey('plan-flow-goal-preset-bar-clip'));
      expect(
        tester.widget<ClipPath>(clip).clipper,
        isA<PlanFlowGoalRightSlantClipper>(),
      );
      final size = tester.getSize(clip);
      final path = const PlanFlowGoalRightSlantClipper().getClip(size);
      final cut = diagonalCutDepth(size.height);
      expect(path.contains(Offset(size.width - 1, 1)), isTrue);
      expect(path.contains(Offset(size.width - 1, size.height - 1)), isFalse);
      expect(
        path.contains(Offset(size.width - cut - 1, size.height - 1)),
        isTrue,
      );
      expect(path.contains(Offset(1, size.height - 1)), isTrue);
      // 오른쪽에 더 있으니 오른쪽 흐림만.
      expect(
        find.byKey(
          const ValueKey('plan-flow-goal-preset-bar-fog-viewport-bottom'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('plan-flow-goal-preset-bar-fog-viewport-top'),
        ),
        findsNothing,
      );
      // 바 전체는 B 본문 안(저장 버튼 · (i)도 오른쪽 사선 밖으로 나가지 않는다).
      final bar = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-preset-bar')),
      );
      final body = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-body')),
      );
      expect(bar.right, lessThanOrEqualTo(body.right));
      expect(tester.takeException(), isNull);
      await _settle(tester);
    });

    testWidgets('넘치지 않으면 흐림 0, 첫 칸 사선 바탕이 잘리지 않는다', (tester) async {
      await _openGoals(tester, count: 1);
      final scroll = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-preset-bar-scroll')),
      );
      final max = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-mode-max')),
      );
      final overhang = diagonalCutDepth(max.height) / 2;
      expect(
        find.byKey(
          const ValueKey('plan-flow-goal-preset-bar-fog-viewport-bottom'),
        ),
        findsNothing,
      );
      final direct = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-mode-direct')),
      );
      expect(max.left - overhang, greaterThanOrEqualTo(scroll.left - 0.01));
      expect(direct.right + overhang, lessThanOrEqualTo(scroll.right + 0.01));
      await _finish(tester);
    });
  });

  group('P12 · P13 · P15 · P16 단계 카드', () {
    testWidgets('P12 장비 더 보기 → 장비 레벨 스테퍼, P13 줄마다 사선만큼 왼쪽', (tester) async {
      await _openGoals(tester, count: 1);
      await _tap(tester, 'plan-flow-goal-mode-direct');
      final stage = _firstStage(tester);
      final more = find.byKey(ValueKey('plan-flow-goal-$stage-equipment-more'));
      expect(more, findsOneWidget);
      // 장비 머리(EQUIPMENT) 오른쪽, ABILITY 줄 더 보기와 다른 버튼.
      expect(
        find.byKey(ValueKey('plan-flow-goal-$stage-more')),
        findsOneWidget,
      );
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(_editor(tester).expandedStageId, stage);
      for (final slot in [1, 2, 3]) {
        expect(
          find.byKey(ValueKey('plan-flow-goal-$stage-equip${slot}_level')),
          findsOneWidget,
        );
      }
      final rows = [
        for (var row = 0; row < 4; row++)
          find.byKey(ValueKey('plan-flow-goal-$stage-more-row-$row')),
      ].where((finder) => finder.evaluate().isNotEmpty).toList();
      expect(rows.length, greaterThanOrEqualTo(3));
      final first = tester.getRect(rows.first);
      for (final finder in rows.skip(1)) {
        final rect = tester.getRect(finder);
        final dy = rect.top - first.top;
        expect(dy, greaterThan(0));
        expect(rect.left - first.left, closeTo(-dy / diagonalTan80, 0.05));
      }
      // 첫 줄 = 장비 1 · 2, 둘째 줄 = 장비 3.
      expect(
        find.descendant(
          of: rows[1],
          matching: find.byKey(ValueKey('plan-flow-goal-$stage-equip3_level')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });

    testWidgets("P15 '+'만 · P16 흐린 '심상개화'(비용 글자 없음, 누를 수 없음)", (tester) async {
      final handle = tester.ensureSemantics();
      // 보유 학생(비용 한 줄이 계산되는 학생)을 고른다.
      await _openGoals(tester, count: 1, ownedFirst: true);
      await _tap(tester, 'plan-flow-goal-mode-max');
      final add = find.byKey(const ValueKey('plan-flow-goal-add-stage'));
      expect(
        find.descendant(of: add, matching: find.byType(Text)),
        findsNothing,
      );
      expect(
        find.descendant(of: add, matching: find.byIcon(Icons.add_rounded)),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('단계 추가'), findsOneWidget);
      expect(find.byTooltip('단계 추가'), findsOneWidget);

      final stage = _firstStage(tester);
      final cost = find.byKey(ValueKey('plan-flow-goal-$stage-cost'));
      expect(cost, findsOneWidget);
      final texts = [
        for (final element
            in find
                .descendant(of: cost, matching: find.byType(Text))
                .evaluate())
          element.widget as Text,
      ];
      expect(texts.map((text) => text.data), ['심상개화']);
      expect(texts.single.style?.color, AppColors.textDim);
      expect(
        find.descendant(of: cost, matching: find.byType(ItemIconTile)),
        findsNothing,
      );
      expect(
        find.descendant(of: cost, matching: find.byType(KitPressable)),
        findsNothing,
      );
      expect(
        find.descendant(of: cost, matching: find.byType(GestureDetector)),
        findsNothing,
      );
      // 비용은 머리 한 줄([planFlowGoalCostLine])에 그대로 있다.
      final summary = tester
          .widget<Text>(find.byKey(ValueKey('plan-flow-goal-$stage-summary')))
          .data!;
      final calculated = _flow(tester).calculation?.stageCosts[stage];
      expect(calculated, isNotNull);
      expect(summary, planFlowGoalCostLine(calculated!));
      // 지금 상태 카드 같은 자리도 흐린 '심상개화'다(옛 안내 글자 없음).
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plan-flow-goal-current-cost')),
          matching: find.text('심상개화'),
        ),
        findsOneWidget,
      );
      expect(find.text('오른쪽에 단계마다 드는 재화가 나옵니다'), findsNothing);
      handle.dispose();
      await _finish(tester);
    });
  });

  group('목표 단계 넘침 0', () {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('$size: 학생 9명 · 더 보기 열기', (tester) async {
        await _openGoals(tester, count: 9, size: size);
        expect(tester.takeException(), isNull);
        await _tap(tester, 'plan-flow-goal-mode-direct');
        final stage = _firstStage(tester);
        await _tap(tester, 'plan-flow-goal-$stage-equipment-more');
        expect(_editor(tester).expandedStageId, stage);
        expect(tester.takeException(), isNull);
        await _finish(tester);
      });
    }
  });
}
