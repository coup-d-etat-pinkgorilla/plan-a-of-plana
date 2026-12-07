// 학생 전체 그리드 팝업(PL1, 사용자 피드백 2026-11-02 P4 · P8, 라운드 3 P18도 쓴다).
//
// 트리거([PlanStudentGridPopup.child]: 페이즈 카드 번호, 그룹 행 초상 줄, '…+n' 칩 등)에 마우스를 올리면(누르면 고정)
// 학생 초상 + 이름 그리드 패널을 연다. 바탕은 키트 [KitOverlayAnchor]라 마우스가 패널로 옮겨 가도 닫히지 않고(150ms 유예),
// 바깥 누르기 · Esc로 닫힌다. 같은 그룹([KitOverlayGroup.shared])의 다른 팝오버가 열리면 닫힌다.
// - 위치: 트리거 오른쪽에 열고, 오른쪽에 자리가 없으면 왼쪽에 연다(연 순간 트리거 자리로 정한다). 세로는 키트가 화면
//   (또는 [KitOverlayBounds]) 안으로 민다. 패널 높이는 화면 높이 − 위아래 [planStudentGridPopupMargin]을 넘지 않고,
//   넘치는 학생은 패널 안에서 스크롤한다(`plan-student-grid-popup-scroll`).
// - 키: 패널 `plan-student-grid-popup`, 학생 칸 `plan-student-grid-popup-student-<id>`, 제목 `plan-student-grid-popup-title`.
// - [openOnTap]이 false면 누르기는 트리거를 감싼 위젯(그룹 행 고르기 등)이 받고, 팝업은 올림 · 키보드로만 연다.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../kit/info_popover.dart' show infoPopoverTitleStyle;
import '../kit/kit_overlay.dart';
import '../kit/portrait_strip.dart';

/// 패널과 화면 가장자리 사이 최소 여백.
const planStudentGridPopupMargin = 16.0;

/// 학생 칸 크기(초상 56×46 + 이름 한 줄).
const planStudentGridPopupCell = Size(68, 70);
const planStudentGridPopupGap = 8.0;

/// 한 줄에 놓는 학생 수 상한(학생이 적으면 그 수만큼).
const planStudentGridPopupColumns = 6;

const _padding = EdgeInsets.fromLTRB(14, 12, 14, 12);
const _gap = 12.0;

/// [count]명일 때 패널 폭.
double planStudentGridPopupWidth(int count) {
  final columns = math.max(1, math.min(planStudentGridPopupColumns, count));
  return _padding.horizontal +
      columns * planStudentGridPopupCell.width +
      (columns - 1) * planStudentGridPopupGap;
}

/// 트리거 [trigger](오버레이 좌표)에 폭 [width] 패널을 열 쪽. 오른쪽이 들어가면 오른쪽, 아니면 더 넓은 쪽.
KitOverlaySide planStudentGridPopupSide({
  required Rect trigger,
  required double overlayWidth,
  required double width,
}) {
  final right =
      overlayWidth - planStudentGridPopupMargin - trigger.right - _gap;
  if (right >= width) return KitOverlaySide.right;
  final left = trigger.left - _gap - planStudentGridPopupMargin;
  return left >= width || left > right
      ? KitOverlaySide.left
      : KitOverlaySide.right;
}

/// 학생 전체 그리드 팝업 트리거.
class PlanStudentGridPopup extends StatefulWidget {
  const PlanStudentGridPopup({
    super.key,
    required this.studentIds,
    required this.title,
    required this.child,
    this.nameOf,
    this.openOnTap = true,
    this.semanticLabel,
  });

  final List<String> studentIds;

  /// 패널 제목(예: "페이즈 1 학생"). 뒤에 "· n명"을 붙인다.
  final String title;

  /// 트리거.
  final Widget child;

  /// 학생 이름. 없으면 이름 줄을 그리지 않는다.
  final String Function(String studentId)? nameOf;
  final bool openOnTap;

  /// 트리거 접근성 이름. 없으면 "[title] 전체 보기".
  final String? semanticLabel;

  @override
  State<PlanStudentGridPopup> createState() => _PlanStudentGridPopupState();
}

class _PlanStudentGridPopupState extends State<PlanStudentGridPopup> {
  final _triggerKey = GlobalKey();
  KitOverlaySide _side = KitOverlaySide.right;

  /// 트리거 자리를 보고 열 쪽을 정한다(마우스 올림 · 누르기 · 포커스 때).
  void _place() {
    final box = _triggerKey.currentContext?.findRenderObject();
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox ||
        overlay is! RenderBox ||
        !box.hasSize ||
        !overlay.hasSize) {
      return;
    }
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final side = planStudentGridPopupSide(
      trigger: topLeft & box.size,
      overlayWidth: overlay.size.width,
      width: planStudentGridPopupWidth(widget.studentIds.length),
    );
    if (side != _side) setState(() => _side = side);
  }

  @override
  Widget build(BuildContext context) {
    final placement = _side == KitOverlaySide.left
        ? const KitOverlayPlacement.left(gap: _gap)
        : const KitOverlayPlacement.right(gap: _gap);
    return MouseRegion(
      onEnter: (_) => _place(),
      child: Listener(
        onPointerDown: (_) => _place(),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (focused) {
            if (focused) _place();
          },
          child: KitOverlayAnchor(
            placement: placement,
            openOnTap: widget.openOnTap,
            semanticLabel: widget.semanticLabel ?? '${widget.title} 전체 보기',
            panelLabel: widget.title,
            triggerBuilder: (context, state) =>
                KeyedSubtree(key: _triggerKey, child: widget.child),
            panelBuilder: _panel,
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final ids = widget.studentIds;
    final nameOf = widget.nameOf;
    final maxHeight = math.max(
      planStudentGridPopupCell.height + _padding.vertical,
      MediaQuery.sizeOf(context).height - planStudentGridPopupMargin * 2,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: KitOverlayPanel(
        key: const ValueKey('plan-student-grid-popup'),
        width: planStudentGridPopupWidth(ids.length),
        padding: _padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.title} · ${ids.length}명',
              key: const ValueKey('plan-student-grid-popup-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: infoPopoverTitleStyle,
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                key: const ValueKey('plan-student-grid-popup-scroll'),
                child: Wrap(
                  spacing: planStudentGridPopupGap,
                  runSpacing: planStudentGridPopupGap,
                  children: [
                    for (final id in ids)
                      SizedBox(
                        key: ValueKey('plan-student-grid-popup-student-$id'),
                        width: planStudentGridPopupCell.width,
                        height: nameOf == null
                            ? 46
                            : planStudentGridPopupCell.height,
                        child: Column(
                          children: [
                            PortraitStrip(
                              studentIds: [id],
                              maxVisible: 1,
                              portraitSize: const Size(56, 46),
                            ),
                            if (nameOf != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                nameOf(id),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: kitPopoverTextStyle.copyWith(
                                  fontSize: AppType.microSize,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
