// R-41 F5 회귀: 홈에서 연결 → 학생 탭 → 홈 탭 → '스캔' 누름 → 스캔 팝업이 열려야 한다.
// 원인: 팝업이 열린 채 숨기면(_hidePopup) 연출 값이 1에 남아, 다음 열기의 forward(from: 0)이 낸 dismissed 알림이
// 방금 연 팝업을 다시 숨겼다. 고침: _hidePopup이 연출을 0으로 되돌린다(home_page.dart).
// F5-d가 재현 순서, F5-e는 같은 경로의 다른 입구(머리글 연결 칩), F5-a · b · c는 다른 순서의 회귀다.
// Mock 셸(BAPlannerApp + MockAppService)만 쓴다. 실제 게임 · 사용자 폴더 0.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Finder get _popup => find.byKey(const ValueKey('home-scan-popup'));
Finder get _featured => find.byKey(const ValueKey('home-menu-scan'));

Future<void> _connectInShell(WidgetTester tester, {bool settle = true}) async {
  await tester.binding.setSurfaceSize(const Size(1920, 1080));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: MockAppService()));
  await tester.pumpAndSettle();
  await tester.tap(_featured);
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(const ValueKey('home-connect-panel-row-mock-window')),
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('home-connect-panel-use')));
  if (settle) {
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _featured, matching: find.text('스캔')),
      findsOneWidget,
    );
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _tapTab(WidgetTester tester, String section) async {
  await tester.tap(find.byKey(ValueKey('top-tab-$section')));
  await tester.pumpAndSettle();
}

Future<void> _openPopupOnHome(WidgetTester tester) async {
  await tester.tap(_featured);
  await tester.pumpAndSettle();
  expect(_popup, findsOneWidget, reason: 'popup opens on home');
}

void main() {
  testWidgets('F5-a: connect -> students tab (header) -> home tab -> scan', (
    tester,
  ) async {
    await _connectInShell(tester);
    await _openPopupOnHome(tester);
    // 팝업 가운데가 scrim 가운데를 덮으므로 Esc로 닫는다(KitOverlayEscape).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_popup, findsNothing);

    await _tapTab(tester, 'students');
    await _tapTab(tester, 'home');
    await tester.tap(_featured);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
  });

  testWidgets('F5-b: connect -> students (home menu button) -> home -> scan', (
    tester,
  ) async {
    await _connectInShell(tester);
    await tester.tap(find.byKey(const ValueKey('home-menu-students')));
    await tester.pumpAndSettle();
    await _tapTab(tester, 'home');
    await tester.tap(_featured);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
  });

  testWidgets('F5-c: connect, leave to students before the swap settles', (
    tester,
  ) async {
    await _connectInShell(tester, settle: false);
    await _tapTab(tester, 'students');
    await _tapTab(tester, 'home');
    await tester.tap(_featured);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
  });

  testWidgets('F5-d: popup open -> students tab -> home tab -> scan', (
    tester,
  ) async {
    await _connectInShell(tester);
    await _openPopupOnHome(tester);
    // 팝업이 열린 채 머리글 탭으로 학생 탭에 간다(셸이 홈을 오프스테이지로 — didChangeDependencies가 팝업을 숨긴다).
    await _tapTab(tester, 'students');
    await _tapTab(tester, 'home');
    expect(_popup, findsNothing, reason: 'popup does not reopen by itself');
    await tester.tap(_featured);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
    // 두 번째 왕복도 같다(연출 값이 다시 남지 않는다).
    await _tapTab(tester, 'students');
    await _tapTab(tester, 'home');
    await tester.tap(_featured);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
  });

  testWidgets('F5-e: popup open -> header connection chip -> cancel -> scan', (
    tester,
  ) async {
    await _connectInShell(tester);
    await _openPopupOnHome(tester);
    // 머리글 연결 칩(openTargetPickerRequest)도 _hidePopup을 부른다.
    await tester.tap(
      find.byKey(const ValueKey('header-connection-chip-button')),
    );
    await tester.pumpAndSettle();
    expect(_popup, findsNothing);
    expect(find.byKey(const ValueKey('home-connect-panel')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-connect-panel-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(_featured);
    await tester.pumpAndSettle();
    expect(_popup, findsOneWidget);
  });
}
