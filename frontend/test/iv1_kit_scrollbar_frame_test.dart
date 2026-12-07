// IV1 키트 사선 스크롤바 외곽 틀(사용자 피드백 2026-11-02 P11 · C8 · A7, 사용자 결정: 모양 선택 · 기본 끔).
//
// - 기본(틀 없음)은 IV1 이전과 같다: 틀 · 틀 자르기 위젯이 없다.
// - 틀을 켜면 스크롤 영역 전체를 감싸는 틀 하나(`-diagonal-scrollbar-frame`)가 child 뒤에 있고, 포그는 틀 모양으로
//   잘린다(`-fog-frame-clip`, 바깥 삼각형 자리는 비고 안쪽은 남는다).
// - 드래그 영역도 틀 모양으로 잘린다: 레일 위를 끌면 스크롤되고, 틀 밖 오른쪽 아래 모서리에서는 스크롤바가 받지 않는다.
// - 모양: `frameFor(translate)` = 평행사변형, `frameFor(resize)` = rail(왼쪽 수직), trimRight = 오른쪽 수직.
// 사용처(키트 사용처 = DiagonalScrollViewport) 하나로 확인한다. 실제 화면 사용처는 기본 꺼짐이라 각 사용처 slice가 켠다.
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scroll_viewport.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _size = Size(420, 300);

Widget _viewport({
  DiagonalScrollbarFrame frame = DiagonalScrollbarFrame.none,
  DiagonalScrollMode mode = DiagonalScrollMode.translate,
  ScrollController? controller,
}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(
        size: _size,
        child: DiagonalScrollViewport(
          keyPrefix: 'iv1',
          controller: controller,
          mode: mode,
          frame: frame,
          itemCount: 30,
          itemHeight: (_) => 40,
          itemBuilder: (context, index) =>
              ColoredBox(color: Colors.blueGrey, child: Text('row $index')),
        ),
      ),
    ),
  ),
);

void main() {
  test('frame shapes follow the row edges', () {
    expect(
      DiagonalScrollViewport.frameFor(DiagonalScrollMode.translate),
      DiagonalScrollbarFrame.parallelogram,
    );
    expect(
      DiagonalScrollViewport.frameFor(DiagonalScrollMode.resize),
      DiagonalScrollbarFrame.rail,
    );
    final cut = diagonalCutDepth(_size.height);
    final topLeft = const Offset(3, 3);
    final bottomRight = Offset(_size.width - 3, _size.height - 3);
    final parallelogram = diagonalScrollbarFramePath(
      _size,
      DiagonalScrollbarFrame.parallelogram,
    )!;
    expect(parallelogram.contains(topLeft), isFalse);
    expect(parallelogram.contains(bottomRight), isFalse);
    expect(parallelogram.contains(Offset(cut + 10, 10)), isTrue);
    final rail = diagonalScrollbarFramePath(
      _size,
      DiagonalScrollbarFrame.rail,
    )!;
    expect(rail.contains(topLeft), isTrue);
    expect(rail.contains(bottomRight), isFalse);
    final trim = diagonalScrollbarFramePath(
      _size,
      DiagonalScrollbarFrame.trimRight,
    )!;
    expect(trim.contains(topLeft), isFalse);
    expect(trim.contains(bottomRight), isTrue);
    expect(
      diagonalScrollbarFramePath(_size, DiagonalScrollbarFrame.none),
      isNull,
    );
  });

  testWidgets('default has no frame (unchanged behaviour)', (tester) async {
    await tester.pumpWidget(_viewport());
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('iv1-diagonal-scrollbar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('iv1-diagonal-scrollbar-frame')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('iv1-fog-frame-clip')), findsNothing);
  });

  testWidgets('frame wraps the scroll area and clips the fog', (tester) async {
    await tester.pumpWidget(
      _viewport(frame: DiagonalScrollbarFrame.parallelogram),
    );
    await tester.pumpAndSettle();
    final frame = find.byKey(const ValueKey('iv1-diagonal-scrollbar-frame'));
    expect(frame, findsOneWidget);
    expect(tester.getRect(frame), Offset.zero & _size);
    expect(
      (tester.widget<CustomPaint>(frame).painter!
              as DiagonalScrollbarFramePainter)
          .frame,
      DiagonalScrollbarFrame.parallelogram,
    );
    // 틀은 스크롤바 Stack의 첫 자식(스크롤 내용보다 먼저 그림)이다.
    final stack = tester.widget<Stack>(
      find
          .descendant(
            of: find.byType(DiagonalScrollbar),
            matching: find.byType(Stack),
          )
          .first,
    );
    expect(
      find.descendant(of: find.byWidget(stack.children.first), matching: frame),
      findsOneWidget,
    );
    expect(stack.children[1].key, const ValueKey('iv1-scroll'));

    // 아래 포그가 보이고(맨 위라 위 포그는 없다) 틀 모양으로 잘린다.
    final clip = find.byKey(const ValueKey('iv1-fog-frame-clip'));
    expect(clip, findsOneWidget);
    expect(
      find.descendant(
        of: clip,
        matching: find.byKey(const ValueKey('iv1-fog')),
      ),
      findsOneWidget,
    );
    final clipPath = tester.widget<ClipPath>(clip).clipper!.getClip(_size);
    expect(
      clipPath.contains(Offset(_size.width - 2, _size.height - 2)),
      isFalse,
    );
    expect(
      clipPath.contains(Offset(_size.width / 2, _size.height - 4)),
      isTrue,
    );
  });

  testWidgets('drag area is clipped to the frame', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _viewport(
        frame: DiagonalScrollbarFrame.parallelogram,
        controller: controller,
      ),
    );
    await tester.pumpAndSettle();
    final drag = find.byKey(const ValueKey('iv1-diagonal-scrollbar-drag'));
    expect(drag, findsOneWidget);
    expect(
      find.ancestor(of: drag, matching: find.byType(ClipPath)),
      findsWidgets,
    );
    // 틀 밖(오른쪽 아래 모서리)을 아래로 끌면 스크롤바가 받지 않는다. 목록 자체 끌기는 맨 위에서 더 올라가지 않는다.
    await tester.dragFrom(
      Offset(_size.width - 2, _size.height - 60),
      const Offset(0, 40),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    // 레일 위를 아래로 끌면 썸을 따라 내려간다.
    final rail = diagonalScrollbarTrackPoint(_size, _size.height / 2);
    await tester.dragFrom(rail, const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
  });

  testWidgets('resize viewport takes the rail frame', (tester) async {
    await tester.pumpWidget(
      _viewport(
        mode: DiagonalScrollMode.resize,
        frame: DiagonalScrollViewport.frameFor(DiagonalScrollMode.resize),
      ),
    );
    await tester.pumpAndSettle();
    final frame = find.byKey(const ValueKey('iv1-diagonal-scrollbar-frame'));
    expect(
      (tester.widget<CustomPaint>(frame).painter!
              as DiagonalScrollbarFramePainter)
          .frame,
      DiagonalScrollbarFrame.rail,
    );
    final clipPath = tester
        .widget<ClipPath>(find.byKey(const ValueKey('iv1-fog-frame-clip')))
        .clipper!
        .getClip(_size);
    // rail은 왼쪽 변이 수직이라 왼쪽 가운데가 틀 안이다(평행사변형이면 그 높이의 사선 밖).
    final leftMiddle = Offset(3, _size.height / 2);
    expect(clipPath.contains(leftMiddle), isTrue);
    expect(
      diagonalScrollbarFramePath(
        _size,
        DiagonalScrollbarFrame.parallelogram,
      )!.contains(leftMiddle),
      isFalse,
    );
  });
}
