// QPV1F2: 아이템 결과 검토 보드의 K 칸 칩 `선택 필요` · 적용 칸 수 정합(QPV1F `e90b929bb` 발견 2건, 사용자 결정 2026-11-11).
// - abbreviated(K) 줄이고 아직 고르지 않은 칸의 검사기 칩은 '읽지 못함' 대신 `선택 필요`다. 목록 타일은 '읽지 못함'이 나오던
//   자리(원판독 글자가 없는 K 칸)만 `선택 필요`이고, 원판독이 있으면 지금처럼 `27K`다. 고른 뒤 타일은 지금 그대로이고, 고른 뒤
//   칩은 SEV1(사용자 결정 2026-11-12)부터 `선택함`(중립 톤)이다.
// - 부분 적용 대상의 칸 수는 payload `entries`에 실제로 들어간 줄 수다. 0이면 대상이 아니다.
// 후보 · 근거 · 수량은 합성 값이다(실제 스캔 결과가 아니다). 바깥 일은 가짜 actions가 받고, 실제 시간에 기대지 않는다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/hatch.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

const _awaiting = 'K 선택'; // ㉓ 10(CM 12-06 10:15)
const _unread = '수량 미판독'; // ㉓ 10
const _chosen = '선택함';

final _millennium = scanItemFixtureTechKey('Millennium', 4); // 이전 96
final _gehenna = scanItemFixtureTechKey('Gehenna', 4); // 이전 140
final _redWinter = scanItemFixtureTechKey('RedWinter', 4); // 이전 37
final _trinity = scanItemFixtureTechKey('Trinity', 4); // 이전 88
final _valkyrie = scanItemFixtureTechKey('Valkyrie', 4); // 이전 29
final _abydos = scanItemFixtureTechKey('Abydos', 4); // 이전 61

/// 후보 줄 하나. [kind]가 null이면 `quantity_kind` · `recognized_text` · `thousands_quantity` 키를 넣지 않는다.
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

/// 읽은 값 112(numeric) · K `x27K` · 원판독 없는 K · 읽기 실패(unreadable) · kind 없는 수량 null · 그대로 61.
/// 식별 · 수량 근거는 모두 안전(`ok`)이다.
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
    id: 'cand-qpv1f2',
    sessionId: scanItemFixtureTechSession.id,
    generation: scanItemFixtureTechSession.generation,
    revision: 1,
    kind: ScannerKind.inventory,
    payload: {
      'version': 1,
      'catalog_revision': 'qpv1f2-test',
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
  ))
    cell.resourceKey ?? cell.id: cell,
};

Future<void> _pump(WidgetTester tester, ScannerCandidate candidate) async {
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
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _select(
  WidgetTester tester,
  ScannerCandidate candidate,
  String key,
) => _tap(tester, 'scan-item-cell-${scanItemFixtureCellId(candidate, key)}');

String _chip(WidgetTester tester) =>
    tester.widget<BaChip>(_key('scan-item-inspector-chip')).label;

/// 타일 값 줄 글자를 이어 붙인다.
String _tileValue(
  WidgetTester tester,
  ScannerCandidate candidate,
  String key,
) => [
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

void main() {
  group('칩(순수)', () {
    test('① 고르기 전 K 칸은 선택 필요, 고른 뒤 선택함(SEV1), 다른 읽지 못함 칸은 그대로', () {
      final cells = _cellsByKey(_candidate());
      final gehenna = cells[_gehenna]!;
      final redWinter = cells[_redWinter]!;

      // 칸 상태 enum · 분류 · 기본 미승인은 그대로다.
      for (final cell in [gehenna, redWinter]) {
        expect(cell.state, ScanItemCellState.unread);
        expect(cell.reviewGroup, isTrue);
        expect(cell.approvedByDefault, isFalse);
        expect(scanItemAwaitingChoice(cell, null), isTrue);
        expect(scanItemCellChip(cell), (_awaiting, AppTones.warn));
        for (final choice in ScanItemThousandsChoice.values) {
          expect(scanItemAwaitingChoice(cell, choice), isFalse);
          // SEV1: 고른 뒤 칩은 선택함(중립 톤).
          expect(scanItemCellChip(cell, choice: choice), (
            _chosen,
            AppTones.gray,
          ));
        }
      }
      for (final key in [_trinity, _valkyrie]) {
        final cell = cells[key]!;
        expect(cell.state, ScanItemCellState.unread);
        expect(scanItemAwaitingChoice(cell, null), isFalse);
        expect(scanItemCellChip(cell), (_unread, AppTones.warn));
      }
      expect(scanItemCellChip(cells[_millennium]!).$1, '승인 대기'); // ㉓ 10
      expect(scanItemCellChip(cells[_abydos]!).$1, '그대로');
      expect(scanItemCounts(cells.values), {
        ScanItemFilter.all: 6,
        ScanItemFilter.needsReview: 5,
        ScanItemFilter.changed: 0,
        ScanItemFilter.unchanged: 1,
      });
    });
  });

  group('칩 · 목록(보드)', () {
    testWidgets('① K 칸 고르기 전: 칩 · 목록에 선택 필요, 읽지 못함 없음', (tester) async {
      final candidate = _candidate();
      await _pump(tester, candidate);
      expect(_textOf(tester, 'scan-item-count-needsReview'), '5');

      // 원판독 있는 K 칸: 타일은 지금처럼 27K, 칩은 선택 필요.
      expect(_tileValue(tester, candidate, _gehenna), '27K');
      await _select(tester, candidate, _gehenna);
      expect(_chip(tester), _awaiting);

      // 원판독 없는 K 칸: 타일 · 칩 모두 선택 필요, 빗금 · 읽지 못함 없음.
      expect(_tileValue(tester, candidate, _redWinter), _awaiting);
      final redWinterTile = _key(
        'scan-item-cell-value-${scanItemFixtureCellId(candidate, _redWinter)}',
      );
      expect(
        find.descendant(of: redWinterTile, matching: find.byType(HatchBox)),
        findsNothing,
      );
      await _select(tester, candidate, _redWinter);
      expect(_chip(tester), _awaiting);
      expect(find.text(_awaiting), findsNWidgets(2)); // 타일 · 칩
      for (final key in [_gehenna, _redWinter]) {
        expect(
          find.descendant(
            of: _key('scan-item-cell-${scanItemFixtureCellId(candidate, key)}'),
            matching: find.text(_unread),
          ),
          findsNothing,
        );
      }

      // unreadable · kind 없는 수량 null 칸은 읽지 못함 그대로(빗금 포함).
      for (final key in [_trinity, _valkyrie]) {
        expect(_tileValue(tester, candidate, key), _unread);
        expect(
          find.descendant(
            of: _key(
              'scan-item-cell-value-${scanItemFixtureCellId(candidate, key)}',
            ),
            matching: find.byType(HatchBox),
          ),
          findsOneWidget,
        );
        await _select(tester, candidate, key);
        expect(_chip(tester), _unread);
      }
      // 범례에 새 줄은 없다(남은 것은 원판독 없는 K 타일 하나 · ㉓ 10부터 주 버튼 부제의 갈래 셈 하나).
      expect(find.textContaining(_awaiting), findsNWidgets(2));
      expect(_textOf(tester, 'scan-item-apply-subtitle'), contains('K 선택 2칸'));
    });

    testWidgets('① 고른 뒤 칩은 선택함(SEV1), 나머지는 지금 그대로: 천 단위 · 직접 입력', (
      tester,
    ) async {
      final candidate = _candidate();
      await _pump(tester, candidate);

      await _select(tester, candidate, _gehenna);
      await _tap(tester, 'scan-item-thousands-use');
      expect(_chip(tester), _chosen);
      expect(_textOf(tester, 'scan-item-approve-title'), '승인한 칸입니다 · 27000');
      expect(_textOf(tester, 'scan-item-inspector-reading'), '27K');
      expect(_tileValue(tester, candidate, _gehenna), contains('27000'));
      await _tap(tester, 'scan-item-thousands-manual');
      expect(_chip(tester), _chosen);
      expect(_tileValue(tester, candidate, _gehenna), '27K');

      // 원판독 없는 K 칸: 직접 입력을 고르고 값이 없으면 타일은 지금처럼 읽지 못함(빗금), 칩은 선택함(SEV1).
      await _select(tester, candidate, _redWinter);
      await _tap(tester, 'scan-item-thousands-manual');
      expect(_chip(tester), _chosen);
      expect(_tileValue(tester, candidate, _redWinter), _unread);
      // 칸 · 칩에는 없다. ㉓ 10: 값이 없는 K 칸은 승인 전이라 주 버튼 부제의 갈래 셈에만 남는다.
      expect(find.text(_awaiting), findsNothing);
      expect(find.textContaining(_awaiting), findsOneWidget);
    });
  });

  group('적용 칸 수(순수)', () {
    test('② 승인 3칸 중 출처를 정할 수 없는 1칸은 세지 않는다, 모두 빠지면 대상 없음', () {
      final candidate = _candidate();
      final cells = _cellsByKey(candidate);
      // K 칸은 선택 없이 값만 주입(출처를 정할 수 없음).
      final approved = [cells[_millennium]!, cells[_gehenna]!, cells[_abydos]!];
      final target = scanItemApplyTarget(
        candidate: candidate,
        payload: candidate.payload,
        approved: approved,
        quantities: {cells[_gehenna]!.id: 27000},
      );
      expect(target, isNotNull);
      final entries = target!.payload['entries'] as List;
      expect(entries, hasLength(2));
      expect(target.cellCount, 2);
      expect(
        [for (final entry in entries) (entry as Map)['key']],
        [_millennium, _abydos],
      );
      expect(target.candidate, same(candidate));
      expect(target.payload['catalog_revision'], 'qpv1f2-test');

      // 같은 칸에 선택이 있으면 셋 다 들어가고 칸 수도 3이다.
      final chosen = scanItemApplyTarget(
        candidate: candidate,
        payload: candidate.payload,
        approved: approved,
        quantities: {cells[_gehenna]!.id: 27000},
        choices: {cells[_gehenna]!.id: ScanItemThousandsChoice.thousands},
      );
      expect(chosen!.cellCount, 3);
      expect(chosen.payload['entries'] as List, hasLength(3));

      // 승인 칸이 모두 빠지면(선택 없는 K · 값 없는 unreadable) 대상이 아니다.
      expect(
        scanItemApplyTarget(
          candidate: candidate,
          payload: candidate.payload,
          approved: [cells[_gehenna]!, cells[_trinity]!],
          quantities: {cells[_gehenna]!.id: 27000},
        ),
        isNull,
      );
      expect(
        scanItemApplyTarget(
          candidate: candidate,
          payload: candidate.payload,
          approved: const [],
          quantities: const {},
        ),
        isNull,
      );
    });
  });
}

String _textOf(WidgetTester tester, String key) =>
    (tester.widget(_key(key)) as Text).data ?? '';
