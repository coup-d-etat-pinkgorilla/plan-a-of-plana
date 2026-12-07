// X2T: 실제 백엔드(실제 ProcessAppService, PX2 격리 — 빈 새 사용자 폴더 · 게임 폴더 없음 · 게임 자동 탐색 끔)에서 튜토리얼
// 임시 계정으로 계획 탭 08(학생 고르기)을 요청하면 흐름이 대본 7명을 고른 채 열린다(X2 PC방 1차 실기 CF BLOCKER).
// 범위: 실제 앱 UI의 1~6단계(가상 창 연결 · 스캔 재생)는 실제 백엔드로 돌리면 무겁고 이 결함과 관계없어
// [TutorialSession.start](첫 계정 → 임시 계정 만들기)와 계획 화면 + 진입점([PlanningPage] · `PlanTutorialNavigation`)으로
// 줄였다. 실제 프로세스 입출력은 가짜 시간 밖에서 온다 — [_settle]이 짧은 실제 대기(`runAsync`)와 프레임(`pump`)을 번갈아
// 돌린다. fe_gate는 이 파일을 process 시험으로 나눈다(`ProcessAppService`, 한 파일씩 직렬).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_hooks.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_tutorial_watch.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/plan_tutorial_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_x4d.dart';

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
      fail('X2T: "$what" did not arrive within ${timeout.inSeconds}s');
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

void main() {
  testWidgets(
    'real backend, empty user dir, no game dir: plan 08 opens the flow with the 7 script students',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backend = (await tester.runAsync(
        () => IsolatedBackend.start('x2t_'),
      ))!;
      final service = backend.service;
      final session = TutorialSession(
        service: service,
        completeHold: const Duration(milliseconds: 10),
      );
      try {
        expect(
          backend.env.environment['BA_PLANNER_DISABLE_GAME_DISCOVERY'],
          '1',
        );
        expect(backend.env.user.listSync(), isEmpty, reason: '빈 새 사용자 폴더');
        await tester.runAsync(service.reconnect);
        final main = (await tester.runAsync(
          () => service.createProfile('Main', 'x2t-plan-main'),
        ))!;
        await tester.runAsync(() => session.start(main));
        expect(session.notice, isNull);
        expect(session.status, TutorialSessionStatus.running);
        final practice = session.practiceProfile!;
        expect(practice.isPractice, isTrue);

        // 대본 7명이 임시 계정 카탈로그에 있다(이름 → id).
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
                  child: PlanningPage(
                    service: service,
                    loadRepositoryPlan: true,
                  ),
                ),
              ),
            ),
          ),
        );
        // 계획 화면이 임시 계정 활성 계획을 읽는다(빈 계획 — 가운데 '계획 만들기').
        await _settle(
          tester,
          'plan home of the practice account',
          () => find
              .byKey(const ValueKey('plan-empty-create'))
              .evaluate()
              .isNotEmpty,
        );

        // 08: 계획 탭 학생 모드.
        session.plan.open(PlanTutorialMode.students);
        await _settle(
          tester,
          'flow with the 7 script students',
          () => _flowStudents(tester) != null || session.plan.openFailed,
        );
        expect(session.plan.openFailed, isFalse);
        expect(_flowStudents(tester), expected);
        expect(tester.takeException(), isNull);
        // 흐름이 쓴 계정은 임시 계정이다(첫 계정 자료 0).
        final profiles = (await tester.runAsync(service.listProfiles))!;
        expect(profiles.map((RepositoryProfile item) => item.id), [main.id]);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(minutes: 1));
        session.dispose();
        await tester.runAsync(backend.dispose);
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
