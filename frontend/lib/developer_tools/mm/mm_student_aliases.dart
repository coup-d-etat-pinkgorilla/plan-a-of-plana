// ② 별명 편집(MM1, 시안 MM-Student-Aliases — "태그처럼 겹쳐도 허용 · 별도 파일 저장").
//
// 별명 칩 + 추가 · 지우기 · 되돌리기 → 미리보기(전 → 후, 같은 별명을 가진 학생) → 적용 2단계. 겹침(다른 학생과 같은 별명)은 경고가
// 아니라 "같이 씀"으로 보이고 막지 않는다. 형식(공백 · 같은 학생 안 중복 · 빈 값)만 저장할 때 자동 정리한다([mmNormalizeAliases]).
// Mock 미리보기의 적용은 메모리 안에서만 바뀐다.
// 실제 모드(MMA): 저장된 별명 · 저장 위치 · 같은 별명 = A `students.aliases.get`(`shared_with`, 정규화 비교는 서버 몫), 색인 · 단독 사용
// 제한어 = A `students.aliases.index`(CM 검토 전 `verified=false` 그대로 — partial 사유). 별명 쓰기는 꺼져 있다(사유 = 서버
// `aliases_edit`). 화면은 같이 씀을 다시 판정하지 않는다.
part of '../metadata_manager_page.dart';

class _StudentAliasesView extends StatefulWidget {
  const _StudentAliasesView({
    super.key,
    required this.preview,
    required this.student,
    required this.revision,
  });

  final MetadataPreviewSource preview;
  final MmStudentSummary student;
  final int revision;

  @override
  State<_StudentAliasesView> createState() => _StudentAliasesViewState();
}

class _StudentAliasesViewState extends State<_StudentAliasesView> {
  _Load<(MmRead<MmStudentAliases>, MmRead<MmAliasIndex>)?> _data =
      const _Load.loading();
  List<String> _draft = const [];
  bool _previewing = false;
  bool _applying = false;
  String? _message;
  final _input = TextEditingController();
  final _indexSearch = TextEditingController();
  final _scroll = ScrollController();
  int _indexFilter = 0;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_StudentAliasesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        oldWidget.student.studentId != widget.student.studentId) {
      _load();
    }
  }

  @override
  void dispose() {
    _generation += 1;
    _input.dispose();
    _indexSearch.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _load() {
    final generation = ++_generation;
    final id = widget.student.studentId;
    () async {
      final aliases = await widget.preview.aliases(id);
      final index = await widget.preview.aliasIndex();
      if (aliases == null || index == null) return null;
      return (aliases, index);
    }().then(
      (value) {
        if (!mounted || generation != _generation) return;
        setState(() {
          _data = _Load.value(value);
          _draft = List.of(value?.$1.data?.aliases ?? const <String>[]);
          _previewing = false;
        });
      },
      onError: (Object error) {
        if (!mounted || generation != _generation) return;
        setState(() => _data = _Load.error(error));
      },
    );
  }

  void _add() {
    final text = _input.text;
    if (text.isEmpty) return;
    setState(() {
      _draft = [..._draft, text];
      _input.clear();
      _previewing = false;
      _message = null;
    });
  }

  void _remove(int index) => setState(() {
    _draft = [..._draft]..removeAt(index);
    _previewing = false;
    _message = null;
  });

  void _reset() => setState(() {
    _draft = List.of(_data.value?.$1.data?.aliases ?? const <String>[]);
    _previewing = false;
    _message = null;
  });

  Future<void> _apply() async {
    final normalized = mmNormalizeAliases(_draft).aliases;
    // MMC: 무엇이 어디에 남는지 확인한 뒤, 본 별명 Page의 snapshot으로 쓴다(실제 모드는 D4로 꺼져 있다).
    final confirmed = await _mmConfirmWrite(
      context,
      preview: widget.preview,
      capability: MmWriteCapability.aliasesEdit,
      title: '별명 저장',
      what: [
        ('무엇을', '별명 · ${widget.student.name}'),
        ('새 목록', normalized.isEmpty ? '(비움)' : normalized.join(' · ')),
      ],
    );
    if (!confirmed || !mounted) return;
    final snapshotId = _data.value?.$1.snapshotId;
    final memory = widget.preview.isPreview;
    setState(() => _applying = true);
    try {
      await widget.preview.applyAliases(
        widget.student.studentId,
        normalized,
        snapshotId: snapshotId,
      );
      if (!mounted) return;
      setState(() {
        _applying = false;
        _previewing = false;
        _message = memory
            ? '적용했습니다 · 미리보기 자료(메모리)만 바뀌었습니다'
            : '저장했습니다 · 서버 자료를 다시 읽습니다';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _message = error.toString();
      });
    }
  }

  /// 형식 정리가 걸리는 칩(공백 · 중복 · 빈 값).
  Set<int> _formatIssues() {
    final issues = <int>{};
    final seen = <String>{};
    for (final (index, value) in _draft.indexed) {
      final collapsed = value.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (collapsed.isEmpty || collapsed != value || !seen.add(collapsed)) {
        issues.add(index);
      }
    }
    return issues;
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data.loading) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (data.error case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('mm-aliases-error'),
          emptyChip: '빈 상태',
          onRetry: () => setState(_load),
        ),
      );
    }
    final reads = data.value;
    final aliases = reads?.$1.data;
    final index = reads?.$2.data;
    final value = aliases == null || index == null ? null : (aliases, index);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1300;
        Widget pair(Widget a, Widget b, {int flexA = 1, int flexB = 1}) => wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: flexA, child: a),
                  const SizedBox(width: 16),
                  Expanded(flex: flexB, child: b),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [a, const SizedBox(height: 16), b],
              );
        return DiagonalScrollbar(
          keyPrefix: 'mm-aliases',
          controller: _scroll,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: SingleChildScrollView(
              key: const ValueKey('mm-aliases-scroll'),
              controller: _scroll,
              // MMP1 #2: 오른쪽 여백 = 사선 레일 띠.
              padding: EdgeInsets.only(
                right: mmRailGutter(constraints.biggest),
                bottom: 8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  pair(_editorSection(value), _diffSection(value)),
                  const SizedBox(height: 16),
                  _sharesSection(value),
                  const SizedBox(height: 16),
                  pair(
                    _formatSection(value),
                    _indexSection(value),
                    flexA: 760,
                    flexB: 1098,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 자료가 없을 때의 빈 상태: 읽었는데 unavailable이면 사유, 아니면 "백엔드 준비 전".
  Widget _emptyState(String what, String keyName) {
    final reads = _data.value;
    final reasons = [...?reads?.$1.reasons, ...?reads?.$2.reasons];
    if (reads != null && (reads.$1.data == null || reads.$2.data == null)) {
      return _MmUnavailableState(reasons: reasons, keyName: keyName);
    }
    return MmPendingState(what: what);
  }

  Widget _editorSection((MmStudentAliases, MmAliasIndex)? value) {
    final writable =
        value != null &&
        _mmCanWrite(context, widget.preview, MmWriteCapability.aliasesEdit);
    final issues = _formatIssues();
    final source = value?.$1.source;
    return MmSection(
      key: const ValueKey('mm-aliases-editor'),
      title: '별명 편집',
      subtitle: widget.student.name,
      badges: [
        if (value == null)
          const MmPendingBadge()
        else if (source != null)
          MmSourceChip(source)
        else
          MmSourceChip(
            MmStoreSource('student-aliases', 'schema ${value.$1.schema}'),
          ),
        ..._mmPartialBadges(_data.value?.$1, key: 'aliases'),
      ],
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            value == null ? '별명 —' : '별명 ${value.$1.aliases.length} · 저장된 값',
            style: mmCapStyle,
          ),
          const SizedBox(height: 8),
          if (value == null)
            _emptyState('학생 별명 자료', 'aliases')
          else
            Wrap(
              key: const ValueKey('mm-aliases-chips'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, alias) in _draft.indexed)
                  MmAliasChip(
                    alias,
                    key: ValueKey('mm-alias-chip-$index'),
                    tone: issues.contains(index)
                        ? MmAliasTone.warn
                        : MmAliasTone.normal,
                    onRemove: () => _remove(index),
                  ),
                if (_draft.isEmpty) const Text('별명 없음', style: mmMutedStyle),
              ],
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: MmTextField(
                  key: const ValueKey('mm-aliases-input'),
                  controller: _input,
                  hint: '새 별명',
                  semanticLabel: '새 별명',
                  enabled: writable,
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              MmButton(
                key: const ValueKey('mm-aliases-add'),
                label: '추가',
                icon: Icons.add,
                height: 34,
                onPressed: writable ? _add : null,
              ),
            ],
          ),
          const SizedBox(height: 10),
          const MmTile(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Text(
              "별명 = 태그\n"
              "· 같은 별명을 여러 학생이 가져도 됩니다 (예: '레이사' · '수영복' · '마법소녀')\n"
              "· 학생 탭 · 계획 검색 — 별명이 같은 학생을 모두 보여 줍니다\n"
              "· 전술대항전 엑셀 가져오기 — 정확한 이름이 먼저, 별명이 여러 학생에 걸리면 고르게 합니다",
              style: TextStyle(
                fontFamily: AppFonts.body,
                fontFamilyFallback: AppFonts.fallback,
                fontSize: AppType.popoverBodySize,
                height: 1.6,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (_message case final message?)
                Expanded(
                  child: mmText(
                    message,
                    key: const ValueKey('mm-aliases-message'),
                    style: mmMutedStyle,
                  ),
                )
              else
                const Spacer(),
              MmButton(
                key: const ValueKey('mm-aliases-reset'),
                label: '되돌리기',
                height: 36,
                onPressed: writable ? _reset : null,
              ),
              const SizedBox(width: 8),
              TonalButton(
                key: const ValueKey('mm-aliases-preview'),
                label: '미리보기',
                icon: Icons.difference_outlined,
                height: 42,
                horizontalPadding: 22,
                fontSize: AppType.titleSmallSize,
                fontWeight: AppType.bold,
                onPressed: writable
                    ? () => setState(() => _previewing = true)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// [alias]를 같이 쓰는 다른 학생(실제 모드 = 서버 `shared_with`, Mock = 색인의 이름 · 별명).
  List<String> _sharing(String alias, (MmStudentAliases, MmAliasIndex) value) {
    final id = widget.student.studentId;
    if (value.$1.sharedWith case final shares?) {
      return [
        for (final share in shares)
          if (share.alias == alias)
            for (final other in share.studentIds)
              if (other != id) other,
      ];
    }
    final index = value.$2;
    return {
      ...index.namedExactly(alias).where((other) => other != id),
      ...index.sharing(alias, id),
    }.toList();
  }

  /// 같은 별명 설명(이름이 같은 학생 · 별명이 같은 학생).
  String? _sharedText(String alias, (MmStudentAliases, MmAliasIndex) value) {
    final index = value.$2;
    final all = _sharing(alias, value);
    if (all.isEmpty) return null;
    if (all.length == 1) return '${index.names[all.first] ?? all.first}와 같이 씀';
    return '다른 학생 ${all.length}명과 같이 씀';
  }

  Widget _diffSection((MmStudentAliases, MmAliasIndex)? value) {
    final writable =
        value != null &&
        _mmCanWrite(context, widget.preview, MmWriteCapability.aliasesEdit);
    final normalized = mmNormalizeAliases(_draft);
    final before = value?.$1.aliases ?? const <String>[];
    final after = normalized.aliases;
    final rows = <(String?, String?, String)>[
      for (final alias in before)
        after.contains(alias) ? (alias, alias, '그대로') : (alias, null, '삭제'),
      for (final alias in after)
        if (!before.contains(alias)) (null, alias, '추가'),
    ];
    final changed = rows.any((row) => row.$3 != '그대로');
    final canApply = writable && _previewing && changed && !_applying;
    return MmSection(
      key: const ValueKey('mm-aliases-diff'),
      title: '미리보기 · 전 → 후',
      subtitle: '2단계 저장 — 미리보기 → 적용',
      badges: [
        if (value == null)
          const MmPendingBadge()
        else if (normalized.fixes.isEmpty)
          const MmBadge(MmBadgeKind.ok, label: '형식 정상')
        else
          MmBadge(
            MmBadgeKind.warn,
            label: '형식 정리',
            count: normalized.fixes.length,
          ),
      ],
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '저장하기 전에 바뀌는 별명을 보여 줍니다 · 같은 별명이 다른 학생에 있어도 막지 않습니다',
            style: mmMutedStyle,
          ),
          const SizedBox(height: 10),
          if (value == null)
            _emptyState('별명 저장 위치 · 형식', 'aliases-diff')
          else if (!_previewing)
            const MmEmptyTable(
              key: ValueKey('mm-aliases-diff-idle'),
              title: '미리보기 전',
              message: "별명을 고친 뒤 '미리보기'를 누르면 전 → 후가 나옵니다.",
            )
          else
            MmTable(
              keyPrefix: 'mm-aliases-diff-table',
              shrinkWrap: true,
              rowHeight: 40,
              columns: const [
                MmColumn('전'),
                MmColumn('후'),
                MmColumn('변경', width: 70),
                MmColumn('같은 별명', width: 170),
              ],
              rowCount: rows.length,
              empty: const MmEmptyTable(title: '별명이 없습니다'),
              cells: (index) {
                final (from, to, change) = rows[index];
                final shared = to == null ? null : _sharedText(to, value);
                return [
                  from == null
                      ? const Text('없음', style: mmMutedStyle)
                      : MmAliasChip(from),
                  to == null
                      ? MmAliasChip(from!, tone: MmAliasTone.removed)
                      : MmAliasChip(
                          to,
                          tone: change == '추가'
                              ? MmAliasTone.added
                              : MmAliasTone.normal,
                        ),
                  switch (change) {
                    '추가' => const MmBadge(
                      MmBadgeKind.ok,
                      label: '추가',
                      small: true,
                    ),
                    '삭제' => const MmBadge(
                      MmBadgeKind.warn,
                      label: '삭제',
                      small: true,
                    ),
                    _ => const Text('그대로', style: mmMutedStyle),
                  },
                  Text(shared ?? '—', style: mmMutedStyle),
                ];
              },
            ),
          const SizedBox(height: 10),
          MmTile(
            child: MmKeyValueRow(
              label: '저장 위치',
              value: mmText(value?.$1.storePath ?? '—', style: mmMonoStyle),
              trailing: value == null
                  ? const MmPendingBadge(small: true)
                  : MmSourceChip(value.$1.source ?? const MmManualSource()),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (!writable) ...[
                mmInfo('적용', [
                  _MmCapabilityScope.of(
                        context,
                      )?.reason(MmWriteCapability.aliasesEdit) ??
                      '별명 자료 · 저장 위치 · 형식은 XB 계약 전입니다. 실제 백엔드 모드에서는 저장하지 않습니다.',
                  '예시 자료로 흐름을 보려면 Mock 미리보기(BA_PLANNER_DEVELOPER_TOOL_PREVIEW=true)로 엽니다.',
                ]),
                const SizedBox(width: 8),
              ],
              const Spacer(),
              MmButton(
                key: const ValueKey('mm-aliases-back'),
                label: '편집으로',
                height: 36,
                onPressed: _previewing
                    ? () => setState(() => _previewing = false)
                    : null,
              ),
              const SizedBox(width: 8),
              TonalButton(
                key: const ValueKey('mm-aliases-apply'),
                label: '적용',
                icon: Icons.check,
                height: 42,
                horizontalPadding: 22,
                fontSize: AppType.titleSmallSize,
                fontWeight: AppType.bold,
                variant: TonalButtonVariant.primary,
                onPressed: canApply ? _apply : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sharesSection((MmStudentAliases, MmAliasIndex)? value) {
    final index = value?.$2;
    final normalized = mmNormalizeAliases(_draft);
    final real = value?.$1.sharedWith != null;
    final shared = <(String, List<String>, String)>[
      if (value != null && index != null)
        for (final alias in normalized.aliases)
          if (_sharing(alias, value) case final others when others.isNotEmpty)
            (
              alias,
              {widget.student.studentId, ...others}.toList(),
              real ? '—' : index.rules[alias] ?? '엑셀에서 만나면 여러 학생 중 고르기',
            ),
    ];
    return MmSection(
      key: const ValueKey('mm-aliases-shares'),
      title: '같은 별명 · 형식 정리',
      subtitle: '별명은 태그 — 겹침은 경고가 아닙니다',
      badges: [
        if (value == null)
          const MmPendingBadge()
        else if (!real)
          const MmBadge(MmBadgeKind.ok, label: '막힘 0'),
        ..._mmPartialBadges(_data.value?.$2, key: 'aliases-shares'),
      ],
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: value == null
          ? _emptyState('별명 색인', 'aliases-shares')
          : LayoutBuilder(
              builder: (context, constraints) {
                final left = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('같은 별명을 가진 학생 · 허용', style: mmCapStyle),
                    const SizedBox(height: 8),
                    MmTable(
                      keyPrefix: 'mm-aliases-shared-table',
                      shrinkWrap: true,
                      rowHeight: 42,
                      columns: const [
                        MmColumn('별명', width: 150),
                        MmColumn('가진 학생'),
                        MmColumn('엑셀 맞추기', width: 300, hideBelow: 700),
                      ],
                      rowCount: shared.length,
                      empty: const MmEmptyTable(
                        title: '같은 별명을 가진 다른 학생이 없습니다',
                        kind: MmBadgeKind.ok,
                      ),
                      rowKey: (row) =>
                          ValueKey('mm-alias-shared-${shared[row].$1}'),
                      cells: (row) {
                        final (alias, holders, rule) = shared[row];
                        final shown = holders.take(3).toList();
                        return [
                          MmAliasChip(alias),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final holder in shown) ...[
                                Flexible(
                                  child: MmAliasChip(
                                    index!.names[holder] ?? holder,
                                    height: 26,
                                  ),
                                ),
                                const SizedBox(width: 5),
                              ],
                              if (holders.length > shown.length)
                                Text(
                                  '+ ${holders.length - shown.length}명',
                                  style: mmMutedStyle,
                                ),
                            ],
                          ),
                          Text(rule),
                        ];
                      },
                    ),
                  ],
                );
                final right = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('형식만 자동 정리 · 막지 않음', style: mmCapStyle),
                    const SizedBox(height: 8),
                    MmTable(
                      keyPrefix: 'mm-aliases-fix-table',
                      shrinkWrap: true,
                      rowHeight: 38,
                      columns: const [
                        MmColumn('', width: 86),
                        MmColumn('별명', width: 170),
                        MmColumn('저장할 때'),
                      ],
                      rowCount: normalized.fixes.length,
                      empty: const MmEmptyTable(
                        key: ValueKey('mm-aliases-fix-empty'),
                        title: '정리할 형식이 없습니다',
                        kind: MmBadgeKind.ok,
                      ),
                      cells: (row) {
                        final (alias, reason) = normalized.fixes[row];
                        return [
                          const MmBadge(
                            MmBadgeKind.ok,
                            label: '정리됨',
                            small: true,
                          ),
                          MmAliasChip(alias, tone: MmAliasTone.warn),
                          Text(reason),
                        ];
                      },
                    ),
                    const SizedBox(height: 10),
                    const MmTile(
                      padding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        '맞추기 순서 — 정확한 이름 → 별명 하나에 학생 하나 → 여러 학생이면 고르기. 고른 결과는 그 엑셀 파일에만 기억합니다.',
                        style: TextStyle(
                          fontFamily: AppFonts.body,
                          fontFamilyFallback: AppFonts.fallback,
                          fontSize: AppType.popoverBodySize,
                          height: 1.7,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth < 1100) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [left, const SizedBox(height: 16), right],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 145, child: left),
                    const SizedBox(width: 16),
                    Expanded(flex: 100, child: right),
                  ],
                );
              },
            ),
    );
  }

  Widget _formatSection((MmStudentAliases, MmAliasIndex)? value) {
    final aliases = mmNormalizeAliases(_draft).aliases;
    final id = widget.student.studentId;
    return MmSection(
      key: const ValueKey('mm-aliases-format'),
      title: '저장 형식',
      subtitle: '별도 파일 · 깃 차이가 줄 단위로 보이게',
      badges: [if (value == null) const MmPendingBadge()],
      child: value == null
          ? _emptyState('별명 파일 형식', 'aliases-format')
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xff0b121b),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: MmColors.tileLine),
                  ),
                  child: Text(
                    [
                      '// ${value.$1.storePath} · UTF-8 · 학생 id 순 · 한 줄에 별명 하나',
                      '{',
                      if (value.$1.revision case final revision?) ...[
                        '  "schema_version": ${value.$1.schema},',
                        '  "revision": $revision,',
                        '  "by_student": {',
                      ] else ...[
                        '  "schema": ${value.$1.schema},',
                        '  "students": {',
                      ],
                      '    "$id": [',
                      for (final (index, alias) in aliases.indexed)
                        '      ${jsonEncode(alias)}${index == aliases.length - 1 ? '' : ','}',
                      '    ]',
                      '  }',
                      '}',
                    ].join('\n'),
                    style: mmMonoStyle.copyWith(
                      fontSize: AppType.captionPlusSize,
                      height: 1.65,
                      color: MmColors.sourceText,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  value.$1.revision == null
                      ? '게임에서 뽑는 값이 아니라 손으로 쓰는 값이라 추출 자료와 따로 둡니다. 학생 id를 열쇠로 써서 이름이 바뀌어도 그대로 이어집니다. (시안 제안 — 저장 위치 · 형식은 XB 계약에서 정합니다)'
                      : '게임에서 뽑는 값이 아니라 손으로 쓰는 값이라 추출 자료와 따로 둡니다. 학생 id를 열쇠로 씁니다(students.aliases.get · 읽기 전용 단계).',
                  style: mmMutedStyle,
                ),
              ],
            ),
    );
  }

  Widget _indexSection((MmStudentAliases, MmAliasIndex)? value) {
    final index = value?.$2;
    final query = _indexSearch.text.trim();
    final rows = <(String, List<String>)>[
      if (index != null)
        for (final entry in index.names.entries)
          (entry.key, index.aliases[entry.key] ?? const <String>[]),
    ];
    final serverShared = index?.sharedStudents;
    bool shared(List<String> aliases, String id) =>
        serverShared?.contains(id) ??
        aliases.any((alias) => index!.sharing(alias, id).isNotEmpty);
    final blocked = index?.blockedStandalone ?? const <String>[];
    final filtered = [
      for (final row in rows)
        if ((query.isEmpty ||
                (index!.names[row.$1] ?? '').contains(query) ||
                row.$2.any((alias) => alias.contains(query))) &&
            switch (_indexFilter) {
              1 => row.$2.isEmpty,
              2 => shared(row.$2, row.$1),
              _ => true,
            })
          row,
    ];
    final total = rows.fold(0, (sum, row) => sum + row.$2.length);
    return MmSection(
      key: const ValueKey('mm-aliases-index'),
      title: '별명 색인',
      subtitle: index == null ? null : '저장된 별명 $total',
      badges: [
        if (index == null) const MmPendingBadge(),
        ..._mmPartialBadges(_data.value?.$2, key: 'aliases-index'),
      ],
      child: index == null
          ? _emptyState('별명 색인', 'aliases-index')
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (index.blockedVerified != null) ...[
                  Row(
                    key: const ValueKey('mm-aliases-blocked'),
                    children: [
                      Flexible(
                        child: mmText(
                          '단독 사용 제한어 ${blocked.length}개${blocked.isEmpty ? '' : ' · ${blocked.join(' · ')}'}',
                          style: mmMutedStyle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      MmBadge(
                        MmBadgeKind.unknown,
                        label: index.blockedVerified! ? '검토 끝남' : '검토 전',
                        small: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 6,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    MmSearchField(
                      key: const ValueKey('mm-aliases-index-search'),
                      controller: _indexSearch,
                      hint: '별명으로 찾기',
                      width: 260,
                      onChanged: (_) => setState(() {}),
                    ),
                    for (final (filter, label, count) in [
                      (0, '전체', rows.length),
                      (1, '별명 없음', rows.where((row) => row.$2.isEmpty).length),
                      (
                        2,
                        '같이 쓰는 별명',
                        rows.where((row) => shared(row.$2, row.$1)).length,
                      ),
                    ])
                      MmFilterChip(
                        key: ValueKey('mm-aliases-index-filter-$filter'),
                        label: label,
                        count: '$count',
                        selected: _indexFilter == filter,
                        onChanged: (_) => setState(() => _indexFilter = filter),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 318,
                  child: MmTable(
                    keyPrefix: 'mm-aliases-index-table',
                    rowHeight: 34,
                    columns: const [
                      MmColumn('학생', width: 150),
                      MmColumn('별명'),
                      MmColumn('수', width: 40),
                      MmColumn('같이 씀', width: 110, hideBelow: 600),
                    ],
                    rowCount: filtered.length,
                    toneOf: (row) =>
                        filtered[row].$1 == widget.student.studentId
                        ? MmRowTone.selected
                        : MmRowTone.normal,
                    empty: const MmEmptyTable(title: '조건에 맞는 학생이 없습니다'),
                    cells: (row) {
                      final (id, aliases) = filtered[row];
                      return [
                        Text(index.names[id] ?? id),
                        Text(aliases.isEmpty ? '—' : aliases.join(' · ')),
                        Text('${aliases.length}'),
                        Text(
                          shared(aliases, id) ? '있음' : '—',
                          style: mmMutedStyle,
                        ),
                      ];
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
