// IFG3(XB IFG2 실기 2026-11-07 18:44, CF 18:48): 전경 권한 진단 줄에 거부 위치(`check`) · 그 순간 앱 상태(`lifecycle`) · 앞 창
// 분류(`owner`)를 붙인다. `fromWire`는 새 key를 포함해 정확히 맞아야 하고 `foreground_owner`는 닫힌 집합만 본다(code와의 정합은
// 보지 않는다, 사용자 결정). 아이템 시작은 `foreground_start` 줄을 grant 줄보다 먼저 남긴다. IFG4(사용자 결정 2026-11-07): 앱 사전
// 검사 · 읽기 전용 조회는 없어졌다 — 앞 창 판정은 runner 하나이고 `check`는 `runner` · `none`뿐이다(회귀는
// `ifg4_runner_foreground_decision_test.dart`). 앱 상태는 주입한 가짜이고, 시간은 위젯 시험의 가짜 시간이다(실제 시간 대기 0).
import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _pid = 48213;
const _target = 'mock-window';
const _first = InventoryScanProfile.ooparts;
const _second = InventoryScanProfile.techNotes;

class _Identity implements BackendProcessIdentityService {
  _Identity(this.currentBackendProcessId);

  @override
  int? currentBackendProcessId;
}

/// 가짜 runner: 권한 호출(`grant`)을 [calls]에 남긴다.
class _Runner implements ForegroundGrantService {
  final List<String> calls = [];
  Future<ForegroundGrantResult> Function(int pid) answer = (_) async =>
      const ForegroundGrantResult(
        ForegroundGrantCode.granted,
        target: ForegroundGrantTarget.child,
        check: ForegroundGrantCheck.runner,
        owner: ForegroundOwner.planner,
      );

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) {
    calls.add('grant');
    return answer(pid);
  }
}

/// runner가 앞 창이 아니라고 답한 결과(앞 창 분류 [owner]).
ForegroundGrantResult _notForeground(ForegroundOwner owner) =>
    ForegroundGrantResult(
      ForegroundGrantCode.notForeground,
      check: ForegroundGrantCheck.runner,
      owner: owner,
    );

Map<String, dynamic> _wire({
  String code = 'granted',
  bool granted = true,
  String target = 'child',
  Object? owner = 'planner',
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

/// runner 채널을 가짜로 두고 받은 메서드 호출을 남긴다.
List<MethodCall> _mockChannel(
  Future<Object?> Function(MethodCall call) handler,
) {
  final calls = <MethodCall>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('ba_planner/window_dock'), (
        call,
      ) async {
        calls.add(call);
        return handler(call);
      });
  return calls;
}

// ---- 아이템 시작(controller) ----

class _Service extends MockAppService
    with F3dScannedHistory
    implements BackendProcessIdentityService {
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
      id: 'ifg3-${sessions.length + 1}',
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

  void terminal(ScannerSession session) => events.add(
    ScannerEvent(
      sessionId: session.id,
      generation: session.generation,
      sequence: ++_sequence,
      kind: session.kind,
      eventKind: ScannerEventKind.terminal,
      payload: const {'outcome': 'completed'},
    ),
  );

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

/// [_Runner]의 호출도 같은 순서 기록에 남기는 가짜.
class _OrderedRunner extends _Runner {
  _OrderedRunner(this.order);

  final List<String> order;

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) {
    order.add('grant');
    return super.allowBackendForeground(pid);
  }
}

class _Rig {
  _Rig() {
    service = _Service(order);
    runner = _OrderedRunner(order);
    controller = ScanSessionController(service: service)
      ..foregroundGrantService = runner
      ..plannerLifecycle = (() {
        lifecycleReads += 1;
        return lifecycles.isEmpty ? lifecycle : lifecycles.removeAt(0);
      });
  }

  final List<String> order = [];
  late final _Service service;
  late final _OrderedRunner runner;
  late final ScanSessionController controller;
  AppLifecycleState? lifecycle = AppLifecycleState.resumed;

  /// 앞에서부터 한 번씩 쓰고, 비면 [lifecycle].
  final List<AppLifecycleState?> lifecycles = [];
  var lifecycleReads = 0;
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
        .setMockMethodCallHandler(
          const MethodChannel('ba_planner/window_dock'),
          null,
        ),
  );

  group('(a) 앱 사전 검사 없음(IFG4): 앱 상태와 상관없이 runner가 정한다', () {
    test('inactive여도 권한 호출 한 번, check=runner · 가짜 앱 상태 · runner 값', () async {
      for (final (owner, name) in [
        (ForegroundOwner.other, 'other'),
        (ForegroundOwner.none, 'none'),
      ]) {
        final runner = _Runner()..answer = (_) async => _notForeground(owner);
        final result = await requestBackendForeground(
          identity: _Identity(_pid),
          grants: runner,
          lifecycle: AppLifecycleState.inactive,
        );
        expect(runner.calls, ['grant']);
        expect(
          result,
          ForegroundGrantResult(
            ForegroundGrantCode.notForeground,
            check: ForegroundGrantCheck.runner,
            lifecycle: AppLifecycleState.inactive,
            owner: owner,
          ),
        );
        expect(
          result.diagnosticLine,
          _line(
            'not_foreground',
            check: 'runner',
            lifecycle: 'inactive',
            owner: name,
          ),
        );
        expect(result.diagnosticLine, isNot(contains('$_pid')));
      }
    });

    test('runner 채널: 권한 메서드 한 번, 읽기 전용 foreground_owner는 부르지 않는다', () async {
      final calls = _mockChannel(
        (call) async => _wire(
          code: 'not_foreground',
          granted: false,
          target: 'none',
          owner: 'other',
        ),
      );
      final result = await requestBackendForeground(
        identity: _Identity(_pid),
        grants: const WindowsForegroundGrantService(),
        lifecycle: AppLifecycleState.hidden,
      );
      expect(calls.map((call) => call.method), ['allow_backend_foreground']);
      expect(
        result.diagnosticLine,
        _line(
          'not_foreground',
          check: 'runner',
          lifecycle: 'hidden',
          owner: 'other',
        ),
      );
    });
  });

  group('(b) runner 응답', () {
    test('check=runner, owner는 응답 값, 조회 메서드 호출 0', () async {
      for (final (code, granted, target, owner) in [
        ('granted', true, 'child', 'planner'),
        ('not_foreground', false, 'none', 'other'),
        ('not_foreground', false, 'none', 'none'),
        ('not_child', false, 'none', 'planner'),
      ]) {
        final calls = _mockChannel(
          (call) async =>
              _wire(code: code, granted: granted, target: target, owner: owner),
        );
        final result = await requestBackendForeground(
          identity: _Identity(_pid),
          grants: const WindowsForegroundGrantService(),
          lifecycle: AppLifecycleState.resumed,
        );
        expect(calls.map((call) => call.method), ['allow_backend_foreground']);
        expect(result.check, ForegroundGrantCheck.runner);
        expect(
          result.diagnosticLine,
          _line(
            code,
            target: target,
            check: 'runner',
            lifecycle: 'resumed',
            owner: owner,
          ),
        );
      }
    });

    test('가짜 runner 답에도 check=runner와 앱 상태를 붙이고 owner는 그대로다', () async {
      final runner = _Runner()
        ..answer = (_) async => const ForegroundGrantResult(
          ForegroundGrantCode.allowFailed,
          target: ForegroundGrantTarget.child,
          lastError: 5,
          owner: ForegroundOwner.other,
        );
      final result = await requestBackendForeground(
        identity: _Identity(_pid),
        grants: runner,
        lifecycle: AppLifecycleState.resumed,
      );
      expect(runner.calls, ['grant']);
      expect(
        result.diagnosticLine,
        'foreground_grant code=allow_failed target=child last_error=5'
        ' check=runner lifecycle=resumed owner=other',
      );
    });
  });

  group('(c) 그 밖 결과는 check=none, 조회 0', () {
    test('no_process · unavailable · invalid_response', () async {
      for (final (identity, error, code) in [
        (_Identity(null), null, 'no_process'),
        (null, null, 'no_process'),
        (_Identity(_pid), PlatformException(code: 'boom'), 'unavailable'),
        (_Identity(_pid), MissingPluginException('none'), 'unavailable'),
        (_Identity(_pid), const FormatException('bad'), 'invalid_response'),
      ]) {
        final runner = _Runner();
        if (error != null) runner.answer = (_) async => throw error;
        final result = await requestBackendForeground(
          identity: identity,
          grants: runner,
          lifecycle: AppLifecycleState.resumed,
        );
        expect(runner.calls, error == null ? isEmpty : ['grant']);
        expect(
          result.diagnosticLine,
          _line(code, check: 'none', lifecycle: 'resumed', owner: 'unknown'),
        );
      }
    });

    testWidgets('timeout(가짜 시간)', (tester) async {
      final never = Completer<ForegroundGrantResult>();
      final runner = _Runner()..answer = (_) => never.future;
      ForegroundGrantResult? result;
      unawaited(
        requestBackendForeground(
          identity: _Identity(_pid),
          grants: runner,
          lifecycle: AppLifecycleState.resumed,
        ).then((value) => result = value),
      );
      await tester.pump(foregroundGrantTimeout);
      expect(runner.calls, ['grant']);
      expect(
        result?.diagnosticLine,
        _line('timeout', check: 'none', lifecycle: 'resumed', owner: 'unknown'),
      );
    });
  });

  group('(d) fromWire는 새 key를 포함해 정확하다', () {
    test('닫힌 집합 planner · other · none을 받는다', () {
      for (final (name, owner) in [
        ('planner', ForegroundOwner.planner),
        ('other', ForegroundOwner.other),
        ('none', ForegroundOwner.none),
      ]) {
        final result = ForegroundGrantResult.fromWire(_wire(owner: name));
        expect(result.owner, owner);
        expect(result.check, ForegroundGrantCheck.runner);
        expect(result.lifecycle, isNull);
      }
      // code와의 정합은 보지 않는다(사용자 결정): granted인데 other여도 받아 그대로 남긴다.
      expect(
        ForegroundGrantResult.fromWire(_wire(owner: 'other')).owner,
        ForegroundOwner.other,
      );
    });

    test('새 key 빠짐 · 남는 key · 닫힌 집합 밖 값은 FormatException', () {
      final bad = <Map<String, dynamic>>[
        {..._wire()}..remove('foreground_owner'),
        {..._wire(), 'pid': _pid},
        {..._wire(), 'check': 'runner'},
        _wire(owner: 'unknown'),
        _wire(owner: 'PLANNER'),
        _wire(owner: ''),
        _wire(owner: null),
        _wire(owner: 1),
        _wire(owner: true),
      ];
      for (final wire in bad) {
        expect(
          () => ForegroundGrantResult.fromWire(wire),
          throwsFormatException,
          reason: '$wire',
        );
      }
    });

    test('runner 채널 응답이 어긋나면 invalid_response(check=none)', () async {
      for (final wire in [
        {..._wire(), 'pid': _pid},
        {..._wire()}..remove('foreground_owner'),
        _wire(owner: 'unknown'),
      ]) {
        _mockChannel((call) async => wire);
        final result = await requestBackendForeground(
          identity: _Identity(_pid),
          grants: const WindowsForegroundGrantService(),
          lifecycle: AppLifecycleState.resumed,
        );
        expect(
          result.code,
          ForegroundGrantCode.invalidResponse,
          reason: '$wire',
        );
        expect(result.check, ForegroundGrantCheck.none);
        expect(result.owner, ForegroundOwner.unknown);
      }
    });

    test('== · hashCode는 새 필드까지 본다', () {
      const base = ForegroundGrantResult(
        ForegroundGrantCode.notForeground,
        check: ForegroundGrantCheck.runner,
        lifecycle: AppLifecycleState.inactive,
        owner: ForegroundOwner.other,
      );
      const same = ForegroundGrantResult(
        ForegroundGrantCode.notForeground,
        check: ForegroundGrantCheck.runner,
        lifecycle: AppLifecycleState.inactive,
        owner: ForegroundOwner.other,
      );
      expect(base, same);
      expect(base.hashCode, same.hashCode);
      for (final different in const [
        ForegroundGrantResult(
          ForegroundGrantCode.notForeground,
          lifecycle: AppLifecycleState.inactive,
          owner: ForegroundOwner.other,
        ),
        ForegroundGrantResult(
          ForegroundGrantCode.notForeground,
          check: ForegroundGrantCheck.runner,
          owner: ForegroundOwner.other,
        ),
        ForegroundGrantResult(
          ForegroundGrantCode.notForeground,
          check: ForegroundGrantCheck.runner,
          lifecycle: AppLifecycleState.inactive,
        ),
      ]) {
        expect(base == different, isFalse, reason: '$different');
      }
    });
  });

  group('(e) 아이템 시작의 foreground_start', () {
    testWidgets('grant 줄보다 먼저, 버튼 시점 앱 상태, 세션마다 한 번', (tester) async {
      final rig = await _prepared(tester);
      // 시작 줄과 grant 줄이 각각 자기 시점 값을 읽는지 보려고 처음 두 번만 다른 값을 준다.
      rig.lifecycles.addAll([
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      unawaited(rig.controller.startItemQueue(const [_first, _second]));
      await _settle(tester);
      rig.service.terminal(rig.service.sessions.last);
      await _settle(tester);
      expect(rig.order, [
        'grant',
        'start:inventory',
        'grant',
        'start:inventory',
      ]);
      final granted = _line(
        'granted',
        target: 'child',
        check: 'runner',
        lifecycle: 'resumed',
        owner: 'planner',
      );
      expect(rig.foregroundLines, [
        'foreground_start lifecycle=inactive',
        granted,
        'foreground_start lifecycle=resumed',
        granted,
      ]);
      expect(rig.lifecycleReads, 4);
      expect(
        rig.controller.diagnosticRecord.join('\n'),
        isNot(contains('$_pid')),
      );
    });

    testWidgets(
      'runner 거부(not_foreground · owner=other): 권한 호출 한 번, 세션은 시작한다',
      (tester) async {
        final rig = await _prepared(tester);
        rig
          ..lifecycle = AppLifecycleState.inactive
          ..runner.answer = (_) async => _notForeground(ForegroundOwner.other);
        rig.controller
          ..selectKind(ScannerKind.inventory)
          ..selectInventoryScanProfile(_first);
        unawaited(rig.controller.start());
        await _settle(tester);
        expect(rig.order, ['grant', 'start:inventory']);
        expect(rig.foregroundLines, [
          'foreground_start lifecycle=inactive',
          _line(
            'not_foreground',
            check: 'runner',
            lifecycle: 'inactive',
            owner: 'other',
          ),
        ]);
        expect(rig.controller.stage, ScanSessionStage.running);
      },
    );

    testWidgets('앱 상태를 모르면 lifecycle=unknown', (tester) async {
      final rig = await _prepared(tester);
      rig.lifecycle = null;
      rig.controller
        ..selectKind(ScannerKind.inventory)
        ..selectInventoryScanProfile(_first);
      unawaited(rig.controller.start());
      await _settle(tester);
      expect(rig.foregroundLines.first, 'foreground_start lifecycle=unknown');
      expect(rig.foregroundLines.last, contains(' lifecycle=unknown '));
    });

    testWidgets('학생 · 전술 로비 시작은 foreground_start 0 · grant 0', (tester) async {
      for (final kind in [ScannerKind.student, ScannerKind.tacticalLobby]) {
        final rig = await _prepared(tester);
        if (kind == ScannerKind.student) {
          rig.controller.selectKind(
            kind,
            studentScanMode: StudentScanMode.single,
          );
        } else {
          rig.controller.selectKind(kind);
        }
        unawaited(rig.controller.start());
        await _settle(tester);
        expect(rig.order, ['start:${kind.name}'], reason: kind.name);
        expect(rig.foregroundLines, isEmpty, reason: kind.name);
        expect(rig.lifecycleReads, 0, reason: kind.name);
        rig.dispose();
      }
    });
  });
}
