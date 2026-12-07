// PX2: 실제 Python 백엔드를 띄우는 시험의 공용 격리 환경. 시험마다 새 임시 폴더를 만들어 백엔드가 사용자 경로를 고르는
// 변수를 모두 그 아래로 주고, 시험이 끝나면(addTearDown) 그 폴더를 지운다. 변수 근거(backend/core):
// - BA_PLANNER_USER_DIR: 사용자 폴더(`runtime_paths` 자산 `assets/current` · 추출 인식 자산 · 합성 캐시 · 저장소 기본값,
//   `user_state_migration.user_root`). 이 값이나 BA_PLANNER_STORAGE_ROOT가 있으면 `ensure_default_user_root`는 이관하지 않는다.
// - BA_PLANNER_STORAGE_ROOT: 저장소(`resolve_repository_root`). 시험이 준 폴더, 없으면 `<user>/repository`.
// - BA_PLANNER_V6_DIR: 옛 v6 폴더(`resolve_v6_root`). 없으면 실제 `../v6`를 찾으므로 없는 임시 경로를 준다.
// - LOCALAPPDATA: 이중 안전 — 위 값이 빠져도 기본 경로(`%LOCALAPPDATA%\BA Planner`, `legacy_user_root`)가 실제 폴더가 아니다.
// - BA_PLANNER_DISABLE_GAME_DISCOVERY=1: 게임 설치 폴더 자동 탐색(`recognition_asset_extract.find_game_dir`)을 끈다.
// `test/flutter_test_config.dart`가 [requireIsolatedBackend]를 `startBackendProcess` 시작 검사로 건다.
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:flutter_test/flutter_test.dart';

/// 시험 하나의 격리 임시 폴더와 그 아래를 가리키는 백엔드 환경 변수.
class IsolatedBackendEnv {
  IsolatedBackendEnv._(this.root, this.user, this.storage, this.environment);

  final Directory root;
  final Directory user;
  final Directory storage;
  final Map<String, String> environment;

  /// 새 임시 폴더(`ba_planner_px2_<label>`)를 만든다. [storageRoot]를 주면 그 폴더를 저장소로 쓴다(시험이 만들고 지운다).
  /// [extra]는 격리 값 위에 덧붙인다(예: `BA_PLANNER_ASSET_DIR`). 시험 안에서 부르면 끝날 때 임시 폴더를 지운다.
  static IsolatedBackendEnv create({
    String label = '',
    Directory? storageRoot,
    Map<String, String> extra = const {},
  }) {
    final root = Directory.systemTemp.createTempSync('ba_planner_px2_$label');
    final sep = Platform.pathSeparator;
    final user = Directory('${root.path}${sep}user')..createSync();
    final local = Directory('${root.path}${sep}localappdata')..createSync();
    final storage = storageRoot ?? Directory('${user.path}${sep}repository');
    final env = IsolatedBackendEnv._(root, user, storage, {
      'BA_PLANNER_USER_DIR': user.path,
      'BA_PLANNER_STORAGE_ROOT': storage.path,
      'BA_PLANNER_V6_DIR': '${root.path}${sep}no-v6',
      'LOCALAPPDATA': local.path,
      'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1',
      ...extra,
    });
    addTearDown(env.dispose);
    return env;
  }

  /// 임시 폴더를 지운다(여러 번 불러도 됨). 백엔드가 막 끝나 잠금이 남으면 잠시 기다려 다시 한다.
  Future<void> dispose() async {
    for (var attempt = 0; attempt < 10; attempt++) {
      if (!root.existsSync()) return;
      try {
        await root.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }
}

/// [IsolatedBackendEnv.create]의 환경 변수만(한 줄 적용용).
Map<String, String> isolatedBackendEnvironment({
  String label = '',
  Directory? storageRoot,
  Map<String, String> extra = const {},
}) => IsolatedBackendEnv.create(
  label: label,
  storageRoot: storageRoot,
  extra: extra,
).environment;

/// 지금 시험에서 막힌 실제 백엔드 시작 이유(`flutter_test_config.dart`의 tearDown이 비운다).
final backendIsolationViolations = <String>[];

/// 자식 백엔드가 받을 [environment](부모 [parent] 위에 덧붙음 — `includeParentEnvironment: true`)가 격리됐는가.
/// 모자란 이유 목록(비면 격리됨): 사용자 폴더 · 저장소가 시스템 임시 폴더 아래에 있어야 하고, 어떤 `BA_PLANNER_*` ·
/// `LOCALAPPDATA` 값도 실제 사용자 폴더(`<부모 LOCALAPPDATA>\BA Planner`) 안을 가리키면 안 된다.
List<String> backendIsolationProblems(
  Map<String, String> environment, {
  Map<String, String>? parent,
}) {
  final base = parent ?? Platform.environment;
  final effective = {...base, ...environment};
  final temp = _normalize(Directory.systemTemp.path);
  final local = base['LOCALAPPDATA'] ?? '';
  final realRoot = _normalize(
    local.isNotEmpty
        ? '$local${Platform.pathSeparator}BA Planner'
        : '${base['USERPROFILE'] ?? base['HOME'] ?? ''}'
              '${Platform.pathSeparator}.ba-planner',
  );
  final problems = <String>[];
  for (final key in const ['BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT']) {
    final value = effective[key] ?? '';
    if (value.isEmpty) {
      problems.add('$key 없음');
    } else if (!_inside(_normalize(value), temp)) {
      problems.add('$key가 시스템 임시 폴더 밖: $value');
    }
  }
  for (final entry in effective.entries) {
    if (!entry.key.startsWith('BA_PLANNER_') && entry.key != 'LOCALAPPDATA') {
      continue;
    }
    if (entry.value.isEmpty) continue;
    if (_inside(_normalize(entry.value), realRoot)) {
      problems.add('${entry.key}가 실제 사용자 폴더 안: ${entry.value}');
    }
  }
  return problems;
}

/// 실제 Python 백엔드를 띄우는 process 시험의 일반 요청 제한. 새 백엔드의 첫 무거운 요청은 PC 부하에 따라 10초를 넘는다
/// (F1R2 발견 1 — 부하 중 gate에서 첫 `repository.profile.create` 등이 시간 초과). 시험에서만 늘리고 앱의 일반 요청 제한(10초)은
/// 그대로다. 근본 해결은 백엔드 예열(XB).
const realBackendRequestTimeout = Duration(seconds: 30);

/// `debugBackendStartCheck`용: 격리가 모자라면 기록하고 [StateError]로 시작을 막는다.
void requireIsolatedBackend(BackendProcessConfig config) {
  final problems = backendIsolationProblems(config.environment);
  if (problems.isEmpty) return;
  final message =
      '격리 없는 실제 백엔드 시작(PX2 — test/fixtures/isolated_backend_env.dart를 쓴다): '
      '${problems.join('; ')}';
  backendIsolationViolations.add(message);
  throw StateError(message);
}

String _normalize(String path) {
  var value = File(path).absolute.path.replaceAll('/', Platform.pathSeparator);
  while (value.length > 3 && value.endsWith(Platform.pathSeparator)) {
    value = value.substring(0, value.length - 1);
  }
  return Platform.isWindows ? value.toLowerCase() : value;
}

bool _inside(String path, String root) =>
    path == root || path.startsWith('$root${Platform.pathSeparator}');
