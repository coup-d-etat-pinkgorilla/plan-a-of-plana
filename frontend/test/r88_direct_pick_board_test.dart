// R-88(CM 12-03 10:20 CF 2번): 재검증으로 안 풀리는 학생 검토를 사용자가 직접 닫는 카드. 계약
// debug/mmc_g21_20261202/r88-contract.md 1 ~ 4절의 꼴(근거 줄 · reconciliation.reviews · 오류 details)을 고정한다.
// - 애장품: 근거 `{equip4 · uncertain · favorite_tier_not_checked}`면 `없음 / T1 / T2` → 그 값 + confirmed_fields ['equip4']로
//   재검증(approve 없음 · provenance 그대로 · reconciliation 키 0 · 다른 복장 답 0).
// - 닫힌 애장품: `verified · user_review` = '직접 확인함', `verified · user_carryover` = '지난번 직접 확인함'.
// - 다른 복장: review 줄 `미보유` → 처음 답 전체에서 그 칸만 미보유로(랭크 · 미보유 함께, 그 칸 적용 표지 뺌),
//   `랭크 입력` → 고치기(편집 중에는 단추가 꺼진다).
// - 거절: invalid_payload의 details.field는 칸 이름으로.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_reconciliation_wire.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_review_board_logic.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';
const _id = 'candidate-mika';

dynamic _copy(Object? value) => jsonDecode(jsonEncode(value));

/// review 하나짜리 reconciliation('outside-session-no-equation' 사본 · field relationship_ranks.10122).
Map<String, dynamic> _reviewed() => _copy(
  (jsonDecode(File(_fixturePath).readAsStringSync()) as List).firstWhere(
    (item) => (item as Map)['case'] == 'outside-session-no-equation',
  ),
)['reconciliation'];

/// 다른 복장 행: 수영복(모름) · 드레스(보유, 랭크 30).
const _contributions = [
  {'kind': 'self', 'schaledb_id': 10059, 'student_id': 'mika'},
  {
    'kind': 'alternate',
    'schaledb_id': 10122,
    'student_id': 'mika_swimsuit',
    'display_name': '미카(수영복)',
    'ownership': 'unknown',
    'rank': null,
  },
  {
    'kind': 'alternate',
    'schaledb_id': 10200,
    'student_id': 'mika_dress',
    'display_name': '미카(드레스)',
    'ownership': 'owned',
    'rank': 30,
  },
];

const _calc = ScannerFieldEvidence(
  field: 'student_stat_validation',
  status: 'dependency_missing',
  source: 'student_stats_v1',
  confidence: 1,
  details: {'relationship_contributions': _contributions},
);

/// 백엔드 `student_weapon_unlock_adapter`가 다는 줄 그대로.
const _favoriteNotChecked = ScannerFieldEvidence(
  field: 'equip4',
  status: 'uncertain',
  source: 'favorite_tier_not_checked',
  note: 'The upgrade dot does not establish the favorite gear tier.',
);

ScannerFieldEvidence _favoriteAnswered(String source) => ScannerFieldEvidence(
  field: 'equip4',
  status: 'verified',
  source: source,
  confidence: 1,
  note:
      'favorite the user picked in an earlier review; the slot looks the same',
  details: const {'answered_at': '2026-12-03T01:00:00Z', 'value': 'T1'},
);

const _absent = Object();

ScannerCandidate _mika({
  Object? reconciliation = _absent,
  List<ScannerFieldEvidence> extra = const [],
  Map<String, dynamic>? provenance,
  Object? equip4 = 'empty',
  bool reviewRequired = true,
}) => ScannerCandidate(
  id: _id,
  sessionId: 'review-session',
  generation: 1,
  revision: 1,
  kind: ScannerKind.student,
  payload: {
    'version': 1,
    'student_id': 'mika',
    'values': {...scanReviewFixtureBase(), 'level': 88, 'equip4': equip4},
    'provenance': ?provenance,
    if (!identical(reconciliation, _absent)) 'reconciliation': reconciliation,
  },
  evidence: [_calc, ...extra],
  reviewRequired: reviewRequired,
  approved: false,
);

Future<FakeScanReviewActions> _pump(
  WidgetTester tester,
  List<ScannerCandidate> candidates,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = FakeScanReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          key: UniqueKey(),
          actions: fake,
          candidates: candidates,
          currentStudents: {
            'mika': ConfirmedStudentState.fromValues(
              'mika',
              scanReviewFixtureBase(),
            ),
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

Finder _key(String value) => find.byKey(ValueKey(value));

List<String> _textsIn(WidgetTester tester, Finder scope) => [
  for (final widget in tester.widgetList(
    find.descendant(of: scope, matching: find.byType(Text)),
  ))
    (widget as Text).data ?? '',
];

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<TonalButton>(_key(key)).onPressed != null;

void main() {
  group('애장품 직접 고르기', () {
    testWidgets('근거가 favorite_tier_not_checked면 한 줄 안내와 없음 / T1 / T2', (
      tester,
    ) async {
      await _pump(tester, [
        _mika(extra: const [_favoriteNotChecked]),
      ]);
      expect(_key('scan-reconciliation-panel'), findsOneWidget);
      final line = _key('scan-favorite-pick');
      expect(line, findsOneWidget);
      expect(
        _textsIn(tester, line).first,
        allOf(contains('애장품'), endsWith('게임 화면에서 확인해 주세요')),
      );
      for (final value in ['empty', 'T1', 'T2']) {
        expect(_enabled(tester, 'scan-favorite-pick-$value'), isTrue);
      }
      expect(
        [
          for (final value in ['empty', 'T1', 'T2'])
            tester.widget<TonalButton>(_key('scan-favorite-pick-$value')).label,
        ],
        ['없음', 'T1', 'T2'],
      );
      expect(_key('scan-favorite-answer'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('다른 근거(점 추정 · 확인함)에는 고르는 줄이 없다', (tester) async {
      for (final evidence in const [
        ScannerFieldEvidence(
          field: 'equip4',
          status: 'inferred',
          source: 'equipment_empty_dot',
        ),
        ScannerFieldEvidence(
          field: 'equip4',
          status: 'uncertain',
          source: 'something_else',
        ),
        ScannerFieldEvidence(
          field: 'equip3',
          status: 'uncertain',
          source: 'favorite_tier_not_checked',
        ),
      ]) {
        await _pump(tester, [
          _mika(extra: [evidence]),
        ]);
        expect(_key('scan-favorite-pick'), findsNothing);
      }
    });

    testWidgets(
      'T1을 누르면 그 값 + confirmed_fields equip4로 재검증(provenance 그대로 · 승인 0)',
      (tester) async {
        const provenance = {'equip4': 'scan', 'level': 'scan'};
        final fake = await _pump(tester, [
          _mika(
            extra: const [_favoriteNotChecked],
            provenance: provenance,
            reconciliation: _reviewed(),
          ),
        ]);
        await tester.tap(_key('scan-favorite-pick-T1'));
        await tester.pumpAndSettle();
        expect(fake.calls, ['revalidate:$_id:1']);
        final payload = fake.lastRevalidatePayload!;
        expect((payload['values'] as Map)['equip4'], 'T1');
        expect((payload['values'] as Map)['level'], 88);
        expect(payload['provenance'], provenance);
        expect(payload.containsKey(studentReconciliationPayloadKey), isFalse);
        expect(fake.lastConfirmedFields, {'equip4'});
        expect(fake.lastRelationshipRanks, isNull);
        expect(fake.lastRelationshipUnownedIds, isNull);
        expect(find.textContaining('애장품 T1(으)로 재검증했습니다'), findsOneWidget);
      },
    );

    testWidgets('없음은 empty로 보낸다', (tester) async {
      final fake = await _pump(tester, [
        _mika(extra: const [_favoriteNotChecked], equip4: null),
      ]);
      await tester.tap(_key('scan-favorite-pick-empty'));
      await tester.pumpAndSettle();
      expect((fake.lastRevalidatePayload!['values'] as Map)['equip4'], 'empty');
      expect(fake.lastConfirmedFields, {'equip4'});
    });

    testWidgets('닫힌 애장품: user_review = 직접 확인함 · user_carryover = 지난번 직접 확인함', (
      tester,
    ) async {
      for (final (source, text) in [
        ('user_review', '직접 확인함'),
        ('user_carryover', '지난번 직접 확인함'),
      ]) {
        await _pump(tester, [
          _mika(
            extra: [_favoriteAnswered(source)],
            equip4: 'T1',
            reviewRequired: false,
          ),
        ]);
        expect(_key('scan-favorite-pick'), findsNothing);
        final line = _key('scan-favorite-answer');
        expect(line, findsOneWidget, reason: source);
        expect(_textsIn(tester, line), ['애장품', 'T1', text]);
      }
    });
  });

  group('다른 복장 미보유 · 랭크 입력', () {
    testWidgets('미보유: 처음 답 전체에서 그 칸만 미보유(랭크 함께 · 그 칸 표지 뺌 · confirmed 0)', (
      tester,
    ) async {
      final fake = await _pump(tester, [
        _mika(
          reconciliation: _reviewed(),
          provenance: {
            'relationship_ranks.10122': studentReconciliationMarker,
            'bond_rank': studentReconciliationMarker,
            'level': 'scan',
          },
        ),
      ]);
      expect(_enabled(tester, 'scan-alternate-unowned-10122'), isTrue);
      await tester.tap(_key('scan-alternate-unowned-10122'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['revalidate:$_id:1']);
      expect(fake.lastRelationshipUnownedIds, {10122});
      expect(fake.lastRelationshipRanks, {10200: 30});
      expect(fake.lastConfirmedFields, isEmpty);
      final payload = fake.lastRevalidatePayload!;
      expect(payload['provenance'], {
        'bond_rank': studentReconciliationMarker,
        'level': 'scan',
      });
      expect(payload.containsKey(studentReconciliationPayloadKey), isFalse);
      expect(
        find.textContaining('미카(수영복) 인연 랭크: 보유하지 않음으로 재검증했습니다'),
        findsOneWidget,
      );
    });

    testWidgets('랭크 입력은 고치기를 열고, 편집 중에는 고르는 단추가 모두 꺼진다', (tester) async {
      final fake = await _pump(tester, [
        _mika(reconciliation: _reviewed(), extra: const [_favoriteNotChecked]),
      ]);
      expect(_enabled(tester, 'scan-alternate-rank-10122'), isTrue);
      await tester.tap(_key('scan-alternate-rank-10122'));
      await tester.pumpAndSettle();
      expect(fake.calls, isEmpty);
      expect(_key('scan-review-revalidate'), findsOneWidget);
      for (final key in [
        'scan-alternate-unowned-10122',
        'scan-alternate-rank-10122',
        'scan-favorite-pick-empty',
        'scan-favorite-pick-T1',
        'scan-favorite-pick-T2',
      ]) {
        if (_key(key).evaluate().isEmpty) continue;
        expect(_enabled(tester, key), isFalse, reason: key);
      }
    });
  });

  group('거절 문구', () {
    test('invalid_payload details.field는 칸 이름으로, 그 밖은 원문 그대로', () {
      expect(
        scanReviewRevalidateErrorText(
          BackendRemoteException(
            code: 'invalid_payload',
            message: 'equipment value outside the allowed set',
            details: {
              'field': 'equip4',
              'allowed': [
                'empty',
                'locked',
                'level_locked',
                'love_locked',
                'T1',
                'T2',
              ],
            },
          ),
        ),
        '재검증 실패: 애장품 값을 받을 수 없습니다. 그 칸을 다시 골라 주십시오 (invalid_payload)',
      );
      expect(
        scanReviewRevalidateErrorText(
          BackendRemoteException(
            code: 'invalid_payload',
            message: 'level',
            details: {
              'field': 'equip2_level',
              'allowed': [1, 40],
            },
          ),
        ),
        '재검증 실패: 장비 2 레벨 값을 받을 수 없습니다. 그 칸을 다시 골라 주십시오 (invalid_payload)',
      );
      final plain = BackendRemoteException(
        code: 'invalid_payload',
        message: 'no field',
      );
      expect(scanReviewRevalidateErrorText(plain), '재검증 실패: $plain');
      final other = StateError('boom');
      expect(scanReviewRevalidateErrorText(other), '재검증 실패: $other');
    });
  });
}
