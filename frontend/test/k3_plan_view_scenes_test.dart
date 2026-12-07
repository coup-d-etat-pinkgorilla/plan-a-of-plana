// K3 계획 보기 장면 시험(사진 피드백 #11 계획 보기 쪽): golden 장면과 같은 Mock 흐름(활성 계획 홈 · 시나리오 목록 ·
// 부족 재화 팝오버 · 시나리오 보기 · 4열 비교)을 열고, 보이는 아이템 타일마다 배경이 아이콘 파일 이름의 배경 규칙
// ([itemBackgroundForIconAsset])과 같은지 본다. golden 비교는 하지 않는다(harness의 Mock 서비스만 빌려 쓴다).
// 실제 시간 대기 0(pumpAndSettle · pump만).
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/item_background_rule.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/kit/shortage_flyout.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'goldens/golden_harness.dart';

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  expect(finder, findsOneWidget, reason: key);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var round = 0; round < 200 && finder.evaluate().isEmpty; round++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(finder, findsWidgets);
  await tester.pumpAndSettle();
}

Future<void> _openPlanning(
  WidgetTester tester,
  GoldenMockAppService service,
) async {
  await tester.pumpWidget(
    goldenMaterialHost(
      PlanningPage(service: service, loadRepositoryPlan: true),
    ),
  );
  await tester.pumpAndSettle();
}

/// 보이는 아이템 타일이 모두 규칙대로다. 기본이 아닌 배경 수를 돌려준다.
int _expectRule(WidgetTester tester, String scene) {
  final tiles = tester.widgetList<ItemIconTile>(find.byType(ItemIconTile));
  var colored = 0;
  for (final tile in tiles) {
    final icon = tile.iconAsset;
    if (icon == null) continue;
    expect(
      tile.background,
      itemBackgroundForIconAsset(icon),
      reason: '$scene $icon',
    );
    if (tile.background != ItemBackground.basic) colored++;
  }
  return colored;
}

void main() {
  testWidgets('활성 계획 홈: 병목 · 페이즈별 · 전체', (tester) async {
    setGoldenViewport(tester);
    final service = GoldenActivePlanHomeMockAppService();
    addTearDown(service.dispose);
    await service.seedActivePlanHomeScene();
    await _openPlanning(tester, service);
    await _pumpUntil(tester, find.byKey(const ValueKey('plan-home-card-1')));
    final colored = <String, int>{'병목': _expectRule(tester, 'home 병목')};
    for (final label in ['페이즈별', '전체']) {
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('plan-home-tab')),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
      colored[label] = _expectRule(tester, 'home $label');
    }
    debugPrint('K3 home colored $colored');
    expect(tester.takeException(), isNull);
  });

  testWidgets('시나리오 목록 · 부족 재화 팝오버 · 시나리오 보기 · 4열 비교', (tester) async {
    setGoldenViewport(tester);
    final service = GoldenScenarioListMockAppService();
    addTearDown(service.dispose);
    final ids = await service.seedScenarioListScene();
    await _openPlanning(tester, service);
    await _tapKey(tester, 'plan-scenario-list-launch');
    final colored = <String, int>{'list': _expectRule(tester, 'list')};
    await _tapKey(tester, 'plan-scenario-row-${ids['07 3단계 우선순위']}');
    await _tapKey(tester, 'plan-scenario-compare-${ids['02 지원진 집중']}');
    await _tapKey(tester, 'plan-scenario-compare-${ids['07 3단계 우선순위']}');
    await _pumpUntil(
      tester,
      find.byKey(const ValueKey('plan-scenario-preview-kpi-credits')),
    );
    colored['list-expanded'] = _expectRule(tester, 'list-expanded');

    await _tapKey(tester, 'plan-scenario-preview-kpi-shortage');
    expect(find.byType(GroupedShortageRow), findsWidgets);
    colored['list-shortage'] = _expectRule(tester, 'list-shortage');
    await tester.tapAt(const Offset(4, 1388));
    await tester.pumpAndSettle();

    await _tapKey(tester, 'plan-scenario-open-${ids['07 3단계 우선순위']}');
    await _pumpUntil(
      tester,
      find.byKey(const ValueKey('plan-scenario-detail-card-1')),
    );
    colored['detail 병목'] = _expectRule(tester, 'detail 병목');
    for (final label in ['페이즈별', '전체']) {
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('plan-scenario-detail-tab')),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
      colored['detail $label'] = _expectRule(tester, 'detail $label');
    }
    debugPrint('K3 scenario colored $colored');
    expect(tester.takeException(), isNull);
  });

  testWidgets('4열 비교', (tester) async {
    setGoldenViewport(tester);
    final service = GoldenScenarioListMockAppService();
    addTearDown(service.dispose);
    final ids = await service.seedScenarioListScene();
    await _openPlanning(tester, service);
    await _tapKey(tester, 'plan-scenario-list-launch');
    for (final name in ['02 지원진 집중', '07 3단계 우선순위', '04 공격대 핵심']) {
      await _tapKey(tester, 'plan-scenario-compare-${ids[name]}');
    }
    await _tapKey(tester, 'plan-scenario-compare-run');
    await _pumpUntil(
      tester,
      find.byKey(const ValueKey('plan-compare-cell-active-plan-credits')),
    );
    debugPrint('K3 compare-4 colored ${_expectRule(tester, 'compare-4')}');
    expect(tester.takeException(), isNull);
  });
}
