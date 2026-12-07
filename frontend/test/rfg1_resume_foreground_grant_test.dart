// RFG1(XB ISD1 재실기 2026-11-09 15:16 · 15:19, 사용자 결정 2026-11-09): 아이템 세션 일시정지 → 이어서에서 `resumeScannerSession`
// 직전에 전경 권한을 한 번 요청한다. 시작 앞 요청과 같은 규칙이다 — 결과와 상관없이 이어 가고, 예외면 `unavailable` 진단 줄을 남긴다.
// 학생 · 전술 로비의 이어서는 요청하지 않는다. 요청을 기다린 뒤 dispose · 세션 동일성 · 진행 중 · 일시정지를 다시 확인해 하나라도
// 아니면 이어서를 보내지 않고, `_controlBusy`는 요청보다 먼저 켜서 이중 누름을 막는다. 시간은 위젯 시험의 가짜 시간이다(실제 시간
// 대기 0). 가짜 runner · 가짜 scanner가 같은 순서 기록([_Rig.order])에 남긴다.
import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _pid = 51307;
const _target = 'mock-window';
const _first = InventoryScanProfile.ooparts;
const _second = InventoryScanProfile.techNotes;

const _granted = ForegroundGrantResult(
  ForegroundGrantCode.granted,
  target: ForegroundGrantTarget.child,
);

/// runner가 앞 창이 아니라고 답한 결과(다른 프로세스가 앞).
const _notForeground = ForegroundGrantResult(
  ForegroundGrantCode.notForeground,
  owner: ForegroundOwner.other,
);

/// 세션 시작 · 일시정지 · 이어서를 [order]에 남긴다. 이벤트는 시험이 직접 낸다.
class _Service extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService, BackendProcessIdentityService {
  _Service(this.order);

  final List<String> order;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<ScannerSession> sessions = [];
  var resumes = 0;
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
    order.add(
      inventoryScanProfile == null
          ? 'start:${kind.name}'
          : 'start:${kind.name}:${inventoryScanProfile.wireName}',
    );
    final session = ScannerSession(
      id: 'rfg1-${sessions.length + 1}',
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
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async {
    order.add('pause');
    return const ScannerSessionControl(
      accepted: true,
      controlState: ScannerControlState.pauseRequested,
      reason: ScannerPauseReason.user,
    );
  }

  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async {
    order.add('resume');
    resumes += 1;
    return const ScannerSessionControl(
      accepted: true,
      controlState: ScannerControlState.running,
    );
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

  void _emit(
    ScannerSession session,
    ScannerEventKind kind,
    Map<String, dynamic> payload,
  ) => events.add(
    ScannerEvent(
      sessionId: session.id,
      generation: session.generation,
      sequence: ++_sequence,
      kind: session.kind,
      eventKind: kind,
      payload: payload,
    ),
  );

  void paused(ScannerSession session) =>
      _emit(session, ScannerEventKind.paused, {'reason': 'user'});

  void resumed(ScannerSession session) =>
      _emit(session, ScannerEventKind.resumed, {'reason': null});

  void terminal(ScannerSession session, String outcome) =>
      _emit(session, ScannerEventKind.terminal, {'outcome': outcome});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _Grants implements ForegroundGrantService {
  _Grants(this.order);

  final List<String> order;
  final List<int> pids = [];
  Future<ForegroundGrantResult> Function(int pid) answer = (_) async =>
      _granted;

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) {
    pids.add(pid);
    order.add('grant');
    return answer(pid);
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
    service = _Service(order);
    grants = _Grants(order);
    controller = ScanSessionController(service: service)
      ..windowDockService = _Dock(order)
      ..foregroundGrantService = grants
      ..plannerLifecycle = (() => AppLifecycleState.resumed)
      ..onCompanionChanged = companions.add;
  }

  final List<String> order = [];
  final List<ScanCompanionState?> companions = [];
  late final _Service service;
  late final _Grants grants;
  late final ScanSessionController controller;
  var _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
  }

  List<String> get grantLines => controller.diagnosticRecord
      .where((line) => line.startsWith('foreground_grant '))
      .toList();

  /// 일시정지에 이른 뒤의 기록만 보려고 순서 기록 · PID 기록을 비운다.
  void clearCalls() {
    order.clear();
    grants.pids.clear();
  }
}

String _line(
  String code, {
  String target = 'none',
  String check = 'none',
  String lifecycle = 'resumed',
  String owner = 'unknown',
}) =>
    'foreground_grant code=$code target=$target last_error=0'
    ' check=$check lifecycle=$lifecycle owner=$owner';

final _grantedLine = _line('granted', target: 'child', check: 'runner');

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

/// 일시정지 요청 → `paused` 이벤트로 일시정지에 이르게 하고 순서 기록을 비운다.
Future<void> _pause(WidgetTester tester, _Rig rig) async {
  unawaited(rig.controller.pause());
  await _settle(tester);
  rig.service.paused(rig.service.sessions.last);
  await _settle(tester);
  expect(rig.controller.stage, ScanSessionStage.running);
  expect(rig.controller.control, ScannerControlState.paused);
  expect(rig.controller.controlBusy, isFalse);
  rig.clearCalls();
}

/// 아이템 큐([profiles])를 시작해 첫 세션을 일시정지에 둔다.
Future<_Rig> _pausedItem(
  WidgetTester tester, {
  List<InventoryScanProfile> profiles = const [_first],
}) async {
  final rig = await _prepared(tester);
  unawaited(rig.controller.startItemQueue(profiles));
  await _settle(tester);
  expect(rig.order, [
    'grant',
    'dock:$_target',
    'start:inventory:${profiles.first.wireName}',
  ]);
  await _pause(tester, rig);
  return rig;
}

/// 학생(single) · 전술 로비 세션을 시작해 일시정지에 둔다.
Future<_Rig> _pausedOther(WidgetTester tester, ScannerKind kind) async {
  final rig = await _prepared(tester);
  if (kind == ScannerKind.student) {
    rig.controller.selectKind(kind, studentScanMode: StudentScanMode.single);
  } else {
    rig.controller.selectKind(kind);
  }
  unawaited(rig.controller.start());
  await _settle(tester);
  expect(rig.order, ['start:${kind.name}']);
  await _pause(tester, rig);
  return rig;
}

void main() {
  group('① 아이템 세션 이어서', () {
    testWidgets('전경 채널 호출 1회가 resumeScannerSession보다 먼저, 지금 PID 하나', (
      tester,
    ) async {
      final rig = await _pausedItem(tester);
      final before = rig.grantLines.length;
      unawaited(rig.controller.resume());
      await _settle(tester);
      expect(rig.order, ['grant', 'resume']);
      expect(rig.grants.pids, [_pid]);
      expect(rig.service.resumes, 1);
      expect(rig.grantLines.skip(before), [_grantedLine]);
      expect(rig.controller.controlBusy, isFalse);
      expect(rig.controller.sessionError, isNull);
      expect(
        rig.controller.diagnosticRecord.join('\n'),
        isNot(contains('$_pid')),
      );
      // 진행으로의 전환은 지금처럼 `resumed` 이벤트만 따른다.
      expect(rig.controller.control, ScannerControlState.paused);
      rig.service.resumed(rig.service.sessions.last);
      await _settle(tester);
      expect(rig.controller.control, ScannerControlState.running);
    });

    testWidgets('grant 답이 올 때까지 resumeScannerSession을 보내지 않는다', (tester) async {
      final rig = await _pausedItem(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      unawaited(rig.controller.resume());
      await _settle(tester);
      expect(rig.order, ['grant']);
      expect(rig.controller.controlBusy, isTrue);
      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, ['grant', 'resume']);
      expect(rig.controller.controlBusy, isFalse);
    });

    testWidgets('큐 둘째 종류의 일시정지 · 이어서도 같다', (tester) async {
      final rig = await _pausedItem(tester, profiles: const [_first, _second]);
      rig.service.resumed(rig.service.sessions.last);
      rig.service.terminal(rig.service.sessions.last, 'completed');
      await _settle(tester);
      expect(rig.order, ['grant', 'start:inventory:${_second.wireName}']);
      await _pause(tester, rig);
      unawaited(rig.controller.resume());
      await _settle(tester);
      expect(rig.order, ['grant', 'resume']);
      expect(rig.service.resumes, 1);
    });
  });

  group('② 결과와 상관없이 이어서를 보낸다', () {
    final cases =
        <(String, Future<ForegroundGrantResult> Function(int pid), String)>[
          (
            'not_foreground',
            (_) async => _notForeground,
            _line('not_foreground', check: 'runner', owner: 'other'),
          ),
          (
            'unavailable(채널 오류)',
            (_) async => throw PlatformException(code: 'boom'),
            _line('unavailable'),
          ),
          (
            'unavailable(채널 없음)',
            (_) async => throw MissingPluginException('none'),
            _line('unavailable'),
          ),
          (
            '예외(예상 밖 오류)',
            (_) async => throw StateError('unexpected'),
            // 시작 앞 경로와 같은 `catch (_)` 줄 — helper가 결과를 내지 못해 앱 상태를 모른다.
            _line('unavailable', lifecycle: 'unknown'),
          ),
        ];
    for (final (name, answer, line) in cases) {
      testWidgets(name, (tester) async {
        final rig = await _pausedItem(tester);
        final before = rig.grantLines.length;
        rig.grants.answer = answer;
        unawaited(rig.controller.resume());
        await _settle(tester);
        expect(rig.order, ['grant', 'resume']);
        expect(rig.service.resumes, 1);
        expect(rig.grantLines.skip(before), [line]);
        expect(rig.controller.controlBusy, isFalse);
        expect(rig.controller.sessionError, isNull);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('시간 초과: 상한까지 기다린 뒤 이어서를 보낸다', (tester) async {
      final rig = await _pausedItem(tester);
      final before = rig.grantLines.length;
      final never = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => never.future;
      unawaited(rig.controller.resume());
      await _settle(tester);
      await tester.pump(
        foregroundGrantTimeout - const Duration(milliseconds: 10),
      );
      expect(rig.order, ['grant']);
      await tester.pump(const Duration(milliseconds: 10));
      await _settle(tester);
      expect(rig.order, ['grant', 'resume']);
      expect(rig.grantLines.skip(before), [_line('timeout')]);
      expect(rig.controller.controlBusy, isFalse);
    });

    testWidgets('no_process: 지금 PID가 없으면 채널 호출 0, 이어서는 보낸다', (tester) async {
      final rig = await _pausedItem(tester);
      final before = rig.grantLines.length;
      rig.service.currentBackendProcessId = null;
      unawaited(rig.controller.resume());
      await _settle(tester);
      expect(rig.order, ['resume']);
      expect(rig.grants.pids, isEmpty);
      expect(rig.grantLines.skip(before), [_line('no_process')]);
    });
  });

  group('③ 학생 · 전술 로비 이어서는 요청 0', () {
    for (final kind in [ScannerKind.student, ScannerKind.tacticalLobby]) {
      testWidgets(kind.name, (tester) async {
        final rig = await _pausedOther(tester, kind);
        final before = rig.grantLines.length;
        unawaited(rig.controller.resume());
        await _settle(tester);
        expect(rig.order, ['resume']);
        expect(rig.grants.pids, isEmpty);
        expect(rig.service.resumes, 1);
        expect(rig.grantLines.length, before);
        expect(rig.controller.controlBusy, isFalse);
      });
    }
  });

  group('④ grant 대기 중 dispose', () {
    final endings = <(String, void Function(Completer<ForegroundGrantResult>))>[
      ('답이 온다', (pending) => pending.complete(_granted)),
      ('예외로 끝난다', (pending) => pending.completeError(StateError('unexpected'))),
    ];
    for (final (name, end) in endings) {
      testWidgets('$name → 이어서 0, 진단 줄 · 창 알림 0, 예외 0', (tester) async {
        final rig = await _pausedItem(tester);
        final pending = Completer<ForegroundGrantResult>();
        rig.grants.answer = (_) => pending.future;
        unawaited(rig.controller.resume());
        await _settle(tester);
        expect(rig.order, ['grant']);
        final records = rig.controller.diagnosticRecord.length;
        rig.dispose();
        // dispose는 붙은 진행 창을 되돌린다(그 알림 한 번은 dispose 몫).
        final companions = rig.companions.length;
        end(pending);
        await _settle(tester);
        expect(rig.order, ['grant', 'restore']);
        expect(rig.service.resumes, 0);
        expect(rig.controller.diagnosticRecord.length, records);
        expect(rig.companions.length, companions);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('dispose 뒤 시간 초과여도 이어서 0', (tester) async {
      final rig = await _pausedItem(tester);
      final never = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => never.future;
      unawaited(rig.controller.resume());
      await _settle(tester);
      rig.dispose();
      await tester.pump(foregroundGrantTimeout);
      await _settle(tester);
      expect(rig.service.resumes, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('⑤ grant 대기 중 세션 · 상태가 바뀌면 이어서 0 · 누름 잠금 풀림', () {
    testWidgets('세션이 끝난다(terminal)', (tester) async {
      final rig = await _pausedItem(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      unawaited(rig.controller.resume());
      await _settle(tester);
      rig.service.terminal(rig.service.sessions.last, 'completed');
      await _settle(tester);
      expect(rig.controller.stage, isNot(ScanSessionStage.running));
      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, isNot(contains('resume')));
      expect(rig.service.resumes, 0);
      expect(rig.controller.controlBusy, isFalse);
      // 큐 끝의 진행 창 닫기 지연(가짜 시간)을 흘려보내면 복귀 한 번뿐이다.
      await tester.pump(scanItemDockCloseDelay);
      await _settle(tester);
      expect(rig.order, ['grant', 'restore']);
      expect(rig.service.resumes, 0);
    });

    testWidgets('세션이 바뀐다(큐 다음 종류 시작)', (tester) async {
      final rig = await _pausedItem(tester, profiles: const [_first, _second]);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      unawaited(rig.controller.resume());
      await _settle(tester);
      rig.grants.answer = (_) async => _granted;
      final first = rig.service.sessions.last;
      rig.service.terminal(first, 'completed');
      await _settle(tester);
      expect(rig.service.sessions, hasLength(2));
      expect(rig.controller.stage, ScanSessionStage.running);
      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, [
        'grant',
        'grant',
        'start:inventory:${_second.wireName}',
      ]);
      expect(rig.service.resumes, 0);
      expect(rig.controller.controlBusy, isFalse);
    });

    testWidgets('일시정지가 아니게 된다(resumed 이벤트)', (tester) async {
      final rig = await _pausedItem(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      unawaited(rig.controller.resume());
      await _settle(tester);
      rig.service.resumed(rig.service.sessions.last);
      await _settle(tester);
      expect(rig.controller.control, ScannerControlState.running);
      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, ['grant']);
      expect(rig.service.resumes, 0);
      expect(rig.controller.stage, ScanSessionStage.running);
      expect(rig.controller.controlBusy, isFalse);
    });
  });

  group('⑥ 이어서를 빠르게 두 번', () {
    testWidgets('grant 대기 중 두 번째 누름 → grant 1회 · 이어서 1회', (tester) async {
      final rig = await _pausedItem(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      unawaited(rig.controller.resume());
      unawaited(rig.controller.resume());
      await _settle(tester);
      unawaited(rig.controller.resume());
      await _settle(tester);
      expect(rig.order, ['grant']);
      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, ['grant', 'resume']);
      expect(rig.grants.pids, [_pid]);
      expect(rig.service.resumes, 1);
    });

    testWidgets('바로 답하는 grant여도 같은 틱 두 번 → grant 1회 · 이어서 1회', (tester) async {
      final rig = await _pausedItem(tester);
      unawaited(rig.controller.resume());
      unawaited(rig.controller.resume());
      await _settle(tester);
      expect(rig.order, ['grant', 'resume']);
      expect(rig.service.resumes, 1);
    });
  });
}
