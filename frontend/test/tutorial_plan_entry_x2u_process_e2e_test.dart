// X2U: 알파-1.1 배포본 X2-4(튜토리얼 08에서 학생 선택창으로 못 넘어감, CF 2026-10-31 13:20) 재현 시도. 앱과 같은 요청
// 시간 제한(기본 10초)으로 실제 백엔드를 띄우고 PX2 격리(빈 새 사용자 폴더 · 게임 폴더 없음 · 게임 자동 탐색 끔)에서
// 첫 계정 → 튜토리얼 임시 계정 → 08 학생 모드가 대본 7명 흐름과 7-1 강조 대상('다음 · 목표 정하기')까지 가는지 본다.
// - 백엔드 둘: 개발 백엔드(`backend/`)와 푼 알파-1.1 앱 ZIP의 포장 백엔드(`debug/frontend_x2u/release/app/backend`,
//   독립 Python). 푼 ZIP이 없으면 포장 쪽은 건너뛴다(실패로 세지 않음).
// - 길 둘: 계획 화면만(x2t process 시험과 같은 범위)과 앱 셸 전체(`BAPlannerApp` — 1~6단계는 완료 신호로 넘김; 실제 앱의
//   2단계 가상 스캔은 빈 사용자 폴더에서 인식 준비가 `asset_manifest_invalid`라 시작되지 않는다 — status X2U 종료 기록).
// - H6: 같은 사용자 폴더에서 튜토리얼을 두 번(앞 임시 계정은 retired로 남음).
// 실제 프로세스 입출력은 가짜 시간 밖에서 온다 — [_settle]이 짧은 실제 대기(`runAsync`)와 프레임(`pump`)을 번갈아 돌린다.
// fe_gate는 이 파일을 process 시험으로 나눈다(`ProcessAppService`, 한 파일씩 직렬).
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_hooks.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_tutorial_watch.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_tutorial_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

const _step = Duration(milliseconds: 50);

/// [done]이 될 때까지 실제 대기와 프레임을 번갈아 돌린다.
Future<void> _settle(
  WidgetTester tester,
  String what,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 120),
}) async {
  final clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > timeout) {
      fail('X2U: "$what" did not arrive within ${timeout.inSeconds}s');
    }
    await tester.runAsync(() => Future<void>.delayed(_step));
    await tester.pump(_step);
  }
}

Set<String>? _flowStudents(WidgetTester tester) {
  final found = find.byType(PlanFlowWorkspace);
  if (found.evaluate().isEmpty) return null;
  return tester
      .widget<PlanFlowWorkspace>(found)
      .flow
      .selectedStudentIds
      .toSet();
}

String get _v7 => Directory.current.parent.path;

Directory get _devBackend => Directory('$_v7${Platform.pathSeparator}backend');

/// 푼 알파-1.1 앱 ZIP의 포장 백엔드(X2U 재현 폴더).
Directory get _packagedBackend => Directory(
  [
    _v7,
    'debug',
    'frontend_x2u',
    'release',
    'app',
    'backend',
  ].join(Platform.pathSeparator),
);

String? get _packagedSkip => _packagedBackend.existsSync()
    ? null
    : 'X2U: 푼 알파-1.1 앱 ZIP이 없다(${_packagedBackend.path}) — 포장 백엔드 경로는 건너뜀';

/// 앱(`ProcessAppService.fromLaunchOptions`)과 같은 요청 시간 제한(기본 10초) · 시작 확인으로 [backend]를 띄운다.
ProcessAppService _service(Directory backend, IsolatedBackendEnv env) {
  final config = BackendProcessConfig.resolve(
    backendDirectory: backend.path,
    environment: env.environment,
  );
  return ProcessAppService(
    PlanningProtocolClient(
      () => startBackendProcess(config),
      waitForStartupProbe: true,
    ),
  );
}

/// 첫 계정(일반)을 하나 둔다. 새 백엔드의 첫 계정 만들기는 10초를 넘을 수 있다(X2U 측정: 포장 백엔드 약 12초) — 시간
/// 초과여도 백엔드는 이어서 만들므로 잠시 뒤 목록에서 읽는다.
Future<RepositoryProfile> _mainProfile(
  WidgetTester tester,
  ProcessAppService service, {
  required bool create,
}) async {
  if (create) {
    try {
      await tester.runAsync(
        () => service.createProfile('Main', 'x2u-plan-main'),
      );
    } on Object {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 15)),
      );
    }
  }
  final profiles = (await tester.runAsync(service.listProfiles))!;
  return profiles.singleWhere((profile) => !profile.isPractice);
}

Future<void> _planPageOnly(WidgetTester tester, Directory backend) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final env = IsolatedBackendEnv.create(label: 'x2u_plan');
  final service = _service(backend, env);
  final session = TutorialSession(
    service: service,
    completeHold: const Duration(milliseconds: 10),
  );
  try {
    expect(env.environment['BA_PLANNER_DISABLE_GAME_DISCOVERY'], '1');
    expect(env.user.listSync(), isEmpty, reason: '빈 새 사용자 폴더');
    await tester.runAsync(service.reconnect);
    final main = await _mainProfile(tester, service, create: true);
    await tester.runAsync(() => session.start(main));
    expect(session.status, TutorialSessionStatus.running);
    final catalog = (await tester.runAsync(service.listStudents))!;
    final expected = planTutorialStudentIds(
      PlanFlowTutorialScript.parse().students,
      catalog,
    ).toSet();
    expect(expected, hasLength(7));
    await tester.pumpWidget(
      MaterialApp(
        theme: BAPlannerTheme.dark(),
        home: Scaffold(
          body: TutorialHostScope(
            session: session,
            child: TutorialHooksScope(
              hooks: session.hooks,
              child: PlanningPage(service: service, loadRepositoryPlan: true),
            ),
          ),
        ),
      ),
    );
    await _settle(
      tester,
      'plan home of the practice account',
      () =>
          find.byKey(const ValueKey('plan-empty-create')).evaluate().isNotEmpty,
    );
    session.plan.open(PlanTutorialMode.students);
    await _settle(
      tester,
      'flow with the 7 script students',
      () => _flowStudents(tester) != null || session.plan.openFailed,
    );
    expect(session.plan.openFailed, isFalse);
    expect(_flowStudents(tester), expected);
    expect(tester.takeException(), isNull);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
    session.dispose();
    await tester.runAsync(service.dispose);
  }
}

/// 앱 셸 전체: 1~6은 완료 신호로 넘기고 08 대사를 끝내 7-1에서 흐름 7명 + 강조 대상이 오는지 본다.
Future<void> _appShell(
  WidgetTester tester,
  Directory backend,
  IsolatedBackendEnv env, {
  required bool createMain,
}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _service(backend, env);
  final session = TutorialSession(
    service: service,
    completeHold: const Duration(milliseconds: 10),
  );
  try {
    await tester.runAsync(service.reconnect);
    final main = await _mainProfile(tester, service, create: createMain);
    await tester.pumpWidget(
      BAPlannerApp(service: service, tutorial: true, tutorialSession: session),
    );
    // 사용자처럼 앱이 첫 요청(계정 · 스캔 준비)을 마친 뒤 시작한다 — 앱이 막 뜬 때 시작하면 시작 요청이 10초 제한에
    // 걸릴 수 있다(X2U 발견 — 그때는 홈에 시작 실패 안내가 보인다).
    final idle = Stopwatch()..start();
    await _settle(
      tester,
      'app start',
      () => idle.elapsed > const Duration(seconds: 8),
    );
    await tester.runAsync(() => session.start(main));
    expect(
      session.status,
      TutorialSessionStatus.running,
      reason: '${session.notice}',
    );
    await _settle(tester, 'tutorial 7-1', () {
      final flow = session.flow;
      if (flow == null || flow.step?.id == '7-1') return flow != null;
      if (flow.phase == TutorialPhase.dialogue) {
        flow.advanceLine();
      } else if (flow.phase == TutorialPhase.step) {
        flow.signal(flow.step!.completeSignal);
      }
      return false;
    });
    expect(session.plan.request?.mode, PlanTutorialMode.students);
    await _settle(
      tester,
      '7-1 flow with the 7 script students and its highlight',
      () =>
          session.plan.openFailed ||
          (_flowStudents(tester) != null &&
              session.hooks.registry.contains(TutorialTargets.planNextToGoals)),
      timeout: const Duration(seconds: 90),
    );
    expect(session.plan.openFailed, isFalse);
    expect(_flowStudents(tester), hasLength(7));
    expect(tester.takeException(), isNull);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
    session.dispose();
    await tester.runAsync(service.dispose);
  }
}

void main() {
  group('X2U repro attempt: plan 08 on an empty user dir (10s requests)', () {
    testWidgets('dev backend, plan page only', (tester) async {
      await _planPageOnly(tester, _devBackend);
    }, timeout: const Timeout(Duration(minutes: 4)));

    testWidgets(
      'packaged alpha-1.1 backend, plan page only',
      (tester) async {
        await _planPageOnly(tester, _packagedBackend);
      },
      skip: _packagedSkip != null,
      timeout: const Timeout(Duration(minutes: 4)),
    );

    testWidgets('dev backend, app shell', (tester) async {
      await _appShell(
        tester,
        _devBackend,
        IsolatedBackendEnv.create(label: 'x2u_app'),
        createMain: true,
      );
    }, timeout: const Timeout(Duration(minutes: 5)));

    testWidgets(
      'packaged alpha-1.1 backend, app shell',
      (tester) async {
        await _appShell(
          tester,
          _packagedBackend,
          IsolatedBackendEnv.create(label: 'x2u_app'),
          createMain: true,
        );
      },
      skip: _packagedSkip != null,
      timeout: const Timeout(Duration(minutes: 5)),
    );

    testWidgets(
      'packaged alpha-1.1 backend, app shell twice on one user dir (H6)',
      (tester) async {
        final env = IsolatedBackendEnv.create(label: 'x2u_h6');
        await _appShell(tester, _packagedBackend, env, createMain: true);
        await _appShell(tester, _packagedBackend, env, createMain: false);
      },
      skip: _packagedSkip != null,
      timeout: const Timeout(Duration(minutes: 8)),
    );
  });

  test('X2U: packaged backend path is reported when missing', () {
    final reason = _packagedSkip;
    // ignore: avoid_print
    if (reason != null) print(reason);
  });
}
