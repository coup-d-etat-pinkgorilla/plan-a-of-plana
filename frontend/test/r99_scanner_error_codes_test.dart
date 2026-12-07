// R-99(CM 2026-12-04 00:50 · 외부 테스터 ㉑): 스캔을 누르면 계산 엔진이 끊겼다. 백엔드가 정상 오류로 돌려준
// `unsupported_scan_resolution`(R-46 — 1280×720 창만)이 프런트 허용 목록에 없어 프런트가 백엔드를 스스로 끊었다.
// ① 그 코드가 실제 wire를 지나 안내(`ScanResolutionBlock`)까지 간다.
// ② 목록 밖 코드도 꼴이 맞으면 끊지 않는다 — 일반 오류(`BackendRemoteException`)로 넘기고 메서드 · 코드를 진단에 남긴다.
//    꼴이 틀린 오류(코드 이름 꼴 · 키 · message)는 그대로 치명 오류다.
// ③ 백엔드 `backend/core`가 `ScannerError`로 낼 수 있는 코드 전부가 프런트 `scanner` 목록에 있다(목록 밖 0).
//    소스에서 다시 뽑는다: 문자열 코드 · `scan_report.py`의 `_error(...)` · 변수로 넘기는 자리(파일마다 수를 고정하고
//    그 자리가 낼 수 있는 코드를 적어 둔다 — 새 자리가 생기면 이 시험이 알린다).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_resolution_prepare.dart';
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

  void respondError(Map<String, dynamic> error) => stdout.add(
    jsonEncode({
      'protocol': 1,
      'id': last['id'],
      'type': 'response',
      'method': last['method'],
      'payload': {'error': error},
    }),
  );
}

Future<(_FakeProcess, PlanningProtocolClient)> _client() async {
  final process = _FakeProcess();
  final client = PlanningProtocolClient(() async => process);
  await client.start();
  return (process, client);
}

/// 변수로 코드를 넘기는 `ScannerError(<변수>, …)` 자리: 파일 → (자리 수, 그 자리가 낼 수 있는 코드).
const _variableSites = <String, (int, Set<String>)>{
  // 잠금 주인에 따라 scanner_busy / asset_prepare_busy · 준비 입력 상태에 따라 assets_missing / asset_cache_invalid.
  'asset_preparation.py': (
    2,
    {
      'scanner_busy',
      'asset_prepare_busy',
      'assets_missing',
      'asset_cache_invalid',
    },
  ),
  // 입력 구간 멈춤 사유(`cooperative_input.py` SectionStopped)와 입력 대상 바뀜(geometry / focus).
  'cooperative_native.py': (
    3,
    {
      'cancelled',
      'input_section_unavailable',
      'input_section_declined',
      'input_section_expired',
      'input_detected',
      'user',
      'input_geometry_changed',
      'input_focus_changed',
    },
  ),
  // 받은 ScannerError의 코드를 그대로 다시 올린다(새 코드 없음).
  'inventory_matcher_adapter.py': (1, <String>{}),
  // observe(…, code): 부르는 곳이 넘기는 코드.
  'inventory_navigation.py': (
    1,
    {'inventory_filter_unconfirmed', 'inventory_prepare_unconfirmed'},
  ),
  // check(…, code).
  'inventory_review_revisit.py': (
    1,
    {
      'inventory_page_changed',
      'inventory_restore_failed',
      'inventory_detail_unconfirmed',
    },
  ),
  // 크기 검사: 준비면 invalid_payload, 스캔이면 capture_failed.
  'inventory_title_resolution.py': (3, {'invalid_payload', 'capture_failed'}),
  // _error(code, …) — 아래에서 소스로 뽑는다.
  'scan_report.py': (1, <String>{}),
  'scanner_session.py': (
    1,
    {'catalog_revision_missing', 'catalog_revision_mismatch'},
  ),
  'windows_capture_worker.py': (1, {'cancelled', 'capture_timeout'}),
  'windows_scanner_adapter.py': (
    1,
    {'input_geometry_changed', 'input_focus_changed'},
  ),
};

void main() {
  group('① unsupported_scan_resolution — 실제 wire에서 안내까지', () {
    test('학생 스캔 시작 오류가 끊기지 않고 1280×720 안내가 된다', () async {
      final (process, client) = await _client();
      final scanner = ScannerProtocolClient(client);
      final start = scanner.startScannerSession(ScannerKind.student, 'w1');
      await Future<void>.delayed(Duration.zero);
      expect(process.last['method'], 'scanner.session.start');
      process.respondError({
        'code': 'unsupported_scan_resolution',
        'message': 'use a 1280x720 game window',
        'details': {'width': 2560, 'height': 1440, 'fullscreen': false},
      });
      Object? caught;
      try {
        await start;
      } catch (error) {
        caught = error;
      }
      expect(caught, isA<BackendRemoteException>());
      expect(
        (caught! as BackendRemoteException).code,
        'unsupported_scan_resolution',
      );
      final block = ScanResolutionBlock.fromError(caught)!;
      expect(block.kind, ScanResolutionBlockKind.unsupportedSize);
      expect(block.size, const AssetPrepareResolution(2560, 1440));
      expect(scanResolutionBlockText(block), contains('지금 게임 창은 2560×1440입니다'));
      expect(client.connection.value, BackendConnection.connected);
      expect(process.exited.isCompleted, isFalse);
      expect(
        client.diagnostics.value.lifecycle.any(
          (line) => line.contains('unlisted error code'),
        ),
        isFalse,
      );
      await client.dispose();
    });
  });

  group('② 목록 밖 코드는 끊지 않는다', () {
    for (final (method, payload) in [
      ('scanner.target.list', const <String, dynamic>{}),
      ('planning.student.get', const {'student_id': 'aru'}),
      ('tactical.state.get', const {'profile_id': 'p1'}),
    ]) {
      test('$method: 일반 오류로 넘기고 메서드 · 코드를 진단에 남긴다', () async {
        final (process, client) = await _client();
        final result = client.send(method, payload);
        await Future<void>.delayed(Duration.zero);
        process.respondError({
          'code': 'storage_error',
          'message': 'disk full',
          'retryable': true,
        });
        Object? caught;
        try {
          await result;
        } catch (error) {
          caught = error;
        }
        expect(caught, isA<BackendRemoteException>());
        final remote = caught! as BackendRemoteException;
        expect(remote.code, 'storage_error');
        expect(remote.retryable, isTrue);
        expect(client.connection.value, BackendConnection.connected);
        expect(process.exited.isCompleted, isFalse);
        expect(
          client.diagnostics.value.lifecycle.where(
            (line) =>
                line.endsWith('unlisted error code: $method storage_error'),
          ),
          hasLength(1),
        );
        // 다음 요청도 같은 프로세스로 간다.
        final writes = process.writes.length;
        unawaited(
          client.send(method, payload).catchError((_) => <String, dynamic>{}),
        );
        await Future<void>.delayed(Duration.zero);
        expect(process.writes.length, writes + 1);
        await client.dispose();
      });
    }

    for (final (name, error) in [
      ('코드 이름 꼴이 틀림', {'code': 'Not A Code', 'message': 'x'}),
      ('빈 message', {'code': 'storage_error', 'message': ''}),
      ('모르는 키', {'code': 'storage_error', 'message': 'x', 'extra': 1}),
      (
        'details가 맵이 아님',
        {'code': 'storage_error', 'message': 'x', 'details': 1},
      ),
    ]) {
      test('꼴이 틀린 오류는 그대로 치명 오류: $name', () async {
        final (process, client) = await _client();
        final result = client.send('scanner.target.list', const {});
        await Future<void>.delayed(Duration.zero);
        process.respondError(error);
        await expectLater(result, throwsA(isA<BackendProtocolException>()));
        expect(client.connection.value, BackendConnection.disconnected);
        await client.dispose();
      });
    }
  });

  group('③ 백엔드 스캐너 코드 전부가 프런트 목록에 있다', () {
    test('backend/core의 ScannerError 코드 − 프런트 scanner 목록 = 0', () {
      final core = Directory('../backend/core');
      expect(core.existsSync(), isTrue, reason: core.absolute.path);
      final literal = RegExp(r'''ScannerError\(\s*(['"])([a-z_]+)\1''');
      final variable = RegExp(r'''ScannerError\(\s*[A-Za-z_][\w.]*\s*,''');
      final reportError = RegExp(r'''_error\(\s*(['"])([a-z_]+)\1''');
      final codes = <String, Set<String>>{};
      final variableCounts = <String, int>{};
      final files = core.listSync().whereType<File>().where(
        (file) => file.path.endsWith('.py'),
      );
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        final text = file.readAsStringSync();
        for (final match in literal.allMatches(text)) {
          codes.putIfAbsent(match.group(2)!, () => {}).add(name);
        }
        final sites = variable.allMatches(text).length;
        if (sites > 0) variableCounts[name] = sites;
        if (name == 'scan_report.py') {
          for (final match in reportError.allMatches(text)) {
            codes.putIfAbsent(match.group(2)!, () => {}).add(name);
          }
        }
      }
      expect(
        variableCounts,
        {for (final entry in _variableSites.entries) entry.key: entry.value.$1},
        reason:
            '변수로 코드를 넘기는 ScannerError 자리가 바뀌었다 — 그 자리가 낼 수 있는 코드를 _variableSites에 적는다',
      );
      for (final entry in _variableSites.entries) {
        for (final code in entry.value.$2) {
          codes.putIfAbsent(code, () => {}).add(entry.key);
        }
      }
      // 뽑기가 실제로 돌았는지(R-99의 코드와 오래된 코드 몇 개).
      expect(
        codes.keys,
        containsAll([
          'unsupported_scan_resolution',
          'session_not_found',
          'report_not_ready',
        ]),
      );
      expect(codes.length, greaterThan(100));
      final known = PlanningProtocolClient.knownErrorCodes(
        'scanner.session.start',
      );
      final missing = {
        for (final entry in codes.entries)
          if (!known.contains(entry.key))
            entry.key: entry.value.toList()..sort(),
      };
      expect(missing, isEmpty, reason: '프런트 scanner 목록에 없는 백엔드 코드');
      // 같은 목록이 모든 scanner.* 메서드에 쓰인다(수량 조각은 따로 — 그 목록 밖 코드도 ②로 끊기지 않는다).
      expect(
        PlanningProtocolClient.knownErrorCodes('scanner.review.read_detail'),
        same(known),
      );
    });
  });
}
