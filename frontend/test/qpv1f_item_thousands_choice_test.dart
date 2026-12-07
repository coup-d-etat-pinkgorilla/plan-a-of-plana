// QPV1F: 아이템 결과 검토 보드의 수량 판독 노출 · K 줄 선택 · 적용 줄 출처(XB QPV1 2026-11-11, CF 줄 키 회신).
// - `quantity_kind`가 있는 줄은 근거와 상관없이 기본 승인하지 않는다(수량을 읽었으면 확인 필요, null이면 읽지 못함).
// - abbreviated(K) 줄: `27,000 사용 · 천 미만 생략` / `정확한 수량 직접 입력` 두 버튼, 초기 미선택, 고르기 전에는 원판독 `27K`.
// - 적용 줄에는 `quantity_kind`가 있는 줄에만 `quantity_provenance`를 더한다. 없는 줄은 지금과 같다.
// 후보 · 근거 · 수량은 합성 값이다(실제 스캔 결과가 아니다). 바깥 일은 가짜 actions가 받고, 실제 시간에 기대지 않는다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

const _thousandsLabel = '27,000 사용 · 천 미만 생략';
const _manualLabel = '정확한 수량 직접 입력';

/// 키를 지우는 표지(줄 만들기 [_line]의 [thousands]).
const _absent = Object();

final _millennium = scanItemFixtureTechKey('Millennium', 4); // 이전 96
final _gehenna = scanItemFixtureTechKey('Gehenna', 4); // 이전 140
final _trinity = scanItemFixtureTechKey('Trinity', 4); // 이전 88
final _abydos = scanItemFixtureTechKey('Abydos', 4); // 이전 61
final _hyakkiyako = scanItemFixtureTechKey('Hyakkiyako', 4); // 이전 44

/// 후보 줄 하나. [kind]가 null이면 `quantity_kind` · `recognized_text` · `thousands_quantity` 키를 넣지 않는다.
Map<String, dynamic> _line(
  String key,
  int slot, {
  String? quantity,
  String? kind,
  String recognized = '',
  Object? thousands,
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
    if (!identical(thousands, _absent)) 'thousands_quantity': thousands,
  },
};

/// 줄마다 식별 · 수량 근거가 모두 안전(`ok`)인 기술 노트 후보.
ScannerCandidate _candidate(List<Map<String, dynamic>> entries) =>
    ScannerCandidate(
      id: 'cand-qpv1',
      sessionId: scanItemFixtureTechSession.id,
      generation: scanItemFixtureTechSession.generation,
      revision: 1,
      kind: ScannerKind.inventory,
      payload: {
        'version': 1,
        'catalog_revision': 'qpv1-test',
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

/// 기본 후보: 읽은 값 112(numeric_candidate) · K `x27K` · 읽기 실패 · 그대로 61 · 바뀜 44 → 52(뒤 둘은 `quantity_kind` 없음).
ScannerCandidate _mixedCandidate({Object? thousands = '27000'}) => _candidate([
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
    thousands: thousands,
  ),
  _line(_trinity, 2, kind: 'unreadable'),
  _line(_abydos, 3, quantity: '61'),
  _line(_hyakkiyako, 4, quantity: '52'),
]);

ScanItemReviewKind _kindOf(ScannerCandidate candidate) => scanItemFixtureKind(
  InventoryScanProfile.techNotes,
  scanItemFixtureTechSession,
  [candidate],
);

List<ScanItemCell> _cellsOf(ScannerCandidate candidate) => scanItemCellsFor(
  kind: _kindOf(candidate),
  candidate: candidate,
  base: candidate,
  stored: scanItemStoredQuantities(scanItemFixtureInventory()),
  catalogByKey: {
    for (final entry in scanItemFixtureCatalog()) entry.resourceKey: entry,
  },
);

/// 변경 전(QPV1F 앞) `scanItemSubsetPayload` 본문 그대로.
Map<String, dynamic>? _legacySubsetPayload({
  required Map<String, dynamic> payload,
  required List<ScanItemCell> approved,
  required Map<String, int> quantities,
}) {
  final entries = <Map<String, dynamic>>[];
  for (final cell in approved) {
    final entry = cell.entry;
    final quantity = quantities[cell.id] ?? cell.scanned;
    if (entry == null || quantity == null) continue;
    entries.add({...entry, 'quantity': '$quantity'});
  }
  if (entries.isEmpty) return null;
  return {...payload, 'entries': entries};
}

Future<FakeScanItemReviewActions> _pump(
  WidgetTester tester,
  ScannerCandidate candidate,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanItemReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanItemReviewBoardHarness(
          key: UniqueKey(),
          actions: actions,
          kinds: [_kindOf(candidate)],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return actions;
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

Future<void> _enter(WidgetTester tester, String text) async {
  await tester.enterText(_key('scan-item-quantity-input'), text);
  await tester.pumpAndSettle();
}

TextField _input(WidgetTester tester) =>
    tester.widget<TextField>(_key('scan-item-quantity-input'));

bool _buttonEnabled(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      TonalButton(:final onPressed) => onPressed != null,
      RailButton(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

String _textOf(WidgetTester tester, String key) =>
    (tester.widget(_key(key)) as Text).data ?? '';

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

/// 적용 버튼을 누르고 가짜 scanner가 받은 줄(key → 줄)을 돌려준다.
Future<Map<String, Map<String, dynamic>>> _applyAndRead(
  WidgetTester tester,
  FakeScanItemReviewActions actions,
  ScannerCandidate candidate,
) async {
  await _tap(tester, 'scan-item-apply');
  final payload = actions.subsetPayloads[scanCandidateKey(candidate)];
  expect(payload, isNotNull);
  return {
    for (final raw in payload!['entries'] as List)
      (raw as Map)['key'] as String: Map<String, dynamic>.from(raw),
  };
}

void main() {
  group('칸 규칙(순수)', () {
    test('① quantity_kind가 있으면 안전 근거여도 확인 필요 · 기본 미승인, 키를 빼면 지금처럼', () {
      final byKey = {
        for (final cell in _cellsOf(_mixedCandidate())) cell.resourceKey: cell,
      };
      final numeric = byKey[_millennium]!;
      expect(numeric.evidence.every((item) => item.status == 'ok'), isTrue);
      expect(numeric.state, ScanItemCellState.needsReview);
      expect(numeric.approvedByDefault, isFalse);
      expect(byKey[_gehenna]!.state, ScanItemCellState.unread);
      expect(byKey[_gehenna]!.approvedByDefault, isFalse);
      expect(byKey[_trinity]!.state, ScanItemCellState.unread);
      expect(byKey[_abydos]!.state, ScanItemCellState.unchanged);
      expect(byKey[_hyakkiyako]!.state, ScanItemCellState.changed);
      expect(scanItemCounts(byKey.values), {
        ScanItemFilter.all: 5,
        ScanItemFilter.needsReview: 3,
        ScanItemFilter.changed: 1,
        ScanItemFilter.unchanged: 1,
      });

      // 같은 줄에서 quantity_kind 계열 키를 빼면 근거 · 이전값 규칙 그대로다.
      final plain = {
        for (final cell in _cellsOf(
          _candidate([
            _line(_millennium, 0, quantity: '112'),
            _line(_gehenna, 1, quantity: '140'),
          ]),
        ))
          cell.resourceKey: cell,
      };
      expect(plain[_millennium]!.state, ScanItemCellState.changed);
      expect(plain[_millennium]!.approvedByDefault, isTrue);
      expect(plain[_gehenna]!.state, ScanItemCellState.unchanged);
      final kinded = {
        for (final cell in _cellsOf(
          _candidate([
            _line(_gehenna, 1, quantity: '140', kind: 'numeric_candidate'),
          ]),
        ))
          cell.resourceKey: cell,
      };
      expect(kinded[_gehenna]!.state, ScanItemCellState.needsReview);
      expect(kinded[_gehenna]!.approvedByDefault, isFalse);
    });

    test('⑥ thousands_quantity가 정규 정수 글자가 아니거나 없으면 천 단위 값 없음', () {
      String? thousandsOf(Object? thousands) {
        final cell = _cellsOf(
          _mixedCandidate(thousands: thousands),
        ).firstWhere((cell) => cell.resourceKey == _gehenna);
        return cell.thousandsQuantity;
      }

      expect(thousandsOf('27000'), '27000');
      expect(thousandsOf('027000'), isNull);
      expect(thousandsOf('27,000'), isNull);
      expect(thousandsOf(27000), isNull);
      expect(thousandsOf(null), isNull);
      expect(thousandsOf(_absent), isNull);
      expect(scanItemThousandsLabel('27000'), _thousandsLabel);
      expect(scanItemThousandsLabel('1234000'), '1,234,000 사용 · 천 미만 생략');
    });

    test(
      '출처: K는 선택으로만 · numeric은 고쳤는지로 · unreadable은 직접 값만, 정할 수 없으면 줄 없음',
      () {
        final candidate = _mixedCandidate();
        final cells = _cellsOf(candidate);
        final byKey = {for (final cell in cells) cell.resourceKey: cell};
        final k = byKey[_gehenna]!;
        final numeric = byKey[_millennium]!;
        final unreadable = byKey[_trinity]!;
        Map<String, Map<String, dynamic>> read(
          Map<String, int> quantities,
          Map<String, ScanItemThousandsChoice> choices,
        ) {
          final payload = scanItemSubsetPayload(
            payload: candidate.payload,
            approved: cells,
            quantities: quantities,
            choices: choices,
          )!;
          return {
            for (final raw in payload['entries'] as List)
              (raw as Map)['key'] as String: Map<String, dynamic>.from(raw),
          };
        }

        final picked = read(
          {k.id: 27000, unreadable.id: 0},
          {k.id: ScanItemThousandsChoice.thousands},
        );
        expect(picked[_gehenna]!['quantity'], '27000');
        expect(
          picked[_gehenna]!['quantity_provenance'],
          'user_selected_thousands',
        );
        expect(picked[_millennium]!['quantity'], '112');
        expect(
          picked[_millennium]!['quantity_provenance'],
          'user_confirmed_candidate',
        );
        expect(picked[_trinity]!['quantity'], '0');
        expect(
          picked[_trinity]!['quantity_provenance'],
          'user_entered_quantity',
        );
        expect(picked[_abydos]!.containsKey('quantity_provenance'), isFalse);
        expect(
          picked[_hyakkiyako]!.containsKey('quantity_provenance'),
          isFalse,
        );

        final typed = read(
          {k.id: 26999, numeric.id: 113},
          {k.id: ScanItemThousandsChoice.manual},
        );
        expect(typed[_gehenna]!['quantity'], '26999');
        expect(
          typed[_gehenna]!['quantity_provenance'],
          'user_entered_quantity',
        );
        expect(typed[_millennium]!['quantity'], '113');
        expect(
          typed[_millennium]!['quantity_provenance'],
          'user_entered_quantity',
        );
        // unreadable에 직접 값이 없으면 줄이 없다.
        expect(typed.containsKey(_trinity), isFalse);

        // K: 선택이 없거나, 천 단위 선택인데 값이 thousands_quantity와 다르면 줄에 넣지 않는다.
        expect(read({k.id: 27000}, const {}).containsKey(_gehenna), isFalse);
        expect(
          read(
            {k.id: 26999},
            {k.id: ScanItemThousandsChoice.thousands},
          ).containsKey(_gehenna),
          isFalse,
        );
        // 직접 입력을 골랐어도 값이 없으면 줄이 없다(K의 quantity를 쓰지 않는다).
        expect(
          read(const {}, {
            k.id: ScanItemThousandsChoice.manual,
          }).containsKey(_gehenna),
          isFalse,
        );
      },
    );

    test('⑦ quantity_kind 없는 줄만 있는 후보의 적용 줄은 변경 전 함수 결과와 같다(출처 키 0)', () {
      final tech = scanItemFixtureTechCandidate();
      final cells = scanItemCellsFor(
        kind: scanItemFixtureKinds().first,
        candidate: tech,
        base: tech,
        stored: scanItemStoredQuantities(scanItemFixtureInventory()),
        catalogByKey: {
          for (final entry in scanItemFixtureCatalog())
            entry.resourceKey: entry,
        },
      );
      final approved = [
        for (final cell in cells)
          if (cell.approvedByDefault ||
              cell.resourceKey == scanItemFixtureTechKey('Millennium', 4))
            cell,
      ];
      final quantities = {approved.first.id: 100, approved.last.id: 0};
      final now = scanItemSubsetPayload(
        payload: tech.payload,
        approved: approved,
        quantities: quantities,
        choices: {approved.first.id: ScanItemThousandsChoice.thousands},
      );
      final before = _legacySubsetPayload(
        payload: tech.payload,
        approved: approved,
        quantities: quantities,
      );
      expect(now, before);
      expect(
        (now!['entries'] as List).any(
          (entry) => (entry as Map).containsKey('quantity_provenance'),
        ),
        isFalse,
      );
    });
  });

  group('보드', () {
    testWidgets('② K 줄 초기: 두 버튼 · 입력 꺼짐 · 승인 불가 · 적용 대상 밖, 목록은 원판독 27K', (
      tester,
    ) async {
      final candidate = _mixedCandidate();
      final actions = await _pump(tester, candidate);
      expect(_textOf(tester, 'scan-item-count-needsReview'), '3');
      expect(_tileValue(tester, candidate, _gehenna), '27K');
      final tile = _key(
        'scan-item-cell-${scanItemFixtureCellId(candidate, _gehenna)}',
      );
      for (final shown in ['27000', '27,000']) {
        expect(
          find.descendant(of: tile, matching: find.textContaining(shown)),
          findsNothing,
        );
      }

      await _select(tester, candidate, _gehenna);
      expect(find.text(_thousandsLabel), findsOneWidget);
      expect(find.text(_manualLabel), findsOneWidget);
      expect(_buttonEnabled(tester, 'scan-item-thousands-use'), isTrue);
      expect(_buttonEnabled(tester, 'scan-item-thousands-manual'), isTrue);
      expect(_textOf(tester, 'scan-item-inspector-reading'), '27K');
      expect(_input(tester).enabled, isFalse);
      expect(_input(tester).controller!.text, '');
      expect(_buttonEnabled(tester, 'scan-item-quantity-plus'), isFalse);
      expect(_buttonEnabled(tester, 'scan-item-quantity-minus'), isFalse);
      expect(_buttonEnabled(tester, 'scan-item-approve'), isFalse);
      expect(_textOf(tester, 'scan-item-approve-title'), '수량을 입력하면 승인할 수 있습니다');

      final lines = await _applyAndRead(tester, actions, candidate);
      expect(lines.keys.toSet(), {_abydos, _hyakkiyako});
    });

    testWidgets('③ 천 단위 사용 → 적용 줄 27000 · user_selected_thousands, 원 키 그대로', (
      tester,
    ) async {
      final candidate = _mixedCandidate();
      final actions = await _pump(tester, candidate);
      await _select(tester, candidate, _gehenna);
      await _tap(tester, 'scan-item-thousands-use');
      expect(_input(tester).enabled, isFalse);
      expect(_input(tester).controller!.text, '27000');
      expect(_buttonEnabled(tester, 'scan-item-quantity-plus'), isFalse);
      expect(_textOf(tester, 'scan-item-approve-title'), '승인한 칸입니다 · 27000');
      // 고른 뒤에도 원판독을 남긴다(천 미만 생략 값).
      expect(_textOf(tester, 'scan-item-inspector-reading'), '27K');

      final lines = await _applyAndRead(tester, actions, candidate);
      final k = lines[_gehenna]!;
      expect(k['quantity'], '27000');
      expect(k['quantity_provenance'], 'user_selected_thousands');
      expect(k['recognized_text'], 'x27K');
      expect(k['quantity_kind'], 'abbreviated');
      expect(k['thousands_quantity'], '27000');
      expect(k.containsKey('resolution'), isFalse);
      expect(lines.keys.toSet(), {_gehenna, _abydos, _hyakkiyako});
    });

    testWidgets('④ 직접 입력 26999 → user_entered_quantity', (tester) async {
      final candidate = _mixedCandidate();
      final actions = await _pump(tester, candidate);
      await _select(tester, candidate, _gehenna);
      await _tap(tester, 'scan-item-thousands-manual');
      expect(_input(tester).enabled, isTrue);
      expect(_input(tester).controller!.text, '');
      expect(_buttonEnabled(tester, 'scan-item-approve'), isFalse);
      await _enter(tester, '26999');
      expect(_textOf(tester, 'scan-item-approve-title'), '승인한 칸입니다 · 26999');

      final lines = await _applyAndRead(tester, actions, candidate);
      expect(lines[_gehenna]!['quantity'], '26999');
      expect(lines[_gehenna]!['quantity_provenance'], 'user_entered_quantity');
      expect(lines[_gehenna]!['recognized_text'], 'x27K');
    });

    testWidgets('④ 버튼을 바꾸면 이전 값 · 출처를 지운다', (tester) async {
      final candidate = _mixedCandidate();
      final actions = await _pump(tester, candidate);
      await _select(tester, candidate, _gehenna);

      // 천 단위 → 직접 입력: 빈 칸 · 승인 해제.
      await _tap(tester, 'scan-item-thousands-use');
      await _tap(tester, 'scan-item-thousands-manual');
      expect(_input(tester).controller!.text, '');
      expect(_buttonEnabled(tester, 'scan-item-approve'), isFalse);
      expect(_textOf(tester, 'scan-item-approve-title'), '수량을 입력하면 승인할 수 있습니다');
      expect(_tileValue(tester, candidate, _gehenna), '27K');

      // 직접 입력 → 천 단위: 넣은 값을 버린다. 다시 직접 입력이면 빈 칸이다.
      await _enter(tester, '26999');
      await _tap(tester, 'scan-item-thousands-use');
      expect(_input(tester).controller!.text, '27000');
      await _tap(tester, 'scan-item-thousands-manual');
      expect(_input(tester).controller!.text, '');
      await _tap(tester, 'scan-item-thousands-use');

      final lines = await _applyAndRead(tester, actions, candidate);
      expect(lines[_gehenna]!['quantity'], '27000');
      expect(
        lines[_gehenna]!['quantity_provenance'],
        'user_selected_thousands',
      );
    });

    testWidgets(
      '⑤ numeric 그대로 승인 → user_confirmed_candidate · unreadable 0 입력 → user_entered_quantity',
      (tester) async {
        final candidate = _mixedCandidate();
        final actions = await _pump(tester, candidate);
        await _select(tester, candidate, _millennium);
        expect(_textOf(tester, 'scan-item-approve-title'), '112로 승인');
        await _tap(tester, 'scan-item-approve');
        await _select(tester, candidate, _trinity);
        expect(_input(tester).enabled, isTrue);
        await _enter(tester, '0');
        expect(_textOf(tester, 'scan-item-approve-title'), '승인한 칸입니다 · 0');

        final lines = await _applyAndRead(tester, actions, candidate);
        expect(lines[_millennium]!['quantity'], '112');
        expect(
          lines[_millennium]!['quantity_provenance'],
          'user_confirmed_candidate',
        );
        expect(lines[_millennium]!['recognized_text'], 'x112');
        expect(lines[_millennium]!['quantity_kind'], 'numeric_candidate');
        expect(lines[_trinity]!['quantity'], '0');
        expect(
          lines[_trinity]!['quantity_provenance'],
          'user_entered_quantity',
        );
        expect(lines[_trinity]!['quantity_kind'], 'unreadable');
        expect(lines[_abydos]!.containsKey('quantity_provenance'), isFalse);
        expect(lines[_hyakkiyako]!.containsKey('quantity_provenance'), isFalse);
      },
    );

    testWidgets('⑤ numeric 고쳐서 승인 → user_entered_quantity', (tester) async {
      final candidate = _mixedCandidate();
      final actions = await _pump(tester, candidate);
      await _select(tester, candidate, _millennium);
      await _enter(tester, '113');
      final lines = await _applyAndRead(tester, actions, candidate);
      expect(lines[_millennium]!['quantity'], '113');
      expect(
        lines[_millennium]!['quantity_provenance'],
        'user_entered_quantity',
      );
    });

    testWidgets('⑥ thousands_quantity가 정규 글자가 아니거나 없으면 첫 버튼 없음', (
      tester,
    ) async {
      for (final thousands in <Object?>['027000', '27,000', 27000, _absent]) {
        final candidate = _mixedCandidate(thousands: thousands);
        await _pump(tester, candidate);
        await _select(tester, candidate, _gehenna);
        expect(_key('scan-item-thousands-use'), findsNothing);
        expect(find.textContaining('사용 · 천 미만 생략'), findsNothing);
        expect(find.text(_manualLabel), findsOneWidget);
        expect(_input(tester).enabled, isFalse);
        await _tap(tester, 'scan-item-thousands-manual');
        expect(_input(tester).enabled, isTrue);
      }
    });
  });
}
