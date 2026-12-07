// ⑫(XB ⑪ 11-29 · CM 14:55): 첫 인식 확인 · 첫 게임 창 목록 · 시작 때 임시 계정 정리는 백엔드가 준비 자료를 검증하는 동안
// 8 ~ 16초 걸려 앱의 기본 10초 기한을 넘겼다(설정 첫 화면 · 첫 실행 경고). 이 세 요청만 기한이 길고, 다른 요청은 기본 그대로다.
// 기본 기한을 아주 짧게 두고(30ms) 그보다 늦게 답해 본다 — 세 요청은 받고, 다른 요청은 시간 초과다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _short = Duration(milliseconds: 30);
const _late = Duration(milliseconds: 120);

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

  Map<String, dynamic> get last =>
      jsonDecode(writes.last) as Map<String, dynamic>;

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

Future<(PlanningProtocolClient, _Process)> _client() async {
  final process = _Process();
  final client = PlanningProtocolClient(
    () async => process,
    defaultTimeout: _short,
  );
  addTearDown(client.dispose);
  await client.start();
  return (client, process);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('기한: 준비 읽기 둘 · 임시 계정 정리는 60초, 다른 요청은 기본', () {
    expect(scannerPreparationReadTimeout, const Duration(seconds: 60));
    expect(practiceRecoverTimeout, const Duration(seconds: 60));
  });

  test('첫 인식 확인이 기본 기한보다 늦게 와도 받는다', () async {
    final (client, process) = await _client();
    final scanner = ScannerProtocolClient(client);
    final readiness = scanner.scannerReadiness();
    final request = process.last;
    expect(request['method'], 'scanner.recognition.status');
    await Future<void>.delayed(_late);
    process.respond(request, {
      'ready': true,
      'manifest_version': 1,
      'missing': <Object?>[],
      'corrupt': <Object?>[],
    });
    expect((await readiness)['ready'], isTrue);
  });

  test('첫 게임 창 목록이 기본 기한보다 늦게 와도 받는다', () async {
    final (client, process) = await _client();
    final scanner = ScannerProtocolClient(client);
    final targets = scanner.listScannerTargets();
    final request = process.last;
    expect(request['method'], 'scanner.target.list');
    await Future<void>.delayed(_late);
    process.respond(request, {'targets': <Object?>[]});
    expect(await targets, isEmpty);
  });

  test('시작 때 임시 계정 정리가 앞선 조회 뒤에 늦게 와도 받는다', () async {
    final (client, process) = await _client();
    final service = ProcessAppService(client);
    final recovered = service.recoverPractice(
      PracticeRecoverRequest(idempotencyKey: 'r66-recover'),
    );
    final request = process.last;
    expect(request['method'], 'repository.practice.recover');
    await Future<void>.delayed(_late);
    process.respond(request, {
      'removed_profile_ids': <Object?>[],
      'selected_profile_id': null,
    });
    final result = await recovered;
    expect(result.removedProfileIds, isEmpty);
  });

  test('다른 요청은 지금처럼 기본 기한에 끝난다', () async {
    final (client, process) = await _client();
    final other = client.send('repository.profile.list', {});
    expect(process.last['method'], 'repository.profile.list');
    await expectLater(other, throwsA(isA<TimeoutException>()));
  });
}
