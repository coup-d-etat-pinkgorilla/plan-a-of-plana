// ㉓ 피드백 7 D(CM 12-06 06:50 · MMC 02:13 측정): 학생 보드 `검증된 n명 모두 저장` 동안 commit마다 하던 현재값 다시
// 읽기(`state.get`)를 끝에 한 번만 한다. 묶음 밖 한 명 적용은 지금처럼 commit마다 다시 읽는다.
import 'dart:async';

import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_review_board_adapter.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

/// 세션 시작만 받고 후보 · 끝 이벤트는 시험이 낸다. 현재값 읽기 횟수를 센다.
class _CountingService extends MockAppService with F3dScannedHistory {
  _CountingService() : super(fullStudentCatalog: true);

  final StreamController<ScannerEvent> events = StreamController.broadcast();
  ScannerSession? session;
  int stateLoads = 0;
  var _sequence = 0;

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
    id: 'g23-7d-session',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
  );

  @override
  Future<RepositoryState> loadRepositoryState(String profileId) {
    stateLoads += 1;
    return super.loadRepositoryState(profileId);
  }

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

  /// 레벨만 바꾼 학생 후보 하나(계산 검증 `verified`).
  ScannerCandidate studentCandidate(String studentId, int level) {
    final session = this.session!;
    final candidate = ScannerCandidate(
      id: 'candidate-$studentId',
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.student,
      payload: {
        'version': 1,
        'student_id': studentId,
        'values': {'level': level},
      },
      evidence: const [
        ScannerFieldEvidence(
          field: 'level',
          status: 'ok',
          source: 'fixture',
          confidence: 0.99,
        ),
        ScannerFieldEvidence(
          field: 'student_stat_validation',
          status: 'verified',
          source: 'student_stats_v1',
          confidence: 1,
        ),
      ],
      reviewRequired: false,
      approved: false,
    );
    emit(ScannerEventKind.candidate, {
      'candidate': {
        'candidate_id': candidate.id,
        'session_id': candidate.sessionId,
        'generation': candidate.generation,
        'revision': candidate.revision,
        'scan_kind': 'student',
        'payload': candidate.payload,
        'evidence': [
          for (final item in candidate.evidence)
            {
              'field': item.field,
              'status': item.status,
              'source': item.source,
              'confidence': item.confidence,
              'note': item.note,
            },
        ],
        'review_required': false,
        'approved': false,
        'audit': const <dynamic>[],
      },
    });
    return candidate;
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

Future<ScanSessionController> _startedController(
  WidgetTester tester,
  _CountingService service,
) async {
  final controller = ScanSessionController(service: service);
  addTearDown(controller.dispose);
  controller.ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  await controller.selectProfile(
    profiles.firstWhere(
      (profile) => profile.selected,
      orElse: () => profiles.first,
    ),
  );
  await tester.pump();
  controller
    ..chooseTarget('mock-window')
    ..selectKind(ScannerKind.student, studentScanMode: StudentScanMode.full);
  unawaited(controller.start());
  await tester.pump();
  await tester.pump();
  expect(controller.stage, ScanSessionStage.running);
  return controller;
}

/// 확정 레벨이 있는 학생 [count]명의 바뀐 레벨 후보.
List<ScannerCandidate> _candidates(
  ScanSessionController controller,
  _CountingService service,
  int count,
) {
  final students = [...?controller.repositoryState?.students]
    ..sort((a, b) => a.studentId.compareTo(b.studentId));
  final owned = [
    for (final student in students)
      if (student.values['level'] is int) student,
  ].take(count).toList();
  expect(owned, hasLength(count));
  return [
    for (final student in owned)
      service.studentCandidate(
        student.studentId,
        switch (student.values['level'] as int) {
          final level when level >= 90 => level - 1,
          final level => level + 1,
        },
      ),
  ];
}

void main() {
  testWidgets('묶음 저장은 현재값을 끝에 한 번만 다시 읽는다', (tester) async {
    final service = _CountingService();
    addTearDown(service.dispose);
    final controller = await _startedController(tester, service);
    final candidates = _candidates(controller, service, 3);
    service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
    await tester.pump();
    final start = controller.repositoryRevision!;
    final actions = ScanReviewBoardControllerActions(controller);
    expect(actions, isA<ScanStudentReviewBatchActions>());

    final before = service.stateLoads;
    final run = await actions.batch(
      () => runScanReviewVerifiedSave(
        candidates: candidates,
        startRevision: start,
        actions: actions,
        stillVerified: (_) => true,
      ),
    );
    expect(run.appliedIds, [for (final item in candidates) item.id]);
    expect(run.repositoryRevision, start + 3);
    expect(service.stateLoads - before, 1, reason: '세 명 저장 · 다시 읽기 한 번');
    expect(controller.repositoryRevision, start + 3);
    expect(controller.repositoryState?.revision, start + 3);
    for (final candidate in candidates) {
      final id = candidate.payload['student_id'] as String;
      final saved = controller.repositoryState!.students.firstWhere(
        (student) => student.studentId == id,
      );
      expect(
        saved.values['level'],
        (candidate.payload['values'] as Map)['level'],
      );
    }
  });

  testWidgets('묶음 밖 한 명 적용은 commit마다 다시 읽는다', (tester) async {
    final service = _CountingService();
    addTearDown(service.dispose);
    final controller = await _startedController(tester, service);
    final candidates = _candidates(controller, service, 2);
    service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
    await tester.pump();
    var revision = controller.repositoryRevision!;
    final before = service.stateLoads;
    for (final candidate in candidates) {
      final approved = await controller.approveStudentCandidate(candidate);
      revision = await controller.commitApprovedStudentCandidate(
        approved,
        expectedRepositoryRevision: revision,
      );
    }
    expect(service.stateLoads - before, 2);
    expect(controller.repositoryState?.revision, revision);
  });
}
