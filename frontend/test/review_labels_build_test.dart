// 점검 빌드(CM 2026-12-05 12:55): `BA_PLANNER_REVIEW_LABELS`로 만든 배포 빌드는 Ctrl+Shift+D 이름표만 켤 수 있다(개발 상태
// 패널 · Adaptive-Sync는 그대로 숨김). 켜진 동안 오른쪽 클릭이 그 자리 요소 이름을 클립보드에 넣는다. 이 값 없는 배포본은
// 바뀌지 않는다(R-DEV-UI-HIDE — release_dev_ui_hidden_test). 시험은 debug 빌드라 두 override로 흉내 낸다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/debug/debug_label_host.dart';
import 'package:ba_planner_v7/ui/development_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _toggleLabels(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  await tester.pump();
}

Future<void> _click(WidgetTester tester, Offset at, int buttons) async {
  final gesture = await tester.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: buttons,
  );
  await gesture.up();
  await tester.pump();
}

void main() {
  final copied = <String?>[];

  setUp(() {
    copied.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String?);
          }
          return null;
        });
  });

  tearDown(() {
    debugDevelopmentUiOverride = null;
    debugReviewLabelsOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('without the build value a release build stays as it was', () {
    expect(reviewLabelsBuild, isFalse);
    debugDevelopmentUiOverride = false;
    expect(debugLabelsAvailable, isFalse);
    debugReviewLabelsOverride = true;
    expect(debugLabelsAvailable, isTrue);
    expect(developmentUiAvailable, isFalse);
  });

  testWidgets('review build: labels turn on; right click copies the name, left click reaches the app', (
    tester,
  ) async {
    debugDevelopmentUiOverride = false;
    debugReviewLabelsOverride = true;
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DebugLabelHost(
          child: Scaffold(
            body: Center(
              child: SizedBox(
                key: const ValueKey('review-outer'),
                width: 400,
                height: 300,
                child: Center(
                  child: TextButton(
                    key: const ValueKey('review-button'),
                    onPressed: () => taps += 1,
                    child: const Text('button'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _toggleLabels(tester);
    expect(find.text(DebugLabelHost.notice), findsOneWidget);
    expect(find.text(DebugLabelLayer.copyHint), findsOneWidget);

    final button = tester.getCenter(find.byKey(const ValueKey('review-button')));
    await _click(tester, button, kSecondaryMouseButton);
    expect(copied, ['review-button']);
    expect(find.text(DebugLabelLayer.copiedText('review-button')), findsOneWidget);
    expect(taps, 0);

    await _click(tester, const Offset(420, 160), kSecondaryMouseButton);
    expect(copied, ['review-button', 'review-outer']);

    await _click(tester, button, kPrimaryMouseButton);
    expect(taps, 1);
    expect(copied, hasLength(2));

    await _toggleLabels(tester);
    expect(find.text(DebugLabelHost.notice), findsNothing);
    await _click(tester, button, kSecondaryMouseButton);
    expect(copied, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('review build keeps the other development screens hidden', (
    tester,
  ) async {
    debugDevelopmentUiOverride = false;
    debugReviewLabelsOverride = true;
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = MockAppService();
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('top-tab-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-adaptive-sync')), findsNothing);
    await _toggleLabels(tester);
    expect(find.text(DebugLabelHost.notice), findsOneWidget);
    await _toggleLabels(tester);
    expect(tester.takeException(), isNull);
  });
}
