// ⑤ 인식 템플릿 미리보기 PNG(MMB): 메모리로 받은 base64 PNG를 그리기 전에 검증하고, 맞을 때만 보인다.
//
// 그리기 전 확인(하나라도 다르면 그림 대신 "미리보기를 확인할 수 없습니다"와 다른 항목):
// - 응답 `template_id` == 보낸 `preview_id`, 응답 `snapshot_id` == 보낸 snapshot(== 목록 Page snapshot)
// - base64를 푼 바이트의 SHA-256 == 응답 `sha256`
// - PNG 머리(IHDR)에서 읽은 너비 · 높이 == 응답 크기
// - PNG 한도: 파일 1 MiB · 각 변 2048 · 픽셀 1,048,576
// RGBA 픽셀 SHA(`pixel_sha256`)는 대조하지 않는다 — Flutter 디코더의 색 · 감마 변환이 서버(PIL RGBA) 바이트와 같다는 보장이
// 없고, 파일 SHA가 바이트를 이미 묶는다. 값은 사실로만 보인다.
// 의존성 추가 0: SHA-256 · CRC-32 · Adler-32는 이 파일의 순수 Dart다. 파일 · 경로 · URL 읽기 0.
// Mock 미리보기 그림은 [mmMockCheckerPng]가 코드로 만드는 4 × 4 합성 체크무늬뿐이다(실제 게임 픽셀 · 사용자 자료 0).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'mm_parts.dart';

// --- SHA-256 ---------------------------------------------------------------------

const _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, //
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

const _mask = 0xffffffff;

int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & _mask;

/// [data]의 SHA-256(소문자 16진 64자).
String mmSha256Hex(List<int> data) {
  final state = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];
  final length = data.length;
  final padded = Uint8List(((length + 9 + 63) ~/ 64) * 64)
    ..setRange(0, length, data);
  padded[length] = 0x80;
  final view = ByteData.sublistView(padded);
  final bits = length * 8;
  view.setUint32(padded.length - 8, (bits ~/ 0x100000000) & _mask);
  view.setUint32(padded.length - 4, bits & _mask);
  final w = Uint32List(64);
  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final a = w[i - 15];
      final b = w[i - 2];
      final s0 = _rotr(a, 7) ^ _rotr(a, 18) ^ (a >> 3);
      final s1 = _rotr(b, 17) ^ _rotr(b, 19) ^ (b >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & _mask;
    }
    var a = state[0], b = state[1], c = state[2], d = state[3];
    var e = state[4], f = state[5], g = state[6], h = state[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final choose = (e & f) ^ ((~e) & g);
      final temp1 = (h + s1 + choose + _k[i] + w[i]) & _mask;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final majority = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + majority) & _mask;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & _mask;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & _mask;
    }
    state[0] = (state[0] + a) & _mask;
    state[1] = (state[1] + b) & _mask;
    state[2] = (state[2] + c) & _mask;
    state[3] = (state[3] + d) & _mask;
    state[4] = (state[4] + e) & _mask;
    state[5] = (state[5] + f) & _mask;
    state[6] = (state[6] + g) & _mask;
    state[7] = (state[7] + h) & _mask;
  }
  return [
    for (final word in state) word.toRadixString(16).padLeft(8, '0'),
  ].join();
}

// --- PNG 머리 ---------------------------------------------------------------------

const _pngSignature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

/// PNG 머리(IHDR)의 (너비, 높이). PNG가 아니거나 첫 덩어리가 IHDR이 아니면 null.
(int, int)? mmPngSize(Uint8List bytes) {
  if (bytes.length < 24) return null;
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) return null;
  }
  final view = ByteData.sublistView(bytes);
  if (view.getUint32(8) != 13) return null;
  final type = String.fromCharCodes(bytes.sublist(12, 16));
  if (type != 'IHDR') return null;
  return (view.getUint32(16), view.getUint32(20));
}

// --- 검증 ------------------------------------------------------------------------

/// PNG 한도.
const mmPngMaxBytes = 1048576;
const mmPngMaxSide = 2048;
const mmPngMaxPixels = 1048576;

/// 검증 결과: 통과면 [bytes] · 크기, 아니면 [problems](한국어 한 줄씩).
@immutable
class MmPngCheck {
  const MmPngCheck._({
    required this.bytes,
    required this.width,
    required this.height,
    required this.fileSha256,
    required this.problems,
  });

  final Uint8List? bytes;
  final int? width;
  final int? height;

  /// 받은 바이트에서 다시 센 SHA-256(못 풀었으면 null).
  final String? fileSha256;
  final List<String> problems;

  bool get ok => problems.isEmpty && bytes != null;
}

/// 받은 미리보기를 그리기 전에 대조한다(그림이 없는 실패 미리보기는 부르지 않는다).
MmPngCheck mmCheckTemplatePng({
  required String responseTemplateId,
  required String responseSnapshotId,
  required String expectedTemplateId,
  required String expectedSnapshotId,
  required String? pageSnapshotId,
  required String data,
  required String sha256,
  required int width,
  required int height,
}) {
  final problems = <String>[];
  if (responseTemplateId != expectedTemplateId) {
    problems.add(
      '응답 템플릿 id($responseTemplateId)가 고른 템플릿($expectedTemplateId)과 다릅니다',
    );
  }
  if (responseSnapshotId != expectedSnapshotId ||
      (pageSnapshotId != null && pageSnapshotId != expectedSnapshotId)) {
    problems.add('응답 snapshot이 목록 snapshot과 다릅니다');
  }
  Uint8List? bytes;
  try {
    bytes = base64.decode(data);
  } on FormatException {
    problems.add('그림 자료(base64)를 풀지 못했습니다');
  }
  String? fileSha;
  if (bytes != null) {
    if (bytes.length > mmPngMaxBytes) {
      problems.add('파일 ${bytes.length} B가 한도 1 MiB를 넘습니다');
    }
    fileSha = mmSha256Hex(bytes);
    if (fileSha != sha256) {
      problems.add('파일 SHA-256이 응답 값과 다릅니다');
    }
    final size = mmPngSize(bytes);
    if (size == null) {
      problems.add('PNG 머리(IHDR)를 읽지 못했습니다');
    } else {
      final (actualWidth, actualHeight) = size;
      if (actualWidth != width || actualHeight != height) {
        problems.add(
          '그림 크기 $actualWidth × $actualHeight가 응답 크기 $width × $height와 다릅니다',
        );
      }
      if (actualWidth > mmPngMaxSide ||
          actualHeight > mmPngMaxSide ||
          actualWidth * actualHeight > mmPngMaxPixels) {
        problems.add('그림이 한도(각 변 2048 · 픽셀 1,048,576)를 넘습니다');
      }
    }
  }
  if (width > mmPngMaxSide ||
      height > mmPngMaxSide ||
      width * height > mmPngMaxPixels) {
    if (!problems.any((problem) => problem.startsWith('그림이 한도'))) {
      problems.add('응답 크기가 한도(각 변 2048 · 픽셀 1,048,576)를 넘습니다');
    }
  }
  return MmPngCheck._(
    bytes: problems.isEmpty ? bytes : null,
    width: width,
    height: height,
    fileSha256: fileSha,
    problems: List.unmodifiable(problems),
  );
}

// --- 그리기 ------------------------------------------------------------------------

/// 미리보기 배경.
enum MmPngBackground {
  dark('어둡게'),
  light('밝게'),
  checker('체크무늬');

  const MmPngBackground(this.label);

  final String label;
}

/// 확대 배율(픽셀 보간 없음).
const mmPngZooms = [1, 2, 4];

/// Grid decoding is bounded independently of the original PNG/detail view.
const mmThumbnailMaxSide = 256;

int mmThumbnailDecodedBytes(int width, int height) =>
    (width > mmThumbnailMaxSide ? mmThumbnailMaxSide : width) *
    (height > mmThumbnailMaxSide ? mmThumbnailMaxSide : height) *
    4;

/// 검증한 원본은 유지하고 그리드에서는 종횡비를 보존한 작은 디코딩을 사용한다.
class MmTemplateThumbnail extends StatelessWidget {
  const MmTemplateThumbnail({
    super.key,
    required this.bytes,
    required this.label,
  });
  final Uint8List bytes;
  final String label;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: const _CheckerPainter(),
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Image(
        image: ResizeImage(
          MemoryImage(bytes),
          width: mmThumbnailMaxSide,
          height: mmThumbnailMaxSide,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.none,
        isAntiAlias: false,
        semanticLabel: label,
        errorBuilder: (_, error, stack) =>
            const Center(child: Text('그림을 표시할 수 없습니다')),
      ),
    ),
  );
}

class MmTemplateImage extends StatefulWidget {
  const MmTemplateImage({
    super.key,
    required this.bytes,
    required this.width,
    required this.height,
    required this.zoom,
    required this.background,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int zoom;
  final MmPngBackground background;

  @override
  State<MmTemplateImage> createState() => _MmTemplateImageState();
}

class _MmTemplateImageState extends State<MmTemplateImage> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final MmTemplateImage(:bytes, :width, :height, :zoom, :background) = widget;
    final image = SizedBox(
      key: const ValueKey('mm-template-image'),
      width: width * zoom.toDouble(),
      height: height * zoom.toDouble(),
      child: Image.memory(
        bytes,
        width: width * zoom.toDouble(),
        height: height * zoom.toDouble(),
        fit: BoxFit.fill,
        filterQuality: FilterQuality.none,
        isAntiAlias: false,
        gaplessPlayback: true,
      ),
    );
    final Widget backdrop = switch (background) {
      MmPngBackground.dark => ColoredBox(
        color: const Color(0xff0d131c),
        child: image,
      ),
      MmPngBackground.light => ColoredBox(
        color: const Color(0xfff3f5f8),
        child: image,
      ),
      MmPngBackground.checker => CustomPaint(
        painter: const _CheckerPainter(),
        child: image,
      ),
    };
    return Scrollbar(
      controller: _horizontal,
      thumbVisibility: true,
      trackVisibility: true,
      notificationPredicate: (event) => event.metrics.axis == Axis.horizontal,
      child: Scrollbar(
        controller: _vertical,
        thumbVisibility: true,
        trackVisibility: true,
        notificationPredicate: (event) => event.metrics.axis == Axis.vertical,
        child: SingleChildScrollView(
          controller: _horizontal,
          key: const ValueKey('mm-template-image-scroll'),
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            controller: _vertical,
            padding: const EdgeInsets.only(right: 14, bottom: 14),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: MmColors.sectionLine),
              ),
              child: backdrop,
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckerPainter extends CustomPainter {
  const _CheckerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const cell = 8.0;
    final light = Paint()..color = const Color(0xffcfd6de);
    final dark = Paint()..color = const Color(0xff8e99a6);
    for (var y = 0.0; y < size.height; y += cell) {
      for (var x = 0.0; x < size.width; x += cell) {
        final even = ((x / cell).floor() + (y / cell).floor()).isEven;
        canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), even ? light : dark);
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerPainter oldDelegate) => false;
}

// --- Mock 합성 그림 ----------------------------------------------------------------

final _crcTable = List<int>.generate(256, (index) {
  var value = index;
  for (var bit = 0; bit < 8; bit++) {
    value = (value & 1) != 0 ? 0xedb88320 ^ (value >> 1) : value >> 1;
  }
  return value;
});

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >> 8);
  }
  return crc ^ 0xffffffff;
}

int _adler32(List<int> bytes) {
  var a = 1, b = 0;
  for (final byte in bytes) {
    a = (a + byte) % 65521;
    b = (b + a) % 65521;
  }
  return (b << 16) | a;
}

List<int> _u32(int value) => [
  (value >> 24) & 0xff,
  (value >> 16) & 0xff,
  (value >> 8) & 0xff,
  value & 0xff,
];

List<int> _chunk(String type, List<int> data) {
  final body = [...ascii.encode(type), ...data];
  return [..._u32(data.length), ...body, ..._u32(_crc32(body))];
}

/// 코드로 만든 4 × 4 RGBA 체크무늬 PNG(분홍 · 남색, 무압축 deflate). Mock 미리보기 전용.
({String base64, String sha256, String pixelSha256, int width, int height})
mmMockCheckerPng() {
  const size = 4;
  const pink = [242, 179, 239, 255];
  const navy = [40, 52, 66, 255];
  final pixels = <int>[];
  final raw = <int>[];
  for (var y = 0; y < size; y++) {
    raw.add(0);
    for (var x = 0; x < size; x++) {
      final color = (x + y).isEven ? pink : navy;
      pixels.addAll(color);
      raw.addAll(color);
    }
  }
  final zlib = [
    0x78, 0x01, // zlib 머리
    0x01, // 마지막 · 무압축 블록
    raw.length & 0xff,
    (raw.length >> 8) & 0xff,
    ~raw.length & 0xff,
    (~raw.length >> 8) & 0xff,
    ...raw,
    ..._u32(_adler32(raw)),
  ];
  final png = Uint8List.fromList([
    ..._pngSignature,
    ..._chunk('IHDR', [..._u32(size), ..._u32(size), 8, 6, 0, 0, 0]),
    ..._chunk('IDAT', zlib),
    ..._chunk('IEND', const []),
  ]);
  return (
    base64: base64.encode(png),
    sha256: mmSha256Hex(png),
    pixelSha256: mmSha256Hex(pixels),
    width: size,
    height: size,
  );
}
