// R-46(CM 11-26): 1.0은 게임 창 1280×720에서만 스캔한다. 새 막힘 종류 `unsupportedSize`의 문구(일반 · 전체 화면), 대화상자
// 변형(준비 단추 · 진행 줄 없음, '다시 스캔' 늘 켬, 자동 재시작 없음), 기존 두 종류(인식 자료 미준비 · 16:9 아님)는 그대로.
//
// 새 사유의 wire 이름은 XB 계약 대기라 시작 오류로 만들지 않는다 — 대화상자 시험은 R-28 시험(`r28_scan_tab_dialog_test.dart`)처럼
// 가짜 서비스를 쓰되, 차단은 가짜 컨트롤러가 직접 낸다.
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/ui/scan/scan_resolution_prepare.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _sizeText =
    '게임 창 1280×720에서만 스캔합니다. 지금 게임 창은 1920×1080입니다. 게임 설정에서 창 모드 1280×720으로 맞춘 뒤 다시 스캔하세요. '
    '창 크기는 게임 설정에서 고르세요(테두리를 끌지 마세요)';
const _fullscreenText =
    '게임 창 1280×720에서만 스캔합니다. 전체 화면에서는 스캔할 수 없습니다. 게임 설정에서 창 모드 1280×720으로 바꾼 뒤 다시 스캔하세요. '
    '창 크기는 게임 설정에서 고르세요(테두리를 끌지 마세요)';
const _ratioText =
    '게임 창이 16:9가 아닙니다(1276×718). 창 크기는 게임 설정에서 고르세요(테두리를 끌지 마세요). 16:9로 맞춘 뒤 다시 시작하세요';

/// 시험마다 새 인스턴스(대화상자는 같은 차단 인스턴스를 한 번만 띄운다).
ScanResolutionBlock _block(
  ScanResolutionBlockKind kind,
  int width,
  int height, {
  bool fullscreen = false,
}) => ScanResolutionBlock(
  kind,
  AssetPrepareResolution(width, height),
  fullscreen: fullscreen,
);

/// 창 크기별 제목 준비를 아는 가짜 서비스(준비 요청만 기록한다).
class _PreparingService extends MockAppService
    implements AssetInventoryTitlesPreparation {
  final started = <AssetPrepareResolution>[];

  @override
  Future<AssetPrepareJobRef> startInventoryTitlesPreparation(
    AssetPrepareResolution resolution,
  ) async {
    started.add(resolution);
    return AssetPrepareJobRef(
      jobId: 'bafb93c56923472e9473be277ae35cd3',
      generation: 1,
    );
  }
}

/// 차단을 직접 내는 가짜 컨트롤러(다시 스캔 요청은 세기만 한다).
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

Future<_BlockedController> _openTab(
  WidgetTester tester,
  MockAppService service,
) async {
  await tester.binding.setSurfaceSize(const Size(1600, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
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
  return controller;
}

void main() {
  group('wire(XB 계약안 11-26 15:55)', () {
    ScanResolutionBlock? read(Map<String, dynamic>? details) =>
        ScanResolutionBlock.fromError(
          BackendRemoteException(
            code: 'unsupported_scan_resolution',
            message: '원문은 보이지 않는다',
            details: details,
          ),
        );

    test('unsupported_scan_resolution → 1.0 미지원 크기(창 크기 · 전체 화면)', () {
      final windowed = read({
        'width': 1600,
        'height': 900,
        'fullscreen': false,
      })!;
      expect(windowed.kind, ScanResolutionBlockKind.unsupportedSize);
      expect(windowed.size, const AssetPrepareResolution(1600, 900));
      expect(windowed.fullscreen, isFalse);
      expect(
        scanResolutionBlockText(windowed),
        contains('지금 게임 창은 1600×900입니다'),
      );
      final full = read({'width': 1920, 'height': 1080, 'fullscreen': true})!;
      expect(full.fullscreen, isTrue);
      expect(scanResolutionBlockText(full), contains('전체 화면에서는 스캔할 수 없습니다'));
      // 16:9가 아닌 크기도 같은 사유다(비표준 1276×718).
      expect(
        read({'width': 1276, 'height': 718, 'fullscreen': false})!.size,
        const AssetPrepareResolution(1276, 718),
      );
    });

    test('fullscreen null은 판별 못 함 — 일반 안내', () {
      final unknown = read({'width': 1600, 'height': 900, 'fullscreen': null})!;
      expect(unknown.fullscreen, isFalse);
      expect(
        scanResolutionBlockText(unknown),
        contains('지금 게임 창은 1600×900입니다'),
      );
    });

    test('details 꼴이 다르면 차단으로 읽지 않는다', () {
      expect(read({'width': 1600, 'height': 900}), isNull);
      expect(read({'width': 1600, 'height': 900, 'fullscreen': 'no'}), isNull);
      expect(read({'width': 0, 'height': 900, 'fullscreen': false}), isNull);
      expect(
        read({'width': 1600, 'height': 900, 'fullscreen': false, 'x': 1}),
        isNull,
      );
      expect(read(null), isNull);
    });
  });

  group('문구', () {
    test('1.0 미지원 크기: 일반 · 전체 화면', () {
      expect(
        scanResolutionBlockText(
          _block(ScanResolutionBlockKind.unsupportedSize, 1920, 1080),
        ),
        _sizeText,
      );
      expect(
        scanResolutionBlockText(
          _block(
            ScanResolutionBlockKind.unsupportedSize,
            2560,
            1440,
            fullscreen: true,
          ),
        ),
        _fullscreenText,
      );
    });

    test('기존 두 종류 문구는 그대로(전체 화면 값과 상관없다)', () {
      for (final fullscreen in [false, true]) {
        expect(
          scanResolutionBlockText(
            _block(
              ScanResolutionBlockKind.notPrepared,
              1600,
              900,
              fullscreen: fullscreen,
            ),
          ),
          '이 창 크기(1600×900)에 맞는 인식 자료를 먼저 준비해야 합니다',
        );
        expect(
          scanResolutionBlockText(
            _block(
              ScanResolutionBlockKind.unsupportedRatio,
              1276,
              718,
              fullscreen: fullscreen,
            ),
          ),
          _ratioText,
        );
      }
    });

    test('전체 화면 여부는 기본 false이고 같음 · hash에 들어간다', () {
      final plain = _block(ScanResolutionBlockKind.unsupportedSize, 1920, 1080);
      expect(plain.fullscreen, isFalse);
      expect(
        plain,
        _block(ScanResolutionBlockKind.unsupportedSize, 1920, 1080),
      );
      expect(
        plain.hashCode,
        _block(ScanResolutionBlockKind.unsupportedSize, 1920, 1080).hashCode,
      );
      final full = _block(
        ScanResolutionBlockKind.unsupportedSize,
        1920,
        1080,
        fullscreen: true,
      );
      expect(full == plain, isFalse);
    });

    test('기존 시작 오류 두 종의 해석은 그대로(전체 화면 false)', () {
      final missing = ScanResolutionBlock.fromError(
        BackendRemoteException(
          code: 'recognition_resolution_not_prepared',
          message: 'x',
          details: {'width': 1600, 'height': 900},
        ),
      )!;
      expect(missing.kind, ScanResolutionBlockKind.notPrepared);
      expect(missing.fullscreen, isFalse);
      final ratio = ScanResolutionBlock.fromError(
        BackendRemoteException(
          code: 'unsupported_window_aspect_ratio',
          message: 'x',
          details: {'width': 1276, 'height': 718},
        ),
      )!;
      expect(ratio.kind, ScanResolutionBlockKind.unsupportedRatio);
      expect(ratio.fullscreen, isFalse);
    });
  });

  group('패널', () {
    testWidgets('1.0 미지원 크기는 준비를 알아도 준비 단추 · 진행 줄 없이 다시 스캔만 켠다', (
      tester,
    ) async {
      final service = _PreparingService();
      addTearDown(service.dispose);
      final prepare = ScanResolutionPrepareController(service, service);
      addTearDown(prepare.dispose);
      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResolutionPreparePanel(
              block: _block(
                ScanResolutionBlockKind.unsupportedSize,
                1920,
                1080,
              ),
              controller: prepare,
              onRetryScan: () => retried += 1,
            ),
          ),
        ),
      );
      expect(find.text(_sizeText), findsOneWidget);
      expect(_key('scan-resolution-prepare'), findsNothing);
      expect(_key('scan-resolution-progress'), findsNothing);
      expect(_key('scan-resolution-unsupported'), findsNothing);
      final retry = tester.widget<FilledButton>(_key('scan-resolution-retry'));
      expect(retry.onPressed, isNotNull);
      await tester.tap(_key('scan-resolution-retry'));
      expect(retried, 1);
      expect(service.started, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('대화상자', () {
    testWidgets('1.0 미지원 크기: 안내 · 다시 스캔(켜짐) · 닫기만, 자동 재시작 없음', (tester) async {
      final service = _PreparingService();
      final controller = await _openTab(tester, service);
      controller.block(
        _block(ScanResolutionBlockKind.unsupportedSize, 1920, 1080),
      );
      await tester.pumpAndSettle();
      expect(_key('scan-resolution-dialog'), findsOneWidget);
      expect(find.text(_sizeText), findsOneWidget);
      expect(find.text('인식 자료 준비'), findsNothing);
      expect(_key('scan-resolution-prepare'), findsNothing);
      expect(_key('scan-resolution-progress'), findsNothing);
      expect(_key('scan-resolution-unsupported'), findsNothing);
      expect(_key('scan-resolution-close'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(_key('scan-resolution-retry')).onPressed,
        isNotNull,
      );
      // 자동으로 다시 시작하지 않는다(R-28 규칙).
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(controller.retries, 0);
      expect(service.started, isEmpty);
      await tester.tap(_key('scan-resolution-retry'));
      await tester.pumpAndSettle();
      expect(_key('scan-resolution-dialog'), findsNothing);
      expect(controller.retries, 1);
      expect(service.started, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1.0 미지원 크기 · 전체 화면: 전체 화면 문구, 닫으면 다시 스캔하지 않는다', (
      tester,
    ) async {
      final service = _PreparingService();
      final controller = await _openTab(tester, service);
      controller.block(
        _block(
          ScanResolutionBlockKind.unsupportedSize,
          2560,
          1440,
          fullscreen: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_fullscreenText), findsOneWidget);
      expect(_key('scan-resolution-prepare'), findsNothing);
      expect(
        tester.widget<FilledButton>(_key('scan-resolution-retry')).onPressed,
        isNotNull,
      );
      await tester.tap(_key('scan-resolution-close'));
      await tester.pumpAndSettle();
      expect(_key('scan-resolution-dialog'), findsNothing);
      expect(controller.retries, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('회귀: 인식 자료 미준비는 제목 · 준비 단추 · 꺼진 다시 스캔 그대로', (tester) async {
      final service = _PreparingService();
      final controller = await _openTab(tester, service);
      controller.block(_block(ScanResolutionBlockKind.notPrepared, 1600, 900));
      await tester.pumpAndSettle();
      expect(_key('scan-resolution-dialog'), findsOneWidget);
      expect(find.text('인식 자료 준비'), findsOneWidget);
      expect(
        find.text('이 창 크기(1600×900)에 맞는 인식 자료를 먼저 준비해야 합니다'),
        findsOneWidget,
      );
      expect(_key('scan-resolution-prepare'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(_key('scan-resolution-retry')).onPressed,
        isNull,
      );
      await tester.tap(_key('scan-resolution-close'));
      await tester.pumpAndSettle();
      expect(controller.retries, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('회귀: 16:9 아님은 제목 · 안내만(준비 · 다시 스캔 단추 없음)', (tester) async {
      final service = _PreparingService();
      final controller = await _openTab(tester, service);
      controller.block(
        _block(ScanResolutionBlockKind.unsupportedRatio, 1276, 718),
      );
      await tester.pumpAndSettle();
      expect(_key('scan-resolution-dialog'), findsOneWidget);
      expect(find.text('인식 자료 준비'), findsOneWidget);
      expect(find.text(_ratioText), findsOneWidget);
      expect(_key('scan-resolution-prepare'), findsNothing);
      expect(_key('scan-resolution-retry'), findsNothing);
      await tester.tap(_key('scan-resolution-close'));
      await tester.pumpAndSettle();
      expect(controller.retries, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
