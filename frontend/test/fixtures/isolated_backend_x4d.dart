// X4D: 실제 Python 백엔드(`core.backend_process`)를 격리된 임시 사용자 폴더 위에 띄운다(process 시험 전용).
// 격리 변수는 PX2 공용 [IsolatedBackendEnv](BA_PLANNER_USER_DIR · STORAGE_ROOT · V6_DIR · LOCALAPPDATA 등 모두 새 임시
// 폴더) — 명시 override면 백엔드는 사용자 자료 이관을 건너뛰고 실제 `%LOCALAPPDATA%\BA Planner`를 쓰지 않는다.
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'isolated_backend_env.dart';

/// 격리된 임시 사용자 폴더 하나와 그 위의 실제 백엔드 서비스.
class IsolatedBackend {
  IsolatedBackend._(this.env, this.service);

  final IsolatedBackendEnv env;
  final ProcessAppService service;

  Directory get root => env.root;
  Directory get storage => env.storage;

  /// [entryScript](backend 기준 상대 경로)를 주면 마지막 `-m core.backend_process` 대신 그 시험 전용 시작 파일을
  /// 연다(같은 Python 실행 파일 · `-3.11` · 격리 환경 · backend 작업 폴더). 예: [tutorialNoGameEntry].
  static Future<IsolatedBackend> start(
    String label, {
    String? entryScript,
  }) async {
    final env = IsolatedBackendEnv.create(label: 'x4d_$label');
    final resolved = BackendProcessConfig.resolve(
      backendDirectory:
          '${Directory.current.parent.path}${Platform.pathSeparator}backend',
      environment: env.environment,
    );
    final config = entryScript == null
        ? resolved
        : BackendProcessConfig(
            executable: resolved.executable,
            arguments: [
              ...resolved.arguments.take(resolved.arguments.length - 2),
              '${resolved.workingDirectory}${Platform.pathSeparator}'
                  '${entryScript.replaceAll('/', Platform.pathSeparator)}',
            ],
            workingDirectory: resolved.workingDirectory,
            environment: resolved.environment,
          );
    final service = ProcessAppService(
      PlanningProtocolClient(
        () => startBackendProcess(config),
        defaultTimeout: const Duration(seconds: 30),
        waitForStartupProbe: true,
        startupProbeTimeout: const Duration(seconds: 60),
      ),
    );
    return IsolatedBackend._(env, service);
  }

  /// 임시 계정 소유 저장소(`tutorial-practice/owned`).
  Directory get owned => Directory(
    '${storage.path}${Platform.pathSeparator}tutorial-practice'
    '${Platform.pathSeparator}owned',
  );

  int ownedCount() => owned.existsSync() ? owned.listSync().length : 0;

  /// 임시 계정 소유 폴더(`tutorial-practice/`) 밖의 일반 저장소 파일 bytes(잠금 · guard 파일, 원자 쓰기 중간 `.tmp`
  /// 제외). 백엔드가 그 사이에 지운 파일은 건너뛴다(목록과 읽기 사이 경합).
  Map<String, List<int>> realBytes() {
    final result = <String, List<int>>{};
    if (!storage.existsSync()) return result;
    for (final entity in storage.listSync(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.path
          .substring(storage.path.length + 1)
          .replaceAll(r'\', '/');
      final name = relative.split('/').last;
      if (relative.startsWith('tutorial-practice/') ||
          name.endsWith('.guard') ||
          name.endsWith('.lock') ||
          name.endsWith('.tmp')) {
        continue;
      }
      try {
        result[relative] = entity.readAsBytesSync();
      } on PathNotFoundException {
        continue;
      }
    }
    return result;
  }

  Future<void> dispose() async {
    await service.dispose();
    await env.dispose();
  }
}

/// XB 19:36 · 19:41: 실제 stdio main 그대로, 게임 창 유무 조회만 '없음'으로 바꾸고 진짜 스캐너를 만들면 시험이
/// 실패하는 시험 전용 시작 파일. 게임이 켜져 있어도 튜토리얼 process 시험이 진짜 스캐너를 만들지 않는다(CM 18:08 · 22:20).
const tutorialNoGameEntry = 'tests/tutorial_process_no_game.py';

/// [code]의 원격 오류(`BackendRemoteException`)로 끝나는가.
Matcher throwsRemote(String code) => throwsA(
  isA<BackendRemoteException>().having((error) => error.code, 'code', code),
);
