// X2U: 알파-1.1 X2-4(튜토리얼 08에서 학생 선택창으로 못 넘어감 — 사용자는 1분 미만 기다렸고 계획 첫 화면 가운데
// '계획 만들기'가 흐렸다, CF 2026-10-31 14:30) — 흐름이 늦게 열려도 7-1 카드에 늘 진행 줄이나 누를 수 있는 '다시 시도'가
// 있는지 고정한다(사용자 결정 2026-10-31: 기다리는 동안 진행 줄 · 10초에 '다시 시도').
// - 앱(Mock + 느린 서비스, 가짜 시간): 1~6단계는 완료 신호로 넘기고 08부터 학생 목록 읽기를 늦춘다. 5초(진행 줄만 →
//   열림) · 15초(진행 줄 → 10초에 이유 + '다시 시도' → 늦게 열림) · 응답 없음(10초에 '다시 시도' → 누르면 열림) ·
//   '다시 시도' 뒤 앞 요청이 늦게 답함(흐름 하나). 1초마다 "가운데 '계획 만들기'가 꺼졌는데 카드에 진행 줄(10초 전)도 '다시
//   시도'도 없는 순간"이 없는지 본다.
// - 진입점만(계획 화면 없음): 기다림 · 늦음 상태의 정리(늦은 · 모르는 알림, 다른 모드, 끝).
// 실제 시간에 기대지 않는다(testWidgets 가짜 시간, 지연은 `Future.delayed`).
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/widgets/empty_state_panel.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_tutorial_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _hold = Duration(milliseconds: 60);

/// 대본 7-1 학생(이름 → id는 임시 계정 카탈로그).
const _scriptIds = {
  'akane',
  'kanna_swimsuit',
  'maki',
  'mika',
  'himari_battle',
  'shiroko_swimsuit',
  'neru_school_uniform',
};

/// 08부터 학생 목록 읽기가 늦거나 답하지 않는 Mock. [armed] 동안만 걸린다(08 전까지는 그대로).
class _SlowService extends MockAppService {
  bool armed = false;

  /// [armed] 뒤 몇 번째(1부터) 학생 목록 읽기가 끝나지 않을지(응답 없음).
  Set<int> hangStudentCalls = const {};

  /// [armed] 뒤 몇 번째 학생 목록 읽기에 붙는 지연.
  Map<int, Duration> studentCallDelays = const {};

  /// [armed] 뒤 학생 목록 읽기 수.
  int studentCalls = 0;

  @override
  Future<List<StudentCatalogEntry>> listStudents() async {
    if (!armed) return super.listStudents();
    final call = ++studentCalls;
    if (hangStudentCalls.contains(call)) {
      return Completer<List<StudentCatalogEntry>>().future;
    }
    if (studentCallDelays[call] case final wait?) {
      await Future<void>.delayed(wait);
    }
    return super.listStudents();
  }
}

Future<TutorialSession> _pumpApp(
  WidgetTester tester,
  MockAppService service, [
  Size size = const Size(2560, 1392),
]) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  addTearDown(service.dispose);
  final session = TutorialSession(service: service, completeHold: _hold);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    BAPlannerApp(
      service: service,
      showTitle: false,
      tutorial: true,
      tutorialSession: session,
    ),
  );
  await tester.pumpAndSettle();
  return session;
}

/// [count] × 100ms를 10ms씩 넘긴다(탭 전환 중간 시점을 지나치지 않게).
Future<void> _frames(WidgetTester tester, [int count = 8]) async {
  for (var index = 0; index < count * 10; index++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// 흐름을 [until]이 참이 될 때까지 넘긴다(대사는 다음 줄, 단계는 완료 신호).
Future<void> _advanceUntil(
  WidgetTester tester,
  TutorialSession session,
  bool Function(TutorialFlowController flow) until,
) async {
  for (var round = 0; round < 400; round++) {
    final flow = session.flow!;
    if (until(flow)) return;
    if (flow.phase == TutorialPhase.dialogue) {
      flow.advanceLine();
    } else if (flow.phase == TutorialPhase.step) {
      flow.signal(flow.step!.completeSignal);
    }
    await tester.pump(_hold * 2);
  }
  fail('flow did not reach the expected point');
}

/// 08 요청을 받은 가짜 시각(요청이 바뀔 때마다 새로 잡는다).
class _RequestClock {
  _RequestClock(this.tester, this.session) {
    session.plan.addListener(_changed);
  }

  final WidgetTester tester;
  final TutorialSession session;
  int? _id;
  DateTime? at;

  void _changed() {
    final request = session.plan.request;
    if (request == null || request.id == _id) return;
    _id = request.id;
    at = tester.binding.clock.now();
  }

  Duration get elapsed => tester.binding.clock.now().difference(at!);
}

/// 시작 → 6단계까지 신호로 넘기고 [service]를 켠 뒤 08 대사를 끝내 7-1로.
Future<_RequestClock> _to71(
  WidgetTester tester,
  TutorialSession session,
  _SlowService service,
) async {
  final clock = _RequestClock(tester, session);
  final origin = (await service.listProfiles()).singleWhere(
    (profile) => profile.selected,
  );
  unawaited(session.start(origin));
  await _frames(tester, 4);
  await _advanceUntil(tester, session, (flow) => flow.step?.id == '6');
  service.armed = true;
  await _advanceUntil(tester, session, (flow) => flow.scene?.id == 'plana-08');
  // 08이 계획 탭으로 옮기는 모션.
  await _frames(tester, 4);
  await _advanceUntil(tester, session, (flow) => flow.step?.id == '7-1');
  await tester.pump();
  expect(session.plan.request?.mode, PlanTutorialMode.students);
  return clock;
}

PlanFlowWorkspace? _flowWorkspace(WidgetTester tester) {
  final found = find.byType(PlanFlowWorkspace);
  return found.evaluate().isEmpty
      ? null
      : tester.widget<PlanFlowWorkspace>(found);
}

Set<String>? _flowStudents(WidgetTester tester) =>
    _flowWorkspace(tester)?.flow.selectedStudentIds.toSet();

/// 활성 계획이 빈 계정의 가운데 '계획 만들기'가 켜져 있는가. 안내가 없으면 null.
bool? _emptyCreateEnabled(WidgetTester tester) {
  final rows = find.ancestor(
    of: find.byKey(const ValueKey('plan-empty-create')),
    matching: find.byType(EmptyStateActionRow),
  );
  if (rows.evaluate().isEmpty) return null;
  return tester
      .widget<EmptyStateActionRow>(rows.first)
      .actions
      .any(
        (action) =>
            action.key == const ValueKey('plan-empty-create') &&
            action.onPressed != null,
      );
}

/// 카드의 '다시 시도'가 보이고 강조 대상으로 등록돼 그 자리를 누를 수 있는가(덧그림이 눌림을 그 버튼에 넘긴다).
bool _retryReachable(WidgetTester tester, TutorialSession session) {
  final retry = find.byKey(TutorialOverlay.planRetryKey);
  if (retry.evaluate().isEmpty) return false;
  final geometry = session.hooks.registry.geometryOf(planTutorialRetryTarget);
  if (geometry == null) return false;
  final center = tester.getCenter(retry);
  return geometry.rect.contains(center) &&
      tester
          .hitTestOnBinding(center)
          .path
          .any((entry) => _isInside(tester, retry, entry.target));
}

bool _isInside(WidgetTester tester, Finder finder, Object target) {
  if (target is! RenderObject) return false;
  final root = tester.renderObject(finder);
  RenderObject? node = target;
  while (node != null) {
    if (identical(node, root)) return true;
    node = node.parent;
  }
  return false;
}

/// 흐름이 열리지 않은 7-1의 한 순간: 가운데 '계획 만들기'가 꺼졌거나 없으면 카드에 진행 줄(요청 뒤
/// [planTutorialSlowAfter] 전)이나 누를 수 있는 '다시 시도'가 있어야 한다. 10초가 지났으면 '다시 시도'가 있어야 한다.
void _expectNoDeadEnd(
  WidgetTester tester,
  TutorialSession session,
  _RequestClock clock,
) {
  if (_flowWorkspace(tester) != null) return;
  final create = _emptyCreateEnabled(tester);
  final opening = find
      .byKey(TutorialOverlay.planOpeningKey)
      .evaluate()
      .isNotEmpty;
  final retry = _retryReachable(tester, session);
  final elapsed = clock.elapsed;
  final where = '요청 뒤 ${elapsed.inMilliseconds}ms, 계획 만들기 $create';
  if (elapsed >= planTutorialSlowAfter) {
    expect(retry, isTrue, reason: '10초가 지나면 누를 수 있는 다시 시도 — $where');
    expect(opening, isFalse, reason: where);
  } else if (create != true) {
    expect(opening || retry, isTrue, reason: '진행 줄도 다시 시도도 없음 — $where');
  }
}

/// 가짜 시간을 [step]씩 넘기며 [done]을 기다리고, 그 사이 모든 순간을 [_expectNoDeadEnd]로 본다.
Future<bool> _watchUntil(
  WidgetTester tester,
  TutorialSession session,
  _RequestClock clock,
  bool Function() done, {
  Duration limit = const Duration(seconds: 90),
  Duration step = const Duration(milliseconds: 500),
}) async {
  final until = clock.elapsed + limit;
  while (clock.elapsed < until) {
    _expectNoDeadEnd(tester, session, clock);
    if (done()) return true;
    await tester.pump(step);
    await tester.pump();
  }
  return done();
}

/// 7-1 흐름이 7명으로 열린 뒤(들어오는 모션을 기다림): 카드 줄이 없고 '다음 · 목표 정하기'가 강조된다 → 눌러 완료.
Future<void> _confirm71(WidgetTester tester, TutorialSession session) async {
  await _frames(tester, 10);
  expect(_flowStudents(tester), _scriptIds);
  expect(session.flow!.step?.id, '7-1');
  expect(session.plan.opening, isFalse);
  expect(session.plan.openSlow, isFalse);
  expect(find.byKey(TutorialOverlay.planOpeningKey), findsNothing);
  expect(find.byKey(TutorialOverlay.planSlowKey), findsNothing);
  expect(find.byKey(TutorialOverlay.planRetryKey), findsNothing);
  expect(session.flow!.highlightKey, TutorialTargets.planNextToGoals);
  expect(
    session.hooks.registry.contains(TutorialTargets.planNextToGoals),
    isTrue,
  );
  await tester.tap(find.byKey(const ValueKey('plan-flow-next')));
  for (
    var round = 0;
    round < 200 && session.flow!.phase == TutorialPhase.step;
    round++
  ) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(session.flow!.phase, TutorialPhase.stepComplete);
  expect(find.text('학생을 골랐습니다'), findsOneWidget);
}

/// 앱을 내리고 남은 지연(느린 Mock의 `Future.delayed`)을 흘려보낸다.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 1));
}

/// 늦음 카드를 볼 창 크기.
final _cardSizes = ValueVariant<Size>({
  const Size(1280, 720),
  const Size(1920, 1080),
  const Size(2560, 1440),
});

void main() {
  group('X2U: 7-1 card while the 08 flow opens slowly (app, Mock)', () {
    testWidgets('flow opens after 5s: progress line only, then 7-1 goes on', (
      tester,
    ) async {
      final service = _SlowService()
        ..studentCallDelays = {1: const Duration(seconds: 5)};
      final session = await _pumpApp(tester, service);
      final clock = await _to71(tester, session, service);
      expect(clock.elapsed, lessThan(planTutorialSlowAfter));
      expect(find.byKey(TutorialOverlay.planOpeningKey), findsOneWidget);
      expect(find.text(planTutorialOpeningText), findsOneWidget);
      expect(find.byKey(TutorialOverlay.planRetryKey), findsNothing);
      expect(
        await _watchUntil(
          tester,
          session,
          clock,
          () => _flowWorkspace(tester) != null,
        ),
        isTrue,
      );
      expect(clock.elapsed, lessThan(planTutorialSlowAfter));
      expect(session.plan.openSlow, isFalse, reason: '10초 전에 열렸다');
      await _confirm71(tester, session);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets(
      'flow opens after 15s: progress → at 10s reason + 다시 시도 (highlighted) → late open → 7-1',
      (tester) async {
        final size = _cardSizes.currentValue!;
        final service = _SlowService()
          ..studentCallDelays = {1: const Duration(seconds: 15)};
        final session = await _pumpApp(tester, service, size);
        final clock = await _to71(tester, session, service);
        expect(find.byKey(TutorialOverlay.planOpeningKey), findsOneWidget);
        expect(
          await _watchUntil(
            tester,
            session,
            clock,
            () => session.plan.openSlow,
          ),
          isTrue,
        );
        expect(clock.elapsed, greaterThanOrEqualTo(planTutorialSlowAfter));
        expect(
          clock.elapsed,
          lessThan(planTutorialSlowAfter + const Duration(seconds: 1)),
        );
        await _frames(tester, 1);
        expect(find.byKey(TutorialOverlay.planOpeningKey), findsNothing);
        expect(find.byKey(TutorialOverlay.planSlowKey), findsOneWidget);
        expect(find.text(planTutorialOpenSlowText), findsOneWidget);
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.text(planTutorialOpenSlowText),
              )
              .didExceedMaxLines,
          isFalse,
          reason: '$size 이유 줄이 잘리지 않는다',
        );
        expect(find.text(planTutorialRetryLabel), findsOneWidget);
        expect(_retryReachable(tester, session), isTrue);
        // 강조 테두리가 '다시 시도'를 감싼다(7-1의 '다음 · 목표 정하기'는 화면에 없다).
        final ring = tester.widget<TutorialHighlightRing>(
          find.byType(TutorialHighlightRing),
        );
        expect(
          ring.target.contains(
            tester.getCenter(find.byKey(TutorialOverlay.planRetryKey)),
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull, reason: '$size 넘침');
        // 누르지 않고 기다리면 늦게라도 그대로 열린다.
        expect(
          await _watchUntil(
            tester,
            session,
            clock,
            () => _flowWorkspace(tester) != null,
          ),
          isTrue,
        );
        expect(
          service.studentCalls,
          2,
          reason: '08 이름 → id + 흐름 상태(다시 보내지 않음)',
        );
        await _confirm71(tester, session);
        expect(tester.takeException(), isNull, reason: '$size');
        await _close(tester);
      },
      variant: _cardSizes,
    );

    testWidgets('no answer: at 10s 다시 시도 → tap → the flow opens', (
      tester,
    ) async {
      final service = _SlowService()..hangStudentCalls = {1};
      final session = await _pumpApp(tester, service);
      final clock = await _to71(tester, session, service);
      expect(
        await _watchUntil(
          tester,
          session,
          clock,
          () => _retryReachable(tester, session),
        ),
        isTrue,
      );
      expect(
        clock.elapsed,
        lessThan(planTutorialSlowAfter + const Duration(seconds: 1)),
      );
      final first = session.plan.request!.id;
      await tester.tap(find.byKey(TutorialOverlay.planRetryKey));
      await tester.pump();
      // 새 요청(같은 학생 모드) — 앞 요청의 늦음 · 다시 시도는 거둔다(Mock은 곧바로 답해 흐름이 바로 열릴 수 있다).
      expect(session.plan.request!.id, greaterThan(first));
      expect(session.plan.request!.mode, PlanTutorialMode.students);
      expect(session.plan.openSlow, isFalse);
      expect(
        await _watchUntil(
          tester,
          session,
          clock,
          () => _flowWorkspace(tester) != null,
        ),
        isTrue,
      );
      await _confirm71(tester, session);
      // 첫 시도의 자동 재시도 타이머(30초)는 다시 시도로 멈췄다 — 더 읽지 않는다.
      final calls = service.studentCalls;
      await tester.pump(const Duration(minutes: 2));
      expect(service.studentCalls, calls);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets(
      'retry while the first answer is still on its way: one flow, the late answer is dropped',
      (tester) async {
        final service = _SlowService()
          ..studentCallDelays = {
            1: const Duration(seconds: 12),
            2: const Duration(seconds: 5),
          };
        final session = await _pumpApp(tester, service);
        final clock = await _to71(tester, session, service);
        expect(
          await _watchUntil(
            tester,
            session,
            clock,
            () => _retryReachable(tester, session),
          ),
          isTrue,
        );
        await tester.tap(find.byKey(TutorialOverlay.planRetryKey));
        await tester.pump();
        // 첫 응답(12초)이 와도 흐름을 열지 않는다 — 다시 시도의 응답(5초 뒤)이 연다.
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(_flowWorkspace(tester), isNull);
        expect(find.byKey(TutorialOverlay.planOpeningKey), findsOneWidget);
        expect(
          await _watchUntil(
            tester,
            session,
            clock,
            () => _flowWorkspace(tester) != null,
          ),
          isTrue,
        );
        expect(find.byType(PlanFlowWorkspace), findsOneWidget);
        await _confirm71(tester, session);
        expect(tester.takeException(), isNull);
        await _close(tester);
      },
    );
  });

  group('X2U entry: waiting · slow state (no plan page)', () {
    test(
      'students request waits; slow only for the current waiting request',
      () {
        final entry = PlanTutorialEntry();
        addTearDown(entry.dispose);
        var notified = 0;
        entry.addListener(() => notified++);
        entry.open(PlanTutorialMode.students);
        final id = entry.request!.id;
        expect(entry.opening, isTrue);
        expect(entry.openSlow, isFalse);
        entry.reportOpenSlow(id + 1);
        expect(entry.openSlow, isFalse, reason: '모르는 요청');
        entry.reportOpenSlow(id);
        expect(entry.openSlow, isTrue);
        final before = notified;
        entry.reportOpenSlow(id);
        expect(notified, before, reason: '두 번 알리지 않는다');
        entry.reportOpened(id + 1);
        expect(entry.openSlow, isTrue, reason: '모르는 요청의 열림');
        entry.reportOpened(id);
        expect(entry.opening, isFalse);
        expect(entry.openSlow, isFalse);
        entry.reportOpenSlow(id);
        expect(entry.openSlow, isFalse, reason: '열린 뒤 늦은 알림');
      },
    );

    test(
      '다시 시도 on slow sends a new request; other modes and clear stop waiting',
      () {
        final entry = PlanTutorialEntry();
        addTearDown(entry.dispose);
        entry.open(PlanTutorialMode.students);
        final first = entry.request!.id;
        entry.retryOpen();
        expect(entry.request!.id, first, reason: '늦기 전에는 다시 보내지 않는다');
        entry.reportOpenSlow(first);
        entry.retryOpen();
        expect(entry.request!.id, greaterThan(first));
        expect(entry.request!.mode, PlanTutorialMode.students);
        expect(entry.opening, isTrue);
        expect(entry.openSlow, isFalse);
        entry.reportOpenSlow(first);
        expect(entry.openSlow, isFalse, reason: '앞 요청의 늦은 알림');
        entry.reportOpenFailed(entry.request!.id);
        expect(entry.openFailed, isTrue);
        expect(entry.opening, isFalse);
        entry.retryOpen();
        expect(entry.opening, isTrue);
        entry.open(PlanTutorialMode.goals);
        expect(entry.opening, isFalse);
        expect(entry.openSlow, isFalse);
        entry.open(PlanTutorialMode.students);
        entry.clear();
        expect(entry.opening, isFalse);
        expect(entry.request, isNull);
      },
    );
  });
}
