// X2S: 학생 스캔 검토 대기(contracts/student-scan-review-v1, XB 17:41 소비 계약) — 사용자 결정 2026-10-29 D1~D4.
// 서비스 응답 검증(defer · pending · 미식별 null 꼴), Mock 대기 저장 · 복원, 컨트롤러(적용 · 대기 · 멈춤 · review_queue_full ·
// 같은 의도 재전송 · 복원 적용 · 계정 교체 · 스캔 중), 보드(결과 줄 · 보류 → 대기 · 미식별 행 · 복원 행 폐기 꺼짐),
// 스캔 탭(검토 대기 N명 버튼 · 복원 보드 · 닫기), 1280×720 · 1920×1080 · 2560×1440 넘침 0.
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
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_review_board_adapter.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:ba_planner_v7/ui/widgets/asset_image_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';
import 'fixtures/scan_review_board_fixture.dart';

// ---- 서비스 wire ----

const _unidentified = <String, dynamic>{
  'version': 1,
  'student_id': null,
  'values': <String, dynamic>{},
  'provenance': <String, dynamic>{},
};

Map<String, dynamic> _candidateWire({
  String id = 'c1',
  String session = 's1',
  int generation = 1,
  int revision = 1,
  Map<String, dynamic>? payload,
  bool reviewRequired = true,
  bool approved = false,
}) => {
  'candidate_id': id,
  'session_id': session,
  'generation': generation,
  'revision': revision,
  'scan_kind': 'student',
  'payload':
      payload ??
      {
        'version': 1,
        'student_id': 'aru',
        'values': {'level': 80},
      },
  'evidence': <dynamic>[],
  'review_required': reviewRequired,
  'approved': approved,
  'audit': <dynamic>[],
};

Map<String, dynamic> _pendingWire({
  Map<String, dynamic>? session,
  Map<String, dynamic>? snapshot,
  List<Map<String, dynamic>>? candidates,
  Map<String, dynamic> extra = const {},
}) => {
  'profile_id': 'p1',
  'revision': 7,
  'session':
      session ??
      {
        'session_id': 'r1',
        'generation': 3,
        'scan_kind': 'student',
        'student_scan_mode': 'single',
      },
  'snapshot':
      snapshot ??
      {
        'control_state': 'terminal',
        'reason': null,
        'terminal': 'completed',
        'session_id': 'r1',
        'generation': 3,
        'scan_kind': 'student',
        'last_sequence': 0,
        'events': <dynamic>[],
        'candidates':
            candidates ??
            [
              _candidateWire(id: 'c1', session: 'r1', generation: 3),
              _candidateWire(
                id: 'c2',
                session: 'r1',
                generation: 3,
                revision: 2,
                payload: _unidentified,
              ),
            ],
      },
  ...extra,
};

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

/// 요청 하나를 보내고 [response]로 답한다. 결과(또는 던진 오류)와 보낸 요청을 돌려준다.
Future<({Object? result, Map<String, dynamic> request})> _roundTrip(
  Future<Object?> Function(ScannerProtocolClient scanner) call,
  Map<String, dynamic> response,
) async {
  final process = _FakeProcess();
  final transport = PlanningProtocolClient(() async => process);
  final scanner = ScannerProtocolClient(transport);
  await transport.start();
  final future = call(scanner);
  final request = jsonDecode(process.writes.last) as Map<String, dynamic>;
  process.respond(request, response);
  Object? result;
  try {
    result = await future;
  } catch (error) {
    result = error;
  }
  await scanner.dispose();
  await transport.dispose();
  return (result: result, request: request);
}

const _wireSession = ScannerSession(
  id: 's1',
  generation: 1,
  kind: ScannerKind.student,
);

ScannerCandidate _wireCandidate() =>
    ScannerCandidate.fromWire(_candidateWire(revision: 4));

Future<Object?> _defer(Map<String, dynamic> response) async =>
    (await _roundTrip(
      (scanner) => scanner.deferScannerCandidate(
        _wireSession,
        _wireCandidate(),
        profileId: 'p1',
        expectedRepositoryRevision: 7,
        idempotencyKey: 'k1',
      ),
      response,
    )).result;

Map<String, dynamic> _deferOk({Map<String, dynamic> extra = const {}}) => {
  'candidate_id': 'c1',
  'candidate_revision': 4,
  'profile_id': 'p1',
  'revision': 8,
  'disposition': 'pending_review',
  ...extra,
};

Future<Object?> _pending(Map<String, dynamic> response) async =>
    (await _roundTrip(
      (scanner) => scanner.pendingScannerReview('p1'),
      response,
    )).result;

Future<Object?> _get(Map<String, dynamic> payload) async => (await _roundTrip(
  (scanner) => scanner.getScannerCandidate(_wireSession, 'c1'),
  {'candidate': _candidateWire(payload: payload)},
)).result;

// ---- Mock · 컨트롤러 ----

/// 세션 시작만 받고 후보 · 끝 이벤트는 시험이 낸다. defer · pending은 Mock 그대로 하되 횟수 · 요청을 적고, 정한 후보의 defer를
/// 실패시키거나 응답을 잃게 한다(저장은 됨).
class _X2sService extends MockAppService with F3dScannedHistory {
  _X2sService() : super(fullStudentCatalog: true);

  final StreamController<ScannerEvent> events = StreamController.broadcast();
  ScannerSession? session;
  final List<({String candidateId, int expected, String key})> defers = [];
  final List<({String candidateId, int expected})> commits = [];
  final Map<String, Object> failDefer = {};
  bool loseNextDeferResponse = false;
  int pendingCalls = 0;

  /// 있으면 pending 응답이 이 Future를 기다린다(늦은 응답 시험).
  Completer<void>? pendingGate;

  /// 있으면 pending이 이 오류로 실패한다.
  Object? failPending;
  var _sessions = 0;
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
  }) async {
    _sessions += 1;
    _sequence = 0;
    return session = ScannerSession(
      id: 'x2s-session-$_sessions',
      generation: _sessions,
      kind: kind,
      studentScanMode: studentScanMode,
    );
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

  /// 학생 후보(계산 검증 `verified`). [review]면 백엔드 검토 필요(`review_required`) · 레벨 근거 uncertain, [unknown]이면 미식별의
  /// 정확한 꼴(검토 필요).
  ScannerCandidate candidate(
    String id, {
    String? studentId,
    Map<String, dynamic> values = const {},
    bool review = false,
    bool unknown = false,
  }) {
    final session = this.session!;
    final payload = unknown
        ? Map<String, dynamic>.from(_unidentified)
        : {'version': 1, 'student_id': studentId, 'values': values};
    final evidence = [
      if (unknown)
        const ScannerFieldEvidence(
          field: 'student_id',
          status: 'uncertain',
          source: 'fixture',
          confidence: 0.2,
        )
      else
        ScannerFieldEvidence(
          field: 'level',
          status: review ? 'uncertain' : 'ok',
          source: 'fixture',
          confidence: review ? 0.6 : 0.99,
        ),
      if (!unknown)
        const ScannerFieldEvidence(
          field: 'student_stat_validation',
          status: 'verified',
          source: 'student_stats_v1',
          confidence: 1,
        ),
    ];
    final result = ScannerCandidate(
      id: id,
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.student,
      payload: payload,
      evidence: evidence,
      reviewRequired: review || unknown,
      approved: false,
    );
    emit(ScannerEventKind.candidate, {
      'candidate': {
        'candidate_id': result.id,
        'session_id': result.sessionId,
        'generation': result.generation,
        'revision': result.revision,
        'scan_kind': 'student',
        'payload': result.payload,
        'evidence': [
          for (final item in result.evidence)
            {
              'field': item.field,
              'status': item.status,
              'source': item.source,
              'confidence': item.confidence,
              'note': item.note,
            },
        ],
        'review_required': result.reviewRequired,
        'approved': false,
        'audit': const <dynamic>[],
      },
    });
    return result;
  }

  @override
  Future<ScannerDeferResult> deferScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) async {
    defers.add((
      candidateId: candidate.id,
      expected: expectedRepositoryRevision,
      key: idempotencyKey,
    ));
    final failure = failDefer[candidate.id];
    if (failure != null) throw failure;
    final result = await super.deferScannerCandidate(
      session,
      candidate,
      profileId: profileId,
      expectedRepositoryRevision: expectedRepositoryRevision,
      idempotencyKey: idempotencyKey,
    );
    if (loseNextDeferResponse) {
      loseNextDeferResponse = false;
      throw TimeoutException('response lost by test');
    }
    return result;
  }

  @override
  Future<ScannerPendingReview> pendingScannerReview(String profileId) async {
    pendingCalls += 1;
    final gate = pendingGate;
    if (gate != null) await gate.future;
    final failure = failPending;
    if (failure != null) throw failure;
    return super.pendingScannerReview(profileId);
  }

  @override
  Future<Map<String, dynamic>> commitScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) {
    commits.add((
      candidateId: candidate.id,
      expected: expectedRepositoryRevision,
    ));
    return super.commitScannerCandidate(
      session,
      candidate,
      profileId: profileId,
      expectedRepositoryRevision: expectedRepositoryRevision,
      idempotencyKey: idempotencyKey,
    );
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

const _target = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 확정값이 있는 학생 [count]명(id 순).
List<ConfirmedStudentState> _owned(
  ScanSessionController controller,
  int count,
) {
  final students = [
    for (final student in [...?controller.repositoryState?.students])
      if (student.values['level'] is int) student,
  ]..sort((a, b) => a.studentId.compareTo(b.studentId));
  expect(students.length, greaterThanOrEqualTo(count));
  return students.take(count).toList(growable: false);
}

Map<String, dynamic> _changedLevel(ConfirmedStudentState student) {
  final level = student.values['level'] as int;
  return {'level': level >= 90 ? level - 1 : level + 1};
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

Future<RepositoryProfile> _selected(MockAppService service) async {
  final profiles = await service.listProfiles();
  return profiles.firstWhere(
    (profile) => profile.selected,
    orElse: () => profiles.first,
  );
}

/// 화면 없이: 계정 · 창 · 학생 전체 시작까지.
Future<ScanSessionController> _startedController(
  WidgetTester tester,
  _X2sService service,
) async {
  final controller = await _idleController(tester, service);
  controller
    ..chooseTarget('mock-window')
    ..selectKind(ScannerKind.student, studentScanMode: StudentScanMode.full);
  unawaited(controller.start());
  await tester.pump();
  await tester.pump();
  expect(controller.stage, ScanSessionStage.running);
  return controller;
}

Future<ScanSessionController> _idleController(
  WidgetTester tester,
  _X2sService service,
) async {
  final controller = ScanSessionController(service: service);
  addTearDown(controller.dispose);
  controller.ensureStarted();
  await tester.pump();
  await controller.selectProfile(await _selected(service));
  await tester.pump();
  return controller;
}

/// 시험이 Mock에 직접 검토 대기 [count]행을 저장한다(앱이 읽기 전 상태). 저장한 후보를 돌려준다.
Future<List<ScannerCandidate>> _seedPending(
  _X2sService service,
  int count,
) async {
  final profile = await _selected(service);
  final state = await service.loadRepositoryState(profile.id);
  final students = [
    for (final student in state.students)
      if (student.values['level'] is int) student,
  ]..sort((a, b) => a.studentId.compareTo(b.studentId));
  const session = ScannerSession(
    id: 'x2s-seed',
    generation: 99,
    kind: ScannerKind.student,
  );
  var revision = state.revision;
  final saved = <ScannerCandidate>[];
  for (var index = 0; index < count; index += 1) {
    final student = students[index];
    final candidate = ScannerCandidate(
      id: 'seed-$index',
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.student,
      payload: {
        'version': 1,
        'student_id': student.studentId,
        'values': _changedLevel(student),
      },
      evidence: const [
        ScannerFieldEvidence(
          field: 'student_stat_validation',
          status: 'verified',
          source: 'student_stats_v1',
          confidence: 1,
        ),
      ],
      reviewRequired: true,
      approved: false,
    );
    revision = (await service.deferScannerCandidate(
      session,
      candidate,
      profileId: profile.id,
      expectedRepositoryRevision: revision,
      idempotencyKey: 'seed-$index',
    )).revision;
    saved.add(candidate);
  }
  service.defers.clear();
  return saved;
}

/// 셸을 띄우고 창을 연결한 뒤 스캔 탭을 연다.
Future<ScanSessionController> _openShellScanTab(
  WidgetTester tester,
  _X2sService service, {
  Size size = const Size(2560, 1392),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  final page = tester.widget<ScanTabPage>(
    find.byType(ScanTabPage, skipOffstage: false),
  );
  page.connectedTarget!.connect(_target);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('top-tab-scan')));
  await tester.pumpAndSettle();
  return page.controller;
}

Finder _key(String value) => find.byKey(ValueKey(value));

String _label(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      Text(:final data) => data ?? '',
      BaChip(:final label) => label,
      TonalButton(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

bool _enabled(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      TonalButton(:final onPressed) => onPressed != null,
      RailButton(:final onPressed) => onPressed != null,
      // SC1 C11: 폐기 · 다음은 우측 트림 버튼이라 key가 키트 KitPressable에 붙는다.
      KitPressable(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

// ---- 보드 단독 ----

/// 가짜 actions + 검토 대기 저장. [failDeferIds]의 defer는 던진다.
class _DeferFake extends FakeScanReviewActions
    implements ScanStudentReviewDeferActions {
  final Set<String> failDeferIds = {};

  @override
  Future<int> defer(
    ScannerCandidate candidate, {
    required int expectedRepositoryRevision,
  }) async {
    calls.add('defer:${candidate.id}:$expectedRepositoryRevision');
    if (failDeferIds.contains(candidate.id)) {
      throw BackendRemoteException(
        code: 'review_queue_full',
        message: 'queue full by test',
      );
    }
    return expectedRepositoryRevision + 1;
  }
}

ScannerCandidate _unknownCandidate(String id) => ScannerCandidate(
  id: id,
  sessionId: 'review-session',
  generation: 1,
  revision: 1,
  kind: ScannerKind.student,
  payload: Map<String, dynamic>.from(_unidentified),
  evidence: const [
    ScannerFieldEvidence(
      field: 'student_id',
      status: 'uncertain',
      source: 'fixture',
      confidence: 0.2,
    ),
  ],
  reviewRequired: true,
  approved: false,
);

/// 시안 후보 11 + 맨 앞 검토 필요(백엔드 review_required) 1 + 맨 뒤 미식별 1.
List<ScannerCandidate> _mixedCandidates() => [
  scanReviewCandidate('c-mika-review', 'mika', {
    ...scanReviewFixtureBase(),
    'level': 89,
  }, reviewRequired: true),
  ...scanReviewFixtureCandidates(),
  _unknownCandidate('c-unknown'),
];

Future<(_DeferFake, GlobalKey<ScanReviewBoardHarnessState>)> _pumpHarness(
  WidgetTester tester, {
  Size size = const Size(2560, 1392),
  _DeferFake? actions,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = actions ?? _DeferFake();
  final key = GlobalKey<ScanReviewBoardHarnessState>();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          key: key,
          actions: fake,
          candidates: _mixedCandidates(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (fake, key);
}

void main() {
  group('service wire (defer · pending · 미식별)', () {
    test(
      'defer sends exactly the seven commit fields and parses the typed result',
      () async {
        final trip = await _roundTrip(
          (scanner) => scanner.deferScannerCandidate(
            _wireSession,
            _wireCandidate(),
            profileId: 'p1',
            expectedRepositoryRevision: 7,
            idempotencyKey: 'k1',
          ),
          _deferOk(),
        );
        expect(trip.request['method'], 'scanner.candidate.defer');
        expect(trip.request['payload'], {
          'session_id': 's1',
          'generation': 1,
          'candidate_id': 'c1',
          'candidate_revision': 4,
          'profile_id': 'p1',
          'expected_repository_revision': 7,
          'idempotency_key': 'k1',
        });
        final result = trip.result as ScannerDeferResult;
        expect(
          (result.candidateId, result.candidateRevision, result.profileId),
          ('c1', 4, 'p1'),
        );
        expect(result.revision, 8);
      },
    );

    test(
      'defer rejects unknown fields, another disposition and a mismatched candidate',
      () async {
        expect(
          await _defer(_deferOk(extra: {'approved': false})),
          isA<BackendProtocolException>(),
        );
        expect(
          await _defer({..._deferOk(), 'disposition': 'committed'}),
          isA<BackendProtocolException>(),
        );
        expect(
          await _defer(Map.of(_deferOk())..remove('disposition')),
          isA<BackendProtocolException>(),
        );
        expect(
          await _defer({..._deferOk(), 'candidate_revision': 5}),
          isA<FormatException>(),
        );
        expect(
          await _defer({..._deferOk(), 'profile_id': 'p2'}),
          isA<FormatException>(),
        );
      },
    );

    test(
      'review_queue_full and profile_mismatch arrive as typed remote errors',
      () async {
        for (final code in [
          'review_queue_full',
          'profile_mismatch',
          'persistence_deferred',
        ]) {
          final error = await _defer({
            'error': {'code': code, 'message': 'by test'},
          });
          expect(error, isA<BackendRemoteException>());
          expect((error as BackendRemoteException).code, code);
        }
      },
    );

    test(
      'pending parses the restored single-student session and its candidates',
      () async {
        final trip = await _roundTrip(
          (scanner) => scanner.pendingScannerReview('p1'),
          _pendingWire(),
        );
        expect(trip.request['method'], 'scanner.review.pending');
        expect(trip.request['payload'], {'profile_id': 'p1'});
        final review = trip.result as ScannerPendingReview;
        expect(review.profileId, 'p1');
        expect(review.revision, 7);
        expect(review.session.id, 'r1');
        expect(review.session.generation, 3);
        expect(review.session.studentScanMode, StudentScanMode.single);
        expect(review.candidates.map((item) => item.id), ['c1', 'c2']);
        expect(review.candidates.map((item) => item.unidentifiedStudent), [
          false,
          true,
        ]);
        expect(
          review.candidates.every(
            (item) => item.reviewRequired && !item.approved,
          ),
          isTrue,
        );
      },
    );

    test(
      'pending rejects extra fields, other modes, mismatched or approved content',
      () async {
        expect(
          await _pending(_pendingWire(extra: {'note': 'x'})),
          isA<BackendProtocolException>(),
        );
        expect(
          await _pending(
            _pendingWire(
              session: {
                'session_id': 'r1',
                'generation': 3,
                'scan_kind': 'student',
                'student_scan_mode': 'full',
              },
            ),
          ),
          isA<BackendProtocolException>(),
        );
        final mismatch = _pendingWire();
        (mismatch['snapshot'] as Map)['generation'] = 4;
        expect(await _pending(mismatch), isA<BackendProtocolException>());
        expect(
          await _pending(
            _pendingWire(
              candidates: [
                _candidateWire(session: 'r1', generation: 3, approved: true),
              ],
            ),
          ),
          isA<FormatException>(),
        );
        expect(
          await _pending(
            _pendingWire(
              candidates: [
                _candidateWire(
                  session: 'r1',
                  generation: 3,
                  payload: {
                    ..._unidentified,
                    'values': {'level': 1},
                  },
                ),
              ],
            ),
          ),
          isA<BackendProtocolException>(),
        );
      },
    );

    test(
      'student_id null is accepted only in the exact unidentified form',
      () async {
        final exact = await _get(Map.of(_unidentified));
        expect(exact, isA<ScannerCandidate>());
        expect((exact as ScannerCandidate).unidentifiedStudent, isTrue);
        for (final payload in <Map<String, dynamic>>[
          {
            ..._unidentified,
            'values': {'level': 1},
          },
          {
            ..._unidentified,
            'provenance': {'source': 'x'},
          },
          {..._unidentified, 'note': 'extra'},
          Map.of(_unidentified)..remove('provenance'),
          {..._unidentified, 'version': 2},
          {..._unidentified, 'student_id': 7},
        ]) {
          expect(
            await _get(payload),
            isA<BackendProtocolException>(),
            reason: '$payload',
          );
        }
        expect(isUnidentifiedStudentPayload(_unidentified), isTrue);
        expect(
          isUnidentifiedStudentPayload({..._unidentified, 'version': 1.0}),
          isFalse,
        );
        // 보통 학생 후보는 그대로다.
        expect(
          await _get({
            'version': 1,
            'student_id': 'aru',
            'values': <String, dynamic>{},
          }),
          isA<ScannerCandidate>(),
        );
      },
    );
  });

  group('Mock 검토 대기', () {
    test(
      'defer saves per account, pending restores unapproved, commit removes, queue full keeps rows',
      () async {
        final mock = MockAppService(fullStudentCatalog: true);
        addTearDown(mock.dispose);
        final profile = await _selected(mock);
        final start = (await mock.loadRepositoryState(profile.id)).revision;
        final before = (await mock.loadRepositoryState(profile.id)).students;
        final student = before.firstWhere(
          (item) => item.values['level'] is int,
        );
        const session = ScannerSession(
          id: 'm1',
          generation: 1,
          kind: ScannerKind.student,
        );
        final candidate = ScannerCandidate(
          id: 'mc1',
          sessionId: 'm1',
          generation: 1,
          revision: 2,
          kind: ScannerKind.student,
          payload: {
            'version': 1,
            'student_id': student.studentId,
            'values': _changedLevel(student),
          },
          evidence: const [],
          reviewRequired: true,
          approved: false,
        );
        // 기본은 대기 0(기존 장면 그대로).
        expect(
          (await mock.pendingScannerReview(profile.id)).candidates,
          isEmpty,
        );
        final saved = await mock.deferScannerCandidate(
          session,
          candidate,
          profileId: profile.id,
          expectedRepositoryRevision: start,
          idempotencyKey: 'k1',
        );
        expect(saved.revision, start + 1);
        expect(mock.debugPendingReviewIds(profile.id), ['mc1']);
        // 같은 요청은 첫 응답 그대로, 같은 key의 다른 요청은 idempotency_conflict, 낡은 expected는 revision_conflict.
        final replay = await mock.deferScannerCandidate(
          session,
          candidate,
          profileId: profile.id,
          expectedRepositoryRevision: start,
          idempotencyKey: 'k1',
        );
        expect(replay.revision, start + 1);
        await expectLater(
          mock.deferScannerCandidate(
            session,
            candidate,
            profileId: profile.id,
            expectedRepositoryRevision: start + 1,
            idempotencyKey: 'k1',
          ),
          throwsA(
            isA<BackendRemoteException>().having(
              (e) => e.code,
              'code',
              'idempotency_conflict',
            ),
          ),
        );
        await expectLater(
          mock.deferScannerCandidate(
            session,
            candidate,
            profileId: profile.id,
            expectedRepositoryRevision: start,
            idempotencyKey: 'k2',
          ),
          throwsA(isA<StateError>()),
        );
        // 현재 학생 · 계산은 그대로(검토 대기는 다섯 버킷 밖).
        final after = await mock.loadRepositoryState(profile.id);
        expect(after.revision, start + 1);
        expect(
          after.students
              .firstWhere((item) => item.studentId == student.studentId)
              .values,
          student.values,
        );
        // 한도: 다른 후보는 review_queue_full, 기존 행 · revision 그대로.
        mock.scannerPendingReviewLimit = 1;
        await expectLater(
          mock.deferScannerCandidate(
            session,
            ScannerCandidate(
              id: 'mc2',
              sessionId: 'm1',
              generation: 1,
              revision: 1,
              kind: ScannerKind.student,
              payload: Map<String, dynamic>.from(_unidentified),
              evidence: const [],
              reviewRequired: true,
              approved: false,
            ),
            profileId: profile.id,
            expectedRepositoryRevision: start + 1,
            idempotencyKey: 'k3',
          ),
          throwsA(
            isA<BackendRemoteException>().having(
              (e) => e.code,
              'code',
              'review_queue_full',
            ),
          ),
        );
        expect(mock.debugPendingReviewIds(profile.id), ['mc1']);
        expect(
          (await mock.loadRepositoryState(profile.id)).revision,
          start + 1,
        );
        // 복원: 새 completed 학생 세션, 같은 id · revision · payload, 검토 필요 · 미승인.
        final restored = await mock.pendingScannerReview(profile.id);
        expect(restored.revision, start + 1);
        expect(restored.snapshot.terminal, 'completed');
        final row = restored.candidates.single;
        expect(
          (row.id, row.revision, row.reviewRequired, row.approved),
          ('mc1', 2, true, false),
        );
        expect(row.payload, candidate.payload);
        // 다른 계정 세션으로는 적용하지 못한다(profile_mismatch). 승인 → commit이 대기 행을 지운다.
        final approved = await mock.reviewScannerCandidate(
          restored.session,
          row,
          row.payload,
          approve: true,
          reason: 'applied_in_scan_page',
        );
        await expectLater(
          mock.commitScannerCandidate(
            restored.session,
            approved,
            profileId: 'other-profile',
            expectedRepositoryRevision: start + 1,
            idempotencyKey: 'c0',
          ),
          throwsA(anything),
        );
        final committed = await mock.commitScannerCandidate(
          restored.session,
          approved,
          profileId: profile.id,
          expectedRepositoryRevision: start + 1,
          idempotencyKey: 'c1',
        );
        expect(committed['revision'], start + 2);
        expect(mock.debugPendingReviewIds(profile.id), isEmpty);
        expect(
          (await mock.pendingScannerReview(profile.id)).candidates,
          isEmpty,
        );
      },
    );
  });

  group('controller (D1 · D4)', () {
    testWidgets(
      'failed session: normal applied, review and unidentified deferred, in list order',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        final controller = await _startedController(tester, service);
        final owned = _owned(controller, 3);
        final normalA = service.candidate(
          'a',
          studentId: owned[0].studentId,
          values: _changedLevel(owned[0]),
        );
        final review = service.candidate(
          'r',
          studentId: owned[1].studentId,
          values: _changedLevel(owned[1]),
          review: true,
        );
        final unknown = service.candidate('u', unknown: true);
        final normalB = service.candidate(
          'b',
          studentId: owned[2].studentId,
          values: _changedLevel(owned[2]),
        );
        service.emit(ScannerEventKind.terminal, {
          'outcome': 'failed',
          'error': {'code': 'identity_unconfirmed', 'message': 'stopped'},
        });
        await tester.pump();
        expect(controller.outcome, 'failed');
        final start = controller.repositoryRevision!;
        final run = await runScanReviewSequentialApply(
          candidates: [normalA, review, unknown, normalB],
          startRevision: start,
          actions: ScanReviewBoardControllerDeferActions(controller),
          deferActions: ScanReviewBoardControllerDeferActions(controller),
          deferIds: {review.id, unknown.id},
        );
        await tester.pump();
        expect(run.stopped, isFalse);
        expect(run.appliedIds, ['a', 'b']);
        expect(run.deferredIds, ['r', 'u']);
        expect(run.repositoryRevision, start + 4);
        expect(service.commits.map((item) => item.expected), [
          start,
          start + 3,
        ]);
        expect(service.defers.map((item) => item.expected), [
          start + 1,
          start + 2,
        ]);
        expect(service.debugPendingReviewIds(controller.profile!.id), [
          'r',
          'u',
        ]);
        // 대기 저장한 후보는 남고 `검토 대기`로 보이며 폐기를 끈다. 남은 일이 없으니 검토 대기가 아니다.
        expect(controller.candidates.keys.toSet(), {'r', 'u'});
        expect(
          controller.isPendingReviewSaved(controller.candidates['u']!),
          isTrue,
        );
        expect(
          controller.isPendingReviewLocked(controller.candidates['r']!),
          isTrue,
        );
        // 현재 학생은 정상 두 명만 바뀌었다.
        final students = {
          for (final item in controller.repositoryState!.students)
            item.studentId: item,
        };
        expect(students[owned[1].studentId]!.values, owned[1].values);
      },
    );

    testWidgets(
      'a write failure stops at that student, keeps the rest and is not counted',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        final controller = await _startedController(tester, service);
        final owned = _owned(controller, 2);
        final normalA = service.candidate(
          'a',
          studentId: owned[0].studentId,
          values: _changedLevel(owned[0]),
        );
        final unknown = service.candidate('u', unknown: true);
        final normalB = service.candidate(
          'b',
          studentId: owned[1].studentId,
          values: _changedLevel(owned[1]),
        );
        service.emit(ScannerEventKind.terminal, {'outcome': 'cancelled'});
        await tester.pump();
        service.failDefer['u'] = BackendRemoteException(
          code: 'persistence_failed',
          message: 'disk full by test',
        );
        final start = controller.repositoryRevision!;
        final run = await runScanReviewSequentialApply(
          candidates: [normalA, unknown, normalB],
          startRevision: start,
          actions: ScanReviewBoardControllerDeferActions(controller),
          deferActions: ScanReviewBoardControllerDeferActions(controller),
          deferIds: {unknown.id},
        );
        await tester.pump();
        expect(run.failed?.id, 'u');
        expect(run.appliedIds, ['a']);
        expect(run.deferredIds, isEmpty);
        expect(run.remainingIds, ['u', 'b']);
        expect(run.error, contains('(persistence_failed)'));
        expect(service.defers, hasLength(1), reason: '자동 재시도 없음');
        expect(service.commits.map((item) => item.candidateId), ['a']);
        expect(controller.candidates.keys.toSet(), {'u', 'b'});
        expect(
          controller.isPendingReviewSaved(controller.candidates['u']!),
          isFalse,
        );
        expect(controller.candidateErrors['u'], startsWith('검토 대기 저장 실패: '));
        expect(service.debugPendingReviewIds(controller.profile!.id), isEmpty);
      },
    );

    testWidgets('review_queue_full stops with its reason and saves nothing', (
      tester,
    ) async {
      final service = _X2sService()..scannerPendingReviewLimit = 0;
      addTearDown(service.dispose);
      final controller = await _startedController(tester, service);
      final unknown = service.candidate('u', unknown: true);
      service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
      await tester.pump();
      final start = controller.repositoryRevision!;
      Object? error;
      try {
        await controller.deferStudentCandidate(
          unknown,
          expectedRepositoryRevision: start,
        );
      } catch (caught) {
        error = caught;
      }
      await tester.pump();
      expect(error, isA<BackendRemoteException>());
      expect(controller.candidateErrors['u'], contains('검토 대기 저장 공간이 가득 찼습니다'));
      expect(controller.candidateErrors['u'], contains('(review_queue_full)'));
      expect(controller.repositoryRevision, start);
      expect(controller.isPendingReviewSaved(unknown), isFalse);
    });

    testWidgets('a lost defer response is resent as the same pinned request', (
      tester,
    ) async {
      final service = _X2sService()..loseNextDeferResponse = true;
      addTearDown(service.dispose);
      final controller = await _startedController(tester, service);
      final unknown = service.candidate('u', unknown: true);
      service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
      await tester.pump();
      final start = controller.repositoryRevision!;
      await expectLater(
        controller.deferStudentCandidate(
          unknown,
          expectedRepositoryRevision: start,
        ),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump();
      expect(
        controller.candidateErrors.containsKey('u'),
        isFalse,
        reason: '저장 여부를 모르면 빨갛게 두지 않는다',
      );
      final revision = await controller.deferStudentCandidate(
        unknown,
        expectedRepositoryRevision: start + 5,
      );
      expect(service.defers, hasLength(2));
      expect(service.defers[1].key, service.defers[0].key);
      expect(service.defers[1].expected, start);
      expect(revision, start + 1);
      expect(controller.isPendingReviewSaved(unknown), isTrue);
      // 다음 저장은 새 의도 — 새 key.
      expect(service.debugPendingReviewIds(controller.profile!.id), ['u']);
    });

    testWidgets(
      'restored session: open reuses one backend session, commit removes the row and closes when empty',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        final seeded = await _seedPending(service, 2);
        final controller = await _idleController(tester, service);
        controller.maybeLoadPendingReview();
        await tester.pump();
        expect(service.pendingCalls, 1);
        expect(controller.pendingReviewCount, 2);
        controller.maybeLoadPendingReview();
        await tester.pump();
        expect(service.pendingCalls, 1, reason: '바뀌지 않았으면 다시 부르지 않는다');
        await controller.openPendingReview();
        await tester.pump();
        expect(service.pendingCalls, 1, reason: '읽어 둔 세션을 다시 연다');
        expect(controller.pendingReviewShown, isTrue);
        expect(controller.candidates.keys.toSet(), {
          for (final item in seeded) item.id,
        });
        // 닫았다 다시 열어도 같은 세션.
        final session = controller.session;
        controller.closePendingReview();
        await tester.pump();
        expect(controller.pendingReviewShown, isFalse);
        expect(controller.stage, ScanSessionStage.idle);
        await controller.openPendingReview();
        await tester.pump();
        expect(controller.session?.id, session?.id);
        expect(service.pendingCalls, 1);
        // 적용: approve → commit, 대기 행이 같이 빠진다.
        for (final candidate in [...controller.candidates.values]) {
          final approved = await controller.approveStudentCandidate(candidate);
          await controller.commitApprovedStudentCandidate(
            approved,
            expectedRepositoryRevision: controller.repositoryRevision!,
          );
          await tester.pump();
        }
        expect(service.debugPendingReviewIds(controller.profile!.id), isEmpty);
        expect(
          controller.pendingReviewShown,
          isFalse,
          reason: '마지막 행을 적용하면 닫는다',
        );
        expect(controller.pendingReviewCount, 0);
      },
    );

    testWidgets(
      'account switch rereads and drops a late response; scanning never calls pending',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        await _seedPending(service, 1);
        final controller = await _idleController(tester, service);
        final first = controller.profile!;
        service.pendingGate = Completer<void>();
        controller.maybeLoadPendingReview();
        await tester.pump();
        expect(service.pendingCalls, 1);
        final other = await service.createProfile('X2S 다른 계정', 'x2s-other');
        await controller.selectProfile(other);
        await tester.pump();
        expect(controller.pendingReviewCount, isNull);
        service.pendingGate!.complete();
        service.pendingGate = null;
        await tester.pump();
        await tester.pump();
        expect(
          controller.pendingReviewCount,
          isNull,
          reason: '이전 계정의 늦은 응답은 버린다',
        );
        controller.maybeLoadPendingReview();
        await tester.pump();
        await tester.pump();
        expect(controller.pendingReviewCount, 0);
        await controller.selectProfile(first);
        await tester.pump();
        controller.maybeLoadPendingReview();
        await tester.pump();
        await tester.pump();
        expect(controller.pendingReviewCount, 1);
        // 스캔 중에는 부르지 않고 열지 않는다.
        final calls = service.pendingCalls;
        controller
          ..chooseTarget('mock-window')
          ..selectKind(
            ScannerKind.student,
            studentScanMode: StudentScanMode.full,
          );
        unawaited(controller.start());
        await tester.pump();
        await tester.pump();
        expect(controller.scanBusy, isTrue);
        controller.maybeLoadPendingReview();
        await controller.openPendingReview();
        expect(service.pendingCalls, calls);
        expect(controller.pendingReviewShown, isFalse);
      },
    );

    testWidgets(
      'a failed read is not retried on its own notify; an account switch rereads',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        await _seedPending(service, 1);
        final controller = await _idleController(tester, service);
        final first = controller.profile!;
        service.failPending = BackendRemoteException(
          code: 'scanner_busy',
          message: 'another scanner session is active',
        );
        // 스캔 탭처럼 알릴 때마다 다시 부른다. 고리가 생기면 5번에서 끊어 멈추지 않고 실패한다.
        void listener() {
          if (service.pendingCalls < 5) controller.maybeLoadPendingReview();
        }

        controller.addListener(listener);
        addTearDown(() => controller.removeListener(listener));
        controller.maybeLoadPendingReview();
        await _settle(tester);
        expect(service.pendingCalls, 1, reason: '실패해도 저절로 다시 읽지 않는다');
        expect(controller.pendingReviewError, contains('scanner_busy'));
        expect(controller.pendingReviewLoading, isFalse);
        expect(controller.pendingReviewCount, isNull);

        service.failPending = null;
        final other = await service.createProfile('X2S 다른 계정', 'x2s-other');
        await controller.selectProfile(other);
        await _settle(tester);
        await controller.selectProfile(first);
        await _settle(tester);
        expect(controller.pendingReviewError, isNull);
        expect(controller.pendingReviewCount, 1);
      },
    );

    testWidgets('a tutorial practice account has no pending review', (
      tester,
    ) async {
      final service = _X2sService();
      addTearDown(service.dispose);
      final controller = await _idleController(tester, service);
      final real = controller.profile!;
      await controller.selectProfile(
        RepositoryProfile(
          id: '${real.id}-practice',
          displayName: '튜토리얼',
          avatarStudentId: real.avatarStudentId,
          revision: 0,
          selected: true,
          isPractice: true,
        ),
      );
      await tester.pump();
      expect(controller.pendingReviewAvailable, isFalse);
      controller.maybeLoadPendingReview();
      await tester.pump();
      expect(service.pendingCalls, 0);
      expect(controller.pendingReviewCount, isNull);
    });
  });

  group('board (D1 · D3)', () {
    testWidgets(
      'bulk applies normal students, defers review rows (not unidentified ones), then shows counts',
      (tester) async {
        final (actions, harness) = await _pumpHarness(tester);
        await tester.tap(_key('scan-review-bulk-apply'));
        await tester.pumpAndSettle();
        // ㉖ W1 (가): 미식별 학생은 검토 대기에 저장하지 않는다(승인도 폐기도 거절돼 지울 길이 없다).
        expect(actions.calls.where((call) => call.startsWith('defer:')), [
          'defer:c-mika-review:40',
        ]);
        expect(
          actions.calls.where((call) => call.startsWith('commit:')),
          hasLength(6),
        );
        expect(_label(tester, 'scan-review-bulk-title'), '적용 6명 · 검토 대기 1명');
        expect(_label(tester, 'scan-review-chip-c-mika-review'), '검토 대기');
        expect(_label(tester, 'scan-review-chip-c-unknown'), '미식별');
        // 이미 저장한 revision은 다시 보내지 않는다(누르면 안내만).
        await tester.tap(_key('scan-review-hold-c-mika-review'));
        await tester.pumpAndSettle();
        // 미식별 줄의 보류는 저장 없이 넘어간다.
        await tester.tap(_key('scan-review-hold-c-unknown'));
        await tester.pumpAndSettle();
        expect(
          actions.calls.where((call) => call.startsWith('defer:')),
          hasLength(1),
        );
        // 저장한 후보는 폐기를 끈다. 미식별 후보도 폐기를 끈다(백엔드가 거절한다).
        await tester.tap(_key('scan-review-row-c-mika-review'));
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'scan-review-discard'), isFalse);
        expect(_key('scan-review-discard-tip'), findsOneWidget);
        await tester.tap(_key('scan-review-row-c-unknown'));
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'scan-review-discard'), isFalse);
        expect(_key('scan-review-discard-tip'), findsOneWidget);
        // 노아 · 오토기(신뢰도 낮음, review_required 아님)는 건드리지 않았다.
        expect(actions.calls.any((call) => call.contains('c-noa')), isFalse);
        expect(harness.currentState!.revision, 47);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('stopped run line keeps applied / pending / failed apart', (
      tester,
    ) async {
      final actions = _DeferFake()..failCommitIds.add('c-himari');
      await _pumpHarness(tester, actions: actions);
      await tester.tap(_key('scan-review-bulk-apply'));
      await tester.pumpAndSettle();
      expect(actions.calls, [
        'defer:c-mika-review:40',
        'approve:c-rio:1',
        'commit:c-rio:41',
        'approve:c-himari:1',
        'commit:c-himari:42',
      ]);
      expect(
        _label(tester, 'scan-review-bulk-note'),
        '히마리(무장)에서 멈췄습니다: Bad state: repository revision conflict · 적용 1명 · '
        // ㉖ W1 (가): 미식별 학생은 일괄 대상이 아니라 남은 수에서 빠진다(6 → 5).
        '검토 대기 1명 · 실패 1명 · 남은 5명은 그대로 둡니다',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('hold defers one student; a failure stays on that row', (
      tester,
    ) async {
      final actions = _DeferFake()..failDeferIds.add('c-mika-review');
      await _pumpHarness(tester, actions: actions);
      await tester.tap(_key('scan-review-hold-c-mika-review'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['defer:c-mika-review:40']);
      await tester.tap(_key('scan-review-row-c-mika-review'));
      await tester.pumpAndSettle();
      expect(
        _label(tester, 'scan-review-status'),
        startsWith('검토 대기 저장 실패: 검토 대기 저장 공간이 가득 찼습니다'),
      );
      expect(
        _label(tester, 'scan-review-status'),
        contains('(review_queue_full)'),
      );
      expect(
        _label(tester, 'scan-review-chip-c-mika-review'),
        isNot('검토 대기'),
      );
      // ㉖ W1 (가): 미식별 줄의 보류는 저장하지 않는다(보내는 것 0).
      await tester.tap(_key('scan-review-hold-c-unknown'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['defer:c-mika-review:40']);
      expect(_label(tester, 'scan-review-chip-c-unknown'), '미식별');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'unidentified row: no portrait, approve / apply / fix off with a reason, hold on',
      (tester) async {
        await _pumpHarness(tester);
        await tester.tap(_key('scan-review-row-c-unknown'));
        await tester.pumpAndSettle();
        expect(_label(tester, 'scan-review-chip-c-unknown'), '미식별');
        expect(_label(tester, 'scan-review-detail-title'), '미식별 · 학생 정보');
        expect(_enabled(tester, 'scan-review-fix-c-unknown'), isFalse);
        expect(_key('scan-review-fix-tip-c-unknown'), findsOneWidget);
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(_key('scan-review-apply-tip'), findsOneWidget);
        expect(_enabled(tester, 'scan-review-hold-c-unknown'), isTrue);
        // 카드 바탕만(초상 그림 항목 없음 — 초상이 없는 학생과 같은 모양).
        final card = tester.widget<AssetImageGrid>(
          find.descendant(
            of: _key('scan-review-row-c-unknown'),
            matching: find.byType(AssetImageGrid),
          ),
        );
        expect(card.items.map((item) => item.asset), [
          'assets/studio_features/square.png',
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('restored rows keep discard off with its reason', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final candidates = [
        scanReviewCandidate('c-restored', 'mika', {
          ...scanReviewFixtureBase(),
          'level': 89,
        }, reviewRequired: true),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                const SizedBox(height: 184),
                Expanded(
                  child: ScanStudentReviewBoard(
                    candidates: candidates,
                    currentStudents: scanReviewFixtureCurrent(),
                    catalog: scanReviewFixtureCatalog(),
                    repositoryRevision: 40,
                    actions: _DeferFake(),
                    scopeLabel: '검토 대기',
                    pendingReviewIds: const {'c-restored'},
                    discardLockedIds: const {'c-restored'},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_label(tester, 'scan-review-chip-c-restored'), '검토 대기');
      expect(_label(tester, 'scan-review-detail-chip'), '검토 대기');
      expect(_enabled(tester, 'scan-review-discard'), isFalse);
      final tip = tester.widget<Tooltip>(_key('scan-review-discard-tip'));
      expect(tip.message, contains('폐기로 지울 수 없습니다'));
      expect(tester.takeException(), isNull);
    });
  });

  group('scan tab (D2)', () {
    testWidgets(
      'no button without pending rows; a seeded queue shows N and opens the restored board',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        await _seedPending(service, 2);
        final controller = await _openShellScanTab(tester, service);
        await _settle(tester);
        expect(_label(tester, 'scan-pick-pending-review'), '검토 대기 2명');
        expect(_enabled(tester, 'scan-pick-pending-review'), isTrue);
        final calls = service.pendingCalls;
        await tester.tap(_key('scan-pick-pending-review'));
        await _settle(tester);
        expect(service.pendingCalls, calls);
        expect(_key('scan-review'), findsOneWidget);
        expect(controller.pendingReviewShown, isTrue);
        final board = tester.widget<ScanStudentReviewBoard>(
          find.byType(ScanStudentReviewBoard),
        );
        expect(board.scopeLabel, '검토 대기');
        expect(board.pendingReviewIds, hasLength(2));
        expect(board.discardLockedIds, hasLength(2));
        expect(_key('scan-rail-pending-close'), findsOneWidget);
        expect(_key('scan-report-band'), findsNothing);
        // 닫으면 고르기로 돌아오고 버튼이 그대로다(다시 부르지 않는다).
        await tester.tap(_key('scan-rail-pending-close'));
        await _settle(tester);
        expect(_key('scan-review'), findsNothing);
        expect(_key('scan-pick'), findsOneWidget);
        expect(_label(tester, 'scan-pick-pending-review'), '검토 대기 2명');
        expect(service.pendingCalls, calls);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'scan bulk saves review rows; the pick view then shows them as pending',
      (tester) async {
        final service = _X2sService();
        addTearDown(service.dispose);
        final controller = await _openShellScanTab(tester, service);
        await _settle(tester);
        expect(
          _key('scan-pick-pending-review'),
          findsNothing,
          reason: 'Mock 기본 대기 0',
        );
        await tester.tap(_key('scan-pick-start'));
        await _settle(tester);
        final owned = _owned(controller, 2);
        service
          ..candidate(
            'a',
            studentId: owned[0].studentId,
            values: _changedLevel(owned[0]),
          )
          ..candidate(
            'r',
            studentId: owned[1].studentId,
            values: _changedLevel(owned[1]),
            review: true,
          )
          ..candidate('u', unknown: true);
        service.emit(ScannerEventKind.terminal, {
          'outcome': 'failed',
          'error': {'code': 'identity_unconfirmed', 'message': 'stopped'},
        });
        await _settle(tester);
        expect(_key('scan-review'), findsOneWidget, reason: 'failed 세션도 보드');
        expect(_label(tester, 'scan-review-bulk-apply'), '1명 한 번에 적용');
        await tester.tap(_key('scan-review-bulk-apply'));
        await _settle(tester);
        expect(service.commits.map((item) => item.candidateId), ['a']);
        // ㉖ W1 (가): 미식별 'u'는 저장하지 않는다 — 보드에 남고 맨 위 '검토 마침'으로 닫는다.
        expect(service.defers.map((item) => item.candidateId).toSet(), {'r'});
        expect(_key('scan-review'), findsOneWidget);
        await tester.tap(_key('scan-review-finish'));
        await _settle(tester);
        // 고르기로 돌아오고, 다시 읽은 검토 대기 수가 보인다.
        expect(_key('scan-review'), findsNothing);
        expect(_label(tester, 'scan-pick-pending-review'), '검토 대기 1명');
        expect(tester.takeException(), isNull);
      },
    );

    for (final size in const [
      Size(1280, 720),
      Size(1920, 1080),
      Size(2560, 1440),
    ]) {
      testWidgets(
        'no overflow with the button, mixed rows and the result line ($size)',
        (tester) async {
          final service = _X2sService();
          addTearDown(service.dispose);
          await _seedPending(service, 3);
          final controller = await _openShellScanTab(
            tester,
            service,
            size: size,
          );
          await _settle(tester);
          expect(_key('scan-pick-pending-review'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(_key('scan-pick-start'));
          await _settle(tester);
          final owned = _owned(controller, 2);
          service
            ..candidate(
              'a',
              studentId: owned[0].studentId,
              values: _changedLevel(owned[0]),
            )
            ..candidate(
              'b',
              studentId: owned[1].studentId,
              values: _changedLevel(owned[1]),
              review: true,
            )
            ..candidate('u', unknown: true)
            ..candidate('v', unknown: true);
          // ㉖ W1 (가): 미식별은 저장하지 않으므로 멈춤 줄은 검토 필요 'b'의 저장 실패로 만든다.
          service.failDefer['b'] = BackendRemoteException(
            code: 'review_queue_full',
            message: 'full',
          );
          service.emit(ScannerEventKind.terminal, {'outcome': 'cancelled'});
          await _settle(tester);
          await tester.tap(_key('scan-review-bulk-apply'));
          await _settle(tester);
          expect(_key('scan-review'), findsOneWidget);
          expect(
            _label(tester, 'scan-review-bulk-title'),
            contains('에서 멈췄습니다'),
          );
          expect(tester.takeException(), isNull);
          await tester.tap(_key('scan-review-row-u'));
          await _settle(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
