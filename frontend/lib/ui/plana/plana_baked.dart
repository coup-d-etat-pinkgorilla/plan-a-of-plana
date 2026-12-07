// FD-183 프라나 구운 자료: 재생기가 보는 모델과 형식 v0 읽기(X2Y).
// - 재생기(plana_pose · plana_player)는 이 파일의 모델만 본다. 형식 v1(세 파일, X2Z)은 `plana_baked_v1.dart`가 읽고,
//   rig 부분(bones · slots · meshes · atlas page)은 v0와 같은 검사를 [readPlanaGeometryJson]으로 함께 쓴다.
// - v0(`debug/xb_fd183_plana_bake_p1_20261031/FORMAT-v0.md`): format `ba-plana-baked` · format_version 0,
//   source pin(skel · atlas 텍스트 · 텍스처 원 데이터 SHA + 텍스처 크기 · 포맷) 필수. 비유한 값 · 잘못된 index · 모양 오류는 거부한다.
// - 행렬은 2×3 `[a, b, tx, c, d, ty]`(x' = a·x + b·y + tx, y' = c·x + d·y + ty), world는 y-up.
// - UV는 page 기준 0..1(atlas 회전 · trim 이미 적용 — 다시 돌리지 않는다).
import 'dart:convert';
import 'dart:typed_data';

/// 구운 자료를 읽지 못한 이유(형식 · 버전 · pin · 값).
class PlanaFormatException implements Exception {
  const PlanaFormatException(this.message);

  final String message;

  @override
  String toString() => 'PlanaFormatException: $message';
}

/// slot 그리기 방식. 이 rig에는 normal과 additive(가산)만 있다.
enum PlanaBlend { normal, additive }

/// 원본 짝 맞춤 기준(skel · atlas 텍스트 · 텍스처 decode 전 원 데이터 SHA와 텍스처 크기 · 포맷).
class PlanaSourcePin {
  const PlanaSourcePin({
    required this.skelSha256,
    required this.atlasTextSha256,
    required this.textureRawSha256,
    required this.textureWidth,
    required this.textureHeight,
    required this.textureFormat,
  });

  final String skelSha256;
  final String atlasTextSha256;
  final String textureRawSha256;
  final int textureWidth;
  final int textureHeight;
  final int textureFormat;
}

class PlanaBone {
  const PlanaBone({required this.name, required this.parent});

  final String name;

  /// 부모 bone index(root는 null).
  final int? parent;
}

class PlanaSlot {
  const PlanaSlot({
    required this.name,
    required this.bone,
    required this.setupOrder,
    required this.blend,
    required this.setupAttachment,
    required this.color,
  });

  final String name;
  final int bone;

  /// 그리는 순서(작을수록 먼저). 이 rig에는 draw-order timeline이 없다.
  final int setupOrder;
  final PlanaBlend blend;

  /// 처음 보이는 attachment(null이면 숨김).
  final String? setupAttachment;

  /// setup RGBA(0..1).
  final Float64List color;
}

/// 텍스처 mesh 하나. 가중이면 정점마다 influence 여러 개(bone · bone-local x · y · weight),
/// 비가중이면 slot bone 기준 local x · y.
class PlanaMesh {
  const PlanaMesh({
    required this.id,
    required this.name,
    required this.slot,
    required this.attachment,
    required this.weighted,
    required this.vertexCount,
    required this.local,
    required this.influenceStart,
    required this.influenceBone,
    required this.uv,
    required this.triangles,
    required this.color,
  });

  final int id;
  final String name;
  final int slot;

  /// slot의 활성 attachment가 이 값일 때만 그린다.
  final String attachment;
  final bool weighted;
  final int vertexCount;

  /// 비가중: `[x, y]` × 정점. 가중: `[x, y, weight]` × influence.
  final Float64List local;

  /// 가중일 때 정점 v의 influence는 [influenceStart][v] ..< [influenceStart][v + 1]. 비가중이면 비어 있다.
  final Int32List influenceStart;

  /// 가중일 때 influence마다 bone index. 비가중이면 비어 있다.
  final Int32List influenceBone;

  /// page 기준 0..1 `[u, v]` × 정점(위-왼쪽 원점).
  final Float64List uv;

  /// 삼각형 정점 index, 3개씩.
  final Uint16List triangles;

  /// attachment RGBA(0..1).
  final Float64List color;
}

/// 프레임에서 바뀌는 slot 상태(첫 프레임은 모든 slot, 이후는 바뀐 slot만).
class PlanaSlotChange {
  const PlanaSlotChange({
    required this.slot,
    required this.attachment,
    required this.color,
  });

  final int slot;
  final String? attachment;
  final Float64List color;
}

class PlanaFrame {
  const PlanaFrame({
    required this.time,
    required this.world,
    required this.slotChanges,
  });

  final double time;

  /// bone마다 world 2×3 행렬 6개(`[a, b, tx, c, d, ty]`), bone 순서대로 이어 붙임.
  final Float64List world;
  final List<PlanaSlotChange> slotChanges;
}

class PlanaClip {
  const PlanaClip({
    required this.name,
    required this.fps,
    required this.repeat,
    required this.loopStart,
    required this.loopEnd,
    required this.overlay,
    required this.frames,
  });

  final String name;
  final int fps;

  /// 반복이면 loopStart ..< loopEnd를 돈다(loopEnd는 이음매 표본이라 반복 때 따로 보이지 않는다).
  /// 한 번이면 끝 프레임에서 멈춘다.
  final bool repeat;
  final int loopStart;
  final int loopEnd;

  /// 대기 위에 얹은 클립 이름(없으면 null) — 진단 표시용.
  final String? overlay;
  final List<PlanaFrame> frames;

  int get frameCount => frames.length;

  /// 반복 한 바퀴 프레임 수(loopEnd - loopStart).
  int get playableFrames => loopEnd - loopStart;
}

/// 읽은 구운 자료. 재생기는 형식과 무관하게 이것만 본다.
class PlanaModel {
  PlanaModel({
    required this.bones,
    required this.slots,
    required this.meshes,
    required this.clips,
    required this.source,
    required this.pageWidth,
    required this.pageHeight,
    required this.textureFile,
  }) : drawOrder = _drawOrder(slots),
       _meshBySlot = _meshLookup(slots.length, meshes);

  final List<PlanaBone> bones;
  final List<PlanaSlot> slots;
  final List<PlanaMesh> meshes;

  /// 클립 이름 → 클립(자료 순서 유지).
  final Map<String, PlanaClip> clips;
  final PlanaSourcePin source;
  final int pageWidth;
  final int pageHeight;

  /// 같은 폴더의 텍스처 파일 이름(자료에 없으면 null).
  final String? textureFile;

  /// setup_order 순서의 slot index.
  final List<int> drawOrder;
  final List<Map<String, int>> _meshBySlot;

  /// slot의 attachment에 해당하는 mesh index(없으면 null — 그리지 않는다).
  int? meshFor(int slot, String? attachment) =>
      attachment == null ? null : _meshBySlot[slot][attachment];

  static List<int> _drawOrder(List<PlanaSlot> slots) =>
      List<int>.generate(slots.length, (i) => i)
        ..sort((a, b) => slots[a].setupOrder.compareTo(slots[b].setupOrder));

  static List<Map<String, int>> _meshLookup(
    int slotCount,
    List<PlanaMesh> meshes,
  ) {
    final lookup = List<Map<String, int>>.generate(slotCount, (_) => {});
    for (var i = 0; i < meshes.length; i++) {
      lookup[meshes[i].slot][meshes[i].attachment] = i;
    }
    return lookup;
  }
}

/// 구운 자료 JSON 문자열을 읽는다. 버전마다 읽기 하나 — 지금은 v0만.
PlanaModel readPlanaBaked(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (error) {
    throw PlanaFormatException('JSON이 아닙니다: ${error.message}');
  }
  return readPlanaBakedJson(json);
}

/// 이미 풀린 JSON 값을 읽는다.
PlanaModel readPlanaBakedJson(Object? json) {
  final data = _map(json, 'root');
  if (data['format'] != planaBakedFormat) {
    throw const PlanaFormatException('format이 ba-plana-baked가 아닙니다');
  }
  return switch (data['format_version']) {
    0 => _PlanaV0Reader(data).read(),
    1 => throw const PlanaFormatException(
      'format_version 1은 manifest · geometry · clips.bin 세 파일입니다',
    ),
    final version => throw PlanaFormatException(
      '지원하지 않는 format_version: $version',
    ),
  };
}

/// 형식과 무관한 rig 부분: bones · slots · meshes와 atlas page 크기 · 파일 이름.
class PlanaGeometry {
  const PlanaGeometry({
    required this.bones,
    required this.slots,
    required this.meshes,
    required this.pageWidth,
    required this.pageHeight,
    required this.textureFile,
  });

  final List<PlanaBone> bones;
  final List<PlanaSlot> slots;
  final List<PlanaMesh> meshes;
  final int pageWidth;
  final int pageHeight;
  final String? textureFile;
}

/// rig JSON(v1 `geometry.json`)을 v0와 같은 검사로 읽는다. atlas page가 없으면 [source] 텍스처 크기.
PlanaGeometry readPlanaGeometryJson(Object? json, PlanaSourcePin source) {
  final data = _map(json, 'geometry');
  final reader = _PlanaV0Reader(data);
  final bones = reader._readBones(_list(data['bones'], 'bones'));
  final slots = reader._readSlots(_list(data['slots'], 'slots'), bones.length);
  final meshes = reader._readMeshes(
    _list(data['meshes'], 'meshes'),
    slots.length,
    bones.length,
  );
  final page = reader._readPage(source);
  return PlanaGeometry(
    bones: bones,
    slots: slots,
    meshes: meshes,
    pageWidth: page.width,
    pageHeight: page.height,
    textureFile: page.file,
  );
}

const planaBakedFormat = 'ba-plana-baked';

final _sha256 = RegExp(r'^[0-9a-f]{64}$');

/// 형식 v0 읽기. 검사 기준은 XB `verify_vertices.dart`와 같고, slot · 클립 모양 검사를 더한다.
class _PlanaV0Reader {
  _PlanaV0Reader(this.data);

  final Map<String, Object?> data;

  PlanaModel read() {
    final source = _readSource(_map(data['source'], 'source'));
    final bones = _readBones(_list(data['bones'], 'bones'));
    final slots = _readSlots(_list(data['slots'], 'slots'), bones.length);
    final meshes = _readMeshes(
      _list(data['meshes'], 'meshes'),
      slots.length,
      bones.length,
    );
    final clips = _readClips(
      _map(data['clips'], 'clips'),
      bones.length,
      slots.length,
    );
    final page = _readPage(source);
    return PlanaModel(
      bones: bones,
      slots: slots,
      meshes: meshes,
      clips: clips,
      source: source,
      pageWidth: page.width,
      pageHeight: page.height,
      textureFile: page.file,
    );
  }

  /// atlas page 크기 · 텍스처 파일 이름. atlas가 없으면 [source] 텍스처 크기.
  ({int width, int height, String? file}) _readPage(PlanaSourcePin source) {
    final atlas = data['atlas'];
    if (atlas == null) {
      return (
        width: source.textureWidth,
        height: source.textureHeight,
        file: null,
      );
    }
    final page = _map(_map(atlas, 'atlas')['page'], 'atlas.page');
    final size = _list(page['size'], 'atlas.page.size');
    if (size.length != 2) throw const PlanaFormatException('atlas.page.size');
    final file = page['file'];
    return (
      width: _positive(size[0], 'atlas.page.size'),
      height: _positive(size[1], 'atlas.page.size'),
      file: file == null ? null : _string(file, 'atlas.page.file'),
    );
  }

  PlanaSourcePin _readSource(Map<String, Object?> source) {
    String pin(String key) {
      final value = source[key];
      if (value is! String || !_sha256.hasMatch(value)) {
        throw PlanaFormatException('source pin 누락: $key');
      }
      return value;
    }

    return PlanaSourcePin(
      skelSha256: pin('skel_sha256'),
      atlasTextSha256: pin('atlas_text_sha256'),
      textureRawSha256: pin('texture_raw_sha256'),
      textureWidth: _positive(
        source['texture_width'],
        'source pin 누락: texture_width',
      ),
      textureHeight: _positive(
        source['texture_height'],
        'source pin 누락: texture_height',
      ),
      textureFormat: _int(
        source['texture_format'],
        'source pin 누락: texture_format',
      ),
    );
  }

  List<PlanaBone> _readBones(List<Object?> raw) {
    if (raw.isEmpty) throw const PlanaFormatException('bones가 비었습니다');
    return [
      for (var i = 0; i < raw.length; i++)
        () {
          final bone = _map(raw[i], 'bones[$i]');
          final parent = bone['parent'];
          return PlanaBone(
            name: _string(bone['name'], 'bones[$i].name'),
            parent: parent == null
                ? null
                : _index(parent, i, 'bones[$i].parent'),
          );
        }(),
    ];
  }

  List<PlanaSlot> _readSlots(List<Object?> raw, int boneCount) {
    final seen = List<bool>.filled(raw.length, false);
    final slots = <PlanaSlot>[];
    for (var i = 0; i < raw.length; i++) {
      final slot = _map(raw[i], 'slots[$i]');
      final order = _index(
        slot['setup_order'],
        raw.length,
        'slots[$i].setup_order',
      );
      if (seen[order]) {
        throw PlanaFormatException('slots[$i].setup_order가 겹칩니다');
      }
      seen[order] = true;
      final attachment = slot['setup_attachment'];
      slots.add(
        PlanaSlot(
          name: _string(slot['name'], 'slots[$i].name'),
          bone: _index(slot['bone'], boneCount, 'slots[$i].bone'),
          setupOrder: order,
          blend: _blend(slot['blend'], 'slots[$i].blend'),
          setupAttachment: attachment == null
              ? null
              : _string(attachment, 'slots[$i].setup_attachment'),
          color: _rgba(slot['color'], 'slots[$i].color'),
        ),
      );
    }
    return slots;
  }

  List<PlanaMesh> _readMeshes(List<Object?> raw, int slotCount, int boneCount) {
    final meshes = <PlanaMesh>[];
    final keys = <String>{};
    for (var i = 0; i < raw.length; i++) {
      final where = 'meshes[$i]';
      final mesh = _map(raw[i], where);
      final slot = _index(mesh['slot'], slotCount, '$where.slot');
      final attachment = _string(mesh['attachment'], '$where.attachment');
      if (!keys.add('$slot\u0000$attachment')) {
        throw PlanaFormatException('$where: 같은 slot · attachment mesh가 둘입니다');
      }
      final weighted = mesh['weighted'];
      if (weighted is! bool) throw PlanaFormatException('$where.weighted');
      final vertices = _list(mesh['vertices'], '$where.vertices');
      final count = vertices.length;
      if (count == 0 || count > 0xffff) {
        throw PlanaFormatException('$where.vertices 수');
      }
      final local = <double>[];
      final starts = <int>[];
      final influenceBones = <int>[];
      for (var v = 0; v < count; v++) {
        final vertex = _list(vertices[v], '$where.vertices[$v]');
        if (weighted) {
          starts.add(influenceBones.length);
          if (vertex.isEmpty) {
            throw PlanaFormatException('$where: influence 없음');
          }
          var weight = 0.0;
          for (final rawInfluence in vertex) {
            final influence = _list(rawInfluence, '$where.influence');
            if (influence.length != 4) {
              throw PlanaFormatException('$where: influence 모양');
            }
            influenceBones.add(
              _index(influence[0], boneCount, '$where.influence bone'),
            );
            local
              ..add(_finite(influence[1], where))
              ..add(_finite(influence[2], where));
            final w = _finite(influence[3], where);
            local.add(w);
            weight += w;
          }
          if ((weight - 1).abs() >= 1e-4) {
            throw PlanaFormatException('$where: weight 합이 1이 아닙니다');
          }
        } else {
          if (vertex.length != 2) throw PlanaFormatException('$where: 정점 모양');
          local
            ..add(_finite(vertex[0], where))
            ..add(_finite(vertex[1], where));
        }
      }
      if (weighted) starts.add(influenceBones.length);
      final uv = _list(mesh['uv'], '$where.uv');
      if (uv.length != count * 2) throw PlanaFormatException('$where.uv 길이');
      final triangles = _list(mesh['triangles'], '$where.triangles');
      if (triangles.isEmpty || triangles.length % 3 != 0) {
        throw PlanaFormatException('$where.triangles 길이');
      }
      meshes.add(
        PlanaMesh(
          id: _int(mesh['id'], '$where.id'),
          name: _string(mesh['name'], '$where.name'),
          slot: slot,
          attachment: attachment,
          weighted: weighted,
          vertexCount: count,
          local: Float64List.fromList(local),
          influenceStart: Int32List.fromList(starts),
          influenceBone: Int32List.fromList(influenceBones),
          uv: Float64List.fromList([
            for (final x in uv) _finite(x, '$where.uv'),
          ]),
          triangles: Uint16List.fromList([
            for (final t in triangles) _index(t, count, '$where.triangles'),
          ]),
          color: _rgba(mesh['color'], '$where.color'),
        ),
      );
    }
    return meshes;
  }

  Map<String, PlanaClip> _readClips(
    Map<String, Object?> raw,
    int boneCount,
    int slotCount,
  ) {
    if (raw.isEmpty) throw const PlanaFormatException('clips가 비었습니다');
    final clips = <String, PlanaClip>{};
    for (final entry in raw.entries) {
      final where = 'clips.${entry.key}';
      final clip = _map(entry.value, where);
      final fps = _positive(clip['fps'], '$where.fps');
      final frames = _list(clip['frames'], '$where.frames');
      if (frames.isEmpty || clip['frame_count'] != frames.length) {
        throw PlanaFormatException('$where: frame_count');
      }
      final loopEnd = _int(
        clip['base_loop_end_frame'],
        '$where.base_loop_end_frame',
      );
      if (loopEnd != frames.length - 1) {
        throw PlanaFormatException('$where: 반복 끝 프레임');
      }
      final loopStart = _index(
        clip['base_loop_start_frame'],
        frames.length,
        '$where.base_loop_start_frame',
      );
      final playable = clip['base_playable_frames'];
      if (playable != null && playable != loopEnd - loopStart) {
        throw PlanaFormatException('$where: base_playable_frames');
      }
      final repeat = clip['repeat'];
      if (repeat is! bool) throw PlanaFormatException('$where.repeat');
      if (repeat && loopEnd <= loopStart) {
        throw PlanaFormatException('$where: 반복 구간이 비었습니다');
      }
      final overlay = clip['overlay'];
      clips[entry.key] = PlanaClip(
        name: entry.key,
        fps: fps,
        repeat: repeat,
        loopStart: loopStart,
        loopEnd: loopEnd,
        overlay: overlay == null ? null : _string(overlay, '$where.overlay'),
        frames: _readFrames(frames, where, boneCount, slotCount),
      );
    }
    return clips;
  }

  List<PlanaFrame> _readFrames(
    List<Object?> raw,
    String where,
    int boneCount,
    int slotCount,
  ) {
    final frames = <PlanaFrame>[];
    var lastTime = double.negativeInfinity;
    for (var f = 0; f < raw.length; f++) {
      final at = '$where.frames[$f]';
      final frame = _map(raw[f], at);
      final time = _finite(frame['time'], '$at.time');
      if (time < lastTime) throw PlanaFormatException('$at: 시간 순서');
      lastTime = time;
      final matrices = _list(frame['bone_world'], '$at.bone_world');
      if (matrices.length != boneCount) {
        throw PlanaFormatException('$at: bone_world 길이');
      }
      final world = Float64List(boneCount * 6);
      for (var b = 0; b < boneCount; b++) {
        final matrix = _list(matrices[b], '$at.bone_world');
        if (matrix.length != 6) throw PlanaFormatException('$at: 행렬 모양');
        for (var k = 0; k < 6; k++) {
          world[b * 6 + k] = _finite(matrix[k], '$at.bone_world');
        }
      }
      final changes = <PlanaSlotChange>[];
      final covered = f == 0 ? List<bool>.filled(slotCount, false) : null;
      for (final rawChange in _list(
        frame['slot_changes'],
        '$at.slot_changes',
      )) {
        final change = _map(rawChange, '$at.slot_changes');
        if (!change.containsKey('attachment')) {
          throw PlanaFormatException('$at: slot_changes attachment 없음');
        }
        final slot = _index(change['slot'], slotCount, '$at.slot_changes.slot');
        covered?[slot] = true;
        final attachment = change['attachment'];
        changes.add(
          PlanaSlotChange(
            slot: slot,
            attachment: attachment == null
                ? null
                : _string(attachment, '$at.slot_changes.attachment'),
            color: _rgba(change['rgba'], '$at.slot_changes.rgba'),
          ),
        );
      }
      if (covered != null && covered.contains(false)) {
        throw PlanaFormatException('$at: 첫 프레임이 모든 slot을 담지 않습니다');
      }
      frames.add(PlanaFrame(time: time, world: world, slotChanges: changes));
    }
    return frames;
  }
}

Map<String, Object?> _map(Object? value, String where) {
  if (value is! Map) throw PlanaFormatException('$where: 객체가 아닙니다');
  return value.cast<String, Object?>();
}

List<Object?> _list(Object? value, String where) {
  if (value is! List) throw PlanaFormatException('$where: 배열이 아닙니다');
  return value;
}

String _string(Object? value, String where) {
  if (value is! String) throw PlanaFormatException('$where: 문자열이 아닙니다');
  return value;
}

double _finite(Object? value, String where) {
  if (value is! num || !value.isFinite) {
    throw PlanaFormatException('$where: 유한한 수가 아닙니다');
  }
  return value.toDouble();
}

int _int(Object? value, String where) {
  if (value is! int) throw PlanaFormatException(where);
  return value;
}

int _positive(Object? value, String where) {
  if (value is! int || value <= 0) throw PlanaFormatException(where);
  return value;
}

int _index(Object? value, int length, String where) {
  if (value is! int || value < 0 || value >= length) {
    throw PlanaFormatException('$where: 잘못된 index');
  }
  return value;
}

PlanaBlend _blend(Object? value, String where) => switch (value) {
  'normal' => PlanaBlend.normal,
  'additive' => PlanaBlend.additive,
  _ => throw PlanaFormatException('$where: 모르는 blend'),
};

Float64List _rgba(Object? value, String where) {
  final rgba = _list(value, where);
  if (rgba.length != 4) throw PlanaFormatException('$where: RGBA 모양');
  return Float64List.fromList([for (final c in rgba) _finite(c, where)]);
}
