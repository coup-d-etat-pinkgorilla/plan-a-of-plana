// S6F: 학생 후보 reconciliation strict 디코더(XB wire v1). 계약 fixture 두 JSON(`contracts/fixtures/
// student-reconciliation-v1.json` · `student-reconciliation-applied-v1.json`, 합성)의 모든 사례를 직접 읽어 통과를, 사례를
// 한 군데씩 바꾼 사본으로 거부를 본다. field 해석 두 꼴 · 그 밖 거부, 적용 버튼 규칙(method 기준), 요청 payload 빼기.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_reconciliation_wire.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';
const _appliedPath =
    '../contracts/fixtures/student-reconciliation-applied-v1.json';

List<Map<String, dynamic>> _cases(String path) => [
  for (final item in jsonDecode(File(path).readAsStringSync()) as List)
    Map<String, dynamic>.from(item as Map),
];

/// JSON 깊은 사본(바꿔도 fixture 원본이 그대로).
dynamic _copy(Object? value) => jsonDecode(jsonEncode(value));

Map<String, dynamic> _case(String name) => _copy(
  _cases(_fixturePath).firstWhere((item) => item['case'] == name),
)['reconciliation'];

Map<String, dynamic> _applied(int index) =>
    _copy(_cases(_appliedPath)[index]) as Map<String, dynamic>;

/// fixture 사례의 첫 receipt(proposal 또는 review).
Map<String, dynamic> _receiptOf(Map<String, dynamic> reconciliation) {
  final proposals = reconciliation['proposals'] as List;
  final rows = proposals.isNotEmpty
      ? proposals
      : reconciliation['reviews'] as List;
  return (rows.first as Map)['receipt'] as Map<String, dynamic>;
}

ScannerCandidate _candidate(
  Map<String, dynamic> payload, {
  List<ScannerFieldEvidence> evidence = const [],
  ScannerKind kind = ScannerKind.student,
}) => ScannerCandidate(
  id: 'candidate-mika',
  sessionId: 'session-1',
  generation: 1,
  revision: 1,
  kind: kind,
  payload: payload,
  evidence: evidence,
  reviewRequired: true,
  approved: false,
);

void main() {
  group('계약 fixture 통과', () {
    test('reconciliation fixture 10 사례가 모두 strict로 읽힌다', () {
      final cases = _cases(_fixturePath);
      expect(cases, hasLength(10));
      for (final item in cases) {
        final wire = item['reconciliation'];
        final decoded = StudentReconciliation.tryParse(wire);
        expect(decoded, isNotNull, reason: '${item['case']}');
        expect(
          decoded!.status.wireName,
          (wire as Map)['status'],
          reason: '${item['case']}',
        );
        expect(
          decoded.proposals,
          hasLength((wire['proposals'] as List).length),
        );
        expect(decoded.reviews, hasLength((wire['reviews'] as List).length));
      }
    });

    test('사례별 값: 유일 역산 17 · 직접 74 · 구간 · [0,1] · reason', () {
      final unique = StudentReconciliation.fromWire(
        _case('unique-missing-sibling-rank17'),
      );
      final proposal = unique.proposals.single;
      expect(
        proposal.field.kind,
        StudentReconciliationFieldKind.relationshipRank,
      );
      expect(proposal.field.studentNumber, 10122);
      expect(proposal.field.wireName, 'relationship_ranks.10122');
      expect(proposal.from, isNull);
      expect(proposal.to, 17);
      expect(proposal.grade, StudentReconciliationGrade.b);
      expect(proposal.receipt.method, StudentReconciliationMethod.exactInverse);
      expect(proposal.receipt.familyIds, [10059, 10122]);
      expect(proposal.receipt.solutionValues, [17]);
      expect(proposal.receipt.solutionCount, 1);
      expect(proposal.applicable, isTrue);

      final direct = StudentReconciliation.fromWire(
        _case('direct-exact74-not-inferred50'),
      ).proposals.single;
      expect(direct.to, 74);
      expect(
        direct.receipt.method,
        StudentReconciliationMethod.directCrossScan,
      );
      // 사용자 결정(method 기준): 직접 판독값은 50 이상이어도 적용 버튼이 있다.
      expect(direct.applicable, isTrue);

      final reasons = {
        'saturated-interval': StudentReconciliationReason.saturatedInterval,
        'unowned-or-rank1': StudentReconciliationReason.ambiguous,
        'outside-session-no-equation':
            StudentReconciliationReason.missingDirect,
        'equation-no-exact-solution':
            StudentReconciliationReason.noExactSolution,
        'direct18-vs-equation17': StudentReconciliationReason.equationConflict,
        'duplicate-direct-disagrees':
            StudentReconciliationReason.directConflict,
      };
      for (final MapEntry(key: name, value: reason) in reasons.entries) {
        final decoded = StudentReconciliation.fromWire(_case(name));
        expect(decoded.status, StudentReconciliationStatus.reviewRequired);
        expect(decoded.proposals, isEmpty);
        expect(decoded.reviews.single.reason, reason, reason: name);
      }
      expect(
        StudentReconciliation.fromWire(
          _case('saturated-interval'),
        ).reviews.single.candidateValues,
        [for (var value = 50; value <= 100; value += 1) value],
      );
      expect(
        StudentReconciliation.fromWire(
          _case('unowned-or-rank1'),
        ).reviews.single.candidateValues,
        [0, 1],
      );
      expect(
        StudentReconciliation.fromWire(
          _case('outside-session-no-equation'),
        ).reviews.single.receipt.solutionCount,
        isNull,
      );
    });

    test('적용 evidence fixture 2 사례(applied B · approved A)가 읽힌다', () {
      final cases = _cases(_appliedPath);
      expect(cases, hasLength(2));
      final applied = StudentReconciliationApplied.fromWire(cases[0]);
      expect(applied.stage, StudentReconciliationStage.applied);
      expect(applied.grade, StudentReconciliationGrade.b);
      expect(applied.field.wireName, 'relationship_ranks.10122');
      expect(applied.to, 17);
      final approved = StudentReconciliationApplied.fromWire(cases[1]);
      expect(approved.stage, StudentReconciliationStage.approved);
      expect(approved.grade, StudentReconciliationGrade.a);
    });
  });

  group('거부(제안 영역만 숨김 — tryParse null, 예외 없음)', () {
    final mutations = <String, void Function(Map<String, dynamic> wire)>{
      '모르는 최상위 키': (wire) => wire['note'] = 'x',
      '빠진 최상위 키': (wire) => wire.remove('reviews'),
      'version 2': (wire) => wire['version'] = 2,
      'version 문자열': (wire) => wire['version'] = '1',
      '모르는 status': (wire) => wire['status'] = 'applied',
      'proposal grade A': (wire) =>
          (wire['proposals'] as List).first['grade'] = 'A',
      'proposal to 101': (wire) =>
          (wire['proposals'] as List).first['to'] = 101,
      'proposal to 소수': (wire) =>
          (wire['proposals'] as List).first['to'] = 17.0,
      'proposal from -1': (wire) =>
          (wire['proposals'] as List).first['from'] = -1,
      'proposal 모르는 키': (wire) =>
          (wire['proposals'] as List).first['note'] = 'x',
      'field student_id(S7 전)': (wire) =>
          (wire['proposals'] as List).first['field'] = 'student_id',
      'field relationship_ranks.0': (wire) =>
          (wire['proposals'] as List).first['field'] = 'relationship_ranks.0',
      'field relationship_ranks.01': (wire) =>
          (wire['proposals'] as List).first['field'] = 'relationship_ranks.01',
      'bond_rank to 0': (wire) {
        final proposal = (wire['proposals'] as List).first as Map;
        proposal['field'] = 'bond_rank';
        proposal['to'] = 0;
      },
      'receipt 모르는 키(note)': (wire) => _receiptOf(wire)['note'] = 'x',
      'receipt 빠진 키': (wire) => _receiptOf(wire).remove('equations'),
      '모르는 method': (wire) => _receiptOf(wire)['method'] = 'guess',
      'domain 바뀜': (wire) => (_receiptOf(wire)['domain'] as List).removeLast(),
      'tolerance 2': (wire) => _receiptOf(wire)['tolerance'] = 2,
      'context_sha256 대문자': (wire) =>
          _receiptOf(wire)['context_sha256'] = 'A' * 64,
      'family_ids 빈 목록': (wire) => _receiptOf(wire)['family_ids'] = [],
      'family_ids 0': (wire) => _receiptOf(wire)['family_ids'] = [0],
      'solution_values 중복': (wire) =>
          _receiptOf(wire)['solution_values'] = [17, 17],
      'solution_count 102': (wire) => _receiptOf(wire)['solution_count'] = 102,
      'observation 모르는 field': (wire) =>
          ((_receiptOf(wire)['observations'] as List).first as Map)['field'] =
              'nickname',
      'observation confidence 1.5': (wire) =>
          ((_receiptOf(wire)['observations'] as List).first
                  as Map)['confidence'] =
              1.5,
      'observation 모르는 value 문자열': (wire) =>
          ((_receiptOf(wire)['observations'] as List).first as Map)['value'] =
              'C:\\Users\\someone',
      'equation 모르는 축': (wire) =>
          (((_receiptOf(wire)['equations'] as List).first as Map)['expected']
                  as Map)['Speed'] =
              1,
      'equation matches 문자열': (wire) =>
          ((_receiptOf(wire)['equations'] as List).first as Map)['matches'] =
              'true',
      'proposed인데 제안 0': (wire) => wire['proposals'] = [],
      'proposed인데 review 있음': (wire) => wire['reviews'] = [
        {
          'field': 'bond_rank',
          'reason': 'ambiguous',
          'candidate_values': [1, 2],
          'receipt': _copy(_receiptOf(wire)),
        },
      ],
      'proposals 101개': (wire) => wire['proposals'] = [
        for (var index = 0; index < 101; index += 1)
          _copy((wire['proposals'] as List).first),
      ],
    };
    for (final MapEntry(key: name, value: mutate) in mutations.entries) {
      test(name, () {
        final wire = _case('unique-missing-sibling-rank17');
        expect(StudentReconciliation.tryParse(wire), isNotNull);
        mutate(wire);
        expect(StudentReconciliation.tryParse(wire), isNull);
        expect(
          () => StudentReconciliation.fromWire(wire),
          throwsFormatException,
        );
      });
    }

    test(
      'status별 배열 조건(verified · not_applicable 제안 · review 0, review_required review ≥1)',
      () {
        final verified = _case('exact-family-no-edit');
        verified['proposals'] = _case(
          'unique-missing-sibling-rank17',
        )['proposals'];
        expect(StudentReconciliation.tryParse(verified), isNull);
        final review = _case('saturated-interval');
        review['reviews'] = [];
        expect(StudentReconciliation.tryParse(review), isNull);
        final unknownReason = _case('saturated-interval');
        ((unknownReason['reviews'] as List).first as Map)['reason'] = 'guess';
        expect(StudentReconciliation.tryParse(unknownReason), isNull);
        final outOfRange = _case('saturated-interval');
        ((outOfRange['reviews'] as List).first as Map)['candidate_values'] = [
          101,
        ];
        expect(StudentReconciliation.tryParse(outOfRange), isNull);
      },
    );

    test('객체가 아닌 값 · null도 예외 없이 null', () {
      for (final wire in <Object?>[
        null,
        1,
        'x',
        <dynamic>[],
        <String, dynamic>{},
      ]) {
        expect(StudentReconciliation.tryParse(wire), isNull);
        expect(StudentReconciliationApplied.tryParse(wire), isNull);
      }
    });

    test('적용 evidence 거부: 단계 · 등급 엇갈림 · 모르는 키 · bond_rank 0', () {
      final mismatchA = _applied(0)..['grade'] = 'A';
      final mismatchB = _applied(1)..['grade'] = 'B';
      final extra = _applied(0)..['note'] = 'user applied';
      final bond = _applied(0)
        ..['field'] = 'bond_rank'
        ..['to'] = 0;
      final stage = _applied(0)..['stage'] = 'proposed';
      for (final wire in [mismatchA, mismatchB, extra, bond, stage]) {
        expect(StudentReconciliationApplied.tryParse(wire), isNull);
      }
      expect(StudentReconciliationApplied.tryParse(_applied(0)), isNotNull);
    });
  });

  group('field 해석 한 곳', () {
    test('두 꼴만 받는다', () {
      expect(
        StudentReconciliationField.parse('bond_rank'),
        StudentReconciliationField.bondRank,
      );
      final relationship = StudentReconciliationField.parse(
        'relationship_ranks.10122',
      );
      expect(
        relationship?.kind,
        StudentReconciliationFieldKind.relationshipRank,
      );
      expect(relationship?.studentNumber, 10122);
      for (final wire in <Object?>[
        'student_id',
        'bond_rank ',
        'relationship_ranks.',
        'relationship_ranks.abc',
        'relationship_ranks.-3',
        'relationship_ranks.0',
        'relationship_ranks.10122.1',
        'relationship_ranks.99999999999999999999999',
        'level',
        7,
        null,
      ]) {
        expect(StudentReconciliationField.parse(wire), isNull, reason: '$wire');
      }
    });
  });

  group('적용 버튼 규칙(사용자 결정 — method 기준)', () {
    StudentReconciliationProposal proposal({
      required String method,
      required int to,
      required List<int> solutions,
      String field = 'relationship_ranks.10122',
    }) {
      final wire = _case('unique-missing-sibling-rank17');
      final row = (wire['proposals'] as List).first as Map;
      row['field'] = field;
      row['to'] = to;
      final receipt = row['receipt'] as Map;
      receipt['method'] = method;
      receipt['solution_values'] = solutions;
      receipt['solution_count'] = solutions.length;
      return StudentReconciliation.fromWire(wire).proposals.single;
    }

    test('exact_inverse: 유일해 · 50 미만만', () {
      expect(
        proposal(method: 'exact_inverse', to: 17, solutions: [17]).applicable,
        isTrue,
      );
      expect(
        proposal(method: 'exact_inverse', to: 0, solutions: [0]).applicable,
        isTrue,
      );
      expect(
        proposal(
          method: 'exact_inverse',
          to: 17,
          solutions: [17, 18],
        ).applicable,
        isFalse,
      );
      expect(
        proposal(method: 'exact_inverse', to: 0, solutions: [0, 1]).applicable,
        isFalse,
      );
      expect(
        proposal(method: 'exact_inverse', to: 55, solutions: [55]).applicable,
        isFalse,
      );
      expect(
        proposal(
          method: 'exact_inverse',
          to: 50,
          solutions: [for (var v = 50; v <= 100; v += 1) v],
        ).applicable,
        isFalse,
      );
      expect(
        proposal(
          method: 'exact_inverse',
          to: 23,
          solutions: [23],
          field: 'bond_rank',
        ).applicable,
        isTrue,
      );
    });

    test('direct_cross_scan은 허용, constraint_review는 버튼 0', () {
      expect(
        proposal(
          method: 'direct_cross_scan',
          to: 74,
          solutions: [for (var v = 50; v <= 100; v += 1) v],
        ).applicable,
        isTrue,
      );
      expect(
        proposal(method: 'direct_cross_scan', to: 0, solutions: []).applicable,
        isTrue,
      );
      expect(
        proposal(
          method: 'constraint_review',
          to: 17,
          solutions: [17],
        ).applicable,
        isFalse,
      );
    });
  });

  group('후보 · 요청 helper', () {
    test('키가 없거나 꼴이 어긋나면 null, 학생 후보만', () {
      expect(
        studentReconciliationOf(
          _candidate({'version': 1, 'student_id': 'mika', 'values': {}}),
        ),
        isNull,
      );
      expect(
        studentReconciliationOf(
          _candidate({
            'version': 1,
            'student_id': 'mika',
            'values': {},
            'reconciliation': {'version': 9},
          }),
        ),
        isNull,
      );
      final payload = {
        'version': 1,
        'student_id': 'mika',
        'values': <String, dynamic>{},
        'reconciliation': _case('unique-missing-sibling-rank17'),
      };
      expect(
        studentReconciliationOf(_candidate(payload))?.status,
        StudentReconciliationStatus.proposed,
      );
      expect(
        studentReconciliationOf(
          _candidate(payload, kind: ScannerKind.inventory),
        ),
        isNull,
      );
    });

    test('적용 evidence는 field · source가 맞고 details가 strict일 때만', () {
      final details = _applied(0);
      final candidate = _candidate(
        {'version': 1, 'student_id': 'mika', 'values': {}},
        evidence: [
          ScannerFieldEvidence(
            field: studentReconciliationEvidenceField,
            status: 'inferred',
            source: studentReconciliationEvidenceSource,
            details: details,
          ),
          ScannerFieldEvidence(
            field: studentReconciliationEvidenceField,
            status: 'inferred',
            source: 'other_source',
            details: details,
          ),
          ScannerFieldEvidence(
            field: studentReconciliationEvidenceField,
            status: 'inferred',
            source: studentReconciliationEvidenceSource,
            details: {...details, 'grade': 'A'},
          ),
        ],
      );
      final applied = studentReconciliationAppliedOf(candidate);
      expect(applied, hasLength(1));
      expect(applied.single.grade, StudentReconciliationGrade.b);
    });

    test('요청 payload에서 reconciliation만 빼고 원본은 그대로', () {
      final payload = <String, dynamic>{
        'version': 1,
        'student_id': 'mika',
        'values': {'bond_rank': 74},
        'provenance': {'bond_rank': 'scan'},
        'reconciliation': _case('unique-missing-sibling-rank17'),
      };
      final request = studentReviewRequestPayload(payload);
      expect(request.containsKey('reconciliation'), isFalse);
      expect(request['values'], {'bond_rank': 74});
      expect(request['provenance'], {'bond_rank': 'scan'});
      expect(payload.containsKey('reconciliation'), isTrue);
    });

    test('표지 정리: 고친 칸의 표지만 뺀다', () {
      final provenance = {
        'bond_rank': studentReconciliationMarker,
        'relationship_ranks.10122': studentReconciliationMarker,
        'level': 'scan',
      };
      expect(
        studentProvenanceWithoutMarkers(provenance, {'bond_rank', 'level'}),
        {
          'relationship_ranks.10122': studentReconciliationMarker,
          'level': 'scan',
        },
      );
      expect(studentProvenanceWithoutMarkers(null, {'bond_rank'}), isNull);
    });
  });
}
