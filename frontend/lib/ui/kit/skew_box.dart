// 사선(skewX −10°) 바탕 (FE2-b).
//
// 시안의 세그먼트·토글 칩·단계 태그·필터 버튼은 버튼 상자는 그대로 두고 그 안의 바탕 span만
// `transform: skewX(-10deg)`(가운데 기준)로 기울인다. 그래서 바탕은 상자 밖으로 위·아래 각각
// 높이/tan80/2만큼 삐져나가고, 글자는 기울지 않는다.
// 여기서는 그 바탕을 r5 둥근 평행사변형(Q 곡선)으로 그린다. 테두리는 `box-shadow: inset`처럼
// 바탕 안쪽에만 그린다(path로 자른 2배 두께 stroke).
// IV1: [SkewBox.trimLeft]는 "좌측 트림"(키트 rail과 같은 뜻, 왼쪽 변 수직 · 오른쪽 변 `/`)이다. 수직 변은 기울인 바탕의
// 아래 왼쪽 꼭짓점 x(−높이/tan80/2)에 둔다. 그래서 바탕이 차지하는 아래 변 · 오른쪽 변은 그대로이고 위 왼쪽만 채워진다.
// PL2: [SkewBox.trimRight]는 그 거울인 "우측 트림"(키트 trimRight와 같은 뜻, 오른쪽 변 수직 · 왼쪽 변 `/`)이다. 수직 변은
// 위 오른쪽 꼭짓점 x(너비 + 높이/tan80/2)에 둔다(위 변 · 왼쪽 변은 그대로, 아래 오른쪽만 채워진다).
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../geometry/diagonal_geometry.dart';

/// [size] 상자를 가운데 기준으로 −10° 기울인 둥근 평행사변형. [trimLeft]면 왼쪽 변이, [trimRight]면 오른쪽 변이
/// 수직인 사다리꼴(좌측 · 우측 트림)이다.
Path skewBoxPath(
  Size size, {
  double radius = AppRadii.skew,
  bool trimLeft = false,
  bool trimRight = false,
}) {
  assert(!(trimLeft && trimRight), '좌측 · 우측 트림은 하나만');
  final half = diagonalCutDepth(size.height) / 2;
  return diagonalRoundedPolygon(
    [
      Offset(trimLeft ? -half : half, 0),
      Offset(size.width + half, 0),
      Offset(size.width + (trimRight ? half : -half), size.height),
      Offset(-half, size.height),
    ],
    radius: radius,
    corner: DiagonalCornerStyle.quadratic,
  );
}

/// 사선 바탕 painter. [fill]·[gradient]로 채우고 [border]를 안쪽 [borderWidth]만큼 그린다.
class SkewBoxPainter extends CustomPainter {
  const SkewBoxPainter({
    this.fill,
    this.gradient,
    this.border,
    this.borderWidth = 0,
    this.radius = AppRadii.skew,
    this.trimLeft = false,
    this.trimRight = false,
  });

  final Color? fill;
  final Gradient? gradient;
  final Color? border;
  final double borderWidth;
  final double radius;

  /// 왼쪽 변을 수직으로(좌측 트림, IV1).
  final bool trimLeft;

  /// 오른쪽 변을 수직으로(우측 트림, PL2).
  final bool trimRight;

  @override
  void paint(Canvas canvas, Size size) {
    final path = skewBoxPath(
      size,
      radius: radius,
      trimLeft: trimLeft,
      trimRight: trimRight,
    );
    final gradient = this.gradient;
    final fill = this.fill;
    if (gradient != null) {
      canvas.drawPath(
        path,
        Paint()..shader = gradient.createShader(Offset.zero & size),
      );
    } else if (fill != null) {
      canvas.drawPath(path, Paint()..color = fill);
    }
    final border = this.border;
    if (border != null && borderWidth > 0) {
      canvas.save();
      canvas.clipPath(path);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = borderWidth * 2
          ..color = border,
      );
      canvas.restore();
    }
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(SkewBoxPainter oldDelegate) =>
      oldDelegate.fill != fill ||
      oldDelegate.gradient != gradient ||
      oldDelegate.border != border ||
      oldDelegate.borderWidth != borderWidth ||
      oldDelegate.radius != radius ||
      oldDelegate.trimLeft != trimLeft ||
      oldDelegate.trimRight != trimRight;
}

/// 사선 바탕 위에 [child]를 올린다. 바탕은 상자 밖으로 조금 삐져나간다(시안과 같다).
class SkewBox extends StatelessWidget {
  const SkewBox({
    super.key,
    required this.child,
    this.fill,
    this.gradient,
    this.border,
    this.borderWidth = 0,
    this.radius = AppRadii.skew,
    this.trimLeft = false,
    this.trimRight = false,
  });

  final Widget child;
  final Color? fill;
  final Gradient? gradient;
  final Color? border;
  final double borderWidth;
  final double radius;

  /// 왼쪽 변을 수직으로(좌측 트림, IV1).
  final bool trimLeft;

  /// 오른쪽 변을 수직으로(우측 트림, PL2).
  final bool trimRight;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: SkewBoxPainter(
      fill: fill,
      gradient: gradient,
      border: border,
      borderWidth: borderWidth,
      radius: radius,
      trimLeft: trimLeft,
      trimRight: trimRight,
    ),
    child: child,
  );
}
