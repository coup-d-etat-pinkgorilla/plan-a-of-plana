// CM 12-08 02:00 U7 · U8 — 인벤토리 분석 사이드바 '비교 기준' 줄.
//
// - U7: '계획 요구량'(좌측 트림) 칸의 사선 모서리를 자르는 ClipRect가 없다(㉔ FU1이 목록 줄만 고쳤다).
// - M5: 비교 기준 설명은 (i)로 옮기고 이론상 보기를 연다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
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

  testWidgets('M5 비교 기준 도움말을 열고 이론상 보기와 계획을 오간다', (tester) async {
    await _openAnalysis(tester, const Size(1920, 1080));
    final info = find.byKey(const ValueKey('inventory-compare-info'));
    const explanation =
        '보유한 학생은 지금 값부터, 보유하지 않은 학생은 처음부터 셉니다. 인연과 모집은 셈에 넣지 않습니다.';
    expect(find.text(explanation), findsNothing);
    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(find.text(explanation, findRichText: true), findsOneWidget);
    await tester.tap(info);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('inventory-compare-theory')));
    await tester.pumpAndSettle();
    expect(find.text('이론상 · 전 학생 최대'), findsNWidgets(4));
    await tester.tap(find.text('보유 학생 최대'));
    await tester.pumpAndSettle();
    expect(find.text('이론상 · 보유 학생 최대'), findsNWidgets(4));
    await tester.tap(find.byKey(const ValueKey('inventory-compare-plan')));
    await tester.pumpAndSettle();
    expect(find.text('이론상 · 보유 학생 최대'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
