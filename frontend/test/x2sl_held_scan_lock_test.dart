// X2SL: 전체 스캔 남은 학생을 보류(검토 대기 저장)한 뒤 홈 스캔 시작이 '검토하지 않은 결과'로 잠긴다(XB 실기 2026-11-05
// 23:07 — 앱을 다시 켜면 풀리고 검토 대기 3명은 남음).
// - 재현: 전체 스캔 가족 세션(reconciliation 학생 후보 4명, 끝 = 중지) → 한 후보 제안 적용(review approve:false, 형제 snapshot
//   다시 읽기) → 별도 승인 · commit → (최근 결과 다시 열기) → 남은 3명 보류 → `homeScanPopupBusy` · `scanTabViewFor`.
// - 순서 변형: 보류 먼저 → 적용 뒤(가족 values 바뀜 · 인연 랭크만), reconciliation 없는 세션, 보드 일괄 적용(deferIds), 한 명씩
//   보류. 고친 뒤: 홈 시작 열림, 다시 연 결과는 스캔 탭에 그대로(사용자 결정 1), 형제 다시 읽기로만 오른 revision은 저장 표시를
//   옮김(사용자 결정 2).
// - 지키는 규칙: 저장 뒤 실제로 고친 후보는 다시 저장 필요, 재시작 뒤 복원 · N명 · 폐기 꺼짐 · 복원 보드 판정, 다른 세션 ·
//   generation 저장 표시 불변, 폐기한 후보, S6FA 다시 연 결과 A · FB-10c 이미지 해제.
// 가짜 서비스는 Mock을 감싸 세션 시작 · 이벤트 · snapshot · review · commit · defer · pending만 바꾼다(가짜 시간, 실제 시간 대기 0).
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
import 'package:ba_planner_v7/ui/home/home_scan_popup.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:ba_planner_v7/ui/scan/scan_pick_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_review_board_adapter.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart'
    show scanReviewStudentCandidates;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';
const _appliedPath =
    '../contracts/fixtures/student-reconciliation-applied-v1.json';
const _field = 'relationship_ranks.10122';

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

String _keyOf(ScannerCandidate candidate) =>
    '${candidate.sessionId}#${candidate.generation}#${candidate.id}';

/// 받은 defer 요청 하나.
typedef _Defer = ({String candidateId, int revision, int expected});

/// 학생 전체 스캔 서버 흉내(Python `scanner_session` 규칙): review는 revision + 1, 가족 입력(values)이 바뀐 적용이면 형제
/// revision도 + 1(reconciliation · 승인 제거, 새 event 없음), defer는 서버 revision과 같은 후보만 저장(revision 그대로),
/// pending은 저장한 행으로 새 completed 세션.
class _X2slService extends MockAppService {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<ScannerSession> sessions = [];
  var _sequence = 0;
  final List<bool> reviews = [];
  final List<String> commits = [];
  final List<_Defer> defers = [];

  /// 서버 쪽 최신 후보(`세션#generation#id`).
  final Map<String, ScannerCandidate> server = {};

  /// 제안 적용(review approve:false)이 가족 values를 바꾼다(예: bond_rank 제안 · 값 고치기) — 서버가 형제 revision을 올린다.
  /// 인연 랭크 제안만이면 values가 같아 형제는 그대로다(Python `family_changed`).
  bool familyValuesChange = false;

  /// 계정별 검토 대기 행(후보 id → 저장한 후보).
  final Map<String, Map<String, ScannerCandidate>> pendingRows = {};
  var _restored = 0;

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
      id: 'x2sl-session-${sessions.length + 1}',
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

  void emitCandidate(ScannerCandidate candidate) {
    server[_keyOf(candidate)] = candidate;
    emit(ScannerEventKind.candidate, {'candidate': _wire(candidate)});
  }

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(ScannerSession session) async {
    return ScannerSessionSnapshot(
      sessionId: session.id,
      generation: session.generation,
      kind: session.kind,
      lastSequence: _sequence,
      terminal: 'cancelled',
      events: const [],
      candidates: [
        for (final candidate in server.values)
          if (candidate.sessionId == session.id &&
              candidate.generation == session.generation)
            candidate,
      ],
    );
  }

  Future<ScannerCandidate> _review(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
  }) async {
    final known = server[_keyOf(candidate)];
    if (known != null && known.revision != candidate.revision) {
      throw BackendRemoteException(
        code: 'candidate_revision_conflict',
        message: 'candidate revision is stale',
      );
    }
    reviews.add(approve);
    final next = approve
        ? _approvedOf(candidate)
        : _appliedOf(candidate, payload);
    server[_keyOf(next)] = next;
    if (!approve && familyValuesChange) {
      for (final MapEntry(:key, value: sibling) in [...server.entries]) {
        // commit한 후보는 이 시험에서 건드리지 않는다(지금 후보에 없고, 최근 기록 S6FA 단언을 흐리지 않게).
        if (sibling.id == candidate.id ||
            commits.contains(sibling.id) ||
            sibling.sessionId != candidate.sessionId ||
            sibling.generation != candidate.generation ||
            !sibling.payload.containsKey(studentReconciliationPayloadKey)) {
          continue;
        }
        server[key] = _familyChangedOf(sibling);
      }
    }
    return next;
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
    commits.add(candidate.id);
    pendingRows[profileId]?.remove(candidate.id);
    return {'revision': expectedRepositoryRevision + 1};
  }

  @override
  Future<ScannerDeferResult> deferScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) async {
    final known = server[_keyOf(candidate)];
    if (known != null && known.revision != candidate.revision) {
      throw BackendRemoteException(
        code: 'candidate_revision_conflict',
        message: 'candidate revision is stale',
      );
    }
    defers.add((
      candidateId: candidate.id,
      revision: candidate.revision,
      expected: expectedRepositoryRevision,
    ));
    (pendingRows[profileId] ??= {})[candidate.id] = known ?? candidate;
    return ScannerDeferResult(
      candidateId: candidate.id,
      candidateRevision: candidate.revision,
      profileId: profileId,
      revision: expectedRepositoryRevision + 1,
    );
  }

  @override
  Future<ScannerPendingReview> pendingScannerReview(String profileId) async {
    _restored += 1;
    final restored = ScannerSession(
      id: 'x2sl-review-$_restored',
      generation: 100 + _restored,
      kind: ScannerKind.student,
    );
    final candidates = [
      for (final row in (pendingRows[profileId] ?? const {}).values)
        ScannerCandidate(
          id: row.id,
          sessionId: restored.id,
          generation: restored.generation,
          revision: row.revision,
          kind: ScannerKind.student,
          payload: _copy(row.payload) as Map<String, dynamic>,
          evidence: row.evidence,
          reviewRequired: true,
          approved: false,
        ),
    ];
    for (final candidate in candidates) {
      server[_keyOf(candidate)] = candidate;
    }
    return ScannerPendingReview(
      profileId: profileId,
      revision: 1000,
      session: restored,
      snapshot: ScannerSessionSnapshot(
        sessionId: restored.id,
        generation: restored.generation,
        kind: ScannerKind.student,
        lastSequence: 0,
        terminal: 'completed',
        events: const [],
        candidates: candidates,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

/// 서버 승인 응답: revision + 1 · approved · 적용 evidence stage approved · A.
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
  // 서버가 지우지 않은 최악의 사본 — 프론트가 지워야 한다(FB-10c).
  audit: candidate.audit,
);

/// 서버 제안 적용 응답: revision + 1 · 받은 payload · 적용 evidence stage applied · B.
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

/// 가족 values가 바뀐 형제(Python `_refresh_reconciliation` family_changed): revision + 1, 적용 evidence · 승인 제거, 가족을
/// 다시 분석한 reconciliation(`_attach_reconciliation`), 사용자 values는 그대로.
ScannerCandidate _familyChangedOf(ScannerCandidate sibling) {
  final payload = _copy(sibling.payload) as Map<String, dynamic>
    ..[studentReconciliationPayloadKey] = _case('exact-family-no-edit');
  return ScannerCandidate(
    id: sibling.id,
    sessionId: sibling.sessionId,
    generation: sibling.generation,
    revision: sibling.revision + 1,
    kind: sibling.kind,
    payload: payload,
    evidence: [
      for (final item in sibling.evidence)
        if (item.field != studentReconciliationEvidenceField) item,
    ],
    reviewRequired: sibling.reviewRequired,
    approved: false,
    audit: sibling.audit,
  );
}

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

const _siblings = ['hina', 'himari_battle', 'toki'];

/// 학생 후보(검토 필요). [reconciliation]이 있으면 가족 문맥 후보다.
ScannerCandidate _student(
  ScannerSession session,
  String studentId, {
  Object? reconciliation,
  bool image = false,
}) => ScannerCandidate(
  id: 'c-$studentId',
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
      {
        'kind': 'review_crop',
        'crop_png_base64': scanReviewFixturePng,
        'crop_width': 1,
      },
  ],
);

/// XB 전체 스캔 4명: 미카(인연 제안 유일해, 합성 crop 1장) + 형제 3명(가족 문맥, 제안 없음). [family]가 false면
/// reconciliation 없는 세션.
List<ScannerCandidate> _fullFamily(
  ScannerSession session, {
  bool family = true,
}) => [
  _student(
    session,
    'mika',
    reconciliation: family ? _case('unique-missing-sibling-rank17') : null,
    image: true,
  ),
  for (final id in _siblings)
    _student(
      session,
      id,
      reconciliation: family ? _case('exact-family-no-edit') : null,
    ),
];

Future<ScanSessionController> _ready(
  WidgetTester tester,
  _X2slService service,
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
  controller.chooseTarget('mock-window');
  return controller;
}

/// 학생 전체 스캔 한 번: 시작 → 후보 → 끝(XB: UI 중지 = cancelled).
Future<ScannerSession> _scan(
  WidgetTester tester,
  ScanSessionController controller,
  _X2slService service, {
  bool family = true,
}) async {
  controller.pickStudent(StudentScanMode.full);
  unawaited(controller.start());
  await tester.pump();
  await tester.pump();
  final session = service.session;
  for (final candidate in _fullFamily(session, family: family)) {
    service.emitCandidate(candidate);
  }
  service.emit(ScannerEventKind.terminal, {'outcome': 'cancelled'});
  await tester.pump();
  await tester.pump();
  expect(controller.stage, ScanSessionStage.terminal);
  expect(controller.candidates, hasLength(4));
  return session;
}

ScannerRecentSummary _recentOf(
  ScanSessionController controller,
  ScannerSession session,
) => controller.recent.firstWhere(
  (item) =>
      item.sessionId == session.id && item.generation == session.generation,
);

Finder _key(String value) => find.byKey(ValueKey(value));

/// 스캔 탭과 같은 값으로 학생 결과 검토 보드(검토 대기 저장 actions)를 놓는다. 다시 부르면 새 보드다.
Future<void> _pumpBoard(
  WidgetTester tester,
  ScanSessionController controller,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox());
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
                builder: (context, _) {
                  final candidates = scanReviewStudentCandidates(controller);
                  if (candidates.isEmpty) return const SizedBox();
                  return ScanStudentReviewBoard(
                    key: const ValueKey('scan-review'),
                    candidates: candidates,
                    currentStudents: {
                      for (final id in ['mika', ..._siblings])
                        id: ConfirmedStudentState.fromValues(
                          id,
                          scanReviewFixtureBase(),
                        ),
                    },
                    catalog: scanReviewFixtureCatalog(),
                    repositoryRevision: controller.repositoryRevision,
                    actions: ScanReviewBoardControllerDeferActions(controller),
                    busyCandidateIds: controller.busyCandidateIds,
                    candidateErrors: controller.candidateErrors,
                    pendingReviewIds: {
                      for (final candidate in candidates)
                        if (controller.isPendingReviewSaved(candidate))
                          candidate.id,
                    },
                    discardLockedIds: {
                      for (final candidate in candidates)
                        if (controller.isPendingReviewLocked(candidate))
                          candidate.id,
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// 보드: 미카 제안 적용(review approve:false → 가족 snapshot 다시 읽기).
Future<void> _applyMikaProposal(
  WidgetTester tester,
  ScanSessionController controller,
) async {
  await _tap(tester, 'scan-review-row-c-mika');
  await _tap(tester, 'scan-reconciliation-apply-$_field');
  expect(controller.candidates['c-mika']!.revision, 2);
}

/// 보드: 미카 별도 승인 · commit(상세 주 버튼).
Future<void> _approveMika(
  WidgetTester tester,
  ScanSessionController controller,
  _X2slService service,
) async {
  await _tap(tester, 'scan-review-row-c-mika');
  await _tap(tester, 'scan-review-apply');
  expect(service.commits, ['c-mika']);
}

/// 보드: 남은 형제를 한 명씩 보류(검토 대기 저장).
Future<void> _holdSiblings(WidgetTester tester) async {
  for (final id in _siblings) {
    await _tap(tester, 'scan-review-hold-c-$id');
  }
}

/// 홈 · 스캔 탭 판정과 남은 후보를 한 줄로(실패 기록용).
String _lockState(ScanSessionController controller) {
  final rows = [
    for (final candidate in controller.candidates.values)
      '${candidate.id}@${candidate.revision}'
          '(saved:${controller.isPendingReviewSaved(candidate)}'
          ',resolved:${controller.candidateResolution(candidate)})',
  ];
  return 'home=${homeScanPopupBusy(controller)} '
      'view=${scanTabViewFor(controller)} '
      'header=${ScanHeaderStatus.of(controller).activity} '
      'candidates=$rows';
}

void _expectStartOpen(ScanSessionController controller) {
  final state = _lockState(controller);
  printOnFailure(state);
  expect(homeScanPopupBusy(controller), isNull, reason: state);
  expect(
    ScanHeaderStatus.of(controller).activity,
    ScanHeaderActivity.idle,
    reason: state,
  );
}

bool _hasImage(ScannerCandidate candidate) =>
    !identical(scannerCandidateWithoutReviewImages(candidate), candidate);

/// 다시 연 결과의 미카(S6FA): 승인 revision · approved · stage approved · A · 이미지 0(FB-10c) · 적용함.
void _expectReopenedMikaA(ScanSessionController controller, int revision) {
  final mika = controller.candidates['c-mika']!;
  expect(mika.revision, revision);
  expect(mika.approved, isTrue);
  expect(_hasImage(mika), isFalse);
  expect(controller.candidateResolution(mika), isTrue);
  final applied = studentReconciliationAppliedOf(mika);
  if (applied.isNotEmpty) {
    expect(applied.single.stage, StudentReconciliationStage.approved);
    expect(applied.single.grade.wireName, 'A');
  }
}

/// 형제 3명이 모두 지금 revision 그대로 검토 대기에 저장되어 있고 폐기가 꺼져 있다.
void _expectSiblingsSaved(ScanSessionController controller, int revision) {
  for (final id in _siblings) {
    final candidate = controller.candidates['c-$id']!;
    expect(candidate.revision, revision, reason: id);
    expect(controller.isPendingReviewSaved(candidate), isTrue, reason: id);
    expect(controller.isPendingReviewLocked(candidate), isTrue, reason: id);
  }
}

void main() {
  group('재현: 남은 전체 스캔 학생을 보류한 뒤 홈 스캔 시작', () {
    testWidgets('XB 경로: 제안 적용 → 별도 승인 · commit → 최근 결과 다시 열기 → 3명 한 명씩 보류', (
      tester,
    ) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      final session = await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _applyMikaProposal(tester, controller);
      await _approveMika(tester, controller, service);
      expect(controller.candidates.containsKey('c-mika'), isFalse);
      // S6FA 실기 확인: 최근 결과 다시 열기 = 승인함 · 등급 A(적용한 후보가 다시 보인다).
      controller.openRecent(_recentOf(controller, session));
      await _pumpBoard(tester, controller);
      _expectReopenedMikaA(controller, 3);
      await _holdSiblings(tester);
      expect(
        [for (final d in service.defers) '${d.candidateId}@${d.revision}'],
        [for (final id in _siblings) 'c-$id@1'],
      );
      _expectSiblingsSaved(controller, 1);
      _expectStartOpen(controller);
      // 스캔 탭은 다시 연 결과 보드를 그대로 보인다(적용함 미카 · 검토 대기 3명), 머리글 점 없음.
      expect(scanTabViewFor(controller), ScanTabView.session);
      expect(_key('scan-review-row-c-mika'), findsOneWidget);
      expect(
        ScanHeaderStatus.of(controller).showsTabDot(onScanTab: false),
        isFalse,
      );
      _expectReopenedMikaA(controller, 3);
      expect(controller.pendingReviewShown, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('다시 열지 않음: 제안 적용 → 별도 승인 · commit → 3명 한 명씩 보류', (
      tester,
    ) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _applyMikaProposal(tester, controller);
      await _approveMika(tester, controller, service);
      await _holdSiblings(tester);
      _expectSiblingsSaved(controller, 1);
      _expectStartOpen(controller);
      expect(scanTabViewFor(controller), ScanTabView.pick);
    });

    testWidgets('보류 먼저 → 제안 적용(가족 values 바뀜, 형제 revision 오름) → 별도 승인 · commit', (
      tester,
    ) async {
      final service = _X2slService()..familyValuesChange = true;
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _holdSiblings(tester);
      _expectSiblingsSaved(controller, 1);
      await _applyMikaProposal(tester, controller);
      // 형제는 snapshot 다시 읽기로 rev2(가족 다시 분석) — 학생 id · values가 같아 저장 표시가 rev2로 옮겨졌다.
      _expectSiblingsSaved(controller, 2);
      await _approveMika(tester, controller, service);
      _expectStartOpen(controller);
      expect(scanTabViewFor(controller), ScanTabView.pick);
      // 다시 저장하지 않았다(검토 대기 행은 처음 저장한 rev1 그대로).
      expect([for (final d in service.defers) d.revision], [1, 1, 1]);
    });

    testWidgets('보류 먼저 → 제안 적용(인연 랭크만, 형제 그대로) → 별도 승인 · commit', (
      tester,
    ) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _holdSiblings(tester);
      await _applyMikaProposal(tester, controller);
      _expectSiblingsSaved(controller, 1);
      await _approveMika(tester, controller, service);
      _expectStartOpen(controller);
      expect(scanTabViewFor(controller), ScanTabView.pick);
    });

    testWidgets('보드 일괄 적용(deferIds): 제안 적용 → n명 한 번에 적용 = 미카 commit + 3명 저장', (
      tester,
    ) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _applyMikaProposal(tester, controller);
      await _tap(tester, 'scan-review-bulk-apply');
      expect(service.commits, ['c-mika']);
      expect(service.defers, hasLength(3));
      _expectSiblingsSaved(controller, 1);
      _expectStartOpen(controller);
      expect(scanTabViewFor(controller), ScanTabView.pick);
    });

    testWidgets('reconciliation 없는 세션: 한 명 적용 → 다시 열기 → 3명 보류', (tester) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      final session = await _scan(tester, controller, service, family: false);
      await controller.applyStudentCandidate(controller.candidates['c-mika']!);
      await tester.pump();
      expect(service.commits, ['c-mika']);
      controller.openRecent(_recentOf(controller, session));
      await _pumpBoard(tester, controller);
      await _holdSiblings(tester);
      _expectSiblingsSaved(controller, 1);
      _expectStartOpen(controller);
      expect(scanTabViewFor(controller), ScanTabView.session);
      _expectReopenedMikaA(controller, 2);
    });
  });

  group('지키는 규칙', () {
    testWidgets('저장 뒤 실제로 고친 후보는 다시 저장 필요(형제 다시 읽기가 와도 잠금 유지)', (tester) async {
      final service = _X2slService()..familyValuesChange = true;
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _holdSiblings(tester);
      await _applyMikaProposal(tester, controller);
      await _approveMika(tester, controller, service);
      _expectStartOpen(controller);

      // 히나를 저장 뒤 고쳐 재검증: rev2 → rev3(값 바뀜). 가족 values가 바뀌어 다른 형제도 rev3이 된다.
      final hina = controller.candidates['c-hina']!;
      final values = Map<String, dynamic>.from(hina.payload['values'] as Map)
        ..['level'] = 87;
      await controller.revalidateStudentCandidate(
        hina,
        {...studentReviewRequestPayload(hina.payload), 'values': values},
        null,
        const <String>{},
      );
      await tester.pumpAndSettle();
      final edited = controller.candidates['c-hina']!;
      expect(edited.revision, 3);
      expect(controller.isPendingReviewSaved(edited), isFalse);
      expect(controller.isPendingReviewLocked(edited), isTrue);
      for (final id in ['himari_battle', 'toki']) {
        final sibling = controller.candidates['c-$id']!;
        expect(sibling.revision, 3, reason: id);
        expect(controller.isPendingReviewSaved(sibling), isTrue, reason: id);
      }
      expect(homeScanPopupBusy(controller), HomeScanPopupBusy.review);
      expect(scanTabViewFor(controller), ScanTabView.session);

      // 다른 형제의 재검증이 가족을 다시 바꿔도(히나 rev4) 고친 히나는 저장 표시가 옮겨지지 않는다.
      final toki = controller.candidates['c-toki']!;
      await controller.revalidateStudentCandidate(
        toki,
        {
          ...studentReviewRequestPayload(toki.payload),
          'values': {
            ...Map<String, dynamic>.from(toki.payload['values'] as Map),
            'level': 86,
          },
        },
        null,
        const <String>{},
      );
      await tester.pumpAndSettle();
      expect(controller.candidates['c-hina']!.revision, 4);
      expect(
        controller.isPendingReviewSaved(controller.candidates['c-hina']!),
        isFalse,
      );
      expect(homeScanPopupBusy(controller), HomeScanPopupBusy.review);

      // 다시 보류하면(재검증으로 검토 필요가 풀린 행이라 상세의 보류) 그 revision을 저장하고 열린다.
      await _pumpBoard(tester, controller);
      for (final id in ['hina', 'toki']) {
        await _tap(tester, 'scan-review-row-c-$id');
        await _tap(tester, 'scan-review-detail-hold');
      }
      expect(
        [for (final d in service.defers) '${d.candidateId}@${d.revision}'],
        ['c-hina@1', 'c-himari_battle@1', 'c-toki@1', 'c-hina@4', 'c-toki@4'],
      );
      _expectStartOpen(controller);
    });

    testWidgets('재시작 뒤 검토 대기 복원 · N명 · 폐기 꺼짐 · 복원 보드 판정 그대로', (tester) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final first = await _ready(tester, service);
      final session = await _scan(tester, first, service);
      await _pumpBoard(tester, first);
      await _applyMikaProposal(tester, first);
      await _approveMika(tester, first, service);
      first.openRecent(_recentOf(first, session));
      await _pumpBoard(tester, first);
      await _holdSiblings(tester);
      _expectStartOpen(first);
      await tester.pumpWidget(const SizedBox());

      // 재시작: 새 컨트롤러(최근 기록 없음)가 검토 대기를 읽는다.
      final restarted = await _ready(tester, service);
      await tester.pump();
      restarted.maybeLoadPendingReview();
      await tester.pump();
      await tester.pump();
      expect(restarted.pendingReviewCount, 3);
      expect(restarted.recent, isEmpty);
      expect(homeScanPopupBusy(restarted), isNull);
      expect(scanTabViewFor(restarted), ScanTabView.pick);

      await restarted.openPendingReview();
      await tester.pump();
      expect(restarted.pendingReviewShown, isTrue);
      expect(restarted.candidates, hasLength(3));
      _expectSiblingsSaved(restarted, 1);
      expect(scanTabViewFor(restarted), ScanTabView.session);
      // 복원 보드를 보는 동안은 X2SL 전과 같다(머리글 idle · 진행 중 막음).
      expect(ScanHeaderStatus.of(restarted).activity, ScanHeaderActivity.idle);
      expect(homeScanPopupBusy(restarted), HomeScanPopupBusy.session);
      restarted.closePendingReview();
      await tester.pump();
      expect(homeScanPopupBusy(restarted), isNull);
      expect(restarted.pendingReviewCount, 3);
    });

    testWidgets('다른 세션 · generation의 저장 표시는 옮기지 않는다', (tester) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      final first = await _scan(tester, controller, service);
      await _pumpBoard(tester, controller);
      await _tap(tester, 'scan-review-hold-c-hina');
      final firstHina = controller.candidates['c-hina']!;
      expect(controller.isPendingReviewSaved(firstHina), isTrue);

      // 두 번째 전체 스캔(같은 후보 id, 다른 세션 · generation)에서 가족 values가 바뀐다.
      service.familyValuesChange = true;
      final second = await _scan(tester, controller, service);
      expect(second.generation, isNot(first.generation));
      await _pumpBoard(tester, controller);
      await _applyMikaProposal(tester, controller);
      final secondHina = controller.candidates['c-hina']!;
      expect(secondHina.sessionId, second.id);
      expect(secondHina.revision, 2);
      expect(controller.isPendingReviewSaved(secondHina), isFalse);
      expect(controller.isPendingReviewLocked(secondHina), isFalse);

      // 첫 세션 기록의 히나는 rev1 저장 그대로.
      final recorded = _recentOf(
        controller,
        first,
      ).candidates.firstWhere((candidate) => candidate.id == 'c-hina');
      expect(recorded.revision, 1);
      expect(controller.isPendingReviewSaved(recorded), isTrue);
      expect(homeScanPopupBusy(controller), HomeScanPopupBusy.review);
    });

    testWidgets('폐기한 후보도 다시 연 결과에서 잠금으로 세지 않는다', (tester) async {
      final service = _X2slService();
      addTearDown(service.dispose);
      final controller = await _ready(tester, service);
      final session = await _scan(tester, controller, service, family: false);
      await controller.discardStudentCandidate(
        controller.candidates['c-mika']!,
      );
      await tester.pump();
      expect(controller.candidates.containsKey('c-mika'), isFalse);
      controller.openRecent(_recentOf(controller, session));
      await tester.pump();
      final mika = controller.candidates['c-mika']!;
      expect(controller.candidateResolution(mika), isFalse);
      // 형제 3명이 남아 아직 잠김.
      expect(homeScanPopupBusy(controller), HomeScanPopupBusy.review);
      await _pumpBoard(tester, controller);
      await _holdSiblings(tester);
      _expectStartOpen(controller);
      expect(scanTabViewFor(controller), ScanTabView.session);
    });
  });
}
