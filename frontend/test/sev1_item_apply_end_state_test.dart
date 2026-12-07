// SEV1: 끝나지 않은 스캔의 아이템 적용 끄기 · 빈 끝난 세션의 검토 보드 끝 상태 · K 고른 뒤 칩 `선택함`.
// 근거: XB QPV1 K 실기 2026-11-12 01:04(실패 장비 세션에 적용이 열려 있었고 백엔드가 session_not_committable로 거절, 적용 뒤 ·
// 빈 세션을 다시 열면 신고 버튼 없는 개발용 Scan preparation 화면), QPV1F2 발견(고른 뒤 칩), 사용자 결정 2026-11-12.
// - 종류 세션이 완료(`result.outcome == 'completed'`)가 아니면 그 종류 칸은 적용 대상에서 빠진다. 범위 안 대상이 0이면 주 버튼이
//   꺼지고 부제가 `끝나지 않은 스캔은 적용할 수 없습니다`다. 섞이면 완료 종류만 보내고 부제에 `끝나지 않은 <종류> n칸`을 더한다.
// - 세션 화면이고 진행 중이 아니며 남은 후보가 없는 끝난 아이템 · 학생 세션은 옛 ScanPage 대신 보드 끝 상태다.
// - abbreviated(K) 칸에서 선택이 있으면 칩은 `선택함`(중립)이다.
// 후보 · 수량은 합성 값이다(실제 스캔 결과가 아니다). 스캐너는 가짜 이벤트, 시간은 tester.pump(가짜 시계)만 쓴다.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_clock.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart';
import 'package:ba_planner_v7/ui/scan/scan_pick_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';
import 'fixtures/scan_item_review_board_fixture.dart';

const _reason = '끝나지 않은 스캔은 적용할 수 없습니다';
const _chosen = '선택함';
const _devPage = 'Scan preparation';
const _keyA = 'Item_Icon_SkillBook_Gehenna_0';
const _keyB = 'Item_Icon_ExpItem_0';

// --- 셸 시험(가짜 스캐너 이벤트 · 실제 컨트롤러) ----------------------------------------

/// 세션 시작만 받고 후보 · 끝 이벤트는 시험이 낸다. review(승인) · commit 요청을 적는다.
class _Service extends MockAppService
    with F3dScannedHistory
    implements AppClockSource {
  _Service() : super(fullStudentCatalog: true);

  @override
  DateTime get clockNow => DateTime(2026, 11, 12, 12);

  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<ScannerSession> sessions = [];
  final List<({String sessionId, String id, int entries})> reviews = [];
  final List<({String sessionId, String id})> commits = [];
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
      id: 'sev1-${sessions.length + 1}',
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

  void terminal(String outcome) =>
      emit(ScannerEventKind.terminal, {'outcome': outcome});

  /// 지금 세션의 아이템 후보(근거 없음 · 검토 필요 아님 = 바뀜 · 그대로 칸만, 기본 승인).
  ScannerCandidate inventoryCandidate(
    String id,
    List<(String, String)> entries,
  ) {
    final candidate = ScannerCandidate(
      id: id,
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.inventory,
      payload: {
        'version': 1,
        'entries': [
          for (final (index, (key, quantity)) in entries.indexed)
            {
              'key': key,
              'quantity': quantity,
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
    emit(ScannerEventKind.candidate, {
      'candidate': {
        'candidate_id': candidate.id,
        'session_id': candidate.sessionId,
        'generation': candidate.generation,
        'revision': candidate.revision,
        'scan_kind': 'inventory',
        'payload': candidate.payload,
        'evidence': const <Object>[],
        'review_required': false,
        'approved': false,
        'audit': const <Object>[],
      },
    });
    return candidate;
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
  }) {
    if (approve && candidate.kind == ScannerKind.inventory) {
      reviews.add((
        sessionId: session.id,
        id: candidate.id,
        entries: (payload['entries'] as List?)?.length ?? 0,
      ));
    }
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
  Future<Map<String, dynamic>> commitScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) {
    commits.add((sessionId: session.id, id: candidate.id));
    return super.commitScannerCandidate(
      session,
      candidate,
      profileId: profileId,
      expectedRepositoryRevision: expectedRepositoryRevision,
      idempotencyKey: idempotencyKey,
    );
  }

  /// 신고 요약(문제 칸 0 = 띠 없이 머리 버튼만). 가짜 세션은 Mock 이력에 없어서 여기서 답한다.
  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async => ScannerReportSummary.fromWire({
    'fallback_cells': 0,
    'unconfirmed_cells': 0,
    'failed_slots': 0,
    'candidate_count': 1,
    'review_required_count': 0,
    'evidence_status_counts': {'ok': 1},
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
  Future<ScannerUnresolvedSlots> scannerUnresolvedSlots(
    ScannerSession session,
    ScannerCandidate candidate,
  ) async => ScannerUnresolvedSlots(
    candidateId: candidate.id,
    candidateRevision: candidate.revision,
    slots: const [],
  );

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

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

bool _enabled(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      TonalButton(:final onPressed) => onPressed != null,
      RailButton(:final onPressed) => onPressed != null,
      KitPressable(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

/// 보드 목록의 종류 빈 줄 칩 글자(`scan-item-empty-<wire>`).
String _emptyKindChip(WidgetTester tester, InventoryScanProfile profile) =>
    tester
        .widget<BaChip>(
          find.descendant(
            of: _key('scan-item-empty-${profile.wireName}'),
            matching: find.byType(BaChip),
          ),
        )
        .label;

/// 보드 칸 타일 수.
int _tiles() => find
    .byWidgetPredicate(
      (widget) =>
          widget is KitPressable &&
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('scan-item-cell-'),
    )
    .evaluate()
    .length;

/// 아이템 보드 끝 상태: 보드 · 레일 · 신고 머리 버튼, 칸 0, 옛 개발용 화면 글자 0.
void _expectItemEndState(WidgetTester tester) {
  expect(_key('scan-item-review'), findsOneWidget);
  expect(_key('scan-item-review-rail'), findsOneWidget);
  expect(_key('scan-report-header-open'), findsOneWidget);
  expect(_tiles(), 0);
  expect(find.text(_devPage), findsNothing);
  expect(_key('scan-pick'), findsNothing);
}

/// 레일 최근 스캔 행으로 [session] 기록을 다시 연다.
Future<void> _reopen(WidgetTester tester, ScannerSession session) async {
  final row = _key('scan-recent-row-${session.id}-${session.generation}');
  expect(row, findsOneWidget);
  await tester.tap(row);
  await _settle(tester);
}

/// 지금 세션을 복원 세션처럼 보이게 하는 가짜 컨트롤러(⑤ — 후보 0 학생 세션 화면을 남긴다).
class _RestoredViewController extends ScanSessionController {
  _RestoredViewController(MockAppService service) : super(service: service);

  bool _restoredView = false;

  @override
  bool get pendingReviewShown => _restoredView || super.pendingReviewShown;

  void showRestoredView() {
    _restoredView = true;
    notifyListeners();
  }
}

// --- 보드 시험(가짜 actions) -----------------------------------------------------------

ScannerRecentSummary _summary(
  ScannerSession session,
  ScannerCandidate candidate,
  String outcome,
) => ScannerRecentSummary(
  session: session,
  targetId: 'mock-window',
  targetTitle: 'Blue Archive',
  outcome: outcome,
  phase: outcome,
  diagnostic: null,
  candidateCount: 1,
  reviewRequired: candidate.reviewRequired,
  progressCurrent: (candidate.payload['entries'] as List).length,
  progressTotal: null,
  messageKey: 'scanner.inventory.grid',
  terminalError: null,
  candidates: [candidate],
);

/// 끝났지만 완료가 아닌 종류(실패 · 중지).
ScanItemReviewKind _unfinishedKind(
  InventoryScanProfile profile,
  ScannerSession session,
  ScannerCandidate candidate, {
  String outcome = 'failed',
}) {
  final result = _summary(session, candidate, outcome);
  return ScanItemReviewKind(
    queue: ScanQueueKind(
      profile: profile,
      status: outcome == 'cancelled'
          ? ScanQueueStatus.cancelled
          : ScanQueueStatus.failed,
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

/// 종류 하나의 칸(보드와 같은 규칙, 미식별 슬롯 없음).
List<ScanItemCell> _cellsOf(ScanItemReviewKind kind) => [
  for (final candidate in kind.candidates)
    ...scanItemCellsFor(
      kind: kind,
      candidate: candidate,
      base: candidate,
      stored: scanItemStoredQuantities(scanItemFixtureInventory()),
      catalogByKey: {
        for (final entry in scanItemFixtureCatalog()) entry.resourceKey: entry,
      },
    ),
];

/// K 줄 후보(기술 노트): 원판독 `x27K` · 천 단위 27000, 그리고 kind 없는 수량 null 칸 하나.
ScannerCandidate _thousandsCandidate() {
  final gehenna = scanItemFixtureTechKey('Gehenna', 4);
  final valkyrie = scanItemFixtureTechKey('Valkyrie', 4);
  final entries = [
    {
      'key': gehenna,
      'quantity': null,
      'item_id': gehenna,
      'name': null,
      'observed_slot': 0,
      'profile_id': 'tech_notes',
      'inventory_scan_profile': 'tech_notes',
      'quantity_kind': 'abbreviated',
      'recognized_text': 'x27K',
      'thousands_quantity': '27000',
    },
    {
      'key': valkyrie,
      'quantity': null,
      'item_id': valkyrie,
      'name': null,
      'observed_slot': 1,
      'profile_id': 'tech_notes',
      'inventory_scan_profile': 'tech_notes',
    },
  ];
  return ScannerCandidate(
    id: 'cand-sev1-k',
    sessionId: scanItemFixtureTechSession.id,
    generation: scanItemFixtureTechSession.generation,
    revision: 1,
    kind: ScannerKind.inventory,
    payload: {
      'version': 1,
      'catalog_revision': 'sev1-test',
      'entries': entries,
    },
    evidence: [
      for (final entry in entries)
        ScannerFieldEvidence(
          field: 'entries[${entry['observed_slot']}].item_id',
          status: 'ok',
          source: 'inventory_detail',
          confidence: 0.97,
        ),
    ],
    reviewRequired: true,
    approved: false,
  );
}

void main() {
  group('① 끝나지 않은 종류만 있으면 적용이 꺼진다', () {
    testWidgets('실패 세션: 주 버튼 꺼짐 · 이유 부제, 적용 호출 0, 보기 · 고치기 · 신고는 그대로', (
      tester,
    ) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      unawaited(
        controller.startItemQueue(const [InventoryScanProfile.techNotes]),
      );
      await _settle(tester);
      final candidate = service.inventoryCandidate('item-1', [
        (_keyA, '12'),
        (_keyB, '9'),
      ]);
      service.terminal('failed');
      await _settle(tester);

      expect(controller.itemQueue!.kinds.single.status, ScanQueueStatus.failed);
      expect(_key('scan-item-review'), findsOneWidget);
      expect(_tiles(), 2);
      expect(_text(tester, 'scan-item-apply-subtitle'), _reason);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 0칸 인벤토리에 적용');
      expect(_enabled(tester, 'scan-item-apply'), isFalse);
      await tester.tap(_key('scan-item-apply'), warnIfMissed: false);
      await _settle(tester);
      expect(service.reviews, isEmpty);
      expect(service.commits, isEmpty);

      // 칸 보기 · 고치기는 그대로다.
      final cellId =
          '${scanCandidateKey(candidate)}#k:${scanItemEntryKey({'key': _keyA})}';
      await tester.tap(_key('scan-item-cell-$cellId'));
      await _settle(tester);
      expect(_text(tester, 'scan-item-inspector-title'), contains('기술 노트'));
      await tester.tap(_key('scan-item-quantity-plus'));
      await _settle(tester);
      expect(
        find.descendant(
          of: _key('scan-item-cell-value-$cellId'),
          matching: find.text('13'),
        ),
        findsOneWidget,
      );
      expect(_enabled(tester, 'scan-item-apply'), isFalse);
      expect(_text(tester, 'scan-item-apply-subtitle'), _reason);

      // 신고 머리 버튼이 있다.
      expect(_key('scan-report-header-open'), findsOneWidget);
      expect(find.text(_devPage), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('완료가 아닌 결과 · 결과 없음은 적용 대상이 아니다(순수)', () {
      final tech = scanItemFixtureTechCandidate();
      final completed = scanItemFixtureKind(
        InventoryScanProfile.techNotes,
        scanItemFixtureTechSession,
        [tech],
      );
      expect(scanItemKindApplicable(completed), isTrue);
      for (final outcome in ['failed', 'cancelled']) {
        expect(
          scanItemKindApplicable(
            _unfinishedKind(
              InventoryScanProfile.techNotes,
              scanItemFixtureTechSession,
              tech,
              outcome: outcome,
            ),
          ),
          isFalse,
        );
      }
      expect(
        scanItemKindApplicable(
          const ScanItemReviewKind(
            queue: ScanQueueKind(profile: InventoryScanProfile.techNotes),
          ),
        ),
        isFalse,
      );
    });
  });

  group('② 완료 · 실패 종류가 섞이면 완료 종류만 보낸다', () {
    testWidgets('payload는 완료 종류 후보뿐, 부제에 빠진 종류', (tester) async {
      final tech = scanItemFixtureTechCandidate();
      final bd = scanItemFixtureBdCandidate();
      final techKind = scanItemFixtureKind(
        InventoryScanProfile.techNotes,
        scanItemFixtureTechSession,
        [tech],
      );
      final bdKind = _unfinishedKind(
        InventoryScanProfile.tacticalBd,
        scanItemFixtureBdSession,
        bd,
      );
      final techCells = _cellsOf(techKind);
      final bdCells = _cellsOf(bdKind);
      final approved = techCells.where((cell) => cell.approvedByDefault).length;
      final review = techCells.where((cell) => cell.reviewGroup).length;
      expect(approved, greaterThan(0));
      expect(bdCells.where((cell) => cell.approvedByDefault), isNotEmpty);

      final actions = await _pumpBoard(tester, [techKind, bdKind]);
      expect(_text(tester, 'scan-item-apply-title'), '승인한 $approved칸 인벤토리에 적용');
      final parts = [
        if (review > 0) '확인 필요 $review칸',
        '끝나지 않은 전술 교육 BD ${bdCells.length}칸',
      ];
      expect(
        _text(tester, 'scan-item-apply-subtitle'),
        '${parts.join(' · ')}은 빼고 적용합니다',
      );
      expect(_enabled(tester, 'scan-item-apply'), isTrue);

      // 범위를 실패 종류 하나로 좁히면 대상 0: 꺼짐 · 이유.
      await tester.tap(_key('scan-item-kind-tactical_bd'));
      await tester.pumpAndSettle();
      expect(_text(tester, 'scan-item-apply-subtitle'), _reason);
      expect(_enabled(tester, 'scan-item-apply'), isFalse);
      await tester.tap(_key('scan-item-kind-all'));
      await tester.pumpAndSettle();

      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      expect(actions.subsetPayloads.keys, [scanCandidateKey(tech)]);
      expect(
        actions.subsetPayloads[scanCandidateKey(tech)]!['entries'],
        hasLength(approved),
      );
      expect(actions.calls.where((call) => call.contains(bd.id)), isEmpty);
      expect(actions.calls, hasLength(2));
      expect(_text(tester, 'scan-item-apply-note'), '1종류 · $approved칸을 적용했습니다');
      expect(tester.takeException(), isNull);
    });
  });

  group('③ ④ 빈 끝난 아이템 세션은 보드 끝 상태', () {
    testWidgets('③ 모두 적용한 완료 세션을 다시 열면 보드 끝 상태(확정 칩 · 신고)', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      unawaited(
        controller.startItemQueue(const [InventoryScanProfile.techNotes]),
      );
      await _settle(tester);
      final session = service.session;
      service.inventoryCandidate('item-1', [(_keyA, '12'), (_keyB, '9')]);
      service.terminal('completed');
      await _settle(tester);
      expect(_enabled(tester, 'scan-item-apply'), isTrue);
      await tester.tap(_key('scan-item-apply'));
      await _settle(tester);
      expect(service.commits.map((item) => item.id), ['item-1']);

      // 마지막 후보를 적용하면 보드를 내리고 고르기로 온다(X2X). 최근 행으로 다시 연 기록은 세션 화면이다(X2SL).
      expect(scanTabViewFor(controller), ScanTabView.pick);
      await _reopen(tester, session);
      expect(scanTabViewFor(controller), ScanTabView.session);
      _expectItemEndState(tester);
      expect(_emptyKindChip(tester, InventoryScanProfile.techNotes), '확정');
      expect(_key('scan-item-empty-tech_notes'), findsOneWidget);
      expect(_enabled(tester, 'scan-item-apply'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('④ 후보 0으로 실패한 종류가 든 큐를 다시 열면 실패 칩 · 신고', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = await _openShellScanTab(tester, service);
      unawaited(
        controller.startItemQueue(const [
          InventoryScanProfile.techNotes,
          InventoryScanProfile.ooparts,
        ]),
      );
      await _settle(tester);
      service.terminal('failed'); // 기술 노트: 후보 0
      await _settle(tester);
      expect(service.sessions, hasLength(2));
      final second = service.session;
      service.inventoryCandidate('item-2', [(_keyA, '12')]);
      service.terminal('completed');
      await _settle(tester);
      expect(controller.itemQueueRunning, isFalse);
      expect(_emptyKindChip(tester, InventoryScanProfile.techNotes), '실패');
      await tester.tap(_key('scan-item-apply'));
      await _settle(tester);
      expect(service.commits.map((item) => item.sessionId), [second.id]);

      expect(scanTabViewFor(controller), ScanTabView.pick);
      await _reopen(tester, second);
      expect(scanTabViewFor(controller), ScanTabView.session);
      _expectItemEndState(tester);
      expect(_emptyKindChip(tester, InventoryScanProfile.techNotes), '실패');
      expect(_emptyKindChip(tester, InventoryScanProfile.ooparts), '확정');
      expect(tester.takeException(), isNull);
    });
  });

  group('⑤ 빈 학생 세션(가능한 범위)', () {
    // 지금 컨트롤러로는 남은 후보 0인 학생 세션이 세션 화면에 남는 길을 찾지 못했다(복원 행을 모두 적용하면 컨트롤러가 복원 보드를
    // 닫고 고르기로 간다, 후보 0으로 끝난 학생 스캔은 고르기다). 그래서 가짜 컨트롤러로 복원 세션 화면을 남겨 끝 상태만 본다.
    testWidgets('후보 0 학생 세션이 세션 화면이면 빈 학생 보드 · 레일(옛 화면 없음)', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      final controller = _RestoredViewController(service);
      addTearDown(controller.dispose);
      controller.ensureStarted();
      await tester.pump();
      final profiles = await service.listProfiles();
      await controller.selectProfile(
        profiles.firstWhere(
          (item) => item.selected,
          orElse: () => profiles.first,
        ),
      );
      await tester.pump();
      controller
        ..chooseTarget('mock-window')
        ..pickStudent(StudentScanMode.single);
      await tester.binding.setSurfaceSize(const Size(2560, 1392));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: ScanTabPage(
              service: service,
              controller: controller,
              onCandidateHandoff: (_, _) {},
            ),
          ),
        ),
      );
      await _settle(tester);
      unawaited(controller.startPick());
      await _settle(tester);
      expect(service.session.kind, ScannerKind.student);
      service.terminal('failed');
      await _settle(tester);
      expect(controller.stage, ScanSessionStage.terminal);
      expect(controller.candidates, isEmpty);
      expect(scanTabViewFor(controller), ScanTabView.pick);

      controller.showRestoredView();
      await _settle(tester);
      expect(scanTabViewFor(controller), ScanTabView.session);
      expect(_key('scan-review'), findsOneWidget);
      expect(
        tester
            .widget<ScanStudentReviewBoard>(find.byType(ScanStudentReviewBoard))
            .candidates,
        isEmpty,
      );
      expect(_key('scan-review-rail'), findsOneWidget);
      expect(_key('scan-rail-pending-close'), findsOneWidget);
      expect(find.text(_devPage), findsNothing);
      expect(_key('scan-pick'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('⑥ K 칸 고른 뒤 칩', () {
    test('선택이 있으면 선택함(중립), 고르기 전 선택 필요, 다른 칸 읽지 못함(순수)', () {
      final candidate = _thousandsCandidate();
      final kind = scanItemFixtureKind(
        InventoryScanProfile.techNotes,
        scanItemFixtureTechSession,
        [candidate],
      );
      final cells = {
        for (final cell in _cellsOf(kind)) cell.entry!['key']: cell,
      };
      final k = cells[scanItemFixtureTechKey('Gehenna', 4)]!;
      final other = cells[scanItemFixtureTechKey('Valkyrie', 4)]!;
      expect(k.state, ScanItemCellState.unread);
      expect(k.reviewGroup, isTrue);
      expect(k.approvedByDefault, isFalse);
      expect(scanItemCellChip(k), ('K 선택', AppTones.warn)); // ㉓ 10
      for (final choice in ScanItemThousandsChoice.values) {
        expect(scanItemCellChip(k, choice: choice), (_chosen, AppTones.gray));
        expect(scanItemCellChip(other, choice: choice).$1, '수량 미판독');
      }
      expect(scanItemCellChip(other), ('수량 미판독', AppTones.warn));
    });

    testWidgets('보드: 천 단위 · 직접 입력을 고르면 칩이 선택함', (tester) async {
      final candidate = _thousandsCandidate();
      await _pumpBoard(tester, [
        scanItemFixtureKind(
          InventoryScanProfile.techNotes,
          scanItemFixtureTechSession,
          [candidate],
        ),
      ]);
      String chip() =>
          tester.widget<BaChip>(_key('scan-item-inspector-chip')).label;
      await tester.tap(
        _key(
          'scan-item-cell-'
          '${scanItemFixtureCellId(candidate, scanItemFixtureTechKey('Gehenna', 4))}',
        ),
      );
      await tester.pumpAndSettle();
      expect(chip(), 'K 선택');
      await tester.tap(_key('scan-item-thousands-use'));
      await tester.pumpAndSettle();
      expect(chip(), _chosen);
      expect(
        tester.widget<BaChip>(_key('scan-item-inspector-chip')).tone,
        AppTones.gray,
      );
      await tester.tap(_key('scan-item-thousands-manual'));
      await tester.pumpAndSettle();
      expect(chip(), _chosen);

      await tester.tap(
        _key(
          'scan-item-cell-'
          '${scanItemFixtureCellId(candidate, scanItemFixtureTechKey('Valkyrie', 4))}',
        ),
      );
      await tester.pumpAndSettle();
      expect(chip(), '수량 미판독');
      expect(tester.takeException(), isNull);
    });
  });
}
