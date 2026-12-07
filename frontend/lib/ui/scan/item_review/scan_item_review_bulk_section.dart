part of 'scan_item_review_board.dart';

// R-41 F9 일괄 승인 확인 단계(가운데 목록 자리, 같은 평행사변형 안): 제목 `n줄을 승인합니다 — 달라진 m줄` · 빠지는 줄 요약 ·
// 저장값과 달라진 줄(위, 줄마다 이전 → 이번 값과 B-3① 수량 조각 그림 — 보이는 줄만 지어 그 줄만 지연 요청, 검사기와 같은
// 요청 캐시) · 그대로인 줄 한 줄 · `n줄 승인`(초점, Enter · Space) / `취소`(Esc). 확인해도 승인만 한다 — 인벤토리 저장은
// 지금 주 버튼이 한다. 줄은 목록과 같은 translate 규칙([diagonalScrollRowSlot])으로 사선을 따라 민다.

/// 달라진 줄 높이 · 줄 사이.
const _bulkRowHeight = 58.0;
const _bulkRowGap = 8.0;

/// 확인 단계 고정 줄(시안 크기): 제목 · 요약 · 목록 위 끝 · 단추 줄.
const _bulkHeaderHeight = ScanItemReviewMetrics.groupHeaderHeight;
const _bulkNoteTop = 42.0;
const _bulkNoteHeight = 24.0;
const _bulkListTop = 74.0;
const _bulkActionHeight = 38.0;
const _bulkActionBottomGap = 4.0;
const _bulkActionGap = 10.0;

class _BulkConfirmPanel extends StatefulWidget {
  const _BulkConfirmPanel({required this.board, required this.plan});

  final _ScanItemReviewBoardState board;
  final ScanItemBulkPlan plan;

  @override
  State<_BulkConfirmPanel> createState() => _BulkConfirmPanelState();
}

class _BulkConfirmPanelState extends State<_BulkConfirmPanel> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final board = widget.board;
    final plan = widget.plan;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape):
            board._closeBulkConfirm,
      },
      child: Semantics(
        container: true,
        label: '일괄 승인 확인 · ${plan.title}',
        child: LayoutBuilder(
          key: const ValueKey('scan-item-bulk-panel'),
          builder: (context, constraints) =>
              _layout(constraints.biggest, board, plan),
        ),
      ),
    );
  }

  Widget _layout(
    Size size,
    _ScanItemReviewBoardState board,
    ScanItemBulkPlan plan,
  ) {
    final width = size.width;
    final height = size.height;

    /// 목록과 같은 translate 자리(패널 바닥 기준 사선).
    DiagonalScrollRowSlot slot(double top, double rowHeight) =>
        diagonalScrollRowSlot(
          mode: DiagonalScrollMode.translate,
          viewportWidth: width,
          viewportHeight: height,
          rowTop: top,
          rowHeight: rowHeight,
          scrollOffset: 0,
          horizontalInset: ScanItemReviewMetrics.listHorizontalInset,
          scrollbarReserve: ScanItemReviewMetrics.listScrollbarReserve,
        );

    Widget placed(double top, double rowHeight, Widget child) {
      final at = slot(top, rowHeight);
      return Positioned(
        left: at.left + ScanItemReviewMetrics.groupHeaderInset,
        top: top,
        width: math.max(0.0, at.width - ScanItemReviewMetrics.groupHeaderInset),
        height: rowHeight,
        child: child,
      );
    }

    final actionTop = math.max(
      _bulkListTop,
      height - _bulkActionBottomGap - _bulkActionHeight,
    );
    final listHeight = math.max(0.0, actionTop - _bulkActionGap - _bulkListTop);
    final list = slot(_bulkListTop, listHeight);
    final note = plan.note;
    final proposalNote = plan.proposalNote;
    final noteText = Text(
      note ?? '빠지는 줄이 없습니다',
      key: const ValueKey('scan-item-bulk-note'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _body(AppType.bodySmallSize, color: _muted),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        placed(
          0,
          _bulkHeaderHeight,
          _SubHeader(
            title: plan.title,
            titleKey: const ValueKey('scan-item-bulk-title'),
            note: '저장값과 달라진 줄을 위에 모았습니다 · 이전 → 이번',
          ),
        ),
        placed(
          _bulkNoteTop,
          _bulkNoteHeight,
          Align(
            alignment: Alignment.centerLeft,
            // R-45(나): 순서로 채운 칸은 수량 줄과 따로 센다(호박 글자 · 앞). 없으면 지금 그대로다.
            child: proposalNote == null
                ? noteText
                : Row(
                    children: [
                      Flexible(
                        child: Text(
                          proposalNote,
                          key: const ValueKey('scan-item-bulk-proposals'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _body(
                            AppType.bodySmallSize,
                            weight: FontWeight.w600,
                            color: _warnText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: noteText),
                    ],
                  ),
          ),
        ),
        // 목록 viewport: 바깥 자리에서 안쪽 여백만큼 넓혀 두면 안쪽 translate가 패널 사선과 이어진다.
        Positioned(
          left: list.left - ScanItemReviewMetrics.listHorizontalInset,
          top: _bulkListTop,
          width:
              list.width +
              ScanItemReviewMetrics.listHorizontalInset * 2 +
              ScanItemReviewMetrics.listScrollbarReserve,
          height: listHeight,
          child: _list(board, plan),
        ),
        placed(
          actionTop,
          _bulkActionHeight,
          Row(
            children: [
              TonalButton(
                key: const ValueKey('scan-item-bulk-confirm'),
                label: plan.confirmLabel,
                semanticLabel: '${plan.title} · 승인합니다(인벤토리 저장은 적용 버튼)',
                icon: Icons.check_rounded,
                variant: TonalButtonVariant.primary,
                height: _bulkActionHeight,
                focusNode: board._bulkConfirmFocus,
                onPressed:
                    plan.confirmable &&
                        !board._applying &&
                        !board._assigningProposals
                    ? () => board._confirmBulk(plan)
                    : null,
              ),
              const SizedBox(width: 10),
              TonalButton(
                key: const ValueKey('scan-item-bulk-cancel'),
                label: '취소',
                semanticLabel: '일괄 승인 취소',
                variant: TonalButtonVariant.ghost,
                height: _bulkActionHeight,
                onPressed: board._closeBulkConfirm,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  '승인만 합니다 · 인벤토리 저장은 적용 버튼으로 합니다',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(AppType.bodySmallSize, color: _muted),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 달라진 줄 목록(보이는 줄만 짓는다) + 끝에 그대로인 줄 한 줄. 줄마다 스크롤 위치로 사선 자리를 다시 잡는다.
  Widget _list(_ScanItemReviewBoardState board, ScanItemBulkPlan plan) {
    final changed = plan.changed;
    // R-45(나): 달라진 줄 아래에 순서로 채운 칸(칸 그림 → 제안 품목 그림), 그 아래 그대로인 줄 한 줄.
    final proposals = plan.proposals;
    final unchanged = plan.unchanged.length;
    final itemCount =
        changed.length + proposals.length + (unchanged > 0 ? 1 : 0);
    if (itemCount == 0) {
      return Padding(
        padding: const EdgeInsets.only(
          left:
              ScanItemReviewMetrics.listHorizontalInset +
              ScanItemReviewMetrics.groupHeaderInset,
        ),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text(
            '승인할 줄이 없습니다',
            key: const ValueKey('scan-item-bulk-empty'),
            maxLines: 1,
            style: _body(AppType.bodySize, color: _muted),
          ),
        ),
      );
    }
    const extent = _bulkRowHeight + _bulkRowGap;
    return LayoutBuilder(
      builder: (context, constraints) => DiagonalScrollbar(
        keyPrefix: 'scan-item-bulk-list',
        controller: _scroll,
        contentExtent: itemCount * extent,
        frame: DiagonalScrollViewport.frameFor(DiagonalScrollMode.translate),
        child: ListView.builder(
          key: const ValueKey('scan-item-bulk-list'),
          controller: _scroll,
          primary: false,
          itemCount: itemCount,
          itemExtent: extent,
          itemBuilder: (context, index) => AnimatedBuilder(
            animation: _scroll,
            builder: (context, _) {
              final at = diagonalScrollRowSlot(
                mode: DiagonalScrollMode.translate,
                viewportWidth: constraints.maxWidth,
                viewportHeight: constraints.maxHeight,
                rowTop: index * extent,
                rowHeight: _bulkRowHeight,
                scrollOffset: _scroll.hasClients ? _scroll.offset : 0,
                horizontalInset: ScanItemReviewMetrics.listHorizontalInset,
                scrollbarReserve: ScanItemReviewMetrics.listScrollbarReserve,
              );
              final Widget row;
              if (index >= changed.length &&
                  index < changed.length + proposals.length) {
                row = _BulkProposalRow(
                  cell: proposals[index - changed.length],
                );
              } else if (index >= changed.length) {
                row = Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '그대로 $unchanged줄 · 저장값과 같은 값으로 승인합니다',
                    key: const ValueKey('scan-item-bulk-unchanged'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySize, color: _muted),
                  ),
                );
              } else {
                final cell = changed[index];
                row = _BulkRow(
                  cell: cell,
                  value: board._value(cell),
                  lowConfidence: scanItemLowConfidence(cell),
                  // 보이는 줄만 지은다(ListView) — 조각 그림도 보이는 줄만 요청한다.
                  crop: board._cropRequest(cell),
                );
              }
              // 화면 밖 줄은 run이 음수일 수 있다(목록 viewport와 같다) — Positioned로 민다.
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: at.left,
                    top: 0,
                    width: at.width,
                    height: _bulkRowHeight,
                    child: row,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 달라진 줄 하나(h58): 아이콘 · `기술 노트 · 밀레니엄 (최상급)` · (신뢰도 낮으면 `확인 필요`) · 이전 → 이번 값(+n) · 수량 조각 그림.
class _BulkRow extends StatelessWidget {
  const _BulkRow({
    required this.cell,
    required this.value,
    required this.lowConfidence,
    required this.crop,
  });

  final ScanItemCell cell;
  final int? value;
  final bool lowConfidence;

  /// 조각 그림 요청(요청 함수가 없으면 null — 자리가 없다).
  final _CropRequest? crop;

  @override
  Widget build(BuildContext context) {
    final tier = cell.tier;
    final tierLabel = tier == null
        ? null
        : scanItemTierLabel(cell.kind.profile, tier);
    final title =
        '${cell.kind.label} · ${cell.name}'
        '${tierLabel == null ? '' : ' ($tierLabel)'}';
    final value = this.value;
    final previous = cell.previous;
    final delta = value == null || previous == null ? null : value - previous;
    final crop = this.crop;
    return Semantics(
      container: true,
      label:
          '$title · 저장 ${_quantityText(previous)} → 이번 ${_quantityText(value)}'
          '${lowConfidence ? ' · 확인 필요' : ''}',
      child: SizedBox(
        key: ValueKey('scan-item-bulk-row-${cell.id}'),
        height: _bulkRowHeight,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: _tileFill,
            borderRadius: BorderRadius.all(Radius.circular(6)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                _ItemIcon(cell: cell, size: const Size(52, 42)),
                const SizedBox(width: 12),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _body(
                            AppType.bodySize,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (lowConfidence) ...[
                        const SizedBox(width: 8),
                        BaChip(
                          key: ValueKey('scan-item-bulk-low-${cell.id}'),
                          label: '확인 필요',
                          tone: AppTones.warn,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                KeyedSubtree(
                  key: ValueKey('scan-item-bulk-value-${cell.id}'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _quantityText(previous),
                        maxLines: 1,
                        style: _body(AppType.bodySize, color: _muted),
                      ),
                      const SizedBox(width: 6),
                      Text('→', style: _body(AppType.bodySize, color: _muted)),
                      const SizedBox(width: 6),
                      Text(
                        _quantityText(value),
                        maxLines: 1,
                        style: _body(
                          AppType.titleMediumSize,
                          weight: AppType.bold,
                        ),
                      ),
                      if (delta != null && delta != 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          delta > 0 ? '+$delta' : '−${-delta}',
                          maxLines: 1,
                          style: _body(
                            AppType.bodySmallSize,
                            weight: FontWeight.w700,
                            color: delta > 0 ? _plus : AppColors.danger,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (crop != null) ...[
                  const SizedBox(width: 14),
                  _QuantityCropBox(
                    key: ValueKey('scan-item-bulk-crop-${crop.key}'),
                    request: crop,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// R-45(나) 순서로 채운 칸 하나(h58): 칸 그림(원래 캡처) → 제안 품목 그림 · `장비 · 슬롯 n` · `순서로 채움` 칩 · 제안 이름.
/// 확인하면 이 품목으로 지정만 한다(수량은 지정 뒤 새 revision에서 다시 검토).
class _BulkProposalRow extends StatelessWidget {
  const _BulkProposalRow({required this.cell});

  final ScanItemCell cell;

  @override
  Widget build(BuildContext context) {
    final slot = cell.slot!;
    final name = scanItemProposalName(cell);
    final title = '${cell.kind.label} · ${slot.slot + 1}번째 칸';
    return Semantics(
      container: true,
      label: '$title · $scanItemOrderFilledLabel · 제안 $name',
      child: SizedBox(
        key: ValueKey('scan-item-bulk-proposal-${cell.id}'),
        height: _bulkRowHeight,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: _tileFill,
            borderRadius: BorderRadius.all(Radius.circular(6)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                _ProposalPair(cell: cell, itemSize: const Size(52, 42)),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySize, weight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                const BaChip(label: scanItemOrderFilledLabel, tone: AppTones.warn),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '제안 $name',
                    key: ValueKey('scan-item-bulk-proposal-name-${cell.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySize, color: _muted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
