// SF1 ③(XB 실기 2026-11-04 01:57): 승인 직전 전경 권한 — runner 채널 인자 · strict 응답, 호출 규칙(PID 없음 · `ASFW_ANY` ·
// 0이면 채널 호출 0, 비전경은 runner가 거부(IFG4), 채널 실패 · 시간 초과는 결과 코드), 현재 자식 PID 추적(끝난 · 재시작 전
// 프로세스 PID 0). 시간 초과는 위젯 시험의 가짜 시간으로 본다(실제 시간 대기 0).
import 'dart:async';
import 'dart:io' show ProcessSignal;

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Handle implements BackendProcessHandle {
  _Handle(this.pid);

  final int pid;
  final Completer<int> exit = Completer<int>();

  @override
  Stream<String> get stdoutLines => const Stream.empty();

  @override
  Stream<String> get stderrLines => const Stream.empty();

  @override
  Future<int> get exitCode => exit.future;

  @override
  void writeLine(String line) {}

  @override
  Future<void> closeInput() async {}

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

class _Identity implements BackendProcessIdentityService {
  _Identity(this.currentBackendProcessId);

  @override
  int? currentBackendProcessId;
}

/// 부른 PID를 남기고 [answer]로 답하는 가짜 runner.
class _Grants implements ForegroundGrantService {
  _Grants(this.answer);

  final Future<ForegroundGrantResult> Function(int pid) answer;
  final List<int> pids = [];

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) {
    pids.add(pid);
    return answer(pid);
  }
}

const _granted = ForegroundGrantResult(
  ForegroundGrantCode.granted,
  target: ForegroundGrantTarget.child,
);

/// IFG3: runner 응답을 해독한 결과(거부 위치 runner · 앞 창 분류 planner).
const _grantedFromRunner = ForegroundGrantResult(
  ForegroundGrantCode.granted,
  target: ForegroundGrantTarget.child,
  check: ForegroundGrantCheck.runner,
  owner: ForegroundOwner.planner,
);

Map<String, dynamic> _wire({
  String code = 'granted',
  bool granted = true,
  String target = 'child',
  int lastError = 0,
}) => {
  'code': code,
  'granted': granted,
  'target': target,
  'last_error': lastError,
  'foreground_owner': 'planner',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ba_planner/window_dock');

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  group('runner 채널', () {
    test('메서드 이름 · 인자는 정확히 {pid} 하나, 응답 5키를 해독한다', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return _wire();
          });
      final result = await const WindowsForegroundGrantService()
          .allowBackendForeground(4242);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'allow_backend_foreground');
      expect(calls.single.arguments, {'pid': 4242});
      expect(result, _grantedFromRunner);
      expect(result.called, isTrue);
      expect(
        result.diagnosticLine,
        'foreground_grant code=granted target=child last_error=0'
        ' check=runner lifecycle=unknown owner=planner',
      );
      expect(result.diagnosticLine, isNot(contains('4242')));
    });

    test('runner 코드 8개 · 대상 · 오류 번호를 strict하게 받는다', () {
      expect(
        ForegroundGrantResult.fromWire(
          _wire(code: 'allow_failed', granted: false, lastError: 5),
        ),
        const ForegroundGrantResult(
          ForegroundGrantCode.allowFailed,
          target: ForegroundGrantTarget.child,
          lastError: 5,
          check: ForegroundGrantCheck.runner,
          owner: ForegroundOwner.planner,
        ),
      );
      expect(
        ForegroundGrantResult.fromWire(_wire(target: 'self')).target,
        ForegroundGrantTarget.self,
      );
      for (final code in ForegroundGrantCode.values.where(
        (item) =>
            item.runner &&
            item != ForegroundGrantCode.granted &&
            item != ForegroundGrantCode.allowFailed,
      )) {
        final result = ForegroundGrantResult.fromWire(
          _wire(code: code.wireName, granted: false, target: 'none'),
        );
        expect(result.code, code);
        expect(result.called, isFalse);
      }
    });

    test('응답 꼴이 어긋나면 FormatException', () {
      final bad = <Map<String, dynamic>?>[
        null,
        {},
        {..._wire(), 'pid': 4242},
        {'code': 'granted', 'granted': true, 'target': 'child'},
        _wire(code: 'no_process', granted: false, target: 'none'),
        _wire(code: 'timeout', granted: false, target: 'none'),
        _wire(code: 'GRANTED'),
        _wire(granted: false),
        _wire(code: 'not_child', granted: true, target: 'none'),
        _wire(target: 'none'),
        _wire(code: 'not_child', granted: false, target: 'child'),
        _wire(target: 'any'),
        _wire(lastError: 5),
        _wire(code: 'allow_failed', granted: false, lastError: -1),
        _wire(code: 'allow_failed', granted: false, lastError: 0x100000000),
        {..._wire(), 'last_error': 1.0},
        {..._wire(), 'granted': 'true'},
      ];
      for (final wire in bad) {
        expect(
          () => ForegroundGrantResult.fromWire(wire),
          throwsFormatException,
          reason: '$wire',
        );
      }
    });
  });

  group('호출 규칙', () {
    test('지금 PID 하나에만, PID가 있을 때만 채널을 부른다(전경 판정은 runner)', () async {
      final grants = _Grants((_) async => _granted);
      expect(
        await requestBackendForeground(
          identity: _Identity(4242),
          grants: grants,
        ),
        const ForegroundGrantResult(
          ForegroundGrantCode.granted,
          target: ForegroundGrantTarget.child,
          check: ForegroundGrantCheck.runner,
        ),
      );
      expect(grants.pids, [4242]);

      // IFG4: 앞 창이 아니면 runner가 거부한다(채널은 한 번 갔고 권한 호출은 0).
      final refused = _Grants(
        (_) async => const ForegroundGrantResult(
          ForegroundGrantCode.notForeground,
          owner: ForegroundOwner.other,
        ),
      );
      final notForeground = await requestBackendForeground(
        identity: _Identity(4242),
        grants: refused,
      );
      expect(notForeground.code, ForegroundGrantCode.notForeground);
      expect(notForeground.called, isFalse);
      expect(refused.pids, [4242]);

      for (final (identity, code) in [
        (_Identity(null), ForegroundGrantCode.noProcess),
        (null, ForegroundGrantCode.noProcess),
        (_Identity(0), ForegroundGrantCode.noProcess),
        (_Identity(-1), ForegroundGrantCode.noProcess),
        (_Identity(foregroundGrantAnyProcess), ForegroundGrantCode.noProcess),
        (_Identity(0x1FFFFFFFF), ForegroundGrantCode.noProcess),
      ]) {
        final result = await requestBackendForeground(
          identity: identity,
          grants: grants,
        );
        expect(result.code, code);
        expect(result.called, isFalse);
      }
      // ASFW_ANY · 다른 PID는 한 번도 가지 않았다.
      expect(grants.pids, [4242]);
      expect(isValidForegroundGrantPid(foregroundGrantAnyProcess), isFalse);
    });

    test('채널 오류 · 응답 꼴 오류는 던지지 않고 결과 코드다', () async {
      for (final (error, code) in [
        (PlatformException(code: 'boom'), ForegroundGrantCode.unavailable),
        (MissingPluginException('none'), ForegroundGrantCode.unavailable),
        (const FormatException('bad'), ForegroundGrantCode.invalidResponse),
      ]) {
        final grants = _Grants((_) async => throw error);
        final result = await requestBackendForeground(
          identity: _Identity(4242),
          grants: grants,
        );
        expect(result.code, code);
        expect(grants.pids, [4242]);
      }
    });

    testWidgets('1초 안에 답이 없으면 timeout(가짜 시간)', (tester) async {
      final never = Completer<ForegroundGrantResult>();
      final grants = _Grants((_) => never.future);
      ForegroundGrantResult? result;
      unawaited(
        requestBackendForeground(
          identity: _Identity(4242),
          grants: grants,
        ).then((value) => result = value),
      );
      await tester.pump(const Duration(milliseconds: 999));
      expect(result, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(result?.code, ForegroundGrantCode.timeout);
      expect(grants.pids, [4242]);
    });
  });

  group('현재 자식 PID 추적', () {
    test('시작한 handle의 PID → 끝나면 잊는다 · 재시작 뒤 옛 PID는 돌아오지 않는다', () async {
      final tracker = BackendPidTracker(
        pidOf: (handle) => (handle as _Handle).pid,
      );
      expect(tracker.pid, isNull);
      final first = _Handle(1000);
      expect(await tracker.track(Future.value(first)), same(first));
      expect(tracker.pid, 1000);

      // 재시작: 새 프로세스가 먼저 시작되고 옛 프로세스가 늦게 끝나도 새 PID가 남는다.
      final second = _Handle(2000);
      await tracker.track(Future.value(second));
      expect(tracker.pid, 2000);
      first.exit.complete(0);
      await Future<void>.delayed(Duration.zero);
      expect(tracker.pid, 2000);

      second.exit.complete(1);
      await Future<void>.delayed(Duration.zero);
      expect(tracker.pid, isNull);

      // 끝난 프로세스 오류 종료도 잊는다.
      final third = _Handle(3000);
      await tracker.track(Future.value(third));
      third.exit.completeError(StateError('gone'));
      await Future<void>.delayed(Duration.zero);
      expect(tracker.pid, isNull);
    });

    test('PID 꼴이 아니면(0 · ASFW_ANY · 가짜 handle 기본) 기억하지 않는다', () async {
      for (final pid in [0, -5, foregroundGrantAnyProcess]) {
        final tracker = BackendPidTracker(
          pidOf: (handle) => (handle as _Handle).pid,
        );
        await tracker.track(Future.value(_Handle(pid)));
        expect(tracker.pid, isNull, reason: '$pid');
      }
      final tracker = BackendPidTracker();
      await tracker.track(Future.value(_Handle(4242)));
      expect(tracker.pid, isNull, reason: 'fake handle is not a real process');
    });

    test('ProcessAppService는 연결됨일 때만 PID를 낸다', () async {
      final tracker = BackendPidTracker(
        pidOf: (handle) => (handle as _Handle).pid,
      );
      await tracker.track(Future.value(_Handle(4242)));
      final service = ProcessAppService(
        PlanningProtocolClient(() async => _Handle(1)),
        backendPids: tracker,
      );
      addTearDown(service.dispose);
      expect(tracker.pid, 4242);
      expect(service.currentBackendProcessId, isNull);
      final plain = ProcessAppService(
        PlanningProtocolClient(() async => _Handle(1)),
      );
      addTearDown(plain.dispose);
      expect(plain.currentBackendProcessId, isNull);
    });
  });
}
