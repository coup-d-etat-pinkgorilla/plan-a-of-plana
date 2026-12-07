// SEV2: 후보 0으로 실패 · 중지한 아이템 세션의 고르기 화면 끝 사유 · 신고, 빈 끝 상태 보드의 주 버튼 부제.
// 근거: SEV1 `552f307cf` CF 판단 두 건(후보 0 실패 · 중지 아이템 세션은 고르기로 가고 신고 진입이 없었다, 빈 끝 상태 보드 부제가
// `빼는 칸 없이 적용합니다`였다), 사용자 결정 2026-11-12(CF 23:01).
// - 고르기 화면 그대로. 학생 끝 사유가 없을 때 아이템 끝 사유 줄(`아이템 스캔이 실패로 끝났습니다` / `아이템 스캔을 중지했습니다` ·
//   종류 이름 · 코드 사유)과 '신고 파일 만들기'를 같은 자리에 보인다. 신고 창 범위는 `아이템`이다.
// - 범위 안 적용 가능 칸 0 · 빠진 종류 0이면 꺼진 주 버튼 부제는 `적용할 칸이 없습니다`다.
// 후보 · 수량 · 오류 코드는 합성 값이다(실제 스캔 결과가 아니다). 스캐너는 가짜 이벤트, 시간은 tester.pump(가짜 시계)만 쓴다.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_clock.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart';
import 'package:ba_planner_v7/ui/scan/scan_pick_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';
import 'fixtures/scan_item_review_board_fixture.dart';

const _failedHead = '아이템 스캔이 실패로 끝났습니다';
const _cancelledHead = '아이템 스캔을 중지했습니다';
const _empty = '적용할 칸이 없습니다';
const _blocked = '끝나지 않은 스캔은 적용할 수 없습니다';
const _captureLine = '$_failedHead · 기술 노트 · 게임 창을 캡처하지 못했습니다 (capture_failed)';

/// 고르기 화면 막힌 이유 · 경고 끝 사유 글자 색(`_startWarn`).
const _warn = Color(0xffffd08a);

// --- 셸 시험(가짜 스캐너 이벤트 · 실제 컨트롤러) ----------------------------------------

/// 세션 시작만 받고 후보 · 끝 이벤트는 시험이 낸다.
class _Service extends MockAppService
    with F3dScannedHistory
    implements AppClockSource {
  _Service() : super(fullStudentCatalog: true);

  @override
  DateTime get clockNow => DateTime(2026, 11, 12, 23);

  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<ScannerSession> sessions = [];
  final Map<String, int> _sequence = {};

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
      id: 'sev2-${sessions.length + 1}',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
    );
    sessions.add(started);
    return started;
  }

  void emit(ScannerEventKind kind, Map<String, dynamic> payload) {
    final sequence = (_sequence[session.id] ?? 0) + 1;
    _sequence[session.id] = sequence;
    events.add(
      ScannerEvent(
        sessionId: session.id,
        generation: session.generation,
        sequence: sequence,
        kind: session.kind,
        eventKind: kind,
        payload: payload,
      ),
    );
  }

  /// 지금 세션의 끝(후보 0). [code]가 있으면 terminal `error`(백엔드 message는 경로가 섞인 자유 글 — 화면에 쓰지 않는다).
  void terminal(String outcome, {String? code}) =>
      emit(ScannerEventKind.terminal, {
        'outcome': outcome,
        if (code != null)
          'error': {'code': code, 'message': r'C:\Users\nick\scan stopped'},
      });

  /// 신고 요약(문제 칸 0). 가짜 세션은 Mock 이력에 없어서 여기서 답한다.
  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async => ScannerReportSummary.fromWire({
    'fallback_cells': 0,
    'unconfirmed_cells': 0,
    'failed_slots': 0,
    'candidate_count': 0,
    'review_required_count': 0,
    'evidence_status_counts': <String, int>{},
    'unlock_recaptures': 0,
    'limits': {
      'fallback_cells': null,
      'unconfirmed_cells': null,
      'failed_slots': null,
    },
    'limit_exceeded': null,
    'limit_calibration': 'pending',
  });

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

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

/// 셸을 띄우고 창을 연결한 뒤 스캔 탭을 연다.
Future<ScanSessionController> _openShellScanTab(
  WidgetTester tester,
  MockAppService service,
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

/// 아이템 1종 큐를 시작하고 후보 없이 [outcome]으로 끝낸다. 끝난 세션을 돌려준다.
Future<ScannerSession> _runItem(
  WidgetTester tester,
  ScanSessionController controller,
  _Service service,
  InventoryScanProfile profile,
  String outcome, {
  String? code,
}) async {
  unawaited(controller.startItemQueue([profile]));
  await _settle(tester);
  final session = service.session;
  expect(session.kind, ScannerKind.inventory);
  service.terminal(outcome, code: code);
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.terminal);
  expect(controller.outcome, outcome);
  expect(controller.candidates, isEmpty);
  return session;
}

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

Color? _color(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).style?.color;

bool _enabled(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      TonalButton(:final onPressed) => onPressed != null,
      KitPressable(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

/// 고르기 화면이고 옛 개발용 화면 · 아이템 보드가 없다.
void _expectPick(WidgetTester tester, ScanSessionController controller) {
  expect(scanTabViewFor(controller), ScanTabView.pick);
  expect(_key('scan-pick'), findsOneWidget);
  expect(_key('scan-item-review'), findsNothing);
  expect(find.text('Scan preparation'), findsNothing);
}

/// 끝 사유 줄의 '신고 파일 만들기'를 눌러 신고 창(범위 `아이템`)을 연다.
Future<void> _expectItemReport(WidgetTester tester) async {
  expect(_key('scan-end-reason-report'), findsOneWidget);
  await tester.tap(_key('scan-end-reason-report'));
  await tester.pumpAndSettle();
  expect(_key('scan-report-panel'), findsOneWidget);
  expect(_text(tester, 'scan-report-scope'), startsWith('이번 스캔 · 아이템 · '));
  await tester.tap(_key('scan-report-close'));
  await tester.pumpAndSettle();
  expect(_key('scan-report-panel'), findsNothing);
}

// --- 순수 시험(가짜 컨트롤러) -----------------------------------------------------------

/// 지금 세션 값만 덮어 쓴 컨트롤러(⑤ 조건표).
class _FakeController extends ScanSessionController {
  _FakeController(MockAppService service) : super(service: service);

  ScannerSession? fakeSession;
  ScanSessionStage fakeStage = ScanSessionStage.terminal;
  String? fakeOutcome;
  bool fakePending = false;
  Map<String, dynamic>? fakeError;
  InventoryScanProfile? fakeProfile;
  ScanItemQueue? fakeQueue;
  ScannerInputFailure? fakeInputFailure;

  @override
  ScannerSession? get session => fakeSession;
  @override
  ScanSessionStage get stage => fakeStage;
  @override
  String? get outcome => fakeOutcome;
  @override
  bool get pendingReviewShown => fakePending;
  @override
  Map<String, dynamic>? get terminalError => fakeError;
  @override
  ScanItemQueue? get itemQueue => fakeQueue;
  @override
  ScanRecentDetail? recentDetail(ScannerSession session) => fakeProfile == null
      ? null
      : ScanRecentDetail(
          startedAt: DateTime(2026, 11, 12, 23),
          inventoryScanProfile: fakeProfile,
        );
  @override
  ScannerInputFailure? inputFailureFor(ScannerSession session) =>
      fakeInputFailure;
}

ScannerSession _session(ScannerKind kind) =>
    ScannerSession(id: 'sev2-fake', generation: 1, kind: kind);

// --- 보드 시험(가짜 actions) -----------------------------------------------------------

/// 후보 없이 [outcome]으로 끝난 종류(칸 0).
ScanItemReviewKind _emptyKind(
  InventoryScanProfile profile,
  ScannerSession session,
  String outcome,
) {
  final result = ScannerRecentSummary(
    session: session,
    targetId: 'mock-window',
    targetTitle: 'Blue Archive',
    outcome: outcome,
    phase: outcome,
    diagnostic: null,
    candidateCount: 0,
    reviewRequired: false,
    progressCurrent: 0,
    progressTotal: null,
    messageKey: 'scanner.inventory.grid',
    terminalError: null,
    candidates: const [],
  );
  return ScanItemReviewKind(
    queue: ScanQueueKind(
      profile: profile,
      status: switch (outcome) {
        'completed' => ScanQueueStatus.completed,
        'cancelled' => ScanQueueStatus.cancelled,
        _ => ScanQueueStatus.failed,
      },
      session: session,
      count: 0,
      result: result,
    ),
    result: result,
  );
}

/// 후보가 있지만 [outcome]으로 끝난 종류(SEV1 실패 종류).
ScanItemReviewKind _unfinishedKind(
  InventoryScanProfile profile,
  ScannerSession session,
  ScannerCandidate candidate,
) {
  final result = ScannerRecentSummary(
    session: session,
    targetId: 'mock-window',
    targetTitle: 'Blue Archive',
    outcome: 'failed',
    phase: 'failed',
    diagnostic: null,
    candidateCount: 1,
    reviewRequired: candidate.reviewRequired,
    progressCurrent: (candidate.payload['entries'] as List).length,
    progressTotal: null,
    messageKey: 'scanner.inventory.grid',
    terminalError: null,
    candidates: [candidate],
  );
  return ScanItemReviewKind(
    queue: ScanQueueKind(
      profile: profile,
      status: ScanQueueStatus.failed,
      session: session,
      count: (candidate.payload['entries'] as List).length,
      result: result,
    ),
    result: result,
    candidates: [candidate],
  );
}

Future<FakeScanItemReviewActions> _pumpBoard(
  WidgetTester tester,
  List<ScanItemReviewKind> kinds,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanItemReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanItemReviewBoardHarness(
          key: UniqueKey(),
          actions: actions,
          kinds: kinds,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return actions;
}

void main() {
  group('① ② ③ ④ 고르기 화면 아이템 끝 사유 · 신고', () {
    testWidgets('① 후보 0으로 실패한 단일 아이템 세션: 끝 사유 줄 · 경고색 · 신고 창(아이템)', (
      tester,
    ) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      await _runItem(
        tester,
        controller,
        service,
        InventoryScanProfile.techNotes,
        'failed',
        code: 'capture_failed',
      );

      _expectPick(tester, controller);
      expect(_text(tester, 'scan-end-reason'), _captureLine);
      expect(_color(tester, 'scan-end-reason'), _warn);
      expect(_key('scan-end-input-stop'), findsNothing);
      expect(find.textContaining('nick'), findsNothing);
      // 기존 학생 함수는 아이템 세션에 줄을 내지 않는다(아이템 보드 띠 동작 그대로).
      expect(scanEndReasonFor(controller), isNull);
      await _expectItemReport(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('② 중지한 아이템 세션: 중지 문구, 경고색 아님, 신고 가능', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      await _runItem(
        tester,
        controller,
        service,
        InventoryScanProfile.ooparts,
        'cancelled',
        code: 'cancelled',
      );

      _expectPick(tester, controller);
      expect(_text(tester, 'scan-end-reason'), '$_cancelledHead · 오파츠');
      expect(_color(tester, 'scan-end-reason'), AppColors.textSecondary);
      expect(_color(tester, 'scan-end-reason'), isNot(_warn));
      await _expectItemReport(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('③ 다른 스캔 뒤 레일 최근 행으로 다시 열어도 ①과 같다', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      final failed = await _runItem(
        tester,
        controller,
        service,
        InventoryScanProfile.techNotes,
        'failed',
        code: 'capture_failed',
      );
      expect(_text(tester, 'scan-end-reason'), _captureLine);

      // 다음 스캔(후보 0 완료)이 지금 세션이 되면 줄이 없다.
      await _runItem(
        tester,
        controller,
        service,
        InventoryScanProfile.ooparts,
        'completed',
      );
      _expectPick(tester, controller);
      expect(_key('scan-end-reason'), findsNothing);

      final row = _key('scan-recent-row-${failed.id}-${failed.generation}');
      expect(row, findsOneWidget);
      await tester.tap(row);
      await _settle(tester);
      expect(controller.session?.id, failed.id);
      _expectPick(tester, controller);
      expect(_text(tester, 'scan-end-reason'), _captureLine);
      expect(_color(tester, 'scan-end-reason'), _warn);
      await _expectItemReport(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('④ 완료 후보 0 아이템 세션은 줄 없음, 학생 실패 세션은 기존 학생 줄', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      await _runItem(
        tester,
        controller,
        service,
        InventoryScanProfile.techNotes,
        'completed',
      );
      _expectPick(tester, controller);
      expect(scanItemEndReasonFor(controller), isNull);
      expect(_key('scan-end-reason'), findsNothing);
      expect(_key('scan-end-reason-report'), findsNothing);

      controller.pickStudent(StudentScanMode.single);
      await tester.pump();
      unawaited(controller.startPick());
      await _settle(tester);
      expect(service.session.kind, ScannerKind.student);
      service.terminal('failed', code: 'identity_unconfirmed');
      await _settle(tester);
      expect(controller.outcome, 'failed');
      expect(scanItemEndReasonFor(controller), isNull);
      _expectPick(tester, controller);
      expect(
        _text(tester, 'scan-end-reason'),
        '학생 스캔이 실패로 끝났습니다 · 학생이 누구인지 확정하지 못했습니다 (identity_unconfirmed)',
      );
      expect(_text(tester, 'scan-end-reason'), isNot(contains('아이템')));
      expect(_color(tester, 'scan-end-reason'), _warn);
      expect(_key('scan-end-reason-report'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('⑤ scanItemEndReasonFor 조건표(순수)', () {
    test('inventory · terminal · 검토 대기 아님 · failed/cancelled일 때만 줄', () {
      final service = MockAppService();
      addTearDown(service.dispose);
      final controller = _FakeController(service);
      addTearDown(controller.dispose);
      controller.fakeProfile = InventoryScanProfile.equipment;
      for (final kind in ScannerKind.values) {
        for (final stage in ScanSessionStage.values) {
          for (final outcome in [null, 'completed', 'failed', 'cancelled']) {
            for (final pending in [false, true]) {
              controller
                ..fakeSession = _session(kind)
                ..fakeStage = stage
                ..fakeOutcome = outcome
                ..fakePending = pending;
              final shown =
                  kind == ScannerKind.inventory &&
                  stage == ScanSessionStage.terminal &&
                  !pending &&
                  (outcome == 'failed' || outcome == 'cancelled');
              final reason = scanItemEndReasonFor(controller);
              expect(
                reason != null,
                shown,
                reason: '$kind $stage $outcome pending=$pending',
              );
              if (kind == ScannerKind.inventory) {
                // 기존 학생 함수는 아이템 세션에 늘 null(반환값 그대로).
                expect(scanEndReasonFor(controller), isNull);
              }
            }
          }
        }
      }
      controller.fakeSession = null;
      controller
        ..fakeStage = ScanSessionStage.terminal
        ..fakeOutcome = 'failed'
        ..fakePending = false;
      expect(scanItemEndReasonFor(controller), isNull);
    });

    test('줄 모양: 종류 · 코드 사유 · 이유 없음 · 경고 · 입력 안내', () {
      final service = MockAppService();
      addTearDown(service.dispose);
      final controller = _FakeController(service)
        ..fakeSession = _session(ScannerKind.inventory)
        ..fakeStage = ScanSessionStage.terminal
        ..fakeOutcome = 'failed';
      addTearDown(controller.dispose);

      // 실패 · 코드 없음 · 종류 모름.
      var reason = scanItemEndReasonFor(controller)!;
      expect(reason.line, '$_failedHead · 이유를 받지 못했습니다');
      expect(reason.outcome, 'failed');
      expect(reason.warn, isTrue);
      expect(reason.code, isNull);
      expect(reason.inputStopLine, isNull);

      // 종류는 최근 기록에서, 모르는 코드는 '알 수 없는 이유'.
      controller
        ..fakeProfile = InventoryScanProfile.tacticalBd
        ..fakeError = {'code': 'something_new', 'message': 'x'};
      reason = scanItemEndReasonFor(controller)!;
      expect(
        reason.line,
        '$_failedHead · 전술 교육 BD · 알 수 없는 이유 (something_new)',
      );
      expect(reason.code, 'something_new');

      // 코드 꼴이 아니면(경로) 코드 없음과 같다.
      controller.fakeError = {'code': r'C:\Users\nick'};
      expect(
        scanItemEndReasonFor(controller)!.line,
        '$_failedHead · 전술 교육 BD · 이유를 받지 못했습니다',
      );

      // 최근 기록이 없으면 큐에서 종류를 찾는다.
      controller
        ..fakeProfile = null
        ..fakeError = null
        ..fakeQueue = ScanItemQueue(
          id: 1,
          kinds: [
            ScanQueueKind(
              profile: InventoryScanProfile.presents,
              status: ScanQueueStatus.failed,
              session: controller.fakeSession,
            ),
          ],
          end: ScanQueueEnd.failed,
        );
      expect(
        scanItemEndReasonFor(controller)!.line,
        '$_failedHead · 선물 · 이유를 받지 못했습니다',
      );

      // 중지: `cancelled` 코드는 덧붙이지 않고, 경고가 아니다.
      controller
        ..fakeOutcome = 'cancelled'
        ..fakeError = {'code': 'cancelled'};
      reason = scanItemEndReasonFor(controller)!;
      expect(reason.line, '$_cancelledHead · 선물');
      expect(reason.warn, isFalse);
      controller.fakeError = null;
      expect(scanItemEndReasonFor(controller)!.line, '$_cancelledHead · 선물');

      // 입력 문제(`input_*`)이고 관측이 있으면 안내 한 줄, 다른 코드면 관측이 있어도 없음.
      const failure = ScannerInputFailure(
        action: ScannerInputFailureAction.click,
        stage: ScannerInputFailureStage.geometry,
        targetClass: ScannerWindowClass.unity,
        foreground: null,
        hit: null,
      );
      controller
        ..fakeOutcome = 'failed'
        ..fakeError = {'code': 'input_geometry_changed'}
        ..fakeInputFailure = failure;
      reason = scanItemEndReasonFor(controller)!;
      expect(
        reason.line,
        '$_failedHead · 선물 · 스캔 중 게임 창 크기나 위치가 바뀌었습니다 (input_geometry_changed)',
      );
      expect(reason.inputStopLine, scanInputStopText(failure));
      controller.fakeError = {'code': 'capture_failed'};
      expect(scanItemEndReasonFor(controller)!.inputStopLine, isNull);
    });
  });

  group('⑥ 빈 끝 상태 보드 주 버튼 부제', () {
    testWidgets('칸 0 · 빠진 종류 0이면 적용할 칸이 없습니다(꺼짐)', (tester) async {
      final actions = await _pumpBoard(tester, [
        _emptyKind(
          InventoryScanProfile.techNotes,
          scanItemFixtureTechSession,
          'completed',
        ),
        _emptyKind(
          InventoryScanProfile.tacticalBd,
          scanItemFixtureBdSession,
          'failed',
        ),
      ]);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 0칸 인벤토리에 적용');
      expect(_text(tester, 'scan-item-apply-subtitle'), _empty);
      expect(_enabled(tester, 'scan-item-apply'), isFalse);
      await tester.tap(_key('scan-item-apply'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(actions.calls, isEmpty);

      // 종류 하나로 좁혀도 같다.
      await tester.tap(_key('scan-item-kind-tech_notes'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-subtitle'), _empty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('실패 종류 칸만 있으면 SEV1 이유 문구, 완료 칸이 있으면 기존 부제', (tester) async {
      final tech = scanItemFixtureTechCandidate();
      final bd = scanItemFixtureBdCandidate();
      final techKind = scanItemFixtureKind(
        InventoryScanProfile.techNotes,
        scanItemFixtureTechSession,
        [tech],
      );
      await _pumpBoard(tester, [
        _unfinishedKind(
          InventoryScanProfile.tacticalBd,
          scanItemFixtureBdSession,
          bd,
        ),
      ]);
      expect(_text(tester, 'scan-item-apply-subtitle'), _blocked);
      expect(_enabled(tester, 'scan-item-apply'), isFalse);

      await _pumpBoard(tester, [techKind]);
      expect(
        _text(tester, 'scan-item-apply-subtitle'),
        isNot(anyOf(_empty, _blocked)),
      );
      expect(_text(tester, 'scan-item-apply-subtitle'), endsWith('적용합니다'));
      expect(tester.takeException(), isNull);
    });
  });
}
