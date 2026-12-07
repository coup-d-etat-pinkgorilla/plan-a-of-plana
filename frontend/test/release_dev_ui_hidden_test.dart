// R-DEV-UI-HIDE(사용자 결정 2026-11-24 22:14): 배포본(release 빌드)에서는 Ctrl+Shift+D 이름표와 설정 '고급 진단'의
// Adaptive-Sync 진입을 뺀다. 진단 복사는 남긴다. 시험은 debug 빌드라 [debugDevelopmentUiOverride]로 배포본을 흉내 낸다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/debug/debug_label_host.dart';
import 'package:ba_planner_v7/ui/development_ui.dart';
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

Widget _labelHost() => const MaterialApp(
  home: DebugLabelHost(child: Scaffold(body: Text('page'))),
);

Future<void> _openSettings(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1600, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockAppService();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('top-tab-settings')));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => debugDevelopmentUiOverride = null);

  test('the default follows the build kind (tests run in debug)', () {
    expect(developmentUiAvailable, isTrue);
  });

  testWidgets('release: Ctrl+Shift+D does not turn on the labels', (
    tester,
  ) async {
    debugDevelopmentUiOverride = false;
    await tester.pumpWidget(_labelHost());
    await _toggleLabels(tester);
    expect(find.text(DebugLabelHost.notice), findsNothing);
  });

  testWidgets('development run: Ctrl+Shift+D still turns on the labels', (
    tester,
  ) async {
    debugDevelopmentUiOverride = true;
    await tester.pumpWidget(_labelHost());
    await _toggleLabels(tester);
    expect(find.text(DebugLabelHost.notice), findsOneWidget);
    await _toggleLabels(tester);
  });

  testWidgets('release: settings keeps diagnostics copy but no Adaptive-Sync', (
    tester,
  ) async {
    debugDevelopmentUiOverride = false;
    await _openSettings(tester);
    expect(find.byKey(const ValueKey('settings-adaptive-sync')), findsNothing);
    expect(find.text('Adaptive-Sync'), findsNothing);
    expect(find.text('진단 복사'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('development run: settings shows Adaptive-Sync', (tester) async {
    debugDevelopmentUiOverride = true;
    await _openSettings(tester);
    expect(find.byKey(const ValueKey('settings-adaptive-sync')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
