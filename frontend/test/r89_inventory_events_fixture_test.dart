// R-89: MMC 예시(`contracts/fixtures/scanner_inventory_events_r89_v1.json`, 16꼴 · 유효 7)를 실제 PlanningProtocolClient +
// ScannerProtocolClient에 가짜 process로 흘려, 예시의 `valid`대로 받거나 막는지 본다. 예시는 ㉑(R-89 MMC 봉인)부터 있다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

final Map<String, ({bool valid, Map<String, dynamic> message})> _cases = () {
  final fixture =
      jsonDecode(
            File(
              '../contracts/fixtures/scanner_inventory_events_r89_v1.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return {
    for (final item in (fixture['cases'] as List).cast<Map<String, dynamic>>())
      item['name'] as String: (
        valid: item['valid'] as bool,
        message: Map<String, dynamic>.from(item['message'] as Map),
      ),
  };
}();

Map<String, dynamic> _payload(String name) =>
    Map<String, dynamic>.from(_cases[name]!.message['payload'] as Map);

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

  void send(Map<String, dynamic> message) => stdout.add(jsonEncode(message));
}

class _Harness {
  _Harness({required bool propose}) {
    transport = PlanningProtocolClient(() async => process);
    scanner = ScannerProtocolClient(transport, proposeInventoryEvents: propose);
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

  Future<void> close() async {
    await subscription.cancel();
    await scanner.dispose();
    await transport.dispose();
  }

  /// 예시 세션(`s1` · generation 4)을 연다. [opted]면 예시의 시작 응답(echo) 그대로다.
  Future<ScannerSession> open({required bool opted}) async {
    await transport.start();
    final started = scanner.startScannerSession(
      ScannerKind.inventory,
      'window',
      profileId: 'profile-1',
      inventoryScanProfile: InventoryScanProfile.ooparts,
    );
    await pumpEventQueue();
    final echo = _payload('start-response-echo');
    process.respond(
      process.last('scanner.session.start'),
      opted ? echo : (Map.of(echo)..remove('inventory_events_version')),
    );
    return started;
  }
}

void main() {
  test('예시는 16꼴 · 유효 7', () {
    expect(_cases, hasLength(16));
    expect(_cases.values.where((item) => item.valid), hasLength(7));
  });

  test('신청한 시작 요청은 예시 start-request-opts-in과 같은 payload다', () async {
    final harness = _Harness(propose: true);
    addTearDown(harness.close);
    final session = await harness.open(opted: true);
    expect(
      harness.process.last('scanner.session.start')['payload'],
      _payload('start-request-opts-in'),
    );
    expect(session.reportsInventoryEvents, isTrue);
    expect(session.generation, 4);
  });

  const events = [
    'slot-read-identified',
    'slot-read-review-abbreviated',
    'slot-read-review-unread-quantity',
    'input-finished',
    'identified-slot-without-item-refused',
    'identified-slot-with-candidates-refused',
    'slot-read-revision-zero-refused',
    'slot-read-without-slot-refused',
    'student-input-finished-refused',
    'slot-on-progress-event-refused',
  ];
  for (final name in events) {
    test('event $name', () async {
      final item = _cases[name]!;
      final harness = _Harness(propose: true);
      addTearDown(harness.close);
      await harness.open(opted: true);
      // 예시 sequence는 7 ~ 15다 — 앞 칸을 채우지 않고 첫 event로 받게 cursor 없이 보면 gap이다. event 하나만 본다.
      final payload = Map<String, dynamic>.from(item.message['payload'] as Map);
      if (payload['session_id'] == 's1') payload['sequence'] = 1;
      harness.process.send({...item.message, 'payload': payload});
      await pumpEventQueue();
      if (item.valid) {
        expect(harness.connected, isTrue, reason: name);
        expect(harness.errors, isEmpty, reason: name);
        expect(harness.events, hasLength(1), reason: name);
        expect(harness.events.single.eventKind.isInventoryEvent, isTrue);
      } else {
        expect(harness.events, isEmpty, reason: name);
        expect(
          !harness.connected || harness.errors.isNotEmpty,
          isTrue,
          reason: name,
        );
      }
    });
  }

  test('snapshot-with-events: 신청한 세션은 받는다', () async {
    final harness = _Harness(propose: true);
    addTearDown(harness.close);
    final session = await harness.open(opted: true);
    final pending = harness.scanner.scannerSnapshot(session);
    await pumpEventQueue();
    harness.process.respond(
      harness.process.last('scanner.session.snapshot'),
      _payload('snapshot-with-events'),
    );
    final snapshot = await pending;
    expect(snapshot.inventoryEventsVersion, 1);
    expect(snapshot.events.map((event) => event.eventKind), [
      ScannerEventKind.inputFinished,
      ScannerEventKind.slotRead,
    ]);
  });

  test('snapshot-without-opt-in-refuses-new-events: 신청 없는 세션은 막는다', () async {
    final harness = _Harness(propose: false);
    addTearDown(harness.close);
    final session = await harness.open(opted: false);
    expect(session.reportsInventoryEvents, isFalse);
    final pending = harness.scanner.scannerSnapshot(session);
    await pumpEventQueue();
    harness.process.respond(
      harness.process.last('scanner.session.snapshot'),
      _payload('snapshot-without-opt-in-refuses-new-events'),
    );
    await expectLater(pending, throwsA(anything));
  });
}
