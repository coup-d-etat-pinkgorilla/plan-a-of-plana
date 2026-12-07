// X2AB: 알파-1.2 사용자 실기 R5(2026-11-01, 사용자 결정 "재검증 뒤 적용 + 안내").
// - 게임 창을 찾지 못한 빈 안내 화면에도 `검토 대기 N명`(같은 key · 같은 읽기 규칙) — 열고 닫으면 빈 화면으로 돌아온다.
// - 확인 필요 행의 적용 막힘 이유 한 줄(다른 복장 인연 / 재검증 전 / 재검증 뒤에도 막힘) — 복원 보드와 일반 결과 보드.
// - 조용한 끝 없애기: 서비스 · 세션이 없으면 '지금은 재검증할 수 없습니다 …', revision이 그대로면 '재검증 결과가 바뀌지 않았습니다'.
// - 복원 뒤 실제 적용: 보류(검토 대기) → 복원 → 고치기 → 재검증 → 적용 버튼을 실제로 누름 → commit · 검토 대기에서 빠짐 · 수 감소.
// Mock 재검증 응답만 이 파일의 하위 클래스가 바꾼다(mock_app_service 기본 동작 그대로). 실제 시간 대기 없음(가짜 pump · 완료 대기).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_review_board_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_review_board_adapter.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _revalidateReason = 'edited_and_revalidated_in_scan_page';

/// 사용자 신고 2건과 같은 꼴: 계산 검증이 다른 복장 인연 랭크를 몰라 멈췄다.
const _alternateMissing = ScannerFieldEvidence(
  field: 'student_stat_validation',
  status: 'dependency_missing',
  source: 'student_stats_v1',
  confidence: 0,
  note: 'alternate relationship rank is missing',
  details: {
    'dependencies': [
      {'kind': 'alternate_relationship', 'key': '10122'},
    ],
  },
);

const _statVerified = ScannerFieldEvidence(
  field: 'student_stat_validation',
  status: 'verified',
  source: 'student_stats_v1',
  confidence: 1,
);

const _levelUncertain = ScannerFieldEvidence(
  field: 'level',
  status: 'uncertain',
  source: 'fixture',
  confidence: 0.6,
);

/// 시험이 고르는 재검증(`scanner.candidate.review` approve:false) 응답.
enum _Revalidation {
  /// Mock 그대로(확인한 필드 · 계산 검증을 verified로, 남은 문제가 없으면 review_required false).
  mock,

  /// 새 revision이지만 계산 검증이 여전히 다른 복장 인연 때문에 `dependency_missing`.
  alternateMissing,

  /// 같은 revision을 그대로 돌려준다.
  unchanged,

  /// 백엔드가 거절한다.
  rejected,
}

class _X2abService extends MockAppService {
  _X2abService() : super(fullStudentCatalog: true);

  _Revalidation revalidation = _Revalidation.mock;
  final List<({String candidateId, bool approve, String reason})> reviews = [];
  final List<String> commits = [];
  int pendingCalls = 0;

  @override
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
  }) async {
    reviews.add((candidateId: candidate.id, approve: approve, reason: reason));
    final revalidating = reason == _revalidateReason;
    if (revalidating && revalidation == _Revalidation.unchanged) {
      return candidate;
    }
    if (revalidating && revalidation == _Revalidation.rejected) {
      throw BackendRemoteException(
        code: 'invalid_payload',
        message: 'rejected by test',
      );
    }
    final reviewed = await super.reviewScannerCandidate(
      session,
      candidate,
      payload,
      approve: approve,
      reason: reason,
      relationshipRanks: relationshipRanks,
      confirmedFields: confirmedFields,
    );
    if (!revalidating || revalidation != _Revalidation.alternateMissing) {
      return reviewed;
    }
    return ScannerCandidate(
      id: reviewed.id,
      sessionId: reviewed.sessionId,
      generation: reviewed.generation,
      revision: reviewed.revision,
      kind: reviewed.kind,
      payload: reviewed.payload,
      evidence: [
        for (final item in reviewed.evidence)
          if (item.field != 'student_stat_validation') item,
        _alternateMissing,
      ],
      reviewRequired: true,
      approved: false,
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
  Future<ScannerPendingReview> pendingScannerReview(String profileId) {
    pendingCalls += 1;
    return super.pendingScannerReview(profileId);
  }
}

Future<RepositoryProfile> _selected(MockAppService service) async {
  final profiles = await service.listProfiles();
  return profiles.firstWhere(
    (profile) => profile.selected,
    orElse: () => profiles.first,
  );
}

/// 앱이 읽기 전에 Mock 검토 대기에 두 학생을 저장한다(보류 → 앱 종료와 같은 상태): `seed-fix`(레벨 신뢰도 낮음, 계산 일치) ·
/// `seed-alt`(다른 복장 인연으로 계산 검증 멈춤). 둘 다 확정값과 레벨이 다르다.
Future<void> _seedPending(_X2abService service) async {
  final profile = await _selected(service);
  final state = await service.loadRepositoryState(profile.id);
  final students = [
    for (final student in state.students)
      if (student.values['level'] is int) student,
  ]..sort((a, b) => a.studentId.compareTo(b.studentId));
  const session = ScannerSession(
    id: 'x2ab-seed',
    generation: 77,
    kind: ScannerKind.student,
  );
  final rows = [
    ('seed-fix', students[0], const [_levelUncertain, _statVerified]),
    ('seed-alt', students[1], const [_alternateMissing]),
  ];
  var revision = state.revision;
  for (final (id, student, evidence) in rows) {
    final level = student.values['level'] as int;
    revision = (await service.deferScannerCandidate(
      session,
      ScannerCandidate(
        id: id,
        sessionId: session.id,
        generation: session.generation,
        revision: 1,
        kind: ScannerKind.student,
        payload: {
          'version': 1,
          'student_id': student.studentId,
          'values': {'level': level >= 90 ? level - 1 : level + 1},
        },
        evidence: evidence,
        reviewRequired: true,
        approved: false,
      ),
      profileId: profile.id,
      expectedRepositoryRevision: revision,
      idempotencyKey: 'x2ab-$id',
    )).revision;
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pumpAndSettle();
}

/// 셸을 띄우고 창을 연결하지 않은 채 스캔 탭을 연다(스캔 기록 0회 → 빈 안내 화면).
Future<ScanSessionController> _openScanTab(
  WidgetTester tester,
  MockAppService service, {
  Size size = const Size(2560, 1392),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('top-tab-scan')));
  await _settle(tester);
  return tester
      .widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false))
      .controller;
}

/// 빈 화면에서 `검토 대기 N명`을 눌러 복원 보드를 연다.
Future<void> _openPending(WidgetTester tester) async {
  await tester.tap(_key('scan-pick-pending-review'));
  await _settle(tester);
}

/// 행을 고르고 고치기 → (레벨 화면 확인) → 재검증.
Future<void> _revalidate(
  WidgetTester tester,
  String id, {
  bool confirmLevel = false,
}) async {
  await tester.tap(_key('scan-review-fix-$id'));
  await _settle(tester);
  if (confirmLevel) {
    await tester.ensureVisible(_key('scan-review-confirm-level'));
    await tester.pumpAndSettle();
    await tester.tap(_key('scan-review-confirm-level'));
    await tester.pump();
  }
  await tester.tap(_key('scan-review-revalidate'));
  await _settle(tester);
}

Finder _key(String value) => find.byKey(ValueKey(value));

String _label(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      Text(:final data) => data ?? '',
      TonalButton(:final label) => label,
      final widget => throw StateError('no text: $key ($widget)'),
    };

bool _enabled(WidgetTester tester, String key) =>
    switch (tester.widget(_key(key))) {
      TonalButton(:final onPressed) => onPressed != null,
      RailButton(:final onPressed) => onPressed != null,
      final widget => throw StateError('not a button: $key ($widget)'),
    };

String? _reason(WidgetTester tester) {
  final finder = _key('scan-review-apply-reason');
  return finder.evaluate().isEmpty
      ? null
      : _label(tester, 'scan-review-apply-reason');
}

ScanReviewEntry _entry(
  ScannerCandidate candidate, {
  ConfirmedStudentState? current,
}) => scanReviewEntryFor(candidate, current: current);

void main() {
  group('blocked reason rule', () {
    final current = scanReviewFixtureCurrent();
    ScannerCandidate mika({
      List<ScannerFieldEvidence> evidence = const [_statVerified],
      bool reviewRequired = true,
      int revision = 1,
      List<Map<String, dynamic>> audit = const [],
    }) => ScannerCandidate(
      id: 'c-mika',
      sessionId: 's',
      generation: 1,
      revision: revision,
      kind: ScannerKind.student,
      payload: {
        'version': 1,
        'student_id': 'mika',
        'values': {...scanReviewFixtureBase(), 'level': 89},
      },
      evidence: evidence,
      reviewRequired: reviewRequired,
      approved: false,
      audit: audit,
    );

    test('alternate relationship dependency wins, revalidated or not', () {
      final entry = _entry(
        mika(evidence: const [_alternateMissing]),
        current: current['mika'],
      );
      expect(entry.category, ScanReviewCategory.needsReview);
      for (final revalidated in [false, true]) {
        expect(
          scanReviewApplyBlockedReason(entry, revalidated: revalidated),
          '고치기에서 다른 복장 인연 랭크를 입력하거나 보유하지 않음을 고른 뒤 재검증하세요',
        );
      }
    });

    test('R-68: the alternate relationship row also says why, other blocked rows do not', () {
      final entry = _entry(
        mika(evidence: const [_alternateMissing]),
        current: current['mika'],
      );
      for (final revalidated in [false, true]) {
        expect(
          scanReviewApplyBlockedWhy(entry, revalidated: revalidated),
          '다른 복장의 인연을 알 수 없어 능력치를 확인하지 못했습니다',
        );
      }
      final plain = _entry(mika(), current: current['mika']);
      expect(scanReviewApplyBlockedReason(plain, revalidated: false), isNotNull);
      expect(scanReviewApplyBlockedWhy(plain, revalidated: false), isNull);
      expect(scanReviewApplyBlockedWhy(plain, revalidated: true), isNull);
    });

    test(
      'dependency_missing without an alternate relationship is not that reason',
      () {
        const other = ScannerFieldEvidence(
          field: 'student_stat_validation',
          status: 'dependency_missing',
          source: 'student_stats_v1',
          details: {
            'dependencies': [
              {'kind': 'equipment_table', 'key': 'T9'},
            ],
          },
        );
        final entry = _entry(
          mika(evidence: const [other]),
          current: current['mika'],
        );
        expect(
          scanReviewApplyBlockedReason(entry, revalidated: false),
          '고치기에서 값을 확인하고 재검증하면 적용할 수 있습니다',
        );
        expect(
          scanReviewApplyBlockedReason(entry, revalidated: true),
          '재검증을 통과하지 못했습니다 · 신뢰도 낮음',
        );
      },
    );

    test(
      'before revalidation, after a failed one (board flag or audit), flagged group',
      () {
        final before = _entry(
          mika(evidence: const [_levelUncertain, _statVerified]),
          current: current['mika'],
        );
        expect(
          scanReviewApplyBlockedReason(before, revalidated: false),
          '고치기에서 값을 확인하고 재검증하면 적용할 수 있습니다',
        );
        expect(
          scanReviewApplyBlockedReason(before, revalidated: true),
          '재검증을 통과하지 못했습니다 · 확인 필요 · 레벨',
        );
        // 복원한 행처럼 이 보드가 재검증하지 않았어도 마지막 audit가 바로 앞 revision의 재검증이면 재검증 뒤다.
        final restored = _entry(
          mika(
            evidence: const [_levelUncertain, _statVerified],
            revision: 3,
            audit: const [
              {
                'from_revision': 2,
                'reason': _revalidateReason,
                'approved': false,
                'source': 'user_review',
              },
            ],
          ),
          current: current['mika'],
        );
        expect(
          scanReviewApplyBlockedReason(restored, revalidated: false),
          '재검증을 통과하지 못했습니다 · 확인 필요 · 레벨',
        );
        // review_required뿐(근거는 안전)이면 문장만.
        final required = _entry(mika(), current: current['mika']);
        expect(
          scanReviewApplyBlockedReason(required, revalidated: true),
          '재검증을 통과하지 못했습니다',
        );
      },
    );

    test('no reason for other categories or an unidentified row', () {
      final changed = _entry(
        mika(reviewRequired: false),
        current: current['mika'],
      );
      expect(changed.category, ScanReviewCategory.changed);
      expect(scanReviewApplyBlockedReason(changed, revalidated: false), isNull);
      final unknown = _entry(
        ScannerCandidate(
          id: 'u',
          sessionId: 's',
          generation: 1,
          revision: 1,
          kind: ScannerKind.student,
          payload: const {
            'version': 1,
            'student_id': null,
            'values': <String, dynamic>{},
            'provenance': <String, dynamic>{},
          },
          evidence: const [],
          reviewRequired: true,
          approved: false,
        ),
      );
      expect(unknown.category, ScanReviewCategory.needsReview);
      expect(scanReviewApplyBlockedReason(unknown, revalidated: false), isNull);
    });
  });

  group('scan result board (not restored)', () {
    Future<FakeScanReviewActions> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final actions = FakeScanReviewActions();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: ScanReviewBoardHarness(
              actions: actions,
              candidates: scanReviewFixtureCandidates(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return actions;
    }

    testWidgets(
      'needs-review rows say why apply is off; changed rows say nothing',
      (tester) async {
        final actions = await pump(tester);
        // 첫 행 노아(폴백 신뢰도 낮음)가 골라져 있다.
        expect(_label(tester, 'scan-review-detail-title'), '노아 · 학생 정보');
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(_reason(tester), '고치기에서 값을 확인하고 재검증하면 적용할 수 있습니다');
        await tester.tap(_key('scan-review-row-c-rio'));
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'scan-review-apply'), isTrue);
        expect(_reason(tester), isNull);

        // 재검증 뒤에도 그대로 신뢰도 낮음이면 '재검증을 통과하지 못했습니다' + 머리 칩과 같은 이유.
        await tester.tap(_key('scan-review-row-c-noa'));
        await tester.pumpAndSettle();
        await tester.tap(_key('scan-review-fix-c-noa'));
        await tester.pumpAndSettle();
        await tester.tap(_key('scan-review-revalidate'));
        await tester.pumpAndSettle();
        expect(actions.calls, ['revalidate:c-noa:1']);
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(_reason(tester), '재검증을 통과하지 못했습니다 · 확인 필요 · 전용무기');

        // 재검증이 다른 복장 인연으로 멈추면 그 이유.
        actions.revalidateResult = (candidate) => scanReviewRevised(
          candidate,
          evidence: const [_alternateMissing],
          reviewRequired: true,
        );
        await tester.tap(_key('scan-review-fix-c-noa'));
        await tester.pumpAndSettle();
        await tester.tap(_key('scan-review-revalidate'));
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(
          _reason(tester),
          '고치기에서 다른 복장 인연 랭크를 입력하거나 보유하지 않음을 고른 뒤 재검증하세요',
        );
        final reason = tester.widget<Text>(_key('scan-review-apply-reason'));
        expect(reason.maxLines, 1);
        expect(reason.overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('no game window: empty screen', () {
    testWidgets('no pending rows: the empty screen stays as it was', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final controller = await _openScanTab(tester, service);
      expect(controller.selectedTarget, isNull);
      expect(_key('scan-empty-title'), findsOneWidget);
      expect(_key('scan-pick-pending-review'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      testWidgets(
        'shows 검토 대기 N명, opens the restored board and closes back ($size)',
        (tester) async {
          final service = _X2abService();
          addTearDown(service.dispose);
          await _seedPending(service);
          final controller = await _openScanTab(tester, service, size: size);
          expect(controller.selectedTarget, isNull, reason: '창을 연결하지 않았다');
          expect(_key('scan-empty-title'), findsOneWidget);
          expect(_label(tester, 'scan-pick-pending-review'), '검토 대기 2명');
          expect(_enabled(tester, 'scan-pick-pending-review'), isTrue);
          final calls = service.pendingCalls;
          await _openPending(tester);
          expect(service.pendingCalls, calls, reason: '읽어 둔 세션을 연다');
          expect(controller.pendingReviewShown, isTrue);
          expect(_key('scan-review'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(_key('scan-rail-pending-close'));
          await _settle(tester);
          expect(controller.pendingReviewShown, isFalse);
          expect(_key('scan-review'), findsNothing);
          expect(
            _key('scan-empty-title'),
            findsOneWidget,
            reason: '빈 화면으로 돌아온다',
          );
          expect(_label(tester, 'scan-pick-pending-review'), '검토 대기 2명');
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('restored board without a game window', () {
    testWidgets(
      'fix → revalidate → apply is pressed for real: commit, out of the queue, count drops',
      (tester) async {
        final service = _X2abService();
        addTearDown(service.dispose);
        await _seedPending(service);
        final controller = await _openScanTab(tester, service);
        final profileId = controller.profile!.id;
        await _openPending(tester);

        // 복원 행은 둘 다 확인 필요 — 행마다 이유.
        await tester.tap(_key('scan-review-row-seed-alt'));
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(
          _reason(tester),
          '고치기에서 다른 복장 인연 랭크를 입력하거나 보유하지 않음을 고른 뒤 재검증하세요',
        );
        await tester.tap(_key('scan-review-row-seed-fix'));
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(_reason(tester), '고치기에서 값을 확인하고 재검증하면 적용할 수 있습니다');

        // 확인하지 않고 재검증: 레벨이 여전히 신뢰도 낮음 → 적용 꺼짐 + 재검증 뒤 이유.
        await _revalidate(tester, 'seed-fix');
        expect(service.reviews.last, (
          candidateId: 'seed-fix',
          approve: false,
          reason: _revalidateReason,
        ));
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(_reason(tester), '재검증을 통과하지 못했습니다 · 확인 필요 · 레벨');

        // 레벨을 화면 확인하고 재검증: review_required false · 계산 verified → 적용 켜짐, 이유 없음.
        await _revalidate(tester, 'seed-fix', confirmLevel: true);
        expect(controller.candidates['seed-fix']!.reviewRequired, isFalse);
        expect(_enabled(tester, 'scan-review-apply'), isTrue);
        expect(_reason(tester), isNull);
        expect(service.commits, isEmpty);

        await tester.tap(_key('scan-review-apply'));
        await _settle(tester);
        expect(service.reviews.last, (
          candidateId: 'seed-fix',
          approve: true,
          reason: 'applied_in_scan_page',
        ));
        expect(service.commits, ['seed-fix']);
        expect(service.debugPendingReviewIds(profileId), ['seed-alt']);
        expect(controller.pendingReviewCount, 1);
        expect(controller.busyCandidateIds, isEmpty);
        expect(_key('scan-review-row-seed-fix'), findsNothing);
        expect(_key('scan-review-row-seed-alt'), findsOneWidget);

        await tester.tap(_key('scan-rail-pending-close'));
        await _settle(tester);
        expect(_label(tester, 'scan-pick-pending-review'), '검토 대기 1명');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a revalidation that still lacks the alternate rank keeps apply off with that reason',
      (tester) async {
        final service = _X2abService()
          ..revalidation = _Revalidation.alternateMissing;
        addTearDown(service.dispose);
        await _seedPending(service);
        final controller = await _openScanTab(tester, service);
        await _openPending(tester);
        await tester.tap(_key('scan-review-row-seed-fix'));
        await tester.pumpAndSettle();
        await _revalidate(tester, 'seed-fix', confirmLevel: true);
        expect(controller.candidates['seed-fix']!.revision, 2);
        expect(_enabled(tester, 'scan-review-apply'), isFalse);
        expect(
          _reason(tester),
          '고치기에서 다른 복장 인연 랭크를 입력하거나 보유하지 않음을 고른 뒤 재검증하세요',
        );
        // R-68: 상태 줄이 비어 있으면 '왜' 한 줄이 그 자리에 선다.
        expect(
          _label(tester, 'scan-review-status'),
          '다른 복장의 인연을 알 수 없어 능력치를 확인하지 못했습니다',
        );
        expect(service.commits, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'an unchanged revision is said on the row; a rejection keeps its own error',
      (tester) async {
        final service = _X2abService()..revalidation = _Revalidation.unchanged;
        addTearDown(service.dispose);
        await _seedPending(service);
        final controller = await _openScanTab(tester, service);
        await _openPending(tester);
        await tester.tap(_key('scan-review-row-seed-fix'));
        await tester.pumpAndSettle();
        await _revalidate(tester, 'seed-fix', confirmLevel: true);
        expect(_label(tester, 'scan-review-status'), '재검증 결과가 바뀌지 않았습니다');
        expect(controller.candidateErrors['seed-fix'], '재검증 결과가 바뀌지 않았습니다');
        expect(controller.busyCandidateIds, isEmpty, reason: 'busy 시작 · 끝이 짝');
        expect(_enabled(tester, 'scan-review-apply'), isFalse);

        service.revalidation = _Revalidation.rejected;
        await _revalidate(tester, 'seed-fix', confirmLevel: true);
        expect(_label(tester, 'scan-review-status'), startsWith('재검증 실패'));
        expect(
          _label(tester, 'scan-review-status'),
          contains('rejected by test'),
        );
        expect(controller.busyCandidateIds, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('controller · adapter silent ends', () {
    testWidgets(
      'no session to revalidate in: row error, busy never set, nothing sent',
      (tester) async {
        final service = _X2abService();
        addTearDown(service.dispose);
        final controller = ScanSessionController(service: service);
        addTearDown(controller.dispose);
        controller.ensureStarted();
        await tester.pump();
        await controller.selectProfile(await _selected(service));
        await tester.pump();
        var busySeen = false;
        void listener() {
          if (controller.busyCandidateIds.isNotEmpty) busySeen = true;
        }

        controller.addListener(listener);
        addTearDown(() => controller.removeListener(listener));
        final candidate = scanReviewCandidate('c-gone', 'mika', {
          ...scanReviewFixtureBase(),
          'level': 89,
        }, reviewRequired: true);
        await controller.revalidateStudentCandidate(
          candidate,
          candidate.payload,
          const {},
          const {},
        );
        expect(
          controller.candidateErrors['c-gone'],
          '지금은 재검증할 수 없습니다 — 백엔드 연결을 확인하세요',
        );
        expect(controller.candidateNotice, '지금은 재검증할 수 없습니다 — 백엔드 연결을 확인하세요');
        expect(busySeen, isFalse);
        expect(service.reviews, isEmpty);

        // 보드 어댑터도 null을 돌려주지만 그 이유를 '바뀌지 않았습니다'로 덮지 않는다.
        final revised = await ScanReviewBoardControllerActions(
          controller,
        ).revalidate(candidate, candidate.payload, const {}, const {});
        expect(revised, isNull);
        expect(
          controller.candidateErrors['c-gone'],
          '지금은 재검증할 수 없습니다 — 백엔드 연결을 확인하세요',
        );
        expect(busySeen, isFalse);
      },
    );
  });
}
