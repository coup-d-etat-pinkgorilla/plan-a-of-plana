// A1D(F3c-12 ⑩): 학생 탭 성장 계산기에서 BD · 노트 재화 이름이 한글로 보인다(기본 Mock · design-review, 1280×720 ·
// 2560×1392). EX · 일반 · 강화 · 서브 스킬을 MAX로 올려 노트 · BD 행을 만들고, 펼친 재화 목록의 이름 글이 백엔드 한글
// 표시명(`backend/tests/fixtures/inventory_names_kr_v1.json`)과 같고 영문 이름(`before.display_name`)은 화면에 없는지 본다.
// 넘침 예외 0. 시험만 JSON을 읽는다(앱은 읽지 않는다).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/ui/models/growth_calculator_adapter.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _namesKrPath = '../backend/tests/fixtures/inventory_names_kr_v1.json';

final _scenarios = ValueVariant<(String, Size)>({
  ('mock', const Size(1280, 720)),
  ('mock', const Size(2560, 1392)),
  ('design-review', const Size(1280, 720)),
  ('design-review', const Size(2560, 1392)),
});

/// resource key → (영문, 한글).
Map<String, (String, String)> _namesKr() => {
  for (final row
      in (jsonDecode(File(_namesKrPath).readAsStringSync()) as Map)['rows']
          as List)
    ((row as Map)['before'] as Map)['resource_key'] as String: (
      (row['before'] as Map)['display_name'] as String,
      row['display_name_kr'] as String,
    ),
};

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(growthCalculatorDebounce);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  expect(finder, findsOneWidget, reason: key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  final names = _namesKr();

  testWidgets('student tab calculator shows KR BD · note names', (
    tester,
  ) async {
    final (scenario, size) = _scenarios.currentValue!;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = scenario == 'design-review'
        ? MockDesignReviewScenario()
        : MockAppService(fullStudentCatalog: true);
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service, showTitle: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('top-tab-students')));
    await tester.pumpAndSettle();
    final cards = find
        .descendant(
          of: find.byType(StudentDiagonalGrid),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                RegExp(
                  r'^student-[a-z0-9_]+$',
                ).hasMatch((widget.key! as ValueKey<String>).value),
          ),
        )
        .hitTestable();
    expect(cards, findsWidgets);
    await tester.tap(cards.first);
    await tester.pumpAndSettle();
    await _tapKey(tester, 'student-open-calculator');
    await _settle(tester);
    for (final row in const [
      'exSkill',
      'normalSkill',
      'enhancedSkill',
      'subSkill',
    ]) {
      await _tapKey(tester, 'calculator-row-$row-max');
    }
    await _settle(tester);
    final more = find.byKey(const ValueKey('calculator-resource-more'));
    if (more.evaluate().isNotEmpty) {
      await _tapKey(tester, 'calculator-resource-more');
      await _settle(tester);
    }

    // 계산 결과의 노트 · BD 행(엔진 결과)과 그 행에 그려진 이름 글.
    final result = tester
        .widget<StudentSectionLayout>(find.byType(StudentSectionLayout))
        .calculator!
        .engine!
        .status
        .lastResult!;
    final rows = [
      for (final row in result.resources)
        if (names.containsKey(row.resourceKey)) row,
    ];
    expect(
      rows.map((row) => row.category).toSet(),
      {'tech_notes', 'tactical_bd'},
      reason: '$scenario: notes and BD rows',
    );
    for (final row in rows) {
      final (english, kr) = names[row.resourceKey]!;
      expect(row.displayName, kr, reason: row.resourceKey);
      final tile = find.byKey(
        ValueKey('calculator-resource-${row.resourceKey}'),
      );
      expect(tile, findsOneWidget, reason: row.resourceKey);
      expect(
        find.descendant(of: tile, matching: find.text(kr)),
        findsOneWidget,
        reason: row.resourceKey,
      );
      expect(find.text(english), findsNothing, reason: row.resourceKey);
    }
    expect(find.textContaining(RegExp(r'(Note|BD) T[1-4]')), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _scenarios);
}
