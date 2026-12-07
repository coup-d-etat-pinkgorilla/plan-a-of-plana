// R-89 계약 v1(debug/mmc_g21_20261202/r89-contract.md 1 · 3 · 4절) 프로세스 클라이언트: 신청 · echo · 거절.
// 실제 PlanningProtocolClient + ScannerProtocolClient에 가짜 process를 붙인다(cp1b 시험과 같은 꼴). 값은 합성이다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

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

  Future<ScannerSession> startInventory(Map<String, dynamic> response) async {
    final started = scanner.startScannerSession(
      ScannerKind.inventory,
      'w1',
      inventoryScanProfile: InventoryScanProfile.ooparts,
    );
    await pumpEventQueue();
    process.respond(process.last('scanner.session.start'), response);
    return started;
  }
}

Map<String, dynamic> _inputFinished({
  String session = 'i1',
  int sequence = 1,
}) => {
  'session_id': session,
  'generation': 1,
  'sequence': sequence,
  'scan_kind': 'inventory',
  'event_kind': 'input_finished',
  'input_finished': {
    'inventory_scan_profile': 'ooparts',
    'pages': 9,
    'slots': 83,
    'read_slots': 0,
  },
};

Map<String, dynamic> _slotRead({String session = 'i1', int sequence = 2}) => {
  'session_id': session,
  'generation': 1,
  'sequence': sequence,
  'scan_kind': 'inventory',
  'event_kind': 'slot_read',
  'slot': {
    'index': 12,
    'revision': 1,
    'state': 'identified',
    'item_id': 'Item_Icon_Material_Nebra_0',
    'candidates': <Object>[],
    'quantity': null,
  },
};

const _opted = {
  'session_id': 'i1',
  'generation': 1,
  'scan_kind': 'inventory',
  'inventory_events_version': 1,
};

void main() {
  group('신청한 클라이언트', () {
    late _Harness harness;
    setUp(() async {
      harness = _Harness(propose: true);
      await harness.transport.start();
    });
    tearDown(() => harness.close());

    test('아이템 시작은 버전 1을 싣고, echo를 받으면 결과 이벤트 둘을 받는다', () async {
      final session = await harness.startInventory(_opted);
      expect(harness.process.last('scanner.session.start')['payload'], {
        'scan_kind': 'inventory',
        'target_id': 'w1',
        'inventory_scan_profile': 'ooparts',
        'inventory_events_version': 1,
      });
      expect(session.reportsInventoryEvents, isTrue);
      harness.process
        ..event(_inputFinished())
        ..event(_slotRead());
      await pumpEventQueue();
      expect(harness.errors, isEmpty);
      expect(harness.events.map((event) => event.eventKind), [
        ScannerEventKind.inputFinished,
        ScannerEventKind.slotRead,
      ]);
      expect(harness.events.first.inputFinished!.slots, 83);
      expect(harness.events.last.slotRead!.index, 12);
      expect(harness.connected, isTrue);
    });

    for (final (name, response) in <(String, Map<String, dynamic>)>[
      (
        'echo 없음',
        {'session_id': 'i1', 'generation': 1, 'scan_kind': 'inventory'},
      ),
      ('다른 버전', {..._opted, 'inventory_events_version': 2}),
    ]) {
      test('$name: 취소하고 오류를 보인다', () async {
        final started = harness.startInventory(response);
        // 다른 버전은 transport가 응답 꼴에서 먼저 막는다(연결 끊김). echo 없음은 클라이언트가 취소한다.
        if (name == 'echo 없음') {
          await pumpEventQueue();
          final cancel = harness.process.last('scanner.session.cancel');
          expect(cancel['payload'], {'session_id': 'i1', 'generation': 1});
          harness.process.respond(cancel, {'accepted': true, 'terminal': null});
          await expectLater(
            started,
            throwsA(
              isA<ScannerInputPolicyException>().having(
                (error) => error.message,
                'message',
                contains('아이템 결과 이벤트 협상에 실패'),
              ),
            ),
          );
          expect(harness.connected, isTrue);
        } else {
          await expectLater(started, throwsA(anything));
          expect(
            harness.process.requests.where(
              (item) => item['method'] == 'scanner.session.start',
            ),
            hasLength(1),
          );
        }
      });
    }

    test('학생 시작에는 싣지 않는다', () async {
      final started = harness.scanner.startScannerSession(
        ScannerKind.student,
        'w1',
      );
      await pumpEventQueue();
      final request = harness.process.last('scanner.session.start');
      expect(
        (request['payload'] as Map).containsKey('inventory_events_version'),
        isFalse,
      );
      harness.process.respond(request, {
        'session_id': 's1',
        'generation': 1,
        'scan_kind': 'student',
        'input_policy': scannerCooperativeInputPolicy,
        'resume_effect_version': 1,
      });
      expect((await started).reportsInventoryEvents, isFalse);
    });
  });

  group('신청하지 않은 클라이언트(옛 동작)', () {
    late _Harness harness;
    setUp(() async {
      harness = _Harness(propose: false);
      await harness.transport.start();
    });
    tearDown(() => harness.close());

    test('시작 바이트는 그대로', () async {
      final session = await harness.startInventory({
        'session_id': 'i1',
        'generation': 1,
        'scan_kind': 'inventory',
      });
      expect(harness.process.last('scanner.session.start')['payload'], {
        'scan_kind': 'inventory',
        'target_id': 'w1',
        'inventory_scan_profile': 'ooparts',
      });
      expect(session.reportsInventoryEvents, isFalse);
    });

    for (final (name, payload) in [
      ('input_finished', _inputFinished()),
      ('slot_read', _slotRead(sequence: 1)),
    ]) {
      test('신청 없는 세션의 $name은 protocol 오류', () async {
        await harness.startInventory({
          'session_id': 'i1',
          'generation': 1,
          'scan_kind': 'inventory',
        });
        harness.process.event(payload);
        await pumpEventQueue();
        expect(harness.events, isEmpty);
        expect(harness.connected, isFalse);
      });
    }

    test('보내지 않은 echo가 오면 받지 않는다', () async {
      final started = harness.startInventory(_opted);
      await expectLater(started, throwsA(anything));
      expect(harness.events, isEmpty);
    });
  });
}
