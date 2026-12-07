// X2W: 알파-1.1 튜토리얼 2단계 '인식 준비 — 확인하지 못했습니다'(X2U 1 · 2차) 회귀. 알파-1.1 백엔드의 연습 계정
// `scanner.recognition.status` 응답에 `corrupt`가 없어 스캔 컨트롤러의 모양 검사가 형식 오류(`readinessError`)로 판정했다.
// 실제 개발 백엔드(PX2 격리 — 빈 새 사용자 폴더 · 게임 폴더 없음 · 게임 자동 탐색 끔)와 앱 셸 전체(`BAPlannerApp`)로
// - 1 · 2단계는 강조 대상을 실제로 누른다: 인식 준비 요청이 **연습 계정을 고른 뒤**에 나가고 `ready:true` · `missing` ·
//   `corrupt` 완전 응답이 스캔 탭('준비됨')과 컨트롤러에 반영되는지, 가상 학생 전체 스캔이 9명으로 끝나는지 본다.
// - X2Z: 3~6단계도 신호 없이 강조 대상을 실제로 누른다(XB `7fc9cd468` 가상 후보 계산 검증 · x2x 6단계 신호). 3단계 '한 번에
//   적용'(바뀐 6명), 4단계 학생 하나 고르기(강조 대상이 없는 앞 줄 — 학생 목록의 고르기 동작) → 계산기, 5단계 아이템 2종 고르기
//   (스캔 탭 고르기 칸과 같은 동작) → 시작, 6단계 '승인한 칸 인벤토리에 적용'. 단계마다 90초 안에 다음으로 가야 한다.
// - 프라나 그림: 이 격리 백엔드에는 구운 자료가 없어 `plana.assets.status`는 ready가 아니다 — 대사 띠만(요청 시간만 출력).
// - 08 → 7-1에서 학생 흐름(대본 7명)과 강조 대상('다음 · 목표 정하기')이 오는지 본다(x2u 진행 줄은 보였는지만 출력).
// 요청마다 걸린 시간을 출력한다(기대값으로 쓰지 않는다 — 실제 시간은 PC 부하에 따라 다르다).
// 실제 프로세스 입출력은 가짜 시간 밖에서 온다 — [_settle]이 짧은 실제 대기(`runAsync`)와 프레임(`pump`)을 번갈아 돌린다.
// fe_gate는 이 파일을 process 시험으로 나눈다(`ProcessAppService`, 한 파일씩 직렬).
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_workspace.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

const _step = Duration(milliseconds: 50);

/// 요청 하나의 기록(이름 · 순번 · 걸린 시간 · 결과). 인식 준비는 응답 값을 남긴다(키와 목록 길이만 본다).
class _Request {
  _Request(this.method, this.startSeq, this.startMs);

  final String method;
  final int startSeq;
  final int startMs;
  int? endSeq;
  int? elapsedMs;
  String outcome = 'pending';
  Map<String, dynamic>? response;
}

/// 앱과 같은 요청 시간 제한(기본 10초) · 시작 확인에 요청 기록만 더한 클라이언트.
class _RecordingClient extends PlanningProtocolClient {
  _RecordingClient(super.start) : super(waitForStartupProbe: true);

  final clock = Stopwatch()..start();
  final requests = <_Request>[];
  var _seq = 0;
  var inflight = 0;
  var lastDone = Stopwatch()..start();

  @override
  Future<Map<String, dynamic>> send(
    String method,
    Map<String, dynamic> payload, {
    Duration? timeout,
  }) async {
    final record = _Request(method, ++_seq, clock.elapsedMilliseconds);
    requests.add(record);
    inflight += 1;
    try {
      final result = await super.send(method, payload, timeout: timeout);
      record
        ..outcome = 'ok'
        ..response = method == 'scanner.recognition.status' ? result : null;
      return result;
    } on Object catch (error) {
      record.outcome = error is BackendRemoteException
          ? 'error ${error.code}'
          : 'error ${error.runtimeType}';
      rethrow;
    } finally {
      record
        ..endSeq = ++_seq
        ..elapsedMs = clock.elapsedMilliseconds - record.startMs;
      inflight -= 1;
      lastDone = Stopwatch()..start();
    }
  }

  void printTimes() {
    for (final r in requests) {
      // ignore: avoid_print
      print(
        'X2W request ${r.method} at ${(r.startMs / 1000).toStringAsFixed(2)}s '
        'took ${r.elapsedMs ?? '-'}ms ${r.outcome}',
      );
    }
  }
}

/// [done]이 될 때까지 실제 대기와 프레임을 번갈아 돌린다. [onFrame]은 프레임마다 부른다.
Future<void> _settle(
  WidgetTester tester,
  String what,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 120),
  void Function()? onFrame,
}) async {
  final clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > timeout) {
      fail('X2W: "$what" did not arrive within ${timeout.inSeconds}s');
    }
    await tester.runAsync(() => Future<void>.delayed(_step));
    await tester.pump(_step);
    onFrame?.call();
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

/// 강조 대상 [key]가 열 프레임 동안 같은 자리에 있으면(모션이 끝나면) 그 가운데를 한 번 누른다.
Future<void> _tapHighlight(
  WidgetTester tester,
  TutorialSession session,
  String key, {
  bool Function()? ready,
}) async {
  Rect? last;
  var stable = 0;
  await _settle(tester, 'stable highlight $key', () {
    final rect = session.hooks.registry.geometryOf(key)?.rect;
    if (rect == null || rect != last) {
      last = rect;
      stable = 0;
      return false;
    }
    stable += 1;
    return stable >= 10 && (ready?.call() ?? true);
  });
  await tester.tapAt(last!.center);
}

/// 대사는 넘기고 단계 [stepId]의 카드가 뜰 때까지 돌린다.
Future<void> _untilStep(
  WidgetTester tester,
  TutorialSession session,
  String stepId,
) => _settle(tester, 'step $stepId', () {
  final flow = session.flow;
  if (flow == null) return false;
  if (flow.phase == TutorialPhase.step && flow.step?.id == stepId) return true;
  if (flow.phase == TutorialPhase.dialogue) flow.advanceLine();
  return false;
});

/// [steps]를 차례로 강조 대상을 눌러 끝낸다(신호 0). 같은 대상은 30초 간격으로 세 번까지(스캔이 도는 동안 다시 누르지
/// 않게). 단계마다 90초 안에 다음으로 가야 한다. 누른 '단계/대상' → 횟수. 단계가 바뀔 때 · 누를 때 한 줄씩 출력한다.
Future<Map<String, int>> _driveSteps(
  WidgetTester tester,
  TutorialSession session,
  List<String> steps,
) async {
  final taps = <String, int>{};
  final lastTap = <String, Stopwatch>{};
  Rect? lastRect;
  var stableFrames = 0;
  var pickedStudent = false;
  final since = <String, Stopwatch>{};
  final last = steps.last;
  // 마지막 단계를 봤으면, 그 뒤 대사나 목록 밖 단계에 닿을 때 끝(완료 체크는 짧아 못 볼 수 있다).
  var seenLast = false;
  final clock = Stopwatch()..start();
  var where = '';
  while (true) {
    await tester.runAsync(() => Future<void>.delayed(_step));
    await tester.pump(_step);
    final flow = session.flow;
    expect(flow, isNotNull, reason: '튜토리얼이 끝나 버렸다');
    final step = flow!.step;
    final now = '${flow.phase.name}:${step?.id}:${flow.highlightKey}';
    if (now != where) {
      where = now;
      // ignore: avoid_print
      print(
        'X2Z at ${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)}s $now',
      );
    }
    if (flow.phase == TutorialPhase.dialogue) {
      if (seenLast) return taps;
      flow.advanceLine();
      continue;
    }
    if (step == null || !steps.contains(step.id)) {
      if (seenLast) return taps;
      continue;
    }
    if (step.id == last) seenLast = true;
    if (flow.phase != TutorialPhase.step) continue;
    final stepClock = since.putIfAbsent(step.id, () => Stopwatch()..start());
    if (stepClock.elapsed > const Duration(seconds: 90)) {
      fail('X2Z: step ${step.id} did not finish by tapping (taps $taps)');
    }
    final key = flow.highlightKey;
    if (key == null) continue;
    final geometry = session.hooks.registry.geometryOf(key);
    if (geometry == null) {
      stableFrames = 0;
      final scan = session.scanSession.value;
      // 5단계: 아이템 2종을 먼저 고른다(스캔 탭 고르기 칸을 누르는 것과 같은 동작).
      if (step.id == '5' &&
          scan != null &&
          scan.pick.inventoryScanProfiles.isEmpty &&
          stepClock.elapsed > const Duration(seconds: 2)) {
        scan.pickInventory(const [
          InventoryScanProfile.techNotes,
          InventoryScanProfile.tacticalBd,
        ]);
      }
      // 4단계 앞 줄(학생 하나 누르기)은 강조 대상이 없다 — 학생 목록의 고르기 동작을 부른다.
      final layout = find.byType(StudentSectionLayout);
      if (step.id == '4' &&
          !pickedStudent &&
          stepClock.elapsed > const Duration(seconds: 2) &&
          layout.evaluate().isNotEmpty) {
        final widget = tester.widget<StudentSectionLayout>(layout);
        if (widget.ownedIds.isNotEmpty) {
          pickedStudent = true;
          widget.onStudentSelected((widget.ownedIds.toList()..sort()).first);
        }
      }
      continue;
    }
    final tapKey = '${step.id}/$key';
    final count = taps[tapKey] ?? 0;
    if (count >= 3 ||
        (count > 0 && lastTap[tapKey]!.elapsed < const Duration(seconds: 30))) {
      continue;
    }
    if (geometry.rect != lastRect) {
      lastRect = geometry.rect;
      stableFrames = 0;
      continue;
    }
    if (++stableFrames < 10) continue;
    taps[tapKey] = count + 1;
    lastTap[tapKey] = Stopwatch()..start();
    // ignore: avoid_print
    print('X2Z tap $tapKey #${count + 1}');
    await tester.tapAt(geometry.rect.center);
  }
}

String get _v7 => Directory.current.parent.path;

Directory get _devBackend => Directory('$_v7${Platform.pathSeparator}backend');

void main() {
  testWidgets(
    'X2W: tutorial step 2 reads recognition readiness after the practice '
    'account is selected and runs the virtual scan, then 08 opens the flow',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final env = IsolatedBackendEnv.create(label: 'x2w_readiness');
      expect(env.environment['BA_PLANNER_DISABLE_GAME_DISCOVERY'], '1');
      expect(env.user.listSync(), isEmpty, reason: '빈 새 사용자 폴더');
      final config = BackendProcessConfig.resolve(
        backendDirectory: _devBackend.path,
        environment: env.environment,
      );
      final client = _RecordingClient(() => startBackendProcess(config));
      final service = ProcessAppService(client);
      final session = TutorialSession(
        service: service,
        completeHold: const Duration(milliseconds: 10),
      );
      try {
        await tester.runAsync(service.reconnect);
        // 새 백엔드의 첫 계정 만들기는 10초를 넘을 수 있다(X2U 측정) — 시간 초과여도 백엔드는 이어서 만든다.
        await tester.runAsync(() async {
          try {
            await service.createProfile('Main', 'x2w-readiness-main');
          } on Object {
            await Future<void>.delayed(const Duration(seconds: 15));
          }
        });
        List<RepositoryProfile>? profiles;
        for (var attempt = 0; profiles == null && attempt < 6; attempt++) {
          profiles = await tester.runAsync<List<RepositoryProfile>?>(() async {
            try {
              return await service.listProfiles();
            } on Object {
              return null;
            }
          });
        }
        final main = profiles!.singleWhere((profile) => !profile.isPractice);

        await tester.pumpWidget(
          BAPlannerApp(
            service: service,
            tutorial: true,
            tutorialSession: session,
          ),
        );
        // 사용자처럼 앱의 첫 요청(계정 · 스캔 준비 · 그림 준비)이 끝난 뒤 시작한다(X2U · X2W: 시작 직후 백엔드가 바쁘면
        // 시작 요청이 10초 제한에 걸린다 — 그때는 홈에 시작 실패 안내가 보이고 다시 시작할 수 있다).
        final idle = Stopwatch()..start();
        await _settle(
          tester,
          'app quiet',
          () =>
              idle.elapsed > const Duration(seconds: 8) &&
              client.inflight == 0 &&
              client.lastDone.elapsed > const Duration(seconds: 3),
          timeout: const Duration(seconds: 180),
        );
        for (var attempt = 0; attempt < 3; attempt++) {
          await tester.runAsync(() => session.start(main));
          if (session.status == TutorialSessionStatus.running) break;
        }
        expect(
          session.status,
          TutorialSessionStatus.running,
          reason: '${session.notice}',
        );
        final practiceSelected = client.requests
            .lastWhere((r) => r.method == 'repository.practice.create')
            .endSeq!;

        // 1단계: 가상 창 연결.
        await _untilStep(tester, session, '1');
        await _tapHighlight(
          tester,
          session,
          TutorialTargets.connectUseSelectedWindow,
        );

        // 2단계: 인식 준비가 연습 계정 선택 뒤에 읽혔고 준비됨이어야 시작할 수 있다.
        await _untilStep(tester, session, '2');
        ScanSessionController scan() => session.scanSession.value!;
        await _settle(
          tester,
          'readiness of the practice account',
          () =>
              session.scanSession.value != null &&
              scan().profile?.isPractice == true &&
              !scan().readinessLoading,
        );
        final readiness = client.requests.where(
          (r) =>
              r.method == 'scanner.recognition.status' &&
              r.startSeq > practiceSelected,
        );
        expect(readiness, isNotEmpty, reason: '연습 계정을 고른 뒤 인식 준비 요청');
        expect(readiness.map((r) => r.outcome), everyElement('ok'));
        final response = readiness.last.response!;
        expect(response['ready'], isTrue);
        expect(response['missing'], isA<List<dynamic>>());
        expect(response['corrupt'], isA<List<dynamic>>());
        expect(scan().readinessError, isNull);
        expect(scan().recognitionReady, isTrue);
        expect(find.text('준비됨'), findsWidgets, reason: '스캔 탭 인식 준비 줄');

        await _tapHighlight(
          tester,
          session,
          TutorialTargets.scanStudentStartFullScan,
        );
        await _untilStep(tester, session, '3');
        expect(scan().stage, ScanSessionStage.terminal);
        expect(
          scan().candidates.values.where((c) => c.kind == ScannerKind.student),
          hasLength(9),
        );

        // 3~6단계: 신호 없이 강조 대상을 실제로 누른다(X2Z).
        final tapped = await _driveSteps(tester, session, const [
          '3',
          '4',
          '5',
          '6',
        ]);
        // ignore: avoid_print
        print('X2Z taps: $tapped');
        expect(
          tapped.keys,
          containsAll(<String>[
            '3/${TutorialTargets.studentReviewApplyChanged}',
            '6/${TutorialTargets.itemReviewApplyApproved}',
          ]),
        );
        expect(
          client.requests.where((r) => r.method == 'plana.assets.status'),
          isNotEmpty,
          reason: '튜토리얼 시작 때 프라나 그림 상태를 읽는다',
        );

        // 08 → 7-1: 학생 흐름과 강조 대상.
        var openingSeen = false;
        await _settle(
          tester,
          '7-1 flow with the script students and its highlight',
          () {
            final flow = session.flow;
            if (flow != null && flow.phase == TutorialPhase.dialogue) {
              flow.advanceLine();
            }
            return session.plan.openFailed ||
                (flow?.step?.id == '7-1' &&
                    _flowStudents(tester) != null &&
                    session.hooks.registry.contains(
                      TutorialTargets.planNextToGoals,
                    ));
          },
          onFrame: () => openingSeen |= session.plan.opening,
        );
        // ignore: avoid_print
        print('X2W 08 progress line seen: $openingSeen');
        expect(session.plan.openFailed, isFalse);
        expect(_flowStudents(tester), hasLength(7));
        expect(tester.takeException(), isNull);
      } finally {
        client.printTimes();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(minutes: 1));
        session.dispose();
        await tester.runAsync(service.dispose);
      }
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
