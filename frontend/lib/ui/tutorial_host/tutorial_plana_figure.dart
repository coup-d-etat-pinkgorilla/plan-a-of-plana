// X2Z: 튜토리얼 대사 띠 위 프라나 움직임(FD-183, 사용자 결정 2026-10-31 — 앱 튜토리얼 안, 37클립 자료, 알파-1.2).
//
// - 튜토리얼이 시작되면 [TutorialPlanaFigure.start]가 `plana.assets.status`를 한 번 읽는다(시간 한도
//   [planaAssetsStatusTimeout]). ready가 아니거나 · 요청이 실패하거나 · 시간을 넘기거나 · 자료를 읽지 못하면 그림 없이 대사
//   띠만이다(튜토리얼은 막히지 않는다). 진단은 이유 코드 한 줄(`PLANA_FIGURE`)만 — 경로는 남기지 않는다.
// - ready면 status가 준 번들 세 파일을 isolate에서 읽어 대기 + 고른 표정 bank만 풀고([planaExpressionChoice]), 텍스처 PNG는
//   isolate에서 읽어 크기 · SHA-256을 status 값과 맞춘 뒤 `ui.Image`로 푼다. 읽는 동안은 대사 띠만, 준비되면 그림이 나타난다.
// - 재생: [PlanaPlayback] 하나가 튜토리얼 내내 흐른 양(공통 idle phase)을 든다. 대사 줄이 바뀌면 표정 bank만 바꾸고
//   ([PlanaPlayback.holdClip]) phase는 잇는다 — 장면이 바뀌어도 같다. 움직임 줄이기 설정이면 재생기가 정지 프레임을 그린다.
// - 튜토리얼 끝 · 그만두기 확정 · 다시 시작 · dispose 때 [TutorialPlanaFigure.clear]가 이미지 · playback을 정리하고, 그 뒤에
//   온 늦은 응답은 generation으로 버린다.
// - 그림 자리 · 크기 · 발끝은 [PlanaDialogueOverlay]의 서 있는 그림 규칙 그대로(609×1170 기준 칸, 발끝은 칸 아래 가운데).
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../services/app_service.dart';
import '../../services/plana_assets_service.dart';
import '../../services/sha256.dart';
import '../plana/plana_baked.dart';
import '../plana/plana_baked_v1.dart';
import '../plana/plana_player.dart';
import '../plana/plana_pose.dart';
import '../tutorial/plana_expression_clips.dart';
import '../tutorial/tutorial_script.dart';

/// 번들 세 파일 + 클립 id → 읽은 모델(시험은 바꿔 넣는다).
typedef PlanaFigureModelLoader =
    Future<PlanaModel> Function(PlanaBundlePaths bundle, List<String> clipIds);

/// 텍스처 파일 → 이미지(시험은 바꿔 넣는다).
typedef PlanaFigureTextureLoader =
    Future<ui.Image> Function(PlanaTextureFile texture);

enum TutorialPlanaFigureState { idle, loading, ready, unavailable }

/// 그림을 보이지 못한 이유 코드(status reason 밖의 것). 진단 한 줄에만 쓴다.
abstract final class TutorialPlanaFigureReason {
  static const unsupported = 'service_unsupported';
  static const statusFailed = 'status_failed';
  static const statusTimeout = 'status_timeout';
  static const bundleUnreadable = 'bundle_unreadable';
  static const textureUnreadable = 'texture_unreadable';
}

class TutorialPlanaFigure extends ChangeNotifier {
  TutorialPlanaFigure({
    required this.service,
    this.choice = planaExpressionChoice,
    PlanaFigureModelLoader? modelLoader,
    PlanaFigureTextureLoader? textureLoader,
    this.statusTimeout = planaAssetsStatusTimeout,
  }) : _modelLoader = modelLoader ?? _loadModel,
       _textureLoader = textureLoader ?? _loadTexture;

  final AppService service;
  final PlanaExpressionChoice choice;
  final Duration statusTimeout;
  final PlanaFigureModelLoader _modelLoader;
  final PlanaFigureTextureLoader _textureLoader;

  TutorialPlanaFigureState _state = TutorialPlanaFigureState.idle;
  String? _reason;
  PlanaModel? _model;
  ui.Image? _texture;
  PlanaPlayback? _playback;
  Rect _worldRect = Rect.zero;
  int _generation = 0;
  bool _disposed = false;

  TutorialPlanaFigureState get state => _state;
  bool get ready => _state == TutorialPlanaFigureState.ready;

  /// 그림을 보이지 못한 이유 코드(없으면 null).
  String? get reason => _reason;
  PlanaModel? get model => _model;
  ui.Image? get texture => _texture;
  PlanaPlayback? get playback => _playback;

  /// 고른 클립들 첫 프레임 경계의 합(y-up) — 줄마다 크기가 흔들리지 않게 한 번 정한다.
  Rect get worldRect => _worldRect;

  /// 지금 읽는 중이거나 준비됐으면 아무것도 하지 않는다.
  Future<void> start() async {
    if (_disposed ||
        _state == TutorialPlanaFigureState.loading ||
        _state == TutorialPlanaFigureState.ready) {
      return;
    }
    final generation = ++_generation;
    _state = TutorialPlanaFigureState.loading;
    _reason = null;
    notifyListeners();
    final assets = service.planaAssets;
    if (assets == null) {
      _fail(generation, TutorialPlanaFigureReason.unsupported);
      return;
    }
    final PlanaAssetsStatus status;
    try {
      status = await assets.planaAssetsStatus().timeout(statusTimeout);
    } on TimeoutException {
      _fail(generation, TutorialPlanaFigureReason.statusTimeout);
      return;
    } catch (_) {
      _fail(generation, TutorialPlanaFigureReason.statusFailed);
      return;
    }
    if (generation != _generation) return;
    final bundle = status.bundle;
    final textureFile = status.texture;
    if (!status.ready || bundle == null || textureFile == null) {
      _fail(generation, status.reason);
      return;
    }
    final watch = Stopwatch()..start();
    final PlanaModel model;
    try {
      model = await _modelLoader(bundle, choice.clipIds);
    } catch (_) {
      _fail(generation, TutorialPlanaFigureReason.bundleUnreadable);
      return;
    }
    if (generation != _generation) return;
    final ui.Image image;
    try {
      image = await _textureLoader(textureFile);
    } catch (_) {
      _fail(generation, TutorialPlanaFigureReason.textureUnreadable);
      return;
    }
    if (generation != _generation) {
      image.dispose();
      return;
    }
    if (image.width != textureFile.width ||
        image.height != textureFile.height ||
        !model.clips.containsKey(planaIdleClipId)) {
      image.dispose();
      _fail(generation, TutorialPlanaFigureReason.textureUnreadable);
      return;
    }
    _model = model;
    _texture = image;
    _worldRect = planaModelBounds(model);
    _playback = PlanaPlayback(clip: model.clips[planaIdleClipId]!);
    _state = TutorialPlanaFigureState.ready;
    watch.stop();
    debugPrint(
      'PLANA_FIGURE state=ready clips=${model.clips.length} '
      'load_ms=${watch.elapsedMilliseconds}',
    );
    notifyListeners();
  }

  void _fail(int generation, String reason) {
    if (generation != _generation || _disposed) return;
    _state = TutorialPlanaFigureState.unavailable;
    _reason = reason;
    // 이유 코드만(경로 · 값 없음).
    debugPrint('PLANA_FIGURE state=unavailable reason=$reason');
    notifyListeners();
  }

  /// [expression] 줄의 클립(고르지 않았거나 없으면 대기).
  PlanaClip? clipFor(PlanaExpression expression) =>
      clipForId(choice.clipIdFor(expression));

  /// 클립 id [id]의 클립(없으면 대기).
  PlanaClip? clipForId(String id) {
    final model = _model;
    if (model == null) return null;
    return model.clips[id] ?? model.clips[planaIdleClipId];
  }

  /// 그림을 지우고 대기 중인 응답을 버린다(튜토리얼 끝 · 그만두기 · 다시 시작).
  void clear() {
    _generation++;
    final hadSomething = _state != TutorialPlanaFigureState.idle;
    _release(deferPlayback: true);
    _state = TutorialPlanaFigureState.idle;
    _reason = null;
    if (hadSomething && !_disposed) notifyListeners();
  }

  /// [deferPlayback]: 재생기가 아직 붙어 있을 수 있으므로(같은 알림 안에서 내려간다) playback은 다음 프레임 뒤에 정리한다.
  void _release({bool deferPlayback = false}) {
    _texture?.dispose();
    _texture = null;
    final playback = _playback;
    _playback = null;
    if (playback != null) {
      if (deferPlayback) {
        WidgetsBinding.instance.addPostFrameCallback((_) => playback.dispose());
        WidgetsBinding.instance.scheduleFrame();
      } else {
        playback.dispose();
      }
    }
    _model = null;
    _worldRect = Rect.zero;
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _release();
    super.dispose();
  }

  static Future<PlanaModel> _loadModel(
    PlanaBundlePaths bundle,
    List<String> clipIds,
  ) async {
    final load = await loadPlanaBakedV1(
      manifestPath: bundle.manifest,
      geometryPath: bundle.geometry,
      clipsPath: bundle.clips,
      clipIds: clipIds,
    );
    debugPrint(
      'PLANA_FIGURE read_ms=${(load.readMicros / 1000).toStringAsFixed(1)} '
      'file_bytes=${load.fileBytes} decoded_bytes=${load.decodedBytes}',
    );
    return load.model;
  }

  static Future<ui.Image> _loadTexture(PlanaTextureFile texture) async {
    final path = texture.path;
    final size = texture.bytes;
    final sha = texture.sha256;
    final bytes = await Isolate.run(() {
      final file = File(path);
      if (file.lengthSync() != size) {
        throw const PlanaFormatException('텍스처 크기가 status와 다릅니다');
      }
      final data = file.readAsBytesSync();
      if (sha256Hex(data) != sha) {
        throw const PlanaFormatException('텍스처 checksum이 status와 다릅니다');
      }
      return data;
    });
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }
}

/// 대사 줄 하나의 그림: 줄의 표정 bank([clipId] — [PlanaExpressionChoice.clipIdForLine])를 공통 phase 위에 그린다
/// (+ 그림자). 칸을 채운다 — 크기 · 자리는 부모 규칙.
class TutorialPlanaFigureView extends StatefulWidget {
  const TutorialPlanaFigureView({
    super.key,
    required this.figure,
    required this.clipId,
    required this.scale,
  });

  final TutorialPlanaFigure figure;
  final String clipId;

  /// 대사 띠 배율(그림자 흐림 · 거리).
  final double scale;

  static const playerKey = ValueKey('tutorial-plana-figure-player');

  @override
  State<TutorialPlanaFigureView> createState() =>
      _TutorialPlanaFigureViewState();
}

class _TutorialPlanaFigureViewState extends State<TutorialPlanaFigureView> {
  @override
  void initState() {
    super.initState();
    _hold();
  }

  @override
  void didUpdateWidget(TutorialPlanaFigureView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clipId != widget.clipId ||
        !identical(oldWidget.figure, widget.figure)) {
      _hold();
    }
  }

  /// 줄의 표정 bank로 바꾼다(흐른 양은 그대로 — 이음매 튐 없음).
  void _hold() {
    final clip = widget.figure.clipForId(widget.clipId);
    if (clip != null) widget.figure.playback?.holdClip(clip);
  }

  @override
  Widget build(BuildContext context) {
    final figure = widget.figure;
    final model = figure.model;
    final texture = figure.texture;
    final playback = figure.playback;
    if (model == null || texture == null || playback == null) {
      return const SizedBox.shrink();
    }
    final scale = widget.scale;
    return LayoutBuilder(
      builder: (context, constraints) {
        final world = planaFigureWorldRect(
          figure.worldRect,
          constraints.biggest,
        );
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            // 서 있는 그림 규칙과 같은 그림자(drop-shadow 0 18px 36px rgba(0,0,0,.55)).
            Transform.translate(
              offset: Offset(0, 18 * scale),
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 18 * scale,
                  sigmaY: 18 * scale,
                ),
                child: ColorFiltered(
                  colorFilter: const ColorFilter.mode(
                    Color.fromRGBO(0, 0, 0, 0.55),
                    BlendMode.srcIn,
                  ),
                  child: PlanaPlayer(
                    model: model,
                    texture: texture,
                    playback: playback,
                    worldRect: world,
                    drive: false,
                  ),
                ),
              ),
            ),
            Semantics(
              label: TutorialCopy.speaker,
              image: true,
              child: PlanaPlayer(
                key: TutorialPlanaFigureView.playerKey,
                model: model,
                texture: texture,
                playback: playback,
                worldRect: world,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// [bounds](y-up)를 [box]에 맞춰 넣고 발끝(아래)을 칸 아래에 붙인 world 칸. 재생기는 world 칸 가운데를 칸 가운데에 둔다.
Rect planaFigureWorldRect(Rect bounds, Size box) {
  if (bounds.isEmpty || box.isEmpty) return bounds;
  final fit = box.width / bounds.width < box.height / bounds.height
      ? box.width / bounds.width
      : box.height / bounds.height;
  final width = box.width / fit;
  final height = box.height / fit;
  // y-up: bounds.top이 가장 낮은 곳(발끝).
  return Rect.fromLTWH(bounds.center.dx - width / 2, bounds.top, width, height);
}
