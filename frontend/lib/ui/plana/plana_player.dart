// FD-183 프라나 재생기(X2Y): 구운 자세를 Canvas.drawVertices + 텍스처 ImageShader로 그린다.
// - 묶음마다 drawVertices 한 번: 정점 색(slot × mesh)과 텍스처를 곱하고(modulate), blend normal = srcOver · additive = plus.
// - world y-up → 화면 y-down은 그리기 때 한 번(scale(s, -s)). 주어진 칸 안에 world 칸(클립 첫 프레임 경계 합)을 맞춘다.
// - [PlanaPlayback]이 위치(프레임 단위)를 들고, Ticker(앱 시계)가 재생 중일 때만 앞으로 민다.
//   움직임 줄이기 설정이면 첫 프레임에 멈춘다.
// - X2Z: 대사 표정 바꿈은 [PlanaPlayback.holdClip] — 클립만 바꾸고 흐른 양(공통 idle phase)은 잇는다. 같은 playback을
//   그리는 둘째 재생기(그림자 등)는 `drive: false`로 Ticker 없이 따라 그린다.
// - 텍스처는 호출한 쪽이 `ui.Image`로 주고 정리한다. 재생기는 shader만 만들고 dispose에서 정리한다.
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'plana_baked.dart';
import 'plana_pose.dart';

/// 재생 상태: 클립 · 위치(프레임 단위) · 재생 여부 · 속도 · 보간.
class PlanaPlayback extends ChangeNotifier {
  PlanaPlayback({
    required this._clip,
    this._playing = true,
    this._speed = 1,
    this._interpolation = PlanaInterpolation.step,
  });

  PlanaClip _clip;
  double _frames = 0;
  bool _playing;
  double _speed;
  PlanaInterpolation _interpolation;

  PlanaClip get clip => _clip;

  /// 클립을 바꾸면 처음부터.
  set clip(PlanaClip value) {
    if (identical(value, _clip)) return;
    _clip = value;
    _frames = 0;
    notifyListeners();
  }

  /// 클립만 바꾸고 흐른 양은 그대로 둔다(X2Z — 대사 표정 bank는 공통 idle phase를 잇는다).
  void holdClip(PlanaClip value) {
    if (identical(value, _clip)) return;
    _clip = value;
    notifyListeners();
  }

  /// 처음부터 흐른 양(프레임 단위).
  double get frames => _frames;
  PlanaFramePosition get position => planaFrameAt(_clip, _frames);

  bool get playing => _playing;
  set playing(bool value) {
    if (value == _playing) return;
    // 끝난 한 번 클립을 다시 틀면 처음부터.
    if (value && position.ended) _frames = 0;
    _playing = value;
    notifyListeners();
  }

  double get speed => _speed;
  set speed(double value) {
    if (value == _speed) return;
    _speed = value;
    notifyListeners();
  }

  PlanaInterpolation get interpolation => _interpolation;
  set interpolation(PlanaInterpolation value) {
    if (value == _interpolation) return;
    _interpolation = value;
    notifyListeners();
  }

  /// 재생 중이면 [elapsed]만큼(속도 반영) 민다. 한 번 클립은 끝에서 멈춘다.
  void advance(Duration elapsed) {
    if (!_playing || elapsed <= Duration.zero) return;
    _frames +=
        elapsed.inMicroseconds /
        Duration.microsecondsPerSecond *
        _clip.fps *
        _speed;
    if (position.ended) _playing = false;
    notifyListeners();
  }

  /// 보이는 프레임으로 옮긴다(멈춤 상태 유지).
  void seekFrame(int frame) {
    _frames = frame.clamp(0, planaLastShownFrame(_clip)).toDouble();
    notifyListeners();
  }

  /// 멈추고 한 프레임씩. 반복 클립은 끝에서 처음으로 돈다.
  void step(int delta) {
    _playing = false;
    final last = planaLastShownFrame(_clip);
    var frame = position.index + delta;
    if (_clip.repeat) {
      final span = last - _clip.loopStart + 1;
      frame = _clip.loopStart + (frame - _clip.loopStart) % span;
    }
    seekFrame(frame);
  }
}

/// 그리기 수치(확인 화면 · 성능 측정용). 그릴 때 갱신하고 알림은 하지 않는다 — 읽는 쪽이 주기적으로 본다.
class PlanaRenderStats {
  int frameIndex = 0;
  int meshCount = 0;
  int vertexCount = 0;
  int batchCount = 0;

  /// 마지막 프레임의 자세 계산 + 그리기 명령 시간(µs).
  int lastPaintMicros = 0;
  int _count = 0;
  int _sum = 0;
  int _max = 0;

  int get sampleCount => _count;
  double get averagePaintMicros => _count == 0 ? 0 : _sum / _count;
  int get maxPaintMicros => _max;

  void reset() {
    _count = 0;
    _sum = 0;
    _max = 0;
  }

  void _record(int micros) {
    lastPaintMicros = micros;
    _count++;
    _sum += micros;
    if (micros > _max) _max = micros;
  }
}

/// 구운 프라나를 주어진 칸에 그린다. 부모가 크기를 정해 줘야 한다(칸을 채운다).
class PlanaPlayer extends StatefulWidget {
  const PlanaPlayer({
    super.key,
    required this.model,
    required this.texture,
    required this.playback,
    this.worldRect,
    this.zoom = 1,
    this.focus,
    this.respectReduceMotion = true,
    this.stats,
    this.drive = true,
  });

  final PlanaModel model;
  final ui.Image texture;
  final PlanaPlayback playback;

  /// 칸에 맞출 world 영역(y-up). null이면 [planaModelBounds].
  final Rect? worldRect;

  /// 1이면 world 칸 전체가 들어온다.
  final double zoom;

  /// 확대 때 가운데 올 world 점(y-up). null이면 world 칸 가운데.
  final Offset? focus;

  /// false면 움직임 줄이기 설정을 무시하고 재생한다(개발 확인 화면 선택).
  final bool respectReduceMotion;
  final PlanaRenderStats? stats;

  /// false면 Ticker를 돌리지 않고 [playback]이 바뀔 때만 다시 그린다(같은 playback의 둘째 그림).
  final bool drive;

  @override
  State<PlanaPlayer> createState() => _PlanaPlayerState();
}

class _PlanaPlayerState extends State<PlanaPlayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  Duration _lastTick = Duration.zero;
  bool _reduceMotion = false;
  late _PlanaRenderer _renderer = _PlanaRenderer(widget.model, widget.texture);

  @override
  void initState() {
    super.initState();
    widget.playback.addListener(_syncTicker);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncTicker();
  }

  @override
  void didUpdateWidget(PlanaPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.playback, widget.playback)) {
      oldWidget.playback.removeListener(_syncTicker);
      widget.playback.addListener(_syncTicker);
    }
    if (!identical(oldWidget.model, widget.model) ||
        !identical(oldWidget.texture, widget.texture)) {
      _renderer.dispose();
      _renderer = _PlanaRenderer(widget.model, widget.texture);
    }
    _syncTicker();
  }

  @override
  void dispose() {
    widget.playback.removeListener(_syncTicker);
    _ticker.dispose();
    _renderer.dispose();
    super.dispose();
  }

  bool get _frozen => widget.respectReduceMotion && _reduceMotion;

  void _syncTicker() {
    final run = widget.drive && widget.playback.playing && !_frozen;
    if (run && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final delta = elapsed - _lastTick;
    _lastTick = elapsed;
    widget.playback.advance(delta);
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PlanaPainter(
        renderer: _renderer,
        playback: widget.playback,
        worldRect: widget.worldRect,
        zoom: widget.zoom,
        focus: widget.focus,
        frozen: _frozen,
        stats: widget.stats,
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// 모델 · 텍스처 한 쌍의 그리기 준비물(자세 버퍼 · shader · paint).
class _PlanaRenderer {
  _PlanaRenderer(this.model, ui.Image texture)
    : builder = PlanaPoseBuilder(
        model,
        textureWidth: texture.width.toDouble(),
        textureHeight: texture.height.toDouble(),
      ),
      _shader = ui.ImageShader(
        texture,
        ui.TileMode.clamp,
        ui.TileMode.clamp,
        Matrix4.identity().storage,
        // atlas filter Linear/Linear(밉맵 없음) = 쌍선형.
        filterQuality: ui.FilterQuality.low,
      ) {
    _normal = Paint()
      ..shader = _shader
      ..filterQuality = ui.FilterQuality.low;
    _additive = Paint()
      ..shader = _shader
      ..filterQuality = ui.FilterQuality.low
      ..blendMode = BlendMode.plus;
  }

  final PlanaModel model;
  final PlanaPoseBuilder builder;

  /// 칸 맞춤 기본 world 영역(재생기에 worldRect가 없을 때만 계산).
  late final Rect bounds = planaModelBounds(model);
  final ui.ImageShader _shader;
  late final Paint _normal;
  late final Paint _additive;

  void dispose() => _shader.dispose();
}

class _PlanaPainter extends CustomPainter {
  _PlanaPainter({
    required this.renderer,
    required this.playback,
    required this.worldRect,
    required this.zoom,
    required this.focus,
    required this.frozen,
    required this.stats,
  }) : super(repaint: playback);

  final _PlanaRenderer renderer;
  final PlanaPlayback playback;
  final Rect? worldRect;
  final double zoom;
  final Offset? focus;
  final bool frozen;
  final PlanaRenderStats? stats;

  @override
  void paint(Canvas canvas, Size size) {
    final world = worldRect ?? renderer.bounds;
    if (world.isEmpty || size.isEmpty) return;
    final watch = Stopwatch()..start();
    final clip = playback.clip;
    final position = frozen
        ? PlanaFramePosition(clip.repeat ? clip.loopStart : 0, 0)
        : playback.position;
    final pose = renderer.builder.build(
      clip,
      position,
      interpolation: playback.interpolation,
    );
    final scale =
        (size.width / world.width < size.height / world.height
            ? size.width / world.width
            : size.height / world.height) *
        zoom;
    final center = focus ?? world.center;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale, -scale)
      ..translate(-center.dx, -center.dy);
    for (final batch in pose.batches) {
      final vertices = ui.Vertices.raw(
        ui.VertexMode.triangles,
        batch.positions,
        textureCoordinates: batch.textureCoordinates,
        colors: batch.colors,
        indices: batch.indices,
      );
      canvas.drawVertices(
        vertices,
        BlendMode.modulate,
        batch.blend == PlanaBlend.additive
            ? renderer._additive
            : renderer._normal,
      );
      vertices.dispose();
    }
    canvas.restore();
    watch.stop();
    final stats = this.stats;
    if (stats != null) {
      stats
        ..frameIndex = position.index
        ..meshCount = pose.meshCount
        ..vertexCount = pose.vertexCount
        ..batchCount = pose.batches.length
        .._record(watch.elapsedMicroseconds);
    }
  }

  @override
  bool shouldRepaint(_PlanaPainter oldDelegate) =>
      !identical(oldDelegate.renderer, renderer) ||
      !identical(oldDelegate.playback, playback) ||
      oldDelegate.worldRect != worldRect ||
      oldDelegate.zoom != zoom ||
      oldDelegate.focus != focus ||
      oldDelegate.frozen != frozen;
}
