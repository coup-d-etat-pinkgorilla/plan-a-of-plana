// 홈 창 선택 패널 연결 파동(ST1 H3, 사용자 피드백 2026-11-02).
//
// 패널에서 창을 연결한 순간 한 번, 원 고리 하나가 패널 가운데에서 바깥으로 퍼지며 사라진다. 길이는 [homeConnectRippleDuration]
// (연결 flash가 사라지는 시간 [AppMotion.connectFlashOut]과 같은 600ms), 색은 앱 파랑 강조 [AppColors.primary], 고리는 패널
// 모양([connectTargetPanelPath])으로 잘린다. 반지름은 [AppMotion.entranceCurve]로 0 → 패널 가운데에서 가장 먼 꼭짓점까지 커지고,
// 굵기는 18 → 3, 불투명도는 .85 → 0으로 줄어든다. 애니메이션 끄기면 홈이 이 위젯을 만들지 않는다. 누르기는 받지 않는다.
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import 'connect_target_panel.dart';

/// 파동 길이.
const homeConnectRippleDuration = AppMotion.connectFlashOut;

/// 패널 위에 얹는 파동([animation] 0 → 1).
class ConnectRipple extends StatelessWidget {
  const ConnectRipple({super.key, required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: animation,
      builder: (context, _) => CustomPaint(
        painter: ConnectRipplePainter(progress: animation.value),
        size: Size.infinite,
      ),
    ),
  );
}

/// 파동 painter. [progress] 0 시작 → 1 끝(다 퍼져 사라짐).
class ConnectRipplePainter extends CustomPainter {
  const ConnectRipplePainter({required this.progress});

  final double progress;

  /// [size] 패널에서 [progress]의 고리 반지름(가운데 기준).
  static double radiusAt(Size size, double progress) =>
      math.sqrt(size.width * size.width + size.height * size.height) /
      2 *
      AppMotion.entranceCurve.transform(progress.clamp(0.0, 1.0).toDouble());

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0).toDouble();
    if (t <= 0 || t >= 1) return;
    canvas.save();
    canvas.clipPath(connectTargetPanelPath(size));
    canvas.drawCircle(
      size.center(Offset.zero),
      radiusAt(size, t),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lerpDouble(18, 3, t)!
        ..color = AppColors.primary.withValues(alpha: 0.85 * (1 - t)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(ConnectRipplePainter oldDelegate) =>
      oldDelegate.progress != progress;
}
