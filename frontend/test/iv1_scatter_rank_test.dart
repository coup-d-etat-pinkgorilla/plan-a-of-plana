// IV1 I8: 오파츠 산점도 순위 눈금 계산(사용자 결정 2026-11-02, 절대 / 순위 토글).
//
// - 평균 순위: 작은 값부터 1..n, 같은 값은 그 순위들의 평균, `(순위 − 1) / (n − 1)`로 0~1.
// - 점 하나 · 모두 같은 값은 가운데 0.5, 빈 목록은 빈 결과.
// - 산점도 자리: 보이는 티어의 점끼리만 순위를 매긴다(티어 토글로 점이 줄면 다시 센다). `pointAt`은 절대 식과 같은 축이다.
import 'package:ba_planner_v7/ui/inventory/inventory_analysis.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_analysis_charts.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_view_model.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:flutter_test/flutter_test.dart';

InventoryOopartPoint _point(
  String key,
  int tier,
  double fulfillment,
  int students,
) {
  final item = InventoryCatalogEntry(
    resourceKey: key,
    itemId: key,
    displayName: key,
    category: 'ooparts',
    profileId: 'iv1',
    orderIndex: 0,
    zeroFillAllowed: true,
    school: null,
    family: 'oopart:$key',
    tier: tier,
  );
  return InventoryOopartPoint(
    view: InventoryItemView(item: item, order: 0, present: true, quantity: '1'),
    tier: tier,
    fulfillment: fulfillment,
    students: students,
    bottleneck: false,
  );
}

void main() {
  group('inventoryAverageRanks', () {
    test('distinct values spread evenly from 0 to 1', () {
      expect(inventoryAverageRanks([0.9, 0.1, 0.5]), [1.0, 0.0, 0.5]);
      expect(inventoryAverageRanks([3, 1, 2, 4]), [
        closeTo(2 / 3, 1e-9),
        0.0,
        closeTo(1 / 3, 1e-9),
        1.0,
      ]);
    });

    test('ties share the average rank', () {
      // 순위 1, (2,3)→2.5, 4 → (r−1)/3.
      expect(inventoryAverageRanks([0.2, 0.5, 0.5, 0.9]), [
        0.0,
        closeTo(0.5, 1e-9),
        closeTo(0.5, 1e-9),
        1.0,
      ]);
      expect(inventoryAverageRanks([1, 1, 2]), [
        closeTo(0.25, 1e-9),
        closeTo(0.25, 1e-9),
        1.0,
      ]);
    });

    test('one point, all equal values and empty input', () {
      expect(inventoryAverageRanks([0.3]), [0.5]);
      expect(inventoryAverageRanks([7, 7, 7, 7]), [0.5, 0.5, 0.5, 0.5]);
      expect(inventoryAverageRanks(const []), isEmpty);
    });
  });

  group('inventoryScatterRankPositions', () {
    InventoryOopartAnalysis analysis(List<InventoryOopartPoint> points) =>
        InventoryOopartAnalysis(
          series: [
            for (final point in points)
              InventoryOopartSeries(
                family: point.view.item.family ?? point.key,
                label: point.key,
                points: [point],
                order: 0,
              ),
          ],
          maxStudents: points.fold(
            0,
            (m, p) => p.students > m ? p.students : m,
          ),
          unknownKinds: 0,
        );

    test('ranks only the visible tiers and recounts when a tier is hidden', () {
      final data = analysis([
        _point('a', 1, 0.1, 9),
        _point('b', 2, 0.4, 1),
        _point('c', 3, 0.9, 5),
        _point('d', 4, 0.6, 5),
      ]);
      final all = inventoryScatterRankPositions(data, {1, 2, 3, 4});
      expect(all['a'], (x: 0.0, y: 1.0));
      expect(all['b']!.x, closeTo(1 / 3, 1e-9));
      expect(all['b']!.y, 0.0);
      // 학생 5명 둘은 평균 순위 2.5 → 0.5.
      expect(all['c']!.y, closeTo(0.5, 1e-9));
      expect(all['d']!.y, closeTo(0.5, 1e-9));
      final three = inventoryScatterRankPositions(data, {1, 2, 3});
      expect(three.keys, unorderedEquals(['a', 'b', 'c']));
      expect(three['c']!.x, 1.0);
      expect(three['c']!.y, closeTo(0.5, 1e-9));
      final one = inventoryScatterRankPositions(data, {4});
      expect(one['d'], (x: 0.5, y: 0.5));
    });

    test('rank 1 paints at pointAt(rank), rank 0 at the absolute point', () {
      final data = analysis([
        _point('a', 1, 0.1, 9),
        _point('b', 2, 0.4, 1),
        _point('c', 3, 0.9, 5),
      ]);
      const tiers = {1, 2, 3};
      for (final geometry in [
        InventoryScatterGeometry.collapsed,
        InventoryScatterGeometry.expanded,
      ]) {
        final ranks = inventoryScatterRankPositions(data, tiers);
        final absolute = InventoryOopartScatterPainter(
          analysis: data,
          tiers: tiers,
          geometry: geometry,
        );
        final ranked = InventoryOopartScatterPainter(
          analysis: data,
          tiers: tiers,
          geometry: geometry,
          rank: 1,
        );
        final half = InventoryOopartScatterPainter(
          analysis: data,
          tiers: tiers,
          geometry: geometry,
          rank: 0.5,
        );
        for (final series in data.series) {
          final point = series.points.single;
          final a = geometry.pointFor(
            point.fulfillment,
            point.students,
            data.maxStudents,
          );
          final r = geometry.pointAt(ranks[point.key]!.x, ranks[point.key]!.y);
          expect(absolute.positionOf(point), a);
          expect(ranked.positionOf(point), r);
          expect(half.positionOf(point), Offset.lerp(a, r, 0.5));
        }
        // 순위 눈금의 가운데(중앙값)는 4분면 점선 자리(아래 변 절반 높이 · 폭 절반)다.
        final middle = geometry.pointAt(0.5, 0.5);
        expect(middle.dy, closeTo(geometry.bottom / 2, 0.05));
      }
    });
  });
}
