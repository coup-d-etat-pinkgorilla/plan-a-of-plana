// 아이템 아이콘 `.pt`와 아이템 타일 (FE2-d, H §2.2·§6.6).
//
// `.pt`: 배경(아이템 배경 그림)을 상자 전체에 깔고, 아이콘을 92% 크기 contain으로 올린다(CSS margin 4%는
// 상자 폭 기준이라 위쪽도 폭의 4%다). 크기 변형은 42×34 / 47×38 / 52×42 / 74×60이고, 플라이아웃처럼
// 다른 크기도 받는다.
// 그림 파일이 없으면(배포본은 첫 실행 때 사용자 설치본에서 추출) 배경 자리에 빈 상자를 그리고 예외를 내지 않는다.
// 아이콘 그림만 없으면 배경만 그린다. 그림은 공용 출처([GameImage], F5a)에서 읽고, 읽는 도중 타일이 트리에서
// 빠져도(목록 다시 그리기·정렬) 오류를 조용히 받는다([GameArtAssetImage]).
// 아이템 타일(W-Data "아이템 타일 + 충족 막대"): 74×74 칸에 `.pt` 74×60, 오른쪽 아래 수량, 밑 막대 64.9×4
// (왼쪽 1.5, 위 64, r1, 기울임, 충족 상태 색 · 계획 무관이면 없음).
// K0(알파-1.1 사진 피드백 2026-10-31):
// - #28 수량 = 경기천년제목 14.3(시안 `.dsp` 13의 +10%) 흰색 + 검정 외곽선 3(그림자 대신, 게임 수량 글자처럼).
//   칸 왼쪽 4 · 오른쪽 5 안에 한 줄로 두고(위 41은 그대로), 넘치면 오른쪽 위 맞춤으로 축소한다(줄임표 대신 — 숫자는
//   잘리면 안 된다).
// - K0b(알파-1.3 실기 2026-11-01): 수량 글자 17.16(14.3의 +20%), 외곽선 층과 흰 글자 층을 함께 칸 외곽 80° 변과
//   같은 방향 · 같은 10°로 기울인다(글꼴 이탤릭 아님). 기울어진 만큼 폭을 레이아웃에 넣어 칸 안에서 축소한다.
// - #29 선택 = 배경 그림(252×204 80° 평행사변형)을 따라가는 분홍 외곽선. 학생 탭 카드 선택
//   (`student_section_layout.dart` `studentGridCardPath` · `studentGridCardSelectionColor`)과 같은 path 식 · 같은 색이고,
//   두께는 학생 탭 작은 카드(최근 학생 썸네일 1.6)와 큰 카드(짧은 변의 2%) 중 큰 값이다. 상자 안을 칠하지 않는다.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app/theme.dart';
import '../geometry/diagonal_geometry.dart';
import 'game_assets.dart';
import 'game_image.dart';
import 'skew_bar.dart';
import 'titles.dart';

/// `.pt` 크기 변형.
abstract final class ItemIconSizes {
  static const s42 = Size(42, 34);
  static const s47 = Size(47, 38);
  static const s52 = Size(52, 42);
  static const s74 = Size(74, 60);
}

/// 그림이 없을 때의 빈 상자 색.
const itemIconPlaceholderColor = AppColors.indicatorSurface;

/// 그림 대신 쓰는 이름 글자 색(시안 `#3d4d5c`).
const itemIconLabelColor = Color(0xff3d4d5c);

/// 아이템 아이콘(`.pt`).
///
/// [iconAsset]이 없으면 배경만 그린다. [label]은 아이콘 그림이 없는 견본의 이름 글자(시안 "기술\n노트")다.
class ItemIconTile extends StatelessWidget {
  const ItemIconTile({
    super.key,
    this.iconAsset,
    this.background = ItemBackground.basic,
    this.backgroundAsset,
    this.size = ItemIconSizes.s42,
    this.label,
    this.semanticLabel,
  });

  final String? iconAsset;
  final ItemBackground background;

  /// [background] 대신 쓸 배경 그림 경로.
  final String? backgroundAsset;
  final Size size;
  final String? label;
  final String? semanticLabel;

  /// 아이콘 상자(CSS `width:92%; height:92%; margin:4%`, margin은 폭 기준).
  static Rect iconRectFor(Size size) => Rect.fromLTWH(
    size.width * 0.04,
    size.width * 0.04,
    size.width * 0.92,
    size.height * 0.92,
  );

  @override
  Widget build(BuildContext context) {
    final iconAsset = this.iconAsset;
    final label = this.label;
    final iconRect = iconRectFor(size);
    return Semantics(
      image: true,
      label: semanticLabel,
      child: SizedBox.fromSize(
        size: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GameImage(
              backgroundAsset ?? background.asset,
              fit: BoxFit.fill,
              errorBuilder: (_, _, _) => const ItemIconPlaceholder(),
            ),
            if (label != null)
              Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: kitDisplayStyle(
                    size.width < 60 ? 8 : 10,
                    color: itemIconLabelColor,
                  ).copyWith(height: 1.15),
                ),
              ),
            if (iconAsset != null)
              Positioned.fromRect(
                rect: iconRect,
                child: GameImage(
                  iconAsset,
                  fit: BoxFit.contain,
                  // R-13 2단계 ③: 아이콘이 없으면 배경판 위에 이름 첫 글자(이름이 없으면 배경판만).
                  errorBuilder: (_, _, _) {
                    final initial = GameImagePlaceholder.initialOf(
                      semanticLabel,
                    );
                    return initial == null
                        ? const SizedBox.shrink()
                        : Center(
                            child: Text(
                              initial,
                              key: const ValueKey('item-icon-initial'),
                              style: kitDisplayStyle(
                                size.width < 60 ? 12 : 16,
                                color: itemIconLabelColor,
                              ),
                            ),
                          );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 그림이 없을 때의 빈 상자(r4).
class ItemIconPlaceholder extends StatelessWidget {
  const ItemIconPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    key: ValueKey('item-icon-placeholder'),
    decoration: BoxDecoration(
      color: itemIconPlaceholderColor,
      borderRadius: BorderRadius.all(Radius.circular(4)),
    ),
  );
}

/// 아이템 타일 수량 글자 크기(K0 #28: 시안 `.dsp` 13의 +10%, 알파-1.3 실기 +20%).
const itemTileQuantitySize = 13 * 1.1 * 1.2;

/// 수량 글자 검정 외곽선 두께(path stroke라 글자 밖으로 절반이 보인다).
const itemTileQuantityOutlineWidth = 3.0;

/// 수량 글자 기울임 각도(K0b, 수직에서 잰 도): 칸 외곽 [itemIconOutlinePath]의 80° 변과 같은 10°.
const itemTileQuantitySlantDegrees = 90 - diagonalAngleDegrees;

/// 수량 글자 기울임 비율(아래로 1 갈 때 왼쪽으로 가는 거리 = 1 / tan80). 칸 왼쪽 변(깊이 / 높이)과 같은 값이라
/// 글자 세로획이 칸 왼쪽 변과 평행하다(위가 오른쪽).
final double itemTileQuantitySlant = diagonalCutDepth(1);

/// 아이템 타일 수량 글자(경기천년제목 흰색). 외곽선은 [itemTileQuantityOutlineStyle]을 뒤에 겹친다.
final itemTileQuantityStyle = kitDisplayStyle(
  itemTileQuantitySize,
  color: Colors.white,
);

/// 수량 글자 외곽선 층(같은 글자를 검정 stroke로 그린다).
final itemTileQuantityOutlineStyle = itemTileQuantityStyle.copyWith(
  color: null,
  foreground: Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = itemTileQuantityOutlineWidth
    ..strokeJoin = StrokeJoin.round
    ..color = Colors.black,
);

/// 수량 글자: 검정 외곽선 층 위에 흰 글자. 부모가 준 폭을 넘으면 오른쪽 위 맞춤으로 축소한다.
///
/// 외곽선 층은 [RichText]라서 `find.text`와 의미 트리에는 흰 글자 하나만 보인다.
/// K0b: 두 층을 한 [_ItemTileQuantitySlant] 안에 두어 같은 기울임 변환을 받는다(글꼴 이탤릭이 아니다).
/// 기울인 글자가 차지하는 폭(글자 폭 + 글자 높이 × [itemTileQuantitySlant])을 레이아웃 크기로 내므로 축소도
/// 기울어진 모양 기준이다.
class ItemTileQuantity extends StatelessWidget {
  const ItemTileQuantity(this.quantity, {super.key});

  final String quantity;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.topRight,
    child: _ItemTileQuantitySlant(
      key: const ValueKey('item-tile-quantity-slant'),
      child: Stack(
        children: [
          ExcludeSemantics(
            child: RichText(
              key: const ValueKey('item-tile-quantity-outline'),
              maxLines: 1,
              softWrap: false,
              textScaler: MediaQuery.textScalerOf(context),
              text: TextSpan(
                text: quantity,
                style: itemTileQuantityOutlineStyle,
              ),
            ),
          ),
          Text(
            quantity,
            maxLines: 1,
            softWrap: false,
            style: itemTileQuantityStyle,
          ),
        ],
      ),
    ),
  );
}

/// 수량 글자 기울임 상자. 자식(글자 상자 w×h)을 오른쪽에 두고 위 변을 기준으로 기울여, 아래로 y 갈수록 왼쪽으로
/// y × [itemTileQuantitySlant] 민다. 크기는 (w + h × 비율, h)라 기울어진 아래 왼쪽 끝도 상자 안이고, 오른쪽 위
/// 끝은 기울이기 전 자리 그대로다.
class _ItemTileQuantitySlant extends SingleChildRenderObjectWidget {
  const _ItemTileQuantitySlant({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderItemTileQuantitySlant();
}

class _RenderItemTileQuantitySlant extends RenderShiftedBox {
  _RenderItemTileQuantitySlant() : super(null);

  /// 위 변 기준 기울임(x' = x − 비율 × y).
  static final Matrix4 _shear = Matrix4.identity()
    ..setEntry(0, 1, -itemTileQuantitySlant);

  double get _inset => child!.size.height * itemTileQuantitySlant;

  /// 자식 좌표 → 이 상자 좌표.
  Matrix4 get _childTransform =>
      Matrix4.translationValues(_inset, 0, 0)..multiply(_shear);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    final size = child.getDryLayout(constraints.loosen());
    return constraints.constrain(
      Size(size.width + size.height * itemTileQuantitySlant, size.height),
    );
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(
      Size(child.size.width + _inset, child.size.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      layer = null;
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset + Offset(_inset, 0),
      _shear,
      (context, offset) => context.paintChild(child, offset),
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_childTransform);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintTransform(
      transform: _childTransform,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }
}

/// 아이템 배경 그림 원본 크기(252×204, 80° 평행사변형). 학생 카드 원본(`studentGridCardSourceSize`)과 같다.
const itemBackgroundSourceSize = Size(252, 204);

/// 아이템 선택 외곽선 색(학생 탭 카드 선택 `studentGridCardSelectionColor`와 같은 값).
const itemIconSelectionColor = Color(0xffff72b6);

/// 아이템 칸 외곽 path. 배경 그림이 상자를 채우므로([BoxFit.fill]) 상자 [rect]의 80° 평행사변형이다.
/// 학생 탭 `studentGridCardPath`와 같은 식: 깊이 = min(폭의 25%, 80° 깊이), 원호 모서리 min(12, 짧은 변의 10%).
Path itemIconOutlinePath(Rect rect) {
  final depth = math.min(rect.width * 0.25, diagonalCutDepth(rect.height));
  return diagonalRoundedPolygon([
    Offset(rect.left + depth, rect.top),
    Offset(rect.right, rect.top),
    Offset(rect.right - depth, rect.bottom),
    Offset(rect.left, rect.bottom),
  ], radius: math.min(12, rect.shortestSide * 0.1));
}

/// 선택 외곽선 두께: 학생 탭 작은 카드 1.6과 큰 카드(짧은 변의 2%) 중 큰 값.
double itemIconSelectionWidth(Size size) =>
    math.max(1.6, size.shortestSide * 0.02);

/// 아이템 칸 선택 외곽선(K0 #29). [size] 상자의 [itemIconOutlinePath]를 분홍으로 stroke하고 안은 칠하지 않는다.
class ItemIconSelectionRing extends StatelessWidget {
  const ItemIconSelectionRing({super.key, this.size = ItemIconSizes.s74});

  final Size size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(size: size, painter: const ItemIconSelectionPainter()),
  );
}

/// [ItemIconSelectionRing] painter.
class ItemIconSelectionPainter extends CustomPainter {
  const ItemIconSelectionPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      itemIconOutlinePath(Offset.zero & size),
      Paint()
        ..isAntiAlias = true
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = itemIconSelectionWidth(size)
        ..color = itemIconSelectionColor,
    );
  }

  @override
  bool shouldRepaint(ItemIconSelectionPainter oldDelegate) => false;
}

/// 아이템 타일(74×74): `.pt` 74×60 + 수량 + 충족 막대 + 선택 외곽선([ItemIconSelectionRing]).
class ItemTile extends StatelessWidget {
  const ItemTile({
    super.key,
    required this.quantity,
    this.iconAsset,
    this.background = ItemBackground.basic,
    this.label,
    this.tone,
    this.fraction,
    this.selected = false,
    this.semanticLabel,
  });

  /// 오른쪽 아래 수량 글자.
  final String quantity;
  final String? iconAsset;
  final ItemBackground background;
  final String? label;

  /// 충족 상태. `null`이면 계획 무관이라 막대를 그리지 않는다.
  final CoverageTone? tone;

  /// 보유 / 필요(0~1). 모르면 `null`(빗금).
  final double? fraction;
  final bool selected;
  final String? semanticLabel;

  static const size = Size(74, 74);

  /// 막대 자리(왼쪽 1.5, 위 64, 64.9×4).
  static const barRect = Rect.fromLTWH(1.5, 64, 64.9, 4);

  @override
  Widget build(BuildContext context) {
    final tone = this.tone;
    return Semantics(
      label: semanticLabel,
      selected: selected,
      child: SizedBox.fromSize(
        size: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              top: 0,
              child: ItemIconTile(
                iconAsset: iconAsset,
                background: background,
                size: ItemIconSizes.s74,
                label: label,
              ),
            ),
            if (selected)
              const Positioned(
                left: 0,
                top: 0,
                child: ItemIconSelectionRing(
                  key: ValueKey('item-tile-selection-ring'),
                ),
              ),
            Positioned(
              left: 4,
              right: 5,
              top: 41,
              height: itemTileQuantitySize * 1.2,
              child: ItemTileQuantity(quantity),
            ),
            if (tone != null)
              Positioned.fromRect(
                rect: barRect,
                child: SkewBar.tone(
                  fraction: fraction,
                  tone: tone,
                  height: barRect.height,
                  style: SkewBarStyle.itemTile,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
