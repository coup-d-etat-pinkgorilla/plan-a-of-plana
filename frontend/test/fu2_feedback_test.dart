// FU2 시험(Lane B, 근거: `frontend-redesign-status.md` F3c-12 종료 기록 발견 4, `frontend-redesign-status-lane-b.md` FU1
// 종료 기록 발견 1 · 2).
//
// - 강조 모양 3건: 등록된 외곽 = 위젯 모양을 화면 5px 바깥으로 옮긴 경로(K1 평행사변형이 아니다).
//   `plan.scenario.compareSideBySide`(레일 사다리꼴) · `plan.flow.goals.allMaxPreset`(줄인 둥근 사각형 버튼) ·
//   `plan.flow.goals.makiAddStage`('단계 추가' 사선 판, 모서리 각짐).
// - 목표 정하기 C 단계 프리셋: 4개까지 행 그대로, 넘으면 옛 4행 자리의 세로 스크롤 목록에 모두(아래 자리 같음).
//   위 프리셋 바는 데스크톱 세로 휠로 가로로 넘어간다.
// - 활성 계획 Detail S2 단계 행: 1280×720 design-review에서 넘침 0(줄인 칩 · 말줄임), 2560은 전과 같은 줄.
// 크기 1280×720 · 2560×1392, 기본 Mock · design-review Mock. golden 비교는 하지 않는다(CF gate).
import 'dart:math' as math;

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/focus_ring.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_goal_editor.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_hooks.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _defaultProfileId = '000000000000000000000001';

const _small = Size(1280, 720);
const _base = Size(2560, 1392);

/// 두 Mock(기본 · design-review).
const _scenarios = ['default', mockDesignReviewScenarioName];

MockAppService _service(String scenario) => scenario == 'default'
    ? MockAppService(fullStudentCatalog: true)
    : createMockAppService(scenario: scenario);

String _profileOf(String scenario) =>
    scenario == 'default' ? _defaultProfileId : designReviewProfileId;

/// 앱 창 크기 → 헤더 아래 콘텐츠 캔버스.
Size _canvasOf(Size window) => Size(window.width, window.height - 184);

/// 넘침 예외를 모은다(다른 오류는 그대로 실패). 시험 끝에 비어 있어야 한다.
List<String> _collectOverflows() {
  final overflows = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.toString().contains('A RenderFlex overflowed')) {
      overflows.add(details.exceptionAsString());
      return;
    }
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
  return overflows;
}

/// [expected]와 [actual] 경로가 같은 모양인지 본다: 바깥 사각형 ±0.05, [area] 안 격자 32×32(경계에 걸리지 않게 어긋난
/// 점)에서 안팎이 모두 같다.
void _expectSamePath(Path actual, Path expected, String reason) {
  final a = actual.getBounds();
  final e = expected.getBounds();
  expect(a.left, closeTo(e.left, 0.05), reason: reason);
  expect(a.top, closeTo(e.top, 0.05), reason: reason);
  expect(a.right, closeTo(e.right, 0.05), reason: reason);
  expect(a.bottom, closeTo(e.bottom, 0.05), reason: reason);
  final area = e.inflate(3);
  var mismatched = 0;
  for (var i = 0; i < 32; i++) {
    for (var j = 0; j < 32; j++) {
      final point = Offset(
        area.left + area.width * (i + 0.371) / 32,
        area.top + area.height * (j + 0.613) / 32,
      );
      if (actual.contains(point) != expected.contains(point)) mismatched += 1;
    }
  }
  expect(mismatched, 0, reason: reason);
}

TutorialHooks _hooksOf(WidgetTester tester) =>
    tester.widget<TutorialHooksScope>(find.byType(TutorialHooksScope)).hooks;

Future<(PlanFlowController, PlanFlowGoalEditor)> _goalSetup(
  MockAppService service,
  String profileId,
  List<String> students, {
  List<PlanElementPreset> presets = const [],
}) async {
  final state = await service.loadRepositoryState(profileId);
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
  flow.addStudents(students);
  flow.goTo(PlanFlowStep.goals);
  final editor = PlanFlowGoalEditor(flow: flow, presets: presets);
  addTearDown(editor.dispose);
  return (flow, editor);
}

/// 2단계 본문 · 보조를 [window] 크기 앱의 콘텐츠 캔버스에 튜토리얼 자리(등록표)와 함께 띄운다.
Future<TutorialHooks> _pumpGoal(
  WidgetTester tester,
  Size window,
  PlanFlowController flow,
  PlanFlowGoalEditor editor,
) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final hooks = TutorialHooks();
  addTearDown(hooks.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: TutorialHooksScope(
          hooks: hooks,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: _canvasOf(window),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: PlanFlowGoalBody(flow: flow, editor: editor),
                  ),
                  Positioned.fill(
                    child: PlanFlowGoalAside(flow: flow, editor: editor),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return hooks;
}

/// 계산 디바운스 Timer를 흘린다.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(planFlowCalculationDebounce);
  await tester.pump(planFlowGoalPropagationHighlight);
  await tester.pump();
}

/// 앱을 띄워 계획 탭을 연다.
Future<void> _pumpPlanTab(
  WidgetTester tester,
  MockAppService service,
  Size window,
) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('top-tab-plan')));
  await tester.pumpAndSettle();
}

/// 이름이 긴 단계 프리셋 [count]개(위 바가 1280에서 넘치게).
List<PlanElementPreset> _presets(int count) => [
  for (var index = 1; index <= count; index++)
    PlanElementPreset(
      id: 'fu2-preset-$index',
      name: '시험 단계 프리셋 $index번 · 레벨과 스킬 묶음',
      isDefault: false,
      stages: [
        {'level': 60 + index},
        {'level': 70 + index, 'ex_skill': 3},
      ],
    ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('강조 모양 = 위젯 외곽', () {
    for (final scenario in _scenarios) {
      for (final window in const [_small, _base]) {
        testWidgets('$scenario $window: 나란히 비교 = 레일 사다리꼴', (tester) async {
          final service = _service(scenario);
          addTearDown(service.dispose);
          final overflows = _collectOverflows();
          await _pumpPlanTab(tester, service, window);
          await tester.tap(
            find.byKey(const ValueKey('plan-scenario-list-launch')),
          );
          await tester.pumpAndSettle();
          final geometry = _hooksOf(
            tester,
          ).registry.geometryOf(TutorialTargets.scenarioCompareSideBySide)!;
          final button = tester.getRect(
            find.byKey(const ValueKey('plan-scenario-compare-run')),
          );
          final ring = geometry.ringPath;
          expect(geometry.outline, isNotNull);
          _expectSamePath(
            ring,
            tutorialRailRingPath(button.size).shift(button.topLeft),
            'compare',
          );
          // 왼쪽 변은 세로: 가운데 높이 3.5px 바깥이 안(K1 평행사변형이면 밖), 오른쪽 아래 3px 바깥은 사선 밖.
          final leftMiddle = Offset(button.left - 3.5, button.center.dy);
          expect(ring.contains(leftMiddle), isTrue);
          expect(kitFocusRingPath(button).contains(leftMiddle), isFalse);
          expect(
            ring.contains(button.bottomRight + const Offset(3, 0)),
            isFalse,
          );
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          expect(tester.takeException(), isNull);
        });

        testWidgets('$scenario $window: 고른 n명 모두 = 줄인 둥근 사각형 버튼', (
          tester,
        ) async {
          final service = _service(scenario);
          addTearDown(service.dispose);
          final picked = [
            for (final entry in (await service.listStudents()).take(3))
              entry.studentId,
          ];
          final (flow, editor) = await _goalSetup(
            service,
            _profileOf(scenario),
            picked,
          );
          editor.applyMode(planFlowGoalModeMax);
          final overflows = _collectOverflows();
          final hooks = await _pumpGoal(tester, window, flow, editor);
          final geometry = hooks.registry.geometryOf(
            TutorialTargets.planAllMaxPreset,
          )!;
          final button = tester.getRect(
            find.byKey(const ValueKey('plan-flow-goal-apply-all')),
          );
          final scale = button.height / 44;
          expect(geometry.shape, TutorialHighlightShape.roundedRect);
          _expectSamePath(
            geometry.ringPath,
            tutorialHighlightPath(
              button,
              shape: TutorialHighlightShape.roundedRect,
              targetRadius: AppRadii.control * scale,
            ),
            'all max',
          );
          // 테두리는 버튼 +5(줄 전체 451×50이 아니다), 모서리는 둥글고, 왼쪽 변은 세로다.
          expect(geometry.rect.left, closeTo(button.left - 5, 0.05));
          expect(geometry.rect.width, closeTo(button.width + 10, 0.05));
          final ring = geometry.ringPath;
          expect(ring.contains(button.topLeft - const Offset(4, 4)), isFalse);
          final leftMiddle = Offset(button.left - 4, button.center.dy);
          expect(ring.contains(leftMiddle), isTrue);
          expect(kitFocusRingPath(button).contains(leftMiddle), isFalse);
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          expect(tester.takeException(), isNull);
        });

        testWidgets('$scenario $window: 마키 단계 추가 = 사선 판 +5(각진 모서리)', (
          tester,
        ) async {
          final service = _service(scenario);
          addTearDown(service.dispose);
          final (flow, editor) = await _goalSetup(
            service,
            _profileOf(scenario),
            ['maki'],
          );
          expect(editor.studentId, 'maki', reason: 'catalog');
          editor.applyMode(planFlowGoalModeDirect);
          final overflows = _collectOverflows();
          final hooks = await _pumpGoal(tester, window, flow, editor);
          final geometry = hooks.registry.geometryOf(
            TutorialTargets.planMakiAddStage,
          )!;
          final add = tester.getRect(
            find.byKey(const ValueKey('plan-flow-goal-add-stage')),
          );
          final ring = geometry.ringPath;
          _expectSamePath(
            ring,
            planFlowGoalAddRingPath(add.size).shift(add.topLeft),
            'maki add',
          );
          // 판 왼쪽 사선의 가운데 높이에서 법선 3px 바깥은 안, 7px 바깥은 밖(화면 px — 배율과 상관없이 5px).
          final slope = add.width * 126 / 190 / add.height;
          double leftEdge(double y) =>
              add.left + add.width * 126 / 190 - slope * (y - add.top);
          final mid = add.center.dy;
          // 법선 1px = 가로 sqrt(1 + slope²)px.
          final step = math.sqrt(1 + slope * slope);
          expect(ring.contains(Offset(leftEdge(mid) - 3 * step, mid)), isTrue);
          expect(ring.contains(Offset(leftEdge(mid) - 7 * step, mid)), isFalse);
          // 위 오른쪽 모서리가 각지다(K1 평행사변형 테두리는 둥글어 그 점이 밖).
          final bounds = ring.getBounds();
          final corner = Offset(bounds.right - 0.6, bounds.top + 0.6);
          expect(ring.contains(corner), isTrue);
          expect(kitFocusRingPath(add).contains(corner), isFalse);
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('목표 정하기 단계 프리셋 — 모두 고를 수 있다', () {
    for (final scenario in _scenarios) {
      for (final window in const [_small, _base]) {
        testWidgets(
          '$scenario $window: 6개가 C 목록에 모두 있고 마지막을 고른다, 아래 자리는 4개일 때와 같다',
          (tester) async {
            final service = _service(scenario);
            addTearDown(service.dispose);
            final picked = [
              for (final entry in (await service.listStudents()).take(3))
                entry.studentId,
            ];
            final presets = _presets(6);
            final (flow, editor) = await _goalSetup(
              service,
              _profileOf(scenario),
              picked,
              presets: presets.take(4).toList(),
            );
            final overflows = _collectOverflows();
            await _pumpGoal(tester, window, flow, editor);
            final list = find.byKey(
              const ValueKey('plan-flow-goal-aside-presets-list'),
            );
            // 4개: 기준 viewport는 옛 행 그대로(목록 없음). 1280은 4행이 캔버스에 들어가지 않아(재화 요약이 캔버스 밖이었다)
            // 남는 높이의 목록이다.
            expect(list, window == _base ? findsNothing : findsOneWidget);
            Rect rectOf(String key) =>
                tester.getRect(find.byKey(ValueKey(key)));
            final fourSummary = rectOf('plan-flow-goal-aside-summary');
            expect(
              fourSummary.bottom,
              lessThanOrEqualTo(_canvasOf(window).height + 0.01),
            );
            final fourRows = [
              for (final preset in presets.take(4))
                rectOf('plan-flow-goal-aside-preset-${preset.id}'),
            ];
            final below = [
              'plan-flow-goal-apply-caption',
              'plan-flow-goal-apply-all',
              'plan-flow-goal-aside-summary',
            ];
            final fourBelow = [for (final key in below) rectOf(key)];

            // 목록 바꾸기는 알리지 않으므로(위젯 갱신에서 부른다) 다시 띄운다.
            editor.updatePresets(presets);
            await _pumpGoal(tester, window, flow, editor);
            expect(list, findsOneWidget);
            final listRect = tester.getRect(list);
            // 기준 viewport: 목록은 옛 4행 자리(첫 행 위 ~ 넷째 행 아래). 어느 크기든 아래 자리는 4개일 때와 같다.
            if (window == _base) {
              expect(listRect.top, closeTo(fourRows.first.top, 0.01));
              expect(listRect.bottom, closeTo(fourRows.last.bottom, 0.01));
            }
            for (final (index, key) in below.indexed) {
              final rect = rectOf(key);
              expect(
                rect.top,
                closeTo(fourBelow[index].top, 0.01),
                reason: key,
              );
              expect(
                rect.left,
                closeTo(fourBelow[index].left, 0.01),
                reason: key,
              );
            }
            for (final preset in presets) {
              expect(
                find.byKey(
                  ValueKey('plan-flow-goal-aside-preset-${preset.id}'),
                ),
                findsOneWidget,
                reason: preset.id,
              );
            }
            // 휠로 끝까지 → 마지막 프리셋을 눌러 적용.
            final scrollable = find.descendant(
              of: find.byKey(
                const ValueKey('plan-flow-goal-aside-presets-scroll'),
              ),
              matching: find.byType(Scrollable),
            );
            final position = tester.state<ScrollableState>(scrollable).position;
            expect(position.maxScrollExtent, greaterThan(0));
            final pointer = TestPointer(1, PointerDeviceKind.mouse);
            await tester.sendEventToBinding(pointer.hover(listRect.center));
            await tester.sendEventToBinding(
              pointer.scroll(const Offset(0, 400)),
            );
            await tester.pump();
            expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
            final last = find.byKey(
              ValueKey('plan-flow-goal-aside-preset-${presets.last.id}'),
            );
            final lastRect = tester.getRect(last);
            expect(lastRect.top, greaterThanOrEqualTo(listRect.top - 0.01));
            expect(lastRect.bottom, lessThanOrEqualTo(listRect.bottom + 0.01));
            await tester.tap(last);
            await _settle(tester);
            expect(
              editor.modeOf(editor.studentId!),
              planFlowGoalPresetMode(presets.last.id),
            );
            expect(
              tester
                  .getRect(
                    find.byKey(const ValueKey('plan-flow-goal-aside-summary')),
                  )
                  .bottom,
              lessThanOrEqualTo(_canvasOf(window).height + 0.01),
            );
            expect(overflows, isEmpty, reason: overflows.join('\n'));
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets('$scenario $window: 위 프리셋 바는 세로 휠로 가로로 넘어간다', (
          tester,
        ) async {
          final service = _service(scenario);
          addTearDown(service.dispose);
          final picked = [
            for (final entry in (await service.listStudents()).take(2))
              entry.studentId,
          ];
          final (flow, editor) = await _goalSetup(
            service,
            _profileOf(scenario),
            picked,
            presets: _presets(6),
          );
          final overflows = _collectOverflows();
          await _pumpGoal(tester, window, flow, editor);
          final bar = find.byKey(
            const ValueKey('plan-flow-goal-preset-bar-scroll'),
          );
          final position = tester
              .state<ScrollableState>(
                find.descendant(of: bar, matching: find.byType(Scrollable)),
              )
              .position;
          // 긴 이름 6개 + 한 번에 MAX · 직접 입력은 바에 다 들어가지 않는다.
          expect(position.maxScrollExtent, greaterThan(0));
          final pointer = TestPointer(1, PointerDeviceKind.mouse);
          await tester.sendEventToBinding(pointer.hover(tester.getCenter(bar)));
          await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
          await tester.pump();
          expect(
            position.pixels,
            closeTo(120.0.clamp(0, position.maxScrollExtent), 0.01),
          );
          // 위로 굴리면 돌아온다.
          await tester.sendEventToBinding(
            pointer.scroll(const Offset(0, -500)),
          );
          await tester.pump();
          expect(position.pixels, 0);
          // 끝까지 넘기면 '직접 입력'이 바 안에 보인다.
          await tester.sendEventToBinding(
            pointer.scroll(const Offset(0, 100000)),
          );
          await tester.pump();
          expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
          final barRect = tester.getRect(bar);
          final direct = tester.getRect(
            find.byKey(const ValueKey('plan-flow-goal-mode-direct')),
          );
          expect(direct.right, lessThanOrEqualTo(barRect.right + 0.5));
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('활성 계획 Detail S2 단계 행', () {
    for (final scenario in _scenarios) {
      for (final window in const [_small, _base]) {
        testWidgets('$scenario $window: 넘침 0, 좁으면 줄인 칩 · 말줄임', (tester) async {
          final service = _service(scenario);
          addTearDown(service.dispose);
          final overflows = _collectOverflows();
          await _pumpPlanTab(tester, service, window);
          bool keyed(Widget widget, bool Function(String key) test) =>
              widget.key is ValueKey<String> &&
              test((widget.key! as ValueKey<String>).value);
          final chips = find.byWidgetPredicate(
            (widget) =>
                widget is BaChip &&
                keyed(
                  widget,
                  (key) => RegExp(r'-stage-.+-state$').hasMatch(key),
                ),
          );
          final narrow = find.byWidgetPredicate(
            (widget) => keyed(widget, (key) => key.endsWith('-title-narrow')),
          );
          final chipCount = chips.evaluate().length;
          final narrowCount = narrow.evaluate().length;
          debugPrint(
            'FU2 detail $scenario $window: state chips $chipCount, '
            'narrow rows $narrowCount, overflows ${overflows.length}',
          );
          expect(overflows, isEmpty, reason: overflows.join('\n'));
          if (window == _base) {
            // 기준 viewport는 전과 같은 줄(줄인 줄 없음).
            expect(narrowCount, 0);
          }
          if (scenario != 'default') {
            expect(chipCount, greaterThan(0));
          }
          if (scenario != 'default' && window == _small) {
            // design-review 1280: 전에 넘친 줄이 줄인 줄이 된다. 병목 칩은 줄인 글자('병목 n')로 남고 원래 글자는 툴팁이다.
            expect(narrowCount, greaterThan(0));
            final narrowChips = find.descendant(
              of: narrow,
              matching: find.byType(BaChip),
            );
            final labels = [
              for (final chip in narrowChips.evaluate())
                (chip.widget as BaChip).label,
            ];
            expect(
              labels.where((label) => RegExp(r'^병목 \d+$').hasMatch(label)),
              isNotEmpty,
              reason: '$labels',
            );
            expect(
              find.byWidgetPredicate(
                (widget) =>
                    widget is Tooltip &&
                    (widget.message ?? '').contains('여기서 막힘'),
              ),
              findsWidgets,
            );
          }
          for (final element in narrow.evaluate()) {
            final line = tester.getRect(find.byWidget(element.widget));
            final texts = find.descendant(
              of: find.byWidget(element.widget),
              matching: find.byType(Text),
            );
            for (final text in texts.evaluate()) {
              final rect = tester.getRect(find.byWidget(text.widget));
              expect(rect.left, greaterThanOrEqualTo(line.left - 0.5));
              expect(rect.right, lessThanOrEqualTo(line.right + 0.5));
            }
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
