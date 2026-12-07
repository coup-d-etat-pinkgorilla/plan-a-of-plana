// IFG1(XB IPD1 실기 2026-11-07 14:36, 사용자 결정 14:42) · IFG2(XB IFG1 실기 2026-11-07 16:30 `not_foreground`): 아이템 세션을
// 시작할 때마다 전경 권한을 한 번 요청한다. 창 붙이기가 게임을 앞으로 보내므로 순서는 grant → dock(큐 첫 종류일 때만) → 세션
// 시작이다. 결과와 상관없이 이어 가고, 학생 · 전술 로비 시작에서는 요청하지 않는다. 학생 승인 직전 경로는 그대로다. grant 대기 중
// dispose면 dock도 세션 시작도 하지 않는다(아직 붙이지 않았으면 복귀 0, 이미 붙어 있으면 dispose가 복귀 한 번).
// 시간은 위젯 시험의 가짜 시간이다(실제 시간 대기 0). IFG3: 진단 줄은 새 형식(check · lifecycle · owner)이고 앱 상태는 가짜다.
// IFG4: 앞 창 판정은 runner 하나다 — "플래너가 앞이 아님"은 가짜 runner가 `not_foreground`(owner=other)로 답하는 것으로 본다.
import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _pid = 48213;
const _lease = '00000000-0000-4000-8000-0000000000f1';
const _target = 'mock-window';
const _first = InventoryScanProfile.ooparts;
const _second = InventoryScanProfile.techNotes;

const _grantedLine =
    'foreground_grant code=granted target=child last_error=0'
    ' check=runner lifecycle=resumed owner=unknown';
const _granted = ForegroundGrantResult(
  ForegroundGrantCode.granted,
  target: ForegroundGrantTarget.child,
);

/// IFG4: runner가 앞 창이 아니라고 답한 결과(다른 프로세스가 앞).
const _notForeground = ForegroundGrantResult(
  ForegroundGrantCode.notForeground,
  owner: ForegroundOwner.other,
);

/// 가짜 runner 답([_granted])에 controller가 붙인 거부 위치 · 앱 상태.
const _grantedAtRunner = ForegroundGrantResult(
  ForegroundGrantCode.granted,
  target: ForegroundGrantTarget.child,
  check: ForegroundGrantCheck.runner,
  lifecycle: AppLifecycleState.resumed,
);

/// 세션 시작 · 승인 · 권한 · 창 붙이기를 같은 순서 기록([order])에 남긴다. 학생만 입력 구간을 협상한다.
class _Service extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService, BackendProcessIdentityService {
  _Service(this.order);

  final List<String> order;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final Set<InventoryScanProfile> failProfiles = {};
  final List<ScannerSession> sessions = [];
  final List<String> targets = [];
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
    targets.add(targetId);
    if (failProfiles.contains(inventoryScanProfile)) {
      throw StateError('scanner_busy');
    }
    final session = ScannerSession(
      id: 'ifg1-${sessions.length + 1}',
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

  void terminal(ScannerSession session, String outcome) => events.add(
    ScannerEvent(
      sessionId: session.id,
      generation: session.generation,
      sequence: ++_sequence,
      kind: session.kind,
      eventKind: ScannerEventKind.terminal,
      payload: {'outcome': outcome},
    ),
  );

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
  bool fail = false;
  Completer<void>? hold;
  void Function()? onDock;

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    order.add('dock:$targetId');
    await hold?.future;
    onDock?.call();
    if (fail) throw PlatformException(code: 'dock_failed');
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
    // IFG4: 가짜 runner가 부른 순간의 [foreground]로 판정한다(앞이 아니면 not_foreground · owner=other).
    grants = _Grants(order)
      ..answer = (_) async => foreground ? _granted : _notForeground;
    dock = _Dock(order);
    controller = ScanSessionController(service: service)
      ..windowDockService = dock
      ..foregroundGrantService = grants
      ..plannerLifecycle = (() => AppLifecycleState.resumed)
      ..onCompanionChanged = companions.add;
  }

  final List<String> order = [];
  final List<ScanCompanionState?> companions = [];
  late final _Service service;
  late final _Grants grants;
  late final _Dock dock;
  late final ScanSessionController controller;
  var foreground = true;
  var _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    controller.dispose();
  }

  List<String> get grantLines => controller.diagnosticRecord
      .where((line) => line.startsWith('foreground_grant '))
      .toList();

  void expectNoPidInRecord() =>
      expect(controller.diagnosticRecord.join('\n'), isNot(contains('$_pid')));
}

String _startOf(InventoryScanProfile profile) =>
    'start:inventory:${profile.wireName}';

String _line(
  String code, {
  String target = 'none',
  int lastError = 0,
  String check = 'none',
  String lifecycle = 'resumed',
  String owner = 'unknown',
}) =>
    'foreground_grant code=$code target=$target last_error=$lastError'
    ' check=$check lifecycle=$lifecycle owner=$owner';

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

Future<void> _startQueue(WidgetTester tester, _Rig rig) async {
  unawaited(rig.controller.startItemQueue(const [_first, _second]));
  await _settle(tester);
}

void main() {
  group('아이템 세션 시작', () {
    testWidgets('첫 종류: grant → dock → 세션 시작, 지금 PID 하나, 코드 줄만 기록', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      await _startQueue(tester, rig);
      expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
      expect(rig.grants.pids, [_pid]);
      expect(rig.service.targets, [_target]);
      expect(rig.controller.stage, ScanSessionStage.running);
      expect(rig.controller.companionActive, isTrue);
      expect(rig.grantLines, [_grantedLine]);
      rig.expectNoPidInRecord();
      // 입력 구간 패널의 전달 결과(lease 묶음)는 건드리지 않는다.
      expect(rig.controller.inputSectionForegroundGrant, isNull);
    });

    testWidgets('큐 밖 시작(1종 큐로 감싼다)도 한 번 요청한다', (tester) async {
      final rig = await _prepared(tester);
      rig.controller
        ..selectKind(ScannerKind.inventory)
        ..selectInventoryScanProfile(_first);
      unawaited(rig.controller.start());
      await _settle(tester);
      expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
      expect(rig.grants.pids, [_pid]);
    });

    testWidgets('큐 둘째 종류도 시작마다 요청한다(창 붙이기는 첫 종류 한 번)', (tester) async {
      final rig = await _prepared(tester);
      await _startQueue(tester, rig);
      rig.service.terminal(rig.service.sessions.last, 'completed');
      await _settle(tester);
      expect(rig.order, [
        'grant',
        'dock:$_target',
        _startOf(_first),
        'grant',
        _startOf(_second),
      ]);
      expect(rig.grants.pids, [_pid, _pid]);
      expect(rig.grantLines, [_grantedLine, _grantedLine]);
      rig.expectNoPidInRecord();
    });

    testWidgets('큐 둘째 종류에서 runner가 앞이 아니라고 하면(not_foreground) 세션은 시작한다', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      await _startQueue(tester, rig);
      rig.foreground = false;
      rig.service.terminal(rig.service.sessions.last, 'completed');
      await _settle(tester);
      expect(rig.order, [
        'grant',
        'dock:$_target',
        _startOf(_first),
        'grant',
        _startOf(_second),
      ]);
      expect(rig.grants.pids, [_pid, _pid]);
      expect(rig.grantLines, [
        _grantedLine,
        _line('not_foreground', check: 'runner', owner: 'other'),
      ]);
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    // 재발 방지(XB IFG1 실기 2026-11-07 16:30): 실제 runner의 `DockBesideTarget`처럼 dock이 전경을 게임으로 넘겨도, 큐 첫 종류의
    // 권한 요청은 이미 채널까지 가서 `granted`로 기록되어 있어야 한다. dock 뒤에서 요청하면 `not_foreground`가 된다.
    testWidgets('dock이 전경을 게임으로 넘겨도 첫 종류 grant는 채널까지 가서 granted다', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      rig.dock.onDock = () => rig.foreground = false;
      await _startQueue(tester, rig);
      expect(rig.foreground, isFalse);
      expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
      expect(rig.grants.pids, [_pid]);
      expect(rig.grantLines, [_grantedLine]);
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    testWidgets('첫 종류에서 runner가 앞이 아니라고 하면(not_foreground) dock과 세션 시작은 그대로', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      rig.foreground = false;
      await _startQueue(tester, rig);
      expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
      expect(rig.grants.pids, [_pid]);
      expect(rig.grantLines, [
        _line('not_foreground', check: 'runner', owner: 'other'),
      ]);
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    testWidgets('창 붙이기가 실패(dock_failed)해도 grant 한 번 뒤 세션을 시작한다', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      rig.dock.fail = true;
      await _startQueue(tester, rig);
      expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
      expect(rig.grants.pids, [_pid]);
      expect(rig.grantLines, [_grantedLine]);
      expect(rig.controller.companionActive, isFalse);
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    testWidgets('세션 시작이 실패한 종류 뒤 다음 종류도 시작 앞에서 요청한다', (tester) async {
      final rig = await _prepared(tester);
      rig.service.failProfiles.add(_first);
      await _startQueue(tester, rig);
      expect(rig.order, [
        'grant',
        'dock:$_target',
        _startOf(_first),
        'grant',
        _startOf(_second),
      ]);
      expect(rig.service.sessions, hasLength(1));
      expect(rig.controller.stage, ScanSessionStage.running);
    });
  });

  group('결과와 상관없이 세션을 시작한다', () {
    final cases =
        <(String, Future<ForegroundGrantResult> Function(int pid), String)>[
          (
            'allow_failed',
            (_) async => const ForegroundGrantResult(
              ForegroundGrantCode.allowFailed,
              target: ForegroundGrantTarget.child,
              lastError: 5,
            ),
            _line(
              'allow_failed',
              target: 'child',
              lastError: 5,
              check: 'runner',
            ),
          ),
          (
            'not_child',
            (_) async =>
                const ForegroundGrantResult(ForegroundGrantCode.notChild),
            _line('not_child', check: 'runner'),
          ),
          (
            '채널 없음',
            (_) async => throw MissingPluginException('none'),
            _line('unavailable'),
          ),
          (
            '채널 오류',
            (_) async => throw PlatformException(code: 'boom'),
            _line('unavailable'),
          ),
          (
            '응답 꼴 오류',
            (_) async => throw const FormatException('bad'),
            _line('invalid_response'),
          ),
          (
            '예상 밖 오류',
            (_) async => throw StateError('unexpected'),
            // helper가 결과를 내지 못한 시작 경로 `catch (_)` 줄은 앱 상태를 모른다(IFG3).
            _line('unavailable', lifecycle: 'unknown'),
          ),
        ];
    for (final (name, answer, line) in cases) {
      testWidgets(name, (tester) async {
        final rig = await _prepared(tester);
        rig.grants.answer = answer;
        await _startQueue(tester, rig);
        expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
        expect(rig.grants.pids, [_pid]);
        expect(rig.grantLines, [line]);
        expect(rig.controller.stage, ScanSessionStage.running);
        expect(rig.controller.sessionError, isNull);
        rig.expectNoPidInRecord();
      });
    }

    testWidgets('no_process: 지금 PID가 없으면 채널 호출 0', (tester) async {
      final rig = await _prepared(tester);
      rig.service.currentBackendProcessId = null;
      await _startQueue(tester, rig);
      expect(rig.order, ['dock:$_target', _startOf(_first)]);
      expect(rig.grants.pids, isEmpty);
      expect(rig.grantLines, [_line('no_process')]);
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    testWidgets('시간 초과: 상한까지 기다린 뒤 세션을 시작한다', (tester) async {
      final rig = await _prepared(tester);
      final never = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => never.future;
      await _startQueue(tester, rig);
      expect(rig.order, ['grant']);
      await tester.pump(
        foregroundGrantTimeout - const Duration(milliseconds: 10),
      );
      expect(rig.order, ['grant']);
      expect(rig.controller.stage, ScanSessionStage.starting);
      await tester.pump(const Duration(milliseconds: 10));
      await _settle(tester);
      expect(rig.order, ['grant', 'dock:$_target', _startOf(_first)]);
      expect(rig.grantLines, [_line('timeout')]);
      expect(rig.controller.stage, ScanSessionStage.running);
    });
  });

  group('학생 · 전술 로비', () {
    testWidgets('학생 시작은 요청 0, 승인 직전 요청은 그대로 한 번', (tester) async {
      final rig = await _prepared(tester);
      rig.controller.selectKind(
        ScannerKind.student,
        studentScanMode: StudentScanMode.single,
      );
      unawaited(rig.controller.start());
      await _settle(tester);
      expect(rig.order, ['start:student']);
      expect(rig.grantLines, isEmpty);
      final session = rig.service.sessions.single;
      expect(session.cooperativeInput, isTrue);

      rig.service.inputSectionRequired(session);
      await _settle(tester);
      expect(rig.order, ['start:student']);

      unawaited(rig.controller.approveInputSection());
      await _settle(tester);
      expect(rig.order, ['start:student', 'grant', 'answer:approve']);
      expect(rig.grants.pids, [_pid]);
      expect(rig.grantLines, [_grantedLine]);
      expect(rig.controller.inputSectionForegroundGrant, _grantedAtRunner);
      rig.expectNoPidInRecord();
    });

    testWidgets('전술 로비 시작은 요청 0', (tester) async {
      final rig = await _prepared(tester);
      rig.controller.selectKind(ScannerKind.tacticalLobby);
      unawaited(rig.controller.start());
      await _settle(tester);
      expect(rig.order, ['start:tacticalLobby']);
      expect(rig.grants.pids, isEmpty);
      expect(rig.grantLines, isEmpty);
    });
  });

  group('대기 중 dispose', () {
    testWidgets('grant 대기 중 dispose → dock 0 · 세션 시작 0 · 복귀 0, 답이 와도 그대로', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      await _startQueue(tester, rig);
      expect(rig.controller.companionActive, isFalse);
      expect(rig.order, ['grant']);

      rig.dispose();
      expect(rig.order, ['grant']);
      expect(rig.companions, isEmpty);

      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, ['grant']);
      expect(rig.service.sessions, isEmpty);
      expect(rig.grantLines, isEmpty);
    });

    testWidgets('grant 대기 중 dispose 뒤 시간 초과여도 세션 시작 0', (tester) async {
      final rig = await _prepared(tester);
      final never = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => never.future;
      await _startQueue(tester, rig);
      rig.dispose();
      await tester.pump(foregroundGrantTimeout);
      await _settle(tester);
      expect(rig.order, ['grant']);
      expect(rig.service.sessions, isEmpty);
    });

    testWidgets('예상 밖 오류로 끝나도 dispose 뒤면 세션 시작 0', (tester) async {
      final rig = await _prepared(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      await _startQueue(tester, rig);
      rig.dispose();
      pending.completeError(StateError('unexpected'));
      await _settle(tester);
      expect(rig.order, ['grant']);
      expect(rig.service.sessions, isEmpty);
      expect(rig.grantLines, isEmpty);
    });

    testWidgets('dock 대기 중 dispose → 복귀 한 번, grant는 앞에서 한 번, 세션 시작 0', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      final hold = Completer<void>();
      rig.dock.hold = hold;
      await _startQueue(tester, rig);
      rig.dispose();
      expect(rig.order, ['grant', 'dock:$_target']);
      hold.complete();
      await _settle(tester);
      expect(rig.order, ['grant', 'dock:$_target', 'restore']);
      expect(rig.grants.pids, [_pid]);
      expect(rig.service.sessions, isEmpty);
      expect(rig.companions, isEmpty);
    });

    testWidgets('창 붙이기 실패 대기 중 dispose → 붙은 창이 없으니 복귀 0, 세션 시작 0', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      rig.dock.fail = true;
      final hold = Completer<void>();
      rig.dock.hold = hold;
      await _startQueue(tester, rig);
      rig.dispose();
      hold.complete();
      await _settle(tester);
      expect(rig.order, ['grant', 'dock:$_target']);
      expect(rig.service.sessions, isEmpty);
    });

    testWidgets('큐 둘째 종류의 grant 대기 중 dispose → 복귀 한 번, 둘째 세션 시작 0', (
      tester,
    ) async {
      final rig = await _prepared(tester);
      await _startQueue(tester, rig);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      rig.service.terminal(rig.service.sessions.last, 'completed');
      await _settle(tester);
      rig.dispose();
      pending.complete(_granted);
      await _settle(tester);
      expect(rig.order, [
        'grant',
        'dock:$_target',
        _startOf(_first),
        'grant',
        'restore',
      ]);
      expect(rig.service.sessions, hasLength(1));
    });
  });
}
