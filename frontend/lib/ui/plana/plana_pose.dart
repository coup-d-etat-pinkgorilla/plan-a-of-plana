// FD-183 프라나 자세(X2Y): 프레임 고르기 · slot 상태 · skinning · 색 · 그리기 묶음.
// - 프레임: 30fps(클립 fps). 반복 클립은 loopStart ..< loopEnd를 돌고 loopEnd(이음매 표본)는 따로 보이지 않는다.
//   한 번 클립은 끝 프레임에서 멈춘다.
// - slot 상태: 첫 프레임 전체 + 이후 delta. 클립이 바뀌거나 뒤로 가면 setup에서 처음부터 다시 적용한다.
// - skinning: 가중은 influence마다 bone world 행렬을 적용해 weight를 곱해 더하고(정규화 안 함), 비가중은 slot bone 행렬.
// - 색 = slot RGBA × mesh RGBA. 보간은 계단(프레임 그대로) 또는 행렬 원소 선형 보간 — 확인 화면에서 고른다.
// - Spine 런타임 · 제약 계산 없음. 구운 값만 쓴다.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'plana_baked.dart';

/// 프레임 사이 보간. 계단은 바닥 프레임 그대로, 선형은 이웃 두 프레임의 행렬을 원소별로 섞는다.
enum PlanaInterpolation { step, linear }

/// 클립 안 위치: 보이는 프레임 [index]와 다음 프레임까지의 비율 [fraction].
class PlanaFramePosition {
  const PlanaFramePosition(this.index, this.fraction, {this.ended = false});

  final int index;
  final double fraction;

  /// 한 번 클립이 끝 프레임에 닿았다.
  final bool ended;
}

/// 재생 위치(프레임 단위, 0부터 흐른 양)를 클립 안 프레임으로 바꾼다.
PlanaFramePosition planaFrameAt(PlanaClip clip, double frames) {
  final raw = frames.isFinite && frames > 0 ? frames : 0.0;
  if (clip.repeat) {
    final wrapped = raw % clip.playableFrames;
    final index = wrapped.floor();
    return PlanaFramePosition(clip.loopStart + index, wrapped - index);
  }
  final last = clip.frameCount - 1;
  if (raw >= last) return PlanaFramePosition(last, 0, ended: true);
  final index = raw.floor();
  return PlanaFramePosition(index, raw - index);
}

/// 보이는 마지막 프레임(반복은 이음매 앞, 한 번은 끝 프레임).
int planaLastShownFrame(PlanaClip clip) =>
    clip.repeat ? clip.loopEnd - 1 : clip.frameCount - 1;

/// slot마다 활성 attachment와 RGBA. 클립 전환 · 뒤로 이동 때 setup에서 처음부터 다시 적용한다.
class PlanaSlotState {
  PlanaSlotState(this.model)
    : attachments = List<String?>.filled(model.slots.length, null),
      colors = Float64List(model.slots.length * 4);

  final PlanaModel model;
  final List<String?> attachments;

  /// slot마다 RGBA 4개.
  final Float64List colors;

  PlanaClip? _clip;
  int _applied = -1;

  /// [clip]의 프레임 0 ..= [frame] slot 변화를 적용한 상태로 맞춘다.
  void seek(PlanaClip clip, int frame) {
    final target = frame.clamp(0, clip.frameCount - 1);
    if (!identical(clip, _clip) || target < _applied) {
      _reset();
      _clip = clip;
    }
    for (var f = _applied + 1; f <= target; f++) {
      for (final change in clip.frames[f].slotChanges) {
        attachments[change.slot] = change.attachment;
        colors.setRange(change.slot * 4, change.slot * 4 + 4, change.color);
      }
    }
    _applied = target;
  }

  void _reset() {
    for (var i = 0; i < model.slots.length; i++) {
      final slot = model.slots[i];
      attachments[i] = slot.setupAttachment;
      colors.setRange(i * 4, i * 4 + 4, slot.color);
    }
    _applied = -1;
  }
}

/// [position]의 bone world 행렬. 계단이거나 비율이 0이면 프레임 자료를 그대로, 선형이면 [scratch]에 섞어 돌려준다.
Float64List planaWorldAt(
  PlanaClip clip,
  PlanaFramePosition position,
  PlanaInterpolation interpolation,
  Float64List scratch,
) {
  final from = clip.frames[position.index].world;
  final t = position.fraction;
  if (interpolation == PlanaInterpolation.step || t <= 0) return from;
  final next = math.min(position.index + 1, clip.frameCount - 1);
  final to = clip.frames[next].world;
  for (var i = 0; i < from.length; i++) {
    scratch[i] = from[i] + (to[i] - from[i]) * t;
  }
  return scratch;
}

/// mesh 정점의 world 좌표(double)를 [out]에 `[x, y]` × 정점으로 쓴다.
void planaSkinMesh(
  PlanaModel model,
  PlanaMesh mesh,
  Float64List world,
  Float64List out,
) {
  final local = mesh.local;
  if (!mesh.weighted) {
    final m = model.slots[mesh.slot].bone * 6;
    final a = world[m], b = world[m + 1], tx = world[m + 2];
    final c = world[m + 3], d = world[m + 4], ty = world[m + 5];
    for (var v = 0; v < mesh.vertexCount; v++) {
      final x = local[v * 2], y = local[v * 2 + 1];
      out[v * 2] = a * x + b * y + tx;
      out[v * 2 + 1] = c * x + d * y + ty;
    }
    return;
  }
  final starts = mesh.influenceStart;
  final bones = mesh.influenceBone;
  for (var v = 0; v < mesh.vertexCount; v++) {
    var wx = 0.0, wy = 0.0;
    for (var i = starts[v]; i < starts[v + 1]; i++) {
      final m = bones[i] * 6;
      final x = local[i * 3], y = local[i * 3 + 1], w = local[i * 3 + 2];
      wx += (world[m] * x + world[m + 1] * y + world[m + 2]) * w;
      wy += (world[m + 3] * x + world[m + 4] * y + world[m + 5]) * w;
    }
    out[v * 2] = wx;
    out[v * 2 + 1] = wy;
  }
}

/// slot RGBA × mesh RGBA를 0..1로 자른 뒤 ARGB 정수로.
int planaVertexColor(Float64List slot, int offset, Float64List mesh) {
  int channel(int k) =>
      ((slot[offset + k] * mesh[k]).clamp(0.0, 1.0) * 255).round();
  return channel(3) << 24 | channel(0) << 16 | channel(1) << 8 | channel(2);
}

/// 같은 blend로 이어서 그리는 묶음. 자료는 [PlanaPoseBuilder] 버퍼를 가리키므로 다음 build 전까지만 쓴다.
class PlanaDrawBatch {
  const PlanaDrawBatch({
    required this.blend,
    required this.positions,
    required this.textureCoordinates,
    required this.colors,
    required this.indices,
  });

  final PlanaBlend blend;

  /// world 좌표(y-up) `[x, y]` × 정점, Float32.
  final Float32List positions;

  /// 텍스처 픽셀 좌표 `[u, v]` × 정점.
  final Float32List textureCoordinates;

  /// 정점 ARGB(slot × mesh 색).
  final Int32List colors;
  final Uint16List indices;
}

/// 한 프레임 그리기 결과: 묶음 목록과 수치.
class PlanaPose {
  const PlanaPose({
    required this.batches,
    required this.meshCount,
    required this.vertexCount,
    required this.bounds,
  });

  final List<PlanaDrawBatch> batches;

  /// 그린 mesh 수(숨김 · 투명 0 제외).
  final int meshCount;
  final int vertexCount;

  /// 그린 정점의 world 경계(y-up). 그린 것이 없으면 [Rect.zero].
  final Rect bounds;
}

/// 클립 위치 → 그리기 묶음. slot `setup_order` 순서로, blend가 바뀔 때마다 묶음을 나눈다.
class PlanaPoseBuilder {
  PlanaPoseBuilder(
    this.model, {
    required double textureWidth,
    required double textureHeight,
  }) : slots = PlanaSlotState(model),
       _worldScratch = Float64List(model.bones.length * 6),
       _skin = Float64List(
         2 * model.meshes.fold<int>(0, (m, e) => math.max(m, e.vertexCount)),
       ),
       _texture = [
         for (final mesh in model.meshes)
           Float32List.fromList([
             for (var i = 0; i < mesh.uv.length; i++)
               mesh.uv[i] * (i.isEven ? textureWidth : textureHeight),
           ]),
       ] {
    final vertices = model.meshes.fold<int>(0, (s, e) => s + e.vertexCount);
    final indices = model.meshes.fold<int>(0, (s, e) => s + e.triangles.length);
    _positions = Float32List(vertices * 2);
    _textureCoordinates = Float32List(vertices * 2);
    _colors = Int32List(vertices);
    _indices = Uint16List(indices);
  }

  final PlanaModel model;
  final PlanaSlotState slots;
  final Float64List _worldScratch;
  final Float64List _skin;
  final List<Float32List> _texture;
  late final Float32List _positions;
  late final Float32List _textureCoordinates;
  late final Int32List _colors;
  late final Uint16List _indices;

  PlanaPose build(
    PlanaClip clip,
    PlanaFramePosition position, {
    PlanaInterpolation interpolation = PlanaInterpolation.step,
  }) {
    slots.seek(clip, position.index);
    final world = planaWorldAt(clip, position, interpolation, _worldScratch);
    final batches = <PlanaDrawBatch>[];
    var vertexCursor = 0, indexCursor = 0;
    var batchVertex = 0, batchIndex = 0;
    PlanaBlend? batchBlend;
    var meshCount = 0;
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;

    void close() {
      if (batchBlend == null || indexCursor == batchIndex) return;
      batches.add(
        PlanaDrawBatch(
          blend: batchBlend,
          positions: Float32List.sublistView(
            _positions,
            batchVertex * 2,
            vertexCursor * 2,
          ),
          textureCoordinates: Float32List.sublistView(
            _textureCoordinates,
            batchVertex * 2,
            vertexCursor * 2,
          ),
          colors: Int32List.sublistView(_colors, batchVertex, vertexCursor),
          indices: Uint16List.sublistView(_indices, batchIndex, indexCursor),
        ),
      );
    }

    for (final slotIndex in model.drawOrder) {
      final meshIndex = model.meshFor(slotIndex, slots.attachments[slotIndex]);
      if (meshIndex == null) continue;
      final mesh = model.meshes[meshIndex];
      final color = planaVertexColor(slots.colors, slotIndex * 4, mesh.color);
      if ((color >> 24) & 0xff == 0) continue;
      final blend = model.slots[slotIndex].blend;
      if (blend != batchBlend ||
          vertexCursor - batchVertex + mesh.vertexCount > 0xffff) {
        close();
        batchBlend = blend;
        batchVertex = vertexCursor;
        batchIndex = indexCursor;
      }
      planaSkinMesh(model, mesh, world, _skin);
      final base = vertexCursor - batchVertex;
      final texture = _texture[meshIndex];
      for (var v = 0; v < mesh.vertexCount; v++) {
        final x = _skin[v * 2], y = _skin[v * 2 + 1];
        _positions[(vertexCursor + v) * 2] = x;
        _positions[(vertexCursor + v) * 2 + 1] = y;
        _colors[vertexCursor + v] = color;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
      _textureCoordinates.setRange(
        vertexCursor * 2,
        (vertexCursor + mesh.vertexCount) * 2,
        texture,
      );
      for (final t in mesh.triangles) {
        _indices[indexCursor++] = base + t;
      }
      vertexCursor += mesh.vertexCount;
      meshCount++;
    }
    close();
    return PlanaPose(
      batches: batches,
      meshCount: meshCount,
      vertexCount: vertexCursor,
      bounds: meshCount == 0
          ? Rect.zero
          : Rect.fromLTRB(minX, minY, maxX, maxY),
    );
  }
}

/// 클립마다 첫 프레임 경계를 합친 world 칸(y-up). 재생기가 칸에 맞출 때 쓴다(클립을 바꿔도 크기가 흔들리지 않게).
Rect planaModelBounds(PlanaModel model) {
  final builder = PlanaPoseBuilder(model, textureWidth: 1, textureHeight: 1);
  Rect? bounds;
  for (final clip in model.clips.values) {
    final pose = builder.build(clip, const PlanaFramePosition(0, 0));
    if (pose.meshCount == 0) continue;
    bounds = bounds == null ? pose.bounds : bounds.expandToInclude(pose.bounds);
  }
  return bounds ?? Rect.zero;
}
