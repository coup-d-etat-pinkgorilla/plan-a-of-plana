part of 'scan_student_review_board.dart';

const _unknownHelp = InfoPopover(
  label: '알아보지 못한 학생',
  title: '알아보지 못한 학생',
  children: [
    InfoPopoverText.plain(
      '스캔이 이 학생들을 알아보지 못했습니다. 이 줄은 검토를 마치는 데 걸리지 않고, 저장되지도 않습니다.',
    ),
    InfoPopoverText([
      TextSpan(text: '학생 고르기', style: infoPopoverEmphasisStyle),
      TextSpan(
        text:
            '로 직접 고르면 그 학생으로 한 번 더 읽습니다. 고를 학생이 없으면 플래너 업데이트 뒤 다시 스캔하면 알아볼 수 있습니다.',
      ),
    ]),
  ],
);
const _pickerHelp = InfoPopover(
  label: '학생 고르기',
  title: '학생 고르기',
  children: [
    InfoPopoverText([
      TextSpan(text: '먼저 게임에서 이 학생의 '),
      TextSpan(text: '기본', style: infoPopoverEmphasisStyle),
      TextSpan(text: ' 탭을 띄워 두어야 합니다.'),
    ]),
    InfoPopoverText.plain(
      '고르면 그 화면을 한 번 더 읽어, 고른 학생과 속성 다섯 가지(공격 · 방어 · 역할 · 포지션 · 전투 분류)가 같은지 확인합니다.',
    ),
    InfoPopoverText.plain('목록에는 한국 서버에 출시되었고 복장이 하나인 학생만 나옵니다.'),
  ],
);
const _identityHelp = InfoPopover(
  label: '직접 고른 학생',
  title: '직접 고른 학생',
  children: [
    InfoPopoverText.plain('스캔이 알아본 학생이 아니라 직접 고른 학생입니다.'),
    InfoPopoverText([
      TextSpan(text: '이 학생이 맞습니다', style: infoPopoverEmphasisStyle),
      TextSpan(text: '를 체크해야 승인할 수 있습니다.'),
    ]),
  ],
);
const _failureText = {
  'identity_override_mismatch': (
    '속성 다름',
    '고른 학생과 속성이 다릅니다(예: 공격 타입). 다른 학생을 골라 다시 읽을 수 있습니다.',
  ),
  'identity_override_unverified': (
    '속성 못 읽음',
    '속성을 읽지 못했습니다. 기본 탭을 띄운 채 다시 읽을 수 있습니다.',
  ),
  'identity_override_conflict': (
    '다른 학생으로 읽힘',
    '화면의 초상이 다른 학생으로 읽힙니다. 고른 학생이 맞는지 확인해야 합니다.',
  ),
  'panel_wrong_start': (
    '기본 탭 아님',
    '게임 화면이 그 학생의 기본 탭이 아닙니다. 기본 탭을 띄운 뒤 다시 읽을 수 있습니다.',
  ),
};

class _NamedButton extends StatelessWidget {
  const _NamedButton(
    this.label, {
    required this.onPressed,
    this.primary = false,
    this.ghost = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool ghost;
  @override
  Widget build(BuildContext context) => KitPressable(
    onPressed: onPressed,
    semanticLabel: label,
    builder: (context, state) => Opacity(
      opacity: state.enabled ? 1 : kitDisabledOpacity,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: primary
              ? AppColors.accent
              : ghost
              ? Colors.transparent
              : AppColors.surfaceRaised,
          border: Border.all(
            color: state.focused || primary
                ? AppColors.accent
                : AppColors.outline,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Align(
          widthFactor: 1,
          child: Text(
            label,
            style: _body(
              12,
              weight: FontWeight.w600,
              color: primary
                  ? AppColors.onAccent
                  : ghost
                  ? AppColors.textSecondary
                  : AppColors.text,
            ),
          ),
        ),
      ),
    ),
  );
}

class _NamedStudentPicker extends StatefulWidget {
  const _NamedStudentPicker({required this.catalog});
  final Map<String, StudentCatalogEntry> catalog;
  @override
  State<_NamedStudentPicker> createState() => _NamedStudentPickerState();
}

class _NamedStudentPickerState extends State<_NamedStudentPicker> {
  String query = '';
  StudentCatalogEntry? selected;
  @override
  Widget build(BuildContext context) {
    final students =
        widget.catalog.values
            .where(
              (s) =>
                  !s.jpOnly &&
                  !s.isMultiForm &&
                  s.displayName.toLowerCase().contains(
                    query.trim().toLowerCase(),
                  ),
            )
            .toList()
          ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final picked = selected;
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 560),
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.popover,
          border: Border.all(color: AppColors.outline),
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, .55),
              offset: Offset(0, 12),
              blurRadius: 32,
            ),
          ],
        ),
        width: 560,
        height: 560,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 7,
                    height: 22,
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      '이 학생은 누구인가요?',
                      style: _body(19, weight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _pickerHelp,
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 34,
                child: ImeCaretGuard(
                  builder: (context, controller, showCursor) => TextField(
                    controller: controller,
                    showCursor: showCursor,
                    style: _body(13),
                    onChanged: (value) => setState(() {
                      query = value;
                    }),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.surface,
                      hintText: '이름으로 찾기',
                      hintStyle: _body(13, color: AppColors.textDim),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: const BorderSide(color: AppColors.outline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: const BorderSide(color: AppColors.accent),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    mainAxisExtent: 73,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: students.length,
                  itemBuilder: (context, index) {
                    final student = students[index];
                    final active = selected == student;
                    return KitPressable(
                      semanticLabel: student.displayName,
                      selected: active,
                      onPressed: () => setState(() => selected = student),
                      builder: (context, state) => Column(
                        children: [
                          SizedBox(
                            height: 52,
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.skewX(-math.pi / 18),
                                child: Container(
                                  width: 66,
                                  height: 52,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceRaised,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  foregroundDecoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(
                                      color: active || state.focused
                                          ? AppColors.accent
                                          : AppColors.text.withValues(
                                              alpha: .18,
                                            ),
                                      width: active ? 2 : 1,
                                    ),
                                  ),
                                  child: Transform(
                                    alignment: Alignment.center,
                                    transform: Matrix4.skewX(math.pi / 18),
                                    child: AssetImageGrid(
                                      items: [
                                        AssetImageGridItem(
                                          asset: studentPortraitAssetAt(
                                            student,
                                            0,
                                          ),
                                          column: 0,
                                          row: 0,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            student.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _body(
                              11.5,
                              color: active
                                  ? AppColors.accentText
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, thickness: 1, color: Color(0xff2b3b4d)),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (picked != null)
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(text: '고른 학생 '),
                            TextSpan(
                              text: picked.displayName,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.accentText,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _body(13),
                      ),
                    )
                  else
                    const Spacer(),
                  _NamedButton(
                    '닫기',
                    ghost: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                  if (picked != null) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _NamedButton(
                          '${picked.displayName}로 다시 읽기',
                          primary: true,
                          onPressed: () => Navigator.pop(context, picked),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NamedReviewRow extends StatelessWidget {
  const _NamedReviewRow({
    required this.entry,
    required this.board,
    required this.selected,
  });
  final ScanReviewEntry entry;
  final _ScanStudentReviewBoardState board;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final candidate = entry.candidate;
    final manual = candidate.selectedIdentity != null;
    final reading = board.widget.namedReadSource == entry.id;
    final failure = _failureText[board.widget.namedFailure?.call(candidate)];
    final studentId = reading
        ? board.widget.namedStudentId
        : manual
        ? entry.studentId
        : null;
    final name = studentId == null ? '알아보지 못한 학생' : board._name(studentId);
    final values = scanStudentValues(candidate);
    final subtitle = [
      '직접 고른 학생',
      if (values['student_star'] case final int star) '★$star',
      if (values['level'] case final int level) 'Lv $level',
      if (values['bond_rank'] case final int rank) '인연 $rank',
    ].join(' · ');
    final border = failure != null
        ? AppColors.danger.withValues(alpha: .45)
        : manual
        ? AppColors.warning.withValues(alpha: .45)
        : selected || reading
        ? AppColors.accent.withValues(alpha: .6)
        : const Color(0xff2c3c4e);
    return Padding(
      padding: const EdgeInsets.only(left: 6, right: 8),
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.skewX(-math.pi / 18),
        child: KitPressable(
          key: ValueKey('scan-review-row-${entry.id}'),
          semanticLabel: name,
          onPressed: () => board._select(entry.id),
          builder: (context, state) => Container(
            padding: const EdgeInsets.only(left: 8, right: 12),
            decoration: BoxDecoration(
              color: AppColors.rowSurface.withValues(alpha: .72),
              border: Border.all(
                color: state.focused ? AppColors.accent : border,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.skewX(math.pi / 18),
              child: Row(
                spacing: 10,
                children: [
                  Container(
                    width: 44,
                    height: 34,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: AppColors.text.withValues(alpha: .18),
                      ),
                    ),
                    child: studentId != null
                        ? AssetImageGrid(
                            items: [
                              AssetImageGridItem(
                                asset:
                                    'assets/student_portraits/$studentId.png',
                                column: 0,
                                row: 0,
                              ),
                            ],
                          )
                        : Center(
                            child: Text(
                              '?',
                              style: _body(
                                14,
                                weight: FontWeight.bold,
                                color: AppColors.accentText,
                              ),
                            ),
                          ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          reading ? '$name로 다시 읽는 중…' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _body(
                            manual || reading ? 13 : 12.5,
                            weight: FontWeight.w600,
                            color: manual || reading
                                ? AppColors.text
                                : AppColors.textSecondary,
                          ),
                        ),
                        if (manual)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _body(11, color: AppColors.textMuted),
                          ),
                      ],
                    ),
                  ),
                  if (manual || reading)
                    BaChip(
                      label: reading
                          ? '읽는 중'
                          : board.widget.resolvedLabels[entry.id] ??
                                (board._saved(entry) ? '검토 대기' : '확인 필요'),
                      tone: reading ? AppTones.pink : AppTones.warn,
                    )
                  else ...[
                    if (failure != null) ...[
                      BaChip(label: failure.$1, tone: AppTones.danger),
                      InfoPopover(
                        label: failure.$1,
                        title: '다시 읽지 못했습니다',
                        children: [
                          InfoPopoverText([
                            TextSpan(
                              text: failure.$1,
                              style: infoPopoverEmphasisStyle,
                            ),
                            TextSpan(text: ': ${failure.$2}'),
                          ]),
                        ],
                      ),
                    ],
                    _NamedButton(
                      '학생 고르기',
                      onPressed: board._canPick(entry)
                          ? () => board._pickStudent(entry)
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NamedIdentityHeader extends StatelessWidget {
  const _NamedIdentityHeader({
    required this.name,
    required this.confirmed,
    required this.onConfirm,
  });
  final String name;
  final bool confirmed;
  final VoidCallback? onConfirm;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    decoration: BoxDecoration(
      color: AppColors.navigation,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: const Color(0xff2b3b4d)),
    ),
    child: Row(
      spacing: 10,
      children: [
        SizedBox(
          width: 44,
          child: Text('학생', style: _body(12, color: _muted)),
        ),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(13, weight: FontWeight.w600),
          ),
        ),
        const BaChip(label: '직접 고름', tone: AppTones.gray),
        const Spacer(),
        KitPressable(
          semanticLabel: '이 학생이 맞습니다',
          toggled: confirmed,
          onPressed: confirmed ? null : onConfirm,
          builder: (context, state) => Row(
            spacing: 6,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: confirmed ? AppColors.accent : Colors.transparent,
                  border: Border.all(width: 1.5, color: AppColors.accent),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: confirmed
                    ? const Icon(
                        Icons.check,
                        size: 13,
                        color: AppColors.onAccent,
                      )
                    : null,
              ),
              Text('이 학생이 맞습니다', style: _body(12.5)),
            ],
          ),
        ),
        _identityHelp,
      ],
    ),
  );
}
