// ② 성장 재화(MM1, 시안 MM-Student-Growth — 스킬 표 · 빈 칸 1 · 재화별 합계).
//
// 위: 성장 항목 고르기(레벨 · 스킬 · 장비 · 전용무기 · 잠재 · 성급 · 인연) + 단계별 필요 재화 표(크레딧 · 재화 열 · 상태). 표가 비었거나
// 재화에 한글명 · 아이콘이 없는 칸을 노랑 · 빨강으로 강조한다. 아래: 성장 항목 8 요약 + 재화별 합계(표가 준 값 그대로 — 화면이
// 서로 다른 재화를 더하지 않는다). 계산 데이터 버전을 함께 보인다.
// 실제 모드(MMB): `students.growth.get` 그대로. 분류는 8종 `id`로만(서버 `segment` 글자로 나누지 않는다), 칸은 3상태(값 · "쓰지
// 않음" · 빈 칸 '—'), 표 사이 합계 · 재화별 합계를 화면이 만들지 않는다(서버 값 그대로, 모르면 '—').
part of '../metadata_manager_page.dart';

class _StudentGrowthView extends StatefulWidget {
  const _StudentGrowthView({
    super.key,
    required this.preview,
    required this.student,
    required this.revision,
    required this.onGo,
  });

  final MetadataPreviewSource preview;
  final MmStudentSummary student;
  final int revision;
  final ValueChanged<MetadataManagerTab> onGo;

  @override
  State<_StudentGrowthView> createState() => _StudentGrowthViewState();
}

class _StudentGrowthViewState extends State<_StudentGrowthView> {
  _Load<MmRead<MmStudentGrowth>?> _growth = const _Load.loading();
  String _segment = '스킬';
  final _scroll = ScrollController();
  int _generation = 0;

  static const _segments = MmGrowthKind.chips;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_StudentGrowthView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        oldWidget.student.studentId != widget.student.studentId) {
      _load();
    }
  }

  @override
  void dispose() {
    _generation += 1;
    _scroll.dispose();
    super.dispose();
  }

  void _load() {
    final generation = ++_generation;
    widget.preview
        .growth(widget.student.studentId)
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            setState(() => _growth = _Load.value(value));
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _growth = _Load.error(error));
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final growth = _growth;
    if (growth.loading) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (growth.error case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('mm-growth-error'),
          emptyChip: '빈 상태',
          onRetry: () => setState(_load),
        ),
      );
    }
    final read = growth.value;
    final value = read?.data;
    if (read == null || value == null) {
      return MmSection(
        key: const ValueKey('mm-growth'),
        title: '성장 재화 확인',
        subtitle: widget.student.name,
        badges: [if (read == null) const MmPendingBadge()],
        child: read == null
            ? const MmPendingState(what: '학생별 성장 재화 표')
            : _MmUnavailableState(reasons: read.reasons, keyName: 'growth'),
      );
    }
    // MMP2 ①: 섹션 본문 스크롤이라 세로 레일(사선 레일이 상태 열 · 머리 배지 위를 지났다). 오른쪽 여백 14 그대로
    // (18로 넓히면 재화 머리 "전술 교육 BD · 트리니티"가 잘렸다).
    return DiagonalScrollbar(
      keyPrefix: 'mm-growth',
      controller: _scroll,
      trackPoint: mmVerticalTrackPoint,
      drag: DiagonalScrollbarDrag.rail,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          key: const ValueKey('mm-growth-scroll'),
          controller: _scroll,
          padding: const EdgeInsets.only(
            right: mmVerticalRailGutter,
            bottom: 8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _tables(read, value),
              const SizedBox(height: 16),
              _summary(value),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tables(MmRead<MmStudentGrowth> read, MmStudentGrowth value) {
    // 분류는 종류(서버 8종 id)로만 — 표시 글자 `segment`로 나누지 않는다.
    final categories = [
      for (final category in value.categories)
        if (category.kind.chip == _segment) category,
    ];
    final source = value.source;
    final tables = [for (final category in categories) ...category.tables];
    final blanks = tables
        .expand((table) => table.rows)
        .where((row) => row.hasBlank)
        .length;
    // 같은 재화가 여러 표에 나오면 한 번만 센다.
    final unnamed = {
      for (final column in tables.expand((table) => table.columns))
        if (column.label == null) column.itemId,
    }.length;
    return MmSection(
      key: const ValueKey('mm-growth'),
      title: '성장 재화 확인',
      subtitle: '${widget.student.name} · $_segment',
      badges: [
        if (blanks > 0)
          MmBadge(MmBadgeKind.blocked, label: '빈 칸', count: blanks),
        if (unnamed > 0)
          MmBadge(MmBadgeKind.warn, label: '한글명 없음', count: unnamed),
        ..._mmPartialBadges(read, key: 'growth'),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final segment in _segments)
                MmFilterChip(
                  key: ValueKey('mm-growth-seg-$segment'),
                  label: segment,
                  selected: _segment == segment,
                  onChanged: (_) => setState(() => _segment = segment),
                ),
              const SizedBox(width: 10),
              const Text('계산 데이터', style: mmCapStyle),
              mmText(value.calcVersion ?? '—', style: mmMonoStyle),
              if (source != null) MmSourceChip(source),
              mmInfo('성장 재화 표', [
                if (source != null)
                  '저장소 kind growth_cost에서 생성한 표입니다. 칸이 비었거나 재화에 한글명 · 아이콘이 없으면 노랑 · 빨강으로 표시합니다.'
                else
                  '서버가 준 정적 비용표입니다(표마다 출처). 칸은 값 · 쓰지 않음 · 빈 칸(—) 셋 중 하나이고, 빈 칸은 빨강으로 표시합니다.',
                '합계는 표가 준 값입니다. 화면은 서로 다른 재화를 하나로 더하지 않습니다.',
              ]),
            ],
          ),
          const SizedBox(height: 12),
          if (tables.isEmpty)
            MmEmptyTable(
              key: const ValueKey('mm-growth-empty'),
              title: widget.preview.isPreview
                  ? '이 항목의 표 예시가 없습니다'
                  : '이 항목의 표가 없습니다',
              message: widget.preview.isPreview
                  ? '시안은 스킬 표만 그렸습니다. 다른 항목은 아래 요약만 봅니다.'
                  : '서버가 이 항목의 표를 주지 않았습니다. 아래 요약만 봅니다.',
            )
          else
            for (final table in tables) ..._table(table),
        ],
      ),
    );
  }

  Widget _columnHead(MmGrowthColumn column) {
    final label = column.label;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MmPortrait(
          width: 22,
          height: 22,
          radius: 3,
          missing: column.iconMissing,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: label == null
              ? mmText(
                  column.itemId ?? '—',
                  style: mmMonoStyle.copyWith(color: MmColors.warnText),
                )
              : mmText(label),
        ),
      ],
    );
  }

  /// 칸 3상태: 값(확인된 0은 "0") · "쓰지 않음" · 빈 칸('—', 행은 빨강).
  Widget _amount(MmGrowthCell cell, {bool strong = false}) => switch (cell) {
    MmGrowthAmount(:final text) => Text(
      text,
      style: strong ? mmStrongStyle : null,
    ),
    MmGrowthNotUsed() => mmText('쓰지 않음', style: mmMutedStyle),
    MmGrowthMissing() => const Text(
      '—',
      key: ValueKey('mm-growth-missing'),
      style: mmMutedStyle,
    ),
  };

  List<Widget> _table(MmGrowthTable table) {
    final sum = table.sum;
    final columns = [
      const MmColumn('단계', width: 110),
      const MmColumn('크레딧', width: 130, alignEnd: true),
      for (final (index, column) in table.columns.indexed)
        MmColumn(
          column.label ?? column.itemId ?? '',
          head: _columnHead(column),
          hideBelow: index >= 3 ? 900 : 0,
        ),
      const MmColumn('', width: 70),
    ];
    return [
      Padding(
        key: ValueKey('mm-growth-table-${table.title}'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Text(
              table.title,
              style: mmStrongStyle.copyWith(
                fontSize: AppType.titleSmallSize,
                fontWeight: AppType.bold,
              ),
            ),
            const SizedBox(width: 10),
            Text(table.range, style: mmMutedStyle),
          ],
        ),
      ),
      MmTable(
        keyPrefix: 'mm-growth-rows-${table.title}',
        shrinkWrap: true,
        rowHeight: 32,
        columns: columns,
        rowCount: table.rows.length + (sum == null ? 0 : 1),
        rowKey: (index) => ValueKey(
          index < table.rows.length
              ? 'mm-growth-row-${table.rows[index].stage}'
              : 'mm-growth-sum-${table.title}',
        ),
        toneOf: (index) =>
            index < table.rows.length && table.rows[index].hasBlank
            ? MmRowTone.blocked
            : MmRowTone.normal,
        cells: (index) {
          if (index >= table.rows.length) {
            final row = sum!;
            return [
              Text(row.stage, style: mmStrongStyle),
              _amount(row.credit, strong: true),
              for (final cell in row.cells) _amount(cell, strong: true),
              const SizedBox.shrink(),
            ];
          }
          final row = table.rows[index];
          return [
            Text(row.stage),
            _amount(row.credit),
            for (final cell in row.cells) _amount(cell),
            row.hasBlank
                ? const MmBadgeIcon(MmBadgeKind.blocked, label: '표 빈 칸')
                : const MmBadgeIcon(MmBadgeKind.ok),
          ];
        },
      ),
      if (table.note case final note?)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(note, style: mmMutedStyle),
        ),
      const SizedBox(height: 14),
    ];
  }

  Widget _summary(MmStudentGrowth value) {
    final warnTotals = value.totals
        .where((total) => total.name == null)
        .toList();
    return MmSection(
      key: const ValueKey('mm-growth-summary'),
      title: '성장 항목 ${value.categories.length} · 요약',
      subtitle: widget.preview.isPreview
          ? '누르면 위 표가 그 항목으로 바뀝니다 · 아래는 재화별 합계 (모든 항목 · 수량은 예시)'
          : '누르면 위 표가 그 항목으로 바뀝니다 · 아래는 서버가 준 재화별 합계(화면이 더하지 않음)',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1500
                  ? 8
                  : constraints.maxWidth >= 800
                  ? 4
                  : 2;
              final width =
                  (constraints.maxWidth - 10 * (columns - 1)) / columns;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final category in value.categories)
                    SizedBox(
                      width: width,
                      child: GestureDetector(
                        key: ValueKey('mm-growth-category-${category.label}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            setState(() => _segment = category.kind.chip),
                        child: MmTile(
                          selected: category.kind.chip == _segment,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: mmText(
                                      category.label,
                                      style: mmStrongStyle,
                                    ),
                                  ),
                                  switch (category.statusText) {
                                    null => MmBadge(
                                      category.status,
                                      small: true,
                                    ),
                                    final text => _mmStatusBadge((
                                      category.status,
                                      text,
                                    ), maxWidth: 120),
                                  },
                                ],
                              ),
                              const SizedBox(height: 6),
                              mmText(category.note ?? '—', style: mmMutedStyle),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          MmTable(
            keyPrefix: 'mm-growth-totals',
            shrinkWrap: true,
            rowHeight: 34,
            columns: const [
              MmColumn('', width: 34),
              MmColumn('재화'),
              MmColumn('item id', width: 220, hideBelow: 800),
              MmColumn('1 → 최대 합계', width: 150, alignEnd: true),
              MmColumn('출처', width: 170, hideBelow: 960),
              MmColumn('상태', width: 100),
            ],
            rowCount: value.totals.length,
            rowKey: (index) =>
                ValueKey('mm-growth-total-${value.totals[index].itemId}'),
            toneOf: (index) => switch (value.totals[index].status) {
              MmBadgeKind.blocked => MmRowTone.blocked,
              MmBadgeKind.warn => MmRowTone.warn,
              _ => MmRowTone.normal,
            },
            cells: (index) {
              final total = value.totals[index];
              final name = total.name;
              return [
                MmPortrait(
                  width: 24,
                  height: 24,
                  radius: 3,
                  missing: total.iconMissing,
                ),
                name == null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: mmText(
                              total.itemId.split('_1~').first,
                              style: mmMonoStyle.copyWith(
                                color: MmColors.warnText,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text('· 한글명 없음', style: mmMutedStyle),
                        ],
                      )
                    : Text(name),
                Text(total.itemId, style: mmMonoStyle),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      total.total ?? '—',
                      style: total.total == null ? mmMutedStyle : mmStrongStyle,
                    ),
                    if (total.note case final note?) ...[
                      const SizedBox(width: 4),
                      Text(note, style: mmMutedStyle),
                    ],
                  ],
                ),
                MmSourceChip(total.source),
                MmBadge(total.status, label: total.statusLabel, small: true),
              ];
            },
          ),
          if (warnTotals.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const MmBadge(MmBadgeKind.warn, small: true),
                const SizedBox(width: 8),
                Expanded(
                  child: mmText(
                    '${warnTotals.map((total) => total.itemId.split('_1~').first).join(' · ')}는 한글명 · 아이콘이 없어 id로 보입니다',
                    style: mmMutedStyle,
                  ),
                ),
                const SizedBox(width: 8),
                MmButton(
                  key: const ValueKey('mm-growth-fill'),
                  label: '③ 아이템 · 재화에서 채우기',
                  icon: Icons.arrow_forward,
                  onPressed: () => widget.onGo(MetadataManagerTab.items),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
