import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// EV 9 (CM 2026-12-04 14:00): 배포판(`<폴더>/app/ba_planner_v7.exe` 옆 `<폴더>/release-manifest.json`)은 함께 든 Python으로만
/// 엔진을 켠다. 그 파일이 없으면(백신 격리 · 덜 푼 압축) 설치된 Python으로 대신 켜지 않고 이 이유로 시작에 실패한다 — 개발
/// PC에서는 문제를 가리고, 사용자 PC에서는 이유 없는 시작 실패가 되던 길이다.
class BackendFilesMissingException implements Exception {
  const BackendFilesMissingException();

  static const relativePath = r'app\backend\.venv\Scripts\python.exe';

  @override
  String toString() =>
      '계산 엔진 파일($relativePath)이 없습니다. 받은 압축 파일을 새 폴더에 모두 풀고 다시 실행해 주세요.';
}

class BackendProcessConfig {
  BackendProcessConfig({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    Map<String, String> environment = const {},
  }) : environment = Map.unmodifiable(environment);

  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final Map<String, String> environment;

  static BackendProcessConfig resolve({
    String pythonExecutable = '',
    String backendDirectory = '',
    Map<String, String> environment = const {},
    @visibleForTesting String? resolvedExecutable,
  }) {
    final directory = backendDirectory.isNotEmpty
        ? Directory(backendDirectory)
        : _findBackendDirectory();
    if (!directory.existsSync()) {
      throw StateError('Backend directory does not exist: ${directory.path}');
    }
    final localVirtualEnvironment = File(
      '${directory.path}${Platform.pathSeparator}.venv'
      '${Platform.pathSeparator}${Platform.isWindows ? 'Scripts' : 'bin'}'
      '${Platform.pathSeparator}${Platform.isWindows ? 'python.exe' : 'python'}',
    );
    if (pythonExecutable.isEmpty &&
        !localVirtualEnvironment.existsSync() &&
        isDistributionExecutable(
          resolvedExecutable ?? Platform.resolvedExecutable,
        )) {
      throw const BackendFilesMissingException();
    }
    final executable = pythonExecutable.isNotEmpty
        ? pythonExecutable
        : localVirtualEnvironment.existsSync()
        ? localVirtualEnvironment.absolute.path
        : (Platform.isWindows ? 'py' : 'python3');
    final executableName = executable
        .split(RegExp(r'[/\\]'))
        .last
        .toLowerCase();
    final arguments = <String>[
      if (Platform.isWindows && executableName == 'py') '-3.11',
      '-m',
      'core.backend_process',
    ];
    return BackendProcessConfig(
      executable: executable,
      arguments: arguments,
      workingDirectory: directory.absolute.path,
      environment: environment,
    );
  }

  /// EV 9: 런처가 여는 배포판 앱인지. 개발 빌드(`release/`)와 시험 실행은 아니다.
  static bool isDistributionExecutable(String executablePath) {
    final appDirectory = File(executablePath).parent;
    final name = appDirectory.path
        .split(RegExp(r'[/\\]'))
        .lastWhere((part) => part.isNotEmpty, orElse: () => '');
    return name.toLowerCase() == 'app' &&
        File(
          '${appDirectory.parent.path}${Platform.pathSeparator}release-manifest.json',
        ).existsSync();
  }

  static Directory _findBackendDirectory() {
    var directory = File(Platform.resolvedExecutable).parent;
    for (var index = 0; index < 8; index += 1) {
      final candidate = Directory(
        '${directory.path}${Platform.pathSeparator}backend',
      );
      if (File(
        '${candidate.path}${Platform.pathSeparator}core'
        '${Platform.pathSeparator}backend_process.py',
      ).existsSync()) {
        return candidate;
      }
      directory = directory.parent;
    }
    throw StateError(
      'Could not locate backend relative to ${Platform.resolvedExecutable}. '
      'Set BA_PLANNER_BACKEND_DIR.',
    );
  }
}

abstract interface class BackendProcessHandle {
  Stream<String> get stdoutLines;

  Stream<String> get stderrLines;

  Future<int> get exitCode;

  void writeLine(String line);

  Future<void> closeInput();

  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]);
}

typedef BackendProcessStarter = Future<BackendProcessHandle> Function();

/// 시험 전용 시작 검사(PX2). 앱에서는 늘 null이라 [startBackendProcess] 동작이 같다. `test/flutter_test_config.dart`가
/// 채워 격리 임시 사용자 폴더 없이 실제 백엔드를 띄우는 시험을 시작 전에 막는다.
void Function(BackendProcessConfig config)? debugBackendStartCheck;

Future<BackendProcessHandle> startBackendProcess(
  BackendProcessConfig config,
) async {
  debugBackendStartCheck?.call(config);
  final process = await Process.start(
    config.executable,
    config.arguments,
    workingDirectory: config.workingDirectory,
    environment: config.environment,
    includeParentEnvironment: true,
    runInShell: false,
  );
  return IoBackendProcessHandle(process);
}

class IoBackendProcessHandle implements BackendProcessHandle {
  IoBackendProcessHandle(this._process);

  final Process _process;

  /// SF1: 실제 자식 프로세스 PID(승인 직전 전경 권한 대상 판정, `foreground_grant_service.dart`).
  int get pid => _process.pid;

  @override
  Stream<String> get stdoutLines =>
      _process.stdout.transform(utf8.decoder).transform(const LineSplitter());

  @override
  Stream<String> get stderrLines => _process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  void writeLine(String line) {
    _process.stdin.writeln(line);
  }

  @override
  Future<void> closeInput() => _process.stdin.close();

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    return _process.kill(signal);
  }
}
