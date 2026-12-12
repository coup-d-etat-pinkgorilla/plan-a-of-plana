/// F4: 설정 탭 '자동 업데이트' 줄이 다루는 런처 플래그 파일(X2, `contracts/release-package-v1.md`).
///
/// 앱은 플래그 파일만 만들고 지운다 — 새 버전 확인 · 내려받기 · 설치는 배포 런처가 다음 시작 때 한다(네트워크 접근 0).
/// 규칙은 모두 `frontend/windows/release_launcher/Program.cs` · `DistributionUpdater.cs`에서 그대로 옮겼다(줄 번호는
/// 2026-10-25 `da3cc19a` 기준). 런처가 바뀌면 이 파일을 같이 고친다.
library;

import 'dart:convert';
import 'dart:io';

import 'startup_user_data.dart';

/// 사용자 폴더 덮어쓰기 환경 변수(Program.cs 117 `BA_PLANNER_USER_DIR`).
const updateUserDirVariable = 'BA_PLANNER_USER_DIR';

/// 있으면 자동 업데이트를 하지 않는다(DistributionUpdater.cs 382 — 내용은 보지 않고 있는지만 본다).
const autoUpdateDisabledFlagName = 'auto_update_disabled.flag';

/// 있으면 다음 런처 시작 때 한 번 확인하고 지운다(DistributionUpdater.cs 381-383 — 자동 업데이트 끔도 한 번 넘는다).
const checkNowFlagName = 'check_now.flag';

/// CM 12-07 10:40: 있으면 다음 런처 시작 때 일본 서버 선행 학생 초상 팩을 한 번 받고 지운다(DistributionUpdater.cs
/// `PortraitPack` — 본체 · 자료 업데이트와 따로, 자동 업데이트를 꺼 두었어도 이 요청은 받는다).
const portraitPackFlagName = 'portrait_pack.flag';

/// 런처가 남기는 초상 팩 결과(`{"schemaVersion":1,"outcome":"installed|present|failed","checkedAt":…}`).
const portraitPackResultName = 'portrait_pack_last_result.json';

/// 런처가 팩을 두는 자리(사용자 폴더 기준 — 백엔드 `core/jp_portrait_supplement.py` `PACK2`와 같다).
/// ㉘ E1: 2판(초상 · 엘레프). 1판 `jp-portrait-eleven.zip`은 백엔드가 2판이 없을 때만 읽고, 앱은 2판이 있어야 '받음'으로 본다.
const portraitPackRelativePath = 'ui-assets/packs/jp-portrait-eleph.zip';

/// 팩 크기(백엔드 · 런처와 같다). 앱은 크기만 보고, 바이트 검사는 런처와 백엔드가 한다.
const portraitPackBytes = 1178008;

/// 팩에 든 학생 수(㉘ E1 2판: 한국 서버에 아직 없는 9명 — 초상 9 + 엘레프 9).
const portraitPackStudentCount = 9;

/// R2 (EV 12-07 18:52 · ㉕-c): 런처가 실패 결과에 남기는 까닭(`reason` — 팩이 안 올라옴 · 연결 · 다른 파일 · 저장 · 앱 채널
/// 파일의 팩 항목 꼴). ㉕-c 전 앱은 `outcome`만 읽는다.
const portraitPackFailureReasons = {
  'none',
  'connection',
  'mismatch',
  'save',
  'channel',
};

/// R7 (EV 12-07 21:24 · ㉕-c): 런처가 시작마다 설정 폴더에 남기는 '이 런처가 할 수 있는 것'(DistributionUpdater.cs
/// `LauncherInfo` — `{"schemaVersion":1,"launcherVersion":…,"features":[…]}`). 앱 업데이트는 런처를 바꾸지 않으므로
/// 앱은 이것이 말하는 기능만 켠다.
const launcherInfoFileName = 'launcher.json';

/// R7: 런처가 앱을 열 때 넘기는 환경 변수(내용은 [launcherInfoFileName]과 같다 — 사용자 폴더가 아직 없는 첫 시작용).
const launcherInfoVariable = 'BA_PLANNER_LAUNCHER';

/// R7: 초상 팩 받기를 아는 런처(㉕-c 이후 · 판 1.1.0)가 알리는 기능 이름.
const launcherFeaturePortraitPack = 'portrait_pack';

/// 런처가 실행하는 앱 파일 이름(Program.cs 115 `app\ba_planner_v7.exe`).
const _appExecutableName = 'ba_planner_v7.exe';

/// 설치 descriptor `appVersion` 문법(DistributionUpdater.cs 101-105 `VersionSyntax`).
final _versionPattern = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$');

/// 런처가 읽는 JSON 크기 한도(DistributionUpdater.cs 70).
const _jsonLimit = 16777216;

/// 런처의 `preferencesRoot`(Program.cs 117-121): `BA_PLANNER_USER_DIR`가 비어 있지 않으면 그 폴더, 아니면
/// `%LOCALAPPDATA%\BA Planner\v7` — 그 아래 `update`. 둘 다 없으면 null.
///
/// 런처는 `Environment.GetFolderPath(LocalApplicationData)`를 쓰고 여기서는 같은 값의 환경 변수 `LOCALAPPDATA`를 읽는다.
String? updatePreferencesRoot(Map<String, String> environment) {
  final override = environment[updateUserDirVariable];
  final String userRoot;
  if (override != null && override.isNotEmpty) {
    userRoot = override;
  } else {
    final local = environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) return null;
    userRoot = _join(_join(local, 'BA Planner'), 'v7');
  }
  return _join(userRoot, 'update');
}

/// 런처로 설치된 실행(설치 루트 = 앱 폴더 `app`의 부모).
class UpdateInstall {
  const UpdateInstall({required this.root, this.appVersion});

  final String root;

  /// 설치 descriptor의 `appVersion`. 읽지 못하면 null('—').
  final String? appVersion;

  /// [executable]이 배포 런처가 실행하는 앱인지 런처 규칙으로 판정한다. 아니면(개발 실행) null.
  /// - Program.cs 113-115: 배포 모드는 루트에 `frontend\tool\sync_windows_release.ps1`이 없고, 앱은 `<루트>\app\ba_planner_v7.exe`.
  /// - DistributionUpdater.cs 378-380: `<루트>\update-channel.json` 또는 `<루트>\app\update-channel.json`이 없으면 런처는
  ///   플래그를 읽지 않고 업데이트도 하지 않는다.
  static UpdateInstall? detect(String executable) {
    final file = File(executable).absolute;
    final appDir = file.parent;
    if (_name(file.path).toLowerCase() != _appExecutableName ||
        _name(appDir.path).toLowerCase() != 'app') {
      return null;
    }
    final root = appDir.parent.path;
    final syncScript = _join(
      _join(_join(root, 'frontend'), 'tool'),
      'sync_windows_release.ps1',
    );
    if (File(syncScript).existsSync()) return null;
    if (!File(_join(root, 'update-channel.json')).existsSync() &&
        !File(_join(appDir.path, 'update-channel.json')).existsSync()) {
      return null;
    }
    return UpdateInstall(root: root, appVersion: _installedVersion(root));
  }

  /// DistributionUpdater.cs 400-412 `Installed`: `app\.ba_planner_install.json`, 없으면 `release-manifest.json`의
  /// `appVersion`. 파일 · JSON · 문법 중 하나라도 맞지 않으면 null.
  static String? _installedVersion(String root) {
    try {
      final state = File(_join(_join(root, 'app'), '.ba_planner_install.json'));
      final source = state.existsSync()
          ? state
          : File(_join(root, 'release-manifest.json'));
      if (!source.existsSync() || source.lengthSync() > _jsonLimit) return null;
      final value = jsonDecode(utf8.decode(source.readAsBytesSync()));
      final version = value is Map<String, dynamic>
          ? value['appVersion']
          : null;
      return version is String && _versionPattern.hasMatch(version)
          ? version
          : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// `BA_PLANNER_USER_DIR`로 사용자 폴더를 직접 정했는가(비어 있으면 정하지 않은 것 — [updatePreferencesRoot]와 같은 규칙).
bool updateUserDirOverridden(Map<String, String> environment) {
  final override = environment[updateUserDirVariable];
  return override != null && override.isNotEmpty;
}

/// ⑯ AW-56 앱 쪽(사용자 11-30): 설정 폴더(사용자 폴더 아래 `update`)를 지금 읽고 쓰지 않는 까닭.
/// 위치가 안전한지는 백엔드 한 곳이 판정한다(런처 · 백엔드와 같은 '실제 위치' 규칙 — 앱은 다시 구현하지 않는다).
enum UpdateFolderHold {
  /// 읽고 쓴다.
  none,

  /// 사용자 폴더를 직접 정했고(`BA_PLANNER_USER_DIR`) 백엔드가 아직 받아들이지 않았다(연결 전 · 연결 실패).
  /// 기본 위치(`%LOCALAPPDATA%\BA Planner\v7`)는 기다리지 않는다 — 백엔드가 뜨지 않아도 '자동 업데이트 켬' ·
  /// '지금 확인'으로 고친 판을 받을 수 있어야 한다.
  awaitingCheck,

  /// 백엔드가 사용자 데이터 위치를 거절했다(`user_data_location_unsafe`). 어느 위치든 막는다.
  locationUnsafe,
}

/// [backendConnected]는 시작 probe를 통과한 연결이다(실제 앱은 probe가 성공해야 connected가 된다 —
/// `planning_protocol_client.dart` `waitForStartupProbe`). [failure]는 시작 차단 사유.
UpdateFolderHold updateFolderHold({
  required bool userDirOverridden,
  required bool backendConnected,
  required UserDataMigrationReason? failure,
}) => failure == UserDataMigrationReason.userDataLocationUnsafe
    ? UpdateFolderHold.locationUnsafe
    : userDirOverridden && (!backendConnected || failure != null)
    ? UpdateFolderHold.awaitingCheck
    : UpdateFolderHold.none;

/// 설정 줄이 보는 자동 업데이트 설정. [install]이 없으면(개발 실행) 파일을 읽지도 쓰지도 않는다.
class UpdatePreferences {
  const UpdatePreferences({
    required this.install,
    required this.directory,
    this.userDirOverridden = false,
    this.launcherInfo,
  });

  /// 지금 실행 파일 · 환경 변수로 정한다. 시험은 [environment] · [executable]에 임시 폴더를 넘긴다.
  factory UpdatePreferences.resolve({
    Map<String, String>? environment,
    String? executable,
  }) {
    final env = environment ?? Platform.environment;
    return UpdatePreferences(
      install: UpdateInstall.detect(executable ?? Platform.resolvedExecutable),
      directory: updatePreferencesRoot(env),
      userDirOverridden: updateUserDirOverridden(env),
      launcherInfo: env[launcherInfoVariable],
    );
  }

  final UpdateInstall? install;

  /// 런처 `preferencesRoot`. 사용자 폴더를 정하지 못하면 null.
  final String? directory;

  /// 사용자 폴더를 `BA_PLANNER_USER_DIR`로 직접 정했는가([UpdateFolderHold.awaitingCheck]).
  final bool userDirOverridden;

  /// R7: 이번 시작에 런처가 넘긴 [launcherInfoVariable] 값(런처 밖에서 열었거나 ㉕-c 전 런처면 null).
  final String? launcherInfo;

  bool get installed => install != null;

  /// 줄을 켤 수 있는가(설치 실행 + 설정 폴더를 앎).
  bool get available => install != null && directory != null;

  String? get appVersion => install?.appVersion;

  /// 켬 = `auto_update_disabled.flag` 없음.
  bool get autoUpdateEnabled => !_flag(autoUpdateDisabledFlagName).existsSync();

  /// `check_now.flag`가 있어 다음 런처 시작 때 확인할 예정인가.
  bool get checkPending => _flag(checkNowFlagName).existsSync();

  /// 초상 팩이 사용자 폴더에 있는가(크기만 본다 — 런처가 받을 때 · 백엔드가 읽을 때 바이트를 검사한다).
  bool get portraitPackPresent {
    final file = File(
      _join(
        _userRoot,
        portraitPackRelativePath.replaceAll('/', Platform.pathSeparator),
      ),
    );
    return file.existsSync() && file.lengthSync() == portraitPackBytes;
  }

  /// `portrait_pack.flag`가 있어 다음 런처 시작 때 받을 예정인가.
  bool get portraitPackPending => _flag(portraitPackFlagName).existsSync();

  /// 런처가 남긴 마지막 결과(`installed` · `present` · `failed`). 없거나 읽지 못하면 null.
  String? get portraitPackLastOutcome {
    try {
      final file = _flag(portraitPackResultName);
      if (!file.existsSync() || file.lengthSync() > 4096) return null;
      final value = jsonDecode(utf8.decode(file.readAsBytesSync()));
      final outcome = value is Map<String, dynamic> ? value['outcome'] : null;
      return outcome is String &&
              const {'installed', 'present', 'failed'}.contains(outcome)
          ? outcome
          : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// R2: 런처가 남긴 마지막 실패 까닭([portraitPackFailureReasons]). 없거나 모르거나 읽지 못하면 null.
  String? get portraitPackLastReason {
    final reason = _readSmallJson(portraitPackResultName)?['reason'];
    return reason is String && portraitPackFailureReasons.contains(reason)
        ? reason
        : null;
  }

  /// R7: 이 설치의 런처가 초상 팩을 받을 줄 아는가.
  bool get portraitPackSupported =>
      launcherSupports(launcherFeaturePortraitPack);

  /// R7: 런처가 [feature]를 안다고 알렸는가 — 이번 시작의 환경 변수([launcherInfo])가 먼저, 그 값을 읽지 못하면 설정
  /// 폴더의 [launcherInfoFileName]. 둘 다 없으면(㉕-c 전 런처 · 런처 밖에서 연 앱) 모른다고 본다.
  bool launcherSupports(String feature) {
    final features =
        _launcherFeatures(launcherInfo) ??
        _launcherFeatures(_readSmallJson(launcherInfoFileName));
    return features?.contains(feature) ?? false;
  }

  /// 설정 폴더의 작은 JSON 객체(4 KiB까지). 없거나 읽지 못하면 null.
  Map<String, dynamic>? _readSmallJson(String name) {
    try {
      final file = _flag(name);
      if (!file.existsSync() || file.lengthSync() > 4096) return null;
      final value = jsonDecode(utf8.decode(file.readAsBytesSync()));
      return value is Map<String, dynamic> ? value : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// 빈 `portrait_pack.flag`를 둔다(런처가 다음 시작 때 한 번 받고 지운다). 실패하면 [FileSystemException]을 던진다.
  void requestPortraitPack() {
    final flag = _flag(portraitPackFlagName);
    _ensureDirectory();
    flag.writeAsStringSync('');
  }

  /// 사용자 폴더(설정 폴더 `update`의 부모 — 런처 `Path.GetDirectoryName(preferencesRoot)`).
  String get _userRoot {
    final directory = this.directory;
    if (!available || directory == null) {
      throw StateError('update preferences are not available');
    }
    final parts = directory.split(RegExp(r'[\\/]'));
    while (parts.isNotEmpty && parts.last.isEmpty) {
      parts.removeLast();
    }
    parts.removeLast();
    return parts.join(Platform.pathSeparator);
  }

  /// 끔 = 설정 폴더(없으면 그 폴더만)를 만들고 빈 `auto_update_disabled.flag`를 둔다. 켬 = 그 파일만 지운다.
  /// 실패하면 [FileSystemException]을 던진다.
  void setAutoUpdate(bool enabled) {
    final flag = _flag(autoUpdateDisabledFlagName);
    if (enabled) {
      if (flag.existsSync()) flag.deleteSync();
      return;
    }
    _ensureDirectory();
    flag.writeAsStringSync('');
  }

  /// 빈 `check_now.flag`를 둔다(런처가 다음 시작 때 소비한다). 실패하면 [FileSystemException]을 던진다.
  void requestCheck() {
    final flag = _flag(checkNowFlagName);
    _ensureDirectory();
    flag.writeAsStringSync('');
  }

  File _flag(String name) {
    final directory = this.directory;
    if (!available || directory == null) {
      throw StateError('update preferences are not available');
    }
    return File(_join(directory, name));
  }

  void _ensureDirectory() {
    Directory(directory!).createSync(recursive: true);
  }
}

/// R7: [launcherInfoFileName] 꼴(`schemaVersion` 1 · `features` 글자 목록)이면 기능 집합, 아니면 null.
/// [value]는 환경 변수 글자 또는 이미 읽은 JSON 객체.
Set<String>? _launcherFeatures(Object? value) {
  var decoded = value;
  if (value is String) {
    try {
      decoded = jsonDecode(value);
    } on FormatException {
      return null;
    }
  }
  if (decoded is! Map<String, dynamic> || decoded['schemaVersion'] != 1) {
    return null;
  }
  final features = decoded['features'];
  if (features is! List || features.any((item) => item is! String)) {
    return null;
  }
  return {for (final item in features) item as String};
}

/// .NET `Path.Combine(parent, child)`(child는 늘 상대 이름).
String _join(String parent, String child) =>
    parent.endsWith('/') || parent.endsWith(r'\')
    ? '$parent$child'
    : '$parent${Platform.pathSeparator}$child';

String _name(String path) {
  final parts = path.split(RegExp(r'[\\/]'))..removeWhere((p) => p.isEmpty);
  return parts.isEmpty ? '' : parts.last;
}
