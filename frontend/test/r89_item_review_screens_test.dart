// R-89 화면 ② ③ ④-A(계약 debug/mmc_g21_20261202/r89-contract.md · CF 10:34 답 · CM 12:40 · 13:50).
// - ② '분석 중' 보드: 띠 '분석 중 n / m칸' · 받은 칸 결과의 읽기 전용 줄(품목 · 수량 · '품목 확인 필요' · 'K 수량') · 꺼진 주 버튼.
// - ③ 미식별 칸은 종류마다 맨 앞 '품목 확인 필요 n칸' 묶음(까닭 한 줄)이다.
// - ④-A K 칸: `자동 판독` 설명이 까닭 한 줄이고, K 칸이 있을 때만 분류 버튼 'K 수량'이 붙는다.
// 후보 · 칸 결과 · 수량은 합성 값이다(실제 스캔 결과가 아니다).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      Text(:final data) => data ?? '',
      BaChip(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

Future<void> _host(WidgetTester tester, Widget child, {Size? size}) async {
  tester.view.physicalSize = size ?? const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

ScannerInventorySlotRead _read(
  int index, {
  String? itemId,
  List<({String itemId, double score})> candidates = const [],
  String text = 'x34',
  String kind = 'numeric_candidate',
}) => ScannerInventorySlotRead.fromWire({
  'index': index,
  'revision': 1,
  'state': itemId == null ? 'review' : 'identified',
  'item_id': itemId,
  'candidates': [
    for (final item in candidates)
      {'item_id': item.itemId, 'score': item.score},
  ],
  'quantity': {
    'quantity_kind': kind,
    'recognized_text': text,
    'quantity': kind == 'abbreviated' ? null : text.substring(1),
    'thousands_quantity': kind == 'abbreviated' ? '12000' : null,
  },
});

/// K 줄 하나 · 보통 줄 하나인 기술 노트 후보.
ScannerCandidate _kCandidate() {
  final millennium = scanItemFixtureTechKey('Millennium', 4);
  final gehenna = scanItemFixtureTechKey('Gehenna', 4);
  final entries = [
    {
      'key': millennium,
      'quantity': '112',
      'item_id': millennium,
      'name': null,
      'observed_slot': 0,
      'profile_id': 'tech_notes',
      'inventory_scan_profile': 'tech_notes',
    },
    {
      'key': gehenna,
      'quantity': null,
      'item_id': gehenna,
      'name': null,
      'observed_slot': 1,
      'profile_id': 'tech_notes',
      'inventory_scan_profile': 'tech_notes',
      'quantity_kind': 'abbreviated',
      'recognized_text': 'x27K',
      'thousands_quantity': '27000',
    },
  ];
  return ScannerCandidate(
    id: 'cand-r89-k',
    sessionId: scanItemFixtureTechSession.id,
    generation: scanItemFixtureTechSession.generation,
    revision: 1,
    kind: ScannerKind.inventory,
    payload: {'version': 1, 'catalog_revision': 'r89-test', 'entries': entries},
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

void main() {
  group('② 분석 중', () {
    final finished = ScannerInventoryInputFinished.fromWire({
      'inventory_scan_profile': 'tech_notes',
      'pages': 2,
      'slots': 83,
      'read_slots': 0,
    });
    final millennium = scanItemFixtureTechKey('Millennium', 4);
    final trinity = scanItemFixtureTechKey('Trinity', 4);
    final reads = [
      _read(0, itemId: millennium),
      _read(1, candidates: [(itemId: trinity, score: 0.71)]),
      _read(2, itemId: millennium, text: 'x12K', kind: 'abbreviated'),
    ];

    test('띠 글자 · 줄 글자', () {
      expect(scanItemAnalyzingBandText(3, 83), '분석 중 3 / 83칸');
      expect(scanItemAnalyzingBandText(90, 83), '분석 중 83 / 83칸');
      final catalog = {
        for (final entry in scanItemFixtureCatalog()) entry.resourceKey: entry,
      };
      final rows = [
        for (final read in reads) scanItemAnalyzingRow(read, catalog),
      ];
      expect(rows[0].name, '밀레니엄');
      expect((rows[0].quantity, rows[0].identified), ('x34', true));
      expect(rows[1].name, '품목 확인 필요 · 후보 트리니티');
      expect(rows[1].identified, isFalse);
      expect((rows[2].quantity, rows[2].abbreviated), ('x12K', true));
      final bare = scanItemAnalyzingRow(_read(5), catalog);
      expect(bare.name, '품목 확인 필요');
      expect(
        scanItemAnalyzingRow(_read(6, itemId: 'Unknown_Item'), catalog).name,
        'Unknown_Item',
      );
    });

    testWidgets('띠 · 읽기 전용 줄 · 꺼진 주 버튼', (tester) async {
      await _host(
        tester,
        ScanItemAnalyzingBoard(
          kindLabel: '기술 노트',
          inputFinished: finished,
          reads: reads,
          catalog: scanItemFixtureCatalog(),
        ),
      );
      expect(_text(tester, 'scan-item-analyzing-band'), '분석 중 3 / 83칸');
      expect(find.text('기술 노트 · 분석 중'), findsOneWidget);
      for (final index in [0, 1, 2]) {
        expect(_key('scan-item-analyzing-row-$index'), findsOneWidget);
      }
      final review = _key('scan-item-analyzing-row-1');
      expect(
        find.descendant(of: review, matching: find.text('품목 확인 필요')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('scan-item-analyzing-row-2'),
          matching: find.text('K 수량'),
        ),
        findsOneWidget,
      );
      // 줄은 누를 수 없다(승인 · 적용 · 칸 고르기 없음).
      for (final index in [0, 1, 2]) {
        expect(
          find.descendant(
            of: _key('scan-item-analyzing-row-$index'),
            matching: find.byType(GestureDetector),
          ),
          findsNothing,
        );
      }
      expect(
        _text(tester, 'scan-item-approve-title'),
        scanItemAnalyzingApproveTitle,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('칸 결과가 아직 없으면 기다림 한 줄', (tester) async {
      await _host(
        tester,
        ScanItemAnalyzingBoard(
          kindLabel: '오파츠',
          inputFinished: finished,
          reads: const [],
          catalog: const [],
        ),
      );
      expect(_text(tester, 'scan-item-analyzing-band'), '분석 중 0 / 83칸');
      expect(_key('scan-item-analyzing-empty'), findsOneWidget);
    });

    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('${size.width.toInt()}×${size.height.toInt()} 넘침 0', (
        tester,
      ) async {
        await _host(
          tester,
          ScanItemAnalyzingBoard(
            kindLabel: '기술 노트',
            inputFinished: finished,
            reads: [for (var i = 0; i < 40; i += 1) ...reads],
            catalog: scanItemFixtureCatalog(),
          ),
          size: size,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('③ 품목 확인 필요 묶음', () {
    testWidgets('미식별 칸은 종류 맨 앞 묶음 · 까닭 한 줄', (tester) async {
      final bd = scanItemFixtureBdCandidate();
      final slot = scanItemFixtureUnresolvedSlot();
      await _host(
        tester,
        ScanItemReviewBoardHarness(
          actions: FakeScanItemReviewActions(),
          unresolved: {
            scanCandidateKey(bd): [slot],
          },
        ),
      );
      await tester.tap(_key('scan-item-kind-tactical_bd'));
      await tester.pumpAndSettle();
      final group = _key('scan-item-group-tactical_bd-unidentified');
      expect(group, findsOneWidget);
      expect(
        find.descendant(of: group, matching: find.text('전술 교육 BD · 품목 미식별 1칸')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: group,
          matching: find.text(scanItemUnidentifiedGroupNote),
        ),
        findsOneWidget,
      );
      // 묶음은 티어 묶음보다 위다.
      final tiers = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'scan-item-group-tactical_bd-',
            ) &&
            !(widget.key! as ValueKey<String>).value.endsWith('unidentified'),
      );
      expect(tiers, findsWidgets);
      expect(
        tester.getTopLeft(group).dy,
        lessThan(tester.getTopLeft(tiers.first).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('미식별 칸이 없으면 묶음도 없다', (tester) async {
      await _host(
        tester,
        ScanItemReviewBoardHarness(actions: FakeScanItemReviewActions()),
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.endsWith('-unidentified'),
        ),
        findsNothing,
      );
    });
  });

  group('④-A K 수량', () {
    testWidgets('K 칸이 없으면 분류 버튼은 넷 그대로', (tester) async {
      await _host(
        tester,
        ScanItemReviewBoardHarness(actions: FakeScanItemReviewActions()),
      );
      for (final filter in scanItemBaseFilters) {
        expect(_key('scan-item-filter-${filter.name}'), findsOneWidget);
      }
      expect(_key('scan-item-filter-thousands'), findsNothing);
    });

    testWidgets('K 칸이 있으면 K 수량 n칸 분류 · 까닭 한 줄', (tester) async {
      final candidate = _kCandidate();
      await _host(
        tester,
        ScanItemReviewBoardHarness(
          actions: FakeScanItemReviewActions(),
          kinds: [
            scanItemFixtureKind(
              InventoryScanProfile.techNotes,
              scanItemFixtureTechSession,
              [candidate],
            ),
          ],
        ),
      );
      expect(_key('scan-item-filter-thousands'), findsOneWidget);
      expect(_text(tester, 'scan-item-count-thousands'), '1');
      expect(_text(tester, 'scan-item-count-all'), '2');
      await tester.tap(_key('scan-item-filter-thousands'));
      await tester.pumpAndSettle();
      final gehenna = scanItemFixtureTechKey('Gehenna', 4);
      final millennium = scanItemFixtureTechKey('Millennium', 4);
      expect(
        _key('scan-item-cell-${scanItemFixtureCellId(candidate, gehenna)}'),
        findsOneWidget,
      );
      expect(
        _key('scan-item-cell-${scanItemFixtureCellId(candidate, millennium)}'),
        findsNothing,
      );
      await tester.tap(
        _key('scan-item-cell-${scanItemFixtureCellId(candidate, gehenna)}'),
      );
      await tester.pumpAndSettle();
      expect(
        _text(tester, 'scan-item-inspector-reading-note'),
        scanItemThousandsReason,
      );
      expect(_key('scan-item-thousands-use'), findsOneWidget);
      expect(_key('scan-item-thousands-manual'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
