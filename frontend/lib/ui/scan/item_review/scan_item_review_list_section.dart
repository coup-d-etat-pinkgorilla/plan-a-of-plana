part of 'scan_item_review_board.dart';

// 가운데 칸 목록(S2): 제목 줄(종류 탭 · 범위 칩) · 분류 버튼 4개 · 사선 스크롤 목록(종류 · 티어 소제목 · 칸 타일 줄) · 범례 ·
// 주 버튼 + `.plain` 설명(적용 뒤에는 결과 글자). R-41 F9: 설명 앞 `읽힌 줄 모두 승인` 단추, 누르면 목록 자리에 확인 단계.

/// 목록 항목.
sealed class _ListItem {
  const _ListItem();

  double get height;
}

class _HeaderItem extends _ListItem {
  const _HeaderItem(this.section);

  final _GroupSection section;

  @override
  double get height => ScanItemReviewMetrics.groupHeaderItemHeight;
}

class _EmptyItem extends _ListItem {
  const _EmptyItem(this.section);

  final _EmptySection section;

  @override
  double get height => ScanItemReviewMetrics.emptyKindItemHeight;
}

/// 칸 타일 한 줄. [last]면 다음 소제목까지 22, 아니면 다음 줄까지 13.
class _TileRowItem extends _ListItem {
  const _TileRowItem(this.cells, {required this.last});

  final List<ScanItemCell> cells;
  final bool last;

  @override
  double get height =>
      ScanItemReviewMetrics.tileHeight +
      (last
          ? ScanItemReviewMetrics.tileRowGapAfterGroup
          : ScanItemReviewMetrics.tileGap);
}

/// 1.0.1 I-C1(EV K3 · CM 12:00 A4): 적용 단추 옆 기본 안내 — 맞게 읽힌 칸도 대부분 '확인 필요'로 나오므로, 게임 화면과
/// 같으면 왼쪽 일괄 승인 단추(`읽힌 n줄 모두 승인`)로 한 번에 승인하라고 먼저 말한다. 남긴 칸이 이전 값으로 남는다는 것은
/// 그대로다. 두 줄(`maxLines: 2`) 안에 들도록 짧게 쓴다(첫 판은 둘째 줄 끝이 잘렸다).
const scanItemApplyNoteText =
    "맞게 읽힌 칸도 대부분 '확인 필요'로 나옵니다. 게임 화면과 같으면 왼쪽 단추로 한 번에 승인하고, "
    '남긴 칸은 이전 값으로 둡니다.';

/// R-30 미관측 줄 높이 · 줄 사이 · 한 줄 글자(접힌 묶음 · 제안 안 함 이유) 높이.
const _absenceRowHeight = 58.0;
const _absenceRowGap = 8.0;
const _absenceLineHeight = 36.0;

/// R-30 미관측 묶음 소제목.
class _AbsenceHeaderItem extends _ListItem {
  const _AbsenceHeaderItem(this.section);

  final _AbsenceSection section;

  @override
  double get height => ScanItemReviewMetrics.groupHeaderItemHeight;
}

/// R-30 미관측 줄 하나. [last]면 다음 소제목까지 22.
class _AbsenceRowItem extends _ListItem {
  const _AbsenceRowItem(this.absence, {required this.last});

  final ScanItemAbsence absence;
  final bool last;

  @override
  double get height =>
      _absenceRowHeight +
      (last ? ScanItemReviewMetrics.tileRowGapAfterGroup : _absenceRowGap);
}

/// R-30 미관측 묶음의 한 줄 글자: 접힌 묶음(`n개 품목 · 펼치기`) 또는 0 제안을 하지 않은 이유.
class _AbsenceLineItem extends _ListItem {
  const _AbsenceLineItem(this.section, this.text, {this.toggles = false});

  final _AbsenceSection section;
  final String text;
  final bool toggles;

  @override
  double get height =>
      _absenceLineHeight + ScanItemReviewMetrics.tileRowGapAfterGroup;
}

/// 줄 하나에 드는 타일 수(폭 [width] 안, 피치 124 + 13).
int _tilesPerRow(double width) => math.max(
  1,
  ((width + ScanItemReviewMetrics.tileGap) /
          (ScanItemReviewMetrics.tileWidth + ScanItemReviewMetrics.tileGap))
      .floor(),
);

List<_ListItem> _listItems(List<_Section> sections, int perRow) {
  final items = <_ListItem>[];
  for (final section in sections) {
    switch (section) {
      case _EmptySection():
        items.add(_EmptyItem(section));
      case _GroupSection(:final cells):
        items.add(_HeaderItem(section));
        for (var start = 0; start < cells.length; start += perRow) {
          final end = math.min(cells.length, start + perRow);
          items.add(
            _TileRowItem(cells.sublist(start, end), last: end == cells.length),
          );
        }
      case _AbsenceSection(:final rows, :final withheld, :final collapsed):
        items.add(_AbsenceHeaderItem(section));
        if (withheld != null) {
          items.add(_AbsenceLineItem(section, withheld));
        } else if (collapsed) {
          items.add(
            _AbsenceLineItem(
              section,
              '${rows.length}개 품목 · 펼치기',
              toggles: true,
            ),
          );
        } else {
          for (final (index, absence) in rows.indexed) {
            items.add(_AbsenceRowItem(absence, last: index == rows.length - 1));
          }
        }
    }
  }
  return items;
}

class _ListSection extends StatelessWidget {
  const _ListSection({
    required this.size,
    required this.board,
    required this.view,
  });

  final Size size;
  final _ScanItemReviewBoardState board;
  final _BoardView view;

  @override
  Widget build(BuildContext context) {
    final points = _polygon(size, scanItemReviewListSectionId);
    final top = points[0].dy;
    final bottom = points[3].dy;
    final scale = ScanItemReviewMetrics.scaleFor(bottom - top);
    double leftEdge(double y) => _edgeX(points[0], points[3], y);
    double rightEdge(double y) => _edgeX(points[1], points[2], y);

    /// 줄 하나(왼쪽은 줄 아래 높이의 사선에서, 오른쪽은 줄 위 높이의 사선에서 [gap]).
    Rect band(double offset, double height, double gap, {double? rightGap}) {
      final y = top + offset * scale;
      final h = height * scale;
      final left = leftEdge(y + h) + gap * scale;
      return Rect.fromLTRB(
        left,
        y,
        math.max(left, rightEdge(y) - (rightGap ?? gap) * scale),
        y + h,
      );
    }

    // X5U: 신고 띠가 있으면 제목 · 분류 · 목록 위 끝을 띠 아래로 내린다(없으면 0 — 배치 그대로).
    final reportBand = board.widget.reportBand;
    final shift = reportBand == null ? 0.0 : scanReportBandShift;
    final titleLeft = points[0].dx + ScanItemReviewMetrics.titleLeftInset;
    final titleRight = points[1].dx - ScanItemReviewMetrics.titleRightInset;
    final listTop = top + (ScanItemReviewMetrics.listTop + shift) * scale;
    final listBottom = math.max(
      listTop,
      top + ScanItemReviewMetrics.listBottom * scale,
    );
    final inset = ScanItemReviewMetrics.listHorizontalInset * scale;
    final listLeft =
        leftEdge(listBottom) +
        ScanItemReviewMetrics.tileEdgeGap * scale -
        inset;
    final listRight = math.max(
      listLeft,
      rightEdge(listTop) -
          ScanItemReviewMetrics.bandEdgeGap * scale +
          inset +
          ScanItemReviewMetrics.listScrollbarReserve * scale,
    );
    // 타일 줄 폭(시안 크기): viewport 폭 − 안쪽 − 스크롤바 − 바닥 행이 레일에 닿는 만큼(키트 translate 기준 폭과 같은 식).
    final viewportWidth = (listRight - listLeft) / scale;
    final viewportHeight = (listBottom - listTop) / scale;
    final rowWidth =
        viewportWidth -
        ScanItemReviewMetrics.listHorizontalInset * 2 -
        ScanItemReviewMetrics.listScrollbarReserve -
        diagonalRowResizeReduction(
          viewportHeight: viewportHeight,
          rowHeight: ScanItemReviewMetrics.tileHeight,
        );
    final items = _listItems(view.sections, _tilesPerRow(rowWidth));
    final filter = board._filter;
    final kindKey = board._kind?.wireName ?? 'all';
    final applyBand = band(
      ScanItemReviewMetrics.applyTop,
      ScanItemReviewMetrics.applyHeight,
      ScanItemReviewMetrics.bandEdgeGap,
    );
    final applyRight = math.min(
      applyBand.right,
      applyBand.left + ScanItemReviewMetrics.applyWidth * scale,
    );
    final plainLeft = applyRight + ScanItemReviewMetrics.plainGap * scale;
    final plainRight = math.max(
      plainLeft,
      rightEdge(applyBand.top) - ScanItemReviewMetrics.bandEdgeGap * scale,
    );
    // SEV1: 끝나지 않은 종류의 칸은 적용 대상이 아니다(승인 · 확인 필요 · 건너뜀 수에서 빼고 부제에 종류로 알린다). 범위 안에
    // 완료 종류 칸이 하나도 없으면 부제는 이유 한 줄이다. SEV2: 빠진 종류도 없으면(빈 끝 상태) `적용할 칸이 없습니다`다.
    final applicable = [
      for (final cell in view.scopeCells)
        if (scanItemKindApplicable(cell.kind)) cell,
    ];
    final excluded = [
      for (final kind in view.scopeKinds)
        if (!scanItemKindApplicable(kind))
          if (view.cellsByKind[kind.profile.wireName]?.length case final cells?
              when cells > 0)
            (kind.label, cells),
    ];
    final approved = [
      for (final cell in applicable)
        if (board._approved(cell)) cell,
    ];
    // R-30: 확인 상자를 켠 미관측 줄(적용할 수 있는 종류만)도 적용 줄이다. 끈 줄은 세지 않는다.
    final absences = [
      for (final kind in view.scopeKinds)
        if (scanItemKindApplicable(kind))
          for (final absence
              in view.absencesByKind[kind.profile.wireName] ?? const [])
            if (board._absenceChecked(absence)) absence,
    ];
    final unapprovedReview = [
      for (final cell in applicable)
        if (cell.reviewGroup && !board._approved(cell)) cell,
    ];
    final review = unapprovedReview.length;
    final skipped = applicable.where(board._skipped).length;
    final progress = board._progress;
    final outcome = board._outcome;
    final notice = board._notice;
    final canApply =
        (approved.isNotEmpty || absences.isNotEmpty) &&
        !board._applying &&
        !board._assigningProposals &&
        !board._bulkConfirming &&
        board._startRevision != null;
    // R-41 F9: 일괄 승인 계획(범위 안 종류, 분류와 상관없음).
    final bulk = board._bulkPlan(view);
    final confirming = board._bulkConfirming;
    final children = <Widget>[
      if (reportBand != null)
        Positioned.fromRect(
          rect: band(
            scanReportBandTop,
            scanReportBandHeight,
            scanReportBandLeftGap,
            rightGap: scanReportBandRightGap,
          ),
          child: SectionScaledBox(scale: scale, child: reportBand),
        ),
      Positioned(
        left: titleLeft,
        top: top + (ScanItemReviewMetrics.titleTop + shift) * scale,
        width: math.max(0.0, titleRight - titleLeft),
        height: ScanItemReviewMetrics.titleHeight * scale,
        child: SectionScaledBox(
          scale: scale,
          child: _TitleRow(board: board, view: view),
        ),
      ),
      ..._filterButtons(
        band(
          ScanItemReviewMetrics.filterTop + shift,
          ScanItemReviewMetrics.filterHeight,
          ScanItemReviewMetrics.bandEdgeGap,
        ),
        scale,
      ),
      Positioned(
        left: listLeft,
        top: listTop,
        width: listRight - listLeft,
        height: listBottom - listTop,
        child: SectionScaledBox(
          scale: scale,
          child: confirming
              ? _BulkConfirmPanel(board: board, plan: bulk)
              : items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.only(
                    left:
                        ScanItemReviewMetrics.listHorizontalInset +
                        ScanItemReviewMetrics.groupHeaderInset,
                    top: 8,
                  ),
                  child: Text(
                    '이 분류에 든 칸이 없습니다',
                    key: const ValueKey('scan-item-list-empty'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySize, color: _muted),
                  ),
                )
              : DiagonalScrollViewport(
                  // 종류 · 분류마다 다른 내용이라 viewport를 새로 만든다(키트 주의: build 중 offset을 읽는다).
                  key: ValueKey('scan-item-list-$kindKey-${filter.name}'),
                  keyPrefix: 'scan-item-list-$kindKey-${filter.name}',
                  itemCount: items.length,
                  itemHeight: (index) => items[index].height,
                  itemGap: 0,
                  verticalInset: 0,
                  horizontalInset: ScanItemReviewMetrics.listHorizontalInset,
                  scrollbarReserve: ScanItemReviewMetrics.listScrollbarReserve,
                  // C8(SC1): 키트 외곽 틀(IV1 4절 "켜도 맞음") — translate 행이라 평행사변형.
                  frame: DiagonalScrollViewport.frameFor(
                    DiagonalScrollMode.translate,
                  ),
                  itemBuilder: (context, index) =>
                      _item(items[index], view.selected?.id),
                ),
        ),
      ),
      Positioned.fromRect(
        rect: band(
          ScanItemReviewMetrics.legendHeaderTop,
          ScanItemReviewMetrics.groupHeaderHeight,
          ScanItemReviewMetrics.subHeaderEdgeGap,
        ),
        child: SectionScaledBox(
          scale: scale,
          child: const _SubHeader(title: '표시'),
        ),
      ),
      Positioned.fromRect(
        rect: band(
          ScanItemReviewMetrics.legendTop,
          ScanItemReviewMetrics.legendHeight,
          ScanItemReviewMetrics.subHeaderEdgeGap,
        ),
        child: SectionScaledBox(scale: scale, child: const _Legend()),
      ),
      Positioned.fromRect(
        rect: Rect.fromLTRB(
          applyBand.left,
          applyBand.top,
          applyRight,
          applyBand.bottom,
        ),
        child: SectionScaledBox(
          scale: scale,
          child: TutorialTarget(
            id: TutorialTargets.itemReviewApplyApproved,
            child: _ApplyButton(
              title: '승인한 ${approved.length + absences.length}칸 인벤토리에 적용',
              subtitle: progress != null
                  ? '적용 중 · ${progress.done} / ${progress.total}종류'
                  : applicable.isEmpty && excluded.isNotEmpty
                  ? scanItemApplyBlockedReason
                  : applicable.isEmpty
                  ? scanItemApplyEmptySubtitle
                  : scanItemApplySubtitle(
                      review: review,
                      skipped: skipped,
                      excluded: excluded,
                      // ㉓ 10: 남는 검토 칸을 갈래별로 센다(승인 대기 · K 선택 · 수량 미판독 · 품목 미식별).
                      reasons: scanItemReviewReasonCounts(unapprovedReview),
                    ),
              onPressed: canApply ? () => board._apply(view) : null,
            ),
          ),
        ),
      ),
      Positioned.fromRect(
        rect: Rect.fromLTRB(
          plainLeft,
          applyBand.top,
          plainRight,
          applyBand.bottom,
        ),
        child: SectionScaledBox(
          scale: scale,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 21.6),
            child: Row(
              children: [
                // R-41 F9: 확인 단계를 여는 단추(좁으면 줄인다). 새로 승인할 줄이 없거나 적용 · 확인 중이면 꺼진다.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: TonalButton(
                      key: const ValueKey('scan-item-bulk-approve'),
                      // R-94: 누르기 전에 몇 줄이 승인되는지 단추에 보인다.
                      label: scanItemBulkButtonText(bulk),
                      semanticLabel:
                          '${scanItemBulkButtonText(bulk)} · 확인 단계에서 '
                          '${bulk.count}줄 · 달라진 ${bulk.changed.length}줄을 봅니다',
                      icon: Icons.done_all_rounded,
                      height: 38,
                      horizontalPadding: 14,
                      fontSize: AppType.bodySmallSize,
                      onPressed:
                          bulk.actionable &&
                              !board._applying &&
                              !board._assigningProposals &&
                              !confirming
                          ? board._openBulkConfirm
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      outcome?.text ??
                          notice ??
                          scanItemApplyNoteText,
                      key: const ValueKey('scan-item-apply-note'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _body(
                        12.5,
                        color: outcome?.stopped == true
                            ? AppColors.danger
                            : outcome != null
                            ? _plus
                            : _muted,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ];
    return SectionFrame(
      section: scanItemReviewSection(scanItemReviewListSectionId),
      surfaceKey: const ValueKey('scan-item-review-list-surface'),
      children: children,
    );
  }

  /// 분류 버튼 4개: 같은 폭, 평행사변형 변 사이 [ScanItemReviewMetrics.filterGap].
  List<Widget> _filterButtons(Rect band, double scale) {
    final filters = scanItemFilterButtons(view.counts, board._filter);
    final cut = diagonalCutDepth(band.height);
    final gap = ScanItemReviewMetrics.filterGap * scale;
    final width =
        (band.width + (filters.length - 1) * (cut - gap)) / filters.length;
    final pitch = width - cut + gap;
    return [
      for (final (index, filter) in filters.indexed)
        Positioned(
          left: band.left + pitch * index,
          top: band.top,
          width: math.max(0.0, width),
          height: band.height,
          child: SectionScaledBox(
            scale: scale,
            child: _FilterButton(
              filter: filter,
              count: view.counts[filter] ?? 0,
              selected: board._filter == filter,
              onPressed: () => board._setFilter(filter),
            ),
          ),
        ),
    ];
  }

  Widget _item(_ListItem item, String? selectedId) => switch (item) {
    _HeaderItem(:final section) => Padding(
      padding: const EdgeInsets.only(
        left: ScanItemReviewMetrics.groupHeaderInset,
        right: ScanItemReviewMetrics.groupHeaderInset,
        bottom: ScanItemReviewMetrics.groupHeaderGap,
      ),
      child: _SubHeader(
        key: ValueKey(
          'scan-item-group-${section.kind.profile.wireName}-'
          '${section.unidentified ? 'unidentified' : section.cells.first.tier ?? 'none'}',
        ),
        title: section.title,
        note: section.note,
        noteKey: ValueKey('scan-item-expand-${section.kind.profile.wireName}'),
        onNote: section.toggles
            ? () => board._toggleExpanded(section.kind.profile.wireName)
            : null,
      ),
    ),
    _EmptyItem(:final section) => Padding(
      padding: const EdgeInsets.only(
        left: ScanItemReviewMetrics.groupHeaderInset,
        right: ScanItemReviewMetrics.groupHeaderInset,
        bottom: ScanItemReviewMetrics.tileRowGapAfterGroup,
      ),
      child: _SubHeader(
        key: ValueKey('scan-item-empty-${section.kind.profile.wireName}'),
        title: section.kind.label,
        chip: section.chip,
        note: section.note ?? '검토할 칸이 없습니다',
      ),
    ),
    _AbsenceHeaderItem(:final section) => Padding(
      padding: const EdgeInsets.only(
        left: ScanItemReviewMetrics.groupHeaderInset,
        right: ScanItemReviewMetrics.groupHeaderInset,
        bottom: ScanItemReviewMetrics.groupHeaderGap,
      ),
      child: _SubHeader(
        key: ValueKey(
          'scan-item-absence-group-${section.kind.profile.wireName}',
        ),
        title: section.rows.isEmpty
            ? '${section.kind.label} · $scanItemAbsenceGroupTitle'
            : '${section.kind.label} · $scanItemAbsenceGroupTitle '
                  '${section.rows.length}개',
        note: section.collapsible && !section.collapsed
            ? '접기'
            : section.rows.isEmpty
            ? null
            : '기본은 저장값 유지 · 켠 줄만 0으로 적용합니다',
        noteKey: ValueKey(
          'scan-item-absence-collapse-${section.kind.profile.wireName}',
        ),
        onNote: section.collapsible && !section.collapsed
            ? () => board._toggleAbsenceExpanded(section.kind.profile.wireName)
            : null,
      ),
    ),
    _AbsenceLineItem(:final section, :final text, :final toggles) => Padding(
      padding: const EdgeInsets.only(
        left: ScanItemReviewMetrics.groupHeaderInset,
        right: ScanItemReviewMetrics.groupHeaderInset,
        bottom: ScanItemReviewMetrics.tileRowGapAfterGroup,
      ),
      child: SizedBox(
        height: _absenceLineHeight,
        child: Align(
          alignment: Alignment.centerLeft,
          child: toggles
              ? KitPressable(
                  key: ValueKey(
                    'scan-item-absence-expand-${section.kind.profile.wireName}',
                  ),
                  onPressed: () => board._toggleAbsenceExpanded(
                    section.kind.profile.wireName,
                  ),
                  semanticLabel: text,
                  builder: (context, state) => Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(
                      AppType.bodySize,
                      color: state.hovered ? AppColors.text : _muted,
                    ),
                  ),
                )
              : Text(
                  text,
                  key: ValueKey(
                    'scan-item-absence-withheld-'
                    '${section.kind.profile.wireName}',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(AppType.bodySize, color: _muted),
                ),
        ),
      ),
    ),
    _AbsenceRowItem(:final absence) => Padding(
      padding: const EdgeInsets.only(
        left: ScanItemReviewMetrics.groupHeaderInset,
        right: ScanItemReviewMetrics.groupHeaderInset,
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: _AbsenceRow(
          absence: absence,
          checked: board._absenceChecked(absence),
          enabled: !board._applying,
          onChanged: (value) => board._setAbsenceConfirmed(absence, value),
        ),
      ),
    ),
    _TileRowItem(:final cells) => Align(
      alignment: Alignment.topLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, cell) in cells.indexed) ...[
            if (index > 0) const SizedBox(width: ScanItemReviewMetrics.tileGap),
            _CellTile(
              cell: cell,
              value: board._value(cell),
              approved: board._approved(cell),
              skipped: board._skipped(cell),
              edited: board._drafts.containsKey(cell.id),
              selected: cell.id == selectedId,
              onPressed: () => board._select(cell.id),
              awaitingChoice: scanItemAwaitingChoice(
                cell,
                board._choices[cell.id],
              ),
            ),
          ],
        ],
      ),
    ),
  };
}

/// 제목 줄: `아이템 스캔 결과 검토` (i) · 종류 탭(2종 이상) · 범위 칩 `기술 노트 · 전술 교육 BD · 방금`.
class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.board, required this.view});

  final _ScanItemReviewBoardState board;
  final _BoardView view;

  @override
  Widget build(BuildContext context) {
    final widget = board.widget;
    final kinds = widget.kinds;
    final selected = board._kind;
    return Row(
      children: [
        Text(
          scanItemReviewTitle(kinds),
          key: const ValueKey('scan-item-review-title'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: kitDisplayStyle(AppType.headlineSize),
        ),
        const SizedBox(width: 8),
        const InfoPopover(
          label: '아이템 스캔 결과 검토 도움말',
          title: '아이템 스캔 결과 검토',
          width: 340,
          children: [
            InfoPopoverText.plain(
              '읽은 수량은 후보입니다. 승인한 칸만 인벤토리에 적용되고, 같은 계정 · 해상도의 정답 샘플로 쌓입니다. '
              '읽지 못한 칸은 0이 아니라 빗금으로 둡니다.',
            ),
          ],
        ),
        const SizedBox(width: 16),
        Expanded(
          child: kinds.length < 2
              ? const SizedBox.shrink()
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    children: [
                      TonalButton(
                        key: const ValueKey('scan-item-kind-all'),
                        label: '모든 종류 · ${kinds.length}종',
                        variant: selected == null
                            ? TonalButtonVariant.primary
                            : TonalButtonVariant.normal,
                        height: 30,
                        horizontalPadding: 12,
                        fontSize: AppType.bodySmallSize,
                        onPressed: () => board._setKind(null),
                      ),
                      for (final kind in kinds) ...[
                        const SizedBox(width: 6),
                        TonalButton(
                          key: ValueKey(
                            'scan-item-kind-${kind.profile.wireName}',
                          ),
                          label:
                              '${kind.label} · '
                              '${view.chips[kind.profile.wireName]?.$1 ?? '—'}',
                          variant: selected == kind.profile
                              ? TonalButtonVariant.primary
                              : TonalButtonVariant.normal,
                          height: 30,
                          horizontalPadding: 12,
                          fontSize: AppType.bodySmallSize,
                          onPressed: () => board._setKind(kind.profile),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
        const SizedBox(width: 12),
        if (widget.reportAction case final action?) ...[
          action,
          const SizedBox(width: 10),
        ],
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: BaChip(
            key: const ValueKey('scan-item-scope'),
            label: [
              for (final kind in kinds) kind.label,
              widget.timeLabel ?? '—',
            ].join(' · '),
            tone: AppTones.gray,
          ),
        ),
      ],
    );
  }
}

/// 분류 버튼(시안 `.btn.sel-pink` / `.btn.ghost` 359.2×56, 이름 b14 + 숫자 20/800).
class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.filter,
    required this.count,
    required this.selected,
    required this.onPressed,
  });

  final ScanItemFilter filter;
  final int count;
  final bool selected;
  final VoidCallback onPressed;

  Color get _numberColor => switch (filter) {
    ScanItemFilter.needsReview when count > 0 => _warnText,
    ScanItemFilter.unchanged => _muted,
    _ => AppColors.text,
  };

  @override
  Widget build(BuildContext context) {
    final inset = diagonalCutDepth(ScanItemReviewMetrics.filterHeight) + 10;
    return ClipPath(
      clipper: const DiagonalRowClipper(DiagonalRowVariant.row),
      child: KitPressable(
        key: ValueKey('scan-item-filter-${filter.name}'),
        onPressed: onPressed,
        semanticLabel: '${filter.label} $count',
        builder: (context, state) {
          final look = RailButtonLook.of(
            selected ? RailButtonVariant.selectedPink : RailButtonVariant.ghost,
            hovered: state.hovered,
          );
          return CustomPaint(
            painter: DiagonalRowPainter(
              variant: DiagonalRowVariant.row,
              look: DiagonalRowLook(fill: look.fill, gradient: look.gradient),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      filter.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _body(
                        AppType.titleSmallSize,
                        weight: AppType.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '$count',
                    key: ValueKey('scan-item-count-${filter.name}'),
                    maxLines: 1,
                    style: _body(
                      AppType.headlineSize,
                      weight: FontWeight.w800,
                      color: _numberColor,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// R-B1 판 3(사용자 12-10 아티팩트 통과): 칸 안의 그림 · 이름 · 값은 기울이지 않고, 각자 세로 가운데 높이에서 칸 왼쪽
/// 변(80°)이 가운데보다 들어간 만큼 옆으로 민다(위는 오른쪽, 아래는 왼쪽 — 그림 +4.4 · 이름 −4.2 · 값 −8.3).
double _tileSlantShift(double centerY) =>
    diagonalCutDepth(ScanItemReviewMetrics.tileHeight) *
    (0.5 - centerY / ScanItemReviewMetrics.tileHeight);

/// 칸 안 세로 가운데: 그림(위 14 + 72/2) · 이름 · 값.
const _tileIconCenterY = 50.0;
const _tileNameCenterY = 99.0;
const _tileValueCenterY = 122.0;

/// 이름 · 값 줄 폭(평행사변형 가로 폭 124 − 26.4 안).
const _tileTextMaxWidth = 90.0;

/// 칸 타일(시안 `ItemCellTile` 124×150, 바탕 80° 평행사변형 — R-B1 판 3): 아이콘 89×72 · 이름 · 값.
class _CellTile extends StatelessWidget {
  const _CellTile({
    required this.cell,
    required this.value,
    required this.approved,
    required this.skipped,
    required this.edited,
    required this.selected,
    required this.onPressed,
    this.awaitingChoice = false,
  });

  final ScanItemCell cell;
  final int? value;
  final bool approved;
  final bool skipped;
  final bool edited;
  final bool selected;
  final VoidCallback onPressed;

  /// QPV1F2: 고르기 전 K 칸(읽지 못함 자리에 `선택 필요`).
  final bool awaitingChoice;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: ScanItemReviewMetrics.tileWidth,
    height: ScanItemReviewMetrics.tileHeight,
    child: KitPressable(
      key: ValueKey('scan-item-cell-${cell.id}'),
      onPressed: onPressed,
      semanticLabel: cell.name,
      builder: (context, state) => CustomPaint(
        painter: _TilePainter(
          selected: selected,
          review: cell.reviewGroup,
          approved: approved,
          hovered: state.hovered,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 12),
          child: Column(
            children: [
              Transform.translate(
                offset: Offset(_tileSlantShift(_tileIconCenterY), 0),
                child: _ItemIcon(
                  cell: cell,
                  size: const Size(
                    ScanItemReviewMetrics.tileIconWidth,
                    ScanItemReviewMetrics.tileIconHeight,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Transform.translate(
                offset: Offset(_tileSlantShift(_tileNameCenterY), 0),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: _tileTextMaxWidth,
                  ),
                  child: Text(
                    cell.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(
                      AppType.bodySmallSize,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Transform.translate(
                offset: Offset(_tileSlantShift(_tileValueCenterY), 0),
                child: SizedBox(
                  width: _tileTextMaxWidth,
                  height: 20,
                  child: Center(
                    // 좁은 글꼴 폭에서도 칸 밖으로 나가지 않게 줄인다(넓으면 그대로).
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: KeyedSubtree(
                        key: ValueKey('scan-item-cell-value-${cell.id}'),
                        child: _value(),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _value() {
    final value = this.value;
    // QPV1F: K 줄은 값을 고르기 전에 정확한 수처럼 보이지 않고 원판독 글자(`27K`)를 보인다.
    final recognized = cell.recognizedLabel;
    if (cell.abbreviated && value == null && recognized != null) {
      return Text(
        recognized,
        maxLines: 1,
        style: _body(AppType.captionSize, color: _warnText),
      );
    }
    switch (cell.state) {
      // R-45(나): 순서로 채운 칸은 제안일 뿐 확정이 아니다(미식별 그대로, 표시만 다르다).
      case ScanItemCellState.unidentified when cell.orderFilled:
        return Text(
          scanItemOrderFilledLabel,
          key: ValueKey('scan-item-order-filled-${cell.id}'),
          maxLines: 1,
          style: _body(AppType.captionSize, color: _warnText),
        );
      case ScanItemCellState.unidentified:
        return Text(
          ScanItemReviewReason.unidentified.label,
          maxLines: 1,
          style: _body(AppType.captionSize, color: _warnText),
        );
      // QPV1F2: 원판독 글자가 없는 K 칸은 고르기 전 '수량 미판독' 대신 `K 선택`이다(빗금 없음, 경고색 글자 · ㉓ 10).
      case ScanItemCellState.unread when value == null && awaitingChoice:
        return Text(
          ScanItemReviewReason.thousands.label,
          maxLines: 1,
          style: _body(AppType.captionSize, color: _warnText),
        );
      case ScanItemCellState.unread when value == null:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 30,
              height: 16,
              child: HatchBox(style: _unreadHatch, radius: 2),
            ),
            const SizedBox(width: 5),
            Text(
              ScanItemReviewReason.unread.label,
              maxLines: 1,
              style: _body(AppType.captionSize, color: _warnText),
            ),
          ],
        );
      default:
        break;
    }
    final previous = cell.previous;
    if (skipped) {
      return Text(
        '${_quantityText(value)} · 건너뜀',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _body(AppType.bodySmallSize, color: _muted),
      );
    }
    if (value != null && previous != null && value == previous) {
      return Text(
        '$value',
        maxLines: 1,
        style: _body(AppType.bodySize, color: _muted),
      );
    }
    final delta = value == null || previous == null ? null : value - previous;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _quantityText(previous),
          maxLines: 1,
          style: _body(AppType.bodySmallSize, color: _muted),
        ),
        const SizedBox(width: 3),
        Text('→', style: _body(AppType.captionSize, color: _muted)),
        const SizedBox(width: 3),
        Text(
          _quantityText(value),
          maxLines: 1,
          style: _body(
            AppType.bodyLargeSize,
            weight: AppType.bold,
            color: edited ? AppColors.accentText : AppColors.text,
          ),
        ),
        if (delta != null && delta != 0) ...[
          const SizedBox(width: 3),
          Text(
            delta > 0 ? '+$delta' : '−${-delta}',
            maxLines: 1,
            style: _body(
              AppType.captionSize,
              weight: FontWeight.w700,
              color: delta > 0 ? _plus : AppColors.danger,
            ),
          ),
        ],
      ],
    );
  }
}

/// R-30 미관측 줄(h58): 아이콘 · 이름 · `저장 37 → 0으로 바꿀까요?` 확인 상자(기본 해제) · 근거 한 줄. 숫자 후보 확인 ·
/// K 선택 · 직접 입력은 없다.
class _AbsenceRow extends StatelessWidget {
  const _AbsenceRow({
    required this.absence,
    required this.checked,
    required this.enabled,
    required this.onChanged,
  });

  final ScanItemAbsence absence;
  final bool checked;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final catalog = absence.catalog;
    final icon = planningResourceIconAsset(
      category: catalog.category,
      itemId: catalog.itemId,
    );
    return SizedBox(
      key: ValueKey('scan-item-absence-${absence.id}'),
      height: _absenceRowHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: checked ? _tileSelectedFill : _tileFill,
          borderRadius: const BorderRadius.all(Radius.circular(6)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              children: [
                ItemIconTile(
                  iconAsset: icon,
                  size: const Size(52, 42),
                  label: icon == null ? absence.name : null,
                  semanticLabel: absence.name,
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 180,
                  child: Text(
                    absence.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySize, weight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Checkbox(
                  key: ValueKey('scan-item-absence-check-${absence.id}'),
                  value: checked,
                  activeColor: AppColors.accent,
                  checkColor: AppColors.onAccent,
                  side: const BorderSide(color: _muted, width: 1.5),
                  onChanged: enabled
                      ? (value) => onChanged(value ?? false)
                      : null,
                ),
                const SizedBox(width: 4),
                Text(
                  absence.question,
                  key: ValueKey('scan-item-absence-question-${absence.id}'),
                  maxLines: 1,
                  style: _body(
                    AppType.bodySize,
                    weight: AppType.bold,
                    color: checked ? AppColors.accentText : AppColors.text,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    absence.evidenceLine,
                    key: ValueKey('scan-item-absence-evidence-${absence.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySmallSize, color: _muted),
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

/// 타일 바탕: skewX(−10°) 평행사변형(위 변이 오른쪽으로). 고르면 분홍 바탕 + inset 2 분홍, 확인 필요 분류는 inset 1.5 호박색
/// (승인했으면 분홍 .7).
class _TilePainter extends CustomPainter {
  const _TilePainter({
    required this.selected,
    required this.review,
    required this.approved,
    required this.hovered,
  });

  final bool selected;
  final bool review;
  final bool approved;
  final bool hovered;

  /// R-B1 판 3(사용자 12-10 아티팩트 통과): 칸은 칸 상자(124×150) 안의 80° 평행사변형이다 — 왼쪽 변이 목록 틀 사선과
  /// 나란히 선다. ㉖의 곧은 둥근 사각형은 위 왼쪽 모서리가 사선 틀 밖으로 약 22 튀어나왔고, 그 전의 10° 평행사변형은
  /// 칸 상자 밖으로(위 오른쪽 · 아래 왼쪽) 삐져나왔다. 테두리는 모양 안쪽에만 그린다(path로 잘라 두께 두 배 stroke).
  static const double _radius = 8;

  static Path _shape(Size size) =>
      diagonalRowPath(size, DiagonalRowVariant.row, radius: _radius);

  @override
  void paint(Canvas canvas, Size size) {
    final fill = selected
        ? _tileSelectedFill
        : hovered
        ? const Color.fromRGBO(30, 45, 62, 0.75)
        : _tileFill;
    final shape = _shape(size);
    canvas.drawPath(shape, Paint()..color = fill);
    final (Color? color, double width) = selected
        ? (AppColors.accent, 2.0)
        : review
        ? (
            approved ? AppColors.accent.withValues(alpha: 0.7) : _reviewBorder,
            1.5,
          )
        : (null, 0.0);
    if (color == null) return;
    canvas
      ..save()
      ..clipPath(shape)
      ..drawPath(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * 2
          ..color = color,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_TilePainter oldDelegate) =>
      oldDelegate.selected != selected ||
      oldDelegate.review != review ||
      oldDelegate.approved != approved ||
      oldDelegate.hovered != hovered;
}

/// 범례(시안 `확인 필요` · `+n 지난 확정값 대비` · 빗금 `수량 미판독 · 0으로 보지 않음`(㉓ 10) · `흐림 = 그대로`).
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final style = _body(AppType.bodySmallSize, color: _muted);
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Row(
        children: [
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              border: Border.all(color: _reviewBorder, width: 1.5),
              borderRadius: const BorderRadius.all(Radius.circular(3)),
            ),
          ),
          const SizedBox(width: 6),
          Text('확인 필요', style: style),
          const SizedBox(width: 18),
          Text(
            '+n',
            style: _body(
              AppType.bodySmallSize,
              weight: AppType.bold,
              color: _plus,
            ),
          ),
          const SizedBox(width: 5),
          Text('지난 확정값 대비', style: style),
          const SizedBox(width: 18),
          const SizedBox(
            width: 30,
            height: 14,
            child: HatchBox(style: _unreadHatch, radius: 2),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${ScanItemReviewReason.unread.label} · 0으로 보지 않음',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 18),
          Flexible(
            child: Text(
              '흐림 = 그대로',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}

/// 가운데 주 버튼(시안 `.btn.pri` 640.7×66, 양쪽 80° 평행사변형): 체크 · `승인한 56칸 인벤토리에 적용` / 부제.
class _ApplyButton extends StatelessWidget {
  const _ApplyButton({
    required this.title,
    required this.subtitle,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final inset = diagonalCutDepth(ScanItemReviewMetrics.applyHeight) + 10;
    final label = Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Row(
        children: [
          const Icon(Icons.check_rounded, size: 18, color: AppColors.onAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  key: const ValueKey('scan-item-apply-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.titleMediumSize,
                    weight: AppType.bold,
                    color: AppColors.onAccent,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  key: const ValueKey('scan-item-apply-subtitle'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.bodySmallSize,
                    color: AppColors.onAccent.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: AppColors.onAccent,
          ),
        ],
      ),
    );
    return Opacity(
      opacity: onPressed == null ? kitDisabledOpacity : 1,
      child: ClipPath(
        clipper: const DiagonalRowClipper(DiagonalRowVariant.row),
        child: KitPressable(
          key: const ValueKey('scan-item-apply'),
          onPressed: onPressed,
          semanticLabel: '$title · $subtitle',
          builder: (context, state) {
            final look = RailButtonLook.of(
              RailButtonVariant.primary,
              hovered: state.hovered,
            );
            return CustomPaint(
              painter: DiagonalRowPainter(
                variant: DiagonalRowVariant.row,
                look: DiagonalRowLook(fill: look.fill, gradient: look.gradient),
              ),
              child: label,
            );
          },
        ),
      ),
    );
  }
}
