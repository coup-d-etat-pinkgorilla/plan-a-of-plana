// TA1: 전술대항전 배치 피드백(사용자 2026-11-02 2차, A1~A18 — A7 · A8 제외). 기능 검수 Mock(`feature-review`)으로 연다.
//
// - 기록: A1 내 덱 칸 i의 가운데 x = 상대 덱 칸 i, A2 두 덱 칸 = 시안 값 × 1.2(초상 · 칸 폭 · 칸 높이), 버튼은 내 덱 왼쪽 빈자리
//   (사용자 결정), A3 로비 상태 글자 · "지금 스캔" 오른쪽 끝, A4 공격 · 방어 칩 오른쪽 끝, A5 족보 카드 덱 칸 88×72, A6 빈칸 글자
//   없음 · 안내 (i) · 대상 덱 칸 70×56.
// - 분석: A9 시그니처 공개 칸 · A10 방어 덱 칸 · A12 유효한 족보 덱 칸이 시안보다 크고 부모 안, A11 우측 트림 5종.
// - 슬롯: A13 덱 목록 · A16 유도 덱 칸이 시안보다 크고 부모 안, A15 = 시안 × 1.4, A14 우측 트림 3종, A17 KPI 라벨 · 값 같은 높이,
//   A18 사용 막대 초상 위아래 여백 > 0.
// - 1280×720 · 1920×1080: 기록 · 분석 · 슬롯 · 로비 넘침 0, A1 정렬 유지.
// 가짜 시간만 쓴다(pump · pumpAndSettle).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:ba_planner_v7/ui/pages/tactical_page.dart';
import 'package:ba_planner_v7/ui/studio/tactical_studio_layout.dart';
import 'package:ba_planner_v7/ui/tactical/tactical_deck_widgets.dart';
import 'package:ba_planner_v7/ui/tactical/tactical_sub_screen.dart';
import 'package:ba_planner_v7/ui/widgets/page_header_override.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// --- 시안(TA1 이전) 값: 비교 기준 ---------------------------------------------------

const _oldDeckSlotWidth = 92.0;
const _oldOpponentPortrait = Size(73, 59);
const _oldMyPortrait = Size(83, 67);
const _oldJokboCardPortrait = Size(44, 36);
const _oldJokboTargetPortrait = Size(40, 32);
const _oldSignaturePortrait = Size(42, 34);
const _oldAnalysisDeckPortrait = Size(73, 59);
const _oldEffectivePortrait = Size(46, 37);
const _oldSlotsRowPortrait = Size(36, 29);
const _oldInducedPortrait = Size(42, 34);

/// 덱 칸 높이(초상 + 간격 4 + 라벨 10px · 줄높이 1.2 + 간격 4 + 이름 11px · 줄높이 1.2). 글자 줄 높이는 시험 글꼴에서
/// 반올림되어 비교는 ±0.5다.
double _oldSlotHeight(Size portrait) =>
    portrait.height + 4 + 10 * 1.2 + 4 + AppType.captionSize * 1.2;

const _reference = Size(2560, 1208);

final _header = PageHeaderOverrideController();

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _pump(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TacticalPage(service: service, headerOverride: _header),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(tacticalJokboQueryDelay + const Duration(milliseconds: 20));
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, TacticalSubScreen screen) async {
  final segments =
      _header.valueFor(AppSection.pvp)!.trailing! as TacticalSubScreenSegments;
  segments.onChanged!(screen);
  await tester.pumpAndSettle();
  await _settle(tester);
}

/// [key] 안 초상 칸들의 rect.
List<Rect> _portraits(WidgetTester tester, Finder parent) => [
  for (final element
      in find
          .descendant(of: parent, matching: find.byType(TacticalSlotPortrait))
          .evaluate())
    tester.getRect(find.byWidget(element.widget)),
];

/// 모든 [rects]가 [parent] 안이다(0.5px 허용).
void _expectInside(List<Rect> rects, Rect parent, String reason) {
  expect(rects, isNotEmpty, reason: '$reason: portraits');
  for (final rect in rects) {
    expect(rect.left, greaterThanOrEqualTo(parent.left - 0.5), reason: reason);
    expect(rect.top, greaterThanOrEqualTo(parent.top - 0.5), reason: reason);
    expect(rect.right, lessThanOrEqualTo(parent.right + 0.5), reason: reason);
    expect(rect.bottom, lessThanOrEqualTo(parent.bottom + 0.5), reason: reason);
  }
}

/// 모든 [rects]가 [old]보다 크다(가로 · 세로 모두).
void _expectBigger(List<Rect> rects, Size old, String reason) {
  for (final rect in rects) {
    expect(rect.width, greaterThan(old.width), reason: '$reason width');
    expect(rect.height, greaterThan(old.height), reason: '$reason height');
  }
}

/// 키트 우측 트림 모양: [key]가 가리키는(또는 그 안 첫) 사선 행이 trimRight이고, 그 path는 오른쪽 변이 수직 · 왼쪽 위가
/// 깎였다.
void _expectTrimRight(WidgetTester tester, String key) {
  final target = _key(key);
  expect(target, findsWidgets, reason: key);
  final row = find
      .descendant(
        of: target,
        matching: find.byType(DiagonalRow),
        matchRoot: true,
      )
      .first;
  expect(
    tester.widget<DiagonalRow>(row).variant,
    DiagonalRowVariant.trimRight,
    reason: key,
  );
  final size = tester.getSize(row);
  final path = diagonalRowPath(size, DiagonalRowVariant.trimRight);
  expect(path.contains(Offset(size.width - 2, size.height - 2)), isTrue);
  expect(path.contains(Offset(size.width - 2, 2)), isTrue);
  expect(path.contains(const Offset(2, 2)), isFalse, reason: '$key top-left');
}

void _expectDecksAligned(WidgetTester tester) {
  for (var index = 0; index < 6; index++) {
    final mine = tester.getRect(_key('tactical-my-deck-slot-$index'));
    final opponent = tester.getRect(_key('tactical-opponent-deck-slot-$index'));
    expect(mine.center.dx, closeTo(opponent.center.dx, 0.5), reason: '$index');
  }
}

void main() {
  group('records (2560x1208)', () {
    testWidgets('A1 · A2 decks line up and grow 1.2x; buttons sit left', (
      tester,
    ) async {
      await _pump(tester, _reference);
      _expectDecksAligned(tester);
      for (final (prefix, portrait) in const [
        ('tactical-my-deck', _oldMyPortrait),
        ('tactical-opponent-deck', _oldOpponentPortrait),
      ]) {
        for (var index = 0; index < 6; index++) {
          final slot = _key('$prefix-slot-$index');
          final rect = tester.getRect(slot);
          expect(rect.width, closeTo(_oldDeckSlotWidth * 1.2, 0.01));
          expect(
            rect.height,
            closeTo(_oldSlotHeight(portrait) * 1.2, 0.5),
            reason: '$prefix-$index height',
          );
          final image = _portraits(tester, slot).single;
          expect(image.width, closeTo(portrait.width * 1.2, 0.01));
          expect(image.height, closeTo(portrait.height * 1.2, 0.01));
        }
      }
      // 두 덱 줄 안(넘침 0) · 버튼은 내 덱 왼쪽(상대 유저 상자 열).
      _expectInside(
        _portraits(tester, _key('tactical-slot-my-row')),
        tester.getRect(_key('tactical-slot-my-row')),
        'my row',
      );
      _expectInside(
        _portraits(tester, _key('tactical-slot-opponent-row')),
        tester.getRect(_key('tactical-slot-opponent-row')),
        'opponent row',
      );
      final copy = tester.getRect(_key('tactical-copy-last-deck'));
      final fromJokbo = tester.getRect(_key('tactical-from-jokbo'));
      final firstSlot = tester.getRect(_key('tactical-my-deck-slot-0'));
      final box = tester.getRect(_key('tactical-opponent-name'));
      for (final button in [copy, fromJokbo]) {
        expect(button.right, lessThan(firstSlot.left));
        expect(button.left, closeTo(copy.left, 0.01));
      }
      expect(copy.left, closeTo(box.left - 10, 1), reason: 'box column');
      expect(tester.takeException(), isNull);
    });

    testWidgets('A3 · A4 lobby caption, scan and kind chips sit at the right', (
      tester,
    ) async {
      await _pump(tester, _reference);
      final scale = TacticalMetrics.scaleFor(
        _reference.width,
        _reference.height,
      );
      final title = tester.getRect(_key('tactical-slot-lobby-title'));
      final scan = tester.getRect(_key('tactical-lobby-scan'));
      expect(scan.right, closeTo(title.right - 16.3 * scale, 0.5));
      final caption = _key('tactical-lobby-caption');
      final captionRect = tester.getRect(caption);
      expect(captionRect.right, closeTo(scan.left - 16 * scale, 0.5));
      // 글자 끝이 상자 오른쪽 끝이다(오른쪽 정렬).
      final paragraph = tester.renderObject<RenderParagraph>(caption);
      final end = paragraph.getOffsetForCaret(
        TextPosition(offset: paragraph.text.toPlainText().length),
        Rect.zero,
      );
      expect(end.dx, closeTo(paragraph.size.width, 1));

      final header = tester.getRect(_key('tactical-slot-editor-header'));
      final defense = tester.getRect(_key('tactical-kind-defense'));
      final attack = tester.getRect(_key('tactical-kind-attack'));
      expect(defense.right, closeTo(header.right - 16.3 * scale, 0.5));
      expect(attack.right, closeTo(defense.left - 6 * scale, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('A5 · A6 jokbo grids fill the card and target row', (
      tester,
    ) async {
      await _pump(tester, _reference);
      final card = _key('tactical-slot-jokbo-card-0');
      expect(card, findsOneWidget);
      final cardPortraits = _portraits(tester, card);
      expect(cardPortraits, hasLength(6));
      _expectBigger(cardPortraits, _oldJokboCardPortrait, 'card');
      expect(cardPortraits.first.size, const Size(88, 72));
      _expectInside(cardPortraits, tester.getRect(card), 'card');

      expect(_key('tactical-jokbo-target-blank'), findsNothing);
      expect(
        find.descendant(
          of: _key('tactical-jokbo-target-help'),
          matching: find.byType(InfoPopover),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      final target = _key('tactical-slot-jokbo-target');
      final targetPortraits = _portraits(tester, target);
      expect(targetPortraits, hasLength(6));
      _expectBigger(targetPortraits, _oldJokboTargetPortrait, 'target');
      expect(targetPortraits.first.size, const Size(70, 56));
      _expectInside(targetPortraits, tester.getRect(target), 'target');
      expect(tester.takeException(), isNull);
    });
  });

  group('analysis (2560x1208)', () {
    testWidgets('A9 · A10 · A12 grids grow inside; A11 rows trim right', (
      tester,
    ) async {
      await _pump(tester, _reference);
      await _open(tester, TacticalSubScreen.analysis);

      final signatures = find.byWidgetPredicate(
        (widget) =>
            widget is DiagonalRow &&
            widget.key is ValueKey<String> &&
            RegExp(
              r'^tactical-signature-[^-]+$',
            ).hasMatch((widget.key! as ValueKey<String>).value),
      );
      expect(signatures, findsWidgets);
      for (final element in signatures.evaluate()) {
        final row = find.byWidget(element.widget);
        final rect = tester.getRect(row);
        final portraits = _portraits(tester, row);
        expect(portraits, hasLength(3));
        _expectBigger(portraits, _oldSignaturePortrait, 'signature');
        // 목록 viewport가 잘라 보이는 행은 부모 안 검사를 행 rect로 한다.
        _expectInside(portraits, rect, 'signature');
      }

      final defense = _key('tactical-analysis-slot-defense');
      final defensePortraits = _portraits(tester, defense);
      expect(defensePortraits, hasLength(6));
      _expectBigger(defensePortraits, _oldAnalysisDeckPortrait, 'defense');
      _expectInside(defensePortraits, tester.getRect(defense), 'defense');

      final effective = _key('tactical-analysis-slot-effective-0');
      expect(effective, findsOneWidget);
      final effectivePortraits = _portraits(tester, effective);
      expect(effectivePortraits, hasLength(6));
      _expectBigger(effectivePortraits, _oldEffectivePortrait, 'effective');
      _expectInside(effectivePortraits, tester.getRect(effective), 'effective');

      for (final key in [
        'tactical-analysis-slot-history',
        'tactical-analysis-slot-hidden-0',
        'tactical-analysis-slot-change',
        'tactical-analysis-slot-effective-0',
        'tactical-analysis-slot-memory',
      ]) {
        _expectTrimRight(tester, key);
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('slots (2560x1208)', () {
    testWidgets('A13 · A15 · A16 grids grow inside; A14 trims; A17; A18', (
      tester,
    ) async {
      await _pump(tester, _reference);
      await _open(tester, TacticalSubScreen.slots);

      final deckRow = _key('tactical-slots-deck-row-0');
      final deckPortraits = _portraits(tester, deckRow);
      expect(deckPortraits, hasLength(6));
      _expectBigger(deckPortraits, _oldSlotsRowPortrait, 'deck row');
      _expectInside(deckPortraits, tester.getRect(deckRow), 'deck row');

      final breaker = tester.getRect(_key('tactical-slots-breaker-0-portrait'));
      expect(breaker.width, closeTo(_oldSlotsRowPortrait.width * 1.4, 0.01));
      expect(breaker.height, closeTo(_oldSlotsRowPortrait.height * 1.4, 0.01));
      _expectInside(
        [breaker],
        tester.getRect(_key('tactical-slots-slot-breaker-0')),
        'breaker',
      );

      final induced = _key('tactical-slots-slot-induced-0');
      expect(induced, findsOneWidget);
      final inducedPortraits = _portraits(tester, induced);
      expect(inducedPortraits, hasLength(6));
      _expectBigger(inducedPortraits, _oldInducedPortrait, 'induced');
      _expectInside(inducedPortraits, tester.getRect(induced), 'induced');

      for (final key in [
        'tactical-slots-slot-breaker-0',
        'tactical-slots-slot-induced-0',
        'tactical-slots-slot-stability',
      ]) {
        _expectTrimRight(tester, key);
      }

      // A17: 네 칸 라벨 · 값이 같은 높이.
      final labels = [
        for (final key in const ['average', 'recent', 'streak', 'retry'])
          tester.getRect(_key('tactical-slots-kpi-$key-label')).top,
      ];
      final values = [
        for (final key in const ['average', 'recent', 'streak', 'retry'])
          tester.getRect(_key('tactical-slots-kpi-$key')).top,
      ];
      for (final top in labels) {
        expect(top, closeTo(labels.first, 0.01));
      }
      for (final top in values) {
        expect(top, closeTo(values.first, 0.01));
      }
      _expectInside(
        [
          for (final key in const ['average', 'recent', 'streak', 'retry'])
            tester.getRect(_key('tactical-slots-kpi-$key')),
        ],
        tester.getRect(_key('tactical-slots-slot-stability')),
        'stability',
      );

      // A18: 사용 막대 초상 위아래 여백.
      final usage = tester.getRect(_key('tactical-slots-slot-usage-0'));
      final portrait = tester.getRect(_key('tactical-slots-usage-0-portrait'));
      expect(portrait.top - usage.top, greaterThan(0));
      expect(usage.bottom - portrait.bottom, greaterThan(0));
      expect(portrait.top - usage.top, closeTo(10, 0.5));
      expect(tester.takeException(), isNull);
    });
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('no overflow at ${size.width.toInt()}x${size.height.toInt()} '
        '(records · lobby · analysis · slots)', (tester) async {
      await _pump(tester, size);
      expect(_key('tactical-lobby-scan'), findsOneWidget);
      _expectDecksAligned(tester);
      expect(tester.takeException(), isNull);
      await _open(tester, TacticalSubScreen.analysis);
      expect(_key('tactical-analysis-slot-memory'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _open(tester, TacticalSubScreen.slots);
      expect(_key('tactical-slots-slot-stability'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _open(tester, TacticalSubScreen.records);
      _expectDecksAligned(tester);
      expect(tester.takeException(), isNull);
    });
  }
}
