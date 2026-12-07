// R-89 계약 v1(debug/mmc_g21_20261202/r89-contract.md) 3 · 4절 예시 꼴: `input_finished` · `slot_read` 해석과 꼴 거절.
// MMC 스키마 · 예시(`contracts/fixtures/scanner_inventory_events_r89_v1.json`)가 나오면 그 예시를 읽도록 바꾼다.
import 'dart:convert';

import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _event(String kind, String body, Object? value) => {
  'session_id': 's1',
  'generation': 4,
  'sequence': 37,
  'scan_kind': 'inventory',
  'event_kind': kind,
  body: value,
};

Map<String, dynamic> _slot({
  int index = 12,
  int revision = 1,
  String state = 'identified',
  Object? itemId = 'Equipment_Icon_Necklace_Tier5',
  List<Object?> candidates = const [],
  Object? quantity = const {
    'quantity_kind': 'numeric_candidate',
    'recognized_text': 'x34',
    'quantity': '34',
    'thousands_quantity': null,
  },
}) => {
  'index': index,
  'revision': revision,
  'state': state,
  'item_id': itemId,
  'candidates': candidates,
  'quantity': quantity,
};

dynamic _copy(Object? value) => jsonDecode(jsonEncode(value));

void main() {
  test('input_finished: 계약 3절 예시', () {
    final event = ScannerEvent.fromPayload(
      _copy(
        _event('input_finished', 'input_finished', {
          'inventory_scan_profile': 'ooparts',
          'pages': 9,
          'slots': 83,
          'read_slots': 0,
        }),
      ),
    );
    expect(event.eventKind, ScannerEventKind.inputFinished);
    expect(event.eventKind.isInventoryEvent, isTrue);
    final body = event.inputFinished!;
    expect(
      (body.profile, body.pages, body.slots, body.readSlots),
      ('ooparts', 9, 83, 0),
    );
    expect(event.slotRead, isNull);
  });

  test('slot_read: identified · review(K 칸) 예시', () {
    final identified = ScannerEvent.fromPayload(
      _copy(_event('slot_read', 'slot', _slot())),
    ).slotRead!;
    expect(identified.index, 12);
    expect(identified.revision, 1);
    expect(identified.identified, isTrue);
    expect(identified.itemId, 'Equipment_Icon_Necklace_Tier5');
    expect(identified.candidates, isEmpty);
    expect(identified.quantity!['quantity'], '34');
    expect(identified.abbreviated, isFalse);

    final review = ScannerEvent.fromPayload(
      _copy(
        _event(
          'slot_read',
          'slot',
          _slot(
            index: 13,
            state: 'review',
            itemId: null,
            candidates: [
              {'item_id': 'Item_Icon_Material_Antikythera_3', 'score': 0.81},
            ],
            quantity: {
              'quantity_kind': 'abbreviated',
              'recognized_text': 'x12K',
              'quantity': null,
              'thousands_quantity': '12000',
            },
          ),
        ),
      ),
    ).slotRead!;
    expect(review.identified, isFalse);
    expect(review.itemId, isNull);
    expect(review.candidates.single.itemId, 'Item_Icon_Material_Antikythera_3');
    expect(review.candidates.single.score, closeTo(0.81, 1e-9));
    expect(review.abbreviated, isTrue);

    final unread = ScannerEvent.fromPayload(
      _copy(_event('slot_read', 'slot', _slot(quantity: null))),
    ).slotRead!;
    expect(unread.quantity, isNull);
    expect(unread.quantityKind, isNull);
  });

  test('꼴이 어긋나면 거절', () {
    final bad = <Map<String, dynamic>>[
      // input_finished
      _event('input_finished', 'input_finished', {
        'inventory_scan_profile': 'ooparts',
        'pages': 9,
        'slots': 83,
      }),
      _event('input_finished', 'input_finished', {
        'inventory_scan_profile': '',
        'pages': 9,
        'slots': 83,
        'read_slots': 0,
      }),
      _event('input_finished', 'input_finished', {
        'inventory_scan_profile': 'ooparts',
        'pages': -1,
        'slots': 83,
        'read_slots': 0,
      }),
      {
        ..._event('input_finished', 'input_finished', {
          'inventory_scan_profile': 'ooparts',
          'pages': 1,
          'slots': 1,
          'read_slots': 0,
        }),
        'scan_kind': 'student',
      },
      // slot_read
      _event('slot_read', 'slot', _slot(revision: 0)),
      _event('slot_read', 'slot', _slot(index: -1)),
      _event('slot_read', 'slot', _slot(state: 'unknown')),
      _event('slot_read', 'slot', _slot(itemId: null)),
      _event(
        'slot_read',
        'slot',
        _slot(
          candidates: [
            {'item_id': 'a', 'score': 0.5},
          ],
        ),
      ),
      _event('slot_read', 'slot', _slot(state: 'review')),
      _event(
        'slot_read',
        'slot',
        _slot(
          state: 'review',
          itemId: null,
          candidates: [
            for (var i = 0; i < 4; i += 1) {'item_id': 'a$i', 'score': 0.5},
          ],
        ),
      ),
      _event(
        'slot_read',
        'slot',
        _slot(
          quantity: {
            'quantity_kind': 'exact',
            'recognized_text': 'x1',
            'quantity': '1',
            'thousands_quantity': null,
          },
        ),
      ),
      _event('slot_read', 'slot', {..._slot(), 'crop_png_base64': 'AA=='}),
      {..._event('slot_read', 'slot', _slot()), 'extra': 1},
    ];
    for (final (index, wire) in bad.indexed) {
      expect(
        () => ScannerEvent.fromPayload(_copy(wire)),
        throwsFormatException,
        reason: 'case $index',
      );
    }
  });

  test('신청 버전 상수와 세션 표지', () {
    expect(scannerInventoryEventsVersion, 1);
    const plain = ScannerSession(
      id: 's1',
      generation: 1,
      kind: ScannerKind.inventory,
    );
    expect(plain.reportsInventoryEvents, isFalse);
    const opted = ScannerSession(
      id: 's1',
      generation: 1,
      kind: ScannerKind.inventory,
      inventoryEventsVersion: 1,
    );
    expect(opted.reportsInventoryEvents, isTrue);
  });
}
