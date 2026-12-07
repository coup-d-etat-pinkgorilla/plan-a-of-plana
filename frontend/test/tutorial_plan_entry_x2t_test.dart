// X2T: 새 PC(첫 요청이 느린 실제 백엔드)에서 튜토리얼 계획 탭 08 → 7-1이 멈춘 일(X2 PC방 1차 실기 CF BLOCKER,
// CM 2026-10-29 17:20) — 재현과 고침 확인.
// - 앱(Mock + 느린 · 실패하는 서비스, 가짜 시간): 1~6단계는 완료 신호로 넘기고(화면 동작은 `tutorial_host_f3c3_test`
//   "Mock walkthrough"가 본다) 08부터 서비스를 느리게 · 한 번 실패하게 한다. 흐름이 대본 7명을 고른 채 열리는지(H2 —
//   학생 목록 · 흐름 상태 읽기 실패 · 시간 초과 · 응답 없음), 흐름을 여는 동안 다른 이동 의도가 와도 계획 홈이 막히지
//   않는지(H1), 자동 재시도도 실패하면 카드 안내 · '다시 시도'(강조 대상)로 이어지는지.
// - 계획 화면만(튜토리얼 없음): 통계 → '학생 고르기' · 계산기 넘기기 · 페이즈 편집 경로와 실패 SnackBar가 그대로인지, 대기
//   해제 규칙(흐름을 열지 않는 의도는 그 자리에서 대기를 푼다 · 늦은 응답은 버린다).
// - 진입점만(세션 + [PlanTutorialNavigation], 계획 화면 없음): 재시도 횟수 · 늦은 응답 · 늦은 알림 · 튜토리얼 끝에서 정리.
// 실제 시간에 기대지 않는다(testWidgets 가짜 시간, 지연은 `Future.delayed`).
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/navigation/app_navigation_intent.dart';
import 'package:ba_planner_v7/ui/pages/inventory_page.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/widgets/empty_state_panel.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_tutorial_watch.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_detail.dart';
import 'package:ba_planner_v7/ui/widgets/plan_section_layout.dart';
import 'package:ba_planner_v7/ui/widgets/plan_tutorial_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _hold = Duration(milliseconds: 60);

/// 서비스 시간 제한(실제 `PlanningProtocolClient.defaultTimeout`)을 흉내 낸 실패까지의 시간.
const _timeout = Duration(seconds: 10);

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

/// 새 PC 첫 요청처럼 느리거나 한 번 실패하는 Mock. [armed] 동안만 걸린다(08 전까지는 그대로).
class _SlowService extends MockAppService {
  bool armed = false;

  /// 계정 목록 · 계정 상태 · 활성 계획 · 학생 목록 읽기마다 붙는 지연.
  Duration delay = Duration.zero;

  /// [armed] 뒤 몇 번째(1부터) 학생 목록 읽기를 시간 초과로 실패시킬지.
  Set<int> failStudentCalls = const {};

  /// [armed] 뒤 몇 번째 학생 목록 읽기가 끝나지 않을지(응답 없음).
  Set<int> hangStudentCalls = const {};

  /// [armed] 뒤 몇 번째 학생 목록 읽기에 따로 붙는 지연([delay] 대신).
  Map<int, Duration> studentCallDelays = const {};

  /// [armed] 뒤 학생 목록 읽기 수.
  int studentCalls = 0;

  Future<T> _slow<T>(Future<T> Function() call) async {
    if (!armed) return call();
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return call();
  }

  @override
  Future<List<StudentCatalogEntry>> listStudents() async {
    if (!armed) return super.listStudents();
    final call = ++studentCalls;
    if (hangStudentCalls.contains(call)) {
      return Completer<List<StudentCatalogEntry>>().future;
    }
    if (failStudentCalls.contains(call)) {
      await Future<void>.delayed(_timeout);
      throw TimeoutException('planning.student.catalog', _timeout);
    }
    if (studentCallDelays[call] case final wait?) {
      await Future<void>.delayed(wait);
      return super.listStudents();
    }
    return _slow(super.listStudents);
  }

  @override
  Future<List<RepositoryProfile>> listProfiles() => _slow(super.listProfiles);

  @override
  Future<RepositoryState> loadRepositoryState(String profileId) =>
      _slow(() => super.loadRepositoryState(profileId));

  @override
  Future<RepositoryPlanState> loadRepositoryPlan(String profileId) =>
      _slow(() => super.loadRepositoryPlan(profileId));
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

/// [count] × 100ms를 10ms씩 넘긴다(탭 전환 중간 시점을 지나치지 않게 — F3c-3 한 바퀴 시험과 같음).
Future<void> _frames(WidgetTester tester, [int count = 8]) async {
  for (var index = 0; index < count * 10; index++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// 흐름을 [until]이 참이 될 때까지 넘긴다(대사는 다음 줄, 단계는 완료 신호 — 화면 없이, F3c-6 시험과 같음).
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

/// 시작 → 6단계까지 신호로 넘기고 [service]를 켠 뒤 6단계를 끝내 08에 들어간다(08이 계획 탭 · 학생 모드를 요청).
Future<void> _toPlan08(
  WidgetTester tester,
  TutorialSession session,
  _SlowService service,
) async {
  final origin = (await service.listProfiles()).singleWhere(
    (profile) => profile.selected,
  );
  unawaited(session.start(origin));
  await _frames(tester, 4);
  await _advanceUntil(tester, session, (flow) => flow.step?.id == '6');
  service.armed = true;
  await _advanceUntil(tester, session, (flow) => flow.scene?.id == 'plana-08');
  await _frames(tester, 4);
}

/// 08 대사를 끝내 7-1로.
Future<void> _to71(WidgetTester tester, TutorialSession session) async {
  await _advanceUntil(tester, session, (flow) => flow.step?.id == '7-1');
  await _frames(tester, 2);
}

/// 가짜 시간을 [seconds]초 1초씩 넘기며 [done]을 기다린다.
Future<bool> _waitFor(
  WidgetTester tester,
  bool Function() done, {
  int seconds = 90,
}) async {
  for (var second = 0; second < seconds; second++) {
    if (done()) return true;
    await tester.pump(const Duration(seconds: 1));
    await _frames(tester, 1);
  }
  return done();
}

PlanFlowWorkspace? _flowWorkspace(WidgetTester tester) {
  final found = find.byType(PlanFlowWorkspace);
  return found.evaluate().isEmpty
      ? null
      : tester.widget<PlanFlowWorkspace>(found);
}

Set<String>? _flowStudents(WidgetTester tester) =>
    _flowWorkspace(tester)?.flow.selectedStudentIds.toSet();

/// 활성 계획이 빈 계정의 가운데 '계획 만들기'(F3d Empty-Plan)가 켜져 있는가. 안내가 없으면 null.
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

/// 계획 홈 S1 '계획 만들기'가 켜져 있는가(홈이 없으면 null).
bool? _homeCreateEnabled(WidgetTester tester) {
  final menus = find.byKey(const ValueKey('plan-home-menu'));
  if (menus.evaluate().isEmpty) return null;
  return tester
          .widget<PlanDetailRailMenu>(menus.first)
          .actions
          .singleWhere((action) => action.key == 'plan-scenario-create-launch')
          .onPressed !=
      null;
}

/// 7-1 흐름이 7명으로 열린 뒤 '다음 · 목표 정하기' → 완료.
Future<void> _confirm71(WidgetTester tester, TutorialSession session) async {
  expect(_flowStudents(tester), _scriptIds);
  expect(session.flow!.step?.id, '7-1');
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

/// 튜토리얼 없이 계획 화면만(계정 · 활성 계획은 Mock 기본).
Widget _planPage(
  MockAppService service, {
  PlanNavigationIntent? navigation,
  PlanningStudentSeed? seed,
}) => MaterialApp(
  theme: BAPlannerTheme.dark(),
  home: Scaffold(
    body: PlanningPage(
      service: service,
      loadRepositoryPlan: true,
      navigation: navigation,
      initialSeed: seed,
    ),
  ),
);

Future<void> _pumpPlanPage(
  WidgetTester tester,
  MockAppService service, {
  PlanNavigationIntent? navigation,
  PlanningStudentSeed? seed,
}) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _planPage(service, navigation: navigation, seed: seed),
  );
}

/// 새 카드 상태(안내 · '다시 시도')를 볼 창 크기.
final _cardSizes = ValueVariant<Size>({
  const Size(1280, 720),
  const Size(1920, 1080),
  const Size(2560, 1440),
});

/// 진입점만: 세션(시작하지 않음) 아래 [PlanTutorialNavigation]. 넘긴 의도와 감싸개 아래 context를 준다.
Future<(TutorialSession, List<PlanNavigationIntent>, BuildContext Function())>
_pumpEntry(WidgetTester tester, MockAppService service) async {
  addTearDown(service.dispose);
  final session = TutorialSession(service: service);
  addTearDown(session.dispose);
  final intents = <PlanNavigationIntent>[];
  BuildContext? leaf;
  await tester.pumpWidget(
    TutorialHostScope(
      session: session,
      child: PlanTutorialNavigation(
        service: service,
        navigation: null,
        builder: (context, navigation) {
          if (navigation != null &&
              !intents.any((intent) => intent.id == navigation.id)) {
            intents.add(navigation);
          }
          // 계획 화면처럼 감싸개 아래 context(감싸개 자신의 context에서는 위로만 찾는다).
          return Builder(
            builder: (inner) {
              leaf = inner;
              return const SizedBox();
            },
          );
        },
      ),
    ),
  );
  return (session, intents, () => leaf!);
}

/// 대본 이름 → 지금 카탈로그 id(진입점이 넘길 학생).
Future<List<String>> _scriptIdsOf(MockAppService service) async {
  final armed = service is _SlowService && service.armed;
  if (armed) service.armed = false;
  final catalog = await service.listStudents();
  if (armed) service.armed = true;
  return planTutorialStudentIds(
    PlanFlowTutorialScript.parse().students,
    catalog,
  );
}

void main() {
  group('X2T repro: tutorial 08 → 7-1 on a slow first backend (app, Mock)', () {
    testWidgets('slow reads (3s each): the flow still opens with the 7', (
      tester,
    ) async {
      final service = _SlowService()..delay = const Duration(seconds: 3);
      final session = await _pumpApp(tester, service);
      await _toPlan08(tester, session, service);
      await _to71(tester, session);
      expect(
        await _waitFor(tester, () => _flowWorkspace(tester) != null),
        isTrue,
        reason: '느린 읽기',
      );
      await _confirm71(tester, session);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });

    testWidgets('H2: the 08 catalog read times out once → the flow opens', (
      tester,
    ) async {
      final service = _SlowService()..failStudentCalls = {1};
      final session = await _pumpApp(tester, service);
      await _toPlan08(tester, session, service);
      await _to71(tester, session);
      expect(
        await _waitFor(tester, () => _flowWorkspace(tester) != null),
        isTrue,
        reason:
            'H2 학생 목록(08 이름 → id) 시간 초과 1회 — 학생 목록 읽기 ${service.studentCalls}번',
      );
      await _confirm71(tester, session);
      await _close(tester);
    });

    testWidgets('H2: the flow context read times out once → the flow opens', (
      tester,
    ) async {
      final service = _SlowService()..failStudentCalls = {2};
      final session = await _pumpApp(tester, service);
      await _toPlan08(tester, session, service);
      await _to71(tester, session);
      expect(
        await _waitFor(tester, () => _flowWorkspace(tester) != null),
        isTrue,
        reason:
            'H2 흐름 상태(_flowContext) 시간 초과 1회 — 학생 목록 읽기 ${service.studentCalls}번',
      );
      await _confirm71(tester, session);
      await _close(tester);
    });

    testWidgets('H2: the 08 catalog read never answers → the flow opens', (
      tester,
    ) async {
      final service = _SlowService()..hangStudentCalls = {1};
      final session = await _pumpApp(tester, service);
      await _toPlan08(tester, session, service);
      await _to71(tester, session);
      expect(
        await _waitFor(tester, () => _flowWorkspace(tester) != null),
        isTrue,
        reason: 'H2 학생 목록 응답 없음 — 학생 목록 읽기 ${service.studentCalls}번',
      );
      await _confirm71(tester, session);
      await _close(tester);
    });

    testWidgets(
      'H1: another plan intent while the flow is opening → plan home not stuck, flow opens',
      (tester) async {
        final service = _SlowService()..delay = const Duration(seconds: 3);
        final session = await _pumpApp(tester, service);
        await _toPlan08(tester, session, service);
        // 08 이름 → id(3초) 뒤 흐름 상태를 읽는 중(학생 목록 2번째, 3초)에 인벤토리 '계획에서 보기'(재화 없음 = 홈 의도).
        await tester.pump(const Duration(seconds: 4));
        expect(service.studentCalls, 2, reason: '흐름 상태 읽는 중');
        tester
            .widget<InventoryPage>(
              find.byType(InventoryPage, skipOffstage: false),
            )
            .onNavigate!(
          PlanNavigationIntent.home(origin: AppSection.inventory),
        );
        await _frames(tester, 2);
        await tester.pump(const Duration(seconds: 6));
        await _frames(tester, 2);
        expect(
          _emptyCreateEnabled(tester),
          isTrue,
          reason: 'H1: 흐름을 열지 않는 의도 뒤 빈 계획 가운데 계획 만들기가 켜져 있어야 한다(대기 해제)',
        );
        await _to71(tester, session);
        expect(
          await _waitFor(tester, () => _flowWorkspace(tester) != null),
          isTrue,
          reason: 'H1 뒤 7-1 흐름',
        );
        await _confirm71(tester, session);
        await _close(tester);
      },
    );

    testWidgets(
      'retry also fails → card notice + highlighted 다시 시도 → tap → the 7-1 flow',
      (tester) async {
        final size = _cardSizes.currentValue!;
        final service = _SlowService()..failStudentCalls = {1, 2};
        final session = await _pumpApp(tester, service, size);
        await _toPlan08(tester, session, service);
        await _to71(tester, session);
        expect(await _waitFor(tester, () => session.plan.openFailed), isTrue);
        await _frames(tester, 2);
        expect(_flowWorkspace(tester), isNull);
        expect(service.studentCalls, 2, reason: '처음 + 자동 재시도 1회');
        expect(find.byKey(TutorialOverlay.planFailedKey), findsOneWidget);
        expect(find.text(planTutorialOpenFailedText), findsOneWidget);
        final retry = find.byKey(TutorialOverlay.planRetryKey);
        expect(retry, findsOneWidget);
        expect(find.text(planTutorialRetryLabel), findsOneWidget);
        // 강조 대상으로 등록 · 테두리는 그 버튼을 감싼다(7-1의 '다음 · 목표 정하기'는 화면에 없다).
        final geometry = session.hooks.registry.geometryOf(
          planTutorialRetryTarget,
        );
        expect(geometry, isNotNull);
        final ring = tester.widget<TutorialHighlightRing>(
          find.byType(TutorialHighlightRing),
        );
        expect(ring.target, geometry!.rect);
        expect(ring.target.contains(tester.getCenter(retry)), isTrue);
        expect(tester.takeException(), isNull, reason: '$size 넘침');
        // 시간이 더 흘러도 다시 열지 않는다(자동은 두 번).
        await tester.pump(const Duration(minutes: 1));
        expect(service.studentCalls, 2);
        await tester.tap(retry);
        await tester.pump();
        expect(session.plan.openFailed, isFalse);
        expect(find.byKey(TutorialOverlay.planFailedKey), findsNothing);
        expect(
          await _waitFor(tester, () => _flowWorkspace(tester) != null),
          isTrue,
          reason: '다시 시도 뒤 7-1 흐름',
        );
        await _confirm71(tester, session);
        expect(tester.takeException(), isNull, reason: '$size');
        await _close(tester);
      },
      variant: _cardSizes,
    );
  });

  group('X2T entry: retries · late answers · cleanup (no plan page)', () {
    testWidgets('two failures → openFailed; 다시 시도 sends the request again', (
      tester,
    ) async {
      final service = _SlowService()
        ..armed = true
        ..failStudentCalls = {1, 2};
      final (session, intents, leaf) = await _pumpEntry(tester, service);
      session.plan.open(PlanTutorialMode.students);
      await tester.pump();
      await tester.pump(_timeout);
      expect(session.plan.openFailed, isFalse, reason: '자동 재시도 전');
      expect(service.studentCalls, 1);
      await tester.pump(planTutorialRetryDelay);
      expect(service.studentCalls, 2);
      await tester.pump(_timeout);
      expect(session.plan.openFailed, isTrue);
      expect(intents, isEmpty);
      await tester.pump(const Duration(minutes: 2));
      expect(service.studentCalls, 2, reason: '자동은 두 번만');
      final first = session.plan.request!.id;
      session.plan.retryOpen();
      expect(session.plan.request!.id, greaterThan(first));
      expect(session.plan.request!.mode, PlanTutorialMode.students);
      expect(session.plan.openFailed, isFalse);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
      expect(service.studentCalls, 3);
      expect(intents.single.studentIds, await _scriptIdsOf(service));
      expect(intents.single.target, PlanNavigationTarget.students);
      PlanTutorialNavigation.settled(leaf(), intents.single.id, opened: true);
      await tester.pump(const Duration(minutes: 2));
      expect(service.studentCalls, 3);
      expect(session.plan.openFailed, isFalse);
    });

    testWidgets('a first attempt that answers late is dropped', (tester) async {
      final service = _SlowService()
        ..armed = true
        ..studentCallDelays = {1: const Duration(seconds: 35)};
      final (session, intents, leaf) = await _pumpEntry(tester, service);
      session.plan.open(PlanTutorialMode.students);
      await tester.pump();
      await tester.pump(planTutorialOpenTimeout);
      expect(intents, isEmpty);
      await tester.pump(planTutorialRetryDelay);
      await tester.pump();
      expect(service.studentCalls, 2);
      expect(intents, hasLength(1));
      // 첫 시도 응답(35초)이 와도 새 의도를 만들지 않는다.
      await tester.pump(const Duration(seconds: 5));
      expect(intents, hasLength(1));
      PlanTutorialNavigation.settled(leaf(), intents.single.id, opened: true);
      await tester.pump(const Duration(minutes: 1));
      expect(intents, hasLength(1));
      expect(session.plan.openFailed, isFalse);
    });

    testWidgets(
      'flow not opened → retry; a stale report is ignored; a late opened report clears the notice',
      (tester) async {
        final service = _SlowService()..armed = true;
        final (session, intents, leaf) = await _pumpEntry(tester, service);
        session.plan.open(PlanTutorialMode.students);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
        final first = intents.single;
        PlanTutorialNavigation.settled(leaf(), first.id + 1000, opened: false);
        await tester.pump(planTutorialRetryDelay * 2);
        expect(service.studentCalls, 1, reason: '모르는 의도 알림은 버린다');
        PlanTutorialNavigation.settled(leaf(), first.id, opened: false);
        await tester.pump(planTutorialRetryDelay);
        await tester.pump();
        expect(service.studentCalls, 2);
        final second = intents.last;
        expect(second.id, greaterThan(first.id));
        PlanTutorialNavigation.settled(leaf(), first.id, opened: false);
        await tester.pump(planTutorialRetryDelay * 2);
        expect(service.studentCalls, 2, reason: '앞 의도 알림은 늦은 알림');
        PlanTutorialNavigation.settled(leaf(), second.id, opened: false);
        await tester.pump();
        expect(session.plan.openFailed, isTrue);
        PlanTutorialNavigation.settled(leaf(), second.id, opened: true);
        await tester.pump();
        expect(session.plan.openFailed, isFalse, reason: '늦게라도 열렸다');
        await tester.pump(const Duration(minutes: 1));
        expect(service.studentCalls, 2);
      },
    );

    testWidgets('tutorial end while waiting to retry stops the timers', (
      tester,
    ) async {
      final service = _SlowService()
        ..armed = true
        ..failStudentCalls = {1};
      final (session, intents, _) = await _pumpEntry(tester, service);
      session.plan.open(PlanTutorialMode.students);
      await tester.pump();
      await tester.pump(_timeout);
      // 자동 재시도를 기다리는 중에 튜토리얼이 끝난다(끝 · 그만두기 확정 → 요청 지움).
      session.plan.clear();
      await tester.pump(const Duration(minutes: 2));
      expect(service.studentCalls, 1);
      expect(intents, isEmpty);
      expect(session.plan.openFailed, isFalse);
    });

    testWidgets('another tutorial mode while opening stops the attempt', (
      tester,
    ) async {
      final service = _SlowService()
        ..armed = true
        ..hangStudentCalls = {1};
      final (session, intents, _) = await _pumpEntry(tester, service);
      session.plan.open(PlanTutorialMode.students);
      await tester.pump();
      session.plan.open(PlanTutorialMode.goals);
      await tester.pump(const Duration(minutes: 2));
      expect(service.studentCalls, 1);
      expect(intents, isEmpty);
      expect(session.plan.openFailed, isFalse);
    });
  });

  group('X2T: plan page without a tutorial (regression · pending rules)', () {
    testWidgets('statistics → students intent opens the flow with them', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpPlanPage(
        tester,
        service,
        navigation: PlanNavigationIntent.students(const ['aru', 'mika']),
      );
      await tester.pumpAndSettle();
      expect(_flowStudents(tester), {'aru', 'mika'});
      expect(_flowWorkspace(tester)!.flow.step, PlanFlowStep.students);
    });

    testWidgets('statistics → order intent opens the active plan edit flow', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      // Mock 기본 계정의 활성 계획은 단계가 없다 — 페이즈 편집 흐름이 1단계로 열린다(단계가 있으면 3단계).
      await _pumpPlanPage(
        tester,
        service,
        navigation: PlanNavigationIntent.order('x2t-missing-stage'),
      );
      await tester.pumpAndSettle();
      final flow = _flowWorkspace(tester)!.flow;
      expect(flow.purpose, PlanFlowPurpose.editActivePlan);
      expect(flow.step, PlanFlowStep.students);
    });

    testWidgets('calculator handoff opens the flow at step 2', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpPlanPage(
        tester,
        service,
        seed: PlanningStudentSeed(
          handoffId: 'x2t-handoff-aru',
          studentId: 'aru',
          metadata: const {},
          currentValues: const {},
          targets: const {'level': 90},
        ),
      );
      await tester.pumpAndSettle();
      final flow = _flowWorkspace(tester)!.flow;
      expect(flow.selectedStudentIds, ['aru']);
      expect(flow.step, PlanFlowStep.goals);
    });

    testWidgets('flow cannot open → SnackBar, home back (unchanged copy)', (
      tester,
    ) async {
      final service = _SlowService()
        ..armed = true
        ..failStudentCalls = {2};
      addTearDown(service.dispose);
      await _pumpPlanPage(tester, service);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        _planPage(
          service,
          navigation: PlanNavigationIntent.students(const ['aru']),
        ),
      );
      await tester.pump(_timeout + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_flowWorkspace(tester), isNull);
      expect(find.text(planNavigationUnavailableMessage), findsOneWidget);
      expect(_homeCreateEnabled(tester), isTrue);
    });

    testWidgets(
      'H1: a home intent while a students intent is opening releases the wait; the late answer is dropped',
      (tester) async {
        final service = _SlowService()..armed = true;
        addTearDown(service.dispose);
        await _pumpPlanPage(tester, service);
        await tester.pumpAndSettle();
        service.delay = const Duration(seconds: 3);
        await tester.pumpWidget(
          _planPage(
            service,
            navigation: PlanNavigationIntent.students(const ['aru']),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(_homeCreateEnabled(tester), isFalse, reason: '여는 중');
        await tester.pumpWidget(
          _planPage(
            service,
            navigation: PlanNavigationIntent.home(origin: AppSection.inventory),
          ),
        );
        await tester.pump();
        expect(_homeCreateEnabled(tester), isTrue, reason: '그 자리에서 해제');
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(_flowWorkspace(tester), isNull, reason: '늦은 응답은 버린다');
        expect(_homeCreateEnabled(tester), isTrue);
      },
    );

    testWidgets(
      'a newer students intent takes over the wait and opens with its students',
      (tester) async {
        final service = _SlowService()..armed = true;
        addTearDown(service.dispose);
        await _pumpPlanPage(tester, service);
        await tester.pumpAndSettle();
        service.delay = const Duration(seconds: 3);
        await tester.pumpWidget(
          _planPage(
            service,
            navigation: PlanNavigationIntent.students(const ['aru']),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpWidget(
          _planPage(
            service,
            navigation: PlanNavigationIntent.students(const ['mika']),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(_homeCreateEnabled(tester), isFalse, reason: '새 의도가 대기');
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(_flowStudents(tester), {'mika'});
      },
    );

    testWidgets(
      'a home intent does not release a calculator handoff that is still opening',
      (tester) async {
        final service = _SlowService()..armed = true;
        addTearDown(service.dispose);
        await _pumpPlanPage(tester, service);
        await tester.pumpAndSettle();
        service.delay = const Duration(seconds: 3);
        final seed = PlanningStudentSeed(
          handoffId: 'x2t-handoff-mika',
          studentId: 'mika',
          metadata: const {},
          currentValues: const {},
          targets: const {'level': 90},
        );
        await tester.pumpWidget(_planPage(service, seed: seed));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpWidget(
          _planPage(
            service,
            seed: seed,
            navigation: PlanNavigationIntent.home(origin: AppSection.inventory),
          ),
        );
        await tester.pump();
        expect(_homeCreateEnabled(tester), isFalse, reason: '넘기기 대기 유지');
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(_flowStudents(tester), {'mika'});
      },
    );
  });
}
