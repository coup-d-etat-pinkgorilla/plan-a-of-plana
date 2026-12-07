// PL2(사용자 피드백 2026-11-02 계획 P17 · P28~P32).
//
// - P17: 3단계 레일 부족 재화 팝업(`plan-flow-summary-shortage`)은 화면 안 최대 높이 + 패널 안 스크롤.
// - P28: 시나리오 미리보기 첫 병목 KPI · 학생 행 · 분야 행은 우측 트림 사다리꼴.
// - P29: 두 시나리오 비교(활성 계획 + 하나)도 3 · 4개와 같은 4열 비교 화면(2열), 열 자리 규칙이 같다.
// - P30: 프리셋 관리 단계 카드도 장비 머리 "더 보기"가 있고, 펼친 칸 줄은 사선을 따른다(PL1 공용 부품).
// - P31: 목표 정하기 지금 상태 카드 · 단계 카드 1.1배, 1280×720 넘침 0.
// - P32: 비교 활성 계획 열 '목록' 글자가 트리거 사선 외곽 안에 다 들어간다.
// - 1280×720 · 1920×1080 두 시나리오 비교 넘침 0.
// 계산 디바운스는 가짜 시간 pump이고, 끝에서 화면을 내리고 남은 Timer를 흘린다.
import 'dart:math' as math;

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scenario_service.dart'
    show PlanningScenarioComparisonResult;
import 'package:ba_planner_v7/ui/kit/anchored_flyout.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/shortage_flyout.dart';
import 'package:ba_planner_v7/ui/kit/skew_box.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/plan_scenario_compare.dart'
    show planCompareActiveId;
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart'
    show PlanFlowGoalBody;
import 'package:ba_planner_v7/ui/widgets/plan_flow_rail.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_student_one.dart'
    show planFlowOneModeDuration;
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_compare.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _profileId = '000000000000000000000001';
const _slope = 0.17632698070846498;

Map<String, int?> _targets({int level = 80, int bond = 20}) => {
  for (final key in planningDocumentTargetKeys) key: 0,
  'level': level,
  'bond_rank': bond,
  'student_star': 3,
  'ex_skill': 5,
  'skill1': 7,
  'skill2': 7,
  'skill3': 7,
  'equip1_tier': 9,
  'equip2_tier': 9,
  'equip3_tier': 9,
};

PlanningDocument _doc(String id, List<String> students) => PlanningDocument(
  id: id,
  name: id,
  kind: PlanningDocumentKind.scenario,
  phases: [
    PlanningDocumentPhase(
      id: '$id-p1',
      name: '페이즈 1',
      stages: [
        for (final student in students)
          PlanningDocumentStage(
            id: '$id-$student',
            studentId: student,
            name: '1단계',
            targets: _targets(),
          ),
      ],
    ),
  ],
);

/// 시나리오를 만든다(이름 → id).
Future<Map<String, String>> _seed(
  MockAppService service,
  Map<String, List<String>> scenarios,
) async {
  final state = await service.loadRepositoryState(_profileId);
  final ids = <String, String>{};
  for (final (index, entry) in scenarios.entries.indexed) {
    final list = await service.listScenarios(_profileId);
    final created = await service.createScenario(
      profileId: _profileId,
      expectedRevision: list.revision,
      idempotencyKey: 'pl2-test-$index',
      name: entry.key,
      description: '',
      baseProfileRevision: state.revision,
      document: _doc('pl2-$index', entry.value),
    );
    ids[entry.key] = created.scenarioId;
  }
  return ids;
}

/// 계획 화면을 [size] 창에 열고 시나리오 목록을 연다.
Future<void> _openList(
  WidgetTester tester,
  MockAppService service, {
  Size size = const Size(2560, 1392),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: PlanningPage(service: service, loadRepositoryPlan: true),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('plan-scenario-list-launch')));
  await tester.pumpAndSettle();
}

/// 목록 비교 슬롯에 [ids]를 담고 "나란히 비교"를 누른다.
Future<void> _compare(WidgetTester tester, Iterable<String> ids) async {
  for (final id in ids) {
    await tester.tap(find.byKey(ValueKey('plan-scenario-compare-$id')));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const ValueKey('plan-scenario-compare-run')));
  await tester.pumpAndSettle();
}

/// 비교 결과에 두 열 모두 부족한 재화 하나를 넣는다(P32 '목록' 트리거가 보이게).
class _CompareShortService extends MockAppService {
  @override
  Future<PlanningScenarioComparisonResult> compareScenarios({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
    required PlanningDocument documentA,
    required PlanningDocument documentB,
  }) async {
    final base = await super.compareScenarios(
      currentStudents: currentStudents,
      inventory: inventory,
      documentA: documentA,
      documentB: documentB,
    );
    return PlanningScenarioComparisonResult(
      projectionA: base.projectionA,
      projectionB: base.projectionB,
      comparison: {
        ...base.comparison,
        'resources': [
          {
            'resource_key': 'Item_Icon_Material_Nebra_3',
            'item_id': 'Item_Icon_Material_Nebra_3',
            'display_name': '오파츠 · 네브라 디스크 (최상급)',
            'category': 'oopart',
            'required_a': 40,
            'required_b': 30,
            'shortage_a': 20,
            'shortage_b': 10,
          },
        ],
      },
    );
  }
}

/// 부족 재화 [count]종을 돌려주는 계산.
class _ShortService extends MockAppService {
  _ShortService(this.count);

  final int count;

  @override
  Future<Map<String, dynamic>> calculatePlanningDocument({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
    required Map<String, dynamic> document,
  }) async {
    final stageIds = [
      for (final phase in document['phases'] as List)
        for (final stage in (phase as Map)['stages'] as List)
          (stage as Map)['stage_id'] as String,
    ];
    return {
      'document_id': document['document_id'],
      'kind': document['kind'],
      'stage_results': const <Object>[],
      'phase_results': const <Object>[],
      'overall': {
        'cost': {'credits': 1000},
        'resources': [
          for (var index = 0; index < count; index++)
            {
              'resource_key': 'pl2-short-$index',
              'item_id': 'Item_Icon_Material_Nebra_${index % 4}',
              'display_name': '부족 재화 $index',
              'category': 'oopart',
              'required': 100 + index,
              'owned': 10,
              'shortage': 90 + index,
              'affected_stage_ids': stageIds,
            },
        ],
      },
      'bottlenecks': const <Object>[],
      'warnings': const <Object>[],
    };
  }
}

void main() {
  testWidgets('P17: 부족 재화 팝업은 화면 높이 안이고 넘치면 패널 안에서 스크롤한다', (tester) async {
    final service = _ShortService(40);
    addTearDown(service.dispose);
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
      initialDraft: PlanFlowDraft(
        students: [
          PlanningStudentSeed(
            handoffId: 'seed-aru',
            studentId: 'aru',
            metadata: {},
            currentValues: {},
          ),
        ],
        stagesByStudent: {
          'aru': [
            PlanFlowStageDraft(
              id: 'aru-stage-1',
              name: '1단계',
              targets: {'level': 80},
            ),
          ],
        },
        phases: [
          PlanFlowPhase(id: 'p1', name: '1순위', stageIds: const ['aru-stage-1']),
        ],
      ),
      initialStep: PlanFlowStep.order,
    );
    addTearDown(flow.dispose);
    const window = Size(1280, 720);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: BAPlannerTheme.dark(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: flow,
            builder: (context, _) => PlanFlowRail(
              flow: flow,
              onSelectStep: flow.goTo,
              onNext: flow.goNext,
              onPrevious: flow.goPrevious,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(planFlowCalculationDebounce);
    await tester.pump();
    final flyout = tester.widget<ShortageBreakdownFlyout>(
      find.byKey(const ValueKey('plan-flow-shortage-flyout')),
    );
    expect(flyout.items, hasLength(40));
    expect(flyout.maxHeightMargin, 16);

    await tester.tap(find.byKey(const ValueKey('plan-flow-summary-shortage')));
    await tester.pump();
    await tester.pump();
    final scroll = find.byKey(
      const ValueKey('plan-flow-shortage-flyout-scroll'),
    );
    expect(scroll, findsOneWidget);
    final panel = tester.getRect(
      find.ancestor(of: scroll, matching: find.byType(ConstrainedBox)).first,
    );
    expect(panel.height, lessThanOrEqualTo(window.height - 32 + 0.5));
    expect(panel.top, greaterThanOrEqualTo(-0.5));
    expect(panel.bottom, lessThanOrEqualTo(window.height + 0.5));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)),
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(0));
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    // 맨 아래 행까지 패널 안에서 보인다.
    final last = tester.getRect(find.text('부족 재화 0').last);
    expect(last.bottom, lessThanOrEqualTo(panel.bottom));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(planFlowCalculationDebounce);
  });

  test('P28: 우측 트림 SkewBox는 오른쪽 변이 수직이고 위 · 왼쪽 변은 그대로다', () {
    const size = Size(200, 60);
    final half = 60 * _slope / 2;
    final trim = skewBoxPath(size, radius: 0, trimRight: true);
    final plain = skewBoxPath(size, radius: 0);
    // 아래 오른쪽(수직 변 아래)은 트림만 채운다.
    final corner = Offset(size.width + half - 1, size.height - 1);
    expect(trim.contains(corner), isTrue);
    expect(plain.contains(corner), isFalse);
    // 위 오른쪽 · 왼쪽 사선은 같다.
    expect(trim.contains(Offset(size.width + half - 1, 1)), isTrue);
    expect(trim.contains(Offset(half - 2, 1)), isFalse);
    expect(plain.contains(Offset(half - 2, 1)), isFalse);
  });

  testWidgets('P28: 미리보기 첫 병목 KPI · 학생 행 · 분야 행은 우측 트림', (tester) async {
    final service = MockAppService();
    addTearDown(service.dispose);
    final ids = await _seed(service, {
      '미리보기': ['aru', 'ayane'],
    });
    await _openList(tester, service);
    await tester.tap(find.byKey(ValueKey('plan-scenario-row-${ids['미리보기']}')));
    await tester.pumpAndSettle();
    SkewBox kpi(String key) => tester.widget<SkewBox>(
      find.descendant(
        of: find.byKey(ValueKey('plan-scenario-preview-kpi-$key')),
        matching: find.byType(SkewBox),
      ),
    );
    expect(kpi('bottleneck').trimRight, isTrue);
    expect(kpi('credits').trimRight, isFalse);
    final rows = find.byWidgetPredicate((widget) {
      final key = widget.key;
      if (key is! ValueKey<String>) return false;
      final value = key.value;
      return (value.startsWith('plan-scenario-preview-student-') ||
              value.startsWith('plan-scenario-preview-field-')) &&
          !value.endsWith('-targets') &&
          !value.endsWith('-delta') &&
          !value.endsWith('-amount');
    });
    expect(rows, findsAtLeastNWidgets(3));
    for (final row in rows.evaluate()) {
      final diagonal = tester.widget<DiagonalRow>(
        find
            .descendant(
              of: find.byWidget(row.widget),
              matching: find.byType(DiagonalRow),
            )
            .first,
      );
      expect(
        diagonal.variant,
        DiagonalRowVariant.trimRight,
        reason: '${row.widget.key}',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('P29: 두 개 비교도 4열 비교 화면 2열이고 열 자리는 세 개 비교와 같다 · P32 목록 글자', (
    tester,
  ) async {
    final service = _CompareShortService();
    addTearDown(service.dispose);
    final ids = await _seed(service, {
      '하나': ['aru'],
      '둘': ['ayane'],
    });
    await _openList(tester, service);
    await _compare(tester, [ids['하나']!]);
    expect(find.byType(PlanScenarioCompareView), findsOneWidget);
    expect(find.text('나란히 비교 · 2개'), findsOneWidget);
    Rect column(String id) =>
        tester.getRect(find.byKey(ValueKey('plan-compare-column-$id')));
    final twoA = column(planCompareActiveId);
    final twoB = column(ids['하나']!);
    expect(
      find.byKey(ValueKey('plan-compare-column-${ids['둘']}')),
      findsNothing,
    );

    // P32: '목록' 글자(있으면)는 트리거 사선 외곽 안에 다 들어간다.
    final shortages = find.byKey(
      const ValueKey('plan-compare-shortages-active-plan'),
    );
    expect(shortages, findsOneWidget);
    for (final trigger in shortages.evaluate()) {
      final box = tester.getRect(find.byWidget(trigger.widget));
      final path = flyoutParallelogramPath(box.size).shift(box.topLeft);
      final text = tester.getRect(
        find.descendant(
          of: find.byWidget(trigger.widget),
          matching: find.text('목록'),
        ),
      );
      // 글자 줄 상자는 트리거 높이 전체라, 글자 획이 있는 띠(줄 높이 30 ~ 70%)의 왼쪽 · 오른쪽 끝을 본다. 여백이 없던
      // 때는 오른쪽 끝('록')이 사선 외곽 밖이었다.
      for (final fraction in const [0.3, 0.7]) {
        final y = text.top + text.height * fraction;
        for (final point in [
          Offset(text.left + 0.5, y),
          Offset(text.right - 0.5, y),
        ]) {
          expect(path.contains(point), isTrue, reason: '$point $box');
        }
      }
    }

    await tester.tap(find.byKey(const ValueKey('plan-compare-back-to-list')));
    await tester.pumpAndSettle();
    await _compare(tester, [ids['둘']!]);
    expect(find.text('나란히 비교 · 3개'), findsOneWidget);
    expect(column(planCompareActiveId), twoA);
    expect(column(ids['하나']!), twoB);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('$size: 두 개 비교(2열) 넘침 0', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final ids = await _seed(service, {
        '하나': ['aru', 'ayane'],
      });
      await _openList(tester, service, size: size);
      await _compare(tester, [ids['하나']!]);
      expect(find.byType(PlanScenarioCompareView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('P30: 프리셋 관리 단계 카드에도 장비 "더 보기", 펼친 칸 줄은 사선을 따른다', (tester) async {
    final service = MockAppService();
    addTearDown(service.dispose);
    await _openList(tester, service);
    await tester.tap(find.byKey(const ValueKey('plan-scenario-menu-presets')));
    await tester.pumpAndSettle();
    const prefix = 'plan-preset-manager-stage-preset-stage-1';
    expect(
      find.byKey(const ValueKey('$prefix-equipment-more')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('$prefix-more')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('$prefix-equipment-more')));
    await tester.pumpAndSettle();
    final first = tester.getRect(
      find.byKey(const ValueKey('$prefix-more-row-0')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('$prefix-more-row-1')),
    );
    expect(
      second.left - first.left,
      closeTo(-(second.top - first.top) * _slope, 0.1),
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(2560, 1392), Size(1280, 720)]) {
    testWidgets('$size: P31 지금 상태 카드 · 단계 카드 1.1배, 넘침 0', (tester) async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: BAPlannerTheme.dark(),
          home: Scaffold(body: PlanningPage(service: service)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plan-scenario-create-launch')),
      );
      await tester.pumpAndSettle();
      final grid = tester.widget<StudentDiagonalGrid>(
        find.byKey(const ValueKey('plan-flow-student-grid')),
      );
      final flow = tester
          .widget<PlanFlowWorkspace>(find.byType(PlanFlowWorkspace))
          .flow;
      flow.addStudents([
        for (final student in grid.students.take(3)) student.studentId,
      ]);
      await tester.pump(planFlowOneModeDuration);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plan-flow-next')));
      await tester.pump();
      await tester.pump(planFlowCalculationDebounce);
      await tester.pumpAndSettle();
      expect(flow.step, PlanFlowStep.goals);
      // 옛 배율 = 캔버스 시안 비율(가로 · 세로 중 작은 쪽), 새 배율 = 그 1.1배.
      final canvas = tester.getSize(find.byType(PlanFlowGoalBody));
      final unit = math.min(canvas.width / 2560, canvas.height / 1208);
      // 화면 크기(FittedBox 배율 포함).
      final current = tester
          .getRect(find.byKey(const ValueKey('plan-flow-goal-current-card')))
          .size;
      expect(current.width, closeTo(398.5 * 1.1 * unit, 1));
      expect(current.height, closeTo(716 * 1.1 * unit, 1));
      final stage = find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('plan-flow-goal-card-');
      });
      expect(stage, findsWidgets);
      final card = tester.getRect(stage.first).size;
      expect(card.width, closeTo(473.3 * 1.1 * unit, 1));
      expect(card.height, closeTo(716 * 1.1 * unit, 1));
      // 카드 열 아래 '현재 → 최종' 제목은 카드 아래로 내려갔다(겹침 0).
      final cards = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-current-card')),
      );
      final title = tester.getRect(
        find.byKey(const ValueKey('plan-flow-goal-final-title')),
      );
      expect(title.top, greaterThanOrEqualTo(cards.bottom));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(planFlowCalculationDebounce);
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
