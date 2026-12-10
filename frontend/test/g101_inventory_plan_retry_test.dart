// 1.0.1 A4(CM 12-10 12:00 · EV B1 · B2 · approval-26 '1.0.1로 넘기는 것'):
// - 계획 읽기 다시 읽기: ㉖ I-T1의 5초 뒤 한 번 다시 읽기는 목록 · 계정 상태만 덮었다. 활성 계획 읽기(`repository.plan.get`)가
//   시간 초과면 화면이 '활성 계획을 읽지 못했습니다: …'에 머물렀다. 이제 같은 규칙으로 한 번 스스로 다시 읽고, 못 읽은 채로
//   탭을 다시 열어도 다시 읽는다.
// - 시간 초과 알림 한국어: 알림 끝에 영어 원문(`TimeoutException after 0:00:10…`) 대신 한국어 까닭이 붙는다.
import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart'
    show BackendDisconnectedException;
import 'package:ba_planner_v7/services/repository_plan_service.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'inventory_fe6a_fixture.dart';

TimeoutException _timeout(String method) =>
    TimeoutException('request timed out: $method', const Duration(seconds: 10));

/// 활성 계획 읽기가 [failures]번 시간 초과로 끝난 뒤 정상으로 돌아오는 서비스.
class _FlakyPlanService extends InventoryFixtureService {
  _FlakyPlanService({this.failures = 1});

  final int failures;
  var planCalls = 0;

  @override
  Future<RepositoryPlanState> loadRepositoryPlan(String profileId) async {
    planCalls += 1;
    if (planCalls <= failures) throw _timeout('repository.plan.get');
    return super.loadRepositoryPlan(profileId);
  }
}

/// 카탈로그 읽기가 늘 [error]로 끝나는 서비스.
class _FailingCatalogService extends InventoryFixtureService {
  _FailingCatalogService(this.error);

  final Object error;

  @override
  Future<InventoryCatalogResult> listInventoryItems() async => throw error;
}

void main() {
  group('A4 plan read retry', () {
    testWidgets('a plan read timeout reads again once by itself after 5 s', (
      tester,
    ) async {
      final service = _FlakyPlanService();
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      expect(service.planCalls, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(service.planCalls, 1);
      await tester.pump(inventoryTimeoutRetryDelay);
      await tester.pumpAndSettle();
      expect(service.planCalls, 2);
      expect(controller.usesError, isNull);
    });

    testWidgets('only one automatic retry for the plan read', (tester) async {
      final service = _FlakyPlanService(failures: 5);
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      await tester.pump(inventoryTimeoutRetryDelay * 2);
      await tester.pumpAndSettle();
      expect(service.planCalls, 2);
      await tester.pump(inventoryTimeoutRetryDelay * 3);
      await tester.pumpAndSettle();
      expect(service.planCalls, 2);
    });

    testWidgets('opening the tab again after a failed plan read reads again', (
      tester,
    ) async {
      final service = _FlakyPlanService(failures: 2);
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      await tester.pump(inventoryTimeoutRetryDelay * 2);
      await tester.pumpAndSettle();
      expect(service.planCalls, 2);
      await controller.refreshIfChanged();
      await tester.pumpAndSettle();
      expect(service.planCalls, 3);
    });
  });

  group('A4 Korean failure reasons', () {
    test('timeout and disconnect have Korean reasons, others keep the text', () {
      final timeout = _timeout('planning.inventory.catalog');
      expect(
        inventoryReadFailureReason(timeout, retrying: true),
        '응답이 늦습니다. 5초 뒤 스스로 다시 읽습니다',
      );
      expect(
        inventoryReadFailureReason(timeout),
        '응답이 시간 안에 오지 않았습니다. 다시 읽기를 눌러 주십시오',
      );
      expect(
        inventoryReadFailureReason(BackendDisconnectedException('gone')),
        '백엔드 연결이 끊겼습니다',
      );
      expect(
        inventoryReadFailureReason(StateError('catalog broken')),
        'Bad state: catalog broken',
      );
    });

    testWidgets('the catalog notice carries no English timeout text', (
      tester,
    ) async {
      final service = _FailingCatalogService(
        _timeout('planning.inventory.catalog'),
      );
      addTearDown(service.dispose);
      final controller = InventoryController(service);
      addTearDown(controller.dispose);
      await controller.load();
      expect(
        controller.catalogError,
        '인벤토리 목록을 불러오지 못했습니다: 응답이 늦습니다. 5초 뒤 스스로 다시 읽습니다',
      );
      await tester.pump(inventoryTimeoutRetryDelay);
      await tester.pumpAndSettle();
      expect(
        controller.catalogError,
        '인벤토리 목록을 불러오지 못했습니다: 응답이 시간 안에 오지 않았습니다. 다시 읽기를 눌러 주십시오',
      );
      expect(controller.catalogError, isNot(contains('TimeoutException')));
    });
  });
}
