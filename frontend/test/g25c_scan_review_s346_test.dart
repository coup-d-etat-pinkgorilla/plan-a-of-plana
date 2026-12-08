// ㉕-c(CM 12-07 20:10 · 12-08 01:50): 학생 결과 검토 보드의 S6 · S4 · S3 화면 쪽 고침.
// - S6: 그대로(확정값과 같은 값) 행을 끝낼 길 — 상세 주 버튼 '그대로 두기'와 그대로 묶음 '그대로 n명 확인'(저장 없이 닫음 ·
//   keep actions가 있을 때만, 검토 대기에 저장된 적이 있는 행은 막음). keep actions가 없으면 지금 그대로.
// - S4: 이미 적용 · 폐기 · 그대로 둔 후보(다시 연 결과)는 읽기 전용 — 칩 글자, 주 버튼 · 고치기 · 폐기 꺼짐, 일괄 대상에서 빠짐.
// - S3: 형제 다시 읽기로 revision만 오른 후보(학생 id · values 같음 · 검토 요구 없음)는 이 보드의 검증 표시를 잃지 않는다.
// 바깥 일은 가짜 actions(`test/fixtures/scan_review_board_fixture.dart`)가 받는다. 실제 컨트롤러 쪽은
// `s6fa_approved_recent_test.dart`의 ㉕-c 묶음이 본다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart'
    show StudentCatalogEntry;
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

/// 그대로 두기를 지원하는 가짜 actions(부른 순서에 `keep:id`를 남긴다).
class _KeepActions extends FakeScanReviewActions
    implements ScanStudentReviewKeepActions {
  void Function(ScannerCandidate candidate)? onKept;
  bool failKeep = false;

  @override
  Future<void> keepUnchanged(ScannerCandidate candidate) async {
    calls.add('keep:${candidate.id}');
    if (failKeep) throw StateError('keep failed');
    onKept?.call(candidate);
  }
}

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    required this.actions,
    required this.candidates,
    this.resolvedLabels = const {},
    this.discardLockedIds = const {},
  });

  final FakeScanReviewActions actions;
  final List<ScannerCandidate> candidates;
  final Map<String, String> resolvedLabels;
  final Set<String> discardLockedIds;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<ScannerCandidate> candidates = List.of(widget.candidates);
  int revision = scanReviewFixtureRevision;
  final Map<String, ConfirmedStudentState> current = scanReviewFixtureCurrent();
  final Map<String, StudentCatalogEntry> catalog = scanReviewFixtureCatalog();

  @override
  void initState() {
    super.initState();
    final actions = widget.actions;
    actions.onCommitted = (approved, next) => setState(() {
      candidates.removeWhere((item) => item.id == approved.id);
      revision = next;
    });
    actions.onRevised = replace;
    actions.onDiscarded = remove;
    if (actions is _KeepActions) actions.onKept = remove;
  }

  void remove(ScannerCandidate candidate) {
    if (!mounted) return;
    setState(() => candidates.removeWhere((item) => item.id == candidate.id));
  }

  void replace(ScannerCandidate revised) {
    if (!mounted) return;
    setState(() {
      candidates = [
        for (final item in candidates) item.id == revised.id ? revised : item,
      ];
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 184),
      Expanded(
        child: ScanStudentReviewBoard(
          candidates: candidates,
          currentStudents: current,
          catalog: catalog,
          repositoryRevision: revision,
          actions: widget.actions,
          timeLabel: '방금',
          resolvedLabels: widget.resolvedLabels,
          discardLockedIds: widget.discardLockedIds,
        ),
      ),
    ],
  );
}

Future<GlobalKey<_HostState>> _pump(
  WidgetTester tester,
  FakeScanReviewActions actions, {
  List<ScannerCandidate>? candidates,
  Map<String, String> resolvedLabels = const {},
  Set<String> discardLockedIds = const {},
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey<_HostState>();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: _Host(
          key: key,
          actions: actions,
          candidates: candidates ?? scanReviewFixtureCandidates(),
          resolvedLabels: resolvedLabels,
          discardLockedIds: discardLockedIds,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

Finder _key(String value) => find.byKey(ValueKey(value));

String _text(WidgetTester tester, String key) =>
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

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

void main() {
  group('S6: 그대로 두기', () {
    testWidgets('한 명: 상세 주 버튼이 그대로 두기 — 저장 · 승인 · 폐기 없이 닫고 다음 행으로', (
      tester,
    ) async {
      final actions = _KeepActions();
      await _pump(tester, actions);
      await _tap(tester, 'scan-review-filter-unchanged');
      await _tap(tester, 'scan-review-row-c-mika');
      expect(_text(tester, 'scan-review-apply-title'), '미카 그대로 두기');
      expect(
        _text(tester, 'scan-review-apply-subtitle'),
        '확정값과 같습니다 · 저장하지 않고 이 결과를 닫습니다',
      );
      expect(_enabled(tester, 'scan-review-apply'), isTrue);
      await _tap(tester, 'scan-review-apply');
      expect(actions.calls, ['keep:c-mika']);
      expect(_key('scan-review-row-c-mika'), findsNothing);
      expect(find.text('아루 · 학생 정보'), findsOneWidget);
      expect(
        _text(tester, 'scan-review-status'),
        '미카 결과를 그대로 두었습니다. 확정된 현재값은 변경되지 않았습니다.',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('일괄: 그대로 n명 확인 — 목록 순서로 모두 닫고 결과 줄', (tester) async {
      final actions = _KeepActions();
      await _pump(tester, actions);
      await _tap(tester, 'scan-review-filter-unchanged');
      expect(_text(tester, 'scan-review-keep-all'), '그대로 2명 확인');
      expect(_text(tester, 'scan-review-keep-title'), '그대로 2명 · 확정값과 같습니다');
      expect(_enabled(tester, 'scan-review-keep-all'), isTrue);
      await _tap(tester, 'scan-review-keep-all');
      expect(actions.calls, ['keep:c-mika', 'keep:c-aru']);
      expect(_key('scan-review-row-c-mika'), findsNothing);
      expect(_key('scan-review-row-c-aru'), findsNothing);
      expect(_text(tester, 'scan-review-keep-title'), '2명을 그대로 두었습니다');
      expect(_enabled(tester, 'scan-review-keep-all'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('일괄 중 실패: 그 학생에서 멈추고 행 오류', (tester) async {
      final actions = _KeepActions()..failKeep = true;
      await _pump(tester, actions);
      await _tap(tester, 'scan-review-filter-unchanged');
      await _tap(tester, 'scan-review-keep-all');
      expect(actions.calls, ['keep:c-mika']);
      // 실패한 미카는 적용 실패로 확인 필요가 되고, 남은 아루가 일괄 대상으로 남는다.
      expect(_text(tester, 'scan-review-keep-note'), '미카에서 멈췄습니다 · 그대로 둠 0명');
      expect(_text(tester, 'scan-review-keep-all'), '그대로 1명 확인');
      expect(_key('scan-review-row-c-mika'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('검토 대기에 저장된 적이 있는 그대로 행은 그대로 둘 수 없다(폐기와 같은 잠금)', (
      tester,
    ) async {
      final actions = _KeepActions();
      await _pump(tester, actions, discardLockedIds: {'c-mika'});
      await _tap(tester, 'scan-review-filter-unchanged');
      expect(_text(tester, 'scan-review-keep-all'), '그대로 1명 확인');
      await _tap(tester, 'scan-review-row-c-mika');
      expect(_enabled(tester, 'scan-review-apply'), isFalse);
      await _tap(tester, 'scan-review-keep-all');
      expect(actions.calls, ['keep:c-aru']);
    });

    testWidgets('keep actions가 없으면 지금 그대로: 그대로 행 주 버튼은 꺼진 적용 · 일괄 행 없음', (
      tester,
    ) async {
      final actions = FakeScanReviewActions();
      await _pump(tester, actions);
      await _tap(tester, 'scan-review-filter-unchanged');
      expect(_key('scan-review-keep-all'), findsNothing);
      await _tap(tester, 'scan-review-row-c-mika');
      expect(
        _text(tester, 'scan-review-apply-title'),
        isNot(contains('그대로 두기')),
      );
      expect(_enabled(tester, 'scan-review-apply'), isFalse);
    });
  });

  group('S4: 이미 다룬 후보는 읽기 전용', () {
    testWidgets('칩 글자 · 주 버튼 · 고치기 · 폐기 꺼짐 · 일괄 대상에서 빠짐', (tester) async {
      final actions = FakeScanReviewActions();
      await _pump(
        tester,
        actions,
        resolvedLabels: {'c-rio': '적용함', 'c-toki': '폐기함'},
      );
      expect(_text(tester, 'scan-review-chip-c-rio'), '적용함');
      expect(_text(tester, 'scan-review-chip-c-toki'), '폐기함');
      expect(_text(tester, 'scan-review-bulk-title'), '4명 모두 계산값이 화면과 일치합니다');
      await _tap(tester, 'scan-review-row-c-rio');
      expect(_text(tester, 'scan-review-detail-chip'), '적용함');
      expect(_enabled(tester, 'scan-review-apply'), isFalse);
      expect(_enabled(tester, 'scan-review-discard'), isFalse);
      expect(_enabled(tester, 'scan-review-detail-hold'), isFalse);
      await _tap(tester, 'scan-review-bulk-apply');
      expect(actions.calls.where((call) => call.contains('c-rio')), isEmpty);
      expect(actions.calls.where((call) => call.contains('c-toki')), isEmpty);
      expect(
        actions.calls.where((call) => call.startsWith('commit:')).length,
        4,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('검토 요구 · 승인 안 된 읽기 전용 행은 한 번에 적용이 검토 대기로 보내지 않는다', (
      tester,
    ) async {
      final actions = _DeferActions();
      final base = scanReviewFixtureBase();
      await _pump(
        tester,
        actions,
        candidates: [
          scanReviewCandidate('c-rio', 'rio_battle', {...base, 'ex_skill': 5}),
          scanReviewCandidate(
            'c-hina',
            'hina',
            {...base, 'bond_rank': 31},
            reviewRequired: true,
            revision: 4,
          ),
        ],
        resolvedLabels: {'c-hina': '적용함'},
      );
      await _tap(tester, 'scan-review-bulk-apply');
      expect(actions.calls, ['approve:c-rio:1', 'commit:c-rio:40']);
    });
  });

  group('S3: 형제 다시 읽기로 revision만 오르면 검증 표시가 남는다', () {
    Future<(FakeScanReviewActions, GlobalKey<_HostState>)> revalidated(
      WidgetTester tester,
    ) async {
      final actions = FakeScanReviewActions();
      final key = await _pump(tester, actions);
      await _tap(tester, 'scan-review-row-c-shun');
      await _tap(tester, 'scan-review-fix-c-shun');
      await _tap(tester, 'scan-review-revalidate');
      expect(actions.calls, ['revalidate:c-shun:1']);
      expect(_enabled(tester, 'scan-review-apply'), isTrue);
      return (actions, key);
    }

    ScannerCandidate shown(GlobalKey<_HostState> key) =>
        key.currentState!.candidates.firstWhere((item) => item.id == 'c-shun');

    testWidgets('같은 학생 · 같은 값 · 검토 요구 없음 → 주 버튼 그대로 켜짐', (tester) async {
      final (actions, key) = await revalidated(tester);
      key.currentState!.replace(scanReviewRevised(shown(key)));
      await tester.pumpAndSettle();
      expect(shown(key).revision, 3);
      expect(_enabled(tester, 'scan-review-apply'), isTrue);
      await _tap(tester, 'scan-review-apply');
      expect(actions.calls, [
        'revalidate:c-shun:1',
        'approve:c-shun:3',
        'commit:c-shun:40',
      ]);
    });

    testWidgets('값이 바뀌었으면 다시 검증해야 한다', (tester) async {
      final (_, key) = await revalidated(tester);
      final values = Map<String, dynamic>.from(
        shown(key).payload['values'] as Map,
      )..['level'] = 84;
      key.currentState!.replace(scanReviewRevised(shown(key), values: values));
      await tester.pumpAndSettle();
      expect(_enabled(tester, 'scan-review-apply'), isFalse);
    });

    testWidgets('새 revision이 검토를 요구하면 다시 검증해야 한다', (tester) async {
      final (_, key) = await revalidated(tester);
      key.currentState!.replace(
        scanReviewRevised(shown(key), reviewRequired: true),
      );
      await tester.pumpAndSettle();
      expect(_enabled(tester, 'scan-review-apply'), isFalse);
    });
  });

  group('규칙(순수)', () {
    test('scanReviewSameAfterSiblingBump', () {
      final base = scanReviewCandidate('c', 'yuuka', scanReviewFixtureBase());
      expect(
        scanReviewSameAfterSiblingBump(base, scanReviewRevised(base)),
        isTrue,
      );
      expect(
        scanReviewSameAfterSiblingBump(
          base,
          scanReviewRevised(base, revision: 1),
        ),
        isFalse,
      );
      expect(
        scanReviewSameAfterSiblingBump(
          base,
          scanReviewRevised(base, reviewRequired: true),
        ),
        isFalse,
      );
      // 같은 값을 다른 키 순서로 받아도 같다.
      final reordered = Map<String, dynamic>.fromEntries(
        scanReviewFixtureBase().entries.toList().reversed,
      );
      expect(
        scanReviewSameAfterSiblingBump(
          base,
          scanReviewRevised(base, values: reordered),
        ),
        isTrue,
      );
    });
  });
}

/// 검토 대기 저장을 지원하는 가짜 actions(`defer:id`).
class _DeferActions extends FakeScanReviewActions
    implements ScanStudentReviewDeferActions {
  @override
  Future<int> defer(
    ScannerCandidate candidate, {
    required int expectedRepositoryRevision,
  }) async {
    calls.add('defer:${candidate.id}');
    return expectedRepositoryRevision + 1;
  }
}
