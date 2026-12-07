// 계획 만들기 3단계 단계 순서 테스트(FE4-d1, 시안 Flow-3-Order, FD-035·FD-069·FD-070·FD-071).
//
// - 초안 컨트롤러: 칸에 없는 단계 넣기, 카드 옮기기(선행보다 앞 칸 거부 · 같은 칸 정렬), 칸 이름 · 칸 추가,
//   자동 정렬 3종, 빈 칸은 저장·계산 문서에서 뺀다.
// - 상태(FD-035): 부족 · 막힘 · 가능, 응답 `bottlenecks` · `affected_stage_ids` 읽기.
// - 화면: 처음 그리면 칸에 넣기, 끌어 옮기기와 거부 이유, 카드 고르기 → C 상세, 칸 이름 바꾸기, 칸 추가, 자동 정렬.
// - FE4-d2: 화살표가 칸 머리를 피해 들어가기, 단계가 12개를 넘으면 작게 보기(크게·작게, 펼친 카드, 이어진 선만,
//   흐리게, 선택 풀기, 부족 있는 단계만, 학생별 묶음, 끌어 옮기기·거부).
// - FE4-f2: 선 경로 규칙(작게 보기 사이 줄 칩 피하기 · 같은 줄 아래로 돌기, 크게 보기 "칸 추가" 타일 비키기). PL2(P23 ·
//   P26)부터 통로 배선이 맡고, 작게 보기는 같은 학생 같은 열 · 모든 선 가늘게(이어진 선만 강조) · 펼친 카드 오버레이 ·
//   끌어 놓기는 칸만이다.
// - FE4-f1: "칸 추가" 아래 빈 "나중에" 칸도 "여기로 끌어다 놓기"를 보인다(교차 선행·나중에 칸은
//   `plan_flow_authoring_test.dart`).
//
// 계산 디바운스(Timer)가 있어서 pumpAndSettle 대신 명시적인 pump를 쓴다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_order_editor.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_routing.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_step.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 콘텐츠 캔버스(기준 viewport 2560×1392에서 헤더 184 아래).
const _canvas = Size(2560, 1208);

const _shortItem = 'Item_Icon_Material_Nebra_3';
const _shortName = '오파츠 · 네브라 디스크 (최상급)';
const _plentyItem = 'Item_Icon_Material_Nebra_2';

PlanningStudentSeed _seed(String studentId) => PlanningStudentSeed(
  handoffId: 'seed-$studentId',
  studentId: studentId,
  metadata: const {},
  currentValues: const {},
);

PlanFlowStageDraft _v2Stage(String studentId, int number, {int level = 50}) =>
    PlanFlowStageDraft(
      id: '$studentId-stage-$number',
      name: '$number단계',
      targets: {'level': level + number},
    );

/// 아루 2단계 · 아야네 1단계(칸 배치는 [phases]).
PlanFlowDraft _draft({List<PlanFlowPhase> phases = const []}) => PlanFlowDraft(
  students: [_seed('aru'), _seed('ayane')],
  stagesByStudent: {
    'aru': [_v2Stage('aru', 1), _v2Stage('aru', 2)],
    'ayane': [_v2Stage('ayane', 1)],
  },
  phases: phases,
);

/// 단계가 많은 초안(학생 5명 × 3단계 = 15개, 작게 보기). [phases]가 없으면 칸에 넣지 않는다.
const _manyStudents = ['aru', 'ayane', 'hoshino', 'hina', 'noa'];

PlanFlowDraft _manyDraft({List<PlanFlowPhase> phases = const []}) =>
    PlanFlowDraft(
      students: [for (final id in _manyStudents) _seed(id)],
      stagesByStudent: {
        for (final id in _manyStudents)
          id: [for (var step = 1; step <= 3; step++) _v2Stage(id, step)],
      },
      phases: phases,
    );

PlanFlowPhase _phase(String id, String name, List<String> stageIds) =>
    PlanFlowPhase(id: id, name: name, stageIds: stageIds);

List<List<String>> _lanes(PlanFlowController flow) => [
  for (final phase in flow.draft.phases) [...phase.stageIds],
];

/// 학생마다 1단계는 [_shortItem]을 10 모자라게 쓰고(병목은 문서 순서상 첫 1단계), 2단계 이후는 넉넉한
/// [_plentyItem]을 쓴다.
class _OrderService extends MockAppService {
  int calls = 0;

  @override
  Future<Map<String, dynamic>> calculatePlanningDocument({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
    required Map<String, dynamic> document,
  }) async {
    calls += 1;
    final seen = <String, int>{};
    final results = <Map<String, dynamic>>[];
    final shortUsers = <String>[];
    final plentyUsers = <String>[];
    String? bottleneck;
    for (final phase in document['phases'] as List) {
      for (final raw in (phase as Map)['stages'] as List) {
        final stage = raw as Map;
        final stageId = stage['stage_id'] as String;
        final step = seen.update(
          stage['student_id'] as String,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
        final first = step == 1;
        (first ? shortUsers : plentyUsers).add(stageId);
        if (first) bottleneck ??= stageId;
        results.add({
          'stage_id': stageId,
          'phase_id': phase['phase_id'],
          'student_id': stage['student_id'],
          'name': stage['name'],
          'cost': {'credits': 1000},
          'resources': [
            {
              'resource_key': first ? _shortItem : _plentyItem,
              'item_id': first ? _shortItem : _plentyItem,
              'display_name': first ? _shortName : '오파츠 · 네브라 디스크 (상급)',
              'category': 'oopart',
              'required': 20,
              'owned_at_entry': first ? 10 : 40,
              'shortage_at_entry': first ? 10 : 0,
            },
          ],
        });
      }
    }
    return {
      'document_id': document['document_id'],
      'kind': document['kind'],
      'stage_results': results,
      'phase_results': const <Object>[],
      'overall': {
        'cost': {'credits': 1000 * results.length},
        'resources': [
          {
            'resource_key': _shortItem,
            'item_id': _shortItem,
            'display_name': _shortName,
            'category': 'oopart',
            'required': 20 * shortUsers.length,
            'owned': 10,
            'shortage': 20 * shortUsers.length - 10,
            'affected_stage_ids': shortUsers,
          },
          {
            'resource_key': _plentyItem,
            'item_id': _plentyItem,
            'display_name': '오파츠 · 네브라 디스크 (상급)',
            'category': 'oopart',
            'required': 20 * plentyUsers.length,
            'owned': 999,
            'shortage': 0,
            'affected_stage_ids': plentyUsers,
          },
        ],
      },
      'bottlenecks': [
        if (bottleneck != null)
          {
            'resource_key': _shortItem,
            'item_id': _shortItem,
            'display_name': _shortName,
            'category': 'oopart',
            'shortage': 10,
            'stage_id': bottleneck,
          },
      ],
      'warnings': const <Object>[],
    };
  }
}

Future<PlanFlowContext> _context(MockAppService service) async {
  final profile = (await service.listProfiles()).firstWhere(
    (profile) => profile.selected,
  );
  final state = await service.loadRepositoryState(profile.id);
  final catalog = await service.listStudents();
  return PlanFlowContext(
    repositoryState: state,
    catalog: {for (final entry in catalog) entry.studentId: entry},
  );
}

Future<PlanFlowController> _controller(
  MockAppService service, {
  PlanFlowDraft? draft,
}) async {
  final flow = PlanFlowController(
    purpose: PlanFlowPurpose.newScenario,
    context: await _context(service),
    service: service,
    initialDraft: draft ?? _draft(),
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

/// B 본문 + C 보조를 캔버스에 그린다.
Future<PlanFlowOrderEditor> _pumpOrder(
  WidgetTester tester,
  PlanFlowController flow,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final editor = PlanFlowOrderEditor(flow: flow);
  addTearDown(editor.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: _canvas,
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

/// [stageId] 카드를 끌어 [phaseId] 칸의 빈 자리(오른쪽 3/4 지점)에 놓는다.
Future<void> _drag(
  WidgetTester tester,
  String stageId,
  String phaseId,
) async {
  final card = find.byKey(ValueKey('plan-flow-order-card-$stageId'));
  final lane = tester.getRect(
    find.byKey(ValueKey('plan-flow-order-lane-$phaseId')),
  );
  final gesture = await tester.startGesture(tester.getCenter(card));
  await gesture.moveBy(const Offset(30, 0));
  await tester.pump();
  await gesture.moveTo(Offset(lane.left + lane.width * 0.78, lane.center.dy));
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

void main() {
  group('초안 컨트롤러', () {
    test('칸에 없는 단계는 n단계 → n순위 칸에, 이미 칸에 있는 단계는 그대로 둔다', () async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      expect(flow.canGoNext, isFalse);
      flow.placeUnassignedStages();
      expect(_lanes(flow), [
        ['aru-stage-1', 'ayane-stage-1'],
        ['aru-stage-2'],
      ]);
      expect(flow.draft.phases.map((phase) => phase.name), ['1순위', '2순위']);
      expect(flow.canGoNext, isTrue);

      // 아야네가 이미 1순위에 있으면 아루만 넣는다. 칸이 모자라면 "n순위" 칸을 더한다.
      final partial = await _controller(
        service,
        draft: _draft(
          phases: [
            _phase('p1', '급한 것', ['ayane-stage-1']),
          ],
        ),
      );
      partial.placeUnassignedStages();
      expect(_lanes(partial), [
        ['ayane-stage-1', 'aru-stage-1'],
        ['aru-stage-2'],
      ]);
      expect(partial.draft.phases.map((phase) => phase.name), [
        '급한 것',
        '2순위',
      ]);
    });

    test('선행보다 앞 칸 · 뒤 단계보다 뒤 칸은 거부하고 이유를 돌려준다', () async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(
        service,
        draft: _draft(
          phases: [
            _phase('p1', '1순위', ['aru-stage-1', 'ayane-stage-1']),
            _phase('p2', '2순위', ['aru-stage-2']),
            _phase('p3', '3순위', []),
          ],
        ),
      );
      final aru = flow.context.displayName('aru');
      final before = _lanes(flow);
      expect(
        flow.moveStage('aru-stage-1', phaseId: 'p3'),
        '$aru 1단계는 뒤 단계($aru 2단계)보다 뒤 칸에 둘 수 없습니다.',
      );
      expect(_lanes(flow), before);
      // 같은 칸은 허용하고(FD-069), 뒤에 놓아도 선행 → 후행으로 다시 놓는다.
      expect(flow.moveStage('aru-stage-1', phaseId: 'p2', index: 1), isNull);
      expect(_lanes(flow), [
        ['ayane-stage-1'],
        ['aru-stage-1', 'aru-stage-2'],
        <String>[],
      ]);
      expect(flow.orderViolation('aru-stage-2', 0), contains('선행 단계'));
      expect(
        flow.moveStage('aru-stage-2', phaseId: 'p1'),
        '$aru 2단계는 선행 단계($aru 1단계)보다 앞 칸에 둘 수 없습니다.',
      );
      // 칸 안 자리 옮기기: 지금 보이는 목록 기준 자리.
      expect(flow.moveStage('ayane-stage-1', phaseId: 'p2', index: 0), isNull);
      expect(_lanes(flow)[1], ['ayane-stage-1', 'aru-stage-1', 'aru-stage-2']);
      expect(flow.moveStage('ayane-stage-1', phaseId: 'p2', index: 3), isNull);
      expect(_lanes(flow)[1], ['aru-stage-1', 'aru-stage-2', 'ayane-stage-1']);
    });

    test('칸 이름 · 칸 추가 · 빈 칸은 저장 문서와 계산 문서에서 뺀다(FD-071)', () async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      flow.placeUnassignedStages();
      final first = flow.draft.phases.first.id;
      flow.renamePhase(first, '  먼저 할 것 ');
      expect(flow.draft.phases.first.name, '먼저 할 것');
      flow.renamePhase(first, '   ');
      expect(flow.draft.phases.first.name, '1순위');

      final added = flow.addPhase();
      expect(flow.draft.phases.last.id, added);
      expect(flow.draft.phases.last.name, '3순위');
      expect(flow.draft.phases.last.stageIds, isEmpty);

      final document = PlanFlowDocumentBoundary.toScenarioDocument(
        flow.draft,
        id: 'scenario',
        name: '후보',
      );
      expect(document.phases, hasLength(2));
      final wire = PlanFlowDocumentBoundary.calculationWire(
        flow.draft,
        id: 'flow',
      );
      expect(wire['phases'] as List, hasLength(2));
    });

    test('자동 정렬 3종은 같은 학생 순서를 지키고 칸 이름을 앞에서부터 다시 쓴다', () async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      flow.placeUnassignedStages();
      flow.renamePhase(flow.draft.phases.first.id, '먼저');

      flow.autoArrange(PlanFlowAutoArrange.studentOrder);
      expect(_lanes(flow), [
        ['aru-stage-1', 'aru-stage-2'],
        ['ayane-stage-1'],
      ]);
      expect(flow.draft.phases.first.name, '먼저');

      flow.autoArrange(PlanFlowAutoArrange.stageStep);
      expect(_lanes(flow), [
        ['aru-stage-1', 'ayane-stage-1'],
        ['aru-stage-2'],
      ]);
    });

    testWidgets('부족이 적은 단계부터: 계산의 들어설 때 부족 수로 칸을 나누고 같은 학생 순서는 지킨다', (
      tester,
    ) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      flow.placeUnassignedStages();
      await _settle(tester);
      expect(flow.calculation, isNotNull);
      // 1단계(아루·아야네)는 부족 1종, 아루 2단계는 0종. 아루 2단계는 아루 1단계보다 앞 칸에 갈 수 없다.
      flow.autoArrange(PlanFlowAutoArrange.fewestShortages);
      expect(_lanes(flow), [
        ['aru-stage-1', 'aru-stage-2', 'ayane-stage-1'],
      ]);
      await _settle(tester);
    });
  });

  group('상태(FD-035)', () {
    test('병목 단계는 부족, 그 재화를 문서 순서상 뒤에서 또 쓰는 단계는 막힘, 나머지는 가능', () {
      final draft = _draft(
        phases: [
          _phase('p1', '1순위', ['aru-stage-1', 'ayane-stage-1']),
          _phase('p2', '2순위', ['aru-stage-2']),
        ],
      );
      expect(planFlowStageStatuses(draft, null), isEmpty);
      final calculation = PlanFlowCalculation.fromProjection(
        const {
          'overall': {
            'cost': {'credits': 10},
            'resources': [
              {
                'resource_key': 'x',
                'item_id': 'x',
                'display_name': 'X',
                'category': 'oopart',
                'required': 30,
                'owned': 10,
                'shortage': 20,
                'affected_stage_ids': ['aru-stage-1', 'ayane-stage-1'],
              },
            ],
          },
          'stage_results': <Object>[],
          'bottlenecks': [
            {
              'resource_key': 'x',
              'item_id': 'x',
              'display_name': 'X',
              'stage_id': 'aru-stage-1',
              'shortage': 20,
            },
          ],
        },
        stageLookup: (_) => null,
      );
      expect(calculation.bottlenecks.single.stageId, 'aru-stage-1');
      expect(calculation.bottlenecks.single.resourceKey, 'x');
      expect(calculation.shortages.single.affectedStageIds, [
        'aru-stage-1',
        'ayane-stage-1',
      ]);
      expect(planFlowStageStatuses(draft, calculation), {
        'aru-stage-1': PlanFlowStageStatus.short,
        'ayane-stage-1': PlanFlowStageStatus.blocked,
        'aru-stage-2': PlanFlowStageStatus.possible,
      });

      // 아야네를 병목보다 앞에 두면 막히지 않는다.
      final reordered = _draft(
        phases: [
          _phase('p1', '1순위', ['ayane-stage-1', 'aru-stage-1']),
          _phase('p2', '2순위', ['aru-stage-2']),
        ],
      );
      expect(
        planFlowStageStatuses(reordered, calculation)['ayane-stage-1'],
        PlanFlowStageStatus.possible,
      );
    });

    test('카드 · 칸 머리 글자', () {
      expect(
        planFlowOrderStatusChip(
          PlanFlowStageStatus.blocked,
          owned: true,
          calculating: false,
        ).label,
        '막힘',
      );
      expect(
        planFlowOrderStatusChip(null, owned: false, calculating: true).label,
        '모집 필요',
      );
      expect(
        planFlowOrderStatusChip(null, owned: true, calculating: true).label,
        '계산 중',
      );
      final phase = _phase('p1', '1순위', ['a', 'b']);
      expect(
        planFlowOrderLaneChip(
          phase,
          const {'a': PlanFlowStageStatus.possible},
          const [],
          calculating: false,
        )?.label,
        '모두 지금 가능',
      );
      expect(
        planFlowOrderLaneChip(
          phase,
          const {'a': PlanFlowStageStatus.blocked},
          const [
            PlanFlowLaneShortage(
              resourceKey: 'x',
              name: 'X',
              category: 'oopart',
              shortage: 3,
            ),
          ],
          calculating: false,
        )?.label,
        '부족 1종',
      );
      expect(
        planFlowOrderLaneChip(
          _phase('p2', '2순위', []),
          const {},
          const [],
          calculating: false,
        ),
        isNull,
      );
      expect(
        planFlowGoalChanges(
          const {'level': 70, 'ex_skill': 3, 'skill1': 7},
          const {'level': 90, 'ex_skill': 5, 'skill1': 10},
        ).map((change) => change.detail),
        ['Lv. 70→90', 'EX 3→5', '기본 7→M'],
      );
    });
  });

  group('화면', () {
    testWidgets('처음 그리면 칸에 넣고 카드 · 상태 배지 · 같은 학생 화살표를 그린다', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      await _pumpOrder(tester, flow);
      expect(flow.draft.allStagesAssigned, isTrue);
      final phases = flow.draft.phases;
      expect(phases, hasLength(2));
      for (final phase in phases) {
        expect(
          find.byKey(ValueKey('plan-flow-order-lane-${phase.id}')),
          findsOneWidget,
        );
      }
      // 칸은 80° 레일을 따라 한 칸마다 왼쪽으로 놓인다.
      final firstLane = tester.getRect(
        find.byKey(ValueKey('plan-flow-order-lane-${phases[0].id}')),
      );
      final secondLane = tester.getRect(
        find.byKey(ValueKey('plan-flow-order-lane-${phases[1].id}')),
      );
      expect(firstLane.left - secondLane.left, closeTo(40.2, 0.5));
      expect(secondLane.top - firstLane.top, closeTo(228, 0.5));
      expect(find.text('단계 3개'), findsOneWidget);

      String chip(String stageId) => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey('plan-flow-order-card-$stageId-status')),
              matching: find.byType(Text),
            ),
          )
          .data!;
      expect(chip('aru-stage-1'), '부족');
      expect(chip('ayane-stage-1'), '막힘');
      expect(chip('aru-stage-2'), '가능');
      final painter = tester
          .widget<CustomPaint>(
            find.byKey(const ValueKey('plan-flow-order-arrows')),
          )
          .painter! as PlanFlowOrderArrowPainter;
      expect(painter.arrows, hasLength(1));
      // FE4-d2 · PL2 P23: 다음 칸 첫 카드로 가는 화살표는 칸 사이 통로(칸 머리 위)에서만 옆으로 가고, 칸 머리(이름 칸
      // 220, P21로 상태 칩은 칸 오른쪽 위) 오른쪽으로 카드 윗변에 들어간다(보드 좌표, 보드 왼쪽 위 = 캔버스 (400, 101.2)).
      const board = Offset(400, 101.2);
      final arrow = painter.arrows.single;
      final target = tester
          .getRect(find.byKey(const ValueKey('plan-flow-order-card-aru-stage-2')))
          .shift(-board);
      final source = tester
          .getRect(
            find.byKey(const ValueKey('plan-flow-order-card-aru-stage-1')),
          )
          .shift(-board);
      expect(arrow.curve, isFalse);
      expect(arrow.via, hasLength(2));
      final corridorY = arrow.via.first.dy;
      expect(arrow.via.last.dy, closeTo(corridorY, 0.01));
      expect(corridorY, greaterThan(source.bottom));
      expect(corridorY, lessThan(secondLane.top - board.dy + 11.8));
      expect(arrow.to.dy, closeTo(target.top - 6, 0.5));
      expect(arrow.to.dx, greaterThan(target.left + 25.6 + 220 + 8));
      expect(arrow.to.dx, lessThanOrEqualTo(target.left + 372 + 0.01));
      // 처음 고른 카드는 첫 칸의 첫 단계다.
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plan-flow-order-aside-title')),
            )
            .data,
        '${flow.context.displayName('aru')} 1단계',
      );
    });

    testWidgets('카드를 끌어 칸을 옮기고, 선행보다 앞 칸은 거부하고 이유를 보인다', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      final editor = await _pumpOrder(tester, flow);
      final p1 = flow.draft.phases[0].id;
      final p2 = flow.draft.phases[1].id;

      await _drag(tester, 'aru-stage-1', p2);
      expect(_lanes(flow), [
        ['ayane-stage-1'],
        ['aru-stage-1', 'aru-stage-2'],
      ]);
      expect(editor.message, isNull);
      expect(editor.selectedStageId, 'aru-stage-1');

      await _drag(tester, 'aru-stage-2', p1);
      expect(_lanes(flow), [
        ['ayane-stage-1'],
        ['aru-stage-1', 'aru-stage-2'],
      ]);
      expect(find.byKey(const ValueKey('plan-flow-order-message')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('plan-flow-order-message')))
            .data,
        contains('선행 단계'),
      );
      // 다른 카드를 고르면 이유를 지운다.
      await tester.tap(find.byKey(const ValueKey('plan-flow-order-card-ayane-stage-1')));
      await tester.pump();
      expect(find.byKey(const ValueKey('plan-flow-order-message')), findsNothing);
      await _settle(tester);
    });

    testWidgets('카드를 고르면 C에 포함한 목표 · 먼저 끝나야 하는 단계 · 이 칸의 부족 재화를 보인다', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      await _pumpOrder(tester, flow);
      final aru = flow.context.displayName('aru');

      await tester.tap(find.byKey(const ValueKey('plan-flow-order-card-aru-stage-2')));
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plan-flow-order-aside-title')),
            )
            .data,
        '$aru 2단계',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plan-flow-order-aside-goals')),
            )
            .data,
        'Lv. 51→52',
      );
      final predecessor = find.byKey(
        const ValueKey('plan-flow-order-aside-predecessor'),
      );
      expect(
        find.descendant(of: predecessor, matching: find.text('$aru 1단계')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: predecessor, matching: find.text('자동')),
        findsOneWidget,
      );
      // 2순위 칸에는 모자라는 재화가 없다. 1순위 칸은 1단계 둘이 10씩 모자란다.
      expect(
        find.byKey(const ValueKey('plan-flow-order-aside-lane-empty')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('plan-flow-order-card-ayane-stage-1')));
      await tester.pump();
      expect(find.text('이 칸(1순위)에서 부족한 재화'), findsOneWidget);
      final row = find.byKey(
        const ValueKey('plan-flow-order-aside-shortage-$_shortItem'),
      );
      expect(find.descendant(of: row, matching: find.text('−20')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plan-flow-order-aside-predecessor')),
          matching: find.text('자동'),
        ),
        findsNothing,
      );
    });

    testWidgets('칸 이름 바꾸기 · 칸 추가 · 자동 정렬', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service);
      await _pumpOrder(tester, flow);
      final first = flow.draft.phases.first.id;

      await tester.enterText(
        find.descendant(
          of: find.byKey(ValueKey('plan-flow-order-lane-$first-name')),
          matching: find.byType(TextField),
        ),
        '먼저 할 것',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(flow.draft.phases.first.name, '먼저 할 것');

      await tester.tap(find.byKey(const ValueKey('plan-flow-order-add-lane')));
      await tester.pump();
      expect(flow.draft.phases, hasLength(3));
      expect(flow.draft.phases.last.name, '3순위');
      // FE4-f1: 빈 "나중에" 칸에도 같은 안내가 있어 새 칸 안에서 찾는다.
      expect(
        find.descendant(
          of: find.byKey(
            ValueKey('plan-flow-order-lane-${flow.draft.phases.last.id}'),
          ),
          matching: find.text('여기로 끌어다 놓기'),
        ),
        findsOneWidget,
      );
      // 빈 칸에도 끌어 놓을 수 있다(아루 2단계는 아루 1단계보다 뒤 칸이다).
      await _drag(tester, 'aru-stage-2', flow.draft.phases.last.id);
      expect(_lanes(flow), [
        ['aru-stage-1', 'ayane-stage-1'],
        <String>[],
        ['aru-stage-2'],
      ]);

      await tester.tap(
        find.byKey(const ValueKey('plan-flow-order-arrange-studentOrder')),
      );
      await tester.pump();
      expect(_lanes(flow), [
        ['aru-stage-1', 'aru-stage-2'],
        ['ayane-stage-1'],
      ]);
      expect(flow.draft.phases.first.name, '먼저 할 것');
      await _settle(tester);
    });
  });

  group('작게 보기(FE4-d2)', () {
    Finder chipOf(String stageId) =>
        find.byKey(ValueKey('plan-flow-order-chip-$stageId'));
    Finder cardOf(String stageId) =>
        find.byKey(ValueKey('plan-flow-order-card-$stageId'));
    double opacityOf(WidgetTester tester, String stageId) => tester
        .widget<Opacity>(
          find.descendant(of: chipOf(stageId), matching: find.byType(Opacity)).first,
        )
        .opacity;
    PlanFlowOrderArrowPainter arrows(WidgetTester tester) =>
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('plan-flow-order-arrows')),
                )
                .painter!
            as PlanFlowOrderArrowPainter;

    test('칸 머리를 피하는 x는 카드 윗변 안', () {
      const to = Rect.fromLTWH(170, 212, 398.4, 150);
      expect(
        planFlowOrderHeaderClearX(to, 60),
        closeTo(to.left + 25.66 + 228 + 76, 0.01),
      );
      expect(planFlowOrderHeaderClearX(to, 400), closeTo(to.left + 372, 0.01));
    });

    // PL2 P24 · P26(사용자 결정): 고른 칩은 자리를 지키고 펼친 카드는 그 위 오버레이(보드 안), 같은 학생은 같은 열,
    // 모든 선을 가늘게 그리고 고른 카드와 이어진 선만 강조한다.
    testWidgets('단계가 12개를 넘으면 작게 보기: 펼친 카드는 칩 위 오버레이, 같은 학생 같은 열, 이어진 선만 강조', (
      tester,
    ) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service, draft: _manyDraft());
      await _pumpOrder(tester, flow);
      expect(flow.draft.stageCount, 15);
      expect(
        find.byKey(const ValueKey('plan-flow-order-compact-board')),
        findsOneWidget,
      );
      expect(find.text('단계 15개'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plan-flow-order-toolbar')),
        findsOneWidget,
      );
      // 처음 고른 카드(아루 1단계)는 398×150 오버레이, 칩 자리는 그대로다. 칩은 204×44.
      expect(cardOf('aru-stage-1'), findsOneWidget);
      expect(chipOf('aru-stage-1'), findsOneWidget);
      final card = tester.getSize(cardOf('aru-stage-1'));
      expect(card.width, closeTo(planFlowOrderCardSize.width, 0.01));
      expect(card.height, closeTo(planFlowOrderCardSize.height, 0.01));
      final chip = tester.getSize(chipOf('ayane-stage-1'));
      expect(chip.width, closeTo(planFlowOrderChipSize.width, 0.01));
      expect(chip.height, closeTo(planFlowOrderChipSize.height, 0.01));
      for (final id in _manyStudents.skip(1)) {
        expect(chipOf('$id-stage-1'), findsOneWidget);
      }
      // 고른 학생 순서대로 열이 이어진다(한 줄에 다섯, 레일을 따라 같은 간격).
      final first = tester.getRect(chipOf('ayane-stage-1'));
      final second = tester.getRect(chipOf('hoshino-stage-1'));
      expect(second.left - first.left, closeTo(planFlowOrderChipPitch, 0.5));
      // 같은 학생 칩은 칸이 달라도 같은 열(레일을 따라 높이 차 × tan10만큼 왼쪽).
      final stage1 = tester.getRect(chipOf('ayane-stage-1'));
      final stage3 = tester.getRect(chipOf('ayane-stage-3'));
      expect(
        stage1.left - stage3.left,
        closeTo((stage3.top - stage1.top) * 0.17632698070846498, 0.5),
      );
      // 펼친 카드는 보드 판 안에 머문다(P24).
      final board = tester.getRect(
        find.byKey(const ValueKey('plan-flow-order-compact-board')),
      );
      final expandedRect = tester.getRect(cardOf('aru-stage-1'));
      expect(expandedRect.top, greaterThanOrEqualTo(board.top));
      expect(expandedRect.bottom, lessThanOrEqualTo(board.bottom));
      expect(expandedRect.left, greaterThanOrEqualTo(board.left));
      expect(expandedRect.right, lessThanOrEqualTo(board.right));
      // 선은 모두(학생 5명 × 2) 그리고, 고른 카드와 이어진 것(아루 1 → 2)만 강조, 이어지지 않은 칩은 흐리게.
      expect(arrows(tester).arrows, hasLength(10));
      expect(arrows(tester).strong, hasLength(1));
      expect(opacityOf(tester, 'aru-stage-2'), 1);
      expect(opacityOf(tester, 'ayane-stage-1'), planFlowOrderDimOpacity);

      // 크게 · 작게 세그먼트로 되돌린다.
      await tester.tap(find.text('크게'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('plan-flow-order-compact-board')),
        findsNothing,
      );
      expect(cardOf('ayane-stage-1'), findsOneWidget);
      expect(find.byKey(const ValueKey('plan-flow-order-toolbar')), findsNothing);
      await tester.tap(find.text('작게'));
      await tester.pump();
      expect(chipOf('ayane-stage-1'), findsOneWidget);
    });

    testWidgets('칩을 누르면 그 카드를 펼치고, 선택 중 × 는 선택을 푼다', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service, draft: _manyDraft());
      await _pumpOrder(tester, flow);

      await tester.tap(chipOf('aru-stage-2'));
      await tester.pump();
      expect(cardOf('aru-stage-2'), findsOneWidget);
      expect(chipOf('aru-stage-1'), findsOneWidget);
      // 앞(1단계)·뒤(3단계) 두 선을 강조한다.
      expect(arrows(tester).strong, hasLength(2));
      expect(opacityOf(tester, 'aru-stage-1'), 1);
      expect(opacityOf(tester, 'aru-stage-3'), 1);
      expect(opacityOf(tester, 'hoshino-stage-2'), planFlowOrderDimOpacity);
      final selection = find.byKey(const ValueKey('plan-flow-order-selection'));
      expect(
        find.descendant(
          of: selection,
          matching: find.text('${flow.context.displayName('aru')} 선택 중'),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(of: selection, matching: find.byType(KitPressable)),
      );
      await tester.pump();
      expect(cardOf('aru-stage-2'), findsNothing);
      expect(chipOf('aru-stage-2'), findsOneWidget);
      expect(selection, findsNothing);
      // 고른 카드가 없으면 모든 선을 같은 모양으로(강조 · 흐림 없음) 그린다.
      expect(arrows(tester).arrows, hasLength(10));
      expect(arrows(tester).strong, isNull);
      expect(opacityOf(tester, 'hoshino-stage-2'), 1);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plan-flow-order-aside-title')),
            )
            .data,
        '고른 단계가 없습니다',
      );
    });

    testWidgets('부족 있는 단계만은 보기만 바꾸고 배치는 그대로다(학생별 묶음 토글은 없다)', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(
        service,
        draft: _manyDraft(
          phases: [
            _phase('p1', '1순위', [
              'ayane-stage-1',
              'aru-stage-1',
              'hoshino-stage-1',
              'hina-stage-1',
              'noa-stage-1',
            ]),
            _phase('p2', '2순위', [
              for (final id in _manyStudents) '$id-stage-2',
            ]),
            _phase('p3', '3순위', [
              for (final id in _manyStudents) '$id-stage-3',
            ]),
          ],
        ),
      );
      await _pumpOrder(tester, flow);
      final before = _lanes(flow);
      // 처음 고른 카드는 1순위 첫 카드(아야네 1단계). 칸 순서와 상관없이 열은 학생 순서다(아루가 왼쪽).
      expect(cardOf('ayane-stage-1'), findsOneWidget);
      expect(
        tester.getRect(chipOf('ayane-stage-1')).left,
        greaterThan(tester.getRect(chipOf('aru-stage-1')).left),
      );
      // PL2 P26(사용자 결정): 학생마다 열이 정해져 '학생별 묶음'은 두지 않는다.
      expect(find.byKey(const ValueKey('plan-flow-order-group')), findsNothing);

      // 1단계(병목·막힘)만 남고 2·3단계(가능)는 숨는다. 남은 칩 자리는 그대로다.
      final aruBefore = tester.getRect(chipOf('aru-stage-1'));
      await tester.tap(
        find.byKey(const ValueKey('plan-flow-order-short-only')),
      );
      await tester.pump();
      expect(chipOf('aru-stage-1'), findsOneWidget);
      expect(chipOf('aru-stage-2'), findsNothing);
      expect(find.text('조건에 맞는 단계가 없습니다'), findsNWidgets(2));
      expect(tester.getRect(chipOf('aru-stage-1')), aruBefore);
      await tester.tap(
        find.byKey(const ValueKey('plan-flow-order-short-only')),
      );
      await tester.pump();
      expect(chipOf('aru-stage-2'), findsOneWidget);
      expect(_lanes(flow), before);
    });

    testWidgets('작게 보기에서도 끌어 옮기고(칸만 바뀜), 선행 규칙에 걸리면 거부한다', (tester) async {
      final service = _OrderService();
      addTearDown(service.dispose);
      final flow = await _controller(service, draft: _manyDraft());
      final editor = await _pumpOrder(tester, flow);
      final lanes = [for (final phase in flow.draft.phases) phase.id];

      Future<void> drag(String stageId, String phaseId) async {
        final lane = tester.getRect(
          find.byKey(ValueKey('plan-flow-order-lane-$phaseId')),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(chipOf(stageId)),
        );
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        await gesture.moveTo(
          Offset(lane.left + lane.width * 0.8, lane.top + 36),
        );
        await tester.pump();
        await gesture.up();
        await tester.pump();
      }

      // 처음 고른 카드(아루 1단계)의 펼친 카드는 다른 칩 위에 뜬다(PL2 P24 오버레이). 끌 칩이 가리지 않게 선택을 푼다.
      editor.clearSelection();
      await tester.pump();
      // 호시노 2단계를 1순위로(같은 칸 허용, 칸 끝에 붙고 1단계 뒤로 정렬).
      await drag('hoshino-stage-2', lanes[0]);
      expect(editor.message, isNull);
      final first = _lanes(flow)[0];
      expect(first, contains('hoshino-stage-2'));
      expect(
        first.indexOf('hoshino-stage-1'),
        lessThan(first.indexOf('hoshino-stage-2')),
      );
      // 같은 칸에 다시 놓아도 칸 안 순서는 그대로다.
      await drag('hoshino-stage-2', lanes[0]);
      expect(_lanes(flow)[0], first);
      // 호시노 1단계를 3순위로: 뒤 단계(2단계)보다 뒤 칸이라 거부.
      await drag('hoshino-stage-1', lanes[2]);
      expect(editor.message, contains('뒤 단계'));
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('plan-flow-order-message')))
            .data,
        contains('뒤 단계'),
      );
      expect(_lanes(flow)[0], first);
      await _settle(tester);
    });
  });

  // FE4-f2의 "칩 · '칸 추가' 타일 위를 지나지 않는다"는 PL2 P23 · P26 통로 배선이 맡는다(옛 경로 함수는 지웠다).
  group('선 경로(PL2 통로 배선)', () {
    const slope = 0.17632698070846498;
    List<Offset> samples(Path path) => [
      for (final metric in path.computeMetrics())
        for (var distance = 0.0; distance <= metric.length; distance += 2)
          metric.getTangentForOffset(distance)!.position,
    ];
    Path shape(Rect rect) {
      final cut = rect.height * slope;
      return Path()
        ..moveTo(rect.left + cut, rect.top)
        ..lineTo(rect.right, rect.top)
        ..lineTo(rect.right - cut, rect.bottom)
        ..lineTo(rect.left, rect.bottom)
        ..close();
    }

    double lineX(double y) => 190.2 - y * slope;
    Rect chip(int column, double top) => Rect.fromLTWH(
      lineX(top) + 142.3 + planFlowOrderChipPitch * column,
      top,
      planFlowOrderChipSize.width,
      planFlowOrderChipSize.height,
    );
    PlanFlowRouteSpec spec(
      Map<String, Rect> nodes,
      List<PlanFlowRouteEdge> edges, {
      Rect? add,
    }) => PlanFlowRouteSpec(
      nodes: nodes,
      edges: edges,
      slope: slope,
      lineX: lineX,
      exitDx: (203.8 - 44 * slope) / 2,
      entryDx: (203.8 + 44 * slope) / 2,
      corridorAt: (above, below) {
        if (below == null) {
          return PlanFlowCorridor(top: above! + 2, bottom: above + 10);
        }
        if (above == null) {
          return PlanFlowCorridor(top: below - 8, bottom: below - 2);
        }
        if (add != null && add.top > above && add.bottom < below) {
          return PlanFlowCorridor(
            top: above + 2,
            bottom: add.top - 2,
            blockRight: add.right - lineX(add.top),
            lowerTop: add.bottom + 2,
            lowerBottom: below - 2,
          );
        }
        return PlanFlowCorridor(top: above + 2, bottom: below - 2);
      },
      channels: [
        for (var column = 0; column < 4; column++)
          PlanFlowChannel(
            142.3 + 203.8 + 8.855 + planFlowOrderChipPitch * column,
            17.7,
          ),
      ],
      portGap: 6,
      trackGap: 4,
      channelGap: 4,
    );

    test('사이 줄 칩을 지나야 하면 칩 사이 사선 틈으로 내려가고, 줄 사이 통로에서만 옆으로 간다', () {
      final from = chip(0, 26);
      final blocker = chip(0, 80);
      final beside = chip(1, 80);
      final to = chip(0, 134);
      final routes = planFlowRouteEdges(
        spec(
          {'a': from, 'b': blocker, 'c': beside, 'd': to},
          const [PlanFlowRouteEdge('a', 'd')],
        ),
      );
      final arrow = planFlowOrderRouteArrow(routes.single)!;
      for (final point in samples(arrow.path())) {
        for (final rect in [blocker, beside]) {
          expect(shape(rect.deflate(1)).contains(point), isFalse);
        }
      }
      // 칩 줄 높이 안에서는 세로 구간뿐이고, 그 기울기는 카드 사선(세로 1당 왼쪽 tan10)이다.
      final points = [arrow.from, ...arrow.via, arrow.to];
      for (var index = 1; index < points.length; index++) {
        final a = points[index - 1];
        final b = points[index];
        if ((a.dy - b.dy).abs() < 0.01) {
          expect(a.dy < blocker.top || a.dy > blocker.bottom, isTrue);
        } else {
          expect((b.dx - a.dx) / (b.dy - a.dy), closeTo(-slope, 1e-6));
        }
      }
    });

    test('같은 줄 사이에 칩이 있으면 줄 아래 통로로 돌아 그 칩 아래로 들어간다', () {
      final from = chip(0, 26);
      final middle = chip(1, 26);
      final to = chip(2, 26);
      final routes = planFlowRouteEdges(
        spec(
          {'a': from, 'm': middle, 'b': to},
          const [PlanFlowRouteEdge('a', 'b')],
        ),
      );
      final arrow = planFlowOrderRouteArrow(routes.single)!;
      for (final point in samples(arrow.path())) {
        expect(shape(middle.deflate(1)).contains(point), isFalse);
        expect(point.dy, greaterThanOrEqualTo(from.bottom - 0.01));
      }
      expect(arrow.endDirection.dy, lessThan(0));
      // 옆 칩은 사이 틈을 곧게 잇는다.
      final side = planFlowOrderRouteArrow(
        planFlowRouteEdges(
          spec({'a': from, 'b': middle}, const [PlanFlowRouteEdge('a', 'b')]),
        ).single,
      )!;
      expect(side.via, isEmpty);
      expect(side.from.dy, closeTo(from.center.dy, 0.01));
      expect(side.to.dy, closeTo(from.center.dy, 0.01));
    });

    test('칸 → 나중에 칸 선은 "칸 추가" 타일을 지나지 않는다', () {
      final from = chip(0, 26);
      final add = Rect.fromLTWH(lineX(84) - 44 * slope, 84, 300, 44);
      final to = chip(0, 156);
      final routes = planFlowRouteEdges(
        spec(
          {'a': from, 'b': to},
          const [PlanFlowRouteEdge('a', 'b')],
          add: add,
        ),
      );
      final arrow = planFlowOrderRouteArrow(routes.single)!;
      for (final point in samples(arrow.path())) {
        expect(shape(add.deflate(1)).contains(point), isFalse);
      }
      expect(arrow.to.dy, closeTo(to.top - 6, 0.01));
    });
  });
}
