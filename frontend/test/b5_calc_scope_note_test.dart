// B-5(R-32): 학생 검토 보드의 '계산 일치' 안내 한 줄. CF R-32 회신 문구 그대로를 상세의 `일치` 표시 옆 · 일괄 적용 행 아래
// 두 곳에 둔다('바뀐 학생' 묶음 머리는 예전 짧은 문구 — 사용자 11-26 17:50, 같은 문장이 두 번 보이지 않게). 동작(분류 · 일괄 적용 대상)은 그대로다. 후보는
// `test/fixtures/scan_review_board_fixture.dart`의 합성 값이다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _note =
    '계산 일치는 레벨 · 인연(50 미만) · 장비 레벨 · 능력치만 맞춰 봅니다 — '
    '스킬 · 전용무기 성급 · 장비 티어(부적 · 시계 · 애장품)는 화면에서 따로 확인하세요.';

Future<void> _pumpBoard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          actions: FakeScanReviewActions(),
          candidates: scanReviewFixtureCandidates(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
    (tester.widget(_key(key)) as Text).data ?? '';

void main() {
  test('문구는 회신 초안 그대로다', () {
    expect(scanReviewCalcScopeNote, _note);
  });

  testWidgets('긴 안내는 일괄 적용 행 아래 한 줄, 묶음 머리는 예전 짧은 문구', (tester) async {
    await _pumpBoard(tester);
    expect(
      find.descendant(
        of: _key('scan-review-group-changed'),
        matching: find.text(_note),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: _key('scan-review-group-changed'),
        matching: find.text('계산한 HP · 공격력이 화면과 일치'),
      ),
      findsOneWidget,
    );
    expect(_text(tester, 'scan-review-calc-scope-bulk'), _note);
    // 일괄 행 자체는 그대로다.
    expect(_text(tester, 'scan-review-bulk-title'), '6명 모두 계산값이 화면과 일치합니다');
    expect(find.text('6명 한 번에 적용'), findsOneWidget);
    // 확인 필요 묶음 머리에는 없다.
    expect(
      find.descendant(
        of: _key('scan-review-group-needsReview'),
        matching: find.text(_note),
      ),
      findsNothing,
    );
  });

  testWidgets('상세의 `일치` 칩 옆에만 둔다(확인 필요 학생 상세에는 없다)', (tester) async {
    await _pumpBoard(tester);
    expect(
      tester.widget<BaChip>(_key('scan-review-detail-chip')).label,
      isNot('일치'),
    );
    expect(_key('scan-review-calc-scope-detail'), findsNothing);
    await tester.tap(_key('scan-review-row-c-nodoka'));
    await tester.pumpAndSettle();
    expect(tester.widget<BaChip>(_key('scan-review-detail-chip')).label, '일치');
    expect(_text(tester, 'scan-review-calc-scope-detail'), _note);
  });
}
