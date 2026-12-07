// ② 학생(MM1, 시안 MM-Students · 상세 · 별명 · 선물 · 성장 재화): 목록 표 + 오른쪽 요약, 하위 화면(상세 · 별명 · 선물 · 성장 재화 ·
// 편집기) 전환. 하위 화면은 왼쪽에 좁은 학생 목록을 둔다.
//
// 자료(MMA): 목록은 [MetadataPreviewSource.studentPage] — 실제 모드는 A `students.list`, Mock 미리보기는 같은 꼴의 예시 페이지다.
// 검색어 · 서버(전체 · KR · JP, 사용자 결정 2026-11-05) · 필터 칩을 서버에 보내고, 필터 칩 · 수 · total은 응답 `filters` ·
// `categories` · `total`을 그대로 그린다(화면이 칩 개수를 고정하거나 다시 세지 않는다). limit 200으로 `next_cursor`가 null이 될 때까지
// 이어 읽어 한 목록으로 보이고, 조건이 바뀌면 처음부터 읽고 앞 요청 결과는 버린다. `StaleSnapshot`이면 처음부터 한 번 다시 읽는다.
// 편집기(사용자 결정 3 · 4) = 기존 [MetadataEditorPage] 그대로(읽기 · 편집 · 저장 메서드 · 경로 그대로), 같은 학생으로 연다.
part of '../metadata_manager_page.dart';

/// ② 학생의 하위 화면.
enum _StudentView { list, detail, aliases, gifts, growth, editor }

class _StudentsTab extends StatefulWidget {
  const _StudentsTab({
    super.key,
    required this.client,
    required this.service,
    required this.preview,
    required this.revision,
    required this.openEditor,
    required this.onGo,
  });

  final ToolBackend client;
  final MetadataManagerService service;
  final MetadataPreviewSource preview;
  final int revision;
  final bool openEditor;
  final ValueChanged<MetadataManagerTab> onGo;

  @override
  State<_StudentsTab> createState() => _StudentsTabState();
}

class _StudentsTabState extends State<_StudentsTab> {
  /// 지금 조건으로 끝까지 읽은 행(다시 읽는 동안에는 앞 결과를 둔다).
  _Load<List<MmStudentSummary>> _rows = const _Load.loading();

  /// 마지막으로 읽은 페이지(서버 facet · total). unavailable이면 null.
  MmStudentPage? _page;

  /// 마지막 읽기의 availability · 사유. 준비 전이면 null.
  MmRead<Object?>? _read;

  /// 자료가 없다(준비 전 — 스위치 없는 Mock 등).
  bool _pending = false;
  bool _loading = false;

  String? _selectedId;

  /// 고른 학생(조건이 바뀌어 목록에서 빠져도 하위 화면은 그대로 둔다).
  MmStudentSummary? _selectedRow;
  late _StudentView _view = widget.openEditor
      ? _StudentView.editor
      : _StudentView.list;
  final _search = TextEditingController();

  /// 고른 필터 · 분류 facet id(서버가 준 id 그대로).
  final Set<String> _filters = {};
  final Set<String> _categories = {};
  MmServerScope _server = MmServerScope.all;
  int _generation = 0;

  bool get _real => !widget.preview.isPreview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_StudentsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview) ||
        !identical(oldWidget.client, widget.client)) {
      _load();
    }
  }

  @override
  void dispose() {
    // 진행 중인 읽기의 결과는 버린다.
    _generation += 1;
    _search.dispose();
    super.dispose();
  }

  /// 고른 facet id를 응답 순서대로(응답에 없는 것은 뒤에).
  List<String> _ordered(Set<String> selected, List<MmFacet> facets) => [
    for (final facet in facets)
      if (selected.contains(facet.id)) facet.id,
    for (final id in selected)
      if (!facets.any((facet) => facet.id == id)) id,
  ];

  MmStudentQuery get _query => MmStudentQuery(
    query: _search.text,
    server: _server,
    filterIds: _ordered(_filters, _page?.filters ?? const []),
    categoryIds: _ordered(_categories, _page?.categories ?? const []),
  );

  /// 처음부터 끝까지 읽는다. 앞 요청의 늦은 응답은 세대 번호로 버린다.
  void _load() {
    final generation = ++_generation;
    final query = _query;
    _loading = true;
    _mmReadAll<MmStudentPage>(
      read: (cursor) => widget.preview.studentPage(query, cursor: cursor),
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
          final rows = List<MmStudentSummary>.unmodifiable([
            for (final page in paged.pages) ...page.rows,
          ]);
          _rows = _Load.value(rows);
          for (final row in rows) {
            if (row.studentId == _selectedId) _selectedRow = row;
          }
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

  void _reload() => setState(_load);

  /// 조건을 바꾸고 처음부터 읽는다.
  void _change(VoidCallback change) => setState(() {
    change();
    _load();
  });

  MmStudentSummary? get _selected {
    final id = _selectedId;
    if (id == null) return null;
    for (final row in _rows.value ?? const <MmStudentSummary>[]) {
      if (row.studentId == id) return row;
    }
    final cached = _selectedRow;
    return cached?.studentId == id ? cached : null;
  }

  List<MmStudentSummary> get _visible =>
      _rows.value ?? const <MmStudentSummary>[];

  void _remember(String id) {
    _selectedId = id;
    for (final row in _visible) {
      if (row.studentId == id) _selectedRow = row;
    }
  }

  void _selectRow(String id) => setState(() => _remember(id));

  void _open(_StudentView view, [String? id]) => setState(() {
    if (id != null) _remember(id);
    _view = view;
  });

  void _jump(MmJump jump) {
    switch (jump) {
      case MmJump.detail:
        _open(_StudentView.detail);
      case MmJump.aliases:
        _open(_StudentView.aliases);
      case MmJump.gifts:
        _open(_StudentView.gifts);
      case MmJump.growth:
        _open(_StudentView.growth);
      case MmJump.installLinks:
        widget.onGo(MetadataManagerTab.assets);
      case MmJump.recognition:
        widget.onGo(MetadataManagerTab.recognition);
      case MmJump.items:
        widget.onGo(MetadataManagerTab.items);
      case MmJump.diff:
        widget.onGo(MetadataManagerTab.diff);
    }
  }

  /// 편집기에서 돌아온다: 저장했을 수 있으니 목록을 다시 읽는다.
  void _closeEditor() => setState(() {
    _view = _selected == null ? _StudentView.list : _StudentView.detail;
    _load();
  });

  @override
  Widget build(BuildContext context) {
    if (_view == _StudentView.editor) return _editor();
    final rows = _rows;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (_view == _StudentView.list) {
          final panelWidth = (width * 0.27).clamp(380.0, 604.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _tableSection(rows)),
              const SizedBox(width: 16),
              SizedBox(
                width: panelWidth,
                child: _SummaryPanel(
                  key: const ValueKey('mm-student-summary'),
                  student: _selected,
                  real: _real,
                  onJump: _jump,
                  onOpen: _open,
                ),
              ),
            ],
          );
        }
        final listWidth = (width * 0.15).clamp(240.0, 330.0);
        final selected = _selected;
        final Widget body;
        if (selected == null) {
          body = const MmSection(
            title: '학생',
            child: MmEmptyTable(
              title: '학생을 고르세요',
              message: '왼쪽 목록에서 학생을 고르면 이 자리에 나옵니다.',
            ),
          );
        } else {
          body = switch (_view) {
            _StudentView.detail => _StudentDetailView(
              key: ValueKey('mm-detail-${selected.studentId}'),
              client: widget.client,
              service: widget.service,
              preview: widget.preview,
              student: selected,
              revision: widget.revision,
              onGo: widget.onGo,
              onOpen: _open,
            ),
            _StudentView.aliases => _StudentAliasesView(
              key: ValueKey('mm-aliases-${selected.studentId}'),
              preview: widget.preview,
              student: selected,
              revision: widget.revision,
            ),
            _StudentView.gifts => _StudentGiftsView(
              key: ValueKey('mm-gifts-${selected.studentId}'),
              preview: widget.preview,
              student: selected,
              revision: widget.revision,
              onGo: widget.onGo,
            ),
            _StudentView.growth => _StudentGrowthView(
              key: ValueKey('mm-growth-${selected.studentId}'),
              preview: widget.preview,
              student: selected,
              revision: widget.revision,
              onGo: widget.onGo,
            ),
            _StudentView.list || _StudentView.editor => const SizedBox.shrink(),
          };
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: listWidth, child: _narrowList(rows)),
            const SizedBox(width: 16),
            Expanded(child: body),
          ],
        );
      },
    );
  }

  /// 목록 자리 안내: 준비 전 · unavailable · 실패 · 읽는 중.
  Widget _rowsNotice(_Load<List<MmStudentSummary>> rows) {
    if (rows.error case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _mmListFailure(
          error,
          keyPrefix: 'mm-students',
          onRetry: _reload,
        ),
      );
    }
    if (_pending) {
      return Align(
        alignment: Alignment.topLeft,
        child: widget.service.offlineLabel != null
            ? _Notice(
                key: const ValueKey('mm-students-error'),
                chip: '빈 상태',
                message: widget.client is MockToolBackend
                    ? 'mock 모드에서는 Python 백엔드 작업을 쓸 수 없습니다.'
                    : '이 백엔드는 envelope 전송을 지원하지 않아 학생 목록(읽기 9 메서드)을 읽지 않았습니다.',
              )
            : const MmPendingState(
                key: ValueKey('mm-students-pending'),
                what: '학생 목록',
              ),
      );
    }
    final read = _read;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return _MmUnavailableState(reasons: read.reasons, keyName: 'students');
    }
    return const Align(
      alignment: Alignment.topCenter,
      child: LinearProgressIndicator(
        key: ValueKey('mm-students-loading'),
        minHeight: 2,
      ),
    );
  }

  /// 표를 그릴 수 있는 행(실패 · 준비 전 · unavailable · 첫 읽기 중이면 null).
  List<MmStudentSummary>? _tableRows(_Load<List<MmStudentSummary>> rows) {
    final read = _read;
    if (rows.error != null || _pending) return null;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return null;
    }
    return rows.value;
  }

  bool get _hasConditions =>
      _search.text.isNotEmpty ||
      _filters.isNotEmpty ||
      _categories.isNotEmpty ||
      _server != MmServerScope.all;

  Widget _tableSection(_Load<List<MmStudentSummary>> rows) {
    final shown = _tableRows(rows);
    final page = _page;
    final total = page?.total;
    final String subtitle;
    if (shown == null || total == null) {
      subtitle = '';
    } else if (_real) {
      subtitle = '메타데이터 $total명 · 실제 값(students.list) · 없는 칸은 —';
    } else {
      final added = shown.where((row) => row.tag == MmStudentTag.added).length;
      final changed = shown.where((row) => row.tag != null).length;
      subtitle = '메타데이터 $total명 · 이번 패치 신규 $added · 변경 $changed';
    }
    return MmSection(
      key: const ValueKey('mm-students'),
      title: '학생',
      subtitle: subtitle,
      badges: _mmPartialBadges(_read, key: 'students'),
      trailing: [
        MmButton(
          key: const ValueKey('mm-students-reload'),
          label: '새로 고침',
          icon: Icons.refresh,
          onPressed: _reload,
        ),
        MmButton(
          key: const ValueKey('mm-students-add'),
          label: '학생 추가 (수동)',
          icon: Icons.add,
          onPressed: () => setState(() {
            _selectedId = null;
            _selectedRow = null;
            _view = _StudentView.editor;
          }),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _filterBar(),
          const SizedBox(height: 10),
          if (_loading && shown != null)
            const LinearProgressIndicator(
              key: ValueKey('mm-students-loading'),
              minHeight: 2,
            ),
          Expanded(
            child: shown == null
                ? _rowsNotice(rows)
                : _StudentTable(
                    rows: shown,
                    selectedId: _selectedId,
                    onTap: _selectRow,
                    onDoubleTap: (id) => _open(_StudentView.detail, id),
                    empty: MmEmptyTable(
                      title: _hasConditions ? '조건에 맞는 학생이 없습니다' : '학생이 없습니다',
                      message: !_hasConditions
                          ? '메타데이터에 학생이 없습니다.'
                          : _real
                          ? '검색어 · 서버 · 필터를 지우면 처음부터 다시 읽습니다.'
                          : '검색어나 필터를 바꾸면 ${total ?? 0}명을 모두 봅니다.',
                      action: !_hasConditions
                          ? null
                          : MmButton(
                              key: const ValueKey('mm-students-clear'),
                              label: '필터 지우기',
                              onPressed: () => _change(() {
                                _filters.clear();
                                _categories.clear();
                                _server = MmServerScope.all;
                                _search.clear();
                              }),
                            ),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            children: [
              Text(
                '표시 ${shown?.length ?? 0} / 전체 ${total ?? 0}',
                key: const ValueKey('mm-students-count'),
                style: mmMutedStyle,
              ),
              Text(_real ? '정렬: 서버 순서(이름)' : '정렬: 이름 ↑', style: mmMutedStyle),
              const Text(
                '점 모양: ● 정상 · ▲ 경고 · ■ 막힘 · ◌ 수동 · ○ 모름',
                style: mmMutedStyle,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _filterBar() {
    final page = _page;
    final filters = page?.filters ?? const <MmFacet>[];
    final categories = page?.categories ?? const <MmFacet>[];
    String count(MmFacet facet) => facet.count == null ? '—' : '${facet.count}';
    return Wrap(
      spacing: 6,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        MmSearchField(
          key: const ValueKey('mm-students-search'),
          controller: _search,
          hint: _real ? '이름 · student id · 별명 검색' : '이름 · 별명 검색',
          width: 300,
          maxLength: mmReadQueryMaxLength,
          onChanged: (_) => _change(() {}),
        ),
        const SizedBox(width: 6),
        SkewSegmented<MmServerScope>(
          key: const ValueKey('mm-students-server'),
          height: 30,
          fontSize: AppType.bodySmallSize,
          horizontalPadding: 12,
          segments: [
            for (final scope in MmServerScope.values)
              SkewSegment(value: scope, label: scope.label),
          ],
          selected: _server,
          onChanged: (scope) => _change(() => _server = scope),
        ),
        const SizedBox(width: 6),
        for (final facet in filters)
          MmFilterChip(
            key: ValueKey('mm-students-filter-${facet.id}'),
            label: facet.label,
            selected: _filters.contains(facet.id),
            count: count(facet),
            onChanged: (on) => _change(
              () => on ? _filters.add(facet.id) : _filters.remove(facet.id),
            ),
          ),
        for (final facet in categories)
          MmFilterChip(
            key: ValueKey('mm-students-category-${facet.id}'),
            label: facet.label,
            selected: _categories.contains(facet.id),
            count: count(facet),
            onChanged: (on) => _change(() {
              _categories.clear();
              if (on) _categories.add(facet.id);
            }),
          ),
        const SizedBox(width: 6),
        const Text(
          '스 스탯 · 선 선물 · 성 성장 재화 · 초 초상 · 엘 엘레프 · 인 인식 템플릿',
          style: mmMutedStyle,
        ),
      ],
    );
  }

  Widget _narrowList(_Load<List<MmStudentSummary>> rows) {
    final shown = _tableRows(rows);
    return MmSection(
      key: const ValueKey('mm-students-narrow'),
      title: '학생',
      subtitle: '${shown?.length ?? 0}명',
      trailing: [
        MmButton(
          key: const ValueKey('mm-students-back'),
          label: '목록',
          icon: Icons.view_list,
          height: 28,
          onPressed: () => setState(() => _view = _StudentView.list),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MmSearchField(
            key: const ValueKey('mm-students-narrow-search'),
            controller: _search,
            hint: _real ? '이름 · id · 별명' : '이름 · 별명',
            maxLength: mmReadQueryMaxLength,
            onChanged: (_) => _change(() {}),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: shown == null
                ? _rowsNotice(rows)
                : MmTable(
                    keyPrefix: 'mm-students-narrow-table',
                    rowHeight: 30,
                    columns: const [
                      MmColumn('', width: 28),
                      MmColumn('이름'),
                      MmColumn('', width: 24),
                    ],
                    rowCount: shown.length,
                    rowKey: (index) =>
                        ValueKey('mm-narrow-row-${shown[index].studentId}'),
                    toneOf: (index) => _rowTone(shown[index], _selectedId),
                    onTap: (index) => _selectRow(shown[index].studentId),
                    cells: (index) {
                      final row = shown[index];
                      return [
                        MmPortrait(
                          asset: row.portraitAsset,
                          width: 24,
                          height: 24,
                        ),
                        Text(
                          row.name,
                          style: mmBodyStyle.copyWith(
                            fontWeight: AppType.semiBold,
                          ),
                        ),
                        MmBadgeIcon(row.status, label: row.statusText),
                      ];
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _editor() {
    final selected = _selected;
    return Column(
      key: const ValueKey('mm-student-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            MmButton(
              key: const ValueKey('mm-editor-back'),
              label: selected == null ? '학생 목록' : '학생 상세',
              icon: Icons.arrow_back,
              onPressed: _closeEditor,
            ),
            const SizedBox(width: 12),
            Flexible(
              child: mmText(
                selected == null
                    ? '편집기 · 기존 학생 메타데이터 편집기'
                    : '편집기 · ${selected.name}',
                style: mmDisplayStyle,
              ),
            ),
            const SizedBox(width: 12),
            const Flexible(
              child: Text(
                '읽기 · 편집 · 저장은 기존 메서드 그대로입니다',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mmMutedStyle,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          // 편집기의 ListTile이 잉크를 그릴 수 있게 Material로 감싼다(DecoratedBox 바탕은 잉크를 가린다).
          child: Material(
            color: MmColors.section,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: MmColors.sectionLine),
            ),
            child: MetadataEditorPage(
              client: widget.client,
              initialStudentId: _selectedId,
              onSelectedStudentChanged: (id) {
                if (id != null && mounted) setState(() => _remember(id));
              },
            ),
          ),
        ),
      ],
    );
  }
}

MmRowTone _rowTone(MmStudentSummary row, String? selectedId) {
  if (row.studentId == selectedId) return MmRowTone.selected;
  return switch (row.status) {
    MmBadgeKind.blocked => MmRowTone.blocked,
    MmBadgeKind.warn => MmRowTone.warn,
    _ => MmRowTone.normal,
  };
}

/// 상태 배지(실제 모드 글 = 서버 `status.text`, Mock = 상태 이름).
Widget _statusBadge(MmBadgeKind kind, String? text, {bool small = true}) {
  final badge = MmBadge(kind, label: text, small: small);
  return text == null ? badge : Tooltip(message: text, child: badge);
}

/// 목록 표(시안 열 30 · 이름 1.5fr · 130 · 44 · 82 · 86 · 36 · 78 · 64 · 128 · 150 · 70, 행 31).
class _StudentTable extends StatelessWidget {
  const _StudentTable({
    required this.rows,
    required this.selectedId,
    required this.onTap,
    required this.onDoubleTap,
    required this.empty,
  });

  final List<MmStudentSummary> rows;
  final String? selectedId;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onDoubleTap;
  final Widget empty;

  @override
  Widget build(BuildContext context) => MmTable(
    keyPrefix: 'mm-students-table',
    columns: [
      const MmColumn('', width: 30),
      const MmColumn('이름', flex: 3),
      const MmColumn('student id', width: 130, hideBelow: 1100),
      const MmColumn('별명', width: 44),
      const MmColumn('학교', width: 82, hideBelow: 760),
      const MmColumn('공격 · 방어', width: 86, hideBelow: 980),
      const MmColumn('폼', width: 36),
      const MmColumn('KR', width: 78),
      const MmColumn('JP', width: 64, hideBelow: 1200),
      const MmColumn('', width: 128, head: MmCompletenessHead()),
      const MmColumn('마지막 변경', width: 150, hideBelow: 1300),
      // MMP1 #9: 서버 상태 글(예 "아직 검증되지 않았습니다.")이 있으면 상태 칸을 넓힌다(전 70 — "아직 …"만 보였다).
      // Mock 예시는 글 없이 짧은 이름표(정상 · 막힘)라 그대로 70.
      MmColumn(
        '상태',
        width: rows.any((row) => row.statusText != null) ? 150 : 70,
      ),
    ],
    rowCount: rows.length,
    rowKey: (index) => ValueKey('mm-student-row-${rows[index].studentId}'),
    toneOf: (index) => _rowTone(rows[index], selectedId),
    onTap: (index) => onTap(rows[index].studentId),
    onDoubleTap: (index) => onDoubleTap(rows[index].studentId),
    empty: empty,
    cells: (index) {
      final row = rows[index];
      final tag = row.tag;
      final aliases = row.aliases;
      return [
        MmPortrait(asset: row.portraitAsset, width: 26, height: 26),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: mmText(
                row.name,
                style: mmBodyStyle.copyWith(fontWeight: AppType.semiBold),
              ),
            ),
            if (tag != null) ...[
              const SizedBox(width: 6),
              BaChip(
                label: tag.label,
                tone: tag == MmStudentTag.added ? AppTones.pink : AppTones.warn,
                height: 20,
              ),
            ],
          ],
        ),
        Text(row.studentId, style: mmMonoStyle),
        Text(aliases == null ? '—' : '${aliases.length}', style: mmMutedStyle),
        Text(row.school ?? '—'),
        mmAttributes(row.attack, row.defense),
        Text(row.formCount == null ? '—' : '${row.formCount}'),
        MmBadge(row.kr.kind, label: row.kr.label, small: true),
        MmBadge(row.jp.kind, label: row.jp.label, small: true),
        MmCompletenessDots(row.completeness),
        Text(row.lastChange ?? '—', style: mmMutedStyle),
        _statusBadge(row.status, row.statusText),
      ];
    },
  );
}

/// 오른쪽 요약(시안 604 폭).
class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel({
    super.key,
    required this.student,
    required this.real,
    required this.onJump,
    required this.onOpen,
  });

  final MmStudentSummary? student;
  final bool real;
  final ValueChanged<MmJump> onJump;
  final void Function(_StudentView view, [String? id]) onOpen;

  @override
  Widget build(BuildContext context) {
    final student = this.student;
    return MmSection(
      title: '선택한 학생',
      subtitle: '행을 고르면 여기에 요약 · 두 번 누르면 상세',
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: student == null
          ? const MmEmptyTable(
              title: '학생을 고르세요',
              message: '표의 행을 누르면 요약이 나옵니다. 두 번 누르면 상세로 갑니다.',
            )
          : SingleChildScrollView(child: _content(student)),
    );
  }

  Widget _content(MmStudentSummary student) {
    final tag = student.tag;
    final aliases = student.aliases;
    final source = student.source;
    final completenessText = student.completenessText;
    final details = [
      ?student.school,
      if (student.formCount case final forms?)
        '폼 $forms${student.groupLabel == null ? '' : ' (${student.groupLabel})'}',
    ].join(' · ');
    Widget cap(String text, [List<Widget> trailing = const []]) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Row(
        children: [
          Text(text, style: mmCapStyle),
          const Spacer(),
          ...trailing,
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            MmPortrait(
              asset: student.portraitAsset,
              width: 120,
              height: 97,
              radius: 8,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: mmText(
                          student.name,
                          key: const ValueKey('mm-summary-name'),
                          style: mmDisplayStyle.copyWith(
                            fontSize: AppType.headlineLargeSize,
                          ),
                        ),
                      ),
                      if (tag != null) ...[
                        const SizedBox(width: 8),
                        BaChip(
                          label: tag.label,
                          tone: tag == MmStudentTag.added
                              ? AppTones.pink
                              : AppTones.warn,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: mmText(student.studentId, style: mmMonoStyle),
                      ),
                      if (source != null) ...[
                        const SizedBox(width: 6),
                        Flexible(child: MmSourceChip(source)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: mmText(
                          details.isEmpty ? '—' : details,
                          style: mmMutedStyle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      mmAttributes(student.attack, student.defense),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        cap('완결성'),
        Row(
          children: [
            for (final (index, kind) in student.completeness.indexed) ...[
              if (index > 0) const SizedBox(width: 6),
              Expanded(
                child: MmTile(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      mmText(mmCompletenessNames[index], style: mmCapStyle),
                      const SizedBox(height: 6),
                      MmBadgeIcon(
                        kind,
                        label: completenessText == null
                            ? null
                            : completenessText[index],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        cap('문제 ${student.problems.length}'),
        if (student.problems.isEmpty)
          Text(
            real ? '응답에서 알 수 있는 문제는 없습니다(모르는 칸은 —).' : '문제 없음',
            style: mmMutedStyle,
          )
        else
          MmTile(
            child: Column(
              children: [
                for (final problem in student.problems)
                  MmCheckRow(
                    kind: problem.kind,
                    name: problem.text,
                    trailing: switch (problem.target) {
                      final target? => MmButton(
                        label: target.label,
                        height: 28,
                        onPressed: () => onJump(target),
                      ),
                      null => null,
                    },
                  ),
              ],
            ),
          ),
        cap(aliases == null ? '별명 —' : '별명 ${aliases.length}', [
          MmButton(
            key: const ValueKey('mm-summary-aliases'),
            label: '별명 편집',
            height: 28,
            onPressed: () => onOpen(_StudentView.aliases),
          ),
        ]),
        if (aliases == null)
          const Align(alignment: Alignment.centerLeft, child: MmPendingBadge())
        else if (aliases.isEmpty)
          const Text('별명 없음', style: mmMutedStyle)
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final alias in aliases) MmAliasChip(alias)],
          ),
        cap('바로 가기'),
        Row(
          children: [
            Expanded(
              child: MmButton(
                key: const ValueKey('mm-summary-detail'),
                label: '상세 · 자산 상태',
                height: 36,
                onPressed: () => onOpen(_StudentView.detail),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: MmButton(
                key: const ValueKey('mm-summary-gifts'),
                label: '선물 리스트',
                height: 36,
                onPressed: () => onOpen(_StudentView.gifts),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: MmButton(
                key: const ValueKey('mm-summary-growth'),
                label: '성장 재화',
                height: 36,
                onPressed: () => onOpen(_StudentView.growth),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: MmButton(
                key: const ValueKey('mm-summary-diff'),
                label: '지난 배포와 차이',
                height: 36,
                onPressed: () => onJump(MmJump.diff),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
