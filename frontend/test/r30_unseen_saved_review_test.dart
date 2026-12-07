// R-30 '이번 스캔에서 안 보인 품목'(XB ⑤ `inventory-quantity-review-v1` `unseen_saved` · `user_confirmed_absence`) ·
// B-3① 신뢰도 문구.
// - 엄격 해석기: 짝 어긋남 4 · 모르는 값 1은 후보 전체 거절, 공유 fixture `unseen_saved_confirm` 수용.
// - 화면: 그리드 아래 따로 둔 묶음, 확인 상자 기본 해제, 켠 줄만 `quantity:"0"` + `user_confirmed_absence`로 전송,
//   기본 승인('모두 승인') · 분류 숫자에 들지 않음, 21줄이면 접힌 "n개 품목" 한 줄, 카탈로그에 없는 key는 줄 없음,
//   거절 후보는 칸 없이 종류 칩 `확인 필요`.
// - 신고 후보 이름 · 검사기 수량 근거 신뢰도 0.0(`사람 확인 필요`) · 판독기 대체 note(한국어 한 줄) · Mock 미리보기.
// 후보 · 근거 · 수량은 합성 값이다(실제 스캔 결과가 아니다).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_panel.dart'
    show scanReportCandidateLabel;
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

final _millennium = scanItemFixtureTechKey('Millennium', 4); // 이전 96
final _gehenna = scanItemFixtureTechKey('Gehenna', 4); // 이전 140
final _valkyrie = scanItemFixtureTechKey('Valkyrie', 3); // 카탈로그에 있음

/// 관측 줄(수량 근거 안전 — 기본 승인).
Map<String, dynamic> _observed(String key, int slot, String quantity) => {
  'key': key,
  'quantity': quantity,
  'item_id': key,
  'name': null,
  'observed_slot': slot,
  'profile_id': 'tech_notes',
  'inventory_scan_profile': 'tech_notes',
};

/// 미관측 저장 품목 줄(producer 꼴).
Map<String, dynamic> _unseen(String key, {String previous = '37'}) => {
  'key': key,
  'item_id': key,
  'name': null,
  'profile_id': 'tech_notes',
  'inventory_scan_profile': 'tech_notes',
  'observed_slot': null,
  'quantity_kind': 'unseen_saved',
  'recognized_text': '',
  'previous_quantity': previous,
  'quantity': null,
  'thousands_quantity': null,
};

ScannerCandidate _candidate(
  List<Map<String, dynamic>> entries, {
  bool coverage = true,
  String id = 'cand-r30',
}) => ScannerCandidate(
  id: id,
  sessionId: scanItemFixtureTechSession.id,
  generation: scanItemFixtureTechSession.generation,
  revision: 1,
  kind: ScannerKind.inventory,
  payload: {'version': 1, 'catalog_revision': 'r30-test', 'entries': entries},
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
          status: 'ok',
          source: 'inventory_count',
          confidence: 0.99,
        ),
      ],
    if (coverage)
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

ScanItemReviewKind _kindOf(ScannerCandidate candidate) => scanItemFixtureKind(
  InventoryScanProfile.techNotes,
  scanItemFixtureTechSession,
  [candidate],
);

Map<String, InventoryCatalogEntry> _catalogByKey() => {
  for (final entry in scanItemFixtureCatalog()) entry.resourceKey: entry,
};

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

String _text(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      Text(:final data) => data ?? '',
      BaChip(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

String _absenceId(ScannerCandidate candidate, String key) =>
    '${scanCandidateKey(candidate)}#u:$key';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('엄격 해석기', () {
    final base = [_observed(_millennium, 0, '112'), _unseen(_valkyrie)];

    test('계약 꼴의 미관측 줄 · 승인한 판은 받는다', () {
      expect(scannerInventoryQuantityReviewValid({'entries': base}), isTrue);
      expect(
        scannerInventoryQuantityReviewValid({
          'entries': [
            base.first,
            {
              ..._unseen(_valkyrie),
              'quantity': '0',
              'quantity_provenance': 'user_confirmed_absence',
            },
          ],
        }),
        isTrue,
      );
      expect(_candidate(base).quantityReviewValid, isTrue);
    });

    final mismatches = <String, List<Map<String, dynamic>>>{
      '미관측 줄에 관측 칸(observed_slot 3)': [
        base.first,
        {..._unseen(_valkyrie), 'observed_slot': 3},
      ],
      '미관측 줄에 판독 글자(x0)': [
        base.first,
        {..._unseen(_valkyrie), 'recognized_text': 'x0'},
      ],
      '미관측 줄에 승인 출처 없는 수량("5")': [
        base.first,
        {..._unseen(_valkyrie), 'quantity': '5'},
      ],
      '관측 줄(numeric_candidate)에 previous_quantity': [
        {
          ..._observed(_millennium, 0, '112'),
          'quantity_kind': 'numeric_candidate',
          'recognized_text': 'x112',
          'thousands_quantity': null,
          'previous_quantity': '37',
        },
      ],
    };
    for (final MapEntry(key: name, value: entries) in mismatches.entries) {
      test('짝 어긋남 거절: $name', () {
        expect(
          scannerInventoryQuantityReviewValid({'entries': entries}),
          isFalse,
        );
        final candidate = _candidate(entries);
        expect(candidate.quantityReviewValid, isFalse);
        // 후보 전체를 그리지 않는다(관측 칸 포함).
        expect(
          scanItemCellsFor(
            kind: _kindOf(candidate),
            candidate: candidate,
            base: candidate,
            stored: scanItemStoredQuantities(scanItemFixtureInventory()),
            catalogByKey: _catalogByKey(),
          ),
          isEmpty,
        );
        expect(
          scanItemAbsencesFor(
            kind: _kindOf(candidate),
            candidate: candidate,
            base: candidate,
            catalogByKey: _catalogByKey(),
          ),
          isEmpty,
        );
      });
    }

    test('모르는 값 거절: quantity_kind `future_kind`', () {
      final entries = [
        {
          ..._observed(_millennium, 0, '112'),
          'quantity_kind': 'future_kind',
          'recognized_text': 'x112',
          'thousands_quantity': null,
        },
      ];
      expect(
        scannerInventoryQuantityReviewValid({'entries': entries}),
        isFalse,
      );
    });

    test(
      '공유 fixture `unseen_saved_confirm`: producer 수용 · 켠 줄의 승인 판이 fixture와 같다',
      () {
        final fixture = _json(
          '../contracts/fixtures/inventory_quantity_review_v1.json',
        );
        final row = (fixture['cases'] as List).cast<Map>().singleWhere(
          (item) => item['id'] == 'unseen_saved_confirm',
        );
        final producer = Map<String, dynamic>.from(row['producer'] as Map);
        final approved = Map<String, dynamic>.from(row['approved'] as Map);
        final entry = {
          'key': _valkyrie,
          'item_id': _valkyrie,
          'observed_slot': null,
          ...producer,
        };
        final candidate = _candidate([_observed(_millennium, 0, '112'), entry]);
        expect(candidate.quantityReviewValid, isTrue);
        final absences = scanItemAbsencesFor(
          kind: _kindOf(candidate),
          candidate: candidate,
          base: candidate,
          catalogByKey: _catalogByKey(),
        );
        expect(absences.single.question, '저장 37 → 0으로 바꿀까요?');
        final payload = scanItemSubsetPayload(
          payload: candidate.payload,
          approved: const [],
          quantities: const {},
          absences: absences,
        )!;
        final sent = Map<String, dynamic>.from(
          (payload['entries'] as List).single as Map,
        );
        expect({for (final key in approved.keys) key: sent[key]}, approved);
        expect(scannerInventoryQuantityReviewValid(payload), isTrue);
      },
    );
  });

  group('화면', () {
    testWidgets('그리드 아래 묶음 · 기본 해제 · 분류 숫자와 기본 승인에 들지 않는다', (tester) async {
      final candidate = _candidate([
        _observed(_millennium, 0, '112'),
        _observed(_gehenna, 1, '140'),
        _unseen(_valkyrie),
      ]);
      final actions = await _pump(tester, candidate);
      final id = _absenceId(candidate, _valkyrie);
      expect(_key('scan-item-absence-group-tech_notes'), findsOneWidget);
      expect(find.text('기술 노트 · 이번 스캔에서 안 보인 품목 1개'), findsOneWidget);
      expect(
        _text(tester, 'scan-item-absence-question-$id'),
        '저장 37 → 0으로 바꿀까요?',
      );
      expect(
        _text(tester, 'scan-item-absence-evidence-$id'),
        '목록 끝 · 정렬 순서 확인 · 미식별 0칸',
      );
      expect(
        tester.widget<Checkbox>(_key('scan-item-absence-check-$id')).value,
        isFalse,
      );
      // 그리드 칸이 아니다: 분류 숫자는 관측 2칸뿐이고 칸 타일도 없다.
      expect(_text(tester, 'scan-item-count-all'), '2');
      expect(
        _key('scan-item-cell-${scanCandidateKey(candidate)}#k:$_valkyrie'),
        findsNothing,
      );
      // 숫자 후보 확인 · K 선택 · 직접 입력은 이 줄에 없다.
      expect(
        find.descendant(
          of: _key('scan-item-absence-$id'),
          matching: find.byType(TextField),
        ),
        findsNothing,
      );
      expect(_key('scan-item-thousands-use'), findsNothing);
      // 기본 승인(모두 승인)에 들지 않는다: 관측 2칸만 적용하고 미관측 줄은 payload에 없다.
      expect(_text(tester, 'scan-item-apply-title'), '승인한 2칸 인벤토리에 적용');
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      final sent = actions.subsetPayloads[scanCandidateKey(candidate)]!;
      final keys = [for (final entry in sent['entries'] as List) entry['key']];
      expect(keys, [_millennium, _gehenna]);
    });

    testWidgets('상자를 켠 줄만 quantity "0" + user_confirmed_absence로 보낸다', (
      tester,
    ) async {
      final other = scanItemFixtureTechKey('Abydos', 3);
      final candidate = _candidate([
        _observed(_millennium, 0, '112'),
        _unseen(_valkyrie),
        _unseen(other, previous: '12'),
      ]);
      final actions = await _pump(tester, candidate);
      final on = _absenceId(candidate, _valkyrie);
      await tester.tap(_key('scan-item-absence-check-$on'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Checkbox>(_key('scan-item-absence-check-$on')).value,
        isTrue,
      );
      expect(_text(tester, 'scan-item-apply-title'), '승인한 2칸 인벤토리에 적용');
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      final entries = [
        for (final entry
            in actions.subsetPayloads[scanCandidateKey(candidate)]!['entries']
                as List)
          Map<String, dynamic>.from(entry as Map),
      ];
      expect(entries.map((entry) => entry['key']), [_millennium, _valkyrie]);
      final absence = entries.last;
      expect(absence['quantity'], '0');
      expect(absence['quantity_provenance'], 'user_confirmed_absence');
      expect(absence['previous_quantity'], '37');
      expect(absence['quantity_kind'], 'unseen_saved');
      expect(absence['observed_slot'], isNull);
      // 관측 줄의 기존 승인 경로(quantity_kind 없음 → 출처 없음)는 그대로다.
      expect(entries.first.containsKey('quantity_provenance'), isFalse);
    });

    testWidgets('미관측 줄만 켜도 적용할 수 있다(관측 칸을 건너뛴 뒤)', (tester) async {
      final candidate = _candidate([
        _observed(_millennium, 0, '112'),
        _unseen(_valkyrie),
      ]);
      final actions = await _pump(tester, candidate);
      await tester.tap(_key('scan-item-skip'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 0칸 인벤토리에 적용');
      final id = _absenceId(candidate, _valkyrie);
      await tester.tap(_key('scan-item-absence-check-$id'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-title'), '승인한 1칸 인벤토리에 적용');
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      final entries =
          actions.subsetPayloads[scanCandidateKey(candidate)]!['entries']
              as List;
      expect(entries.single['key'], _valkyrie);
      expect(entries.single['quantity'], '0');
    });

    testWidgets('20줄을 넘으면 접힌 "n개 품목" 한 줄로 시작하고 펼칠 수 있다', (tester) async {
      final keys = [
        for (var tier = 4; tier >= 1; tier -= 1)
          for (final school in const [
            'Abydos',
            'Gehenna',
            'Hyakkiyako',
            'Millennium',
            'RedWinter',
            'Trinity',
            'Valkyrie',
          ])
            scanItemFixtureTechKey(school, tier),
      ].where((key) => key != _millennium).take(21).toList();
      final candidate = _candidate([
        _observed(_millennium, 0, '112'),
        for (final key in keys) _unseen(key),
      ]);
      await _pump(tester, candidate);
      expect(find.text('21개 품목 · 펼치기'), findsOneWidget);
      expect(
        _key('scan-item-absence-${_absenceId(candidate, keys.first)}'),
        findsNothing,
      );
      await tester.tap(_key('scan-item-absence-expand-tech_notes'));
      await tester.pumpAndSettle();
      expect(find.text('21개 품목 · 펼치기'), findsNothing);
      expect(
        _key('scan-item-absence-${_absenceId(candidate, keys.first)}'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('scan-item-absence-collapse-tech_notes'),
          matching: find.text('접기'),
        ),
        findsOneWidget,
      );
      await tester.tap(_key('scan-item-absence-collapse-tech_notes'));
      await tester.pumpAndSettle();
      expect(find.text('21개 품목 · 펼치기'), findsOneWidget);
    });

    testWidgets('카탈로그에 없는 key는 줄을 만들지 않고, 거절 후보는 칸 없이 확인 필요', (tester) async {
      final unknown = _candidate([
        _observed(_millennium, 0, '112'),
        _unseen('Item_Icon_Unknown_R30'),
      ]);
      await _pump(tester, unknown);
      expect(_key('scan-item-absence-group-tech_notes'), findsNothing);
      expect(find.textContaining('0으로 바꿀까요'), findsNothing);

      final rejected = _candidate([
        _observed(_millennium, 0, '112'),
        {..._unseen(_valkyrie), 'observed_slot': 4},
      ], id: 'cand-r30-bad');
      await _pump(tester, rejected);
      expect(_text(tester, 'scan-item-count-all'), '0');
      expect(find.text(scanItemRejectedNote), findsOneWidget);
      final chip = tester.widget<BaChip>(
        find.descendant(
          of: _key('scan-item-empty-tech_notes'),
          matching: find.byType(BaChip),
        ),
      );
      expect(chip.label, '확인 필요');
    });

    testWidgets('커버리지 미충족 코드는 한국어 한 줄로만 보인다(원문 없음)', (tester) async {
      final candidate = ScannerCandidate(
        id: 'cand-r30-cov',
        sessionId: scanItemFixtureTechSession.id,
        generation: scanItemFixtureTechSession.generation,
        revision: 1,
        kind: ScannerKind.inventory,
        payload: {
          'version': 1,
          'entries': [_observed(_millennium, 0, '112')],
        },
        evidence: const [
          ScannerFieldEvidence(
            field: 'scan_coverage',
            status: 'partial',
            source: 'inventory_navigation',
            confidence: 0,
            note:
                'profile=tech_notes;terminal=False;ordered=True;end_unverified;unregistered_items',
          ),
        ],
        reviewRequired: true,
        approved: false,
      );
      await _pump(tester, candidate);
      expect(
        _text(tester, 'scan-item-absence-withheld-tech_notes'),
        '안 보인 품목을 0으로 제안하지 않았습니다 — 목록 끝을 확인하지 못함 · 등록되지 않은 품목이 있음',
      );
      expect(find.textContaining('end_unverified'), findsNothing);
      expect(find.textContaining('unregistered_items'), findsNothing);
    });
  });

  group('B-3① 신뢰도 · 판독기 대체 문구', () {
    test('수량 판독 근거의 신뢰도 0.0만 `사람 확인 필요`', () {
      expect(
        scanItemConfidenceText(
          const ScannerFieldEvidence(
            field: 'entries[0].quantity',
            status: 'uncertain',
            source: 'quantity_review_v1',
            confidence: 0,
          ),
        ),
        '사람 확인 필요',
      );
      expect(
        scanItemConfidenceText(
          const ScannerFieldEvidence(
            field: 'entries[0].item_id',
            status: 'ok',
            source: 'inventory_detail',
            confidence: 0,
          ),
        ),
        '신뢰도 0.00',
      );
      expect(
        scanItemConfidenceText(
          const ScannerFieldEvidence(
            field: 'entries[0].quantity',
            status: 'uncertain',
            source: 'inventory_count',
            confidence: 0.58,
          ),
        ),
        '신뢰도 0.58',
      );
    });

    testWidgets('검사기 자동 판독 · 근거 줄에 신뢰도 0.00과 원문 코드가 없다', (tester) async {
      final candidate = ScannerCandidate(
        id: 'cand-b3',
        sessionId: scanItemFixtureTechSession.id,
        generation: scanItemFixtureTechSession.generation,
        revision: 1,
        kind: ScannerKind.inventory,
        payload: {
          'version': 1,
          'entries': [
            {
              ..._observed(_millennium, 0, '112'),
              'quantity_kind': 'numeric_candidate',
              'recognized_text': 'x112',
              'thousands_quantity': null,
            },
          ],
        },
        evidence: const [
          ScannerFieldEvidence(
            field: 'entries[0].quantity',
            status: 'uncertain',
            source: 'inventory_detail_pitch',
            confidence: 0,
            note: 'quantity_reader_unavailable',
          ),
        ],
        reviewRequired: true,
        approved: false,
      );
      await _pump(tester, candidate);
      expect(
        _text(tester, 'scan-item-inspector-reading-note'),
        '사람 확인 필요 · 수량 판독기 결과 없이 다른 근거로 읽음',
      );
      expect(find.textContaining('신뢰도 0.00'), findsNothing);
      expect(find.textContaining('quantity_reader_unavailable'), findsNothing);
    });
  });

  group('신고 · Mock', () {
    test('신고 후보 이름은 미관측 줄을 관측 칸으로 세지 않는다', () {
      final candidate = _candidate([
        _observed(_millennium, 0, '112'),
        _unseen(_valkyrie),
      ]);
      expect(scanReportCandidateLabel(candidate), '아이템 · 1칸 · 안 보인 품목 1개');
      expect(
        scanReportCandidateLabel(
          _candidate([_observed(_millennium, 0, '112')]),
        ),
        '아이템 · 1칸',
      );
    });

    test('Mock 미리보기: 미관측 줄 1개(저장 37)가 있는 후보', () async {
      final service = MockAppService(
        scannerScenario: MockScannerScenario.inventoryUnseenSaved,
      );
      final events = <ScannerEvent>[];
      final subscription = service.scannerEvents.listen(events.add);
      final session = await service.startScannerSession(
        ScannerKind.inventory,
        'mock-window',
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final candidate = ScannerCandidate.fromWire(
        Map<String, dynamic>.from(
          events
                  .singleWhere(
                    (event) => event.eventKind == ScannerEventKind.candidate,
                  )
                  .payload['candidate']
              as Map,
        ),
      );
      expect(candidate.quantityReviewValid, isTrue);
      expect(candidate.reviewRequired, isTrue);
      final catalog = await service.listInventoryItems();
      final kind = ScanItemReviewKind(
        queue: scanItemFixtureKind(
          InventoryScanProfile.activityReports,
          session,
          [candidate],
        ).queue,
        candidates: [candidate],
      );
      final absences = scanItemAbsencesFor(
        kind: kind,
        candidate: candidate,
        base: candidate,
        catalogByKey: {
          for (final item in catalog.items) item.resourceKey: item,
        },
      );
      expect(absences.single.resourceKey, mockUnseenSavedResourceKey);
      expect(absences.single.question, '저장 37 → 0으로 바꿀까요?');
      expect(absences.single.evidenceLine, '목록 끝 · 정렬 순서 확인 · 미식별 0칸');
      // 기본 Mock 카탈로그에는 이 품목이 없다(다른 시험 기대 그대로).
      expect(
        (await MockAppService().listInventoryItems()).items.any(
          (item) => item.resourceKey == mockUnseenSavedResourceKey,
        ),
        isFalse,
      );
      await subscription.cancel();
      await service.dispose();
    });
  });
}
