// IFG4(XB IFG3 스캔 탭 실기 2026-11-07 21:57 — 앞 창은 플래너였는데 앱 상태 inactive로 앱 사전 검사가 거부, 사용자 결정 2026-11-07):
// 플래너가 앞 창인지는 runner(앞 창 소유 프로세스 == 플래너) 하나로 정한다. 앱 상태(lifecycle)는 진단 줄에 기록만 하고 판정에
// 쓰지 않는다 — 현재 PID가 있고 꼴이 맞으면 언제나 runner `allow_backend_foreground`를 한 번 부른다. runner가 앞 창이 아니라고 하면
// `not_foreground`(check=runner, owner=runner 값)다. PID가 없거나 꼴이 틀리면 채널 호출 0(`no_process`). 아이템 시작은
// `foreground_start` 줄 → grant 줄 → 창 붙이기 → 세션 시작 순서 그대로이고, 학생 승인 직전 경로도 같은 함수라 앱 상태와 상관없이
// 한 번 부른다. runner는 채널 가짜, 앱 상태는 주입한 가짜, 시간은 위젯 시험의 가짜 시간이다(SchedulerBinding · 실제 시간 0).
import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _pid = 48213;
const _lease = '00000000-0000-4000-8000-0000000000f4';
const _target = 'mock-window';
const _first = InventoryScanProfile.ooparts;
const _channel = MethodChannel('ba_planner/window_dock');

class _Identity implements BackendProcessIdentityService {
  _Identity(this.currentBackendProcessId);

  @override
  int? currentBackendProcessId;
}

/// runner 응답 하나(정확 5키).
Map<String, dynamic> _wire({
  String code = 'granted',
  bool granted = true,
  String target = 'child',
  String owner = 'planner',
}) => {
  'code': code,
  'granted': granted,
  'target': target,
  'last_error': 0,
  'foreground_owner': owner,
};

String _line(
  String code, {
  String target = 'none',
  required String check,
  required String lifecycle,
  required String owner,
}) =>
    'foreground_grant code=$code target=$target last_error=0'
    ' check=$check lifecycle=$lifecycle owner=$owner';

/// 가짜 runner: 채널 `ba_planner/window_dock`의 호출을 [calls]에 남기고 [answer]로 답한다.
class _FakeRunner {
  _FakeRunner() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          order?.add('channel:${call.method}');
          return answer;
        });
  }

  final List<MethodCall> calls = [];
  List<String>? order;
  Map<String, dynamic> answer = _wire();

  List<String> get methods => [for (final call in calls) call.method];
}

Future<ForegroundGrantResult> _request(
  AppLifecycleState? lifecycle, {
  BackendProcessIdentityService? identity,
}) => requestBackendForeground(
  identity: identity ?? _Identity(_pid),
  grants: const WindowsForegroundGrantService(),
  lifecycle: lifecycle,
);

// ---- 아이템 시작 · 학생 승인(controller) ----

class _Service extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService, BackendProcessIdentityService {
  _Service(this.order);

  final List<String> order;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<ScannerSession> sessions = [];
  var _sequence = 0;

  @override
  int? currentBackendProcessId = _pid;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    order.add('start:${kind.name}');
    final session = ScannerSession(
      id: 'ifg4-${sessions.length + 1}',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
      inputPolicy: kind == ScannerKind.student
          ? scannerCooperativeInputPolicy
          : null,
    );
    sessions.add(session);
    return session;
  }

  @override
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  }) async {
    order.add('answer:${decision.wireName}');
    return ScannerInputReceipt.fromWire(const {
      'accepted': true,
      'state': 'arming',
      'reason': 'approved',
    });
  }

  void inputSectionRequired(ScannerSession session) => events.add(
    ScannerEvent.fromPayload({
      'session_id': session.id,
      'generation': session.generation,
      'sequence': ++_sequence,
      'scan_kind': 'student',
      'event_kind': 'input_section_required',
      'input_section': {
        'version': 1,
        'lease_id': _lease,
        'state': 'requested',
        'operation': 'panel_transaction',
        'reason': 'detail_required',
        'request_timeout_ms': 60000,
        'max_active_ms': 30000,
        'idle_ms': 500,
        'arming_timeout_ms': 5000,
      },
    }),
  );

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _Dock implements WindowDockService {
  _Dock(this.order);

  final List<String> order;

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    order.add('dock:$targetId');
    return const ScanDockPlacement(
      side: 'right',
      width: 375,
      height: 750,
      gameResized: false,
    );
  }

  @override
  Future<void> restore() async => order.add('restore');
}

class _Rig {
  _Rig() {
    runner = _FakeRunner()..order = order;
    service = _Service(order);
    // 권한 서비스는 기본값(runner 채널) 그대로 — 채널은 [runner]가 가짜로 받는다.
    controller = ScanSessionController(service: service)
      ..windowDockService = _Dock(order)
      ..plannerLifecycle = (() => lifecycle);
  }

  final List<String> order = [];
  late final _FakeRunner runner;
  late final _Service service;
  late final ScanSessionController controller;
  AppLifecycleState? lifecycle = AppLifecycleState.inactive;
  var _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
  }

  List<String> get foregroundLines => controller.diagnosticRecord
      .where((line) => line.startsWith('foreground_'))
      .toList();
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

Future<_Rig> _prepared(WidgetTester tester) async {
  final rig = _Rig();
  addTearDown(rig.service.dispose);
  addTearDown(rig.dispose);
  rig.controller.ensureStarted();
  await tester.pump();
  final profiles = await rig.service.listProfiles();
  unawaited(
    rig.controller.selectProfile(
      profiles.firstWhere(
        (profile) => profile.selected,
        orElse: () => profiles.first,
      ),
    ),
  );
  await tester.pump();
  rig.controller.chooseTarget(_target);
  await tester.pump();
  expect(rig.controller.canStart, isTrue);
  return rig;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  group('(a) XB 회귀: 앱 상태 inactive여도 runner가 정한다', () {
    test(
      'inactive + runner granted(owner=planner) → 채널 호출 1 · granted',
      () async {
        final runner = _FakeRunner();
        final result = await _request(AppLifecycleState.inactive);
        expect(runner.methods, ['allow_backend_foreground']);
        expect(runner.calls.single.arguments, {'pid': _pid});
        expect(result.code, ForegroundGrantCode.granted);
        expect(result.granted, isTrue);
        expect(result.check, ForegroundGrantCheck.runner);
        expect(result.lifecycle, AppLifecycleState.inactive);
        expect(result.owner, ForegroundOwner.planner);
        expect(
          result.diagnosticLine,
          _line(
            'granted',
            target: 'child',
            check: 'runner',
            lifecycle: 'inactive',
            owner: 'planner',
          ),
        );
        expect(result.diagnosticLine, isNot(contains('$_pid')));
      },
    );
  });

  group('(b) 앱 상태는 판정에 쓰지 않는다', () {
    test('resumed · hidden · paused · 모름(null) 모두 채널 호출 1 · granted', () async {
      for (final (lifecycle, name) in [
        (AppLifecycleState.resumed, 'resumed'),
        (AppLifecycleState.hidden, 'hidden'),
        (AppLifecycleState.paused, 'paused'),
        (null, 'unknown'),
      ]) {
        final runner = _FakeRunner();
        final result = await _request(lifecycle);
        expect(runner.methods, ['allow_backend_foreground'], reason: name);
        expect(result.code, ForegroundGrantCode.granted, reason: name);
        expect(
          result.diagnosticLine,
          _line(
            'granted',
            target: 'child',
            check: 'runner',
            lifecycle: name,
            owner: 'planner',
          ),
        );
      }
    });
  });

  group('(c) 다른 창이 정말 앞이면 runner가 거부한다', () {
    test(
      'runner not_foreground(owner=other · none) → not_foreground, check=runner',
      () async {
        for (final (owner, value) in [
          ('other', ForegroundOwner.other),
          ('none', ForegroundOwner.none),
        ]) {
          for (final lifecycle in [
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            final runner = _FakeRunner()
              ..answer = _wire(
                code: 'not_foreground',
                granted: false,
                target: 'none',
                owner: owner,
              );
            final result = await _request(lifecycle);
            expect(runner.methods, ['allow_backend_foreground'], reason: owner);
            expect(
              result.code,
              ForegroundGrantCode.notForeground,
              reason: owner,
            );
            expect(result.granted, isFalse);
            expect(result.called, isFalse);
            expect(result.check, ForegroundGrantCheck.runner);
            expect(result.owner, value);
            expect(
              result.diagnosticLine,
              _line(
                'not_foreground',
                check: 'runner',
                lifecycle: lifecycle.name,
                owner: owner,
              ),
            );
          }
        }
      },
    );
  });

  group('(d) PID 없음 · 꼴 오류는 채널 호출 0', () {
    test('no_process, check=none, owner=unknown', () async {
      for (final identity in <BackendProcessIdentityService?>[
        null,
        _Identity(null),
        _Identity(0),
        _Identity(-1),
        _Identity(foregroundGrantAnyProcess),
        _Identity(0x1FFFFFFFF),
      ]) {
        final runner = _FakeRunner();
        final result = await requestBackendForeground(
          identity: identity,
          grants: const WindowsForegroundGrantService(),
          lifecycle: AppLifecycleState.inactive,
        );
        expect(runner.calls, isEmpty, reason: '$identity');
        expect(result.code, ForegroundGrantCode.noProcess);
        expect(result.check, ForegroundGrantCheck.none);
        expect(
          result.diagnosticLine,
          _line(
            'no_process',
            check: 'none',
            lifecycle: 'inactive',
            owner: 'unknown',
          ),
        );
      }
    });
  });

  group('(e) controller: 앱 상태 inactive에서도 runner를 한 번 부른다', () {
    testWidgets(
      '아이템 시작: foreground_start → grant(check=runner) → dock → 세션 시작',
      (tester) async {
        final rig = await _prepared(tester);
        rig.controller
          ..selectKind(ScannerKind.inventory)
          ..selectInventoryScanProfile(_first);
        unawaited(rig.controller.start());
        await _settle(tester);
        expect(rig.order, [
          'channel:allow_backend_foreground',
          'dock:$_target',
          'start:inventory',
        ]);
        expect(rig.runner.calls.single.arguments, {'pid': _pid});
        expect(rig.foregroundLines, [
          'foreground_start lifecycle=inactive',
          _line(
            'granted',
            target: 'child',
            check: 'runner',
            lifecycle: 'inactive',
            owner: 'planner',
          ),
        ]);
        expect(rig.controller.stage, ScanSessionStage.running);
        expect(
          rig.controller.diagnosticRecord.join('\n'),
          isNot(contains('$_pid')),
        );
      },
    );

    testWidgets('아이템 시작: runner not_foreground(owner=other)여도 세션은 시작한다', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      rig.runner.answer = _wire(
        code: 'not_foreground',
        granted: false,
        target: 'none',
        owner: 'other',
      );
      rig.controller
        ..selectKind(ScannerKind.inventory)
        ..selectInventoryScanProfile(_first);
      unawaited(rig.controller.start());
      await _settle(tester);
      expect(rig.order, [
        'channel:allow_backend_foreground',
        'dock:$_target',
        'start:inventory',
      ]);
      expect(
        rig.foregroundLines.last,
        _line(
          'not_foreground',
          check: 'runner',
          lifecycle: 'inactive',
          owner: 'other',
        ),
      );
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    testWidgets('학생 승인 직전: inactive에서도 채널 호출 1 → answer', (tester) async {
      final rig = await _prepared(tester);
      rig.controller.selectKind(
        ScannerKind.student,
        studentScanMode: StudentScanMode.single,
      );
      unawaited(rig.controller.start());
      await _settle(tester);
      expect(rig.order, ['start:student']);
      final session = rig.service.sessions.single;
      rig.service.inputSectionRequired(session);
      await _settle(tester);
      unawaited(rig.controller.approveInputSection());
      await _settle(tester);
      expect(rig.order, [
        'start:student',
        'channel:allow_backend_foreground',
        'answer:approve',
      ]);
      expect(rig.runner.calls.single.arguments, {'pid': _pid});
      expect(rig.foregroundLines, [
        _line(
          'granted',
          target: 'child',
          check: 'runner',
          lifecycle: 'inactive',
          owner: 'planner',
        ),
      ]);
      expect(
        rig.controller.inputSectionForegroundGrant?.check,
        ForegroundGrantCheck.runner,
      );
    });
  });
}
