// MFE1: 학생 검토 보드 고치기가 백엔드가 알린 누락 확정 필드를 빈 입력칸으로 보인다(XB 형제 실기 2026-11-09 19:04 ·
// 19:08 — 기본 아리스 후보가 전용무기 장착 · 레벨 50인데 weapon_star 값이 없어 고치기에 성급 칸이 없었다).
// 누락 목록은 백엔드 `student_stat_validation` 근거 details `dependencies`의 `candidate_field` key만 따른다
// (`backend/core/student_candidate_validation.py`). 프론트는 무기 적용 여부를 판단하지 않는다(사용자 결정 2026-11-09).
// 보드 바깥 일은 가짜 actions(`fixtures/scan_review_board_fixture.dart`)가 받는다. 가짜 시간만 쓴다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_review_logic.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _candidateId = 'c-mfe1';

Finder _key(String value) => find.byKey(ValueKey(value));

ScannerCandidate _candidate(
  List<ScannerFieldEvidence> evidence, {
  Map<String, dynamic> values = const {'level': 90},
}) => scanReviewCandidate(
  _candidateId,
  'noa',
  values,
  evidence: evidence,
  reviewRequired: true,
);

/// 계산 검증 근거 하나([dependencies]는 details에 그대로 넣는다).
ScannerFieldEvidence _validation(
  Object? dependencies, {
  String status = 'dependency_missing',
  String field = 'student_stat_validation',
}) => ScannerFieldEvidence(
  field: field,
  status: status,
  source: 'student_stats_v1',
  confidence: 0,
  details: {'dependencies': dependencies},
);

Map<String, dynamic> _field(String key) => {
  'kind': 'candidate_field',
  'key': key,
};

/// 아리스 자리(카탈로그는 fixture의 노아): 전용무기 장착 · 레벨 50, weapon_star 값 없음.
Map<String, dynamic> _equippedWithoutStar() =>
    Map<String, dynamic>.from(scanReviewFixtureBase())
      ..['weapon_state'] = 'weapon_equipped'
      ..['weapon_level'] = 50
      ..remove('weapon_star');

/// 무기 체계 없는 학생: weapon_star · weapon_level 값 없음.
Map<String, dynamic> _noWeaponSystem() =>
    Map<String, dynamic>.from(scanReviewFixtureBase())
      ..['weapon_state'] = 'no_weapon_system'
      ..remove('weapon_star')
      ..remove('weapon_level');

/// 새 학생(확정값 없음) 후보 하나를 보드에 띄우고 고치기를 연다.
Future<FakeScanReviewActions> _openFix(
  WidgetTester tester,
  ScannerCandidate candidate,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          actions: actions,
          candidates: [candidate],
          currentStudents: const {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-review-row-${candidate.id}'));
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-review-fix-${candidate.id}'));
  await tester.pumpAndSettle();
  return actions;
}

String _fieldText(WidgetTester tester, String field) => tester
    .widget<EditableText>(
      find.descendant(
        of: _key('scan-review-field-$field'),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

String _status(WidgetTester tester) =>
    tester.widget<Text>(_key('scan-review-status')).data ?? '';

Future<void> _type(WidgetTester tester, String field, String text) async {
  await tester.enterText(_key('scan-review-field-$field'), text);
  await tester.pumpAndSettle();
}

Future<void> _revalidate(WidgetTester tester) async {
  await tester.tap(_key('scan-review-revalidate'));
  await tester.pumpAndSettle();
}

void main() {
  group('① scanReviewMissingCandidateFields', () {
    test(
      'dependency_missing의 candidate_field weapon_star · weapon_level을 모은다',
      () {
        final candidate = _candidate([
          _validation([_field('weapon_star'), _field('weapon_level')]),
        ]);
        expect(scanReviewMissingCandidateFields(candidate), {
          'weapon_star',
          'weapon_level',
        });
      },
    );

    test('partial 상태의 candidate_field도 모은다', () {
      final candidate = _candidate([
        _validation([_field('level'), _field('equip1')], status: 'partial'),
      ]);
      expect(scanReviewMissingCandidateFields(candidate), {'level', 'equip1'});
    });

    test('다른 kind · 모르는 key · 잘못된 모양 · 다른 field 근거는 건너뛴다', () {
      final cases = <String, List<ScannerFieldEvidence>>{
        // 확정 필드 이름을 key로 가져도 kind가 다르면 모으지 않는다.
        'alternate_relationship': [
          _validation([
            {'kind': 'alternate_relationship', 'key': 'level'},
            {'kind': 'alternate_relationship', 'key': '10000'},
          ]),
        ],
        '모르는 key': [
          _validation([_field('memo'), _field('weapon_star_fallback')]),
        ],
        'key 없음': [
          _validation([
            {'kind': 'candidate_field'},
          ]),
        ],
        '빈 key': [
          _validation([_field('')]),
        ],
        '숫자 key': [
          _validation([
            {'kind': 'candidate_field', 'key': 5},
          ]),
        ],
        'kind 없음': [
          _validation([
            {'key': 'weapon_star'},
          ]),
        ],
        'Map이 아닌 줄': [
          _validation(['weapon_star', 3, null]),
        ],
        'dependencies가 List 아님': [
          _validation({'kind': 'candidate_field', 'key': 'weapon_star'}),
        ],
        'dependencies 없음': [_validation(null)],
        'details 없음': [
          const ScannerFieldEvidence(
            field: 'student_stat_validation',
            status: 'dependency_missing',
            source: 'student_stats_v1',
          ),
        ],
        '다른 field 근거': [
          _validation([_field('weapon_star')], field: 'weapon_state'),
        ],
      };
      for (final MapEntry(key: name, value: evidence) in cases.entries) {
        expect(
          scanReviewMissingCandidateFields(_candidate(evidence)),
          isEmpty,
          reason: name,
        );
      }
    });

    test('계산 검증 근거가 여럿이면 합친다(상태 무관)', () {
      final candidate = _candidate([
        _validation([_field('weapon_star')]),
        _validation([_field('bond_rank')], status: 'verified'),
        _validation([
          {'kind': 'alternate_relationship', 'key': '10000'},
        ]),
      ]);
      expect(scanReviewMissingCandidateFields(candidate), {
        'weapon_star',
        'bond_rank',
      });
    });
  });

  group('② scanStudentComparisonFields(missing:)', () {
    test('누락 key를 정렬된 결과에 넣는다', () {
      expect(
        scanStudentComparisonFields(
          current: const {'level': 80},
          scanned: const {'level': 90, 'student_star': 4},
          expected: const {},
          missing: const ['weapon_star', 'level'],
        ),
        ['level', 'student_star', 'weapon_star'],
      );
    });

    test('missing 생략 결과는 빈 missing과 같다', () {
      const current = {'level': 80};
      const scanned = {'level': 90, 'student_star': 5};
      const expected = {'MaxHP': 100};
      expect(
        scanStudentComparisonFields(
          current: current,
          scanned: scanned,
          expected: expected,
        ),
        scanStudentComparisonFields(
          current: current,
          scanned: scanned,
          expected: expected,
          missing: const [],
        ),
      );
    });
  });

  group('③ 고치기: 백엔드가 알린 누락 weapon_star', () {
    ScannerCandidate aris() => _candidate([
      _validation([_field('weapon_star')]),
    ], values: _equippedWithoutStar());

    testWidgets('빈 칸으로 보이고 4를 넣어 재검증하면 int 4 · 확인 필드로 간다', (tester) async {
      final actions = await _openFix(tester, aris());
      expect(_key('scan-review-field-weapon_star'), findsOneWidget);
      expect(_fieldText(tester, 'weapon_star'), isEmpty);
      await _type(tester, 'weapon_star', '4');
      expect(_status(tester), isEmpty);
      await _revalidate(tester);
      expect(actions.calls, ['revalidate:$_candidateId:1']);
      final values = actions.lastRevalidatePayload!['values'] as Map;
      expect(values['weapon_star'], isA<int>());
      expect(values['weapon_star'], 4);
      expect(values['weapon_state'], 'weapon_equipped');
      expect(values['weapon_level'], 50);
      expect(actions.lastConfirmedFields, contains('weapon_star'));
      expect(actions.lastConfirmedFields, {'weapon_star'});
      expect(tester.takeException(), isNull);
    });

    testWidgets("'x'를 넣으면 정수 오류 문구가 나오고 재검증 요청을 보내지 않는다", (tester) async {
      final actions = await _openFix(tester, aris());
      await _type(tester, 'weapon_star', 'x');
      expect(
        _status(tester),
        '${scanReviewFieldLabel('weapon_star')} 값은 정수여야 합니다.',
      );
      await _revalidate(tester);
      expect(actions.calls, isEmpty);
      expect(actions.lastRevalidatePayload, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('④ 고치기: 백엔드 목록에 없는 필드', () {
    testWidgets('no_weapon_system이고 weapon_star 누락 알림이 없으면 weapon_star 칸이 없다', (
      tester,
    ) async {
      await _openFix(
        tester,
        _candidate([
          _validation([
            _field('bond_rank'),
            {'kind': 'alternate_relationship', 'key': '10000'},
          ], status: 'partial'),
        ], values: _noWeaponSystem()),
      );
      expect(_key('scan-review-field-weapon_star'), findsNothing);
      expect(_key('scan-review-field-weapon_level'), findsNothing);
      expect(_key('scan-review-field-weapon_state'), findsOneWidget);
      expect(_key('scan-review-field-bond_rank'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
