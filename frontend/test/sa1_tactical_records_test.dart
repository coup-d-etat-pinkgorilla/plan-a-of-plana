// SA1: 전술대항전 기록 목록 A8(사용자 선택 시안 A, 2026-11-02) · A7 스크롤바 틀. 기능 검수 Mock(`feature-review`)으로 연다.
//
// - A8: 목록 viewport는 섹션 오른쪽 변과 나란한 평행사변형(키트 translate) — 행 폭은 같고 위 행일수록 오른쪽으로 밀리며,
//   스크롤하면 행의 x가 화면 y를 따라 바뀐다. 행은 평행사변형(srow). 옛 필터 줄은 없고 목록이 그 자리(섹션 위 70)부터
//   시작한다. 필터는 왼쪽 위 삼각형에 위에서부터 전체 → 공격 · 방어 → 승 · 패 → 이번 시즌 → 상대로 쌓이고, 모든 칩이 삼각형
//   안이다(2560 · 1920×1080 · 1280×720). key는 옛 `tactical-filter-*` 그대로, 동작도 그대로다. 긴 상대 이름은 줄임표.
// - A7: 같은 평행사변형 키트 틀 하나(`tactical-records-diagonal-scrollbar-frame`), 포그 · 드래그가 틀 모양으로 잘린다, 같은
//   자리 다른 테두리 0.
// 가짜 시간만 쓴다(pump · pumpAndSettle).
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scroll_viewport.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:ba_planner_v7/ui/pages/tactical_page.dart';
import 'package:ba_planner_v7/ui/studio/tactical_studio_layout.dart';
import 'package:ba_planner_v7/ui/tactical/tactical_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/page_header_override.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

const _filterKeys = [
  ['all'],
  ['attack', 'defense'],
  ['win', 'loss'],
  ['season'],
  ['opponent'],
];

Future<void> _pump(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TacticalPage(
          service: service,
          headerOverride: PageHeaderOverrideController(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(tacticalJokboQueryDelay + const Duration(milliseconds: 20));
  await tester.pumpAndSettle();
}

Rect _list(WidgetTester tester) =>
    tester.getRect(_key('tactical-slot-records-list'));

/// 목록 평행사변형 왼쪽 변의 x(화면 y에서): 아래 왼쪽 = viewport 왼쪽, 위로 갈수록 80° `/`.
double _slantLeft(Rect list, double y) =>
    list.left + diagonalCutDepth(list.bottom - y);

List<Rect> _visibleRows(WidgetTester tester) {
  final list = _list(tester);
  return [
    for (var index = 0; index < 40; index++)
      if (_key('tactical-records-row-$index').evaluate().isNotEmpty)
        tester.getRect(_key('tactical-records-row-$index')),
  ].where((row) => row.top >= list.top && row.bottom <= list.bottom).toList();
}

double get _tan10 => 1 / diagonalTan80;

/// 모든 필터 칩이 삼각형(섹션 왼쪽 변 + 20 ~ 그 칩 아래 높이의 왼쪽 사선, 목록 위 아래)에 있고, 줄 순서가 시안 A다.
void _expectFiltersInTriangle(WidgetTester tester, String reason) {
  final list = _list(tester);
  final filters = tester.getRect(_key('tactical-slot-records-filters'));
  double? previousTop;
  for (final (line, keys) in _filterKeys.indexed) {
    final rects = [
      for (final key in keys) tester.getRect(_key('tactical-filter-$key')),
    ];
    for (final rect in rects) {
      expect(rect.top, greaterThanOrEqualTo(list.top - 0.5), reason: reason);
      expect(rect.left, greaterThanOrEqualTo(filters.left - 0.5));
      expect(
        rect.right,
        lessThanOrEqualTo(_slantLeft(list, rect.bottom) + 0.5),
        reason: '$reason line $line ${keys.join('/')}',
      );
      // 같은 줄 칩은 같은 높이다.
      expect(rect.top, closeTo(rects.first.top, 0.5));
    }
    if (previousTop != null) {
      expect(rects.first.top, greaterThan(previousTop), reason: reason);
    }
    previousTop = rects.first.top;
  }
}

void main() {
  testWidgets(
    'A8 평행사변형 목록: translate 행 · srow · 목록이 필터 줄 자리부터, 스크롤하면 행 x가 화면 y를 따른다',
    (tester) async {
      await _pump(tester, const Size(2560, 1208));
      final viewport = tester.widget<DiagonalScrollViewport>(
        find.descendant(
          of: _key('tactical-slot-records-list'),
          matching: find.byType(DiagonalScrollViewport),
        ),
      );
      expect(viewport.mode, DiagonalScrollMode.translate);
      expect(
        viewport.frame,
        DiagonalScrollViewport.frameFor(DiagonalScrollMode.translate),
      );
      expect(viewport.frame, DiagonalScrollbarFrame.parallelogram);
      // 목록 위 = 섹션 위 + 70(옛 필터 줄 자리, 시안 114에서 44 위), 제목 줄 아래 14.
      final title = tester.getRect(_key('tactical-slot-records-title'));
      final list = _list(tester);
      expect(list.top - title.top, closeTo(70 - 20, 0.5));
      expect(list.top, closeTo(title.bottom + 14, 0.5));
      // 행: 폭이 같고 위 행일수록 오른쪽으로 밀린다(행 왼쪽 = 평행사변형 왼쪽 변의 그 행 아래 높이).
      final rows = _visibleRows(tester);
      expect(rows.length, greaterThanOrEqualTo(6));
      for (final row in rows) {
        expect(row.width, closeTo(rows.first.width, 0.5));
        expect(row.left, closeTo(_slantLeft(list, row.bottom), 0.6));
      }
      for (var index = 1; index < rows.length; index++) {
        final dy = rows[index].top - rows[index - 1].top;
        expect(
          rows[index - 1].left - rows[index].left,
          closeTo(dy * _tan10, 0.6),
        );
      }
      // 첫 행 오른쪽 위 = 그 높이의 섹션 오른쪽 사선 − 4 − 스크롤바 18(오른쪽 변과 나란하다).
      final rightTop = list.right;
      expect(
        rows.first.right,
        closeTo(
          rightTop -
              TacticalMetrics.rowScrollbarReserve -
              diagonalCutDepth(rows.first.top - list.top),
          0.6,
        ),
      );
      // 행 모양은 평행사변형(srow), 내용은 왼쪽 사선 위끝에서 16.
      final record = find
          .descendant(
            of: _key('tactical-records-row-0'),
            matching: find.byType(DiagonalRow),
          )
          .first;
      expect(
        tester.widget<DiagonalRow>(record).variant,
        DiagonalRowVariant.srow,
      );

      // 스크롤: 같은 행이 위로 올라가면 오른쪽으로 간다(x가 화면 y를 따른다).
      final before = tester.getRect(_key('tactical-records-row-5'));
      await tester.drag(_key('tactical-records-scroll'), const Offset(0, -272));
      await tester.pumpAndSettle();
      final after = tester.getRect(_key('tactical-records-row-5'));
      expect(after.top, lessThan(before.top));
      expect(after.left, greaterThan(before.left));
      expect(after.left, closeTo(_slantLeft(list, after.bottom), 0.6));
      expect(
        after.left - before.left,
        closeTo((before.top - after.top) * _tan10, 0.6),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('A8 필터: 삼각형 안 · 시안 A 순서 · key 그대로 · 옛 필터 줄 없음 · 동작 그대로', (
    tester,
  ) async {
    await _pump(tester, const Size(2560, 1208));
    _expectFiltersInTriangle(tester, '2560');
    final list = _list(tester);
    final filters = tester.getRect(_key('tactical-slot-records-filters'));
    // 필터 자리 = 목록 위부터 다섯 줄(24 · 간격 6), 왼쪽 = 섹션 왼쪽 + 20, 폭 = 첫 줄 아래 높이의 사선 − 8 − 20.
    expect(filters.top, closeTo(list.top, 0.5));
    expect(filters.height, closeTo(5 * 24 + 4 * 6, 0.5));
    expect(filters.left, closeTo(list.left + 6, 0.5));
    expect(
      filters.width,
      closeTo(_slantLeft(list, list.top + 24) - 8 - filters.left, 0.5),
    );
    for (var line = 0; line < 5; line++) {
      expect(_key('tactical-filter-line-$line'), findsOneWidget);
    }
    // 옛 필터 줄(목록 위 가로 줄)은 없다: 칩이 모두 첫 행의 왼쪽(삼각형)에 있다.
    final firstRow = tester.getRect(_key('tactical-records-row-0'));
    for (final keys in _filterKeys) {
      for (final key in keys) {
        expect(
          tester.getRect(_key('tactical-filter-$key')).right,
          lessThan(firstRow.left + diagonalCutDepth(firstRow.height)),
        );
      }
    }

    // 동작: 패 → 승패 필터, 전체로 되돌림, 공격 칩.
    int rowCount() => [
      for (var index = 0; index < 60; index++)
        if (_key('tactical-records-row-$index').evaluate().isNotEmpty) index,
    ].length;
    final all = rowCount();
    await tester.tap(_key('tactical-filter-loss'));
    await tester.pumpAndSettle();
    final losses = rowCount();
    expect(losses, lessThan(all));
    await tester.tap(_key('tactical-filter-all'));
    await tester.pumpAndSettle();
    expect(rowCount(), all);
    await tester.tap(_key('tactical-filter-attack'));
    await tester.pumpAndSettle();
    expect(rowCount(), lessThanOrEqualTo(all));
    _expectFiltersInTriangle(tester, 'after filter');
    expect(tester.takeException(), isNull);
  });

  test('A8 상대 칩: 줄 폭에 맞춰 이름을 줄임표로 줄인다', () {
    const scaler = TextScaler.noScaling;
    expect(
      tacticalFittedChipLabel('상대: ', '전체', maxWidth: 200, textScaler: scaler),
      '상대: 전체',
    );
    final fitted = tacticalFittedChipLabel(
      '상대: ',
      '아비도스 고등학교 대책위원회 연합',
      maxWidth: 140,
      textScaler: scaler,
    );
    expect(fitted, startsWith('상대: 아비'));
    expect(fitted, endsWith('…'));
    expect(
      BaChip.widthFor(fitted, textScaler: scaler),
      lessThanOrEqualTo(140 - 4),
    );
  });

  testWidgets('A7 기록 스크롤바 틀: 평행사변형 키트 틀 하나 · 포그 · 드래그가 틀 안 · 이중 테두리 0', (
    tester,
  ) async {
    await _pump(tester, const Size(2560, 1208));
    final frame = _key('tactical-records-diagonal-scrollbar-frame');
    expect(frame, findsOneWidget);
    final painter =
        tester.widget<CustomPaint>(frame).painter!
            as DiagonalScrollbarFramePainter;
    expect(painter.frame, DiagonalScrollbarFrame.parallelogram);
    // 틀 = 목록 viewport 전체(평행사변형 꼭짓점이 목록 사선과 같다).
    final list = _list(tester);
    expect(tester.getRect(frame), list);
    final path = diagonalScrollbarFramePath(
      list.size,
      DiagonalScrollbarFrame.parallelogram,
    )!;
    final cut = diagonalCutDepth(list.height);
    expect(path.contains(Offset(cut + 4, 4)), isTrue);
    expect(path.contains(Offset(cut - 6, 4)), isFalse);
    expect(
      path.contains(Offset(list.width - cut - 6, list.height - 4)),
      isTrue,
    );
    expect(
      path.contains(Offset(list.width - cut + 4, list.height - 4)),
      isFalse,
    );
    // 포그는 틀 모양으로 잘리고, 드래그 영역도 틀 clip 안이다.
    expect(_key('tactical-records-fog-frame-clip'), findsOneWidget);
    final drag = _key('tactical-records-diagonal-scrollbar-drag');
    expect(drag, findsOneWidget);
    expect(
      find.ancestor(of: drag, matching: find.byType(ClipPath)),
      findsWidgets,
    );
    // 기록 목록 자리에 틀 painter는 하나이고, 같은 자리에 테두리 있는 판(DecoratedBox border)이 없다.
    final listSlot = _key('tactical-slot-records-list');
    final framePainters = find.descendant(
      of: listSlot,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter is DiagonalScrollbarFramePainter,
      ),
    );
    expect(framePainters, findsOneWidget);
    // (행 안 덱 초상 칸의 작은 테두리는 판이 아니다 — 목록 크기의 판만 센다.)
    final borderedBoxes = find.descendant(
      of: listSlot,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).border != null,
      ),
    );
    final plates = [
      for (final element in borderedBoxes.evaluate())
        if (tester.getRect(find.byWidget(element.widget)).width >
            list.width / 2)
          element,
    ];
    expect(plates, isEmpty);
    final outer = find.ancestor(
      of: listSlot,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter is DiagonalScrollbarFramePainter,
      ),
    );
    expect(outer, findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('$size 기록 · 필터 넘침 0, 필터 삼각형 안, 행은 사선을 따른다', (tester) async {
      await _pump(tester, size);
      expect(tester.takeException(), isNull);
      _expectFiltersInTriangle(tester, '$size');
      final list = _list(tester);
      final rows = _visibleRows(tester);
      expect(rows, isNotEmpty);
      for (final row in rows) {
        expect(row.left, closeTo(_slantLeft(list, row.bottom), 0.6));
      }
      expect(_key('tactical-records-diagonal-scrollbar-frame'), findsOneWidget);
      await tester.tap(_key('tactical-filter-win'));
      await tester.pumpAndSettle();
      _expectFiltersInTriangle(tester, '$size win');
      expect(tester.takeException(), isNull);
    });
  }
}
