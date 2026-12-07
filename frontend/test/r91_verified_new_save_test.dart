// R-91(사용자 2026-12-03 22:46 · CM 23:00): 처음 스캔한 계정에서 검증된 학생을 한 번에 저장하는 `검증된 n명 모두 저장`.
// - 대상(순수): 확정값이 없어 '새 학생'이고 문제(검토 요구 · 안전 밖 근거 · 적용 실패 · 고친 값 오류)가 없으며 계산 검증이
//   `verified`인 학생. 계산 검증이 없는 새 학생 · 확인 필요 · 미식별 학생은 넣지 않는다.
// - 순서(순수, MMC 12-03 23:54 · CM 12-04 00:50): 학생마다 승인 → commit. 보드가 따로 재검증하지 않는다(승인이 백엔드에서
//   다시 검증한다 · 따로 부르는 재검증은 애용품 증명을 거둬 검증된 학생을 뒤집을 수 있다). 승인 응답이 검증되지 않으면
//   저장하지 않고 넘기며(확인 필요로 남음), 승인 · commit 실패면 그 학생에서 멈춘다.
// - 화면: 새 학생 묶음 머리 아래 일괄 행(제목 · 한 줄 · 단추), 누르면 저장 · 결과 줄. 바뀐 학생 일괄 행과 섞이지 않는다.
// 후보 · 값은 합성 값이다(실제 스캔 결과가 아니다).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
    (tester.widget(_key(key)) as Text).data ?? '';

ScanReviewEntry _entry(ScannerCandidate candidate) =>
    scanReviewEntryFor(candidate, current: null);

/// 검증된 새 학생 셋 · 계산 검증 없는 새 학생 하나 · 검토를 요구한 학생 하나.
List<ScannerCandidate> _candidates() {
  final base = scanReviewFixtureBase();
  return [
    scanReviewCandidate('c-noa', 'noa', base),
    scanReviewCandidate('c-aru', 'aru', base),
    scanReviewCandidate('c-mika', 'mika', base),
    scanReviewCandidate('c-hina', 'hina', base, evidence: const []),
    scanReviewCandidate('c-toki', 'toki', base, reviewRequired: true),
  ];
}

Future<FakeScanReviewActions> _pump(
  WidgetTester tester, {
  FakeScanReviewActions? actions,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = actions ?? FakeScanReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          actions: fake,
          candidates: _candidates(),
          currentStudents: const {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fake;
}

void main() {
  group('대상(순수)', () {
    test('검증된 새 학생만 든다', () {
      final entries = [for (final item in _candidates()) _entry(item)];
      expect(
        [for (final entry in scanReviewVerifiedNewTargets(entries)) entry.id],
        ['c-noa', 'c-aru', 'c-mika'],
      );
      // 계산 검증 없는 새 학생은 새 학생이지만 넣지 않는다 · 검토 요구는 확인 필요다.
      expect(entries[3].category, ScanReviewCategory.newStudent);
      expect(scanReviewVerifiedNew(entries[3]), isFalse);
      expect(entries[4].category, ScanReviewCategory.needsReview);
      expect(scanReviewVerifiedNew(entries[4]), isFalse);
      // 확정값이 있는 바뀐 학생은 이 단추가 아니라 `n명 한 번에 적용`이 맡는다.
      final changed = scanReviewEntryFor(
        _candidates().first,
        current: scanReviewFixtureCurrent()['noa'],
      );
      expect(changed.category, ScanReviewCategory.changed);
      expect(scanReviewVerifiedNew(changed), isFalse);
      expect(scanReviewVerifiedSaveLabel(3), '검증된 3명 모두 저장');
    });
  });

  group('순서(순수)', () {
    bool verified(ScannerCandidate candidate) =>
        scanReviewVerifiedNew(_entry(candidate));

    test('승인 → commit, 따로 재검증하지 않고 이미 승인된 학생은 승인을 건너뛴다', () async {
      final actions = FakeScanReviewActions();
      final [noa, aru, ..._] = _candidates();
      final run = await runScanReviewVerifiedSave(
        candidates: [noa, scanReviewRevised(aru, approved: true)],
        startRevision: 10,
        actions: actions,
        stillVerified: verified,
      );
      expect(actions.calls, [
        'approve:c-noa:1',
        'commit:c-noa:10',
        'commit:c-aru:11',
      ]);
      expect(
        actions.calls.any((call) => call.startsWith('revalidate')),
        isFalse,
      );
      expect(run.appliedIds, ['c-noa', 'c-aru']);
      expect(run.rejectedIds, isEmpty);
      expect(run.repositoryRevision, 12);
      expect(run.stopped, isFalse);
    });

    test('승인 응답이 검증되지 않으면 저장하지 않고 넘긴다 · commit 실패면 멈춘다', () async {
      final actions = FakeScanReviewActions()
        ..approveResult = (approved) => switch (approved.id) {
          'c-noa' => scanReviewRevised(approved, evidence: const []),
          'c-aru' => scanReviewRevised(approved, reviewRequired: true),
          _ => approved,
        };
      final [noa, aru, mika, ..._] = _candidates();
      final failing = FakeScanReviewActions()..failCommitIds.add('c-mika');
      final run = await runScanReviewVerifiedSave(
        candidates: [noa, aru, mika],
        startRevision: 10,
        actions: actions,
        stillVerified: verified,
      );
      expect(actions.calls, [
        'approve:c-noa:1',
        'approve:c-aru:1',
        'approve:c-mika:1',
        'commit:c-mika:10',
      ]);
      expect(run.appliedIds, ['c-mika']);
      expect(run.rejectedIds, ['c-noa', 'c-aru']);
      expect(run.remainingIds, isEmpty);
      expect(run.stopped, isFalse);

      final stopped = await runScanReviewVerifiedSave(
        candidates: [noa, mika, aru],
        startRevision: 10,
        actions: failing,
        stillVerified: verified,
      );
      expect(failing.calls, [
        'approve:c-noa:1',
        'commit:c-noa:10',
        'approve:c-mika:1',
        'commit:c-mika:11',
      ]);
      expect(stopped.appliedIds, ['c-noa']);
      expect(stopped.remainingIds, ['c-mika', 'c-aru']);
      expect(stopped.failed?.id, 'c-mika');
      expect(stopped.error, isNotNull);
    });
  });

  group('화면', () {
    testWidgets('새 학생 묶음 일괄 행: 누르면 검증된 셋만 저장하고 결과 줄을 남긴다', (tester) async {
      final actions = await _pump(tester);
      expect(_key('scan-review-group-newStudent'), findsOneWidget);
      // 바뀐 학생이 없으면 그 일괄 행은 없다.
      expect(_key('scan-review-bulk-apply'), findsNothing);
      expect(
        _text(tester, 'scan-review-verified-title'),
        '새 학생 3명 모두 계산값이 화면과 일치합니다',
      );
      expect(
        _text(tester, 'scan-review-verified-note'),
        scanReviewVerifiedSaveNote,
      );
      final button = _key('scan-review-verified-save');
      expect(
        find.descendant(of: button, matching: find.text('검증된 3명 모두 저장')),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        actions.calls.where((call) => call.startsWith('commit:')),
        hasLength(3),
      );
      // 보드가 따로 재검증하지 않는다(승인이 백엔드에서 다시 검증한다).
      expect(
        actions.calls.any((call) => call.startsWith('revalidate')),
        isFalse,
      );
      expect(
        actions.calls.any(
          (call) => call.contains('c-hina') || call.contains('c-toki'),
        ),
        isFalse,
      );
      expect(_text(tester, 'scan-review-verified-title'), '3명을 저장했습니다');
      // 남은 학생은 그대로 목록에 있다.
      expect(_key('scan-review-row-c-hina'), findsOneWidget);
      expect(_key('scan-review-row-c-toki'), findsOneWidget);
      expect(_key('scan-review-row-c-noa'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('commit이 실패하면 그 학생에서 멈추고 결과 줄에 남은 수를 적는다', (tester) async {
      final actions = FakeScanReviewActions()..failCommitIds.add('c-aru');
      await _pump(tester, actions: actions);
      await tester.tap(_key('scan-review-verified-save'));
      await tester.pumpAndSettle();
      expect(
        actions.calls.where((call) => call.startsWith('commit:')),
        hasLength(2),
      );
      expect(
        _text(tester, 'scan-review-verified-note'),
        startsWith('아루에서 멈췄습니다: '),
      );
      expect(
        _text(tester, 'scan-review-verified-note'),
        contains('저장 1명 · 실패 1명'),
      );
      expect(
        _text(tester, 'scan-review-verified-note'),
        endsWith('남은 2명은 그대로 둡니다'),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
