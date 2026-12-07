// R-30 이력 · 신고 표시: 공개 이력 조회의 선택 필드 `quantity_reviews`(XB ⑤ repository-history-query-v1 · current-history-v1)
// 를 엄격히 받고, 사용자가 없음을 확인한 0을 출처 문구 `사용자가 없음을 확인(0)`으로 보인다('관측 0'으로 보이지 않게).
// 이력 값은 합성이다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_history.dart';
import 'package:flutter_test/flutter_test.dart';

const _key = 'Item_Icon_SkillBook_Valkyrie_2';
const _at = '2026-11-25T03:00:00.000000Z';

Map<String, dynamic> _copy(Object value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

Map<String, dynamic> _review({
  String kind = 'unseen_saved',
  String quantity = '0',
  String provenance = 'user_confirmed_absence',
  String? previous = '37',
}) => {
  'resource_key': _key,
  'quantity_kind': kind,
  'recognized_text': '',
  'thousands_quantity': null,
  'quantity': quantity,
  'quantity_provenance': provenance,
  'previous_quantity': ?previous,
};

Map<String, dynamic> _event({
  Object? reviews,
  String before = '37',
  String after = '0',
}) => {
  'sequence': 1,
  'recorded_at': _at,
  'source': 'scan',
  'revision_before': 0,
  'revision_after': 1,
  'scan_kind': 'inventory',
  'inventory_scan_profile': 'tech_notes',
  'scan_context': {
    'session_id': 'sess-r30',
    'generation': 1,
    'candidate_id': 'cand-r30',
    'candidate_revision': 2,
  },
  'applied_scope': {
    'student_ids': <String>[],
    'resource_keys': [_key],
  },
  'student_changes': <dynamic>[],
  'inventory_changes': [
    {
      'resource_key': _key,
      'before': {'present': true, 'quantity': before},
      'after': {'present': true, 'quantity': after},
    },
  ],
  'catalog_revision': null,
  'quantity_reviews': ?reviews,
};

Map<String, dynamic> _events(Map<String, dynamic> event) => {
  'profile_id': 'aaaaaaaaaaaaaaaaaaaaaaaa',
  'revision': 1,
  'history_sequence': 1,
  'coverage': {
    'origin': 'empty',
    'baseline_sequence': 0,
    'baseline_at': null,
    'first_retained_at': _at,
    'complete': true,
    'timestamps_monotonic': true,
    'reasons': <String>[],
  },
  'scan_commit_count': 1,
  'scan_session_count': 1,
  'scan_points': [
    {
      'session_id': 'sess-r30',
      'sequence': 1,
      'recorded_at': _at,
      'scan_kind': 'inventory',
      'inventory_scan_profile': 'tech_notes',
    },
  ],
  'trend_eligible': false,
  'events': [event],
  'matching_event_count': 1,
  'next_cursor': null,
};

void main() {
  group('이력 조회 quantity_reviews 엄격 해석', () {
    test('사용자가 없음을 확인한 줄을 받고 출처 문구를 준다', () {
      final result = RepositoryHistoryEventsResult.fromWire(
        _events(_event(reviews: [_review()])),
      );
      final review = result.events.single.quantityReviews.single;
      expect(review.resourceKey, _key);
      expect(review.confirmedAbsence, isTrue);
      expect(review.previousQuantity, '37');
      expect(review.provenanceLabel, '사용자가 없음을 확인(0)');
      expect(
        historyQuantityProvenanceLabel('user_confirmed_absence'),
        '사용자가 없음을 확인(0)',
      );
      // 선택 필드가 없는 이벤트는 그대로 받는다.
      expect(
        RepositoryHistoryEventsResult.fromWire(
          _events(_event()),
        ).events.single.quantityReviews,
        isEmpty,
      );
    });

    final invalid = <String, Map<String, dynamic>>{
      '빈 배열': _event(reviews: <dynamic>[]),
      '이전 저장값이 적용 전 수량과 다름': _event(reviews: [_review(previous: '38')]),
      '적용한 수량과 다름': _event(reviews: [_review()], after: '5'),
      '관측 줄에 없음 확인 출처': _event(
        reviews: [_review(kind: 'numeric_candidate', previous: null)],
      ),
      '모르는 키': _event(
        reviews: [
          {..._review(), 'observed_slot': null},
        ],
      ),
      '모르는 종류': _event(reviews: [_review(kind: 'future_kind', previous: null)]),
    };
    for (final MapEntry(key: name, value: event) in invalid.entries) {
      test('거절: $name', () {
        expect(
          () => RepositoryHistoryEventsResult.fromWire(_events(event)),
          throwsFormatException,
        );
      });
    }

    // XB 확정(2026-11-25): 공개 event의 배열에는 `user_confirmed_absence` 줄만 싣는다. 관측 줄 기록(내부
    // current-history에는 있는 꼴)은 공개 조회에서 거절한다.
    final observed = _review(
      kind: 'numeric_candidate',
      quantity: '0',
      provenance: 'user_confirmed_candidate',
      previous: null,
    );
    final publicInvalid = <String, Map<String, dynamic>>{
      '공개 event의 관측 줄 기록': _event(reviews: [observed]),
      '공개 event에 없음 확인 줄과 관측 줄이 섞임': _event(
        reviews: [
          _review(),
          {...observed, 'resource_key': 'Item_Icon_SkillBook_Valkyrie_1'},
        ],
      ),
    };
    for (final MapEntry(key: name, value: event) in publicInvalid.entries) {
      test('거절: $name', () {
        expect(
          () => RepositoryHistoryEventsResult.fromWire(_events(event)),
          throwsFormatException,
        );
      });
    }

    test('diff 결과에는 quantity_reviews 키를 두지 않는다(오면 거절)', () {
      final fixture = _copy(
        jsonDecode(
          File(
            '../contracts/fixtures/repository_history_query_v1.json',
          ).readAsStringSync(),
        ),
      );
      final known = (fixture['cases'] as List).cast<Map>().singleWhere(
        (row) => row['id'] == 'known-net',
      );
      final wire = _copy(known['result'] as Map);
      expect(
        RepositoryHistoryDiffResult.fromWire(wire).inventoryChanges,
        isA<List<HistoryInventoryComparison>>(),
      );
      for (final reviews in [
        [_review()],
        <dynamic>[],
        [observed],
      ]) {
        expect(
          () => RepositoryHistoryDiffResult.fromWire({
            ...wire,
            'quantity_reviews': reviews,
          }),
          throwsFormatException,
        );
      }
    });
  });

  // XB 계약(repository-history-query-v1 · inventory_quantity_review_v1 fixture)과 대조.
  group('XB schema · fixture', () {
    Map<String, dynamic> read(String path) =>
        _copy(jsonDecode(File(path).readAsStringSync()));
    final schema = read('../contracts/repository-history-query-v1.schema.json');
    final defs = schema[r'$defs'] as Map<String, dynamic>;
    final cases = {
      for (final row
          in (read(
                    '../contracts/fixtures/inventory_quantity_review_v1.json',
                  )['cases']
                  as List)
              .cast<Map<String, dynamic>>())
        row['id'] as String: row,
    };
    Map<String, dynamic> approvedRow(String id) => {
      'resource_key': _key,
      ...(cases[id]!['approved'] as Map<String, dynamic>),
    };

    test('diffResult에는 quantity_reviews가 없고 모르는 키를 받지 않는다', () {
      final diff = defs['diffResult'] as Map<String, dynamic>;
      expect(
        (diff['properties'] as Map).containsKey('quantity_reviews'),
        isFalse,
      );
      expect(diff['additionalProperties'], isFalse);
    });

    test('events의 event 선택 필드: 키 · 고정값이 해석기 규칙과 같다', () {
      final items =
          (defs['eventsResult']['properties']['events']['items']['allOf']
                  as List)
              .cast<Map<String, dynamic>>();
      final reviews = items[1]['properties']['quantity_reviews'] as Map;
      expect(reviews['minItems'], 1);
      final row = reviews['items'] as Map;
      expect(row['additionalProperties'], isFalse);
      expect((row['required'] as List).toSet(), {
        'resource_key',
        'quantity_kind',
        'recognized_text',
        'thousands_quantity',
        'quantity',
        'quantity_provenance',
        'previous_quantity',
      });
      final properties = row['properties'] as Map;
      expect(properties['quantity_kind']['const'], 'unseen_saved');
      expect(properties['recognized_text']['const'], '');
      expect(properties['thousands_quantity']['const'], isNull);
      expect(properties['quantity']['const'], '0');
      expect(
        properties['quantity_provenance']['const'],
        'user_confirmed_absence',
      );
      expect(properties['previous_quantity']['pattern'], r'^[1-9][0-9]*$');
    });

    test('fixture 승인 판: unseen_saved_confirm만 공개 event에서 받는다', () {
      final accepted = RepositoryHistoryEventsResult.fromWire(
        _events(_event(reviews: [approvedRow('unseen_saved_confirm')])),
      ).events.single.quantityReviews.single;
      expect(accepted.confirmedAbsence, isTrue);
      expect(accepted.previousQuantity, '37');
      for (final id in cases.keys.where((id) => id != 'unseen_saved_confirm')) {
        expect(
          () => RepositoryHistoryEventsResult.fromWire(
            _events(_event(reviews: [approvedRow(id)])),
          ),
          throwsFormatException,
          reason: id,
        );
      }
    });
  });

  group('인벤토리 이력 표시', () {
    test('사용자가 없음을 확인한 0은 스파크라인 글자에 출처로 보인다', () {
      final first = DateTime.utc(2026, 11, 20, 3);
      final second = DateTime.utc(2026, 11, 25, 3);
      final event = RepositoryHistoryEventsResult.fromWire(
        _events(_event(reviews: [_review()])),
      ).events.single;
      final absence = InventoryHistoryEvent.fromEvent(event);
      expect(absence.confirmedAbsences, {_key});
      final history = InventoryHistory.build(
        InventoryHistoryInput(
          now: DateTime.utc(2026, 11, 25, 4),
          current: {_key: const InventoryHistoryValue.of('0')},
          events: [
            InventoryHistoryEvent(
              sequence: 1,
              recordedAt: first,
              source: 'scan',
              sessionId: 'sess-a',
              resourceKeys: const [_key],
              changes: const {
                _key: (
                  InventoryHistoryValue.of('30'),
                  InventoryHistoryValue.of('37'),
                ),
              },
            ),
            InventoryHistoryEvent(
              sequence: 2,
              recordedAt: second,
              source: 'scan',
              sessionId: 'sess-b',
              resourceKeys: const [_key],
              changes: const {
                _key: (
                  InventoryHistoryValue.of('37'),
                  InventoryHistoryValue.of('0'),
                ),
              },
              confirmedAbsences: const {_key},
            ),
          ],
          scanPoints: [
            InventoryScanPoint(
              sessionId: 'sess-a',
              sequence: 1,
              recordedAt: first,
            ),
            InventoryScanPoint(
              sessionId: 'sess-b',
              sequence: 2,
              recordedAt: second,
            ),
          ],
          coverage: const InventoryHistoryCoverage(origin: 'empty'),
        ),
      );
      final track = history.track(_key);
      expect(
        [for (final point in track) point.confirmedAbsence],
        [false, true],
      );
      final spark = inventorySparkline(history, _key);
      expect(spark.summary, endsWith(' · 마지막 스캔 사용자가 없음을 확인(0)'));
      expect(spark.summary, startsWith('순변화 −37'));
    });
  });
}
