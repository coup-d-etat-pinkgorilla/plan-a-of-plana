part of 'inventory_workspace.dart';

class _ComparisonHelp extends StatelessWidget {
  const _ComparisonHelp();

  @override
  Widget build(BuildContext context) => InfoPopover(
    key: const ValueKey('inventory-compare-info'),
    label: '비교 기준',
    title: '비교 기준',
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, entry) in const [
            ('계획 요구량', '활성 계획의 학생 · 목표에 필요한 양과 비교합니다.'),
            ('전 학생 최대', '모든 학생 281명(일본 선행 9명 포함)을 최대로 키울 때 필요한 양과 비교합니다.'),
            ('보유 학생 최대', '보유한 학생만 최대로 키울 때 필요한 양과 비교합니다.'),
          ].indexed) ...[
            if (index > 0) const SizedBox(height: 3),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(width: 16, child: Text('•')),
                Expanded(
                  child: InfoPopoverText([
                    InfoPopoverText.em(entry.$1),
                    TextSpan(text: ': ${entry.$2}'),
                  ]),
                ),
              ],
            ),
          ],
        ],
      ),
      const InfoPopoverText.plain(
        '보유한 학생은 지금 값부터, 보유하지 않은 학생은 처음부터 셉니다. 인연과 모집은 셈에 넣지 않습니다.',
      ),
      const InfoPopoverText.plain(
        '최대는 레벨 90 · ★5 · 무기 ★4 Lv 60 · 스킬 5/10/10/10 · 장비 T10 Lv 70 · 능력 개방 25 · 애용품 T2(애용품이 있는 학생만)입니다.',
      ),
    ],
  );
}

class _TheoryWarning extends StatelessWidget {
  const _TheoryWarning({super.key, required this.result});
  final TheoryShortages result;

  @override
  Widget build(BuildContext context) {
    final students = result.incomplete;
    final title = '불완전 ${students.length}명';
    final student = students.firstOrNull;
    final bar = SkewBox(
      fill: AppColors.warning.withValues(alpha: .10),
      border: AppColors.warning.withValues(alpha: .45),
      borderWidth: 1,
      radius: 6,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            if (student != null) ...[
              BaChip(label: title, tone: AppTones.warn),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  students.length == 1
                      ? student.name
                      : '${student.name} 외 ${students.length - 1}명',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body.copyWith(fontSize: 13),
                ),
              ),
            ],
            if (result.excludedCount > 0)
              BaChip(label: '뺀 ${result.excludedCount}명', tone: AppTones.gray),
            if (student != null)
              Text(
                '▾',
                style: _muted.copyWith(color: AppTones.warn.foreground),
              ),
          ],
        ),
      ),
    );
    if (student == null) return bar;
    return Row(
      children: [
        Expanded(
          child: AnchoredFlyout(
            key: const ValueKey('inventory-theory-warning'),
            semanticLabel: title,
            preset: const FlyoutPreset(
              placement: KitOverlayPlacement.below(
                align: KitOverlayAlign.end,
                gap: 6,
                outset: 8,
              ),
              width: 262,
              padding: EdgeInsets.all(12),
              tail: false,
            ),
            maxHeightMargin: 16,
            children: [
              Text(
                title,
                style: _body.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              for (final s in students)
                SizedBox(
                  height: 34,
                  child: Row(
                    children: [
                      ClipPath(
                        clipper: const _ParallelogramClipper(),
                        child: GameImage(
                          GameAssets.studentPortrait(s.id),
                          width: 40,
                          height: 32,
                          fit: BoxFit.cover,
                          label: s.name,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _body.copyWith(fontSize: 13),
                        ),
                      ),
                      if (s.missing.contains('skill_rows') ||
                          s.missing.contains('skill_ex_rows'))
                        const BaChip(label: '스킬 재료', tone: AppTones.gray)
                      else if (s.missing.contains('growth_materials'))
                        const BaChip(label: '성장 재료', tone: AppTones.gray),
                    ],
                  ),
                ),
            ],
            child: SizedBox(height: 34, child: bar),
          ),
        ),
        const SizedBox(width: 10),
        InfoPopover(
          key: const ValueKey('inventory-theory-warning-info'),
          label: title,
          title: title,
          children: const [
            InfoPopoverText.plain(
              '이 학생들은 스킬 · 성장 재료 자료가 아직 없어, 빠진 만큼 합계가 적게 나옵니다.',
            ),
            InfoPopoverText.plain(
              '플래너 업데이트로 자료가 들어오면 맞춰집니다. 알림 줄을 누르면 누구인지 볼 수 있습니다.',
            ),
          ],
        ),
      ],
    );
  }
}

class _TheoryShortageRow extends StatelessWidget {
  const _TheoryShortageRow({required this.view});
  final InventoryItemView view;

  static String _amount(int? value) {
    if (value == null) return '—';
    if (value < 999950000) return inventoryAmount(value);
    final billions = (value / 1e9).toStringAsFixed(1);
    return '${billions.endsWith('.0') ? billions.substring(0, billions.length - 2) : billions}B';
  }

  @override
  Widget build(BuildContext context) {
    final shortage = view.shortageAmount;
    return SkewBox(
      radius: 6,
      fill: const Color.fromRGBO(16, 24, 35, .72),
      border: view.key == 'credits'
          ? AppColors.warning.withValues(alpha: .45)
          : const Color(0xff2b3b4d),
      borderWidth: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            _itemIcon(view, const Size(32, 26)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    view.item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body.copyWith(fontSize: 13),
                  ),
                  Text(
                    '필요 ${_amount(view.requiredAmount)} · 보유 ${_amount(view.owned)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _muted.copyWith(fontSize: 11),
                  ),
                ],
              ),
            ),
            BaChip(
              label: shortage == null
                  ? '—'
                  : shortage == 0
                  ? '0'
                  : '−${_amount(shortage)}',
              tone: shortage == null || shortage == 0
                  ? AppTones.gray
                  : AppTones.danger,
            ),
          ],
        ),
      ),
    );
  }
}
