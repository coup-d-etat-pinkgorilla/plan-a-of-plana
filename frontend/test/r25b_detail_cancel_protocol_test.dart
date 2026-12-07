// R-25b-UI4-XB(백엔드 a97de2dc9): 상세 확인 기다림을 그만두면 그 작업만 멈추는 `scanner.review.cancel_detail`을 한 번 보낸다.
// 실제 PlanningProtocolClient + ScannerProtocolClient(가짜 process)로 wire를 본다.
// - check_id가 생긴 뒤 그만두면 {session_id, generation, check_id}를 보낸다.
// - 첫 응답 전에 그만둬도, 응답의 check_id로 보낸다.
// - 결과(identity)를 받은 뒤 그만두면 보내지 않는다. 두 번 그만둬도 한 번만 보낸다.
// - cancel_detail 응답 · 오류는 보이지 않는다(프로토콜 오류 0).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

  List<Map<String, dynamic>> all(String method) => [
    for (final request in requests)
      if (request['method'] == method) request,
  ];

  Map<String, dynamic> last(String method) => all(method).last;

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
}

final _session = ScannerSession(
  id: 's1',
  generation: 3,
  kind: ScannerKind.inventory,
);

ScannerCandidate _candidate() => ScannerCandidate(
  id: 'c1',
  sessionId: 's1',
  generation: 3,
  revision: 7,
  kind: ScannerKind.inventory,
  payload: const {},
  evidence: const [],
  reviewRequired: true,
  approved: false,
);

void main() {
  late _Process process;
  late PlanningProtocolClient transport;
  late ScannerProtocolClient scanner;
  late List<Object> protocolErrors;
  late StreamSubscription<Object> errorSubscription;

  setUp(() async {
    process = _Process();
    transport = PlanningProtocolClient(() async => process);
    scanner = ScannerProtocolClient(transport);
    protocolErrors = [];
    errorSubscription = transport.protocolErrors.listen(protocolErrors.add);
    await transport.start();
  });

  tearDown(() async {
    await errorSubscription.cancel();
    await scanner.dispose();
    await transport.dispose();
  });

  test('check_id가 생긴 뒤 그만두면 그 작업만 멈추는 요청을 한 번 보낸다', () async {
    final token = ScannerDetailReadToken();
    final read = scanner.readInventoryDetail(
      _session,
      _candidate(),
      4,
      token: token,
    );
    final outcome = expectLater(
      read,
      throwsA(isA<ScannerDetailReadCancelled>()),
    );
    await pumpEventQueue();
    final first = process.last('scanner.review.read_detail');
    expect(first['payload'], {
      'session_id': 's1',
      'generation': 3,
      'candidate_id': 'c1',
      'expected_candidate_revision': 7,
      'slot': 4,
    });
    process.respond(first, {'check_id': 'chk-9'});
    await pumpEventQueue();
    expect(process.all('scanner.review.cancel_detail'), isEmpty);

    token.cancel();
    token.cancel();
    await pumpEventQueue();
    final cancels = process.all('scanner.review.cancel_detail');
    expect(cancels, hasLength(1));
    expect(cancels.single['payload'], {
      'session_id': 's1',
      'generation': 3,
      'check_id': 'chk-9',
    });
    process.respond(cancels.single, {
      'check_id': 'chk-9',
      'cancel_requested': true,
    });
    await outcome;
    await pumpEventQueue();
    expect(process.all('scanner.review.read_detail'), hasLength(1));
    expect(protocolErrors, isEmpty);
  });

  test('첫 응답 전에 그만둬도 응답의 check_id로 멈추라고 알린다', () async {
    final token = ScannerDetailReadToken();
    final read = scanner.readInventoryDetail(
      _session,
      _candidate(),
      0,
      token: token,
    );
    final outcome = expectLater(
      read,
      throwsA(isA<ScannerDetailReadCancelled>()),
    );
    await pumpEventQueue();
    token.cancel();
    await pumpEventQueue();
    expect(process.all('scanner.review.cancel_detail'), isEmpty);
    process.respond(process.last('scanner.review.read_detail'), {
      'check_id': 'chk-1',
    });
    await outcome;
    await pumpEventQueue();
    final cancel = process.last('scanner.review.cancel_detail');
    expect(cancel['payload']['check_id'], 'chk-1');
    process.respond(cancel, {'check_id': 'chk-1', 'cancel_requested': false});
    await pumpEventQueue();
    expect(protocolErrors, isEmpty);
  });

  test('결과를 받은 뒤 그만두면 보내지 않는다', () async {
    final token = ScannerDetailReadToken();
    final read = scanner.readInventoryDetail(
      _session,
      _candidate(),
      1,
      token: token,
    );
    await pumpEventQueue();
    process.respond(process.last('scanner.review.read_detail'), {
      'check_id': 'chk-2',
    });
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final second = process.last('scanner.review.read_detail');
    expect(second['payload']['check_id'], 'chk-2');
    process.respond(second, {'identity': 'Item_Icon_Synthetic_0'});
    expect(await read, 'Item_Icon_Synthetic_0');
    token.cancel();
    await pumpEventQueue();
    expect(process.all('scanner.review.cancel_detail'), isEmpty);
    expect(protocolErrors, isEmpty);
  });
}
