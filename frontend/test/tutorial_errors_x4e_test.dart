// X4E: X4D 발견 2 · 3.
// - 튜토리얼 오류 문구: 임시 계정 정리 실패(`practice_cleanup_failed`)면 코드 이름 대신 앱 안내([practiceCleanupFailedNotice]) —
//   시작 실패 안내 줄 · 끝 실패 판(다시 시도) 둘 다. 다른 오류는 그대로(계약 코드 이름 · 원문).
// - 시작 정리 실패 차단(contracts/startup-practice-v1, SU1/SU2와 같은 길): 일반 요청이 전역 오류를 받으면 client가 잡고,
//   재연결은 막고 'Backend 재시작'만 비우고 다시 시도한다. practice 메서드의 같은 오류는 잡지 않는다(튜토리얼 화면 몫).
//   셸 덮개 · 머리글 칩 · 설정 판 · 개발 상태 패널 Mock 토글, 1280×720 넘침 0.
// - 실제 백엔드(ProcessAppService, 격리 임시 사용자 폴더 [IsolatedBackend]): 등록 안 된 소유 폴더로 시작 정리를 막았다가
//   원인을 없앤 뒤 재시작하면 남은 임시 계정이 정리되고 진짜 계정이 그대로 돌아온다.
// XB 결정(2026-10-25 14:05, (a)): practice 메서드의 retryable:false도 백엔드가 retryable:true로 통일한다 — 클라이언트는
// strict 그대로(이 시험에 retryable:false 수용 없음).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/app_shell.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/widgets/development_panel.dart';
import 'package:ba_planner_v7/ui/widgets/empty_backend_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_x4d.dart';
import 'planning_protocol_client_test.dart' show FakeBackendProcess;

const _message = '임시 계정 정리를 완료하지 못했습니다. 원래 계정은 보존되었습니다. 문제를 해결한 뒤 다시 시작해 주세요.';

const _cleanupError = {
  'code': 'practice_cleanup_failed',
  'message': _message,
  'retryable': true,
};

const _probeOk = {'profiles': <Object>[], 'selected_profile_id': null};

BackendRemoteException _cleanupException() => BackendRemoteException(
  code: practiceCleanupFailedCode,
  message: _message,
  retryable: true,
);

Map<String, dynamic> _decode(String line) =>
    Map<String, dynamic>.from(jsonDecode(line) as Map);

/// 시작할 때마다 새 가짜 프로세스를 내준다(재시작 = 새 프로세스).
class _Starter {
  final List<FakeBackendProcess> processes = [];

  Future<BackendProcessHandle> call() async {
    final process = FakeBackendProcess();
    processes.add(process);
    return process;
  }

  Future<void> answerProbe(int index, Map<String, dynamic> payload) async {
    await Future<void>.delayed(Duration.zero);
    final process = processes[index];
    process.respond(_decode(process.writes.single), payload);
  }
}

/// 튜토리얼 시작(create)이 정리 실패로 끝나는 Mock.
class _CreateCleanupFailService extends MockAppService {
  @override
  Future<PracticeSessionState> createPractice(
    PracticeCreateRequest request,
  ) async => throw _cleanupException();
}

/// 첫 끝 요청이 정리 실패로 끝나는 Mock(다시 시도는 성공).
class _EndCleanupFailOnceService extends MockAppService {
  bool failed = false;

  @override
  Future<PracticeEndResult> endPractice(PracticeEndRequest request) async {
    if (!failed) {
      failed = true;
      throw _cleanupException();
    }
    return super.endPractice(request);
  }
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// 한 줄 · 두 줄 문구가 그 자리 폭 안에 들어가는지(ellipsis로 잘리지 않는지).
void _expectFits(WidgetTester tester, Finder finder, int lines) {
  final text = tester.widget<Text>(finder);
  final painter = TextPainter(
    text: TextSpan(text: text.data, style: text.style),
    textDirection: TextDirection.ltr,
    maxLines: lines,
  )..layout(maxWidth: tester.getSize(finder).width);
  expect(painter.didExceedMaxLines, isFalse, reason: text.data);
  painter.dispose();
}

Future<TutorialSession> _pumpTutorialApp(
  WidgetTester tester,
  MockAppService service,
) async {
  _setSize(tester, const Size(1280, 720));
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  addTearDown(service.dispose);
  final session = TutorialSession(
    service: service,
    completeHold: const Duration(milliseconds: 60),
  );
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

Future<void> _frames(WidgetTester tester, [int count = 4]) async {
  for (var index = 0; index < count * 10; index++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<RepositoryProfile> _origin(MockAppService service) async =>
    (await service.listProfiles()).singleWhere((profile) => profile.selected);

Future<void> _pumpShell(WidgetTester tester, AppService service) async {
  _setSize(tester, const Size(1280, 720));
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: AppShell(service: service),
    ),
  );
  await tester.pumpAndSettle();
}

TonalButton _button(WidgetTester tester, String label) =>
    tester.widget<TonalButton>(find.widgetWithText(TonalButton, label));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('tutorial error text', () {
    test('cleanup failure → app notice; other errors unchanged', () {
      expect(
        tutorialErrorText(_cleanupException()),
        practiceCleanupFailedNotice,
      );
      expect(
        tutorialErrorText(
          BackendRemoteException(code: 'practice_session_active', message: 'x'),
        ),
        'practice_session_active',
      );
      expect(tutorialErrorText(StateError('boom')), 'Bad state: boom');
    });

    testWidgets('start failure shows the notice line (1280×720)', (
      tester,
    ) async {
      final service = _CreateCleanupFailService();
      final session = await _pumpTutorialApp(tester, service);
      final origin = await _origin(service);
      unawaited(session.start(origin));
      await _frames(tester);
      expect(session.status, TutorialSessionStatus.idle);
      expect(session.practice, isNull);
      expect(
        session.notice,
        '$tutorialStartFailedNotice: $practiceCleanupFailedNotice',
      );
      final line = find.descendant(
        of: find.byKey(TutorialOverlay.noticeKey),
        matching: find.textContaining(practiceCleanupFailedNotice),
      );
      expect(line, findsOneWidget);
      expect(find.textContaining(practiceCleanupFailedCode), findsNothing);
      _expectFits(tester, line, 2);
      // 진짜 계정은 그대로(임시 계정 없음).
      expect((await service.currentPractice()).practice, isNull);
      expect((await _origin(service)).id, origin.id);
      expect(tester.takeException(), isNull);
    });

    testWidgets('end failure shows the notice in the retry panel (1280×720)', (
      tester,
    ) async {
      final service = _EndCleanupFailOnceService();
      final session = await _pumpTutorialApp(tester, service);
      unawaited(session.start(await _origin(service)));
      await _frames(tester);
      final flow = session.flow!;
      flow
        ..requestQuit()
        ..confirmQuit();
      while (flow.phase == TutorialPhase.quitDialogue) {
        flow.advanceLine();
        await tester.pump();
      }
      await _frames(tester);
      expect(session.status, TutorialSessionStatus.ending);
      expect(session.endError, practiceCleanupFailedNotice);
      final panel = find.descendant(
        of: find.byKey(TutorialOverlay.endErrorKey),
        matching: find.text(
          '$tutorialEndFailedTitle · $practiceCleanupFailedNotice',
        ),
      );
      expect(panel, findsOneWidget);
      _expectFits(tester, panel, 2);
      expect(find.byKey(TutorialOverlay.endRetryKey), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(TutorialOverlay.endRetryKey));
      await _frames(tester);
      expect(session.status, TutorialSessionStatus.idle);
      expect((await service.currentPractice()).practice, isNull);
      expect(find.byKey(TutorialOverlay.endErrorKey), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('client', () {
    test(
      'startup block: reconnect blocked, restart clears and connects',
      () async {
        final starter = _Starter();
        final client = PlanningProtocolClient(
          starter.call,
          waitForStartupProbe: true,
        );
        addTearDown(client.dispose);

        final start = client.start();
        await starter.answerProbe(0, {'error': _cleanupError});
        await expectLater(
          start,
          throwsA(
            isA<BackendRemoteException>()
                .having(
                  (error) => error.code,
                  'code',
                  practiceCleanupFailedCode,
                )
                .having((error) => error.retryable, 'retryable', isTrue),
          ),
        );
        expect(
          client.practiceCleanupFailure.value,
          const PracticeCleanupFailure(message: _message),
        );
        expect(client.startupFailure.value, isNull);
        expect(client.connection.value, BackendConnection.disconnected);
        expect(
          client.diagnostics.value.lifecycle.join('\n'),
          contains('tutorial cleanup failed'),
        );

        // 단순 재연결(start)은 막힌다 — 새 프로세스 없음.
        await expectLater(
          client.start(),
          throwsA(
            isA<BackendRemoteException>().having(
              (error) => error.code,
              'code',
              practiceCleanupFailedCode,
            ),
          ),
        );
        expect(starter.processes, hasLength(1));

        final restart = client.restart();
        await Future<void>.delayed(Duration.zero);
        expect(client.practiceCleanupFailure.value, isNull);
        expect(client.connection.value, BackendConnection.connecting);
        await starter.answerProbe(1, _probeOk);
        await restart;
        expect(starter.processes, hasLength(2));
        expect(client.connection.value, BackendConnection.connected);
        expect(
          client.diagnostics.value.lifecycle.join('\n'),
          contains('tutorial cleanup retry requested'),
        );
      },
    );

    test('a restart that fails again returns to the blocked state', () async {
      final starter = _Starter();
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      addTearDown(client.dispose);
      final start = client.start();
      await starter.answerProbe(0, {'error': _cleanupError});
      await expectLater(start, throwsA(isA<BackendRemoteException>()));

      final restart = client.restart();
      await starter.answerProbe(1, {'error': _cleanupError});
      await expectLater(restart, throwsA(isA<BackendRemoteException>()));
      expect(client.practiceCleanupFailure.value, isNotNull);
      expect(client.connection.value, BackendConnection.disconnected);
      await expectLater(client.start(), throwsA(isA<BackendRemoteException>()));
      expect(starter.processes, hasLength(2));
    });

    test('a practice method error is left to the tutorial screen', () async {
      final process = FakeBackendProcess();
      final client = PlanningProtocolClient(() async => process);
      addTearDown(client.dispose);
      await client.start();
      final result = client.send('repository.practice.end', const {});
      process.respond(_decode(process.writes.single), {'error': _cleanupError});
      await expectLater(result, throwsA(isA<BackendRemoteException>()));
      expect(client.practiceCleanupFailure.value, isNull);
      expect(client.connection.value, BackendConnection.connected);
      await client.start(); // 막히지 않았다.
    });

    test('an ordinary request mid-session blocks like SU1', () async {
      final process = FakeBackendProcess();
      final client = PlanningProtocolClient(() async => process);
      addTearDown(client.dispose);
      await client.start();
      final result = client.send('repository.state.get', const {});
      process.respond(_decode(process.writes.single), {'error': _cleanupError});
      await expectLater(result, throwsA(isA<BackendRemoteException>()));
      expect(client.practiceCleanupFailure.value, isNotNull);
      // 그 요청만 실패하고 연결은 그대로(SU1과 같음).
      expect(client.connection.value, BackendConnection.connected);
      expect(process.terminated, isFalse);
    });
  });

  group('process service state', () {
    test(
      'reconnect stays blocked; restartBackend clears and connects',
      () async {
        final starter = _Starter();
        final service = ProcessAppService(
          PlanningProtocolClient(starter.call, waitForStartupProbe: true),
        );
        addTearDown(service.dispose);

        final reconnect = service.reconnect();
        await starter.answerProbe(0, {'error': _cleanupError});
        await expectLater(reconnect, throwsA(isA<BackendRemoteException>()));
        expect(
          service.state.value.practiceCleanupFailure,
          const PracticeCleanupFailure(message: _message),
        );
        expect(service.state.value.userDataMigrationFailure, isNull);

        await expectLater(
          service.reconnect(),
          throwsA(isA<BackendRemoteException>()),
        );
        expect(starter.processes, hasLength(1));

        final restart = service.restartBackend();
        await Future<void>.delayed(Duration.zero);
        expect(service.state.value.practiceCleanupFailure, isNull);
        await starter.answerProbe(1, _probeOk);
        await restart;
        expect(service.state.value.connection, BackendConnection.connected);
        expect(service.state.value.practiceCleanupFailure, isNull);
      },
    );
  });

  group('mock toggle', () {
    test('on blocks reconnect and restart; off restores', () async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final before = service.state.value;
      service.setPracticeCleanupFailure(false);
      expect(identical(service.state.value, before), isTrue);

      service.setPracticeCleanupFailure(true);
      expect(
        service.state.value.practiceCleanupFailure,
        const PracticeCleanupFailure(
          message: mockPracticeCleanupFailureMessage,
        ),
      );
      expect(service.state.value.connection, BackendConnection.disconnected);
      await expectLater(
        service.reconnect(),
        throwsA(
          isA<BackendRemoteException>()
              .having((error) => error.code, 'code', practiceCleanupFailedCode)
              .having((error) => error.retryable, 'retryable', isTrue)
              .having((error) => error.details, 'details', isNull),
        ),
      );
      // 토글이 켜져 있으면(원인 그대로) 재시작도 다시 실패한다.
      await expectLater(
        service.restartBackend(),
        throwsA(isA<BackendRemoteException>()),
      );
      expect(service.state.value.practiceCleanupFailure, isNotNull);
      expect(service.state.value.connection, BackendConnection.disconnected);
      expect(
        service.diagnostics.value.lifecycle.join('\n'),
        contains('scenario practice_cleanup_failed=on'),
      );

      service.setPracticeCleanupFailure(false);
      expect(service.state.value.practiceCleanupFailure, isNull);
      expect(service.state.value.connection, BackendConnection.connected);
      await service.reconnect();
      expect(service.state.value.connection, BackendConnection.connected);
    });
  });

  group('development panel', () {
    Future<void> pumpPanel(WidgetTester tester, AppService service) async {
      _setSize(tester, const Size(1280, 720));
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                width: 331,
                child: DevelopmentPanel(
                  service: service,
                  onOpenDiagnostics: () {},
                  onOpenSectionTemplateStudio: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('Mock switch turns the block on and off', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      await pumpPanel(tester, service);
      final toggle = find.byKey(const ValueKey('dev-practice-cleanup-failure'));
      expect(toggle, findsOneWidget);
      expect(find.text('임시 계정 정리 실패'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pump();
      expect(service.state.value.practiceCleanupFailure, isNotNull);
      expect(service.state.value.connection, BackendConnection.disconnected);
      await tester.tap(toggle);
      await tester.pump();
      expect(service.state.value.practiceCleanupFailure, isNull);
      expect(service.state.value.connection, BackendConnection.connected);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the real backend panel hides the switch', (tester) async {
      final service = ProcessAppService(
        PlanningProtocolClient(() async => FakeBackendProcess()),
      );
      addTearDown(service.dispose);
      await pumpPanel(tester, service);
      expect(
        find.byKey(const ValueKey('dev-practice-cleanup-failure')),
        findsNothing,
      );
    });
  });

  group('shell at 1280x720', () {
    testWidgets('overlay · chip · settings, then the toggle off clears it', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpShell(tester, service);
      service.setPracticeCleanupFailure(true);
      // 대기 시간 없이 바로 뜬다.
      await tester.pump();
      expect(find.byKey(EmptyBackendOverlay.panelKey), findsOneWidget);
      expect(find.text(practiceCleanupBlockedTitle), findsOneWidget);
      expect(find.text(practiceCleanupBlockedLead), findsOneWidget);
      expect(find.text(practiceCleanupBlockedNote), findsOneWidget);
      _expectFits(tester, find.text(practiceCleanupBlockedLead), 1);
      _expectFits(tester, find.text(practiceCleanupBlockedNote), 2);
      expect(find.text(userDataBlockedStatus), findsOneWidget);
      _expectFits(tester, find.byKey(EmptyBackendOverlay.statusKey), 1);
      expect(
        find.byKey(EmptyBackendOverlay.restartRequiredKey),
        findsOneWidget,
      );
      expect(find.byKey(EmptyBackendOverlay.reconnectKey), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(EmptyBackendHeaderChip.chipKey),
          matching: find.text(EmptyBackendHeaderChip.practiceCleanupLabel),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();

      // 설정: 재연결 끔 · Backend 재시작 켬 · 부제.
      await tester.tap(find.byKey(EmptyBackendOverlay.settingsKey));
      await tester.pumpAndSettle();
      expect(_button(tester, '재연결').onPressed, isNull);
      expect(_button(tester, 'Backend 재시작').onPressed, isNotNull);
      final status = find.byKey(const ValueKey('settings-backend-status'));
      expect(
        find.descendant(
          of: status,
          matching: find.text(EmptyBackendHeaderChip.practiceCleanupLabel),
        ),
        findsOneWidget,
      );
      final subtitle = find.descendant(
        of: status,
        matching: find.text(settingsPracticeCleanupSubtitle),
      );
      expect(subtitle, findsOneWidget);
      _expectFits(tester, subtitle, 2);
      expect(tester.takeException(), isNull);

      // 토글이 켜져 있으면 재시작이 다시 실패하고 같은 상태로 돌아온다.
      await tester.tap(find.widgetWithText(TonalButton, 'Backend 재시작'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(service.state.value.practiceCleanupFailure, isNotNull);
      expect(_button(tester, '재연결').onPressed, isNull);

      service.setPracticeCleanupFailure(false);
      await tester.pumpAndSettle();
      expect(find.byKey(EmptyBackendHeaderChip.chipKey), findsNothing);
      expect(_button(tester, '재연결').onPressed, isNotNull);
      expect(find.text(settingsPracticeCleanupSubtitle), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('user data failure wins over the cleanup failure', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpShell(tester, service);
      service
        ..setPracticeCleanupFailure(true)
        ..setUserDataMigrationFailure(UserDataMigrationReason.userDataBusy);
      await tester.pump();
      expect(find.text(userDataBlockedTitle), findsOneWidget);
      expect(find.text(practiceCleanupBlockedTitle), findsNothing);
      expect(find.text(EmptyBackendHeaderChip.userDataLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    });
  });

  group('real runtime (isolated temp user folder)', () {
    test(
      'blocked startup cleanup, then restart after the cause is removed',
      () async {
        final backend = await IsolatedBackend.start('x4e_block_');
        final service = backend.service;
        try {
          await service.reconnect();
          final main = await service.createProfile('Main', 'x4e-main');
          final practice = (await service.createPractice(
            PracticeCreateRequest(
              originProfileId: main.id,
              expectedOriginRevision: main.revision,
              idempotencyKey: 'x4e-create',
            ),
          )).practice!;
          final realBefore = backend.realBytes();

          // 원인: 등록 안 된 소유 폴더(소유권을 확인할 수 없어 시작 정리가 노출을 막는다).
          final planted = Directory(
            '${backend.owned.path}${Platform.pathSeparator}${'f' * 32}',
          )..createSync();
          await expectLater(
            service.restartBackend(),
            throwsA(
              isA<BackendRemoteException>().having(
                (error) => error.code,
                'code',
                practiceCleanupFailedCode,
              ),
            ),
          );
          expect(service.state.value.practiceCleanupFailure, isNotNull);
          expect(service.state.value.userDataMigrationFailure, isNull);
          expect(
            service.state.value.connection,
            BackendConnection.disconnected,
          );
          await expectLater(
            service.reconnect(),
            throwsRemote(practiceCleanupFailedCode),
          );
          expect(backend.realBytes(), realBefore);

          // 원인 해결(시험이 만든 폴더만 지운다) → 'Backend 재시작' → 시작 정리가 남은 임시 계정을 지운다.
          planted.deleteSync();
          await service.restartBackend();
          expect(service.state.value.practiceCleanupFailure, isNull);
          expect(service.state.value.connection, BackendConnection.connected);
          final current = await service.currentPractice();
          expect(current.practice, isNull);
          expect(current.selectedProfileId, main.id);
          expect(backend.ownedCount(), 0);
          expect(backend.realBytes(), realBefore);
          await expectLater(
            service.loadRepositoryState(practice.profileId),
            throwsRemote('practice_profile_required'),
          );
        } finally {
          await backend.dispose();
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
