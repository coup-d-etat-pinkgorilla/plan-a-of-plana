/// MN1: 옛 사용자 자료가 있는 PC에서 v7을 처음 시작할 때 한 번 보이는 첫 이관 안내(CM 2026-10-24 17:40).
///
/// 백엔드는 "이번 실행에서 이관됨"을 알리지 않으므로(XB 후속 계약) 앱이 옛 폴더에 자료가 있는지와 "안내 봄" 표시 파일로
/// 정한다. 옛 폴더는 있는지만 보고, 쓰는 파일은 표시 파일 하나다. 규칙은 모두 `backend/core/user_state_migration.py`에서
/// 그대로 옮겼다(줄 번호는 2026-10-25 `882f0f2c1` 기준). 백엔드가 바뀌면 이 파일을 같이 고친다.
library;

import 'dart:io';

/// 사용자 폴더 덮어쓰기(user_state_migration.py 78 `BA_PLANNER_USER_DIR`).
const firstMigrationUserDirVariable = 'BA_PLANNER_USER_DIR';

/// 저장소 폴더 덮어쓰기(user_state_migration.py 188 `BA_PLANNER_STORAGE_ROOT`).
const firstMigrationStorageRootVariable = 'BA_PLANNER_STORAGE_ROOT';

/// 백엔드가 옛 폴더에서 v7 폴더로 복사하는 폴더(user_state_migration.py 11 `FOLDERS`).
const firstMigrationLegacyFolders = [
  'repository',
  'recognition-assets',
  'recognition-synth-cache',
  'assets',
];

/// v7 사용자 폴더 아래 "안내 봄" 표시 파일(MN1).
const firstMigrationSeenMarker = ['notices', 'first-migration-v1.seen'];

/// CM 원문 두 문장(2026-10-24 17:40 회신). ETA · 크기 표시 없음.
const firstMigrationNoticeLines = [
  '이전 자료는 그대로 두고 복사해서 씁니다(원본 삭제 없음)',
  '잠금·권한 문제로 복사하지 못하면 원본은 그대로이며, 앱을 다시 시작하면 다시 시도합니다',
];

/// 백엔드 `legacy_user_root`(user_state_migration.py 70-73): `LOCALAPPDATA`가 비어 있지 않으면
/// `%LOCALAPPDATA%\BA Planner`, 아니면 `Path.home()/.ba-planner`. 집 폴더도 모르면 null.
///
/// `Path.home()`은 Windows에서 `USERPROFILE`, 없으면 `HOMEDRIVE`+`HOMEPATH`, 그 밖에서는 `HOME`이다.
String? firstMigrationLegacyRoot(
  Map<String, String> environment, {
  bool? windows,
}) {
  final local = environment['LOCALAPPDATA'];
  if (local != null && local.isNotEmpty) return _join(local, 'BA Planner');
  final String? home;
  if (windows ?? Platform.isWindows) {
    final profile = environment['USERPROFILE'];
    final drive = environment['HOMEDRIVE'];
    final path = environment['HOMEPATH'];
    home = profile != null && profile.isNotEmpty
        ? profile
        : drive != null && path != null && '$drive$path'.isNotEmpty
        ? '$drive$path'
        : null;
  } else {
    final value = environment['HOME'];
    home = value != null && value.isNotEmpty ? value : null;
  }
  return home == null ? null : _join(home, '.ba-planner');
}

/// 첫 이관 안내를 띄울지와 "안내 봄" 표시. 시험은 [legacyRoot]에 임시 폴더를 넘긴다.
class FirstMigrationNotice {
  const FirstMigrationNotice({required this.legacyRoot});

  /// 지금 환경 변수로 정한다. 덮어쓰기(개발 · 시험)가 있으면 백엔드가 이관하지 않으므로(user_state_migration.py 188-189)
  /// null(띄우지 않음). 옛 폴더를 정하지 못해도 null.
  static FirstMigrationNotice? fromEnvironment(
    Map<String, String> environment, {
    bool? windows,
  }) {
    for (final name in [
      firstMigrationUserDirVariable,
      firstMigrationStorageRootVariable,
    ]) {
      final value = environment[name];
      if (value != null && value.isNotEmpty) return null;
    }
    final legacyRoot = firstMigrationLegacyRoot(environment, windows: windows);
    return legacyRoot == null
        ? null
        : FirstMigrationNotice(legacyRoot: legacyRoot);
  }

  /// 옛 사용자 폴더(백엔드 `legacy_user_root`).
  final String legacyRoot;

  /// v7 사용자 폴더(user_state_migration.py 79 — 덮어쓰기가 없을 때 `legacy_user_root/'v7'`).
  String get userRoot => _join(legacyRoot, 'v7');

  String get _noticesDirectory => _join(userRoot, firstMigrationSeenMarker[0]);

  /// "안내 봄" 표시 파일 경로.
  String get markerPath =>
      _join(_noticesDirectory, firstMigrationSeenMarker[1]);

  /// 옛 폴더에 백엔드가 옮기는 폴더가 하나라도 있고(user_state_migration.py 91-92 `exists`) 표시 파일이 없으면 true.
  /// 읽지 못하면 false(안내 없음).
  bool shouldShow() {
    try {
      final hasLegacyData = firstMigrationLegacyFolders.any(
        (name) =>
            FileSystemEntity.typeSync(_join(legacyRoot, name)) !=
            FileSystemEntityType.notFound,
      );
      return hasLegacyData && !File(markerPath).existsSync();
    } on FileSystemException {
      return false;
    }
  }

  /// 빈 표시 파일을 둔다. 실패하면 false(오류를 던지지 않는다 — 다음 시작에 안내가 다시 뜬다).
  ///
  /// v7 사용자 폴더가 아직 없으면 만들지 않고 false다. 그 폴더를 앱이 먼저 만들면 백엔드가 이관 표시 없는 폴더로 보고
  /// 시작을 막는다(user_state_migration.py 149-150 `v7_destination_unrecognised`).
  bool markSeen() {
    try {
      if (!Directory(userRoot).existsSync()) return false;
      final notices = Directory(_noticesDirectory);
      if (!notices.existsSync()) notices.createSync();
      File(markerPath).writeAsStringSync('', flush: true);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}

/// Python `Path / child`(child는 늘 상대 이름).
String _join(String parent, String child) =>
    parent.endsWith('/') || parent.endsWith(r'\')
    ? '$parent$child'
    : '$parent${Platform.pathSeparator}$child';
