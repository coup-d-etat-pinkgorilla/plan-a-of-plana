// CP1b: C안 입력 전용 구간 wire v1(debug/xb_followup_20261103/c-input-sections-wire-v1.md) 소비 — strict decoder ·
// 학생만 opt-in 협상 · protocol 층 opt-in 세션 검사 · main fixture 7 timeline을 실제 클라이언트(가짜 process)로 재생.
// 실제 시간 대기 없음(이벤트 고리만 넘긴다).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_scan_diagnostic.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath =
    '../contracts/fixtures/scanner_cooperative_sections_v1.json';
const _schemaPath = '../contracts/scanner-protocol-v1.schema.json';

const _caseNames = [
  'approved',
  'declined',
  'expired',
  'cancelled',
  'input_interrupted',
  'duplicate_answer',
  'generation_changed',
];

Map<String, dynamic> _fixture() =>
    jsonDecode(File(_fixturePath).readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _timeline(String name) => [
  for (final message
      in ((_fixture()['cases'] as List).firstWhere(
                (item) => (item as Map)['name'] == name,
              )
              as Map)['timeline']
          as List)
    Map<String, dynamic>.from(message as Map),
];

const _lease = '00000000-0000-4000-8000-000000000001';

Map<String, dynamic> _section(String state, {String? outcome}) => {
  'version': 1,
  'lease_id': _lease,
  'state': state,
  'operation': 'key_fallback',
  'reason': 'background_unavailable',
  if (state == 'requested') ...{
    'request_timeout_ms': 60000,
    'max_active_ms': 30000,
    'idle_ms': 500,
    'arming_timeout_ms': 5000,
  },
  if (state == 'arming') ...{
    'max_active_ms': 30000,
    'idle_ms': 500,
    'arming_timeout_ms': 5000,
  },
  if (state == 'active') 'max_active_ms': 30000,
  if (state == 'ended') 'outcome': outcome ?? 'completed',
};

Map<String, dynamic> _sectionEvent(
  String kind,
  Map<String, dynamic> section, {
  String sessionId = 's1',
  String scanKind = 'student',
  int sequence = 1,
}) => {
  'session_id': sessionId,
  'generation': 1,
  'sequence': sequence,
  'scan_kind': scanKind,
  'event_kind': kind,
  'input_section': section,
};

Map<String, dynamic> _inputFailure({
  int version = 1,
  String targetClass = 'unity',
  String windowClass = 'dialog',
}) => {
  'version': version,
  'action': 'click',
  'stage': 'occlusion',
  'target_class': targetClass,
  'foreground': null,
  'hit': {
    'same_process': false,
    'same_root': false,
    'window_class': windowClass,
  },
};

Map<String, dynamic> _snapshotWire({
  String scanKind = 'student',
  Map<String, Object?> extra = const {},
}) => {
  'session_id': 's1',
  'generation': 1,
  'scan_kind': scanKind,
  'last_sequence': 0,
  'terminal': null,
  'control_state': 'running',
  'reason': null,
  'events': <dynamic>[],
  'candidates': <dynamic>[],
  ...extra,
};

class _Process implements BackendProcessHandle {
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

  List<Map<String, dynamic>> get requests => [
    for (final line in writes)
      Map<String, dynamic>.from(jsonDecode(line) as Map),
  ];

  Map<String, dynamic> last(String method) =>
      requests.lastWhere((item) => item['method'] == method);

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

/// 실제 PlanningProtocolClient + ScannerProtocolClient(가짜 process).
class _Harness {
  _Harness() {
    transport = PlanningProtocolClient(() async => process);
    scanner = ScannerProtocolClient(transport);
    subscription = scanner.scannerEvents.listen(
      events.add,
      onError: errors.add,
    );
  }

  final process = _Process();
  late final PlanningProtocolClient transport;
  late final ScannerProtocolClient scanner;
  late final StreamSubscription<ScannerEvent> subscription;
  final events = <ScannerEvent>[];
  final errors = <Object>[];

  bool get connected =>
      transport.connection.value == BackendConnection.connected;

  Future<void> open() => transport.start();

  Future<void> close() async {
    await subscription.cancel();
    await scanner.dispose();
    await transport.dispose();
  }

  /// [kind] 세션을 시작하고 [response]로 답한다.
  Future<ScannerSession> start(
    ScannerKind kind,
    Map<String, dynamic> response, {
    InventoryScanProfile? profile,
  }) async {
    final started = scanner.startScannerSession(
      kind,
      'w1',
      inventoryScanProfile: profile,
    );
    await pumpEventQueue();
    process.respond(process.last('scanner.session.start'), response);
    return started;
  }

  Future<ScannerSession> startStudent({String sessionId = 's1'}) =>
      start(ScannerKind.student, {
        'session_id': sessionId,
        'generation': 1,
        'scan_kind': 'student',
        'student_scan_mode': 'single',
        'input_policy': scannerCooperativeInputPolicy,
        'resume_effect_version': 1,
      });
}

/// fixture 한 case를 순서대로 재생한 결과.
class _Replay {
  ScannerSession? session;
  final receipts = <String, ScannerInputReceipt>{};
  final sent = <String, Map<String, dynamic>>{};
  Map<String, dynamic>? cancelResponse;
}

Future<_Replay> _replay(_Harness harness, String name) async {
  final replay = _Replay();
  final pending = <String, Future<Object?>>{};
  for (final message in _timeline(name)) {
    final payload = Map<String, dynamic>.from(message['payload'] as Map);
    switch (message['type']) {
      case 'request':
        final id = message['id'] as String;
        final method = message['method'] as String;
        final Future<Object?> future = switch (method) {
          'scanner.session.start' => harness.scanner.startScannerSession(
            ScannerKind.student,
            payload['target_id'] as String,
          ),
          'scanner.session.input.answer' =>
            harness.scanner.answerScannerInputSection(
              // 세대가 바뀐 case는 fixture 그대로 옛 세대로 보낸다(화면 컨트롤러는 지금 세션만 쓴다).
              ScannerSession(
                id: payload['session_id'] as String,
                generation: payload['generation'] as int,
                kind: ScannerKind.student,
                inputPolicy: scannerCooperativeInputPolicy,
              ),
              leaseId: payload['lease_id'] as String,
              decision: ScannerInputDecision.values.byName(
                payload['decision'] as String,
              ),
            ),
          'scanner.session.cancel' => harness.scanner.cancelScannerSession(
            replay.session!,
          ),
          _ => throw StateError('unexpected request $method'),
        };
        await pumpEventQueue();
        final written = harness.process.last(method);
        if (method == 'scanner.session.start') {
          // 학생 시작은 지금 요청(모드 · 진단 포함) + 정책. fixture는 최소 꼴이다.
          final sentPayload = written['payload'] as Map;
          for (final key in payload.keys) {
            expect(sentPayload[key], payload[key], reason: '$name start $key');
          }
        } else {
          expect(written['payload'], payload, reason: '$name $id');
        }
        replay.sent[id] = written;
        pending[id] = future;
      case 'response':
        final id = message['id'] as String;
        // SF1R: 이 fixture는 재개 결과 이전 꼴이다. 학생 시작은 버전도 협상하므로 echo만 겹친다.
        harness.process.respond(replay.sent[id]!, {
          ...payload,
          if (message['method'] == 'scanner.session.start')
            'resume_effect_version': 1,
        });
        await pumpEventQueue();
        final result = await pending[id];
        switch (result) {
          case final ScannerSession session:
            replay.session = session;
          case final ScannerInputReceipt receipt:
            replay.receipts[id] = receipt;
          case final Map<String, dynamic> response:
            replay.cancelResponse = response;
        }
      case 'event':
        // SF1R: 같은 까닭으로 paused에 값만 겹친다(구간 · 사유 규칙은 fixture 그대로).
        harness.process.event({
          ...payload,
          if (payload['event_kind'] == 'paused') 'resume_effect': 'unknown',
        });
        await pumpEventQueue();
    }
  }
  return replay;
}

/// fixture event를 (종류, 구간 state, outcome, pause reason)으로.
List<(String, String?, String?, Object?)> _expectedEvents(String name) => [
  for (final message in _timeline(name))
    if (message['type'] == 'event')
      (
        (message['payload'] as Map)['event_kind'] as String,
        ((message['payload'] as Map)['input_section'] as Map?)?['state']
            as String?,
        ((message['payload'] as Map)['input_section'] as Map?)?['outcome']
            as String?,
        (message['payload'] as Map)['reason'],
      ),
];

List<(String, String?, String?, Object?)> _decodedEvents(
  List<ScannerEvent> events,
) => [
  for (final event in events)
    (
      event.eventKind.wireName,
      event.inputSection?.state.wireName,
      event.inputSection?.outcome?.wireName,
      event.pauseReason?.wireName,
    ),
];

void main() {
  test('main fixture and schema are the XB main selection', () {
    expect(File(_fixturePath).existsSync(), isTrue);
    expect(File(_schemaPath).existsSync(), isTrue);
    expect(_fixture()['input_policy'], scannerCooperativeInputPolicy);
    expect([
      for (final item in _fixture()['cases'] as List) (item as Map)['name'],
    ], _caseNames);
  });

  test('schema enums match the decoder enums', () {
    final defs =
        (jsonDecode(File(_schemaPath).readAsStringSync()) as Map)[r'$defs']
            as Map;
    final variants = (defs['inputSection'] as Map)['oneOf'] as List;
    Set<String> enumOf(Map variant, String key) => {
      ...((variant['properties'] as Map)[key] as Map)['enum'] as List,
    }.cast<String>();
    expect({
      for (final variant in variants)
        ((variant as Map)['properties'] as Map)['state']['const'],
    }, ScannerInputSectionState.values.map((item) => item.wireName).toSet());
    expect(
      enumOf(variants.first as Map, 'operation'),
      ScannerInputSectionOperation.values.map((item) => item.wireName).toSet(),
    );
    expect(
      enumOf(variants.first as Map, 'reason'),
      ScannerInputSectionReason.values.map((item) => item.wireName).toSet(),
    );
    expect(
      enumOf(variants.last as Map, 'outcome'),
      ScannerInputSectionOutcome.values.map((item) => item.wireName).toSet(),
    );
    final eventKinds =
        (((defs['event'] as Map)['properties'] as Map)['payload']
                as Map)['properties']['event_kind']['enum']
            as List;
    expect(
      eventKinds.toSet(),
      ScannerEventKind.values.map((item) => item.wireName).toSet(),
    );
    final reasons =
        ((defs['sessionControl'] as Map)['properties'] as Map)['reason']['enum']
            as List;
    expect(
      reasons.whereType<String>().toSet(),
      ScannerPauseReason.values.map((item) => item.wireName).toSet(),
    );
  });

  group('strict input_section decoder', () {
    test('each state takes exactly its own fields', () {
      for (final state in ['requested', 'arming', 'active', 'ended']) {
        final section = ScannerInputSection.fromWire(_section(state));
        expect(section.state.wireName, state);
        expect(section.leaseId, _lease);
        expect(section.operation, ScannerInputSectionOperation.keyFallback);
        expect(
          section.outcome,
          state == 'ended' ? ScannerInputSectionOutcome.completed : isNull,
        );
      }
    });

    final rejected = <String, Object?>{
      'extra field on requested': {
        ..._section('requested'),
        'outcome': 'completed',
      },
      'extra field on active': {..._section('active'), 'idle_ms': 500},
      'missing field': Map<String, dynamic>.from(_section('requested'))
        ..remove('idle_ms'),
      'missing outcome': Map<String, dynamic>.from(_section('ended'))
        ..remove('outcome'),
      'float number': {..._section('requested'), 'request_timeout_ms': 60000.0},
      'bool version': {..._section('requested'), 'version': true},
      'string version': {..._section('requested'), 'version': '1'},
      'version 2': {..._section('requested'), 'version': 2},
      'null number': {..._section('active'), 'max_active_ms': null},
      'other limit': {..._section('requested'), 'request_timeout_ms': 59999},
      'unknown state': {..._section('ended'), 'state': 'paused'},
      'unknown operation': {..._section('active'), 'operation': 'click'},
      'unknown reason': {..._section('active'), 'reason': 'user'},
      'unknown outcome': {..._section('ended'), 'outcome': 'timeout'},
      'uppercase lease': {
        ..._section('active'),
        'lease_id': 'AAAAAAAA-0000-4000-8000-00000000000A',
      },
      'non v4 lease': {
        ..._section('active'),
        'lease_id': '00000000-0000-1000-8000-000000000001',
      },
      'not an object': 'requested',
    };
    for (final MapEntry(key: name, value: wire) in rejected.entries) {
      test('rejects $name', () {
        expect(() => ScannerInputSection.fromWire(wire), throwsFormatException);
        expect(ScannerInputSection.isValidWire(wire), isFalse);
      });
    }

    test('events carry exactly one matching section', () {
      final ok = ScannerEvent.fromPayload(
        _sectionEvent('input_section_required', _section('requested')),
      );
      expect(ok.eventKind, ScannerEventKind.inputSectionRequired);
      expect(ok.inputSection!.state, ScannerInputSectionState.requested);
      for (final bad in [
        _sectionEvent('input_section_required', _section('ended')),
        _sectionEvent('input_section_active', _section('requested')),
        _sectionEvent('input_section_ended', _section('active')),
        {
          ..._sectionEvent('input_section_ended', _section('ended')),
          'reason': null,
        },
        Map<String, dynamic>.from(
          _sectionEvent('input_section_active', _section('active')),
        )..remove('input_section'),
        _sectionEvent('input_section_armed', _section('arming')),
      ]) {
        expect(() => ScannerEvent.fromPayload(bad), throwsFormatException);
      }
    });

    test('receipts take exactly three fields', () {
      final receipt = ScannerInputReceipt.fromWire({
        'accepted': false,
        'state': null,
        'reason': 'stale_generation',
      });
      expect(receipt.accepted, isFalse);
      expect(receipt.state, isNull);
      expect(receipt.reason, ScannerInputReceiptReason.staleGeneration);
      for (final bad in <Object?>[
        {'accepted': true, 'state': 'arming'},
        {'accepted': true, 'state': 'arming', 'reason': 'approved', 'id': 1},
        {'accepted': 'true', 'state': 'arming', 'reason': 'approved'},
        {'accepted': 1, 'state': 'arming', 'reason': 'approved'},
        {'accepted': true, 'state': 'paused', 'reason': 'approved'},
        {'accepted': true, 'state': 'arming', 'reason': 'ok'},
        null,
      ]) {
        expect(() => ScannerInputReceipt.fromWire(bad), throwsFormatException);
      }
    });

    test('pause reasons know the three opt-in reasons', () {
      for (final wire in [
        'input_section_declined',
        'input_section_expired',
        'input_section_unavailable',
      ]) {
        expect(ScannerPauseReason.fromWire(wire).isInputSection, isTrue);
      }
      expect(ScannerPauseReason.user.isInputSection, isFalse);
      expect(
        () => ScannerPauseReason.fromWire('input_section_lost'),
        throwsFormatException,
      );
    });

    test('input_failure version 1 refuses planner, version 2 takes it', () {
      expect(
        () =>
            ScannerInputFailure.fromWire(_inputFailure(targetClass: 'planner')),
        throwsFormatException,
      );
      expect(
        () =>
            ScannerInputFailure.fromWire(_inputFailure(windowClass: 'planner')),
        throwsFormatException,
      );
      final v2 = ScannerInputFailure.fromWire(
        _inputFailure(
          version: 2,
          targetClass: 'planner',
          windowClass: 'planner',
        ),
      );
      expect(v2.version, 2);
      expect(v2.targetClass, ScannerWindowClass.planner);
      expect(v2.hit!.windowClass, ScannerWindowClass.planner);
      expect(ScannerInputFailure.fromWire(_inputFailure()).version, 1);
      expect(
        () => ScannerInputFailure.fromWire({..._inputFailure(), 'version': 3}),
        throwsFormatException,
      );
    });

    test('snapshot keeps input_policy and input_section together', () {
      final legacy = ScannerSessionSnapshot.fromWire(_snapshotWire());
      expect(legacy.inputPolicy, isNull);
      expect(legacy.hasInputSection, isFalse);
      final optIn = ScannerSessionSnapshot.fromWire(
        _snapshotWire(
          extra: {
            'input_policy': scannerCooperativeInputPolicy,
            'input_section': _section('arming'),
          },
        ),
      );
      expect(optIn.inputPolicy, scannerCooperativeInputPolicy);
      expect(optIn.inputSection!.state, ScannerInputSectionState.arming);
      for (final extra in <Map<String, Object?>>[
        {'input_policy': scannerCooperativeInputPolicy},
        {'input_section': null},
        {
          'input_policy': scannerCooperativeInputPolicy,
          'input_section': {..._section('arming'), 'outcome': 'completed'},
        },
      ]) {
        expect(
          () => ScannerSessionSnapshot.fromWire(_snapshotWire(extra: extra)),
          throwsFormatException,
        );
      }
    });
  });

  group('negotiation (student only)', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    test('student start sends the policy and keeps the echo', () async {
      final session = await harness.startStudent();
      final payload = harness.process.last('scanner.session.start')['payload'];
      expect(payload, {
        'scan_kind': 'student',
        'target_id': 'w1',
        'student_scan_mode': 'single',
        'include_diagnostics': true,
        'input_policy': scannerCooperativeInputPolicy,
        'resume_effect_version': 1,
      });
      expect(session.cooperativeInput, isTrue);
    });

    test('inventory and tactical lobby starts stay byte for byte', () async {
      final inventory = await harness.start(ScannerKind.inventory, {
        'session_id': 'i1',
        'generation': 1,
        'scan_kind': 'inventory',
      }, profile: InventoryScanProfile.equipment);
      expect(harness.process.requests.last['payload'], {
        'scan_kind': 'inventory',
        'target_id': 'w1',
        'inventory_scan_profile': 'equipment',
      });
      final lobby = await harness.start(ScannerKind.tacticalLobby, {
        'session_id': 't1',
        'generation': 1,
        'scan_kind': 'tactical_lobby',
        // 옛 세션은 echo가 와도 보지 않는다(지금과 같은 해석).
        'input_policy': scannerCooperativeInputPolicy,
      });
      expect(harness.process.requests.last['payload'], {
        'scan_kind': 'tactical_lobby',
        'target_id': 'w1',
      });
      expect(inventory.cooperativeInput, isFalse);
      expect(lobby.cooperativeInput, isFalse);
      expect(
        harness.process.writes.where((line) => line.contains('input_policy')),
        isEmpty,
      );
    });

    test('a missing echo cancels the session and shows an error', () async {
      final started = harness.scanner.startScannerSession(
        ScannerKind.student,
        'w1',
      );
      await pumpEventQueue();
      harness.process.respond(harness.process.last('scanner.session.start'), {
        'session_id': 's1',
        'generation': 1,
        'scan_kind': 'student',
      });
      await pumpEventQueue();
      final cancel = harness.process.last('scanner.session.cancel');
      expect(cancel['payload'], {'session_id': 's1', 'generation': 1});
      harness.process.respond(cancel, {'accepted': true, 'terminal': null});
      await expectLater(started, throwsA(isA<ScannerInputPolicyException>()));
      expect(
        harness.process.requests.where(
          (item) => item['method'] == 'scanner.session.start',
        ),
        hasLength(1),
      );
      expect(harness.connected, isTrue);
    });

    test('a different echo also cancels', () async {
      final started = harness.scanner.startScannerSession(
        ScannerKind.student,
        'w1',
      );
      await pumpEventQueue();
      harness.process.respond(harness.process.last('scanner.session.start'), {
        'session_id': 's1',
        'generation': 1,
        'scan_kind': 'student',
        'input_policy': 'cooperative_sections_v2',
      });
      await pumpEventQueue();
      harness.process.respond(harness.process.last('scanner.session.cancel'), {
        'accepted': true,
        'terminal': null,
      });
      await expectLater(started, throwsA(isA<ScannerInputPolicyException>()));
    });

    test('an old server refusing the option is not retried', () async {
      final started = harness.scanner.startScannerSession(
        ScannerKind.student,
        'w1',
      );
      await pumpEventQueue();
      harness.process.respond(harness.process.last('scanner.session.start'), {
        'error': {
          'code': 'invalid_payload',
          'message': 'unknown field input_policy',
        },
      });
      await expectLater(
        started,
        throwsA(
          isA<BackendRemoteException>().having(
            (error) => error.code,
            'code',
            'invalid_payload',
          ),
        ),
      );
      await pumpEventQueue();
      expect(harness.process.requests, hasLength(1));
      expect(harness.connected, isTrue);
    });

    test('an opt-in snapshot without the echo cancels the session', () async {
      final session = await harness.startStudent();
      for (final extra in <Map<String, Object?>>[
        const {},
        {'input_policy': 'other_policy', 'input_section': null},
      ]) {
        final snapshot = harness.scanner.scannerSnapshot(session);
        await pumpEventQueue();
        harness.process.respond(
          harness.process.last('scanner.session.snapshot'),
          _snapshotWire(extra: extra),
        );
        await pumpEventQueue();
        final cancel = harness.process.last('scanner.session.cancel');
        harness.process.respond(cancel, {'accepted': true, 'terminal': null});
        await expectLater(
          snapshot,
          throwsA(isA<ScannerInputPolicyException>()),
        );
      }
      final good = harness.scanner.scannerSnapshot(session);
      await pumpEventQueue();
      harness.process.respond(
        harness.process.last('scanner.session.snapshot'),
        _snapshotWire(
          extra: {
            'input_policy': scannerCooperativeInputPolicy,
            'input_section': null,
            'resume_effect_version': 1,
          },
        ),
      );
      expect((await good).inputSection, isNull);
    });

    test('answer sends exactly four fields', () async {
      final session = await harness.startStudent();
      final answer = harness.scanner.answerScannerInputSection(
        session,
        leaseId: _lease,
        decision: ScannerInputDecision.approve,
      );
      await pumpEventQueue();
      final request = harness.process.last('scanner.session.input.answer');
      expect(request['payload'], {
        'session_id': 's1',
        'generation': 1,
        'lease_id': _lease,
        'decision': 'approve',
      });
      harness.process.respond(request, {
        'accepted': true,
        'state': 'arming',
        'reason': 'approved',
      });
      final receipt = await answer;
      expect(receipt.accepted, isTrue);
      expect(receipt.state, ScannerInputSectionState.arming);
    });

    test('a receipt with an extra field drops the connection', () async {
      final session = await harness.startStudent();
      final answer = harness.scanner.answerScannerInputSection(
        session,
        leaseId: _lease,
        decision: ScannerInputDecision.decline,
      );
      await pumpEventQueue();
      harness.process.respond(
        harness.process.last('scanner.session.input.answer'),
        {'accepted': true, 'state': 'ended', 'reason': 'declined', 'x': 1},
      );
      await expectLater(answer, throwsA(isA<BackendProtocolException>()));
      expect(harness.connected, isFalse);
    });

    test('a legacy session never answers', () async {
      final lobby = await harness.start(ScannerKind.tacticalLobby, {
        'session_id': 't1',
        'generation': 1,
        'scan_kind': 'tactical_lobby',
      });
      expect(
        () => harness.scanner.answerScannerInputSection(
          lobby,
          leaseId: _lease,
          decision: ScannerInputDecision.approve,
        ),
        throwsStateError,
      );
    });
  });

  group('protocol layer keeps new shapes to opt-in sessions', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    test('an opt-in student session takes section events', () async {
      await harness.startStudent();
      harness.process.event(
        _sectionEvent('input_section_required', _section('requested')),
      );
      await pumpEventQueue();
      expect(harness.connected, isTrue);
      expect(
        harness.events.single.eventKind,
        ScannerEventKind.inputSectionRequired,
      );
    });

    final legacyBreakers = <String, Map<String, dynamic>>{
      'section event': _sectionEvent(
        'input_section_required',
        _section('requested'),
        sessionId: 'i1',
        scanKind: 'inventory',
      ),
      'new pause reason': {
        'session_id': 'i1',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'inventory',
        'event_kind': 'paused',
        'reason': 'input_section_declined',
      },
      'input_failure version 2': {
        'session_id': 'i1',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'inventory',
        'event_kind': 'terminal',
        'outcome': 'failed',
        'input_failure': _inputFailure(version: 2),
      },
    };
    for (final MapEntry(key: name, value: payload) in legacyBreakers.entries) {
      test('a legacy session $name stays a protocol error', () async {
        await harness.start(ScannerKind.inventory, {
          'session_id': 'i1',
          'generation': 1,
          'scan_kind': 'inventory',
        }, profile: InventoryScanProfile.equipment);
        harness.process.event(payload);
        await pumpEventQueue();
        expect(harness.connected, isFalse);
        expect(harness.events, isEmpty);
      });
    }

    test('an opt-in malformed section drops the connection', () async {
      await harness.startStudent();
      harness.process.event(
        _sectionEvent('input_section_active', {
          ..._section('active'),
          'idle_ms': 500,
        }),
      );
      await pumpEventQueue();
      expect(harness.connected, isFalse);
    });

    test('opt-in pause responses take the new reasons', () async {
      final session = await harness.startStudent();
      final resumed = harness.scanner.resumeScannerSession(session);
      await pumpEventQueue();
      harness.process.respond(harness.process.last('scanner.session.resume'), {
        'accepted': false,
        'control_state': 'paused',
        'reason': 'input_section_expired',
        'terminal': null,
        'resume_effect': 'reapprove',
      });
      expect((await resumed).reason, ScannerPauseReason.inputSectionExpired);
      expect(harness.connected, isTrue);
    });

    test('legacy pause responses refuse the new reasons', () async {
      final lobby = await harness.start(ScannerKind.tacticalLobby, {
        'session_id': 't1',
        'generation': 1,
        'scan_kind': 'tactical_lobby',
      });
      final resumed = harness.scanner.resumeScannerSession(lobby);
      await pumpEventQueue();
      harness.process.respond(harness.process.last('scanner.session.resume'), {
        'accepted': false,
        'control_state': 'paused',
        'reason': 'input_section_declined',
        'terminal': null,
      });
      await expectLater(resumed, throwsA(isA<BackendProtocolException>()));
      expect(harness.connected, isFalse);
    });

    test('opt-in v2 planner failure is read on the terminal event', () async {
      await harness.startStudent();
      harness.process.event({
        'session_id': 's1',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'student',
        'event_kind': 'terminal',
        'outcome': 'failed',
        'input_failure': _inputFailure(version: 2, windowClass: 'planner'),
      });
      await pumpEventQueue();
      expect(harness.connected, isTrue);
      expect(
        harness.events.single.inputFailure!.hit!.windowClass,
        ScannerWindowClass.planner,
      );
    });

    test('legacy fixture events decode to the same kinds', () {
      for (final path in const [
        '../contracts/fixtures/scanner_protocol_v1.json',
        '../contracts/fixtures/scanner_pause_fb10a_v1.json',
      ]) {
        final cases =
            (jsonDecode(File(path).readAsStringSync()) as Map)['cases'] as List;
        for (final item in cases.cast<Map>()) {
          final message = item['message'] as Map;
          if (item['valid'] != true || message['type'] != 'event') continue;
          final payload = Map<String, dynamic>.from(message['payload'] as Map);
          final event = ScannerEvent.fromPayload(payload);
          expect(event.eventKind.wireName, payload['event_kind']);
          expect(event.eventKind.isInputSection, isFalse);
          expect(event.pauseReason?.isInputSection ?? false, isFalse);
          expect(event.inputSection, isNull);
        }
      }
    });
  });

  group('fixture timelines through the real client', () {
    for (final name in _caseNames) {
      test(name, () async {
        final harness = _Harness();
        addTearDown(harness.close);
        await harness.open();
        final replay = await _replay(harness, name);
        expect(harness.connected, isTrue, reason: name);
        expect(harness.errors, isEmpty, reason: name);
        expect(_decodedEvents(harness.events), _expectedEvents(name));
        expect(replay.session!.cooperativeInput, isTrue);
        for (final message in _timeline(name)) {
          if (message['type'] != 'response' ||
              message['method'] != 'scanner.session.input.answer') {
            continue;
          }
          final wire = message['payload'] as Map;
          final receipt = replay.receipts[message['id']]!;
          expect(receipt.accepted, wire['accepted'], reason: '$name receipt');
          expect(receipt.state?.wireName, wire['state']);
          expect(receipt.reason.wireName, wire['reason']);
        }
      });
    }

    test('specific receipts per case', () async {
      final duplicate = _Harness();
      addTearDown(duplicate.close);
      await duplicate.open();
      final receipts = (await _replay(duplicate, 'duplicate_answer')).receipts;
      // 중복 approve는 같은 receipt(true · arming)다 — 권한 · 상태를 뜻하지 않는다.
      expect(
        receipts['duplicate-after-end']!.state,
        ScannerInputSectionState.arming,
      );
      expect(
        receipts['conflict']!.reason,
        ScannerInputReceiptReason.decisionConflict,
      );

      final stale = _Harness();
      addTearDown(stale.close);
      await stale.open();
      final changed = await _replay(stale, 'generation_changed');
      expect(changed.session!.generation, 2);
      expect(changed.receipts['stale-answer']!.state, isNull);
      expect(
        changed.receipts['stale-answer']!.reason,
        ScannerInputReceiptReason.staleGeneration,
      );

      final cancelled = _Harness();
      addTearDown(cancelled.close);
      await cancelled.open();
      final cancel = await _replay(cancelled, 'cancelled');
      expect(cancel.cancelResponse, {'accepted': true, 'terminal': null});
      expect(cancelled.events.last.eventKind, ScannerEventKind.terminal);
    });
  });

  group('mock and diagnostics stay as they were', () {
    test('mock student sessions never opt in', () async {
      final mock = MockAppService();
      addTearDown(mock.dispose);
      expect(mock, isNot(isA<ScannerInputSectionService>()));
      final session = await mock.startScannerSession(
        ScannerKind.student,
        'mock-window',
      );
      expect(session.cooperativeInput, isFalse);
    });

    test(
      'student diagnostic export still takes paused · resumed with new reasons',
      () {
        const session = ScannerSession(
          id: 's1',
          generation: 1,
          kind: ScannerKind.student,
          inputPolicy: scannerCooperativeInputPolicy,
        );
        ScannerEvent event(int sequence, Map<String, dynamic> payload) =>
            ScannerEvent.fromPayload({
              'session_id': 's1',
              'generation': 1,
              'sequence': sequence,
              'scan_kind': 'student',
              ...payload,
            });
        final snapshot = ScannerSessionSnapshot(
          sessionId: 's1',
          generation: 1,
          kind: ScannerKind.student,
          lastSequence: 4,
          terminal: 'completed',
          events: [
            event(1, {
              'event_kind': 'paused',
              'reason': 'input_section_declined',
            }),
            event(2, {'event_kind': 'resumed', 'reason': null}),
            event(3, {
              'event_kind': 'input_section_ended',
              'input_section': _section('ended'),
            }),
            event(4, {'event_kind': 'terminal', 'outcome': 'completed'}),
          ],
          candidates: const [],
        );
        // 화면 컨트롤러가 넘기는 꼴(구간 event 제외, CF 15:13 ⑦).
        final filtered = snapshot.withEvents([
          for (final item in snapshot.events)
            if (!item.eventKind.isInputSection) item,
        ]);
        final document = buildStudentScanDiagnosticDocument(
          session: session,
          snapshot: filtered,
          repositoryState: RepositoryState.fromWire({
            'profile_id': '0123456789abcdef01234567',
            'revision': 1,
            'students': <dynamic>[],
            'inventory': {'version': 1, 'entries': <dynamic>[]},
            'goals': {'version': 1, 'goals': <dynamic>[]},
          }),
          generatedAt: DateTime.utc(2026, 11, 3),
        );
        final decoded =
            jsonDecode(encodeStudentScanDiagnosticDocument(document)) as Map;
        expect(
          [
            for (final item in decoded['events'] as List)
              (item as Map)['event_kind'],
          ],
          ['paused', 'resumed', 'terminal'],
        );
        expect(
          ((decoded['events'] as List).first as Map)['payload']['reason'],
          'input_section_declined',
        );
      },
    );
  });
}
