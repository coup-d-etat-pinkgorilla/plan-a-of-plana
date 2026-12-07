// R-98 (사용자 12-03 23:06 · CM 2026-12-04 14:00): 1.0은 전술대항전으로 들어가는 길을 숨긴다 — 상단 탭 · 홈 카드 · 홈 스캔
// 팝업 칸 · 스캔 탭 도움말 문장. 탭 화면 코드와 사용자 자료는 그대로다. 이 파일은 출시 상태(스위치 꺼짐)를 지킨다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/home/home_scan_popup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('1.0 ships with the tactical arena entry points off', () {
    expect(tacticalArenaReleased, isFalse);
    expect(debugTacticalArenaOverride, isNull);
    expect(tacticalArenaEnabled, isFalse);
    expect(AppSection.primary, [
      AppSection.home,
      AppSection.students,
      AppSection.plan,
      AppSection.inventory,
      AppSection.statistics,
      AppSection.scan,
      AppSection.settings,
    ]);
  });

  test('the home scan popup keeps two other-row tiles over the same span', () {
    final other = [
      for (final slot in HomeScanPopup.slots)
        if (slot.row == 2) slot,
    ];
    expect(other.map((slot) => slot.tile).toList(), const [
      HomeScanInventoryTile(InventoryScanProfile.equipment),
      HomeScanInventoryTile(InventoryScanProfile.presents),
    ]);
    expect(other.first.rect.left, 242.5);
    expect(other.last.rect.right, closeTo(1377.4, 1e-9));
    expect(
      HomeScanPopup.slots.any((slot) => slot.tile is HomeScanTacticalTile),
      isFalse,
    );

    // 스위치를 켜면 예전 세 칸이 같은 폭에 돌아온다.
    debugTacticalArenaOverride = true;
    addTearDown(() => debugTacticalArenaOverride = null);
    final three = [
      for (final slot in HomeScanPopup.slots)
        if (slot.row == 2) slot,
    ];
    expect(three.last.tile, const HomeScanTacticalTile());
    expect(three.last.rect.right, closeTo(1377.4, 1e-9));
  });

  testWidgets('the shell, home menu and scan help show no tactical arena', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2560, 1392);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = MockAppService();
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('top-tab-pvp')), findsNothing);
    for (final section in AppSection.primary) {
      expect(
        find.byKey(ValueKey('top-tab-${section.name}')),
        findsOneWidget,
        reason: section.name,
      );
    }

    // 홈: 셋째 줄은 통계 한 장이 줄을 다 쓴다.
    expect(find.byKey(const ValueKey('home-menu-pvp')), findsNothing);
    final statistics = tester.getRect(
      find.byKey(const ValueKey('home-menu-statistics')),
    );
    final settings = tester.getRect(
      find.byKey(const ValueKey('home-menu-settings')),
    );
    expect(statistics.width, greaterThan(settings.width * 0.8));

    // 스캔 탭 도움말에 전술대항전 문장이 없다.
    await tester.tap(find.byKey(const ValueKey('top-tab-scan')));
    await tester.pumpAndSettle();
    expect(find.textContaining('전술대항전', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
