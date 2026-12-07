// PX2: 시험이 실제 사용자 폴더(`%LOCALAPPDATA%\BA Planner`)를 열거나 사용자 자료 이관을 시작할 길을 막는 장치를 지킨다.
// - `flutter_test_config.dart`가 `startBackendProcess` 시작 검사([requireIsolatedBackend])를 건다.
// - 실제 백엔드를 띄우는 시험 파일은 모두 공용 격리 환경(`fixtures/isolated_backend_env.dart`)을 쓴다(소스 검사).
// 이 파일은 프로세스를 띄우지 않는다(검사가 막지 못하면 없는 실행 파일이라 시작이 실패한다).
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

/// 실제 백엔드를 띄우지만 아직 공용 격리 환경을 쓰지 않는 파일과 이유. 고친 뒤에는 이 목록에서 뺀다(아래 시험이 확인).
const _pendingFiles = {
  // X5U(미커밋, CF 소유 조율): USER_DIR · STORAGE_ROOT · V6_DIR을 직접 임시 폴더로 줘 시작 검사는 통과한다.
  // LOCALAPPDATA · 게임 자동 탐색 끄기(이중 안전)만 빠졌다 — CF가 X5U 커밋 때 post_dir로 공용 환경을 적용한다.
  'test/scan_report_x5u_process_e2e_test.dart',
};

/// 공용 격리 환경을 거쳐 백엔드를 띄우는 fixture(그 fixture를 쓰는 시험도 격리됨).
const _isolationImports = [
  'isolated_backend_env.dart',
  'isolated_backend_x4d.dart',
];

final _launch = RegExp(r'startBackendProcess\(|Process\.start\(');
final _toolClient = RegExp(r'ToolBackendClient\(');
final _realBackendDir = RegExp(r"\.\./backend'|[}/\\]backend'");

bool _launchesRealBackend(String source) =>
    _launch.hasMatch(source) ||
    (_toolClient.hasMatch(source) && _realBackendDir.hasMatch(source));

List<String> _testSources() {
  final files = Directory('test')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .map((file) => file.path.replaceAll(r'\', '/'))
      .toList();
  return files..sort();
}

void main() {
  test('flutter_test_config installs the isolated backend start check', () {
    expect(debugBackendStartCheck, isNotNull);
    expect(debugBackendStartCheck, equals(requireIsolatedBackend));
  });

  test(
    'a backend start without an isolated user folder is refused before launch',
    () async {
      final config = BackendProcessConfig(
        executable: 'ba-planner-px2-not-a-real-executable',
        arguments: const [],
        workingDirectory: Directory.systemTemp.path,
        environment: {'BA_PLANNER_STORAGE_ROOT': Directory.systemTemp.path},
      );
      // fe_gate.ps1은 실행 전체에 BA_PLANNER_USER_DIR을 준다(물려받는 환경이 이미 격리됨) — 그때는 그 변수를 뺀
      // 부모 환경으로 규칙만 확인한다.
      if (Platform.environment.containsKey('BA_PLANNER_USER_DIR')) {
        final parent = Map<String, String>.of(Platform.environment)
          ..remove('BA_PLANNER_USER_DIR');
        expect(
          backendIsolationProblems(config.environment, parent: parent),
          contains('BA_PLANNER_USER_DIR 없음'),
        );
        return;
      }
      try {
        await expectLater(
          startBackendProcess(config),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('BA_PLANNER_USER_DIR 없음'),
            ),
          ),
        );
        expect(backendIsolationViolations, hasLength(1));
      } finally {
        // 이 시험이 일부러 만든 위반만 지운다(tearDown이 실패시키지 않게).
        backendIsolationViolations.clear();
      }
    },
  );

  test('isolation problems name the missing and the real-folder variables', () {
    final sep = Platform.pathSeparator;
    final temp = Directory.systemTemp.path;
    final parent = {
      'LOCALAPPDATA': '${sep == r'\' ? r'C:' : ''}${sep}px2-local',
    };
    final real = '${parent['LOCALAPPDATA']}${sep}BA Planner';

    // X5U 발견 1의 옛 모양(STORAGE_ROOT만): 사용자 폴더 기본값이 실제 LOCALAPPDATA 아래다.
    expect(
      backendIsolationProblems({
        'BA_PLANNER_STORAGE_ROOT': temp,
      }, parent: parent),
      ['BA_PLANNER_USER_DIR 없음'],
    );
    expect(backendIsolationProblems({}, parent: parent), [
      'BA_PLANNER_USER_DIR 없음',
      'BA_PLANNER_STORAGE_ROOT 없음',
    ]);
    final inside = backendIsolationProblems({
      'BA_PLANNER_USER_DIR': temp,
      'BA_PLANNER_STORAGE_ROOT': '$real${sep}v7${sep}repository',
      'BA_PLANNER_EXTRACTED_ASSET_DIR': '$real${sep}v7${sep}recognition-assets',
    }, parent: parent);
    expect(inside, hasLength(3));
    expect(inside[0], startsWith('BA_PLANNER_STORAGE_ROOT가 시스템 임시 폴더 밖'));
    expect(inside.skip(1), everyElement(contains('가 실제 사용자 폴더 안')));
    // 부모 환경의 값도 본다(자식은 부모 환경을 물려받는다).
    expect(
      backendIsolationProblems(
        {'BA_PLANNER_USER_DIR': temp, 'BA_PLANNER_STORAGE_ROOT': temp},
        parent: {...parent, 'BA_PLANNER_ASSET_DIR': real},
      ),
      ['BA_PLANNER_ASSET_DIR가 실제 사용자 폴더 안: $real'],
    );
  });

  test('the shared isolated environment covers every user path variable', () {
    final env = IsolatedBackendEnv.create(label: 'guard_');
    expect(env.root.path, startsWith(Directory.systemTemp.path));
    expect(
      env.environment.keys,
      containsAll(const [
        'BA_PLANNER_USER_DIR',
        'BA_PLANNER_STORAGE_ROOT',
        'BA_PLANNER_V6_DIR',
        'LOCALAPPDATA',
        'BA_PLANNER_DISABLE_GAME_DISCOVERY',
      ]),
    );
    for (final key in const [
      'BA_PLANNER_USER_DIR',
      'BA_PLANNER_STORAGE_ROOT',
      'BA_PLANNER_V6_DIR',
      'LOCALAPPDATA',
    ]) {
      expect(env.environment[key], startsWith(env.root.path), reason: key);
    }
    expect(env.environment['BA_PLANNER_DISABLE_GAME_DISCOVERY'], '1');
    expect(backendIsolationProblems(env.environment), isEmpty);
    // 시험이 준 저장소는 그대로 쓰고, 그 밖 사용자 경로는 새 임시 폴더다.
    final storage = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}px2-storage',
    );
    final withStorage = IsolatedBackendEnv.create(storageRoot: storage);
    expect(withStorage.environment['BA_PLANNER_STORAGE_ROOT'], storage.path);
    expect(
      withStorage.environment['BA_PLANNER_USER_DIR'],
      startsWith(withStorage.root.path),
    );
    expect(
      storage.existsSync(),
      isFalse,
      reason: 'the helper never creates the given storage',
    );
  });

  test(
    'every test file that launches a real backend uses the shared isolated environment',
    () {
      final launching = <String>[];
      final unisolated = <String>[];
      for (final path in _testSources()) {
        if (path == 'test/fixtures/isolated_backend_env.dart') continue;
        final source = File(path).readAsStringSync();
        if (!_launchesRealBackend(source)) continue;
        launching.add(path);
        final isolated = _isolationImports.any(source.contains);
        if (_pendingFiles.contains(path)) {
          expect(
            isolated,
            isFalse,
            reason: '$path now uses the helper — remove it from _pendingFiles',
          );
          continue;
        }
        if (!isolated) unisolated.add(path);
      }
      expect(
        launching,
        isNotEmpty,
        reason: 'the source scan found no launching test',
      );
      expect(unisolated, isEmpty);
    },
  );
}
