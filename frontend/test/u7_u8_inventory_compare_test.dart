// CM 12-08 02:00 U7 · U8 — 인벤토리 분석 사이드바 '비교 기준' 줄.
//
// - U7: '계획 요구량'(좌측 트림) 칸의 사선 모서리를 자르는 ClipRect가 없다(㉔ FU1이 목록 줄만 고쳤다).
// - U8: '이론상 전체 요구량'은 FD-097로 일부러 꺼 둔 칸이다 — 꺼진 채로 두고, 마우스를 올리면 까닭이 보인다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_workspace.dart';
import 'package:ba_planner_v7/ui/kit/skew_controls.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _openAnalysis(WidgetTester tester, Size window) async {
  final service = MockAppService(fullStudentCatalog: true);
  addTearDown(service.dispose);
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('top-tab-inventory')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('inventory-mode-analysis')));
  await tester.pumpAndSettle();
}

void main() {
  for (final window in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('$window: U7 비교 기준 칸의 사선 모서리를 자르지 않는다', (tester) async {
      await _openAnalysis(tester, window);
      for (final key in const [
        'inventory-compare-plan',
        'inventory-compare-theory',
      ]) {
        final seg = find.byKey(ValueKey(key));
        expect(seg, findsOneWidget, reason: key);
        final shape = tester.getRect(seg);
        for (final clip
            in find
                .ancestor(of: seg, matching: find.byType(ClipRect))
                .evaluate()) {
          final box = clip.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          // 사선 모서리(칸 높이의 tan 10° ≈ 0.18배)까지 자리 안이어야 한다.
          expect(
            rect.left,
            lessThanOrEqualTo(shape.left - shape.height * 0.17),
            reason: '$key clip $rect shape $shape',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('U8 이론상 전체 요구량: 꺼진 채 까닭이 보인다', (tester) async {
    await _openAnalysis(tester, const Size(1920, 1080));
    final theory = tester.widget<SkewSegmented<String>>(
      find.byKey(const ValueKey('inventory-compare-theory')),
    );
    expect(theory.onChanged, isNull);
    final tip = tester.widget<Tooltip>(
      find.byKey(const ValueKey('inventory-compare-theory-reason')),
    );
    expect(tip.message, inventoryCompareTheoryReason);
    expect(inventoryCompareTheoryReason, contains('이론상 전체 요구량'));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(gesture.removePointer);
    await gesture.addPointer(location: Offset.zero);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('inventory-compare-theory'))),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(inventoryCompareTheoryReason), findsOneWidget);
    await gesture.moveTo(Offset.zero);
    await tester.pumpAndSettle();
  });
}
