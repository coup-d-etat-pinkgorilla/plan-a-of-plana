// X2V process E2E: 실제 Python 백엔드(JSONL, `ScannerSessionService` · `core.scanner_diagnostics`)가 앱이 보내는
// `include_diagnostics: true`에 학생 terminal `termination`(이벤트 · snapshot) · summary `diagnostics`를 돌려주고, 신고 context
// `scanner_diagnostics.readiness`를 받거나 거절하는지 본다. X2AA(XB33 cf-handoff 6번): 이 시험 환경은 자료 목록을 읽지 못하므로
// 모양이 맞는 이름은 버리고 수는 받는다. 경로 구분자가 든 이름은 여전히 invalid_payload → 진단 없이 다시 만들기. 게임 창 없이
// 되는 범위만: 대상은 고정 목록 1개(측정 DPI 144), 학생 matcher는 후보 없이 보고된 끝 기록(조기 종료 — 아리스 후보 모양)을 낸다.
// 저장소 · 사용자 폴더 · 그림 자산 폴더는 모두 새 임시 폴더다(실제 `%LOCALAPPDATA%\BA Planner`를 쓰지 않는다).
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

const _backendScript = r'''
import os
import sys
sys.path.insert(0, os.getcwd())
sys.stdin.reconfigure(encoding="utf-8")
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from core.application_protocol_v1 import ApplicationProtocolV1
from core.repository_store import JsonRepository
from core.scanner_session import ScanBatchResult, ScannerSessionService
from core.stdio_server import serve

root = Path(sys.argv[1])


def student(target, cancel, progress):
    progress(1, None, "fixture")
    if target.get("student_scan_mode") == "full":
        return ScanBatchResult([], termination={
            "version": 1, "reason": "identity_review_limit",
            "last_student_id": "aru", "last_student_index": 3,
            "processed_students": 3, "collected_candidates": 0,
            "total_students": None, "coverage_complete": False,
        })
    return []


def inventory(target, cancel, progress):
    return []


service = ScannerSessionService(
    target_provider=lambda: [{"target_id": "w1", "title": "fixture", "status": "ready", "dpi": 144}],
    student_matcher=student,
    inventory_matcher=inventory,
    repository=JsonRepository(root),
    asset_status=lambda: {"ready": True, "manifest_version": 1, "missing": [], "corrupt": []},
)
serve(protocol=ApplicationProtocolV1(storage_root=root, scanner_service=service))
''';

/// 앱 모델([ScannerReadinessDiagnostic.toWire])은 경로 꼴 이름을 보내기 전에 막는다. 백엔드가 여전히 거절하는 이름을
/// 확인하려고 시험에서만 readiness wire의 이름을 바꿔 보낸다. 진단을 뺀 context는 그대로다.
class _PathNameContext extends ScannerReportContext {
  const _PathNameContext({super.scannerDiagnostics});

  @override
  Map<String, dynamic> toWire() {
    final wire = super.toWire();
    final diagnostics = Map<String, dynamic>.of(
      wire['scanner_diagnostics'] as Map<String, dynamic>,
    );
    diagnostics['readiness'] = {
      ...diagnostics['readiness'] as Map<String, dynamic>,
      'missing_names': ['shots/not_in_catalog.png'],
    };
    return {...wire, 'scanner_diagnostics': diagnostics};
  }
}

/// 저장 대화상자 대역(임시 폴더에 쓴다).
class _Files implements ScanReportFileService {
  _Files(this.directory);

  final Directory directory;

  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    final file = File(
      '${directory.path}${Platform.pathSeparator}$suggestedName',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}

Future<ScannerEvent> _terminal(
  List<ScannerEvent> events,
  ScannerSession session,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    for (final event in events) {
      if (event.sessionId == session.id &&
          event.eventKind == ScannerEventKind.terminal) {
        return event;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('no terminal event from the real backend');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real backend: termination, summary diagnostics, readiness export accepted and rejected',
    () async {
      final root = await Directory.systemTemp.createTemp('ba_planner_x2v_e2e_');
      final sep = Platform.pathSeparator;
      final script = File('${root.path}${sep}x2v_diagnostics_backend.py')
        ..writeAsStringSync(_backendScript);
      final dataRoot = Directory('${root.path}${sep}data')..createSync();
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
        // PX2: 사용자 폴더 · LOCALAPPDATA · 게임 탐색 끔은 공용 격리 값, 저장소는 이 시험의 dataRoot.
        environment: IsolatedBackendEnv.create(
          label: 'x2v_diagnostics',
          storageRoot: dataRoot,
          extra: {'BA_PLANNER_ASSET_DIR': backendDirectory.absolute.path},
        ).environment,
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
        // 대상 측정 DPI는 읽기 모델에만 받는다.
        expect((await service.listScannerTargets()).single.dpi, 144);

        // 학생 전체: 보고된 조기 종료 → completed + coverage false(아리스 후보 모양).
        final full = await service.startScannerSession(
          ScannerKind.student,
          'w1',
          studentScanMode: StudentScanMode.full,
        );
        final terminal = await _terminal(events, full);
        expect(terminal.payload['outcome'], 'completed');
        final termination = terminal.termination!;
        expect(
          termination.reason,
          ScannerTerminationReason.identityReviewLimit,
        );
        expect(termination.lastStudentId, 'aru');
        expect(termination.lastStudentIndex, 3);
        expect(termination.processedStudents, 3);
        expect(termination.collectedCandidates, 0);
        expect(termination.totalStudents, isNull);
        expect(termination.coverageComplete, isFalse);

        final snapshot = await service.scannerSnapshot(full);
        expect(snapshot.termination?.reason, termination.reason);
        expect(snapshot.termination?.lastStudentIndex, 3);

        final summary = await service.scannerReportSummary(full);
        final diagnostics = summary.diagnostics!;
        expect(diagnostics.readiness, isNull);
        expect(diagnostics.termination?.reason, termination.reason);
        expect(diagnostics.termination?.coverageComplete, isFalse);
        expect(diagnostics.dpi, 144);

        // 신고: 수만 담은 readiness는 받는다(응답 요약에 돌아온다).
        final accepted = ScanReportController(
          service: service,
          scanner: service,
          session: full,
          files: _Files(saveDir),
          context: ScannerReportContext(
            scannerDiagnostics: ScannerReportClientDiagnostics(
              readiness: ScannerReadinessDiagnostic.notReady(
                missingCount: 2,
                corruptCount: 0,
              ),
            ),
          ),
        );
        addTearDown(accepted.dispose);
        await accepted.load();
        expect(accepted.phase, ScanReportPhase.ready, reason: accepted.error);
        expect(accepted.measuredDpi, 144);
        await accepted.save();
        expect(accepted.phase, ScanReportPhase.saved, reason: accepted.error);
        final readiness = accepted.export!.summary.diagnostics!.readiness!;
        expect(readiness.state, ScannerReadinessDiagnosticState.notReady);
        expect(readiness.missingCount, 2);
        expect(readiness.missingNames, isEmpty);

        // (a) 자료 목록을 읽지 못하는 환경: 모양이 맞는 이름은 버리고 수는 받는다(XB33).
        final unverified = ScanReportController(
          service: service,
          scanner: service,
          session: full,
          files: _Files(saveDir),
          context: ScannerReportContext(
            scannerDiagnostics: ScannerReportClientDiagnostics(
              readiness: ScannerReadinessDiagnostic.notReady(
                missingCount: 1,
                corruptCount: 0,
                missingNames: const ['not_in_catalog.png'],
              ),
            ),
          ),
        );
        addTearDown(unverified.dispose);
        await unverified.load();
        await unverified.save();
        expect(unverified.diagnosticsRejected, isFalse);
        expect(
          unverified.phase,
          ScanReportPhase.saved,
          reason: unverified.error,
        );
        final kept = unverified.export!.summary.diagnostics!.readiness!;
        expect(kept.state, ScannerReadinessDiagnosticState.notReady);
        expect(kept.missingCount, 1);
        expect(kept.corruptCount, 0);
        expect(kept.missingNames, isEmpty);
        expect(kept.corruptNames, isEmpty);

        // (b) 경로 구분자가 든 이름은 여전히 거절된다 → 진단 없이 다시 만들기로 저장된다(신고는 막히지 않는다).
        final rejected = ScanReportController(
          service: service,
          scanner: service,
          session: full,
          files: _Files(saveDir),
          context: _PathNameContext(
            scannerDiagnostics: ScannerReportClientDiagnostics(
              readiness: ScannerReadinessDiagnostic.notReady(
                missingCount: 1,
                corruptCount: 0,
              ),
            ),
          ),
        );
        addTearDown(rejected.dispose);
        await rejected.load();
        await rejected.save();
        expect(rejected.diagnosticsRejected, isTrue);
        expect(rejected.errorCode, 'invalid_payload');
        expect(
          rejected.error,
          scanReportDiagnosticsRejectedText('invalid_payload'),
        );
        await rejected.saveWithoutDiagnostics();
        expect(rejected.phase, ScanReportPhase.saved, reason: rejected.error);
        expect(rejected.export!.summary.diagnostics, isNull);

        // 학생 한 명: single_complete · coverage null.
        final single = await service.startScannerSession(
          ScannerKind.student,
          'w1',
        );
        final singleEnd = (await _terminal(events, single)).termination!;
        expect(singleEnd.reason, ScannerTerminationReason.singleComplete);
        expect(singleEnd.coverageComplete, isNull);

        expect(errors, isEmpty);
        expect(
          service.state.value.connection.name,
          'connected',
          reason: 'diagnostics must not drop the backend',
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
