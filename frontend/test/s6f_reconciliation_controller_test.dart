// S6F: 스캔 세션 컨트롤러의 reconciliation 요청 · 형제 갱신(XB wire v1, CF 대조 2026-11-04 09:40).
// - 요청 빼기: 재검증 · 다른 복장 답 · 승인 · 폐기 review의 candidate_payload에 reconciliation 0.
// - 적용(approve:false · confirmed_fields 빈 목록 · 표지)과 승인(approve:true)은 다른 요청 — 한 요청에 둘 0.
// - 형제 갱신: 가족 문맥 세션의 재검증 응답 뒤 snapshot 1회 → 형제 revision · 제안 갱신, 응답보다 낡은 snapshot으로 덮지
//   않음, candidate_revision_conflict → 문구 + snapshot 다시 읽기, snapshot 실패 → 행 오류(화면 유지), 가족 문맥이 없는
//   세션은 snapshot 0(기존 호출 수 그대로).
// - 진단 내보내기: fixture payload(reconciliation receipt) · 적용 evidence를 넣어도 경로 · 이미지 키 0.
// 가짜 서비스는 Mock을 감싸 세션 시작 · 이벤트 · snapshot · review만 바꾼다(실제 시간 대기 0).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart'
    show BackendRemoteException;
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_reconciliation_wire.dart';
import 'package:ba_planner_v7/services/student_scan_diagnostic.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';
const _appliedPath =
    '../contracts/fixtures/student-reconciliation-applied-v1.json';

dynamic _copy(Object? value) => jsonDecode(jsonEncode(value));

Map<String, dynamic> _case(String name) => _copy(
  (jsonDecode(File(_fixturePath).readAsStringSync()) as List).firstWhere(
    (item) => (item as Map)['case'] == name,
  ),
)['reconciliation'];

/// 받은 review 요청 하나.
typedef _Review = ({
  String candidateId,
  int revision,
  bool approve,
  Map<String, dynamic> payload,
  Map<int, int>? ranks,
  Set<int>? unowned,
  Set<String>? confirmed,
});

class _S6fService extends MockAppService {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  ScannerSession? session;
  var _sequence = 0;
  final List<_Review> reviews = [];
  var snapshots = 0;

  /// snapshot이 돌려줄 후보(부를 때마다 읽는다). null이면 빈 목록.
  List<ScannerCandidate> Function()? snapshotCandidates;
  Object? snapshotError;
  Object? reviewError;

  /// review 응답(없으면 같은 payload로 revision + 1).
  ScannerCandidate Function(
    ScannerCandidate candidate,
    Map<String, dynamic> payload,
    bool approve,
  )?
  reviewResult;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async => session = ScannerSession(
    id: 's6f-session',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
  );

  void emit(ScannerEventKind kind, Map<String, dynamic> payload) {
    final session = this.session!;
    _sequence += 1;
    events.add(
      ScannerEvent(
        sessionId: session.id,
        generation: session.generation,
        sequence: _sequence,
        kind: session.kind,
        eventKind: kind,
        payload: payload,
      ),
    );
  }

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(ScannerSession session) async {
    snapshots += 1;
    final error = snapshotError;
    if (error != null) throw error;
    return ScannerSessionSnapshot(
      sessionId: session.id,
      generation: session.generation,
      kind: ScannerKind.student,
      lastSequence: _sequence,
      terminal: 'completed',
      events: const [],
      candidates: snapshotCandidates?.call() ?? const [],
    );
  }

  Future<ScannerCandidate> _review(
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    Map<int, int>? ranks,
    Set<int>? unowned,
    Set<String>? confirmed,
  }) async {
    reviews.add((
      candidateId: candidate.id,
      revision: candidate.revision,
      approve: approve,
      payload: Map<String, dynamic>.from(payload),
      ranks: ranks,
      unowned: unowned,
      confirmed: confirmed,
    ));
    final error = reviewError;
    if (error != null) throw error;
    final decide = reviewResult;
    return decide != null
        ? decide(candidate, payload, approve)
        : _revised(candidate, candidate.revision + 1, payload: payload);
  }

  @override
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
  }) => _review(
    candidate,
    payload,
    approve: approve,
    ranks: relationshipRanks,
    confirmed: confirmedFields,
  );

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
  }) => _review(
    candidate,
    payload,
    approve: approve,
    ranks: relationshipRanks,
    unowned: relationshipUnownedIds,
    confirmed: confirmedFields,
  );

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _NoDock implements WindowDockService {
  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async =>
      const ScanDockPlacement(
        side: 'right',
        width: 270,
        height: 720,
        gameResized: false,
      );

  @override
  Future<void> restore() async {}
}

ScannerCandidate _student(
  String id,
  String studentId, {
  int revision = 1,
  Object? reconciliation,
  Map<String, dynamic>? provenance,
  List<ScannerFieldEvidence> extra = const [],
  bool approved = false,
}) => ScannerCandidate(
  id: id,
  sessionId: 's6f-session',
  generation: 1,
  revision: revision,
  kind: ScannerKind.student,
  payload: {
    'version': 1,
    'student_id': studentId,
    'values': {'level': 90, 'bond_rank': 20},
    'provenance': ?provenance,
    'reconciliation': ?reconciliation,
  },
  evidence: [
    const ScannerFieldEvidence(
      field: 'student_stat_validation',
      status: 'dependency_missing',
      source: 'student_stats_v1',
    ),
    ...extra,
  ],
  reviewRequired: true,
  approved: approved,
);

ScannerCandidate _revised(
  ScannerCandidate candidate,
  int revision, {
  Map<String, dynamic>? payload,
  bool? approved,
}) => ScannerCandidate(
  id: candidate.id,
  sessionId: candidate.sessionId,
  generation: candidate.generation,
  revision: revision,
  kind: candidate.kind,
  payload: payload ?? candidate.payload,
  evidence: candidate.evidence,
  reviewRequired: candidate.reviewRequired,
  approved: approved ?? candidate.approved,
);

Map<String, dynamic> _wire(ScannerCandidate candidate) => {
  'candidate_id': candidate.id,
  'session_id': candidate.sessionId,
  'generation': candidate.generation,
  'revision': candidate.revision,
  'scan_kind': 'student',
  'payload': _copy(candidate.payload),
  'evidence': [
    for (final item in candidate.evidence)
      {
        'field': item.field,
        'status': item.status,
        'source': item.source,
        'confidence': item.confidence,
        'note': item.note,
        if (item.details != null) 'details': _copy(item.details),
      },
  ],
  'review_required': candidate.reviewRequired,
  'approved': candidate.approved,
  'audit': const <dynamic>[],
};

/// 계정 · 대상 창을 고르고 학생 전체 스캔을 시작해 [candidates]를 낸 뒤 끝낸다.
Future<ScanSessionController> _scanned(
  WidgetTester tester,
  _S6fService service,
  List<ScannerCandidate> candidates,
) async {
  final controller = ScanSessionController(service: service)
    ..windowDockService = _NoDock();
  addTearDown(controller.dispose);
  controller.ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  unawaited(
    controller.selectProfile(
      profiles.firstWhere(
        (profile) => profile.selected,
        orElse: () => profiles.first,
      ),
    ),
  );
  await tester.pump();
  controller
    ..chooseTarget('mock-window')
    ..pickStudent(StudentScanMode.full);
  unawaited(controller.start());
  await tester.pump();
  for (final candidate in candidates) {
    service.emit(ScannerEventKind.candidate, {'candidate': _wire(candidate)});
  }
  service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
  await tester.pump();
  await tester.pump();
  expect(controller.stage, ScanSessionStage.terminal);
  expect(
    controller.candidates.keys,
    containsAll([for (final c in candidates) c.id]),
  );
  return controller;
}

final _mika = _student(
  'c-mika',
  'mika',
  reconciliation: _case('unique-missing-sibling-rank17'),
);
final _swim = _student(
  'c-swim',
  'mika_swimsuit',
  reconciliation: _case('exact-family-no-edit'),
);

void main() {
  group('요청에서 reconciliation 빼기', () {
    testWidgets(
      '재검증 · 다른 복장 답 · 승인 · 폐기 모두 candidate_payload에 reconciliation 0',
      (tester) async {
        final service = _S6fService();
        addTearDown(service.dispose);
        final controller = await _scanned(tester, service, [_mika, _swim]);

        await controller.revalidateStudentCandidate(
          _mika,
          Map<String, dynamic>.from(_mika.payload),
          null,
          const {},
        );
        final current = controller.candidates['c-mika']!;
        await controller.revalidateStudentCandidate(
          current,
          Map<String, dynamic>.from(current.payload),
          const {10122: 17},
          const {},
          relationshipUnownedIds: const {},
        );
        await controller.approveStudentCandidate(
          controller.candidates['c-mika']!,
        );
        await controller.discardStudentCandidate(
          controller.candidates['c-swim']!,
        );
        await tester.pump();

        expect(service.reviews, hasLength(4));
        for (final review in service.reviews) {
          expect(review.payload.containsKey('reconciliation'), isFalse);
          expect(review.payload['student_id'], isA<String>());
        }
        expect(
          [for (final r in service.reviews) r.approve],
          [false, false, true, false],
        );
        expect(service.reviews[1].ranks, {10122: 17});
        expect(service.reviews[1].unowned, isEmpty);
        // 원래 후보 payload는 그대로(사본에서만 뺐다).
        expect(_mika.payload.containsKey('reconciliation'), isTrue);
      },
    );

    testWidgets(
      '적용(approve:false · confirmed 빈 목록 · 표지)과 승인(approve:true)은 다른 요청',
      (tester) async {
        final service = _S6fService();
        addTearDown(service.dispose);
        final controller = await _scanned(tester, service, [_mika, _swim]);
        final payload = studentReviewRequestPayload(_mika.payload)
          ..['provenance'] = {
            'relationship_ranks.10122': studentReconciliationMarker,
          };
        await controller.revalidateStudentCandidate(
          _mika,
          payload,
          const {10122: 17},
          const <String>{},
          relationshipUnownedIds: const {},
        );
        await controller.approveStudentCandidate(
          controller.candidates['c-mika']!,
        );

        expect(service.reviews, hasLength(2));
        final apply = service.reviews[0];
        expect(apply.approve, isFalse);
        expect(apply.confirmed, isEmpty);
        expect(apply.payload['provenance'], {
          'relationship_ranks.10122': studentReconciliationMarker,
        });
        final approve = service.reviews[1];
        expect(approve.approve, isTrue);
        expect(approve.revision, 2);
        expect(approve.ranks, isNull);
        // 승인은 서버가 남긴 payload(표지 포함)를 그대로 보낸다 — 새 값 · 새 답 0.
        expect(approve.payload['provenance'], {
          'relationship_ranks.10122': studentReconciliationMarker,
        });
      },
    );
  });

  group('형제 revision 갱신', () {
    testWidgets('재검증 응답 뒤 snapshot 1회: 형제 갱신 · 낡은 snapshot으로 응답을 덮지 않음', (
      tester,
    ) async {
      final service = _S6fService();
      addTearDown(service.dispose);
      final controller = await _scanned(tester, service, [_mika, _swim]);
      final swimNext = _revised(
        _swim,
        2,
        payload: {
          ..._swim.payload,
          'reconciliation': _case('saturated-interval'),
        },
      );
      // snapshot은 받은 응답(c-mika rev2)보다 낡은 c-mika rev1과 새 형제 rev2를 준다. 빠진 후보는 되살리지 않는다.
      service.snapshotCandidates = () => [
        _mika,
        swimNext,
        _student('c-gone', 'aru'),
      ];
      final before = service.snapshots;
      await controller.revalidateStudentCandidate(
        _mika,
        Map<String, dynamic>.from(_mika.payload),
        null,
        const {},
      );
      await tester.pump();

      expect(service.snapshots - before, 1);
      expect(controller.candidates['c-mika']!.revision, 2);
      expect(controller.candidates['c-swim']!.revision, 2);
      expect(
        studentReconciliationOf(controller.candidates['c-swim']!)?.status,
        StudentReconciliationStatus.reviewRequired,
      );
      expect(controller.candidates.containsKey('c-gone'), isFalse);
      expect(controller.candidateErrors, isEmpty);
    });

    testWidgets(
      'candidate_revision_conflict → 문구 + snapshot 다시 읽기(새 제안 revision)',
      (tester) async {
        final service = _S6fService();
        addTearDown(service.dispose);
        final controller = await _scanned(tester, service, [_mika, _swim]);
        service
          ..reviewError = BackendRemoteException(
            code: 'candidate_revision_conflict',
            message: 'stale candidate revision',
          )
          ..snapshotCandidates = () => [_revised(_mika, 3), _revised(_swim, 2)];
        final before = service.snapshots;
        await controller.revalidateStudentCandidate(
          _mika,
          studentReviewRequestPayload(_mika.payload)
            ..['provenance'] = {
              'relationship_ranks.10122': studentReconciliationMarker,
            },
          const {10122: 17},
          const <String>{},
          relationshipUnownedIds: const {},
        );
        await tester.pump();

        expect(service.snapshots - before, 1);
        expect(
          controller.candidateErrors['c-mika'],
          scanReconciliationRevisionConflictText,
        );
        expect(
          scanReconciliationRevisionConflictText,
          '다른 복장 답이 바뀌어 제안을 다시 계산했습니다 — 새 제안을 확인하세요',
        );
        expect(controller.candidates['c-mika']!.revision, 3);
        expect(controller.candidates['c-swim']!.revision, 2);
      },
    );

    testWidgets('snapshot 실패 → 행 오류, 화면 값은 그대로(응답 후보만 반영)', (tester) async {
      final service = _S6fService();
      addTearDown(service.dispose);
      final controller = await _scanned(tester, service, [_mika, _swim]);
      service.snapshotError = BackendRemoteException(
        code: 'scanner_busy',
        message: 'busy',
      );
      await controller.revalidateStudentCandidate(
        _mika,
        Map<String, dynamic>.from(_mika.payload),
        null,
        const {},
      );
      await tester.pump();

      final error = controller.candidateErrors['c-mika'];
      expect(error, scanReconciliationRereadFailedText(service.snapshotError!));
      expect(error, startsWith('형제 후보를 다시 읽지 못했습니다'));
      expect(controller.candidates['c-mika']!.revision, 2);
      expect(controller.candidates['c-swim']!.revision, 1);
      expect(controller.busyCandidateIds, isEmpty);
    });

    testWidgets('가족 문맥이 없는 세션은 snapshot 0(기존 호출 수 그대로)', (tester) async {
      final service = _S6fService();
      addTearDown(service.dispose);
      final plain = _student('c-noa', 'noa');
      final controller = await _scanned(tester, service, [plain]);
      final before = service.snapshots;
      await controller.revalidateStudentCandidate(
        plain,
        Map<String, dynamic>.from(plain.payload),
        null,
        const {},
      );
      service.reviewError = BackendRemoteException(
        code: 'candidate_revision_conflict',
        message: 'stale',
      );
      await controller.revalidateStudentCandidate(
        controller.candidates['c-noa']!,
        Map<String, dynamic>.from(plain.payload),
        null,
        const {},
      );
      await tester.pump();
      expect(service.snapshots, before);
      expect(controller.candidateErrors['c-noa'], startsWith('재검증 실패: '));
    });

    testWidgets('승인 · 폐기 응답 뒤에는 snapshot을 다시 읽지 않는다(가족 입력 불변)', (tester) async {
      final service = _S6fService();
      addTearDown(service.dispose);
      final controller = await _scanned(tester, service, [_mika, _swim]);
      final before = service.snapshots;
      await controller.approveStudentCandidate(_mika);
      await controller.discardStudentCandidate(_swim);
      await tester.pump();
      expect(service.snapshots, before);
    });
  });

  group('진단 내보내기', () {
    test('fixture payload · 적용 evidence를 넣어도 경로 · 이미지 키 0(receipt는 포함)', () {
      const session = ScannerSession(
        id: 's6f-session',
        generation: 1,
        kind: ScannerKind.student,
        studentScanMode: StudentScanMode.full,
      );
      // XB `candidate-payload-example.json`과 같은 꼴(합성 values + 계약 fixture reconciliation).
      final example = <String, dynamic>{
        'version': 1,
        'student_id': 'mika',
        'values': {'level': 90, 'bond_rank': 74, 'combat_hp': 44055},
        'reconciliation': _case('unique-missing-sibling-rank17'),
      };
      final candidate = ScannerCandidate(
        id: 'c-mika',
        sessionId: session.id,
        generation: session.generation,
        revision: 2,
        kind: ScannerKind.student,
        payload: example,
        evidence: [
          ScannerFieldEvidence(
            field: studentReconciliationEvidenceField,
            status: 'inferred',
            source: studentReconciliationEvidenceSource,
            note: 'user applied reconciliation proposal',
            details:
                (jsonDecode(File(_appliedPath).readAsStringSync()) as List)
                        .first
                    as Map<String, dynamic>,
          ),
        ],
        reviewRequired: false,
        approved: false,
      );
      final document = buildStudentScanDiagnosticDocument(
        session: session,
        snapshot: ScannerSessionSnapshot(
          sessionId: session.id,
          generation: session.generation,
          kind: ScannerKind.student,
          lastSequence: 1,
          terminal: 'completed',
          events: const [],
          candidates: [candidate],
        ),
        repositoryState: RepositoryState.fromWire({
          'profile_id': '0123456789abcdef01234567',
          'revision': 7,
          'students': <dynamic>[],
          'inventory': {'version': 1, 'entries': <dynamic>[]},
          'goals': {'version': 1, 'goals': <dynamic>[]},
        }),
        generatedAt: DateTime.utc(2026, 11, 4),
      );
      final decoded =
          jsonDecode(encodeStudentScanDiagnosticDocument(document))
              as Map<String, dynamic>;
      final keys = <String>[];
      final strings = <String>[];
      void walk(Object? value) {
        if (value is Map) {
          for (final MapEntry(:key, :value) in value.entries) {
            keys.add('$key');
            walk(value);
          }
        } else if (value is List) {
          value.forEach(walk);
        } else if (value is String) {
          strings.add(value);
        }
      }

      final exported = (decoded['candidates'] as List).single as Map;
      walk(exported);
      for (final key in keys) {
        final lower = key.toLowerCase();
        for (final banned in ['path', 'image', 'png', 'base64', 'crop']) {
          expect(lower.contains(banned), isFalse, reason: key);
        }
      }
      for (final value in strings) {
        expect(value.contains(':\\'), isFalse, reason: value);
        expect(value.contains('/Users/'), isFalse, reason: value);
      }
      // XB 조건 3: payload 통째 복사로 receipt가 들어간다.
      expect(
        (exported['payload'] as Map).containsKey('reconciliation'),
        isTrue,
      );
    });
  });
}
