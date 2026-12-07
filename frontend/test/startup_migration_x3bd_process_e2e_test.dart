// X3BD: 실제 Python 백엔드로 첫 시작 이관을 일으켜, 시작 probe가 `user_data_migrating`을 받는 동안 같은 프로세스를 유지하다
// 정상 응답으로 넘어가는지 본다(XB X3B cf-handoff 필수 검증 — 실제 백엔드 1개).
// 이관은 사용자 폴더 덮어쓰기(BA_PLANNER_USER_DIR · BA_PLANNER_STORAGE_ROOT)가 없을 때만 일어나므로, 이 시험만 두 값을 비우고
// LOCALAPPDATA를 PX2 격리 임시 폴더(`IsolatedBackendEnv`) 아래 합성 폴더로 준다. 옛 자료는 그 아래 `BA Planner/repository`에
// 만든 작은 합성 파일뿐이다. 실제 `%LOCALAPPDATA%\BA Planner`는 열지 않는다 — PX2 시작 검사 대신 이 시험의 더 좁은 검사
// ([_requireSyntheticMigration])가 LOCALAPPDATA가 시스템 임시 폴더 안이고 어떤 값도 실제 사용자 폴더를 가리키지 않음을 본다.
// fe_gate는 이 파일을 process 시험으로 나눈다(`startBackendProcess` → `Process.start`, 한 파일씩 직렬).
import 'dart:async';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

String _join(List<String> parts) => parts.join(Platform.pathSeparator);

bool _insideTemp(String path) {
  String normalize(String value) {
    final absolute = File(value).absolute.path.replaceAll('/', r'\');
    return Platform.isWindows ? absolute.toLowerCase() : absolute;
  }

  final temp = normalize(Directory.systemTemp.path);
  final value = normalize(path);
  return value.startsWith('$temp${Platform.pathSeparator}');
}

/// 이 시험의 시작 검사: 사용자 폴더 덮어쓰기는 비어 있어야 하고(이관을 일으킨다), LOCALAPPDATA는 시스템 임시 폴더 안,
/// 나머지 `BA_PLANNER_*` · LOCALAPPDATA 값은 실제 사용자 폴더 밖(PX2 [backendIsolationProblems]의 "없음" 말고 전부).
void _requireSyntheticMigration(BackendProcessConfig config) {
  final environment = config.environment;
  final problems = [
    for (final problem in backendIsolationProblems(environment))
      if (!problem.endsWith(' 없음')) problem,
    for (final key in const ['BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT'])
      if (environment[key] != '') '$key는 빈 값이어야 함(이관 시험)',
    if (!_insideTemp(environment['LOCALAPPDATA'] ?? ''))
      'LOCALAPPDATA가 시스템 임시 폴더 밖',
  ];
  if (problems.isEmpty) return;
  final message = 'X3BD 이관 시험 격리 실패: ${problems.join('; ')}';
  backendIsolationViolations.add(message);
  throw StateError(message);
}

void main() {
  test(
    'real backend: migration progress keeps the same process until ready',
    () async {
      final env = IsolatedBackendEnv.create(label: 'x3bd_migration');
      final local = env.environment['LOCALAPPDATA']!;
      expect(_insideTemp(local), isTrue);
      final legacyRoot = _join([local, 'BA Planner']);
      final repository = Directory(_join([legacyRoot, 'repository']))
        ..createSync(recursive: true);
      // 진행 응답이 한 번 이상 보이도록 조금 큰 합성 파일들(모두 1MiB 단위 — 32MiB).
      const fileCount = 32;
      const fileSize = 1024 * 1024;
      for (var index = 0; index < fileCount; index++) {
        File(
          _join([repository.path, 'opaque-synthetic-$index.bin']),
        ).writeAsBytesSync(List<int>.filled(fileSize, index));
      }

      final previousCheck = debugBackendStartCheck;
      debugBackendStartCheck = _requireSyntheticMigration;
      addTearDown(() => debugBackendStartCheck = previousCheck);

      final config = BackendProcessConfig.resolve(
        backendDirectory: _join([Directory.current.parent.path, 'backend']),
        environment: {
          ...env.environment,
          'BA_PLANNER_USER_DIR': '',
          'BA_PLANNER_STORAGE_ROOT': '',
        },
      );
      final started = <BackendProcessHandle>[];
      final client = PlanningProtocolClient(
        () async {
          final process = await startBackendProcess(config);
          started.add(process);
          return process;
        },
        waitForStartupProbe: true,
        defaultTimeout: const Duration(seconds: 20),
      );
      final seen = <UserDataMigrationProgress>[];
      client.migrationProgress.addListener(() {
        final value = client.migrationProgress.value;
        if (value != null) seen.add(value);
      });
      var exited = false;
      try {
        await client.start().timeout(const Duration(minutes: 3));
        unawaited(started.single.exitCode.then((_) => exited = true));
        expect(started, hasLength(1), reason: '같은 프로세스');
        expect(client.connection.value, BackendConnection.connected);
        expect(client.migrationProgress.value, isNull);
        expect(client.startupFailure.value, isNull);
        final profiles = await client.send('repository.profile.list', {});
        expect(profiles['profiles'], isEmpty);
        expect(exited, isFalse);

        // 결과 기록(종료 기록용): 본 진행 응답 수 · 단계.
        // ignore: avoid_print
        print(
          'X3BD process: progress=${seen.length} '
          'phases=${seen.map((value) => value.phase.wire).toSet().join(',')} '
          'lifecycle=${client.diagnostics.value.lifecycle.where((line) => line.contains('migration')).join(' | ')}',
        );
        for (final value in seen) {
          expect(value.toWireDetails()['source_kept'], isTrue);
          expect(value.toWireDetails()['restart_required'], isFalse);
        }
      } finally {
        await client.dispose();
      }

      // 원본은 그대로, v7은 합성 폴더 안에 게시됐다.
      for (var index = 0; index < fileCount; index++) {
        final original = File(
          _join([repository.path, 'opaque-synthetic-$index.bin']),
        );
        expect(original.lengthSync(), fileSize);
      }
      final published = Directory(_join([legacyRoot, 'v7', 'repository']));
      expect(published.existsSync(), isTrue);
      expect(
        published
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith('.bin'))
            .length,
        fileCount,
      );
      expect(
        Directory(legacyRoot)
            .listSync()
            .where((entity) => entity.path.contains('.v7-migration-'))
            .whereType<Directory>(),
        isEmpty,
        reason: '끝난 이관은 staging을 남기지 않는다',
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
