// R-BUNDLE-15(사용자 결정 2026-11-24 20:40): 정사각 배경 7장(아이템 칸 3 · 인연 초상 판 3 · 카드 판 1)을 번들 그림 대신
// 코드로 그린 판으로 바꾼다. 그림 키는 그대로 두고 [BundledGameArtSource]가 이 판을 돌려준다 — 호출처 · 맞춤 디코드 ·
// 가장자리 자르기는 바뀌지 않는다. 판은 앱 카드와 같은 80° 평행사변형(둥근 모서리)에 흰 테두리, 위 색 → 아래 흰색 번짐,
// 옅은 삼각 무늬다. 크기는 예전 그림과 같은 252×204.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../geometry/diagonal_geometry.dart';

/// 판 색.
enum CodePlateTone {
  /// 기본(회청).
  plain(Color(0xffc4d4df), Color(0xffe7eff2)),

  /// 파랑(티어 1 · 인연 낮음).
  blue(Color(0xff96cefd), Color(0xffd5e7fc)),

  /// 보라.
  purple(Color(0xffb48cff), Color(0xffd3d2ff)),

  /// 노랑.
  yellow(Color(0xfff6e362), Color(0xfff3db96)),

  /// 분홍(R-69 애용품 칸). 원천 `Card_Item_Bg_C`에서 MMC가 잰 색(11-30 ⑭ cf-r69-colour): 위 1/3 평균 `#FBD8DE` ·
  /// 전체 평균 `#FCE4E8` — 아래로 갈수록 흰색(원천 아래 1/3 평균 `#FEF7F8`).
  pink(Color(0xfffbd8de), Color(0xfffce4e8));

  const CodePlateTone(this.top, this.middle);

  /// 위쪽 색.
  final Color top;

  /// 가운데 색(아래로 갈수록 흰색).
  final Color middle;
}

/// 판으로 그리는 그림 키 8개 → 색(R-69: 애용품 분홍 판을 더했다 — 만든 그림이 없거나 깨지면 이 판).
const codePlateKeys = <String, CodePlateTone>{
  'assets/item_backgrounds/square.png': CodePlateTone.plain,
  'assets/item_backgrounds/square_purple.png': CodePlateTone.purple,
  'assets/item_backgrounds/square_yellow.png': CodePlateTone.yellow,
  'assets/student_bond_backgrounds/square_blue.png': CodePlateTone.blue,
  'assets/student_bond_backgrounds/square_purple.png': CodePlateTone.purple,
  'assets/student_bond_backgrounds/square_yellow.png': CodePlateTone.yellow,
  'assets/studio_features/square.png': CodePlateTone.plain,
  'assets/item_backgrounds/square_pink.png': CodePlateTone.pink,
};

/// 판 크기(예전 그림과 같다 — 맞춤 디코드 · 가장자리 자르기 비율이 그대로 맞는다).
const codePlateSize = Size(252, 204);

/// 판 바깥 모양(80° 평행사변형, 둥근 모서리).
Path codePlateOutline(Rect rect) {
  final depth = math.min(rect.width * 0.25, diagonalCutDepth(rect.height));
  final radius = math.min(14.0, rect.shortestSide * 0.08);
  final points = [
    Offset(rect.left + depth, rect.top),
    Offset(rect.right, rect.top),
    Offset(rect.right - depth, rect.bottom),
    Offset(rect.left, rect.bottom),
  ];
  final path = Path();
  for (var i = 0; i < points.length; i++) {
    final previous = points[(i + points.length - 1) % points.length];
    final current = points[i];
    final next = points[(i + 1) % points.length];
    final into = _toward(current, previous, radius);
    final out = _toward(current, next, radius);
    if (i == 0) {
      path.moveTo(into.dx, into.dy);
    } else {
      path.lineTo(into.dx, into.dy);
    }
    path.quadraticBezierTo(current.dx, current.dy, out.dx, out.dy);
  }
  return path..close();
}

Offset _toward(Offset from, Offset to, double distance) {
  final delta = to - from;
  final length = delta.distance;
  if (length == 0) return from;
  return from + delta * (math.min(distance, length / 2) / length);
}

/// [size] 크기로 판 하나를 그린다.
void paintCodePlate(Canvas canvas, Size size, CodePlateTone tone) {
  final outer = Offset.zero & size;
  canvas.drawPath(
    codePlateOutline(outer),
    Paint()
      ..isAntiAlias = true
      ..color = const Color(0xffffffff),
  );
  final border = size.shortestSide * 0.02;
  final inner = codePlateOutline(outer.deflate(border));
  canvas.save();
  canvas.clipPath(inner, doAntiAlias: true);
  canvas.drawRect(
    outer,
    Paint()
      ..shader = ui.Gradient.linear(
        outer.topCenter,
        outer.bottomCenter,
        [tone.top, tone.middle, const Color(0xffffffff)],
        const [0, 0.5, 0.92],
      ),
  );
  // 옅은 삼각 무늬(위쪽 절반에만, 흰색 반투명).
  final side = size.width / 4;
  final height = side * math.sqrt(3) / 2;
  final light = Paint()
    ..isAntiAlias = true
    ..color = const Color(0x2effffff);
  final shade = Paint()
    ..isAntiAlias = true
    ..color = const Color(0x14000000);
  for (var row = 0; row * height < size.height * 0.6; row++) {
    final top = row * height;
    for (var column = -1; column * side < size.width + side; column++) {
      final left = column * side + (row.isOdd ? side / 2 : 0);
      final up = Path()
        ..moveTo(left, top + height)
        ..lineTo(left + side / 2, top)
        ..lineTo(left + side, top + height)
        ..close();
      canvas.drawPath(up, (row + column).isEven ? light : shade);
    }
  }
  canvas.restore();
}

/// 판 그림(같은 색이면 같은 캐시 항목). [key]는 이 판을 부른 그림 키다(시험 · 진단용, 같음 비교에는 쓰지 않는다).
@immutable
class CodePlateImage extends ImageProvider<CodePlateImage> {
  const CodePlateImage(this.tone, {this.key = ''});

  final CodePlateTone tone;
  final String key;

  @override
  Future<CodePlateImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CodePlateImage>(this);

  @override
  ImageStreamCompleter loadImage(
    CodePlateImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture<ImageInfo>(ImageInfo(image: renderCodePlate(key.tone))),
  );

  @override
  bool operator ==(Object other) =>
      other is CodePlateImage && other.tone == tone;

  @override
  int get hashCode => tone.hashCode;

  @override
  String toString() => 'CodePlateImage(${tone.name}, $key)';
}

/// 판 한 장을 [codePlateSize] 그림으로 만든다(받은 쪽이 dispose한다).
ui.Image renderCodePlate(CodePlateTone tone) {
  final recorder = ui.PictureRecorder();
  paintCodePlate(Canvas(recorder), codePlateSize, tone);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(
    codePlateSize.width.round(),
    codePlateSize.height.round(),
  );
  picture.dispose();
  return image;
}

/// [key]가 판이면 그 그림, 아니면 null.
CodePlateImage? codePlateImageFor(String key) {
  final tone = codePlateKeys[key];
  return tone == null ? null : CodePlateImage(tone, key: key);
}
