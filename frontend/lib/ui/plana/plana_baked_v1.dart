// FD-183 프라나 구운 자료 형식 v1 읽기(X2Z, contracts/plana-baked-v1.md).
// - 세 파일: manifest.json(형식 · source pin · 파일 pin · 클립 descriptor) · geometry.json(rig, v0와 같은 검사) ·
//   clips.bin(`BAPLN1\0\0` + descriptor마다 chunk: u32 행렬 stream 길이 · u32 slot JSON 길이 · 행렬 stream · slot JSON).
// - 거부: 모르는 버전 · pin 없음 · 비유한 값 · 잘못된 index · 겹친/잘린 chunk · 꼬리 바이트 · checksum 틀림 · token 1 ·
//   길이 0 run · 과긴 varint · overflow · 원소 수를 넘는 run · 한도 초과. 한도(파일 크기 · 원소 수)는 할당 전에 본다.
// - 행렬: P1 world 값 × 1e9 정수, 프레임 → bone → 성분 순. 값마다 앞 프레임과의 시간 차분(프레임 0 앞은 0), 기준 클립이
//   있으면 그 클립 같은 프레임을 먼저 뺐다. 거꾸로 푼다(시간 누적 → 기준 더하기) → 1e9로 나눈 double. Float32는 그릴 때 마지막에.
// - 고른 클립만 푼다(81개를 다 풀면 약 250MB). [loadPlanaBakedV1]은 파일 읽기 · 검사 · 풀기를 isolate에서 한다(UI 스레드 0).
// - 반복 클립은 play_duration까지 돌고(이음매 표본 하나 더), 한 번 클립은 authored play 구간 끝에서 멈춘다 — 그 뒤 프레임은
//   모델에 담지 않는다.
// - 오류 문구에 경로를 넣지 않는다(파일 이름 종류만).
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../services/sha256.dart';
import 'plana_baked.dart';

/// 번들 세 파일 합 한도(계약 40,000,000바이트).
const planaV1MaxBundleBytes = 40000000;
const planaV1MaxManifestBytes = 4 * 1024 * 1024;
const planaV1MaxGeometryBytes = 16 * 1024 * 1024;
const planaV1MaxClips = 256;
const planaV1MaxBones = 4096;
const planaV1MaxFrames = 10000;

/// 클립 하나의 행렬 원소 수(frame_count × bone_count × 6) 한도.
const planaV1MaxClipElements = 2000000;
const planaV1MaxSlotJsonBytes = 8 * 1024 * 1024;

/// clips.bin 맨 앞 8바이트.
const planaV1Magic = [0x42, 0x41, 0x50, 0x4c, 0x4e, 0x31, 0x00, 0x00];
const planaV1MatrixEncoding = 'temporal-zigzag-zero-runs-v1';
const planaV1QuantizationScale = 1000000000;

/// 정수 값 · 차분의 절댓값 한도(double로 정확히 바뀌는 범위).
const _maxQuantized = 1 << 53;

const _sourceKeys = [
  'skel_sha256',
  'atlas_text_sha256',
  'texture_raw_sha256',
  'texture_width',
  'texture_height',
  'texture_format',
  'texture_raw_bytes',
  'mip_count',
];

final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

enum PlanaV1Kind { pose, idle, expression, blink, control }

enum PlanaV1Variant {
  authored('authored'),
  hold('hold'),
  holdBlink('hold_blink');

  const PlanaV1Variant(this.wire);
  final String wire;
}

/// manifest 클립 descriptor 하나.
class PlanaV1Clip {
  const PlanaV1Clip({
    required this.id,
    required this.kind,
    required this.variant,
    required this.sourceClip,
    required this.base,
    required this.fps,
    required this.frameCount,
    required this.boneCount,
    required this.offset,
    required this.bytes,
    required this.sha256,
    required this.repeat,
    required this.oneShot,
    required this.idleOverlay,
    required this.sharedPhase,
    required this.duration,
    required this.playDuration,
    required this.sourceDuration,
    required this.defaultEnabled,
    required this.blinkWindow,
    required this.playFrames,
  });

  /// `src:<원 이름>` · `hold:NN` · `blink:NN`.
  final String id;
  final PlanaV1Kind kind;
  final PlanaV1Variant variant;
  final String sourceClip;

  /// 먼저 뺀 기준 클립 id(없으면 null).
  final String? base;
  final int fps;
  final int frameCount;
  final int boneCount;
  final int offset;
  final int bytes;
  final String sha256;
  final bool repeat;
  final bool oneShot;
  final bool idleOverlay;

  /// phase_policy `shared_idle`(대사 표정 바꿈에서 몸 phase를 잇는다).
  final bool sharedPhase;
  final double duration;
  final double playDuration;
  final double sourceDuration;

  /// false면 사용자 승인 전 자동으로 쓰지 않는다(선택 깜빡임 bank).
  final bool defaultEnabled;

  /// 깜빡임 창(초, 공통 idle phase 기준). 없으면 null.
  final ({double start, double end})? blinkWindow;

  /// 재생 구간 프레임 수(play_duration × fps).
  final int playFrames;
}

/// manifest · geometry · clips.bin을 검사한 묶음. 클립은 [decode] 때 푼다.
class PlanaV1Bundle {
  PlanaV1Bundle._({
    required this.source,
    required this.sourcePinId,
    required this.geometry,
    required this.clips,
    required this.sourceClips,
    required this._data,
  }) : _meshKeys = {
         for (final mesh in geometry.meshes)
           '${mesh.slot}\u0000${mesh.attachment}',
       },
       _baseIds = {for (final clip in clips.values) ?clip.base};

  final PlanaSourcePin source;
  final String sourcePinId;
  final PlanaGeometry geometry;

  /// descriptor id → descriptor(manifest 순서).
  final Map<String, PlanaV1Clip> clips;

  /// 원 클립 이름 37개(manifest `source_clips`).
  final List<String> sourceClips;
  final Uint8List _data;
  final Set<String> _meshKeys;

  /// 다른 클립의 기준인 클립 id(풀면 정수 행렬을 보관한다).
  final Set<String> _baseIds;
  final Map<String, Int64List> _quantized = {};

  /// 지금까지 푼 정수 행렬(기준 클립 보관) 바이트.
  int get cachedBytes =>
      _quantized.values.fold(0, (sum, values) => sum + values.lengthInBytes);

  /// [id] 클립을 푼다. 기준 클립은 한 번만 풀어 보관한다. [allFrames]면 재생 구간 뒤 프레임까지 담는다(정점 대조용 —
  /// 한 번 클립도 끝 프레임까지 간다).
  PlanaClip decode(String id, {bool allFrames = false}) {
    final clip = clips[id];
    if (clip == null) throw PlanaFormatException('없는 클립: $id');
    final chunk = _Chunk.read(_data, clip);
    final values = _quantized[id] ?? _quantizedValues(clip, chunk);
    final width = clip.boneCount * 6;
    final kept = allFrames ? clip.frameCount : clip.playFrames + 1;
    final slotFrames = _readSlotFrames(clip, chunk.slots, kept);
    final frames = <PlanaFrame>[
      for (var f = 0; f < kept; f++)
        PlanaFrame(
          time: f / clip.fps,
          world: Float64List.fromList([
            for (var i = f * width; i < (f + 1) * width; i++)
              values[i] / planaV1QuantizationScale,
          ]),
          slotChanges: slotFrames[f],
        ),
    ];
    return PlanaClip(
      name: id,
      fps: clip.fps,
      repeat: clip.repeat,
      loopStart: 0,
      loopEnd: clip.repeat ? clip.playFrames : kept - 1,
      overlay: clip.base,
      frames: frames,
    );
  }

  /// [ids] 클립만 담은 재생 모델.
  PlanaModel model(Iterable<String> ids) {
    final decoded = <String, PlanaClip>{};
    for (final id in ids) {
      decoded[id] ??= decode(id);
    }
    if (decoded.isEmpty) throw const PlanaFormatException('고른 클립이 없습니다');
    return PlanaModel(
      bones: geometry.bones,
      slots: geometry.slots,
      meshes: geometry.meshes,
      clips: decoded,
      source: source,
      pageWidth: geometry.pageWidth,
      pageHeight: geometry.pageHeight,
      textureFile: geometry.textureFile,
    );
  }

  Int64List _quantizedValues(PlanaV1Clip clip, _Chunk chunk) {
    final width = clip.boneCount * 6;
    final values = planaV1DecodeMatrixStream(
      chunk.matrix,
      clip.frameCount * width,
    );
    planaV1UndoTemporal(values, width);
    final baseId = clip.base;
    if (baseId != null) {
      final base = clips[baseId]!;
      planaV1AddBase(
        values,
        _quantized[baseId] ?? _quantizedValues(base, _Chunk.read(_data, base)),
      );
    }
    // 기준 클립(idle)만 보관한다 — 다른 클립은 Float64로 옮기면 버린다.
    if (_baseIds.contains(clip.id)) _quantized[clip.id] = values;
    return values;
  }

  List<List<PlanaSlotChange>> _readSlotFrames(
    PlanaV1Clip clip,
    Uint8List raw,
    int kept,
  ) {
    final Object? json;
    try {
      json = jsonDecode(const Utf8Decoder().convert(raw));
    } on FormatException {
      throw PlanaFormatException('${clip.id}: slot JSON이 아닙니다');
    }
    if (json is! List || json.length != clip.frameCount) {
      throw PlanaFormatException('${clip.id}: slot 프레임 수');
    }
    final slotCount = geometry.slots.length;
    final frames = <List<PlanaSlotChange>>[];
    for (var f = 0; f < kept; f++) {
      final where = '${clip.id}.slots[$f]';
      final records = json[f];
      if (records is! List) throw PlanaFormatException('$where: 배열이 아닙니다');
      final covered = f == 0 ? List<bool>.filled(slotCount, false) : null;
      final changes = <PlanaSlotChange>[];
      for (final record in records) {
        if (record is! Map ||
            record.length != 3 ||
            !record.containsKey('slot') ||
            !record.containsKey('attachment') ||
            !record.containsKey('rgba')) {
          throw PlanaFormatException('$where: slot 기록 모양');
        }
        final slot = record['slot'];
        if (slot is! int || slot < 0 || slot >= slotCount) {
          throw PlanaFormatException('$where: 잘못된 slot index');
        }
        final attachment = record['attachment'];
        if (attachment != null &&
            (attachment is! String ||
                !_meshKeys.contains('$slot\u0000$attachment'))) {
          throw PlanaFormatException('$where: slot에 없는 attachment');
        }
        covered?[slot] = true;
        changes.add(
          PlanaSlotChange(
            slot: slot,
            attachment: attachment as String?,
            color: _unitRgba(record['rgba'], where),
          ),
        );
      }
      if (covered != null && covered.contains(false)) {
        throw PlanaFormatException('$where: 첫 프레임이 모든 slot을 담지 않습니다');
      }
      frames.add(changes);
    }
    // 담지 않는 뒤 프레임도 모양은 검사한다.
    for (var f = kept; f < json.length; f++) {
      if (json[f] is! List) {
        throw PlanaFormatException('${clip.id}.slots[$f]: 배열이 아닙니다');
      }
    }
    return frames;
  }
}

/// chunk 하나의 두 구역.
class _Chunk {
  const _Chunk(this.matrix, this.slots);

  final Uint8List matrix;
  final Uint8List slots;

  static _Chunk read(Uint8List data, PlanaV1Clip clip) {
    final view = Uint8List.sublistView(
      data,
      clip.offset,
      clip.offset + clip.bytes,
    );
    if (sha256Hex(view) != clip.sha256) {
      throw PlanaFormatException('${clip.id}: chunk checksum이 다릅니다');
    }
    final header = ByteData.sublistView(view, 0, 8);
    final matrixBytes = header.getUint32(0, Endian.little);
    final slotBytes = header.getUint32(4, Endian.little);
    if (8 + matrixBytes + slotBytes != view.length) {
      throw PlanaFormatException('${clip.id}: chunk 구역 길이');
    }
    if (slotBytes > planaV1MaxSlotJsonBytes) {
      throw PlanaFormatException('${clip.id}: slot JSON 한도 초과');
    }
    return _Chunk(
      Uint8List.sublistView(view, 8, 8 + matrixBytes),
      Uint8List.sublistView(view, 8 + matrixBytes),
    );
  }
}

/// 행렬 stream → 정수 차분 [count]개. varint · zigzag · 0 run 규칙을 어기면 거부한다.
Int64List planaV1DecodeMatrixStream(Uint8List stream, int count) {
  if (count <= 0 || count > planaV1MaxClipElements) {
    throw const PlanaFormatException('행렬 원소 수 한도 초과');
  }
  final values = Int64List(count);
  var cursor = 0;

  int uint() {
    var value = 0;
    for (var i = 0; i < 10; i++) {
      if (cursor >= stream.length) {
        throw const PlanaFormatException('varint가 잘렸습니다');
      }
      final byte = stream[cursor++];
      final bits = byte & 0x7f;
      // 10번째 바이트(63비트째부터)에 값이 있으면 64비트 부호 있는 정수를 넘는다.
      if (i == 9 && bits != 0) {
        throw const PlanaFormatException('varint overflow');
      }
      value |= bits << (7 * i);
      if (byte < 0x80) {
        if (i > 0 && byte == 0) {
          throw const PlanaFormatException('과긴 varint');
        }
        return value;
      }
    }
    throw const PlanaFormatException('10바이트를 넘는 varint');
  }

  var at = 0;
  while (at < count) {
    final token = uint();
    if (token == 0) {
      final run = uint();
      if (run < 1) throw const PlanaFormatException('길이 0 run');
      if (run > count - at) {
        throw const PlanaFormatException('run이 원소 수를 넘습니다');
      }
      at += run;
    } else if (token == 1) {
      throw const PlanaFormatException('예약된 token 1');
    } else {
      final zigzag = token - 1;
      final value = (zigzag >> 1) ^ -(zigzag & 1);
      if (value.abs() > _maxQuantized) {
        throw const PlanaFormatException('integer overflow');
      }
      values[at++] = value;
    }
  }
  if (cursor != stream.length) {
    throw const PlanaFormatException('행렬 stream 꼬리 바이트');
  }
  return values;
}

/// 시간 차분을 푼다: 프레임마다 앞 프레임 값을 더한다([width] = bone × 6).
void planaV1UndoTemporal(Int64List values, int width) {
  for (var i = width; i < values.length; i++) {
    final value = values[i] + values[i - width];
    if (value.abs() > _maxQuantized) {
      throw const PlanaFormatException('integer overflow');
    }
    values[i] = value;
  }
}

/// 기준 클립 같은 프레임 값을 더한다(길이가 같아야 한다).
void planaV1AddBase(Int64List values, Int64List base) {
  if (base.length != values.length) {
    throw const PlanaFormatException('기준 클립 길이가 다릅니다');
  }
  for (var i = 0; i < values.length; i++) {
    final value = values[i] + base[i];
    if (value.abs() > _maxQuantized) {
      throw const PlanaFormatException('integer overflow');
    }
    values[i] = value;
  }
}

/// 세 파일 바이트를 검사한다(클립은 아직 풀지 않는다).
PlanaV1Bundle readPlanaBakedV1({
  required Uint8List manifest,
  required Uint8List geometry,
  required Uint8List clips,
}) {
  planaV1CheckSizes(manifest.length, geometry.length, clips.length);
  final data = _map(_json(manifest, 'manifest'), 'manifest');
  if (data['format'] != planaBakedFormat) {
    throw const PlanaFormatException('format이 ba-plana-baked가 아닙니다');
  }
  final version = data['format_version'];
  if (version != 1) {
    throw PlanaFormatException('지원하지 않는 format_version: $version');
  }
  if (data['actor'] != 'np0035') {
    throw const PlanaFormatException('actor가 np0035가 아닙니다');
  }
  if (data['matrix_encoding'] != planaV1MatrixEncoding) {
    throw const PlanaFormatException('모르는 matrix_encoding');
  }
  if (data['quantization_scale'] != planaV1QuantizationScale) {
    throw const PlanaFormatException('모르는 quantization_scale');
  }
  final source = _readSource(_map(data['source'], 'source'));
  final pinId = data['source_pin_id'];
  if (pinId is! String || !_sha256Pattern.hasMatch(pinId)) {
    throw const PlanaFormatException('source pin 누락: source_pin_id');
  }
  if (planaSourcePinDigest(_map(data['source'], 'source')) != pinId) {
    throw const PlanaFormatException('source_pin_id가 source pin과 다릅니다');
  }
  final files = _map(data['files'], 'files');
  _checkFilePin(files, 'geometry.json', geometry);
  _checkFilePin(files, 'clips.bin', clips);

  final rig = readPlanaGeometryJson(_json(geometry, 'geometry'), source);
  if (rig.bones.length > planaV1MaxBones) {
    throw const PlanaFormatException('bones 한도 초과');
  }
  final descriptors = _readDescriptors(
    _map(data['clips'], 'clips'),
    rig.bones.length,
  );
  final sourceClips = [
    for (final name in _list(data['source_clips'], 'source_clips'))
      _string(name, 'source_clips'),
  ];
  for (final name in sourceClips) {
    if (!descriptors.containsKey('src:$name')) {
      throw PlanaFormatException('source_clips의 descriptor 없음: $name');
    }
  }
  _checkChunks(clips, descriptors.values);
  return PlanaV1Bundle._(
    source: source,
    sourcePinId: pinId,
    geometry: rig,
    clips: descriptors,
    sourceClips: sourceClips,
    data: clips,
  );
}

/// 파일 크기 한도(읽기 전에 부른다).
void planaV1CheckSizes(int manifest, int geometry, int clips) {
  if (manifest <= 0 || geometry <= 0 || clips <= 0) {
    throw const PlanaFormatException('빈 파일');
  }
  if (manifest > planaV1MaxManifestBytes) {
    throw const PlanaFormatException('manifest 크기 한도 초과');
  }
  if (geometry > planaV1MaxGeometryBytes) {
    throw const PlanaFormatException('geometry 크기 한도 초과');
  }
  if (manifest + geometry + clips > planaV1MaxBundleBytes) {
    throw const PlanaFormatException('번들 크기 한도 초과');
  }
}

/// 원본 짝 맞춤 기준 8개의 digest(정렬한 compact UTF-8 JSON + 줄바꿈의 SHA-256). 계약의 source_pin_id.
String planaSourcePinDigest(Map<String, Object?> source) {
  final keys = [..._sourceKeys]..sort();
  final canonical = jsonEncode({for (final key in keys) key: source[key]});
  return sha256Hex(utf8.encode('$canonical\n'));
}

PlanaSourcePin _readSource(Map<String, Object?> source) {
  String pin(String key) {
    final value = source[key];
    if (value is! String || !_sha256Pattern.hasMatch(value)) {
      throw PlanaFormatException('source pin 누락: $key');
    }
    return value;
  }

  int range(String key, int max) {
    final value = source[key];
    if (value is! int || value < 1 || value > max) {
      throw PlanaFormatException('source pin 누락: $key');
    }
    return value;
  }

  range('texture_raw_bytes', 268435456);
  range('mip_count', 32);
  return PlanaSourcePin(
    skelSha256: pin('skel_sha256'),
    atlasTextSha256: pin('atlas_text_sha256'),
    textureRawSha256: pin('texture_raw_sha256'),
    textureWidth: range('texture_width', 16384),
    textureHeight: range('texture_height', 16384),
    textureFormat: range('texture_format', 256),
  );
}

void _checkFilePin(Map<String, Object?> files, String name, Uint8List bytes) {
  final pin = _map(files[name], 'files.$name');
  final size = pin['bytes'];
  final sha = pin['sha256'];
  if (size is! int || sha is! String || !_sha256Pattern.hasMatch(sha)) {
    throw PlanaFormatException('파일 pin 누락: $name');
  }
  if (size != bytes.length) throw PlanaFormatException('$name 길이가 pin과 다릅니다');
  if (sha256Hex(bytes) != sha) {
    throw PlanaFormatException('$name checksum이 다릅니다');
  }
}

Map<String, PlanaV1Clip> _readDescriptors(
  Map<String, Object?> raw,
  int boneCount,
) {
  if (raw.isEmpty) throw const PlanaFormatException('clips가 비었습니다');
  if (raw.length > planaV1MaxClips) {
    throw const PlanaFormatException('clips 한도 초과');
  }
  final clips = <String, PlanaV1Clip>{};
  for (final entry in raw.entries) {
    final id = entry.key;
    final where = 'clips.$id';
    final clip = _map(entry.value, where);
    final fps = _int(clip['fps'], '$where.fps');
    final frameCount = _int(clip['frame_count'], '$where.frame_count');
    final bones = _int(clip['bone_count'], '$where.bone_count');
    if (fps < 1 || fps > 240) throw PlanaFormatException('$where.fps');
    if (frameCount < 1 || frameCount > planaV1MaxFrames) {
      throw PlanaFormatException('$where: frame_count 한도 초과');
    }
    if (bones != boneCount) {
      throw PlanaFormatException('$where: bone_count가 geometry와 다릅니다');
    }
    if (frameCount * bones * 6 > planaV1MaxClipElements) {
      throw PlanaFormatException('$where: 원소 수 한도 초과');
    }
    final playDuration = _finite(clip['play_duration'], '$where.play_duration');
    final rawFrames = playDuration * fps;
    final playFrames = rawFrames.round();
    if ((rawFrames - playFrames).abs() > 1e-3 ||
        playFrames < 0 ||
        playFrames > frameCount - 1) {
      throw PlanaFormatException('$where: play_duration 범위');
    }
    final repeat = _bool(clip['repeat'], '$where.repeat');
    if (repeat && playFrames < 1) {
      throw PlanaFormatException('$where: 반복 구간이 비었습니다');
    }
    final sha = clip['sha256'];
    if (sha is! String || !_sha256Pattern.hasMatch(sha)) {
      throw PlanaFormatException('$where: sha256 없음');
    }
    final base = clip['base'];
    final window = clip['blink_window'];
    clips[id] = PlanaV1Clip(
      id: id,
      kind: _kind(clip['kind'], '$where.kind'),
      variant: _variant(clip['variant'], '$where.variant'),
      sourceClip: _string(clip['source_clip'], '$where.source_clip'),
      base: base == null ? null : _string(base, '$where.base'),
      fps: fps,
      frameCount: frameCount,
      boneCount: bones,
      offset: _int(clip['offset'], '$where.offset'),
      bytes: _int(clip['bytes'], '$where.bytes'),
      sha256: sha,
      repeat: repeat,
      oneShot: _bool(clip['one_shot'], '$where.one_shot'),
      idleOverlay: _bool(clip['idle_overlay'], '$where.idle_overlay'),
      sharedPhase: switch (clip['phase_policy']) {
        'shared_idle' => true,
        'authored_preview' => false,
        _ => throw PlanaFormatException('$where.phase_policy'),
      },
      duration: _nonNegative(clip['duration'], '$where.duration'),
      playDuration: playDuration,
      sourceDuration: _nonNegative(
        clip['source_duration'],
        '$where.source_duration',
      ),
      defaultEnabled: _bool(clip['default_enabled'], '$where.default_enabled'),
      blinkWindow: window == null
          ? null
          : _window(window, '$where.blink_window'),
      playFrames: playFrames,
    );
  }
  for (final clip in clips.values) {
    final baseId = clip.base;
    if (baseId == null) continue;
    final base = clips[baseId];
    if (base == null) throw PlanaFormatException('${clip.id}: 없는 base');
    if (base.base != null) {
      throw PlanaFormatException('${clip.id}: base가 다시 base를 가집니다');
    }
    if (base.frameCount != clip.frameCount) {
      throw PlanaFormatException('${clip.id}: base 프레임 수가 다릅니다');
    }
  }
  return clips;
}

/// chunk 범위: 8바이트 magic 뒤부터 겹침 · 빈틈 없이 이어져 파일 끝에서 정확히 끝난다.
void _checkChunks(Uint8List data, Iterable<PlanaV1Clip> clips) {
  if (data.length < 8) throw const PlanaFormatException('clips.bin이 잘렸습니다');
  for (var i = 0; i < 8; i++) {
    if (data[i] != planaV1Magic[i]) {
      throw const PlanaFormatException('clips.bin magic이 다릅니다');
    }
  }
  final ordered = clips.toList()..sort((a, b) => a.offset.compareTo(b.offset));
  var end = 8;
  for (final clip in ordered) {
    if (clip.bytes < 8) throw PlanaFormatException('${clip.id}: chunk 길이');
    if (clip.offset < end) {
      throw PlanaFormatException('${clip.id}: chunk가 겹칩니다');
    }
    if (clip.offset > end) {
      throw PlanaFormatException('${clip.id}: chunk 사이 빈틈');
    }
    end += clip.bytes;
    if (end > data.length) {
      throw PlanaFormatException('${clip.id}: chunk가 잘렸습니다');
    }
  }
  if (end != data.length) {
    throw const PlanaFormatException('clips.bin 꼬리 바이트');
  }
}

/// isolate에서 읽은 결과와 잰 값.
class PlanaV1Load {
  const PlanaV1Load({
    required this.model,
    required this.descriptors,
    required this.sourcePinId,
    required this.readMicros,
    required this.fileBytes,
    required this.decodedBytes,
  });

  final PlanaModel model;

  /// 번들의 모든 descriptor(풀지 않은 것 포함).
  final Map<String, PlanaV1Clip> descriptors;
  final String sourcePinId;

  /// 파일 읽기부터 고른 클립 풀기까지(isolate 안).
  final int readMicros;

  /// 읽은 파일 바이트 합.
  final int fileBytes;

  /// 푼 행렬(Float64) + 보관한 기준 정수 행렬 바이트.
  final int decodedBytes;
}

/// 세 파일을 isolate에서 읽고 [clipIds]만 푼다. 실패는 [PlanaFormatException](경로 없는 문구).
Future<PlanaV1Load> loadPlanaBakedV1({
  required String manifestPath,
  required String geometryPath,
  required String clipsPath,
  required List<String> clipIds,
}) {
  final ids = List<String>.of(clipIds);
  return Isolate.run(
    () => readPlanaBakedV1Files(
      manifestPath: manifestPath,
      geometryPath: geometryPath,
      clipsPath: clipsPath,
      clipIds: ids,
    ),
  );
}

/// [loadPlanaBakedV1]의 본체(동기). 크기 한도는 읽기 전에 본다.
PlanaV1Load readPlanaBakedV1Files({
  required String manifestPath,
  required String geometryPath,
  required String clipsPath,
  required List<String> clipIds,
}) {
  final watch = Stopwatch()..start();
  int length(String path, String name) {
    try {
      return File(path).lengthSync();
    } on FileSystemException {
      throw PlanaFormatException('$name 파일을 읽지 못했습니다');
    }
  }

  Uint8List bytes(String path, String name) {
    try {
      return File(path).readAsBytesSync();
    } on FileSystemException {
      throw PlanaFormatException('$name 파일을 읽지 못했습니다');
    }
  }

  planaV1CheckSizes(
    length(manifestPath, 'manifest'),
    length(geometryPath, 'geometry'),
    length(clipsPath, 'clips'),
  );
  final manifest = bytes(manifestPath, 'manifest');
  final geometry = bytes(geometryPath, 'geometry');
  final clips = bytes(clipsPath, 'clips');
  final bundle = readPlanaBakedV1(
    manifest: manifest,
    geometry: geometry,
    clips: clips,
  );
  final model = bundle.model(clipIds);
  watch.stop();
  var decoded = bundle.cachedBytes;
  for (final clip in model.clips.values) {
    for (final frame in clip.frames) {
      decoded += frame.world.lengthInBytes;
    }
  }
  return PlanaV1Load(
    model: model,
    descriptors: bundle.clips,
    sourcePinId: bundle.sourcePinId,
    readMicros: watch.elapsedMicroseconds,
    fileBytes: manifest.length + geometry.length + clips.length,
    decodedBytes: decoded,
  );
}

Object? _json(Uint8List bytes, String name) {
  try {
    return jsonDecode(const Utf8Decoder().convert(bytes));
  } on FormatException {
    throw PlanaFormatException('$name: JSON이 아닙니다');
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
  if (value is! String || value.isEmpty) {
    throw PlanaFormatException('$where: 문자열이 아닙니다');
  }
  return value;
}

int _int(Object? value, String where) {
  if (value is! int || value < 0) throw PlanaFormatException(where);
  return value;
}

bool _bool(Object? value, String where) {
  if (value is! bool) throw PlanaFormatException(where);
  return value;
}

double _finite(Object? value, String where) {
  if (value is! num || !value.isFinite) {
    throw PlanaFormatException('$where: 유한한 수가 아닙니다');
  }
  return value.toDouble();
}

double _nonNegative(Object? value, String where) {
  final number = _finite(value, where);
  if (number < 0) throw PlanaFormatException('$where: 음수');
  return number;
}

({double start, double end}) _window(Object? value, String where) {
  final pair = _list(value, where);
  if (pair.length != 2) throw PlanaFormatException('$where: 모양');
  final start = _nonNegative(pair[0], where);
  final end = _nonNegative(pair[1], where);
  if (end < start) throw PlanaFormatException('$where: 순서');
  return (start: start, end: end);
}

Float64List _unitRgba(Object? value, String where) {
  final rgba = _list(value, '$where.rgba');
  if (rgba.length != 4) throw PlanaFormatException('$where: RGBA 모양');
  return Float64List.fromList([
    for (final c in rgba)
      () {
        final channel = _finite(c, '$where.rgba');
        if (channel < 0 || channel > 1) {
          throw PlanaFormatException('$where: RGBA 범위');
        }
        return channel;
      }(),
  ]);
}

PlanaV1Kind _kind(Object? value, String where) => switch (value) {
  'pose' => PlanaV1Kind.pose,
  'idle' => PlanaV1Kind.idle,
  'expression' => PlanaV1Kind.expression,
  'blink' => PlanaV1Kind.blink,
  'control' => PlanaV1Kind.control,
  _ => throw PlanaFormatException('$where: 모르는 kind'),
};

PlanaV1Variant _variant(Object? value, String where) {
  for (final variant in PlanaV1Variant.values) {
    if (variant.wire == value) return variant;
  }
  throw PlanaFormatException('$where: 모르는 variant');
}
