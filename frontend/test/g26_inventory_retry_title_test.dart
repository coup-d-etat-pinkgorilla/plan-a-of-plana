// ㉖(CM 12-10 01:30 · UA 0.99.3 인벤토리 실기 00:42 ~ 01:17):
// - I-T1: 앱을 켜고 인벤토리 탭을 처음 열 때 `planning.inventory.catalog`가 10초 timeout으로 끝나면(백엔드가 시작 직후 다른
//   요청에 잡혀 있었음 — 응답은 늦게 옴) 화면은 '다시 읽기' 단추만 보이고 스스로 다시 읽지 않았다. 탭을 다시 열어도
//   `refreshIfChanged`가 상태 없음으로 그냥 돌아갔다. 이제 timeout이면 한 번 5초 뒤 스스로 다시 읽고, 읽기에 실패한 채로
//   탭을 다시 열면 다시 읽는다. timeout이 아닌 실패는 스스로 다시 읽지 않는다.
// - 장비만 검토하는 아이템 결과 검토 보드의 제목은 `장비 스캔 결과 검토`다(사진 i3 — '아이템 스캔 결과 검토'였다).
import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_controller.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';
import 'inventory_fe6a_fixture.dart';

/// 카탈로그 읽기가 [failures]번 [error]로 끝난 뒤 정상으로 돌아오는 서비스.
class _FlakyCatalogService extends InventoryFixtureService {
  _FlakyCatalogService(this.error, {this.failures = 1});

  final Object error;
  final int failures;
  var calls = 0;

  @override
  Future<InventoryCatalogResult> listInventoryItems() async {
    calls += 1;
    if (calls <= failures) throw error;
    return super.listInventoryItems();
  }
}

TimeoutException _timeout() => TimeoutException(
  'request timed out: planning.inventory.catalog',
  const Duration(seconds: 10),
);

void main() {
  group('I-T1 inventory first read', () {
    testWidgets('a timeout reads again once by itself after 5 s', (
      tester,
    ) async {
      final service = _FlakyCatalogService(_timeout());
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.catalogError, isNotNull);
      expect(service.calls, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(service.calls, 1);
      await tester.pump(inventoryTimeoutRetryDelay);
      await tester.pumpAndSettle();
      expect(service.calls, 2);
      expect(controller.catalogError, isNull);
      expect(controller.catalog, isNotEmpty);
    });

    testWidgets('only one automatic retry: a second timeout waits for the user', (
      tester,
    ) async {
      final service = _FlakyCatalogService(_timeout(), failures: 5);
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      await tester.pump(inventoryTimeoutRetryDelay * 2);
      await tester.pumpAndSettle();
      expect(service.calls, 2);
      await tester.pump(inventoryTimeoutRetryDelay * 3);
      await tester.pumpAndSettle();
      expect(service.calls, 2);
      expect(controller.catalogError, isNotNull);
    });

    testWidgets('other failures do not retry by themselves', (tester) async {
      final service = _FlakyCatalogService(StateError('catalog broken'));
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      await tester.pump(inventoryTimeoutRetryDelay * 2);
      await tester.pumpAndSettle();
      expect(service.calls, 1);
      expect(controller.catalogError, isNotNull);
    });

    testWidgets('opening the tab again after a failed read reads again', (
      tester,
    ) async {
      final service = _FlakyCatalogService(StateError('catalog broken'));
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.catalogError, isNotNull);
      await controller.refreshIfChanged();
      await tester.pumpAndSettle();
      expect(service.calls, 2);
      expect(controller.catalogError, isNull);
    });
  });

  group('item review title', () {
    test('equipment only says 장비, other or mixed kinds say 아이템', () {
      ScanItemReviewKind kind(InventoryScanProfile profile) =>
          scanItemFixtureKind(profile, scanItemFixtureTechSession, const []);
      expect(
        scanItemReviewTitle([kind(InventoryScanProfile.equipment)]),
        '장비 스캔 결과 검토',
      );
      expect(
        scanItemReviewTitle([kind(InventoryScanProfile.techNotes)]),
        '아이템 스캔 결과 검토',
      );
      expect(
        scanItemReviewTitle([
          kind(InventoryScanProfile.equipment),
          kind(InventoryScanProfile.ooparts),
        ]),
        '아이템 스캔 결과 검토',
      );
      expect(scanItemReviewTitle(const []), '아이템 스캔 결과 검토');
    });
  });
}
