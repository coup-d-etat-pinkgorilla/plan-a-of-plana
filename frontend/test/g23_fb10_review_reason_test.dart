// ㉓ 피드백 10(사용자 12-05 · XB 12-06 01:00 짝 · CM 06:50): 아이템 결과 검토 보드가 검토 칸을 모두 '확인 필요'로 보여
// 품목을 못 알아본 것처럼 보였다. 검토 칸을 네 갈래로 가른다 — 승인 대기(숫자를 읽음) · 품목 미식별 · K 선택 · 수량 미판독.
// 칸 상태 enum · 분류 버튼 · 기본 미승인 · 적용 규칙은 그대로다. 후보 · 근거 · 수량은 합성 값이다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

final _millennium = scanItemFixtureTechKey('Millennium', 4); // 이전 96
final _gehenna = scanItemFixtureTechKey('Gehenna', 4);
final _redWinter = scanItemFixtureTechKey('RedWinter', 4);
final _trinity = scanItemFixtureTechKey('Trinity', 4);
final _valkyrie = scanItemFixtureTechKey('Valkyrie', 4);
final _abydos = scanItemFixtureTechKey('Abydos', 4); // 이전 61

Map<String, dynamic> _line(
  String key,
  int slot, {
  String? quantity,
  String? kind,
  String recognized = '',
  String? thousands,
}) => {
  'key': key,
  'quantity': quantity,
  'item_id': key,
  'name': null,
  'observed_slot': slot,
  'profile_id': 'tech_notes',
  'inventory_scan_profile': 'tech_notes',
  if (kind != null) ...{
    'quantity_kind': kind,
    'recognized_text': recognized,
    'thousands_quantity': ?thousands,
  },
};

/// 숫자 후보 112 · K `x27K` · 원판독 없는 K · 읽기 실패(unreadable) · kind 없는 수량 null · 그대로 61.
ScannerCandidate _candidate() {
  final entries = [
    _line(
      _millennium,
      0,
      quantity: '112',
      kind: 'numeric_candidate',
      recognized: 'x112',
    ),
    _line(
      _gehenna,
      1,
      kind: 'abbreviated',
      recognized: 'x27K',
      thousands: '27000',
    ),
    _line(_redWinter, 2, kind: 'abbreviated', thousands: '37000'),
    _line(_trinity, 3, kind: 'unreadable'),
    _line(_valkyrie, 4),
    _line(_abydos, 5, quantity: '61'),
  ];
  return ScannerCandidate(
    id: 'cand-g23-10',
    sessionId: scanItemFixtureTechSession.id,
    generation: scanItemFixtureTechSession.generation,
    revision: 1,
    kind: ScannerKind.inventory,
    payload: {
      'version': 1,
      'catalog_revision': 'g23-10-test',
      'entries': entries,
    },
    evidence: [
      for (final entry in entries) ...[
        ScannerFieldEvidence(
          field: 'entries[${entry['observed_slot']}].item_id',
          status: 'ok',
          source: 'inventory_detail',
          confidence: 0.97,
        ),
        ScannerFieldEvidence(
          field: 'entries[${entry['observed_slot']}].quantity',
          status: 'ok',
          source: 'inventory_count',
          confidence: 0.99,
        ),
      ],
    ],
    reviewRequired: true,
    approved: false,
  );
}

ScanItemReviewKind _kindOf(ScannerCandidate candidate) => scanItemFixtureKind(
  InventoryScanProfile.techNotes,
  scanItemFixtureTechSession,
  [candidate],
);

Map<String, ScanItemCell> _cellsByKey(ScannerCandidate candidate) => {
  for (final cell in scanItemCellsFor(
    kind: _kindOf(candidate),
    candidate: candidate,
    base: candidate,
    stored: scanItemStoredQuantities(scanItemFixtureInventory()),
    catalogByKey: {
      for (final entry in scanItemFixtureCatalog()) entry.resourceKey: entry,
    },
    slots: [scanItemFixtureUnresolvedSlot()],
  ))
    cell.resourceKey ?? cell.id: cell,
};

Finder _key(String value) => find.byKey(ValueKey(value));

void main() {
  test('검토 칸은 네 갈래로 갈리고 칸 상태 · 기본 미승인은 그대로다', () {
    final cells = _cellsByKey(_candidate());
    final unidentified = cells.values.singleWhere(
      (cell) => cell.state == ScanItemCellState.unidentified,
    );
    final expected = {
      _millennium: ScanItemReviewReason.approval,
      _gehenna: ScanItemReviewReason.thousands,
      _redWinter: ScanItemReviewReason.thousands,
      _trinity: ScanItemReviewReason.unread,
      _valkyrie: ScanItemReviewReason.unread,
      unidentified.id: ScanItemReviewReason.unidentified,
    };
    for (final MapEntry(:key, :value) in expected.entries) {
      final cell = cells[key]!;
      expect(cell.reviewGroup, isTrue, reason: key);
      expect(cell.approvedByDefault, isFalse, reason: key);
      expect(scanItemReviewReasonOf(cell), value, reason: key);
    }
    expect(cells[_millennium]!.state, ScanItemCellState.needsReview);
    expect(scanItemReviewReasonOf(cells[_abydos]!), isNull);

    // 칩: 숫자를 읽은 칸은 '확인 필요'가 아니라 '승인 대기'다.
    expect(scanItemCellChip(cells[_millennium]!), ('승인 대기', AppTones.warn));
    expect(scanItemCellChip(cells[_redWinter]!), ('K 선택', AppTones.warn));
    expect(scanItemCellChip(cells[_trinity]!), ('수량 미판독', AppTones.warn));
    expect(scanItemCellChip(unidentified), ('품목 미식별', AppTones.warn));
    expect(scanItemCellChip(cells[_abydos]!).$1, '그대로');

    // 분류 버튼 '확인 필요'는 네 갈래를 모두 담는 묶음 그대로다.
    expect(scanItemCounts(cells.values)[ScanItemFilter.needsReview], 6);
    expect(scanItemReviewReasonCounts(cells.values), {
      ScanItemReviewReason.approval: 1,
      ScanItemReviewReason.unidentified: 1,
      ScanItemReviewReason.thousands: 2,
      ScanItemReviewReason.unread: 2,
    });

    // 일괄 승인 확인 단계의 빠지는 이유도 같은 이름이다.
    expect(ScanItemBulkExclusion.thousandsChoice.label, 'K 선택');
    expect(ScanItemBulkExclusion.unread.label, '수량 미판독');
    expect(ScanItemBulkExclusion.unidentified.label, '품목 미식별');
  });

  test('주 버튼 부제는 남은 검토 칸을 갈래별로 센다', () {
    expect(
      scanItemApplySubtitle(
        review: 6,
        skipped: 1,
        reasons: scanItemReviewReasonCounts(_cellsByKey(_candidate()).values),
      ),
      '승인 대기 1칸 · 품목 미식별 1칸 · K 선택 2칸 · 수량 미판독 2칸 · 건너뛴 1칸은 빼고 적용합니다',
    );
    // 갈래를 주지 않으면 지금 글자 그대로다.
    expect(scanItemApplySubtitle(review: 2, skipped: 0), '확인 필요 2칸은 빼고 적용합니다');
  });

  testWidgets('보드: 칸 · 검사기 · 부제가 갈래 이름을 쓴다', (tester) async {
    final candidate = _candidate();
    tester.view.physicalSize = const Size(2560, 1392);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: BAPlannerTheme.dark(),
        home: Scaffold(
          body: ScanItemReviewBoardHarness(
            key: UniqueKey(),
            actions: FakeScanItemReviewActions(),
            kinds: [_kindOf(candidate)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    String tile(String key) => [
      for (final element
          in find
              .descendant(
                of: _key(
                  'scan-item-cell-value-${scanItemFixtureCellId(candidate, key)}',
                ),
                matching: find.byType(Text),
              )
              .evaluate())
        (element.widget as Text).data ?? '',
    ].join();
    expect(tile(_redWinter), 'K 선택');
    expect(tile(_trinity), '수량 미판독');
    expect(tile(_gehenna), '27K');
    expect(
      tester.widget<Text>(_key('scan-item-apply-subtitle')).data,
      '승인 대기 1칸 · K 선택 2칸 · 수량 미판독 2칸은 빼고 적용합니다',
    );
    expect(find.text('수량 미판독 · 0으로 보지 않음'), findsOneWidget);
  });
}
