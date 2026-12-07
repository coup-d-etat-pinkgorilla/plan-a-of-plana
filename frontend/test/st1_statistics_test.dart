// ST1 통계(사용자 피드백 2026-11-02 2차 G1~G8) — 기능 검수 Mock(`feature-review`) 화면.
//
// - G1 근거 버튼 왼쪽 사선 = `/`(키트 우측 트림, 위 왼쪽 (cut,0) · 아래 왼쪽 (0,h)), 섹션 왼쪽 사선과 같은 방향.
// - G2 근거 요약 이름 글자 = 경기천년제목(값과 같은 서체), 크기 · 색은 그대로(성장 · 공급 근거).
// - G3 seg 줄 맨 오른쪽 칸(기울인 바탕 포함)이 타일 안(1280×720 · 1920×1080).
// - G4 주제 전환: 앞 절반 옛 주제가 아래로 퇴장 · 뒤 절반 새 주제가 아래에서 등장, 끝나면 새 주제만, 연속 클릭은 마지막 주제,
//   애니메이션 끄기면 바로.
// - G5 · G7 · G8 차트 이름 옆 아이콘(C1 · B2 왼쪽, B3 오른쪽), 아이콘 경로가 없는 품목은 이름만.
// - G6 C2 확장 열기 · 닫기(다른 타일 퇴장, 확장 rect, 점 → 아이콘), 애니메이션 끄기면 바로.
// - 1280×720 · 1920×1080 세 주제 · C2 확장 넘침 0.
// 가짜 시간(pump · pumpAndSettle)만 쓴다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/statistics/statistics_history_projection.dart';
import 'package:ba_planner_v7/statistics/statistics_supply_projection.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_view_model.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/skew_controls.dart';
import 'package:ba_planner_v7/ui/kit/stat_chart.dart';
import 'package:ba_planner_v7/ui/pages/statistics_page.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_balance_charts.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_growth_charts.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_history_charts.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_supply_charts.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_topics.dart';
import 'package:ba_planner_v7/ui/statistics/statistics_workspace.dart';
import 'package:ba_planner_v7/ui/studio/statistics_studio_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _reference = Size(2560, 1392);

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _prefix(String prefix, {String suffix = ''}) =>
    find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith(prefix) &&
          key.value.endsWith(suffix);
    });

Future<void> _pump(
  WidgetTester tester,
  Size size, {
  bool reduceMotion = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: Scaffold(
        body: StatisticsPage(service: service, reloadToken: 0, onOpen: (_) {}),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _topic(WidgetTester tester, StatisticsMode mode) async {
  await tester.tap(_key('statistics-topic-${mode.key}'));
  await tester.pumpAndSettle();
}

StatisticsMode _mode(WidgetTester tester) =>
    tester.widget<StatisticsWorkspace>(find.byType(StatisticsWorkspace)).mode;

Offset _motion(WidgetTester tester) {
  final translation = tester
      .widget<Transform>(_key('statistics-topic-motion'))
      .transform
      .getTranslation();
  return Offset(translation.x, translation.y);
}

/// 통계 3섹션 캔버스(콘텐츠 캔버스 좌표 → 화면 좌표의 원점)와 크기.
Rect _canvas(WidgetTester tester) =>
    tester.getRect(find.byType(StatisticsWorkspace));

/// 차트 [key](설계 좌표 [viewBox])의 설계 점 [point] → 화면 점.
Offset _chartPoint(
  WidgetTester tester,
  String key,
  Size viewBox,
  Offset point,
) {
  final rect = tester.getRect(_key(key));
  return rect.topLeft + point * (rect.width / viewBox.width);
}

T _painter<T extends StatChartPainter>(WidgetTester tester, String key) =>
    tester.widget<StatChartFrame>(_key(key)).painter as T;

/// 그래프 하나만 그린다(아이콘 경로가 없는 품목 시험).
Future<void> _chart(WidgetTester tester, Widget chart) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 900, height: 400, child: chart),
      ),
    ),
  ),
);

/// 시험용 품목. 엘리그마(`eligma`)는 UI 아이콘 경로가 없다(XB 공급 대기).
InventoryItemView _item(String key, String name, String category) =>
    InventoryItemView(
      item: InventoryCatalogEntry(
        resourceKey: key,
        itemId: key,
        displayName: name,
        category: category,
        profileId: 'st1',
        orderIndex: 0,
        zeroFillAllowed: false,
        school: null,
        family: null,
        tier: null,
      ),
      order: 0,
      present: true,
      quantity: '5',
    );

// 아이콘 경로가 없는 품목(AS1에서 엘리그마 아이콘이 생겨 해석되지 않는 키로 바꿈).
final _noIcon = _item(
  'unresolved:st1-no-icon',
  '아이콘 없는 품목',
  'unresolved',
);
final _nebra = _item('Item_Icon_Material_Nebra_1', 'Nebra Disk T2', 'oopart');

void main() {
  group('G1 evidence buttons', () {
    testWidgets('left edge is `/` like the evidence section edge', (
      tester,
    ) async {
      await _pump(tester, _reference);
      final canvas = _canvas(tester);
      final points = [
        for (final point in statisticsSectionPolygon(
          canvas.size,
          statisticsEvidenceSectionId,
        ))
          point + canvas.topLeft,
      ];
      // 섹션 왼쪽 사선: 위 왼쪽 points[3] · 아래 왼쪽 points[2], 아래가 왼쪽(`/`).
      expect(points[2].dx, lessThan(points[3].dx));
      for (final key in [
        'statistics-evidence-secondary',
        'statistics-evidence-primary',
      ]) {
        final button = find.descendant(
          of: _key(key),
          matching: find.byType(RailButton),
        );
        expect(button, findsOneWidget, reason: key);
        expect(
          find.descendant(of: _key(key), matching: find.byType(Transform)),
          findsNothing,
          reason: '$key is no longer a mirrored rail',
        );
        final rail = tester.widget<RailButton>(button);
        expect(rail.shape, DiagonalRowVariant.trimRight, reason: key);
        final size = tester.getSize(button);
        final cut = diagonalCutDepth(size.height);
        final path = diagonalRowPath(size, rail.shape);
        // 전: 뒤집은 rail(위 왼쪽 (0,0) → 아래 왼쪽 (cut,h), `\`). 후: 위 왼쪽 (cut,0) → 아래 왼쪽 (0,h), `/`.
        expect(path.contains(Offset(cut * 0.3, size.height * 0.3)), isFalse);
        expect(path.contains(Offset(cut * 0.6, size.height * 0.75)), isTrue);
        expect(path.contains(Offset(size.width - 2, size.height / 2)), isTrue);
        // 섹션 사선과 평행: 버튼 위 · 아래 왼쪽 끝에서 섹션 사선까지 거리가 같다.
        final rect = tester.getRect(button);
        double edge(double y) {
          final t = (y - points[3].dy) / (points[2].dy - points[3].dy);
          return points[3].dx + (points[2].dx - points[3].dx) * t;
        }

        expect(
          rect.left + cut - edge(rect.top),
          closeTo(rect.left - edge(rect.bottom), 0.5),
          reason: key,
        );
      }
    });
  });

  group('G2 evidence summary label face', () {
    testWidgets('growth summary labels use the display face', (tester) async {
      await _pump(tester, _reference);
      final labels = _prefix('statistics-evidence-summary-', suffix: '-label');
      for (var bin = 0; bin < 10 && labels.evaluate().isEmpty; bin++) {
        final slot = StatisticsA1Geometry.barSlot(bin);
        await tester.tapAt(
          _chartPoint(
            tester,
            'statistics-a1-chart',
            statisticsA1ViewBox,
            Offset(slot.center.dx + 1, StatisticsA1Geometry.baseline - 6),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(labels, findsWidgets);
      for (final key in ['level', 'lowest', 'growth']) {
        final label = _key('statistics-evidence-summary-$key-label');
        if (label.evaluate().isEmpty) continue;
        final style = tester.widget<Text>(label).style!;
        expect(style.fontFamily, AppFonts.display, reason: key);
        expect(style.fontSize, AppType.headlineSize, reason: key);
        expect(style.color, AppColors.textMuted, reason: key);
        final value = tester
            .widget<Text>(_key('statistics-evidence-summary-$key-value'))
            .style!;
        expect(value.fontFamily, AppFonts.display);
      }
      expect(_key('statistics-evidence-summary-level-label'), findsOneWidget);
    });

    testWidgets('supply summary labels use the display face', (tester) async {
      await _pump(tester, _reference);
      await _topic(tester, StatisticsMode.inventory);
      final painter = _painter<StatisticsCategoryFillPainter>(
        tester,
        'statistics-b1-chart',
      );
      final band = StatisticsB1Geometry.rowBand(0, painter.rows.length);
      await tester.tapAt(
        _chartPoint(
          tester,
          'statistics-b1-chart',
          statisticsB1ViewBox,
          band.center,
        ),
      );
      await tester.pumpAndSettle();
      final labels = _prefix('statistics-evidence-summary-', suffix: '-label');
      expect(labels, findsWidgets);
      for (final element in labels.evaluate()) {
        final style = (element.widget as Text).style!;
        expect(style.fontFamily, AppFonts.display);
        expect(style.fontSize, AppType.headlineSize);
        expect(style.color, AppColors.textMuted);
      }
    });
  });

  group('G3 seg rows fit their tiles', () {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('rightmost seg cell is inside the tile at $size', (
        tester,
      ) async {
        await _pump(tester, size);
        var checked = 0;
        for (final mode in StatisticsMode.values) {
          await _topic(tester, mode);
          for (final row in mode.rows) {
            for (final tile in row.tiles) {
              if (tile.segments.isEmpty) continue;
              final seg = _key('statistics-tile-${tile.id}-seg');
              final scroll = find.byKey(ValueKey('statistics-tile-${tile.id}'));
              await tester.ensureVisible(scroll);
              await tester.pumpAndSettle();
              expect(seg, findsOneWidget, reason: tile.id);
              final rect = tester.getRect(seg);
              // 기울인 바탕은 상자 오른쪽 위로 높이/tan80/2만큼 나간다(키트 skewBoxPath).
              final painted = rect.right + diagonalCutDepth(rect.height) / 2;
              final clip = tester.getRect(
                find.ancestor(of: seg, matching: find.byType(ClipRect)).first,
              );
              expect(
                painted,
                lessThanOrEqualTo(clip.right + 0.01),
                reason: '${tile.id} at $size',
              );
              final segmented = tester.widget<SkewSegmented<int>>(seg);
              // 가장 긴 라벨 칸도 다 보인다(칸 글자가 줄임 없이 seg 안).
              for (final label in segmented.segments.map((s) => s.label)) {
                final text = find.descendant(
                  of: seg,
                  matching: find.text(label),
                );
                expect(text, findsOneWidget, reason: label);
                expect(
                  tester.getRect(text).right,
                  lessThanOrEqualTo(clip.right),
                  reason: label,
                );
              }
              checked += 1;
            }
          }
        }
        expect(checked, 5);
      });
    }
  });

  group('G4 topic switch', () {
    testWidgets('old topic leaves downward, then the new one enters', (
      tester,
    ) async {
      await _pump(tester, _reference);
      expect(_key('statistics-topic-stage-growth'), findsOneWidget);
      await tester.tap(_key('statistics-topic-inventory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      // 앞 절반: 옛 주제만, 260°(아래)로 빠지는 중.
      expect(_key('statistics-topic-stage-growth'), findsOneWidget);
      expect(_key('statistics-topic-stage-inventory'), findsNothing);
      expect(_motion(tester).dy, greaterThan(0));
      expect(_motion(tester).dx, lessThan(0));
      // 왼쪽 주제 버튼은 바로 바뀐다.
      expect(_mode(tester), StatisticsMode.inventory);
      await tester.pump(const Duration(milliseconds: 360));
      // 뒤 절반: 새 주제만, 아래에서 올라오는 중.
      expect(_key('statistics-topic-stage-growth'), findsNothing);
      expect(_key('statistics-topic-stage-inventory'), findsOneWidget);
      expect(_motion(tester).dy, greaterThan(0));
      final entering = _motion(tester).dy;
      await tester.pump(const Duration(milliseconds: 100));
      expect(_motion(tester).dy, lessThan(entering));
      await tester.pumpAndSettle();
      expect(_key('statistics-topic-stage-inventory'), findsOneWidget);
      expect(_key('statistics-topic-stage-growth'), findsNothing);
      expect(_motion(tester), Offset.zero);
      expect(_key('statistics-tile-B1'), findsOneWidget);
      expect(_key('statistics-tile-A1'), findsNothing);
    });

    testWidgets('rapid clicks keep the last topic', (tester) async {
      await _pump(tester, _reference);
      // 빠지는 중에 두 번 더.
      await tester.tap(_key('statistics-topic-inventory'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(_key('statistics-topic-plan'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(_key('statistics-topic-stage-growth'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(_key('statistics-topic-stage-plan'), findsOneWidget);
      expect(_key('statistics-topic-stage-inventory'), findsNothing);
      expect(_mode(tester), StatisticsMode.plan);
      // 들어오는 중에 다시: 들어오던 주제가 그 자리에서 빠진다(위치가 튀지 않는다).
      await tester.tap(_key('statistics-topic-inventory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(_key('statistics-topic-stage-inventory'), findsOneWidget);
      final before = _motion(tester);
      await tester.tap(_key('statistics-topic-growth'));
      await tester.pump();
      expect(_key('statistics-topic-stage-inventory'), findsOneWidget);
      expect((_motion(tester) - before).distance, lessThan(2));
      await tester.pumpAndSettle();
      expect(_key('statistics-topic-stage-growth'), findsOneWidget);
      expect(_key('statistics-topic-stage-inventory'), findsNothing);
      // 처음 주제로 돌아오면 빠지던 섹션이 되돌아온다.
      await tester.tap(_key('statistics-topic-plan'));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(_key('statistics-topic-growth'));
      await tester.pumpAndSettle();
      expect(_key('statistics-topic-stage-growth'), findsOneWidget);
      expect(_key('statistics-topic-stage-plan'), findsNothing);
      expect(_motion(tester), Offset.zero);
    });

    testWidgets('reduce motion switches at once', (tester) async {
      await _pump(tester, _reference, reduceMotion: true);
      await tester.tap(_key('statistics-topic-plan'));
      await tester.pump();
      expect(_key('statistics-topic-stage-plan'), findsOneWidget);
      expect(_key('statistics-topic-stage-growth'), findsNothing);
      expect(_motion(tester), Offset.zero);
    });
  });

  group('G5 G7 G8 item icons beside names', () {
    testWidgets('C1 icons sit left of the names, no icon means name only', (
      tester,
    ) async {
      await _pump(tester, _reference);
      await _topic(tester, StatisticsMode.plan);
      final rows = _painter<StatisticsBulletPainter>(
        tester,
        'statistics-c1-chart',
      ).rows;
      final chart = tester.getRect(_key('statistics-c1-chart'));
      final scale = chart.width / statisticsC1ViewBox.width;
      var icons = 0;
      for (final (index, row) in rows.indexed) {
        final icon = _key('statistics-c1-icon-${row.key}');
        if (row.iconAsset == null) {
          expect(icon, findsNothing, reason: row.label);
          continue;
        }
        icons += 1;
        expect(icon, findsOneWidget, reason: row.label);
        final rect = tester.getRect(icon);
        final width = statisticsChartTextWidth(
          row.label,
          fontSize: 11.5,
          maxWidth: StatisticsC1Geometry.labelWidthFor(icon: true),
        );
        final nameLeft =
            chart.left + (StatisticsC1Geometry.labelRight - width) * scale;
        expect(rect.right, lessThanOrEqualTo(nameLeft), reason: row.label);
        expect(rect.left, greaterThanOrEqualTo(chart.left), reason: row.label);
        final trackMid =
            chart.top +
            (StatisticsC1Geometry.baselineOf(index) -
                    StatisticsC1Geometry.trackHeight / 2) *
                scale;
        expect(rect.center.dy, closeTo(trackMid, 0.5));
      }
      expect(icons, greaterThan(0));
    });

    testWidgets('B2 icons left of names and B3 icons right of names', (
      tester,
    ) async {
      await _pump(tester, _reference);
      await _topic(tester, StatisticsMode.inventory);
      final bars = _painter<StatisticsBalancePainter>(
        tester,
        'statistics-b2-chart',
      ).bars;
      final b2 = tester.getRect(_key('statistics-b2-chart'));
      final b2Scale = b2.width / statisticsB2ViewBox.width;
      var icons = 0;
      for (final bar in bars) {
        final icon = _key('statistics-b2-icon-${bar.key}');
        if (bar.iconAsset == null) {
          expect(icon, findsNothing, reason: bar.label);
          continue;
        }
        icons += 1;
        final width = statisticsChartTextWidth(
          bar.label,
          fontSize: 11.5,
          maxWidth: StatisticsB2Geometry.labelWidthFor(icon: true),
        );
        expect(
          tester.getRect(icon).right,
          lessThanOrEqualTo(
            b2.left + (StatisticsB2Geometry.labelRight - width) * b2Scale,
          ),
        );
      }
      expect(icons, greaterThan(0));
      final b3Row = _key('statistics-inventory-row-2');
      await tester.ensureVisible(b3Row);
      await tester.pumpAndSettle();
      final panels = _painter<StatisticsResourceTrendPainter>(
        tester,
        'statistics-b3-chart',
      ).panels;
      final b3 = tester.getRect(_key('statistics-b3-chart'));
      final b3Scale = b3.width / statisticsB3ViewBox.width;
      var nameOnly = 0;
      for (final (index, panel) in panels.indexed) {
        final icon = _key('statistics-b3-icon-${panel.key}');
        if (panel.iconAsset == null) {
          nameOnly += 1;
          expect(icon, findsNothing, reason: panel.name);
          continue;
        }
        expect(
          find.descendant(of: b3Row, matching: icon),
          findsOneWidget,
          reason: panel.name,
        );
        final width = statisticsChartTextWidth(
          panel.name,
          fontSize: 11.5,
          fontWeight: AppType.bold,
          maxWidth: StatisticsB3Geometry.nameWidthFor(icon: true),
        );
        final nameRight =
            b3.left +
            (index * StatisticsB3Geometry.panelPitch +
                    StatisticsB3Geometry.nameInset +
                    width) *
                b3Scale;
        final rect = tester.getRect(icon);
        expect(rect.left, greaterThanOrEqualTo(nameRight), reason: panel.name);
        expect(
          rect.right,
          lessThanOrEqualTo(
            b3.left +
                (index * StatisticsB3Geometry.panelPitch +
                        StatisticsB3Geometry.panelWidth) *
                    b3Scale,
          ),
        );
      }
      expect(panels, isNotEmpty);
      // 엘리그마처럼 아이콘 경로가 없는 재화는 이름만이다(데이터에 있으면).
      expect(
        nameOnly + _prefix('statistics-b3-icon-').evaluate().length,
        panels.length,
      );
    });
  });

  group('items without an icon path keep the name only', () {
    testWidgets('C1 row', (tester) async {
      await _chart(
        tester,
        StatisticsBulletChart(
          rows: [_noIcon, _nebra],
          selectedKey: null,
          onResourceSelected: (_) {},
        ),
      );
      final rows = _painter<StatisticsBulletPainter>(
        tester,
        'statistics-c1-chart',
      ).rows;
      expect(rows[0].iconAsset, isNull);
      expect(rows[1].iconAsset, isNotNull);
      expect(_key('statistics-c1-icon-unresolved:st1-no-icon'), findsNothing);
      expect(
        _key('statistics-c1-icon-Item_Icon_Material_Nebra_1'),
        findsOneWidget,
      );
      expect(
        StatisticsC1Geometry.labelWidthFor(icon: false),
        StatisticsC1Geometry.labelMaxWidth,
      );
    });

    testWidgets('B2 row', (tester) async {
      await _chart(
        tester,
        StatisticsBalanceChart(
          rows: [
            StatisticsBalanceRow(view: _noIcon, ratio: -0.5),
            StatisticsBalanceRow(view: _nebra, ratio: -0.25),
          ],
          unknownKinds: 0,
          selectedKey: null,
          onResourceSelected: (_) {},
        ),
      );
      expect(_key('statistics-b2-icon-unresolved:st1-no-icon'), findsNothing);
      expect(
        _key('statistics-b2-icon-Item_Icon_Material_Nebra_1'),
        findsOneWidget,
      );
    });

    testWidgets('B3 panel', (tester) async {
      StatisticsResourceTrend trend(InventoryItemView view) =>
          StatisticsResourceTrend(
            view: view,
            points: [
              StatisticsResourcePoint(at: DateTime(2026, 10, 1), value: 3),
              StatisticsResourcePoint(at: DateTime(2026, 10, 8), value: 5),
            ],
            netChange: 2,
          );
      await _chart(
        tester,
        StatisticsResourceTrendChart(
          trends: StatisticsResourceTrends(
            panels: [trend(_noIcon), trend(_nebra)],
            snapshotCount: 2,
          ),
        ),
      );
      expect(_key('statistics-b3-icon-unresolved:st1-no-icon'), findsNothing);
      expect(
        _key('statistics-b3-icon-Item_Icon_Material_Nebra_1'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('G6 C2 expand', () {
    testWidgets('expand morphs C2 into the middle section and back', (
      tester,
    ) async {
      await _pump(tester, _reference);
      await _topic(tester, StatisticsMode.plan);
      final tile = tester.getRect(_key('statistics-tile-C2'));
      expect(_key('statistics-tile-c2-expanded'), findsNothing);
      expect(_prefix('statistics-c2-icon-'), findsNothing);
      await tester.tap(_key('statistics-tile-c2-expand'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      // 퇴장 구간: 확장 타일은 아직 원래 자리, 다른 타일은 아래로 빠지는 중.
      final expanded = _key('statistics-tile-c2-expanded');
      expect(expanded, findsOneWidget);
      expect(tester.getRect(expanded).topLeft.dx, closeTo(tile.left, 0.5));
      expect(
        tester.getRect(_key('statistics-tile-C1')).top,
        greaterThan(tile.top),
      );
      await tester.pumpAndSettle();
      final canvas = _canvas(tester);
      final target = statisticsC2ExpandedRect(
        canvas.size,
      ).shift(canvas.topLeft);
      final rect = tester.getRect(expanded);
      expect(rect.left, closeTo(target.left, 0.5));
      expect(rect.top, closeTo(target.top, 0.5));
      expect(rect.width, closeTo(target.width, 0.5));
      expect(rect.height, closeTo(target.height, 0.5));
      // 점 → 아이콘(아이콘 경로가 있는 점만).
      final painter =
          tester
                  .widget<StatChartFrame>(
                    find.descendant(
                      of: expanded,
                      matching: _key('statistics-c2-chart'),
                    ),
                  )
                  .painter
              as StatisticsBottleneckPainter;
      expect(painter.icons, 1);
      final withIcon = painter.dots.where((dot) => dot.iconAsset != null);
      expect(withIcon, isNotEmpty);
      for (final dot in painter.dots) {
        expect(
          _key('statistics-c2-icon-${dot.key}'),
          dot.iconAsset == null ? findsNothing : findsOneWidget,
        );
      }
      expect(
        tester
            .widget<TonalButton>(
              find.descendant(
                of: expanded,
                matching: _key('statistics-tile-c2-expand'),
              ),
            )
            .label,
        '축소',
      );
      // 확장에서 아이콘 점을 누르면 근거가 보인다(오른쪽 섹션 그대로).
      final dot = withIcon.first;
      final chart = tester.getRect(
        find.descendant(of: expanded, matching: _key('statistics-c2-chart')),
      );
      final layout = StatisticsC2Layout.at(1);
      await tester.tapAt(
        chart.topLeft +
            dot.center(painter.maxStudents, layout) *
                (chart.width / layout.viewBox.width),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<StatChartFrame>(
              find.descendant(
                of: expanded,
                matching: _key('statistics-c2-chart'),
              ),
            )
            .painter,
        isA<StatisticsBottleneckPainter>().having(
          (p) => p.selectedKey,
          'selected',
          dot.key,
        ),
      );
      // 닫기.
      await tester.tap(
        find.descendant(
          of: expanded,
          matching: _key('statistics-tile-c2-expand'),
        ),
      );
      await tester.pumpAndSettle();
      expect(expanded, findsNothing);
      expect(_prefix('statistics-c2-icon-'), findsNothing);
      expect(tester.getRect(_key('statistics-tile-C2')), tile);
      expect(_key('statistics-tile-c2-expand'), findsOneWidget);
    });

    testWidgets('reduce motion expands and collapses at once', (tester) async {
      await _pump(tester, _reference, reduceMotion: true);
      await _topic(tester, StatisticsMode.plan);
      await tester.tap(_key('statistics-tile-c2-expand'));
      await tester.pump();
      final expanded = _key('statistics-tile-c2-expanded');
      expect(expanded, findsOneWidget);
      final target = statisticsC2ExpandedRect(_canvas(tester).size);
      expect(tester.getRect(expanded).width, closeTo(target.width, 0.5));
      await tester.tap(
        find.descendant(
          of: expanded,
          matching: _key('statistics-tile-c2-expand'),
        ),
      );
      await tester.pump();
      expect(expanded, findsNothing);
    });

    testWidgets('switching topic leaves the expansion', (tester) async {
      await _pump(tester, _reference);
      await _topic(tester, StatisticsMode.plan);
      await tester.tap(_key('statistics-tile-c2-expand'));
      await tester.pumpAndSettle();
      await _topic(tester, StatisticsMode.inventory);
      await _topic(tester, StatisticsMode.plan);
      expect(_key('statistics-tile-c2-expanded'), findsNothing);
      expect(_key('statistics-tile-c2-expand'), findsOneWidget);
    });
  });

  group('no overflow', () {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('three topics and C2 expansion fit $size', (tester) async {
        await _pump(tester, size);
        for (final mode in StatisticsMode.values) {
          await _topic(tester, mode);
          expect(tester.takeException(), isNull, reason: mode.key);
        }
        await tester.tap(_key('statistics-tile-c2-expand'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final rect = tester.getRect(_key('statistics-tile-c2-expanded'));
        final workspace = tester.getRect(find.byType(StatisticsWorkspace));
        expect(workspace.contains(rect.topLeft), isTrue);
        expect(rect.right, lessThanOrEqualTo(workspace.right));
        expect(rect.bottom, lessThanOrEqualTo(workspace.bottom));
      });
    }
  });
}
