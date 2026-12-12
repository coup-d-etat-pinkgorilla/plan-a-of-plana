import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/theory_shortages.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_analysis.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_controller.dart';
import 'package:ba_planner_v7/ui/pages/inventory_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'inventory_fe6a_fixture.dart';

class _TheoryService extends InventoryFixtureService {
  _TheoryService() : super(plan: false);
  final requests = <Completer<TheoryShortages>>[];

  @override
  Future<TheoryShortages> calculateTheoryShortages({
    required TheoryScope scope,
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
  }) {
    requests.add(Completer<TheoryShortages>());
    return requests.last.future;
  }
}

const _students = [
  TheoryIncompleteStudent('hatsune_miku', '하츠네 미쿠', ['skill_rows']),
  TheoryIncompleteStudent('misaka_mikoto', '미사카 미코토', ['skill_ex_rows']),
  TheoryIncompleteStudent('saten_ruiko', '사텐 루이코', ['skill_rows']),
  TheoryIncompleteStudent('shoukouhou_misaki', '쇼쿠호 미사키', ['skill_rows']),
];

TheoryShortages _result(TheoryScope scope, {int excluded = 0}) =>
    TheoryShortages(
      scope,
      InventoryShortageResult([
        InventoryShortageRow(
          resourceKey: 'credits',
          itemId: null,
          displayName: '크레딧',
          category: 'credits',
          requiredAmount: 18700000000,
          owned: null,
          shortage: null,
          affectedStudentIds: const ['hatsune_miku'],
          resolved: true,
        ),
      ], const []),
      scope == TheoryScope.all ? _students : [],
      excluded,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'discard superseded, reloaded and closed theory requests, retry a failed scope',
    () async {
      final service = _TheoryService();
      final c = InventoryController(service);
      addTearDown(service.dispose);
      addTearDown(c.dispose);
      await c.load();
      c.setScreenMode(InventoryScreenMode.analysis);
      expect(c.hasPlan, isFalse);
      expect(service.requests, isEmpty);
      final all = c.setTheoryScope(TheoryScope.all);
      final owned = c.setTheoryScope(TheoryScope.owned);
      service.requests[1].completeError(StateError('test'));
      await owned;
      service.requests[0].complete(_result(TheoryScope.all));
      await all;
      expect(c.theoryScope, TheoryScope.owned);
      expect(c.theory, isNull);
      expect(c.theoryError, contains('test'));
      final retry = c.setTheoryScope(TheoryScope.owned);
      service.requests[2].complete(_result(TheoryScope.owned));
      await retry;
      expect(c.theory!.incomplete, isEmpty);
      expect(c.theoryTopShortages.single.key, 'credits');
      expect(c.board['credits']?.planned ?? false, isFalse);
      final previous = c.setTheoryScope(TheoryScope.all);
      await c.load();
      service.requests[3].complete(_result(TheoryScope.all));
      await previous;
      expect(c.theory, isNull);
      expect(service.requests.length, 5);
      c.setScreenMode(InventoryScreenMode.list);
      service.requests[4].complete(_result(TheoryScope.all));
      await Future<void>.delayed(Duration.zero);
      expect(c.theoryScope, isNull);
      expect(c.theory, isNull);
    },
  );

  for (final size in const [Size(2560, 1392), Size(1280, 720)]) {
    testWidgets(
      '$size warning, amounts, flyout, help and sidebar offsets follow the selected scope',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final service = _TheoryService();
        addTearDown(service.dispose);
        final c = InventoryController(service);
        addTearDown(c.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: InventoryPage(
                service: service,
                controller: c,
                onOpenPlan: () {},
                onOpenScan: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Finder key(String name) => find.byKey(ValueKey(name));
        await tester.tap(key('inventory-mode-analysis'));
        await tester.pumpAndSettle();
        final caption = find.text('이 화면에 보이는 분석');
        final planY = tester.getTopLeft(caption).dy;
        await tester.tap(key('inventory-compare-theory'));
        service.requests.last.complete(_result(TheoryScope.all, excluded: 1));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(caption).dy, planY + 60);
        expect(find.text('하츠네 미쿠 외 3명'), findsOneWidget);
        expect(find.text('불완전 4명'), findsOneWidget);
        expect(find.text('뺀 1명'), findsOneWidget);
        expect(find.textContaining('필요 18.7B · 보유'), findsOneWidget);
        expect(find.text('이론상 · 전 학생 최대'), findsNWidgets(4));
        final warning = key('inventory-theory-warning');
        expect(tester.getSize(warning).height, 34);
        await tester.tap(warning);
        await tester.pumpAndSettle();
        for (final student in _students) {
          expect(find.text(student.name), findsOneWidget);
        }
        expect(find.text('스킬 재료'), findsNWidgets(4));
        await tester.tap(warning);
        await tester.pumpAndSettle();
        const help = '이 학생들은 스킬 · 성장 재료 자료가 아직 없어, 빠진 만큼 합계가 적게 나옵니다.';
        expect(find.text(help, findRichText: true), findsNothing);
        await tester.tap(key('inventory-theory-warning-info'));
        await tester.pumpAndSettle();
        expect(find.text(help, findRichText: true), findsOneWidget);
        await tester.tap(key('inventory-theory-warning-info'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('보유 학생 최대'));
        service.requests.last.complete(_result(TheoryScope.owned));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(caption).dy, planY + 10);
        expect(warning, findsNothing);
        await tester.tap(key('inventory-compare-plan'));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(caption).dy, planY);
        expect(find.textContaining('필요 18.7B'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
