// R-101(CM 2026-12-04 19:15 · 20:50): 1.0은 게임 창이 놓인 모니터의 배율 100%에서만 스캔한다. 백엔드(MMC)는 배율이
// 다르면 스캔 시작에서 `unsupported_display_scale`(details `dpi` · `scale_percent` · `width` · `height`)로 거절한다 — 창 크기
// 검사보다 먼저 · 입력 0. 프런트는 그 코드를 아는 목록에 두고(R-99 — 끊지 않음), 창 크기 안내와 같은 대화상자에 배율
// 안내 · '다시 스캔' · '닫기'만 보인다(준비 없음). details 꼴이 다르면 대화상자 없이 시작 거절 각주가 같은 안내를 보인다.
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_error_codes.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_resolution_prepare.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _text150 =
    'Windows 디스플레이 배율이 150%입니다. 스캔은 100%에서만 됩니다. 설정 → 시스템 → 디스플레이 → 배율을 100%로 '
    '바꾸거나, 게임 창을 배율 100%인 모니터로 옮긴 뒤 다시 시작하세요. 창 크기는 게임 설정에서 고르세요(테두리를 끌지 마세요). '
    '앱 화면은 배율과 상관없이 쓸 수 있습니다.';

BackendRemoteException _refused(Object? details) => BackendRemoteException(
  code: 'unsupported_display_scale',
  message: "set the game monitor's display scale to 100%",
  details: details is Map<String, dynamic> ? details : null,
);

class _BlockedController extends ScanSessionController {
  _BlockedController(MockAppService service) : super(service: service);

  ScanResolutionBlock? _block;
  int retries = 0;

  @override
  ScanResolutionBlock? get resolutionBlock => _block;

  void block(ScanResolutionBlock value) {
    _block = value;
    notifyListeners();
  }

  @override
  Future<void> retryAfterResolutionPrepared() async {
    retries += 1;
    _block = null;
    notifyListeners();
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  test('the code is known to every scanner method and has one Korean notice', () {
    expect(scannerBackendErrorCodes, contains('unsupported_display_scale'));
    expect(
      PlanningProtocolClient.knownErrorCodes('scanner.session.start'),
      contains('unsupported_display_scale'),
    );
    expect(scannerDisplayScaleText(150), _text150);
    expect(scannerDisplayScaleText(null), startsWith('Windows 디스플레이 배율이 100%가 아닙니다. 스캔은 100%에서만'));
    expect(scanEndCodeText('unsupported_display_scale'), scannerDisplayScaleText(null));
  });

  test('wire: MMC details become a scale block; a bad shape gives none', () {
    final block = ScanResolutionBlock.fromError(
      _refused({'dpi': 144, 'scale_percent': 150, 'width': 1256, 'height': 693}),
    )!;
    expect(block.kind, ScanResolutionBlockKind.unsupportedScale);
    expect(block.scalePercent, 150);
    expect(block.size, const AssetPrepareResolution(1256, 693));
    expect(scanResolutionBlockText(block), _text150);
    for (final bad in <Object?>[
      null,
      {'dpi': 144, 'width': 1256, 'height': 693},
      {'dpi': 144, 'scale_percent': '150', 'width': 1256, 'height': 693},
      {'dpi': 144, 'scale_percent': 150, 'width': 0, 'height': 693},
    ]) {
      expect(ScanResolutionBlock.fromError(_refused(bad)), isNull, reason: '$bad');
    }
  });

  test('the start note shows the notice, with the scale when it can read it', () {
    expect(
      scanStartErrorText(
        _refused({'dpi': 192, 'scale_percent': 200, 'width': 1217, 'height': 658}),
      ),
      scannerDisplayScaleText(200),
    );
    expect(scanStartErrorText(_refused(null)), scannerDisplayScaleText(null));
  });

  testWidgets('the dialog shows the notice, retry and close only, and does not restart by itself', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = MockAppService();
    addTearDown(service.dispose);
    final controller = _BlockedController(service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScanTabPage(
            service: service,
            controller: controller,
            onCandidateHandoff: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.block(
      const ScanResolutionBlock(
        ScanResolutionBlockKind.unsupportedScale,
        AssetPrepareResolution(1256, 693),
        scalePercent: 150,
      ),
    );
    await tester.pumpAndSettle();
    expect(_key('scan-resolution-dialog'), findsOneWidget);
    expect(find.text(_text150), findsOneWidget);
    expect(find.text('인식 자료 준비'), findsNothing);
    expect(_key('scan-resolution-prepare'), findsNothing);
    expect(_key('scan-resolution-progress'), findsNothing);
    expect(_key('scan-resolution-close'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(controller.retries, 0);
    await tester.tap(_key('scan-resolution-retry'));
    await tester.pumpAndSettle();
    expect(_key('scan-resolution-dialog'), findsNothing);
    expect(controller.retries, 1);
    expect(tester.takeException(), isNull);
  });
}
