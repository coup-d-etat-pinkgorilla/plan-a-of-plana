// FD-183 프라나 개발 확인 화면(X2Y). dart-define `BA_PLANNER_PLANA_DEV_DIR`(구운 JSON · 텍스처 폴더)가 있을 때만
// main.dart가 이 화면을 띄운다 — define이 없으면 길이 없다(배포본에 보이지 않는다). 백엔드는 띄우지 않는다.
// - 폴더 안 모든 구운 JSON의 모든 클립(조합)을 목록으로. 구운 자료가 아닌 JSON(정점 덤프 등)은 이유와 함께 건너뛴다.
// - 재생 · 멈춤 · 한 프레임씩 · 프레임 끌기 · 속도 1× / 0.5× / 0.25× · 보간 계단 / 선형 · 확대 1× / 2× / 부분(4×, 누른 곳)
//   · 배경 밝음 / 어둠 / 체크무늬 · 프레임 번호 · 그린 mesh 수 · 그리기 시간 · 성능 측정(10초, 결과를 로그에도 한 줄).
// - 텍스처는 자료의 atlas.page.file(없으면 폴더의 첫 PNG)을 `ui.Image`로 읽고 dispose에서 정리한다.
// - X2Z: 폴더에 v1 `manifest.json`이 있으면 v1 세 파일을 isolate에서 읽어 81 descriptor 전부를 목록에 둔다. 텍스처는 v1
//   번들에 없으므로 define `BA_PLANNER_PLANA_DEV_TEXTURE`(설치본에서 준비한 cache PNG — 읽기만)를 쓴다. v1이면 '표정 고르기'
//   ([PlanaExpressionPicker])로 바꿀 수 있다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/theme.dart';
import 'plana_baked.dart';
import 'plana_baked_v1.dart';
import 'plana_expression_picker.dart';
import 'plana_player.dart';
import 'plana_pose.dart';

/// 확인 화면만 담은 앱(백엔드 없음).
class PlanaDevApp extends StatelessWidget {
  const PlanaDevApp({super.key, required this.directory, this.texture = ''});

  final String directory;

  /// v1 텍스처 PNG 경로(비면 폴더 안에서 찾는다).
  final String texture;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '프라나 움직임 확인(개발)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: AppFonts.body,
        fontFamilyFallback: AppFonts.fallback,
      ),
      home: PlanaDevScreen(
        directory: directory,
        loader: (directory) => loadPlanaDevLibrary(directory, texture: texture),
      ),
    );
  }
}

/// 폴더 하나에서 읽은 결과.
class PlanaDevLibrary {
  const PlanaDevLibrary({required this.entries, required this.skipped});

  final List<PlanaDevEntry> entries;

  /// 건너뛴 파일 이름 → 이유.
  final Map<String, String> skipped;
}

/// 목록 한 줄: 파일 · 모델 · 클립 · 텍스처.
class PlanaDevEntry {
  const PlanaDevEntry({
    required this.file,
    required this.model,
    required this.clip,
    required this.texture,
    required this.worldRect,
  });

  final String file;
  final PlanaModel model;
  final PlanaClip clip;
  final ui.Image texture;
  final Rect worldRect;
}

/// 폴더의 구운 JSON과 텍스처를 읽는다. JSON 풀기는 isolate에서. v1 `manifest.json`이 있으면 v1(X2Z).
Future<PlanaDevLibrary> loadPlanaDevLibrary(
  String directory, {
  String texture = '',
}) async {
  final dir = Directory(directory);
  final separator = Platform.pathSeparator;
  if (File('${dir.path}${separator}manifest.json').existsSync()) {
    return _loadV1(dir, texture);
  }
  final files =
      dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final entries = <PlanaDevEntry>[];
  final skipped = <String, String>{};
  final textures = <String, ui.Image>{};
  for (final file in files) {
    final name = file.uri.pathSegments.last;
    final PlanaModel model;
    try {
      final path = file.path;
      model = await Isolate.run(
        () => readPlanaBaked(File(path).readAsStringSync()),
      );
    } on PlanaFormatException catch (error) {
      skipped[name] = error.message;
      continue;
    }
    final textureName = model.textureFile ?? _firstPng(dir);
    if (textureName == null) {
      skipped[name] = '텍스처 PNG가 없습니다';
      continue;
    }
    var texture = textures[textureName];
    if (texture == null) {
      final bytes = await File(
        '${dir.path}${Platform.pathSeparator}$textureName',
      ).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      texture = textures[textureName] = frame.image;
    }
    final worldRect = planaModelBounds(model);
    for (final clip in model.clips.values) {
      entries.add(
        PlanaDevEntry(
          file: name,
          model: model,
          clip: clip,
          texture: texture,
          worldRect: worldRect,
        ),
      );
    }
  }
  return PlanaDevLibrary(entries: entries, skipped: skipped);
}

/// v1: 81 descriptor 전부(개발 화면 — 약 250MB). 텍스처는 [texture] 경로(없으면 폴더의 첫 PNG).
Future<PlanaDevLibrary> _loadV1(Directory dir, String texture) async {
  final separator = Platform.pathSeparator;
  String file(String name) => '${dir.path}$separator$name';
  final manifest = file('manifest.json');
  final ids = await Isolate.run(() {
    final bytes = File(manifest).readAsBytesSync();
    // descriptor 이름만 먼저(풀기 전).
    final clips = (jsonDecode(utf8.decode(bytes)) as Map)['clips'];
    if (clips is! Map) throw const PlanaFormatException('manifest.clips');
    return [for (final key in clips.keys) key as String];
  });
  final load = await loadPlanaBakedV1(
    manifestPath: manifest,
    geometryPath: file('geometry.json'),
    clipsPath: file('clips.bin'),
    clipIds: ids,
  );
  debugPrint(
    'PLANA_V1_LOAD clips=${ids.length} read_ms=${(load.readMicros / 1000).toStringAsFixed(1)} '
    'file_bytes=${load.fileBytes} decoded_bytes=${load.decodedBytes}',
  );
  final texturePath = texture.isNotEmpty
      ? texture
      : file(_firstPng(dir) ?? 'texture.png');
  final codec = await ui.instantiateImageCodec(
    await File(texturePath).readAsBytes(),
  );
  final frame = await codec.getNextFrame();
  codec.dispose();
  final image = frame.image;
  final worldRect = planaModelBounds(load.model);
  return PlanaDevLibrary(
    entries: [
      for (final clip in load.model.clips.values)
        PlanaDevEntry(
          file: 'v1',
          model: load.model,
          clip: clip,
          texture: image,
          worldRect: worldRect,
        ),
    ],
    skipped: const {},
  );
}

String? _firstPng(Directory dir) {
  final pngs =
      dir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n.toLowerCase().endsWith('.png'))
          .toList()
        ..sort();
  return pngs.isEmpty ? null : pngs.first;
}

enum PlanaDevBackground {
  light('밝음'),
  dark('어둠'),
  checker('체크무늬');

  const PlanaDevBackground(this.label);
  final String label;
}

enum PlanaDevZoom {
  one('1×', 1),
  two('2×', 2),
  part('부분 4×', 4);

  const PlanaDevZoom(this.label, this.factor);
  final String label;
  final double factor;
}

class PlanaDevScreen extends StatefulWidget {
  const PlanaDevScreen({super.key, required this.directory, this.loader});

  final String directory;

  /// 시험용 읽기(없으면 [loadPlanaDevLibrary]).
  final Future<PlanaDevLibrary> Function(String directory)? loader;

  @override
  State<PlanaDevScreen> createState() => _PlanaDevScreenState();
}

class _PlanaDevScreenState extends State<PlanaDevScreen> {
  static const _speeds = [1.0, 0.5, 0.25];
  static const _benchDuration = Duration(seconds: 10);

  int _generation = 0;
  PlanaDevLibrary? _library;
  Object? _loadError;
  int _selected = 0;
  PlanaPlayback? _playback;
  final _stats = PlanaRenderStats();
  PlanaDevBackground _background = PlanaDevBackground.dark;
  PlanaDevZoom _zoom = PlanaDevZoom.one;
  Offset? _focus;
  bool _respectReduceMotion = true;

  /// X2Z: v1이면 '표정 고르기'.
  bool _picking = false;
  Timer? _refresh;
  Timer? _bench;
  String? _benchResult;
  final _raster = _TimingWindow();
  final _build = _TimingWindow();

  @override
  void initState() {
    super.initState();
    _load();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    // 수치 글자는 4번/초만 다시 그린다(그리기 중 알림을 피한다).
    _refresh = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _generation++;
    _refresh?.cancel();
    _bench?.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _playback?.dispose();
    _disposeTextures(_library);
    super.dispose();
  }

  void _disposeTextures(PlanaDevLibrary? library) {
    if (library == null) return;
    for (final texture in {for (final e in library.entries) e.texture}) {
      texture.dispose();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final library = await (widget.loader ?? loadPlanaDevLibrary)(
        widget.directory,
      );
      if (!mounted || generation != _generation) {
        _disposeTextures(library);
        return;
      }
      final first = library.entries.isEmpty ? null : library.entries.first;
      setState(() {
        _library = library;
        _selected = 0;
        _playback?.dispose();
        _playback = first == null ? null : PlanaPlayback(clip: first.clip);
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _loadError = error);
    }
  }

  void _onTimings(List<ui.FrameTiming> timings) {
    for (final timing in timings) {
      _raster.add(timing.rasterDuration.inMicroseconds);
      _build.add(timing.buildDuration.inMicroseconds);
    }
  }

  void _select(int index) {
    final library = _library;
    final playback = _playback;
    if (library == null || playback == null) return;
    setState(() {
      _selected = index;
      _focus = null;
      playback.clip = library.entries[index].clip;
      playback.playing = true;
    });
  }

  void _startBench() {
    final playback = _playback;
    if (playback == null) return;
    _bench?.cancel();
    _stats.reset();
    _raster.reset();
    _build.reset();
    playback.playing = true;
    setState(() => _benchResult = '측정 중(10초)…');
    _bench = Timer(_benchDuration, _finishBench);
  }

  void _finishBench() {
    if (!mounted) return;
    final view = View.of(context);
    final physical = view.physicalSize;
    String ms(num micros) => (micros / 1000).toStringAsFixed(2);
    final line =
        'PLANA_BENCH window=${physical.width.round()}x${physical.height.round()} '
        'dpr=${view.devicePixelRatio.toStringAsFixed(2)} '
        'clip=${_playback?.clip.name} zoom=${_zoom.factor} '
        'paint_frames=${_stats.sampleCount} '
        'paint_avg_ms=${ms(_stats.averagePaintMicros)} paint_max_ms=${ms(_stats.maxPaintMicros)} '
        'raster_frames=${_raster.count} raster_avg_ms=${ms(_raster.average)} raster_max_ms=${ms(_raster.max)} '
        'build_avg_ms=${ms(_build.average)} build_max_ms=${ms(_build.max)} '
        'meshes=${_stats.meshCount} vertices=${_stats.vertexCount} batches=${_stats.batchCount}';
    debugPrint(line);
    setState(() {
      _benchResult =
          '창 ${physical.width.round()}×${physical.height.round()} · '
          '그리기 평균 ${ms(_stats.averagePaintMicros)} · 최대 ${ms(_stats.maxPaintMicros)}ms · '
          '래스터 평균 ${ms(_raster.average)} · 최대 ${ms(_raster.max)}ms · '
          '빌드 평균 ${ms(_build.average)} · 최대 ${ms(_build.max)}ms(${_stats.sampleCount}프레임)';
    });
  }

  @override
  Widget build(BuildContext context) {
    final library = _library;
    final playback = _playback;
    final Widget body;
    if (_loadError != null) {
      body = _Message('읽지 못했습니다: $_loadError');
    } else if (library == null) {
      body = const _Message('구운 자료를 읽는 중…');
    } else if (library.entries.isEmpty || playback == null) {
      body = _Message(
        '이 폴더에 구운 프라나 자료가 없습니다.\n'
        '${library.skipped.entries.map((e) => '${e.key}: ${e.value}').join('\n')}',
      );
    } else if (_picking) {
      final entry = library.entries.first;
      body = PlanaExpressionPicker(
        model: entry.model,
        texture: entry.texture,
        worldRect: entry.worldRect,
      );
    } else {
      body = _content(library, playback);
    }
    final canPick =
        library != null &&
        library.entries.any((e) => e.clip.name.startsWith('hold:'));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '프라나 움직임 확인(개발) — ${widget.directory}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (canPick)
            TextButton(
              key: const ValueKey('plana-dev-pick'),
              onPressed: () => setState(() => _picking = !_picking),
              child: Text(_picking ? '클립 목록' : '표정 고르기'),
            ),
        ],
      ),
      body: body,
    );
  }

  Widget _content(PlanaDevLibrary library, PlanaPlayback playback) {
    final entry = library.entries[_selected];
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 280,
          child: ListView(
            children: [
              for (var i = 0; i < library.entries.length; i++)
                ListTile(
                  key: ValueKey('plana-dev-clip-$i'),
                  dense: true,
                  selected: i == _selected,
                  title: Text(
                    library.entries[i].clip.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${library.entries[i].clip.repeat ? '반복' : '한 번'} · '
                    '${library.entries[i].clip.frameCount}프레임 · ${library.entries[i].file}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _select(i),
                ),
              for (final skip in library.skipped.entries)
                ListTile(
                  dense: true,
                  enabled: false,
                  title: Text(
                    '건너뜀: ${skip.key}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    skip.value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _viewer(entry, playback)),
              const Divider(height: 1),
              ListenableBuilder(
                listenable: playback,
                builder: (context, _) => _controls(entry, playback),
              ),
              _statsLine(entry, playback, reduceMotion),
            ],
          ),
        ),
      ],
    );
  }

  Widget _viewer(PlanaDevEntry entry, PlanaPlayback playback) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final world = entry.worldRect;
        final focus = _zoom == PlanaDevZoom.one
            ? null
            : _focus ??
                  Offset(world.center.dx, world.top + world.height * 0.82);
        return GestureDetector(
          key: const ValueKey('plana-dev-viewer'),
          onTapUp: (details) {
            // 누른 곳을 확대 가운데로(world y-up으로 되돌림).
            final fit =
                (size.width / world.width < size.height / world.height
                    ? size.width / world.width
                    : size.height / world.height) *
                _zoom.factor;
            final center = focus ?? world.center;
            final local = details.localPosition;
            setState(
              () => _focus = Offset(
                center.dx + (local.dx - size.width / 2) / fit,
                center.dy - (local.dy - size.height / 2) / fit,
              ),
            );
          },
          child: CustomPaint(
            painter: _BackgroundPainter(_background),
            child: PlanaPlayer(
              model: entry.model,
              texture: entry.texture,
              playback: playback,
              worldRect: world,
              zoom: _zoom.factor,
              focus: focus,
              respectReduceMotion: _respectReduceMotion,
              stats: _stats,
            ),
          ),
        );
      },
    );
  }

  Widget _controls(PlanaDevEntry entry, PlanaPlayback playback) {
    final last = planaLastShownFrame(playback.clip);
    final frame = playback.position.index;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            key: const ValueKey('plana-dev-step-back'),
            tooltip: '한 프레임 뒤로',
            onPressed: () => playback.step(-1),
            icon: const Icon(Icons.skip_previous),
          ),
          FilledButton(
            key: const ValueKey('plana-dev-play'),
            onPressed: () => playback.playing = !playback.playing,
            child: Text(playback.playing ? '멈춤' : '재생'),
          ),
          IconButton(
            key: const ValueKey('plana-dev-step-forward'),
            tooltip: '한 프레임 앞으로',
            onPressed: () => playback.step(1),
            icon: const Icon(Icons.skip_next),
          ),
          SizedBox(
            width: 360,
            child: Slider(
              key: const ValueKey('plana-dev-scrub'),
              min: 0,
              max: last.toDouble(),
              divisions: last > 0 ? last : null,
              value: frame.clamp(0, last).toDouble(),
              label: '$frame',
              onChanged: (value) {
                playback.playing = false;
                playback.seekFrame(value.round());
              },
            ),
          ),
          Text(
            '프레임 $frame / $last',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          _choice<double>(
            '속도',
            _speeds,
            playback.speed,
            (s) => '$s×',
            (s) => playback.speed = s,
          ),
          _choice<PlanaInterpolation>(
            '보간',
            PlanaInterpolation.values,
            playback.interpolation,
            (i) => i == PlanaInterpolation.step ? '계단' : '선형',
            (i) => playback.interpolation = i,
          ),
          _choice<PlanaDevZoom>(
            '확대',
            PlanaDevZoom.values,
            _zoom,
            (z) => z.label,
            (z) => setState(() => _zoom = z),
          ),
          _choice<PlanaDevBackground>(
            '배경',
            PlanaDevBackground.values,
            _background,
            (b) => b.label,
            (b) => setState(() => _background = b),
          ),
          FilterChip(
            label: const Text('움직임 줄이기 따르기'),
            selected: _respectReduceMotion,
            onSelected: (v) => setState(() => _respectReduceMotion = v),
          ),
          OutlinedButton(
            key: const ValueKey('plana-dev-bench'),
            onPressed: _startBench,
            child: const Text('성능 측정 10초'),
          ),
        ],
      ),
    );
  }

  Widget _choice<T>(
    String label,
    List<T> values,
    T selected,
    String Function(T) name,
    void Function(T) onSelected,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(width: 6),
        for (final value in values)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: ChoiceChip(
              label: Text(name(value)),
              selected: value == selected,
              onSelected: (_) => onSelected(value),
            ),
          ),
      ],
    );
  }

  Widget _statsLine(
    PlanaDevEntry entry,
    PlanaPlayback playback,
    bool reduceMotion,
  ) {
    String ms(num micros) => (micros / 1000).toStringAsFixed(2);
    final clip = playback.clip;
    final frozen = reduceMotion && _respectReduceMotion;
    final lines = [
      '${clip.name}${clip.overlay == null ? '' : ' (얹은 클립 ${clip.overlay})'} · '
          '${clip.repeat ? '반복 ${clip.loopStart}..${clip.loopEnd - 1}' : '한 번 · 끝에서 멈춤'} · '
          '프레임 ${_stats.frameIndex} · mesh ${_stats.meshCount} · 정점 ${_stats.vertexCount} · '
          '묶음 ${_stats.batchCount}',
      '그리기 ${ms(_stats.lastPaintMicros)}ms(평균 ${ms(_stats.averagePaintMicros)} · '
          '최대 ${ms(_stats.maxPaintMicros)}) · 래스터 평균 ${ms(_raster.average)} · 최대 ${ms(_raster.max)}ms'
          '${frozen ? ' · 움직임 줄이기 설정 — 첫 프레임에 멈춤' : ''}',
      ?_benchResult,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            Text(line, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

/// 최근 FrameTiming 창(최대 600개).
class _TimingWindow {
  final _values = <int>[];

  int get count => _values.length;
  double get average =>
      _values.isEmpty ? 0 : _values.reduce((a, b) => a + b) / _values.length;
  int get max => _values.isEmpty ? 0 : _values.reduce((a, b) => a > b ? a : b);

  void add(int micros) {
    _values.add(micros);
    if (_values.length > 600) _values.removeAt(0);
  }

  void reset() => _values.clear();
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, maxLines: 12, overflow: TextOverflow.ellipsis),
    ),
  );
}

class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.background);

  final PlanaDevBackground background;

  @override
  void paint(Canvas canvas, Size size) {
    switch (background) {
      case PlanaDevBackground.light:
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = const Color(0xfff2f4f7),
        );
      case PlanaDevBackground.dark:
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = const Color(0xff15181d),
        );
      case PlanaDevBackground.checker:
        const cell = 16.0;
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = const Color(0xffcfd4da),
        );
        final dark = Paint()..color = const Color(0xff8e959e);
        for (var y = 0; y * cell < size.height; y++) {
          for (var x = 0; x * cell < size.width; x++) {
            if ((x + y).isOdd) {
              canvas.drawRect(
                Rect.fromLTWH(x * cell, y * cell, cell, cell),
                dark,
              );
            }
          }
        }
    }
  }

  @override
  bool shouldRepaint(_BackgroundPainter oldDelegate) =>
      oldDelegate.background != background;
}
