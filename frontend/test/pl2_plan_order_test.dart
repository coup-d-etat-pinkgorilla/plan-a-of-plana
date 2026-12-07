// PL2(사용자 피드백 2026-11-02 계획 P18~P27): 계획 만들기 3단계 단계 순서.
//
// - P18: 작게 보기 툴바 '…+n'에 올리면 가려진 학생 전체 그리드(PL1 공용 팝업).
// - P19: 크게 · 작게 보드 스크롤바 = 키트 사선 스크롤바(`plan-flow-order-diagonal-scrollbar`).
// - P20: 크게 보기 칸 평행사변형 윗변 폭은 카드 2 · 3 · 5개(줄 수)와 상관없이 같다.
// - P21 · P25: 칸 상태 배지는 칸 오른쪽 위(작게 보기 한 줄 칸에서도 아래 테두리에 붙지 않음).
// - P22: 카드 비용 줄 없음.
// - P23: 선 path 표본점이 카드 사선 모양 안에 없다 · 같은 통로 가로 구간끼리 높이가 다르다 · 세로 구간 기울기 = 카드
//   사선(세로 1당 왼쪽 tan10) · 같은 입력 = 같은 그림.
// - P26: 작게 보기 같은 학생 칩은 칸이 달라도 같은 열(학생 6명 이상은 5열마다 줄 묶음), 크게 보기 배치는 그대로.
// - P24: 작게 보기 펼친 카드(오버레이)는 보드 판 안. P27: 작게 보기 '나중에' 칸 머리 = 이름 + 크게 보기 설명.
// - 1280×720 · 1920×1080 단계 순서 크게 · 작게 넘침 0.
// 계산 디바운스는 가짜 시간 pump이고, 끝에서 화면을 내리고 남은 Timer를 흘린다.
import 'dart:math' as math;

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:ba_planner_v7/ui/kit/portrait_strip.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_order_editor.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_routing.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_step.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _slope = 0.17632698070846498;

PlanningStudentSeed _seed(String id) => PlanningStudentSeed(
  handoffId: 'seed-$id',
  studentId: id,
  metadata: const {},
  currentValues: const {},
);

PlanFlowStageDraft _stage(String id, int n) => PlanFlowStageDraft(
  id: '$id-stage-$n',
  name: '$n단계',
  targets: {'level': 50 + n},
);

PlanFlowPhase _phase(String id, List<String> ids) =>
    PlanFlowPhase(id: id, name: id, stageIds: ids);

PlanFlowDraft _draft(
  List<String> students,
  int stages,
  List<PlanFlowPhase> phases, {
  List<PlanFlowPrerequisite> prerequisites = const [],
  List<String> deferred = const [],
}) => PlanFlowDraft(
  students: [for (final id in students) _seed(id)],
  stagesByStudent: {
    for (final id in students)
      id: [for (var n = 1; n <= stages; n++) _stage(id, n)],
  },
  phases: phases,
  prerequisites: prerequisites,
  deferredStageIds: deferred,
);

const _four = ['aru', 'ayane', 'hoshino', 'hina'];

/// 크게 보기 배선 시험 초안: 1순위 4장(2줄), 2 · 3순위 3장, 직접 선행 둘, 나중에 칸 2장(두 칸 건너뛰는 선 포함).
PlanFlowDraft _largeDraft() => _draft(
  _four,
  3,
  [
    _phase('1순위', [
      'aru-stage-1',
      'ayane-stage-1',
      'hoshino-stage-1',
      'hina-stage-1',
    ]),
    _phase('2순위', ['ayane-stage-2', 'hoshino-stage-2', 'hina-stage-2']),
    _phase('3순위', ['aru-stage-2', 'ayane-stage-3', 'hina-stage-3']),
  ],
  prerequisites: const [
    PlanFlowPrerequisite(
      stageId: 'ayane-stage-2',
      requiresStageId: 'aru-stage-1',
    ),
    PlanFlowPrerequisite(
      stageId: 'hina-stage-3',
      requiresStageId: 'hoshino-stage-1',
    ),
  ],
  deferred: const ['aru-stage-3', 'hoshino-stage-3'],
);

const _seven = ['aru', 'ayane', 'hoshino', 'hina', 'noa', 'yuuka', 'mika'];

/// 작게 보기 시험 초안: 학생 7명(5열 + 줄 묶음 하나 더) × 3단계 = 21개.
PlanFlowDraft _compactDraft() => _draft(_seven, 3, [
  _phase('1순위', [for (final id in _seven) '$id-stage-1']),
  _phase('2순위', [for (final id in _seven) '$id-stage-2']),
  _phase('3순위', [for (final id in _seven) '$id-stage-3']),
]);

Future<PlanFlowController> _controller(
  MockAppService service,
  PlanFlowDraft draft,
) async {
  final profile = (await service.listProfiles()).firstWhere(
    (profile) => profile.selected,
  );
  final state = await service.loadRepositoryState(profile.id);
  final catalog = await service.listStudents();
  final flow = PlanFlowController(
    purpose: PlanFlowPurpose.newScenario,
    context: PlanFlowContext(
      repositoryState: state,
      catalog: {for (final entry in catalog) entry.studentId: entry},
    ),
    service: service,
    initialDraft: draft,
    initialStep: PlanFlowStep.order,
  );
  addTearDown(flow.dispose);
  return flow;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(planFlowCalculationDebounce);
  await tester.pump();
}

/// B 본문 + C 보조를 [window] 창의 캔버스(시안 비율 2560 × 1208)에 그린다.
Future<PlanFlowOrderEditor> _pump(
  WidgetTester tester,
  PlanFlowController flow, {
  bool? compact,
  Size window = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final canvas = Size(window.width, window.width * 1208 / 2560);
  final editor = PlanFlowOrderEditor(flow: flow);
  addTearDown(editor.dispose);
  if (compact != null) editor.setCompact(compact);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: canvas,
            child: Stack(
              children: [
                Positioned.fill(
                  child: PlanFlowOrderBody(flow: flow, editor: editor),
                ),
                Positioned.fill(
                  child: PlanFlowOrderAside(flow: flow, editor: editor),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return editor;
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(planFlowCalculationDebounce);
}

PlanFlowOrderArrowPainter _painter(WidgetTester tester, String key) =>
    tester.widget<CustomPaint>(find.byKey(ValueKey(key))).painter!
        as PlanFlowOrderArrowPainter;

/// 화살표 층 좌표(보드 콘텐츠)로 옮긴 [key] 위젯 자리.
Rect _inBoard(WidgetTester tester, String key) => tester
    .getRect(find.byKey(ValueKey(key)))
    .shift(
      -tester.getTopLeft(find.byKey(const ValueKey('plan-flow-order-arrows'))),
    );

/// 80° 평행사변형 카드 모양(오른쪽 위 · 왼쪽 아래로 기움).
Path _shape(Rect rect) {
  final cut = rect.height * _slope;
  return Path()
    ..moveTo(rect.left + cut, rect.top)
    ..lineTo(rect.right, rect.top)
    ..lineTo(rect.right - cut, rect.bottom)
    ..lineTo(rect.left, rect.bottom)
    ..close();
}

List<Offset> _points(PlanFlowOrderArrow arrow) => [
  arrow.from,
  ...arrow.via,
  arrow.to,
];

/// 시작 · 끝 3 안쪽의 표본점(2 간격).
List<Offset> _samples(PlanFlowOrderArrow arrow) => [
  for (final metric in arrow.path().computeMetrics())
    for (var distance = 3.0; distance <= metric.length - 3; distance += 2)
      metric.getTangentForOffset(distance)!.position,
];

/// 모든 선이 P23 규칙을 지키는지: 카드 위 0, 세로 구간 = 카드 사선, 겹치는 가로 구간끼리 높이 다름.
void _expectRouted(List<PlanFlowOrderArrow> arrows, Map<String, Rect> cards) {
  final shapes = {
    for (final MapEntry(:key, :value) in cards.entries)
      key: _shape(value.deflate(1)),
  };
  for (final arrow in arrows) {
    for (final point in _samples(arrow)) {
      for (final MapEntry(:key, :value) in shapes.entries) {
        expect(value.contains(point), isFalse, reason: '$arrow 이 $key 위를 지남');
      }
    }
    final points = _points(arrow);
    for (var index = 1; index < points.length; index++) {
      final a = points[index - 1];
      final b = points[index];
      if ((a.dy - b.dy).abs() < 0.01) continue;
      expect(
        (b.dx - a.dx) / (b.dy - a.dy),
        closeTo(-_slope, 1e-6),
        reason: '$arrow 의 세로 구간이 카드 사선과 다름',
      );
    }
  }
  final horizontals = [
    for (final (index, arrow) in arrows.indexed)
      for (var at = 1; at < _points(arrow).length; at++)
        if ((_points(arrow)[at - 1].dy - _points(arrow)[at].dy).abs() < 0.01 &&
            (_points(arrow)[at - 1].dx - _points(arrow)[at].dx).abs() > 1)
          (
            index: index,
            y: _points(arrow)[at].dy,
            left: math.min(_points(arrow)[at - 1].dx, _points(arrow)[at].dx),
            right: math.max(_points(arrow)[at - 1].dx, _points(arrow)[at].dx),
          ),
  ];
  for (final a in horizontals) {
    for (final b in horizontals) {
      if (a.index >= b.index) continue;
      final overlap = math.min(a.right, b.right) - math.max(a.left, b.left);
      if (overlap <= 1) continue;
      expect(
        (a.y - b.y).abs(),
        greaterThan(1),
        reason: '선 ${a.index} · ${b.index} 가로 구간이 같은 높이에서 겹침',
      );
    }
  }
}

void main() {
  group('크게 보기', () {
    testWidgets('P23 · P19 · P21 · P22: 통로 배선 · 사선 스크롤바 · 오른쪽 위 배지 · 비용 줄 없음', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final flow = await _controller(service, _largeDraft());
      await _pump(tester, flow, compact: false);
      final cards = {
        for (final stage in flow.draft.stages)
          stage.id: _inBoard(tester, 'plan-flow-order-card-${stage.id}'),
      };
      final auto = _painter(tester, 'plan-flow-order-arrows').arrows;
      final direct = _painter(tester, 'plan-flow-order-direct-arrows').arrows;
      // 같은 학생 8개(4명 × 2) + 직접 선행 2개.
      expect(auto, hasLength(8));
      expect(direct, hasLength(2));
      // P23: 두 층(실선 · 점선)을 함께 놓고 본다.
      _expectRouted([...auto, ...direct], cards);
      // 두 칸 이상 건너는 선(아루 1 → 아루 2, 1순위 → 3순위)은 카드 사이 사선 틈을 따라 내려간다.
      final skip = auto.firstWhere(
        (arrow) =>
            (arrow.to.dy - (cards['aru-stage-2']!.top - 6)).abs() < 0.5 &&
            arrow.to.dx > cards['aru-stage-2']!.left &&
            arrow.to.dx < cards['aru-stage-2']!.right,
      );
      expect(skip.via.length, greaterThanOrEqualTo(4));

      // P22: 비용 줄이 없다. 상태 배지는 그대로.
      for (final stage in flow.draft.stages) {
        expect(
          find.byKey(ValueKey('plan-flow-order-card-${stage.id}-cost')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('plan-flow-order-card-${stage.id}-status')),
          findsOneWidget,
        );
      }

      // P21: 칸 상태 배지는 칸 오른쪽 위(칸 윗변 오른쪽 사선에서 16 안쪽, 위에서 26 안).
      for (final phase in flow.draft.phases) {
        final lane = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-lane-${phase.id}')),
        );
        final chip = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-lane-${phase.id}-status')),
        );
        final edgeAtChipBottom = lane.right - (chip.bottom - lane.top) * _slope;
        expect(chip.right, closeTo(edgeAtChipBottom - 16, 1.5));
        expect(chip.top - lane.top, lessThan(26));
        expect(chip.left, greaterThan(lane.center.dx));
      }

      // P19: 보드 스크롤바는 키트 사선 스크롤바다(넘치면 레일 · 끌기 영역).
      final bar = tester.widget<DiagonalScrollbar>(
        find.byType(DiagonalScrollbar),
      );
      expect(bar.keyPrefix, 'plan-flow-order');
      expect(bar.frame, DiagonalScrollbarFrame.none);
      expect(
        find.byKey(const ValueKey('plan-flow-order-diagonal-scrollbar-drag')),
        findsOneWidget,
      );
      expect(find.byType(Scrollbar), findsNothing);
      await _finish(tester);
    });

    testWidgets('P23: 같은 입력이면 같은 그림이다(결정적)', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final first = await _controller(service, _largeDraft());
      await _pump(tester, first, compact: false);
      final auto = _painter(tester, 'plan-flow-order-arrows').arrows;
      final direct = _painter(tester, 'plan-flow-order-direct-arrows').arrows;
      await _finish(tester);
      final second = await _controller(service, _largeDraft());
      await _pump(tester, second, compact: false);
      expect(_painter(tester, 'plan-flow-order-arrows').arrows, auto);
      expect(_painter(tester, 'plan-flow-order-direct-arrows').arrows, direct);
      await _finish(tester);
    });

    test('P23: 배선 함수는 같은 입력에 같은 점을 돌려준다', () {
      double lineX(double y) => 220 - y * _slope;
      Rect card(int column, double top) =>
          Rect.fromLTWH(lineX(top) - 2.3 + 412 * column, top, 398.4, 150);
      PlanFlowRouteSpec spec() => PlanFlowRouteSpec(
        nodes: {
          'a': card(0, 48),
          'b': card(1, 48),
          'c': card(2, 48),
          'd': card(0, 276),
          'e': card(2, 276),
          'f': card(1, 504),
        },
        edges: const [
          PlanFlowRouteEdge('a', 'f'),
          PlanFlowRouteEdge('b', 'd'),
          PlanFlowRouteEdge('c', 'd', direct: true),
          PlanFlowRouteEdge('a', 'e', direct: true),
          PlanFlowRouteEdge('d', 'f'),
        ],
        slope: _slope,
        lineX: lineX,
        exitDx: 186,
        entryDx: 212.5,
        corridorAt: (above, below) => PlanFlowCorridor(
          top: (above ?? below! - 10) + 2,
          bottom: (below ?? above! + 14) - 2,
        ),
        channels: const [
          PlanFlowChannel(416.1, 40),
          PlanFlowChannel(828.1, 40),
          PlanFlowChannel(1248, 40),
        ],
      );
      final once = planFlowRouteEdges(spec());
      final twice = planFlowRouteEdges(spec());
      expect(once, hasLength(5));
      for (var index = 0; index < once.length; index++) {
        expect(twice[index].edge, once[index].edge);
        expect(twice[index].points, once[index].points);
      }
      final arrows = [
        for (final route in once) planFlowOrderRouteArrow(route)!,
      ];
      _expectRouted(arrows, spec().nodes);
    });

    testWidgets('P20: 카드 2 · 3 · 5장 칸의 평행사변형 윗변 폭이 같다', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      const students = ['aru', 'ayane', 'hoshino', 'hina', 'noa'];
      final flow = await _controller(
        service,
        _draft(students, 3, [
          _phase('two', ['aru-stage-1', 'ayane-stage-1']),
          _phase('three', ['aru-stage-2', 'ayane-stage-2', 'hoshino-stage-1']),
          _phase('five', [
            'aru-stage-3',
            'ayane-stage-3',
            'hoshino-stage-2',
            'hina-stage-1',
            'noa-stage-1',
          ]),
        ]),
      );
      await _pump(tester, flow, compact: false);
      double topEdge(String id) {
        final lane = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-lane-$id')),
        );
        return lane.width - lane.height * _slope;
      }

      expect(topEdge('three'), closeTo(topEdge('two'), 0.5));
      expect(topEdge('five'), closeTo(topEdge('two'), 0.5));
      // 크게 보기 카드 자리는 칸 순서 그대로다(P26은 작게 보기만).
      final row = [
        for (final id in ['aru-stage-3', 'ayane-stage-3', 'hoshino-stage-2'])
          tester.getRect(find.byKey(ValueKey('plan-flow-order-card-$id'))),
      ];
      expect(row[1].left - row[0].left, closeTo(planFlowOrderCardPitch, 0.5));
      expect(row[2].left - row[1].left, closeTo(planFlowOrderCardPitch, 0.5));
      await _finish(tester);
    });
  });

  group('작게 보기', () {
    testWidgets('P26: 같은 학생은 같은 열(5열마다 줄 묶음), 모든 선 통로 배선 · 이어진 선만 강조', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final flow = await _controller(service, _compactDraft());
      final editor = await _pump(tester, flow, compact: true);
      expect(editor.compact, isTrue);
      final origin = tester.getTopLeft(
        find.byKey(const ValueKey('plan-flow-order-arrows')),
      );
      // 칩 사선 좌표 u = x − 레일 x(y)가 같은 학생끼리 같다 → x + y·tan10이 같다.
      double column(String id) {
        final rect = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-chip-$id')),
        );
        return rect.left + (rect.top - origin.dy) * _slope;
      }

      final columns = <double>[];
      for (final (index, student) in _seven.indexed) {
        final first = column('$student-stage-1');
        for (final step in [2, 3]) {
          expect(column('$student-stage-$step'), closeTo(first, 0.5));
        }
        columns.add(first);
        // 학생 i → 열 i % 5.
        expect(
          first - columns.first,
          closeTo(planFlowOrderChipPitch * (index % 5), 0.5),
        );
      }
      // 6 · 7번째 학생은 같은 칸의 아래 줄 묶음이다.
      final top = tester.getRect(
        find.byKey(const ValueKey('plan-flow-order-chip-aru-stage-1')),
      );
      final below = tester.getRect(
        find.byKey(const ValueKey('plan-flow-order-chip-yuuka-stage-1')),
      );
      expect(below.top - top.top, closeTo(54, 0.5));

      // 선: 같은 학생 14개(7명 × 2), 고른 카드(아루 1단계)와 이어진 선(아루 1 → 2) 하나만 강조.
      final painter = _painter(tester, 'plan-flow-order-arrows');
      expect(painter.arrows, hasLength(14));
      expect(painter.strong, hasLength(1));
      expect(painter.strokeWidth, lessThan(painter.strongStrokeWidth!));
      expect(painter.headLength, lessThan(6));
      // 열에 다른 학생이 없는 학생(호시노, 열 2)은 같은 열끼리 한 줄 사선이다. 열 0 · 1은 아래 줄 묶음(유우카 · 미카)
      // 칩이 막아 통로로 돈다.
      final chips = {
        for (final stage in flow.draft.stages)
          stage.id: tester
              .getRect(find.byKey(ValueKey('plan-flow-order-chip-${stage.id}')))
              .shift(-origin),
      };
      Iterable<PlanFlowOrderArrow> from(String id) => painter.arrows.where(
        (arrow) =>
            (arrow.from.dy - chips[id]!.bottom).abs() < 0.5 &&
            arrow.from.dx > chips[id]!.left &&
            arrow.from.dx < chips[id]!.right,
      );
      expect(from('hoshino-stage-1'), hasLength(1));
      expect(from('hoshino-stage-1').single.via, isEmpty);
      expect(from('ayane-stage-1').single.via, isNotEmpty);
      _expectRouted(painter.arrows, chips);
      // '학생별 묶음' 토글은 없다.
      expect(find.byKey(const ValueKey('plan-flow-order-group')), findsNothing);
      await _finish(tester);
    });

    testWidgets('P24: 가장자리 칩을 펼쳐도 펼친 카드는 보드 판 안이다', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final flow = await _controller(service, _compactDraft());
      final editor = await _pump(tester, flow, compact: true);
      final board = tester.getRect(
        find.byKey(const ValueKey('plan-flow-order-compact-board')),
      );
      final boardPath = diagonalRowPath(
        board.size,
        DiagonalRowVariant.srow,
        radius: 0,
      ).shift(board.topLeft);
      // 첫 칸 첫 칩(위 · 왼쪽 끝), 마지막 열(오른쪽 끝), 마지막 칸(아래쪽).
      for (final id in ['aru-stage-1', 'noa-stage-1', 'mika-stage-3']) {
        editor.select(id);
        await tester.pump();
        final card = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-card-$id')),
        );
        final cut = card.height * _slope;
        for (final corner in [
          Offset(card.left + cut, card.top),
          card.topRight,
          card.bottomLeft,
          Offset(card.right - cut, card.bottom),
        ]) {
          expect(boardPath.contains(corner), isTrue, reason: '$id $corner');
        }
        // 같은 학생 열(앞 · 뒤 칩)을 가리지 않게 칩 옆에 뜬다.
        final chip = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-chip-$id')),
        );
        expect(card.left >= chip.right || card.right <= chip.left, isTrue);
      }
      await _finish(tester);
    });

    testWidgets('P25 · P27: 상태 배지 오른쪽 위, 나중에 칸 머리 = 이름 + 설명', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final flow = await _controller(
        service,
        _draft(
          _four,
          3,
          [
            _phase('1순위', [for (final id in _four) '$id-stage-1']),
            _phase('2순위', [for (final id in _four) '$id-stage-2']),
          ],
          deferred: [for (final id in _four) '$id-stage-3'],
        ),
      );
      await _pump(tester, flow, compact: true);
      for (final phase in flow.draft.phases) {
        final lane = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-lane-${phase.id}')),
        );
        final chip = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-lane-${phase.id}-status')),
        );
        // 한 줄 칸(학생 4명)이라도 아래 테두리가 아니라 오른쪽 위다.
        expect(lane.height, lessThan(80));
        expect(chip.top - lane.top, lessThan(10));
        expect(lane.bottom - chip.bottom, greaterThan(20));
        final edgeAtChipBottom = lane.right - (chip.bottom - lane.top) * _slope;
        expect(chip.right, closeTo(edgeAtChipBottom - 12, 1.5));
      }
      const deferred = 'plan-flow-order-lane-$planFlowDeferredLaneId';
      expect(find.byKey(const ValueKey('$deferred-count')), findsNothing);
      final caption = tester.widget<Text>(
        find.byKey(const ValueKey('$deferred-caption')),
      );
      expect(caption.data, '아직 급하지 않은 단계를 여기로');
      expect(caption.maxLines, 2);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('$deferred-name'))).data,
        '나중에',
      );
      await _finish(tester);
    });

    testWidgets('P18: 툴바 "…+n"에 올리면 가려진 학생 그리드가 열린다', (tester) async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      final catalog = await service.listStudents();
      final students = [for (final entry in catalog.take(11)) entry.studentId];
      final flow = await _controller(
        service,
        _draft(students, 2, [
          _phase('1순위', [for (final id in students) '$id-stage-1']),
          _phase('2순위', [for (final id in students) '$id-stage-2']),
        ]),
      );
      await _pump(tester, flow, compact: true);
      final more = find.byKey(const ValueKey('plan-flow-order-toolbar-more'));
      expect(
        tester.widget<PortraitOverflowChip>(more).hidden,
        students.length - 8,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(more));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('plan-student-grid-popup')),
        findsOneWidget,
      );
      for (final id in students.skip(8)) {
        expect(
          find.byKey(ValueKey('plan-student-grid-popup-student-$id')),
          findsOneWidget,
        );
      }
      for (final id in students.take(8)) {
        expect(
          find.byKey(ValueKey('plan-student-grid-popup-student-$id')),
          findsNothing,
        );
      }
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plan-student-grid-popup-title')),
            )
            .data,
        '가려진 학생 · ${students.length - 8}명',
      );
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      await _finish(tester);
    });
  });

  group('넘침', () {
    for (final window in const [Size(1280, 720), Size(1920, 1080)]) {
      for (final compact in const [false, true]) {
        testWidgets('$window ${compact ? '작게' : '크게'}: 단계 순서 넘침 0', (
          tester,
        ) async {
          final service = MockAppService();
          addTearDown(service.dispose);
          final flow = await _controller(
            service,
            compact ? _compactDraft() : _largeDraft(),
          );
          await _pump(tester, flow, compact: compact, window: window);
          expect(tester.takeException(), isNull);
          await _finish(tester);
        });
      }
    }
  });
}
