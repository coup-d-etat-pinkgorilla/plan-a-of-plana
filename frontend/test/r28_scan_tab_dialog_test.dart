// R-28: 스캔 시작이 해상도 때문에 막히면 스캔 탭이 준비 대화상자를 한 번 띄운다. 이 연결이 해상도 준비를 모르면(Mock)
// 안내만 보이고 준비 단추는 없다. 닫은 뒤 같은 차단으로 다시 띄우지 않는다.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ResolutionBlockedService extends MockAppService {
  int starts = 0;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    starts++;
    throw BackendRemoteException(
      code: 'recognition_resolution_not_prepared',
      message: 'not prepared',
      details: const {'width': 1600, 'height': 900},
    );
  }
}

void main() {
  testWidgets('resolution block opens the prepare dialog once', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _ResolutionBlockedService();
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('top-tab-scan')));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<ScanTabPage>(find.byType(ScanTabPage))
        .controller;
    final profiles = await service.listProfiles();
    unawaited(controller.selectProfile(profiles.first));
    await tester.pumpAndSettle();
    controller.chooseTarget('mock-window');
    controller.pickStudent(StudentScanMode.full);
    expect(controller.canStart, isTrue);
    unawaited(controller.startPick());
    await tester.pumpAndSettle();
    expect(service.starts, 1);
    expect(controller.resolutionBlock, isNotNull);
    expect(
      find.byKey(const ValueKey('scan-resolution-dialog')),
      findsOneWidget,
    );
    expect(
      find.text('이 창 크기(1600×900)에 맞는 인식 자료를 먼저 준비해야 합니다'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('scan-resolution-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-resolution-dialog')), findsNothing);
    // 같은 차단이 남아 있어도 다시 띄우지 않는다.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-resolution-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
