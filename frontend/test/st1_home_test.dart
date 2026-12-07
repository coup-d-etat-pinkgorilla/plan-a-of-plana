// ST1 홈(사용자 피드백 2026-11-02 1차 H1~H3).
//
// - H1 메뉴 버튼 마우스 올림 강조선 = 공용 버튼 1px의 2배(2px), 레이아웃은 그대로.
// - H2 홈 메뉴 버튼으로 다른 탭을 열면 열린 창 선택 패널이 왼쪽으로 퇴장하고 닫힌다(사용자 결정 2026-11-03 — 홈 메뉴 버튼만).
//   단독 홈과 셸 안(탭 전환의 당김이 있어도 오른쪽으로 가지 않는다) 모두.
// - H3 창을 연결한 순간 패널 가운데 파동이 생기고 약 600ms 뒤 사라진다. 애니메이션 끄기면 없다.
// - 1280×720 · 1920×1080 홈(패널 열림 포함) 넘침 0.
// 가짜 시간(pump · pumpAndSettle)만 쓴다.
import 'dart:ui' show PointerDeviceKind;

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/home/connect_ripple.dart';
import 'package:ba_planner_v7/ui/pages/home_page.dart';
import 'package:ba_planner_v7/ui/scan/connected_target_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _reference = Size(2560, 1392);

Finder _key(String key) => find.byKey(ValueKey(key));

Finder get _panel => _key('home-connect-panel');

class _Harness {
  final MockAppService service = MockAppService();
  ConnectedTargetController? controller;
  final opened = <AppSection>[];

  void dispose() {
    controller?.dispose();
    service.dispose();
  }

  /// 기준 viewport의 머리글 아래(y=184) 콘텐츠 영역에 홈만 그린다(FE8-e 시험과 같은 틀).
  Widget build({bool reduceMotion = false}) {
    final controller = this.controller ??= ConnectedTargetController.forService(
      service,
      pollInterval: Duration.zero,
    );
    return MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: Scaffold(
        body: Column(
          children: [
            const SizedBox(height: 184),
            Expanded(
              child: HomePage(
                service: service,
                onOpen: opened.add,
                connectedTarget: controller,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<_Harness> _pump(
  WidgetTester tester,
  Size size, {
  bool reduceMotion = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final harness = _Harness();
  addTearDown(harness.dispose);
  await tester.pumpWidget(harness.build(reduceMotion: reduceMotion));
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _openPanel(WidgetTester tester) async {
  await tester.tap(_key('home-menu-scan'));
  await tester.pumpAndSettle();
  expect(_panel, findsOneWidget);
}

void main() {
  // R-98: 1.0에서는 전술대항전으로 들어가는 길(탭 · 홈 카드 · 팝업 칸)이 숨겨진다. 이 파일은 그 길을 연 채로 본다.
  setUpAll(() => debugTacticalArenaOverride = true);
  tearDownAll(() => debugTacticalArenaOverride = null);
  group('H1 menu hover outline', () {
    testWidgets('hover draws a 2px outline without moving the layout', (
      tester,
    ) async {
      await _pump(tester, _reference);
      expect(homeMenuHoverStrokeWidth, 2 * 1.0);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      for (final section in [
        'students',
        'plan',
        'inventory',
        'pvp',
        'statistics',
        'settings',
      ]) {
        final button = _key('home-menu-$section');
        final before = tester.getRect(button);
        await gesture.moveTo(before.center);
        await tester.pump();
        final outline = find.descendant(
          of: _key('home-menu-$section-hover'),
          matching: _key('home-menu-hover-outline'),
        );
        expect(outline, findsOneWidget, reason: section);
        expect(tester.getRect(outline), before, reason: section);
        expect(tester.getRect(button), before, reason: section);
        expect(_key('home-menu-hover-outline'), findsOneWidget);
      }
      await gesture.moveTo(Offset.zero);
      await tester.pump();
      expect(_key('home-menu-hover-outline'), findsNothing);
    });
  });

  group('H2 panel leaves to the left', () {
    testWidgets('menu buttons send the open panel out to the left', (
      tester,
    ) async {
      final harness = await _pump(tester, _reference);
      for (final section in [AppSection.settings, AppSection.students]) {
        await _openPanel(tester);
        final start = tester.getRect(_panel).left;
        await tester.tap(_key('home-menu-${section.name}'));
        expect(harness.opened.last, section);
        var last = start;
        var frames = 0;
        while (_panel.evaluate().isNotEmpty && frames < 40) {
          await tester.pump(const Duration(milliseconds: 16));
          if (_panel.evaluate().isEmpty) break;
          final left = tester.getRect(_panel).left;
          expect(left, lessThanOrEqualTo(last + 0.01), reason: 'frame $frames');
          last = left;
          frames += 1;
        }
        expect(last, lessThan(start));
        await tester.pumpAndSettle();
        // 끝나면 닫힌다(돌아와도 열려 있지 않다).
        expect(_panel, findsNothing);
      }
    });

    testWidgets('inside the shell the panel never moves right first', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(_reference);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService();
      addTearDown(service.dispose);
      await tester.pumpWidget(BAPlannerApp(service: service));
      await tester.pumpAndSettle();
      await _openPanel(tester);
      final start = tester.getRect(_panel).left;
      await tester.tap(_key('home-menu-settings'));
      var last = start;
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (_panel.evaluate().isEmpty) break;
        final left = tester.getRect(_panel).left;
        expect(left, lessThanOrEqualTo(start + 0.01), reason: 'frame $frame');
        last = left;
      }
      expect(last, lessThan(start));
      await tester.pumpAndSettle();
      await tester.tap(_key('top-tab-home'));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
    });

    testWidgets('reduce motion closes the panel at once', (tester) async {
      final harness = await _pump(tester, _reference, reduceMotion: true);
      await _openPanel(tester);
      await tester.tap(_key('home-menu-plan'));
      await tester.pump();
      expect(_panel, findsNothing);
      expect(harness.opened, [AppSection.plan]);
    });

    testWidgets('cancel still leaves to the right', (tester) async {
      await _pump(tester, _reference);
      await _openPanel(tester);
      final start = tester.getRect(_panel).left;
      await tester.tap(_key('home-connect-panel-cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.getRect(_panel).left, greaterThan(start));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
    });
  });

  group('H3 connect ripple', () {
    Future<void> connect(WidgetTester tester) async {
      await tester.tap(_key('home-connect-panel-row-mock-window'));
      await tester.pump();
      await tester.tap(_key('home-connect-panel-use'));
      await tester.pump();
    }

    testWidgets('a ripple spreads from the panel centre once', (tester) async {
      final harness = await _pump(tester, _reference);
      await _openPanel(tester);
      expect(_key('home-connect-ripple'), findsNothing);
      await connect(tester);
      expect(harness.controller!.isConnected, isTrue);
      final ripple = _key('home-connect-ripple');
      expect(ripple, findsOneWidget);
      // 패널 위를 덮고 패널과 같이 움직인다.
      expect(tester.getRect(ripple), tester.getRect(_panel));
      await tester.pump(const Duration(milliseconds: 150));
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: ripple,
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as ConnectRipplePainter;
      expect(painter.progress, inExclusiveRange(0, 1));
      final early = ConnectRipplePainter.radiusAt(
        const Size(719.5, 1018),
        painter.progress,
      );
      await tester.pump(const Duration(milliseconds: 250));
      final later =
          (tester
                      .widget<CustomPaint>(
                        find.descendant(
                          of: ripple,
                          matching: find.byType(CustomPaint),
                        ),
                      )
                      .painter!
                  as ConnectRipplePainter)
              .progress;
      expect(
        ConnectRipplePainter.radiusAt(const Size(719.5, 1018), later),
        greaterThan(early),
      );
      await tester.pump(homeConnectRippleDuration);
      expect(ripple, findsNothing);
      await tester.pumpAndSettle();
      expect(ripple, findsNothing);
    });

    testWidgets('reduce motion shows no ripple', (tester) async {
      final harness = await _pump(tester, _reference, reduceMotion: true);
      await _openPanel(tester);
      await connect(tester);
      expect(harness.controller!.isConnected, isTrue);
      expect(_key('home-connect-ripple'), findsNothing);
      await tester.pumpAndSettle();
      expect(_key('home-connect-ripple'), findsNothing);
    });
  });

  group('no overflow', () {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('home with the panel fits $size', (tester) async {
        await _pump(tester, size);
        expect(tester.takeException(), isNull);
        await _openPanel(tester);
        expect(tester.takeException(), isNull);
        await tester.tap(_key('home-menu-inventory'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
