// X2AC: 알파-1.2 사용자 실기 R7(2026-11-01, 사용자 결정 "스캔 검토 화면" · "입력 칸 + '없음' 선택") —
// contracts/scanner-relationship-review-v1(XB `933a5e94d`) 소비.
// - 고치기의 다른 복장 줄 = `kind == alternate` 행 전부(ownership 무관): 이름 `display_name`(없으면 카탈로그), 랭크 칸
//   (hint '인연 랭크 1~100') + '보유하지 않음' 토글(켜면 칸 비활성 · 빈 표시), 처음 값은 ownership · rank에서.
// - 보내기: 이 후보에서 줄을 건드렸으면 review(approve:false)에 `relationship_ranks` + `relationship_unowned_ids`를 함께,
//   안 건드렸으면 둘 다 없음. 잘못된 랭크는 요청 0 + 행 오류. 행에 없는 id 0. 승인(approve:true)에는 두 칸 없음.
// - wire: 실제 [ScannerProtocolClient]가 보낸 JSON(가짜 프로세스)을 비교한다.
// - Mock(계약 꼴 행만): 모름 → dependency_missing, 랭크 → verified, 미보유 → 시나리오(기본 verified · suspicious), 두 칸 같은
//   id → invalid_payload. 복원 보드: 랭크 → 재검증 → 적용 실제 누름, 미보유 suspicious → 적용 꺼짐, 고친 뒤 다시 보류 = 새
//   revision · 새 key defer, 다시 열면 넣은 답.
// 행 모양은 debug/xb_r7_r5_20261101/artifacts/wire-examples.json과 같고 이름은 시험용 가짜 이름이다. 실제 시간 대기 없음.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/skew_controls.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_review_board_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_review_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _revalidateReason = 'edited_and_revalidated_in_scan_page';

// ---- 행 모양(wire-examples.json의 네 모양, 이름은 가짜) ----

Map<String, dynamic> _current({int? rank = 74, bool applied = true}) => {
  'kind': 'current',
  'student_id': 'mika',
  'display_name': '시험 학생',
  'schaledb_id': 10059,
  'rank': rank,
  'owned': true,
  'ownership': 'owned',
  'confirmed_record': false,
  'applied': applied,
  'modifier': applied
      ? {
          'flat': {'AttackPower': 182, 'MaxHP': 1825},
          'coefficient_basis_points': <String, int>{},
          'separated_flat': <String, int>{},
        }
      : null,
};

Map<String, dynamic> _alternate({
  int id = 10122,
  String? name = '시험 다른 복장',
  String studentId = 'x2ac_alt',
  Object? ownership = 'unknown',
  int? rank,
  bool confirmedRecord = false,
}) => {
  'kind': 'alternate',
  'student_id': studentId,
  'display_name': ?name,
  'schaledb_id': id,
  'rank': rank,
  'owned': ownership == 'owned',
  'ownership': ?ownership,
  'confirmed_record': confirmedRecord,
  'applied': ownership == 'owned',
  'modifier': null,
};

/// 계산 검증 근거(행 [rows]). `dependency_missing`이면 [missing] id를 dependency로 둔다.
ScannerFieldEvidence _stat(
  List<Map<String, dynamic>> rows, {
  String status = 'dependency_missing',
  List<int> missing = const [10122],
}) => ScannerFieldEvidence(
  field: 'student_stat_validation',
  status: status,
  source: 'student_stats_v1',
  confidence: status == 'verified' ? 1.0 : 0.0,
  details: {
    'dependencies': [
      if (status == 'dependency_missing')
        for (final id in missing)
          {'kind': 'alternate_relationship', 'key': '$id'},
    ],
    'relationship_contributions': rows,
  },
);

/// 네 모양: unknown(dependency_missing) · owned(verified) · unowned(suspicious) · early_return(현재 학생도 rank null).
final _shapes = <String, List<Map<String, dynamic>>>{
  'unknown': [_current(), _alternate()],
  'owned': [_current(), _alternate(ownership: 'owned', rank: 41)],
  'unowned': [_current(), _alternate(ownership: 'unowned')],
  'early_return': [_current(rank: null, applied: false), _alternate()],
};

// ---- 실제 protocol client의 요청 JSON(가짜 프로세스) ----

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

Map<String, dynamic> _candidateWire({int revision = 5}) => {
  'candidate_id': 'c1',
  'session_id': 's1',
  'generation': 1,
  'revision': revision,
  'scan_kind': 'student',
  'payload': {
    'version': 1,
    'student_id': 'mika',
    'values': {'level': 80},
  },
  'evidence': <dynamic>[],
  'review_required': true,
  'approved': false,
  'audit': <dynamic>[],
};

/// [call]이 보낸 요청의 payload(정해진 후보 응답으로 답한다).
Future<Map<String, dynamic>> _sentPayload(
  Future<Object?> Function(ScannerProtocolClient scanner) call,
) async {
  final process = _FakeProcess();
  final transport = PlanningProtocolClient(() async => process);
  final scanner = ScannerProtocolClient(transport);
  await transport.start();
  final future = call(scanner);
  final request = jsonDecode(process.writes.last) as Map<String, dynamic>;
  process.respond(request, {'candidate': _candidateWire()});
  await future;
  await scanner.dispose();
  await transport.dispose();
  return Map<String, dynamic>.from(request['payload'] as Map);
}

const _wireSession = ScannerSession(
  id: 's1',
  generation: 1,
  kind: ScannerKind.student,
);

ScannerCandidate _wireCandidate() =>
    ScannerCandidate.fromWire(_candidateWire(revision: 4));

/// 보드가 넘긴 두 칸을 실제 직렬화로 바꾼 JSON(둘 다 null이면 `{}`).
String _answerJson(Map<int, int>? ranks, Set<int>? unowned) =>
    jsonEncode(scannerRelationshipAnswerWire(ranks, unowned));

// ---- 보드(가짜 actions) ----

ScannerCandidate _boardCandidate(
  List<Map<String, dynamic>> rows, {
  String id = 'c-x',
  int revision = 1,
  String status = 'dependency_missing',
}) => scanReviewCandidate(
  id,
  'mika',
  {'level': 80},
  revision: revision,
  reviewRequired: true,
  evidence: [_stat(rows, status: status)],
);

Future<(FakeScanReviewActions, GlobalKey<ScanReviewBoardHarnessState>)>
_pumpBoard(
  WidgetTester tester,
  List<ScannerCandidate> candidates, {
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanReviewActions();
  final key = GlobalKey<ScanReviewBoardHarnessState>();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          key: key,
          actions: actions,
          candidates: candidates,
          currentStudents: const {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (actions, key);
}

Finder _key(String value) => find.byKey(ValueKey(value));

TextField _rankField(WidgetTester tester, String candidateId, int id) =>
    tester.widget<TextField>(
      find.descendant(
        of: _key('scan-review-alt-rank-$candidateId-$id'),
        matching: find.byType(TextField),
      ),
    );

String _rankText(WidgetTester tester, String candidateId, int id) =>
    _rankField(tester, candidateId, id).controller!.text;

bool _unowned(WidgetTester tester, String candidateId, int id) => tester
    .widget<SkewToggleChip>(_key('scan-review-alt-unowned-$candidateId-$id'))
    .selected;

Future<void> _fix(WidgetTester tester, String candidateId) async {
  await tester.tap(_key('scan-review-fix-$candidateId'));
  await tester.pumpAndSettle();
}

Future<void> _toggleUnowned(
  WidgetTester tester,
  String candidateId,
  int id,
) async {
  final toggle = _key('scan-review-alt-unowned-$candidateId-$id');
  await tester.ensureVisible(toggle);
  await tester.pumpAndSettle();
  await tester.tap(toggle);
  await tester.pumpAndSettle();
}

Future<void> _enterRank(
  WidgetTester tester,
  String candidateId,
  int id,
  String text,
) async {
  await tester.enterText(_key('scan-review-alt-rank-$candidateId-$id'), text);
  await tester.pumpAndSettle();
}

Future<void> _tapRevalidate(WidgetTester tester) async {
  await tester.tap(_key('scan-review-revalidate'));
  await tester.pumpAndSettle();
}

String _statusText(WidgetTester tester) =>
    tester.widget<Text>(_key('scan-review-status')).data ?? '';

// ---- Mock 흐름(스캔 탭 · 복원 보드) ----

/// 보낸 review · defer를 적는 Mock(동작은 Mock 그대로).
class _X2acService extends MockAppService {
  _X2acService({super.scannerUnownedRelationshipOutcome})
    : super(fullStudentCatalog: true);

  final List<
    ({
      String candidateId,
      bool approve,
      String reason,
      String answers,
      bool relationshipMethod,
    })
  >
  reviews = [];
  final List<({String candidateId, int revision, int expected, String key})>
  defers = [];
  final List<String> commits = [];

  @override
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
  }) {
    reviews.add((
      candidateId: candidate.id,
      approve: approve,
      reason: reason,
      answers: _answerJson(relationshipRanks, null),
      relationshipMethod: false,
    ));
    return super.reviewScannerCandidate(
      session,
      candidate,
      payload,
      approve: approve,
      reason: reason,
      relationshipRanks: relationshipRanks,
      confirmedFields: confirmedFields,
    );
  }

  @override
  Future<ScannerCandidate> reviewScannerCandidateRelationships(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    required Map<int, int> relationshipRanks,
    required Set<int> relationshipUnownedIds,
    Set<String>? confirmedFields,
  }) {
    reviews.add((
      candidateId: candidate.id,
      approve: approve,
      reason: reason,
      answers: _answerJson(relationshipRanks, relationshipUnownedIds),
      relationshipMethod: true,
    ));
    return super.reviewScannerCandidateRelationships(
      session,
      candidate,
      payload,
      approve: approve,
      reason: reason,
      relationshipRanks: relationshipRanks,
      relationshipUnownedIds: relationshipUnownedIds,
      confirmedFields: confirmedFields,
    );
  }

  @override
  Future<ScannerDeferResult> deferScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) {
    defers.add((
      candidateId: candidate.id,
      revision: candidate.revision,
      expected: expectedRepositoryRevision,
      key: idempotencyKey,
    ));
    return super.deferScannerCandidate(
      session,
      candidate,
      profileId: profileId,
      expectedRepositoryRevision: expectedRepositoryRevision,
      idempotencyKey: idempotencyKey,
    );
  }

  @override
  Future<Map<String, dynamic>> commitScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) {
    commits.add(candidate.id);
    return super.commitScannerCandidate(
      session,
      candidate,
      profileId: profileId,
      expectedRepositoryRevision: expectedRepositoryRevision,
      idempotencyKey: idempotencyKey,
    );
  }
}

Future<RepositoryProfile> _selected(MockAppService service) async {
  final profiles = await service.listProfiles();
  return profiles.firstWhere(
    (profile) => profile.selected,
    orElse: () => profiles.first,
  );
}

/// 앱이 읽기 전에 Mock 검토 대기에 `seed-alt` 한 명을 저장한다(보류 → 앱 종료와 같은 상태): 확정값과 레벨이 다르고, 계산
/// 검증이 모르는 다른 복장 10122 때문에 멈췄다(사용자 신고 꼴).
Future<void> _seedPending(_X2acService service) async {
  final profile = await _selected(service);
  final state = await service.loadRepositoryState(profile.id);
  final student = ([
    for (final student in state.students)
      if (student.values['level'] is int) student,
  ]..sort((a, b) => a.studentId.compareTo(b.studentId))).first;
  final level = student.values['level'] as int;
  const session = ScannerSession(
    id: 'x2ac-seed',
    generation: 78,
    kind: ScannerKind.student,
  );
  await service.deferScannerCandidate(
    session,
    ScannerCandidate(
      id: 'seed-alt',
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.student,
      payload: {
        'version': 1,
        'student_id': student.studentId,
        'values': {'level': level >= 90 ? level - 1 : level + 1},
      },
      evidence: [
        _stat([_current(), _alternate()]),
      ],
      reviewRequired: true,
      approved: false,
    ),
    profileId: profile.id,
    expectedRepositoryRevision: state.revision,
    idempotencyKey: 'x2ac-seed',
  );
  service.defers.clear();
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pumpAndSettle();
}

/// 셸을 띄우고 창을 연결하지 않은 채 스캔 탭 → `검토 대기 N명` → 복원 보드 → seed-alt 고르기.
Future<ScanSessionController> _openRestored(
  WidgetTester tester,
  MockAppService service,
) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await _settle(tester);
  final controller = tester
      .widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false))
      .controller;
  await tester.tap(_key('scan-pick-pending-review'));
  await _settle(tester);
  await tester.tap(_key('scan-review-row-seed-alt'));
  await tester.pumpAndSettle();
  return controller;
}

bool _applyEnabled(WidgetTester tester) =>
    switch (tester.widget(_key('scan-review-apply'))) {
      TonalButton(:final onPressed) => onPressed != null,
      RailButton(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $widget'),
    };

String? _reason(WidgetTester tester) {
  final finder = _key('scan-review-apply-reason');
  return finder.evaluate().isEmpty ? null : tester.widget<Text>(finder).data;
}

void main() {
  group('rows (pure)', () {
    test('four wire shapes: every alternate row, initial answer', () {
      final expected = {
        'unknown': (ScanAlternateOwnership.unknown, '', false),
        'owned': (ScanAlternateOwnership.owned, '41', false),
        'unowned': (ScanAlternateOwnership.unowned, '', true),
        'early_return': (ScanAlternateOwnership.unknown, '', false),
      };
      for (final MapEntry(key: shape, value: rows) in _shapes.entries) {
        final alternates = rows.where(scanStudentIsAlternate).toList();
        expect(alternates, hasLength(1), reason: shape);
        final row = alternates.single;
        final (ownership, rank, unowned) = expected[shape]!;
        expect(scanStudentAlternateOwnership(row), ownership, reason: shape);
        final initial = scanStudentAlternateInitialAnswer(row);
        expect(initial.rank, rank, reason: shape);
        expect(initial.unowned, unowned, reason: shape);
        expect(scanStudentAlternateDisplayName(row), '시험 다른 복장');
        expect(scanStudentAlternateConfirmedRecord(row), isFalse);
        expect(scanStudentAlternateId(row), 10122);
        // 옛 판정은 owned 행만 — 고치기는 이제 쓰지 않는다.
        expect(scanStudentIsOwnedAlternate(row), shape == 'owned');
      }
    });

    test('unknown ownership value, missing display name, old rows', () {
      expect(
        scanStudentAlternateOwnership(_alternate(ownership: 'maybe')),
        ScanAlternateOwnership.unknown,
      );
      expect(
        scanStudentAlternateOwnership(_alternate(ownership: 3)),
        ScanAlternateOwnership.unknown,
      );
      expect(scanStudentAlternateDisplayName(_alternate(name: null)), isNull);
      expect(scanStudentAlternateDisplayName(_alternate(name: '  ')), isNull);
      // `ownership` 키가 없는 옛 행: owned true만 owned, owned false는 모름(미보유로 추론하지 않는다).
      final oldOwned = {
        'kind': 'alternate',
        'schaledb_id': 10031,
        'rank': 10,
        'owned': true,
      };
      final oldNotOwned = {
        'kind': 'alternate',
        'schaledb_id': 10031,
        'rank': null,
        'owned': false,
      };
      expect(
        scanStudentAlternateOwnership(oldOwned),
        ScanAlternateOwnership.owned,
      );
      expect(scanStudentAlternateInitialAnswer(oldOwned).rank, '10');
      expect(
        scanStudentAlternateOwnership(oldNotOwned),
        ScanAlternateOwnership.unknown,
      );
      // owned인데 rank가 정수가 아니면 빈 칸.
      expect(
        scanStudentAlternateInitialAnswer(
          _alternate(ownership: 'owned', rank: null),
        ).rank,
        '',
      );
    });

    test('answers: only rows of this list, invalid ranks give null', () {
      final rows = [
        _current(),
        _alternate(),
        _alternate(id: 10148, ownership: 'owned', rank: 12),
        _alternate(id: 10200, ownership: 'unowned'),
      ];
      ScanRelationshipAnswers? answers(Map<int, String> ranks) =>
          scanStudentRelationshipAnswers(
            rows,
            rankOf: (row) => ranks[scanStudentAlternateId(row)] ?? '',
            unownedOf: (row) => scanStudentAlternateId(row) == 10200,
          );
      final some = answers({10122: '41', 10148: ' 12 ', 999: '7'})!;
      expect(some.ranks, {10122: 41, 10148: 12});
      expect(some.unownedIds, {10200});
      final empty = answers(const {})!;
      expect(empty.ranks, isEmpty);
      expect(empty.unownedIds, {10200});
      for (final bad in ['0', '101', 'abc', '4.5']) {
        expect(answers({10122: bad}), isNull, reason: bad);
      }
    });
  });

  group('wire (real ScannerProtocolClient JSON)', () {
    test('review with relationships sends both fields, ids sorted', () async {
      final ranked = await _sentPayload(
        (scanner) => scanner.reviewScannerCandidateRelationships(
          _wireSession,
          _wireCandidate(),
          const {'values': <String, dynamic>{}},
          approve: false,
          reason: _revalidateReason,
          relationshipRanks: const {10122: 41},
          relationshipUnownedIds: const {},
        ),
      );
      expect(ranked['relationship_ranks'], {'10122': 41});
      expect(ranked['relationship_unowned_ids'], <int>[]);
      expect(ranked['approve'], isFalse);
      expect(ranked.containsKey('relationship_inputs'), isFalse);

      final unowned = await _sentPayload(
        (scanner) => scanner.reviewScannerCandidateRelationships(
          _wireSession,
          _wireCandidate(),
          const {'values': <String, dynamic>{}},
          approve: false,
          reason: _revalidateReason,
          relationshipRanks: const {},
          relationshipUnownedIds: const {10148, 10122},
        ),
      );
      expect(unowned['relationship_ranks'], <String, int>{});
      expect(unowned['relationship_unowned_ids'], [10122, 10148]);
    });

    test(
      'old review: no unowned key, ranks as before (empty map too)',
      () async {
        final none = await _sentPayload(
          (scanner) => scanner.reviewScannerCandidate(
            _wireSession,
            _wireCandidate(),
            const {'values': <String, dynamic>{}},
            approve: true,
            reason: 'applied_in_scan_page',
          ),
        );
        expect(none.containsKey('relationship_ranks'), isFalse);
        expect(none.containsKey('relationship_unowned_ids'), isFalse);
        final empty = await _sentPayload(
          (scanner) => scanner.reviewScannerCandidate(
            _wireSession,
            _wireCandidate(),
            const {'values': <String, dynamic>{}},
            approve: false,
            reason: _revalidateReason,
            relationshipRanks: const {},
          ),
        );
        expect(empty['relationship_ranks'], <String, int>{});
        expect(empty.containsKey('relationship_unowned_ids'), isFalse);
      },
    );

    test('revalidate with relationships, and without', () async {
      final both = await _sentPayload(
        (scanner) => scanner.revalidateScannerCandidateRelationships(
          _wireSession,
          _wireCandidate(),
          relationshipRanks: const {10148: 3},
          relationshipUnownedIds: const {10122},
        ),
      );
      expect(both['expected_candidate_revision'], 4);
      expect(both['relationship_ranks'], {'10148': 3});
      expect(both['relationship_unowned_ids'], [10122]);
      final plain = await _sentPayload(
        (scanner) =>
            scanner.revalidateScannerCandidate(_wireSession, _wireCandidate()),
      );
      expect(plain.containsKey('relationship_ranks'), isFalse);
      expect(plain.containsKey('relationship_unowned_ids'), isFalse);
    });
  });

  group('board lines and send rule', () {
    for (final MapEntry(key: shape, value: rows) in _shapes.entries) {
      testWidgets('$shape row: line, initial value, toggle, field state', (
        tester,
      ) async {
        await _pumpBoard(tester, [_boardCandidate(rows)]);
        await _fix(tester, 'c-x');
        expect(
          find.text('시험 다른 복장 · 다른 복장 인연 랭크'),
          findsOneWidget,
          reason: '이름은 행 display_name',
        );
        final field = _rankField(tester, 'c-x', 10122);
        expect(field.decoration!.hintText, '인연 랭크 1~100');
        final unowned = shape == 'unowned';
        expect(_unowned(tester, 'c-x', 10122), unowned);
        expect(field.enabled, !unowned);
        expect(_rankText(tester, 'c-x', 10122), shape == 'owned' ? '41' : '');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('no display name → catalog name; unknown ownership is drawn', (
      tester,
    ) async {
      await _pumpBoard(tester, [
        _boardCandidate([
          _current(),
          _alternate(name: null, studentId: 'shun_swimsuit'),
          _alternate(id: 10148, name: '시험 다른 복장 둘', ownership: 'later'),
        ]),
      ]);
      await _fix(tester, 'c-x');
      expect(find.text('슌(수영복) · 다른 복장 인연 랭크'), findsOneWidget);
      expect(find.text('시험 다른 복장 둘 · 다른 복장 인연 랭크'), findsOneWidget);
      expect(_rankText(tester, 'c-x', 10148), '');
      expect(_unowned(tester, 'c-x', 10148), isFalse);
      final label = tester.widget<Text>(find.text('시험 다른 복장 둘 · 다른 복장 인연 랭크'));
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
    });

    testWidgets('1280×720: two lines with long names do not overflow', (
      tester,
    ) async {
      await _pumpBoard(tester, [
        _boardCandidate([
          _current(),
          _alternate(name: '아주 긴 시험 다른 복장 이름 (수영복 · 새해 · 무장)'),
          _alternate(id: 10148, ownership: 'unowned'),
        ]),
      ], size: const Size(1280, 720));
      await _fix(tester, 'c-x');
      await _toggleUnowned(tester, 'c-x', 10122);
      expect(_unowned(tester, 'c-x', 10122), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('untouched: neither field is sent', (tester) async {
      final (actions, _) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['owned']!),
      ]);
      await _fix(tester, 'c-x');
      await _tapRevalidate(tester);
      expect(actions.calls, ['revalidate:c-x:1']);
      expect(actions.lastRelationshipRanks, isNull);
      expect(actions.lastRelationshipUnownedIds, isNull);
      expect(
        _answerJson(
          actions.lastRelationshipRanks,
          actions.lastRelationshipUnownedIds,
        ),
        '{}',
      );
    });

    testWidgets('rank only → {"10122":41} + []', (tester) async {
      final (actions, _) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['unknown']!),
      ]);
      await _fix(tester, 'c-x');
      await _enterRank(tester, 'c-x', 10122, '41');
      await _tapRevalidate(tester);
      expect(actions.calls, ['revalidate:c-x:1']);
      expect(
        _answerJson(
          actions.lastRelationshipRanks,
          actions.lastRelationshipUnownedIds,
        ),
        '{"relationship_ranks":{"10122":41},"relationship_unowned_ids":[]}',
      );
    });

    testWidgets('toggle only → {} + [10122]; toggle on disables and empties', (
      tester,
    ) async {
      final (actions, _) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['owned']!),
      ]);
      await _fix(tester, 'c-x');
      expect(_rankText(tester, 'c-x', 10122), '41');
      await _toggleUnowned(tester, 'c-x', 10122);
      expect(_unowned(tester, 'c-x', 10122), isTrue);
      expect(_rankField(tester, 'c-x', 10122).enabled, isFalse);
      expect(_rankText(tester, 'c-x', 10122), '');
      await _tapRevalidate(tester);
      expect(
        _answerJson(
          actions.lastRelationshipRanks,
          actions.lastRelationshipUnownedIds,
        ),
        '{"relationship_ranks":{},"relationship_unowned_ids":[10122]}',
      );
    });

    testWidgets('clearing every line → {} + [] (back to profile context)', (
      tester,
    ) async {
      final (actions, _) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['owned']!),
      ]);
      await _fix(tester, 'c-x');
      await _enterRank(tester, 'c-x', 10122, '');
      await _tapRevalidate(tester);
      expect(
        _answerJson(
          actions.lastRelationshipRanks,
          actions.lastRelationshipUnownedIds,
        ),
        '{"relationship_ranks":{},"relationship_unowned_ids":[]}',
      );
    });

    testWidgets('a rank and not-owned never coexist', (tester) async {
      final (actions, _) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['unknown']!),
      ]);
      await _fix(tester, 'c-x');
      await _enterRank(tester, 'c-x', 10122, '41');
      expect(_unowned(tester, 'c-x', 10122), isFalse);
      // 켜면 랭크가 지워진다.
      await _toggleUnowned(tester, 'c-x', 10122);
      expect(_rankText(tester, 'c-x', 10122), '');
      // 끄고 랭크를 넣으면 토글은 꺼진 채다.
      await _toggleUnowned(tester, 'c-x', 10122);
      expect(_unowned(tester, 'c-x', 10122), isFalse);
      expect(_rankField(tester, 'c-x', 10122).enabled, isTrue);
      expect(_rankText(tester, 'c-x', 10122), '');
      await _enterRank(tester, 'c-x', 10122, '9');
      expect(_unowned(tester, 'c-x', 10122), isFalse);
      await _tapRevalidate(tester);
      expect(
        _answerJson(
          actions.lastRelationshipRanks,
          actions.lastRelationshipUnownedIds,
        ),
        '{"relationship_ranks":{"10122":9},"relationship_unowned_ids":[]}',
      );
    });

    testWidgets(
      'an unowned row starts on; turning it off and typing a rank sends the rank',
      (tester) async {
        final (actions, _) = await _pumpBoard(tester, [
          _boardCandidate(_shapes['unowned']!, status: 'suspicious'),
        ]);
        await _fix(tester, 'c-x');
        expect(_unowned(tester, 'c-x', 10122), isTrue);
        await _toggleUnowned(tester, 'c-x', 10122);
        await _enterRank(tester, 'c-x', 10122, '41');
        await _tapRevalidate(tester);
        expect(
          _answerJson(
            actions.lastRelationshipRanks,
            actions.lastRelationshipUnownedIds,
          ),
          '{"relationship_ranks":{"10122":41},"relationship_unowned_ids":[]}',
        );
      },
    );

    for (final bad in ['0', '101', 'abc']) {
      testWidgets('invalid rank "$bad" → no request, row error', (
        tester,
      ) async {
        final (actions, _) = await _pumpBoard(tester, [
          _boardCandidate(_shapes['unknown']!),
        ]);
        await _fix(tester, 'c-x');
        await _enterRank(tester, 'c-x', 10122, bad);
        await _tapRevalidate(tester);
        expect(actions.calls, isEmpty);
        expect(
          _statusText(tester),
          '다른 복장 인연 랭크는 1~100으로 입력하거나 보유하지 않음을 고르세요.',
        );
        expect(scanReviewAlternateRankError, _statusText(tester));
      });
    }

    testWidgets(
      'several lines: untouched lines keep their initial answer, ids sorted',
      (tester) async {
        final (actions, _) = await _pumpBoard(tester, [
          _boardCandidate([
            _current(),
            _alternate(id: 10200),
            _alternate(id: 10148, ownership: 'owned', rank: 12),
            _alternate(id: 10122),
          ]),
        ]);
        await _fix(tester, 'c-x');
        await _toggleUnowned(tester, 'c-x', 10200);
        await _toggleUnowned(tester, 'c-x', 10122);
        await _tapRevalidate(tester);
        expect(
          _answerJson(
            actions.lastRelationshipRanks,
            actions.lastRelationshipUnownedIds,
          ),
          '{"relationship_ranks":{"10148":12},'
          '"relationship_unowned_ids":[10122,10200]}',
        );
      },
    );

    testWidgets('after the student identity changes, old ids are not sent', (
      tester,
    ) async {
      final (actions, harness) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['unknown']!),
      ]);
      await _fix(tester, 'c-x');
      await _enterRank(tester, 'c-x', 10122, '41');
      // 새 revision이 다른 학생(다른 복장 10300)으로 왔다 — 옛 입력은 버린다.
      harness.currentState!.replace(
        _boardCandidate([
          _current(),
          _alternate(id: 10300, name: '시험 바뀐 다른 복장'),
        ], revision: 2),
      );
      await tester.pumpAndSettle();
      await _fix(tester, 'c-x');
      expect(_key('scan-review-alt-rank-c-x-10122'), findsNothing);
      // 건드리지 않고 재검증: 두 칸 없음.
      await _tapRevalidate(tester);
      expect(actions.calls, ['revalidate:c-x:2']);
      expect(actions.lastRelationshipRanks, isNull);
      expect(actions.lastRelationshipUnownedIds, isNull);
      // 새 줄을 건드리면 새 id만.
      await _fix(tester, 'c-x');
      await _toggleUnowned(tester, 'c-x', 10300);
      await _tapRevalidate(tester);
      expect(
        _answerJson(
          actions.lastRelationshipRanks,
          actions.lastRelationshipUnownedIds,
        ),
        '{"relationship_ranks":{},"relationship_unowned_ids":[10300]}',
      );
    });

    testWidgets('a new revision re-reads the initial values from the rows', (
      tester,
    ) async {
      final (_, harness) = await _pumpBoard(tester, [
        _boardCandidate(_shapes['unknown']!),
      ]);
      await _fix(tester, 'c-x');
      expect(_rankText(tester, 'c-x', 10122), '');
      harness.currentState!.replace(
        _boardCandidate(_shapes['owned']!, revision: 2, status: 'verified'),
      );
      await tester.pumpAndSettle();
      await _fix(tester, 'c-x');
      expect(_rankText(tester, 'c-x', 10122), '41');
    });
  });

  group('Mock (contract rows only)', () {
    const session = ScannerSession(
      id: 'mock-x2ac',
      generation: 1,
      kind: ScannerKind.student,
    );
    ScannerCandidate candidate(List<Map<String, dynamic>> rows) =>
        ScannerCandidate(
          id: 'm1',
          sessionId: session.id,
          generation: 1,
          revision: 1,
          kind: ScannerKind.student,
          payload: const {
            'version': 1,
            'student_id': 'mika',
            'values': {'level': 80},
          },
          evidence: [_stat(rows)],
          reviewRequired: true,
          approved: false,
        );
    ScannerFieldEvidence statOf(ScannerCandidate candidate) => candidate
        .evidence
        .singleWhere((item) => item.field == 'student_stat_validation');

    Future<ScannerCandidate> revalidate(
      MockAppService service,
      ScannerCandidate target, {
      Map<int, int>? ranks,
      Set<int>? unowned,
    }) => unowned == null
        ? service.reviewScannerCandidate(
            session,
            target,
            target.payload,
            approve: false,
            reason: _revalidateReason,
            relationshipRanks: ranks,
          )
        : service.reviewScannerCandidateRelationships(
            session,
            target,
            target.payload,
            approve: false,
            reason: _revalidateReason,
            relationshipRanks: ranks ?? const {},
            relationshipUnownedIds: unowned,
          );

    test('unknown stays dependency_missing, a rank verifies', () async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final start = candidate(_shapes['unknown']!);
      final still = await revalidate(service, start);
      expect(statOf(still).status, 'dependency_missing');
      expect(still.reviewRequired, isTrue);
      final ranked = await revalidate(
        service,
        still,
        ranks: const {10122: 41},
        unowned: const {},
      );
      expect(statOf(ranked).status, 'verified');
      expect(ranked.reviewRequired, isFalse);
      final row = scanStudentRelationshipContributions(
        ranked,
      ).singleWhere(scanStudentIsAlternate);
      expect(row['ownership'], 'owned');
      expect(row['rank'], 41);
      // 답 없이 다시 재검증하면 앞 답이 남는다(계약: 두 칸 없음 = 보존).
      final kept = await revalidate(service, ranked);
      expect(statOf(kept).status, 'verified');
      // {} + [] = 되돌림 → 다시 모름.
      final cleared = await revalidate(
        service,
        kept,
        ranks: const {},
        unowned: const {},
      );
      expect(statOf(cleared).status, 'dependency_missing');
    });

    test('unowned: verified by default, suspicious scenario', () async {
      for (final (outcome, status) in [
        (MockUnownedRelationshipOutcome.verified, 'verified'),
        (MockUnownedRelationshipOutcome.suspicious, 'suspicious'),
      ]) {
        final service = MockAppService(
          scannerUnownedRelationshipOutcome: outcome,
        );
        addTearDown(service.dispose);
        final revised = await revalidate(
          service,
          candidate(_shapes['unknown']!),
          unowned: const {10122},
        );
        expect(statOf(revised).status, status, reason: '$outcome');
        expect(
          scanStudentRelationshipContributions(
            revised,
          ).singleWhere(scanStudentIsAlternate)['ownership'],
          'unowned',
        );
      }
    });

    test(
      'same id in both fields, unrelated id, bad rank → invalid_payload',
      () async {
        final service = MockAppService();
        addTearDown(service.dispose);
        final start = candidate(_shapes['unknown']!);
        Matcher invalid() => throwsA(
          isA<BackendRemoteException>().having(
            (error) => error.code,
            'code',
            'invalid_payload',
          ),
        );
        await expectLater(
          revalidate(
            service,
            start,
            ranks: const {10122: 41},
            unowned: const {10122},
          ),
          invalid(),
        );
        await expectLater(
          revalidate(service, start, ranks: const {999: 41}, unowned: const {}),
          invalid(),
        );
        await expectLater(
          revalidate(
            service,
            start,
            ranks: const {10122: 0},
            unowned: const {},
          ),
          invalid(),
        );
      },
    );

    test('default Mock rows (no ownership key) behave as before', () async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final old = ScannerCandidate(
        id: 'm2',
        sessionId: session.id,
        generation: 1,
        revision: 1,
        kind: ScannerKind.student,
        payload: const {
          'version': 1,
          'student_id': 'aru',
          'values': {'level': 90},
        },
        evidence: const [
          ScannerFieldEvidence(
            field: 'student_stat_validation',
            status: 'dependency_missing',
            source: 'student_stats_v1',
            details: {
              'relationship_contributions': [
                {
                  'kind': 'alternate',
                  'student_id': 'aru_new_year',
                  'schaledb_id': 10031,
                  'rank': 10,
                  'owned': true,
                },
              ],
            },
          ),
        ],
        reviewRequired: true,
        approved: false,
      );
      final revised = await revalidate(service, old, ranks: const {10031: 10});
      expect(statOf(revised).status, 'verified');
      expect(statOf(revised).source, 'user_review');
      expect(revised.reviewRequired, isFalse);
    });
  });

  group('restored board (Mock flow)', () {
    testWidgets(
      'rank → revalidate → verified → apply pressed: commit, queue shrinks',
      (tester) async {
        final service = _X2acService();
        addTearDown(service.dispose);
        await _seedPending(service);
        final controller = await _openRestored(tester, service);
        final profileId = controller.profile!.id;
        expect(controller.pendingReviewCount, 1);
        expect(_applyEnabled(tester), isFalse);
        expect(
          _reason(tester),
          '고치기에서 다른 복장 인연 랭크를 입력하거나 보유하지 않음을 고른 뒤 재검증하세요',
        );
        await _fix(tester, 'seed-alt');
        await _enterRank(tester, 'seed-alt', 10122, '41');
        await tester.tap(_key('scan-review-revalidate'));
        await _settle(tester);
        final sent = service.reviews.single;
        expect(sent.relationshipMethod, isTrue);
        expect(sent.approve, isFalse);
        expect(sent.reason, _revalidateReason);
        expect(
          sent.answers,
          '{"relationship_ranks":{"10122":41},"relationship_unowned_ids":[]}',
        );
        expect(_applyEnabled(tester), isTrue);
        expect(_reason(tester), isNull);

        await tester.tap(_key('scan-review-apply'));
        await _settle(tester);
        final approval = service.reviews.last;
        expect(approval.approve, isTrue);
        expect(approval.relationshipMethod, isFalse, reason: '승인에는 두 칸 없음');
        expect(approval.answers, '{}');
        expect(service.commits, ['seed-alt']);
        expect(service.debugPendingReviewIds(profileId), isEmpty);
        expect(controller.pendingReviewCount, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('not owned with a suspicious outcome keeps apply off', (
      tester,
    ) async {
      final service = _X2acService(
        scannerUnownedRelationshipOutcome:
            MockUnownedRelationshipOutcome.suspicious,
      );
      addTearDown(service.dispose);
      await _seedPending(service);
      await _openRestored(tester, service);
      await _fix(tester, 'seed-alt');
      await _toggleUnowned(tester, 'seed-alt', 10122);
      await tester.tap(_key('scan-review-revalidate'));
      await _settle(tester);
      expect(
        service.reviews.single.answers,
        '{"relationship_ranks":{},"relationship_unowned_ids":[10122]}',
      );
      expect(_applyEnabled(tester), isFalse);
      expect(_reason(tester), startsWith('재검증을 통과하지 못했습니다'));
      expect(service.commits, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'hold after a fix re-defers with the new revision and a new key; same revision is not resent',
      (tester) async {
        final service = _X2acService();
        addTearDown(service.dispose);
        await _seedPending(service);
        final controller = await _openRestored(tester, service);
        final profileId = controller.profile!.id;
        final restored = controller.candidates['seed-alt']!;

        // 복원 그대로(고치지 않음): 이미 저장 — 요청 0.
        await tester.tap(_key('scan-review-detail-hold'));
        await _settle(tester);
        expect(service.defers, isEmpty);
        expect(_statusText(tester), contains('이미 검토 대기에 저장되어 있습니다'));

        await _fix(tester, 'seed-alt');
        await _enterRank(tester, 'seed-alt', 10122, '41');
        await tester.tap(_key('scan-review-revalidate'));
        await _settle(tester);
        final revised = controller.candidates['seed-alt']!;
        expect(revised.revision, restored.revision + 1);
        final repositoryRevision = controller.repositoryRevision!;

        await tester.tap(_key('scan-review-row-seed-alt'));
        await tester.pumpAndSettle();
        await tester.tap(_key('scan-review-detail-hold'));
        await _settle(tester);
        expect(service.defers, hasLength(1));
        final defer = service.defers.single;
        expect(defer.candidateId, 'seed-alt');
        expect(defer.revision, revised.revision);
        expect(defer.expected, repositoryRevision);
        expect(defer.key, isNot('x2ac-seed'));
        expect(defer.key, contains('-${revised.revision}-'));

        // 같은 revision 다시 보류: 요청 0 + 안내.
        await tester.tap(_key('scan-review-row-seed-alt'));
        await tester.pumpAndSettle();
        await tester.tap(_key('scan-review-detail-hold'));
        await _settle(tester);
        expect(service.defers, hasLength(1));
        expect(_statusText(tester), contains('이미 검토 대기에 저장되어 있습니다'));

        // 다시 열면(새 복원 세션) 행이 넣은 답으로 온다.
        final again = await service.pendingScannerReview(profileId);
        final row = scanStudentRelationshipContributions(
          again.candidates.single,
        ).singleWhere(scanStudentIsAlternate);
        expect(row['ownership'], 'owned');
        expect(row['rank'], 41);
        expect(scanStudentAlternateInitialAnswer(row), (
          rank: '41',
          unowned: false,
        ));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a re-deferred not-owned answer comes back as not owned', (
      tester,
    ) async {
      final service = _X2acService();
      addTearDown(service.dispose);
      await _seedPending(service);
      final controller = await _openRestored(tester, service);
      await _fix(tester, 'seed-alt');
      await _toggleUnowned(tester, 'seed-alt', 10122);
      await tester.tap(_key('scan-review-revalidate'));
      await _settle(tester);
      await tester.tap(_key('scan-review-row-seed-alt'));
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-review-detail-hold'));
      await _settle(tester);
      expect(service.defers, hasLength(1));
      final again = await service.pendingScannerReview(controller.profile!.id);
      final row = scanStudentRelationshipContributions(
        again.candidates.single,
      ).singleWhere(scanStudentIsAlternate);
      expect(row['ownership'], 'unowned');
      expect(scanStudentAlternateInitialAnswer(row), (rank: '', unowned: true));
    });
  });
}
