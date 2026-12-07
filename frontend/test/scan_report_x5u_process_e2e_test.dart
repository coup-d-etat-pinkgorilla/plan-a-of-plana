// X5U process E2E: 실제 Python 백엔드(JSONL, `core.scan_report` · `ScannerSessionService`)로 스캔 신고를 한 번 돈다.
// 게임 창 없이 되는 범위만 본다(계약 "An empty selection is allowed when the session produced no candidates, so early
// capture failures can still be reported"): 대상은 고정 목록 1개, matcher는 취소될 때까지 progress만 내고 후보를 만들지
// 않는다. 끝나기 전 summary = report_not_ready → 취소 → summary(0칸 · 한계 null · pending) → 빈 선택 export(진단 전용
// ZIP, 크기 · SHA-256 확인) → 저장(가짜 저장 위치 = 임시 폴더) · 저장 취소(쓰기 0) → 모르는 세션 session_not_found.
// 저장소 · 사용자 폴더 · 그림 자산 폴더는 모두 새 임시 폴더다(실제 `%LOCALAPPDATA%\BA Planner`를 쓰지 않는다).
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _backendScript = r'''
import os
import sys
sys.path.insert(0, os.getcwd())
sys.stdin.reconfigure(encoding="utf-8")
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from core.application_protocol_v1 import ApplicationProtocolV1
from core.repository_store import JsonRepository
from core.scanner_session import ScannerSessionService
from core.stdio_server import serve

root = Path(sys.argv[1])


def matcher(target, cancel, progress):
    while not cancel.is_set():
        progress(0, None, "fixture")
        cancel.wait(0.02)
    return []


service = ScannerSessionService(
    target_provider=lambda: [{"target_id": "w1", "title": "fixture", "status": "ready"}],
    student_matcher=matcher,
    inventory_matcher=matcher,
    repository=JsonRepository(root),
    asset_status=lambda: {"ready": True, "manifest_version": 1, "missing": [], "corrupt": []},
)
serve(protocol=ApplicationProtocolV1(storage_root=root, scanner_service=service))
''';

/// 저장 대화상자 대역(임시 폴더에 쓴다, [cancel]이면 null).
class _Files implements ScanReportFileService {
  _Files(this.directory);

  final Directory directory;
  bool cancel = false;
  int calls = 0;

  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    calls += 1;
    if (cancel) return null;
    final file = File(
      '${directory.path}${Platform.pathSeparator}$suggestedName',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}

Future<ScannerEvent> _next(
  List<ScannerEvent> events,
  ScannerSession session,
  ScannerEventKind kind,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    for (final event in events) {
      if (event.sessionId == session.id && event.eventKind == kind) {
        return event;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('no ${kind.name} event from the real backend');
}

Matcher _remote(String code) => throwsA(
  isA<BackendRemoteException>().having((error) => error.code, 'code', code),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real backend: not ready, summary, empty-selection diagnostic ZIP, save and cancel',
    () async {
      final root = await Directory.systemTemp.createTemp('ba_planner_x5u_e2e_');
      final sep = Platform.pathSeparator;
      final script = File('${root.path}${sep}x5u_report_backend.py')
        ..writeAsStringSync(_backendScript);
      final dataRoot = Directory('${root.path}${sep}data')..createSync();
      final userDir = Directory('${root.path}${sep}user')..createSync();
      final saveDir = Directory('${root.path}${sep}saved')..createSync();
      final backendDirectory = Directory(
        '${Directory.current.parent.path}${sep}backend',
      );
      final venvPython = File(
        '${backendDirectory.path}$sep.venv$sep'
        '${Platform.isWindows ? 'Scripts' : 'bin'}$sep'
        '${Platform.isWindows ? 'python.exe' : 'python'}',
      );
      final executable = venvPython.existsSync()
          ? venvPython.absolute.path
          : Platform.isWindows
          ? 'py'
          : 'python3';
      final usesPyLauncher =
          executable.split(RegExp(r'[/\\]')).last.toLowerCase() == 'py';
      final config = BackendProcessConfig(
        executable: executable,
        arguments: [
          if (Platform.isWindows && usesPyLauncher) '-3.11',
          '-u',
          script.absolute.path,
          dataRoot.absolute.path,
        ],
        workingDirectory: backendDirectory.absolute.path,
        environment: {
          'BA_PLANNER_STORAGE_ROOT': dataRoot.path,
          'BA_PLANNER_USER_DIR': userDir.path,
          'BA_PLANNER_V6_DIR': '${root.path}${sep}no-v6',
          'BA_PLANNER_ASSET_DIR': backendDirectory.absolute.path,
        },
      );
      final service = ProcessAppService(
        PlanningProtocolClient(
          () => startBackendProcess(config),
          defaultTimeout: const Duration(seconds: 20),
        ),
      );
      final events = <ScannerEvent>[];
      final errors = <Object>[];
      final subscription = service.scannerEvents.listen(
        events.add,
        onError: errors.add,
      );
      try {
        await service.reconnect();
        expect((await service.listScannerTargets()).single.id, 'w1');
        final session = await service.startScannerSession(
          ScannerKind.student,
          'w1',
        );

        // 끝나기 전: report_not_ready(새 scanner 오류 — 연결은 그대로).
        await expectLater(
          service.scannerReportSummary(session),
          _remote('report_not_ready'),
        );
        expect(service.lastTerminalScannerSession.value, isNull);

        expect(
          (await service.cancelScannerSession(session))['accepted'],
          isTrue,
        );
        final terminal = await _next(
          events,
          session,
          ScannerEventKind.terminal,
        );
        expect(terminal.payload['outcome'], 'cancelled');
        expect(service.lastTerminalScannerSession.value?.id, session.id);

        final summary = await service.scannerReportSummary(session);
        expect(summary.candidateCount, 0);
        expect(summary.problemCells, 0);
        expect(summary.limits.fallbackCells, isNull);
        expect(summary.limits.unconfirmedCells, isNull);
        expect(summary.limits.failedSlots, isNull);
        expect(summary.limitExceeded, isNull);
        expect(summary.limitCalibration, ScannerReportLimitCalibration.pending);

        // 패널 상태(저장 대화상자만 대역): 빈 선택 허용 → export → SHA 확인 → 임시 폴더에 저장.
        final files = _Files(saveDir);
        final controller = ScanReportController(
          service: service,
          scanner: service,
          session: session,
          files: files,
          context: const ScannerReportContext(
            appVersion: '0.1.0',
            windowSize: (1280, 720),
            dpi: 96,
          ),
        );
        addTearDown(controller.dispose);
        await controller.load();
        expect(controller.phase, ScanReportPhase.ready);
        expect(controller.candidates, isEmpty);
        expect(controller.canSave, isTrue);
        controller.setNote('실제 백엔드 X5U 진단');

        files.cancel = true;
        await controller.save();
        expect(files.calls, 1);
        expect(saveDir.listSync(), isEmpty);
        expect(controller.phase, ScanReportPhase.ready);

        files.cancel = false;
        await controller.save();
        expect(
          controller.phase,
          ScanReportPhase.saved,
          reason: controller.error,
        );
        final export = controller.export!;
        expect(export.filename, scannerReportFilename);
        expect(export.recognitionReplay, isFalse);
        expect(export.imagesIncluded, 0);
        expect(export.summary.candidateCount, 0);
        final saved = File(controller.savedPath!);
        final bytes = saved.readAsBytesSync();
        expect(bytes.length, export.bytes);
        expect(sha256Hex(bytes), export.sha256);
        expect(bytes.sublist(0, 4), [0x50, 0x4b, 0x03, 0x04]);
        expect(saveDir.listSync().map((entry) => entry.uri.pathSegments.last), [
          scannerReportFilename,
        ]);

        // 후보가 없던 세션에 없는 후보를 고르면 candidate_not_found.
        await expectLater(
          service.exportScannerReport(
            ScannerReportRequest(
              session: session,
              candidateIds: const ['missing'],
              includeImages: false,
              note: '',
              context: const ScannerReportContext(),
            ),
          ),
          _remote('candidate_not_found'),
        );
        // 모르는 세션.
        await expectLater(
          service.scannerReportSummary(
            const ScannerSession(
              id: 'missing-session',
              generation: 1,
              kind: ScannerKind.student,
            ),
          ),
          _remote('session_not_found'),
        );
        expect(errors, isEmpty);
        expect(
          service.state.value.connection.name,
          'connected',
          reason: 'report errors must not drop the backend',
        );
      } finally {
        await subscription.cancel();
        await service.dispose();
        try {
          await root.delete(recursive: true);
        } on FileSystemException {
          // Windows가 파일을 늦게 놓으면 임시 폴더는 남겨 둔다.
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
