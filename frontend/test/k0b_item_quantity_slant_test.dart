// K0b 아이템 타일 수량 글자(알파-1.3 실기 2026-11-01): 크기 13 × 1.1 × 1.2, 외곽선 층과 흰 글자 층이 같은 기울임
// 변환을 받고(글꼴 이탤릭 아님), 기울기가 칸 외곽 `itemIconOutlinePath` 왼쪽 변과 같은 방향 · 같은 10°이며, 작은 ·
// 기본 · 큰 타일에서 긴 수량도 칸 안에 그려진다. 인벤토리 전체 보기는 1280×720 · 1920×1080에서 넘침이 없다.
import 'dart:math' as math;

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/pages/inventory_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 모든 그림 읽기가 실패하는 asset 묶음(그림 디코드 없이 배치만 본다).
class _MissingAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      throw FlutterError('missing asset $key');
}

/// [side]×[side] 상자에 [ItemTile](74×74)을 같은 비율로 키우거나 줄여 그린다.
Future<void> _pumpTile(
  WidgetTester tester,
  String quantity, {
  double side = 74,
}) => tester.pumpWidget(
  MaterialApp(
    theme: BAPlannerTheme.dark(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: DefaultAssetBundle(
            bundle: _MissingAssetBundle(),
            child: SizedBox.square(
              dimension: side,
              child: FittedBox(child: ItemTile(quantity: quantity)),
            ),
          ),
        ),
      ),
    ),
  ),
);

final _outline = find.byKey(const ValueKey('item-tile-quantity-outline'));

/// 흰 글자 층(외곽선 층이 아닌 [Text] 안의 [RichText]).
Finder _white(String quantity) =>
    find.descendant(of: find.text(quantity), matching: find.byType(RichText));

/// 전역 좌표에서 (0,0) → (0,1)로 가는 방향의 가로 / 세로 비(세로획 기울기). 왼쪽으로 기울면 음수.
double _verticalSlope(Matrix4 m) {
  final a = MatrixUtils.transformPoint(m, Offset.zero);
  final b = MatrixUtils.transformPoint(m, const Offset(0, 1));
  return (b.dx - a.dx) / (b.dy - a.dy);
}

/// 전역 좌표의 세로 배율.
double _verticalScale(Matrix4 m) =>
    (MatrixUtils.transformPoint(m, const Offset(0, 1)) -
            MatrixUtils.transformPoint(m, Offset.zero))
        .dy;

/// [box]가 실제로 그린 영역(기울인 글자 상자의 경계).
Rect _drawn(RenderBox box) =>
    MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);

/// [path] 왼쪽 변(세로 30~70% 구간)의 접선 가로 / 세로 비. 경로 점에서 잰다.
double _leftEdgeSlope(Path path) {
  final bounds = path.getBounds();
  final slopes = <double>[];
  for (final metric in path.computeMetrics()) {
    for (var d = 0.0; d <= metric.length; d += 0.5) {
      final tangent = metric.getTangentForOffset(d)!;
      final p = tangent.position;
      final y = (p.dy - bounds.top) / bounds.height;
      if (p.dx < bounds.center.dx - bounds.width * 0.3 && y > 0.3 && y < 0.7) {
        slopes.add(tangent.vector.dx / tangent.vector.dy);
      }
    }
  }
  expect(slopes, isNotEmpty);
  for (final s in slopes) {
    expect(s, closeTo(slopes.first, 1e-6));
  }
  return slopes.first;
}

/// [tile] 안의 수량 글자 두 층이 칸 안에 그려졌는지: 기울인 글자 상자는 수량 칸(왼쪽 4 · 오른쪽 5 · 위 41 ·
/// 높이 크기 × 1.2) 안, 외곽선(stroke 절반)까지는 74×74 칸 안.
void _expectInsideTile(
  WidgetTester tester,
  Finder tile,
  Finder outline,
  String reason,
) {
  final tileRect = tester.getRect(tile);
  final k = tileRect.width / ItemTile.size.width;
  final slot = Rect.fromLTRB(
    tileRect.left + 4 * k,
    tileRect.top + 41 * k,
    tileRect.right - 5 * k,
    tileRect.top + (41 + itemTileQuantitySize * 1.2) * k,
  );
  final box = tester.renderObject<RenderBox>(outline);
  final drawn = _drawn(box);
  const eps = 0.01;
  expect(drawn.left, greaterThanOrEqualTo(slot.left - eps), reason: reason);
  expect(drawn.right, lessThanOrEqualTo(slot.right + eps), reason: reason);
  expect(drawn.top, greaterThanOrEqualTo(slot.top - eps), reason: reason);
  expect(drawn.bottom, lessThanOrEqualTo(slot.bottom + eps), reason: reason);
  final stroke = drawn.inflate(
    itemTileQuantityOutlineWidth / 2 * _verticalScale(box.getTransformTo(null)),
  );
  expect(
    stroke.left,
    greaterThanOrEqualTo(tileRect.left - eps),
    reason: reason,
  );
  expect(stroke.right, lessThanOrEqualTo(tileRect.right + eps), reason: reason);
  expect(stroke.top, greaterThanOrEqualTo(tileRect.top - eps), reason: reason);
  expect(
    stroke.bottom,
    lessThanOrEqualTo(tileRect.bottom + eps),
    reason: reason,
  );
}

void main() {
  test('크기 = 13 × 1.1 × 1.2, 외곽선 두께 그대로 3', () {
    expect(itemTileQuantitySize, 13 * 1.1 * 1.2);
    expect(itemTileQuantitySize, closeTo(17.16, 1e-9));
    expect(itemTileQuantityStyle.fontSize, itemTileQuantitySize);
    expect(itemTileQuantityOutlineStyle.fontSize, itemTileQuantitySize);
    expect(itemTileQuantityOutlineWidth, 3);
    expect(itemTileQuantityOutlineStyle.foreground!.strokeWidth, 3);
    // 글꼴 이탤릭을 쓰지 않는다(사용자 결정).
    expect(itemTileQuantityStyle.fontStyle, isNot(FontStyle.italic));
    expect(itemTileQuantityOutlineStyle.fontStyle, isNot(FontStyle.italic));
  });

  test('기울기 = 칸 외곽 왼쪽 변(80°, 수직에서 10°, 위가 오른쪽)', () {
    expect(itemTileQuantitySlantDegrees, 10);
    expect(
      math.atan(itemTileQuantitySlant) * 180 / math.pi,
      closeTo(itemTileQuantitySlantDegrees, 1e-9),
    );
    for (final size in const [
      ItemIconSizes.s42,
      ItemIconSizes.s47,
      ItemIconSizes.s52,
      ItemIconSizes.s74,
    ]) {
      final slope = _leftEdgeSlope(itemIconOutlinePath(Offset.zero & size));
      // 아래로 갈수록 왼쪽(위가 오른쪽) = 음수, 크기 = 1 / tan80.
      expect(slope, closeTo(-itemTileQuantitySlant, 1e-6), reason: '$size');
      expect(slope, closeTo(-diagonalCutDepth(1), 1e-6), reason: '$size');
    }
  });

  testWidgets('외곽선 층과 흰 글자 층에 같은 기울임 변환이 걸린다', (tester) async {
    await _pumpTile(tester, '12');
    expect(
      find.byKey(const ValueKey('item-tile-quantity-slant')),
      findsOneWidget,
    );
    final outline = tester.renderObject<RenderBox>(_outline);
    final white = tester.renderObject<RenderBox>(_white('12'));
    final outlineTransform = outline.getTransformTo(null);
    final whiteTransform = white.getTransformTo(null);
    expect(outline, isNot(same(white)));
    expect(outlineTransform, whiteTransform);
    expect(outline.size, white.size);
    expect(
      _verticalSlope(outlineTransform),
      closeTo(-itemTileQuantitySlant, 1e-9),
    );
    // 칸 외곽 path의 왼쪽 변과 같은 기울기.
    final path = itemIconOutlinePath(Offset.zero & ItemIconSizes.s74);
    expect(_verticalSlope(whiteTransform), closeTo(_leftEdgeSlope(path), 1e-6));
    // 두 층 모두 같은 기울임 상자 아래에 있다(하나의 변환).
    for (final layer in [_outline, _white('12')]) {
      expect(
        find.ancestor(
          of: layer,
          matching: find.byKey(const ValueKey('item-tile-quantity-slant')),
        ),
        findsOneWidget,
      );
    }
    // 오른쪽 위 맞춤 그대로: 글자 상자 오른쪽 위 끝은 칸 오른쪽 5 · 위 41.
    final tile = tester.getRect(find.byType(ItemTile));
    final topRight = tester.getTopRight(find.text('12'));
    expect(tile.right - topRight.dx, closeTo(5, 0.01));
    expect(topRight.dy - tile.top, closeTo(41, 0.01));
  });

  testWidgets('작은 · 기본 · 큰 타일에서 긴 수량도 칸 안(축소)', (tester) async {
    for (final side in const [42.0, 74.0, 111.0]) {
      for (final quantity in const [
        '12',
        '—',
        '9,999+',
        '99,999',
        '999.9K',
        '2147.5M',
        '1,234,567,890',
      ]) {
        await _pumpTile(tester, quantity, side: side);
        expect(tester.takeException(), isNull);
        final reason = '$side $quantity';
        _expectInsideTile(tester, find.byType(ItemTile), _outline, reason);
        // 흰 글자 층도 같은 자리.
        expect(
          _drawn(tester.renderObject<RenderBox>(_white(quantity))),
          _drawn(tester.renderObject<RenderBox>(_outline)),
          reason: reason,
        );
      }
      // 가장 긴 수량은 칸 배율보다 더 줄었다(축소로 맞춤).
      final k = side / ItemTile.size.width;
      final box = tester.renderObject<RenderBox>(_outline);
      expect(_verticalScale(box.getTransformTo(null)), lessThan(k));
    }
  });

  for (final viewport in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets(
      '인벤토리 전체 보기 ${viewport.width.toInt()}×${viewport.height.toInt()} '
      '넘침 0 · 수량 칸 안',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        final service = MockAppService();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: InventoryPage(
                service: service,
                onOpenPlan: () {},
                onOpenScan: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('inventory-view-all')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$viewport');
        final outlines = _outline.evaluate().toList();
        expect(outlines, isNotEmpty);
        for (final element in outlines) {
          final outline = find.byElementPredicate((e) => e == element);
          _expectInsideTile(
            tester,
            find.ancestor(of: outline, matching: find.byType(ItemTile)),
            outline,
            '$viewport',
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await service.dispose();
      },
    );
  }
}
