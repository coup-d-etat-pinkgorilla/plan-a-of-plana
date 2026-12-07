// R-45(나) 장비 순서 제안 · 칸 그림과 제안 품목 그림 나란히 · F9 일괄 승인(사용자 결정 11-26 17:42 · CM 22:00).
// - 디코더: `scanner.review.unresolved_slots`의 `order_proposal`을 계약(contracts/scanner-protocol-v1 `unresolvedSlot`)대로
//   엄격히 읽는다 — 받음(장비 · 순서 후보 하나 · {item_id, source: catalog_order}) / 거절(키 · source · 빈 id · 장비 아님 ·
//   순서 후보 없음 · 둘 이상 · 후보와 다른 제안).
// - 화면: 제안 칸은 `순서로 채움` 표시, 칸 그림(원래 캡처)과 제안 품목 그림(기존 아이콘 경로)을 나란히. 확정 수 · 저장량 0.
// - 일괄 승인: 제안 칸을 넣고 `순서로 채운 n칸`을 따로 센다. 확인 전에는 지정하지 않고, 확인하면 기존 지정 경로
//   (assignIdentity, 이번 세션만)를 탄다. 저장(review · commit)은 하지 않는다. 새 revision에서 제안을 다시 읽어 바뀐 칸은
//   지정하지 않는다. 지정이 revision을 바꾸지 못하면 멈춘다.
// - 후보가 여럿인 칸(제안 없음)은 후보 목록(기존 identity 검토의 순서 후보 칩) 그대로다.
// 후보 · 그림 · 수량은 합성 값이다(실제 스캔 결과가 아니다).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/models/planning_resource_assets.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

const _tier6 = 'Equipment_Icon_Hairpin_Tier6';
const _tier7 = 'Equipment_Icon_Hairpin_Tier7';
const _tier8 = 'Equipment_Icon_Hairpin_Tier8';
const _tier9 = 'Equipment_Icon_Hairpin_Tier9';
const _tier10 = 'Equipment_Icon_Hairpin_Tier10';

const _session = ScannerSession(
  id: 'sess-equip',
  generation: 3,
  kind: ScannerKind.inventory,
);

/// 계약 wire 한 줄(장비 미식별 칸).
Map<String, dynamic> _wire(
  int slot, {
  List<String>? choices,
  Object? proposal,
  bool withProposal = false,
  String profile = 'equipment',
}) => {
  'slot': slot,
  'profile': profile,
  'resolution': {'width': 1280, 'height': 720},
  'crop_png_base64': scanItemFixturePng,
  'candidates': const [],
  'order_choices': ?choices,
  if (withProposal) 'order_proposal': proposal,
};

Map<String, dynamic> _proposal(String itemId) => {
  'item_id': itemId,
  'source': 'catalog_order',
};

/// 장비 칸 하나: 순서 후보가 하나면 제안을 붙인다(XB R-45 규칙).
ScannerUnresolvedSlot _slot(int slot, List<String> choices) =>
    ScannerUnresolvedSlot.fromWire(
      _wire(
        slot,
        choices: choices,
        withProposal: choices.length == 1,
        proposal: choices.length == 1 ? _proposal(choices.single) : null,
      ),
    );

InventoryCatalogEntry _equipment(String id, String name, int order, int tier) =>
    InventoryCatalogEntry(
      resourceKey: id,
      itemId: id,
      displayName: name,
      category: 'equipment',
      profileId: 'equipment',
      orderIndex: order,
      zeroFillAllowed: false,
      school: null,
      family: 'equipment:Hairpin',
      tier: tier,
    );

List<InventoryCatalogEntry> _catalog() => [
  _equipment(_tier6, '헤어핀 T6', 6, 6),
  _equipment(_tier7, '헤어핀 T7', 7, 7),
  _equipment(_tier8, '헤어핀 T8', 8, 8),
  _equipment(_tier9, '헤어핀 T9', 9, 9),
  _equipment(_tier10, '헤어핀 T10', 10, 10),
];

/// 장비 후보: 식별된 줄 하나(T6 · 3개, 슬롯 0)와 [extra] 줄.
ScannerCandidate _candidate({
  int revision = 1,
  List<Map<String, dynamic>> extra = const [],
}) {
  final entries = [
    {
      'key': _tier6,
      'quantity': '3',
      'item_id': _tier6,
      'name': null,
      'observed_slot': 0,
      'profile_id': 'equipment',
      'inventory_scan_profile': 'equipment',
    },
    ...extra,
  ];
  return ScannerCandidate(
    id: 'cand-r45',
    sessionId: _session.id,
    generation: _session.generation,
    revision: revision,
    kind: ScannerKind.inventory,
    payload: {'version': 1, 'catalog_revision': 'r45-test', 'entries': entries},
    evidence: [
      for (final entry in entries)
        if (entry['observed_slot'] case final int slot) ...[
          ScannerFieldEvidence(
            field: 'entries[$slot].item_id',
            status: slot == 0 ? 'ok' : 'verified',
            source: slot == 0 ? 'inventory_detail' : 'user_label',
            confidence: 1,
          ),
          if (slot == 0)
            const ScannerFieldEvidence(
              field: 'entries[0].quantity',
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

ScanItemReviewKind _kindOf(ScannerCandidate candidate) =>
    scanItemFixtureKind(InventoryScanProfile.equipment, _session, [candidate]);

/// 지정된 칸 → 남은 칸(새 revision의 제안을 다시 만든다).
typedef _SlotGenerator =
    List<ScannerUnresolvedSlot> Function(Set<int> assigned);

/// 기본: 슬롯 1 제안 T7 · 슬롯 2 후보 둘(T8 · T9) · 슬롯 3 제안 T9. 슬롯 1이 지정되면 슬롯 2가 T8 하나로 좁혀진다.
List<ScannerUnresolvedSlot> _defaultSlots(Set<int> assigned) => [
  if (!assigned.contains(1)) _slot(1, const [_tier7]),
  if (!assigned.contains(2))
    _slot(2, assigned.contains(1) ? const [_tier8] : const [_tier8, _tier9]),
  if (!assigned.contains(3)) _slot(3, const [_tier9]),
];

/// 바뀜: 슬롯 1이 지정되면 슬롯 3의 제안이 T9 → T10으로 바뀐다.
List<ScannerUnresolvedSlot> _shiftingSlots(Set<int> assigned) => [
  if (!assigned.contains(1)) _slot(1, const [_tier7]),
  if (!assigned.contains(2)) _slot(2, const [_tier8, _tier9]),
  if (!assigned.contains(3))
    _slot(3, assigned.contains(1) ? const [_tier10] : const [_tier9]),
];

String _slotCellId(ScannerCandidate candidate, int slot) =>
    '${scanCandidateKey(candidate)}#s:$slot';

/// 보드 하네스: 가짜 actions의 지정 결과로 후보 revision · 남은 칸을 바꾼다(컨트롤러 흉내).
class _Harness extends StatefulWidget {
  const _Harness({
    super.key,
    required this.actions,
    required this.slots,
    this.failAssign = false,
  });

  final FakeScanItemReviewActions actions;
  final _SlotGenerator slots;

  /// 지정이 revision을 바꾸지 못한다(컨트롤러가 오류를 그 칸에 적고 돌아온 경우).
  final bool failAssign;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late ScannerCandidate candidate = _candidate();
  final Set<int> assigned = {};
  final Map<int, String> identities = {};
  final Set<String> skipped = {};
  int revision = scanItemFixtureRevision;

  @override
  void initState() {
    super.initState();
    final actions = widget.actions;
    actions.onAssigned = (candidate, slot) {
      if (!mounted || widget.failAssign) return;
      final identity = actions.calls.last.split(':')[3];
      setState(() {
        assigned.add(slot.slot);
        identities[slot.slot] = identity;
        this.candidate = _candidate(
          revision: this.candidate.revision + 1,
          extra: [
            for (final MapEntry(key: at, value: id) in identities.entries)
              {
                'key': id,
                'quantity': null,
                'item_id': id,
                'name': null,
                'observed_slot': at,
                'profile_id': 'equipment',
                'inventory_scan_profile': 'equipment',
              },
          ],
        );
      });
    };
    actions.onSkipped = (candidate, slot) {
      if (!mounted) return;
      setState(() => skipped.add(scanItemSlotKey(candidate, slot.slot)));
    };
    actions.onRevised = (revised) {
      if (!mounted) return;
      setState(() => candidate = revised);
    };
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 184),
      Expanded(
        child: ScanItemReviewBoard(
          kinds: [_kindOf(candidate)],
          currentInventory: scanItemFixtureInventory(),
          catalog: _catalog(),
          repositoryRevision: revision,
          actions: widget.actions,
          unresolvedSlots: {
            scanCandidateKey(candidate): widget.slots(assigned),
          },
          identitySkipped: skipped,
        ),
      ),
    ],
  );
}

Future<FakeScanItemReviewActions> _pump(
  WidgetTester tester, {
  _SlotGenerator slots = _defaultSlots,
  bool failAssign = false,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanItemReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: _Harness(
          key: UniqueKey(),
          actions: actions,
          slots: slots,
          failAssign: failAssign,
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
      BaChip(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

_HarnessState _state(WidgetTester tester) =>
    tester.state<_HarnessState>(find.byType(_Harness));

Future<void> _openBulk(WidgetTester tester) async {
  await tester.tap(_key('scan-item-bulk-approve'));
  await tester.pumpAndSettle();
}

List<ScanItemCell> _cells(
  ScannerCandidate candidate,
  List<ScannerUnresolvedSlot> slots, {
  ScanItemReviewKind? kind,
}) => scanItemCellsFor(
  kind: kind ?? _kindOf(candidate),
  candidate: candidate,
  base: candidate,
  stored: const {},
  catalogByKey: {for (final entry in _catalog()) entry.resourceKey: entry},
  slots: slots,
);

ScanItemBulkPlan _plan(
  List<ScanItemCell> cells, {
  Set<int> skippedSlots = const {},
}) => scanItemBulkPlan(
  cells,
  value: (cell) => cell.scanned,
  approved: (cell) => cell.approvedByDefault,
  userSkipped: (_) => false,
  proposalSkipped: (cell) => skippedSlots.contains(cell.slot?.slot),
);

void main() {
  group('디코더', () {
    test('받음: 장비 · 순서 후보 하나 · {item_id, source: catalog_order}', () {
      final slot = ScannerUnresolvedSlot.fromWire(
        _wire(
          4,
          choices: const [_tier7],
          withProposal: true,
          proposal: _proposal(_tier7),
        ),
      );
      expect(slot.profile, InventoryScanProfile.equipment);
      expect(slot.orderChoices, [_tier7]);
      expect(slot.orderProposal?.itemId, _tier7);
      expect(slot.orderProposal?.source, scannerOrderProposalSource);
      expect(slot.cropPng, isNotEmpty);
      // 제안이 없는 줄(후보 여럿 · 장비 아닌 줄)은 지금처럼 받는다.
      expect(
        ScannerUnresolvedSlot.fromWire(
          _wire(5, choices: const [_tier8, _tier9]),
        ).orderProposal,
        isNull,
      );
      expect(
        ScannerUnresolvedSlot.fromWire(
          _wire(6, profile: 'tech_notes'),
        ).orderProposal,
        isNull,
      );
    });

    final rejects = <String, Map<String, dynamic>>{
      'source가 catalog_order가 아님': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: {'item_id': _tier7, 'source': 'visual_match'},
      ),
      '그 밖의 키': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: {..._proposal(_tier7), 'score': 1},
      ),
      'source 없음': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: {'item_id': _tier7},
      ),
      '빈 item_id': _wire(
        1,
        choices: const [''],
        withProposal: true,
        proposal: _proposal(''),
      ),
      'item_id가 글자가 아님': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: {'item_id': 7, 'source': 'catalog_order'},
      ),
      '제안이 객체가 아님': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: _tier7,
      ),
      '제안이 null': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: null,
      ),
      '장비가 아닌 줄(ooparts)': _wire(
        1,
        choices: const [_tier7],
        withProposal: true,
        proposal: _proposal(_tier7),
        profile: 'ooparts',
      ),
      'order_choices 없음': _wire(
        1,
        withProposal: true,
        proposal: _proposal(_tier7),
      ),
      'order_choices 둘': _wire(
        1,
        choices: const [_tier7, _tier8],
        withProposal: true,
        proposal: _proposal(_tier7),
      ),
      '제안이 하나뿐인 순서 후보와 다름(CF 추가 조건)': _wire(
        1,
        choices: const [_tier8],
        withProposal: true,
        proposal: _proposal(_tier7),
      ),
    };
    for (final MapEntry(key: name, value: wire) in rejects.entries) {
      test('거절: $name', () {
        expect(scannerOrderProposalLineValid(wire), isFalse);
        expect(
          () => ScannerUnresolvedSlot.fromWire(wire),
          throwsFormatException,
        );
      });
    }

    test('프로토콜: 계약대로 온 제안은 받고, 꼴이 다른 응답은 그 요청을 거절한다', () async {
      final candidate = _candidate();
      Future<(ScannerUnresolvedSlots?, Object?)> roundTrip(
        Map<String, dynamic> line,
      ) async {
        final process = _FakeProcess();
        final transport = PlanningProtocolClient(() async => process);
        final scanner = ScannerProtocolClient(transport);
        await transport.start();
        final future = scanner.scannerUnresolvedSlots(_session, candidate);
        final request = jsonDecode(process.writes.last) as Map<String, dynamic>;
        expect(request['method'], 'scanner.review.unresolved_slots');
        process.respond(request, {
          'candidate_id': candidate.id,
          'candidate_revision': candidate.revision,
          'slots': [line],
        });
        (ScannerUnresolvedSlots?, Object?) result;
        try {
          result = (await future, null);
        } catch (error) {
          result = (null, error);
        }
        await scanner.dispose();
        await transport.dispose();
        return result;
      }

      final (accepted, acceptError) = await roundTrip(
        _wire(
          2,
          choices: const [_tier7],
          withProposal: true,
          proposal: _proposal(_tier7),
        ),
      );
      expect(acceptError, isNull);
      expect(accepted!.slots.single.orderProposal?.itemId, _tier7);

      final (_, rejectError) = await roundTrip(
        _wire(
          2,
          choices: const [_tier7],
          withProposal: true,
          proposal: {'item_id': _tier7, 'source': 'visual_match'},
        ),
      );
      expect(rejectError, isA<BackendProtocolException>());

      final (_, notEquipment) = await roundTrip(
        _wire(
          2,
          choices: const [_tier7],
          withProposal: true,
          proposal: _proposal(_tier7),
          profile: 'ooparts',
        ),
      );
      expect(notEquipment, isA<BackendProtocolException>());
    });
  });

  group('칸 · 계획(순수)', () {
    test('제안 칸은 미식별 그대로다: 기본 승인 · 승인할 값 없음 · 확인 필요 분류', () {
      final candidate = _candidate();
      final cells = _cells(candidate, _defaultSlots(const {}));
      final proposal = cells.firstWhere((cell) => cell.slot?.slot == 1);
      expect(proposal.state, ScanItemCellState.unidentified);
      expect(proposal.orderFilled, isTrue);
      expect(proposal.orderProposal?.itemId, _tier7);
      expect(proposal.proposalCatalog?.displayName, '헤어핀 T7');
      expect(scanItemProposalName(proposal), '헤어핀 T7');
      expect(proposal.approvedByDefault, isFalse);
      expect(proposal.reviewGroup, isTrue);
      expect(scanItemCellChip(proposal).$1, scanItemOrderFilledLabel);
      // 후보가 여럿인 칸은 제안이 없다.
      final multiple = cells.firstWhere((cell) => cell.slot?.slot == 2);
      expect(multiple.orderFilled, isFalse);
      expect(scanItemCellChip(multiple).$1, '품목 미식별'); // ㉓ 10
      // 카탈로그에 없는 제안 품목은 item id를 이름으로 쓴다(그림은 지금 자리 표시).
      final unknown = _cells(candidate, [
        _slot(4, const ['Equipment_Icon_Unknown_Tier1']),
      ]).singleWhere((cell) => cell.slot != null);
      expect(unknown.proposalCatalog, isNull);
      expect(scanItemProposalName(unknown), 'Equipment_Icon_Unknown_Tier1');
    });

    test(
      '일괄 계획: 제안 칸은 따로 들고, 후보 여럿은 미식별로 빠지며, 건너뛴 칸 · 끝나지 않은 종류는 지정하지 않는다',
      () {
        final candidate = _candidate();
        final cells = _cells(candidate, _defaultSlots(const {}));
        final plan = _plan(cells);
        expect([for (final cell in plan.proposals) cell.slot?.slot], [1, 3]);
        expect(plan.count, 1); // 수량 줄은 T6 하나
        expect(plan.excluded, {ScanItemBulkExclusion.unidentified: 1});
        expect(plan.actionable, isTrue);
        expect(plan.confirmable, isTrue);
        expect(plan.title, '1줄 · 순서로 채운 2칸을 승인합니다 — 달라진 1줄');
        expect(plan.confirmLabel, '1줄 · 2칸 승인');
        expect(
          plan.proposalNote,
          '순서로 채운 2칸 · 승인하면 품목만 지정하고 수량은 지정 뒤 다시 검토합니다',
        );
        expect(plan.note, '빠지는 줄: 품목 미식별 1줄');

        final skipped = _plan(cells, skippedSlots: {3});
        expect([for (final cell in skipped.proposals) cell.slot?.slot], [1]);
        expect(skipped.kept, 1);

        final unfinished = ScanItemReviewKind(
          queue: _kindOf(candidate).queue,
          candidates: [candidate],
        );
        final blocked = _plan(
          _cells(candidate, _defaultSlots(const {}), kind: unfinished),
        );
        expect(blocked.proposals, isEmpty);
        expect(blocked.excluded[ScanItemBulkExclusion.unfinished], 3);

        // 제안이 없으면 글자 · 단추는 지금 그대로다.
        final none = _plan(
          _cells(candidate, [
            _slot(2, const [_tier8, _tier9]),
          ]),
        );
        expect(none.proposalNote, isNull);
        expect(none.title, '1줄을 승인합니다 — 달라진 1줄');
        expect(none.confirmLabel, '1줄 승인');
      },
    );

    test('지정 결과 글자', () {
      expect(
        scanItemProposalOutcomeText(assigned: 2, changed: 0, stopped: false),
        '순서로 채운 2칸을 지정했습니다 · 수량을 검토한 뒤 적용합니다',
      );
      expect(
        scanItemProposalOutcomeText(assigned: 1, changed: 1, stopped: false),
        '순서로 채운 1칸을 지정했습니다 · 수량을 검토한 뒤 적용합니다 · 제안이 바뀐 1칸은 다시 확인해 주십시오',
      );
      expect(
        scanItemProposalOutcomeText(assigned: 0, changed: 0, stopped: true),
        '순서로 채운 칸 지정이 멈췄습니다 · 지정 0칸 · 남은 칸은 미식별로 둡니다',
      );
    });
  });

  group('보드', () {
    testWidgets('그림 나란히: 칸 그림(원래 캡처)과 제안 품목 그림 · `순서로 채움` 표시', (tester) async {
      await _pump(tester);
      final candidate = _state(tester).candidate;
      final id = _slotCellId(candidate, 1);
      // 타일: `순서로 채움` 글자 · 칸 그림과 제안 그림 둘 다.
      expect(
        _text(tester, 'scan-item-order-filled-$id'),
        scanItemOrderFilledLabel,
      );
      final tile = _key('scan-item-cell-$id');
      expect(
        find.descendant(of: tile, matching: _key('scan-item-proposal-crop')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: _key('scan-item-proposal-item')),
        findsOneWidget,
      );
      // 검사기(첫 확인 필요 칸 = 슬롯 1): 칩 · 나란히 그림 · 안내.
      expect(
        _text(tester, 'scan-item-inspector-chip'),
        scanItemOrderFilledLabel,
      );
      final pair = _key('scan-item-inspector-proposal-$id');
      expect(pair, findsOneWidget);
      final crop = find.descendant(
        of: pair,
        matching: _key('scan-item-proposal-crop'),
      );
      final item = find.descendant(
        of: pair,
        matching: _key('scan-item-proposal-item'),
      );
      expect(crop, findsOneWidget);
      expect(item, findsOneWidget);
      // 나란히: 같은 높이 줄, 칸 그림이 왼쪽.
      expect(tester.getCenter(crop).dy, closeTo(tester.getCenter(item).dy, 1));
      expect(tester.getTopRight(crop).dx, lessThan(tester.getTopLeft(item).dx));
      // 칸 그림은 원래 캡처 바이트, 제안 그림은 기존 품목 아이콘 경로.
      final image = tester.widget<Image>(
        find.descendant(of: crop, matching: find.byType(Image)),
      );
      expect(
        (image.image as MemoryImage).bytes,
        base64Decode(scanItemFixturePng),
      );
      final icon = tester.widget<ItemIconTile>(item);
      expect(
        icon.iconAsset,
        planningResourceIconAsset(category: 'equipment', itemId: _tier7),
      );
      expect(icon.semanticLabel, '헤어핀 T7');
      expect(
        _text(tester, 'scan-item-inspector-proposal-note'),
        '순서로 채움 · 제안 헤어핀 T7 · 승인 전에는 미식별',
      );
      expect(find.text('순서로 채운 제안 · 골라 지정해야 정해집니다'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('확정 수 · 저장량에 들지 않는다: 적용은 식별된 줄만 보낸다', (tester) async {
      final actions = await _pump(tester);
      final candidate = _state(tester).candidate;
      // 기본 승인은 식별된 T6 한 칸뿐이다(제안 2칸 · 후보 여럿 1칸은 확인 필요).
      expect(_text(tester, 'scan-item-apply-title'), '승인한 1칸 인벤토리에 적용');
      expect(
        tester.widget<Text>(_key('scan-item-apply-subtitle')).data,
        '품목 미식별 3칸은 빼고 적용합니다',
      );
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      final payload = actions.subsetPayloads[scanCandidateKey(candidate)]!;
      final entries = (payload['entries'] as List).cast<Map>();
      expect([for (final entry in entries) entry['key']], [_tier6]);
      expect(
        actions.calls.where((call) => call.startsWith('assign:')),
        isEmpty,
      );
    });

    testWidgets('일괄 승인: 제안 칸을 따로 세고, 확인 전에는 지정하지 않으며, 확인하면 지정 경로만 탄다(저장 없음)', (
      tester,
    ) async {
      final actions = await _pump(tester);
      final candidate = _state(tester).candidate;
      await _openBulk(tester);
      expect(
        _text(tester, 'scan-item-bulk-title'),
        '1줄 · 순서로 채운 2칸을 승인합니다 — 달라진 1줄',
      );
      expect(
        _text(tester, 'scan-item-bulk-proposals'),
        '순서로 채운 2칸 · 승인하면 품목만 지정하고 수량은 지정 뒤 다시 검토합니다',
      );
      expect(_text(tester, 'scan-item-bulk-note'), '빠지는 줄: 품목 미식별 1줄');
      expect(_text(tester, 'scan-item-bulk-confirm'), '1줄 · 2칸 승인');
      for (final slot in [1, 3]) {
        final row = _key(
          'scan-item-bulk-proposal-${_slotCellId(candidate, slot)}',
        );
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: _key('scan-item-proposal-crop')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: _key('scan-item-proposal-item')),
          findsOneWidget,
        );
      }
      expect(
        _key('scan-item-bulk-proposal-${_slotCellId(candidate, 2)}'),
        findsNothing,
      );
      expect(
        _text(
          tester,
          'scan-item-bulk-proposal-name-${_slotCellId(candidate, 3)}',
        ),
        '제안 헤어핀 T9',
      );
      // 확인 전에는 아무것도 지정 · 저장하지 않는다.
      expect(actions.calls, isEmpty);

      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      expect(actions.calls, [
        'assign:cand-r45:1:$_tier7:false',
        'assign:cand-r45:3:$_tier9:false',
      ]);
      // 저장(review · commit)은 하지 않는다 — 주 버튼이 한다.
      expect(
        actions.calls.where(
          (call) => call.startsWith('review:') || call.startsWith('commit:'),
        ),
        isEmpty,
      );
      expect(
        _text(tester, 'scan-item-apply-note'),
        '순서로 채운 2칸을 지정했습니다 · 수량을 검토한 뒤 적용합니다',
      );
      // 지정한 칸은 새 revision의 식별된 줄(수량 다시 검토 — 읽지 못함)이라 적용 칸은 승인한 T6 하나뿐이다.
      final revised = _state(tester).candidate;
      expect(revised.revision, 3);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 1칸 인벤토리에 적용');
      expect(
        _key('scan-item-cell-${scanItemFixtureCellId(revised, _tier7)}'),
        findsOneWidget,
      );
      expect(_key('scan-item-cell-${_slotCellId(revised, 1)}'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('revision 갱신: 앞 칸 지정 뒤 바뀐 제안은 지정하지 않고 새로 읽어 다시 보인다', (
      tester,
    ) async {
      final actions = await _pump(tester, slots: _shiftingSlots);
      final first = _state(tester).candidate;
      await _openBulk(tester);
      expect(
        _text(tester, 'scan-item-bulk-proposal-name-${_slotCellId(first, 3)}'),
        '제안 헤어핀 T9',
      );
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      // 슬롯 1만 지정한다(슬롯 3은 새 revision에서 T10으로 바뀌었다 — 사용자가 본 T9가 아니다).
      expect(actions.calls, ['assign:cand-r45:1:$_tier7:false']);
      expect(
        _text(tester, 'scan-item-apply-note'),
        '순서로 채운 1칸을 지정했습니다 · 수량을 검토한 뒤 적용합니다 · 제안이 바뀐 1칸은 다시 확인해 주십시오',
      );
      final revised = _state(tester).candidate;
      expect(revised.revision, 2);
      final id = _slotCellId(revised, 3);
      expect(
        _text(tester, 'scan-item-order-filled-$id'),
        scanItemOrderFilledLabel,
      );
      await tester.tap(_key('scan-item-cell-$id'));
      await tester.pumpAndSettle();
      expect(
        _text(tester, 'scan-item-inspector-proposal-note'),
        '순서로 채움 · 제안 헤어핀 T10 · 승인 전에는 미식별',
      );
      // 다시 열면 새 제안(T10)으로 센다.
      await _openBulk(tester);
      expect(_text(tester, 'scan-item-bulk-proposal-name-$id'), '제안 헤어핀 T10');
      expect(_text(tester, 'scan-item-bulk-confirm'), '1줄 · 1칸 승인');
    });

    testWidgets('새 revision에서 생긴 제안은 확인하지 않았으므로 지정하지 않는다', (tester) async {
      final actions = await _pump(tester);
      await _openBulk(tester);
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      // 슬롯 2는 슬롯 1 지정 뒤 T8 하나로 좁혀져 제안이 생겼지만 확인 단계에 없던 칸이다.
      expect(
        actions.calls.where((call) => call.startsWith('assign:cand-r45:2:')),
        isEmpty,
      );
      final revised = _state(tester).candidate;
      final id = _slotCellId(revised, 2);
      expect(
        _text(tester, 'scan-item-order-filled-$id'),
        scanItemOrderFilledLabel,
      );
    });

    testWidgets('지정이 revision을 바꾸지 못하면 멈추고 남은 칸은 미식별로 둔다', (tester) async {
      final actions = await _pump(tester, failAssign: true);
      await _openBulk(tester);
      await tester.tap(_key('scan-item-bulk-confirm'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['assign:cand-r45:1:$_tier7:false']);
      expect(
        _text(tester, 'scan-item-apply-note'),
        '순서로 채운 칸 지정이 멈췄습니다 · 지정 0칸 · 남은 칸은 미식별로 둡니다',
      );
      final candidate = _state(tester).candidate;
      expect(
        _text(tester, 'scan-item-order-filled-${_slotCellId(candidate, 1)}'),
        scanItemOrderFilledLabel,
      );
      // 다시 누를 수 있다.
      expect(
        tester.widget<TonalButton>(_key('scan-item-bulk-approve')).onPressed !=
            null,
        isTrue,
      );
    });

    testWidgets('후보 여럿: 제안 없이 후보 목록(순서 후보 칩)을 보인다', (tester) async {
      await _pump(tester);
      final candidate = _state(tester).candidate;
      final id = _slotCellId(candidate, 2);
      expect(_key('scan-item-order-filled-$id'), findsNothing);
      final tile = _key('scan-item-cell-$id');
      expect(
        find.descendant(of: tile, matching: find.text('품목 미식별')),
        findsWidgets,
      );
      expect(
        find.descendant(of: tile, matching: _key('scan-item-proposal-item')),
        findsNothing,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-inspector-chip'), '품목 미식별');
      expect(_key('scan-item-inspector-proposal-$id'), findsNothing);
      expect(find.text('목록 순서로 좁힌 후보'), findsOneWidget);
      for (final name in ['헤어핀 T8', '헤어핀 T9']) {
        expect(find.widgetWithText(ChoiceChip, name), findsOneWidget);
      }
    });
  });

  group('mock', () {
    test(
      'inventoryOrderProposal: 제안 칸 · 후보 여럿 칸, 지정 뒤 새 revision에서 제안을 다시 만든다',
      () async {
        final service = MockAppService(
          scannerScenario: MockScannerScenario.inventoryOrderProposal,
        );
        final events = <ScannerEvent>[];
        final subscription = service.scannerEvents.listen(events.add);
        final session = await service.startScannerSession(
          ScannerKind.inventory,
          'mock-window',
        );
        // 부하가 큰 실행(fe_gate)에서는 mock 사건이 늦게 온다 — 고정 대기 대신 후보 사건이 올 때까지(최대 5초) 기다린다.
        for (
          var waited = 0;
          waited < 500 &&
              !events.any(
                (event) => event.eventKind == ScannerEventKind.candidate,
              );
          waited++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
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
        final listed = await service.scannerUnresolvedSlots(session, candidate);
        expect([for (final slot in listed.slots) slot.slot], [1, 2]);
        expect(
          listed.slots.every(
            (slot) => slot.profile == InventoryScanProfile.equipment,
          ),
          isTrue,
        );
        expect(
          listed.slots.first.orderProposal?.itemId,
          mockOrderProposalItemId,
        );
        expect(listed.slots.last.orderProposal, isNull);
        expect(listed.slots.last.orderChoices, mockOrderChoiceItemIds);

        final assigned = await service.assignScannerIdentity(
          session,
          candidate,
          slot: 1,
          identity: mockOrderProposalItemId,
          persist: false,
        );
        expect(assigned.candidate.revision, candidate.revision + 1);
        final added =
            (assigned.candidate.payload['entries'] as List).last as Map;
        expect(added['profile_id'], 'equipment');
        expect(added['quantity'], isNull);
        expect(
          assigned.slots.single.orderProposal?.itemId,
          mockOrderChoiceItemIds.first,
        );
        await subscription.cancel();
        await service.dispose();
      },
    );
  });
}

class _FakeProcess implements BackendProcessHandle {
  final StreamController<String> stdout = StreamController();
  final StreamController<String> stderr = StreamController();
  final Completer<int> exited = Completer();
  final List<String> writes = [];
  @override
  Stream<String> get stdoutLines => stdout.stream;
  @override
  Stream<String> get stderrLines => stderr.stream;
  @override
  Future<int> get exitCode => exited.future;
  @override
  void writeLine(String line) => writes.add(line);
  @override
  Future<void> closeInput() async {
    if (!exited.isCompleted) exited.complete(0);
  }

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!exited.isCompleted) exited.complete(-1);
    return true;
  }

  void respond(Map<String, dynamic> request, Map<String, dynamic> payload) =>
      stdout.add(
        jsonEncode({
          'protocol': 1,
          'id': request['id'],
          'type': 'response',
          'method': request['method'],
          'payload': payload,
        }),
      );
}
