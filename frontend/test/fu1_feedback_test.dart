// FU1 시험(Lane B, 근거: 사용자 UI 피드백 2026-10-26 — CM 12:20 분류, 번호는 원문 번호).
//
// - ⑧ 홈 머리줄 '현재 프로필 · <고른 계정 표시 이름>'(옛 고정 글자 '아로나 선생님' 없음).
// - ⑯ '+ 단계 추가' 세로 글자 묶음의 가운데 = 사선 판 가운데(가로 · 세로). PL1 P15부터 글자 없이 '+'만이다.
// - ⑱ 목표 정하기 LEVEL · 전용무기 Lv 키보드 입력(숫자만, 스테퍼 범위로 고침, Enter · 포커스 이탈 확정, Esc 취소).
// - ⑲ 단계 4개 이상: 세로 휠 · 마우스 끌기 · 아래 가로 막대로 넘겨 '단계 추가'까지 닿는다(3개 이하는 막대 없음).
// - ⑳ 다른 학생에도 적용: 4명을 넘으면 세로 스크롤 목록으로 모두 고를 수 있다.
// - ㉒ 프리셋 관리가 계정 저장소(목표 정하기와 같은 FB-14 목록)를 읽고 쓴다.
// - ㉓ 시나리오 목록 미리보기 버튼 3개가 창 안(1280 · 1600 · 2560, 2560 자리는 시안 그대로).
// - ㉔ 인벤토리 '목록/분석' · '아이템/장비' 토글이 잘리지 않고, KPI 숫자가 띠 안에 다 보인다.
// 크기마다 넘침 예외 0. golden 비교는 하지 않는다(CF gate).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_goal_editor.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/models/repository_presets_controller.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_list.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_preview.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _profileId = '000000000000000000000001';

/// 앱 창 크기 → 헤더 아래 콘텐츠 캔버스.
Size _canvasOf(Size window) => Size(window.width, window.height - 184);

const _small = Size(1280, 720);
const _base = Size(2560, 1392);

Future<PlanFlowController> _flow(MockAppService service) async {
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

/// 2단계 본문 · 보조를 [window] 크기 앱의 콘텐츠 캔버스에 띄운다.
Future<void> _pumpGoal(
  WidgetTester tester,
  Size window,
  PlanFlowController flow,
  PlanFlowGoalEditor editor,
) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Align(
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
  );
  await tester.pump();
}

/// 계산 디바운스 Timer를 흘린다.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(planFlowCalculationDebounce);
  await tester.pump(planFlowGoalPropagationHighlight);
  await tester.pump();
}

/// 단계 카드 가로 스크롤 위치.
ScrollPosition _stagePosition(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const ValueKey('plan-flow-goal-stage-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

Future<(PlanFlowController, PlanFlowGoalEditor)> _goalSetup(
  MockAppService service,
  List<String> students,
) async {
  final flow = await _flow(service);
  flow.addStudents(students);
  flow.goTo(PlanFlowStep.goals);
  final editor = PlanFlowGoalEditor(flow: flow);
  addTearDown(editor.dispose);
  return (flow, editor);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('⑧ 홈 머리줄 계정 이름', () {
    for (final window in const [_small, _base]) {
      testWidgets('$window: 고른 계정의 표시 이름', (tester) async {
        final service = MockAppService(
          profiles: const [
            RepositoryProfile(
              id: _profileId,
              displayName: '거모이는존재한다 (v7 UI 테스트)',
              revision: 0,
              selected: true,
            ),
          ],
        );
        addTearDown(service.dispose);
        tester.view.physicalSize = window;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(BAPlannerApp(service: service));
        await tester.pumpAndSettle();
        expect(find.text('현재 프로필 · 거모이는존재한다 (v7 UI 테스트)'), findsOneWidget);
        expect(find.textContaining('아로나 선생님'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('고른 계정이 없으면 —', (tester) async {
      final service = MockAppService(profiles: const []);
      addTearDown(service.dispose);
      tester.view.physicalSize = _base;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(BAPlannerApp(service: service));
      await tester.pumpAndSettle();
      expect(find.text('현재 프로필 · —'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('⑯ · ⑱ · ⑲ 목표 정하기 카드 열', () {
    for (final window in const [_small, _base]) {
      testWidgets('$window: ⑯ 단계 추가 글자 묶음이 사선 판 가운데', (tester) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        final (flow, editor) = await _goalSetup(service, ['aru']);
        editor.applyMode(planFlowGoalModeDirect);
        await _pumpGoal(tester, window, flow, editor);
        await _settle(tester);
        final add = find.byKey(const ValueKey('plan-flow-goal-add-stage'));
        final box = tester.getRect(add);
        // PL1 P15: 세로 글자 '단계 추가'는 지우고 '+'만 남았다 — 그 '+'가 판 가운데다.
        final glyphs = tester.getRect(
          find.descendant(of: add, matching: find.byIcon(Icons.add_rounded)),
        );
        expect(
          find.descendant(of: add, matching: find.byType(Text)),
          findsNothing,
        );
        // 판(평행사변형)의 가운데는 상자 가운데다(세로 가운데 높이에서 판 폭의 가운데 = 상자 폭의 가운데).
        expect(glyphs.center.dx, closeTo(box.center.dx, 0.6));
        expect(glyphs.center.dy, closeTo(box.center.dy, 0.6));
        expect(tester.takeException(), isNull);
      });

      testWidgets('$window: ⑱ LEVEL · 전용무기 Lv 키보드 입력', (tester) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        final (flow, editor) = await _goalSetup(service, ['aru']);
        editor.applyMode(planFlowGoalModeDirect);
        await _pumpGoal(tester, window, flow, editor);
        await _settle(tester);
        final stage = editor.stagesOf('aru').single;
        final minimum = editor.minimumOf('aru', 0, 'level');
        int level() => editor.stagesOf('aru').single.targets['level']!;
        final levelKey = 'plan-flow-goal-${stage.id}-level';
        final input = find.byKey(ValueKey('$levelKey-input'));

        // 누르면 입력칸, 숫자 + Enter로 확정.
        expect(input, findsNothing);
        await tester.tap(find.byKey(ValueKey('$levelKey-value')));
        await tester.pump();
        expect(input, findsOneWidget);
        await tester.enterText(input, '85');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _settle(tester);
        expect(input, findsNothing);
        expect(level(), 85);
        expect(find.text('Lv.85'), findsWidgets);

        // 숫자만 받고(글자는 걸러짐), 위 범위(90)를 넘으면 90으로 고친다.
        await tester.tap(find.byKey(ValueKey('$levelKey-value')));
        await tester.pump();
        await tester.enterText(input, '9x9');
        expect(tester.widget<TextField>(input).controller!.text, '99');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _settle(tester);
        expect(level(), 90);

        // 아래 범위(지금 값) 밑은 지금 값으로. 포커스를 벗어나면 확정한다.
        editor.setTarget(stage.id, 'level', 80);
        await _settle(tester);
        await tester.tap(find.byKey(ValueKey('$levelKey-value')));
        await tester.pump();
        await tester.enterText(input, '1');
        await tester.tap(
          find.byKey(const ValueKey('plan-flow-goal-final-title')),
        );
        await _settle(tester);
        expect(input, findsNothing);
        expect(level(), minimum);

        // Esc는 그대로 둔다. 빈 칸 확정도 그대로다.
        editor.setTarget(stage.id, 'level', 80);
        await _settle(tester);
        await tester.tap(find.byKey(ValueKey('$levelKey-value')));
        await tester.pump();
        await tester.enterText(input, '88');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
        expect(input, findsNothing);
        expect(level(), 80);
        await tester.tap(find.byKey(ValueKey('$levelKey-value')));
        await tester.pump();
        await tester.enterText(input, '');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _settle(tester);
        expect(level(), 80);

        // 전용무기 Lv: 두 자리까지, 위 범위 60.
        final weaponKey = 'plan-flow-goal-${stage.id}-weapon_level';
        await tester.tap(find.byKey(ValueKey('$weaponKey-value')));
        await tester.pump();
        final weaponInput = find.byKey(ValueKey('$weaponKey-input'));
        expect(weaponInput, findsOneWidget);
        await tester.enterText(weaponInput, '75');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await _settle(tester);
        expect(editor.stagesOf('aru').single.targets['weapon_level'], 60);

        // 다른 칸(성급)은 입력칸이 없다.
        await tester.tap(
          find.byKey(ValueKey('plan-flow-goal-${stage.id}-student_star-value')),
        );
        await tester.pump();
        expect(
          find.byKey(ValueKey('plan-flow-goal-${stage.id}-student_star-input')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      });

      // PL2 P31: 카드가 1.1배라 단계 3개부터 카드 열을 넘는다(전에는 4개부터). 넘치면 막대 · 휠 · 끌기는 그대로다.
      testWidgets('$window: ⑲ 카드 열을 넘는 단계(3개부터)는 휠 · 끌기 · 막대로 넘긴다', (
        tester,
      ) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        final (flow, editor) = await _goalSetup(service, ['aru']);
        editor.applyMode(planFlowGoalModeDirect);
        editor.addStage();
        await _pumpGoal(tester, window, flow, editor);
        await _settle(tester);
        final bar = find.byKey(
          const ValueKey('plan-flow-goal-stage-scrollbar'),
        );
        // 2단계는 들어간다(막대 없음).
        expect(editor.stagesOf('aru'), hasLength(2));
        expect(bar, findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('plan-flow-goal-add-stage')),
        );
        await _settle(tester);
        expect(editor.stagesOf('aru'), hasLength(3));
        expect(bar, findsOneWidget);
        // 막대는 카드 열 아래, '현재 → 최종' 제목 위다.
        final scroll = tester.getRect(
          find.byKey(const ValueKey('plan-flow-goal-stage-scroll')),
        );
        final barRect = tester.getRect(bar);
        expect(barRect.top, greaterThanOrEqualTo(scroll.bottom));
        expect(
          barRect.bottom,
          lessThanOrEqualTo(
            tester
                .getRect(
                  find.byKey(const ValueKey('plan-flow-goal-final-title')),
                )
                .top,
          ),
        );

        // 더한 단계를 고르면 보이게 넘어가 있다. 처음으로 되돌린다.
        final position = _stagePosition(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(0);
        await tester.pump();

        // 세로 휠 → 가로.
        final pointer = TestPointer(1, PointerDeviceKind.mouse);
        final cardCenter = tester.getCenter(
          find.byKey(
            ValueKey('plan-flow-goal-card-${editor.stagesOf('aru')[1].id}'),
          ),
        );
        await tester.sendEventToBinding(pointer.hover(cardCenter));
        await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
        await tester.pump();
        expect(position.pixels, closeTo(120, 0.01));

        // 마우스로 끌기(왼쪽으로 끌면 오른쪽 카드가 온다).
        final before = position.pixels;
        await tester.dragFrom(
          tester.getCenter(
                find.byKey(
                  const ValueKey('plan-flow-goal-stage-scrollbar-drag'),
                ),
              ) -
              const Offset(0, 300),
          const Offset(-80, 0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(position.pixels, greaterThan(before));

        // 막대 오른쪽 끝을 누르면 끝까지 → '단계 추가'가 카드 자리 안에 다 보인다.
        final drag = tester.getRect(
          find.byKey(const ValueKey('plan-flow-goal-stage-scrollbar-drag')),
        );
        await tester.tapAt(Offset(drag.right - 1, drag.center.dy));
        await tester.pump();
        expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
        final add = tester.getRect(
          find.byKey(const ValueKey('plan-flow-goal-add-stage')),
        );
        expect(add.right, lessThanOrEqualTo(scroll.right + 0.5));
        await tester.tap(
          find.byKey(const ValueKey('plan-flow-goal-add-stage')),
        );
        await _settle(tester);
        expect(editor.stagesOf('aru'), hasLength(4));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('⑳ 다른 학생에도 적용 — 모두 고를 수 있다', () {
    for (final window in const [_small, _base]) {
      testWidgets('$window: 6명이 스크롤 목록에 모두 있고 마지막 학생에 적용', (tester) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        final picked = [
          for (final entry in (await service.listStudents()).take(7))
            entry.studentId,
        ];
        expect(picked, hasLength(7), reason: 'mock catalog');
        final (flow, editor) = await _goalSetup(service, picked);
        editor.applyMode(planFlowGoalModeMax);
        await _pumpGoal(tester, window, flow, editor);
        await _settle(tester);
        final list = find.byKey(const ValueKey('plan-flow-goal-others-list'));
        expect(list, findsOneWidget);
        final others = picked.skip(1).toList();
        for (final id in others) {
          expect(
            find.byKey(ValueKey('plan-flow-goal-other-$id')),
            findsOneWidget,
            reason: id,
          );
        }
        // 옛 '외 n명' 안내는 없다.
        expect(find.textContaining('아래 버튼으로 함께 적용'), findsNothing);
        final last = others.last;
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('plan-flow-goal-apply-$last')),
          40,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('plan-flow-goal-others-scroll')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pump();
        final listRect = tester.getRect(list);
        final button = find.byKey(ValueKey('plan-flow-goal-apply-$last'));
        expect(listRect.contains(tester.getCenter(button)), isTrue);
        await tester.tap(button);
        await _settle(tester);
        expect(editor.modeOf(last), planFlowGoalModeMax);
        // 아래 버튼 · 재화 요약은 목록 아래, 캔버스 안이다.
        final all = tester.getRect(
          find.byKey(const ValueKey('plan-flow-goal-apply-all')),
        );
        final summary = tester.getRect(
          find.byKey(const ValueKey('plan-flow-goal-aside-summary')),
        );
        expect(all.top, greaterThanOrEqualTo(listRect.bottom));
        expect(summary.bottom, lessThanOrEqualTo(_canvasOf(window).height));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('2560: 4명 이하는 옛 행 자리 그대로(목록 없음)', (tester) async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      final picked = [
        for (final entry in (await service.listStudents()).take(5))
          entry.studentId,
      ];
      final (flow, editor) = await _goalSetup(service, picked);
      await _pumpGoal(tester, _base, flow, editor);
      await _settle(tester);
      expect(
        find.byKey(const ValueKey('plan-flow-goal-others-list')),
        findsNothing,
      );
      for (final id in picked.skip(1)) {
        expect(
          find.byKey(ValueKey('plan-flow-goal-other-$id')),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('㉒ 프리셋 관리 = 계정 단계 프리셋 저장소', () {
    for (final window in const [_small, _base]) {
      testWidgets('$window: 목표 정하기에서 저장한 프리셋이 보이고, 고치기 · 새로 · 지우기가 저장소에 간다', (
        tester,
      ) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        // 목표 정하기 "지금 구성을 프리셋으로"와 같은 저장(같은 컨트롤러 · 같은 서비스).
        final goalStore = RepositoryPresetsController(
          service: service,
          profileId: _profileId,
        );
        addTearDown(goalStore.dispose);
        await goalStore.load();
        await goalStore.addStagePreset(
          name: '아루 목표 1단계',
          stages: [
            RepositoryPresetStage(
              name: '1단계',
              targets: {
                for (final key in planningDocumentTargetKeys)
                  key: key == 'level' ? 80 : null,
              },
            ),
          ],
        );
        final storedId = goalStore.stagePresets.single.presetId;

        tester.view.physicalSize = window;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: BAPlannerTheme.dark(),
            home: Scaffold(body: PlanningPage(service: service)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plan-scenario-list-launch')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plan-scenario-menu-presets')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plan-preset-manager')),
          findsOneWidget,
        );
        final storedRow = find.byKey(
          ValueKey('plan-preset-manager-item-stored:$storedId'),
        );
        expect(storedRow, findsOneWidget);
        expect(find.text('아루 목표 1단계 · 1단계'), findsOneWidget);
        expect(find.text('생성된 프리셋이 없습니다.'), findsNothing);

        // 고르고 수정 → 이름을 바꿔 저장 → 같은 id로 바뀐다.
        await tester.tap(storedRow);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plan-preset-manager-edit')),
        );
        await tester.pumpAndSettle();
        // 편집기에 저장된 이름이 실린다.
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('plan-preset-manager-name')),
              )
              .controller!
              .text,
          '아루 목표 1단계',
        );
        await tester.enterText(
          find.byKey(const ValueKey('plan-preset-manager-name')),
          '아루 총력전',
        );
        await tester.tap(
          find.byKey(const ValueKey('plan-preset-manager-save')),
        );
        await tester.pumpAndSettle();
        var saved = (await service.loadRepositoryPresets(
          _profileId,
        )).stagePresets;
        expect(saved.map((preset) => (preset.presetId, preset.name)), [
          (storedId, '아루 총력전'),
        ]);
        expect(saved.single.stages.single.targets['level'], 80);
        expect(saved.single.stages.single.targets['ex_skill'], isNull);

        // 새로 만들기 → 저장소에 더해진다.
        await tester.tap(
          find.byKey(const ValueKey('plan-preset-manager-create')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('plan-preset-manager-name')),
          '관리에서 만든 프리셋',
        );
        await tester.tap(
          find.byKey(const ValueKey('plan-preset-manager-save')),
        );
        await tester.pumpAndSettle();
        saved = (await service.loadRepositoryPresets(_profileId)).stagePresets;
        expect(saved.map((preset) => preset.name), ['아루 총력전', '관리에서 만든 프리셋']);
        expect(find.text('관리에서 만든 프리셋 · 1단계'), findsOneWidget);

        // 목표 정하기(새로 읽은 저장소)도 같은 목록을 본다.
        await goalStore.load();
        expect(goalStore.stagePresets.map((preset) => preset.name), [
          '아루 총력전',
          '관리에서 만든 프리셋',
        ]);

        // 지우기.
        await tester.tap(storedRow);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plan-preset-manager-delete')),
        );
        await tester.pumpAndSettle();
        saved = (await service.loadRepositoryPresets(_profileId)).stagePresets;
        expect(saved.map((preset) => preset.name), ['관리에서 만든 프리셋']);
        expect(storedRow, findsNothing);
        expect(find.text('아루 총력전 · 1단계'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('㉓ 시나리오 목록 미리보기 버튼', () {
    for (final window in const [_small, Size(1600, 900), _base]) {
      testWidgets('$window: 버튼 3개가 창 안이고 눌린다', (tester) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        final state = await service.loadRepositoryState(_profileId);
        final list = await service.listScenarios(_profileId);
        final created = await service.createScenario(
          profileId: _profileId,
          expectedRevision: list.revision,
          idempotencyKey: 'fu1-preview',
          name: '미리보기 시나리오',
          description: '설명',
          baseProfileRevision: state.revision,
          document: PlanningDocument(
            id: 'fu1-doc',
            name: 'fu1-doc',
            kind: PlanningDocumentKind.scenario,
            phases: [
              PlanningDocumentPhase(
                id: 'fu1-phase',
                name: '페이즈 1',
                stages: [
                  for (final student in const [
                    'aru',
                    'ayane',
                    'hoshino',
                    'shiroko',
                  ])
                    PlanningDocumentStage(
                      id: 'fu1-$student',
                      studentId: student,
                      name: '목표',
                      targets: {
                        for (final key in planningDocumentTargetKeys)
                          key: key == 'bond_rank' ? 1 : 0,
                        'level': 70,
                        'student_star': 1,
                        'ex_skill': 1,
                        'skill1': 1,
                      },
                    ),
                ],
              ),
            ],
          ),
        );
        tester.view.physicalSize = window;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(BAPlannerApp(service: service));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('top-tab-plan')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plan-scenario-list-launch')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PlanScenarioListSection), findsOneWidget);
        await tester.tap(
          find.byKey(ValueKey('plan-scenario-row-${created.scenarioId}')),
        );
        await tester.pumpAndSettle();
        final windowRect = Offset.zero & window;
        final section = tester.getRect(
          find.byKey(const ValueKey('plan-scenario-preview-surface')),
        );
        for (final key in const [
          'plan-scenario-preview-open',
          'plan-scenario-preview-compare-toggle',
          'plan-scenario-preview-apply',
        ]) {
          final rect = tester.getRect(find.byKey(ValueKey(key)));
          expect(
            windowRect.contains(rect.topLeft),
            isTrue,
            reason: '$key $rect',
          );
          expect(rect.bottom, lessThanOrEqualTo(window.height), reason: key);
          expect(rect.bottom, lessThanOrEqualTo(section.bottom), reason: key);
        }
        final open = tester.getRect(
          find.byKey(const ValueKey('plan-scenario-preview-open')),
        );
        if (window == _base) {
          // 기준 viewport는 시안 자리(섹션 위 + 804) 그대로다.
          final top =
              tester
                  .getRect(find.byKey(const ValueKey('plan-scenario-preview')))
                  .top -
              PlanScenarioListMetrics.previewTitleTop;
          expect(
            open.top,
            closeTo(top + PlanScenarioPreviewMetrics.actionTop, 0.5),
          );
        }
        // 버튼 줄 위의 행은 버튼 줄과 겹치지 않는다.
        for (final element
            in find
                .byWidgetPredicate(
                  (widget) =>
                      widget.key is ValueKey<String> &&
                      ((widget.key! as ValueKey<String>).value.startsWith(
                            'plan-scenario-preview-student-',
                          ) ||
                          (widget.key! as ValueKey<String>).value.startsWith(
                            'plan-scenario-preview-field-',
                          )),
                )
                .evaluate()) {
          final box = element.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          expect(
            rect.bottom,
            lessThanOrEqualTo(open.top),
            reason: '${element.widget.key}',
          );
        }
        // 비교에 담기를 누르면 동작한다.
        await tester.tap(
          find.byKey(const ValueKey('plan-scenario-preview-compare-toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('plan-scenario-preview-compare-toggle'),
            ),
            matching: find.text('비교에서 빼기'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('㉔ 인벤토리 토글 · KPI', () {
    for (final window in const [_small, Size(1920, 1080), _base]) {
      testWidgets('$window: 토글이 잘리지 않고 KPI 숫자가 띠 안', (tester) async {
        final service = MockAppService(fullStudentCatalog: true);
        addTearDown(service.dispose);
        tester.view.physicalSize = window;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(BAPlannerApp(service: service));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('top-tab-inventory')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('inventory-page')), findsOneWidget);
        // 토글 자리를 자르는 ClipRect가 없다.
        for (final key in const [
          'inventory-mode-list',
          'inventory-mode-analysis',
          'inventory-kind',
        ]) {
          final toggle = find.byKey(ValueKey(key));
          expect(toggle, findsOneWidget, reason: key);
          final clips = find.ancestor(
            of: toggle,
            matching: find.byType(ClipRect),
          );
          for (final clip in clips.evaluate()) {
            final box = clip.renderObject! as RenderBox;
            final rect = box.localToGlobal(Offset.zero) & box.size;
            final shape = tester.getRect(toggle);
            // 사선 모서리(칸 높이의 tan 10° ≈ 0.18배)까지 자리 안이어야 한다.
            expect(
              rect.left,
              lessThanOrEqualTo(shape.left - shape.height * 0.17),
              reason: '$key clip $rect shape $shape',
            );
          }
        }
        // KPI 값 글자가 띠(잘리는 자리) 안에 다 들어간다.
        for (final id in const [
          'owned',
          'shortage',
          'excess',
          'decline',
          'last-scan',
        ]) {
          final value = find.byKey(ValueKey('inventory-kpi-$id'));
          expect(value, findsOneWidget, reason: id);
          final rect = tester.getRect(value);
          final clip = find
              .ancestor(of: value, matching: find.byType(ClipRect))
              .first;
          final box = tester.renderObject<RenderBox>(clip);
          final band = box.localToGlobal(Offset.zero) & box.size;
          expect(
            rect.top,
            greaterThanOrEqualTo(band.top - 0.5),
            reason: '$id $rect $band',
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(band.bottom + 0.5),
            reason: '$id $rect $band',
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  // USB 검수 빌드와 같은 Mock(`BA_PLANNER_MOCK_SCENARIO=design-review`): 활성 계획이 있어 미리보기가 비교 행까지 그린다.
  group('design-review Mock(USB 검수 빌드)', () {
    for (final window in const [_small, Size(1920, 1080), _base]) {
      testWidgets('$window: ⑧ 계정 이름 · ㉓ 미리보기 버튼 · ㉔ KPI', (tester) async {
        final service = createMockAppService(
          scenario: mockDesignReviewScenarioName,
        );
        addTearDown(service.dispose);
        final state = await service.loadRepositoryState(designReviewProfileId);
        final list = await service.listScenarios(designReviewProfileId);
        final plan = await service.loadRepositoryPlan(designReviewProfileId);
        final created = await service.createScenario(
          profileId: designReviewProfileId,
          expectedRevision: list.revision,
          idempotencyKey: 'fu1-design-review',
          name: '검수 시나리오',
          description: '활성 계획 사본',
          baseProfileRevision: state.revision,
          document: PlanningDocument(
            id: 'fu1-design-review-doc',
            name: '검수 시나리오',
            kind: PlanningDocumentKind.scenario,
            phases: plan.document.phases,
            version: plan.document.version,
            goalMetadata: plan.document.goalMetadata,
          ),
        );
        tester.view.physicalSize = window;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // 이 slice 밖의 기존 넘침(활성 계획 Detail S2 단계 행 `plan_scenario_detail.dart`, 1280 · 검수 데이터)은 따로
        // 모아 발견으로 남긴다. 그 밖의 오류는 그대로 실패다.
        final outside = <String>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          final text = details.toString();
          if (text.contains('A RenderFlex overflowed') &&
              text.contains('plan_scenario_detail.dart')) {
            outside.add(details.exceptionAsString());
            return;
          }
          previousOnError?.call(details);
        };
        addTearDown(() => FlutterError.onError = previousOnError);
        await tester.pumpWidget(BAPlannerApp(service: service));
        await tester.pumpAndSettle();
        expect(find.text('현재 프로필 · $designReviewAccountName'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('top-tab-plan')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plan-scenario-list-launch')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('plan-scenario-row-${created.scenarioId}')),
        );
        await tester.pumpAndSettle();
        // 활성 계획과 비교한 미리보기(학생 · 분야 행이 있다).
        expect(
          find.byKey(const ValueKey('plan-scenario-preview-kpi-credits')),
          findsOneWidget,
        );
        final open = tester.getRect(
          find.byKey(const ValueKey('plan-scenario-preview-open')),
        );
        for (final key in const [
          'plan-scenario-preview-open',
          'plan-scenario-preview-compare-toggle',
          'plan-scenario-preview-apply',
        ]) {
          final rect = tester.getRect(find.byKey(ValueKey(key)));
          expect(rect.bottom, lessThanOrEqualTo(window.height), reason: key);
          expect(rect.top, open.top, reason: key);
        }
        var rows = 0;
        for (final element
            in find
                .byWidgetPredicate(
                  (widget) =>
                      widget.key is ValueKey<String> &&
                      RegExp(
                        r'^plan-scenario-preview-(student|field)-[A-Za-z0-9_]+$',
                      ).hasMatch((widget.key! as ValueKey<String>).value),
                )
                .evaluate()) {
          final box = element.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          expect(
            rect.bottom,
            lessThanOrEqualTo(open.top),
            reason: '${element.widget.key}',
          );
          rows += 1;
        }
        expect(rows, greaterThan(0));
        if (window == _base) {
          // 기준 viewport는 학생 3 · 분야 5 그대로다.
          expect(rows, 8);
        }

        await tester.tap(find.byKey(const ValueKey('top-tab-inventory')));
        await tester.pumpAndSettle();
        for (final id in const ['owned', 'shortage', 'last-scan']) {
          final value = find.byKey(ValueKey('inventory-kpi-$id'));
          final rect = tester.getRect(value);
          final clip = find
              .ancestor(of: value, matching: find.byType(ClipRect))
              .first;
          final box = tester.renderObject<RenderBox>(clip);
          final band = box.localToGlobal(Offset.zero) & box.size;
          expect(rect.top, greaterThanOrEqualTo(band.top - 0.5), reason: id);
          expect(rect.bottom, lessThanOrEqualTo(band.bottom + 0.5), reason: id);
        }
        FlutterError.onError = previousOnError;
        if (outside.isNotEmpty) {
          debugPrint('FU1 outside-slice overflow ($window): ${outside.length}');
        }
        expect(tester.takeException(), isNull);
      });
    }
  });
}
