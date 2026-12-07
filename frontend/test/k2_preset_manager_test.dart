// K2 #16(알파-1.1 사진 피드백 2026-10-31, 사용자 확정): 프리셋 관리 창 다시 디자인.
// - 편집 칸 카드 = 목표 정하기 단계 카드 구조(LEVEL · STAR · WEAPON + 인연, SKILL SUMMARY, EQUIPMENT, ABILITY), COST
//   자리는 심상개화 준비 중 칸(학생 탭과 같은 [StudentPotentialStatus]).
// - 아래 글자 버튼 '단계 추가 · 단계 삭제 · 되돌리기 · 저장'(저장만 분홍 주 버튼), 왼쪽 '돌아가기 · 생성 · 수정 · 삭제'는
//   계획 탭 레일 버튼(키트 RailButton 기본 rail = 좌측 트림).
// - 저장 · 삭제의 데이터 동작(저장소 형식: 계약 최솟값 칸은 null, 앞 단계 이상)은 그대로.
// 1280×720 · 1920×1080 넘침 0(여는 길의 좁은 창 넘침은 이 slice 밖이라 기준 창에서 연 뒤 줄인다).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/widgets/plan_goal_stage_card.dart';
import 'package:ba_planner_v7/ui/widgets/plan_preset_manager.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart'
    show StudentPotentialStatus;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _prefix = 'plan-preset-manager-stage';

Future<void> _openManager(WidgetTester tester, {Size? size}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = MockAppService();
  addTearDown(service.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(body: PlanningPage(service: service)),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('plan-scenario-list-launch')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('plan-scenario-menu-presets')));
  await tester.pumpAndSettle();
  expect(find.byType(PlanPresetManager), findsOneWidget);
  if (size != null) {
    tester.view.physicalSize = size;
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

List<PlanPresetManagerStageCard> _cards(WidgetTester tester) => [
  ...tester.widgetList<PlanPresetManagerStageCard>(
    find.byType(PlanPresetManagerStageCard),
  ),
];

void main() {
  testWidgets('편집 칸 카드는 목표 정하기 단계 카드 구조이고 COST 자리는 심상개화 준비 중', (tester) async {
    await _openManager(tester);
    final card = find.byKey(const ValueKey('$_prefix-preset-stage-1'));
    expect(card, findsOneWidget);
    expect(_cards(tester), hasLength(1));
    // 같은 카드 바탕 · 자르기(목표 정하기 단계 카드 부품).
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is PlanGoalCardPainter,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ClipPath && widget.clipper is PlanGoalCardClipper,
        ),
      ),
      findsOneWidget,
    );
    for (final label in const [
      'LEVEL',
      'STAR',
      'WEAPON',
      'SKILL SUMMARY',
      'EQUIPMENT',
      'ABILITY',
    ]) {
      expect(
        find.descendant(of: card, matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
    for (final key in const [
      'level-value',
      'student_star-value',
      'weapon_level-value',
      'bond_rank-value',
      'ex_skill-value',
      'equip1_tier-value',
      'student-star-5',
      'more',
    ]) {
      expect(
        find.byKey(ValueKey('$_prefix-preset-stage-1-$key')),
        findsOneWidget,
        reason: key,
      );
    }
    // 심상개화: 학생 탭과 같은 준비 중 표시, 누를 곳 없음.
    final potential = find.byKey(
      const ValueKey('$_prefix-preset-stage-1-potential'),
    );
    expect(potential, findsOneWidget);
    expect(
      find.descendant(
        of: potential,
        matching: find.byType(StudentPotentialStatus),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: potential, matching: find.text('심상개화')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: potential,
        matching: find.byKey(const ValueKey('student-detail-potential-locked')),
      ),
      findsOneWidget,
    );
    // 더 보기를 열면 카드에 없는 목표 스테퍼가 그 자리를 쓰고 심상개화 칸은 숨는다.
    await _tap(tester, '$_prefix-preset-stage-1-more');
    expect(
      find.byKey(const ValueKey('$_prefix-preset-stage-1-equip1_level')),
      findsOneWidget,
    );
    expect(potential, findsNothing);
    await _tap(tester, '$_prefix-preset-stage-1-less');
    expect(potential, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('아래 글자 버튼 네 개(저장만 주 버튼) · 왼쪽 레일 버튼 네 개(좌측 트림)', (tester) async {
    await _openManager(tester);
    final controls = find.byKey(const ValueKey('plan-preset-manager-controls'));
    const bottom = [
      ('plan-preset-manager-add-stage', '단계 추가'),
      ('plan-preset-manager-remove-stage', '단계 삭제'),
      ('plan-preset-manager-reset', '되돌리기'),
      ('plan-preset-manager-save', '저장'),
    ];
    double? previousLeft;
    for (final (key, label) in bottom) {
      final finder = find.byKey(ValueKey(key));
      expect(
        find.descendant(of: controls, matching: finder),
        findsOneWidget,
        reason: key,
      );
      final button = tester.widget<TonalButton>(finder);
      expect(button.label, label);
      expect(
        button.variant,
        key == 'plan-preset-manager-save'
            ? TonalButtonVariant.primary
            : TonalButtonVariant.normal,
        reason: key,
      );
      final left = tester.getRect(finder).left;
      if (previousLeft != null) expect(left, greaterThan(previousLeft));
      previousLeft = left;
    }
    // 단계가 하나면 단계 삭제를 누를 수 없다.
    expect(
      tester
          .widget<TonalButton>(
            find.byKey(const ValueKey('plan-preset-manager-remove-stage')),
          )
          .onPressed,
      isNull,
    );

    const side = [
      ('plan-preset-manager-back', '돌아가기'),
      ('plan-preset-manager-create', '생성'),
      ('plan-preset-manager-edit', '수정'),
      ('plan-preset-manager-delete', '삭제'),
    ];
    Rect? previous;
    for (final (key, label) in side) {
      final finder = find.byKey(ValueKey(key));
      final button = tester.widget<RailButton>(finder);
      // 계획 탭 레일 버튼 모양(왼쪽 수직 · 오른쪽 `/` = 좌측 트림).
      expect(button.shape, DiagonalRowVariant.rail, reason: key);
      expect(button.semanticLabel, label);
      expect(
        find.descendant(of: finder, matching: find.text(label)),
        findsOneWidget,
      );
      final rect = tester.getRect(finder);
      if (previous != null) {
        expect(rect.top, greaterThan(previous.bottom));
        expect(rect.left, closeTo(previous.left, 0.5));
        // 목록 왼쪽 사선을 따라 아래 버튼일수록 좁다.
        expect(rect.width, lessThan(previous.width));
      }
      previous = rect;
    }
    expect(
      find.byKey(const ValueKey('plan-preset-manager-back')).evaluate().isEmpty,
      isFalse,
    );
    // 고른 프리셋이 없으면 수정 · 삭제는 비활성 + 풍선 도움말.
    for (final (key, message) in const [
      ('plan-preset-manager-edit', '수정할 프리셋을 선택하세요.'),
      ('plan-preset-manager-delete', '삭제할 프리셋을 선택하세요.'),
    ]) {
      expect(
        tester.widget<RailButton>(find.byKey(ValueKey(key))).onPressed,
        isNull,
      );
      expect(find.byTooltip(message), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('저장 · 수정 · 삭제 데이터 동작은 그대로(저장소 형식 · 단계 상속)', (tester) async {
    await _openManager(tester);
    final manager = tester.widget<PlanPresetManager>(
      find.byType(PlanPresetManager),
    );
    final store = manager.store!;
    expect(store.stagePresets, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('plan-preset-manager-name')),
      '공격 프리셋',
    );
    // 레벨을 입력칸으로 50.
    await _tap(tester, '$_prefix-preset-stage-1-level-value');
    await tester.enterText(
      find.byKey(const ValueKey('$_prefix-preset-stage-1-level-input')),
      '50',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_cards(tester).single.stage.targets['level'], 50);
    // 성급 3.
    await _tap(tester, '$_prefix-preset-stage-1-student-star-3');
    expect(_cards(tester).single.stage.targets['student_star'], 3);
    // 단계 추가: 새 단계는 고른 단계 값을 이어받는다.
    await _tap(tester, 'plan-preset-manager-add-stage');
    expect(_cards(tester), hasLength(2));
    expect(_cards(tester)[1].stage.targets['level'], 50);
    expect(
      tester
          .widget<TonalButton>(
            find.byKey(const ValueKey('plan-preset-manager-remove-stage')),
          )
          .onPressed,
      isNotNull,
    );

    await _tap(tester, 'plan-preset-manager-save');
    expect(find.text('공격 프리셋 · 2단계'), findsOneWidget);
    final saved = store.stagePresets.single;
    expect(saved.name, '공격 프리셋');
    expect(saved.stages, hasLength(2));
    expect(saved.stages.first.targets['level'], 50);
    expect(saved.stages.first.targets['student_star'], 3);
    // 계약 최솟값과 같은 칸은 목표 없음(null) — 옛 저장 형식 그대로.
    expect(saved.stages.first.targets['bond_rank'], isNull);
    expect(saved.stages[1].targets['level'], 50);

    // 새로 만들기 → 저장한 프리셋을 골라 수정으로 다시 불러온다.
    await _tap(tester, 'plan-preset-manager-create');
    expect(_cards(tester).single.stage.targets['level'], 1);
    await tester.tap(find.text('공격 프리셋 · 2단계'));
    await tester.pumpAndSettle();
    await _tap(tester, 'plan-preset-manager-edit');
    expect(_cards(tester), hasLength(2));
    expect(_cards(tester).first.stage.targets['level'], 50);

    // 삭제.
    await _tap(tester, 'plan-preset-manager-delete');
    expect(store.stagePresets, isEmpty);
    expect(find.text('공격 프리셋 · 2단계'), findsNothing);
    expect(find.text('생성된 프리셋이 없습니다.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()}: 프리셋 관리 넘침 0', (
      tester,
    ) async {
      await _openManager(tester, size: size);
      await _tap(tester, 'plan-preset-manager-add-stage');
      await _tap(tester, '$_prefix-preset-stage-1-more');
      expect(_cards(tester), hasLength(2));
      for (final key in const [
        'plan-preset-manager-back',
        'plan-preset-manager-save',
        'plan-preset-manager-name',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
