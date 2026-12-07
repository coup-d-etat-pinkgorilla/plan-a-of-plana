// ③ 아이템 · 재화(MM2, 시안 MM-Items): 분류 · 상태별 수 | 카탈로그 표 | 고른 아이템 · 한글명 채우기.
//
// 자료(MMA): [MetadataPreviewSource.itemPage] — 실제 모드는 A `items.list`, Mock 미리보기는 같은 꼴의 예시 페이지(Mock 안에서 문제 먼저
// 정렬 · 수 계산)다. 분류 칸 · 필터 칩 · 수 · total은 응답 `categories` · `filters` · `total`을 그대로 그린다(분류는 하나만 —
// `category_ids` 0 또는 1개). 검색어 · 필터 · 분류가 바뀌면 처음부터 이어 읽고, 앞 요청 결과는 버린다. 실제 모드는 서버 순서 그대로이고
// 이름이 없으면(`name=null`) 이름 칸은 '—'다(id를 이름처럼 복제하지 않는다). 자료가 없는 모드(스위치 없는 Mock)는 지금처럼
// "백엔드 준비 전"이고 아무것도 부르지 않는다(`metadata.items.analyze`는 사용자 인벤토리 · 계획을 읽는 편집기 기능이라 쓰지 않는다).
// 한글명 저장은 Mock 미리보기 메모리 쓰기만(사용자 결정 1), 실제 모드는 꺼져 있다(사유 = 서버 `item_names_edit`).
part of '../metadata_manager_page.dart';

/// 자료가 없을 때 자리만 보이는 필터 칩(꺼짐 — 지금 빈 상태 그대로).
const _pendingItemFilters = [
  ('noKorean', '한글명 없음'),
  ('noIcon', '아이콘 없음'),
  ('noArt', '그림 없음'),
  ('manual', '수동 값'),
  ('noScan', '스캔 인식 안 됨'),
];

/// 행의 대표 상태(행 꼴): 서버가 준 상태 배지 중 가장 나쁜 것. 스캔 대상이 아닌 것은 문제가 아니다.
MmBadgeKind _itemKind(MmItemRow row) => MmBadgeKind.worst([
  row.nameState.kind,
  row.iconState.kind,
  if (row.scan != MmScanState.notScanned) row.scan.kind,
]);

class _ItemsTab extends StatefulWidget {
  const _ItemsTab({super.key, required this.preview, required this.revision});

  final MetadataPreviewSource preview;
  final int revision;

  @override
  State<_ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends State<_ItemsTab> {
  /// 지금 조건으로 끝까지 읽은 행(다시 읽는 동안에는 앞 결과를 둔다).
  _Load<List<MmItemRow>> _rows = const _Load.loading();

  /// 마지막으로 읽은 페이지(서버 facet · total). unavailable · 준비 전이면 null.
  MmItemPage? _page;
  MmRead<Object?>? _read;
  bool _pending = false;
  bool _loading = false;

  final _search = TextEditingController();
  final _name = TextEditingController();

  /// 고른 분류 facet id(하나만).
  String? _categoryId;
  final Set<String> _filters = {};
  String? _selected;
  String? _saveError;
  bool _saving = false;
  int _generation = 0;

  bool get _real => !widget.preview.isPreview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_ItemsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      _load();
    }
  }

  @override
  void dispose() {
    _generation += 1;
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  MmItemQuery get _query {
    final facets = _page?.filters ?? const <MmFacet>[];
    return MmItemQuery(
      query: _search.text,
      filterIds: [
        for (final facet in facets)
          if (_filters.contains(facet.id)) facet.id,
        for (final id in _filters)
          if (!facets.any((facet) => facet.id == id)) id,
      ],
      categoryId: _categoryId,
    );
  }

  /// 처음부터 끝까지 읽는다. 앞 요청의 늦은 응답은 세대 번호로 버린다.
  void _load() {
    final generation = ++_generation;
    final query = _query;
    _loading = true;
    _mmReadAll<MmItemPage>(
      read: (cursor) => widget.preview.itemPage(query, cursor: cursor),
      next: (page) => page.nextCursor,
      alive: () => mounted && generation == _generation,
    ).then(
      (paged) {
        if (paged == null || !mounted || generation != _generation) return;
        setState(() {
          _loading = false;
          if (paged.pending) {
            _pending = true;
            _read = null;
            _page = null;
            _rows = const _Load.value([]);
            return;
          }
          _pending = false;
          _read = paged.read;
          _page = paged.last;
          _rows = _Load.value(
            List<MmItemRow>.unmodifiable([
              for (final page in paged.pages) ...page.rows,
            ]),
          );
        });
      },
      onError: (Object error) {
        if (!mounted || generation != _generation) return;
        setState(() {
          _loading = false;
          _rows = _Load.error(error);
        });
      },
    );
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _load();
  });

  /// 표를 그릴 수 있는 행(준비 전 · unavailable · 실패 · 첫 읽기 중이면 null).
  List<MmItemRow>? get _shown {
    final read = _read;
    if (_pending || _rows.error != null) return null;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return null;
    }
    return _rows.value;
  }

  /// 이름 칸: 실제 모드는 이름이 없으면 '—'(id 복제 0), Mock은 지금처럼 id.
  String _nameText(MmItemRow row) => row.name ?? (_real ? '—' : row.itemId);

  /// 분류 이름: 서버 facet label, 없으면(Mock) 예시 이름.
  String _categoryLabel(MmItemRow row) {
    for (final facet in _page?.categories ?? const <MmFacet>[]) {
      if (facet.id == row.category.name) return facet.label;
    }
    return _real ? row.category.name : row.category.label;
  }

  void _select(String itemId) => setState(() {
    _selected = itemId;
    _saveError = null;
    _name.clear();
  });

  Future<void> _save(String itemId) async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    // MMC: 무엇이 어디에 남는지 확인한 뒤, 본 목록의 snapshot으로 쓴다(실제 모드는 D3로 꺼져 있다).
    final confirmed = await _mmConfirmWrite(
      context,
      preview: widget.preview,
      capability: MmWriteCapability.itemNamesEdit,
      title: '한글명 저장',
      what: [('무엇을', '한글명 · $itemId'), ('새 이름', name)],
    );
    if (!confirmed || !mounted || _saving) return;
    final snapshotId = _read?.snapshotId;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.preview.saveItemName(itemId, name, snapshotId: snapshotId);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _name.clear();
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows.loading && _page == null && !_pending) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(
          key: ValueKey('mm-items-loading'),
          minHeight: 2,
        ),
      );
    }
    if (rows.error case final error? when _page == null) {
      return Align(
        alignment: Alignment.topLeft,
        child: _mmListFailure(
          error,
          keyPrefix: 'mm-items',
          onRetry: () => setState(_load),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return _panes([
          _Pane(_categorySection(), width: _paneWidth(width, 0.135, 190, 300)),
          _Pane(_tableSection()),
          _Pane(_detailSection(), width: _paneWidth(width, 0.23, 300, 508)),
        ]);
      },
    );
  }

  Widget _categorySection() {
    final page = _page;
    final enabled = !_pending && page != null;
    Widget button(String? id, String label, String number) {
      final selected = _categoryId == id;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          excludeSemantics: true,
          child: GestureDetector(
            key: ValueKey('mm-items-category-${id ?? 'all'}'),
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? () => _change(() => _categoryId = id) : null,
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(7),
                gradient: selected
                    ? const LinearGradient(
                        colors: [Color(0xff6b3e6c), Color(0xff4a3552)],
                      )
                    : null,
                border: selected
                    ? const Border(
                        left: BorderSide(color: AppColors.accent, width: 3),
                      )
                    : null,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: mmText(
                      label,
                      style: mmStrongStyle.copyWith(
                        fontSize: AppType.bodySize,
                        color: selected
                            ? AppColors.text
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  mmText(number, style: mmMutedStyle),
                ],
              ),
            ),
          ),
        ),
      );
    }

    String count(int? value) => value == null ? '—' : '$value';
    final String allCount;
    if (page == null) {
      allCount = '—';
    } else if (_real && _categoryId != null) {
      // 분류를 고르면 서버 total은 그 분류의 수다 — 전체 수를 화면이 더해 만들지 않는다.
      allCount = '—';
    } else {
      allCount = '${page.total}';
    }
    return MmSection(
      key: const ValueKey('mm-items-categories'),
      title: '분류',
      child: _ScrollBody(
        keyPrefix: 'mm-items-categories',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            button(null, '전체', allCount),
            if (_pending)
              for (final category in MmItemCategory.values)
                button(category.name, category.label, '—')
            else
              for (final facet in page?.categories ?? const <MmFacet>[])
                button(facet.id, facet.label, count(facet.count)),
            const MmCaption('상태별'),
            for (final state in page?.states ?? const <MmItemStateCount>[])
              MmKeyValueRow(
                label: '',
                labelWidth: 0,
                value: switch (state.kind) {
                  final kind? => MmBadge(kind, label: state.label, small: true),
                  null => mmText(state.label, style: mmBodyStyle),
                },
                trailing: mmText(count(state.count), style: mmMutedStyle),
              ),
            if (page == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('—', style: mmMutedStyle),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tableSection() {
    final page = _page;
    final shown = _shown;
    final selected = _selected;
    final read = _read;
    final Widget empty;
    if (_pending) {
      empty = const MmPendingState(what: '아이템 · 재화 카탈로그 상태');
    } else if (read != null &&
        read.availability == MmReadAvailability.unavailable) {
      empty = _MmUnavailableState(reasons: read.reasons, keyName: 'items');
    } else if (_rows.error case final error?) {
      empty = _mmListFailure(
        error,
        keyPrefix: 'mm-items',
        onRetry: () => setState(_load),
      );
    } else {
      empty = const MmEmptyTable(
        title: '조건에 맞는 아이템이 없습니다',
        kind: MmBadgeKind.ok,
      );
    }
    final source = page?.source;
    return MmSection(
      key: const ValueKey('mm-items'),
      title: '아이템 · 재화 카탈로그',
      subtitle: page == null
          ? '백엔드 준비 전'
          : '전체 ${page.total} · 신규 ${page.newCount ?? '—'}',
      badges: [
        if (_pending)
          const MmPendingBadge()
        else if (source != null)
          MmSourceChip(source),
        ..._mmPartialBadges(read, key: 'items'),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MmSearchField(
                key: const ValueKey('mm-items-search'),
                controller: _search,
                hint: '이름 · item id 검색',
                width: 240,
                maxLength: mmReadQueryMaxLength,
                onChanged: (_) => _change(() {}),
              ),
              if (_pending)
                for (final (id, label) in _pendingItemFilters)
                  MmFilterChip(
                    key: ValueKey('mm-items-filter-$id'),
                    label: label,
                    selected: false,
                    disabledReason: '아이템 카탈로그 상태는 백엔드 준비 전입니다',
                    onChanged: null,
                  )
              else
                for (final facet in page?.filters ?? const <MmFacet>[])
                  MmFilterChip(
                    key: ValueKey('mm-items-filter-${facet.id}'),
                    label: facet.label,
                    count: facet.count == null ? '—' : '${facet.count}',
                    selected: _filters.contains(facet.id),
                    onChanged: (on) => _change(
                      () => on
                          ? _filters.add(facet.id)
                          : _filters.remove(facet.id),
                    ),
                  ),
              mmText(
                _real ? '정렬: 서버 순서(이름)' : '정렬: 문제 먼저',
                style: mmMutedStyle,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_loading && shown != null)
            const LinearProgressIndicator(
              key: ValueKey('mm-items-loading'),
              minHeight: 2,
            ),
          Expanded(
            child: MmTable(
              key: const ValueKey('mm-items-table-frame'),
              keyPrefix: 'mm-items-table',
              rowHeight: 33,
              columns: const [
                MmColumn('', width: 36),
                MmColumn('item id', width: 170),
                MmColumn('한글명', flex: 2),
                MmColumn('한글명 상태', width: 96),
                MmColumn('아이콘', width: 120),
                MmColumn('분류', width: 104, hideBelow: 950),
                MmColumn('쓰는 학생', width: 68, hideBelow: 820, alignEnd: true),
                MmColumn('스캔 인식', width: 74, hideBelow: 700),
                MmColumn('출처', width: 150, hideBelow: 1150),
              ],
              rowCount: shown?.length ?? 0,
              rowKey: (index) =>
                  ValueKey('mm-items-row-${shown![index].itemId}'),
              toneOf: (index) {
                final row = shown![index];
                if (row.itemId == selected) return MmRowTone.selected;
                return switch (_itemKind(row)) {
                  MmBadgeKind.blocked => MmRowTone.blocked,
                  MmBadgeKind.warn => MmRowTone.warn,
                  _ => MmRowTone.normal,
                };
              },
              onTap: (index) => _select(shown![index].itemId),
              cells: (index) => _itemCells(shown![index]),
              empty: empty,
            ),
          ),
          const SizedBox(height: 6),
          mmText(
            switch ((page, shown)) {
              (null, _) when _pending =>
                '이 모드에서는 카탈로그 상태를 읽는 메서드를 부르지 않습니다(백엔드 준비 전)',
              (final MmItemPage page, final List<MmItemRow> shown) =>
                _real
                    ? '정렬: 서버 순서(이름) · 표시 ${shown.length} / ${page.total}'
                    : '정렬: 문제 먼저(막힘 → 경고 → 정상) · 표시 ${shown.length} / ${page.total}',
              _ => '—',
            },
            key: const ValueKey('mm-items-count'),
            style: mmMutedStyle,
          ),
        ],
      ),
    );
  }

  List<Widget> _itemCells(MmItemRow row) {
    final korean = row.nameState == MmNameState.korean;
    final name = _nameText(row);
    return [
      MmPortrait(
        asset: row.iconAsset,
        width: 24,
        height: 24,
        radius: 3,
        missing:
            row.iconState == MmIconState.missing ||
            row.iconState == MmIconState.installMissing,
      ),
      mmText(row.itemId, style: mmMonoStyle),
      Row(
        children: [
          // MMP1 #11: 이름이 "신규" 꼬리표와 반씩 나누지 않고 3 : 1.
          Flexible(
            flex: 3,
            child: mmText(
              name,
              style: korean
                  ? mmBodyStyle
                  : row.name == null && _real
                  ? mmMutedStyle
                  : (row.name == null ? mmMonoStyle : mmBodyStyle).copyWith(
                      color: MmColors.warnText,
                    ),
            ),
          ),
          if (row.isNew) ...[
            const SizedBox(width: 6),
            Flexible(
              child: mmFit(const MmTag('신규', tone: MmTagTone.pink, height: 18)),
            ),
          ],
        ],
      ),
      mmFit(
        MmBadge(row.nameState.kind, label: row.nameState.label, small: true),
      ),
      mmFit(
        MmBadge(row.iconState.kind, label: row.iconState.label, small: true),
      ),
      mmText(_categoryLabel(row), style: mmMutedStyle),
      mmText(row.usedBy == null ? '—' : '${row.usedBy}'),
      MmBadgeIcon(row.scan.kind, label: row.scan.label),
      mmFit(MmSourceChip(row.source)),
    ];
  }

  Widget _detailSection() {
    final selectedId = _selected;
    final shown = _shown;
    MmItemRow? row;
    if (shown != null && selectedId != null) {
      for (final candidate in shown) {
        if (candidate.itemId == selectedId) row = candidate;
      }
    }
    return MmSection(
      key: const ValueKey('mm-items-detail'),
      title: '고른 아이템',
      subtitle: '한글명 · 아이콘 · 쓰는 곳',
      child: shown == null
          ? const Align(
              alignment: Alignment.topCenter,
              child: MmPendingState(what: '아이템 상세'),
            )
          : row == null
          ? const Align(
              alignment: Alignment.topCenter,
              child: MmEmptyTable(
                title: '표에서 아이템을 고르세요',
                message: '고른 아이템의 한글명 · 아이콘 · 쓰는 곳이 여기 보입니다.',
              ),
            )
          : _ScrollBody(
              keyPrefix: 'mm-items-detail',
              child: _itemDetail(shown, row),
            ),
    );
  }

  Widget _itemDetail(List<MmItemRow> all, MmItemRow row) {
    final korean = row.nameState == MmNameState.korean;
    final writable = _mmCanWrite(
      context,
      widget.preview,
      MmWriteCapability.itemNamesEdit,
    );
    final canSave = writable && !_saving && _name.text.trim().isNotEmpty;
    final line = [
      for (final id in row.line)
        for (final candidate in all)
          if (candidate.itemId == id) candidate,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            MmPortrait(
              asset: row.iconAsset,
              width: 56,
              height: 56,
              radius: 6,
              missing:
                  row.iconState == MmIconState.missing ||
                  row.iconState == MmIconState.installMissing,
              missingLabel:
                  row.iconState == MmIconState.missing ||
                      row.iconState == MmIconState.installMissing
                  ? '아이콘 없음'
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  mmText(
                    _nameText(row),
                    key: const ValueKey('mm-items-detail-name'),
                    style: mmStrongStyle.copyWith(
                      fontSize: AppType.titleMediumSize,
                      color: korean ? AppColors.text : MmColors.warnText,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Flexible(child: mmText(row.itemId, style: mmMonoStyle)),
                      const SizedBox(width: 6),
                      MmBadge(
                        row.nameState.kind,
                        label: row.nameState.label,
                        small: true,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _factTile([
          MmFact(
            '원본 이름 (JP)',
            value: row.jpName,
            source: _page?.source ?? row.source,
          ),
          MmFact('KR 이름', value: row.krNote),
          MmFact('분류', value: row.categoryNote, source: row.source),
          MmFact(
            '아이콘 주소 키',
            value: row.addressKey,
            mono: true,
            badge: (row.iconState.kind, row.iconState.label),
          ),
          MmFact('쓰는 곳', value: row.usage),
        ]),
        const MmCaption('한글명 채우기 (수동)'),
        MmTextField(
          key: const ValueKey('mm-items-name-field'),
          controller: _name,
          hint: writable ? '한글명' : '실제 모드에서는 저장하지 않습니다',
          enabled: writable,
          semanticLabel: '한글명',
          onChanged: (_) => setState(() => _saveError = null),
          onSubmitted: (_) {
            if (canSave) _save(row.itemId);
          },
        ),
        const SizedBox(height: 6),
        Text(
          "저장하면 출처가 '수동'으로 남고 ⑥ 변경 검토에 L2로 올라갑니다",
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: mmMutedStyle,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (line.length > 1)
              mmGuardedButton(
                key: const ValueKey('mm-items-name-line'),
                label: '${line.first.lineLabel}~${line.last.lineLabel} 한 번에',
                onPressed: null,
                reason: '같은 줄 한 번에 채우기는 XB 계약 뒤에 켭니다. 지금은 한 줄씩 저장합니다.',
              ),
            mmGuardedButton(
              key: const ValueKey('mm-items-name-save'),
              label: '저장',
              icon: Icons.save_outlined,
              height: 40,
              variant: TonalButtonVariant.primary,
              onPressed: canSave ? () => _save(row.itemId) : null,
              reason: writable
                  ? '한글명을 적으면 켜집니다(빈 값은 저장하지 않습니다).'
                  : _mmWriteOff(context, MmWriteCapability.itemNamesEdit),
            ),
          ],
        ),
        _writeError(_saveError, key: const ValueKey('mm-items-name-error')),
        if (row.previews.isNotEmpty) ...[
          const MmCaption('미리보기 · 쓰이는 화면'),
          _factTile([
            for (final (label, where) in row.previews)
              MmFact(where, value: label),
          ], labelWidth: 130),
        ],
        if (line.length > 1) ...[
          MmCaption(
            '같은 줄 · ${row.categoryNote ?? _categoryLabel(row)} ${line.length}',
          ),
          _factTile([
            for (final item in line)
              MmFact(
                item.lineLabel ?? item.itemId,
                value: _nameText(item),
                badge: (item.nameState.kind, item.nameState.label),
              ),
          ], labelWidth: 60),
        ],
      ],
    );
  }
}
