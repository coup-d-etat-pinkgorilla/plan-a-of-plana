// R-13 2단계(사용자 결정 2026-11-24 ①~④ (a)): 앱 그림 출처.
//
// - [GeneratedGameArtSource]: 사용자 PC에서 만든 화면 그림 세대(F5b `ui-assets/v1/<generation>/` + `manifest.json`, 계약
//   `asset-preparation-v1` `ui_images`). manifest의 성공 행 키만 그 세대 폴더의 파일로 읽고, 읽은 바이트가 행과 맞을 때만
//   그린다(길이 · SHA-256 · PNG 시그니처 — [AssetUiManifestEntry.accepts]). 맞지 않으면 자리 표시다.
// - [DirectoryGameArtSource]: 저장소 밖 개발용 사본(결정 ④). 개발 실행에서 `BA_PLANNER_DEV_ART_DIR`를 줄 때만 쓴다.
// - [GameArtController]: 앱 루트가 쓰는 출처를 정한다 — 세대 → 개발용 사본 → 번들(출처 확인 대상 · 그 밖 자산). 준비 status의
//   `ui_images`가 ready · partial이면 그 세대 manifest를 읽어 걸고, 준비 작업이 끝날 때마다 다시 읽는다. 읽지 못하면 세대 없이
//   (자리 표시로) 계속한다.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../ui/kit/game_image.dart';
import 'asset_preparation_service.dart';
import 'first_migration_notice.dart';
import 'planning_protocol_client.dart' show BackendDisconnectedException;
import 'ui_asset_generation.dart';

/// 개발용 사본 폴더 환경 변수(결정 ④ — 배포 실행에는 없다).
const gameArtDevDirectoryVariable = 'BA_PLANNER_DEV_ART_DIR';

/// 사용자 루트(백엔드 `user_state_migration.user_root`와 같다): `BA_PLANNER_USER_DIR`가 있으면 그것, 아니면 옛 루트의 `v7`.
String? gameArtUserRoot(Map<String, String> environment, {bool? windows}) {
  final override = environment[firstMigrationUserDirVariable];
  if (override != null && override.isNotEmpty) return override;
  final legacy = firstMigrationLegacyRoot(environment, windows: windows);
  return legacy == null ? null : '$legacy${Platform.pathSeparator}v7';
}

/// 사용자 PC에서 만든 화면 그림 세대.
class GeneratedGameArtSource extends GameArtSource {
  GeneratedGameArtSource({required this.userRoot, required this.manifest});

  final String userRoot;
  final AssetUiManifest manifest;

  @override
  ImageProvider? resolve(String key) {
    final entry = manifest.entries[key];
    if (entry == null || !entry.available) return null;
    return VerifiedGameArtFileImage(
      '$userRoot/${uiAssetRelativePath(manifest.generationSha256, key)}',
      entry,
    );
  }
}

/// 세대 파일 한 장: 읽은 바이트가 manifest 행과 맞을 때만 디코딩한다(맞지 않으면 오류 → 자리 표시).
@immutable
class VerifiedGameArtFileImage extends ImageProvider<VerifiedGameArtFileImage> {
  const VerifiedGameArtFileImage(this.path, this.entry);

  final String path;
  final AssetUiManifestEntry entry;

  @override
  Future<VerifiedGameArtFileImage> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<VerifiedGameArtFileImage>(this);

  @override
  ImageStreamCompleter loadImage(
    VerifiedGameArtFileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(decode),
    scale: 1,
    debugLabel: path,
  );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await File(path).readAsBytes();
    if (!entry.accepts(bytes)) {
      throw StateError('generated art does not match its manifest row');
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is VerifiedGameArtFileImage &&
      other.path == path &&
      other.entry.sha256 == entry.sha256;

  @override
  int get hashCode => Object.hash(path, entry.sha256);
}

/// 저장소 밖 개발용 사본(결정 ④): `<root>/<key>` 파일이 있으면 그 그림.
class DirectoryGameArtSource extends GameArtSource {
  const DirectoryGameArtSource(this.root);

  final String root;

  @override
  ImageProvider? resolve(String key) {
    if (gameArtKindOf(key) != GameArtKind.gameArt) return null;
    final file = File('$root/$key');
    return file.existsSync() ? FileImage(file) : null;
  }
}

/// 앱 루트의 그림 출처(세대 → 개발용 사본 → 번들).
class GameArtController extends ChangeNotifier {
  GameArtController({
    this.preparation,
    this.userRoot,
    this.devDirectory,
    Future<List<int>> Function(String path)? readFile,
  }) : _readFile = readFile ?? ((path) => File(path).readAsBytes()) {
    _rebuild();
    final service = preparation;
    if (service != null) {
      _events = service.assetPrepareEvents.listen((event) {
        if (event.isTerminal) unawaited(refresh());
      }, onError: (Object _) {});
    }
  }

  final AssetPreparationService? preparation;
  final String? userRoot;
  final String? devDirectory;
  final Future<List<int>> Function(String path) _readFile;
  StreamSubscription<AssetPrepareEvent>? _events;
  bool _disposed = false;
  int _generation = 0;

  GeneratedGameArtSource? _generated;
  GameArtSource _source = GameArtScope.fallback;

  /// ㉕-d V3: 시간 초과 · 연결 끊김 뒤 다시 묻는 타이머와 횟수(성공 · 다른 실패면 0).
  Timer? _retry;
  int _retries = 0;

  /// ㉕-d V3: 다시 묻는 간격(마지막 값을 되풀이한다).
  static const retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  /// 지금 출처.
  GameArtSource get source => _source;

  /// 지금 건 세대(없으면 null).
  String? get generationSha256 => _generated?.manifest.generationSha256;

  /// status를 다시 읽어 세대를 건다. 세대가 없거나 읽지 못하면 세대 없이 계속한다.
  Future<void> refresh() async {
    final service = preparation;
    final root = userRoot;
    if (service == null || root == null) return;
    _retry?.cancel();
    _retry = null;
    final generation = ++_generation;
    GeneratedGameArtSource? next;
    var transient = false;
    try {
      final status = await service.assetPrepareStatus();
      final images = status.uiImages;
      final sha = images?.generationSha256;
      if (images != null &&
          (images.state == AssetUiImagesState.ready ||
              images.state == AssetUiImagesState.partial) &&
          sha != null) {
        if (_generated?.manifest.generationSha256 == sha) {
          next = _generated;
        } else {
          final bytes = await _readFile(
            '$root/${uiAssetGenerationDirectory(sha)}/manifest.json',
          );
          final manifest = AssetUiManifest.parse(bytes, generationSha256: sha);
          if (manifest.matches(images)) {
            next = GeneratedGameArtSource(userRoot: root, manifest: manifest);
          }
        }
      }
    } on TimeoutException {
      transient = true;
    } on BackendDisconnectedException {
      transient = true;
    } catch (_) {
      next = null;
    }
    if (_disposed || generation != _generation) return;
    if (transient) {
      // ㉕-d V3(UA 12-09 B1): 시작 때 백엔드가 바빠 status가 10초를 넘으면 예전에는 세대 없이(모두 이름 판) 멈췄고, 준비
      // 작업이 끝나야(사용자가 '그림 다시 준비'를 눌러야) 다시 읽었다. 지금 건 세대는 그대로 두고 잠시 뒤 다시 묻는다.
      final delay = retryDelays[math.min(_retries, retryDelays.length - 1)];
      _retries += 1;
      _retry = Timer(delay, () {
        _retry = null;
        if (!_disposed && generation == _generation) unawaited(refresh());
      });
      return;
    }
    _retries = 0;
    if (identical(next, _generated)) return;
    _generated = next;
    _rebuild();
    notifyListeners();
  }

  void _rebuild() {
    final dev = devDirectory;
    _source = ChainedGameArtSource([
      ?_generated,
      if (dev != null && dev.isNotEmpty) DirectoryGameArtSource(dev),
      GameArtScope.fallback,
    ]);
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _retry = null;
    unawaited(_events?.cancel());
    super.dispose();
  }
}
