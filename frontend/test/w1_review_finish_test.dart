// W1(㉖ · CM 12-10 00:40 · UA 00:07 · 00:14 사진): 학생 전체 스캔 검토에서 미식별 줄 · 이미 다룬 줄만 남으면 검토를 끝낼 길도
// 새 스캔으로 돌아갈 길도 없었다. CF 권장안: 미식별 학생은 '확인 필요'로 세지 않고 따로 묶는다(`학생 n명을 알아보지
// 못했습니다 · 플래너 업데이트 뒤 다시 스캔하세요`), 남은 할 일이 없으면 목록 맨 위 '검토 마침'이 스캔 고르기로 돌아간다,
// 미식별 줄의 보류는 넘어간 것으로 보인다. 미식별 학생은 검토 대기에 저장하지 않는다(MMC 12-10: 승인도 폐기도 거절돼
// 저장하면 지울 길이 없다 — CF · MMC (가)). 일괄 적용도 미식별을 저장하지 않는다(X2S D1 기대 변경).
// 보드 단독(수 · 묶음 · 마침 줄 · 보류 · 복원 보드)과 스캔 탭(전체 스캔 + 미식별 1 → 나머지 그대로 확인 → 검토 마침 →
// 새 스캔 시작, CM 시험 차례).
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';
import 'fixtures/scan_review_board_fixture.dart';

const _unidentified = <String, dynamic>{
  'version': 1,
  'student_id': null,
  'values': <String, dynamic>{},
  'provenance': <String, dynamic>{},
};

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
      KitPressable(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

/// 분류 버튼 숫자(버튼 의미 글자 `확인 필요 3`의 끝 숫자).
int _filterCount(WidgetTester tester, ScanReviewFilter filter) {
  final button = tester.widget<KitPressable>(
    _key('scan-review-filter-${filter.name}'),
  );
  return int.parse(button.semanticLabel!.split(' ').last);
}

// ---- 보드 단독 ----

ScannerCandidate _unknown(String id, {int revision = 1}) => ScannerCandidate(
  id: id,
  sessionId: 'w1-session',
  generation: 1,
  revision: revision,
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

/// 가짜 actions + 검토 대기 저장 + 검토 마침(부른 것을 적는다).
class _FinishFake extends FakeScanReviewActions
    implements ScanStudentReviewDeferActions, ScanStudentReviewFinishActions {
  @override
  Future<int> defer(
    ScannerCandidate candidate, {
    required int expectedRepositoryRevision,
  }) async {
    calls.add('defer:${candidate.id}:$expectedRepositoryRevision');
    return expectedRepositoryRevision + 1;
  }

  @override
  void finishReview() => calls.add('finish');
}

Future<void> _pumpBoard(
  WidgetTester tester, {
  required List<ScannerCandidate> candidates,
  required ScanStudentReviewBoardActions actions,
  Map<String, String> resolvedLabels = const {},
  Set<String> pendingReviewIds = const {},
  bool finishEnabled = true,
}) async {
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
              child: ScanStudentReviewBoard(
                candidates: candidates,
                currentStudents: scanReviewFixtureCurrent(),
                catalog: scanReviewFixtureCatalog(),
                repositoryRevision: scanReviewFixtureRevision,
                actions: actions,
                resolvedLabels: resolvedLabels,
                pendingReviewIds: pendingReviewIds,
                discardLockedIds: pendingReviewIds,
                finishEnabled: finishEnabled,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 시안 후보 11명을 모두 이 실행에서 적용한 것으로(읽기 전용 `적용함`).
Map<String, String> _allApplied() => {
  for (final candidate in scanReviewFixtureCandidates())
    candidate.id: scanReviewResolvedAppliedLabel,
};

// ---- 스캔 탭 ----

/// 세션 시작만 받고 후보 · 끝 이벤트는 시험이 낸다. defer는 Mock 그대로 하되 적는다.
class _W1Service extends MockAppService with F3dScannedHistory {
  _W1Service() : super(fullStudentCatalog: true);

  final StreamController<ScannerEvent> events = StreamController.broadcast();
  ScannerSession? session;
  final List<String> defers = [];
  final List<String> commits = [];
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
      id: 'w1-session-$_sessions',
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

  /// 학생 후보(계산 검증 `verified`). [unknown]이면 미식별의 정확한 꼴(검토 필요).
  void candidate(
    String id, {
    String? studentId,
    Map<String, dynamic> values = const {},
    bool unknown = false,
  }) {
    final session = this.session!;
    emit(ScannerEventKind.candidate, {
      'candidate': {
        'candidate_id': id,
        'session_id': session.id,
        'generation': session.generation,
        'revision': 1,
        'scan_kind': 'student',
        'payload': unknown
            ? Map<String, dynamic>.from(_unidentified)
            : {'version': 1, 'student_id': studentId, 'values': values},
        'evidence': [
          if (unknown)
            {
              'field': 'student_id',
              'status': 'uncertain',
              'source': 'fixture',
              'confidence': 0.2,
              'note': null,
            }
          else ...[
            {
              'field': 'level',
              'status': 'ok',
              'source': 'fixture',
              'confidence': 0.99,
              'note': null,
            },
            {
              'field': 'student_stat_validation',
              'status': 'verified',
              'source': 'student_stats_v1',
              'confidence': 1,
              'note': null,
            },
          ],
        ],
        'review_required': unknown,
        'approved': false,
        'audit': const <dynamic>[],
      },
    });
  }

  @override
  Future<ScannerDeferResult> deferScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) {
    defers.add(candidate.id);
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

/// 진행 중 애니메이션이 있어 pumpAndSettle 대신 정한 횟수만 넘긴다(X2S 시험과 같은 꼴).
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

/// [done]이 될 때까지(최대 200번 × 50 ms) 넘긴다 — 순차 그대로 확인 · 마침처럼 차례로 도는 일.
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var index = 0; index < 200 && !done(); index += 1) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await _settle(tester);
  expect(done(), isTrue);
}

/// 확정 레벨이 있는 학생 모두(id 순).
List<ConfirmedStudentState> _owned(ScanSessionController controller) => [
  for (final student in [...?controller.repositoryState?.students])
    if (student.values['level'] is int) student,
]..sort((a, b) => a.studentId.compareTo(b.studentId));

Future<ScanSessionController> _openShellScanTab(
  WidgetTester tester,
  _W1Service service,
) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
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

/// 학생 전체 스캔을 시작하고 확정 학생 모두를 그대로 값 + [changed]명은 레벨이 바뀐 값 + 미식별 1명으로 끝낸다. 확정 학생 수.
Future<int> _scanAllWithOneUnknown(
  WidgetTester tester,
  _W1Service service,
  ScanSessionController controller, {
  int changed = 0,
}) async {
  await tester.tap(_key('scan-pick-start'));
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.running);
  final owned = _owned(controller);
  for (final (index, student) in owned.indexed) {
    final level = student.values['level'] as int;
    service.candidate(
      'c-${student.studentId}',
      studentId: student.studentId,
      values: {
        'level': index < changed ? (level >= 90 ? level - 1 : level + 1) : level,
      },
    );
  }
  service.candidate('c-unknown', unknown: true);
  service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.terminal);
  return owned.length;
}

void main() {
  group('board', () {
    testWidgets(
      'unidentified students are not counted as needs review and get their own group',
      (tester) async {
        await _pumpBoard(
          tester,
          candidates: scanReviewFixtureCandidates(),
          actions: _FinishFake(),
        );
        final needsReview = _filterCount(tester, ScanReviewFilter.needsReview);
        final all = _filterCount(tester, ScanReviewFilter.all);
        expect(_key('scan-review-group-unidentified'), findsNothing);
        await _pumpBoard(
          tester,
          candidates: [
            ...scanReviewFixtureCandidates(),
            _unknown('c-unknown'),
            _unknown('c-unknown-2'),
          ],
          actions: _FinishFake(),
        );
        expect(_filterCount(tester, ScanReviewFilter.needsReview), needsReview);
        expect(_filterCount(tester, ScanReviewFilter.all), greaterThan(all));
        expect(find.text('학생 2명을 알아보지 못했습니다'), findsOneWidget);
        expect(find.text(scanReviewUnidentifiedNote), findsOneWidget);
        expect(_key('scan-review-row-c-unknown'), findsOneWidget);
        // 할 일이 남은 행이 있으면 마침 줄이 없다.
        expect(_key('scan-review-finish'), findsNothing);
        // 확인 필요 보기에도 미식별 묶음이 확인 필요 묶음 뒤에 보인다.
        await tester.tap(_key('scan-review-filter-needsReview'));
        await tester.pumpAndSettle();
        expect(find.text('학생 2명을 알아보지 못했습니다'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'only handled rows left: the finish row closes without saving the unidentified students',
      (tester) async {
        final actions = _FinishFake();
        await _pumpBoard(
          tester,
          candidates: [
            ...scanReviewFixtureCandidates(),
            _unknown('c-unknown'),
            _unknown('c-unknown-2'),
          ],
          actions: actions,
          resolvedLabels: _allApplied(),
        );
        expect(_label(tester, 'scan-review-finish-title'), scanReviewFinishTitle);
        expect(
          _label(tester, 'scan-review-finish-note'),
          scanReviewFinishNote(2),
        );
        expect(_enabled(tester, 'scan-review-finish'), isTrue);
        await tester.tap(_key('scan-review-finish'));
        await tester.pumpAndSettle();
        expect(actions.calls, ['finish']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'hold on an unidentified row saves nothing and moves on to the next row',
      (tester) async {
        final actions = _FinishFake();
        await _pumpBoard(
          tester,
          candidates: [
            ...scanReviewFixtureCandidates(),
            _unknown('c-unknown'),
            _unknown('c-unknown-2'),
          ],
          actions: actions,
        );
        await tester.tap(_key('scan-review-row-c-unknown'));
        await tester.pumpAndSettle();
        await tester.tap(_key('scan-review-hold-c-unknown'));
        await tester.pumpAndSettle();
        expect(actions.calls, isEmpty);
        expect(
          find.text(scanReviewUnidentifiedSkipNotice('미식별')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('an unidentified row saved by an older build: finish only', (
      tester,
    ) async {
      final actions = _FinishFake();
      await _pumpBoard(
        tester,
        candidates: [...scanReviewFixtureCandidates(), _unknown('c-unknown')],
        actions: actions,
        resolvedLabels: _allApplied(),
        pendingReviewIds: const {'c-unknown'},
      );
      expect(_label(tester, 'scan-review-finish-note'), scanReviewFinishNote(1));
      await tester.tap(_key('scan-review-finish'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['finish']);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'no finish row on a restored pending board or without finish actions',
      (tester) async {
        await _pumpBoard(
          tester,
          candidates: [_unknown('c-unknown')],
          actions: _FinishFake(),
          pendingReviewIds: const {'c-unknown'},
          finishEnabled: false,
        );
        expect(_key('scan-review-finish'), findsNothing);
        await _pumpBoard(
          tester,
          candidates: [...scanReviewFixtureCandidates(), _unknown('c-unknown')],
          actions: FakeScanReviewActions(),
          resolvedLabels: _allApplied(),
        );
        expect(_key('scan-review-finish'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('scan tab (CM test order)', () {
    testWidgets(
      'full scan + 1 unidentified: keep the rest, finish the review, start a new scan',
      (tester) async {
        final service = _W1Service();
        addTearDown(service.dispose);
        final controller = await _openShellScanTab(tester, service);
        final owned = await _scanAllWithOneUnknown(tester, service, controller);
        // 전체 스캔 꼴(실기 242명 — 시험 계정은 확정 학생 42명).
        expect(owned, greaterThan(30));
        expect(_key('scan-review'), findsOneWidget);
        expect(_filterCount(tester, ScanReviewFilter.needsReview), 0);
        expect(find.text('학생 1명을 알아보지 못했습니다'), findsOneWidget);
        // 게임 창이 준비돼 있으면 레일의 다시 스캔은 검토 중에도 켜져 있다(00:14 사진의 흐림은 창 끊김 — 준비 상태 '—').
        expect(_enabled(tester, 'scan-rail-retry'), isTrue);
        await tester.tap(_key('scan-review-filter-unchanged'));
        await _settle(tester);
        expect(_label(tester, 'scan-review-keep-all'), '그대로 $owned명 확인');
        await tester.tap(_key('scan-review-keep-all'));
        // 남은 것은 미식별 1명 — 검토 마침 줄이 맨 위에 생긴다.
        await _pumpUntil(
          tester,
          () => _key('scan-review-finish').evaluate().isNotEmpty,
        );
        expect(_key('scan-review'), findsOneWidget);
        expect(_label(tester, 'scan-review-finish-note'), scanReviewFinishNote(1));
        await tester.tap(_key('scan-review-finish'));
        await _pumpUntil(tester, () => _key('scan-pick').evaluate().isNotEmpty);
        expect(service.defers, isEmpty);
        expect(service.commits, isEmpty);
        expect(_key('scan-review'), findsNothing);
        expect(controller.stage, ScanSessionStage.idle);
        // 미식별은 저장하지 않으므로 검토 대기 줄이 생기지 않는다.
        expect(_key('scan-pick-pending-review'), findsNothing);
        // 새 스캔이 시작된다.
        await tester.tap(_key('scan-pick-start'));
        await _settle(tester);
        expect(controller.stage, ScanSessionStage.running);
        expect(controller.session?.id, 'w1-session-2');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'changed rows applied and the rest kept: finish closes the board, a new scan starts',
      (tester) async {
        final service = _W1Service();
        addTearDown(service.dispose);
        final controller = await _openShellScanTab(tester, service);
        final owned = await _scanAllWithOneUnknown(
          tester,
          service,
          controller,
          changed: 3,
        );
        await tester.tap(_key('scan-review-bulk-apply'));
        await _pumpUntil(tester, () => service.commits.length == 3);
        expect(service.commits, hasLength(3));
        expect(service.defers, isEmpty);
        expect(_key('scan-review'), findsOneWidget);
        await tester.tap(_key('scan-review-filter-unchanged'));
        await _settle(tester);
        expect(_label(tester, 'scan-review-keep-all'), '그대로 ${owned - 3}명 확인');
        await tester.tap(_key('scan-review-keep-all'));
        // 미식별 1명만 남는다(저장하지 않음) — 검토 마침으로 닫는다.
        await _pumpUntil(
          tester,
          () => _key('scan-review-finish').evaluate().isNotEmpty,
        );
        await tester.tap(_key('scan-review-finish'));
        await _pumpUntil(tester, () => _key('scan-pick').evaluate().isNotEmpty);
        expect(_key('scan-review'), findsNothing);
        expect(service.defers, isEmpty);
        await tester.tap(_key('scan-pick-start'));
        await _settle(tester);
        expect(controller.stage, ScanSessionStage.running);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
