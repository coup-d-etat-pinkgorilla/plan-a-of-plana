// IV1 인벤토리(사용자 피드백 2026-11-02 2차 I1~I11, I6 제외) — 기능 검수 Mock(`feature-review`) 화면.
//
// - I1 정렬 칩은 제목 줄 오른쪽 끝부터(마지막 칩 오른쪽 = 줄 오른쪽).
// - I2 · I3 · I4 상세 줄은 키트 우측 트림(`DiagonalRowVariant.trimRight`), I5 액션은 키트 평행사변형 버튼,
//   I7 "목록" · "아이템" · "계획 요구량" 왼쪽 칸은 좌측 트림(`SkewBox.trimLeft`, 왼쪽 변 수직).
// - I8 산점도 눈금 토글: 기본 절대, 순위로 바꾸면 morph 시간 동안 점이 움직여 순위 자리에 선다. 툴팁은 실제 값.
//   접힘 · 확장 모두. 티어를 끄면 남은 점끼리 다시 센다.
// - I9 S4 부족 상위 마지막 행 아래 여백 = 행 간격(4). 기준 viewport는 시안 자리 그대로.
// - I10 티어 화면 T4 히트맵 확장 열기 · 닫기(다른 섹션 퇴장, 확장 상태 key, 히트맵이 커짐).
// - I11 부족 상위 행의 초상 줄은 슬롯 오른쪽 끝(T5 · S4).
// - 1280×720 · 1920×1080에서 세 모드(목록 · 분석 · 티어) 넘침 0.
// 가짜 시간(pump · pumpAndSettle)만 쓴다.
import 'dart:ui' show PointerDeviceKind;

import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_analysis.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_analysis_charts.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_controller.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_view_model.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/panel_button.dart';
import 'package:ba_planner_v7/ui/kit/portrait_strip.dart';
import 'package:ba_planner_v7/ui/kit/section_morph.dart';
import 'package:ba_planner_v7/ui/kit/skew_box.dart';
import 'package:ba_planner_v7/ui/kit/skew_controls.dart';
import 'package:ba_planner_v7/ui/kit/stat_chart.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/pages/inventory_page.dart';
import 'package:ba_planner_v7/ui/studio/inventory_studio_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _reference = Size(2560, 1392);

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _prefix(String prefix) => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> && key.value.startsWith(prefix);
});

Future<InventoryController> _pump(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  final controller = InventoryController(service);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: InventoryPage(
          service: service,
          controller: controller,
          onOpenPlan: () {},
          onOpenScan: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = _key(key);
  expect(finder, findsOneWidget, reason: key);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// 섹션 polygon(캔버스 = 페이지 전체) 오른쪽 · 왼쪽 변의 y 높이 x.
double _edgeX(List<Offset> polygon, double y, {required bool right}) {
  final points = [...polygon]..sort((a, b) => a.dy.compareTo(b.dy));
  final top = [points[0], points[1]]..sort((a, b) => a.dx.compareTo(b.dx));
  final bottom = [points[2], points[3]]..sort((a, b) => a.dx.compareTo(b.dx));
  final from = right ? top[1] : top[0];
  final to = right ? bottom[1] : bottom[0];
  final t = ((y - from.dy) / (to.dy - from.dy)).clamp(0.0, 1.0);
  return from.dx + (to.dx - from.dx) * t;
}

InventoryOopartScatterPainter _scatter(WidgetTester tester) =>
    tester.widget<StatChartFrame>(_key('inventory-oopart-scatter')).painter
        as InventoryOopartScatterPainter;

DiagonalRow _rowIn(WidgetTester tester, Finder of) =>
    tester.widget<DiagonalRow>(
      find.descendant(of: of, matching: find.byType(DiagonalRow)).first,
    );

/// 초상 줄(그리드 · "…+n" 칩)의 오른쪽 끝.
double _stripRight(WidgetTester tester, Finder row) {
  final parts = [
    ...find
        .descendant(of: row, matching: _key('portrait-strip-grid'))
        .evaluate(),
    ...find
        .descendant(of: row, matching: find.byType(PortraitOverflowChip))
        .evaluate(),
  ];
  expect(parts, isNotEmpty);
  return parts
      .map((element) => tester.getRect(find.byWidget(element.widget)).right)
      .reduce((a, b) => a > b ? a : b);
}

void main() {
  testWidgets('I1 sort chips stack from the right end of the title row', (
    tester,
  ) async {
    await _pump(tester, _reference);
    final canvas = tester.getSize(find.byType(InventoryPage));
    final quad = sectionCanvasElementPolygon(
      canvas,
      inventorySection(inventoryRiskSectionId),
    );
    final top = quad.map((p) => p.dy).reduce((a, b) => a < b ? a : b);
    final titleTop = top + 28;
    final rowRight = _edgeX(quad, titleTop, right: true) - 46;
    final rects = [
      for (final sort in const ['risk', 'fulfillment', 'shortage'])
        tester.getRect(_key('inventory-sort-$sort')),
    ];
    expect(rects.last.right, closeTo(rowRight, 0.5));
    // 왼쪽으로 6씩 쌓인다(순서는 그대로).
    expect(rects[1].left - rects[0].right, closeTo(6, 0.01));
    expect(rects[2].left - rects[1].right, closeTo(6, 0.01));
    await _tap(tester, 'inventory-sort-shortage');
    expect(
      tester.getRect(_key('inventory-sort-shortage')).right,
      closeTo(rowRight, 0.5),
    );
    // 전체 보기 칩도 같은 자리(오른쪽 끝)다.
    await _tap(tester, 'inventory-view-all');
    expect(
      tester.getRect(_key('inventory-all-hide-zero')).right,
      closeTo(rowRight, 0.5),
    );
  });

  testWidgets('I2-I5 detail rows trim right, actions are kit parallelograms', (
    tester,
  ) async {
    await _pump(tester, _reference);
    await tester.tap(_prefix('inventory-row-').first);
    await tester.pumpAndSettle();
    // I3 kv 컨테이너.
    final kv = tester.widget<DiagonalRow>(
      find.ancestor(
        of: _key('inventory-detail-owned'),
        matching: find.byType(DiagonalRow),
      ),
    );
    expect(kv.variant, DiagonalRowVariant.trimRight);
    // I2 사용 학생.
    expect(_prefix('inventory-use-').evaluate(), isNotEmpty);
    for (final element in find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          RegExp(r'^inventory-use-\d+$').hasMatch(key.value);
    }).evaluate()) {
      expect(
        _rowIn(tester, find.byWidget(element.widget)).variant,
        DiagonalRowVariant.trimRight,
      );
    }
    // I4 보충 방법 · 최근 변화.
    final methods = _prefix('inventory-acquisition-method-');
    expect(methods, findsWidgets);
    for (final element in methods.evaluate()) {
      expect(
        _rowIn(tester, find.byWidget(element.widget)).variant,
        DiagonalRowVariant.trimRight,
      );
    }
    final spark = _key('inventory-history-sparkline');
    expect(spark, findsOneWidget);
    expect(_rowIn(tester, spark).variant, DiagonalRowVariant.trimRight);
    // 우측 트림 모양 = 키트 path(오른쪽 수직, 왼쪽 `/`).
    final clipper = tester.widget<ClipPath>(
      find.descendant(of: spark, matching: find.byType(ClipPath)).first,
    );
    final size = tester.getSize(
      find.descendant(of: spark, matching: find.byType(ClipPath)).first,
    );
    final path = clipper.clipper!.getClip(size);
    final kit = diagonalRowPath(size, DiagonalRowVariant.trimRight);
    for (final point in [
      Offset(size.width - 2, size.height - 4),
      Offset(size.width - 2, 4),
      Offset(3, 4),
      Offset(size.width / 2, size.height / 2),
    ]) {
      expect(path.contains(point), kit.contains(point), reason: '$point');
    }
    expect(path.contains(Offset(size.width - 2, size.height - 4)), isTrue);
    // I5 액션 셋.
    for (final key in const [
      'inventory-action-plan',
      'inventory-action-edit',
      'inventory-action-scan',
    ]) {
      expect(
        tester.widget(_key(key)),
        isA<ParallelogramPanelButton>(),
        reason: key,
      );
    }
    expect(
      find.descendant(
        of: _key('inventory-action-plan'),
        matching: find.byType(TonalButton),
      ),
      findsNothing,
    );
    // 같은 폭.
    final widths = [
      for (final key in const ['plan', 'edit', 'scan'])
        tester.getSize(_key('inventory-action-$key')).width,
    ];
    expect(widths[1], closeTo(widths[0], 0.01));
    expect(widths[2], closeTo(widths[0], 0.01));
  });

  testWidgets('I7 left buttons are left-trimmed (vertical left edge)', (
    tester,
  ) async {
    await _pump(tester, _reference);
    SkewSegmented<dynamic> seg(String key) =>
        tester.widget<SkewSegmented<dynamic>>(_key(key));
    List<SkewBox> boxes(String key) => tester
        .widgetList<SkewBox>(
          find.descendant(of: _key(key), matching: find.byType(SkewBox)),
        )
        .toList();
    expect(seg('inventory-mode-list').trimFirstLeft, isTrue);
    expect(seg('inventory-mode-analysis').trimFirstLeft, isFalse);
    expect(boxes('inventory-mode-list').single.trimLeft, isTrue);
    expect(boxes('inventory-mode-analysis').single.trimLeft, isFalse);
    expect(seg('inventory-kind').trimFirstLeft, isTrue);
    final kind = boxes('inventory-kind');
    expect(kind.first.trimLeft, isTrue);
    expect(kind.skip(1).every((box) => !box.trimLeft), isTrue);
    await _tap(tester, 'inventory-mode-analysis');
    expect(seg('inventory-compare-plan').trimFirstLeft, isTrue);
    expect(boxes('inventory-compare-plan').single.trimLeft, isTrue);
    expect(boxes('inventory-compare-theory').single.trimLeft, isFalse);
    // 좌측 트림 바탕: 위 왼쪽 모서리가 채워지고(수직 변), 아래 · 오른쪽 변은 기본 사선과 같다.
    const size = Size(120, 36);
    final half = diagonalCutDepth(size.height) / 2;
    final trimmed = skewBoxPath(size, trimLeft: true);
    final plain = skewBoxPath(size);
    // 위 왼쪽(높이 8): 기본 사선 밖, 좌측 트림은 수직 변 안.
    expect(trimmed.contains(Offset(-half + 1, 8)), isTrue);
    expect(plain.contains(Offset(-half + 1, 8)), isFalse);
    // 오른쪽 변은 같다(아래 오른쪽 모서리 바깥).
    expect(
      trimmed.contains(Offset(size.width + half - 1, size.height - 2)),
      isFalse,
    );
    expect(
      plain.contains(Offset(size.width + half - 1, size.height - 2)),
      isFalse,
    );
    expect(trimmed.getBounds().left, closeTo(plain.getBounds().left, 0.01));
  });

  group('I8 oopart scatter absolute / rank toggle', () {
    Future<void> openAnalysis(WidgetTester tester) async {
      await _tap(tester, 'inventory-mode-analysis');
    }

    void expectRankPositions(WidgetTester tester) {
      final painter = _scatter(tester);
      expect(painter.rank, 1);
      final ranks = inventoryScatterRankPositions(
        painter.analysis,
        painter.tiers,
      );
      expect(painter.visiblePoints(), isNotEmpty);
      for (final (point, center) in painter.visiblePoints()) {
        final rank = ranks[point.key]!;
        expect(
          center,
          painter.geometry.pointAt(rank.x, rank.y),
          reason: point.key,
        );
      }
    }

    testWidgets('default absolute, animated switch, collapsed and expanded', (
      tester,
    ) async {
      final controller = await _pump(tester, _reference);
      await openAnalysis(tester);
      SkewSegmented<dynamic> seg(String key) =>
          tester.widget<SkewSegmented<dynamic>>(_key(key));
      expect(
        seg('inventory-oopart-scatter-scale-absolute').selected,
        InventoryOopartScale.absolute,
      );
      expect(seg('inventory-oopart-scatter-scale-rank').selected, isNull);
      expect(controller.oopartScale, InventoryOopartScale.absolute);
      final before = _scatter(tester);
      expect(before.rank, 0);
      for (final (point, center) in before.visiblePoints()) {
        expect(
          center,
          before.geometry.pointFor(
            point.fulfillment,
            point.students,
            before.analysis.maxStudents,
          ),
        );
      }

      await tester.tap(_key('inventory-oopart-scatter-scale-rank'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final middle = _scatter(tester).rank;
      expect(middle, greaterThan(0));
      expect(middle, lessThan(1));
      await tester.pumpAndSettle();
      expect(controller.oopartScale, InventoryOopartScale.rank);
      expect(
        seg('inventory-oopart-scatter-scale-rank').selected,
        InventoryOopartScale.rank,
      );
      expectRankPositions(tester);

      // 티어를 끄면 남은 점끼리 다시 센다.
      await _tap(tester, 'inventory-oopart-tier-1');
      expect(_scatter(tester).tiers.contains(1), isFalse);
      expectRankPositions(tester);
      await _tap(tester, 'inventory-oopart-tier-1');

      // 확장 산점도에서도 순위 자리다.
      await _tap(tester, 'inventory-oopart-expand');
      expect(_scatter(tester).geometry.progress, 1);
      expectRankPositions(tester);
      // 확장에서 절대로 돌아가면 절대 자리다.
      await _tap(tester, 'inventory-oopart-scatter-scale-absolute');
      final back = _scatter(tester);
      expect(back.rank, 0);
      for (final (point, center) in back.visiblePoints()) {
        expect(
          center,
          back.geometry.pointFor(
            point.fulfillment,
            point.students,
            back.analysis.maxStudents,
          ),
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('tooltip shows the real values at the ranked position', (
      tester,
    ) async {
      await _pump(tester, _reference);
      await openAnalysis(tester);
      await _tap(tester, 'inventory-oopart-scatter-scale-rank');
      final painter = _scatter(tester);
      final (point, center) = painter.visiblePoints().last;
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await gesture.moveTo(
        tester.getTopLeft(_key('inventory-oopart-scatter')) + center,
      );
      await tester.pumpAndSettle();
      final tooltip = find.descendant(
        of: _key('inventory-oopart-tooltip'),
        matching: find.byType(Text),
      );
      expect(tooltip, findsOneWidget);
      final text = tester.widget<Text>(tooltip).data!;
      expect(text, contains('보유율 ${(point.fulfillment * 100).round()}%'));
      expect(text, contains('학생 ${point.students}명'));
      expect(text, contains('T${point.tier}'));
    });
  });

  for (final size in const [_reference, Size(1920, 1080)]) {
    testWidgets('I9 last top-shortage row keeps the row gap at $size', (
      tester,
    ) async {
      await _pump(tester, size);
      await _tap(tester, 'inventory-mode-analysis');
      final canvas = tester.getSize(find.byType(InventoryPage));
      final quad = sectionCanvasElementPolygon(
        canvas,
        inventoryAnalysisSection(inventoryAnalysisTiersSectionId),
      );
      final top = quad.map((p) => p.dy).reduce((a, b) => a < b ? a : b);
      final bottom = quad.map((p) => p.dy).reduce((a, b) => a > b ? a : b);
      final rows = [
        for (var index = 0; index < 3; index++)
          tester.getRect(_key('inventory-top-shortage-$index')),
      ];
      const gap =
          InventoryAnalysisMetrics.topRowPitch -
          InventoryAnalysisMetrics.topRowHeight;
      // 행 간격은 그대로.
      expect(rows[1].top - rows[0].bottom, closeTo(gap, 0.01));
      expect(rows[2].top - rows[1].bottom, closeTo(gap, 0.01));
      if (size == _reference) {
        // 기준 viewport는 시안 자리 그대로(섹션이 넉넉하다).
        expect(
          rows[0].top,
          closeTo(top + InventoryAnalysisMetrics.topRowsTop, 0.01),
        );
        expect(bottom - rows[2].bottom, greaterThan(gap));
      } else {
        // 짧은 섹션: 마지막 행 아래 = 행 간격.
        expect(bottom - rows[2].bottom, closeTo(gap, 0.01), reason: '$size');
      }
      // 히트맵은 부족 상위 묶음 위에 있다.
      expect(
        tester.getRect(_key('inventory-heatmap')).top,
        greaterThanOrEqualTo(top + InventoryAnalysisMetrics.heatmapTop - 0.01),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('I10 tiers oopart heatmap expands and closes like S2', (
    tester,
  ) async {
    final controller = await _pump(tester, _reference);
    await _tap(tester, 'inventory-mode-analysis');
    await _tap(tester, 'inventory-analysis-open-tiers');
    final heatmap = _key('inventory-tiers-heatmap-oopart');
    final collapsed = tester.getRect(heatmap);
    final button = _key('inventory-tiers-heatmap-oopart-expand');
    expect(tester.widget<TonalButton>(button).label, '확장');
    // 같은 버튼 모양(S2 확장 버튼과 같은 높이 · 글자 크기 · 앞 아이콘).
    expect(tester.widget<TonalButton>(button).height, 30);
    expect(tester.widget<TonalButton>(button).leading, isNotNull);
    expect(_key('inventory-tiers-heatmap-oopart-expanded'), findsNothing);

    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    // 퇴장 중: 확장 상태 층이 있고 입력을 받지 않는다.
    expect(_key('inventory-tiers-heatmap-oopart-expanded'), findsOneWidget);
    expect(
      _key('inventory-tiers-opa-exit-inventory-tiers-notes'),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(controller.tiersOopartExpanded, isTrue);
    expect(_key('inventory-tiers-heatmap-oopart-expanded'), findsOneWidget);
    expect(_key('inventory-tiers-heatmap-notes'), findsNothing);
    expect(_key('inventory-tiers-top-0'), findsNothing);
    final expanded = tester.getRect(heatmap);
    expect(expanded.width, greaterThan(collapsed.width * 1.5));
    expect(expanded.height, greaterThanOrEqualTo(collapsed.height));
    expect(tester.widget<TonalButton>(button).label, '축소');

    await _tap(tester, 'inventory-tiers-heatmap-oopart-expand');
    expect(controller.tiersOopartExpanded, isFalse);
    expect(_key('inventory-tiers-heatmap-oopart-expanded'), findsNothing);
    expect(_key('inventory-tiers-heatmap-notes'), findsOneWidget);
    expect(tester.getRect(heatmap), collapsed);

    // 티어 화면을 닫으면 확장도 접힌다.
    await _tap(tester, 'inventory-tiers-heatmap-oopart-expand');
    expect(controller.tiersOopartExpanded, isTrue);
    controller.toggleTiers();
    await tester.pumpAndSettle();
    expect(controller.tiersOopartExpanded, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('I11 top-shortage portraits start from the right end', (
    tester,
  ) async {
    await _pump(tester, _reference);
    await _tap(tester, 'inventory-mode-analysis');
    for (var index = 0; index < 3; index++) {
      final row = _key('inventory-top-shortage-$index');
      // 행 안쪽 오른쪽 여백 14.
      expect(
        _stripRight(tester, row),
        closeTo(tester.getRect(row).right - 14, 0.5),
      );
    }
    await _tap(tester, 'inventory-analysis-open-tiers');
    final rows = find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          RegExp(r'^inventory-tiers-top-\d+$').hasMatch(key.value);
    });
    expect(rows.evaluate().length, greaterThan(1));
    for (final element in rows.evaluate()) {
      final row = find.byWidget(element.widget);
      expect(
        _stripRight(tester, row),
        closeTo(tester.getRect(row).right - 14, 0.5),
        reason: (element.widget.key as ValueKey<String>).value,
      );
      final strip = tester.widget<PortraitStrip>(
        find.descendant(of: row, matching: find.byType(PortraitStrip)),
      );
      expect(strip.slotAlignment, Alignment.centerRight);
    }
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('no overflow in list, analysis and tiers at $size', (
      tester,
    ) async {
      // 작은 창은 일부 조작 자리가 잘리므로 상태는 컨트롤러로 바꾼다(그리는 것만 본다).
      final controller = await _pump(tester, size);
      controller.select(
        controller.board.items
            .firstWhere((view) => view.planned && !view.isCurrency)
            .key,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      controller.setView(InventoryView.all);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      controller.setScreenMode(InventoryScreenMode.analysis);
      controller.setOopartScale(InventoryOopartScale.rank);
      await tester.pumpAndSettle();
      expect(_key('inventory-oopart-scatter'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.setOopartExpanded(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      controller.setOopartExpanded(false);
      await tester.pumpAndSettle();
      controller.toggleTiers();
      await tester.pumpAndSettle();
      expect(_key('inventory-tiers-heatmap-oopart'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.setTiersOopartExpanded(true);
      await tester.pumpAndSettle();
      expect(_key('inventory-tiers-heatmap-oopart-expanded'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
