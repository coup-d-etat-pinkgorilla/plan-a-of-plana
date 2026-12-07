// K0 키트 모양: 우측 트림 변형(오른쪽 변 수직 · 왼쪽 변 `/`)의 path · hit test, 레일 버튼 기울기, `ItemTile` 수량 글자
// (#28: 경기천년제목 · +10% · 검정 외곽선 · 넘침 없음), 선택 테두리(#29: 학생 탭 카드 선택과 같은 평행사변형 · 색).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart'
    show
        studentGridCardPath,
        studentGridCardSelectionColor,
        studentGridCardSourceSize;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 모든 그림 읽기가 실패하는 asset 묶음(그림 디코드 없이 배치만 본다).
class _MissingAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      throw FlutterError('missing asset $key');
}

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: BAPlannerTheme.dark(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: DefaultAssetBundle(
            bundle: _MissingAssetBundle(),
            child: child,
          ),
        ),
      ),
    ),
  ),
);

/// 사선 변이 `/`인가: 위쪽 끝이 아래쪽 끝보다 오른쪽이다. [leftEdge]면 왼쪽 변, 아니면 오른쪽 변을 본다.
bool _slantsForward(Path path, Size size, {required bool leftEdge}) {
  double edgeX(double y) {
    final xs = [
      for (var x = 0.0; x <= size.width; x += 0.25)
        if (path.contains(Offset(x, y))) x,
    ];
    return leftEdge ? xs.first : xs.last;
  }

  return edgeX(2) > edgeX(size.height - 2);
}

void main() {
  const size = Size(200, 40);
  final cut = diagonalCutDepth(size.height);

  group('우측 트림 path', () {
    test('꼭짓점: (cut,0) (w,0) (w,h) (0,h)', () {
      final path = diagonalRowPath(
        size,
        DiagonalRowVariant.trimRight,
        radius: 0,
      );
      expect(path.getBounds(), Offset.zero & size);
      // 오른쪽 변 수직: 위 · 가운데 · 아래 모두 오른쪽 끝 바로 안이 안쪽이다.
      for (final y in const [0.5, 20.0, 39.5]) {
        expect(
          path.contains(Offset(size.width - 0.5, y)),
          isTrue,
          reason: '$y',
        );
      }
      // 왼쪽 변 `/`: 위는 cut에서, 아래는 0에서 시작한다.
      expect(path.contains(Offset(cut - 0.5, 0.5)), isFalse);
      expect(path.contains(Offset(cut + 0.5, 0.5)), isTrue);
      expect(path.contains(const Offset(0.5, 39.5)), isTrue);
      expect(path.contains(Offset(cut / 2 - 1, 20)), isFalse);
      expect(path.contains(Offset(cut / 2 + 1, 20)), isTrue);
      expect(_slantsForward(path, size, leftEdge: true), isTrue);
    });

    test('rail의 짝: rail은 왼쪽 수직 · 오른쪽 `/`', () {
      final rail = diagonalRowPath(size, DiagonalRowVariant.rail, radius: 0);
      final trim = diagonalRowPath(
        size,
        DiagonalRowVariant.trimRight,
        radius: 0,
      );
      expect(rail.contains(const Offset(0.5, 0.5)), isTrue);
      expect(trim.contains(const Offset(0.5, 0.5)), isFalse);
      expect(rail.contains(Offset(size.width - 0.5, 39.5)), isFalse);
      expect(trim.contains(Offset(size.width - 0.5, 39.5)), isTrue);
      expect(_slantsForward(rail, size, leftEdge: false), isTrue);
    });

    test('키트의 모든 사선 변은 `/`다(거꾸로 기운 `\\` 없음)', () {
      for (final variant in DiagonalRowVariant.values) {
        final path = diagonalRowPath(size, variant);
        if (variant != DiagonalRowVariant.rail) {
          expect(
            _slantsForward(path, size, leftEdge: true),
            isTrue,
            reason: '${variant.name} 왼쪽',
          );
        }
        if (variant != DiagonalRowVariant.trimRight) {
          expect(
            _slantsForward(path, size, leftEdge: false),
            isTrue,
            reason: '${variant.name} 오른쪽',
          );
        }
      }
    });

    test('표시 규칙은 rail과 같고 선택 막대는 오른쪽 수직 변이다', () {
      final rail = DiagonalRowLook.of(
        DiagonalRowVariant.rail,
        mark: DiagonalRowMark.selected,
      );
      final trim = DiagonalRowLook.of(
        DiagonalRowVariant.trimRight,
        mark: DiagonalRowMark.selected,
      );
      expect(trim.leftBar, isNull);
      expect(trim.rightBar, rail.leftBar);
      expect(
        (trim.gradient! as LinearGradient).colors,
        (rail.gradient! as LinearGradient).colors,
      );
      for (final hovered in const [false, true]) {
        expect(
          DiagonalRowLook.of(DiagonalRowVariant.trimRight, hovered: hovered),
          DiagonalRowLook.of(DiagonalRowVariant.rail, hovered: hovered),
        );
      }
      expect(
        DiagonalRowLook.of(
          DiagonalRowVariant.trimRight,
          mark: DiagonalRowMark.blue,
        ),
        DiagonalRowLook.of(DiagonalRowVariant.trimRight),
      );
    });

    testWidgets('hit test가 path를 따른다', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        SizedBox.fromSize(
          size: size,
          child: DiagonalRow(
            key: const ValueKey('trim-row'),
            variant: DiagonalRowVariant.trimRight,
            onTap: () => taps++,
          ),
        ),
      );
      final origin = tester.getTopLeft(find.byKey(const ValueKey('trim-row')));
      await tester.tapAt(origin + const Offset(1, 1));
      expect(taps, 0, reason: '왼쪽 위 삼각형 밖');
      await tester.tapAt(origin + Offset(size.width - 4, size.height - 4));
      expect(taps, 1, reason: '오른쪽 아래(수직 변 안)');
      await tester.tapAt(origin + Offset(6, size.height - 6));
      expect(taps, 2, reason: '왼쪽 아래');
    });
  });

  group('레일 버튼', () {
    testWidgets('기본은 rail, 우측 트림은 같은 path로 자르고 누른다', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        SizedBox(
          width: size.width,
          child: RailButton(
            key: const ValueKey('trim-button'),
            shape: DiagonalRowVariant.trimRight,
            variant: RailButtonVariant.primary,
            height: size.height,
            onPressed: () => taps++,
            child: const Text('시나리오로 저장'),
          ),
        ),
      );
      final clip = tester.widget<ClipPath>(
        find.descendant(
          of: find.byKey(const ValueKey('trim-button')),
          matching: find.byType(ClipPath),
        ),
      );
      expect(
        (clip.clipper! as DiagonalRowClipper).variant,
        DiagonalRowVariant.trimRight,
      );
      final origin = tester.getTopLeft(
        find.byKey(const ValueKey('trim-button')),
      );
      await tester.tapAt(origin + const Offset(1, 1));
      expect(taps, 0);
      await tester.tapAt(origin + Offset(size.width - 4, size.height - 4));
      expect(taps, 1);
      // 글자는 사선 쪽(왼쪽)에 cut+12를 비운다.
      final label = tester.getTopLeft(find.text('시나리오로 저장'));
      expect(label.dx - origin.dx, closeTo(cut + 12, 0.01));

      const plain = RailButton(onPressed: null, child: SizedBox.shrink());
      expect(plain.shape, DiagonalRowVariant.rail);
    });

    test('선택 막대는 수직 변에 그린다', () {
      final look = RailButtonLook.of(RailButtonVariant.selectedPink);
      for (final (shape, barLeft) in [
        (DiagonalRowVariant.rail, 0.0),
        (DiagonalRowVariant.trimRight, size.width - 3),
      ]) {
        final painter = RailButtonPainter(look: look, shape: shape);
        expect(
          (Canvas canvas) => painter.paint(canvas, size),
          paints..rect(rect: Rect.fromLTWH(barLeft, 0, 3, size.height)),
          reason: shape.name,
        );
      }
    });
  });

  group('ItemTile 수량 글자(#28)', () {
    testWidgets('경기천년제목 · 13의 +10% · +20%(K0b) · 검정 외곽선', (tester) async {
      await _pump(tester, const ItemTile(quantity: '12'));
      final text = tester.widget<Text>(find.text('12'));
      expect(text.style!.fontFamily, AppFonts.display);
      expect(text.style!.fontSize, closeTo(13 * 1.1 * 1.2, 1e-9));
      expect(text.style!.color, Colors.white);
      expect(text.style!.shadows, isNull);
      expect(text.maxLines, 1);
      final outline = tester.widget<RichText>(
        find.byKey(const ValueKey('item-tile-quantity-outline')),
      );
      final outlineStyle = outline.text.style!;
      expect(outlineStyle.fontFamily, AppFonts.display);
      expect(outlineStyle.fontSize, text.style!.fontSize);
      expect(outlineStyle.foreground!.style, PaintingStyle.stroke);
      expect(outlineStyle.foreground!.strokeWidth, 3);
      expect(outlineStyle.foreground!.color, Colors.black);
      // 외곽선 층은 같은 글자를 같은 자리에 그린다.
      expect(
        tester.getRect(
          find.byKey(const ValueKey('item-tile-quantity-outline')),
        ),
        tester.getRect(find.text('12')),
      );
      final tile = tester.getRect(find.byType(ItemTile));
      final quantity = tester.getRect(find.text('12'));
      // K0b: 글자는 위 변 기준으로 기울어 아래 오른쪽 끝이 (그려진) 글자 높이 × 기울임 비율만큼 왼쪽에 있다.
      expect(
        tile.right - quantity.right,
        closeTo(5 + quantity.height * itemTileQuantitySlant, 0.01),
      );
      expect(quantity.top - tile.top, closeTo(41, 0.01));
    });

    testWidgets('긴 수량도 칸을 넘지 않는다(축소)', (tester) async {
      await _pump(tester, const ItemTile(quantity: '1,234,567,890'));
      expect(tester.takeException(), isNull);
      final tile = tester.getRect(find.byType(ItemTile));
      final box = find.ancestor(
        of: find.text('1,234,567,890'),
        matching: find.byType(FittedBox),
      );
      final shown = tester.getRect(box);
      expect(shown.left, greaterThanOrEqualTo(tile.left + 4 - 0.01));
      expect(shown.right, lessThanOrEqualTo(tile.right - 5 + 0.01));
      final render = tester.renderObject<RenderBox>(find.text('1,234,567,890'));
      // 글자 자체 폭이 칸보다 넓어 FittedBox가 줄였다.
      expect(render.size.width, greaterThan(shown.width));
    });
  });

  group('선택 테두리(#29)', () {
    test('학생 탭 카드 선택과 같은 원본 · 색 · path', () {
      expect(itemBackgroundSourceSize, studentGridCardSourceSize);
      expect(itemIconSelectionColor, studentGridCardSelectionColor);
      for (final rect in const [
        Rect.fromLTWH(0, 0, 74, 60),
        Rect.fromLTWH(10, 20, 42, 34),
        Rect.fromLTWH(0, 0, 252, 204),
      ]) {
        final item = itemIconOutlinePath(rect);
        final student = studentGridCardPath(rect);
        expect(item.getBounds(), student.getBounds());
        for (var y = rect.top; y <= rect.bottom; y += rect.height / 12) {
          for (var x = rect.left; x <= rect.right; x += rect.width / 24) {
            final point = Offset(x, y);
            expect(
              item.contains(point),
              student.contains(point),
              reason: '$rect $point',
            );
          }
        }
      }
    });

    test('74×60 칸은 80° 평행사변형(왼쪽 위 · 오른쪽 아래가 비어 있다)', () {
      final path = itemIconOutlinePath(Offset.zero & ItemIconSizes.s74);
      final depth = diagonalCutDepth(60);
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(73, 59)), isFalse);
      expect(path.contains(Offset(depth / 2 + 2, 30)), isTrue);
      expect(path.contains(Offset(depth / 2 - 2, 30)), isFalse);
      expect(_slantsForward(path, ItemIconSizes.s74, leftEdge: true), isTrue);
    });

    testWidgets('고른 타일은 칸 모양을 따라 분홍 선만 그린다', (tester) async {
      await _pump(tester, const ItemTile(quantity: '3', selected: true));
      final ring = find.byKey(const ValueKey('item-tile-selection-ring'));
      expect(ring, findsOneWidget);
      expect(tester.getRect(ring), tester.getRect(find.byType(ItemIconTile)));
      final paint = find.descendant(
        of: ring,
        matching: find.byType(CustomPaint),
      );
      expect(
        tester.renderObject(paint),
        paints
          ..path(style: PaintingStyle.stroke, color: itemIconSelectionColor),
      );
      expect(itemIconSelectionWidth(ItemIconSizes.s74), 1.6);
      expect(itemIconSelectionWidth(const Size(252, 204)), closeTo(4.08, 1e-9));

      await _pump(tester, const ItemTile(quantity: '3'));
      expect(ring, findsNothing);
    });
  });
}
