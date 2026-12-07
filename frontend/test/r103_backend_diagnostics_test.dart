// R-103(CM 2026-12-04 00:50): 외부 테스터 ㉑의 '엔진이 끊겼다'는 진단에 `Invalid error response for <id>`만 남아
// 어떤 요청 · 어떤 코드였는지 추정해야 했다.
// ① 그 줄에 메서드와 코드(꼴이 안전할 때만 — 아니면 종류) · 오류 객체 키 이름 · 덧붙은 payload 키 이름을 남긴다. 값은 남기지 않는다.
// ② 엔진 stderr 끝부분 · 연결 기록(화면 진단 복사와 같은 가린 값)을 사용자 폴더 `logs/backend-stderr.log`에 쓰고, 앱을 켤 때
//    지난 실행의 파일은 `backend-stderr.previous.log`로 옮긴다. 사용자 폴더가 없으면 아무것도 만들지 않는다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/backend_stderr_log.dart';
import 'package:ba_planner_v7/services/diagnostics_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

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

  Map<String, dynamic> get last =>
      jsonDecode(writes.last) as Map<String, dynamic>;

  void respond(Map<String, dynamic> payload) => stdout.add(
    jsonEncode({
      'protocol': 1,
      'id': last['id'],
      'type': 'response',
      'method': last['method'],
      'payload': payload,
    }),
  );
}

void main() {
  group('① Invalid error response 줄', () {
    test('the shape names the code only when it is safe and never a value', () {
      expect(
        invalidErrorResponseShape({'code': 'scan_failed', 'message': 7}, {
          'error': {},
        }),
        'code=scan_failed; error keys=[code, message]',
      );
      expect(
        invalidErrorResponseShape(
          {'code': r'C:\Users\someone\x', 'message': 'm'},
          {'error': {}},
        ),
        'code=<unsafe string>; error keys=[code, message]',
      );
      expect(
        invalidErrorResponseShape({'code': 3}, {'error': {}}),
        'code=<int>; error keys=[code]',
      );
      expect(
        invalidErrorResponseShape({'message': 'x'}, {'error': {}}),
        'code missing; error keys=[message]',
      );
      expect(invalidErrorResponseShape('boom', {'error': 'boom'}), 'error=String');
      expect(
        invalidErrorResponseShape(
          {'code': 'scan_failed', 'message': 'm', 'retryable': false},
          {'error': {}, 'session': 's', 'has space': 1},
        ),
        'code=scan_failed; error keys=[code, message, retryable]; '
        'extra keys=[?, session]',
      );
    });

    test('the fatal line in the diagnostics carries the method and the code', () async {
      final process = _FakeProcess();
      final client = PlanningProtocolClient(() async => process);
      await client.start();
      addTearDown(client.dispose);
      final scanner = ScannerProtocolClient(client);
      final start = scanner.startScannerSession(ScannerKind.student, 'w1');
      await Future<void>.delayed(Duration.zero);
      process.respond({
        'error': {'code': 'Bad Code', 'message': 'secret value 1234'},
      });
      Object? caught;
      try {
        await start;
      } catch (error) {
        caught = error;
      }
      expect(caught, isA<BackendProtocolException>());
      expect(
        '$caught',
        contains('Invalid error response for scanner.session.start '),
      );
      final line = client.diagnostics.value.lifecycle.firstWhere(
        (item) => item.contains('Invalid error response'),
      );
      expect(
        line,
        contains(
          'scanner.session.start ${process.last['id']} '
          '(code=<unsafe string>; error keys=[code, message])',
        ),
      );
      expect(line, isNot(contains('secret value')));
    });
  });

  group('② 엔진 기록 파일', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('ba-r103-'));
    tearDown(() => root.deleteSync(recursive: true));

    BackendDiagnostics value(List<String> stderr) => BackendDiagnostics(
      protocolVersion: 1,
      connection: BackendConnection.connected,
      processGeneration: 2,
      launch: const BackendLaunchInfo.unresolved(),
      lifecycle: const ['g2: process started'],
      stderr: stderr,
    );

    test('the previous run moves aside and changes are written after a pause', () async {
      final logs = Directory('${root.path}/logs')..createSync();
      File('${logs.path}/$backendStderrLogName').writeAsStringSync('old run');
      final diagnostics = ValueNotifier(value(const []));
      final log = BackendStderrLog(
        userRoot: root.path,
        diagnostics: diagnostics,
        delay: const Duration(milliseconds: 20),
        clock: () => DateTime.utc(2026, 12, 4, 10),
      )..start();
      expect(
        File('${logs.path}/$backendStderrPreviousLogName').readAsStringSync(),
        'old run',
      );
      diagnostics.value = value(const ['Traceback (most recent call last):']);
      diagnostics.value = value(const [
        'Traceback (most recent call last):',
        'ValueError: x',
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final text = File('${logs.path}/$backendStderrLogName').readAsStringSync();
      expect(text, startsWith('Plan A of Plana backend log v1\n'));
      expect(text, contains('written=2026-12-04T10:00:00.000Z'));
      expect(text, contains('- g2: process started'));
      expect(text, endsWith('- Traceback (most recent call last):\n- ValueError: x\n'));
      log.dispose();
    });

    test('nothing is created while the user folder does not exist', () async {
      final missing = '${root.path}/not-yet';
      final diagnostics = ValueNotifier(value(const ['line']));
      final log = BackendStderrLog(
        userRoot: missing,
        diagnostics: diagnostics,
        delay: const Duration(milliseconds: 10),
      )..start();
      diagnostics.value = value(const ['line', 'two']);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(Directory(missing).existsSync(), isFalse);
      // 엔진이 폴더를 만든 뒤에는 쓴다.
      Directory(missing).createSync();
      diagnostics.value = value(const ['line', 'two', 'three']);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        File('$missing/logs/$backendStderrLogName').readAsStringSync(),
        contains('- three'),
      );
      log.dispose();
    });

    test('dispose writes a pending change once and then stops listening', () {
      final diagnostics = ValueNotifier(value(const []));
      final log = BackendStderrLog(
        userRoot: root.path,
        diagnostics: diagnostics,
        delay: const Duration(hours: 1),
      )..start();
      diagnostics.value = value(const ['last words']);
      log.dispose();
      final file = File('${root.path}/logs/$backendStderrLogName');
      expect(file.readAsStringSync(), contains('- last words'));
      file.deleteSync();
      diagnostics.value = value(const ['after']);
      expect(file.existsSync(), isFalse);
    });
  });
}
