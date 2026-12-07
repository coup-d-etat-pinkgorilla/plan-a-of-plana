// SF1A — XB SF1 (a) wire(contracts scanner-protocol-v1 · student-scan-diagnostic-v1, CF 2026-11-05 18:32)의 CF 짝 시험.
// opt-in(C안 `cooperative_sections_v1`) 세션 전용 pause reason `input_focus_changed` · `input_geometry_changed`:
// - contracts/fixtures/scanner_focus_pause_v1.json(3 kind × 2 reason = 6 timeline · 42 message)을 직접 읽어(복사 0)
//   protocol 층과 서비스 층에서 decode, `policy_negative`를 기본 세션 음성 시험으로, unknown 사유 · resumed 사유 거절,
//   terminal `error.code`와 섞이지 않음, 재접속 snapshot · terminal 뒤 history.
// - 컨트롤러 첫 paused 문구 · 이유 줄, 아이템 큐 칩 · 카드.
// - contracts/fixtures/student_focus_pause_diagnostic_events_v1.json을 직접 읽어 학생 진단 문서 events 투영(바깥
//   event_kind = wire 이름), C안 구간 event의 바깥 event_kind snake_case, 앱 저장 경로의 구간 event 제외(CF 15:13 ⑦ 유지).
// 실제 시간 대기 없음(이벤트 고리 · 위젯 시험 가짜 시간만).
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
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _fixturePath = '../contracts/fixtures/scanner_focus_pause_v1.json';
const _diagnosticFixturePath =
    '../contracts/fixtures/student_focus_pause_diagnostic_events_v1.json';
const _schemaPath = '../contracts/scanner-protocol-v1.schema.json';
const _diagnosticSchemaPath =
    '../contracts/student-scan-diagnostic-v1.schema.json';

const _focus = 'input_focus_changed';
const _geometry = 'input_geometry_changed';
const _unknown = 'input_window_changed';

/// CF 결정 문구(SF1A 프롬프트 범위 2).
const _firstLines = {
  _focus: '스캔 중 다른 창이 앞으로 나와 일시정지했습니다. 게임 창을 앞으로 둔 뒤 이어서를 누르십시오.',
  _geometry: '스캔 중 게임 창 크기나 위치가 바뀌어 일시정지했습니다. 게임 창을 확인한 뒤 이어서를 누르십시오.',
};
const _codeTexts = {_focus: '다른 창이 앞으로 나옴', _geometry: '게임 창 크기 · 위치 바뀜'};
const _chips = {_focus: '일시정지 · 다른 창', _geometry: '일시정지 · 창 크기 · 위치'};
const _cards = {
  _focus: ('다른 창이 앞으로 나와 멈췄습니다', "게임 창을 앞으로 둔 뒤 '이어서'를 누르십시오."),
  _geometry: ('게임 창 크기나 위치가 바뀌어 멈췄습니다', "게임 창을 확인한 뒤 '이어서'를 누르십시오."),
};
const _tail = ' 읽은 칸은 남아 있습니다. 이어서를 누르면 계속하고, Esc를 누르면 중지합니다.';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _fixture() => _json(_fixturePath);

List<Map<String, dynamic>> _cases() => [
  for (final item in _fixture()['cases'] as List)
    Map<String, dynamic>.from(item as Map),
];

List<Map<String, dynamic>> _timeline(Map<String, dynamic> item) => [
  for (final message in item['timeline'] as List)
    Map<String, dynamic>.from(message as Map),
];

Map<String, dynamic> _payload(Map<String, dynamic> message) =>
    Map<String, dynamic>.from(message['payload'] as Map);

/// case의 첫 event(paused) payload — 세션 id · scan_kind · pause reason을 여기서 읽는다.
Map<String, dynamic> _pausedPayload(Map<String, dynamic> item) =>
    _payload(_timeline(item)[1]);

String _sessionId(Map<String, dynamic> item) =>
    _pausedPayload(item)['session_id'] as String;

String _scanKind(Map<String, dynamic> item) =>
    _pausedPayload(item)['scan_kind'] as String;

String _reason(Map<String, dynamic> item) =>
    _pausedPayload(item)['reason'] as String;

Map<String, dynamic> _caseNamed(String name) =>
    _cases().firstWhere((item) => item['name'] == name);

Map<String, dynamic> _eventPayload(
  String sessionId,
  String scanKind,
  int sequence,
  Map<String, dynamic> rest,
) => {
  'session_id': sessionId,
  'generation': 1,
  'sequence': sequence,
  'scan_kind': scanKind,
  ...rest,
};

Map<String, dynamic> _envelope(Map<String, dynamic> payload) => {
  'protocol': 1,
  'type': 'event',
  'method': 'scanner.session.event',
  'payload': payload,
};

/// fixture message 하나를 비교 가능한 목록으로(서비스 층 decode 결과와 같은 꼴).
List<Object?> _expectedObservation(Map<String, dynamic> message) {
  final payload = _payload(message);
  return switch (message['method']) {
    'scanner.session.pause' || 'scanner.session.resume' => [
      payload['accepted'],
      payload['control_state'],
      payload['reason'],
      payload['terminal'],
    ],
    'scanner.session.snapshot' => [
      payload['control_state'],
      payload['reason'],
      payload['terminal'],
      [
        for (final event in payload['events'] as List)
          [
            ((event as Map)['payload'] as Map)['event_kind'],
            (event['payload'] as Map)['reason'],
          ],
      ],
      payload['input_policy'],
    ],
    _ => [
      payload['event_kind'],
      payload['reason'],
      (payload['error'] as Map?)?['code'],
      (payload['input_failure'] as Map?)?['stage'],
    ],
  };
}

List<Object?> _controlObservation(ScannerSessionControl control) => [
  control.accepted,
  control.controlState.wireName,
  control.reason?.wireName,
  control.terminal,
];

List<Object?> _snapshotObservation(ScannerSessionSnapshot snapshot) => [
  snapshot.controlState.wireName,
  snapshot.reason?.wireName,
  snapshot.terminal,
  [
    for (final event in snapshot.events)
      [event.eventKind.wireName, event.pauseReason?.wireName],
  ],
  snapshot.inputPolicy,
];

List<Object?> _eventObservation(ScannerEvent event) => [
  event.eventKind.wireName,
  event.pauseReason?.wireName,
  (event.payload['error'] as Map?)?['code'],
  event.inputFailure?.stage.wireName,
];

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

  Map<String, dynamic> last(String method) => [
    for (final line in writes)
      Map<String, dynamic>.from(jsonDecode(line) as Map),
  ].lastWhere((item) => item['method'] == method);

  void respond(String method, Map<String, dynamic> payload) {
    final request = last(method);
    stdout.add(
      jsonEncode({
        'protocol': 1,
        'id': request['id'],
        'type': 'response',
        'method': method,
        'payload': payload,
      }),
    );
  }

  void event(Map<String, dynamic> payload) =>
      stdout.add(jsonEncode(_envelope(payload)));
}

/// 실제 PlanningProtocolClient(protocol 층) + ScannerProtocolClient(서비스 층), 가짜 process.
class _Harness {
  _Harness() {
    transport = PlanningProtocolClient(() async => process);
    scanner = ScannerProtocolClient(transport);
    _subscriptions = [
      scanner.scannerEvents.listen(events.add, onError: errors.add),
      transport.events.listen(wireEvents.add),
    ];
  }

  final process = _Process();
  late final PlanningProtocolClient transport;
  late final ScannerProtocolClient scanner;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// 서비스 층이 낸 event · 오류.
  final events = <ScannerEvent>[];
  final errors = <Object>[];

  /// protocol 층을 통과한 event envelope.
  final wireEvents = <Map<String, dynamic>>[];

  bool get connected =>
      transport.connection.value == BackendConnection.connected;

  Future<void> open() => transport.start();

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await scanner.dispose();
    await transport.dispose();
  }

  /// protocol 층에 요청을 보내고 [response]로 답한다.
  Future<Map<String, dynamic>> exchange(
    String method,
    Map<String, dynamic> request,
    Map<String, dynamic> response,
  ) async {
    final result = transport.send(method, request);
    await pumpEventQueue();
    process.respond(method, response);
    return result;
  }

  /// protocol 층만 opt-in으로 등록한다(요청에 `input_policy`). 서비스 층 [scanner]는 이 세션을 시작하지 않았다.
  Future<void> registerOptIn(String scanKind, String sessionId) => exchange(
    'scanner.session.start',
    {
      'scan_kind': scanKind,
      'target_id': 'w1',
      'input_policy': scannerCooperativeInputPolicy,
    },
    {
      'session_id': sessionId,
      'generation': 1,
      'scan_kind': scanKind,
      'input_policy': scannerCooperativeInputPolicy,
    },
  );

  /// 제품 경로: 학생 시작은 opt-in을 협상한다(echo 확인).
  Future<ScannerSession> startStudent(String sessionId) async {
    final started = scanner.startScannerSession(ScannerKind.student, 'w1');
    await pumpEventQueue();
    process.respond('scanner.session.start', {
      'session_id': sessionId,
      'generation': 1,
      'scan_kind': 'student',
      'student_scan_mode': 'single',
      'input_policy': scannerCooperativeInputPolicy,
      // SF1R: 재개 결과 버전도 같이 협상한다.
      'resume_effect_version': 1,
    });
    return started;
  }

  /// SF1 (a) fixture는 재개 결과 이전 꼴이다(`resume_effect` 없음). SF1R 계약의 legacy 세션 — cooperative만 협상한 세션 — 으로
  /// protocol 층에 등록해 같은 서비스 메서드를 쓴다. 재개 결과 opt-in은 `sf1t_resume_ends_scan_note_test.dart`가 본다.
  Future<ScannerSession> registerCooperativeLegacy(
    ScannerKind kind,
    String sessionId,
  ) async {
    await registerOptIn(kind.wireName, sessionId);
    return ScannerSession(
      id: sessionId,
      generation: 1,
      kind: kind,
      inputPolicy: scannerCooperativeInputPolicy,
    );
  }

  /// 제품 경로: 아이템 · 전술 로비 시작은 옵션 없는 기본 세션이다.
  Future<ScannerSession> startLegacy(ScannerKind kind, String sessionId) async {
    final started = scanner.startScannerSession(
      kind,
      'w1',
      inventoryScanProfile: kind == ScannerKind.inventory
          ? InventoryScanProfile.equipment
          : null,
    );
    await pumpEventQueue();
    process.respond('scanner.session.start', {
      'session_id': sessionId,
      'generation': 1,
      'scan_kind': kind.wireName,
    });
    return started;
  }

  Future<T> answer<T>(
    Future<T> Function() call,
    String method,
    Map<String, dynamic> payload,
  ) async {
    final result = call();
    await pumpEventQueue();
    process.respond(method, payload);
    return result;
  }
}

/// protocol 층: 세션을 opt-in으로 등록한 뒤 fixture 7 message를 그대로 흘린다. 응답은 그대로 돌아오고 event는 그대로
/// 통과하며 연결이 유지된다.
Future<int> _replayProtocol(_Harness harness, Map<String, dynamic> item) async {
  final name = item['name'];
  final sessionId = _sessionId(item);
  await harness.registerOptIn(_scanKind(item), sessionId);
  var count = 0;
  for (final message in _timeline(item)) {
    final payload = _payload(message);
    final method = message['method'] as String;
    if (message['type'] == 'response') {
      final result = await harness.exchange(method, {
        'session_id': sessionId,
        'generation': 1,
      }, payload);
      expect(result, payload, reason: '$name ${message['id']}');
    } else {
      final before = harness.wireEvents.length;
      harness.process.event(payload);
      await pumpEventQueue();
      expect(harness.wireEvents, hasLength(before + 1), reason: '$name event');
      expect(harness.wireEvents.last['payload'], payload, reason: '$name');
    }
    expect(harness.connected, isTrue, reason: '$name ${message['id']}');
    count += 1;
  }
  return count;
}

/// 서비스 층: 세 종류 모두 protocol 층 opt-in 등록 + opt-in 세션 값으로 같은 서비스 메서드(pause · resume · snapshot)와 같은
/// event decoder(`ScannerEvent.fromEnvelope`)를 쓴다(SF1R: 제품 학생 시작은 재개 결과도 협상해 이 fixture 꼴이 아니고, 제품은
/// 학생만 협상하므로 다른 두 종류의 event는 서비스 event 흐름에 오지 않는다).
Future<List<List<Object?>>> _replayService(
  _Harness harness,
  Map<String, dynamic> item,
) async {
  final sessionId = _sessionId(item);
  final kind = ScannerKindWire.fromWire(_scanKind(item));
  final session = await harness.registerCooperativeLegacy(kind, sessionId);
  expect(session.cooperativeInput, isTrue);
  final observed = <List<Object?>>[];
  for (final message in _timeline(item)) {
    final payload = _payload(message);
    switch (message['method']) {
      case 'scanner.session.pause':
        observed.add(
          _controlObservation(
            await harness.answer(
              () => harness.scanner.pauseScannerSession(session),
              'scanner.session.pause',
              payload,
            ),
          ),
        );
      case 'scanner.session.resume':
        observed.add(
          _controlObservation(
            await harness.answer(
              () => harness.scanner.resumeScannerSession(session),
              'scanner.session.resume',
              payload,
            ),
          ),
        );
      case 'scanner.session.snapshot':
        observed.add(
          _snapshotObservation(
            await harness.answer(
              () => harness.scanner.scannerSnapshot(session),
              'scanner.session.snapshot',
              payload,
            ),
          ),
        );
      default:
        final before = harness.events.length;
        harness.process.event(payload);
        await pumpEventQueue();
        expect(harness.events, hasLength(before));
        observed.add(
          _eventObservation(ScannerEvent.fromEnvelope(harness.wireEvents.last)),
        );
    }
  }
  expect(harness.errors, isEmpty, reason: '${item['name']}');
  expect(harness.connected, isTrue, reason: '${item['name']}');
  return observed;
}

// ---- 컨트롤러 대역 ----

class _Dock implements WindowDockService {
  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async =>
      const ScanDockPlacement(
        side: 'right',
        width: 375,
        height: 750,
        gameResized: false,
      );

  @override
  Future<void> restore() async {}
}

class _Files implements StudentScanDiagnosticFileService {
  String? contents;

  @override
  Future<String?> save({
    required String suggestedName,
    required String contents,
  }) async {
    this.contents = contents;
    return 'C:/fake/$suggestedName';
  }
}

/// fixture case 하나를 내는 opt-in 스캐너 대역. 세션 id · 응답 · snapshot은 fixture 그대로이고 event는 시험이 낸다.
class _FixtureScanService extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService {
  _FixtureScanService(this.item);

  final Map<String, dynamic> item;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  Map<String, dynamic>? snapshot;

  List<Map<String, dynamic>> get timeline => _timeline(item);

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async => ScannerSession(
    id: _sessionId(item),
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
    inputPolicy: scannerCooperativeInputPolicy,
  );

  @override
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async => ScannerSessionControl.fromWire(_payload(timeline[0]));

  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async => ScannerSessionControl.fromWire(_payload(timeline[3]));

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(
    ScannerSession session,
  ) async => ScannerSessionSnapshot.fromWire(snapshot!);

  @override
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  }) => throw UnimplementedError('no section answers in SF1A');

  /// fixture event message 하나를 그대로 낸다.
  void deliver(Map<String, dynamic> message) =>
      events.add(ScannerEvent.fromEnvelope(message));

  void emit(Map<String, dynamic> payload) =>
      events.add(ScannerEvent.fromPayload(payload));

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

/// 컨트롤러만(셸 없이) 띄우고 계정 · 창을 고른다. 아이템 큐 진행 창 상태는 [companions]에 쌓인다.
Future<(ScanSessionController, _FixtureScanService, List<ScanCompanionState?>)>
_prepared(WidgetTester tester, Map<String, dynamic> item) async {
  final service = _FixtureScanService(item);
  addTearDown(service.dispose);
  final companions = <ScanCompanionState?>[];
  final controller = ScanSessionController(service: service)
    ..windowDockService = _Dock()
    ..onCompanionChanged = companions.add
    ..now = () => DateTime.utc(2026, 11, 5, 19);
  addTearDown(controller.dispose);
  controller.ensureStarted();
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
  return (controller, service, companions);
}

Future<(ScanSessionController, _FixtureScanService)> _startStudent(
  WidgetTester tester,
  Map<String, dynamic> item,
) async {
  final (controller, service, _) = await _prepared(tester, item);
  controller.pickStudent(StudentScanMode.single);
  unawaited(controller.startPick());
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.running);
  return (controller, service);
}

/// 학생 진단 문서용 completed snapshot(옵트인 학생 세션).
const _diagnosticSession = ScannerSession(
  id: 's1',
  generation: 1,
  kind: ScannerKind.student,
  inputPolicy: scannerCooperativeInputPolicy,
);

final _repositoryState = RepositoryState.fromWire({
  'profile_id': '0123456789abcdef01234567',
  'revision': 1,
  'students': <dynamic>[],
  'inventory': {'version': 1, 'entries': <dynamic>[]},
  'goals': {'version': 1, 'goals': <dynamic>[]},
});

Map<String, dynamic> _section(String state, {String? outcome}) => {
  'version': 1,
  'lease_id': '00000000-0000-4000-8000-0000000000f1',
  'state': state,
  'operation': 'panel_transaction',
  'reason': 'detail_required',
  if (state == 'requested') ...{
    'request_timeout_ms': 60000,
    'max_active_ms': 30000,
    'idle_ms': 500,
    'arming_timeout_ms': 5000,
  },
  if (state == 'active') 'max_active_ms': 30000,
  if (state == 'ended') 'outcome': outcome ?? 'completed',
};

Map<String, dynamic> _studentCandidate(String sessionId) => {
  'candidate_id': 'sf1a-candidate',
  'session_id': sessionId,
  'generation': 1,
  'revision': 1,
  'scan_kind': 'student',
  'payload': {
    'version': 1,
    'student_id': 'aru',
    'values': {'level': 90},
  },
  'evidence': [
    {
      'field': 'level',
      'status': 'ok',
      'source': 'synthetic',
      'confidence': 1.0,
    },
  ],
  'review_required': false,
  'approved': false,
  'audit': <dynamic>[],
};

Set<String> _diagnosticOuterKinds() {
  final events =
      (_json(_diagnosticSchemaPath)['properties'] as Map)['events'] as Map;
  return {
    ...((events['items'] as Map)['properties'] as Map)['event_kind']['enum']
        as List,
  }.cast<String>();
}

Set<String> _diagnosticPausedReasons() {
  final items =
      ((_json(_diagnosticSchemaPath)['properties'] as Map)['events']
              as Map)['items']
          as Map;
  final then = ((items['allOf'] as List).first as Map)['then'] as Map;
  return {
    ...((then['properties'] as Map)['payload']
            as Map)['properties']['reason']['enum']
        as List,
  }.cast<String>();
}

void main() {
  group('contracts 직접 소비', () {
    test(
      'scanner fixture: 3 kind × 2 reason = 6 timeline · 42 message, policy_negative 명세',
      () {
        final cases = _cases();
        expect(cases, hasLength(6));
        expect(
          {for (final item in cases) (_scanKind(item), _reason(item))},
          {
            for (final kind in ['student', 'inventory', 'tactical_lobby'])
              for (final reason in [_focus, _geometry]) (kind, reason),
          },
        );
        for (final item in cases) {
          expect(item['input_policy'], scannerCooperativeInputPolicy);
          expect(item['name'], '${_scanKind(item)}_${_reason(item)}');
          expect(_timeline(item), hasLength(7));
        }
        expect(
          cases.fold<int>(0, (sum, item) => sum + _timeline(item).length),
          42,
        );
        final negative = _fixture()['policy_negative'] as Map;
        expect(negative['input_policy'], isNull);
        expect(negative['reasons'], [_focus, _geometry]);
      },
    );

    // R-42: decoder에 `game_input_detected`가 더해져 9개다(XB 제안 schema 6 자리와 같다).
    test('scanner schema 6 enum 자리 = decoder pause reason 9개', () {
      final defs = _json(_schemaPath)[r'$defs'] as Map;
      Map<dynamic, dynamic> at(Map<dynamic, dynamic> root, List<Object> path) {
        Object? node = root;
        for (final key in path) {
          node = key is int ? (node as List)[key] : (node as Map)[key];
        }
        return node! as Map;
      }

      // ㉑ R-89: `allOf` 앞에 새 조건이 붙었다(payload: input_finished · slot_read, snapshot:
      // inventory_events_version) — 차례 번호 대신 조건 모양으로 그 항목을 찾는다. 비교하는 enum은 그대로다.
      int allOfIndex(
        List<Object> owner,
        String field,
        bool Function(Object?) matches,
      ) {
        final entries = at(defs, owner)['allOf'] as List;
        final index = entries.indexWhere((entry) {
          final condition = (entry as Map)['if'];
          if (condition is! Map) return false;
          return matches((condition['properties'] as Map?)?[field]);
        });
        expect(index, isNonNegative, reason: '${owner.join('.')} $field 조건');
        return index;
      }

      bool runningOrTerminal(Object? node) =>
          node is Map &&
          node['enum'] is List &&
          (node['enum'] as List).toSet().containsAll(['running', 'terminal']) &&
          (node['enum'] as List).length == 2;
      final controlAt = allOfIndex(
        ['sessionControl'],
        'control_state',
        runningOrTerminal,
      );
      final snapshotAt = allOfIndex(
        ['sessionSnapshot'],
        'control_state',
        runningOrTerminal,
      );
      final pausedAt = allOfIndex(
        ['event', 'properties', 'payload'],
        'event_kind',
        (node) => node is Map && node['const'] == 'paused',
      );
      final positions = <List<Object>>[
        ['sessionControl', 'properties', 'reason'],
        ['sessionControl', 'allOf', controlAt, 'else', 'properties', 'reason'],
        ['sessionSnapshot', 'properties', 'reason'],
        [
          'sessionSnapshot',
          'allOf',
          snapshotAt,
          'else',
          'properties',
          'reason',
        ],
        ['event', 'properties', 'payload', 'properties', 'reason'],
        [
          'event',
          'properties',
          'payload',
          'allOf',
          pausedAt,
          'then',
          'properties',
          'reason',
        ],
      ];
      final decoder = ScannerPauseReason.values
          .map((item) => item.wireName)
          .toSet();
      expect(decoder, hasLength(9));
      // R-42(XB 제안 schema 11-26): 사건 payload 공통 `reason` 자리는 paused · resumed가 함께 쓰므로 자동 재개 사유
      // `game_input_idle`도 있다. 그 자리만 decoder의 resumed 사유를 더해 비교한다.
      final resumeReasons = ScannerResumeReason.values
          .map((item) => item.wireName)
          .toSet();
      for (final path in positions) {
        final shared = path.join('.') == 'event.properties.payload.properties.reason';
        expect(
          (at(defs, path)['enum'] as List).whereType<String>().toSet(),
          shared ? {...decoder, ...resumeReasons} : decoder,
          reason: path.join('.'),
        );
      }
    });

    test('opt-in 전용 분류: 입력 구간 셋 + SF1 (a) 둘, 기존 셋은 아님', () {
      expect(
        {
          for (final reason in ScannerPauseReason.values)
            if (reason.isInputSection) reason.wireName,
        },
        {
          'input_section_declined',
          'input_section_expired',
          'input_section_unavailable',
          _focus,
          _geometry,
        },
      );
      expect(
        ScannerPauseReason.fromWire(_focus),
        ScannerPauseReason.inputFocusChanged,
      );
      expect(
        ScannerPauseReason.fromWire(_geometry),
        ScannerPauseReason.inputGeometryChanged,
      );
    });
  });

  group('protocol 층(PlanningProtocolClient)', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    for (final item in _cases()) {
      test('opt-in ${item['name']}: 7 message 그대로 통과', () async {
        expect(await _replayProtocol(harness, item), 7);
        expect(harness.wireEvents, hasLength(3));
      });
    }
  });

  group('서비스 층(ScannerProtocolClient)', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    for (final item in _cases()) {
      test('opt-in ${item['name']}: 7 message decode = fixture', () async {
        final observed = await _replayService(harness, item);
        expect(observed, [
          for (final message in _timeline(item)) _expectedObservation(message),
        ]);
        // 첫 message는 이미 자동 중단된 뒤의 pause 요청 관측(accepted=false여도 지금 사유).
        expect(observed.first, [false, 'pause_requested', _reason(item), null]);
      });
    }

    test('terminal error.code와 paused reason은 별개 enum(같은 세션 timeline)', () {
      for (final item in _cases()) {
        final reason = _reason(item);
        final timeline = _timeline(item);
        final paused = ScannerEvent.fromEnvelope(timeline[1]);
        final terminal = ScannerEvent.fromEnvelope(timeline[5]);
        final finalSnapshot = ScannerSessionSnapshot.fromWire(
          _payload(timeline[6]),
        );
        expect(paused.pauseReason, ScannerPauseReason.fromWire(reason));
        // terminal은 pause reason이 아니라 끝 사유 코드 문자열 + 입력 실패 관측이다.
        expect(terminal.eventKind, ScannerEventKind.terminal);
        expect(terminal.pauseReason, isNull);
        expect((terminal.payload['error'] as Map)['code'], reason);
        expect(
          terminal.inputFailure!.stage,
          reason == _focus
              ? ScannerInputFailureStage.focus
              : ScannerInputFailureStage.geometry,
        );
        expect(finalSnapshot.reason, isNull);
        expect(finalSnapshot.terminal, 'failed');
        expect(finalSnapshot.inputFailure!.stage, terminal.inputFailure!.stage);
        // 같은 문자열이라도 화면 글은 각자의 표에서 온다(terminal 문구는 그대로).
        expect(
          scanPauseReasonCodeText(paused.pauseReason!),
          _codeTexts[reason],
        );
        expect(
          scanEndCodeText(reason),
          reason == _focus
              ? '스캔 중 다른 창이 앞으로 나왔습니다'
              : '스캔 중 게임 창 크기나 위치가 바뀌었습니다',
        );
      }
    });

    test(
      '재접속 snapshot: paused 상태 · 지난 paused reason 보존, terminal 뒤 history',
      () async {
        for (final name in [
          'student_input_focus_changed',
          'student_input_geometry_changed',
        ]) {
          final item = _caseNamed(name);
          final reason = ScannerPauseReason.fromWire(_reason(item));
          final timeline = _timeline(item);
          // 새 연결(이벤트를 받은 적 없는 클라이언트)이 같은 세션을 snapshot으로 다시 읽는다.
          final fresh = _Harness();
          addTearDown(fresh.close);
          await fresh.open();
          final session = await fresh.registerCooperativeLegacy(
            ScannerKind.student,
            _sessionId(item),
          );
          final paused = await fresh.answer(
            () => fresh.scanner.scannerSnapshot(session),
            'scanner.session.snapshot',
            _payload(timeline[2]),
          );
          expect(paused.controlState, ScannerControlState.paused);
          expect(paused.reason, reason);
          expect(paused.events.single.pauseReason, reason);
          expect(paused.inputPolicy, scannerCooperativeInputPolicy);
          final ended = await fresh.answer(
            () => fresh.scanner.scannerSnapshot(session),
            'scanner.session.snapshot',
            _payload(timeline[6]),
          );
          expect(ended.controlState, ScannerControlState.terminal);
          expect(ended.reason, isNull);
          expect(ended.terminal, 'failed');
          expect(
            [
              for (final event in ended.events)
                (event.eventKind, event.pauseReason),
            ],
            [
              (ScannerEventKind.paused, reason),
              (ScannerEventKind.resumed, null),
              (ScannerEventKind.terminal, null),
            ],
          );
          expect(fresh.errors, isEmpty);
          expect(fresh.connected, isTrue);
        }
      },
    );
  });

  group('policy_negative: 기본 세션(input_policy null)은 두 새 값을 거절', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    final reasons = [
      for (final item
          in (_fixture()['policy_negative'] as Map)['reasons'] as List)
        item as String,
    ];
    const legacyKinds = [ScannerKind.inventory, ScannerKind.tacticalLobby];

    for (final reason in reasons) {
      for (final kind in legacyKinds) {
        final id = 'legacy-${kind.wireName}';
        group('${kind.wireName} · $reason', () {
          test('protocol 층: control 응답', () async {
            final session = await harness.startLegacy(kind, id);
            expect(session.cooperativeInput, isFalse);
            final control = harness.scanner.pauseScannerSession(session);
            await pumpEventQueue();
            harness.process.respond('scanner.session.pause', {
              'accepted': false,
              'control_state': 'pause_requested',
              'reason': reason,
              'terminal': null,
            });
            await expectLater(
              control,
              throwsA(isA<BackendProtocolException>()),
            );
            expect(harness.connected, isFalse);
          });

          test('protocol 층: paused event', () async {
            await harness.startLegacy(kind, id);
            harness.process.event(
              _eventPayload(id, kind.wireName, 1, {
                'event_kind': 'paused',
                'reason': reason,
              }),
            );
            await pumpEventQueue();
            expect(harness.connected, isFalse);
            expect(harness.wireEvents, isEmpty);
            expect(harness.events, isEmpty);
          });

          test('protocol 층: snapshot 최상위 reason', () async {
            final session = await harness.startLegacy(kind, id);
            final snapshot = harness.scanner.scannerSnapshot(session);
            await pumpEventQueue();
            harness.process.respond('scanner.session.snapshot', {
              'session_id': id,
              'generation': 1,
              'scan_kind': kind.wireName,
              'last_sequence': 0,
              'control_state': 'paused',
              'reason': reason,
              'terminal': null,
              'events': <dynamic>[],
              'candidates': <dynamic>[],
            });
            await expectLater(
              snapshot,
              throwsA(isA<BackendProtocolException>()),
            );
            expect(harness.connected, isFalse);
          });

          test('서비스 층: snapshot events 안 paused reason', () async {
            final session = await harness.startLegacy(kind, id);
            final snapshot = harness.scanner.scannerSnapshot(session);
            await pumpEventQueue();
            harness.process.respond('scanner.session.snapshot', {
              'session_id': id,
              'generation': 1,
              'scan_kind': kind.wireName,
              'last_sequence': 2,
              'control_state': 'running',
              'reason': null,
              'terminal': null,
              'events': [
                _envelope(
                  _eventPayload(id, kind.wireName, 1, {
                    'event_kind': 'paused',
                    'reason': reason,
                  }),
                ),
                _envelope(
                  _eventPayload(id, kind.wireName, 2, {
                    'event_kind': 'resumed',
                    'reason': null,
                  }),
                ),
              ],
              'candidates': <dynamic>[],
            });
            await expectLater(snapshot, throwsFormatException);
          });

          // protocol 층이 opt-in으로 아는 세션 id라도 서비스 층 세션이 기본이면 서비스 층이 따로 거절한다(겹 방어).
          test('서비스 층 단독: control 응답', () async {
            await harness.registerOptIn(kind.wireName, id);
            final legacy = ScannerSession(id: id, generation: 1, kind: kind);
            await expectLater(
              harness.answer(
                () => harness.scanner.pauseScannerSession(legacy),
                'scanner.session.pause',
                {
                  'accepted': false,
                  'control_state': 'pause_requested',
                  'reason': reason,
                  'terminal': null,
                },
              ),
              throwsFormatException,
            );
            expect(harness.connected, isTrue);
          });

          test('서비스 층 단독: snapshot 최상위 reason', () async {
            await harness.registerOptIn(kind.wireName, id);
            final legacy = ScannerSession(id: id, generation: 1, kind: kind);
            await expectLater(
              harness.answer(
                () => harness.scanner.scannerSnapshot(legacy),
                'scanner.session.snapshot',
                {
                  'session_id': id,
                  'generation': 1,
                  'scan_kind': kind.wireName,
                  'last_sequence': 0,
                  'control_state': 'paused',
                  'reason': reason,
                  'terminal': null,
                  'events': <dynamic>[],
                  'candidates': <dynamic>[],
                },
              ),
              throwsFormatException,
            );
            expect(harness.connected, isTrue);
          });

          test('서비스 층 단독: paused event', () async {
            await harness.registerOptIn(kind.wireName, id);
            final session = await harness.startLegacy(kind, id);
            expect(session.cooperativeInput, isFalse);
            harness.process.event(
              _eventPayload(id, kind.wireName, 1, {
                'event_kind': 'paused',
                'reason': reason,
              }),
            );
            await pumpEventQueue();
            expect(harness.connected, isTrue);
            expect(harness.wireEvents, hasLength(1));
            expect(harness.events, isEmpty);
            expect(harness.errors.single, isFormatException);
          });
        });
      }
    }

    test('기존 사유는 기본 세션에서도 그대로 통과', () async {
      final session = await harness.startLegacy(ScannerKind.inventory, 'i1');
      harness.process.event(
        _eventPayload('i1', 'inventory', 1, {
          'event_kind': 'paused',
          'reason': 'input_detected',
        }),
      );
      await pumpEventQueue();
      expect(
        harness.events.single.pauseReason,
        ScannerPauseReason.inputDetected,
      );
      final control = await harness.answer(
        () => harness.scanner.resumeScannerSession(session),
        'scanner.session.resume',
        {
          'accepted': false,
          'control_state': 'paused',
          'reason': 'target_minimized',
          'terminal': null,
        },
      );
      expect(control.reason, ScannerPauseReason.targetMinimized);
      expect(harness.connected, isTrue);
    });
  });

  group('unknown 사유 · resumed 사유', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    test('decoder: unknown 사유는 control · event · snapshot 모두 거절', () {
      expect(
        () => ScannerPauseReason.fromWire(_unknown),
        throwsFormatException,
      );
      expect(
        () => ScannerSessionControl.fromWire({
          'accepted': false,
          'control_state': 'paused',
          'reason': _unknown,
          'terminal': null,
        }),
        throwsFormatException,
      );
      expect(
        () => ScannerEvent.fromPayload(
          _eventPayload('s1', 'student', 1, {
            'event_kind': 'paused',
            'reason': _unknown,
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => ScannerSessionSnapshot.fromWire({
          'session_id': 's1',
          'generation': 1,
          'scan_kind': 'student',
          'last_sequence': 0,
          'control_state': 'paused',
          'reason': _unknown,
          'terminal': null,
          'events': <dynamic>[],
          'candidates': <dynamic>[],
        }),
        throwsFormatException,
      );
    });

    test('opt-in 세션 protocol 층도 unknown paused event를 거절', () async {
      await harness.startStudent('s1');
      harness.process.event(
        _eventPayload('s1', 'student', 1, {
          'event_kind': 'paused',
          'reason': _unknown,
        }),
      );
      await pumpEventQueue();
      expect(harness.connected, isFalse);
      expect(harness.events, isEmpty);
    });

    test('opt-in 세션 protocol 층도 unknown control 사유를 거절', () async {
      final session = await harness.startStudent('s1');
      final control = harness.scanner.pauseScannerSession(session);
      await pumpEventQueue();
      harness.process.respond('scanner.session.pause', {
        'accepted': false,
        'control_state': 'pause_requested',
        'reason': _unknown,
        'terminal': null,
      });
      await expectLater(control, throwsA(isA<BackendProtocolException>()));
    });

    test('decoder: resumed는 reason null만, 성공한 resume 응답도 null만', () {
      for (final reason in [_focus, _geometry]) {
        expect(
          () => ScannerEvent.fromPayload(
            _eventPayload('s1', 'student', 2, {
              'event_kind': 'resumed',
              'reason': reason,
            }),
          ),
          throwsFormatException,
        );
        expect(
          () => ScannerSessionControl.fromWire({
            'accepted': true,
            'control_state': 'running',
            'reason': reason,
            'terminal': null,
          }),
          throwsFormatException,
        );
      }
      expect(
        () => ScannerEvent.fromPayload(
          _eventPayload('s1', 'student', 2, {'event_kind': 'resumed'}),
        ),
        throwsFormatException,
      );
    });

    test('opt-in 세션 protocol 층: resumed reason 비-null 거절', () async {
      await harness.startStudent('s1');
      harness.process.event(
        _eventPayload('s1', 'student', 1, {
          'event_kind': 'resumed',
          'reason': _focus,
        }),
      );
      await pumpEventQueue();
      expect(harness.connected, isFalse);
      expect(harness.events, isEmpty);
    });

    test('opt-in 세션 protocol 층: running resume 응답 reason 비-null 거절', () async {
      final session = await harness.startStudent('s1');
      final control = harness.scanner.resumeScannerSession(session);
      await pumpEventQueue();
      harness.process.respond('scanner.session.resume', {
        'accepted': true,
        'control_state': 'running',
        'reason': _geometry,
        'terminal': null,
      });
      await expectLater(control, throwsA(isA<BackendProtocolException>()));
    });
  });

  group('컨트롤러 첫 paused 문구 · 이유 줄', () {
    for (final name in [
      'student_input_focus_changed',
      'student_input_geometry_changed',
    ]) {
      testWidgets('$name: 관측 → paused → 재접속 snapshot → 이어서 → terminal', (
        tester,
      ) async {
        final item = _caseNamed(name);
        final wire = _reason(item);
        final reason = ScannerPauseReason.fromWire(wire);
        final timeline = _timeline(item);
        final (controller, service) = await _startStudent(tester, item);

        unawaited(controller.pause());
        await _settle(tester);
        expect(controller.control, ScannerControlState.pauseRequested);
        expect(controller.pauseReason, reason);
        expect(controller.pausedLabel, isNull);

        service.deliver(timeline[1]);
        await _settle(tester);
        expect(controller.control, ScannerControlState.paused);
        expect(controller.pausedLabel, '${_firstLines[wire]}$_tail');
        expect(controller.pausedDetail, '사유: ${_codeTexts[wire]}($wire)');

        // 재접속: snapshot이 권위값 — 같은 사유 · 같은 문구.
        service.snapshot = _payload(timeline[2]);
        await controller.recoverSnapshot();
        await _settle(tester);
        expect(controller.control, ScannerControlState.paused);
        expect(controller.pauseReason, reason);
        expect(controller.pausedLabel, '${_firstLines[wire]}$_tail');
        expect(controller.pausedDetail, '사유: ${_codeTexts[wire]}($wire)');

        unawaited(controller.resume());
        await _settle(tester);
        service.deliver(timeline[4]);
        await _settle(tester);
        expect(controller.control, ScannerControlState.running);
        expect(controller.pauseReason, isNull);
        expect(controller.pausedLabel, isNull);
        expect(controller.pausedDetail, isNull);

        service.deliver(timeline[5]);
        await _settle(tester);
        expect(controller.stage, ScanSessionStage.terminal);
        expect(controller.outcome, 'failed');
        expect(controller.pausedLabel, isNull);

        // terminal 뒤 snapshot: 최상위 사유 null(지난 paused는 events에만).
        service.snapshot = _payload(timeline[6]);
        await controller.recoverSnapshot();
        await _settle(tester);
        expect(controller.stage, ScanSessionStage.terminal);
        expect(controller.pauseReason, isNull);
        expect(controller.pausedLabel, isNull);
      });
    }
  });

  group('아이템 큐 칩 · 카드', () {
    test('카드: 첫 paused 문구와 같은 뜻, 읽은 칸은 남는다', () {
      for (final MapEntry(key: wire, value: (title, body)) in _cards.entries) {
        final reason = ScannerPauseReason.fromWire(wire);
        final card = scanQueuePausedCard(reason, 40);
        expect(card.title, title);
        expect(card.body, '$body 읽은 40칸은 그대로 남습니다.');
        expect(scanQueuePausedCard(reason, null).body, '$body 읽은 칸은 그대로 남습니다.');
      }
    });

    for (final name in [
      'inventory_input_focus_changed',
      'inventory_input_geometry_changed',
    ]) {
      testWidgets('$name: 진행 창 칩 · 카드', (tester) async {
        final item = _caseNamed(name);
        final wire = _reason(item);
        final timeline = _timeline(item);
        final (controller, service, companions) = await _prepared(tester, item);
        unawaited(
          controller.startItemQueue(const [InventoryScanProfile.equipment]),
        );
        await _settle(tester);
        expect(companions.last?.onPause, isNotNull);
        companions.last!.onPause!();
        await _settle(tester);
        expect(companions.last!.phase, ScanCompanionPhase.pauseRequested);
        service.deliver(timeline[1]);
        await _settle(tester);
        final state = companions.last!;
        expect(state.phase, ScanCompanionPhase.paused);
        expect(state.chipLabel, _chips[wire]);
        expect(state.card?.title, _cards[wire]!.$1);
        expect(state.card?.body, startsWith(_cards[wire]!.$2));
        expect(state.onResume, isNotNull);
        service.deliver(timeline[4]);
        await _settle(tester);
        expect(companions.last!.phase, ScanCompanionPhase.running);
        expect(companions.last!.card, isNull);
        // 진행 창을 닫는다(끝 이벤트 → 닫힘 지연).
        service.deliver(timeline[5]);
        await _settle(tester);
        await tester.pump(scanItemDockCloseDelay);
        await _settle(tester);
      });
    }
  });

  group('학생 진단 문서', () {
    test('fixture events 투영: 바깥 event_kind = wire 이름, paused 사유 그대로', () {
      final fixture = _json(_diagnosticFixturePath);
      final events = [
        for (final item in fixture['events'] as List)
          Map<String, dynamic>.from(item as Map),
      ];
      final snapshot = ScannerSessionSnapshot(
        sessionId: 's1',
        generation: 1,
        kind: ScannerKind.student,
        lastSequence: events.length + 1,
        terminal: 'completed',
        events: [
          for (final event in events)
            ScannerEvent.fromPayload(
              _eventPayload('s1', 'student', event['sequence'] as int, {
                'event_kind': event['event_kind'],
                ...Map<String, dynamic>.from(event['payload'] as Map),
              }),
            ),
          ScannerEvent.fromPayload(
            _eventPayload('s1', 'student', events.length + 1, {
              'event_kind': 'terminal',
              'outcome': 'completed',
            }),
          ),
        ],
        candidates: const [],
      );
      final document =
          jsonDecode(
                encodeStudentScanDiagnosticDocument(
                  buildStudentScanDiagnosticDocument(
                    session: _diagnosticSession,
                    snapshot: snapshot,
                    repositoryState: _repositoryState,
                    generatedAt: DateTime.utc(2026, 11, 5),
                  ),
                ),
              )
              as Map;
      final exported = [
        for (final item in document['events'] as List)
          Map<String, dynamic>.from(item as Map),
      ];
      expect(exported, hasLength(events.length + 1));
      final outerKinds = _diagnosticOuterKinds();
      final pausedReasons = _diagnosticPausedReasons();
      for (final (index, expected) in events.indexed) {
        final actual = exported[index];
        expect(actual['sequence'], expected['sequence']);
        expect(actual['event_kind'], expected['event_kind']);
        expect(actual['event_kind'], (actual['payload'] as Map)['event_kind']);
        expect(outerKinds, contains(actual['event_kind']));
        for (final MapEntry(:key, :value)
            in (expected['payload'] as Map).entries) {
          expect((actual['payload'] as Map)[key], value, reason: '$key');
        }
        if (actual['event_kind'] == 'paused') {
          expect(pausedReasons, contains((actual['payload'] as Map)['reason']));
        }
      }
      expect(pausedReasons, containsAll([_focus, _geometry]));
    });

    test('C안 구간 event가 있는 completed 세션: 바깥 event_kind snake_case', () {
      ScannerEvent event(int sequence, Map<String, dynamic> rest) =>
          ScannerEvent.fromPayload(
            _eventPayload('s1', 'student', sequence, rest),
          );
      final snapshot = ScannerSessionSnapshot(
        sessionId: 's1',
        generation: 1,
        kind: ScannerKind.student,
        lastSequence: 6,
        terminal: 'completed',
        events: [
          event(1, {
            'event_kind': 'input_section_required',
            'input_section': _section('requested'),
          }),
          event(2, {
            'event_kind': 'input_section_active',
            'input_section': _section('active'),
          }),
          event(3, {
            'event_kind': 'input_section_ended',
            'input_section': _section('ended', outcome: 'target_changed'),
          }),
          event(4, {'event_kind': 'paused', 'reason': _focus}),
          event(5, {'event_kind': 'resumed', 'reason': null}),
          event(6, {'event_kind': 'terminal', 'outcome': 'completed'}),
        ],
        candidates: const [],
      );
      final document =
          jsonDecode(
                encodeStudentScanDiagnosticDocument(
                  buildStudentScanDiagnosticDocument(
                    session: _diagnosticSession,
                    snapshot: snapshot,
                    repositoryState: _repositoryState,
                    generatedAt: DateTime.utc(2026, 11, 5),
                  ),
                ),
              )
              as Map;
      final exported = [
        for (final item in document['events'] as List) item as Map,
      ];
      expect(
        [for (final item in exported) item['event_kind']],
        [
          'input_section_required',
          'input_section_active',
          'input_section_ended',
          'paused',
          'resumed',
          'terminal',
        ],
      );
      final outerKinds = _diagnosticOuterKinds();
      for (final item in exported) {
        expect(item['event_kind'], (item['payload'] as Map)['event_kind']);
        expect(outerKinds, contains(item['event_kind']));
      }
      // payload는 바꾸지 않는다(구간 꼴 그대로).
      expect(
        (exported[2]['payload'] as Map)['input_section'],
        _section('ended', outcome: 'target_changed'),
      );
      // completed-only export 조건 그대로.
      expect(
        () => buildStudentScanDiagnosticDocument(
          session: _diagnosticSession,
          snapshot: ScannerSessionSnapshot(
            sessionId: 's1',
            generation: 1,
            kind: ScannerKind.student,
            lastSequence: 5,
            terminal: 'failed',
            events: snapshot.events.take(5).toList(),
            candidates: const [],
          ),
          repositoryState: _repositoryState,
          generatedAt: DateTime.utc(2026, 11, 5),
        ),
        throwsFormatException,
      );
    });

    testWidgets('앱 저장 경로: 구간 event는 지금처럼 빠지고 paused 사유는 남는다(CF 15:13 ⑦ 유지)', (
      tester,
    ) async {
      final item = _caseNamed('student_input_focus_changed');
      final sessionId = _sessionId(item);
      final (controller, service) = await _startStudent(tester, item);
      final files = _Files();
      controller.studentScanDiagnosticFileService = files;
      final wires = <Map<String, dynamic>>[
        _eventPayload(sessionId, 'student', 1, {
          'event_kind': 'input_section_required',
          'input_section': _section('requested'),
        }),
        _eventPayload(sessionId, 'student', 2, {
          'event_kind': 'input_section_ended',
          'input_section': _section('ended', outcome: 'declined'),
        }),
        _eventPayload(sessionId, 'student', 3, {
          'event_kind': 'candidate',
          'candidate': _studentCandidate(sessionId),
        }),
        _eventPayload(sessionId, 'student', 4, {
          'event_kind': 'paused',
          'reason': _focus,
        }),
        _eventPayload(sessionId, 'student', 5, {
          'event_kind': 'resumed',
          'reason': null,
        }),
        _eventPayload(sessionId, 'student', 6, {
          'event_kind': 'terminal',
          'outcome': 'completed',
        }),
      ];
      for (final wire in wires) {
        service.emit(wire);
        await _settle(tester);
      }
      expect(controller.stage, ScanSessionStage.terminal);
      expect(controller.canExportStudentDiagnostic, isTrue);
      service.snapshot = {
        'session_id': sessionId,
        'generation': 1,
        'scan_kind': 'student',
        'last_sequence': wires.length,
        'control_state': 'terminal',
        'reason': null,
        'terminal': 'completed',
        'events': [for (final wire in wires) _envelope(wire)],
        'candidates': [_studentCandidate(sessionId)],
        'input_policy': scannerCooperativeInputPolicy,
        'input_section': null,
      };
      await controller.exportStudentDiagnostic();
      await _settle(tester);
      final document = jsonDecode(files.contents!) as Map;
      final exported = [
        for (final item in document['events'] as List) item as Map,
      ];
      expect(
        [for (final item in exported) item['event_kind']],
        ['candidate', 'paused', 'resumed', 'terminal'],
      );
      expect((exported[1]['payload'] as Map)['reason'], _focus);
    });
  });
}
