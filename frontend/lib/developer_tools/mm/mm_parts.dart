// 메타데이터 관리 도구 부품(MM1, 시안 W-MM-Parts). 키트(`ui/kit`)는 바꾸지 않고 공개 API로만 감싼다.
//
// - 상태 배지 5종 [MmBadge](정상 초록 원 · 경고 노랑 삼각 · 막힘 빨강 사각 · 모름 회색 점선 원 '—' · 수동 하늘 점선 테두리),
//   작은 배지 · 아이콘만 · 수 붙임. 모든 점검 줄이 이 문법을 쓴다.
// - 출처 칩 [MmSourceChip](저장소 kind · 버전 / 수동 / 생성 / 출처 없음 / 확인되지 않음), 전 → 후 차이 [MmDiffCell],
//   완결성 점 묶음 [MmCompletenessDots], 판정 칩 8종 [MmVerdictChip](게임 폴더 연결, MM2가 쓴다),
//   가림 표시 [MmMasked](값을 받지 않는다 — "설정됨 / 없음"만), 촘촘한 표 [MmTable](고정 머리 32 · 행 30~34 · 고름 · 경고 ·
//   막힘 · 흐림, 좁으면 열을 뺀다), 빈 표 [MmEmptyTable], 섹션 틀 [MmSection], 점검 줄 [MmCheckRow].
// 치수는 시안 2560×1392 정적 CSS에서 잰 값이다. 개발자 도구는 golden 범위 밖이다.
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../ui/kit/buttons.dart';
import '../../ui/geometry/diagonal_geometry.dart';
import '../../ui/kit/diagonal_scrollbar.dart';
import '../../ui/kit/game_image.dart';
import '../../ui/kit/hatch.dart';
import '../../ui/kit/info_popover.dart';

/// 시안 색(키트 토큰에 없는 것만).
abstract final class MmColors {
  static const okText = Color(0xff7fe3bd);
  static const warnText = Color(0xffffd08a);
  static const blockedText = Color(0xffffa0a8);
  static const manualText = Color(0xffa8e0ff);
  static const cellText = Color(0xffdce6ef);
  static const sourceText = Color(0xffb6c6d6);
  static const generatedText = Color(0xffd9b0db);
  static const oldText = Color(0xff8a9aab);
  static const groupText = Color(0xff7d8fa1);
  static const section = Color.fromRGBO(29, 42, 58, 0.78);
  static const sectionLine = Color.fromRGBO(56, 81, 107, 0.45);
  static const table = Color.fromRGBO(12, 19, 28, 0.55);
  static const tableHead = Color(0xff13202d);
  static const rowLine = Color.fromRGBO(56, 81, 107, 0.32);
  static const tile = Color.fromRGBO(12, 19, 28, 0.5);
  static const tileLine = Color.fromRGBO(56, 81, 107, 0.5);
  static const selected = Color.fromRGBO(52, 36, 58, 0.92);
  static const field = Color.fromRGBO(10, 16, 24, 0.7);
}

const mmBodyStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.popoverBodySize,
  height: 1.35,
  fontWeight: AppType.medium,
  color: MmColors.cellText,
);

const mmStrongStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.popoverBodySize,
  height: 1.35,
  fontWeight: AppType.semiBold,
  color: AppColors.text,
);

const mmMutedStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.bodySmallSize,
  height: 1.35,
  fontWeight: AppType.medium,
  color: AppColors.textMuted,
);

const mmCapStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.captionSize,
  height: 1.3,
  fontWeight: AppType.semiBold,
  color: AppColors.textMuted,
);

/// id · 버전 같은 고유 식별자(고정폭).
const mmMonoStyle = TextStyle(
  fontFamily: 'Consolas',
  fontFamilyFallback: ['D2Coding', ...AppFonts.fallback],
  fontSize: AppType.bodySmallSize,
  height: 1.35,
  color: Color(0xffd6e4f0),
);

const mmDisplayStyle = TextStyle(
  fontFamily: AppFonts.display,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.panelTitleSize,
  height: 1.2,
  fontWeight: AppType.medium,
  color: AppColors.text,
);

/// 좁은 표 칸의 칩 · 배지: 칸보다 넓으면 줄인다(키트 칩은 말줄임이 없다).
Widget mmFit(Widget child) => FittedBox(
  fit: BoxFit.scaleDown,
  alignment: Alignment.centerLeft,
  child: child,
);

/// 한 줄 글자(말줄임).
Widget mmText(String text, {TextStyle style = mmBodyStyle, Key? key}) =>
    Tooltip(
      message: text,
      child: Text(
        text,
        key: key,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
        style: style,
      ),
    );

// --- 상태 배지 ------------------------------------------------------------------

/// 상태 배지 5종.
enum MmBadgeKind {
  ok('정상'),
  warn('경고'),
  blocked('막힘'),
  unknown('모름'),
  manual('수동');

  const MmBadgeKind(this.label);

  final String label;

  Color get foreground => switch (this) {
    ok => MmColors.okText,
    warn => MmColors.warnText,
    blocked => MmColors.blockedText,
    unknown => AppColors.textMuted,
    manual => MmColors.manualText,
  };

  Color get iconColor => switch (this) {
    ok => AppColors.success,
    warn => AppColors.warning,
    blocked => AppColors.danger,
    unknown => AppColors.textMuted,
    manual => MmColors.manualText,
  };

  Color get background => switch (this) {
    ok => const Color.fromRGBO(88, 214, 167, 0.14),
    warn => const Color.fromRGBO(255, 198, 109, 0.15),
    blocked => const Color.fromRGBO(255, 126, 138, 0.17),
    unknown => const Color.fromRGBO(158, 176, 194, 0.12),
    manual => const Color.fromRGBO(113, 199, 244, 0.06),
  };

  /// 섞인 상태의 대표(막힘 > 경고 > 모름 > 수동 > 정상).
  static MmBadgeKind worst(Iterable<MmBadgeKind> kinds) {
    var result = ok;
    for (final kind in kinds) {
      if (kind._rank > result._rank) result = kind;
    }
    return result;
  }

  int get _rank => switch (this) {
    ok => 0,
    manual => 1,
    unknown => 2,
    warn => 3,
    blocked => 4,
  };
}

/// 배지 앞 모양(색과 모양이 함께 바뀐다).
class MmBadgeGlyph extends StatelessWidget {
  const MmBadgeGlyph(this.kind, {super.key, this.size = 12});

  final MmBadgeKind kind;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _GlyphPainter(kind)),
  );
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.kind);

  final MmBadgeKind kind;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final color = kind.iconColor;
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, s / 9)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dark = Paint()
      ..color = const Color(0xff0b111a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.3, s / 8)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final c = Offset(s / 2, s / 2);
    switch (kind) {
      case MmBadgeKind.ok:
        canvas.drawCircle(c, s / 2, fill);
        canvas.drawPath(
          Path()
            ..moveTo(s * 0.28, s * 0.52)
            ..lineTo(s * 0.44, s * 0.68)
            ..lineTo(s * 0.73, s * 0.36),
          dark,
        );
      case MmBadgeKind.warn:
        canvas.drawPath(
          Path()
            ..moveTo(s / 2, s * 0.04)
            ..lineTo(s * 0.98, s * 0.92)
            ..lineTo(s * 0.02, s * 0.92)
            ..close(),
          fill,
        );
        canvas.drawLine(Offset(s / 2, s * 0.38), Offset(s / 2, s * 0.6), dark);
        canvas.drawLine(Offset(s / 2, s * 0.76), Offset(s / 2, s * 0.77), dark);
      case MmBadgeKind.blocked:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Offset.zero & Size(s, s),
            Radius.circular(s * 0.18),
          ),
          fill,
        );
        canvas.drawLine(
          Offset(s * 0.3, s * 0.3),
          Offset(s * 0.7, s * 0.7),
          dark,
        );
        canvas.drawLine(
          Offset(s * 0.7, s * 0.3),
          Offset(s * 0.3, s * 0.7),
          dark,
        );
      case MmBadgeKind.unknown:
        const dashes = 10;
        for (var i = 0; i < dashes; i++) {
          final start = i * 2 * math.pi / dashes;
          canvas.drawArc(
            Rect.fromCircle(center: c, radius: s / 2 - line.strokeWidth / 2),
            start,
            math.pi / dashes,
            false,
            line,
          );
        }
        canvas.drawLine(Offset(s * 0.34, s / 2), Offset(s * 0.66, s / 2), line);
      case MmBadgeKind.manual:
        canvas.drawPath(
          Path()
            ..moveTo(s * 0.18, s * 0.82)
            ..lineTo(s * 0.24, s * 0.6)
            ..lineTo(s * 0.68, s * 0.16)
            ..lineTo(s * 0.86, s * 0.34)
            ..lineTo(s * 0.42, s * 0.78)
            ..close(),
          line,
        );
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter oldDelegate) => oldDelegate.kind != kind;
}

/// 상태 배지(`.bg` 24 · 12/700, `.bg.sm` 20 · 11). [label]이 없으면 상태 이름, [count]가 있으면 "막힘 2" 꼴.
class MmBadge extends StatelessWidget {
  const MmBadge(
    this.kind, {
    super.key,
    this.label,
    this.count,
    this.small = false,
  });

  final MmBadgeKind kind;
  final String? label;
  final int? count;
  final bool small;

  String get text {
    final base = label ?? kind.label;
    final count = this.count;
    return count == null ? base : '$base $count';
  }

  @override
  Widget build(BuildContext context) {
    final height = small ? 20.0 : 24.0;
    final decoration = kind == MmBadgeKind.manual
        ? BoxDecoration(
            color: kind.background,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: const Color.fromRGBO(168, 224, 255, 0.6),
              // 시안은 점선 테두리다. Flutter 기본 테두리에 점선이 없어 얇은 실선으로 대신한다.
              width: 1,
            ),
          )
        : BoxDecoration(
            color: kind.background,
            borderRadius: BorderRadius.circular(6),
          );
    return Tooltip(
      message: text,
      child: Container(
        height: height,
        padding: EdgeInsets.only(left: small ? 5 : 7, right: small ? 7 : 9),
        decoration: decoration,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MmBadgeGlyph(kind, size: small ? 10 : 12),
            SizedBox(width: small ? 4 : 5),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(
                  fontFamily: AppFonts.body,
                  fontFamilyFallback: AppFonts.fallback,
                  fontSize: small ? AppType.captionSize : AppType.bodySmallSize,
                  height: 1.2,
                  fontWeight: AppType.bold,
                  color: kind.foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 아이콘만(`.bi` 20×20). 이름은 의미 라벨 · 툴팁으로 붙는다.
class MmBadgeIcon extends StatelessWidget {
  const MmBadgeIcon(this.kind, {super.key, this.label});

  final MmBadgeKind kind;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final text = label ?? kind.label;
    return Tooltip(
      message: text,
      child: Semantics(
        label: text,
        child: SizedBox.square(
          dimension: 20,
          child: Center(child: MmBadgeGlyph(kind, size: 13)),
        ),
      ),
    );
  }
}

// --- 출처 칩 --------------------------------------------------------------------

/// 값의 출처.
sealed class MmSource {
  const MmSource();
}

/// 저장소 kind · 버전(예 `students · jp-1.74.0`).
final class MmStoreSource extends MmSource {
  const MmStoreSource(this.kind, this.version);

  final String kind;
  final String version;
}

/// 손으로 넣은 값.
final class MmManualSource extends MmSource {
  const MmManualSource();
}

/// 생성한 값(예 `생성 · calc-jp-1.74.0`).
final class MmGeneratedSource extends MmSource {
  const MmGeneratedSource([this.detail]);

  final String? detail;
}

/// 값은 있는데 출처 기록이 없다(경고).
final class MmNoSource extends MmSource {
  const MmNoSource();
}

/// 출처가 아직 입증되지 않았다(지금 `metadata.source.view`의 `source_state: unknown`).
final class MmUnverifiedSource extends MmSource {
  const MmUnverifiedSource();
}

/// 출처 칩(`.src` 20 · 11/600).
class MmSourceChip extends StatelessWidget {
  const MmSourceChip(this.source, {super.key});

  final MmSource source;

  String get text => switch (source) {
    MmStoreSource(:final kind, :final version) => '$kind · $version',
    MmManualSource() => '수동',
    MmGeneratedSource(:final detail) => detail == null ? '생성' : '생성 · $detail',
    MmNoSource() => '출처 없음',
    MmUnverifiedSource() => '확인되지 않음',
  };

  @override
  Widget build(BuildContext context) {
    final (Color fg, BoxDecoration decoration) = switch (source) {
      MmStoreSource() => (
        MmColors.sourceText,
        BoxDecoration(
          color: const Color.fromRGBO(10, 16, 24, 0.62),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color.fromRGBO(113, 199, 244, 0.22)),
        ),
      ),
      MmManualSource() => (
        MmColors.manualText,
        BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color.fromRGBO(168, 224, 255, 0.6)),
        ),
      ),
      MmGeneratedSource() => (
        MmColors.generatedText,
        BoxDecoration(
          color: const Color.fromRGBO(10, 16, 24, 0.62),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color.fromRGBO(242, 179, 239, 0.32)),
        ),
      ),
      MmNoSource() => (
        MmColors.blockedText,
        BoxDecoration(
          color: const Color.fromRGBO(10, 16, 24, 0.62),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color.fromRGBO(255, 126, 138, 0.45)),
        ),
      ),
      MmUnverifiedSource() => (
        AppColors.textMuted,
        BoxDecoration(
          color: const Color.fromRGBO(158, 176, 194, 0.12),
          borderRadius: BorderRadius.circular(5),
        ),
      ),
    };
    final store = source is MmStoreSource;
    // MMP1 #5: 칩은 글자 폭만 갖는다(키 · 값 줄 · Wrap 안에서 칸 끝까지 늘어나지 않게).
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: decoration,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (store) ...[
            Container(
              width: 7,
              height: 5,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: (store ? mmMonoStyle : mmCapStyle).copyWith(
                fontSize: AppType.captionSize,
                color: fg,
                fontWeight: AppType.semiBold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- 전 → 후 차이 ---------------------------------------------------------------

/// 전 → 후 차이 셀(`.dcell`). [deleted]면 뒤 값을 빨강으로.
class MmDiffCell extends StatelessWidget {
  const MmDiffCell({
    super.key,
    required this.before,
    required this.after,
    this.deleted = false,
    this.mono = false,
  });

  final String before;
  final String after;
  final bool deleted;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final base = mono ? mmMonoStyle : mmBodyStyle;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            before,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: base.copyWith(
              color: MmColors.oldText,
              decoration: TextDecoration.lineThrough,
              decorationColor: const Color.fromRGBO(255, 126, 138, 0.7),
            ),
          ),
        ),
        const SizedBox(width: 7),
        Text(
          '→',
          style: base.copyWith(
            color: AppColors.primary,
            fontWeight: AppType.bold,
          ),
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: deleted
                  ? const Color.fromRGBO(255, 126, 138, 0.12)
                  : const Color.fromRGBO(88, 214, 167, 0.12),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              after,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: base.copyWith(
                color: deleted ? MmColors.blockedText : AppColors.text,
                fontWeight: AppType.bold,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// --- 완결성 점 -------------------------------------------------------------------

/// 완결성 여섯 칸(순서 고정).
const mmCompletenessNames = ['스탯', '선물', '성장 재화', '초상', '엘레프', '인식'];

/// 점 머리(스 선 성 초 엘 인).
const mmCompletenessHeads = ['스', '선', '성', '초', '엘', '인'];

/// 점 사이 간격. 시안은 7이지만 128 열(칸 안쪽 116)에 6점(14)을 넣으면 119라 6으로 줄였다(114).
const mmCompletenessGap = 6.0;

/// 완결성 점 하나(● 정상 · ▲ 경고 · ■ 막힘 · ◌ 수동 · ○ 모름, 14×14).
class MmCompletenessDot extends StatelessWidget {
  const MmCompletenessDot(this.kind, {super.key, required this.name});

  final MmBadgeKind kind;
  final String name;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '$name · ${kind.label}',
    child: Semantics(
      label: '$name ${kind.label}',
      child: SizedBox.square(
        dimension: 14,
        child: CustomPaint(painter: _DotPainter(kind)),
      ),
    ),
  );
}

class _DotPainter extends CustomPainter {
  const _DotPainter(this.kind);

  final MmBadgeKind kind;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final c = Offset(s / 2, s / 2);
    final fill = Paint()..color = kind.iconColor;
    final line = Paint()
      ..color = kind.iconColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    switch (kind) {
      case MmBadgeKind.ok:
        canvas.drawCircle(c, s * 0.32, fill);
      case MmBadgeKind.warn:
        canvas.drawPath(
          Path()
            ..moveTo(s / 2, s * 0.12)
            ..lineTo(s * 0.9, s * 0.84)
            ..lineTo(s * 0.1, s * 0.84)
            ..close(),
          fill,
        );
      case MmBadgeKind.blocked:
        canvas.drawRect(
          Rect.fromCenter(center: c, width: s * 0.62, height: s * 0.62),
          fill,
        );
      case MmBadgeKind.manual:
        const dashes = 8;
        for (var i = 0; i < dashes; i++) {
          canvas.drawArc(
            Rect.fromCircle(center: c, radius: s * 0.33),
            i * 2 * math.pi / dashes,
            math.pi / dashes,
            false,
            line,
          );
        }
      case MmBadgeKind.unknown:
        canvas.drawCircle(c, s * 0.3, line);
    }
  }

  @override
  bool shouldRepaint(_DotPainter oldDelegate) => oldDelegate.kind != kind;
}

/// 완결성 점 묶음(`.dots` 간격 7). [kinds]는 [mmCompletenessNames] 순서의 6개.
class MmCompletenessDots extends StatelessWidget {
  const MmCompletenessDots(this.kinds, {super.key});

  final List<MmBadgeKind> kinds;

  @override
  Widget build(BuildContext context) {
    assert(kinds.length == mmCompletenessNames.length, '완결성 점은 6칸이다');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, kind) in kinds.indexed) ...[
          if (index > 0) const SizedBox(width: mmCompletenessGap),
          MmCompletenessDot(kind, name: mmCompletenessNames[index]),
        ],
      ],
    );
  }
}

/// 점 머리 글자(표 머리용).
class MmCompletenessHead extends StatelessWidget {
  const MmCompletenessHead({super.key});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (index, head) in mmCompletenessHeads.indexed) ...[
        if (index > 0) const SizedBox(width: mmCompletenessGap),
        SizedBox(
          width: 14,
          child: Text(
            head,
            textAlign: TextAlign.center,
            style: mmCapStyle.copyWith(fontSize: AppType.captionPlusSize),
          ),
        ),
      ],
    ],
  );
}

// --- 판정 칩 8종 -----------------------------------------------------------------

/// 게임 폴더 연결 판정 8종(시안 W-MM-Parts. ④ 화면은 MM2).
enum MmVerdict {
  ok('정상', MmBadgeKind.ok, '주소 키 · 번들 · 텍스처가 모두 맞음'),
  missingKey('주소 키 없음', MmBadgeKind.blocked, '카탈로그에 주소 키가 없음 — 그림이 빔 (막힘)'),
  bundleRenamed('번들 이름 바뀜', MmBadgeKind.warn, '주소 키로 새 번들을 찾음 — 확인 권장 (경고)'),
  bundleHashChanged(
    '번들 해시 바뀜',
    MmBadgeKind.ok,
    '내용만 갱신 — 그대로 추출 · 그 그림으로 만든 템플릿은 다시 만들기 권장',
  ),
  textureMissing(
    '텍스처 없음',
    MmBadgeKind.blocked,
    '번들은 있으나 텍스처 이름이 없음 — 그림이 빔 (막힘)',
  ),
  manual('수동', MmBadgeKind.manual, '주소 키 대신 직접 지정한 경로'),
  missingInKr(
    'KR에 없음',
    MmBadgeKind.blocked,
    'KR 카탈로그에 없고 JP 보충 팩에도 없음 — 그림이 빔 (막힘)',
  ),
  jpSupplement(
    'JP 보충 팩',
    MmBadgeKind.ok,
    'KR에 없어 JP 설치본에서 뽑아 보충 팩으로 보냄 — 사용자 앱이 GitHub에서 받음',
  );

  const MmVerdict(this.label, this.kind, this.meaning);

  final String label;
  final MmBadgeKind kind;
  final String meaning;
}

/// 판정 칩(작은 배지 꼴).
class MmVerdictChip extends StatelessWidget {
  const MmVerdictChip(this.verdict, {super.key});

  final MmVerdict verdict;

  @override
  Widget build(BuildContext context) =>
      MmBadge(verdict.kind, label: verdict.label, small: true);
}

// --- 가림 표시 -------------------------------------------------------------------

/// 키 · 민감 값 가림 표시. **값을 받지 않는다** — 있는지만("설정됨 / 없음") 그린다. 복사 · 표시 버튼도 없다.
class MmMasked extends StatelessWidget {
  const MmMasked({super.key, required this.present});

  final bool present;

  @override
  Widget build(BuildContext context) => Container(
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: const Color.fromRGBO(158, 176, 194, 0.3)),
    ),
    child: HatchBox(
      radius: 6,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.lock_outline,
            size: 13,
            color: present ? MmColors.okText : MmColors.blockedText,
          ),
          const SizedBox(width: 7),
          const Text(
            '●●●●●●●●●●',
            style: TextStyle(
              fontSize: 9,
              letterSpacing: 1,
              color: Color(0xff5d6e80),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            present ? '설정됨' : '없음',
            style: mmCapStyle.copyWith(
              fontSize: AppType.bodySmallSize,
              fontWeight: AppType.bold,
              color: present ? MmColors.okText : MmColors.blockedText,
            ),
          ),
          const SizedBox(width: 7),
          const Text('값은 표시하지 않음', style: mmCapStyle),
        ],
      ),
    ),
  );
}

// --- 섹션 틀 ---------------------------------------------------------------------

/// 섹션(`.sec` radius 12 + `.sh` 머리 50: 사선 그라데이션 띠 · 분홍 막대 7×22 · 제목 19 · 부제 12).
class MmSection extends StatelessWidget {
  const MmSection({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.badges = const [],
    this.trailing = const [],
    this.padding = const EdgeInsets.fromLTRB(14, 0, 14, 14),
    this.background,
  });

  final String title;
  final String? subtitle;
  final List<Widget> badges;
  final List<Widget> trailing;
  final Widget child;
  final EdgeInsets padding;
  final Gradient? background;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: background == null ? MmColors.section : null,
      gradient: background,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: MmColors.sectionLine),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final head = MmSectionHead(
            title: title,
            subtitle: subtitle,
            badges: badges,
            trailing: trailing,
          );
          final body = Padding(padding: padding, child: child);
          // 높이가 정해진 자리면 본문이 남은 높이를 채우고, 스크롤 안(높이 무한)이면 내용 높이만 갖는다.
          if (!constraints.hasBoundedHeight) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [head, body],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              Expanded(child: body),
            ],
          );
        },
      ),
    ),
  );
}

/// 섹션 머리 한 줄.
class MmSectionHead extends StatelessWidget {
  const MmSectionHead({
    super.key,
    required this.title,
    this.subtitle,
    this.badges = const [],
    this.trailing = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> badges;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 50,
    child: Stack(
      children: [
        Positioned(
          left: -8,
          top: 8,
          right: 4,
          height: 36,
          child: Transform(
            transform: Matrix4.skewX(-0.176),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                gradient: const LinearGradient(
                  colors: [
                    Color.fromRGBO(37, 58, 80, 0.75),
                    Color.fromRGBO(37, 58, 80, 0),
                  ],
                  stops: [0, 0.7],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 18, right: 16),
          child: Row(
            children: [
              Transform(
                transform: Matrix4.skewX(-0.176),
                child: Container(
                  width: 7,
                  height: 22,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MmHeadTitle(title: title, subtitle: subtitle),
              ),
              for (final badge in badges) ...[const SizedBox(width: 6), badge],
              for (final item in trailing) ...[const SizedBox(width: 8), item],
            ],
          ),
        ),
      ],
    ),
  );
}

/// 섹션 제목 + 부제(MMP1 #3). 제목이 먼저 제 폭을 갖고(넘치면 제목도 말줄임), 부제는 남은 폭에서 말줄임한다. 남는 폭은 이
/// 자리 뒤(배지 · 버튼 앞)에 둔다 — 전에는 제목 3 · 부제 4 · 빈칸 1로 나눠, 둘 다 짧아도 쓰지 않은 몫이 뒤쪽 배지 · 버튼을
/// 머리 가운데로 밀었고, 제목이 자리가 남는데도 잘렸다.
class _MmHeadTitle extends StatelessWidget {
  const _MmHeadTitle({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final subtitle = this.subtitle;
    if (subtitle == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: mmText(title, style: mmDisplayStyle),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          // 글자 위젯과 같은 꼴(물려받는 기본 글꼴 꼴 + 제목 꼴)로 잰다.
          text: TextSpan(
            text: title,
            style: DefaultTextStyle.of(context).style.merge(mmDisplayStyle),
          ),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final titleWidth = math.max(
          0.0,
          math.min(painter.width.ceilToDouble() + 1, constraints.maxWidth - 10),
        );
        painter.dispose();
        return Row(
          children: [
            SizedBox(
              width: titleWidth,
              child: mmText(title, style: mmDisplayStyle),
            ),
            const SizedBox(width: 10),
            Flexible(child: mmText(subtitle, style: mmMutedStyle)),
          ],
        );
      },
    );
  }
}

/// 작은 tonal 버튼(시안 `.tonal` 높이 28 ~ 36 · 글자 12.5).
class MmButton extends StatelessWidget {
  const MmButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 32,
    this.variant = TonalButtonVariant.normal,
    this.fontSize = AppType.popoverBodySize,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final TonalButtonVariant variant;
  final double fontSize;

  @override
  Widget build(BuildContext context) => TonalButton(
    label: label,
    onPressed: onPressed,
    icon: icon,
    height: height,
    horizontalPadding: 14,
    fontSize: fontSize,
    variant: variant,
    iconSize: 15,
  );
}

/// (i) 도움말(키트 [InfoPopover]).
Widget mmInfo(
  String label,
  List<String> lines, {
  String? title,
  double width = 330,
}) => InfoPopover(
  label: label,
  title: title,
  width: width,
  children: [for (final line in lines) InfoPopoverText.plain(line)],
);

// --- 점검 줄 ---------------------------------------------------------------------

/// 점검 줄(`.ckr` 높이 31 · 열 62 / 이름 / 값 / 출처).
class MmCheckRow extends StatelessWidget {
  const MmCheckRow({
    super.key,
    required this.kind,
    required this.name,
    this.badgeLabel,
    this.note,
    this.value,
    this.trailing,
  });

  final MmBadgeKind kind;
  final String? badgeLabel;
  final String name;
  final String? note;
  final Widget? value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    height: 31,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: const BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Color.fromRGBO(56, 81, 107, 0.3)),
      ),
    ),
    child: Row(
      children: [
        SizedBox(
          width: 62,
          child: Align(
            alignment: Alignment.centerLeft,
            child: MmBadge(kind, label: badgeLabel, small: true),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: name),
                if (note case final note?)
                  TextSpan(text: ' $note', style: mmMutedStyle),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mmBodyStyle,
          ),
        ),
        if (value case final value?) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: DefaultTextStyle.merge(
                style: mmBodyStyle.copyWith(color: AppColors.textSecondary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: value,
              ),
            ),
          ),
        ],
        if (trailing case final trailing?) ...[
          const SizedBox(width: 10),
          trailing,
        ],
      ],
    ),
  );
}

/// 묶음 맨 위 "가장 큰 문제" 한 줄(`.top1` 13/600).
class MmTopIssue extends StatelessWidget {
  const MmTopIssue({super.key, required this.kind, required this.text});

  final MmBadgeKind kind;
  final String text;

  @override
  Widget build(BuildContext context) {
    final (Color fill, Color line, Color fg) = switch (kind) {
      MmBadgeKind.blocked => (
        const Color.fromRGBO(255, 126, 138, 0.12),
        const Color.fromRGBO(255, 126, 138, 0.45),
        const Color(0xffffd2d6),
      ),
      MmBadgeKind.warn => (
        const Color.fromRGBO(255, 198, 109, 0.10),
        const Color.fromRGBO(255, 198, 109, 0.4),
        const Color(0xffffe2b4),
      ),
      MmBadgeKind.ok => (
        const Color.fromRGBO(88, 214, 167, 0.08),
        const Color.fromRGBO(88, 214, 167, 0.35),
        const Color(0xffc9f3e3),
      ),
      _ => (
        const Color.fromRGBO(158, 176, 194, 0.08),
        const Color.fromRGBO(158, 176, 194, 0.35),
        AppColors.textSecondary,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: line),
      ),
      child: Row(
        children: [
          MmBadgeGlyph(kind, size: 14),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.body,
                fontFamilyFallback: AppFonts.fallback,
                fontSize: AppType.bodySize,
                height: 1.35,
                fontWeight: AppType.semiBold,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 작은 바탕 타일(`.tile2` radius 9).
class MmTile extends StatelessWidget {
  const MmTile({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(0),
    this.selected = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final bool selected;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: selected ? const Color.fromRGBO(52, 36, 58, 0.6) : MmColors.tile,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(
        color: selected
            ? const Color.fromRGBO(242, 179, 239, 0.55)
            : MmColors.tileLine,
      ),
    ),
    child: child,
  );
}

/// 키 · 값 줄(`.kvt` 열 150 / 값 / 출처, 최소 높이 34).
class MmKeyValueRow extends StatelessWidget {
  const MmKeyValueRow({
    super.key,
    required this.label,
    required this.value,
    this.trailing,
    this.labelWidth = 150,
  });

  final String label;
  final Widget value;
  final Widget? trailing;
  final double labelWidth;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 34),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: MmColors.rowLine)),
    ),
    // 좁은 패널(선물 요약 등)에서는 이름 칸을 폭의 1/3까지 줄인다.
    child: LayoutBuilder(
      builder: (context, constraints) {
        final label = math.min(labelWidth, constraints.maxWidth / 3);
        return _row(
          label,
          math.max(0, (constraints.maxWidth - label - 20) * 0.6),
        );
      },
    ),
  );

  // MMP1 #8: 출처 칩(뒤 칸)은 제 폭만 갖고(이름 칸 뒤 남은 폭의 60%까지), 값 칸이 나머지를 다 쓴다. 전에는 값 · 뒤 칸이 남은 폭을 반씩
  // 나눠 칩이 짧아도 값이 반 폭에서 잘렸다.
  Widget _row(double labelWidth, double trailingMax) => Row(
    children: [
      SizedBox(
        width: labelWidth,
        child: mmText(
          label,
          style: mmCapStyle.copyWith(fontSize: AppType.bodySmallSize),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: DefaultTextStyle.merge(
          style: mmBodyStyle.copyWith(fontSize: AppType.bodySize),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: Align(alignment: Alignment.centerLeft, child: value),
        ),
      ),
      if (trailing case final trailing?) ...[
        const SizedBox(width: 10),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: trailingMax),
          child: trailing,
        ),
      ],
    ],
  );
}

// --- 표 ------------------------------------------------------------------------

/// 공용 사선 스크롤바([DiagonalScrollbar] 기본 레일)가 [size] 스크롤 영역에서 오른쪽에 차지하는 띠의 폭(MMP1 #2).
///
/// 레일은 오른쪽 위(안쪽 10)에서 80°로 내려와 아래 끝에서 `10 + 사선 깊이(높이)`만큼 들어오고, 썸 두께 8의 절반과 간격 4를
/// 더한다. 내용의 오른쪽 여백을 이 폭으로 두면 썸 · 레일이 마지막 열 · 버튼 위를 지나가지 않는다.
/// 내용을 누르지 않는 것이 먼저다: 폭 480 미만인 좁은 칸(분류 목록 · 고른 항목 등)은 지금처럼 18만 두고, 넓은 칸도 폭의 1/4까지만
/// 둔다(그런 칸은 레일 아래 끝이 마지막 열에 조금 걸친다 — 사선 레일 모양의 몫, CF 판단 목록).
double mmRailGutter(Size size) {
  if (!size.height.isFinite || size.width < 480) return 18;
  final full = diagonalCutDepth(size.height) + 18;
  if (!size.width.isFinite) return full;
  return math.max(18.0, math.min(full, size.width / 4));
}

/// 맨 위 [top]까지만 있는 내용(스크롤해도 그 아래로 내려오지 않는다)이 레일을 피하는 오른쪽 여백.
double mmRailTopGutter(double top) => diagonalCutDepth(top) + 18;

/// 좁은 칸(이 폭 미만)은 사선 대신 세로 레일([mmVerticalTrackPoint])을 쓴다(MMP2 ①).
const mmNarrowPaneWidth = 480.0;

/// 세로 레일 점(MMP2 ①): 오른쪽 안쪽 [trackInset]에서 곧게 내려온다. 공용 [DiagonalScrollbar]에 `trackPoint`로 넘긴다.
///
/// 사선 레일은 아래 끝에서 사선 깊이(높이 × tan10°)만큼 안으로 들어와, 좁은 칸 · 섹션 본문 스크롤(분류 목록 · 고른 항목 ·
/// 학생 좁은 목록 · ⑦ · ⑧ · ⑨ 본문 · 성장 재화)에서는 수 · 배지 · 버튼 위를 지난다. 세로 레일은 오른쪽 끝에서 8 안쪽에 있고
/// (썸 두께 8 → 오른쪽 띠 12), 내용은 [mmVerticalRailGutter] 14를 비킨다. [trackInset]은 위 · 아래 여백으로만 쓴다(공용 식과 같은
/// 썸 이동 범위). 드래그는 레일 띠([DiagonalScrollbarDrag.rail])로 받는다.
Offset mmVerticalTrackPoint(Size size, double y, {double trackInset = 10}) =>
    Offset(size.width - 8, y.clamp(0.0, size.height));

/// 세로 레일을 쓰는 스크롤 칸의 내용 오른쪽 여백(레일 띠 12 + 간격 2).
const mmVerticalRailGutter = 14.0;

/// Metadata rectangles keep the rail outside their text. Refresh after async
/// content / viewport dimensions change, even when the scroll offset stays zero.
class MmVerticalScrollbar extends StatefulWidget {
  const MmVerticalScrollbar({
    super.key,
    required this.keyPrefix,
    required this.controller,
    required this.child,
  });

  final String keyPrefix;
  final ScrollController controller;
  final Widget child;

  @override
  State<MmVerticalScrollbar> createState() => _MmVerticalScrollbarState();
}

class _MmVerticalScrollbarState extends State<MmVerticalScrollbar> {
  bool _refreshPending = false;

  bool _metricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical &&
        !_refreshPending) {
      _refreshPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshPending = false;
        if (mounted) setState(() {});
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _metricsChanged,
        child: DiagonalScrollbar(
          keyPrefix: widget.keyPrefix,
          controller: widget.controller,
          trackPoint: mmVerticalTrackPoint,
          drag: DiagonalScrollbarDrag.rail,
          child: widget.child,
        ),
      );
}

/// 행 꼴(보통 · 고름 · 경고 · 막힘 · 흐림).
enum MmRowTone { normal, selected, warn, blocked, dim }

/// 표 열. [width]가 없으면 [flex]로 나눈다. 표 폭이 [hideBelow]보다 좁으면 이 열을 뺀다(가로 스크롤 대신).
@immutable
class MmColumn {
  const MmColumn(
    this.label, {
    this.width,
    this.flex = 1,
    this.hideBelow = 0,
    this.alignEnd = false,
    this.head,
  });

  final String label;
  final double? width;
  final int flex;
  final double hideBelow;
  final bool alignEnd;

  /// 글자 대신 그릴 머리(예 완결성 점 머리).
  final Widget? head;
}

/// 촘촘한 표(`.tbl` + 고정 머리 `.thr` 32 + 행 `.tr`). [cells]는 행마다 [columns] 순서의 칸(빠진 열은 그리지 않는다).
class MmTable extends StatefulWidget {
  const MmTable({
    super.key,
    required this.keyPrefix,
    required this.columns,
    required this.rowCount,
    required this.cells,
    this.rowHeight = 31,
    this.toneOf,
    this.rowKey,
    this.onTap,
    this.onDoubleTap,
    this.empty,
    this.shrinkWrap = false,
  });

  final String keyPrefix;
  final List<MmColumn> columns;
  final int rowCount;
  final List<Widget> Function(int index) cells;
  final double rowHeight;
  final MmRowTone Function(int index)? toneOf;
  final Key Function(int index)? rowKey;
  final ValueChanged<int>? onTap;
  final ValueChanged<int>? onDoubleTap;

  /// 행이 없을 때.
  final Widget? empty;

  /// 행 수만큼 높이를 갖는다(섹션 안 짧은 표). false면 남은 높이를 채우고 스크롤한다.
  final bool shrinkWrap;

  @override
  State<MmTable> createState() => _MmTableState();
}

class _MmTableState extends State<MmTable> {
  final _controller = ScrollController();

  /// 두 번 누름: 같은 행을 [kDoubleTapTimeout] 안에 다시 누르면 [MmTable.onDoubleTap]. 한 번 누름은 기다리지 않고 바로 간다.
  int? _lastTapIndex;
  DateTime? _lastTapAt;

  void _tap(int index) {
    widget.onTap?.call(index);
    final now = DateTime.now();
    final last = _lastTapAt;
    final onDoubleTap = widget.onDoubleTap;
    if (onDoubleTap != null &&
        _lastTapIndex == index &&
        last != null &&
        now.difference(last) <= kDoubleTapTimeout) {
      _lastTapIndex = null;
      _lastTapAt = null;
      onDoubleTap(index);
      return;
    }
    _lastTapIndex = index;
    _lastTapAt = now;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<int> _visibleColumns(double width) => [
    for (final (index, column) in widget.columns.indexed)
      if (width >= column.hideBelow) index,
  ];

  // The same gutter for headers and rows keeps the last column aligned and
  // outside the vertical rail at every viewport height.
  static const double _rightPad = 18;

  Widget _row(List<int> visible, List<Widget> cells, {required bool head}) =>
      Row(
        children: [
          for (final index in visible)
            _cell(widget.columns[index], cells[index], head: head),
        ],
      );

  Widget _cell(MmColumn column, Widget child, {required bool head}) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Align(
        alignment: column.alignEnd
            ? Alignment.centerRight
            : Alignment.centerLeft,
        child: DefaultTextStyle.merge(
          style: head
              ? mmCapStyle.copyWith(
                  fontSize: AppType.captionPlusSize,
                  fontWeight: AppType.bold,
                )
              : mmBodyStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          child: child,
        ),
      ),
    );
    final clipped = ClipRect(child: content);
    if (column.width case final width?) {
      return SizedBox(width: width, child: clipped);
    }
    return Expanded(flex: column.flex, child: clipped);
  }

  Widget _bodyRow(List<int> visible, int index) {
    final tone = widget.toneOf?.call(index) ?? MmRowTone.normal;
    final (Color? fill, Color? bar, Color? outline) = switch (tone) {
      MmRowTone.normal => (
        index.isOdd ? const Color.fromRGBO(255, 255, 255, 0.018) : null,
        null,
        null,
      ),
      MmRowTone.selected => (
        MmColors.selected,
        AppColors.accent,
        const Color.fromRGBO(242, 179, 239, 0.55),
      ),
      MmRowTone.warn => (null, AppColors.warning, null),
      MmRowTone.blocked => (
        const Color.fromRGBO(255, 126, 138, 0.07),
        AppColors.danger,
        null,
      ),
      MmRowTone.dim => (null, null, null),
    };
    final onTap = widget.onTap;
    final onDoubleTap = widget.onDoubleTap;
    Widget row = Container(
      height: widget.rowHeight,
      padding: EdgeInsets.only(left: 10, right: _rightPad),
      decoration: BoxDecoration(
        color: fill,
        border: Border(
          left: bar == null
              ? BorderSide.none
              : BorderSide(color: bar, width: 3),
          bottom: const BorderSide(color: MmColors.rowLine),
          top: outline == null ? BorderSide.none : BorderSide(color: outline),
          right: outline == null ? BorderSide.none : BorderSide(color: outline),
        ),
      ),
      child: _row(visible, widget.cells(index), head: false),
    );
    if (tone == MmRowTone.dim) row = Opacity(opacity: 0.55, child: row);
    if (onTap != null || onDoubleTap != null) {
      row = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _tap(index),
          child: row,
        ),
      );
    }
    return KeyedSubtree(
      key:
          widget.rowKey?.call(index) ??
          ValueKey('${widget.keyPrefix}-row-$index'),
      child: row,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final visible = _visibleColumns(constraints.maxWidth);
      final head = Container(
        height: 32,
        padding: EdgeInsets.only(left: 10, right: _rightPad),
        decoration: const BoxDecoration(
          color: MmColors.tableHead,
          border: Border(
            bottom: BorderSide(color: Color.fromRGBO(113, 199, 244, 0.25)),
          ),
        ),
        child: _row(visible, [
          for (final column in widget.columns)
            column.head ?? Text(column.label),
        ], head: true),
      );
      final Widget body;
      if (widget.rowCount == 0) {
        body = widget.empty ?? const SizedBox(height: 8);
      } else if (widget.shrinkWrap) {
        body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < widget.rowCount; index++)
              _bodyRow(visible, index),
          ],
        );
      } else {
        body = MmVerticalScrollbar(
          keyPrefix: widget.keyPrefix,
          controller: _controller,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: ListView.builder(
              key: ValueKey('${widget.keyPrefix}-list'),
              controller: _controller,
              itemCount: widget.rowCount,
              itemExtent: widget.rowHeight,
              itemBuilder: (context, index) => _bodyRow(visible, index),
            ),
          ),
        );
      }
      return DecoratedBox(
        key: ValueKey(widget.keyPrefix),
        decoration: BoxDecoration(
          color: MmColors.table,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: MmColors.tileLine),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Column(
            mainAxisSize: widget.shrinkWrap
                ? MainAxisSize.min
                : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              if (widget.shrinkWrap)
                body
              else if (widget.rowCount == 0)
                // 높이가 정해진 낮은 표(1400×900 등)에서 빈 상태가 넘치지 않게 그 안에서 스크롤한다(MM2).
                constraints.hasBoundedHeight
                    ? Flexible(child: SingleChildScrollView(child: body))
                    : body
              else
                Expanded(child: body),
            ],
          ),
        ),
      );
    },
  );
}

/// 빈 표 상태. "문제 없음"과 "아직 점검 안 함 · 준비 전"을 다르게 쓴다: [kind]가 정상이면 초록, 그 밖이면 회색.
class MmEmptyTable extends StatelessWidget {
  const MmEmptyTable({
    super.key,
    required this.title,
    this.message,
    this.kind = MmBadgeKind.unknown,
    this.action,
  });

  final String title;
  final String? message;
  final MmBadgeKind kind;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: kind.background,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: MmBadgeGlyph(kind, size: 22),
        ),
        const SizedBox(height: 10),
        Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: mmStrongStyle.copyWith(fontSize: AppType.titleSmallSize),
        ),
        if (message case final message?) ...[
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
          ),
        ],
        if (action case final action?) ...[const SizedBox(height: 10), action],
      ],
    ),
  );
}

/// "백엔드 준비 전" 배지(실제 모드에 아직 없는 자료).
class MmPendingBadge extends StatelessWidget {
  const MmPendingBadge({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) =>
      MmBadge(MmBadgeKind.unknown, label: '백엔드 준비 전', small: small);
}

/// 실제 모드의 빈 상태: "백엔드 준비 전" + 이유.
class MmPendingState extends StatelessWidget {
  const MmPendingState({super.key, required this.what});

  /// 무엇이 준비 전인가(예 "별명 자료").
  final String what;

  @override
  Widget build(BuildContext context) => MmEmptyTable(
    title: '백엔드 준비 전',
    message: '$what는 아직 백엔드 계약이 없어 비워 둡니다. 예시 자료는 Mock 미리보기에서만 보입니다.',
  );
}

// --- 학생 부품 -------------------------------------------------------------------

/// 공격 · 방어 속성 작은 칩(`.at` 18 · 11/700). 이름을 모르면 회색.
class MmAttributeChip extends StatelessWidget {
  const MmAttributeChip(this.label, {super.key});

  final String label;

  static Color? colorOf(String label) => switch (label) {
    '폭발' || 'explosive' || 'Explosion' => AppColors.typeExplosive,
    '관통' || 'piercing' || 'Pierce' => AppColors.typePiercing,
    '신비' || 'mystic' || 'Mystic' => AppColors.typeMystic,
    '진동' || 'sonic' || 'Sonic' => AppColors.typeSonic,
    '경장갑' || 'light' || 'LightArmor' => AppColors.typeExplosive,
    '중장갑' || '중장' || 'heavy' || 'HeavyArmor' => AppColors.typePiercing,
    '특수장갑' || '특수' || 'special' || 'Unarmed' => AppColors.typeMystic,
    '탄력장갑' || '탄력' || 'elastic' || 'ElasticArmor' => AppColors.typeSonic,
    '복합장갑' || 'composite' || 'CompositeArmor' => AppColors.typeComposite,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final color = colorOf(label);
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color ?? const Color.fromRGBO(158, 176, 194, 0.15),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: AppFonts.body,
          fontFamilyFallback: AppFonts.fallback,
          fontSize: AppType.captionSize,
          height: 1.1,
          fontWeight: AppType.bold,
          color: color == null ? AppColors.textMuted : Colors.white,
        ),
      ),
    );
  }
}

/// 공격 · 방어 두 칩. 둘 다 모르면 '—'.
Widget mmAttributes(String? attack, String? defense) {
  if (attack == null && defense == null) {
    return const Text('—', style: mmMutedStyle);
  }
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (attack case final attack?) Flexible(child: MmAttributeChip(attack)),
      if (attack != null && defense != null) const SizedBox(width: 3),
      if (defense case final defense?)
        Flexible(child: MmAttributeChip(defense)),
    ],
  );
}

/// 초상 자리(`.por`). [asset]이 없거나 못 읽으면 빗금 + 빨강 테두리(`.por.miss`), [missingLabel]이 있으면 가운데 글자.
/// 그림은 앱 공용 게임 그림 위젯([GameImage], FD-181 F5a)으로 읽는다(MMP1 #16 — 출처는 앱과 같은 [GameArtScope], 없으면 번들 자산).
class MmPortrait extends StatelessWidget {
  const MmPortrait({
    super.key,
    this.asset,
    required this.width,
    required this.height,
    this.radius = 5,
    this.missing = false,
    this.missingLabel,
  });

  final String? asset;
  final double width;
  final double height;
  final double radius;

  /// 그림이 없다고 알려진 자리(빨강 테두리). false면 모르는 자리(회색).
  final bool missing;
  final String? missingLabel;

  @override
  Widget build(BuildContext context) {
    final asset = this.asset;
    final placeholder = HatchBox(
      radius: radius,
      child: missingLabel == null
          ? null
          : Center(
              child: Text(
                missingLabel!,
                // MMP1 #15: 작은 자리(48 · 52)에서 "아이콘 없음"이 한 줄로 잘리지 않게 두 줄까지.
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: mmCapStyle.copyWith(
                  fontSize: AppType.bodySmallSize,
                  fontWeight: AppType.bold,
                  color: MmColors.blockedText,
                ),
              ),
            ),
    );
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: missing
              ? const Color.fromRGBO(255, 126, 138, 0.55)
              : const Color.fromRGBO(255, 255, 255, 0.12),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: asset == null
            ? placeholder
            : GameImage(
                asset,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => placeholder,
              ),
      ),
    );
  }
}

/// 별명 칩(`.achip` 28 · 13/600). [tone]: 보통 · 경고(형식) · 추가 · 삭제.
enum MmAliasTone { normal, warn, added, removed }

class MmAliasChip extends StatelessWidget {
  const MmAliasChip(
    this.alias, {
    super.key,
    this.tone = MmAliasTone.normal,
    this.onRemove,
    this.height = 28,
  });

  final String alias;
  final MmAliasTone tone;
  final VoidCallback? onRemove;
  final double height;

  @override
  Widget build(BuildContext context) {
    final (Color fill, Color fg, Color? line) = switch (tone) {
      MmAliasTone.normal => (
        const Color.fromRGBO(113, 199, 244, 0.14),
        const Color(0xffcfe9f8),
        null,
      ),
      MmAliasTone.warn => (
        const Color.fromRGBO(255, 198, 109, 0.14),
        MmColors.warnText,
        const Color.fromRGBO(255, 198, 109, 0.55),
      ),
      MmAliasTone.added => (
        const Color.fromRGBO(88, 214, 167, 0.12),
        MmColors.okText,
        const Color.fromRGBO(88, 214, 167, 0.5),
      ),
      MmAliasTone.removed => (
        const Color.fromRGBO(158, 176, 194, 0.1),
        MmColors.oldText,
        null,
      ),
    };
    final onRemove = this.onRemove;
    return Container(
      height: height,
      padding: EdgeInsets.only(left: 11, right: onRemove == null ? 11 : 6),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(7),
        border: line == null ? null : Border.all(color: line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              alias.isEmpty ? '(빈 값)' : alias,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppFonts.body,
                fontFamilyFallback: AppFonts.fallback,
                fontSize: AppType.bodySize,
                height: 1.2,
                fontWeight: AppType.semiBold,
                color: fg,
                decoration: tone == MmAliasTone.removed
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          ),
          if (onRemove != null) ...[
            const SizedBox(width: 6),
            Semantics(
              button: true,
              label: '$alias 지우기',
              child: InkWell(
                onTap: onRemove,
                borderRadius: BorderRadius.circular(5),
                child: const SizedBox.square(
                  dimension: 20,
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 필터 칩 하나(`.seg` 30 · 12/600, 사선, 수 붙임). [onChanged]가 null이면 꺼짐(이유는 [disabledReason] 툴팁).
class MmFilterChip extends StatelessWidget {
  const MmFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onChanged,
    this.count,
    this.disabledReason,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool>? onChanged;
  final String? count;
  final String? disabledReason;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final enabled = onChanged != null;
    final chip = Semantics(
      button: true,
      toggled: selected,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged(!selected) : null,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Opacity(
            opacity: enabled ? 1 : 0.45,
            child: Transform(
              transform: Matrix4.skewX(-0.176),
              alignment: Alignment.center,
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: selected
                      ? const Color(0xff3a2a44)
                      : const Color.fromRGBO(16, 24, 35, 0.9),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: selected
                        ? AppColors.accent
                        : const Color.fromRGBO(158, 176, 194, 0.35),
                    width: selected ? 1.5 : 1,
                  ),
                ),
                child: Transform(
                  transform: Matrix4.skewX(0.176),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        style: mmBodyStyle.copyWith(
                          fontSize: AppType.bodySmallSize,
                          fontWeight: AppType.semiBold,
                          color: selected
                              ? AppColors.accentText
                              : AppColors.textSecondary,
                        ),
                      ),
                      if (count case final count?) ...[
                        const SizedBox(width: 6),
                        Text(
                          count,
                          style: mmCapStyle.copyWith(
                            fontWeight: FontWeight.w800,
                            color: selected
                                ? AppColors.accentText
                                : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final reason = disabledReason;
    return reason == null || enabled
        ? chip
        : Tooltip(message: reason, child: chip);
  }
}

/// 검색 칸(`.srch` 34 · 13).
class MmSearchField extends StatelessWidget {
  const MmSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
    this.width,
    this.maxLength,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final double? width;

  /// 최대 글자 수(코드 포인트, 넘으면 입력에서 막는다). null이면 제한 없음.
  final int? maxLength;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: 34,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: MmColors.field,
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: const Color.fromRGBO(113, 199, 244, 0.3)),
    ),
    child: Row(
      children: [
        const Icon(Icons.search, size: 16, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: controller,
            onChanged: onChanged,
            inputFormatters: [
              if (maxLength case final limit?) MmRunesLimitFormatter(limit),
            ],
            style: mmBodyStyle.copyWith(
              fontSize: AppType.bodySize,
              color: AppColors.text,
            ),
            decoration: InputDecoration.collapsed(
              hintText: hint,
              hintStyle: mmMutedStyle.copyWith(
                fontSize: AppType.bodySize,
                color: MmColors.groupText,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// 코드 포인트 수로 입력을 막는다(계약 maxLength는 코드 포인트 기준). 넘는 몫은 잘라 [limit]까지만 받는다.
class MmRunesLimitFormatter extends TextInputFormatter {
  const MmRunesLimitFormatter(this.limit);

  final int limit;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= limit) return newValue;
    final text = String.fromCharCodes(newValue.text.runes.take(limit));
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

/// 글 칸(`.fld` 30 ~ 34).
class MmTextField extends StatelessWidget {
  const MmTextField({
    super.key,
    required this.controller,
    required this.hint,
    this.enabled = true,
    this.height = 34,
    this.onChanged,
    this.onSubmitted,
    this.semanticLabel,
  });

  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final double height;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: MmColors.field,
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: const Color.fromRGBO(113, 199, 244, 0.25)),
    ),
    alignment: Alignment.centerLeft,
    child: Semantics(
      label: semanticLabel,
      textField: true,
      child: TextField(
        controller: controller,
        enabled: enabled,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: mmBodyStyle.copyWith(
          fontSize: AppType.bodySize,
          color: AppColors.text,
        ),
        decoration: InputDecoration.collapsed(
          hintText: hint,
          hintStyle: mmMutedStyle.copyWith(
            fontSize: AppType.bodySize,
            color: MmColors.groupText,
          ),
        ),
      ),
    ),
  );
}

// --- MM2 부품 ---------------------------------------------------------------------

/// 작은 꼬리표 색(`.chip` · `.chip.gy` · `.chip.pk` · `.chip.wn` · `.chip.ok` · `.chip.dg`).
enum MmTagTone { blue, gray, pink, warn, ok, danger }

/// 작은 꼬리표(`.chip` 24 · 12/700 · r7). 등급 L1 · L2 · L3, 분류, "신규" 등.
class MmTag extends StatelessWidget {
  const MmTag(
    this.label, {
    super.key,
    this.tone = MmTagTone.blue,
    this.height = 22,
  });

  final String label;
  final MmTagTone tone;
  final double height;

  @override
  Widget build(BuildContext context) {
    final (Color fill, Color fg) = switch (tone) {
      MmTagTone.blue => (
        const Color.fromRGBO(113, 199, 244, 0.16),
        MmColors.manualText,
      ),
      MmTagTone.gray => (
        const Color.fromRGBO(158, 176, 194, 0.14),
        const Color(0xffc3cfdb),
      ),
      MmTagTone.pink => (
        const Color.fromRGBO(242, 179, 239, 0.2),
        AppColors.accentText,
      ),
      MmTagTone.warn => (
        const Color.fromRGBO(255, 198, 109, 0.16),
        MmColors.warnText,
      ),
      MmTagTone.ok => (
        const Color.fromRGBO(88, 214, 167, 0.16),
        MmColors.okText,
      ),
      MmTagTone.danger => (
        const Color.fromRGBO(255, 126, 138, 0.16),
        MmColors.blockedText,
      ),
    };
    // MMP1 #5: 꼬리표는 글자 폭만 갖는다(넓은 칸 · Wrap 안에서 띠처럼 늘어나지 않게).
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: TextStyle(
            fontFamily: AppFonts.body,
            fontFamilyFallback: AppFonts.fallback,
            fontSize: AppType.bodySmallSize,
            height: 1.1,
            fontWeight: AppType.bold,
            color: fg,
          ),
        ),
      ),
    );
  }
}

/// 진행 막대(`.prog` 8 · r4). [failed]는 진행 끝에 붙는 빨강 몫.
class MmProgressBar extends StatelessWidget {
  const MmProgressBar({
    super.key,
    required this.progress,
    this.failed = 0,
    this.height = 8,
    this.color = AppColors.primary,
  });

  /// 0 ~ 1.
  final double progress;
  final double failed;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final done = progress.clamp(0.0, 1.0);
      final bad = failed.clamp(0.0, 1.0 - done);
      return Container(
        height: height,
        decoration: BoxDecoration(
          color: const Color.fromRGBO(255, 255, 255, 0.08),
          borderRadius: BorderRadius.circular(height / 2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(height / 2),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: width * done,
                child: ColoredBox(color: color),
              ),
              if (bad > 0)
                Positioned(
                  left: width * done,
                  top: 0,
                  bottom: 0,
                  // 아주 작은 몫도 보이게 2px는 남긴다.
                  width: math.max(2, width * bad),
                  child: const ColoredBox(color: AppColors.danger),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// 커버리지 막대(`.bar3` skew −10°). 색은 상태 배지 색.
class MmPercentBar extends StatelessWidget {
  const MmPercentBar({
    super.key,
    required this.percent,
    required this.kind,
    this.height = 14,
  });

  /// 0 ~ 100.
  final double percent;
  final MmBadgeKind kind;
  final double height;

  @override
  Widget build(BuildContext context) => Transform(
    transform: Matrix4.skewX(-0.176),
    alignment: Alignment.center,
    child: Container(
      height: height,
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.07),
        borderRadius: BorderRadius.circular(2),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: (percent / 100).clamp(0.0, 1.0),
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: kind.iconColor,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    ),
  );
}

/// 체크 칸(`.cbx` 18, 켜지면 분홍). [onChanged]가 null이면 꺼짐.
class MmCheckBox extends StatelessWidget {
  const MmCheckBox({
    super.key,
    required this.checked,
    required this.onChanged,
    required this.label,
  });

  final bool checked;
  final ValueChanged<bool>? onChanged;

  /// 의미 라벨.
  final String label;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return Semantics(
      checked: checked,
      enabled: onChanged != null,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged(!checked),
        child: MouseRegion(
          cursor: onChanged == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: Opacity(
            opacity: onChanged == null ? 0.6 : 1,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: checked ? AppColors.accent : MmColors.field,
                borderRadius: BorderRadius.circular(4),
                border: checked
                    ? null
                    : Border.all(
                        color: const Color.fromRGBO(158, 176, 194, 0.55),
                        width: 1.5,
                      ),
              ),
              child: checked
                  ? const Icon(Icons.check, size: 13, color: AppColors.onAccent)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// 로그 상자(`.log` D2Coding 11.5 · 줄 1.65). 줄 = (시각, 꼬리표, 글).
class MmLogBox extends StatelessWidget {
  const MmLogBox({super.key, required this.lines});

  final List<(String, (MmBadgeKind, String)?, String)> lines;

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(
      fontFamily: 'D2Coding',
      fontFamilyFallback: ['Consolas', ...AppFonts.fallback],
      fontSize: AppType.captionPlusSize,
      height: 1.65,
      color: MmColors.sourceText,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xff0b121b),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: MmColors.tileLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (at, tag, text) in lines)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$at  ',
                    style: const TextStyle(color: MmColors.groupText),
                  ),
                  if (tag case (final kind, final label))
                    TextSpan(
                      text: '$label ',
                      style: TextStyle(color: kind.foreground),
                    ),
                  TextSpan(text: text),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: base,
            ),
        ],
      ),
    );
  }
}

/// 단계 번호(`.sno` 30 skew · 14/800). 할 차례 분홍, 그 밖은 상태 색(완료 초록 · 실패 빨강 · 잠김 회색).
class MmStepNumber extends StatelessWidget {
  const MmStepNumber(
    this.number, {
    super.key,
    required this.kind,
    this.current = false,
  });

  final int number;
  final MmBadgeKind kind;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final (Color fill, Color fg) = current
        ? (AppColors.accent, AppColors.onAccent)
        : switch (kind) {
            MmBadgeKind.ok => (
              const Color.fromRGBO(88, 214, 167, 0.22),
              MmColors.okText,
            ),
            MmBadgeKind.warn => (
              const Color.fromRGBO(255, 198, 109, 0.2),
              MmColors.warnText,
            ),
            MmBadgeKind.blocked => (
              const Color.fromRGBO(255, 126, 138, 0.2),
              MmColors.blockedText,
            ),
            _ => (const Color(0xff2a3d54), const Color(0xffc3cfdb)),
          };
    return Transform(
      transform: Matrix4.skewX(-0.176),
      alignment: Alignment.center,
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Transform(
          transform: Matrix4.skewX(0.176),
          alignment: Alignment.center,
          child: Text(
            '$number',
            style: TextStyle(
              fontFamily: AppFonts.body,
              fontFamilyFallback: AppFonts.fallback,
              fontSize: AppType.titleSmallSize,
              height: 1,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

/// 소제목(`.cap` 12/600, 묶음 사이).
class MmCaption extends StatelessWidget {
  const MmCaption(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: mmText(
      text,
      style: mmCapStyle.copyWith(fontSize: AppType.bodySmallSize),
    ),
  );
}

/// 쓰기 버튼: [onPressed]가 null이면 꺼짐 + 이유 (i).
Widget mmGuardedButton({
  Key? key,
  required String label,
  required VoidCallback? onPressed,
  required String reason,
  IconData? icon,
  double height = 34,
  TonalButtonVariant variant = TonalButtonVariant.normal,
  double fontSize = AppType.popoverBodySize,
}) {
  final button = MmButton(
    key: key,
    label: label,
    icon: icon,
    height: height,
    variant: variant,
    fontSize: fontSize,
    onPressed: onPressed,
  );
  if (onPressed != null) return button;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: button),
      const SizedBox(width: 6),
      mmInfo(label, [reason]),
    ],
  );
}
