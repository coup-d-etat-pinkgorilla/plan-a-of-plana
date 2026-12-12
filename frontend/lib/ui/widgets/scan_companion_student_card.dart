part of 'scan_companion_dock.dart';

const _studentSkew = math.pi / 18;

/// W2-B 학생 카드. 방문 줄에 후보가 붙어도 같은 위치와 초상을 유지한다.
class _StudentFeedCard extends StatelessWidget {
  const _StudentFeedCard({required this.row, required this.preview});

  final ScanCompanionFeedRow row;
  final ScanCompanionStudentPreview preview;

  @override
  Widget build(BuildContext context) {
    final unknown = row.status == ScanCompanionStudentStatus.unidentified;
    final warn = row.status == ScanCompanionStudentStatus.needsReview;
    final detail = preview.detail;
    final (label, tone) = switch (row.status) {
      ScanCompanionStudentStatus.unidentified => ('미식별', AppTones.gray),
      ScanCompanionStudentStatus.needsReview => ('확인 필요', AppTones.warn),
      _ => ('읽음', AppTones.ok),
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform(
          alignment: Alignment.center,
          transform: Matrix4.skewX(-_studentSkew),
          child: DecoratedBox(
            key: ValueKey('scan-dock-feed-card-${row.id}'),
            decoration: BoxDecoration(
              color: _feedCardFill,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: warn
                    ? _feedCardWarnLine
                    : const Color.fromRGBO(44, 60, 78, .9),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, .35),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 6, right: 12),
          child: Row(
            children: [
              _StudentPlate(
                key: ValueKey('scan-dock-portrait-${row.id}'),
                size: const Size(50, 38),
                letter: unknown ? '?' : row.text.characters.take(1).toString(),
                asset: unknown ? null : row.iconAsset,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _body(
                        12,
                        weight: AppType.semiBold,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (!unknown && detail != null && detail.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _body(11, color: _muted),
                      ),
                    ],
                  ],
                ),
              ),
              if (unknown)
                const InfoPopover(
                  label: '미식별',
                  children: [InfoPopoverText.plain('업데이트 뒤 다시 스캔합니다.')],
                ),
              if (detail != null) ...[
                const SizedBox(width: 10),
                DecoratedBox(
                  key: ValueKey('scan-dock-feed-chip-${row.id}'),
                  decoration: BoxDecoration(
                    color: tone.background,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    child: Text(
                      label,
                      style: _body(12, color: tone.foreground),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 바탕과 테두리만 기울인다. 그림·글자는 수직을 유지한다.
class _StudentPlate extends StatelessWidget {
  const _StudentPlate({
    super.key,
    required this.size,
    required this.letter,
    this.asset,
    this.fullScan = false,
  });

  final Size size;
  final String letter;
  final String? asset;
  final bool fullScan;

  @override
  Widget build(BuildContext context) {
    final fallback = Center(
      child: Text(
        letter,
        style: _body(
          fullScan ? 20 : 15,
          weight: AppType.bold,
          color: fullScan ? AppColors.accentText : AppColors.text,
        ),
      ),
    );
    final radius = BorderRadius.circular(4);
    return SizedBox.fromSize(
      size: size,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.skewX(-_studentSkew),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: fullScan
                  ? const Color(0xff38516b)
                  : const Color.fromRGBO(244, 248, 251, .18),
            ),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: ColoredBox(
              color: const Color(0xff243448),
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.skewX(_studentSkew),
                child: asset == null
                    ? fallback
                    : OverflowBox(
                        maxWidth: size.width + 8,
                        minWidth: size.width + 8,
                        child: GameImage(
                          asset!,
                          width: size.width + 8,
                          height: size.height,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
