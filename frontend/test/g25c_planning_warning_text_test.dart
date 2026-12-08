// ㉕-c 안전망(CM 12-08 01:50 · U1): 재료(오파츠) 자료가 없는 학생은 영어 원문 대신 '재료 자료 없음'으로 보이고, 나머지
// 계산은 그대로 보인다.
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/planning_warning_text.dart';
import 'package:ba_planner_v7/ui/widgets/growth_calculator_bond_tile.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_goal_step.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('경고 글', () {
    test('재료 자료 없음 · 다른 원문 · 모르는 원문', () {
      expect(
        planningWarningsMissMaterials(const [planningOopartsMissingWarning]),
        isTrue,
      );
      expect(
        planningWarningsMissMaterials(const [planningNoStudentIdWarning]),
        isTrue,
      );
      expect(planningWarningsMissMaterials(const ['something else']), isFalse);
      expect(
        planningWarningText(planningOopartsMissingWarning),
        startsWith('재료 자료 없음 — '),
      );
      expect(
        planningWarningText(
          'Unknown current level: aru; growth cost may be incomplete.',
        ),
        '지금 값을 모르는 칸(level)이 있어 성장 비용이 덜 셈될 수 있습니다',
      );
      expect(
        planningWarningText('Bond growth cost is unavailable: aru/bond_rank.'),
        '인연 성장 비용은 계산하지 못했습니다',
      );
      // 모르는 원문은 숨기지 않는다.
      expect(
        planningWarningText('현재 상태가 없는 학생 단계 제외: a/b'),
        '현재 상태가 없는 학생 단계 제외: a/b',
      );
      // 같은 글은 한 번.
      expect(
        planningWarningTexts(const [
          planningOopartsMissingWarning,
          planningOopartsMissingWarning,
        ]),
        hasLength(1),
      );
    });
  });

  group('계획 만들기 2단계 카드', () {
    PlanFlowStageCost cost(List<String> warnings) =>
        PlanFlowStageCost(stageId: 's1', credits: 1200, warnings: warnings);

    test('재료 자료가 없으면 요약 끝에 표지 · 나머지 비용은 그대로', () {
      expect(
        planFlowGoalStageSummary(
          effective: true,
          owned: true,
          cost: cost(const [planningOopartsMissingWarning]),
          calculating: false,
          canCalculate: true,
        ),
        '크레딧 1.2K · 재료 자료 없음',
      );
      expect(
        planFlowGoalStageSummary(
          effective: true,
          owned: false,
          cost: cost(const [planningOopartsMissingWarning]),
          calculating: false,
          canCalculate: true,
        ),
        '최솟값부터 · 크레딧 1.2K · 재료 자료 없음',
      );
      expect(
        planFlowGoalStageSummary(
          effective: true,
          owned: true,
          cost: cost(const []),
          calculating: false,
          canCalculate: true,
        ),
        '크레딧 1.2K',
      );
    });
  });

  group('성장 계산기 경고 칩', () {
    Future<void> pump(WidgetTester tester, List<String> warnings) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(child: GrowthCalculatorWarnings(warnings: warnings)),
            ),
          ),
        );

    testWidgets('재료 자료만 없으면 칩이 "재료 자료 없음" · 영어 원문 없음', (tester) async {
      await pump(tester, const [
        planningOopartsMissingWarning,
        planningOopartsMissingWarning,
      ]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('calculator-growth-warnings')),
          matching: find.text('재료 자료 없음'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('ooparts metadata'), findsNothing);
    });

    testWidgets('다른 경고와 함께면 "계산 경고 n건"(같은 글은 한 번)', (tester) async {
      await pump(tester, const [
        planningOopartsMissingWarning,
        'Bond growth cost is unavailable: aru/bond_rank.',
      ]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('calculator-growth-warnings')),
          matching: find.text('계산 경고 2건'),
        ),
        findsOneWidget,
      );
    });
  });
}
