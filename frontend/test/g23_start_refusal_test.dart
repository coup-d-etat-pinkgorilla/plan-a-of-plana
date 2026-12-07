// ㉓(CM 2026-12-05 18:40): 스캔 시작 거절(관리자 권한 · 게임 없음 · 목록 밖 코드 등)은 스캔 탭 고르기 화면과 홈 스캔
// 팝업에 한 줄로 보인다. 그동안은 진행 중 줄에만 그려져 '시작을 눌러도 아무 일도 없는' 것처럼 보였다.
// - 창 크기 · 배율은 대화상자가 따로 보이므로 줄을 더하지 않는다.
// - 다음 시작이 되면 줄은 사라진다. 엔진 `message`(영어 자유 글)는 쓰지 않는다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_error_codes.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/pages/home_page.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

/// 처음 [refusals]번의 시작을 [code]로 거절하고, 그 뒤는 Mock 그대로 시작하는 Mock(계정이 있어야 고르기 화면이 나온다).
class _RefusingMock extends F3dScannedMockAppService {
  _RefusingMock(this.code, {this.refusals = 1, this.details});

  final String code;
  final int refusals;
  final Map<String, dynamic>? details;
  int starts = 0;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    starts += 1;
    if (starts <= refusals) {
      throw BackendRemoteException(
        code: code,
        message: 'C:\\Users\\someone\\secret path',
        retryable: false,
        details: details,
      );
    }
    return super.startScannerSession(
      kind,
      targetId,
      profileId: profileId,
      studentScanMode: studentScanMode,
      inventoryScanProfile: inventoryScanProfile,
    );
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

/// 셸을 띄우고 홈 창 선택 패널로 Mock 창을 연결한다.
Future<void> _connect(WidgetTester tester, MockAppService service) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(_key('home-menu-scan'));
  await tester.pumpAndSettle();
  await tester.tap(_key('home-connect-panel-row-mock-window'));
  await tester.pump();
  await tester.tap(_key('home-connect-panel-use'));
  await tester.pumpAndSettle();
}

/// Mock 스캔 타이머(10 · 20ms)를 끝까지 돌린다.
Future<void> _drainMockScan(WidgetTester tester) async {
  for (var step = 0; step < 5; step++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

/// 스캔 탭에서 학생 1명을 골라 시작한다.
Future<ScanSessionController> _startInScanTab(WidgetTester tester) async {
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-pick-student-single'));
  await tester.pump();
  await tester.tap(_key('scan-pick-start'));
  await tester.pumpAndSettle();
  return _tab(tester).controller;
}

void main() {
  group('스캔 탭 고르기 화면', () {
    testWidgets('관리자 권한 거절은 안내 글 그대로 한 줄', (tester) async {
      await _connect(tester, _RefusingMock('target_elevated'));
      final controller = await _startInScanTab(tester);
      expect(controller.stage, ScanSessionStage.idle);
      expect(
        _text(tester, 'scan-start-refusal'),
        '스캔을 시작하지 못했습니다 — $scannerTargetElevatedText',
      );
      expect(scanStartRefusalFor(controller), _text(tester, 'scan-start-refusal'));
    });

    testWidgets('아는 코드는 끝 사유와 같은 문구 · 모르는 코드는 코드만 · 엔진 글은 쓰지 않는다', (tester) async {
      await _connect(tester, _RefusingMock('target_not_found'));
      await _startInScanTab(tester);
      expect(
        _text(tester, 'scan-start-refusal'),
        '스캔을 시작하지 못했습니다 — 게임 창을 찾지 못했습니다',
      );
      expect(find.textContaining('secret'), findsNothing);
    });

    testWidgets('목록 밖 코드(R-99): 줄이 보이고 다음 시작이 되면 사라진다', (tester) async {
      await _connect(tester, _RefusingMock('mock_unlisted_scanner_error'));
      final controller = await _startInScanTab(tester);
      expect(
        _text(tester, 'scan-start-refusal'),
        '스캔을 시작하지 못했습니다 — 알 수 없는 이유 (mock_unlisted_scanner_error)',
      );
      await tester.tap(_key('scan-pick-start'));
      await tester.pump();
      expect(controller.startRefusal, isNull);
      await _drainMockScan(tester);
      expect(_key('scan-start-refusal'), findsNothing);
    });

    testWidgets('배율 거절은 대화상자만 · 줄은 더하지 않는다', (tester) async {
      await _connect(
        tester,
        _RefusingMock(
          'unsupported_display_scale',
          details: const {
            'dpi': 144,
            'scale_percent': 150,
            'width': 1256,
            'height': 693,
          },
        ),
      );
      final controller = await _startInScanTab(tester);
      expect(controller.resolutionBlock, isNotNull);
      expect(controller.startRefusal, isNull);
      expect(_key('scan-start-refusal'), findsNothing);
    });
  });

  group('홈 스캔 팝업', () {
    testWidgets('팝업 타일로 시작한 스캔이 거절되면 팝업이 다시 열려 거절 줄을 보인다', (tester) async {
      await _connect(tester, _RefusingMock('target_elevated'));
      await tester.tap(_key('home-menu-scan'));
      await tester.pumpAndSettle();
      expect(_key('home-scan-popup'), findsOneWidget);
      await tester.tap(_key('home-scan-popup-tile-student-single'));
      await tester.pumpAndSettle();
      expect(_key('home-scan-popup'), findsOneWidget);
      expect(
        _text(tester, 'home-scan-popup-note'),
        '스캔을 시작하지 못했습니다 — $scannerTargetElevatedText',
      );
      final scan = tester.widget<HomePage>(find.byType(HomePage)).scanSession!;
      expect(scan.stage, ScanSessionStage.idle);
    });

    testWidgets('시작이 되면 팝업은 다시 열리지 않는다', (tester) async {
      await _connect(tester, _RefusingMock('target_elevated', refusals: 0));
      await tester.tap(_key('home-menu-scan'));
      await tester.pumpAndSettle();
      await tester.tap(_key('home-scan-popup-tile-student-single'));
      await _drainMockScan(tester);
      expect(_key('home-scan-popup'), findsNothing);
    });
  });
}
