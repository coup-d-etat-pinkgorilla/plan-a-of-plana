// S6F: 학생 결과 검토 보드의 reconciliation 표시 · 적용(XB wire v1, CF 대조 2026-11-04 09:40).
// - 표시: status 4종(not_applicable 0), proposal 전 → 후 · B · 적용 · 근거 (i)(context_sha256 · 경로 0), reviews 11 reason
//   문구 · 적용 버튼 0(R-88: 다른 복장 줄은 `미보유` · `랭크 입력` 둘만), 50 이상 역산 · [0,1] 버튼 0, 꼴이 어긋나면 제안 영역만
//   숨김(행 그대로).
// - 적용: 가짜 actions 호출 기록으로 bond_rank / 다른 복장(to>0 · to=0 '보유하지 않음') 각각 재검증(approve 없음) ·
//   confirmed_fields 빈 목록 · provenance 표지 · payload에 reconciliation 0, 적용 뒤 승인은 따로(주 버튼), 직접 수정은 표지 0.
// - 보류 복원: 적용 evidence B · approved=false는 서버 값 그대로 B.
// 바깥 일은 공용 가짜 actions · 하네스(`test/fixtures/scan_review_board_fixture.dart`, 읽기만)가 받는다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_reconciliation_wire.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';
const _appliedPath =
    '../contracts/fixtures/student-reconciliation-applied-v1.json';
const _id = 'candidate-mika';
const _sha = '6f446755e551699a7e76ad412fe0ea5d74087f7b2d1432b8f4d4403a04fa970c';

dynamic _copy(Object? value) => jsonDecode(jsonEncode(value));

Map<String, dynamic> _case(String name) => _copy(
  (jsonDecode(File(_fixturePath).readAsStringSync()) as List).firstWhere(
    (item) => (item as Map)['case'] == name,
  ),
)['reconciliation'];

Map<String, dynamic> _appliedDetails(int index) =>
    _copy((jsonDecode(File(_appliedPath).readAsStringSync()) as List)[index]);

/// 'unique-missing-sibling-rank17' 사본의 proposal 하나를 바꾼 reconciliation.
Map<String, dynamic> _proposed({
  String field = 'relationship_ranks.10122',
  int? from,
  int to = 17,
  String method = 'exact_inverse',
  List<int>? solutions,
}) {
  final wire = _case('unique-missing-sibling-rank17');
  final row = (wire['proposals'] as List).single as Map;
  row['field'] = field;
  row['from'] = from;
  row['to'] = to;
  final receipt = row['receipt'] as Map;
  receipt['method'] = method;
  final values = solutions ?? [to];
  receipt['solution_values'] = values;
  receipt['solution_count'] = values.length;
  return wire;
}

/// review 하나짜리 reconciliation('outside-session-no-equation' 사본).
Map<String, dynamic> _reviewed(String reason, {List<int> values = const []}) {
  final wire = _case('outside-session-no-equation');
  final row = (wire['reviews'] as List).single as Map;
  row['reason'] = reason;
  row['candidate_values'] = values;
  return wire;
}

/// 다른 복장 행: 수영복(모름) · 드레스(보유, 랭크 30). 가족 이름 찾기용 자기 행도 둔다.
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

ScannerFieldEvidence _calc(String status) => ScannerFieldEvidence(
  field: 'student_stat_validation',
  status: status,
  source: 'student_stats_v1',
  confidence: 1,
  details: {
    'expected': {'MaxHP': 52480},
    'observed': {'MaxHP': 52480},
    'delta': {'MaxHP': 0},
    'relationship_contributions': _contributions,
  },
);

ScannerFieldEvidence _appliedEvidence(int index) => ScannerFieldEvidence(
  field: studentReconciliationEvidenceField,
  status: index == 0 ? 'inferred' : 'verified',
  source: studentReconciliationEvidenceSource,
  note: 'user applied reconciliation proposal',
  details: _appliedDetails(index),
);

Map<String, dynamic> _values({int level = 88}) => {
  ...scanReviewFixtureBase(),
  'level': level,
};

const _absent = Object();

ScannerCandidate _mika({
  int revision = 1,
  Object? reconciliation = _absent,
  Map<String, dynamic>? values,
  Map<String, dynamic>? provenance,
  String calc = 'suspicious',
  List<ScannerFieldEvidence> extra = const [],
  bool reviewRequired = true,
  bool approved = false,
}) => ScannerCandidate(
  id: _id,
  sessionId: 'review-session',
  generation: 1,
  revision: revision,
  kind: ScannerKind.student,
  payload: {
    'version': 1,
    'student_id': 'mika',
    'values': values ?? _values(),
    'provenance': ?provenance,
    if (!identical(reconciliation, _absent)) 'reconciliation': reconciliation,
  },
  evidence: [_calc(calc), ...extra],
  reviewRequired: reviewRequired,
  approved: approved,
);

Future<FakeScanReviewActions> _pump(
  WidgetTester tester,
  List<ScannerCandidate> candidates, {
  FakeScanReviewActions? actions,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = actions ?? FakeScanReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          // 같은 시험에서 다시 그릴 때 하네스 상태(후보 목록)를 새로 시작한다.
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

String _text(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      Text(:final data) => data ?? '',
      BaChip(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

/// 어느 줄 안의 글자 전부(Text · BaChip).
List<String> _textsIn(WidgetTester tester, Finder scope) => [
  for (final widget in tester.widgetList(
    find.descendant(of: scope, matching: find.byType(Text)),
  ))
    (widget as Text).data ?? '',
];

Finder get _applyButtons => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      ((widget.key as ValueKey<String>).value).startsWith(
        'scan-reconciliation-apply-',
      ),
);

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<TonalButton>(_key(key)).onPressed != null;

List<String> _receiptItems(WidgetTester tester, String field) {
  final info = tester.widget<InfoPopover>(
    _key('scan-reconciliation-receipt-$field'),
  );
  return (info.children.single as InfoPopoverList).items;
}

void main() {
  group('표시', () {
    testWidgets('reconciliation 없음 · not_applicable · 꼴 어긋남은 영역 0, 행은 그대로', (
      tester,
    ) async {
      for (final reconciliation in <Object?>[
        _absent,
        _case('no-family'),
        {'version': 1, 'status': 'proposed', 'proposals': [], 'extra': 1},
        {'version': 2, 'status': 'verified', 'proposals': [], 'reviews': []},
        'garbage',
      ]) {
        await _pump(tester, [_mika(reconciliation: reconciliation)]);
        expect(_key('scan-review-row-$_id'), findsOneWidget);
        expect(_key('scan-review-detail-header'), findsOneWidget);
        expect(_key('scan-reconciliation-panel'), findsNothing);
        expect(_key('scan-reconciliation-status'), findsNothing);
        expect(_key('scan-reconciliation-status-$_id'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('status 한 줄: verified · proposed · review_required', (
      tester,
    ) async {
      final expected = {
        'exact-family-no-edit': ('보정 대조 일치 — 바꿀 제안이 없습니다', '보정 일치'),
        'unique-missing-sibling-rank17': (
          '보정 제안 1건 — 적용하면 그 값으로 재검증합니다(등급 B)',
          '보정 제안 1건',
        ),
        'saturated-interval': (
          '보정 검토 필요 1건 — 직접 입력 또는 해당 학생 화면 스캔',
          '보정 검토 1건',
        ),
      };
      for (final MapEntry(key: name, value: (detail, row))
          in expected.entries) {
        await _pump(tester, [_mika(reconciliation: _case(name))]);
        expect(_text(tester, 'scan-reconciliation-status'), detail);
        expect(_text(tester, 'scan-reconciliation-status-$_id'), row);
      }
    });

    testWidgets('proposal: 칸 이름 · 전 → 후 · B · 적용 · 근거 (i)', (tester) async {
      await _pump(tester, [
        _mika(reconciliation: _case('unique-missing-sibling-rank17')),
      ]);
      const field = 'relationship_ranks.10122';
      final line = _key('scan-reconciliation-proposal-$field');
      expect(line, findsOneWidget);
      expect(
        _textsIn(tester, line),
        containsAllInOrder(['미카(수영복) 인연 랭크', '—', '→', '17']),
      );
      expect(_text(tester, 'scan-reconciliation-grade-$field'), 'B');
      expect(_key('scan-reconciliation-apply-$field'), findsOneWidget);
      expect(_enabled(tester, 'scan-reconciliation-apply-$field'), isTrue);
      final items = _receiptItems(tester, field);
      expect(items, [
        '방법: 계산 역산(유일해)',
        '가족: 미카 · 미카(수영복)',
        '탐색 범위: 0 ~ 100',
        '해: 17',
        '해 개수: 1',
        '관측 1개 · 방정식 1개(일치 1)',
        '허용오차 0',
      ]);
      // context_sha256 · 원 note · 경로 · 관측 참조는 그리지 않는다.
      for (final item in items) {
        expect(item.contains(_sha), isFalse);
        expect(item.contains('synthetic:'), isFalse);
        expect(item.contains('\\'), isFalse);
        expect(item.contains('/'), isFalse);
      }

      // (i)를 누르면 같은 본문이 열린다.
      await tester.tap(_key('scan-reconciliation-receipt-$field'));
      await tester.pumpAndSettle();
      expect(find.text('방법: 계산 역산(유일해)'), findsOneWidget);
      expect(find.textContaining(_sha), findsNothing);
    });

    testWidgets('bond_rank 칸 이름 · 다른 복장 0 = 보유하지 않음 · 직접 판독 74', (
      tester,
    ) async {
      await _pump(tester, [
        _mika(reconciliation: _proposed(field: 'bond_rank', from: 12, to: 23)),
      ]);
      expect(
        _textsIn(tester, _key('scan-reconciliation-proposal-bond_rank')),
        containsAllInOrder(['인연 랭크', '12', '→', '23']),
      );
      await _pump(tester, [
        _mika(
          reconciliation: _proposed(
            to: 0,
            method: 'direct_cross_scan',
            solutions: [],
          ),
        ),
      ]);
      expect(
        _textsIn(
          tester,
          _key('scan-reconciliation-proposal-relationship_ranks.10122'),
        ),
        containsAllInOrder(['미카(수영복) 인연 랭크', '—', '→', '보유하지 않음']),
      );
      expect(
        _key('scan-reconciliation-apply-relationship_ranks.10122'),
        findsOneWidget,
      );
      await _pump(tester, [
        _mika(reconciliation: _case('direct-exact74-not-inferred50')),
      ]);
      // 10059는 다른 복장 행이 아니라 자기 행 이름(미카)으로 찾는다.
      expect(
        _textsIn(
          tester,
          _key('scan-reconciliation-proposal-relationship_ranks.10059'),
        ),
        containsAllInOrder(['미카 인연 랭크', '—', '→', '74']),
      );
      expect(
        _key('scan-reconciliation-apply-relationship_ranks.10059'),
        findsOneWidget,
      );
      expect(
        _receiptItems(tester, 'relationship_ranks.10059'),
        contains('해: 50 ~ 100'),
      );
    });

    testWidgets('50 이상 역산 · [0,1] 역산 · 제약 검토 proposal은 적용 버튼 0', (
      tester,
    ) async {
      for (final reconciliation in [
        _proposed(to: 55),
        _proposed(to: 50, solutions: [for (var v = 50; v <= 100; v += 1) v]),
        _proposed(to: 0, solutions: [0, 1]),
        _proposed(to: 17, method: 'constraint_review'),
      ]) {
        await _pump(tester, [_mika(reconciliation: reconciliation)]);
        expect(
          _key('scan-reconciliation-proposal-relationship_ranks.10122'),
          findsOneWidget,
        );
        expect(_applyButtons, findsNothing);
        expect(
          _key('scan-reconciliation-noapply-relationship_ranks.10122'),
          findsOneWidget,
        );
      }
    });

    testWidgets('reviews: 11 reason 문구 · 적용 버튼 0 · 근거 (i)', (tester) async {
      for (final reason in StudentReconciliationReason.values) {
        final values = reason == StudentReconciliationReason.saturatedInterval
            ? [for (var v = 50; v <= 100; v += 1) v]
            : <int>[];
        await _pump(tester, [
          _mika(reconciliation: _reviewed(reason.wireName, values: values)),
        ]);
        final line = _key('scan-reconciliation-review-${reason.wireName}');
        expect(line, findsOneWidget, reason: reason.wireName);
        expect(
          _textsIn(tester, line),
          contains(scanReconciliationReasonText(reason)),
        );
        expect(_applyButtons, findsNothing);
        // R-88(CM 12-03 10:20 CF 2번): 다른 복장 review 줄에는 사용자가 답하는 단추 둘만 있다(전에는 0).
        expect(
          find.descendant(of: line, matching: find.byType(TonalButton)),
          findsNWidgets(2),
        );
        expect(_key('scan-alternate-unowned-10122'), findsOneWidget);
        expect(_key('scan-alternate-rank-10122'), findsOneWidget);
        expect(
          _key('scan-reconciliation-receipt-relationship_ranks.10122'),
          findsOneWidget,
        );
      }
      expect(
        scanReconciliationReasonText(
          StudentReconciliationReason.saturatedInterval,
        ),
        '50 이상 — 직접 입력 또는 해당 학생 화면 스캔',
      );
    });

    testWidgets('reviews: 50..100 구간 · [0,1] 문구(fixture)', (tester) async {
      await _pump(tester, [_mika(reconciliation: _case('saturated-interval'))]);
      expect(
        _textsIn(tester, _key('scan-reconciliation-review-saturated_interval')),
        contains('50 이상 — 직접 입력 또는 해당 학생 화면 스캔'),
      );
      expect(
        _receiptItems(tester, 'relationship_ranks.10122'),
        contains('후보 값: 50 ~ 100'),
      );
      await _pump(tester, [_mika(reconciliation: _case('unowned-or-rank1'))]);
      expect(
        _textsIn(tester, _key('scan-reconciliation-review-ambiguous')),
        contains('보유하지 않음 / 1 구분 불가'),
      );
      expect(_applyButtons, findsNothing);
    });

    testWidgets('폴백 카드와 함께면 각주 자리 한 줄(status + 첫 줄 + 외 n건), 넘침 0', (
      tester,
    ) async {
      final wire = _case('unique-missing-sibling-rank17');
      final second = _copy((wire['proposals'] as List).single) as Map;
      second['field'] = 'bond_rank';
      second['from'] = 20;
      second['to'] = 23;
      (second['receipt'] as Map)['solution_values'] = [23];
      (wire['proposals'] as List).add(second);
      await _pump(tester, [
        _mika(
          reconciliation: wire,
          extra: const [
            ScannerFieldEvidence(
              field: 'weapon_level_fallback',
              status: 'uncertain',
              source: 'weapon_panel_fallback',
              confidence: 0.61,
              details: {'crop_png_base64': scanReviewFixturePng},
            ),
          ],
        ),
      ]);
      expect(_key('scan-review-fallback'), findsOneWidget);
      expect(_key('scan-reconciliation-panel'), findsOneWidget);
      expect(_key('scan-reconciliation-status'), findsOneWidget);
      expect(
        _key('scan-reconciliation-apply-relationship_ranks.10122'),
        findsOneWidget,
      );
      expect(_text(tester, 'scan-reconciliation-more'), '외 1건');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '보류 복원: approved=false · 적용 evidence B는 B, 승인 evidence는 A(서버 값 그대로)',
      (tester) async {
        await _pump(tester, [
          _mika(
            reconciliation: _case('exact-family-no-edit'),
            extra: [_appliedEvidence(0)],
            provenance: {
              'relationship_ranks.10122': studentReconciliationMarker,
            },
          ),
        ]);
        const field = 'relationship_ranks.10122';
        expect(_key('scan-reconciliation-applied-$field'), findsOneWidget);
        expect(_text(tester, 'scan-reconciliation-grade-$field'), 'B');
        expect(
          _textsIn(tester, _key('scan-reconciliation-applied-$field')),
          contains('적용함 · 등급 B — 확정은 아래 적용에서 따로 승인합니다'),
        );
        await _pump(tester, [
          _mika(
            reconciliation: _case('exact-family-no-edit'),
            extra: [_appliedEvidence(1)],
          ),
        ]);
        expect(_text(tester, 'scan-reconciliation-grade-$field'), 'A');
      },
    );
  });

  group('적용 = 재검증, 승인과 분리', () {
    testWidgets(
      'bond_rank: values에 to · 표지 · confirmed 빈 목록 · reconciliation 0 → 승인은 주 버튼에서 따로',
      (tester) async {
        final fake = FakeScanReviewActions();
        fake.revalidateResult = (candidate) => _mika(
          revision: 2,
          reconciliation: _case('exact-family-no-edit'),
          values: {..._values(), 'bond_rank': 23},
          provenance: {'bond_rank': studentReconciliationMarker},
          calc: 'verified',
          extra: [
            ScannerFieldEvidence(
              field: studentReconciliationEvidenceField,
              status: 'inferred',
              source: studentReconciliationEvidenceSource,
              details: {
                ..._appliedDetails(0),
                'field': 'bond_rank',
                'from': 20,
                'to': 23,
              },
            ),
          ],
          reviewRequired: false,
        );
        await _pump(tester, [
          _mika(
            reconciliation: _proposed(field: 'bond_rank', from: 20, to: 23),
          ),
        ], actions: fake);
        await tester.tap(_key('scan-reconciliation-apply-bond_rank'));
        await tester.pumpAndSettle();

        expect(fake.calls, ['revalidate:$_id:1']);
        final payload = fake.lastRevalidatePayload!;
        expect(payload.containsKey('reconciliation'), isFalse);
        expect((payload['values'] as Map)['bond_rank'], 23);
        expect((payload['values'] as Map)['level'], 88);
        expect(payload['provenance'], {
          'bond_rank': studentReconciliationMarker,
        });
        expect(fake.lastConfirmedFields, isEmpty);
        expect(fake.lastRelationshipRanks, isNull);
        expect(fake.lastRelationshipUnownedIds, isNull);

        // 적용 뒤: 등급 B 유지 · 승인 전 문구, 승인은 아직 0.
        expect(_text(tester, 'scan-reconciliation-grade-bond_rank'), 'B');
        expect(
          _textsIn(tester, _key('scan-reconciliation-applied-bond_rank')),
          contains('적용함 · 등급 B — 확정은 아래 적용에서 따로 승인합니다'),
        );
        expect(
          _text(tester, 'scan-review-status'),
          '인연 랭크 제안을 넣고 재검증했습니다(등급 B). 확정은 아래 적용에서 따로 승인합니다.',
        );

        // 승인은 사용자가 주 버튼을 따로 눌러야 한다(별도 요청).
        await tester.tap(_key('scan-review-apply'));
        await tester.pumpAndSettle();
        expect(fake.calls, [
          'revalidate:$_id:1',
          'approve:$_id:2',
          'commit:$_id:$scanReviewFixtureRevision',
        ]);
      },
    );

    testWidgets('다른 복장 to>0: 처음 답 전체에서 그 칸만 · values 그대로 · 표지', (tester) async {
      final fake = await _pump(tester, [
        _mika(
          reconciliation: _case('unique-missing-sibling-rank17'),
          provenance: {'level': 'scan'},
        ),
      ]);
      await tester.tap(
        _key('scan-reconciliation-apply-relationship_ranks.10122'),
      );
      await tester.pumpAndSettle();
      expect(fake.calls, ['revalidate:$_id:1']);
      final payload = fake.lastRevalidatePayload!;
      expect(payload.containsKey('reconciliation'), isFalse);
      expect(payload['values'], _values());
      expect(payload['provenance'], {
        'level': 'scan',
        'relationship_ranks.10122': studentReconciliationMarker,
      });
      expect(fake.lastRelationshipRanks, {10200: 30, 10122: 17});
      expect(fake.lastRelationshipUnownedIds, isEmpty);
      expect(fake.lastConfirmedFields, isEmpty);
    });

    testWidgets("다른 복장 to=0: '보유하지 않음' 답(relationship_unowned_ids)", (
      tester,
    ) async {
      final fake = await _pump(tester, [
        _mika(
          reconciliation: _proposed(
            to: 0,
            method: 'direct_cross_scan',
            solutions: [],
          ),
        ),
      ]);
      await tester.tap(
        _key('scan-reconciliation-apply-relationship_ranks.10122'),
      );
      await tester.pumpAndSettle();
      expect(fake.calls, ['revalidate:$_id:1']);
      expect(fake.lastRelationshipRanks, {10200: 30});
      expect(fake.lastRelationshipUnownedIds, {10122});
      expect(
        (fake.lastRevalidatePayload!['provenance']
            as Map)['relationship_ranks.10122'],
        studentReconciliationMarker,
      );
      expect(fake.lastConfirmedFields, isEmpty);
    });

    testWidgets('편집 중에는 적용 버튼이 꺼진다', (tester) async {
      await _pump(tester, [
        _mika(reconciliation: _case('unique-missing-sibling-rank17')),
      ]);
      const apply = 'scan-reconciliation-apply-relationship_ranks.10122';
      expect(_enabled(tester, apply), isTrue);
      await tester.tap(_key('scan-review-fix-$_id'));
      await tester.pumpAndSettle();
      expect(_enabled(tester, apply), isFalse);
    });

    testWidgets('직접 수정 재검증: 표지 0 · reconciliation 0(일반 수정 경로)', (tester) async {
      final fake = await _pump(tester, [
        _mika(
          reconciliation: _proposed(field: 'bond_rank', from: 20, to: 23),
          provenance: {
            'bond_rank': studentReconciliationMarker,
            'level': 'scan',
          },
        ),
      ]);
      await tester.tap(_key('scan-review-fix-$_id'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: _key('scan-review-field-bond_rank'),
          matching: find.byType(EditableText),
        ),
        '23',
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-review-revalidate'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['revalidate:$_id:1']);
      final payload = fake.lastRevalidatePayload!;
      expect(payload.containsKey('reconciliation'), isFalse);
      expect((payload['values'] as Map)['bond_rank'], 23);
      expect(payload['provenance'], {'level': 'scan'});
      expect(
        (payload['provenance'] as Map).values,
        isNot(contains(studentReconciliationMarker)),
      );
      // 고친 칸은 화면 확인 필드로 간다(기존 규칙 그대로).
      expect(fake.lastConfirmedFields, {'bond_rank'});
    });

    testWidgets('일반 재검증 payload에도 reconciliation 0(고친 값 없음)', (tester) async {
      final fake = await _pump(tester, [
        _mika(reconciliation: _case('unique-missing-sibling-rank17')),
      ]);
      await tester.tap(_key('scan-review-fix-$_id'));
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-review-revalidate'));
      await tester.pumpAndSettle();
      expect(
        fake.lastRevalidatePayload!.containsKey('reconciliation'),
        isFalse,
      );
    });
  });
}
