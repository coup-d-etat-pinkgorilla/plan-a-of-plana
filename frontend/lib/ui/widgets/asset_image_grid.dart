import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/theme.dart';
import '../kit/game_image.dart';

typedef AssetImageClipPathBuilder = Path Function(Rect rect);

/// 맞춤 디코드 폭의 단계(장치 픽셀, AS1 S9 안 B). 그릴 폭을 이 단계로 올림해 캐시 항목이 크기마다 늘지 않게 한다.
const assetImageGridDecodeStep = 16;

/// [rect](그리는 좌표)를 장치 픽셀에 맞춘다(AS1 S9 안 C). [localToDevice]는 그리는 좌표 → 장치 픽셀 변환이다.
/// 왼쪽 위와 폭 · 높이를 각각 장치 픽셀 정수로 반올림하므로 같은 크기의 칸은 같은 픽셀 크기가 된다.
/// 축이 맞는 배율 + 이동이 아니면(회전 · 기울임 · 원근) 그대로 둔다.
Rect assetImageGridSnapRect(Rect rect, Matrix4 localToDevice) {
  const epsilon = 1e-6;
  final m = localToDevice.storage;
  if (m[1].abs() > epsilon ||
      m[4].abs() > epsilon ||
      m[3].abs() > epsilon ||
      m[7].abs() > epsilon ||
      (m[15] - 1).abs() > epsilon) {
    return rect;
  }
  final scaleX = m[0];
  final scaleY = m[5];
  if (scaleX <= epsilon || scaleY <= epsilon) return rect;
  final translateX = m[12];
  final translateY = m[13];
  final left = (rect.left * scaleX + translateX).roundToDouble();
  final top = (rect.top * scaleY + translateY).roundToDouble();
  final width = math.max(1.0, (rect.width * scaleX).roundToDouble());
  final height = math.max(1.0, (rect.height * scaleY).roundToDouble());
  return Rect.fromLTWH(
    (left - translateX) / scaleX,
    (top - translateY) / scaleY,
    width / scaleX,
    height / scaleY,
  );
}

/// 그림 픽셀 1개가 장치 픽셀 [deviceScale]개로 그려질 때의 품질(AS1 S9 안 C). 확대(>1)는 `high`(bicubic),
/// 같거나 축소는 밉맵을 쓰는 `medium`.
FilterQuality assetImageGridFilterQuality(double deviceScale) =>
    deviceScale > 1 + 1e-3 ? FilterQuality.high : FilterQuality.medium;

/// 장치 픽셀 폭 [deviceWidth]로 그릴 그림의 맞춤 디코드 폭(AS1 S9 안 B). [assetImageGridDecodeStep]으로 올림하고,
/// 원본 폭([originalWidth]) 이상이면 null(원본을 그대로 쓴다 — 확대 디코드 0).
int? assetImageGridDecodeWidth(double deviceWidth, int originalWidth) {
  if (!deviceWidth.isFinite || deviceWidth <= 0) return null;
  final width =
      (deviceWidth / assetImageGridDecodeStep).ceil() *
      assetImageGridDecodeStep;
  return width >= originalWidth ? null : width;
}

/// [original]을 폭 [width]로 디코드하는 그림(높이는 비율대로). 같은 그림 · 같은 폭이면 같은 캐시 key다.
ImageProvider<Object> assetImageGridFittedProvider(
  ImageProvider<Object> original,
  int width,
) => ResizeImage(original, width: width);

/// [element](`AssetImageGrid`)가 지금 읽는 맞춤 디코드 그림들. golden harness가 원본과 함께 미리 읽을 때 쓴다.
@visibleForTesting
List<ImageProvider<Object>> assetImageGridFittedProvidersOf(Element element) {
  final state = element is StatefulElement ? element.state : null;
  return state is _AssetImageGridState
      ? state._fittedProviders.values.toList(growable: false)
      : const [];
}

const assetImageCompositingLayerPadding = 2.0;

Rect assetImageCompositingLayerBounds(Rect contentBounds) =>
    contentBounds.inflate(assetImageCompositingLayerPadding);

ColorFilter? assetImageAlphaThresholdFilter(double threshold) {
  if (threshold <= 0) return null;
  final scale = 1 / (1 - threshold);
  final offset = -255 * threshold * scale;
  return ColorFilter.matrix([
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    scale,
    offset,
  ]);
}

@immutable
class AssetImageGridItem {
  const AssetImageGridItem({
    required this.asset,
    required this.column,
    required this.row,
    this.columnSpan = 1,
    this.rowSpan = 1,
    this.scale = 1,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.clipRadiusFraction = 0,
    this.edgeCropFraction = 0,
    this.alphaThreshold = 0,
    this.clipPathBuilder,
    this.outlineColor,
    this.outlineWidthFraction = 0,
    this.placeholderLabel,
  }) : assert(column >= 0),
       assert(row >= 0),
       assert(columnSpan > 0),
       assert(rowSpan > 0),
       assert(scale > 0 && scale <= 1),
       assert(clipRadiusFraction >= 0 && clipRadiusFraction <= 0.5),
       assert(edgeCropFraction >= 0 && edgeCropFraction < 0.5),
       assert(alphaThreshold >= 0 && alphaThreshold < 1),
       assert(outlineWidthFraction >= 0);

  final String asset;
  final int column;
  final int row;
  final int columnSpan;
  final int rowSpan;
  final double scale;
  final BoxFit fit;
  final Alignment alignment;
  final double clipRadiusFraction;

  /// Removes a border baked into an asset while retaining its original alpha
  /// silhouette. The cropped interior is stretched back into the fitted rect.
  final double edgeCropFraction;

  /// Discards low-alpha canvas noise that would otherwise reveal an asset's
  /// rectangular source bounds after scaling or color treatment.
  final double alphaThreshold;

  /// Uses geometry rather than the source bitmap's alpha canvas as the
  /// visible silhouette. The rect is the fitted image destination.
  final AssetImageClipPathBuilder? clipPathBuilder;

  /// Optional always-visible outline painted after all grid images. This is
  /// intentionally separate from the thicker selected-cell highlight.
  final Color? outlineColor;
  final double outlineWidthFraction;

  /// R-13 2단계 ③: 게임 그림이 출처에 없거나 읽지 못하면 그 칸에 회색 판과 이 이름의 첫 글자를 그린다(이름이 없으면
  /// 회색 판만). 출처 확인 대상 · 그 밖 자산(카드 배경 등)은 그리지 않는다.
  final String? placeholderLabel;
}

/// Paints asset images directly into calculated grid cells.
///
/// There are deliberately no per-image layout widgets. This keeps transparent
/// image pixels transparent and gives future card grids one shared placement
/// path for cell spans, fitting, scaling, and clipping.
class AssetImageGrid extends StatefulWidget {
  const AssetImageGrid({
    super.key,
    required this.items,
    this.columns = 1,
    this.rows = 1,
    this.columnGap = 0,
    this.rowGap = 0,
    this.rowHorizontalOffsets = const [],
    this.contentPadding = EdgeInsets.zero,
    this.selectedCell,
    this.selectionShapeAsset,
    this.selectionColor = const Color(0xffff72b6),
    this.selectionWidthFraction = 0.02,
    this.onCellTap,
  }) : assert(columns > 0),
       assert(rows > 0),
       assert(columnGap >= 0),
       assert(rowGap >= 0);

  final List<AssetImageGridItem> items;
  final int columns;
  final int rows;
  final double columnGap;
  final double rowGap;
  final List<double> rowHorizontalOffsets;
  final EdgeInsets contentPadding;
  final int? selectedCell;
  final String? selectionShapeAsset;
  final Color selectionColor;
  final double selectionWidthFraction;
  final ValueChanged<int>? onCellTap;

  @override
  State<AssetImageGrid> createState() => _AssetImageGridState();
}

class _AssetImageGridState extends State<AssetImageGrid> {
  final Map<String, ImageStream> _streams = {};
  final Map<String, ImageStreamListener> _listeners = {};
  final Map<String, ui.Image> _pendingImages = {};
  final Set<String> _pendingImageRemovals = {};
  Map<String, ui.Image> _images = const {};
  bool _imageFlushScheduled = false;

  /// 출처에 없거나 읽지 못한 게임 그림(R-13 2단계 ③ — 그 칸은 자리 표시). 읽는 중인 그림은 넣지 않는다(깜박임 없음).
  Set<String> _missing = const {};

  /// asset이 바뀌어 다시 고르는 중인가(didUpdateWidget). 이때 캐시에서 바로 온 이미지는 같은
  /// 프레임에 넣는다. 다음 프레임까지 기다리면 그 한 프레임 동안 그림이 비어 깜박인다(FE3-e 폼 교대).
  bool _swapping = false;

  /// 그림 출처(F5a). 바뀌면 모든 칸을 새 출처에서 다시 읽는다.
  GameArtSource? _source;

  /// 맞춤 디코드(AS1 S9 안 B). 원본을 먼저 그리고(미리 읽기 · 폼 교대가 그대로 듣는다), 그릴 물리 크기에 맞춘 그림이
  /// 오면 그것으로 바꾼다. 폭은 painter가 그릴 때 알린다.
  final Map<String, int> _fittedWidths = {};
  final Map<String, ImageProvider<Object>> _fittedProviders = {};
  final Map<String, ImageStream> _fittedStreams = {};
  final Map<String, ImageStreamListener> _fittedListeners = {};
  final Map<String, ui.Image> _pendingFitted = {};
  Map<String, ui.Image> _fittedImages = const {};
  Map<String, int> _desiredFittedWidths = const {};
  bool _fittedUpdateScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = GameArtScope.of(context);
    if (!identical(source, _source)) {
      if (_source != null) _dropImages();
      _source = source;
    }
    _resolveImages();
  }

  void _dropImages() {
    for (final entry in _streams.entries) {
      entry.value.removeListener(_listeners[entry.key]!);
    }
    _streams.clear();
    _listeners.clear();
    _pendingImages.clear();
    _pendingImageRemovals.clear();
    _images = const {};
    _missing = const {};
    for (final asset in _fittedStreams.keys.toList()) {
      _dropFitted(asset);
    }
    _fittedImages = const {};
    _desiredFittedWidths = const {};
  }

  void _dropFitted(String asset) {
    _fittedStreams.remove(asset)?.removeListener(_fittedListeners[asset]!);
    _fittedListeners.remove(asset);
    _fittedProviders.remove(asset);
    _fittedWidths.remove(asset);
    _pendingFitted.remove(asset);
  }

  @override
  void didUpdateWidget(AssetImageGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameAssets(oldWidget.items, widget.items)) {
      _swapping = true;
      try {
        _resolveImages();
      } finally {
        _swapping = false;
      }
    }
  }

  bool _sameAssets(
    List<AssetImageGridItem> oldItems,
    List<AssetImageGridItem> newItems,
  ) {
    final oldAssets = oldItems.map((item) => item.asset).toSet();
    final newAssets = newItems.map((item) => item.asset).toSet();
    return oldAssets.length == newAssets.length &&
        oldAssets.containsAll(newAssets);
  }

  void _resolveImages() {
    final assets = widget.items.map((item) => item.asset).toSet();
    final missing = _missing.where(assets.contains).toSet();
    for (final asset in _streams.keys.toList()) {
      if (assets.contains(asset)) continue;
      _streams.remove(asset)?.removeListener(_listeners.remove(asset)!);
      _pendingImages.remove(asset);
      _pendingImageRemovals.remove(asset);
      _images = Map.of(_images)..remove(asset);
      _dropFitted(asset);
      _fittedImages = Map.of(_fittedImages)..remove(asset);
    }
    for (final asset in assets) {
      if (_streams.containsKey(asset)) continue;
      // 출처에 없는 그림은 그 칸을 비운다(읽기 실패와 같다). 게임 그림이면 자리 표시(R-13 2단계 ③).
      final image = _source!.resolve(asset);
      if (image == null) {
        if (gameArtKindOf(asset) == GameArtKind.gameArt) missing.add(asset);
        continue;
      }
      missing.remove(asset);
      final stream = image.resolve(createLocalImageConfiguration(context));
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          if (!mounted || _streams[asset] != stream) return;
          _pendingImageRemovals.remove(asset);
          if (_swapping) {
            // didUpdateWidget 안(빌드 직전)이라 setState 없이 바로 넣는다.
            _images = Map.unmodifiable({..._images, asset: info.image});
            return;
          }
          _pendingImages[asset] = info.image;
          _scheduleImageFlush();
        },
        onError: (_, _) {
          if (!mounted || _streams[asset] != stream) return;
          _pendingImages.remove(asset);
          _pendingImageRemovals.add(asset);
          _scheduleImageFlush();
        },
      );
      _streams[asset] = stream;
      _listeners[asset] = listener;
      stream.addListener(listener);
    }
    if (!setEquals(missing, _missing)) _missing = Set.unmodifiable(missing);
  }

  void _scheduleImageFlush() {
    if (_imageFlushScheduled) return;
    _imageFlushScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _flushPendingImages();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _flushPendingImages() {
    _imageFlushScheduled = false;
    if (!mounted) {
      _pendingImages.clear();
      _pendingImageRemovals.clear();
      _pendingFitted.clear();
      return;
    }
    if (_pendingImages.isEmpty &&
        _pendingImageRemovals.isEmpty &&
        _pendingFitted.isEmpty) {
      return;
    }

    final additions = Map<String, ui.Image>.of(_pendingImages);
    final removals = Set<String>.of(_pendingImageRemovals);
    final fittedAdditions = Map<String, ui.Image>.of(_pendingFitted);
    _pendingImages.clear();
    _pendingImageRemovals.clear();
    _pendingFitted.clear();
    setState(() {
      final next = Map<String, ui.Image>.of(_images);
      next.removeWhere((asset, _) => removals.contains(asset));
      for (final entry in additions.entries) {
        if (_streams.containsKey(entry.key)) {
          next[entry.key] = entry.value;
        }
      }
      _images = Map.unmodifiable(next);
      final missing = Set<String>.of(_missing)
        ..removeAll(additions.keys)
        ..addAll(
          removals.where(
            (asset) =>
                _streams.containsKey(asset) &&
                gameArtKindOf(asset) == GameArtKind.gameArt,
          ),
        );
      if (!setEquals(missing, _missing)) _missing = Set.unmodifiable(missing);
      if (fittedAdditions.isNotEmpty || removals.isNotEmpty) {
        final fitted = Map<String, ui.Image>.of(_fittedImages);
        fitted.removeWhere((asset, _) => removals.contains(asset));
        for (final entry in fittedAdditions.entries) {
          if (_fittedStreams.containsKey(entry.key)) {
            fitted[entry.key] = entry.value;
          }
        }
        _fittedImages = Map.unmodifiable(fitted);
      }
    });
  }

  /// painter가 그릴 때 알리는 그림별 필요 폭(원본 전체를 장치 픽셀로 그릴 때의 폭). 맞춤 폭 단계가 바뀐 그림만
  /// 프레임 뒤에 다시 읽는다(그리는 중에는 상태를 바꾸지 않는다).
  void _reportDecodeWidths(Map<String, double> deviceWidths) {
    final desired = <String, int>{};
    for (final entry in deviceWidths.entries) {
      final original = _images[entry.key];
      if (original == null) continue;
      final width = assetImageGridDecodeWidth(entry.value, original.width);
      if (width != null) desired[entry.key] = width;
    }
    if (mapEquals(desired, _desiredFittedWidths)) return;
    _desiredFittedWidths = Map.unmodifiable(desired);
    if (_fittedUpdateScheduled) return;
    _fittedUpdateScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _fittedUpdateScheduled = false;
      if (mounted) _resolveFittedImages();
    });
  }

  void _resolveFittedImages() {
    final desired = _desiredFittedWidths;
    for (final asset in _fittedStreams.keys.toList()) {
      if (_fittedWidths[asset] != desired[asset]) _dropFitted(asset);
    }
    final stale = _fittedImages.keys.where(
      (asset) => !desired.containsKey(asset),
    );
    if (stale.isNotEmpty) {
      final keep = desired.keys.toSet();
      setState(() {
        _fittedImages = Map.unmodifiable(
          Map<String, ui.Image>.of(_fittedImages)
            ..removeWhere((asset, _) => !keep.contains(asset)),
        );
      });
    }
    for (final entry in desired.entries) {
      final asset = entry.key;
      if (_fittedStreams.containsKey(asset)) continue;
      final original = _source?.resolve(asset);
      if (original == null) continue;
      final provider = assetImageGridFittedProvider(original, entry.value);
      final stream = provider.resolve(createLocalImageConfiguration(context));
      final listener = ImageStreamListener(
        (info, _) {
          if (!mounted || _fittedStreams[asset] != stream) return;
          _pendingFitted[asset] = info.image;
          _scheduleImageFlush();
        },
        // 맞춤 디코드가 실패하면 원본으로 그린다.
        onError: (_, _) {},
      );
      _fittedWidths[asset] = entry.value;
      _fittedProviders[asset] = provider;
      _fittedStreams[asset] = stream;
      _fittedListeners[asset] = listener;
      stream.addListener(listener);
    }
  }

  /// painter의 그리는 좌표 → 화면 논리 좌표.
  Matrix4? _localToRoot() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.getTransformTo(null);
  }

  @override
  void dispose() {
    for (final entry in _streams.entries) {
      entry.value.removeListener(_listeners[entry.key]!);
    }
    for (final entry in _fittedStreams.entries) {
      entry.value.removeListener(_fittedListeners[entry.key]!);
    }
    _pendingImages.clear();
    _pendingImageRemovals.clear();
    _pendingFitted.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapUp: widget.onCellTap == null
        ? null
        : (details) {
            final box = context.findRenderObject() as RenderBox?;
            if (box == null) return;
            final index = _cellAt(details.localPosition, box.size);
            if (index != null) widget.onCellTap!(index);
          },
    child: CustomPaint(
      key: const ValueKey('asset-image-grid-painter'),
      painter: _AssetImageGridPainter(
        items: widget.items,
        images: _images,
        fittedImages: _fittedImages,
        missing: _missing,
        devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
        localToRoot: _localToRoot,
        onDecodeWidths: _reportDecodeWidths,
        columns: widget.columns,
        rows: widget.rows,
        columnGap: widget.columnGap,
        rowGap: widget.rowGap,
        rowHorizontalOffsets: widget.rowHorizontalOffsets,
        contentPadding: widget.contentPadding,
        selectedCell: widget.selectedCell,
        selectionShapeAsset: widget.selectionShapeAsset,
        selectionColor: widget.selectionColor,
        selectionWidthFraction: widget.selectionWidthFraction,
      ),
    ),
  );

  int? _cellAt(Offset point, Size size) {
    final content = widget.contentPadding.deflateRect(Offset.zero & size);
    if (!content.contains(point)) return null;
    final cellWidth =
        (content.width - widget.columnGap * (widget.columns - 1)) /
        widget.columns;
    final cellHeight =
        (content.height - widget.rowGap * (widget.rows - 1)) / widget.rows;
    final row = ((point.dy - content.top) / (cellHeight + widget.rowGap))
        .floor();
    if (row < 0 || row >= widget.rows) {
      return null;
    }
    final column =
        ((point.dx - content.left - _rowOffset(row)) /
                (cellWidth + widget.columnGap))
            .floor();
    if (column < 0 || column >= widget.columns) return null;
    final localX =
        point.dx -
        content.left -
        _rowOffset(row) -
        column * (cellWidth + widget.columnGap);
    final localY = point.dy - content.top - row * (cellHeight + widget.rowGap);
    if (localX > cellWidth || localY > cellHeight) return null;
    return row * widget.columns + column;
  }

  double _rowOffset(int row) => row < widget.rowHorizontalOffsets.length
      ? widget.rowHorizontalOffsets[row]
      : 0;
}

/// 칸 하나의 그림 자리. [destination]은 장치 픽셀에 맞춘 그리는 자리, [source]는 원본 그림 픽셀 좌표의 자를 범위다.
typedef _Placement = ({Rect destination, Rect source});

class _AssetImageGridPainter extends CustomPainter {
  const _AssetImageGridPainter({
    required this.items,
    required this.images,
    required this.fittedImages,
    required this.missing,
    required this.devicePixelRatio,
    required this.localToRoot,
    required this.onDecodeWidths,
    required this.columns,
    required this.rows,
    required this.columnGap,
    required this.rowGap,
    required this.rowHorizontalOffsets,
    required this.contentPadding,
    required this.selectedCell,
    required this.selectionShapeAsset,
    required this.selectionColor,
    required this.selectionWidthFraction,
  });

  final List<AssetImageGridItem> items;

  /// 원본 그림. 자리 계산(비율)은 늘 원본 크기로 한다.
  final Map<String, ui.Image> images;

  /// 맞춤 디코드 그림(AS1 S9 안 B). 그릴 폭보다 작으면 쓰지 않는다(맞춤 그림을 확대하지 않는다).
  final Map<String, ui.Image> fittedImages;

  /// 자리 표시로 그릴 게임 그림(R-13 2단계 ③).
  final Set<String> missing;
  final double devicePixelRatio;
  final Matrix4? Function() localToRoot;
  final void Function(Map<String, double> deviceWidths) onDecodeWidths;
  final int columns;
  final int rows;
  final double columnGap;
  final double rowGap;
  final List<double> rowHorizontalOffsets;
  final EdgeInsets contentPadding;
  final int? selectedCell;
  final String? selectionShapeAsset;
  final Color selectionColor;
  final double selectionWidthFraction;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final content = contentPadding.deflateRect(Offset.zero & size);
    final cellWidth = (content.width - columnGap * (columns - 1)) / columns;
    final cellHeight = (content.height - rowGap * (rows - 1)) / rows;
    final toRoot = localToRoot();
    final localToDevice = toRoot == null
        ? null
        : (Matrix4.diagonal3Values(devicePixelRatio, devicePixelRatio, 1)
            ..multiply(toRoot));
    final deviceScaleX = localToDevice == null
        ? devicePixelRatio
        : math.sqrt(
            localToDevice.storage[0] * localToDevice.storage[0] +
                localToDevice.storage[1] * localToDevice.storage[1],
          );
    final deviceWidths = <String, double>{};
    final placements = <AssetImageGridItem, _Placement>{};
    for (final item in items) {
      final image = images[item.asset];
      if (item.column + item.columnSpan > columns ||
          item.row + item.rowSpan > rows) {
        continue;
      }
      final cell = _itemCell(item, content, cellWidth, cellHeight);
      final target = Rect.fromCenter(
        center: cell.center,
        width: cell.width * item.scale,
        height: cell.height * item.scale,
      );
      if (image == null) {
        if (missing.contains(item.asset)) {
          _paintPlaceholder(canvas, item, target, _cellClipOf(item));
        }
        continue;
      }
      final placement = _place(image, target, item, localToDevice);
      placements[item] = placement;
      final fitted = placement.destination;
      final drawWidth = fitted.width * deviceScaleX;
      final source = item.edgeCropFraction > 0
          ? _croppedSource(image, item)
          : placement.source;
      // 원본 전체를 이 배율로 그릴 때의 폭(가장자리 자르기는 자른 안쪽이 칸을 채우므로 더 크다).
      final neededWidth = drawWidth * image.width / source.width;
      deviceWidths[item.asset] = math.max(
        deviceWidths[item.asset] ?? 0,
        neededWidth,
      );
      final drawn = _drawnImage(item.asset, image, neededWidth);
      final drawnSource = _scaleSource(source, image, drawn);
      final quality = assetImageGridFilterQuality(
        drawWidth / drawnSource.width,
      );
      canvas.save();
      final clipPathBuilder = item.clipPathBuilder;
      if (clipPathBuilder != null) {
        canvas.clipPath(clipPathBuilder(fitted), doAntiAlias: true);
      } else if (item.clipRadiusFraction > 0) {
        final radius = fitted.shortestSide * item.clipRadiusFraction;
        canvas.clipRRect(
          RRect.fromRectAndRadius(fitted, Radius.circular(radius)),
          doAntiAlias: true,
        );
      }
      if (item.edgeCropFraction > 0) {
        _paintEdgeCroppedImage(canvas, image, drawn, fitted, item, quality);
      } else if (item.alphaThreshold > 0) {
        _paintAlphaThresholdedImage(
          canvas,
          drawn,
          drawnSource,
          fitted,
          item,
          quality,
        );
      } else {
        canvas.drawImageRect(
          drawn,
          drawnSource,
          fitted,
          Paint()..filterQuality = quality,
        );
      }
      canvas.restore();
    }
    onDecodeWidths(deviceWidths);
    for (final item in items) {
      final outlineColor = item.outlineColor;
      final clipPathBuilder = item.clipPathBuilder;
      final placement = placements[item];
      if (outlineColor == null ||
          item.outlineWidthFraction <= 0 ||
          clipPathBuilder == null ||
          placement == null) {
        continue;
      }
      final fitted = placement.destination;
      canvas.drawPath(
        clipPathBuilder(fitted),
        Paint()
          ..isAntiAlias = true
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(
            0.75,
            fitted.shortestSide * item.outlineWidthFraction,
          )
          ..color = outlineColor,
      );
    }
    final selected = selectedCell;
    if (selected != null && selected >= 0 && selected < columns * rows) {
      final column = selected % columns;
      final row = selected ~/ columns;
      final cell = Rect.fromLTWH(
        content.left + _rowOffset(row) + column * (cellWidth + columnGap),
        content.top + row * (cellHeight + rowGap),
        cellWidth,
        cellHeight,
      );
      final stroke = math.max(1.0, cell.shortestSide * selectionWidthFraction);
      final shapeAsset = selectionShapeAsset;
      final shapeItem = shapeAsset == null
          ? null
          : items
                .where(
                  (item) =>
                      item.column == column &&
                      item.row == row &&
                      (item.clipPathBuilder != null ||
                          item.asset == shapeAsset),
                )
                .firstOrNull;
      final shapeImage = shapeItem == null ? null : images[shapeItem.asset];
      if (shapeItem != null && shapeImage != null) {
        final target = Rect.fromCenter(
          center: cell.center,
          width: cell.width * shapeItem.scale,
          height: cell.height * shapeItem.scale,
        );
        final fitted =
            placements[shapeItem]?.destination ??
            _place(shapeImage, target, shapeItem, localToDevice).destination;
        final clipPathBuilder = shapeItem.clipPathBuilder;
        if (clipPathBuilder != null) {
          canvas.drawPath(
            clipPathBuilder(fitted),
            Paint()
              ..isAntiAlias = true
              ..style = PaintingStyle.stroke
              ..strokeWidth = stroke
              ..color = selectionColor,
          );
        } else {
          _paintImageSilhouetteOutline(
            canvas,
            shapeImage,
            fitted,
            stroke,
            selectionColor,
            shapeItem.alphaThreshold,
            deviceScaleX,
          );
        }
      } else if (shapeAsset == null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            cell.deflate(stroke / 2),
            Radius.circular(cell.shortestSide * 0.08),
          ),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..color = selectionColor,
        );
      }
    }
  }

  double _rowOffset(int row) =>
      row < rowHorizontalOffsets.length ? rowHorizontalOffsets[row] : 0;

  Rect _itemCell(
    AssetImageGridItem item,
    Rect content,
    double cellWidth,
    double cellHeight,
  ) => Rect.fromLTWH(
    content.left + _rowOffset(item.row) + item.column * (cellWidth + columnGap),
    content.top + item.row * (cellHeight + rowGap),
    cellWidth * item.columnSpan + columnGap * (item.columnSpan - 1),
    cellHeight * item.rowSpan + rowGap * (item.rowSpan - 1),
  );

  /// [target] 안 `fit` · `alignment` 자리(원본 비율)를 장치 픽셀에 맞춘다.
  _Placement _place(
    ui.Image image,
    Rect target,
    AssetImageGridItem item,
    Matrix4? localToDevice,
  ) {
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(item.fit, imageSize, target.size);
    final destination = item.alignment.inscribe(fitted.destination, target);
    return (
      destination: localToDevice == null
          ? destination
          : assetImageGridSnapRect(destination, localToDevice),
      source: item.alignment.inscribe(fitted.source, Offset.zero & imageSize),
    );
  }

  /// 가장자리 자르기의 안쪽(원본 픽셀 좌표).
  Rect _croppedSource(ui.Image image, AssetImageGridItem item) {
    final full = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    return full.deflate(full.shortestSide * item.edgeCropFraction);
  }

  /// 그릴 그림: 맞춤 그림이 필요 폭 이상이면 그것, 아니면 원본.
  ui.Image _drawnImage(String asset, ui.Image original, double neededWidth) {
    final fitted = fittedImages[asset];
    if (fitted == null || fitted.width + 0.5 < neededWidth) return original;
    return fitted;
  }

  /// 원본 픽셀 좌표 [source]를 [drawn] 그림의 픽셀 좌표로.
  Rect _scaleSource(Rect source, ui.Image original, ui.Image drawn) {
    if (identical(drawn, original)) return source;
    final scaleX = drawn.width / original.width;
    final scaleY = drawn.height / original.height;
    return Rect.fromLTRB(
      source.left * scaleX,
      source.top * scaleY,
      source.right * scaleX,
      source.bottom * scaleY,
    );
  }

  void _paintImageSilhouetteOutline(
    Canvas canvas,
    ui.Image image,
    Rect fitted,
    double stroke,
    Color color,
    double alphaThreshold,
    double deviceScaleX,
  ) {
    final source = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final expanded = fitted.inflate(stroke);
    final quality = assetImageGridFilterQuality(
      fitted.width * deviceScaleX / image.width,
    );
    canvas.saveLayer(assetImageCompositingLayerBounds(expanded), Paint());
    canvas.drawImageRect(
      image,
      source,
      expanded,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = quality
        ..colorFilter = assetImageAlphaThresholdFilter(alphaThreshold),
    );
    canvas.drawRect(
      expanded,
      Paint()
        ..color = color
        ..blendMode = BlendMode.srcIn,
    );
    canvas.drawImageRect(
      image,
      source,
      fitted,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = quality
        ..colorFilter = assetImageAlphaThresholdFilter(alphaThreshold)
        ..blendMode = BlendMode.dstOut,
    );
    canvas.restore();
  }

  void _paintEdgeCroppedImage(
    Canvas canvas,
    ui.Image original,
    ui.Image drawn,
    Rect fitted,
    AssetImageGridItem item,
    FilterQuality quality,
  ) {
    final fullSource = _scaleSource(
      Rect.fromLTWH(
        0,
        0,
        original.width.toDouble(),
        original.height.toDouble(),
      ),
      original,
      drawn,
    );
    final croppedSource = _scaleSource(
      _croppedSource(original, item),
      original,
      drawn,
    );
    if (item.clipPathBuilder != null) {
      canvas.drawImageRect(
        drawn,
        croppedSource,
        fitted,
        Paint()
          ..isAntiAlias = true
          ..filterQuality = quality,
      );
      return;
    }
    canvas.saveLayer(assetImageCompositingLayerBounds(fitted), Paint());
    canvas.drawImageRect(
      drawn,
      croppedSource,
      fitted,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = quality,
    );
    canvas.drawImageRect(
      drawn,
      fullSource,
      fitted,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = quality
        ..colorFilter = assetImageAlphaThresholdFilter(item.alphaThreshold)
        ..blendMode = BlendMode.dstIn,
    );
    canvas.restore();
  }

  void _paintAlphaThresholdedImage(
    Canvas canvas,
    ui.Image drawn,
    Rect source,
    Rect fitted,
    AssetImageGridItem item,
    FilterQuality quality,
  ) {
    canvas.saveLayer(assetImageCompositingLayerBounds(fitted), Paint());
    canvas.drawImageRect(
      drawn,
      source,
      fitted,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = quality,
    );
    canvas.drawImageRect(
      drawn,
      source,
      fitted,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = quality
        ..colorFilter = assetImageAlphaThresholdFilter(item.alphaThreshold)
        ..blendMode = BlendMode.dstIn,
    );
    canvas.restore();
  }

  /// R-13 2단계 ③: 게임 그림이 없는 칸 — 회색 판(칸 모양으로 자름)과 이름 첫 글자([GameImagePlaceholder]와 같은 색).
  /// 같은 칸에서 모양을 정하는 항목(카드 배경)의 자르기 — 자리 표시 판이 카드 밖으로 나가지 않게 한다.
  AssetImageClipPathBuilder? _cellClipOf(AssetImageGridItem item) =>
      item.clipPathBuilder ??
      items
          .where(
            (other) =>
                other.column == item.column &&
                other.row == item.row &&
                other.clipPathBuilder != null,
          )
          .firstOrNull
          ?.clipPathBuilder;

  void _paintPlaceholder(
    Canvas canvas,
    AssetImageGridItem item,
    Rect target,
    AssetImageClipPathBuilder? clipPathBuilder,
  ) {
    if (target.isEmpty) return;
    final plate = Paint()
      ..isAntiAlias = true
      ..color = GameImagePlaceholder.plateColor;
    if (clipPathBuilder != null) {
      canvas.drawPath(clipPathBuilder(target), plate);
    } else {
      final radius = item.clipRadiusFraction > 0
          ? target.shortestSide * item.clipRadiusFraction
          : math.min(4.0, target.shortestSide * 0.08);
      canvas.drawRRect(
        RRect.fromRectAndRadius(target, Radius.circular(radius)),
        plate,
      );
    }
    final initial = GameImagePlaceholder.initialOf(item.placeholderLabel);
    if (initial == null) return;
    final painter = TextPainter(
      text: TextSpan(
        text: initial,
        style: TextStyle(
          fontFamily: AppFonts.body,
          fontFamilyFallback: AppFonts.fallback,
          fontSize: target.shortestSide * 0.45,
          height: 1,
          fontWeight: FontWeight.w700,
          color: AppColors.textMuted,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(
      canvas,
      target.center - Offset(painter.width / 2, painter.height / 2),
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_AssetImageGridPainter oldDelegate) =>
      oldDelegate.items != items ||
      oldDelegate.images != images ||
      oldDelegate.fittedImages != fittedImages ||
      oldDelegate.missing != missing ||
      oldDelegate.devicePixelRatio != devicePixelRatio ||
      oldDelegate.columns != columns ||
      oldDelegate.rows != rows ||
      oldDelegate.columnGap != columnGap ||
      oldDelegate.rowGap != rowGap ||
      oldDelegate.rowHorizontalOffsets != rowHorizontalOffsets ||
      oldDelegate.contentPadding != contentPadding ||
      oldDelegate.selectedCell != selectedCell ||
      oldDelegate.selectionShapeAsset != selectionShapeAsset ||
      oldDelegate.selectionColor != selectionColor ||
      oldDelegate.selectionWidthFraction != selectionWidthFraction;
}
