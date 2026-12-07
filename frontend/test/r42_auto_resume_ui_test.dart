// R-42 화면 2단계: 자동 재개 대기(게임 창 입력) ↔ 사용자 일시정지.
// 근거: XB 계약안 `debug/g526/r42-wire.md`(11-26 15:55). 새 시작 정책 `input_policy = session_input_v1`(학생 · 인벤토리)에서
// 자동 대기는 `paused.reason = game_input_detected`, 자동 재개는 `resumed.reason = game_input_idle`, 수동 이어서는
// `reason: null`. 자동 대기 중 사용자 일시정지는 수동이 우선해 같은 멈춤의 사유가 `user`로 바뀐다(사건 · snapshot).
// `cooperative_sections_v1` · 협상하지 않은 세션은 새 값을 지금처럼 거절한다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_end_toast.dart';
import 'package:ba_planner_v7/ui/scan/scan_header_progress.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_sections.dart'
    show
        scanRunHelpText,
        scanRunHelpTextSections,
        scanRunHelpTextSessionInput,
        scanRunNoteText,
        scanRunNoteTextFor,
        scanRunNoteTextSessionInput;
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _session = 'r42-s1';

const _kind = ScanCompanionKind(
  id: 'tech_notes',
  label: '기술 노트',
  chipLabel: '40칸',
  chipTone: AppTones.pink,
);

// ---------------------------------------------------------------------------------------------------------------
// 디코더: 실제 PlanningProtocolClient + ScannerProtocolClient(가짜 process)
// ---------------------------------------------------------------------------------------------------------------

class _FakeProcess implements BackendProcessHandle {
  final StreamController<String> stdout = StreamController();
  final StreamController<String> stderr = StreamController();
  final Completer<int> exited = Completer();
  final List<String> writes = [];
  @override
  Stream<String> get stdoutLines => stdout.stream;
  @override
  Stream<String> get stderrLines => stderr.stream;
  @override
  Future<int> get exitCode => exited.future;
  @override
  void writeLine(String line) => writes.add(line);
  @override
  Future<void> closeInput() async {
    if (!exited.isCompleted) exited.complete(0);
  }

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!exited.isCompleted) exited.complete(-1);
    return true;
  }

  void respond(Map<String, dynamic> request, Map<String, dynamic> payload) =>
      stdout.add(
        jsonEncode({
          'protocol': 1,
          'id': request['id'],
          'type': 'response',
          'method': request['method'],
          'payload': payload,
        }),
      );

  void event(Map<String, dynamic> payload) => stdout.add(
    jsonEncode({
      'protocol': 1,
      'type': 'event',
      'method': 'scanner.session.event',
      'payload': payload,
    }),
  );
}

class _Wire {
  _Wire({bool propose = true, this.sessionId = _session}) {
    transport = PlanningProtocolClient(() async => process);
    scanner = ScannerProtocolClient(transport, proposeSessionInput: propose);
    _events = scanner.scannerEvents.listen(events.add, onError: errors.add);
    _protocol = transport.protocolErrors.listen(protocolErrors.add);
  }

  final String sessionId;
  final process = _FakeProcess();
  late final PlanningProtocolClient transport;
  late final ScannerProtocolClient scanner;
  final List<ScannerEvent> events = [];
  final List<Object> errors = [];
  final List<BackendProtocolException> protocolErrors = [];
  late final StreamSubscription<ScannerEvent> _events;
  late final StreamSubscription<BackendProtocolException> _protocol;
  late ScannerSession session;
  late ScannerKind kind;
  late Map<String, dynamic> startRequest;
  var _sequence = 0;

  Map<String, dynamic> get lastRequest =>
      jsonDecode(process.writes.last) as Map<String, dynamic>;

  Map<String, dynamic> get startPayload =>
      Map<String, dynamic>.from(startRequest['payload'] as Map);

  /// 다음 요청이 [method]가 될 때까지 기다린다(취소 요청 등).
  Future<Map<String, dynamic>> waitForRequest(String method) async {
    for (var attempt = 0; attempt < 50; attempt += 1) {
      if (process.writes.isNotEmpty && lastRequest['method'] == method) {
        return lastRequest;
      }
      await Future<void>.delayed(Duration.zero);
    }
    fail('no $method request');
  }

  /// 세션을 시작한다. [echo]는 시작 응답에 돌려줄 `input_policy`(null이면 키 없음).
  Future<ScannerSession> start(
    ScannerKind kind, {
    Object? echo = scannerSessionInputPolicy,
    bool echoVersion = true,
    bool phase = true,
  }) async {
    this.kind = kind;
    await transport.start();
    final started = scanner.startScannerSession(kind, 'w1');
    startRequest = lastRequest;
    process.respond(startRequest, {
      'session_id': sessionId,
      'generation': 1,
      'scan_kind': kind.wireName,
      'input_policy': ?echo,
      if (echoVersion) 'resume_effect_version': 1,
    });
    session = await started;
    if (phase) event({'event_kind': 'phase', 'phase': 'capturing'});
    await _flush();
    return session;
  }

  /// 순번 · 세션을 그대로 실은 사건(XB fixture payload)을 보내고 받아들였는지 돌려준다.
  Future<bool> sendRaw(Map<String, dynamic> payload) async {
    final before = events.length;
    process.event(payload);
    await _flush();
    return events.length > before;
  }

  void event(Map<String, dynamic> body) => process.event({
    'session_id': sessionId,
    'generation': 1,
    'sequence': ++_sequence,
    'scan_kind': kind.wireName,
    ...body,
  });

  Future<void> _flush() async {
    for (var i = 0; i < 3; i += 1) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// [body] 사건을 보내고 받아들였는지(true) 프로토콜 오류로 끊겼는지(false) 돌려준다.
  Future<bool> send(Map<String, dynamic> body) async {
    final before = events.length;
    event(body);
    await _flush();
    if (events.length > before) return true;
    expect(
      protocolErrors.isNotEmpty || errors.isNotEmpty,
      isTrue,
      reason: 'rejected events must be reported: $body',
    );
    return false;
  }

  Future<void> dispose() async {
    await _events.cancel();
    await _protocol.cancel();
    await scanner.dispose();
    await transport.dispose();
  }
}

const _autoPause = {
  'event_kind': 'paused',
  'reason': 'game_input_detected',
  'resume_effect': 'continue',
};
const _autoResume = {'event_kind': 'resumed', 'reason': 'game_input_idle'};

Map<String, dynamic> _snapshot({
  Object? policy = scannerSessionInputPolicy,
  String controlState = 'paused',
  Object? reason = 'user',
  List<Map<String, dynamic>>? events,
}) => {
  'session_id': _session,
  'generation': 1,
  'scan_kind': 'student',
  'last_sequence': 3,
  'events':
      events ??
      [
        for (final (index, body) in [
          {'event_kind': 'phase', 'phase': 'capturing'},
          _autoPause,
          {
            'event_kind': 'paused',
            'reason': 'user',
            'resume_effect': 'continue',
          },
        ].indexed)
          {
            'session_id': _session,
            'generation': 1,
            'sequence': index + 1,
            'scan_kind': 'student',
            ...body,
          },
      ],
  'candidates': <dynamic>[],
  'control_state': controlState,
  'reason': reason,
  'terminal': null,
  'input_policy': ?policy,
  if (policy != null) 'input_section': null,
  if (policy != null) 'resume_effect_version': 1,
  if (controlState == 'paused') 'resume_effect': 'continue',
};

// ---------------------------------------------------------------------------------------------------------------
// 화면: 학생 진행 화면(셸) · 아이템 진행 창(컨트롤러)
// ---------------------------------------------------------------------------------------------------------------

const _ready = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// `session_input_v1`로 협상한 세션을 돌려주고, 사건은 시험이 낸다. 일시정지 응답은 [pauseControl]이다.
class _SessionInputService extends MockAppService with F3dScannedHistory {
  _SessionInputService({this.policy = scannerSessionInputPolicy});

  final String policy;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<String> calls = [];
  final List<InventoryScanProfile?> starts = [];
  ScannerSession? lastSession;
  ScannerSessionControl pauseControl = const ScannerSessionControl(
    accepted: true,
    controlState: ScannerControlState.paused,
    reason: ScannerPauseReason.user,
    resumeEffect: ScannerResumeEffect.continues,
  );
  final Map<String, int> _sequence = {};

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
    starts.add(inventoryScanProfile);
    return lastSession = ScannerSession(
      id: 'r42-${starts.length}',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
      inputPolicy: policy,
      resumeEffectVersion: scannerResumeEffectVersion,
    );
  }

  @override
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async {
    calls.add('pause');
    return pauseControl;
  }

  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async {
    calls.add('resume');
    return const ScannerSessionControl(
      accepted: true,
      controlState: ScannerControlState.running,
    );
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(
    ScannerSession session,
  ) async {
    calls.add('cancel');
    return const {'accepted': true};
  }

  @override
  Future<ScannerUnresolvedSlots> scannerUnresolvedSlots(
    ScannerSession session,
    ScannerCandidate candidate,
  ) async => ScannerUnresolvedSlots(
    candidateId: candidate.id,
    candidateRevision: candidate.revision,
    slots: const [],
  );

  void emit(Map<String, dynamic> body) {
    final session = lastSession!;
    final sequence = (_sequence[session.id] ?? 0) + 1;
    _sequence[session.id] = sequence;
    events.add(
      ScannerEvent.fromPayload({
        'session_id': session.id,
        'generation': session.generation,
        'sequence': sequence,
        'scan_kind': session.kind.wireName,
        ...body,
      }),
    );
  }

  void progress(int current, {int? total}) => emit({
    'event_kind': 'progress',
    'current': current,
    'total': total,
    'message_key': 'scanner.progress',
  });

  void autoPause() => emit(_autoPause);
  void autoResume() => emit(_autoResume);
  void userPaused() => emit({
    'event_kind': 'paused',
    'reason': 'user',
    'resume_effect': 'continue',
  });

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _Dock implements WindowDockService {
  final List<String> calls = [];

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    calls.add('dock:$targetId');
    return const ScanDockPlacement(
      side: 'right',
      width: 375,
      height: 750,
      gameResized: false,
    );
  }

  @override
  Future<void> restore() async => calls.add('restore');
}

Finder _key(String key) => find.byKey(ValueKey(key));

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

/// 셸을 띄우고 창을 연결해 학생 전체 스캔을 시작한 뒤 1명을 읽은 상태로 둔다.
Future<(_SessionInputService, ScanSessionController)> _startStudent(
  WidgetTester tester, {
  String policy = scannerSessionInputPolicy,
}) async {
  final service = _SessionInputService(policy: policy);
  addTearDown(service.dispose);
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  _tab(tester).connectedTarget!.connect(_ready);
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-pick-start'));
  await _settle(tester);
  final controller = _tab(tester).controller;
  expect(controller.stage, ScanSessionStage.running);
  expect(controller.session?.inputPolicy, policy);
  service.progress(1);
  await _settle(tester);
  return (service, controller);
}

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

String _chip(WidgetTester tester) =>
    tester.widget<BaChip>(_key('scan-run-mode-chip')).label;

/// 자동 재개 대기 화면: 각주 = 대기 문장, 칩 = 상태 줄, 버튼은 `일시정지`(이어서 없음).
void _expectAutoWait(WidgetTester tester, ScanSessionController controller) {
  expect(controller.control, ScannerControlState.paused);
  expect(controller.pauseReason, ScannerPauseReason.gameInputDetected);
  expect(controller.autoResumeWait, isTrue);
  expect(_text(tester, 'scan-run-note'), scanAutoResumeWaitText);
  expect(_text(tester, 'scan-run-note'), isNot(contains('이어서')));
  expect(_chip(tester), '잠시 멈춤 · 입력 대기');
  // 머리글 칩 · 점(CM 결정 11-26 17:45).
  final header = ScanHeaderStatus.of(controller);
  expect(header.activity, ScanHeaderActivity.paused);
  expect(header.autoResume, isTrue);
  expect(header.chipLabel, startsWith('학생 스캔 잠시 멈춤 · 입력 대기'));
  expect(header.dotSemanticLabel, '스캔 잠시 멈춤 · 입력 대기');
  expect(_key('scan-run-resume'), findsNothing);
  final pause = tester.widget<TonalButton>(_key('scan-run-pause'));
  expect(pause.label, '멈춘 채 두기');
  expect(pause.onPressed, isNotNull);
  expect(find.byType(SnackBar), findsNothing);
  expect(tester.takeException(), isNull);
}

/// 사용자 일시정지 화면: 까닭 한 줄 · 버튼(`직접 일시정지했습니다.` · `이어서`, R-86).
void _expectUserPause(WidgetTester tester, ScanSessionController controller) {
  expect(controller.control, ScannerControlState.paused);
  expect(controller.pauseReason, ScannerPauseReason.user);
  expect(controller.autoResumeWait, isFalse);
  expect(_text(tester, 'scan-run-note'), startsWith('직접 일시정지했습니다.'));
  expect(_text(tester, 'scan-run-note'), contains('이어서를 누르면 계속하고'));
  expect(_chip(tester), '일시정지');
  final header = ScanHeaderStatus.of(controller);
  expect(header.autoResume, isFalse);
  expect(header.chipLabel, startsWith('학생 스캔 일시정지'));
  expect(header.dotSemanticLabel, '스캔 일시정지');
  expect(_key('scan-run-pause'), findsNothing);
  expect(tester.widget<TonalButton>(_key('scan-run-resume')).label, '이어서');
  expect(tester.takeException(), isNull);
}

/// 진행 중 화면(새 정책 세션의 평소 각주 · 칩).
void _expectRunning(WidgetTester tester, ScanSessionController controller) {
  expect(controller.control, ScannerControlState.running);
  expect(controller.pauseReason, isNull);
  expect(controller.autoResumeWait, isFalse);
  expect(controller.sessionError, isNull);
  expect(_text(tester, 'scan-run-note'), scanRunNoteTextSessionInput);
  expect(_chip(tester), '게임 창 사용');
  expect(_key('scan-pause-reason-detail'), findsNothing);
  expect(tester.widget<TonalButton>(_key('scan-run-pause')).label, '일시정지');
  expect(find.byType(SnackBar), findsNothing);
  expect(tester.takeException(), isNull);
}

/// 아이템 진행 창 rig(컨트롤러 + 기록 dock).
Future<(_SessionInputService, ScanSessionController, List<ScanCompanionState?>)>
_startItems(WidgetTester tester) async {
  final service = _SessionInputService();
  addTearDown(service.dispose);
  final controller = ScanSessionController(service: service);
  addTearDown(controller.dispose);
  final companions = <ScanCompanionState?>[];
  controller
    ..windowDockService = _Dock()
    ..onCompanionChanged = companions.add
    ..ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  unawaited(
    controller.selectProfile(
      profiles.firstWhere(
        (profile) => profile.selected,
        orElse: () => profiles.first,
      ),
    ),
  );
  await tester.pump();
  controller.chooseTarget('mock-window');
  await tester.pump();
  unawaited(controller.startItemQueue(const [InventoryScanProfile.techNotes]));
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(controller.companionActive, isTrue);
  expect(controller.session?.sessionInput, isTrue);
  return (service, controller, companions);
}

Future<void> _items(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

void main() {
  // ProcessAppService가 WidgetsBinding observer를 붙인다.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decoder: session_input_v1 start', () {
    test(
      'student and inventory propose the new policy; lobby does not',
      () async {
        for (final kind in [ScannerKind.student, ScannerKind.inventory]) {
          final wire = _Wire();
          final session = await wire.start(kind);
          final payload = wire.startPayload;
          expect(payload['input_policy'], 'session_input_v1', reason: '$kind');
          expect(payload['resume_effect_version'], 1, reason: '$kind');
          expect(session.inputPolicy, scannerSessionInputPolicy);
          expect(session.sessionInput, isTrue);
          expect(session.cooperativeInput, isFalse);
          expect(session.reportsResumeEffect, isTrue);
          await wire.dispose();
        }
        final lobby = _Wire();
        await lobby.transport.start();
        final pending = lobby.scanner.startScannerSession(
          ScannerKind.tacticalLobby,
          'w1',
        );
        final payload = lobby.lastRequest['payload'] as Map<String, dynamic>;
        expect(payload.containsKey('input_policy'), isFalse);
        expect(payload.containsKey('resume_effect_version'), isFalse);
        lobby.process.respond(lobby.lastRequest, {
          'session_id': _session,
          'generation': 1,
          'scan_kind': 'tactical_lobby',
        });
        expect((await pending).inputPolicy, isNull);
        await lobby.dispose();
      },
    );

    test('without the switch the start request stays byte-identical', () async {
      final wire = _Wire(propose: false);
      final session = await wire.start(
        ScannerKind.student,
        echo: scannerCooperativeInputPolicy,
      );
      expect(wire.startPayload['input_policy'], 'cooperative_sections_v1');
      expect(wire.startPayload['resume_effect_version'], 1);
      expect(session.cooperativeInput, isTrue);
      expect(session.sessionInput, isFalse);
      await wire.dispose();
      final items = _Wire(propose: false);
      await items.start(ScannerKind.inventory, echo: null, echoVersion: false);
      expect(items.startPayload.containsKey('input_policy'), isFalse);
      expect(items.startPayload.containsKey('resume_effect_version'), isFalse);
      expect(items.session.inputPolicy, isNull);
      await items.dispose();
    });

    test('a different or missing echo cancels the session', () async {
      for (final echo in <Object?>[null, scannerCooperativeInputPolicy]) {
        final wire = _Wire();
        await wire.transport.start();
        final started = wire.scanner.startScannerSession(
          ScannerKind.student,
          'w1',
        );
        wire.process.respond(wire.lastRequest, {
          'session_id': _session,
          'generation': 1,
          'scan_kind': 'student',
          'input_policy': ?echo,
          'resume_effect_version': 1,
        });
        final cancel = await wire.waitForRequest('scanner.session.cancel');
        wire.process.respond(cancel, {'accepted': true});
        await expectLater(started, throwsA(isA<ScannerInputPolicyException>()));
        await wire.dispose();
      }
    });
  });

  group('decoder: events', () {
    test('new values are accepted in a session_input_v1 session', () async {
      final wire = _Wire();
      await wire.start(ScannerKind.inventory);
      expect(await wire.send(_autoPause), isTrue);
      expect(
        wire.events.last.pauseReason,
        ScannerPauseReason.gameInputDetected,
      );
      expect(wire.events.last.resumeEffect, ScannerResumeEffect.continues);
      expect(await wire.send(_autoResume), isTrue);
      expect(wire.events.last.resumeReason, ScannerResumeReason.gameInputIdle);
      expect(
        await wire.send({
          'event_kind': 'paused',
          'reason': 'user',
          'resume_effect': 'continue',
        }),
        isTrue,
      );
      expect(
        await wire.send({'event_kind': 'resumed', 'reason': null}),
        isTrue,
      );
      expect(wire.events.last.resumeReason, isNull);
      expect(wire.protocolErrors, isEmpty);
      expect(wire.errors, isEmpty);
      await wire.dispose();
    });

    // 꼴이 다르면 거절(계약안에 없는 키 · 값, 자리 바뀐 사유, C안 전용 값).
    final wrongShapes = <String, Map<String, dynamic>>{
      'resumed with the pause reason': {
        'event_kind': 'resumed',
        'reason': 'game_input_detected',
      },
      'resumed with an unknown reason': {
        'event_kind': 'resumed',
        'reason': 'input_idle',
      },
      'resumed without a reason key': {'event_kind': 'resumed'},
      'resumed with an extra key': {..._autoResume, 'idle_ms': 500},
      'resumed with resume_effect': {
        ..._autoResume,
        'resume_effect': 'continue',
      },
      'paused with the resume reason': {
        'event_kind': 'paused',
        'reason': 'game_input_idle',
        'resume_effect': 'continue',
      },
      'paused without resume_effect': {
        'event_kind': 'paused',
        'reason': 'game_input_detected',
      },
      'paused with a remaining time': {..._autoPause, 'remaining_ms': 300},
      'paused with an unknown resume_effect': {
        ..._autoPause,
        'resume_effect': 'auto',
      },
      'a removed section reason': {
        'event_kind': 'paused',
        'reason': 'input_section_expired',
        'resume_effect': 'continue',
      },
      'a section event': {
        'event_kind': 'input_section_required',
        'input_section': {
          'version': 1,
          'lease_id': '00000000-0000-4000-8000-0000000000c1',
          'state': 'requested',
          'operation': 'panel_transaction',
          'reason': 'detail_required',
          'request_timeout_ms': 60000,
          'max_active_ms': 30000,
          'idle_ms': 500,
          'arming_timeout_ms': 5000,
        },
      },
    };
    for (final MapEntry(key: name, value: body) in wrongShapes.entries) {
      test('rejects $name', () async {
        final wire = _Wire();
        await wire.start(ScannerKind.student);
        expect(await wire.send(body), isFalse);
        expect(wire.events.map((event) => event.sequence), [1]);
        await wire.dispose();
      });
    }

    // 옛 세션(C안 · 협상하지 않은 세션)은 새 값을 지금처럼 거절한다.
    for (final (name, kind, echo, propose) in [
      (
        'cooperative_sections_v1 student',
        ScannerKind.student,
        scannerCooperativeInputPolicy,
        false,
      ),
      ('inventory without a policy', ScannerKind.inventory, null, false),
    ]) {
      for (final MapEntry(key: what, value: body) in {
        'game_input_detected': echo == null
            ? {'event_kind': 'paused', 'reason': 'game_input_detected'}
            : _autoPause,
        'game_input_idle': _autoResume,
      }.entries) {
        test('$name still rejects $what', () async {
          final wire = _Wire(propose: propose);
          await wire.start(kind, echo: echo, echoVersion: echo != null);
          expect(await wire.send(body), isFalse);
          await wire.dispose();
        });
      }
    }

    test('the model decoder takes only null or game_input_idle on resumed', () {
      Map<String, dynamic> resumed(Object? reason) => {
        'session_id': _session,
        'generation': 1,
        'sequence': 2,
        'scan_kind': 'student',
        'event_kind': 'resumed',
        'reason': reason,
      };
      expect(ScannerEvent.fromPayload(resumed(null)).resumeReason, isNull);
      expect(
        ScannerEvent.fromPayload(resumed('game_input_idle')).resumeReason,
        ScannerResumeReason.gameInputIdle,
      );
      for (final wrong in ['user', 'game_input_detected', 1, '']) {
        expect(
          () => ScannerEvent.fromPayload(resumed(wrong)),
          throwsFormatException,
          reason: '$wrong',
        );
      }
      expect(
        () => ScannerEvent.fromPayload(resumed(null)..remove('reason')),
        throwsFormatException,
      );
      expect(
        ScannerPauseReason.fromWire('game_input_detected').isSessionInput,
        isTrue,
      );
      expect(
        ScannerPauseReason.values.where((reason) => reason.isSessionInput),
        [ScannerPauseReason.gameInputDetected],
      );
      expect(ScannerPauseReason.gameInputDetected.isInputSection, isFalse);
    });
  });

  group('decoder: control and snapshot', () {
    test(
      'a pause during the auto wait answers paused with reason user',
      () async {
        final wire = _Wire();
        final session = await wire.start(ScannerKind.student);
        expect(await wire.send(_autoPause), isTrue);
        final pending = wire.scanner.pauseScannerSession(session);
        wire.process.respond(wire.lastRequest, {
          'accepted': true,
          'control_state': 'paused',
          'reason': 'user',
          'terminal': null,
          'resume_effect': 'continue',
        });
        final control = await pending;
        expect(control.controlState, ScannerControlState.paused);
        expect(control.reason, ScannerPauseReason.user);
        // 자동 대기 사유도 이 세션의 control에는 온다.
        final second = wire.scanner.pauseScannerSession(session);
        wire.process.respond(wire.lastRequest, {
          'accepted': false,
          'control_state': 'paused',
          'reason': 'game_input_detected',
          'terminal': null,
          'resume_effect': 'continue',
        });
        expect((await second).reason, ScannerPauseReason.gameInputDetected);
        await wire.dispose();
      },
    );

    test('an old session rejects game_input_detected in control', () async {
      final wire = _Wire(propose: false);
      final session = await wire.start(
        ScannerKind.student,
        echo: scannerCooperativeInputPolicy,
      );
      final pending = wire.scanner.pauseScannerSession(session);
      wire.process.respond(wire.lastRequest, {
        'accepted': true,
        'control_state': 'paused',
        'reason': 'game_input_detected',
        'terminal': null,
        'resume_effect': 'continue',
      });
      await expectLater(pending, throwsA(isA<BackendProtocolException>()));
      await wire.dispose();
    });

    test(
      'snapshot keeps the overriding user reason and the auto pause',
      () async {
        final wire = _Wire();
        final session = await wire.start(ScannerKind.student);
        final pending = wire.scanner.scannerSnapshot(session);
        wire.process.respond(wire.lastRequest, _snapshot());
        final snapshot = await pending;
        expect(snapshot.controlState, ScannerControlState.paused);
        expect(snapshot.reason, ScannerPauseReason.user);
        expect(snapshot.inputPolicy, scannerSessionInputPolicy);
        expect(snapshot.events.map((event) => event.pauseReason), [
          null,
          ScannerPauseReason.gameInputDetected,
          ScannerPauseReason.user,
        ]);
        await wire.dispose();
      },
    );

    test('snapshot without the policy echo cancels the session', () async {
      final wire = _Wire();
      final session = await wire.start(ScannerKind.student);
      final pending = wire.scanner.scannerSnapshot(session);
      wire.process.respond(
        wire.lastRequest,
        _snapshot(policy: scannerCooperativeInputPolicy),
      );
      final cancel = await wire.waitForRequest('scanner.session.cancel');
      wire.process.respond(cancel, {'accepted': true});
      await expectLater(pending, throwsA(isA<ScannerInputPolicyException>()));
      await wire.dispose();
    });

    test('an old session snapshot rejects the new reason', () async {
      final wire = _Wire(propose: false);
      final session = await wire.start(
        ScannerKind.student,
        echo: scannerCooperativeInputPolicy,
      );
      final pending = wire.scanner.scannerSnapshot(session);
      wire.process.respond(
        wire.lastRequest,
        _snapshot(
          policy: scannerCooperativeInputPolicy,
          reason: 'game_input_detected',
          events: const [],
        ),
      );
      await expectLater(pending, throwsA(isA<BackendProtocolException>()));
      await wire.dispose();
    });
  });

  group('cards', () {
    test('auto-resume wait card and the unchanged user pause card', () {
      final auto = scanQueuePausedCard(
        ScannerPauseReason.gameInputDetected,
        40,
      );
      expect(auto.title, '게임 창에 입력이 있어 잠시 멈췄습니다');
      expect(auto.body, '손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 40칸은 그대로 남습니다.');
      expect(auto.body, isNot(contains('이어서')));
      expect(auto.tone, AppTones.warn);
      expect(
        scanQueuePausedCard(ScannerPauseReason.gameInputDetected, null).body,
        '손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 칸은 그대로 남습니다.',
      );
      final user = scanQueuePausedCard(ScannerPauseReason.user, 40);
      expect(user.title, '직접 일시정지했습니다');
      expect(user.body, "'이어서'를 누르면 계속합니다. 읽은 40칸은 그대로 남습니다.");
      expect(
        scanPauseReasonCodeText(ScannerPauseReason.gameInputDetected),
        '게임 창 입력 감지 · 입력 대기',
      );
    });

    testWidgets('the dock shows pause and stop, never resume, while waiting', (
      tester,
    ) async {
      var pauses = 0;
      var resumes = 0;
      ScanCompanionState state({required bool autoResume}) =>
          ScanCompanionState(
            phase: ScanCompanionPhase.paused,
            autoResume: autoResume,
            names: '기술 노트',
            chipLabel: autoResume ? '잠시 멈춤 · 입력 대기' : '일시정지',
            chipTone: AppTones.warn,
            countText: '40',
            countCaption: '칸',
            fraction: null,
            barColor: AppColors.warning,
            kinds: const [_kind],
            reading: _kind,
            card: scanQueuePausedCard(
              autoResume
                  ? ScannerPauseReason.gameInputDetected
                  : ScannerPauseReason.user,
              40,
            ),
            onPause: () => pauses += 1,
            onResume: () => resumes += 1,
            onCancel: () {},
          );
      const size = Size(375, 750);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Widget dock(ScanCompanionState state) => MaterialApp(
        home: SizedBox.fromSize(
          size: size,
          child: ScanCompanionDock(state: state),
        ),
      );
      await tester.pumpWidget(dock(state(autoResume: true)));
      await tester.pump();
      expect(_key('scan-dock-resume'), findsNothing);
      expect(_key('scan-dock-pause'), findsOneWidget);
      expect(find.text('이어서'), findsNothing);
      // R-86(사용자 12-02 20:53): 이미 멈췄는데 '일시정지' 단추가 남지 않는다.
      expect(find.text('일시정지'), findsNothing);
      expect(find.text('멈춘 채 두기'), findsOneWidget);
      expect(find.text('게임 창에 입력이 있어 잠시 멈췄습니다'), findsOneWidget);
      // 상태 칩 + 경고 줄(CM 결정 11-26 17:45: 도크 줄도 같은 글자).
      expect(find.text('잠시 멈춤 · 입력 대기'), findsNWidgets(2));
      expect(
        find.descendant(
          of: _key('scan-dock-warning'),
          matching: find.text('잠시 멈춤 · 입력 대기'),
        ),
        findsOneWidget,
      );
      expect(_key('scan-dock-cancel'), findsOneWidget);
      await tester.tap(_key('scan-dock-pause'));
      expect((pauses, resumes), (1, 0));

      await tester.pumpWidget(dock(state(autoResume: false)));
      await tester.pump();
      expect(_key('scan-dock-pause'), findsNothing);
      expect(_key('scan-dock-resume'), findsOneWidget);
      expect(find.text('이어서'), findsOneWidget);
      expect(find.text('직접 일시정지했습니다'), findsOneWidget);
      // 사용자 일시정지는 지금처럼 경고 줄이 없다.
      expect(_key('scan-dock-warning'), findsNothing);
      await tester.tap(_key('scan-dock-resume'));
      expect((pauses, resumes), (1, 1));
      expect(tester.takeException(), isNull);
    });
  });

  group('student run view', () {
    test('note and help follow the negotiated policy', () {
      const sections = ScannerSession(
        id: 'a',
        generation: 1,
        kind: ScannerKind.student,
        inputPolicy: scannerCooperativeInputPolicy,
      );
      const sessionInput = ScannerSession(
        id: 'b',
        generation: 1,
        kind: ScannerKind.student,
        inputPolicy: scannerSessionInputPolicy,
      );
      expect(scanRunNoteTextFor(null), scanRunNoteText);
      expect(scanRunNoteTextFor(sections), scanRunNoteText);
      expect(scanRunNoteTextFor(sessionInput), scanRunNoteTextSessionInput);
      expect(scanRunNoteTextSessionInput, isNot(contains('승인')));
      expect(scanRunNoteTextSessionInput.split('\n'), hasLength(2));
      expect(scanRunHelpText(sections), scanRunHelpTextSections);
      expect(scanRunHelpText(sessionInput), scanRunHelpTextSessionInput);
      expect(scanRunHelpTextSessionInput, isNot(contains('승인')));
      expect(scanRunHelpTextSessionInput, contains('스스로 이어갑니다'));
    });

    testWidgets('auto wait, then the backend resumes by itself', (
      tester,
    ) async {
      final (service, controller) = await _startStudent(tester);
      _expectRunning(tester, controller);

      service.autoPause();
      await _settle(tester);
      _expectAutoWait(tester, controller);
      expect(
        _text(tester, 'scan-pause-reason-detail'),
        '사유: 게임 창 입력 감지 · 입력 대기(game_input_detected)',
      );

      // 시간이 지나도 앱이 이어서를 보내지 않는다(백엔드가 스스로 이어 간다).
      await tester.pump(const Duration(seconds: 5));
      expect(service.calls, isEmpty);
      _expectAutoWait(tester, controller);

      service.autoResume();
      await _settle(tester);
      _expectRunning(tester, controller);
      expect(service.calls, isEmpty);
      expect(ScanEndNotice.of(controller), isNull);
    });

    testWidgets('pausing during the auto wait becomes a user pause', (
      tester,
    ) async {
      final (service, controller) = await _startStudent(tester);
      service.autoPause();
      await _settle(tester);
      _expectAutoWait(tester, controller);

      await tester.tap(_key('scan-run-pause'));
      await _settle(tester);
      expect(service.calls, ['pause']);
      // 응답(paused · user)만으로도 사용자 일시정지다. 같은 멈춤의 사유가 바뀐 사건이 뒤따른다.
      _expectUserPause(tester, controller);
      service.userPaused();
      await _settle(tester);
      _expectUserPause(tester, controller);

      // 사용자 일시정지는 스스로 풀리지 않는다 — '이어서'를 눌러야 한다.
      await tester.pump(const Duration(seconds: 5));
      _expectUserPause(tester, controller);
      await tester.tap(_key('scan-run-resume'));
      await _settle(tester);
      expect(service.calls, ['pause', 'resume']);
      service.emit({'event_kind': 'resumed', 'reason': null});
      await _settle(tester);
      _expectRunning(tester, controller);
    });

    testWidgets('a pause_requested answer keeps the wait until the event', (
      tester,
    ) async {
      final (service, controller) = await _startStudent(tester);
      service.pauseControl = const ScannerSessionControl(
        accepted: true,
        controlState: ScannerControlState.pauseRequested,
        reason: ScannerPauseReason.user,
        resumeEffect: ScannerResumeEffect.unknown,
      );
      service.autoPause();
      await _settle(tester);
      await tester.tap(_key('scan-run-pause'));
      await _settle(tester);
      // 이미 멈춘 상태를 요청 중으로 되돌리지 않는다. 사유는 사건이 바꾼다.
      _expectAutoWait(tester, controller);
      service.userPaused();
      await _settle(tester);
      _expectUserPause(tester, controller);
    });

    testWidgets('a cooperative_sections_v1 session keeps today\'s wording', (
      tester,
    ) async {
      final (_, controller) = await _startStudent(
        tester,
        policy: scannerCooperativeInputPolicy,
      );
      expect(_text(tester, 'scan-run-note'), scanRunNoteText);
      expect(controller.autoResumeWait, isFalse);
    });
  });

  group('item dock', () {
    testWidgets('wait card, auto resume closes it, user pause keeps resume', (
      tester,
    ) async {
      final (service, controller, companions) = await _startItems(tester);
      service.progress(28);
      await _items(tester);
      expect(companions.last!.card, isNull);

      service.autoPause();
      await _items(tester);
      var state = companions.last!;
      expect(state.phase, ScanCompanionPhase.paused);
      expect(state.autoResume, isTrue);
      expect(state.chipLabel, '잠시 멈춤 · 입력 대기');
      expect(
        ScanHeaderStatus.of(controller).chipLabel,
        '아이템 스캔 잠시 멈춤 · 입력 대기 · 28',
      );
      expect(state.card?.title, '게임 창에 입력이 있어 잠시 멈췄습니다');
      expect(state.card?.body, '손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 28칸은 그대로 남습니다.');
      expect(state.pauseLabel, '멈춘 채 두기');
      expect(state.onResume, isNull);
      expect(state.onPause, isNotNull);
      expect(state.onCancel, isNotNull);

      // 자동 재개: 카드를 닫고 진행으로 돌아간다(알림 없음).
      service.autoResume();
      await _items(tester);
      state = companions.last!;
      expect(state.phase, ScanCompanionPhase.running);
      expect(state.autoResume, isFalse);
      expect(state.card, isNull);
      expect(state.chipLabel, '진행 중');
      expect(controller.sessionError, isNull);
      expect(ScanEndNotice.of(controller), isNull);
      expect(service.calls, isEmpty);

      // 다시 자동 대기 → 일시정지를 누르면 사용자 일시정지(이어서 있음).
      service.autoPause();
      await _items(tester);
      companions.last!.onPause!();
      await _items(tester);
      service.userPaused();
      await _items(tester);
      state = companions.last!;
      expect(service.calls, ['pause']);
      expect(state.phase, ScanCompanionPhase.paused);
      expect(state.autoResume, isFalse);
      expect(state.chipLabel, '일시정지');
      expect(state.card?.title, '직접 일시정지했습니다');
      expect(state.pauseLabel, '이어서');
      expect(state.onResume, isNotNull);
      expect(state.onPause, isNull);
    });
  });

  // ---- XB 회신(11-26 18:04, debug/g526/r42-cf-answers.md) · XB 제안 fixture ----
  group('XB fixture scanner_session_input_v1 (8 valid · 4 invalid)', () {
    final fixture =
        jsonDecode(
              File(
                '../contracts/fixtures/scanner_session_input_v1.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final valid = (fixture['valid'] as List).cast<Map<String, dynamic>>();
    final invalid = (fixture['invalid'] as List).cast<Map<String, dynamic>>();
    Map<String, dynamic> payloadOf(Map<String, dynamic> message) =>
        Map<String, dynamic>.from(message['payload'] as Map);
    const fixtureSession = 'synthetic-r42';

    test('fixture shape', () {
      expect(valid, hasLength(8));
      expect(invalid, hasLength(4));
    });

    test('valid start requests match what the client sends', () async {
      for (final message in valid.where((item) => item['type'] == 'request')) {
        final expected = payloadOf(message);
        final kind = ScannerKindWire.fromWire(expected['scan_kind'] as String);
        final wire = _Wire(sessionId: fixtureSession);
        await wire.start(kind);
        expect(wire.startRequest['method'], message['method']);
        for (final key in [
          'scan_kind',
          'input_policy',
          'resume_effect_version',
        ]) {
          expect(wire.startPayload[key], expected[key], reason: '$kind $key');
        }
        await wire.dispose();
      }
    });

    test('invalid start requests are never produced', () async {
      for (final message in invalid.where(
        (item) => item['type'] == 'request',
      )) {
        final rejected = payloadOf(message);
        final kind = ScannerKindWire.fromWire(rejected['scan_kind'] as String);
        final wire = _Wire(sessionId: fixtureSession);
        await wire.transport.start();
        final pending = wire.scanner.startScannerSession(kind, 'w1');
        final sent = Map<String, dynamic>.from(
          wire.lastRequest['payload'] as Map,
        );
        // 전술 로비는 정책을 싣지 않고, 인벤토리는 버전을 꼭 싣는다.
        expect(
          sent['input_policy'] == rejected['input_policy'] &&
              sent['resume_effect_version'] ==
                  rejected['resume_effect_version'],
          isFalse,
          reason: '$kind',
        );
        wire.process.respond(wire.lastRequest, {
          'session_id': fixtureSession,
          'generation': 1,
          'scan_kind': kind.wireName,
          if (kind != ScannerKind.tacticalLobby) ...{
            'input_policy': scannerSessionInputPolicy,
            'resume_effect_version': 1,
          },
        });
        await pending;
        await wire.dispose();
      }
    });

    final events = [
      for (final message in valid)
        if (message['type'] == 'event') payloadOf(message),
    ];

    test('valid events: auto pause → auto resume', () async {
      final wire = _Wire(sessionId: fixtureSession);
      await wire.start(ScannerKind.student, phase: false);
      expect(await wire.sendRaw(events[0]), isTrue);
      expect(
        wire.events.last.pauseReason,
        ScannerPauseReason.gameInputDetected,
      );
      expect(await wire.sendRaw(events[1]), isTrue);
      expect(wire.events.last.resumeReason, ScannerResumeReason.gameInputIdle);
      expect(wire.protocolErrors, isEmpty);
      await wire.dispose();
    });

    test(
      'valid: auto pause → user takeover (pause response + paused(user))',
      () async {
        final wire = _Wire(sessionId: fixtureSession);
        final session = await wire.start(ScannerKind.student, phase: false);
        expect(await wire.sendRaw(events[0]), isTrue);
        final response = valid.singleWhere(
          (item) => item['method'] == 'scanner.session.pause',
        );
        final pending = wire.scanner.pauseScannerSession(session);
        wire.process.respond(wire.lastRequest, payloadOf(response));
        final control = await pending;
        expect(control.accepted, isTrue);
        expect(control.reason, ScannerPauseReason.user);
        expect(await wire.sendRaw(events[2]), isTrue);
        expect(wire.events.last.pauseReason, ScannerPauseReason.user);
        await wire.dispose();
      },
    );

    final snapshots = valid
        .where((item) => item['method'] == 'scanner.session.snapshot')
        .toList();

    test('valid snapshot with input_control_diagnostics', () async {
      final wire = _Wire(sessionId: fixtureSession);
      final session = await wire.start(ScannerKind.student, phase: false);
      expect(snapshots, hasLength(2));
      final message = snapshots.first;
      final pending = wire.scanner.scannerSnapshot(session);
      wire.process.respond(wire.lastRequest, payloadOf(message));
      final snapshot = await pending;
      final diagnostics = snapshot.inputControlDiagnostics!;
      expect(diagnostics.inputGuardAvailable, isTrue);
      expect(diagnostics.approvalRequests, 0);
      expect(diagnostics.approvalExpirations, 0);
      expect(diagnostics.pauses, 1);
      expect(diagnostics.resumes, 1);
      expect(diagnostics.pauseReasons, {'game_input_detected': 1});
      expect(diagnostics.resumeReasons, {'game_input_idle': 1});
      expect(
        diagnostics.diagnosticLine,
        'input_control guard_available=true approval_requests=0 '
        'approval_expirations=0 pauses=1 resumes=1 '
        'pause_reasons=game_input_detected=1 resume_reasons=game_input_idle=1',
      );
      expect(snapshot.events.map((event) => event.eventKind), [
        ScannerEventKind.paused,
        ScannerEventKind.resumed,
      ]);
      expect(wire.protocolErrors, isEmpty);
      await wire.dispose();
    });

    test('⑥-b valid snapshot: focus wait → focus restored', () async {
      final wire = _Wire(sessionId: fixtureSession);
      final session = await wire.start(ScannerKind.student, phase: false);
      final pending = wire.scanner.scannerSnapshot(session);
      wire.process.respond(wire.lastRequest, payloadOf(snapshots.last));
      final snapshot = await pending;
      expect(snapshot.events.map((event) => event.pauseReason), [
        ScannerPauseReason.inputFocusChanged,
        null,
      ]);
      expect(
        snapshot.events.last.resumeReason,
        ScannerResumeReason.gameFocusRestored,
      );
      final diagnostics = snapshot.inputControlDiagnostics!;
      expect(diagnostics.pauseReasons, {'input_focus_changed': 1});
      expect(diagnostics.resumeReasons, {'game_focus_restored': 1});
      expect(wire.protocolErrors, isEmpty);
      await wire.dispose();
    });

    test('⑥-c snapshot: minimized wait → focus restored (XB candidate)', () async {
      final wire = _Wire(sessionId: fixtureSession);
      final session = await wire.start(ScannerKind.student, phase: false);
      final pending = wire.scanner.scannerSnapshot(session);
      Map<String, dynamic> event(int sequence, Map<String, dynamic> body) => {
        'protocol': 1,
        'type': 'event',
        'method': 'scanner.session.event',
        'payload': {
          'session_id': fixtureSession,
          'generation': 1,
          'scan_kind': 'student',
          'sequence': sequence,
          ...body,
        },
      };
      wire.process.respond(wire.lastRequest, {
        'session_id': fixtureSession,
        'generation': 1,
        'scan_kind': 'student',
        'last_sequence': 2,
        'events': [
          event(1, {
            'event_kind': 'paused',
            'reason': 'target_minimized',
            'resume_effect': 'continue',
          }),
          event(2, {'event_kind': 'resumed', 'reason': 'game_focus_restored'}),
        ],
        'terminal': null,
        'control_state': 'running',
        'reason': null,
        'candidates': <Object?>[],
        'input_policy': 'session_input_v1',
        'input_section': null,
        'resume_effect_version': 1,
        'input_control_diagnostics': {
          'input_guard_available': true,
          'approval_requests': 0,
          'approval_expirations': 0,
          'pauses': 1,
          'resumes': 1,
          'pause_reasons': {'target_minimized': 1},
          'resume_reasons': {'game_focus_restored': 1},
        },
      });
      final snapshot = await pending;
      expect(snapshot.events.map((event) => event.pauseReason), [
        ScannerPauseReason.targetMinimized,
        null,
      ]);
      expect(
        snapshot.events.last.resumeReason,
        ScannerResumeReason.gameFocusRestored,
      );
      final diagnostics = snapshot.inputControlDiagnostics!;
      expect(diagnostics.pauseReasons, {'target_minimized': 1});
      expect(diagnostics.resumeReasons, {'game_focus_restored': 1});
      expect(wire.protocolErrors, isEmpty);
      await wire.dispose();
    });

    final invalidEvents = [
      for (final message in invalid)
        if (message['type'] == 'event') payloadOf(message),
    ];
    for (final (index, payload) in invalidEvents.indexed) {
      test('invalid event $index (${payload['event_kind']} '
          '${payload['reason']}) is rejected', () async {
        final wire = _Wire(sessionId: fixtureSession);
        await wire.start(ScannerKind.student, phase: false);
        if (payload['sequence'] == 2) {
          expect(await wire.sendRaw(events[0]), isTrue);
        }
        expect(await wire.sendRaw(payload), isFalse);
        expect(wire.protocolErrors, isNotEmpty);
        expect(wire.transport.connection.value, BackendConnection.disconnected);
        await wire.dispose();
      });
    }
  });

  group('⑥-b focus wait (R-42-G6B-WIRE)', () {
    const focusPause = {
      'event_kind': 'paused',
      'reason': 'input_focus_changed',
      'resume_effect': 'continue',
    };
    const focusResume = {
      'event_kind': 'resumed',
      'reason': 'game_focus_restored',
    };

    for (final kind in [ScannerKind.student, ScannerKind.inventory]) {
      test('session_input_v1 ${kind.wireName}: focus wait, then restored', () async {
        final wire = _Wire();
        await wire.start(kind);
        expect(await wire.send(focusPause), isTrue);
        expect(
          wire.events.last.pauseReason,
          ScannerPauseReason.inputFocusChanged,
        );
        expect(await wire.send(focusResume), isTrue);
        expect(
          wire.events.last.resumeReason,
          ScannerResumeReason.gameFocusRestored,
        );
        expect(wire.protocolErrors, isEmpty);
        await wire.dispose();
      });
    }

    test('game_focus_restored is not a pause reason', () async {
      final wire = _Wire();
      await wire.start(ScannerKind.student);
      expect(
        await wire.send({
          'event_kind': 'paused',
          'reason': 'game_focus_restored',
          'resume_effect': 'continue',
        }),
        isFalse,
      );
      await wire.dispose();
    });

    test('control answer with input_focus_changed in session_input_v1', () async {
      final wire = _Wire();
      final session = await wire.start(ScannerKind.student);
      final pending = wire.scanner.pauseScannerSession(session);
      wire.process.respond(wire.lastRequest, {
        'accepted': true,
        'control_state': 'paused',
        'reason': 'input_focus_changed',
        'terminal': null,
        'resume_effect': 'continue',
      });
      expect((await pending).reason, ScannerPauseReason.inputFocusChanged);
      await wire.dispose();
    });

    test('the model sets', () {
      expect(
        ScannerPauseReason.values.where(ScannerPauseReason.sessionInputAllows),
        [
          ScannerPauseReason.user,
          ScannerPauseReason.targetMinimized,
          ScannerPauseReason.inputFocusChanged,
          ScannerPauseReason.gameInputDetected,
        ],
      );
      expect(
        ScannerResumeReason.fromWire('game_focus_restored'),
        ScannerResumeReason.gameFocusRestored,
      );
      expect(ScannerPauseReason.inputFocusChanged.isSessionInput, isFalse);
      expect(ScannerPauseReason.inputFocusChanged.isInputSection, isTrue);
    });

    test('wording: no resume button wording, its own status line', () {
      final card = scanQueuePausedCard(
        ScannerPauseReason.inputFocusChanged,
        40,
        focusWait: true,
      );
      expect(card.title, '게임 창이 뒤로 가 잠시 멈췄습니다');
      expect(card.body, '손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 40칸은 그대로 남습니다.');
      expect(card.body, isNot(contains('이어서')));
      expect(card.tone, AppTones.warn);
      // C안 세션의 같은 사유는 지금 카드 그대로다.
      expect(
        scanQueuePausedCard(ScannerPauseReason.inputFocusChanged, 40).title,
        isNot(scanFocusResumeWaitTitle),
      );
      expect(scanAutoResumeStatusText(focus: true), '잠시 멈춤 · 게임 창 대기');
      expect(scanAutoResumeStatusText(focus: false), '잠시 멈춤 · 입력 대기');
      expect(scanFocusResumeWaitText, isNot(contains('이어서')));
      const header = ScanHeaderStatus(
        activity: ScanHeaderActivity.paused,
        current: 3,
        total: 10,
        autoResume: true,
        autoResumeFocus: true,
      );
      expect(header.chipLabel, '학생 스캔 잠시 멈춤 · 게임 창 대기 · 3 / 10');
      expect(
        header,
        isNot(
          const ScanHeaderStatus(
            activity: ScanHeaderActivity.paused,
            current: 3,
            total: 10,
            autoResume: true,
          ),
        ),
      );
    });

    testWidgets('student run view: focus wait, then the backend resumes', (
      tester,
    ) async {
      final (service, controller) = await _startStudent(tester);
      _expectRunning(tester, controller);
      service.emit(focusPause);
      await _settle(tester);
      expect(controller.pauseReason, ScannerPauseReason.inputFocusChanged);
      expect(controller.autoResumeWait, isTrue);
      expect(controller.autoResumeFocusWait, isTrue);
      expect(_text(tester, 'scan-run-note'), scanFocusResumeWaitText);
      expect(_chip(tester), '잠시 멈춤 · 게임 창 대기');
      expect(
        ScanHeaderStatus.of(controller).chipLabel,
        startsWith('학생 스캔 잠시 멈춤 · 게임 창 대기'),
      );
      expect(_key('scan-run-resume'), findsNothing);
      expect(
        tester.widget<TonalButton>(_key('scan-run-pause')).label,
        '멈춘 채 두기',
      );
      await tester.pump(const Duration(seconds: 5));
      expect(service.calls, isEmpty);
      service.emit(focusResume);
      await _settle(tester);
      _expectRunning(tester, controller);
      expect(service.calls, isEmpty);
    });
  });

  group('⑥-c minimized wait · wording split (R-42-G6C-PAIR)', () {
    const minimizedPause = {
      'event_kind': 'paused',
      'reason': 'target_minimized',
      'resume_effect': 'continue',
    };
    const focusResume = {
      'event_kind': 'resumed',
      'reason': 'game_focus_restored',
    };

    for (final kind in [ScannerKind.student, ScannerKind.inventory]) {
      test('session_input_v1 ${kind.wireName}: minimized wait, then restored', () async {
        final wire = _Wire();
        await wire.start(kind);
        expect(await wire.send(minimizedPause), isTrue);
        expect(wire.events.last.pauseReason, ScannerPauseReason.targetMinimized);
        expect(await wire.send(focusResume), isTrue);
        expect(
          wire.events.last.resumeReason,
          ScannerResumeReason.gameFocusRestored,
        );
        expect(wire.protocolErrors, isEmpty);
        await wire.dispose();
      });
    }

    test('wording: split by scan kind, one promise for now', () {
      expect(scanStudentResumeOnIdleBody, '손을 떼고 3초가 지나면 자동으로 이어 갑니다.');
      expect(scanInventoryResumeOnIdleBody, '손을 떼고 3초가 지나면 자동으로 이어 갑니다.');
      expect(
        scanResumeOnIdleBody(ScannerKind.student),
        scanStudentResumeOnIdleBody,
      );
      expect(
        scanResumeOnIdleBody(ScannerKind.inventory),
        scanInventoryResumeOnIdleBody,
      );
      expect(scanResumeOnIdleBody(null), scanInventoryResumeOnIdleBody);
      expect(scanAutoResumeWaitBody, scanInventoryResumeOnIdleBody);
      expect(scanFocusResumeWaitBody, scanInventoryResumeOnIdleBody);
      expect(
        scanResumeWaitText(scanMinimizedResumeWaitTitle, ScannerKind.student),
        scanMinimizedResumeWaitText,
      );
      expect(
        scanMinimizedResumeWaitText,
        '게임 창이 최소화되어 잠시 멈췄습니다. 손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 칸은 그대로 남습니다.',
      );
      expect(scanMinimizedResumeWaitText, isNot(contains('이어서')));
      expect(
        scanRunNoteTextSessionInput,
        '게임 창이 앞으로 나오니 기다려 주십시오.\n'
        '다른 창을 누르거나 게임을 건드려도 손을 떼면 스스로 이어갑니다.',
      );
      expect(scanRunHelpTextSessionInput, startsWith('스캔하는 동안에는 PC를 쓰지 않는 것이 기본입니다.'));
      expect(scanRunHelpTextSessionInput, contains('손을 떼면 스스로 이어갑니다'));
      // C안 · 옛 세션 문구는 그대로다.
      expect(scanRunNoteText, contains('클릭이 필요한 구간은 승인을 묻습니다.'));
    });

    test('inventory card: minimized wait is not the C안 resume card', () {
      final card = scanQueuePausedCard(
        ScannerPauseReason.targetMinimized,
        12,
        focusWait: true,
      );
      expect(card.title, '게임 창이 최소화되어 잠시 멈췄습니다');
      expect(card.body, '손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 12칸은 그대로 남습니다.');
      expect(card.body, isNot(contains('이어서')));
      expect(card.tone, AppTones.warn);
      // C안 · 옛 세션의 최소화는 지금 그대로 '이어서' 카드다.
      expect(
        scanQueuePausedCard(ScannerPauseReason.targetMinimized, 12).body,
        contains('이어서'),
      );
    });

    testWidgets('student run view: minimized wait, then the backend resumes', (
      tester,
    ) async {
      final (service, controller) = await _startStudent(tester);
      _expectRunning(tester, controller);
      service.emit(minimizedPause);
      await _settle(tester);
      expect(controller.pauseReason, ScannerPauseReason.targetMinimized);
      expect(controller.autoResumeWait, isTrue);
      expect(controller.autoResumeFocusWait, isTrue);
      expect(_text(tester, 'scan-run-note'), scanMinimizedResumeWaitText);
      expect(_chip(tester), '잠시 멈춤 · 게임 창 대기');
      expect(_key('scan-run-resume'), findsNothing);
      expect(
        tester.widget<TonalButton>(_key('scan-run-pause')).label,
        '멈춘 채 두기',
      );
      await tester.pump(const Duration(seconds: 5));
      expect(service.calls, isEmpty);
      service.emit(focusResume);
      await _settle(tester);
      _expectRunning(tester, controller);
      expect(service.calls, isEmpty);
    });

    testWidgets('C안 session: minimized stays a resume pause', (tester) async {
      final (service, controller) = await _startStudent(
        tester,
        policy: scannerCooperativeInputPolicy,
      );
      service.emit(minimizedPause);
      await _settle(tester);
      expect(controller.pauseReason, ScannerPauseReason.targetMinimized);
      expect(controller.autoResumeWait, isFalse);
      expect(controller.pausedLabel, contains('이어서'));
    });
  });

  group('decoder rules from the XB answers', () {
    // #7: 새 정책의 pause 사유는 user · game_input_detected · target_minimized뿐.
    test('#7 input_detected is not a session_input_v1 pause reason', () async {
      final wire = _Wire();
      await wire.start(ScannerKind.student);
      expect(
        await wire.send({
          'event_kind': 'paused',
          'reason': 'input_detected',
          'resume_effect': 'continue',
        }),
        isFalse,
      );
      await wire.dispose();
    });

    test('#7 target_minimized stays a manual-resume reason', () async {
      final wire = _Wire();
      await wire.start(ScannerKind.inventory);
      expect(
        await wire.send({
          'event_kind': 'paused',
          'reason': 'target_minimized',
          'resume_effect': 'continue',
        }),
        isTrue,
      );
      await wire.dispose();
    });

    test('#7 control input_detected is rejected in session_input_v1', () async {
      final wire = _Wire();
      final session = await wire.start(ScannerKind.student);
      final pending = wire.scanner.pauseScannerSession(session);
      wire.process.respond(wire.lastRequest, {
        'accepted': true,
        'control_state': 'paused',
        'reason': 'input_detected',
        'terminal': null,
        'resume_effect': 'continue',
      });
      await expectLater(pending, throwsA(isA<BackendProtocolException>()));
      await wire.dispose();
    });

    test('#7 a cooperative session still takes input_detected', () async {
      final wire = _Wire(propose: false);
      await wire.start(
        ScannerKind.student,
        echo: scannerCooperativeInputPolicy,
      );
      expect(
        await wire.send({
          'event_kind': 'paused',
          'reason': 'input_detected',
          'resume_effect': 'continue',
        }),
        isTrue,
      );
      await wire.dispose();
    });

    // #3: 새 정책은 재승인 상태가 없다.
    test('#3 reapprove is rejected in session_input_v1, kept in C안', () async {
      final wire = _Wire();
      await wire.start(ScannerKind.student);
      expect(
        await wire.send({
          'event_kind': 'paused',
          'reason': 'user',
          'resume_effect': 'reapprove',
        }),
        isFalse,
      );
      await wire.dispose();
      final old = _Wire(propose: false);
      await old.start(ScannerKind.student, echo: scannerCooperativeInputPolicy);
      expect(
        await old.send({
          'event_kind': 'paused',
          'reason': 'user',
          'resume_effect': 'reapprove',
        }),
        isTrue,
      );
      await old.dispose();
    });

    // #3: 자동 대기는 pause_requested/unknown을 거친다(snapshot · control).
    test('#3 snapshot pause_requested with game_input_detected', () async {
      final wire = _Wire();
      final session = await wire.start(ScannerKind.student);
      final pending = wire.scanner.scannerSnapshot(session);
      final snapshot = _snapshot(
        controlState: 'pause_requested',
        reason: 'game_input_detected',
        events: const [],
      )..['resume_effect'] = 'unknown';
      wire.process.respond(wire.lastRequest, snapshot);
      final read = await pending;
      expect(read.controlState, ScannerControlState.pauseRequested);
      expect(read.reason, ScannerPauseReason.gameInputDetected);
      expect(read.resumeEffect, ScannerResumeEffect.unknown);
      await wire.dispose();
    });

    // #11: 새 정책도 input_failure v2를 받는다.
    test(
      '#11 input_failure version 2 in a session_input_v1 terminal',
      () async {
        final wire = _Wire();
        await wire.start(ScannerKind.inventory);
        expect(
          await wire.send({
            'event_kind': 'terminal',
            'outcome': 'failed',
            'error': {'code': 'input_focus_changed', 'message': 'focus'},
            'input_failure': _inputFailureV2,
          }),
          isTrue,
        );
        expect(wire.events.last.inputFailure?.version, 2);
        await wire.dispose();
        final none = _Wire(propose: false);
        await none.start(ScannerKind.inventory, echo: null, echoVersion: false);
        expect(
          await none.send({
            'event_kind': 'terminal',
            'outcome': 'failed',
            'input_failure': _inputFailureV2,
          }),
          isFalse,
        );
        await none.dispose();
      },
    );

    // #9: input_control_diagnostics는 새 정책 snapshot만, schema 꼴 그대로.
    test('#9 diagnostics shape is strict', () {
      const ok = {
        'input_guard_available': false,
        'approval_requests': 0,
        'approval_expirations': 0,
        'pauses': 2,
        'resumes': 1,
        'pause_reasons': {'user': 1, 'game_input_detected': 1},
        'resume_reasons': {'user': 1},
      };
      expect(ScannerInputControlDiagnostics.isValidWire(ok), isTrue);
      expect(
        ScannerInputControlDiagnostics.fromWire(ok).diagnosticLine,
        'input_control guard_available=false approval_requests=0 '
        'approval_expirations=0 pauses=2 resumes=1 '
        'pause_reasons=game_input_detected=1,user=1 resume_reasons=user=1',
      );
      for (final MapEntry(key: name, value: wrong) in <String, Object?>{
        'extra key': {...ok, 'idle_ms': 500},
        'missing key': Map.of(ok)..remove('resumes'),
        'negative count': {...ok, 'pauses': -1},
        'float count': {...ok, 'resumes': 1.0},
        'string guard': {...ok, 'input_guard_available': 'true'},
        'unknown pause reason': {
          ...ok,
          'pause_reasons': {'input_detected': 1},
        },
        'unknown resume reason': {
          ...ok,
          'resume_reasons': {'game_input_detected': 1},
        },
        'not an object': 'diagnostics',
      }.entries) {
        expect(
          ScannerInputControlDiagnostics.isValidWire(wrong),
          isFalse,
          reason: name,
        );
        expect(
          () => ScannerInputControlDiagnostics.fromWire(wrong),
          throwsFormatException,
          reason: name,
        );
      }
    });

    test(
      '#9 a cooperative snapshot rejects input_control_diagnostics',
      () async {
        final wire = _Wire(propose: false);
        final session = await wire.start(
          ScannerKind.student,
          echo: scannerCooperativeInputPolicy,
        );
        final pending = wire.scanner.scannerSnapshot(session);
        wire.process.respond(
          wire.lastRequest,
          _snapshot(
              policy: scannerCooperativeInputPolicy,
              events: const [],
              reason: 'user',
            )
            ..['input_control_diagnostics'] = {
              'input_guard_available': true,
              'approval_requests': 0,
              'approval_expirations': 0,
              'pauses': 0,
              'resumes': 0,
              'pause_reasons': <String, int>{},
              'resume_reasons': <String, int>{},
            },
        );
        await expectLater(pending, throwsA(isA<BackendProtocolException>()));
        await wire.dispose();
      },
    );

    // #8: 새 정책의 실패 끝 코드 문구.
    test('#8 terminal codes have app wording', () {
      for (final code in [
        'input_guard_unavailable',
        'target_closed',
        'target_not_found',
        'target_unsupported',
        'input_focus_changed',
        'input_geometry_changed',
        'input_transition_unverified',
        'input_release_failed',
      ]) {
        expect(scanEndCodeText(code), isNotNull, reason: code);
      }
    });
  });

  group('switch on (CM 11-26 17:45 · XB #1 · #14)', () {
    test(
      'ProcessAppService proposes session_input_v1 for student and inventory',
      () async {
        final process = _FakeProcess();
        final service = ProcessAppService(
          PlanningProtocolClient(() async => process),
        );
        Map<String, dynamic> last() =>
            jsonDecode(process.writes.last) as Map<String, dynamic>;
        await service.reconnect();
        for (final (index, kind) in [
          ScannerKind.student,
          ScannerKind.inventory,
          ScannerKind.tacticalLobby,
        ].indexed) {
          final pending = service.startScannerSession(kind, 'w1');
          await Future<void>.delayed(Duration.zero);
          final request = last();
          expect(request['method'], 'scanner.session.start');
          final payload = request['payload'] as Map;
          if (kind == ScannerKind.tacticalLobby) {
            expect(payload.containsKey('input_policy'), isFalse);
            expect(payload.containsKey('resume_effect_version'), isFalse);
          } else {
            expect(
              payload['input_policy'],
              'session_input_v1',
              reason: '$kind',
            );
            expect(payload['resume_effect_version'], 1, reason: '$kind');
          }
          // R-89(㉑): 앱은 아이템 시작에만 결과 이벤트 버전을 신청한다 — 응답은 같은 값을 되돌려 준다.
          expect(
            payload['inventory_events_version'],
            kind == ScannerKind.inventory ? 1 : null,
            reason: '$kind',
          );
          process.respond(request, {
            'session_id': 'switch-$index',
            'generation': 1,
            'scan_kind': kind.wireName,
            if (kind != ScannerKind.tacticalLobby) ...{
              'input_policy': 'session_input_v1',
              'resume_effect_version': 1,
            },
            if (kind == ScannerKind.inventory) 'inventory_events_version': 1,
          });
          final session = await pending;
          expect(session.sessionInput, kind != ScannerKind.tacticalLobby);
        }
        await service.dispose();
      },
    );

    test(
      'proposeSessionInput: false keeps the C안 student start (old-policy E2E only)',
      () async {
        final process = _FakeProcess();
        final service = ProcessAppService(
          PlanningProtocolClient(() async => process),
          proposeSessionInput: false,
        );
        await service.reconnect();
        final pending = service.startScannerSession(ScannerKind.student, 'w1');
        await Future<void>.delayed(Duration.zero);
        final request = jsonDecode(process.writes.last) as Map<String, dynamic>;
        expect(
          (request['payload'] as Map)['input_policy'],
          scannerCooperativeInputPolicy,
        );
        process.respond(request, {
          'session_id': 'old-1',
          'generation': 1,
          'scan_kind': 'student',
          'input_policy': scannerCooperativeInputPolicy,
          'resume_effect_version': 1,
        });
        expect((await pending).cooperativeInput, isTrue);
        await service.dispose();
      },
    );
  });
}

const _inputFailureV2 = {
  'version': 2,
  'action': 'click',
  'stage': 'occlusion',
  'target_class': 'unity',
  'foreground': null,
  'hit': {'same_process': false, 'same_root': false, 'window_class': 'planner'},
};
