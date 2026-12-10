// 통계 차트 이름 옆 아이템 아이콘(ST1 G5 · G7 · G8, 사용자 피드백 2026-11-02 2차)과 C2 확장 점 아이콘(G6).
//
// 차트는 캔버스에 그리므로(키트 [StatChartFrame]) 아이콘 그림은 위젯으로 그 위에 얹는다. 자리는 차트 설계 좌표(viewBox)
// rect이고 프레임 배율을 곱해 놓는다. 그림은 앱의 아이템 아이콘 위젯(키트 [ItemIconTile] `.pt`)과 자산 경로 규칙
// ([planningResourceIconAsset])을 쓴다. 경로가 없는 품목(예: 엘리그마 — XB 공급 대기)은 아이콘 자리를 만들지 않아 지금처럼
// 이름만이다(빈 칸 · 깨진 그림 0). 아이콘은 누르기를 받지 않는다(행 · 점 누르기는 아래 프레임이 받는다).
import 'package:flutter/material.dart';

import '../inventory/inventory_view_model.dart';
import '../kit/game_image.dart';
import '../kit/item_background_rule.dart';
import '../kit/item_icon_tile.dart';
import '../models/planning_resource_assets.dart';

/// 이름 옆 아이콘 크기(설계 좌표 높이, 폭은 `.pt` 비율 42:34). C1 · B3 행은 20 · 18, B2 행은 18.
Size statisticsChartIconSize(double height) =>
    Size(height * ItemIconSizes.s42.width / ItemIconSizes.s42.height, height);

/// 이름과 아이콘 사이(설계 좌표).
const statisticsChartIconGap = 4.0;

/// [view]의 아이콘 경로. 없으면 null(아이콘 자리를 만들지 않는다).
String? statisticsItemIconAsset(InventoryItemView view) =>
    planningResourceIconAsset(
      category: view.item.category,
      itemId: view.item.itemId,
    );

/// 이름 옆 아이콘 하나(설계 좌표 [rect]).
typedef StatisticsChartIcon = ({String key, String asset, Rect rect});

/// [chart](설계 좌표 [viewBox] · 배율 [scale]의 프레임) 위에 [icons]를 얹는다.
class StatisticsChartWithIcons extends StatelessWidget {
  const StatisticsChartWithIcons({
    super.key,
    required this.viewBox,
    required this.scale,
    required this.icons,
    required this.chart,
  });

  final Size viewBox;
  final double scale;
  final List<StatisticsChartIcon> icons;
  final Widget chart;

  @override
  Widget build(BuildContext context) {
    if (icons.isEmpty) return chart;
    return SizedBox.fromSize(
      size: viewBox * scale,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: chart),
          for (final icon in icons)
            Positioned.fromRect(
              key: ValueKey(icon.key),
              rect: Rect.fromLTWH(
                icon.rect.left * scale,
                icon.rect.top * scale,
                icon.rect.width * scale,
                icon.rect.height * scale,
              ),
              child: IgnorePointer(
                child: ItemIconTile(
                  iconAsset: icon.asset,
                  // 1.0.1 A2 V6′: 인벤토리와 같은 등급 배경.
                  background: itemBackgroundForIconAsset(icon.asset),
                  size: icon.rect.size * scale,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// C2 확장 점 아이콘(원으로 자른 아이템 그림, ST1 G6). 원 바탕 · 테두리는 painter가 그린다(인벤토리 S2 확장과 같은 나눔).
/// 그림이 없으면 아무것도 그리지 않는다.
class StatisticsPointIcon extends StatelessWidget {
  const StatisticsPointIcon({super.key, required this.asset});

  final String asset;

  @override
  Widget build(BuildContext context) => ClipOval(
    child: GameImage(
      asset,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  );
}
