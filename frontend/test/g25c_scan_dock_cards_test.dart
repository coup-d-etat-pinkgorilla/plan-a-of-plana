// ㉕-c MK 판 7(사용자 12-07 19:55 통과 · CM 20:10 · `debug/mk_mock_20261207/handoff-scan-dock.md` 3 · 4절): 진행 창 읽은
// 목록 카드(새 카드가 맨 위 · 140ms마다 한 장 · 빠진 카드는 바로 뺌) · 학생 상태 칩 · 호박 카드 · 값 글자, 그리고 CM 물음
// '학생 상태를 스캔 중에 아는가' — 진행 창 칩은 검토 보드와 같은 분류다(확정값을 못 읽었으면 문제 있는 후보만 칩).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_review_board_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_companion.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_review_logic.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

const _kind = ScanCompanionKind(
  id: 'student',
  label: '학생 전체',
  chipLabel: '3 / 24명',
  chipTone: AppTones.pink,
);

ScanCompanionState _state(List<ScanCompanionFeedRow> feed) =>
    ScanCompanionState(
      phase: ScanCompanionPhase.running,
      title: scanCompanionStudentTitle,
      names: '학생 전체 스캔',
      chipLabel: '진행 중',
      chipTone: AppTones.pink,
      countText: '3',
      countCaption: '/ 24명',
      fraction: 3 / 24,
      barColor: AppColors.accent,
      kinds: const [_kind],
      reading: _kind,
      feed: feed,
    );

Future<void> _pump(WidgetTester tester, List<ScanCompanionFeedRow> feed) async {
  await tester.binding.setSurfaceSize(const Size(375, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox(
        width: 375,
        height: 1000,
        child: ScanCompanionDock(state: _state(feed)),
      ),
    ),
  );
}

List<ScanCompanionFeedRow> _rows(int count, {String value = 'x1'}) => [
  for (var index = 0; index < count; index += 1)
    ScanCompanionFeedRow(
      id: 'r$index',
      text: '품목 $index',
      value: value,
      tone: AppTones.ok,
    ),
];

double _top(WidgetTester tester, String id) =>
    tester.getRect(_key('scan-dock-feed-$id')).top;

void main() {
  testWidgets('cards that arrive together join one at a time every 140 ms', (
    tester,
  ) async {
    await _pump(tester, _rows(1));
    await tester.pumpAndSettle();
    // 네 장이 한꺼번에 와도 처음에는 한 장만 붙는다.
    await _pump(tester, _rows(5));
    expect(_key('scan-dock-feed-r1'), findsOneWidget);
    expect(_key('scan-dock-feed-r2'), findsNothing);
    // 움직임은 다음 프레임에서 시작한다(그 프레임이 0ms).
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_key('scan-dock-feed-r2'), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_key('scan-dock-feed-r2'), findsOneWidget);
    expect(_key('scan-dock-feed-r3'), findsNothing);
    await tester.pumpAndSettle();
    // 끝나면 새 카드가 위: r4 · r3 · r2 · r1 · r0, 피치 41.
    for (var index = 4; index > 0; index -= 1) {
      expect(
        _top(tester, 'r${index - 1}') - _top(tester, 'r$index'),
        closeTo(41, 0.5),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('cards that leave go at once and changed values stay in place', (
    tester,
  ) async {
    await _pump(tester, _rows(3));
    final top = _top(tester, 'r0');
    await _pump(tester, [
      const ScanCompanionFeedRow(
        id: 'r0',
        text: '기술 노트 완료',
        value: '20칸',
        tone: AppTones.ok,
      ),
    ]);
    // 다음 종류 시작: 앞 종류 칸 카드는 움직임 없이 바로 빠지고, 남은 카드는 새 값이다.
    expect(_key('scan-dock-feed-r1'), findsNothing);
    expect(_key('scan-dock-feed-r2'), findsNothing);
    expect(find.text('기술 노트 완료'), findsOneWidget);
    expect(find.text('20칸'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_top(tester, 'r0'), closeTo(top - 82, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('student chips, amber card and value styles', (tester) async {
    await _pump(tester, const [
      ScanCompanionFeedRow(
        id: 'quantity',
        text: '밀레니엄 최상급',
        value: 'x112',
        tone: AppTones.ok,
      ),
      ScanCompanionFeedRow(
        id: 'unread',
        text: '품목 확인 필요',
        value: '수량 미판독',
        tone: AppTones.warn,
      ),
      ScanCompanionFeedRow(
        id: 'noa',
        text: '노아',
        status: ScanCompanionStudentStatus.needsReview,
        tone: AppTones.warn,
        placeholderIcon: Icons.person_outline_rounded,
      ),
      ScanCompanionFeedRow(
        id: 'rio',
        text: '리오(무장)',
        status: ScanCompanionStudentStatus.changed,
        tone: AppTones.ok,
        placeholderIcon: Icons.person_outline_rounded,
      ),
      ScanCompanionFeedRow(id: 'plain', text: '아루', tone: AppTones.ok),
    ]);
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: _key('scan-dock-feed-chip-noa'),
              matching: find.byType(Text),
            ),
          )
          .data,
      '확인 필요',
    );
    expect(find.text('바뀜'), findsOneWidget);
    // 상태를 모르는 카드는 칩이 없다(지어내지 않는다).
    expect(_key('scan-dock-feed-chip-plain'), findsNothing);
    expect(_key('scan-dock-feed-value-plain'), findsNothing);
    BoxDecoration card(String id) =>
        tester.widget<DecoratedBox>(_key('scan-dock-feed-card-$id')).decoration
            as BoxDecoration;
    expect(card('noa').border, isNotNull);
    expect(card('noa').boxShadow, isNull);
    expect(card('rio').border, isNull);
    expect(card('rio').boxShadow, hasLength(4));
    TextStyle style(String id) =>
        tester.widget<Text>(_key('scan-dock-feed-value-$id')).style!;
    expect(style('quantity').fontSize, 17);
    expect(style('quantity').color, AppColors.text);
    expect(style('unread').fontSize, 14);
    expect(style('unread').color, AppTones.warn.foreground);
    expect(find.byIcon(Icons.person_outline_rounded), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  group('student status chip during a scan (CM 12-07 20:10)', () {
    test(
      'same category as the review board when confirmed values are read',
      () {
        final current = scanReviewFixtureCurrent();
        final candidates = scanReviewFixtureCandidates();
        const expected = {
          ScanReviewCategory.needsReview:
              ScanCompanionStudentStatus.needsReview,
          ScanReviewCategory.changed: ScanCompanionStudentStatus.changed,
          ScanReviewCategory.newStudent: ScanCompanionStudentStatus.newStudent,
          ScanReviewCategory.unchanged: ScanCompanionStudentStatus.unchanged,
        };
        for (final candidate in candidates) {
          final board = scanReviewEntryFor(
            candidate,
            current: current[scanStudentId(candidate)],
          ).category;
          expect(
            scanStudentFeedStatus(candidate, current),
            expected[board],
            reason: candidate.id,
          );
        }
        ScanCompanionStudentStatus? of(String id) => scanStudentFeedStatus(
          candidates.firstWhere((candidate) => candidate.id == id),
          current,
        );
        expect(of('c-noa'), ScanCompanionStudentStatus.needsReview);
        expect(of('c-rio'), ScanCompanionStudentStatus.changed);
        expect(of('c-shun'), ScanCompanionStudentStatus.newStudent);
        expect(of('c-mika'), ScanCompanionStudentStatus.unchanged);
      },
    );

    test('without confirmed values only problems get a chip', () {
      final candidates = scanReviewFixtureCandidates();
      ScanCompanionStudentStatus? of(String id) => scanStudentFeedStatus(
        candidates.firstWhere((candidate) => candidate.id == id),
        null,
      );
      expect(of('c-noa'), ScanCompanionStudentStatus.needsReview);
      expect(of('c-rio'), isNull);
      expect(of('c-shun'), isNull);
      expect(of('c-mika'), isNull);
    });
  });
}
