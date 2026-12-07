// X4D: 실제 백엔드(XB X4 runtime, 격리된 임시 사용자 폴더)에서도 튜토리얼이 열린다 — 첫 실행 ③ · 설정 '튜토리얼 다시 하기'가
// 쓰는 [TutorialSession.start]로 시작 → 첫 대사(프라나 01) → 다시 하기(reset) → 그만두기 → 원래 계정. 화면은 띄우지 않고
// 셸이 쓰는 세션 상태만 본다(세션 · 흐름 파일은 읽기만). 실제 ProcessAppService를 띄우므로 fe_gate.ps1은 process 시험으로
// 차례로 돌린다.
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_x4d.dart';

Future<void> _until(bool Function() done, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real runtime: start → first line → replay → quit → original account',
    () async {
      final backend = await IsolatedBackend.start('session_');
      final service = backend.service;
      final session = TutorialSession(
        service: service,
        completeHold: const Duration(milliseconds: 10),
      );
      try {
        await service.reconnect();
        final main = await service.createProfile('Main', 'x4d-session-main');
        final realBefore = backend.realBytes();

        // 첫 실행 ③: 시작하면 임시 계정 · 프라나 01 첫 대사.
        await session.start(main);
        expect(session.notice, isNull);
        expect(session.status, TutorialSessionStatus.running);
        expect(service.practiceSupport, TutorialPracticeSupport.supported);
        final practice = session.practice!;
        expect(practice.originProfileId, main.id);
        expect(session.origin?.id, main.id);
        expect(session.practiceProfile?.isPractice, isTrue);
        expect(session.practiceEpoch, 1);
        final flow = session.flow!;
        expect(flow.phase, TutorialPhase.dialogue);
        expect(
          (flow.currentItem as TutorialSceneItem).sceneId,
          tutorialFlow.whereType<TutorialSceneItem>().first.sceneId,
        );
        expect(flow.lineIndex, 0);
        expect(flow.line, isNotNull);
        expect(
          (await service.currentPractice()).practice?.profileId,
          practice.profileId,
        );

        // 설정 '튜토리얼 다시 하기'(진행 중): 같은 임시 계정을 처음 상태로(reset) 되돌리고 처음부터.
        await session.start(main);
        expect(session.status, TutorialSessionStatus.running);
        expect(session.practiceEpoch, 2);
        final replayed = session.practice!;
        expect(replayed.profileId, practice.profileId);
        expect(replayed.revision, practice.revision + 2);
        expect(session.origin?.id, main.id);
        expect(session.flow!.phase, TutorialPhase.dialogue);
        expect(session.flow!.lineIndex, 0);

        // 그만두기: 확인 → '프라나 그만둘 때' 대사 끝 → endPractice(dismissed) → 원래 계정 홈.
        final replayFlow = session.flow!;
        replayFlow
          ..requestQuit()
          ..confirmQuit();
        for (
          var guard = 0;
          guard < 50 && replayFlow.phase == TutorialPhase.quitDialogue;
          guard++
        ) {
          replayFlow.advanceLine();
        }
        expect(replayFlow.outcome, TutorialOutcome.quit);
        await _until(
          () => session.status == TutorialSessionStatus.idle,
          'tutorial end',
        );
        expect(session.endError, isNull);
        expect(session.notice, isNull);
        expect(session.practice, isNull);
        expect(session.navigation?.section, AppSection.home);

        final current = await service.currentPractice();
        expect(current.practice, isNull);
        expect(current.selectedProfileId, main.id);
        final listed = await service.listProfiles();
        expect(listed.map((item) => item.id), [main.id]);
        expect(listed.single.selected, isTrue);
        expect(backend.ownedCount(), 0);
        expect(backend.realBytes(), realBefore);
        expect(service.state.value.connection, BackendConnection.connected);
      } finally {
        session.dispose();
        await backend.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
