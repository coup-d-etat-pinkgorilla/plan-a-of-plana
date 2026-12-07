// R-13 2단계(사용자 결정 2026-11-24 ④): 시험은 게임 그림 대신 합성 그림을 쓴다. 게임 그림 키마다 단색 PNG를 돌려준다 — 그림이
// "있는" 화면의 배치 · 디코드 크기를 보는 시험용이다. 출처 확인 대상 · 그 밖 자산은 번들 출처가 읽는다.
// - [SyntheticGameArtImage]는 어느 키를 그렸는지 남긴다([gameArtKeyOf]) — 예전 `AssetImage.assetName` 확인 자리.
// - 크기는 키마다 정할 수 있다(기본 1×1). 실제 원본 크기에 기대는 시험(예: 초상 252 px)은 그 크기를 준다.
import 'dart:convert';
import 'dart:io' show ZLibEncoder;
import 'dart:typed_data';

import 'package:ba_planner_v7/ui/kit/code_plate.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:flutter/widgets.dart';

/// [width]×[height] 단색 RGBA PNG(시험용 — 압축은 zlib 기본).
Uint8List syntheticPng(int width, int height, {int argb = 0xff6a7f96}) {
  final raw = BytesBuilder();
  final pixel = [
    (argb >> 16) & 0xff,
    (argb >> 8) & 0xff,
    argb & 0xff,
    (argb >> 24) & 0xff,
  ];
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    for (var x = 0; x < width; x++) {
      raw.add(pixel);
    }
  }
  final out = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  void chunk(String type, List<int> data) {
    final typed = [...ascii.encode(type), ...data];
    out
      ..add(_u32(data.length))
      ..add(typed)
      ..add(_u32(_crc32(typed)));
  }

  chunk('IHDR', [..._u32(width), ..._u32(height), 8, 6, 0, 0, 0]);
  chunk('IDAT', ZLibEncoder().convert(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

List<int> _u32(int value) => [
  (value >> 24) & 0xff,
  (value >> 16) & 0xff,
  (value >> 8) & 0xff,
  value & 0xff,
];

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> bytes) {
  var c = 0xffffffff;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xff] ^ (c >> 8);
  }
  return c ^ 0xffffffff;
}

final _pngCache = <(int, int), Uint8List>{};

/// 어느 그림 키의 합성 그림인지 남기는 [MemoryImage].
class SyntheticGameArtImage extends MemoryImage {
  SyntheticGameArtImage(this.key, Size size)
    : super(
        _pngCache.putIfAbsent((
          size.width.round(),
          size.height.round(),
        ), () => syntheticPng(size.width.round(), size.height.round())),
      );

  final String key;

  @override
  bool operator ==(Object other) =>
      other is SyntheticGameArtImage && other.key == key && super == other;

  @override
  int get hashCode => Object.hash(key, super.hashCode);
}

/// 게임 그림 키 → 합성 PNG(키마다 크기를 줄 수 있다).
class SyntheticGameArtSource extends GameArtSource {
  const SyntheticGameArtSource({this.sizes = const {}});

  final Map<String, Size> sizes;

  @override
  ImageProvider? resolve(String key) =>
      gameArtKindOf(key) == GameArtKind.gameArt
      ? SyntheticGameArtImage(key, sizes[key] ?? const Size(1, 1))
      : null;
}

/// 합성 그림 → 번들(출처 확인 대상 · 그 밖 자산) 출처.
const syntheticGameArt = ChainedGameArtSource([
  SyntheticGameArtSource(),
  GameArtScope.fallback,
]);

/// [child]를 합성 그림 출처 아래에 둔다(키마다 크기를 주려면 [sizes]).
Widget withSyntheticGameArt(
  Widget child, {
  Map<String, Size> sizes = const {},
}) => GameArtScope(
  source: sizes.isEmpty
      ? syntheticGameArt
      : ChainedGameArtSource([
          SyntheticGameArtSource(sizes: sizes),
          GameArtScope.fallback,
        ]),
  child: child,
);

/// 그림 공급자가 그리는 키(번들 `AssetImage` 이름 또는 합성 그림 키, 그 밖은 null).
String? gameArtKeyOf(ImageProvider provider) => switch (provider) {
  SyntheticGameArtImage(:final key) => key,
  CodePlateImage(:final key) => key,
  AssetImage(:final assetName) => assetName,
  _ => null,
};
