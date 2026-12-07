// R-13 2단계 ③: 그림 그리드(AssetImageGrid)도 게임 그림이 없으면 회색 판 + 이름 첫 글자를 그린다.
// 읽는 중인 그림 · 게임 그림이 아닌 자산(카드 배경 등)은 자리 표시를 그리지 않는다.
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:ba_planner_v7/ui/widgets/asset_image_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/synthetic_game_art.dart';

const _portrait = 'assets/student_portraits/aru.png';

Path _card4(Rect rect) => Path()
  ..moveTo(rect.left + rect.width * 0.1, rect.top)
  ..lineTo(rect.right, rect.top)
  ..lineTo(rect.right - rect.width * 0.1, rect.bottom)
  ..lineTo(rect.left, rect.bottom)
  ..close();

Widget _grid(GameArtSource source, {String? label, bool clipSibling = true}) =>
    GameArtScope(
      source: source,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 120,
            height: 120,
            child: AssetImageGrid(
              key: const ValueKey('grid'),
              items: [
                if (clipSibling)
                  const AssetImageGridItem(
                    asset: 'assets/no_such_card.png',
                    column: 0,
                    row: 0,
                    clipPathBuilder: _card4,
                  ),
                AssetImageGridItem(
                  asset: _portrait,
                  column: 0,
                  row: 0,
                  scale: 0.98,
                  clipRadiusFraction: 0.12,
                  placeholderLabel: label,
                ),
              ],
            ),
          ),
        ),
      ),
    );

RenderObject _painter(WidgetTester tester) => tester.renderObject(
  find
      .descendant(
        of: find.byKey(const ValueKey('grid')),
        matching: find.byType(CustomPaint),
      )
      .first,
);

void main() {
  testWidgets('missing game art: gray plate in the card shape + initial', (
    tester,
  ) async {
    await tester.pumpWidget(_grid(GameArtScope.fallback, label: '아루'));
    await tester.pump();
    expect(
      _painter(tester),
      paints
        ..path(color: GameImagePlaceholder.plateColor)
        ..paragraph(),
    );
  });

  testWidgets('missing game art without a name: plate only', (tester) async {
    await tester.pumpWidget(_grid(GameArtScope.fallback, clipSibling: false));
    await tester.pump();
    expect(
      _painter(tester),
      paints..rrect(color: GameImagePlaceholder.plateColor),
    );
    expect(_painter(tester), paintsExactlyCountTimes(#drawParagraph, 0));
  });

  testWidgets('a non game-art asset that is missing gets no plate', (
    tester,
  ) async {
    await tester.pumpWidget(
      GameArtScope(
        source: GameArtScope.fallback,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 80,
            height: 80,
            child: AssetImageGrid(
              key: ValueKey('grid'),
              items: [
                AssetImageGridItem(
                  asset: 'assets/no_such_card.png',
                  column: 0,
                  row: 0,
                  placeholderLabel: 'x',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_painter(tester), paintsExactlyCountTimes(#drawPath, 0));
    expect(_painter(tester), paintsExactlyCountTimes(#drawRRect, 0));
  });

  testWidgets('generated art present: the image is drawn, no plate', (
    tester,
  ) async {
    await tester.pumpWidget(_grid(syntheticGameArt, label: '아루'));
    final element = tester.element(find.byKey(const ValueKey('grid')));
    await tester.runAsync(
      () => precacheImage(
        SyntheticGameArtImage(_portrait, const Size(1, 1)),
        element,
      ),
    );
    for (var round = 0; round < 5; round++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(_painter(tester), paints..drawImageRect());
    expect(_painter(tester), paintsExactlyCountTimes(#drawPath, 0));
    expect(_painter(tester), paintsExactlyCountTimes(#drawParagraph, 0));
  });

  test('the plate color and initial match GameImagePlaceholder', () {
    expect(GameImagePlaceholder.initialOf(' 아루 '), '아');
    expect(GameImagePlaceholder.initialOf(null), isNull);
  });
}
