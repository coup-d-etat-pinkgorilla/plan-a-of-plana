// S6FA: 별도 승인한 학생 후보를 같은 세션 · generation의 최근 기록에도 남긴다(XB SF3 실기 2026-11-05 13:24 — 같은 최근
// 결과를 다시 열면 적용 B 카드가 남고 신고 JSON은 A).
// - 재현: 전체 스캔 가족 세션(reconciliation 후보) → 제안 적용(review approve:false → applied · B) → 별도 승인(review
//   approve:true → revision + 1 · approved · A) → commit 성공 → 최근 결과 다시 열기 = 승인 revision · `승인함 · 등급 A`.
//   보드 적용 경로(검토 보드 + 컨트롤러 어댑터)와 한 명 적용 경로(`applyStudentCandidate`) 둘 다.
// - 지금 세션이 아닌 최근 결과에서 승인해도 그 기록만 바뀐다(다른 세션 · generation의 같은 id 후보 불변), 최근 기록이 바뀌면
//   `onRecentChanged`, FB-10c 승인 뒤 이미지 해제 유지, 낮은 revision이 높은 revision을 덮지 않음, 아이템 부분 승인은 최근
//   기록에 넣지 않음, 승인 실패 · commit 실패(고정 요청 재시도) 동작 그대로.
// 가짜 서비스는 Mock을 감싸 세션 시작 · 이벤트 · snapshot · review · commit만 바꾼다(가짜 시간, 실제 시간 대기 0).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart'
    show BackendRemoteException;
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_review_images.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_reconciliation_wire.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart' show RailButton;
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart'
    show scanItemDockCloseDelay;
import 'package:ba_planner_v7/ui/scan/scan_review_board_adapter.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart'
    show scanReviewResolvedLabels;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';
const _appliedPath =
    '../contracts/fixtures/student-reconciliation-applied-v1.json';
const _field = 'relationship_ranks.10122';

/// 합성 1×1 PNG(실제 화면 캡처가 아니다).
const _png = scanReviewFixturePng;

dynamic _copy(Object? value) => jsonDecode(jsonEncode(value));

Map<String, dynamic> _case(String name) => _copy(
  (jsonDecode(File(_fixturePath).readAsStringSync()) as List).firstWhere(
    (item) => (item as Map)['case'] == name,
  ),
)['reconciliation'];

/// 계약 fixture 적용 evidence details: 0 = applied · B, 1 = approved · A.
Map<String, dynamic> _appliedDetails(int index) =>
    _copy((jsonDecode(File(_appliedPath).readAsStringSync()) as List)[index]);

ScannerFieldEvidence _appliedEvidence(int index) => ScannerFieldEvidence(
  field: studentReconciliationEvidenceField,
  status: index == 0 ? 'inferred' : 'verified',
  source: studentReconciliationEvidenceSource,
  note: 'user applied reconciliation proposal',
  details: _appliedDetails(index),
);

/// 다른 복장 행(가족 이름 찾기 · 처음 답): 수영복(모름) · 드레스(보유, 랭크 30).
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

/// 받은 review 요청 하나.
typedef _Review = ({
  String sessionId,
  String candidateId,
  int revision,
  bool approve,
});

/// 받은 commit 요청 하나.
typedef _Commit = ({
  String candidateId,
  int revision,
  int expected,
  String key,
});

class _S6faService extends MockAppService {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<ScannerSession> sessions = [];
  var _sequence = 0;
  final List<_Review> reviews = [];
  final List<_Commit> commits = [];

  /// 서버 쪽 최신 후보(`세션#generation#id`). review가 바꾸고 snapshot이 돌려준다.
  final Map<String, ScannerCandidate> server = {};

  /// snapshot이 돌려줄 후보를 정한다(없으면 [server]의 그 세션 후보).
  List<ScannerCandidate> Function()? snapshotCandidates;

  /// 승인(approve:true) review를 거절한다.
  Object? approveError;

  /// commit을 거절한다(다음 한 번).
  Object? commitError;

  /// 승인 응답에 이미지(audit crop)를 남긴다(서버가 지우지 않은 최악의 사본 — 프론트가 지워야 한다).
  bool approvedKeepsImage = true;

  ScannerSession get session => sessions.last;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    final started = ScannerSession(
      id: 's6fa-session-${sessions.length + 1}',
      generation: sessions.length + 1,
      kind: kind,
      studentScanMode: studentScanMode,
    );
    sessions.add(started);
    return started;
  }

  void emit(ScannerEventKind kind, Map<String, dynamic> payload) {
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

  /// 지금 세션 후보를 서버에 두고 이벤트로 낸다.
  void emitCandidate(ScannerCandidate candidate) {
    server[_keyOf(candidate)] = candidate;
    emit(ScannerEventKind.candidate, {'candidate': _wire(candidate)});
  }

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(ScannerSession session) async {
    final candidates =
        snapshotCandidates?.call() ??
        [
          for (final candidate in server.values)
            if (candidate.sessionId == session.id &&
                candidate.generation == session.generation)
              candidate,
        ];
    return ScannerSessionSnapshot(
      sessionId: session.id,
      generation: session.generation,
      kind: session.kind,
      lastSequence: _sequence,
      terminal: 'completed',
      events: const [],
      candidates: candidates,
    );
  }

  Future<ScannerCandidate> _review(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
  }) async {
    reviews.add((
      sessionId: session.id,
      candidateId: candidate.id,
      revision: candidate.revision,
      approve: approve,
    ));
    final error = approveError;
    if (approve && error != null) throw error;
    final next = switch ((candidate.kind, approve)) {
      (ScannerKind.student, true) => _approvedOf(candidate),
      (ScannerKind.student, false) => _appliedOf(candidate, payload),
      _ => ScannerCandidate(
        id: candidate.id,
        sessionId: candidate.sessionId,
        generation: candidate.generation,
        revision: candidate.revision + 1,
        kind: candidate.kind,
        payload: Map<String, dynamic>.from(payload),
        evidence: candidate.evidence,
        reviewRequired: candidate.reviewRequired,
        approved: approve,
      ),
    };
    server[_keyOf(next)] = next;
    return next;
  }

  /// 서버 승인 응답: revision + 1 · approved · 적용 evidence stage approved · A(같은 payload · 표지).
  ScannerCandidate _approvedOf(ScannerCandidate candidate) => ScannerCandidate(
    id: candidate.id,
    sessionId: candidate.sessionId,
    generation: candidate.generation,
    revision: candidate.revision + 1,
    kind: candidate.kind,
    payload: _copy(candidate.payload) as Map<String, dynamic>,
    evidence: [
      for (final item in candidate.evidence)
        if (item.field != studentReconciliationEvidenceField) item,
      if (candidate.evidence.any(
        (item) => item.field == studentReconciliationEvidenceField,
      ))
        _appliedEvidence(1),
    ],
    reviewRequired: false,
    approved: true,
    audit: approvedKeepsImage ? candidate.audit : const [],
  );

  @override
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
  }) => _review(session, candidate, payload, approve: approve);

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
  }) => _review(session, candidate, payload, approve: approve);

  @override
  Future<Map<String, dynamic>> commitScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) async {
    commits.add((
      candidateId: candidate.id,
      revision: candidate.revision,
      expected: expectedRepositoryRevision,
      key: idempotencyKey,
    ));
    final error = commitError;
    if (error != null) {
      commitError = null;
      throw error;
    }
    return {'revision': expectedRepositoryRevision + 1};
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

String _keyOf(ScannerCandidate candidate) =>
    '${candidate.sessionId}#${candidate.generation}#${candidate.id}';

/// 서버 제안 적용 응답: revision + 1 · 받은 payload(표지) · 적용 evidence stage applied · B · 제안 없는 reconciliation.
ScannerCandidate _appliedOf(
  ScannerCandidate candidate,
  Map<String, dynamic> payload,
) => ScannerCandidate(
  id: candidate.id,
  sessionId: candidate.sessionId,
  generation: candidate.generation,
  revision: candidate.revision + 1,
  kind: candidate.kind,
  payload: {
    ...(_copy(payload) as Map<String, dynamic>),
    'reconciliation': _case('exact-family-no-edit'),
  },
  evidence: [_calc('verified'), _appliedEvidence(0)],
  reviewRequired: false,
  approved: false,
  audit: candidate.audit,
);

Map<String, dynamic> _wire(ScannerCandidate candidate) => {
  'candidate_id': candidate.id,
  'session_id': candidate.sessionId,
  'generation': candidate.generation,
  'revision': candidate.revision,
  'scan_kind': candidate.kind == ScannerKind.student ? 'student' : 'inventory',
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
  'audit': _copy(candidate.audit),
};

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

/// 지금 세션의 학생 후보. [image]면 audit에 합성 crop을 둔다.
ScannerCandidate _student(
  ScannerSession session,
  String id,
  String studentId, {
  Object? reconciliation,
  bool image = false,
}) => ScannerCandidate(
  id: id,
  sessionId: session.id,
  generation: session.generation,
  revision: 1,
  kind: ScannerKind.student,
  payload: {
    'version': 1,
    'student_id': studentId,
    'values': {...scanReviewFixtureBase(), 'level': 88},
    'reconciliation': ?reconciliation,
  },
  evidence: [_calc('suspicious')],
  reviewRequired: true,
  approved: false,
  audit: [
    if (image)
      {'kind': 'review_crop', 'crop_png_base64': _png, 'crop_width': 1},
  ],
);

/// 가족 세션의 미카(제안 relationship_ranks.10122 → 17, 유일해 역산 — 적용 버튼 있음).
ScannerCandidate _mika(ScannerSession session, {bool image = false}) =>
    _student(
      session,
      'c-mika',
      'mika',
      reconciliation: _case('unique-missing-sibling-rank17'),
      image: image,
    );

/// 계정 · 대상 창까지 고른 컨트롤러. [recentChanges]에 `onRecentChanged` 호출을 남긴다.
Future<ScanSessionController> _ready(
  WidgetTester tester,
  _S6faService service,
  List<List<ScannerRecentSummary>> recentChanges,
) async {
  final controller = ScanSessionController(
    service: service,
    onRecentChanged: recentChanges.add,
  )..windowDockService = _NoDock();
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
  controller.chooseTarget('mock-window');
  return controller;
}

/// 학생 전체 스캔 한 번: 시작 → [build]가 만든 후보 → 끝. 시작한 세션을 돌려준다.
Future<ScannerSession> _scan(
  WidgetTester tester,
  ScanSessionController controller,
  _S6faService service,
  List<ScannerCandidate> Function(ScannerSession session) build,
) async {
  controller.pickStudent(StudentScanMode.full);
  unawaited(controller.start());
  await tester.pump();
  await tester.pump();
  final session = service.session;
  final candidates = build(session);
  for (final candidate in candidates) {
    service.emitCandidate(candidate);
  }
  service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
  await tester.pump();
  await tester.pump();
  expect(controller.stage, ScanSessionStage.terminal);
  expect(controller.session?.id, session.id);
  expect(
    controller.candidates.keys,
    containsAll([for (final c in candidates) c.id]),
  );
  return session;
}

ScannerRecentSummary _recentOf(
  List<ScannerRecentSummary> recent,
  ScannerSession session,
) => recent.firstWhere(
  (item) =>
      item.sessionId == session.id && item.generation == session.generation,
);

ScannerCandidate _inRecent(
  List<ScannerRecentSummary> recent,
  ScannerSession session,
  String id,
) => _recentOf(recent, session).candidates.firstWhere((item) => item.id == id);

StudentReconciliationApplied _appliedOfCandidate(ScannerCandidate candidate) =>
    studentReconciliationAppliedOf(candidate).single;

bool _hasImage(ScannerCandidate candidate) =>
    !identical(scannerCandidateWithoutReviewImages(candidate), candidate);

Finder _key(String value) => find.byKey(ValueKey(value));

/// 검토 보드(실제 컨트롤러 어댑터)를 스캔 탭 콘텐츠 자리에 놓는다. 다시 부르면 새 보드다(다시 연 화면).
Future<void> _pumpBoard(
  WidgetTester tester,
  ScanSessionController controller,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Column(
          children: [
            const SizedBox(height: 184),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => ScanStudentReviewBoard(
                  key: const ValueKey('scan-review'),
                  candidates: controller.candidates.values.toList(),
                  currentStudents: {
                    'mika': ConfirmedStudentState.fromValues(
                      'mika',
                      scanReviewFixtureBase(),
                    ),
                  },
                  catalog: scanReviewFixtureCatalog(),
                  repositoryRevision: controller.repositoryRevision,
                  actions: ScanReviewBoardControllerActions(controller),
                  busyCandidateIds: controller.busyCandidateIds,
                  candidateErrors: controller.candidateErrors,
                  // ㉕-c S4: 스캔 탭과 같은 규칙(이미 다룬 후보는 읽기 전용).
                  resolvedLabels: scanReviewResolvedLabels(
                    controller,
                    controller.candidates.values,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 보드를 새로 그리고 미카 행을 골라 적용 evidence 줄의 글을 돌려준다.
Future<List<String>> _reopenedMikaAppliedTexts(
  WidgetTester tester,
  ScanSessionController controller,
) async {
  await tester.pumpWidget(const SizedBox());
  await _pumpBoard(tester, controller);
  await tester.tap(_key('scan-review-row-c-mika'));
  await tester.pumpAndSettle();
  final line = _key('scan-reconciliation-applied-$_field');
  expect(line, findsOneWidget);
  return [
    for (final widget in tester.widgetList(
      find.descendant(of: line, matching: find.byType(Text)),
    ))
      (widget as Text).data ?? '',
  ];
}

/// 다시 연 결과의 미카가 승인 revision · approved · stage approved · grade A인가.
void _expectApprovedA(ScannerCandidate mika, {required int revision}) {
  expect(mika.revision, revision);
  expect(mika.approved, isTrue);
  final applied = _appliedOfCandidate(mika);
  expect(applied.stage, StudentReconciliationStage.approved);
  expect(applied.grade.wireName, 'A');
}

void main() {
  group('㉕-c S6: 그대로 두기(컨트롤러)', () {
    testWidgets('저장 없이 닫는다 — 후보가 빠지고 확정 · 그대로 둠으로 남으며 머리글이 검토 남음을 놓는다', (
      tester,
    ) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [
          _student(session, 'c-aru', 'aru'),
          _student(session, 'c-hina', 'hina'),
        ],
      );
      expect(
        ScanHeaderStatus.of(controller).activity,
        ScanHeaderActivity.reviewPending,
      );
      final aru = controller.candidates['c-aru']!;
      await controller.keepStudentCandidateUnchanged(aru);
      await tester.pump();
      expect(controller.candidates.containsKey('c-aru'), isFalse);
      expect(controller.candidateResolution(aru), isTrue);
      expect(controller.candidateKept(aru), isTrue);
      expect(service.reviews, isEmpty);
      expect(service.commits, isEmpty);
      // 하나 남았으면 아직 검토 남음, 둘 다 그대로 두면 끝.
      expect(
        ScanHeaderStatus.of(controller).activity,
        ScanHeaderActivity.reviewPending,
      );
      await controller.keepStudentCandidateUnchanged(
        controller.candidates['c-hina']!,
      );
      await tester.pump();
      expect(
        ScanHeaderStatus.of(controller).activity,
        isNot(ScanHeaderActivity.reviewPending),
      );
      // 다시 연 결과에서는 그대로 둠(읽기 전용) 칩.
      controller.openRecent(_recentOf(controller.recent, session));
      await tester.pump();
      expect(
        scanReviewResolvedLabels(controller, controller.candidates.values),
        {'c-aru': '그대로 둠', 'c-hina': '그대로 둠'},
      );
    });
  });

  group('재현: 별도 승인 → commit → 최근 결과 다시 열기 = 승인함 · 등급 A', () {
    testWidgets('보드 적용 경로(제안 적용 → 주 버튼 승인 · commit)', (tester) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [
          _mika(session, image: true),
          _student(session, 'c-aru', 'aru'),
        ],
      );
      await _pumpBoard(tester, controller);
      await tester.tap(_key('scan-review-row-c-mika'));
      await tester.pumpAndSettle();

      // 제안 적용 = review approve:false → rev2 · applied · B(가족 snapshot이 최근 기록도 rev2로 맞춘다).
      await tester.tap(_key('scan-reconciliation-apply-$_field'));
      await tester.pumpAndSettle();
      expect(controller.candidates['c-mika']!.revision, 2);
      expect(
        _appliedOfCandidate(controller.candidates['c-mika']!).stage,
        StudentReconciliationStage.applied,
      );
      expect(_inRecent(controller.recent, session, 'c-mika').revision, 2);

      // 별도 승인 = 주 버튼: review approve:true → rev3 · approved · A → commit 성공.
      await tester.tap(_key('scan-review-apply'));
      await tester.pumpAndSettle();
      expect([for (final r in service.reviews) r.approve], [false, true]);
      expect(service.commits.single.candidateId, 'c-mika');
      expect(service.commits.single.revision, 3);
      expect(controller.candidates.containsKey('c-mika'), isFalse);

      // 최근 결과 다시 열기(화면 글을 먼저 본다).
      controller.openRecent(_recentOf(controller.recent, session));
      await tester.pump();
      final texts = await _reopenedMikaAppliedTexts(tester, controller);
      expect(texts, contains('승인함 · 등급 A'));
      expect(texts, isNot(contains('적용함 · 등급 B — 확정은 아래 적용에서 따로 승인합니다')));
      expect(tester.takeException(), isNull);
      _expectApprovedA(controller.candidates['c-mika']!, revision: 3);
      // ㉕-c S4(CM 12-07 20:10 · 사용자 승인 목록): 다시 연 적용 후보는 보이되 읽기 전용 — 칩 `적용함`, 주 버튼 · 보류 · 폐기 꺼짐.
      expect(
        tester.widget<BaChip>(_key('scan-review-chip-c-mika')).label,
        '적용함',
      );
      expect(
        tester.widget<RailButton>(_key('scan-review-apply')).onPressed,
        isNull,
      );
      expect(
        tester.widget<KitPressable>(_key('scan-review-detail-hold')).onPressed,
        isNull,
      );
      expect(
        tester.widget<KitPressable>(_key('scan-review-discard')).onPressed,
        isNull,
      );

      // 셸에 넘긴 최근 요약(마지막 onRecentChanged)도 승인 revision · A, 이미지 0.
      final saved = _inRecent(changes.last, session, 'c-mika');
      _expectApprovedA(saved, revision: 3);
      expect(_hasImage(saved), isFalse);
      // 저장된 요약으로 다시 열어도 A.
      controller.openRecent(_recentOf(changes.last, session));
      await tester.pump();
      _expectApprovedA(controller.candidates['c-mika']!, revision: 3);
    });

    testWidgets('한 명 적용 경로(재검증으로 제안 적용 → applyStudentCandidate)', (
      tester,
    ) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [_mika(session), _student(session, 'c-aru', 'aru')],
      );
      final mika = controller.candidates['c-mika']!;
      await controller.revalidateStudentCandidate(
        mika,
        studentReviewRequestPayload(mika.payload)
          ..['provenance'] = {_field: studentReconciliationMarker},
        const {10122: 17, 10200: 30},
        const <String>{},
        relationshipUnownedIds: const {},
      );
      await tester.pump();
      expect(controller.candidates['c-mika']!.revision, 2);

      await controller.applyStudentCandidate(controller.candidates['c-mika']!);
      await tester.pump();
      expect([for (final r in service.reviews) r.approve], [false, true]);
      expect(service.commits.single.revision, 3);
      expect(controller.candidates.containsKey('c-mika'), isFalse);
      expect(controller.candidateErrors, isEmpty);

      controller.openRecent(_recentOf(controller.recent, session));
      await tester.pump();
      final texts = await _reopenedMikaAppliedTexts(tester, controller);
      expect(texts, contains('승인함 · 등급 A'));
      _expectApprovedA(controller.candidates['c-mika']!, revision: 3);
      // 이미지가 없는 후보라 이미지 해제는 알리지 않는다 — 최근 기록 변경 자체로 알린다.
      _expectApprovedA(_inRecent(changes.last, session, 'c-mika'), revision: 3);
    });
  });

  group('최근 기록 반영 범위', () {
    testWidgets('지금 세션이 아닌 최근 결과에서 승인: 그 기록만 바뀌고 지금 세션의 같은 id 후보 · 기록은 그대로', (
      tester,
    ) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final first = await _scan(
        tester,
        controller,
        service,
        (session) => [_mika(session)],
      );
      // 첫 세션에서 제안 적용(rev2 · B, 최근 기록도 rev2).
      final mika = controller.candidates['c-mika']!;
      await controller.revalidateStudentCandidate(
        mika,
        studentReviewRequestPayload(mika.payload)
          ..['provenance'] = {_field: studentReconciliationMarker},
        const {10122: 17, 10200: 30},
        const <String>{},
        relationshipUnownedIds: const {},
      );
      await tester.pump();
      final appliedFirst = controller.candidates['c-mika']!;
      expect(appliedFirst.revision, 2);
      expect(_inRecent(controller.recent, first, 'c-mika').revision, 2);

      // 두 번째 세션: 같은 후보 id 'c-mika'(다른 세션 · generation).
      final second = await _scan(
        tester,
        controller,
        service,
        (session) => [_student(session, 'c-mika', 'mika')],
      );
      final shownBefore = controller.candidates['c-mika']!;
      expect(shownBefore.sessionId, second.id);
      final secondRecentBefore = _recentOf(controller.recent, second);
      final changesBefore = changes.length;

      // 지금 보이지 않는 첫 세션 후보를 승인한다.
      final approved = await controller.approveStudentCandidate(appliedFirst);
      await tester.pump();
      expect(approved.revision, 3);
      expect(service.reviews.last.sessionId, first.id);

      // 첫 세션 최근 기록 = 승인 rev3 · A.
      _expectApprovedA(
        _inRecent(controller.recent, first, 'c-mika'),
        revision: 3,
      );
      // 지금 세션 후보 · 기록 불변(다른 세션 후보로 바꾸지 않는다).
      expect(controller.session?.id, second.id);
      expect(identical(controller.candidates['c-mika'], shownBefore), isTrue);
      expect(controller.candidates.keys, ['c-mika']);
      expect(
        identical(_recentOf(controller.recent, second), secondRecentBefore),
        isTrue,
      );
      // 최근 기록이 바뀌었으니 셸에 알린다(저장된 요약도 A).
      expect(changes.length, changesBefore + 1);
      _expectApprovedA(_inRecent(changes.last, first, 'c-mika'), revision: 3);

      // 첫 세션 기록을 다시 열면 A.
      controller.openRecent(_recentOf(controller.recent, first));
      await tester.pump();
      _expectApprovedA(controller.candidates['c-mika']!, revision: 3);
    });

    testWidgets('FB-10c: 승인 뒤 승인 후보는 지금 후보 · 최근 기록 모두 이미지 0, 다른 후보 이미지는 그대로', (
      tester,
    ) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [
          _mika(session, image: true),
          _student(session, 'c-aru', 'aru', image: true),
        ],
      );
      expect(
        _hasImage(_inRecent(controller.recent, session, 'c-mika')),
        isTrue,
      );
      // 서버 승인 응답이 이미지를 남겨도(최악의 사본) 프론트 사본에는 남지 않는다.
      service.approvedKeepsImage = true;
      await controller.approveStudentCandidate(
        controller.candidates['c-mika']!,
      );
      await tester.pump();

      final shown = controller.candidates['c-mika']!;
      expect(shown.revision, 2);
      expect(shown.approved, isTrue);
      expect(_hasImage(shown), isFalse);
      final recorded = _inRecent(controller.recent, session, 'c-mika');
      expect(recorded.revision, 2);
      expect(recorded.approved, isTrue);
      expect(_hasImage(recorded), isFalse);
      expect(_hasImage(_inRecent(changes.last, session, 'c-mika')), isFalse);
      // 다른 후보의 crop은 그대로.
      expect(_hasImage(controller.candidates['c-aru']!), isTrue);
      expect(_hasImage(_inRecent(controller.recent, session, 'c-aru')), isTrue);
    });

    testWidgets('낮은 revision 승인 응답은 높은 revision(형제 snapshot)을 덮지 않는다', (
      tester,
    ) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [_mika(session), _student(session, 'c-aru', 'aru')],
      );
      final stale = controller.candidates['c-mika']!;
      // 아루 재검증 뒤 가족 snapshot이 미카 rev5를 준다(지금 후보 · 최근 기록 모두 rev5).
      final newer = _appliedOf(
        ScannerCandidate(
          id: stale.id,
          sessionId: stale.sessionId,
          generation: stale.generation,
          revision: 4,
          kind: stale.kind,
          payload: studentReviewRequestPayload(stale.payload),
          evidence: stale.evidence,
          reviewRequired: true,
          approved: false,
        ),
        studentReviewRequestPayload(stale.payload),
      );
      service.snapshotCandidates = () => [
        newer,
        ...[
          for (final candidate in service.server.values)
            if (candidate.id == 'c-aru') candidate,
        ],
      ];
      final aru = controller.candidates['c-aru']!;
      await controller.revalidateStudentCandidate(
        aru,
        Map<String, dynamic>.from(aru.payload),
        null,
        const {},
      );
      await tester.pump();
      expect(controller.candidates['c-mika']!.revision, 5);
      expect(_inRecent(controller.recent, session, 'c-mika').revision, 5);
      final changesBefore = changes.length;

      // 낡은 rev1 후보를 승인 → 응답 rev2 · approved. 높은 rev5를 덮지 않는다.
      final approved = await controller.approveStudentCandidate(stale);
      await tester.pump();
      expect(approved.revision, 2);
      expect(controller.candidates['c-mika']!.revision, 5);
      expect(controller.candidates['c-mika']!.approved, isFalse);
      final recorded = _inRecent(controller.recent, session, 'c-mika');
      expect(recorded.revision, 5);
      expect(recorded.approved, isFalse);
      // 최근 기록이 바뀌지 않았으니 알리지 않는다(이미지도 없다).
      expect(changes.length, changesBefore);
    });

    testWidgets('아이템 부분 승인은 지금 후보 · 최근 기록에 넣지 않는다(그대로)', (tester) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      unawaited(
        controller.startItemQueue(const [InventoryScanProfile.techNotes]),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final session = service.session;
      final candidate = ScannerCandidate(
        id: 'item-1',
        sessionId: session.id,
        generation: session.generation,
        revision: 1,
        kind: ScannerKind.inventory,
        payload: {
          'version': 1,
          'entries': [
            for (final (index, key) in [
              'Item_Icon_SkillBook_Gehenna_0',
              'Item_Icon_ExpItem_0',
            ].indexed)
              {
                'key': key,
                'quantity': '${index + 5}',
                'item_id': key,
                'name': key,
                'index': index,
                'profile_id': 'tech_notes',
              },
          ],
        },
        evidence: const [],
        reviewRequired: false,
        approved: false,
      );
      service.emitCandidate(candidate);
      service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(controller.itemQueueRunning, isFalse);
      final recentBefore = _recentOf(controller.recent, session);
      final changesBefore = changes.length;

      final approved = await controller.approveInventoryCandidateSubset(
        candidate,
        {
          ...candidate.payload,
          'entries': [(candidate.payload['entries'] as List).first],
        },
      );
      await tester.pump();
      expect(approved.revision, 2);
      expect(approved.approved, isTrue);
      expect(controller.candidates['item-1']!.revision, 1);
      expect(controller.candidates['item-1']!.payload['entries'], hasLength(2));
      expect(
        identical(_recentOf(controller.recent, session), recentBefore),
        isTrue,
      );
      expect(changes.length, changesBefore);
      // 큐 끝 진행 창 닫기 타이머를 가짜 시간으로 흘려 보낸다.
      await tester.pump(scanItemDockCloseDelay);
    });
  });

  group('실패 · 재시도 그대로', () {
    testWidgets('승인 실패: 최근 기록 · 지금 후보 불변, 알림 0', (tester) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [_mika(session, image: true)],
      );
      final before = controller.candidates['c-mika']!;
      final recentBefore = _recentOf(controller.recent, session);
      final changesBefore = changes.length;
      service.approveError = BackendRemoteException(
        code: 'invalid_candidate',
        message: 'rejected by test',
      );

      await expectLater(
        controller.approveStudentCandidate(before),
        throwsA(isA<BackendRemoteException>()),
      );
      await tester.pump();
      expect(identical(controller.candidates['c-mika'], before), isTrue);
      expect(
        identical(_recentOf(controller.recent, session), recentBefore),
        isTrue,
      );
      expect(changes.length, changesBefore);
      expect(controller.busyCandidateIds, isEmpty);

      // 한 명 적용 경로의 승인 실패도 같다(후보 오류만, commit 0).
      await controller.applyStudentCandidate(before);
      await tester.pump();
      expect(service.commits, isEmpty);
      expect(controller.candidateErrors['c-mika'], startsWith('적용 실패: '));
      expect(
        identical(_recentOf(controller.recent, session), recentBefore),
        isTrue,
      );
      expect(changes.length, changesBefore);
    });

    testWidgets('commit 실패: 승인 후보는 남고 최근 기록도 승인 revision, 재시도는 고정 요청 그대로', (
      tester,
    ) async {
      final service = _S6faService();
      addTearDown(service.dispose);
      final changes = <List<ScannerRecentSummary>>[];
      final controller = await _ready(tester, service, changes);
      final session = await _scan(
        tester,
        controller,
        service,
        (session) => [_mika(session)],
      );
      service.commitError = TimeoutException('response lost by test');
      await controller.applyStudentCandidate(controller.candidates['c-mika']!);
      await tester.pump();
      expect(service.commits, hasLength(1));
      final shown = controller.candidates['c-mika']!;
      expect(shown.revision, 2);
      expect(shown.approved, isTrue);
      expect(_inRecent(controller.recent, session, 'c-mika').revision, 2);
      expect(controller.candidateNotice, startsWith('적용 결과를 확인하지 못했습니다'));

      // 같은 의도의 재시도: review 다시 0 · 같은 key · 같은 expected.
      await controller.applyStudentCandidate(shown);
      await tester.pump();
      expect([for (final r in service.reviews) r.approve], [true]);
      expect(service.commits, hasLength(2));
      expect(service.commits[1].key, service.commits[0].key);
      expect(service.commits[1].expected, service.commits[0].expected);
      expect(controller.candidates.containsKey('c-mika'), isFalse);

      controller.openRecent(_recentOf(controller.recent, session));
      await tester.pump();
      expect(controller.candidates['c-mika']!.revision, 2);
      expect(controller.candidates['c-mika']!.approved, isTrue);
    });
  });
}
