// R-41 F9 품목 일괄 승인(CM 2026-11-26 00:35 원칙 · R-41-ASK 미정 1건) · R-94 숫자 후보 다시 포함(CM 2026-12-03 23:00 —
// ⑭ CM 11-29 23:58의 '하나씩 확인'을 바꾼다).
// - 범위 계산(순수): 읽힌 줄은 `quantity_kind` 없는 줄 · 숫자 후보(`numeric_candidate` — '확인 필요') 모두 들고, K 선택 ·
//   읽지 못함(`unreadable` · 수량 null) · 미식별 · 끝나지 않은 종류는 빠지며, 사용자가 건너뛴 줄은 덮지 않는다.
//   미정 상수(신뢰도 낮은 줄) 양쪽 값과 기본값(넣는다)은 수량이 확실한 줄에서 본다.
// - 달라진 줄 순서: 저장값과 다른 줄(저장값 모름 포함)이 위, 종류 순서 → 칸 순서. 기준값을 만들지 않는다.
// - 화면: 단추가 누르기 전에 승인할 줄 수를 보인다(`읽힌 n줄 모두 승인`). 숫자 후보뿐인 보드도 단추로 승인한다. 고정 형식 보드에서 단추 → 확인 단계(`n줄을 승인합니다 — 달라진 m줄`),
//   확인 전에는 승인하지 않음, Enter · Space 확인 · Esc 닫기, 확인 중 주 버튼 꺼짐, 일괄 뒤 payload = 줄마다 승인한
//   payload, 건너뛴 줄은 덮지 않음, 1280×720 넘침 0.
// 후보 · 근거 · 수량은 합성 값이다(실제 스캔 결과가 아니다).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

final _millennium = scanItemFixtureTechKey('Millennium', 4); // 저장 96
final _gehenna = scanItemFixtureTechKey('Gehenna', 4); // 저장 140
final _trinity = scanItemFixtureTechKey('Trinity', 4); // 저장 88
final _abydos = scanItemFixtureTechKey('Abydos', 4); // 저장 61
final _hyakkiyako = scanItemFixtureTechKey('Hyakkiyako', 4); // 저장 44
final _redWinter = scanItemFixtureTechKey('RedWinter', 4); // 저장 37
final _valkyrie = scanItemFixtureTechKey('Valkyrie', 4); // 저장 29
final _unseenKey = scanItemFixtureTechKey('Valkyrie', 3); // 미관측(저장 47)

Map<String, dynamic> _line(
  String key,
  int slot,
  String kind, {
  String? quantity,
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
  'quantity_kind': kind,
  'recognized_text': recognized,
  'thousands_quantity': thousands,
};

Map<String, dynamic> _unseen(String key) => {
  'key': key,
  'item_id': key,
  'name': null,
  'profile_id': 'tech_notes',
  'inventory_scan_profile': 'tech_notes',
  'observed_slot': null,
  'quantity_kind': 'unseen_saved',
  'recognized_text': '',
  'previous_quantity': '47',
  'quantity': null,
  'thousands_quantity': null,
};

/// QPV1 격자 후보: 숫자 후보 5(그중 트리니티는 신뢰도 낮음) · K 1 · 읽지 못함 1 · 미관측 1.
ScannerCandidate _qpv1Candidate() {
  final entries = [
    _line(
      _millennium,
      0,
      'numeric_candidate',
      quantity: '722',
      recognized: 'x722',
    ),
    _line(
      _gehenna,
      1,
      'numeric_candidate',
      quantity: '140',
      recognized: 'x140',
    ),
    _line(
      _trinity,
      2,
      'numeric_candidate',
      quantity: '102',
      recognized: 'x102',
    ),
    _line(_abydos, 3, 'abbreviated', recognized: 'x27K', thousands: '27000'),
    _line(_hyakkiyako, 4, 'unreadable'),
    _line(
      _redWinter,
      5,
      'numeric_candidate',
      quantity: '37',
      recognized: 'x37',
    ),
    _line(_valkyrie, 6, 'numeric_candidate', quantity: '30', recognized: 'x30'),
    _unseen(_unseenKey),
  ];
  return ScannerCandidate(
    id: 'cand-f9',
    sessionId: scanItemFixtureTechSession.id,
    generation: scanItemFixtureTechSession.generation,
    revision: 1,
    kind: ScannerKind.inventory,
    payload: {'version': 1, 'catalog_revision': 'f9-test', 'entries': entries},
    evidence: [
      for (final entry in entries)
        if (entry['observed_slot'] case final int slot) ...[
          ScannerFieldEvidence(
            field: 'entries[$slot].item_id',
            status: 'ok',
            source: 'inventory_detail',
            confidence: 0.97,
          ),
          ScannerFieldEvidence(
            field: 'entries[$slot].quantity',
            status: slot == 2 ? 'uncertain' : 'ok',
            source: 'inventory_count',
            confidence: slot == 2 ? 0.58 : 0.99,
          ),
        ],
      const ScannerFieldEvidence(
        field: 'scan_coverage',
        status: 'ok',
        source: 'inventory_navigation',
        confidence: 1,
        note: 'profile=tech_notes;terminal=True;ordered=True',
      ),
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

Map<String, InventoryCatalogEntry> _catalogByKey() => {
  for (final entry in scanItemFixtureCatalog()) entry.resourceKey: entry,
};

List<ScanItemCell> _cellsOf(
  ScanItemReviewKind kind, {
  Map<String, int?>? stored,
  List<ScannerUnresolvedSlot> slots = const [],
}) => [
  for (final candidate in kind.candidates)
    ...scanItemCellsFor(
      kind: kind,
      candidate: candidate,
      base: candidate,
      stored: stored ?? scanItemStoredQuantities(scanItemFixtureInventory()),
      catalogByKey: _catalogByKey(),
      slots: slots,
    ),
];

ScanItemBulkPlan _plan(
  Iterable<ScanItemCell> cells, {
  bool? includeLowConfidence,
  Set<String> skipped = const {},
}) => includeLowConfidence == null
    ? scanItemBulkPlan(
        cells,
        value: (cell) => cell.abbreviated ? null : cell.scanned,
        approved: (cell) => cell.approvedByDefault,
        userSkipped: (cell) => skipped.contains(cell.resourceKey),
      )
    : scanItemBulkPlan(
        cells,
        value: (cell) => cell.abbreviated ? null : cell.scanned,
        approved: (cell) => cell.approvedByDefault,
        userSkipped: (cell) => skipped.contains(cell.resourceKey),
        includeLowConfidence: includeLowConfidence,
      );

List<String?> _keys(Iterable<ScanItemCell> cells) => [
  for (final cell in cells) cell.resourceKey,
];

/// 가짜 조각 요청: 부른 (후보 id, revision, slot)을 적고 합성 PNG로 답한다.
class _Loader {
  final List<(String, int, int)> calls = [];

  Future<ScannerQuantityCrop> call(ScannerCandidate candidate, int slot) {
    calls.add((candidate.id, candidate.revision, slot));
    return Future.value(
      ScannerQuantityCrop.fromWire(
        {
          'candidate_id': candidate.id,
          'candidate_revision': candidate.revision,
          'observed_slot': slot,
          'resolution': {'width': 96, 'height': 24},
          'crop_png_base64': mockQuantityCropPngBase64,
        },
        candidateId: candidate.id,
        candidateRevision: candidate.revision,
        observedSlot: slot,
      ),
    );
  }
}

Future<FakeScanItemReviewActions> _pump(
  WidgetTester tester, {
  List<ScanItemReviewKind>? kinds,
  _Loader? loader,
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanItemReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Column(
          children: [
            const SizedBox(height: 184),
            Expanded(
              child: ScanItemReviewBoard(
                // 한 시험에서 두 번 띄울 때 앞 보드 상태(적용한 후보)를 잇지 않는다.
                key: UniqueKey(),
                kinds: kinds ?? [_kindOf(_qpv1Candidate())],
                currentInventory: scanItemFixtureInventory(),
                catalog: scanItemFixtureCatalog(),
                repositoryRevision: scanItemFixtureRevision,
                actions: actions,
                onLoadQuantityCrop: loader?.call,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return actions;
}

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      Text(:final data) => data ?? '',
      TonalButton(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

bool _enabled(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      TonalButton(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

String _cellId(ScannerCandidate candidate, String key) =>
    scanItemFixtureCellId(candidate, key);

Future<void> _openBulk(WidgetTester tester) async {
  await tester.tap(_key('scan-item-bulk-approve'));
  await tester.pumpAndSettle();
}

ScannerCandidate get _techCandidate => scanItemFixtureTechCandidate();

void main() {
  group('범위 계산(순수)', () {
    test('R-94: 숫자 후보(확인 필요)도 일괄에 든다 · 빠지는 것은 K · 읽지 못함뿐', () {
      final plan = _plan(_cellsOf(_kindOf(_qpv1Candidate())));
      // CM 12-03 23:00: 수량이 읽힌 '확인 필요' 줄(`numeric_candidate`)을 포함한다. 빼는 것은 품목 미확인 칸과 K 수량뿐이고,
      // 읽지 못한 줄은 승인할 값이 없다.
      final numeric = [
        for (final cell in _cellsOf(_kindOf(_qpv1Candidate())))
          if (cell.hasQuantityKind && cell.quantityKind == 'numeric_candidate')
            cell,
      ];
      expect(numeric, hasLength(5));
      expect(plan.count, 5);
      expect(_keys(plan.cells).toSet(), _keys(numeric).toSet());
      expect(plan.pending, hasLength(5));
      expect(plan.actionable, isTrue);
      expect(plan.confirmable, isTrue);
      expect(plan.excluded, {
        ScanItemBulkExclusion.thousandsChoice: 1,
        ScanItemBulkExclusion.unread: 1,
      });
      expect(plan.kept, 0);
      expect(plan.note, '빠지는 줄: K 선택 1줄 · 수량 미판독 1줄');
      expect(scanItemBulkButtonText(plan), '읽힌 5줄 모두 승인');
      // '안 보인 품목' 줄은 칸이 아니라 범위에 들지 않는다.
      expect(plan.cells.any((cell) => cell.resourceKey == _unseenKey), isFalse);
      // 신뢰도와 상관없이 숫자 후보는 일괄 대상이다(기본값 — 신뢰도 낮은 줄도 넣는다).
      for (final cell in numeric) {
        expect(scanItemBulkExclusion(cell, includeLowConfidence: true), isNull);
      }
    });

    test('R-94: 승인할 줄이 없으면 단추 글자에 수를 붙이지 않는다', () {
      final plan = _plan(const []);
      expect(plan.confirmable, isFalse);
      expect(scanItemBulkButtonText(plan), scanItemBulkButtonLabel);
    });

    test('미정 상수 양쪽: 빼기로 바꾸면 수량이 확실한 줄 중 신뢰도 낮은 줄만 빠진다', () {
      final cells = _cellsOf(scanItemFixtureKinds().first);
      final include = _plan(cells, includeLowConfidence: true);
      final exclude = _plan(cells, includeLowConfidence: false);
      expect(_keys(include.changed), contains(_millennium));
      expect(exclude.count, include.count - 1);
      expect(_keys(exclude.cells), isNot(contains(_millennium)));
      expect(exclude.excluded[ScanItemBulkExclusion.lowConfidence], 1);
      final millennium = cells.firstWhere(
        (cell) => cell.resourceKey == _millennium,
      );
      expect(millennium.hasQuantityKind, isFalse);
      expect(scanItemLowConfidence(millennium), isTrue);
      expect(
        scanItemBulkExclusion(millennium, includeLowConfidence: false),
        ScanItemBulkExclusion.lowConfidence,
      );
      expect(
        scanItemBulkExclusion(millennium, includeLowConfidence: true),
        isNull,
      );
    });

    test('미정 상수 기본값은 CF 권고 "넣는다"(R-41-ASK 결정이 오면 이 시험과 상수 한 줄만 바꾼다)', () {
      expect(scanItemBulkIncludesLowConfidence, isTrue);
      final millennium = _cellsOf(
        scanItemFixtureKinds().first,
      ).firstWhere((cell) => cell.resourceKey == _millennium);
      expect(scanItemBulkExclusion(millennium), isNull);
    });

    test('빠지는 경우: 미식별 · 수량 null(`quantity_kind` 없음) · 끝나지 않은 종류 · 건너뛴 줄', () {
      final kinds = scanItemFixtureKinds();
      final bd = kinds.last;
      final bdCells = _cellsOf(bd, slots: [scanItemFixtureUnresolvedSlot()]);
      final unidentified = bdCells.firstWhere(
        (cell) => cell.state == ScanItemCellState.unidentified,
      );
      expect(
        scanItemBulkExclusion(unidentified),
        ScanItemBulkExclusion.unidentified,
      );
      final redWinter = bdCells.firstWhere(
        (cell) => cell.resourceKey == scanItemFixtureBdKey('RedWinter', 4),
      );
      expect(scanItemBulkExclusion(redWinter), ScanItemBulkExclusion.unread);
      // `quantity_kind`가 없는 읽힌 줄(그대로 · 바뀜)은 든다.
      final trinityBd = bdCells.firstWhere(
        (cell) => cell.resourceKey == scanItemFixtureBdKey('Trinity', 4),
      );
      expect(scanItemBulkExclusion(trinityBd), isNull);
      // 끝나지 않은 종류(끝난 기록 없음)는 적용할 수 없어 뺀다.
      final unfinished = ScanItemReviewKind(
        queue: bd.queue,
        candidates: bd.candidates,
      );
      final unfinishedCells = _cellsOf(unfinished);
      expect(
        scanItemBulkExclusion(
          unfinishedCells.firstWhere(
            (cell) => cell.resourceKey == scanItemFixtureBdKey('Trinity', 4),
          ),
        ),
        ScanItemBulkExclusion.unfinished,
      );
      expect(_plan(unfinishedCells).count, 0);
      // 사용자가 건너뛴 줄은 덮지 않고 따로 센다.
      final techCells = _cellsOf(kinds.first);
      final whole = _plan(techCells);
      final plan = _plan(techCells, skipped: {_gehenna});
      expect(_keys(plan.cells), isNot(contains(_gehenna)));
      expect(plan.count, whole.count - 1);
      expect(plan.kept, 1);
      expect(plan.note, endsWith('건너뛴 1줄은 그대로 둡니다'));
    });

    test('달라진 줄 순서: 위 묶음은 종류 순서 → 칸 순서, 저장값을 모르면 다름, 값이 없으면 다르지 않음', () {
      final kinds = scanItemFixtureKinds();
      final tech = _cellsOf(kinds.first);
      final bd = _cellsOf(kinds.last);
      // 입력 순서를 종류 안에서 뒤집어도 칸 순서로 놓는다.
      final plan = _plan([...tech.reversed, ...bd.reversed]);
      expect(_keys(plan.changed), [
        _millennium, // 96 → 112(신뢰도 낮음, 기본은 든다)
        _trinity,
        _hyakkiyako,
        scanItemFixtureBdKey('Abydos', 4),
        scanItemFixtureBdKey('Hyakkiyako', 4),
        scanItemFixtureBdKey('Abydos', 3),
      ]);
      expect(plan.unchanged, hasLength(45));
      expect(plan.unchanged.first.resourceKey, _gehenna);
      // 고정 형식 칸 대부분은 이미 기본 승인이다 — 새로 승인하는 줄은 신뢰도 낮은 밀레니엄 하나.
      expect(_keys(plan.pending), [_millennium]);
      // 저장값을 모르는 줄은 달라진 줄이다(0으로 채우지 않는다).
      final unknown = _plan(
        _cellsOf(
          kinds.first,
          stored: {...scanItemStoredQuantities(scanItemFixtureInventory())}
            ..remove(_gehenna),
        ),
      );
      expect(_keys(unknown.changed), contains(_gehenna));
      final gehenna = unknown.changed.firstWhere(
        (cell) => cell.resourceKey == _gehenna,
      );
      expect(gehenna.previous, isNull);
      expect(scanItemDiffersFromStored(gehenna, 140), isTrue);
      expect(scanItemDiffersFromStored(gehenna, null), isFalse);
    });
  });

  group('보드', () {
    final candidate = _qpv1Candidate();

    testWidgets('R-94: 숫자 후보뿐인 보드도 단추가 수를 보이고 확인 단계에서 다섯 줄을 승인한다', (
      tester,
    ) async {
      final loader = _Loader();
      await _pump(tester, loader: loader);
      // 숫자 후보 줄은 모두 확인 필요라 기본 승인이 0이다. 단추는 누르기 전에 승인할 줄 수를 보인다.
      expect(_text(tester, 'scan-item-apply-title'), '승인한 0칸 인벤토리에 적용');
      expect(_text(tester, 'scan-item-bulk-approve'), '읽힌 5줄 모두 승인');
      expect(_enabled(tester, 'scan-item-bulk-approve'), isTrue);
      expect(loader.calls, [('cand-f9', 1, 0)]); // 검사기가 고른 칸만
      // '안 보인 품목 0으로' 확인 상자는 꺼진 채다(일괄이 바꾸지 않는다).
      final absenceId = '${scanCandidateKey(candidate)}#u:$_unseenKey';
      expect(
        tester
            .widget<Checkbox>(_key('scan-item-absence-check-$absenceId'))
            .value,
        isFalse,
      );
      await _openBulk(tester);
      expect(
        _text(tester, 'scan-item-bulk-note'),
        '빠지는 줄: K 선택 1줄 · 수량 미판독 1줄',
      );
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 5칸 인벤토리에 적용');
      expect(
        tester
            .widget<Checkbox>(_key('scan-item-absence-check-$absenceId'))
            .value,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('단추 → 확인 단계: 제목 · 빠지는 줄 · 확인 전에는 승인하지 않음(수량이 확실한 고정 형식 보드)', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, kinds: scanItemFixtureKinds());
      expect(_text(tester, 'scan-item-apply-title'), '승인한 50칸 인벤토리에 적용');
      expect(_enabled(tester, 'scan-item-bulk-approve'), isTrue);
      await _openBulk(tester);
      expect(_key('scan-item-bulk-panel'), findsOneWidget);
      expect(_text(tester, 'scan-item-bulk-title'), '51줄을 승인합니다 — 달라진 6줄');
      expect(_text(tester, 'scan-item-bulk-note'), '빠지는 줄: 수량 미판독 1줄');
      expect(
        _key('scan-item-bulk-row-${_cellId(_techCandidate, _millennium)}'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('^일괄 승인 확인 · 51줄을 승인합니다')),
        findsOneWidget,
      );
      // 확인 전에는 아무것도 승인하지 않았고, 확인 중에는 주 버튼이 꺼진다.
      expect(_text(tester, 'scan-item-apply-title'), '승인한 50칸 인벤토리에 적용');
      expect(_enabled(tester, 'scan-item-bulk-approve'), isFalse);
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      expect(_key('scan-item-bulk-panel'), findsNothing);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 51칸 인벤토리에 적용');
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('취소 · Esc는 승인하지 않고, 확인 단추는 초점을 받아 Enter · Space로 확인한다', (
      tester,
    ) async {
      await _pump(tester, kinds: scanItemFixtureKinds());
      await tester.tap(_key('scan-item-bulk-approve'));
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'scan-item-bulk-confirm',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('scan-item-bulk-panel'), findsNothing);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 50칸 인벤토리에 적용');

      await _openBulk(tester);
      await tester.tap(_key('scan-item-bulk-cancel'));
      await tester.pumpAndSettle();
      expect(_key('scan-item-bulk-panel'), findsNothing);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 50칸 인벤토리에 적용');

      await _openBulk(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_key('scan-item-bulk-panel'), findsNothing);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 51칸 인벤토리에 적용');
    });

    testWidgets('Space로 확인한다', (tester) async {
      await _pump(tester, kinds: scanItemFixtureKinds());
      await _openBulk(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(_key('scan-item-bulk-panel'), findsNothing);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 51칸 인벤토리에 적용');
    });

    testWidgets('일괄 뒤 payload는 줄마다 승인한 payload와 같다', (tester) async {
      final bulkActions = await _pump(tester, kinds: scanItemFixtureKinds());
      await _openBulk(tester);
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      final bulk = {...bulkActions.subsetPayloads};

      final singleActions = await _pump(tester, kinds: scanItemFixtureKinds());
      await tester.tap(
        _key('scan-item-cell-${_cellId(_techCandidate, _millennium)}'),
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-item-approve'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 51칸 인벤토리에 적용');
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      final single = {...singleActions.subsetPayloads};

      expect(bulk, isNotEmpty);
      expect(bulk, equals(single));
    });

    testWidgets('건너뛴 줄은 일괄 승인이 덮지 않는다', (tester) async {
      await _pump(tester, kinds: scanItemFixtureKinds());
      await tester.tap(
        _key('scan-item-cell-${_cellId(_techCandidate, _gehenna)}'),
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-item-skip'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 49칸 인벤토리에 적용');
      await _openBulk(tester);
      expect(_text(tester, 'scan-item-bulk-title'), '50줄을 승인합니다 — 달라진 6줄');
      expect(
        _text(tester, 'scan-item-bulk-note'),
        '빠지는 줄: 수량 미판독 1줄 · 건너뛴 1줄은 그대로 둡니다',
      );
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 50칸 인벤토리에 적용');
    });

    testWidgets('고정 형식 보드: 신뢰도 낮은 밀레니엄만 새로 승인하고 읽지 못한 칸은 그대로', (tester) async {
      await _pump(tester, kinds: scanItemFixtureKinds());
      expect(_text(tester, 'scan-item-apply-title'), '승인한 50칸 인벤토리에 적용');
      await _openBulk(tester);
      expect(_text(tester, 'scan-item-bulk-title'), '51줄을 승인합니다 — 달라진 6줄');
      expect(_text(tester, 'scan-item-bulk-note'), '빠지는 줄: 수량 미판독 1줄');
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 51칸 인벤토리에 적용');
      expect(
        tester.widget<Text>(_key('scan-item-apply-subtitle')).data,
        '수량 미판독 1칸은 빼고 적용합니다', // ㉓ 10
      );
    });

    testWidgets('1280×720: 단추 · 확인 단계 넘침 0', (tester) async {
      await _pump(
        tester,
        kinds: scanItemFixtureKinds(),
        size: const Size(1280, 720),
        loader: _Loader(),
      );
      expect(tester.takeException(), isNull);
      await _openBulk(tester);
      expect(_key('scan-item-bulk-panel'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
