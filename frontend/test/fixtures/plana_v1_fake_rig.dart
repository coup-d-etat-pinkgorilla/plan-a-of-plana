// X2Z: 가짜 rig로 만든 프라나 구운 v1 세 파일(manifest · geometry · clips.bin). 게임 자료 파생물 0 — 모든 값은 여기서 만든다.
// 인코더는 계약(contracts/plana-baked-v1.md) 그대로: 값 × 1e9 정수, 기준 클립 같은 프레임 빼기 → 앞 프레임과의 시간 차분 →
// zigzag + 1 token · 0 run · base128 varint. 시험이 stream · manifest · 바이트를 바꿔 거부 조건을 만든다.
import 'dart:convert';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/ui/plana/plana_baked_v1.dart';

/// 가짜 rig: bone 2(root · arm), slot 2(body normal · glow additive), mesh 3(body 비가중 · body_alt · glow 가중).
const fakeV1BoneCount = 2;
const fakeV1Frames = 5;
const fakeV1Fps = 30;

Map<String, Object?> fakeV1Geometry() => {
  'bones': [
    {'name': 'root', 'parent': null},
    {'name': 'arm', 'parent': 0},
  ],
  'slots': [
    {
      'name': 'body',
      'bone': 1,
      'setup_order': 0,
      'blend': 'normal',
      'setup_attachment': 'body',
      'color': [1.0, 1.0, 1.0, 1.0],
    },
    {
      'name': 'glow',
      'bone': 0,
      'setup_order': 1,
      'blend': 'additive',
      'setup_attachment': 'glow',
      'color': [1.0, 1.0, 1.0, 1.0],
    },
  ],
  'meshes': [
    {
      'id': 0,
      'name': 'body',
      'slot': 0,
      'attachment': 'body',
      'weighted': false,
      'vertices': [
        [0.0, 0.0],
        [10.0, 0.0],
        [10.0, 20.0],
      ],
      'uv': [0.0, 0.0, 0.5, 0.0, 0.5, 0.5],
      'triangles': [0, 1, 2],
      'color': [1.0, 1.0, 1.0, 1.0],
    },
    {
      'id': 1,
      'name': 'body_alt',
      'slot': 0,
      'attachment': 'body_alt',
      'weighted': false,
      'vertices': [
        [0.0, 0.0],
        [5.0, 0.0],
        [5.0, 5.0],
      ],
      'uv': [0.5, 0.5, 1.0, 0.5, 1.0, 1.0],
      'triangles': [0, 1, 2],
      'color': [1.0, 1.0, 1.0, 1.0],
    },
    {
      'id': 2,
      'name': 'glow',
      'slot': 1,
      'attachment': 'glow',
      'weighted': true,
      'vertices': [
        [
          [0, 1.0, 1.0, 0.5],
          [1, 2.0, 0.0, 0.5],
        ],
        [
          [1, 3.0, 3.0, 1.0],
        ],
        [
          [0, 0.0, 4.0, 1.0],
        ],
      ],
      'uv': [0.0, 0.5, 0.5, 0.5, 0.0, 1.0],
      'triangles': [0, 1, 2],
      'color': [1.0, 0.5, 0.5, 1.0],
    },
  ],
  'atlas': {
    'page': {
      'file': 'texture.png',
      'size': [4, 4],
    },
  },
};

const fakeV1Source = {
  'skel_sha256':
      'ba9b521330b6f4d81ae866480a628add631243945d70c2ad1135b7848c8a1874',
  'atlas_text_sha256':
      '375074d782a110f619407c3ada287c1c07471d6b87610d745a5c49f5a0eb93ff',
  'texture_raw_sha256':
      '0971136ef29c4fd5445ac72fb34cb47cf88dba3b8cd2d483dfbbc1150a789061',
  'texture_width': 4,
  'texture_height': 4,
  'texture_format': 4,
  'texture_raw_bytes': 64,
  'mip_count': 1,
};

/// 클립 하나의 원래 world 값(프레임 → bone → 6성분)과 slot 프레임.
class FakeV1Clip {
  FakeV1Clip({
    required this.id,
    required this.kind,
    required this.variant,
    required this.sourceClip,
    required this.base,
    required this.repeat,
    required this.playFrames,
    required this.world,
    required this.slots,
    this.defaultEnabled = true,
    this.blinkWindow,
  });

  final String id;
  final String kind;
  final String variant;
  final String sourceClip;
  final String? base;
  final bool repeat;
  final int playFrames;

  /// [fakeV1Frames] × [fakeV1BoneCount] × 6.
  final List<double> world;
  final List<List<Map<String, Object?>>> slots;
  final bool defaultEnabled;
  final List<double>? blinkWindow;
}

List<double> _idleWorld(int frame) => [
  1, 0, frame * 0.5, 0, 1, 0, //
  1, 0, 1, 0, 1, frame * 0.25,
];

List<double> fakeV1World(String id, int frame) {
  final idle = _idleWorld(frame);
  return switch (id) {
    'src:Idle_01' => idle,
    // 표정 bank: idle 위에 bone 1을 작은 값만큼 옮긴다(9자리 소수 — 정수화 왕복 확인).
    'hold:00' => [...idle.take(6), 1, 0, 1.123456789, 0, 1, frame * 0.25 + 2],
    'hold:01' => [...idle.take(6), 0.5, -0.25, 1, 0.25, 0.5, -3.000000001],
    'blink:00' => [...idle.take(6), 1, 0, 1.123456789, 0, 1, frame * 0.25 + 2],
    'src:00' => [...idle.take(6), 1, 0, 1.0 + frame, 0, 1, frame * 0.25],
    _ => idle,
  };
}

List<List<Map<String, Object?>>> _slots({String alt = 'body'}) => [
  [
    {
      'slot': 0,
      'attachment': 'body',
      'rgba': [1.0, 1.0, 1.0, 1.0],
    },
    {
      'slot': 1,
      'attachment': 'glow',
      'rgba': [1.0, 1.0, 1.0, 0.5],
    },
  ],
  [],
  [
    {
      'slot': 0,
      'attachment': alt,
      'rgba': [1.0, 1.0, 1.0, 1.0],
    },
  ],
  [],
  [],
];

List<FakeV1Clip> fakeV1Clips() => [
  for (final (id, kind, variant, source, base, repeat, play, alt) in [
    ('src:Idle_01', 'idle', 'authored', 'Idle_01', null, true, 4, 'body'),
    ('src:00', 'expression', 'authored', '00', 'src:Idle_01', false, 2, 'body'),
    ('hold:00', 'expression', 'hold', '00', 'src:Idle_01', true, 4, 'body_alt'),
    ('hold:01', 'expression', 'hold', '01', 'src:Idle_01', true, 4, 'body'),
    (
      'blink:00',
      'expression',
      'hold_blink',
      '00',
      'src:Idle_01',
      true,
      4,
      'body',
    ),
  ])
    FakeV1Clip(
      id: id,
      kind: kind,
      variant: variant,
      sourceClip: source,
      base: base,
      repeat: repeat,
      playFrames: play,
      world: [for (var f = 0; f < fakeV1Frames; f++) ...fakeV1World(id, f)],
      slots: _slots(alt: alt),
      defaultEnabled: variant != 'hold_blink',
      blinkWindow: variant == 'hold_blink' ? [0.03, 0.06] : null,
    ),
];

int fakeV1Quantize(double value) => (value * 1000000000).round();

/// 부호 있는 차분 목록 → token stream(0 run 포함).
List<int> fakeV1EncodeDeltas(List<int> deltas) {
  final out = <int>[];
  void uint(int value) {
    var v = value;
    while (v >= 0x80) {
      out.add((v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.add(v);
  }

  var zeros = 0;
  void flush() {
    if (zeros == 0) return;
    uint(0);
    uint(zeros);
    zeros = 0;
  }

  for (final delta in deltas) {
    if (delta == 0) {
      zeros++;
      continue;
    }
    flush();
    final zigzag = delta >= 0 ? delta * 2 : -delta * 2 - 1;
    uint(zigzag + 1);
  }
  flush();
  return out;
}

/// 원래 world 값 → 행렬 stream(기준 빼기 → 시간 차분 → token).
List<int> fakeV1MatrixStream(FakeV1Clip clip, FakeV1Clip? base) {
  final width = fakeV1BoneCount * 6;
  final residual = [
    for (var i = 0; i < clip.world.length; i++)
      fakeV1Quantize(clip.world[i]) -
          (base == null ? 0 : fakeV1Quantize(base.world[i])),
  ];
  final deltas = [
    for (var i = 0; i < residual.length; i++)
      i < width ? residual[i] : residual[i] - residual[i - width],
  ];
  return fakeV1EncodeDeltas(deltas);
}

/// 세 파일. [streams] · [slotJson] · [chunkOverride]로 clip별 내용을, [editManifest]로 manifest를, [editClips]로 최종
/// clips.bin을 바꿀 수 있다. 파일 pin · chunk SHA는 [keepPins]가 아니면 바뀐 바이트로 다시 계산한다.
class FakeV1Bundle {
  FakeV1Bundle({
    Map<String, List<int>> streams = const {},
    Map<String, String> slotJson = const {},
    void Function(Map<String, Object?> manifest)? editManifest,
    void Function(Map<String, Object?> geometry)? editGeometry,
    Uint8List Function(Uint8List clips)? editClips,
    bool keepChunkSha = false,
  }) {
    final clips = fakeV1Clips();
    final byId = {for (final clip in clips) clip.id: clip};
    final geometryJson = fakeV1Geometry();
    editGeometry?.call(geometryJson);
    geometry = Uint8List.fromList(utf8.encode(jsonEncode(geometryJson)));
    final binary = BytesBuilder()..add(planaV1Magic);
    final descriptors = <String, Object?>{};
    for (final clip in clips) {
      final stream =
          streams[clip.id] ??
          fakeV1MatrixStream(clip, clip.base == null ? null : byId[clip.base]);
      final slots = utf8.encode(slotJson[clip.id] ?? jsonEncode(clip.slots));
      final header = ByteData(8)
        ..setUint32(0, stream.length, Endian.little)
        ..setUint32(4, slots.length, Endian.little);
      final chunk = Uint8List.fromList([
        ...header.buffer.asUint8List(),
        ...stream,
        ...slots,
      ]);
      descriptors[clip.id] = {
        'base': clip.base,
        'blink_window': clip.blinkWindow,
        'bone_count': fakeV1BoneCount,
        'bytes': chunk.length,
        'default_enabled': clip.defaultEnabled,
        'duration': (fakeV1Frames - 1) / fakeV1Fps,
        'fps': fakeV1Fps,
        'frame_count': fakeV1Frames,
        'idle_overlay': clip.base != null,
        'kind': clip.kind,
        'offset': binary.length,
        'one_shot': !clip.repeat,
        'phase_policy': clip.repeat ? 'shared_idle' : 'authored_preview',
        'play_duration': clip.playFrames / fakeV1Fps,
        'repeat': clip.repeat,
        'sha256': keepChunkSha ? 'f' * 64 : sha256Hex(chunk),
        'source_clip': clip.sourceClip,
        'source_duration': clip.playFrames / fakeV1Fps,
        'variant': clip.variant,
      };
      binary.add(chunk);
    }
    var clipsBytes = binary.toBytes();
    if (editClips != null) clipsBytes = editClips(clipsBytes);
    this.clips = clipsBytes;
    final manifestJson = <String, Object?>{
      'actor': 'np0035',
      'clips': descriptors,
      'coordinate_system': {'matrix': 'a,b,tx,c,d,ty', 'world': 'y-up'},
      'files': {
        'clips.bin': {
          'bytes': clipsBytes.length,
          'sha256': sha256Hex(clipsBytes),
        },
        'geometry.json': {
          'bytes': geometry.length,
          'sha256': sha256Hex(geometry),
        },
      },
      'format': 'ba-plana-baked',
      'format_version': 1,
      'matrix_encoding': planaV1MatrixEncoding,
      'quantization_scale': planaV1QuantizationScale,
      'source': {...fakeV1Source},
      'source_clips': ['Idle_01', '00'],
      'source_pin_id': planaSourcePinDigest(fakeV1Source),
    };
    editManifest?.call(manifestJson);
    manifest = Uint8List.fromList(utf8.encode(jsonEncode(manifestJson)));
  }

  late final Uint8List manifest;
  late final Uint8List geometry;
  late final Uint8List clips;

  PlanaV1Bundle read() =>
      readPlanaBakedV1(manifest: manifest, geometry: geometry, clips: clips);
}
