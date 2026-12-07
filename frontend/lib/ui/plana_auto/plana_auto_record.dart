// PA1: 프라나 그림 자동 준비의 시도 기록(contracts/asset-preparation-v1.md "Automatic-start consumer policy (CF)").
//
// - 시도 identity = 선택 게임 폴더 정규 경로 + catalog SHA256 + bundle revision + expected source pin. 경로를 그대로 두지 않고
//   넷을 이은 값의 SHA-256(소문자 hex)만 저장한다([planaAutoIdentity]).
// - 파일 하나: 사용자 폴더(`BA_PLANNER_USER_DIR`, 없으면 `%LOCALAPPDATA%\BA Planner\v7`) 아래
//   [planaAutoRecordFileName]. 내용은 `{"format_version":1,"attempts":["<sha256>", …]}` — 오래된 것부터, 최근
//   [planaAutoRecordLimit]개만 둔다. 읽지 못하거나 모양이 틀린 파일은 빈 기록으로 보고, 다음 쓰기에서 덮어쓴다.
// - 신고 · 내보내기 · 로그에 넣지 않는다(이 파일 이름도 진단에 쓰지 않는다). 키 · 자격 증명 · 닉네임은 없다.
import 'dart:convert';
import 'dart:io';

import '../../services/sha256.dart';

/// 기록 파일 이름(사용자 폴더 바로 아래).
const planaAutoRecordFileName = 'plana-auto-attempts.json';

/// 기록에 남기는 최근 identity 수.
const planaAutoRecordLimit = 16;

/// 사용자 폴더 덮어쓰기 환경 변수(런처 · 백엔드와 같은 이름).
const planaAutoUserDirVariable = 'BA_PLANNER_USER_DIR';

final _identityPattern = RegExp(r'^[0-9a-f]{64}$');

/// 사용자 폴더: `BA_PLANNER_USER_DIR`가 비어 있지 않으면 그 폴더, 아니면 `%LOCALAPPDATA%\BA Planner\v7`. 둘 다 없으면 null.
String? planaAutoUserRoot(Map<String, String> environment) {
  final override = environment[planaAutoUserDirVariable];
  if (override != null && override.isNotEmpty) return override;
  final local = environment['LOCALAPPDATA'];
  if (local == null || local.isEmpty) return null;
  final sep = Platform.pathSeparator;
  return '$local${sep}BA Planner${sep}v7';
}

/// 경로 정규화(Windows: 구분자 `\`, 끝 구분자 없음, 대소문자 무시). 백엔드가 준 경로는 이미 resolve된 값이다.
String planaAutoCanonicalPath(String path) {
  var value = path.replaceAll('/', r'\');
  while (value.length > 3 && value.endsWith(r'\')) {
    value = value.substring(0, value.length - 1);
  }
  return value.toLowerCase();
}

/// 시도 identity(SHA-256 hex). 경로 원문은 여기서만 쓰고 남기지 않는다.
String planaAutoIdentity({
  required String gameDir,
  required String catalogSha256,
  required String bundleRevision,
  required String sourcePinId,
}) => sha256Hex(
  utf8.encode(
    jsonEncode([
      planaAutoCanonicalPath(gameDir),
      catalogSha256,
      bundleRevision,
      sourcePinId,
    ]),
  ),
);

/// 시도 기록 저장소. [read]는 실패해도 빈 목록이다.
abstract interface class PlanaAutoAttemptStore {
  Future<List<String>> read();

  /// [attempts](오래된 것부터)를 쓴다. 최근 [planaAutoRecordLimit]개만 남긴다.
  Future<void> write(List<String> attempts);
}

/// 사용자 폴더가 없을 때(이번 실행 안에서만 기억한다).
class MemoryPlanaAutoAttemptStore implements PlanaAutoAttemptStore {
  List<String> _attempts = const [];

  @override
  Future<List<String>> read() async => List.of(_attempts);

  @override
  Future<void> write(List<String> attempts) async =>
      _attempts = List.unmodifiable(_bounded(attempts));
}

/// 사용자 폴더 아래 JSON 파일 하나.
class PlanaAutoAttemptFile implements PlanaAutoAttemptStore {
  PlanaAutoAttemptFile(this.path);

  /// [environment](없으면 지금 프로세스 환경)에서 사용자 폴더를 정한다. 모르면 null.
  ///
  /// 프로세스 환경을 쓸 때 `flutter test` 프로세스(`FLUTTER_TEST=true`)면 null이다 — 시험이 실제 사용자 폴더에 기록을 만들지
  /// 않게 한다(시험은 임시 폴더 [environment]나 저장소를 직접 넘긴다).
  static PlanaAutoAttemptFile? resolve([Map<String, String>? environment]) {
    if (environment == null && Platform.environment['FLUTTER_TEST'] == 'true') {
      return null;
    }
    final root = planaAutoUserRoot(environment ?? Platform.environment);
    if (root == null) return null;
    return PlanaAutoAttemptFile(
      '$root${Platform.pathSeparator}$planaAutoRecordFileName',
    );
  }

  final String path;

  @override
  Future<List<String>> read() async {
    try {
      final file = File(path);
      if (!await file.exists()) return const [];
      final bytes = await file.readAsBytes();
      if (bytes.length > 64 * 1024) return const [];
      return parsePlanaAutoRecord(utf8.decode(bytes));
    } on Object {
      // 망가진 파일 · 읽기 실패 = 빈 기록(다음 쓰기에서 덮어쓴다).
      return const [];
    }
  }

  @override
  Future<void> write(List<String> attempts) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final temp = File('$path.tmp');
    await temp.writeAsString(
      jsonEncode({'format_version': 1, 'attempts': _bounded(attempts)}),
      flush: true,
    );
    await temp.rename(path);
  }
}

/// 기록 내용을 읽는다. 모양이 틀리면 빈 목록.
List<String> parsePlanaAutoRecord(String text) {
  final Object? value;
  try {
    value = jsonDecode(text);
  } on FormatException {
    return const [];
  }
  if (value is! Map ||
      value.length != 2 ||
      value['format_version'] != 1 ||
      value['attempts'] is! List) {
    return const [];
  }
  final attempts = value['attempts'] as List;
  if (attempts.any(
    (item) => item is! String || !_identityPattern.hasMatch(item),
  )) {
    return const [];
  }
  return _bounded(attempts.cast<String>());
}

/// 중복을 빼고(나중 것을 둔다) 최근 [planaAutoRecordLimit]개.
List<String> _bounded(List<String> attempts) {
  final seen = <String>{};
  final ordered = <String>[];
  for (final item in attempts.reversed) {
    if (!_identityPattern.hasMatch(item) || !seen.add(item)) continue;
    ordered.add(item);
    if (ordered.length == planaAutoRecordLimit) break;
  }
  return ordered.reversed.toList(growable: false);
}
