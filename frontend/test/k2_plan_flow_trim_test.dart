// K2(알파-1.1 사진 피드백 2026-10-31 계획 만들기): 우측 트림 행 · 버튼(#17 · #19 · #20 · #26 · #27), "보이는 학생 모두
// 고르기" 오른쪽 정렬(#18), 아이템 배경 연결(#11 계획 만들기 쪽), 1280×720 · 1920×1080 넘침 0.
//
// 우측 트림 = 키트 `DiagonalRowVariant.trimRight`(오른쪽 변 수직 · 왼쪽 변 `/`). 행 · 버튼은 키트 clipper가 자르므로,
// 그 clipper가 trimRight인지와 잘린 모양이 키트 path와 같은지(오른쪽 수직 · 왼쪽 `/`)를 같이 본다. 계산 디바운스는 가짜
// 시간 pump이고, 끝에서 화면을 내리고 남은 Timer를 흘린다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/item_background_rule.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_hooks.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_rail.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_save_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_student_one.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 계산 대역(#11): 단계마다 크레딧 + 오파츠 최상급(보라) · 기술 노트 1(파랑) · 선물(노랑) · 일반 장비(기본). 모자라는
/// 양이 오파츠 > 기술 노트 > 선물 순이라 COST 블록 세 줄이 보라 · 파랑 · 노랑이다.
class _K2Service extends MockAppService {
  _K2Service() : super(fullStudentCatalog: true);

  static const items = [
    ('Item_Icon_Material_Nebra_3', '오파츠 · 네브라 디스크 (최상급)', 'oopart', 30),
    ('Item_Icon_SkillBook_Gehenna_1', '기술 노트 · 게헨나 (초급)', 'tech_notes', 20),
    ('Item_Icon_Favor_Random', '선물 · 무작위', 'present', 10),
    ('Equipment_Icon_Shoes_Tier2', '장비 · 신발 T2', 'equipment', 0),
  ];

  @override
  Future<Map<String, dynamic>> calculatePlanningDocument({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
    required Map<String, dynamic> document,
  }) async {
    final stages = [
      for (final phase in document['phases'] as List)
        for (final stage in (phase as Map)['stages'] as List)
          Map<String, dynamic>.from(stage as Map),
    ];
    return {
      'document_id': document['document_id'],
      'kind': document['kind'],
      'stage_results': [
        for (final stage in stages)
          {
            'stage_id': stage['stage_id'],
            'student_id': stage['student_id'],
            'name': stage['name'],
            'cost': {'credits': 1000, 'warnings': <String>[]},
            'resources': [
              {
                'resource_key': 'credits',
                'item_id': null,
                'display_name': '크레딧',
                'category': 'credits',
                'required': 1000,
                'owned_at_entry': 9000,
                'shortage_at_entry': 0,
              },
              for (final (id, name, category, shortage) in items)
                {
                  'resource_key': id,
                  'item_id': id,
                  'display_name': name,
                  'category': category,
                  'required': 40,
                  'owned_at_entry': 40 - shortage,
                  'shortage_at_entry': shortage,
                },
            ],
          },
      ],
      'phase_results': const <Object>[],
      'overall': {
        'cost': {'credits': 1000 * stages.length},
        'resources': [
          for (final (id, name, category, shortage) in items)
            {
              'resource_key': id,
              'item_id': id,
              'display_name': name,
              'category': category,
              'required': 40,
              'owned': 40 - shortage,
              'shortage': shortage,
              'affected_stage_ids': [
                if (stages.isNotEmpty) stages.first['stage_id'],
              ],
            },
        ],
      },
      'bottlenecks': const <Object>[],
      'warnings': const <Object>[],
    };
  }
}

/// 기준 창에서 계획 화면을 열고 "새 시나리오"로 계획 만들기 1단계에 들어간다. [size]가 있으면 그 창으로 줄인다(시나리오
/// 목록 등 여는 길의 좁은 창 넘침은 이 slice 밖이라, 흐름에 들어간 뒤 바꾼다).
Future<void> _openFlow(WidgetTester tester, {Size? size}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _K2Service();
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
}

PlanFlowController _flow(WidgetTester tester) =>
    tester.widget<PlanFlowWorkspace>(find.byType(PlanFlowWorkspace)).flow;

/// 그리드 학생 id. 보유 학생이 먼저다(미보유 학생은 모집 전이라 단계 비용을 계산하지 않는다).
List<String> _gridIds(WidgetTester tester) {
  final grid = tester.widget<StudentDiagonalGrid>(
    find.byKey(const ValueKey('plan-flow-student-grid')),
  );
  final ids = [for (final student in grid.students) student.studentId];
  return [
    ...ids.where(grid.ownedIds.contains),
    ...ids.where((id) => !grid.ownedIds.contains(id)),
  ];
}

Future<void> _pick(WidgetTester tester, int count) async {
  _flow(tester).addStudents(_gridIds(tester).take(count).toList());
  await tester.pump(planFlowOneModeDuration);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
  await tester.pump(planFlowCalculationDebounce);
  await tester.pumpAndSettle();
}

/// 2단계에서 한 번에 MAX를 모두에게 걸고 3단계로 간다.
Future<void> _toOrder(WidgetTester tester) async {
  await _tap(tester, 'plan-flow-next');
  await _tap(tester, 'plan-flow-goal-mode-max');
  await _tap(tester, 'plan-flow-goal-apply-all');
  await _tap(tester, 'plan-flow-next');
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(planFlowCalculationDebounce);
  await tester.pump(const Duration(seconds: 1));
}

/// 행 [finder](DiagonalRow이거나 DiagonalRow를 품은 위젯)의 DiagonalRow.
Finder _row(WidgetTester tester, Finder finder) =>
    tester.widget(finder) is DiagonalRow
    ? finder
    : find.descendant(of: finder, matching: find.byType(DiagonalRow)).first;

/// [finder] 안 가장 바깥 clipper(키트 행 · 레일 버튼이 자기 모양으로 자르는 ClipPath).
DiagonalRowClipper _clipperOf(WidgetTester tester, Finder finder) =>
    tester
            .widget<ClipPath>(
              find
                  .descendant(of: finder, matching: find.byType(ClipPath))
                  .first,
            )
            .clipper!
        as DiagonalRowClipper;

/// [path]([size])가 키트 우측 트림 path와 같은 모양인지: 같은 점을 같게 품고, 오른쪽 변은 수직, 왼쪽 변은 `/`(위가
/// 오른쪽)이며 기울기는 80° 깊이다.
void _expectTrimRightPath(Path path, Size size) {
  final kit = diagonalRowPath(size, DiagonalRowVariant.trimRight);
  for (var fx = 0.02; fx < 1; fx += 0.08) {
    for (var fy = 0.1; fy < 1; fy += 0.2) {
      final point = Offset(size.width * fx, size.height * fy);
      expect(path.contains(point), kit.contains(point), reason: '$point');
    }
  }
  final upper = size.height * 0.3;
  final lower = size.height * 0.7;
  expect(path.contains(Offset(size.width - 0.5, upper)), isTrue);
  expect(path.contains(Offset(size.width - 0.5, lower)), isTrue);
  double leftAt(double y) {
    var x = 0.0;
    while (x < size.width && !path.contains(Offset(x, y))) {
      x += 0.25;
    }
    return x;
  }

  expect(leftAt(upper), greaterThan(leftAt(lower)));
  expect(
    leftAt(upper) - leftAt(lower),
    closeTo(diagonalCutDepth(lower - upper), 1),
  );
}

void _expectTrimRightRow(WidgetTester tester, Finder finder) {
  final row = _row(tester, finder);
  expect(tester.widget<DiagonalRow>(row).variant, DiagonalRowVariant.trimRight);
  final clipper = _clipperOf(tester, row);
  expect(clipper.variant, DiagonalRowVariant.trimRight);
  final size = tester.getSize(row);
  _expectTrimRightPath(clipper.getClip(size), size);
}

void _expectTrimRightButton(WidgetTester tester, String key) {
  final finder = find.byKey(ValueKey(key));
  expect(tester.widget<RailButton>(finder).shape, DiagonalRowVariant.trimRight);
  final clipper = _clipperOf(tester, finder);
  expect(clipper.variant, DiagonalRowVariant.trimRight);
  final size = tester.getSize(finder);
  _expectTrimRightPath(clipper.getClip(size), size);
}

/// 화면의 모든 아이템 칸이 아이템 배경 규칙을 따른다(#11).
void _expectItemBackgrounds(WidgetTester tester) {
  for (final tile in tester.widgetList<ItemIconTile>(
    find.byType(ItemIconTile),
  )) {
    expect(
      tile.background,
      itemBackgroundForIconAsset(tile.iconAsset),
      reason: tile.iconAsset,
    );
  }
}

void main() {
  testWidgets('#17 · #18 · #20: 고른 학생 행 · "보이는 학생" 줄은 우측 트림, 모두 고르기는 오른쪽 끝', (
    tester,
  ) async {
    await _openFlow(tester);
    await _pick(tester, 3);
    final picked = _flow(tester).selectedStudentIds;
    expect(picked, hasLength(3));
    // #20: 여러 명 목록 행.
    for (final id in picked) {
      _expectTrimRightRow(
        tester,
        find.byKey(ValueKey('plan-flow-selected-$id')),
      );
    }
    // #17: "보이는 학생 n명" 줄.
    final visibleRow = find.byKey(const ValueKey('plan-flow-visible-row'));
    _expectTrimRightRow(tester, visibleRow);
    final rowRect = tester.getRect(visibleRow);
    // C 오른쪽 수직 변 쪽 끝이 고른 학생 행과 같다.
    expect(
      rowRect.right,
      closeTo(
        tester
            .getRect(find.byKey(ValueKey('plan-flow-selected-${picked.first}')))
            .right,
        0.5,
      ),
    );
    // #18: 버튼은 줄 오른쪽 안쪽 여백(20)에 붙는다.
    final button = tester.getRect(
      find.byKey(const ValueKey('plan-flow-select-visible')),
    );
    expect(button.right, closeTo(rowRect.right - 20, 1));
    expect(button.left, greaterThan(rowRect.center.dx));
    expect(
      find.byKey(const ValueKey('plan-flow-select-visible-slot')),
      findsOneWidget,
    );
    await _finish(tester);
  });

  testWidgets('#19: 한 명 모드 "선택한 학생" 밑 행과 맨 밑 버튼은 우측 트림(왼쪽 `/`)', (
    tester,
  ) async {
    await _openFlow(tester);
    await _pick(tester, 1);
    final aside = find.byKey(const ValueKey('plan-flow-one-aside'));
    expect(aside, findsOneWidget);
    _expectTrimRightRow(
      tester,
      find.byKey(const ValueKey('plan-flow-one-student')),
    );
    final rows = find.descendant(of: aside, matching: find.byType(DiagonalRow));
    expect(rows.evaluate().length, greaterThanOrEqualTo(2));
    for (final element in rows.evaluate()) {
      expect(
        (element.widget as DiagonalRow).variant,
        DiagonalRowVariant.trimRight,
      );
    }
    _expectTrimRightButton(tester, 'plan-flow-one-next');
    await _finish(tester);
  });

  testWidgets('#26: 단계 순서 C 보조의 행은 모두 우측 트림', (tester) async {
    await _openFlow(tester);
    await _pick(tester, 2);
    await _toOrder(tester);
    final flow = _flow(tester);
    expect(flow.step, PlanFlowStep.order);
    final stageId = flow.draft.stagesByStudent.values.first.first.id;
    await _tap(tester, 'plan-flow-order-card-$stageId');
    final aside = find.byKey(const ValueKey('plan-flow-order-aside'));
    final rows = find.descendant(of: aside, matching: find.byType(DiagonalRow));
    // 포함한 목표 · 먼저 끝나야 하는 단계 · 선행 단계 추가 · 자동 정렬 3.
    expect(rows.evaluate().length, greaterThanOrEqualTo(6));
    for (final element in rows.evaluate()) {
      expect(
        (element.widget as DiagonalRow).variant,
        DiagonalRowVariant.trimRight,
      );
    }
    for (final mode in PlanFlowAutoArrange.values) {
      _expectTrimRightRow(
        tester,
        find.byKey(ValueKey('plan-flow-order-arrange-${mode.name}')),
      );
    }
    _expectTrimRightRow(
      tester,
      find.byKey(const ValueKey('plan-flow-order-aside-link')),
    );
    _expectItemBackgrounds(tester);
    await _finish(tester);
  });

  testWidgets('#27: "시나리오로 저장" 버튼은 우측 트림 + 왼쪽 깎기, 강조 외곽도 같은 모양', (
    tester,
  ) async {
    await _openFlow(tester);
    await _pick(tester, 2);
    await _toOrder(tester);
    await _tap(tester, 'plan-flow-next');
    expect(_flow(tester).step, PlanFlowStep.save);
    _expectTrimRightButton(tester, 'plan-flow-save-confirm');
    final target = tester.widget<TutorialTarget>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('plan-flow-save-confirm')),
            matching: find.byType(TutorialTarget),
          )
          .first,
    );
    expect(target.outline, planFlowTrimRightRingPath);
    // 외곽은 레일 외곽을 180° 돌린 모양: 오른쪽 변이 수직(5 바깥), 왼쪽 변은 `/`.
    const size = Size(320, 58);
    final ring = planFlowTrimRightRingPath(size);
    final rail = tutorialRailRingPath(size);
    for (final point in const [
      Offset(4, 4),
      Offset(160, 29),
      Offset(316, 54),
      Offset(322, 29),
      Offset(-2, 50),
    ]) {
      expect(
        ring.contains(point),
        rail.contains(Offset(size.width - point.dx, size.height - point.dy)),
        reason: '$point',
      );
    }
    expect(ring.contains(const Offset(324, 10)), isTrue);
    expect(ring.contains(const Offset(324, 48)), isTrue);
    expect(ring.contains(const Offset(326, 29)), isFalse);
    expect(ring.contains(const Offset(2, 2)), isFalse);
    _expectItemBackgrounds(tester);
    await _finish(tester);
  });

  testWidgets('#11: 목표 정하기 COST · 장비 칸 · 레일 플라이아웃 아이템 배경 규칙', (tester) async {
    await _openFlow(tester);
    await _pick(tester, 2);
    await _tap(tester, 'plan-flow-next');
    await _tap(tester, 'plan-flow-goal-mode-max');
    final body = find.byKey(const ValueKey('plan-flow-goal-body'));
    final tiles = [
      for (final element
          in find
              .descendant(of: body, matching: find.byType(ItemIconTile))
              .evaluate())
        element.widget as ItemIconTile,
    ];
    // PL1 P16: 단계 카드 COST 칸은 흐린 '심상개화' 자리라 재화 행(아이콘 32×26)이 없다. 배경 규칙 자체는 아래
    // `itemBackgroundFor` 확인과 레일 플라이아웃이 지킨다.
    expect([
      for (final tile in tiles)
        if (tile.size == const Size(32, 26)) tile,
    ], isEmpty);
    // 장비 칸(일반 장비 `Equipment_Icon_*_TierN`)은 규칙대로 기본.
    final equipment = [
      for (final tile in tiles)
        if (tile.iconAsset?.contains('Equipment_Icon_') ?? false) tile,
    ];
    expect(equipment, isNotEmpty);
    for (final tile in equipment) {
      expect(tile.background, ItemBackground.basic, reason: tile.iconAsset);
    }
    expect(
      itemBackgroundForIconAsset(GameAssets.equipmentIcon('Shoes', 2)),
      ItemBackground.basic,
    );
    _expectItemBackgrounds(tester);

    // 레일 부족 재화 플라이아웃(planFlowShortageItems)도 같은 규칙이다.
    final calculation = _flow(tester).calculation!;
    final items = planFlowShortageItems(calculation);
    expect(
      {for (final item in items) item.name: item.iconBackground},
      {
        '오파츠 · 네브라 디스크 (최상급)': ItemBackground.purple,
        '기술 노트 · 게헨나 (초급)': ItemBackground.blue,
        '선물 · 무작위': ItemBackground.yellow,
      },
    );
    await _finish(tester);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets(
      '${size.width.toInt()}×${size.height.toInt()}: 계획 만들기 1~4단계 넘침 0',
      (tester) async {
        await _openFlow(tester, size: size);
        await _pick(tester, 1);
        expect(tester.takeException(), isNull);
        await _pick(tester, 3);
        expect(tester.takeException(), isNull);
        await _toOrder(tester);
        expect(tester.takeException(), isNull);
        final stageId = _flow(
          tester,
        ).draft.stagesByStudent.values.first.first.id;
        await _tap(tester, 'plan-flow-order-card-$stageId');
        expect(tester.takeException(), isNull);
        await _tap(tester, 'plan-flow-next');
        expect(_flow(tester).step, PlanFlowStep.save);
        expect(tester.takeException(), isNull);
        await _finish(tester);
      },
    );
  }
}
