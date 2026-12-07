// FU3 시험(Lane B, 근거: `frontend-redesign-status-lane-b.md` FU2 종료 기록 발견 1 · 5, SL2 종료 기록 발견 2).
//
// - 비교 → '열기'로 연 시나리오 보기 S2: 1280×720 · 1600×900 · 2560×1392에서 넘침 0. 1280에서는 페이즈 제목 줄의 다른 단계
//   칩이 줄인 글자('다른 단계 n', 원래 글자는 툴팁)가 되고, 단계 행 증감 칩이 둘째 줄(목표 요약 앞)로 내려간다(줄인 글자면
//   원래 글자는 툴팁).
// - 1600 · 2560은 전과 같다(증감 칩 자리 = 고치기 전 측정 `debug/frontend_fu3/logs/measure-before-*.txt`, 줄인 줄 없음).
// - 단계 행 첫 줄을 줄이면 말줄임된 이름 · 단계 이름에 전체 글자 툴팁이 있다(활성 계획 1280 design-review).
// 기본 Mock · design-review Mock. 시나리오 셋(활성 계획과 같음 · 낮은 목표 · 목표 다름 + 이 시나리오에만)을 저장해 4열 비교를
// 연다. golden 비교는 하지 않는다(CF gate).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_compare.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_detail.dart'
    show PlanDetailMetrics, planDetailPhaseArrowHeight;
import 'package:ba_planner_v7/ui/widgets/plan_scenario_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _defaultProfileId = '000000000000000000000001';

const _small = Size(1280, 720);
const _middle = Size(1600, 900);
const _base = Size(2560, 1392);

/// 두 Mock(기본 · design-review).
const _scenarios = ['default', mockDesignReviewScenarioName];

/// 단계 증감 칩 원래 글자(목표 다름 n 포함).
bool _isDeltaLabel(String label) =>
    const {'활성 계획과 같음', '활성보다 낮은 목표', '이 시나리오에만'}.contains(label) ||
    RegExp(r'^목표 다름 \d+$').hasMatch(label);

MockAppService _service(String scenario) => scenario == 'default'
    ? MockAppService(fullStudentCatalog: true)
    : createMockAppService(scenario: scenario);

String _profileOf(String scenario) =>
    scenario == 'default' ? _defaultProfileId : designReviewProfileId;

/// 넘침 예외를 모은다(다른 오류는 그대로 실패). 시험 끝에 비어 있어야 한다.
List<String> _collectOverflows() {
  final overflows = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.toString().contains('A RenderFlex overflowed')) {
      final where = RegExp(
        r'plan_scenario_\w+\.dart:\d+',
      ).allMatches(details.toString()).map((match) => match.group(0)).toSet();
      overflows.add('${details.exceptionAsString().split('\n').first} $where');
      return;
    }
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
  return overflows;
}

/// 활성 계획 문서를 [map]으로 바꾼 시나리오 문서.
PlanningDocument _copy(
  PlanningDocument active,
  String id,
  List<PlanningDocumentStage> Function(PlanningDocumentStage stage) map,
) => PlanningDocument(
  id: id,
  name: id,
  kind: PlanningDocumentKind.scenario,
  version: active.version,
  goalMetadata: active.goalMetadata,
  phases: [
    for (final phase in active.phases)
      PlanningDocumentPhase(
        id: phase.id,
        name: phase.name,
        stages: [for (final stage in phase.stages) ...map(stage)],
      ),
  ],
);

PlanningDocumentStage _stage(
  PlanningDocumentStage stage,
  Map<String, int?> targets, {
  String? id,
  String? name,
}) => PlanningDocumentStage(
  id: id ?? stage.id,
  studentId: stage.studentId,
  name: name ?? stage.name,
  targets: targets,
);

/// 학생 [students]의 '목표' 단계 하나씩(활성 계획이 빈 기본 Mock — SL2 시험과 같은 문서).
PlanningDocument _plain(String id, List<String> students) {
  final targets = {
    for (final key in planningDocumentTargetKeys)
      key: key == 'bond_rank' ? 1 : 0,
    'level': 2,
    'student_star': 1,
    'ex_skill': 1,
    'skill1': 1,
  };
  return PlanningDocument(
    id: id,
    name: id,
    kind: PlanningDocumentKind.scenario,
    phases: [
      PlanningDocumentPhase(
        id: '$id-phase',
        name: '페이즈 1',
        stages: [
          for (final student in students)
            PlanningDocumentStage(
              id: '$id-$student',
              studentId: student,
              name: '목표',
              targets: targets,
            ),
        ],
      ),
    ],
  );
}

/// 시나리오 셋을 저장하고 id를 돌려준다. 활성 계획에 단계가 있으면 그 문서에서 같음 · 낮은 목표(레벨 −1) · 목표 다름
/// (첫 목표 +1) + 단계마다 이 시나리오에만 단계 하나, 없으면 SL2 문서 셋.
Future<List<String>> _seed(MockAppService service, String profileId) async {
  final state = await service.loadRepositoryState(profileId);
  final active = (await service.loadRepositoryPlan(profileId)).document;
  final documents = active.stages.isEmpty
      ? [
          _plain('fu3-0', ['aru']),
          _plain('fu3-1', ['ayane', 'aru']),
          _plain('fu3-2', ['aru', 'ayane']),
        ]
      : [
          _copy(active, 'fu3-same', (stage) => [stage]),
          _copy(active, 'fu3-lower', (stage) {
            final targets = Map<String, int?>.of(stage.nullableTargets);
            final level = targets['level'];
            if (level != null && level >= 2) targets['level'] = level - 1;
            return [_stage(stage, targets)];
          }),
          _copy(active, 'fu3-differs', (stage) {
            final targets = Map<String, int?>.of(stage.nullableTargets);
            for (final MapEntry(:key, :value) in targets.entries.toList()) {
              final maximum = planningDocumentTargetMaximums[key];
              if (value != null && maximum != null && value < maximum) {
                targets[key] = value + 1;
                break;
              }
            }
            return [
              _stage(stage, targets),
              _stage(
                stage,
                stage.nullableTargets,
                id: '${stage.id}-fu3',
                name: '${stage.name} 추가',
              ),
            ];
          }),
        ];
  final ids = <String>[];
  for (final (index, document) in documents.indexed) {
    final list = await service.listScenarios(profileId);
    final created = await service.createScenario(
      profileId: profileId,
      expectedRevision: list.revision,
      idempotencyKey: 'fu3-test-$index',
      name: '시나리오 $index',
      description: '설명 $index',
      baseProfileRevision: state.revision,
      document: document,
    );
    ids.add(created.scenarioId);
  }
  return ids;
}

/// 앱 셸을 [size]로 띄워 계획 탭(활성 계획 홈)을 연다.
Future<void> _openPlan(
  WidgetTester tester,
  MockAppService service,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('top-tab-plan')));
  await tester.pumpAndSettle();
}

/// 시나리오 [ids]를 모두 담아 4열 비교를 열고 [target]의 '열기'로 시나리오 보기를 연다.
Future<void> _openFromCompare(
  WidgetTester tester,
  List<String> ids,
  String target,
) async {
  await tester.tap(find.byKey(const ValueKey('plan-scenario-list-launch')));
  await tester.pumpAndSettle();
  for (final id in ids) {
    // 1280×720 목록 S1 안내 글이 셋째 행 체크 왼쪽을 덮는다(SL2 발견 1) — 체크 오른쪽 끝을 누른다.
    final check = tester.getRect(
      find.byKey(ValueKey('plan-scenario-compare-$id')),
    );
    await tester.tapAt(Offset(check.right - 3, check.center.dy));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const ValueKey('plan-scenario-compare-run')));
  await tester.pumpAndSettle();
  expect(find.byType(PlanScenarioCompareView), findsOneWidget);
  await tester.tap(find.byKey(ValueKey('plan-compare-open-$target')));
  await tester.pumpAndSettle();
  final list = tester.widget<PlanScenarioListSection>(
    find.byType(PlanScenarioListSection),
  );
  expect(list.viewingScenarioId, target);
}

/// 키가 [test]를 만족하는 위젯.
Finder _keyed(bool Function(String key) test) => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      test((widget.key! as ValueKey<String>).value),
);

/// [line] 안 글자 · 칩이 줄 안이다.
void _expectInside(WidgetTester tester, Finder line) {
  for (final element in line.evaluate()) {
    final rect = tester.getRect(find.byWidget(element.widget));
    for (final type in const [Text, BaChip]) {
      final children = find.descendant(
        of: find.byWidget(element.widget),
        matching: find.byType(type),
      );
      for (final child in children.evaluate()) {
        final inner = tester.getRect(find.byWidget(child.widget));
        expect(inner.left, greaterThanOrEqualTo(rect.left - 0.5));
        expect(inner.right, lessThanOrEqualTo(rect.right + 0.5));
      }
    }
  }
}

/// 칩이 줄인 글자면 조상 툴팁이 원래 글자다.
String _fullLabel(WidgetTester tester, Element chip) {
  final label = (chip.widget as BaChip).label;
  final tooltip = find.ancestor(
    of: find.byWidget(chip.widget),
    matching: find.byType(Tooltip),
  );
  if (tooltip.evaluate().isEmpty) return label;
  return tester.widget<Tooltip>(tooltip.first).message!;
}

/// 고치기 전 design-review 증감 칩 자리(앞 두 개, 위젯 트리 차례). `logs/measure-before-1600.txt` · `-2560.txt`.
/// PL1 P2: 페이즈 사이 틈이 화살표 자리로 커져(12 → [planDetailPhaseArrowHeight]) 둘째 페이즈 행은 그만큼 아래, translate
/// 사선만큼 왼쪽이다(뷰포트 행 오프셋 = 남은 높이 / tan80).
final _pl1NextPhase = Offset(
  -diagonalCutDepth(planDetailPhaseArrowHeight - PlanDetailMetrics.phaseGap),
  planDetailPhaseArrowHeight - PlanDetailMetrics.phaseGap,
);

final _beforeDeltaRects = <(Size, int), List<Rect>>{
  // R-105 B-1(사용자 승인 12-04): 1600×900은 머리 띠가 창 크기 배율로 줄어 섹션 자리가 바뀌었다 — 그 배치에서 다시 잰 값
  // (둘째 페이즈 행은 PL1 자리 옮김을 포함한 값).
  (_middle, 0): const [
    Rect.fromLTRB(453.88, 337.13, 584.13, 361.13),
    Rect.fromLTRB(426.38, 493.13, 556.63, 517.13),
  ],
  (_middle, 1): const [
    Rect.fromLTRB(441.63, 337.13, 584.13, 361.13),
    Rect.fromLTRB(414.13, 493.13, 556.63, 517.13),
  ],
  (_middle, 2): const [
    Rect.fromLTRB(453.88, 337.13, 584.13, 361.13),
    Rect.fromLTRB(452.38, 415.13, 570.38, 439.13),
  ],
  (_base, 0): [
    const Rect.fromLTRB(864.8, 370.2, 995.1, 394.2),
    const Rect.fromLTRB(839.8, 512.2, 970.0, 536.2).shift(_pl1NextPhase),
  ],
  (_base, 1): [
    const Rect.fromLTRB(852.6, 370.2, 995.1, 394.2),
    const Rect.fromLTRB(827.5, 512.2, 970.0, 536.2).shift(_pl1NextPhase),
  ],
  (_base, 2): const [
    Rect.fromLTRB(864.8, 370.2, 995.1, 394.2),
    Rect.fromLTRB(863.3, 448.2, 981.3, 472.2),
  ],
};

void main() {
  group('FU3 시나리오 보기 S2(비교 → 열기)', () {
    for (final scenario in _scenarios) {
      for (final size in const [_small, _middle, _base]) {
        for (final target in const [0, 1, 2]) {
          final label =
              '$scenario ${size.width.toInt()}×${size.height.toInt()} '
              '열기 $target';
          testWidgets('$label: 넘침 0, 칩 · 글자가 줄 안', (tester) async {
            final overflows = _collectOverflows();
            final service = _service(scenario);
            addTearDown(service.dispose);
            final ids = await _seed(service, _profileOf(scenario));
            await _openPlan(tester, service, size);
            await _openFromCompare(tester, ids, ids[target]);
            expect(overflows, isEmpty, reason: overflows.join('\n'));

            const prefix = 'plan-scenario-detail';
            final deltas = _keyed(
              (key) =>
                  key.startsWith('$prefix-stage-') && key.endsWith('-delta'),
            );
            final lines = _keyed((key) => key.endsWith('-delta-line'));
            final phaseNarrow = find.byKey(
              const ValueKey('$prefix-phase-title-narrow'),
            );
            final different = find.byKey(
              const ValueKey('$prefix-phase-different'),
            );
            expect(deltas, findsWidgets);
            expect(different, findsOneWidget);
            // 줄인 칩도 원래 글자를 툴팁으로 갖는다.
            for (final chip in deltas.evaluate()) {
              final full = _fullLabel(tester, chip);
              expect(_isDeltaLabel(full), isTrue, reason: full);
            }
            final differentLabel = _fullLabel(
              tester,
              different.evaluate().single,
            );
            expect(differentLabel, startsWith('활성 계획과 '));

            if (size == _small) {
              // 증감 칩은 모두 둘째 줄이다.
              expect(lines.evaluate().length, deltas.evaluate().length);
              for (final chip in deltas.evaluate()) {
                expect(
                  find.ancestor(
                    of: find.byWidget(chip.widget),
                    matching: lines,
                  ),
                  findsOneWidget,
                );
              }
              _expectInside(tester, lines);
              if (differentLabel != '활성 계획과 같은 단계') {
                // 다른 단계 칩은 줄인 글자, 원래 글자는 툴팁.
                expect(phaseNarrow, findsOneWidget);
                expect(
                  tester.widget<BaChip>(different).label,
                  differentLabel.replaceFirst('활성 계획과 ', ''),
                );
                expect(find.byTooltip(differentLabel), findsOneWidget);
                _expectInside(tester, phaseNarrow);
              }
            } else {
              // 1600 · 2560: 전과 같은 줄(줄인 줄 · 둘째 줄 칩 없음, 원래 글자).
              expect(lines, findsNothing);
              expect(phaseNarrow, findsNothing);
              expect(
                find.byKey(const ValueKey('$prefix-phase-title')),
                findsOneWidget,
              );
              expect(tester.widget<BaChip>(different).label, differentLabel);
              for (final chip in deltas.evaluate()) {
                final label = (chip.widget as BaChip).label;
                expect(_isDeltaLabel(label), isTrue, reason: label);
              }
              final before = _beforeDeltaRects[(size, target)];
              if (scenario != 'default' && before != null) {
                final chips = deltas.evaluate().toList();
                for (final (index, rect) in before.indexed) {
                  final actual = tester.getRect(
                    find.byWidget(chips[index].widget),
                  );
                  expect(actual.left, closeTo(rect.left, 0.1));
                  expect(actual.top, closeTo(rect.top, 0.1));
                  expect(actual.right, closeTo(rect.right, 0.1));
                  expect(actual.bottom, closeTo(rect.bottom, 0.1));
                }
              }
            }
            if (size == _base) {
              expect(
                _keyed((key) => key.endsWith('-title-narrow')),
                findsNothing,
              );
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });

  group('FU3 줄인 단계 줄 툴팁(FU2 발견 5)', () {
    testWidgets('design-review 1280×720 활성 계획: 말줄임된 이름 · 단계 이름은 전체 글자 툴팁이 있다', (
      tester,
    ) async {
      final overflows = _collectOverflows();
      final service = _service(mockDesignReviewScenarioName);
      addTearDown(service.dispose);
      await _openPlan(tester, service, _small);
      expect(overflows, isEmpty, reason: overflows.join('\n'));
      final narrow = _keyed((key) => key.endsWith('-title-narrow'));
      expect(narrow, findsWidgets);
      var cut = 0;
      for (final line in narrow.evaluate()) {
        final texts = find.descendant(
          of: find.byWidget(line.widget),
          matching: find.byType(Text),
        );
        for (final element in texts.evaluate()) {
          final text = element.widget as Text;
          final chip = find.ancestor(
            of: find.byWidget(text),
            matching: find.byType(BaChip),
          );
          if (chip.evaluate().isNotEmpty) continue;
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byWidget(text),
              matching: find.byType(RichText),
            ),
          );
          final tooltip = find.ancestor(
            of: find.byWidget(text),
            matching: find.descendant(
              of: find.byWidget(line.widget),
              matching: find.byType(Tooltip),
            ),
          );
          if (paragraph.didExceedMaxLines) {
            cut++;
            expect(tooltip, findsOneWidget, reason: text.data);
            expect(
              tester.widget<Tooltip>(tooltip).message,
              contains(text.data!),
            );
          } else if (tooltip.evaluate().isNotEmpty) {
            // 다 보이는 글자는 툴팁이 없다(단계 이름을 뺀 줄의 이름은 예외 — 이름 · 단계 이름).
            expect(
              tester.widget<Tooltip>(tooltip).message,
              contains(' · '),
              reason: text.data,
            );
          }
        }
      }
      expect(cut, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('2560×1392 활성 계획: 줄인 줄 · 이름 툴팁 없음(전과 같음)', (tester) async {
      final service = _service(mockDesignReviewScenarioName);
      addTearDown(service.dispose);
      await _openPlan(tester, service, _base);
      expect(_keyed((key) => key.endsWith('-title-narrow')), findsNothing);
      expect(_keyed((key) => key.endsWith('-delta-line')), findsNothing);
      expect(
        find.byKey(const ValueKey('plan-home-phase-title-narrow')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
