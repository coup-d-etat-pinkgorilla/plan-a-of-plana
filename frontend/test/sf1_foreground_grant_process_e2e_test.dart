// SF1 ③: 실제 Python 백엔드 자식 프로세스의 PID가 승인 직전 전경 권한 채널 인자(가짜 runner)로 가는지 — 앱이 띄운 그 자식
// (`.venv\Scripts\python.exe` 리다이렉터면 그 PID가 interpreter의 부모, 직접 interpreter면 그 PID 자체)이고, 재시작 뒤에는 새
// 자식 PID만 간다(옛 PID 0). 권한 뒤 실제 answer(approve)는 그대로 받아들여진다. 합성 matcher는 CP1b process 시험과 같다
// (게임 · native 호출 0). PX2 격리 환경. 기다림은 event · 응답 future로만(고정 sleep 0). IFG4: 앱 사전 검사 인자는 없어졌다(앞 창
// 판정은 runner 하나).
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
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
(Path(sys.argv[2]) / f"pid-{os.getpid()}.txt").write_text(f"{os.getpid()} {os.getppid()}", encoding="ascii")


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

class _Grants implements ForegroundGrantService {
  final List<int> pids = [];

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) async {
    pids.add(pid);
    return const ForegroundGrantResult(
      ForegroundGrantCode.granted,
      target: ForegroundGrantTarget.child,
    );
  }
}

/// 파이썬이 시작할 때 남긴 (getpid, getppid) 쌍들.
List<(int, int)> _reported(Directory root) => [
  for (final file in root.listSync().whereType<File>())
    if (file.uri.pathSegments.last.startsWith('pid-'))
      () {
        final parts = file.readAsStringSync().trim().split(' ');
        return (int.parse(parts[0]), int.parse(parts[1]));
      }(),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '현재 backend 자식 PID 하나만 권한 인자로 · 재시작 뒤 새 PID만 · answer는 그대로',
    () async {
      final storageRoot = await Directory.systemTemp.createTemp(
        'ba_planner_v7_sf1_grant_',
      );
      addTearDown(() => storageRoot.delete(recursive: true));
      final script = File(
        '${storageRoot.path}${Platform.pathSeparator}sf1_grant_backend.py',
      )..writeAsStringSync(_backendScript);
      final dataRoot = Directory(
        '${storageRoot.path}${Platform.pathSeparator}data',
      )..createSync();
      final pidRoot = Directory(
        '${storageRoot.path}${Platform.pathSeparator}pids',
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
          pidRoot.absolute.path,
        ],
        workingDirectory: backendDirectory.absolute.path,
        environment: isolatedBackendEnvironment(
          label: 'sf1',
          storageRoot: dataRoot,
          extra: {'BA_PLANNER_ASSET_DIR': backendDirectory.absolute.path},
        ),
      );
      final handles = <IoBackendProcessHandle>[];
      final tracker = BackendPidTracker();
      final service = ProcessAppService(
        PlanningProtocolClient(() async {
          final handle = await tracker.track(startBackendProcess(config));
          handles.add(handle as IoBackendProcessHandle);
          return handle;
        }, defaultTimeout: realBackendRequestTimeout),
        backendPids: tracker,
        // R-42: 제품은 묶음 ⑥부터 `session_input_v1`을 협상한다. 이 시험은 C안(협조 입력) 승인 권한 경로를 보므로 옛 정책으로 시작한다.
        proposeSessionInput: false,
      );
      addTearDown(service.dispose);
      final grants = _Grants();

      expect(service.currentBackendProcessId, isNull);
      await service.reconnect();
      expect(service.state.value.connection, BackendConnection.connected);
      final first = service.currentBackendProcessId;
      expect(first, handles.single.pid);
      // 연결됨은 프로세스가 뜬 때다 — 첫 응답을 받은 뒤에 파이썬이 남긴 PID를 읽는다.
      await service.listScannerTargets();
      final firstReport = _reported(pidRoot).single;
      // 앱이 띄운 그 자식: 직접 interpreter(getpid)이거나 그 interpreter의 부모 launcher(getppid).
      expect([firstReport.$1, firstReport.$2], contains(first));

      // 승인 직전 권한 → 실제 answer(approve)는 그대로 받아들여진다.
      final required = service.scannerEvents.firstWhere(
        (event) => event.eventKind == ScannerEventKind.inputSectionRequired,
      );
      final session = await service.startScannerSession(
        ScannerKind.student,
        'synthetic',
      );
      expect(session.cooperativeInput, isTrue);
      final section = (await required.timeout(
        realBackendRequestTimeout,
      )).inputSection!;
      final grant = await requestBackendForeground(
        identity: service,
        grants: grants,
      );
      expect(grant.granted, isTrue);
      expect(grants.pids, [first]);
      final terminal = service.scannerEvents.firstWhere(
        (event) =>
            event.sessionId == session.id &&
            event.eventKind == ScannerEventKind.terminal,
      );
      final receipt = await service.answerScannerInputSection(
        session,
        leaseId: section.leaseId,
        decision: ScannerInputDecision.approve,
      );
      expect(receipt.accepted, isTrue);
      expect(receipt.reason, ScannerInputReceiptReason.approved);
      expect(
        (await terminal.timeout(realBackendRequestTimeout)).payload['outcome'],
        'completed',
      );

      // 재시작: 옛 자식은 끝나고 새 자식 PID만 남는다.
      final oldHandle = handles.single;
      await service.restartBackend();
      expect(service.state.value.connection, BackendConnection.connected);
      await oldHandle.exitCode.timeout(realBackendRequestTimeout);
      expect(handles, hasLength(2));
      final second = service.currentBackendProcessId;
      expect(second, handles.last.pid);
      expect(second, isNot(first));
      await service.listScannerTargets();
      final secondReport = _reported(
        pidRoot,
      ).where((report) => report != firstReport).single;
      expect([secondReport.$1, secondReport.$2], contains(second));
      await requestBackendForeground(identity: service, grants: grants);
      expect(grants.pids, [first, second]);
      expect(grants.pids, isNot(contains(foregroundGrantAnyProcess)));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
