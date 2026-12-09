// ㉕-d D3(CF 12-08 21:20): 스캔 탭의 프로필 현재값(state)과 학생 · 아이템 이름 목록을 따로 읽는다 — 목록 하나가 시간 초과여도
// 받은 state는 남고, 같은 계정이 다시 넘어오면 빈 목록만 다시 읽는다. 가짜 서비스, 게임 0 · 백엔드 0.
import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart'
    show RepositoryProfile;
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _Service extends MockAppService {
  int studentCalls = 0;
  int itemCalls = 0;
  int studentFailures = 0;
  int itemFailures = 0;

  @override
  Future<List<StudentCatalogEntry>> listStudents() async {
    studentCalls += 1;
    if (studentFailures > 0) {
      studentFailures -= 1;
      throw TimeoutException('Backend request timed out: students.list');
    }
    return super.listStudents();
  }

  @override
  Future<InventoryCatalogResult> listInventoryItems() async {
    itemCalls += 1;
    if (itemFailures > 0) {
      itemFailures -= 1;
      throw TimeoutException('Backend request timed out: inventory.items.list');
    }
    return super.listInventoryItems();
  }
}

Future<(ScanSessionController, _Service, RepositoryProfile)> _open(
  WidgetTester tester, {
  int studentFailures = 0,
  int itemFailures = 0,
}) async {
  final service = _Service()
    ..studentFailures = studentFailures
    ..itemFailures = itemFailures;
  addTearDown(service.dispose);
  final controller = ScanSessionController(service: service);
  addTearDown(controller.dispose);
  final profiles = await service.listProfiles();
  final profile = profiles.firstWhere(
    (item) => item.selected,
    orElse: () => profiles.first,
  );
  await controller.selectProfile(profile);
  await tester.pump();
  return (controller, service, profile);
}

void main() {
  testWidgets('학생 목록이 시간 초과여도 state와 아이템 목록은 남는다', (tester) async {
    final (controller, service, _) = await _open(tester, studentFailures: 1);
    expect(controller.repositoryState, isNotNull);
    expect(controller.studentCatalog, isEmpty);
    expect(controller.inventoryCatalog, isNotEmpty);
    expect(service.studentCalls, 1);
  });

  testWidgets('같은 계정이 다시 넘어오면 빈 학생 목록만 다시 읽는다', (tester) async {
    final (controller, service, profile) = await _open(
      tester,
      studentFailures: 1,
    );
    final items = service.itemCalls;
    await controller.selectProfile(profile);
    await tester.pump();
    expect(service.studentCalls, 2);
    expect(service.itemCalls, items);
    expect(controller.studentCatalog, isNotEmpty);
    expect(controller.repositoryState, isNotNull);
  });

  testWidgets('아이템 목록만 놓쳤으면 그것만 다시 읽는다', (tester) async {
    final (controller, service, profile) = await _open(tester, itemFailures: 1);
    expect(controller.studentCatalog, isNotEmpty);
    expect(controller.inventoryCatalog, isEmpty);
    final students = service.studentCalls;
    await controller.selectProfile(profile);
    await tester.pump();
    expect(service.studentCalls, students);
    expect(controller.inventoryCatalog, isNotEmpty);
  });

  testWidgets('두 목록이 다 있으면 같은 계정을 다시 넘겨도 목록을 읽지 않는다', (tester) async {
    final (controller, service, profile) = await _open(tester);
    final students = service.studentCalls;
    final items = service.itemCalls;
    await controller.selectProfile(profile);
    await tester.pump();
    expect(service.studentCalls, students);
    expect(service.itemCalls, items);
  });
}
