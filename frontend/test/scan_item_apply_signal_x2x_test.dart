// X2X: 튜토리얼 6단계 '승인한 칸 인벤토리에 적용' 완료 신호(`TutorialSignals.itemReviewApplied`)가 아이템 결과 검토 보드가
// 적용 도중 내려가도(마지막 후보가 커밋되면 스캔 탭이 고르기 화면으로 바뀐다 — X2W 발견 2) 정확히 한 번 나가는지 본다.
// 보드가 남는 성공 · 실패 · 일부 실패 · 적용할 칸 0 · 도중에 내려가 남은 종류가 있음 · scope 없음(튜토리얼 아님)도 함께 본다.
// 바깥 일은 가짜 actions(`test/fixtures/scan_item_review_board_fixture.dart`)가 받고, commit 응답은 Completer로 붙잡는다
// (실제 시간 0).
import 'dart:async';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart'
    show TutorialSignals;
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_hooks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

/// commit 응답을 후보 id별로 붙잡거나, review를 실패시킨다.
class _GatedActions extends FakeScanItemReviewActions {
  final Map<String, Completer<void>> commitGates = {};
  final Set<String> failReviewIds = {};

  @override
  Future<ScannerCandidate> approveSubset(
    ScannerCandidate candidate,
    Map<String, dynamic> candidatePayload,
  ) {
    if (failReviewIds.contains(candidate.id)) {
      calls.add('review:${candidate.id}:${candidate.revision}');
      return Future.error(StateError('candidate revision conflict'));
    }
    return super.approveSubset(candidate, candidatePayload);
  }

  @override
  Future<int> commit(
    ScannerCandidate approved, {
    required int expectedRepositoryRevision,
  }) async {
    final gate = commitGates[approved.id];
    if (gate != null) await gate.future;
    return super.commit(
      approved,
      expectedRepositoryRevision: expectedRepositoryRevision,
    );
  }
}

/// 기술 노트 후보 하나만 남은 큐(이 후보가 커밋되면 보드에 남는 후보가 없다).
List<ScanItemReviewKind> _lastCandidateKinds() => [
  scanItemFixtureKind(
    InventoryScanProfile.techNotes,
    scanItemFixtureTechSession,
    [scanItemFixtureTechCandidate()],
  ),
];

class _Pumped {
  _Pumped(this.actions, this.signals, this.boardShown);

  final _GatedActions actions;
  final List<String> signals;

  /// false로 바꾸면 스캔 탭처럼 보드를 내린다(고르기 화면).
  final ValueNotifier<bool> boardShown;
}

Future<_Pumped> _pump(
  WidgetTester tester, {
  _GatedActions? actions,
  List<ScanItemReviewKind>? kinds,
  bool tutorial = true,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fake = actions ?? _GatedActions();
  final signals = <String>[];
  final boardShown = ValueNotifier(true);
  addTearDown(boardShown.dispose);
  final hooks = TutorialHooks();
  addTearDown(hooks.dispose);
  hooks.signals.listener = signals.add;
  Widget body = ValueListenableBuilder<bool>(
    valueListenable: boardShown,
    builder: (context, shown, _) => shown
        ? ScanItemReviewBoardHarness(actions: fake, kinds: kinds)
        : const SizedBox.shrink(key: ValueKey('x2x-choose-screen')),
  );
  if (tutorial) body = TutorialHooksScope(hooks: hooks, child: body);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(body: body),
    ),
  );
  await tester.pumpAndSettle();
  return _Pumped(fake, signals, boardShown);
}

Finder _key(String value) => find.byKey(ValueKey(value));

bool _applyEnabled(WidgetTester tester) =>
    tester.widget<KitPressable>(_key('scan-item-apply')).onPressed != null;

const _applied = TutorialSignals.itemReviewApplied;

void main() {
  group('X2X 6단계 완료 신호', () {
    testWidgets('마지막 후보 커밋 뒤 보드가 내려가도 신호는 한 번 나간다', (tester) async {
      final actions = _GatedActions()
        ..commitGates['cand-tech'] = Completer<void>();
      final pumped = await _pump(
        tester,
        actions: actions,
        kinds: _lastCandidateKinds(),
      );
      await tester.tap(_key('scan-item-apply'));
      await tester.pump();
      // review는 끝났고 commit 응답을 기다린다.
      expect(actions.calls, ['review:cand-tech:1']);
      // 백엔드가 커밋을 처리해 후보가 사라지면 스캔 탭은 commit 응답보다 먼저 고르기 화면으로 바뀔 수 있다.
      pumped.boardShown.value = false;
      await tester.pump();
      expect(find.byType(ScanItemReviewBoard), findsNothing);
      expect(pumped.signals, isEmpty);
      actions.commitGates['cand-tech']!.complete();
      await tester.pumpAndSettle();
      expect(actions.calls, ['review:cand-tech:1', 'commit:cand-tech:2:70']);
      expect(pumped.signals, [_applied]);
      expect(_key('x2x-choose-screen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('보드가 남는 적용 성공: 신호 한 번, 다시 눌러도 중복 0', (tester) async {
      final pumped = await _pump(tester);
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      expect(pumped.actions.calls, [
        'review:cand-tech:1',
        'commit:cand-tech:2:70',
        'review:cand-bd:1',
        'commit:cand-bd:2:71',
      ]);
      expect(pumped.signals, [_applied]);
      // 적용할 칸이 남지 않았다(0칸): 버튼이 꺼지고 눌러도 신호는 늘지 않는다.
      expect(_applyEnabled(tester), isFalse);
      await tester.tap(_key('scan-item-apply'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(pumped.signals, [_applied]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('commit 실패: 신호 0', (tester) async {
      final actions = _GatedActions()..failCommitIds.add('cand-tech');
      final pumped = await _pump(
        tester,
        actions: actions,
        kinds: _lastCandidateKinds(),
      );
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['review:cand-tech:1', 'commit:cand-tech:2:70']);
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('review 실패(적용 0칸): 신호 0', (tester) async {
      final actions = _GatedActions()..failReviewIds.add('cand-tech');
      final pumped = await _pump(tester, actions: actions);
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['review:cand-tech:1']);
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('일부 실패(앞 종류만 적용): 신호 0', (tester) async {
      final actions = _GatedActions()..failCommitIds.add('cand-bd');
      final pumped = await _pump(tester, actions: actions);
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      expect(actions.calls, hasLength(4));
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('일부 실패 중 보드가 내려감: 신호 0', (tester) async {
      final actions = _GatedActions()
        ..failCommitIds.add('cand-bd')
        ..commitGates['cand-bd'] = Completer<void>();
      final pumped = await _pump(tester, actions: actions);
      await tester.tap(_key('scan-item-apply'));
      await tester.pump();
      // 기술 노트는 적용했고 BD commit 응답을 기다린다.
      expect(actions.calls, hasLength(3));
      pumped.boardShown.value = false;
      await tester.pump();
      actions.commitGates['cand-bd']!.complete();
      await tester.pumpAndSettle();
      expect(actions.calls, hasLength(4));
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('도중에 보드가 내려가 남은 종류가 있음: 신호 0, 다음 종류 시작 0', (tester) async {
      final actions = _GatedActions()
        ..commitGates['cand-tech'] = Completer<void>();
      final pumped = await _pump(tester, actions: actions);
      await tester.tap(_key('scan-item-apply'));
      await tester.pump();
      pumped.boardShown.value = false;
      await tester.pump();
      actions.commitGates['cand-tech']!.complete();
      await tester.pumpAndSettle();
      expect(actions.calls, ['review:cand-tech:1', 'commit:cand-tech:2:70']);
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('scope 없음(튜토리얼 아님): 보드가 내려가도 예외 0 · 적용 그대로', (tester) async {
      final actions = _GatedActions()
        ..commitGates['cand-tech'] = Completer<void>();
      final pumped = await _pump(
        tester,
        actions: actions,
        kinds: _lastCandidateKinds(),
        tutorial: false,
      );
      await tester.tap(_key('scan-item-apply'));
      await tester.pump();
      pumped.boardShown.value = false;
      await tester.pump();
      actions.commitGates['cand-tech']!.complete();
      await tester.pumpAndSettle();
      expect(actions.calls, ['review:cand-tech:1', 'commit:cand-tech:2:70']);
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('scope 없음 · 보드가 남는 성공: 적용 결과 문구 그대로', (tester) async {
      final pumped = await _pump(tester, tutorial: false);
      await tester.tap(_key('scan-item-apply'));
      await tester.pumpAndSettle();
      expect(pumped.actions.calls, hasLength(4));
      expect(
        tester.widget<Text>(_key('scan-item-apply-note')).data,
        '2종류 · 50칸을 적용했습니다',
      );
      expect(pumped.signals, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
