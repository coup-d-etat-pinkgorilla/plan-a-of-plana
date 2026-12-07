// 통계 "인벤토리 현황" B1 · "계획 집계" C1 · C2 그래프(FE7-c, 시안 Stats-Inventory · Stats-Plan, F §2.3 · §5 · §7).
//
// 셋 다 시안 SVG viewBox(설계 좌표)에서 그린 뒤 키트 [StatChartFrame]이 균일 배율한다(FE7-b A1 · A2와 같은 방식, 차트
// 라이브러리 없음). 글자 · 점선은 성장 차트와 같은 공용 함수([statisticsChartText] · [statisticsChartDashed])다.
// - B1 카테고리별 충족률(viewBox 457×196): 공통 트랙 가로 막대(행마다 사선을 따라 왼쪽으로), 60% 기준 점선 + "60% 기준",
//   60% 미만 분홍 · 이상 파랑(α.8), 계획 재화를 모두 모르는 카테고리는 트랙 빗금 + "모름 · 스캔 없음" + '—'.
//   일부만 모르면 그 재화를 평균에서 빼고 왼쪽 아래에 "보유 모름 n종 제외"(FD-032).
// - C1 필요량 vs 보유(viewBox 464×196): 행마다 자기 필요량을 100%(눈금)로 맞춘 불릿. 막대 = 보유(넘치면 트랙 끝까지),
//   빗금 = 모자란 양(보유 끝 → 눈금), 오른쪽 "보유 / 필요"(모자라면 분홍). 보유를 모르면 눈금까지 빗금 + "— / 필요".
// - C2 병목 매트릭스(viewBox 464×232): 충족률(가로) × 영향 학생 수(세로) 산점도, "먼저 볼 병목" 분홍 구역(충족률 50% 미만 ·
//   학생 3명 이상), 구역 안 점은 이름, 고른 점은 분홍 큰 점 + 흰 이름. 보유를 모르는 재화는 점이 없고 "보유 모름 n종 제외".
// 막대 · 행 · 점을 누르면 그 카테고리 · 재화를 고른다(같은 것을 다시 누르면 푼다).
// ST1(사용자 피드백 2026-11-02 2차):
// - G5 C1 행 이름 왼쪽에 아이템 아이콘(`statistics_chart_icons.dart`). 아이콘이 있으면 이름 최대 폭을 아이콘 + 사이만큼 줄이고
//   아이콘은 이름 바로 왼쪽이다. 아이콘 경로가 없는 품목은 지금처럼 이름만이다.
// - G6 C2 확장: [StatisticsC2Layout.at]으로 접힘(시안 viewBox 464×232) → 확장(1160×580) 배치를 실수 보간한다(글자 · 점 크기는
//   그대로, 인벤토리 S2 산점도 확장과 같은 방식). [StatisticsBottleneckPainter.icons]는 점 → 아이콘 원 크로스페이드 진행이고,
//   아이콘 그림은 위젯이 얹는다. 아이콘 경로가 없는 품목은 점 그대로다.
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../statistics/statistics_supply_projection.dart';
import '../inventory/inventory_view_model.dart';
import '../kit/hatch.dart';
import '../kit/stat_chart.dart';
import 'statistics_chart_icons.dart';
import 'statistics_growth_charts.dart';

/// B1 · C1 · C2 설계 좌표(시안 viewBox).
const statisticsB1ViewBox = Size(457, 196);
const statisticsC1ViewBox = Size(464, 196);
const statisticsC2ViewBox = Size(464, 232);

final _tan10 = math.tan(10 * math.pi / 180);

/// 트랙(rgba(255,255,255,.07) · C1 .06), 크기 막대(#71c7f4 α.8 · C1 α.85).
const _b1Track = Color.fromRGBO(255, 255, 255, 0.07);
const _b1Bar = Color.fromRGBO(113, 199, 244, 0.8);
const _c1Track = Color.fromRGBO(255, 255, 255, 0.06);
const _c1Bar = Color.fromRGBO(113, 199, 244, 0.85);

/// 60% 기준선(rgba(242,179,239,.7)).
const _thresholdLine = Color.fromRGBO(242, 179, 239, 0.7);

/// C2 점(#5d7184 · 테두리 #16202c), 분홍 구역(바탕 α.09 · 테두리 α.45).
const _c2Dot = Color(0xff5d7184);
const _c2DotStroke = Color(0xff16202c);

/// C2 확장 아이콘 원 테두리(ST1 G6, 축 글자 파랑 회색).
const _c2Ring = Color(0xff8fa6bb);
const _c2ZoneFill = Color.fromRGBO(242, 179, 239, 0.09);
const _c2ZoneStroke = Color.fromRGBO(242, 179, 239, 0.45);

String _unknownExcludedText(int count) => '보유 모름 $count종 제외';

/// 둥근 사각형을 [anchor](밑변 위 점) 기준으로 −10° 기울인 모양.
Path _skewedRect(Rect rect, Offset anchor, {double radius = 3}) {
  final r = math.min(radius, math.min(rect.width, rect.height) / 2);
  return (Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r))))
      .transform(statSkewMatrix(anchor).storage);
}

// --- B1 ----------------------------------------------------------------------

/// B1 설계 좌표(시안 rect · text 좌표). 행 간격은 첫 행 밑변 23 · 마지막 행 밑변 163 사이를 행 수로 나눈다
/// (시안 6행이면 28).
abstract final class StatisticsB1Geometry {
  static const firstBaseline = 23.0;
  static const lastBaseline = 163.0;
  static const barHeight = 16.0;
  static const trackLeft = 120.7;
  static const trackWidth = 265.9;
  static const labelLeft = 24.7;
  static const labelMaxWidth = 92.0;
  static const valueRight = 438.6;
  static const thresholdLabel = Offset(261.5, 180);
  static const unknownLabel = Offset(0, 180);

  /// "모름 · 스캔 없음"은 트랙 가운데에서 4 오른쪽(시안 232.9).
  static const unknownTextOffset = 4.0;

  static double pitch(int rows) =>
      rows <= 1 ? 0 : (lastBaseline - firstBaseline) / (rows - 1);

  static double baselineOf(int index, int rows) =>
      firstBaseline + pitch(rows) * index;

  static double shiftOf(int index, int rows) =>
      (baselineOf(index, rows) - firstBaseline) * _tan10;

  /// 60% 기준선의 x(y).
  static double thresholdX(double y) =>
      trackLeft +
      trackWidth * statisticsSupplyFillThreshold +
      (firstBaseline - y) * _tan10;

  /// 행 [index]의 트랙(기울인 모양). [fraction]을 주면 그 길이의 채움 막대다.
  static Path barPath(int index, int rows, {double fraction = 1}) {
    final baseline = baselineOf(index, rows);
    final left = trackLeft - shiftOf(index, rows);
    final width = trackWidth * fraction.clamp(0.0, 1.0);
    return _skewedRect(
      Rect.fromLTWH(left, baseline - barHeight, width, barHeight),
      Offset(left, baseline),
    );
  }

  /// 행 [index]의 누르는 자리(라벨부터 퍼센트까지 가로 띠).
  static Rect rowBand(int index, int rows) {
    final baseline = baselineOf(index, rows);
    final half = math.max(0.0, (pitch(rows) - barHeight) / 2);
    return Rect.fromLTRB(
      0,
      baseline - barHeight - half,
      statisticsB1ViewBox.width,
      baseline + half,
    );
  }
}

/// B1 한 행 값.
@immutable
class StatisticsB1Row {
  const StatisticsB1Row({
    required this.category,
    required this.label,
    required this.fulfillment,
    required this.unknownKinds,
  });

  factory StatisticsB1Row.of(StatisticsCategoryFill fill) => StatisticsB1Row(
    category: fill.category,
    label: fill.label,
    fulfillment: fill.fulfillment,
    unknownKinds: fill.coverage.unknownKinds,
  );

  final String category;
  final String label;
  final double? fulfillment;
  final int unknownKinds;

  @override
  bool operator ==(Object other) =>
      other is StatisticsB1Row &&
      other.category == category &&
      other.label == label &&
      other.fulfillment == fulfillment &&
      other.unknownKinds == unknownKinds;

  @override
  int get hashCode => Object.hash(category, label, fulfillment, unknownKinds);
}

/// B1 카테고리별 충족률 painter.
class StatisticsCategoryFillPainter extends StatChartPainter {
  const StatisticsCategoryFillPainter({
    required this.rows,
    this.selectedCategory,
  });

  final List<StatisticsB1Row> rows;
  final String? selectedCategory;

  @override
  void paint(Canvas canvas, Size viewBox) {
    const top = 2.0;
    const bottom = 166.0;
    statisticsChartDashed(
      canvas,
      Offset(StatisticsB1Geometry.thresholdX(top), top),
      Offset(StatisticsB1Geometry.thresholdX(bottom), bottom),
      color: _thresholdLine,
      width: 1.2,
      dash: 3,
    );
    final count = rows.length;
    var excluded = 0;
    for (final (index, row) in rows.indexed) {
      final baseline = StatisticsB1Geometry.baselineOf(index, count);
      final shift = StatisticsB1Geometry.shiftOf(index, count);
      final selected = row.category == selectedCategory;
      final value = row.fulfillment;
      statisticsChartText(
        canvas,
        row.label,
        Offset(StatisticsB1Geometry.labelLeft - shift, baseline - 3.2),
        align: TextAlign.start,
        fontSize: 12,
        color: selected
            ? AppColors.accentText
            : value == null
            ? StatChartPalette.valueLabel
            : AppColors.text,
        maxWidth: StatisticsB1Geometry.labelMaxWidth,
      );
      final track = StatisticsB1Geometry.barPath(index, count);
      canvas.drawPath(track, Paint()..color = _b1Track);
      if (value == null) {
        paintHatch(canvas, track);
        statisticsChartText(
          canvas,
          '모름 · 스캔 없음',
          Offset(
            StatisticsB1Geometry.trackLeft -
                shift +
                StatisticsB1Geometry.trackWidth / 2 +
                StatisticsB1Geometry.unknownTextOffset,
            baseline - 3.2,
          ),
          fontSize: 11,
          color: StatChartPalette.valueLabel,
        );
      } else {
        excluded += row.unknownKinds;
        if (value > 0) {
          canvas.drawPath(
            StatisticsB1Geometry.barPath(index, count, fraction: value),
            Paint()
              ..color = value < statisticsSupplyFillThreshold
                  ? StatChartPalette.highlight
                  : _b1Bar,
          );
        }
      }
      if (selected) {
        canvas.drawPath(
          track,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = StatChartPalette.highlight,
        );
      }
      if (value == null) {
        statisticsChartText(
          canvas,
          '—',
          Offset(StatisticsB1Geometry.valueRight - shift, baseline - 3.2),
          align: TextAlign.end,
          fontSize: 13,
          color: StatChartPalette.valueLabel,
        );
      } else {
        statisticsChartText(
          canvas,
          statisticsFillText(value),
          Offset(StatisticsB1Geometry.valueRight - shift, baseline - 2.7),
          align: TextAlign.end,
          fontSize: 13,
          display: true,
        );
      }
    }
    statisticsChartText(
      canvas,
      '${(statisticsSupplyFillThreshold * 100).round()}% 기준',
      StatisticsB1Geometry.thresholdLabel,
      align: TextAlign.start,
      color: StatChartPalette.highlight,
    );
    if (excluded > 0) {
      statisticsChartText(
        canvas,
        _unknownExcludedText(excluded),
        StatisticsB1Geometry.unknownLabel,
        align: TextAlign.start,
        color: StatChartPalette.valueLabel,
      );
    }
  }

  @override
  bool shouldRepaint(StatisticsCategoryFillPainter oldPainter) =>
      oldPainter.selectedCategory != selectedCategory ||
      !_listEquals(oldPainter.rows, rows);
}

// --- C1 ----------------------------------------------------------------------

/// C1 설계 좌표(시안 rect · line · text 좌표). 행 밑변 27 + 32 × 행, 트랙 130 → 325.6, 필요량 눈금은 트랙 시작에서
/// 157.9(트랙의 80.7%, 넘치는 보유를 트랙 끝까지 보인다).
abstract final class StatisticsC1Geometry {
  static const firstBaseline = 27.0;
  static const pitch = 32.0;
  static const trackLeft = 130.0;
  static const trackWidth = 195.6;
  static const trackHeight = 16.0;
  static const requiredSpan = 157.9;
  static const barHeight = 10.0;
  static const barLift = 3.0;
  static const labelRight = 120.0;
  static const labelMaxWidth = 118.0;
  static const valueRight = 459.6;

  /// 눈금 위 · 아래 끝(밑변에서 −18 · +2)과 기울기(시안 287.9 → 289.9).
  static const tickTop = 18.0;
  static const tickBottom = 2.0;
  static const tickLean = 2.0;
  static const legendBaseline = 174.0;
  static const legendHatch = Offset(130, legendBaseline);
  static const legendTick = Offset(286.5, legendBaseline);

  static double baselineOf(int index) => firstBaseline + pitch * index;

  static double get tickX => trackLeft + requiredSpan;

  /// 이름 왼쪽 아이콘 높이(ST1 G5, 트랙 16보다 조금 크게 · 행 피치 32 안).
  static const iconHeight = 20.0;

  /// 이름 최대 폭. 아이콘이 있으면 아이콘 + 사이만큼 줄인다.
  static double labelWidthFor({required bool icon}) => icon
      ? labelMaxWidth -
            statisticsChartIconSize(iconHeight).width -
            statisticsChartIconGap
      : labelMaxWidth;

  /// 행 [index] 이름([label]) 바로 왼쪽 아이콘 자리(세로 가운데 = 트랙 가운데).
  static Rect iconRect(int index, String label) {
    final size = statisticsChartIconSize(iconHeight);
    final width = statisticsChartTextWidth(
      label,
      fontSize: 11.5,
      maxWidth: labelWidthFor(icon: true),
    );
    final right = labelRight - width - statisticsChartIconGap;
    final center = baselineOf(index) - trackHeight / 2;
    return Rect.fromLTWH(
      right - size.width,
      center - size.height / 2,
      size.width,
      size.height,
    );
  }

  /// 행 [index]의 트랙.
  static Path trackPath(int index) {
    final baseline = baselineOf(index);
    return _skewedRect(
      Rect.fromLTWH(trackLeft, baseline - trackHeight, trackWidth, trackHeight),
      Offset(trackLeft, baseline),
    );
  }

  /// 보유 막대(필요량 대비 [ratio], 트랙 끝에서 자른다).
  static Path ownedPath(int index, double ratio) {
    final base = baselineOf(index) - barLift;
    final width = math.min(trackWidth, requiredSpan * math.max(0.0, ratio));
    return _skewedRect(
      Rect.fromLTWH(trackLeft, base - barHeight, width, barHeight),
      Offset(trackLeft, base),
    );
  }

  /// 모자란 양 빗금(보유 끝 → 눈금, 트랙 높이). 모자라지 않으면 null.
  static Path? shortagePath(int index, double ratio) {
    final from = requiredSpan * ratio.clamp(0.0, 1.0);
    final width = requiredSpan - from;
    if (width <= 0) return null;
    final baseline = baselineOf(index);
    return _skewedRect(
      Rect.fromLTWH(trackLeft + from, baseline - trackHeight, width, trackHeight),
      Offset(trackLeft + from, baseline),
    );
  }

  /// 행 [index]의 누르는 자리.
  static Rect rowBand(int index) {
    final baseline = baselineOf(index);
    return Rect.fromLTRB(
      0,
      baseline - trackHeight - (pitch - trackHeight) / 2,
      statisticsC1ViewBox.width,
      baseline + (pitch - trackHeight) / 2,
    );
  }
}

/// C1 한 행 값.
@immutable
class StatisticsC1Row {
  const StatisticsC1Row({
    required this.key,
    required this.label,
    required this.requiredAmount,
    required this.owned,
    this.iconAsset,
  });

  factory StatisticsC1Row.of(InventoryItemView view) => StatisticsC1Row(
    key: view.key,
    label: view.item.displayName,
    requiredAmount: view.requiredAmount ?? 0,
    owned: view.owned,
    iconAsset: statisticsItemIconAsset(view),
  );

  final String key;
  final String label;
  final int requiredAmount;
  final int? owned;

  /// 이름 왼쪽 아이콘 경로(ST1 G5). 없으면 이름만이다.
  final String? iconAsset;

  double? get ratio {
    final owned = this.owned;
    if (owned == null || requiredAmount <= 0) return null;
    return owned / requiredAmount;
  }

  @override
  bool operator ==(Object other) =>
      other is StatisticsC1Row &&
      other.key == key &&
      other.label == label &&
      other.requiredAmount == requiredAmount &&
      other.owned == owned &&
      other.iconAsset == iconAsset;

  @override
  int get hashCode => Object.hash(key, label, requiredAmount, owned, iconAsset);
}

/// C1 필요량 vs 보유 painter.
class StatisticsBulletPainter extends StatChartPainter {
  const StatisticsBulletPainter({required this.rows, this.selectedKey});

  final List<StatisticsC1Row> rows;
  final String? selectedKey;

  @override
  void paint(Canvas canvas, Size viewBox) {
    for (final (index, row) in rows.indexed) {
      final baseline = StatisticsC1Geometry.baselineOf(index);
      final selected = row.key == selectedKey;
      final ratio = row.ratio;
      statisticsChartText(
        canvas,
        row.label,
        Offset(StatisticsC1Geometry.labelRight, baseline - 4),
        align: TextAlign.end,
        fontSize: 11.5,
        color: selected
            ? AppColors.accentText
            : ratio == null
            ? StatChartPalette.valueLabel
            : AppColors.text,
        maxWidth: StatisticsC1Geometry.labelWidthFor(
          icon: row.iconAsset != null,
        ),
      );
      final track = StatisticsC1Geometry.trackPath(index);
      canvas.drawPath(track, Paint()..color = _c1Track);
      final shortage = StatisticsC1Geometry.shortagePath(index, ratio ?? 0);
      if (shortage != null) paintHatch(canvas, shortage);
      if (ratio != null && ratio > 0) {
        canvas.drawPath(
          StatisticsC1Geometry.ownedPath(index, ratio),
          Paint()..color = _c1Bar,
        );
      }
      final tickX = StatisticsC1Geometry.tickX;
      canvas.drawLine(
        Offset(tickX, baseline - StatisticsC1Geometry.tickTop),
        Offset(
          tickX + StatisticsC1Geometry.tickLean,
          baseline + StatisticsC1Geometry.tickBottom,
        ),
        Paint()
          ..color = AppColors.text
          ..strokeWidth = 2.4,
      );
      if (selected) {
        canvas.drawPath(
          track,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = StatChartPalette.highlight,
        );
      }
      final short = ratio == null || ratio < 1;
      statisticsChartText(
        canvas,
        '${statisticsAmountText(row.owned)} / '
        '${statisticsAmountText(row.requiredAmount)}',
        Offset(StatisticsC1Geometry.valueRight, baseline - 4),
        align: TextAlign.end,
        fontSize: 11.5,
        fontWeight: AppType.bold,
        color: ratio == null
            ? StatChartPalette.valueLabel
            : short
            ? StatChartPalette.highlight
            : AppColors.text,
      );
    }
    statisticsChartText(
      canvas,
      '필요량 = 눈금 (행마다 자기 단위)',
      StatisticsC1Geometry.legendTick,
      fontSize: 10,
      color: StatChartPalette.axisLabel,
    );
    statisticsChartText(
      canvas,
      '빗금 = 모자란 양',
      StatisticsC1Geometry.legendHatch,
      align: TextAlign.start,
      fontSize: 10,
      color: StatChartPalette.axisLabel,
    );
  }

  @override
  bool shouldRepaint(StatisticsBulletPainter oldPainter) =>
      oldPainter.selectedKey != selectedKey ||
      !_listEquals(oldPainter.rows, rows);
}

// --- C2 ----------------------------------------------------------------------

/// C2 설계 좌표(시안 line · rect · circle · text 좌표).
abstract final class StatisticsC2Geometry {
  static const originX = 40.0;
  static const axisEndX = 443.6;
  static const baseline = 204.0;
  static const plotTop = 10.0;
  static const dotRadius = 5.5;
  static const selectedRadius = 7.0;
  static const hitRadius = 12.0;
  static const zoneLabel = Offset(50, 26);

  static double get plotWidth => axisEndX - originX;
  static double get plotHeight => baseline - plotTop;

  static double xOf(double fulfillment) =>
      originX + plotWidth * fulfillment.clamp(0.0, 1.0);

  static double yOf(int students, int maxStudents) =>
      baseline - plotHeight * students / math.max(1, maxStudents);

  /// "먼저 볼 병목" 구역(축 안쪽 1 · 충족률 50% · 학생 3명 · 축 위 끝).
  static Rect zone(int maxStudents) => Rect.fromLTRB(
    originX + 1,
    plotTop,
    xOf(statisticsC2ZoneFill),
    yOf(statisticsC2ZoneStudents, maxStudents),
  );
}

/// C2 접힘 → 확장 배치(ST1 G6). [StatisticsC2Layout.at]은 접힘 0([StatisticsC2Geometry] 값 그대로) → 확장 1(viewBox
/// 1160×580, 같은 2:1 비율) 사이를 실수 보간한다. 글자 크기 · 점 반지름은 설계 좌표에서 그대로라 확장에서 글자가 화면 배율만큼만
/// 커진다(인벤토리 S2 산점도 확장 `InventoryScatterGeometry.at`과 같은 방식).
@immutable
class StatisticsC2Layout {
  const StatisticsC2Layout._({
    required this.progress,
    required this.viewBox,
    required this.originX,
    required this.axisEndX,
    required this.baseline,
    required this.plotTop,
  });

  factory StatisticsC2Layout.at(double t) {
    double lerp(double a, double b) => lerpDouble(a, b, t)!;
    return StatisticsC2Layout._(
      progress: t,
      viewBox: Size.lerp(statisticsC2ViewBox, expandedViewBox, t)!,
      originX: lerp(StatisticsC2Geometry.originX, 64),
      axisEndX: lerp(StatisticsC2Geometry.axisEndX, 1140),
      baseline: lerp(StatisticsC2Geometry.baseline, 548),
      plotTop: lerp(StatisticsC2Geometry.plotTop, 14),
    );
  }

  /// 확장 viewBox(접힘과 같은 2:1).
  static const expandedViewBox = Size(1160, 580);

  /// 접힘(FE7-c 그대로).
  static final collapsed = StatisticsC2Layout.at(0);

  /// 확장 아이콘 원 반지름 · 그림이 잘리는 원 반지름(설계 좌표, 인벤토리 S2 확장 15 · 13과 같은 나눔).
  static const iconRadius = 14.0;
  static const iconClipRadius = iconRadius - 2;

  final double progress;
  final Size viewBox;
  final double originX;
  final double axisEndX;
  final double baseline;
  final double plotTop;

  double get plotWidth => axisEndX - originX;
  double get plotHeight => baseline - plotTop;

  double xOf(double fulfillment) =>
      originX + plotWidth * fulfillment.clamp(0.0, 1.0);

  double yOf(int students, int maxStudents) =>
      baseline - plotHeight * students / math.max(1, maxStudents);

  /// "먼저 볼 병목" 구역([StatisticsC2Geometry.zone]과 같은 식).
  Rect zone(int maxStudents) => Rect.fromLTRB(
    originX + 1,
    plotTop,
    xOf(statisticsC2ZoneFill),
    yOf(statisticsC2ZoneStudents, maxStudents),
  );

  /// 구역 이름 · 축 글자 자리. 접힘에서는 시안 좌표 그대로다: (50, 26) · (443.6, 222) · (36, 12) · (36, 202) · (40, 218) ·
  /// (443.6, 12).
  Offset get zoneLabel => Offset(originX + 10, plotTop + 16);
  Offset get xAxisLabel => Offset(axisEndX, baseline + 18);
  Offset get yAxisLabel => Offset(originX - 4, plotTop + 2);
  Offset get zeroLabel => Offset(originX - 4, baseline - 2);
  Offset get percentLabel => Offset(originX, baseline + 14);
  Offset get unknownLabel => Offset(axisEndX, plotTop + 2);

  @override
  bool operator ==(Object other) =>
      other is StatisticsC2Layout && other.progress == progress;

  @override
  int get hashCode => progress.hashCode;
}

/// C2 점 하나 값.
@immutable
class StatisticsC2Dot {
  const StatisticsC2Dot({
    required this.key,
    required this.label,
    required this.fulfillment,
    required this.students,
    required this.inZone,
    this.iconAsset,
  });

  factory StatisticsC2Dot.of(StatisticsC2Point point) => StatisticsC2Dot(
    key: point.view.key,
    label: point.view.item.displayName,
    fulfillment: point.fulfillment,
    students: point.students,
    inZone: point.inZone,
    iconAsset: statisticsItemIconAsset(point.view),
  );

  final String key;
  final String label;
  final double fulfillment;
  final int students;
  final bool inZone;

  /// 확장 아이콘 경로(ST1 G6). 없으면 확장에서도 점이다.
  final String? iconAsset;

  /// 점 중심. [layout]이 없으면 접힘 배치다.
  Offset center(int maxStudents, [StatisticsC2Layout? layout]) {
    final at = layout ?? StatisticsC2Layout.collapsed;
    return Offset(at.xOf(fulfillment), at.yOf(students, maxStudents));
  }

  @override
  bool operator ==(Object other) =>
      other is StatisticsC2Dot &&
      other.key == key &&
      other.label == label &&
      other.fulfillment == fulfillment &&
      other.students == students &&
      other.inZone == inZone &&
      other.iconAsset == iconAsset;

  @override
  int get hashCode =>
      Object.hash(key, label, fulfillment, students, inZone, iconAsset);
}

/// C2 병목 매트릭스 painter.
class StatisticsBottleneckPainter extends StatChartPainter {
  const StatisticsBottleneckPainter({
    required this.dots,
    required this.maxStudents,
    required this.unknownKinds,
    this.selectedKey,
    this.layout,
    this.icons = 0,
  });

  final List<StatisticsC2Dot> dots;
  final int maxStudents;
  final int unknownKinds;
  final String? selectedKey;

  /// 배치(접힘 · 확장 중 · 확장, ST1 G6). 없으면 접힘이다.
  final StatisticsC2Layout? layout;

  StatisticsC2Layout get _at => layout ?? StatisticsC2Layout.collapsed;

  /// 점 → 아이콘 원 크로스페이드 진행(0 점 · 1 아이콘, ST1 G6). 아이콘 경로가 없는 점은 늘 점이다.
  final double icons;

  double get _rings => icons.clamp(0.0, 1.0).toDouble();

  /// 점 [dot]의 반지름(이름 자리 · 누르기).
  double radiusOf(StatisticsC2Dot dot) {
    final base = dot.key == selectedKey
        ? StatisticsC2Geometry.selectedRadius
        : StatisticsC2Geometry.dotRadius;
    if (dot.iconAsset == null) return base;
    return lerpDouble(base, StatisticsC2Layout.iconRadius, _rings)!;
  }

  /// 아이콘 그림 자리(점, 중심, 잘리는 원 반지름). 아이콘 경로가 있는 점만이다.
  List<(StatisticsC2Dot, Offset, double)> iconSlots() => [
    for (final dot in dots)
      if (dot.iconAsset != null)
        (dot, dot.center(maxStudents, _at), StatisticsC2Layout.iconClipRadius),
  ];

  @override
  void paint(Canvas canvas, Size viewBox) {
    final axis = Paint()
      ..color = StatChartPalette.axis
      ..strokeWidth = 1;
    final origin = Offset(_at.originX, _at.baseline);
    canvas.drawLine(origin, Offset(_at.axisEndX, _at.baseline), axis);
    canvas.drawLine(origin, Offset(_at.originX, _at.plotTop), axis);
    final zone = RRect.fromRectAndRadius(
      _at.zone(maxStudents),
      const Radius.circular(6),
    );
    canvas.drawRRect(zone, Paint()..color = _c2ZoneFill);
    _strokeDashedRRect(canvas, zone);
    statisticsChartText(
      canvas,
      '먼저 볼 병목',
      _at.zoneLabel,
      align: TextAlign.start,
      fontSize: 11,
      fontWeight: AppType.bold,
      color: StatChartPalette.highlight,
    );
    StatisticsC2Dot? selected;
    for (final dot in dots) {
      if (dot.key == selectedKey) {
        selected = dot;
        continue;
      }
      final center = dot.center(maxStudents, _at);
      _paintDot(canvas, dot, center, StatisticsC2Geometry.dotRadius, _c2Dot);
      if (dot.inZone) {
        // 접힘은 시안 점 오른쪽 9(= 반지름 5.5 + 3.5). 아이콘 원이 커지면 그만큼 밀린다.
        statisticsChartText(
          canvas,
          dot.label,
          center + Offset(radiusOf(dot) + 3.5, 4),
          align: TextAlign.start,
          color: StatChartPalette.valueLabel,
          maxWidth: 120,
        );
      }
    }
    final chosen = selected;
    if (chosen != null) {
      final center = chosen.center(maxStudents, _at);
      _paintDot(
        canvas,
        chosen,
        center,
        StatisticsC2Geometry.selectedRadius,
        StatChartPalette.highlight,
      );
      // 접힘은 시안 오른쪽 11(= 반지름 7 + 4).
      statisticsChartText(
        canvas,
        chosen.label,
        center + Offset(radiusOf(chosen) + 4, -6),
        align: TextAlign.start,
        fontSize: 12,
        fontWeight: AppType.bold,
        maxWidth: 160,
      );
    }
    statisticsChartText(
      canvas,
      '충족률 →',
      _at.xAxisLabel,
      align: TextAlign.end,
      color: StatChartPalette.axisLabel,
    );
    statisticsChartText(
      canvas,
      '학생',
      _at.yAxisLabel,
      align: TextAlign.end,
      color: StatChartPalette.axisLabel,
    );
    statisticsChartText(
      canvas,
      '0',
      _at.zeroLabel,
      align: TextAlign.end,
      fontSize: 10,
      color: StatChartPalette.axisLabel,
    );
    statisticsChartText(
      canvas,
      '0%',
      _at.percentLabel,
      fontSize: 10,
      color: StatChartPalette.axisLabel,
    );
    if (unknownKinds > 0) {
      statisticsChartText(
        canvas,
        _unknownExcludedText(unknownKinds),
        _at.unknownLabel,
        align: TextAlign.end,
        color: StatChartPalette.valueLabel,
      );
    }
  }

  /// 점 하나. 아이콘이 없거나 [icons]가 0이면 시안 점(채움 + 2px 테두리)이다. 아이콘이 있으면 점이 흐려지는 만큼 아이콘 원
  /// (채움 색 28% 바탕 + 테두리, 고른 점은 분홍 3px)이 나타난다(인벤토리 S2 확장과 같은 크로스페이드).
  void _paintDot(
    Canvas canvas,
    StatisticsC2Dot dot,
    Offset center,
    double radius,
    Color fill,
  ) {
    final rings = dot.iconAsset == null ? 0.0 : _rings;
    final dots = 1 - rings;
    if (dots > 0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = fill.withValues(alpha: fill.a * dots),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = _c2DotStroke.withValues(alpha: dots),
      );
    }
    if (rings > 0) {
      const ring = StatisticsC2Layout.iconRadius;
      final selected = dot.key == selectedKey;
      canvas.drawCircle(
        center,
        ring,
        Paint()..color = fill.withValues(alpha: 0.28 * rings),
      );
      canvas.drawCircle(
        center,
        ring,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 3 : 2
          ..color = (selected ? StatChartPalette.highlight : _c2Ring)
              .withValues(alpha: rings),
      );
    }
  }

  /// 구역 테두리 4-3 점선(시안 stroke-dasharray "4 3").
  void _strokeDashedRRect(Canvas canvas, RRect rrect) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _c2ZoneStroke;
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 7) {
        canvas.drawPath(
          metric.extractPath(start, math.min(start + 4, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(StatisticsBottleneckPainter oldPainter) =>
      oldPainter.selectedKey != selectedKey ||
      oldPainter.layout != layout ||
      oldPainter.icons != icons ||
      oldPainter.maxStudents != maxStudents ||
      oldPainter.unknownKinds != unknownKinds ||
      !_listEquals(oldPainter.dots, dots);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) return false;
  }
  return true;
}

// --- 위젯 ----------------------------------------------------------------------

/// B1 그래프. 카테고리 막대를 누르면 [onCategorySelected](같은 막대를 다시 누르면 null).
class StatisticsCategoryFillChart extends StatelessWidget {
  const StatisticsCategoryFillChart({
    super.key,
    required this.categories,
    required this.selectedCategory,
    required this.onCategorySelected,
  });

  final List<StatisticsCategoryFill> categories;
  final String? selectedCategory;
  final ValueChanged<String?> onCategorySelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final rows = [for (final fill in categories) StatisticsB1Row.of(fill)];
      return Align(
        alignment: Alignment.centerLeft,
        child: StatChartFrame(
          key: const ValueKey('statistics-b1-chart'),
          viewBox: statisticsB1ViewBox,
          scale: statisticsChartScale(constraints.biggest, statisticsB1ViewBox),
          semanticLabel: '카테고리별 충족률',
          painter: StatisticsCategoryFillPainter(
            rows: rows,
            selectedCategory: selectedCategory,
          ),
          onTapAt: (point) {
            for (final (index, row) in rows.indexed) {
              if (StatisticsB1Geometry.rowBand(index, rows.length)
                  .contains(point)) {
                onCategorySelected(
                  row.category == selectedCategory ? null : row.category,
                );
                return;
              }
            }
          },
        ),
      );
    },
  );
}

/// C1 그래프. 행을 누르면 [onResourceSelected](같은 행을 다시 누르면 null).
class StatisticsBulletChart extends StatelessWidget {
  const StatisticsBulletChart({
    super.key,
    required this.rows,
    required this.selectedKey,
    required this.onResourceSelected,
  });

  final List<InventoryItemView> rows;
  final String? selectedKey;
  final ValueChanged<String?> onResourceSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final values = [for (final view in rows) StatisticsC1Row.of(view)];
      final scale = statisticsChartScale(
        constraints.biggest,
        statisticsC1ViewBox,
      );
      return Align(
        alignment: Alignment.centerLeft,
        child: StatisticsChartWithIcons(
          viewBox: statisticsC1ViewBox,
          scale: scale,
          icons: [
            for (final (index, row) in values.indexed)
              if (row.iconAsset case final asset?)
                (
                  key: 'statistics-c1-icon-${row.key}',
                  asset: asset,
                  rect: StatisticsC1Geometry.iconRect(index, row.label),
                ),
          ],
          chart: StatChartFrame(
            key: const ValueKey('statistics-c1-chart'),
            viewBox: statisticsC1ViewBox,
            scale: scale,
            semanticLabel: '필요량 vs 보유',
            painter: StatisticsBulletPainter(
              rows: values,
              selectedKey: selectedKey,
            ),
            onTapAt: (point) {
              for (final (index, row) in values.indexed) {
                if (StatisticsC1Geometry.rowBand(index).contains(point)) {
                  onResourceSelected(row.key == selectedKey ? null : row.key);
                  return;
                }
              }
            },
          ),
        ),
      );
    },
  );
}

/// C2 그래프. 점을 누르면 [onResourceSelected](가장 가까운 점, 같은 점을 다시 누르면 null).
class StatisticsBottleneckChart extends StatelessWidget {
  const StatisticsBottleneckChart({
    super.key,
    required this.points,
    required this.maxStudents,
    required this.unknownKinds,
    required this.selectedKey,
    required this.onResourceSelected,
    this.expansion = 0,
  });

  final List<StatisticsC2Point> points;
  final int maxStudents;
  final int unknownKinds;
  final String? selectedKey;
  final ValueChanged<String?> onResourceSelected;

  /// 접힘 0 → 확장 1(ST1 G6). 배치([StatisticsC2Layout.at])와 점 → 아이콘 진행이 함께 움직인다.
  final double expansion;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final dots = [for (final point in points) StatisticsC2Dot.of(point)];
      final layout = StatisticsC2Layout.at(expansion);
      final viewBox = layout.viewBox;
      final scale = statisticsChartScale(constraints.biggest, viewBox);
      final icons = expansion.clamp(0.0, 1.0).toDouble();
      final painter = StatisticsBottleneckPainter(
        dots: dots,
        maxStudents: maxStudents,
        unknownKinds: unknownKinds,
        selectedKey: selectedKey,
        layout: layout,
        icons: icons,
      );
      final frame = StatChartFrame(
        key: const ValueKey('statistics-c2-chart'),
        viewBox: viewBox,
        scale: scale,
        semanticLabel: '병목 매트릭스',
        painter: painter,
        onTapAt: (point) {
          // 가장 가까운 점(누르는 반경 = 시안 12, 아이콘 원이면 원 반지름 + 4).
          StatisticsC2Dot? nearest;
          var best = double.infinity;
          for (final dot in dots) {
            final reach = math.max(
              StatisticsC2Geometry.hitRadius,
              painter.radiusOf(dot) + 4,
            );
            final distance = (dot.center(maxStudents, layout) - point).distance;
            if (distance <= reach && distance < best) {
              best = distance;
              nearest = dot;
            }
          }
          final hit = nearest;
          if (hit == null) return;
          onResourceSelected(hit.key == selectedKey ? null : hit.key);
        },
      );
      return Align(
        alignment: Alignment.centerLeft,
        child: icons <= 0
            ? frame
            : SizedBox.fromSize(
                size: viewBox * scale,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(child: frame),
                    for (final (dot, center, radius) in painter.iconSlots())
                      Positioned(
                        key: ValueKey('statistics-c2-icon-${dot.key}'),
                        left: (center.dx - radius) * scale,
                        top: (center.dy - radius) * scale,
                        width: radius * 2 * scale,
                        height: radius * 2 * scale,
                        child: IgnorePointer(
                          child: Opacity(
                            opacity: icons,
                            child: StatisticsPointIcon(asset: dot.iconAsset!),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      );
    },
  );
}
