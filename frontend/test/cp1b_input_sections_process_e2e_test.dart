// CP1b: 실제 Python 백엔드(main `backend/core`)의 C안 입력 전용 구간을 Dart 클라이언트로 — XB `test_cooperative_stdio.py`와
// 같은 순서(승인 → receipt → active → 끝 · 중복 승인은 다시 켜지 않음 · snapshot ended, 거절 → 취소는 active 0, 승인 대기 중 EOF는
// 교착 없이 끝남). 합성 matcher는 XB `cooperative_stdio_fixture.py`와 같다(게임 · native 호출 0). PX2 격리 환경.
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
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
from core.cooperative_input import SectionStopped
from core.scanner_session import ScannerSessionService, ScannerError
from core.stdio_server import serve

root = Path(sys.argv[1])


def match(target, cancel, progress):
    sections = target.get("_scanner_input_sections")
    if sections is not None:
        sections.request("panel_transaction", "detail_required")
        try:
            sections.wait(cancel, lambda: dict(available=True, buttons_clear=True, idle_seconds=1, counter=0))
        except SectionStopped as exc:
            if not cancel.is_set():
                target["_scanner_control"].checkpoint()
            raise ScannerError("cancelled", "synthetic session stopped") from exc
        sections.complete()
    return []


scanner = ScannerSessionService(
    target_provider=lambda: [{"target_id": "synthetic", "title": "synthetic", "status": "ready"}],
    student_matcher=match,
    inventory_matcher=match,
    repository=None,
    asset_status=lambda: {"ready": True, "manifest_version": 1, "missing": [], "corrupt": []},
)
serve(protocol=ApplicationProtocolV1(storage_root=root, scanner_service=scanner))
''';

/// 완료 대기: [found]가 값을 낼 때까지(최대 10초) 이벤트 고리를 넘긴다.
Future<T> _until<T>(T? Function() found, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    final value = found();
    if (value != null) return value;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('no $what from the real backend');
}

class _Backend {
  _Backend._(this.service, this.events, this.errors, this.handles);

  final ProcessAppService service;
  final List<ScannerEvent> events;
  final List<Object> errors;
  final List<BackendProcessHandle> handles;

  static Future<_Backend> start() async {
    final storageRoot = await Directory.systemTemp.createTemp(
      'ba_planner_v7_cp1b_sections_',
    );
    addTearDown(() => storageRoot.delete(recursive: true));
    final script = File(
      '${storageRoot.path}${Platform.pathSeparator}cp1b_sections_backend.py',
    )..writeAsStringSync(_backendScript);
    final dataRoot = Directory(
      '${storageRoot.path}${Platform.pathSeparator}data',
    )..createSync();
    final backendDirectory = Directory('../backend');
    final virtualEnvironmentPython = File(
      '${backendDirectory.path}${Platform.pathSeparator}.venv'
      '${Platform.pathSeparator}${Platform.isWindows ? 'Scripts' : 'bin'}'
      '${Platform.pathSeparator}${Platform.isWindows ? 'python.exe' : 'python'}',
    );
    final executable = virtualEnvironmentPython.existsSync()
        ? virtualEnvironmentPython.absolute.path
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
      environment: isolatedBackendEnvironment(
        label: 'cp1b',
        storageRoot: dataRoot,
        extra: {'BA_PLANNER_ASSET_DIR': backendDirectory.absolute.path},
      ),
    );
    final handles = <BackendProcessHandle>[];
    final service = ProcessAppService(
      PlanningProtocolClient(() async {
        final handle = await startBackendProcess(config);
        handles.add(handle);
        return handle;
      }, defaultTimeout: const Duration(seconds: 10)),
      // R-42: 제품은 묶음 ⑥부터 `session_input_v1`을 협상한다. 이 시험은 C안 백엔드 경로를 보므로 옛 정책으로 시작한다.
      proposeSessionInput: false,
    );
    final events = <ScannerEvent>[];
    final errors = <Object>[];
    final subscription = service.scannerEvents.listen(
      events.add,
      onError: errors.add,
    );
    addTearDown(subscription.cancel);
    await service.reconnect();
    return _Backend._(service, events, errors, handles);
  }

  /// 학생 시작(opt-in 협상) → 첫 구간 요청까지.
  Future<(ScannerSession, ScannerInputSection)> startStudent() async {
    final session = await service.startScannerSession(
      ScannerKind.student,
      'synthetic',
    );
    expect(session.cooperativeInput, isTrue);
    final required = await _until(
      () => events
          .where(
            (event) =>
                event.sessionId == session.id &&
                event.eventKind == ScannerEventKind.inputSectionRequired,
          )
          .firstOrNull,
      'input_section_required',
    );
    return (session, required.inputSection!);
  }

  int count(ScannerSession session, ScannerEventKind kind) => events
      .where(
        (event) => event.sessionId == session.id && event.eventKind == kind,
      )
      .length;

  ScannerEvent? terminal(ScannerSession session) => events
      .where(
        (event) =>
            event.sessionId == session.id &&
            event.eventKind == ScannerEventKind.terminal,
      )
      .firstOrNull;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'approve: receipt, one active, ended; a repeat cannot reactivate',
    () async {
      final backend = await _Backend.start();
      try {
        final (session, section) = await backend.startStudent();
        expect(section.state, ScannerInputSectionState.requested);
        expect(
          section.operation,
          ScannerInputSectionOperation.panelTransaction,
        );
        expect(section.reason, ScannerInputSectionReason.detailRequired);
        final receipt = await backend.service.answerScannerInputSection(
          session,
          leaseId: section.leaseId,
          decision: ScannerInputDecision.approve,
        );
        expect(receipt.accepted, isTrue);
        expect(receipt.state, ScannerInputSectionState.arming);
        expect(receipt.reason, ScannerInputReceiptReason.approved);
        final terminal = await _until(
          () => backend.terminal(session),
          'terminal',
        );
        expect(terminal.payload['outcome'], 'completed');
        expect(backend.count(session, ScannerEventKind.inputSectionActive), 1);
        final ended = backend.events.singleWhere(
          (event) =>
              event.sessionId == session.id &&
              event.eventKind == ScannerEventKind.inputSectionEnded,
        );
        expect(
          ended.inputSection!.outcome,
          ScannerInputSectionOutcome.completed,
        );

        // 같은 결정 재전송: 같은 receipt(true · arming)이지만 다시 켜지지 않는다.
        final repeated = await backend.service.answerScannerInputSection(
          session,
          leaseId: section.leaseId,
          decision: ScannerInputDecision.approve,
        );
        expect(repeated.accepted, isTrue);
        final snapshot = await backend.service.scannerSnapshot(session);
        expect(snapshot.inputPolicy, scannerCooperativeInputPolicy);
        expect(snapshot.inputSection!.state, ScannerInputSectionState.ended);
        expect(backend.count(session, ScannerEventKind.inputSectionActive), 1);
        expect(backend.errors, isEmpty);
      } finally {
        await backend.service.dispose();
      }
    },
  );

  test('decline then cancel never activates', () async {
    final backend = await _Backend.start();
    try {
      final (session, section) = await backend.startStudent();
      final receipt = await backend.service.answerScannerInputSection(
        session,
        leaseId: section.leaseId,
        decision: ScannerInputDecision.decline,
      );
      expect(receipt.accepted, isTrue);
      expect(receipt.reason, ScannerInputReceiptReason.declined);
      await backend.service.cancelScannerSession(session);
      await _until(() => backend.terminal(session), 'terminal');
      expect(backend.count(session, ScannerEventKind.inputSectionActive), 0);
      // 거절로 끝난 구간 뒤 일시정지가 왔다면 그 사유는 새 opt-in 사유다.
      for (final paused in backend.events.where(
        (event) =>
            event.sessionId == session.id &&
            event.eventKind == ScannerEventKind.paused,
      )) {
        expect(paused.pauseReason, ScannerPauseReason.inputSectionDeclined);
      }
      expect(backend.errors, isEmpty);
    } finally {
      await backend.service.dispose();
    }
  });

  test('closing input while approval is pending ends the backend', () async {
    final backend = await _Backend.start();
    await backend.startStudent();
    await backend.service.dispose();
    final exit = await backend.handles.single.exitCode.timeout(
      const Duration(seconds: 10),
    );
    expect(exit, 0);
  });
}
