part of 'scan_item_review_board.dart';

// R-89 ②(계약 r89 3 · 4절, CF 10:34 답): '분석 중' 보드. 신청한 아이템 세션이 `input_finished`를 보낸 뒤 `terminal` 전까지
// 스캔 탭이 옛 개발 화면 대신 이 보드를 띄운다. 가운데: 제목 · '분석 중 n / m칸' 띠 · 받은 칸 결과(`slot_read`, 칸 번호 순)의
// 읽기 전용 줄(품목 · 수량 · '품목 확인 필요' · 'K 수량'). 오른쪽: 꺼진 주 버튼(최종 후보가 오기 전에는 승인 · 적용이 없다).
// 끝나면(최종 후보) 스캔 탭이 지금 검토 보드로 바꾼다 — 화면의 칸은 최종 후보만 쓴다(칸 결과는 보여 주기만).

/// '분석 중' 띠 글자(받은 칸 / 전체 칸).
String scanItemAnalyzingBandText(int read, int slots) =>
    '분석 중 ${math.min(read, slots)} / $slots칸';

/// '분석 중' 보드 설명 한 줄.
const scanItemAnalyzingNote = '게임 입력은 끝났습니다 · 판독이 끝나면 검토하고 적용할 수 있습니다';

/// 꺼진 주 버튼 글자.
const scanItemAnalyzingApproveTitle = '분석이 끝나면 승인할 수 있습니다';

/// 칸 결과 한 줄의 글자(품목 · 수량 · 표지). 보드 밖 시험도 쓴다.
@immutable
class ScanItemAnalyzingRow {
  const ScanItemAnalyzingRow({
    required this.index,
    required this.name,
    required this.quantity,
    required this.identified,
    required this.abbreviated,
  });

  /// 칸 번호(0부터 — 화면은 1부터).
  final int index;

  /// 품목 이름. 못 가린 칸은 '품목 확인 필요'(1순위 후보가 있으면 `· 후보 <이름>`).
  final String name;

  /// 수량 글자(원판독 `x34` · `x12K`, 없으면 '—').
  final String quantity;
  final bool identified;
  final bool abbreviated;
}

/// 칸 결과 → 줄. 품목 이름은 카탈로그(`item_id` · resource key)에서, 없으면 받은 id 그대로.
ScanItemAnalyzingRow scanItemAnalyzingRow(
  ScannerInventorySlotRead read,
  Map<String, InventoryCatalogEntry> catalogByKey,
) {
  String nameOf(String id) {
    final entry = catalogByKey[scanItemEntryKey({'item_id': id}) ?? id];
    return scanItemCellName(entry, id);
  }

  final top = read.candidates.firstOrNull;
  final text = read.quantity?['recognized_text'];
  return ScanItemAnalyzingRow(
    index: read.index,
    name: read.identified && read.itemId != null
        ? nameOf(read.itemId!)
        : top == null
        ? '품목 확인 필요'
        : '품목 확인 필요 · 후보 ${nameOf(top.itemId)}',
    quantity: text is String && text.isNotEmpty ? text : '—',
    identified: read.identified,
    abbreviated: read.abbreviated,
  );
}

/// '분석 중' 보드(스캔 탭 콘텐츠 영역 전체 — 검토 보드와 같은 가운데 · 오른쪽 자리).
class ScanItemAnalyzingBoard extends StatelessWidget {
  const ScanItemAnalyzingBoard({
    super.key,
    required this.kindLabel,
    required this.inputFinished,
    required this.reads,
    required this.catalog,
  });

  /// 종류 이름(`오파츠` 등).
  final String kindLabel;
  final ScannerInventoryInputFinished inputFinished;

  /// 받은 칸 결과(칸 번호 순, 칸마다 revision이 큰 것).
  final List<ScannerInventorySlotRead> reads;
  final List<InventoryCatalogEntry> catalog;

  @override
  Widget build(BuildContext context) {
    final catalogByKey = _ScanItemReviewBoardState._indexCatalog(catalog);
    final rows = [
      for (final read in reads) scanItemAnalyzingRow(read, catalogByKey),
    ];
    return Semantics(
      container: true,
      label: '아이템 스캔 분석 중',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return Stack(
            key: const ValueKey('scan-item-analyzing-board'),
            children: [
              Positioned.fill(
                child: ScanSectionMotion(
                  slot: ScanSectionSlot.center,
                  child: _AnalyzingListSection(
                    size: size,
                    title: '$kindLabel · 분석 중',
                    band: scanItemAnalyzingBandText(
                      reads.length,
                      inputFinished.slots,
                    ),
                    rows: rows,
                  ),
                ),
              ),
              Positioned.fill(
                child: ScanSectionMotion(
                  slot: ScanSectionSlot.right,
                  child: _AnalyzingInspectorSection(
                    size: size,
                    subtitle: '$kindLabel · ${inputFinished.slots}칸',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

const _analyzingRowHeight = 44.0;
const _analyzingRowGap = 6.0;

class _AnalyzingListSection extends StatelessWidget {
  const _AnalyzingListSection({
    required this.size,
    required this.title,
    required this.band,
    required this.rows,
  });

  final Size size;
  final String title;
  final String band;
  final List<ScanItemAnalyzingRow> rows;

  @override
  Widget build(BuildContext context) {
    final points = _polygon(size, scanItemReviewListSectionId);
    final top = points[0].dy;
    final bottom = points[3].dy;
    final scale = ScanItemReviewMetrics.scaleFor(bottom - top);
    double leftEdge(double y) => _edgeX(points[0], points[3], y);
    double rightEdge(double y) => _edgeX(points[1], points[2], y);

    Rect line(double offset, double height) {
      final y = top + offset * scale;
      final h = height * scale;
      final left = leftEdge(y + h) + ScanItemReviewMetrics.bandEdgeGap * scale;
      return Rect.fromLTRB(
        left,
        y,
        math.max(
          left,
          rightEdge(y) - ScanItemReviewMetrics.bandEdgeGap * scale,
        ),
        y + h,
      );
    }

    Widget placed(Rect rect, Widget child) => Positioned.fromRect(
      rect: rect,
      child: SectionScaledBox(scale: scale, child: child),
    );

    final listTop = top + ScanItemReviewMetrics.listTop * scale;
    final listBottom = math.max(
      listTop,
      bottom - ScanItemReviewMetrics.approveFromBottom * scale,
    );
    final listLeft =
        leftEdge(listBottom) + ScanItemReviewMetrics.tileEdgeGap * scale;
    final listRight = math.max(
      listLeft,
      rightEdge(listTop) - ScanItemReviewMetrics.bandEdgeGap * scale,
    );
    return SectionFrame(
      section: scanItemReviewSection(scanItemReviewListSectionId),
      surfaceKey: const ValueKey('scan-item-analyzing-list-surface'),
      children: [
        placed(
          line(
            ScanItemReviewMetrics.titleTop,
            ScanItemReviewMetrics.titleHeight,
          ),
          _SubHeader(
            title: title,
            titleKey: const ValueKey('scan-item-analyzing-title'),
          ),
        ),
        placed(
          line(
            ScanItemReviewMetrics.filterTop,
            ScanItemReviewMetrics.filterHeight,
          ),
          Row(
            children: [
              BaChip(
                key: const ValueKey('scan-item-analyzing-band'),
                label: band,
                tone: AppTones.info,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  scanItemAnalyzingNote,
                  key: const ValueKey('scan-item-analyzing-note'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(AppType.bodySmallSize, color: _muted),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: listLeft,
          top: listTop,
          width: listRight - listLeft,
          height: listBottom - listTop,
          child: SectionScaledBox(
            scale: scale,
            child: rows.isEmpty
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      '칸 결과를 기다리는 중입니다',
                      key: const ValueKey('scan-item-analyzing-empty'),
                      style: _body(AppType.bodySize, color: _muted),
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey('scan-item-analyzing-list'),
                    itemCount: rows.length,
                    itemExtent: _analyzingRowHeight + _analyzingRowGap,
                    itemBuilder: (context, index) => Padding(
                      padding: const EdgeInsets.only(bottom: _analyzingRowGap),
                      child: _AnalyzingRow(row: rows[index]),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// 읽기 전용 칸 결과 한 줄(누를 수 없다).
class _AnalyzingRow extends StatelessWidget {
  const _AnalyzingRow({required this.row});

  final ScanItemAnalyzingRow row;

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('scan-item-analyzing-row-${row.index}'),
    color: _tileFill,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(
            '#${row.index + 1}',
            style: _body(AppType.bodySmallSize, color: _muted),
          ),
        ),
        Expanded(
          child: Text(
            row.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(
              AppType.bodySize,
              color: row.identified ? AppColors.text : _warnText,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(row.quantity, style: _body(AppType.bodySize)),
        if (!row.identified) ...[
          const SizedBox(width: 10),
          const BaChip(label: '품목 확인 필요', tone: AppTones.warn),
        ],
        if (row.abbreviated) ...[
          const SizedBox(width: 10),
          const BaChip(label: 'K 수량', tone: AppTones.warn),
        ],
      ],
    ),
  );
}

/// 오른쪽: 꺼진 주 버튼만(최종 후보가 오기 전에는 승인 · 적용이 없다).
class _AnalyzingInspectorSection extends StatelessWidget {
  const _AnalyzingInspectorSection({
    required this.size,
    required this.subtitle,
  });

  final Size size;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final points = _polygon(size, scanItemReviewInspectorSectionId);
    final top = points[0].dy;
    final bottom = points[1].dy;
    final right = points[0].dx;
    final scale = ScanItemReviewMetrics.scaleFor(bottom - top);
    double leftEdge(double y) => _edgeX(points[3], points[2], y);
    final y = bottom - ScanItemReviewMetrics.approveFromBottom * scale;
    final h = ScanItemReviewMetrics.approveHeight * scale;
    final left = leftEdge(y + h) + ScanItemReviewMetrics.plainEdgeGap * scale;
    return SectionFrame(
      section: scanItemReviewSection(scanItemReviewInspectorSectionId),
      surfaceKey: const ValueKey('scan-item-analyzing-inspector-surface'),
      children: [
        Positioned.fromRect(
          rect: Rect.fromLTRB(
            left,
            y,
            math.max(left, right - ScanItemReviewMetrics.plainRight * scale),
            y + h,
          ),
          child: SectionScaledBox(
            scale: scale,
            child: _MinBox(
              minWidth: 260,
              child: _ApproveButton(
                title: scanItemAnalyzingApproveTitle,
                subtitle: subtitle,
                onPressed: null,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
