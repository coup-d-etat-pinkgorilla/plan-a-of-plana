// ⑥ 변경 검토(MM2, 시안 MM-Diff): 기준 배포 고르기 · 검색 · 필터 · 분류(서버 facet) · 등급 타일(L1 일괄 승인) · 변경 표 | 고른 변경
// (사유 · 승인 · 보류).
//
// 실제 모드(MMB): `changes.get` 서버 목록 그대로 — 검색어는 `query`, 칩 · total은 서버 값, 첫 페이지 cursor null, `더 보기`로 한 페이지씩
// 이어 붙인다. 기준이 없으면(`bases: []` · `base_id: null` · total null) 예외 없이 빈 상태와 사유를 보인다. 등급 · 상태를 모르면 '—'
// (상태 칸은 서버 status 그대로). 승인 · 보류 · 일괄 승인은 꺼져 있다(capabilities 사유). 버전 사이 파일 · 표 수준 차이는 ⑦ store.diff.
// 규칙(사용자 결정 4): 일괄 승인은 L1만, L3 승인은 사유 한 줄 필수(빈 값 거부), 보류 · L2 한 줄 승인은 사유 선택.
// 승인된 변경의 줄은 ⑨ 배포의 변경 기록(릴리스 노트) 초안이 된다(Mock은 메모리 안에서 이어진다).
// MMC D1(read-b revision 3): 실제 모드의 변경 행은 JP 새 버전의 아이템 추가 후보 투영이다(`kind: item`). 'JP 추가 후보'를 누를 때만
// `update.candidates.get`을 읽어 오른쪽 칸에 학생 · 아이템 후보를 보인다 — 학생은 보기 전용(승인 단추 0), 아이템은 같은 id의 변경
// 행으로 잇는다. CF 결정(11-24): 아이템 행의 등급 기준은 후보 문구(L1 순수 추가 · L2 사람 확인 필요), 기준이 없으면 빈 상태는
// "아직 적재된 새 JP 버전이 없습니다", ⑥ 목록에서는 학생 사정인 `rule_parity_failed`를 보이지 않는다(실제 소스가 걸러 낸다).
// R-39: 출처가 학생 추가 승인 화면을 가지면([MmAdditionsHost] — Mock 미리보기 · 실제 모드(⑨ R-59)) 후보 칸 머리에 "학생 추가 승인" 단추가 있다.
// 학생 행 자체는 그대로 보기 전용이다.
// R-39 감지 계약(사유 `catalog_gap_only`): 새 버전이 없어 `to`가 null이어도 그 사유가 있으면 빈 상태 대신 고정 버전의 예전 학생
// 행을 보인다(학생 행만 오므로 '아이템' 칸 고르기는 끈다). "학생 추가 승인" 단추는 위와 같이 머리에 있다.
part of '../metadata_manager_page.dart';

MmTagTone _levelTone(MmChangeLevel? level) => switch (level) {
  MmChangeLevel.l1 => MmTagTone.gray,
  MmChangeLevel.l2 => MmTagTone.blue,
  MmChangeLevel.l3 => MmTagTone.pink,
  null => MmTagTone.gray,
};

/// 변경의 상태 칸(서버 status 그대로, Mock은 상태 이름 · 색).
MmStatus _changeStatus(MmChange change) =>
    change.status ?? (change.state.kind, change.state.label);

class _DiffTab extends StatefulWidget {
  const _DiffTab({super.key, required this.preview, required this.revision});

  final MetadataPreviewSource preview;
  final int revision;

  @override
  State<_DiffTab> createState() => _DiffTabState();
}

class _DiffTabState extends State<_DiffTab>
    with _MmServerList<_DiffTab, MmDiffReview> {
  final _reason = TextEditingController();
  final _search = TextEditingController();
  final Set<String> _filters = {};
  final Set<String> _categories = {};
  String? _baseId;
  String? _selected;
  String? _error;
  bool _busy = false;

  /// MMC D1: 오른쪽 칸에 JP 추가 후보를 보이는가(누를 때만 읽는다).
  bool _candidatesOpen = false;

  MmDiffQuery get _query {
    final first = serverPages.firstOrNull;
    return MmDiffQuery(
      query: _search.text,
      filterIds: _mmOrderedIds(_filters, first?.filters ?? const []),
      categoryIds: _mmOrderedIds(_categories, first?.categories ?? const []),
      baseId: _baseId,
    );
  }

  @override
  Future<MmRead<MmDiffReview>?> readServerPage(String? cursor) =>
      widget.preview.diffPage(_query, cursor: cursor);

  @override
  String? serverNextCursor(MmDiffReview page) => page.nextCursor;

  @override
  void initState() {
    super.initState();
    serverRestart();
  }

  @override
  void didUpdateWidget(_DiffTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      serverRestart();
    }
  }

  @override
  void dispose() {
    serverDispose();
    _reason.dispose();
    _search.dispose();
    super.dispose();
  }

  /// 조건을 바꾸고 처음부터 읽는다(앞 요청 결과는 버린다).
  void _change(VoidCallback change) => setState(() {
    change();
    _selected = null;
    serverRestart();
  });

  /// 읽은 페이지의 변경(서버 순서 그대로 — 화면이 다시 거르거나 정렬하지 않는다).
  List<MmChange> get _changes => [
    for (final page in serverPages) ...page.changes,
  ];

  /// MMC: 무엇이 어디에 남는지 확인한 뒤, 본 목록의 snapshot으로 쓴다.
  Future<void> _write(
    Future<void> Function(String? snapshotId) action, {
    required String title,
    required List<(String, String)> what,
  }) async {
    if (_busy) return;
    final confirmed = await _mmConfirmWrite(
      context,
      preview: widget.preview,
      capability: MmWriteCapability.changesReview,
      title: title,
      what: what,
    );
    if (!confirmed || !mounted || _busy) return;
    final snapshotId = serverRead?.snapshotId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(snapshotId);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _reason.clear();
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.toString();
      });
    }
  }

  void _approveL1(List<MmChange> changes) {
    final ids = [
      for (final change in changes)
        if (change.level == MmChangeLevel.l1 &&
            change.state == MmChangeState.pending)
          change.id,
    ];
    if (ids.isEmpty) return;
    _write(
      (snapshotId) =>
          widget.preview.approveChanges(ids, snapshotId: snapshotId),
      title: 'L1 일괄 승인 저장',
      what: [('무엇을', 'L1 변경 ${ids.length}개 승인'), ('사유', '일괄')],
    );
  }

  /// 기록할 사유 한 줄(빈 값이면 '—').
  String get _reasonText {
    final text = _reason.text.trim();
    return text.isEmpty ? '—' : text;
  }

  @override
  Widget build(BuildContext context) {
    // 첫 페이지 전에는 지금처럼 탭 전체가 읽는 중 · 실패(준비 전 · unavailable은 표 자리에).
    if (serverPages.isEmpty && !serverPending && serverRead == null) {
      final error = serverError;
      if (error != null) {
        return Align(
          alignment: Alignment.topLeft,
          child: _mmListFailure(
            error,
            keyPrefix: 'mm-diff',
            onRetry: () => setState(serverRestart),
          ),
        );
      }
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    final review = serverPending ? null : serverPages.firstOrNull;
    return LayoutBuilder(
      builder: (context, constraints) => _panes([
        _Pane(_tableSection(review)),
        _Pane(
          _candidatesOpen
              ? _MmCandidatesPanel(
                  key: ValueKey('mm-candidates-${widget.revision}'),
                  preview: widget.preview,
                  changeIds: {for (final change in _changes) change.id},
                  onShowChange: (id) => setState(() {
                    _selected = id;
                    _candidatesOpen = false;
                    _error = null;
                  }),
                  onClose: () => setState(() => _candidatesOpen = false),
                )
              : _detailSection(review),
          width: _paneWidth(constraints.maxWidth, 0.32, 340, 704),
        ),
      ]),
    );
  }

  Widget _levelTile(MmDiffReview? review, MmChangeLevel level) {
    // Mock만 읽은 변경에서 센다(실제 모드는 서버 목록이라 다시 세지 않는다 — '—').
    final counted = widget.preview.isPreview && review != null;
    final changes = [
      for (final change in _changes)
        if (change.level == level) change,
    ];
    final pending = changes
        .where((change) => change.state == MmChangeState.pending)
        .length;
    final writable = _mmCanWrite(
      context,
      widget.preview,
      MmWriteCapability.changesReview,
    );
    return MmTile(
      key: ValueKey('mm-diff-level-${level.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(
        height: 40,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MmTag(level.label, tone: _levelTone(level)),
            const SizedBox(width: 8),
            Flexible(
              child: mmText(
                counted
                    ? '${level.meaning} · ${changes.length}'
                    : '${level.meaning} · —',
              ),
            ),
            const SizedBox(width: 8),
            if (review == null)
              const MmPendingBadge(small: true)
            else if (!counted)
              const MmBadge(MmBadgeKind.unknown, label: '—', small: true)
            else if (pending == 0)
              const MmBadge(MmBadgeKind.ok, label: '모두 승인', small: true)
            else
              MmBadge(
                MmBadgeKind.warn,
                label: '대기',
                count: pending,
                small: true,
              ),
            if (level == MmChangeLevel.l1) ...[
              const SizedBox(width: 8),
              mmGuardedButton(
                key: const ValueKey('mm-diff-approve-l1'),
                label: 'L1 일괄 승인',
                height: 30,
                onPressed: review != null && writable && pending > 0 && !_busy
                    ? () => _approveL1(changes)
                    : null,
                reason: !writable
                    ? _mmWriteOff(context, MmWriteCapability.changesReview)
                    : '승인 대기 중인 L1이 없습니다.',
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 표 자리 안내(준비 전 · 실패 · unavailable · 읽는 중). 표를 그릴 수 있으면 null.
  Widget? _notice(MmDiffReview? review) {
    if (serverPending) {
      return const MmPendingState(what: '지난 배포 대비 필드 수준 변경 · 등급 · 승인');
    }
    if (serverError case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _mmListFailure(
          error,
          keyPrefix: 'mm-diff',
          onRetry: () => setState(serverRestart),
        ),
      );
    }
    final read = serverRead;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return _MmUnavailableState(reasons: read.reasons, keyName: 'diff');
    }
    if (serverLoading || review == null) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(
          key: ValueKey('mm-diff-loading'),
          minHeight: 2,
        ),
      );
    }
    return null;
  }

  Widget _tableSection(MmDiffReview? review) {
    final preview = widget.preview.isPreview;
    final changes = _changes;
    final last = serverLast;
    final selected = _selected ?? changes.firstOrNull?.id;
    final notice = _notice(review);
    // Mock만 분류별 수를 부제에 보인다(서버 목록은 다시 세지 않는다).
    final kindsSummary = [
      for (final kind in MmChangeKind.mock)
        '${kind.label} ${changes.where((change) => change.kind == kind).length}',
    ].join(' · ');
    return MmSection(
      key: const ValueKey('mm-diff'),
      title: '변경 검토',
      subtitle: preview && review != null
          ? '지난 배포 대비 · $kindsSummary'
          : '지난 배포 대비 · 서버 목록',
      badges: [
        if (serverPending) const MmPendingBadge(),
        ..._mmPartialBadges(serverRead, key: 'diff'),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _basePicker(review),
              MmButton(
                key: const ValueKey('mm-diff-candidates-open'),
                label: 'JP 추가 후보',
                icon: Icons.playlist_add_check,
                onPressed: _candidatesOpen
                    ? null
                    : () => setState(() => _candidatesOpen = true),
              ),
              if (!serverPending) ...[
                MmSearchField(
                  key: const ValueKey('mm-diff-search'),
                  controller: _search,
                  hint: '대상 · 필드 검색',
                  width: 200,
                  maxLength: mmReadQueryMaxLength,
                  onChanged: (_) => _change(() {}),
                ),
                ..._mmServerChips(
                  keyPrefix: 'mm-diff',
                  filters: review?.filters ?? const [],
                  categories: review?.categories ?? const [],
                  selectedFilters: _filters,
                  selectedCategories: _categories,
                  total: last?.total,
                  change: _change,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final level in MmChangeLevel.values)
                _levelTile(review, level),
              mmText('일괄 승인은 L1만 · L3는 한 줄씩 사유', style: mmMutedStyle),
            ],
          ),
          _writeError(_error, key: const ValueKey('mm-diff-error')),
          const SizedBox(height: 10),
          Expanded(
            child:
                notice ??
                MmTable(
                  keyPrefix: 'mm-diff-table',
                  rowHeight: 36,
                  columns: const [
                    MmColumn('등급', width: 46),
                    MmColumn('상태', width: 92),
                    MmColumn('대상', width: 220),
                    MmColumn('필드', width: 150, hideBelow: 760),
                    MmColumn('전 → 후', flex: 3),
                    MmColumn('사유', flex: 2, hideBelow: 900),
                    MmColumn('출처', width: 160, hideBelow: 1100),
                  ],
                  rowCount: changes.length,
                  rowKey: (index) =>
                      ValueKey('mm-diff-row-${changes[index].id}'),
                  toneOf: (index) {
                    final change = changes[index];
                    if (change.id == selected) return MmRowTone.selected;
                    return change.state == MmChangeState.pending
                        ? MmRowTone.warn
                        : MmRowTone.normal;
                  },
                  onTap: (index) => setState(() {
                    _selected = changes[index].id;
                    _error = null;
                    _reason.clear();
                  }),
                  cells: (index) => _changeCells(changes[index]),
                  empty: MmEmptyTable(
                    key: const ValueKey('mm-diff-empty'),
                    title: preview
                        ? '조건에 맞는 변경이 없습니다'
                        : review != null && review.bases.isEmpty
                        ? mmNoNewJpVersionText
                        : '읽을 수 있는 변경이 없습니다',
                    kind: preview ? MmBadgeKind.ok : MmBadgeKind.unknown,
                    message: preview || serverRead?.reasons.isEmpty != false
                        ? null
                        : _mmReasonText(serverRead!.reasons),
                  ),
                ),
          ),
          const SizedBox(height: 6),
          if (serverPending)
            mmText(
              '실제 모드: 버전 사이 파일 · 표 수준 차이는 ⑦ 출처의 기존 보고서(store.diff)로 봅니다 · 이 탭은 아무것도 부르지 않습니다',
              key: const ValueKey('mm-diff-count'),
              style: mmMutedStyle,
            )
          else
            _mmMoreFooter(
              keyPrefix: 'mm-diff',
              shown: changes.length,
              total: last?.total,
              hasMore: serverHasMore,
              loading: serverMoreLoading,
              error: serverMoreError,
              onMore: serverMore,
              note: preview
                  ? '정렬: 등급 ↓ · 승인 대기 먼저 · 승인된 변경은 ⑨ 배포의 변경 기록 초안이 됩니다'
                  : '정렬: 서버 순서',
            ),
        ],
      ),
    );
  }

  Widget _basePicker(MmDiffReview? review) {
    final bases = review?.bases ?? const <MmReleaseBase>[];
    final baseId = review?.baseId;
    final label = Padding(
      padding: const EdgeInsets.only(right: 6),
      child: mmText('기준 배포', style: mmCapStyle),
    );
    if (review == null || bases.isEmpty || baseId == null) {
      return Tooltip(
        message: review == null
            ? '배포 기록은 백엔드 준비 전이라 기준 배포를 고를 수 없습니다'
            : '등록된 기준 배포가 없어 고를 수 없습니다',
        child: Row(
          key: const ValueKey('mm-diff-base'),
          mainAxisSize: MainAxisSize.min,
          children: [
            label,
            const MmBadge(MmBadgeKind.unknown, label: '—', small: true),
          ],
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        label,
        SkewSegmented<String>(
          key: const ValueKey('mm-diff-base'),
          height: 30,
          fontSize: AppType.bodySmallSize,
          horizontalPadding: 10,
          segments: [
            for (final base in bases)
              SkewSegment(value: base.id, label: base.id),
          ],
          selected: baseId,
          onChanged: (id) => _change(() => _baseId = id),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: mmText(
            bases
                .firstWhere(
                  (base) => base.id == baseId,
                  orElse: () => bases.first,
                )
                .label,
            key: const ValueKey('mm-diff-base-label'),
            style: mmMutedStyle,
          ),
        ),
      ],
    );
  }

  List<Widget> _changeCells(MmChange change) {
    final before = change.before;
    final after = change.after;
    final level = change.level;
    final status = _changeStatus(change);
    return [
      level == null
          ? const Text('—', style: mmMutedStyle)
          : MmTag(level.label, tone: _levelTone(level)),
      mmFit(MmBadge(status.$1, label: status.$2, small: true)),
      Row(
        children: [
          if (change.portraitAsset != null) ...[
            MmPortrait(asset: change.portraitAsset, width: 22, height: 22),
            const SizedBox(width: 6),
          ] else if (change.iconMissing) ...[
            const MmPortrait(width: 22, height: 22, missing: true),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: change.target,
                    style: change.targetMono ? mmMonoStyle : mmStrongStyle,
                  ),
                  if (change.subject case final subject?)
                    TextSpan(text: ' $subject', style: mmMutedStyle),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      mmText(change.field),
      before != null && after != null
          ? MmDiffCell(before: before, after: after, deleted: change.deleted)
          : mmText(after ?? before ?? '—'),
      mmText(
        change.reason ??
            (level == MmChangeLevel.l3 && change.state == MmChangeState.pending
                ? '사유 필요'
                : '—'),
        style: mmMutedStyle,
      ),
      mmFit(MmSourceChip(change.source)),
    ];
  }

  Widget _detailSection(MmDiffReview? review) {
    MmChange? change;
    if (review != null) {
      final changes = _changes;
      final selected = _selected ?? changes.firstOrNull?.id;
      for (final candidate in changes) {
        if (candidate.id == selected) change = candidate;
      }
    }
    final level = change?.level;
    return MmSection(
      key: const ValueKey('mm-diff-detail'),
      title: '고른 변경',
      subtitle: change == null
          ? null
          : level == MmChangeLevel.l3
          ? 'L3 한 줄 승인'
          : '${level?.label ?? '—'} 승인',
      child: _ScrollBody(
        keyPrefix: 'mm-diff-detail',
        child: review == null
            ? const MmPendingState(what: '변경 상세 · 승인')
            : change == null
            ? const MmEmptyTable(title: '표에서 변경을 고르세요')
            : _changeDetail(change),
      ),
    );
  }

  Widget _changeDetail(MmChange change) {
    final writable = _mmCanWrite(
      context,
      widget.preview,
      MmWriteCapability.changesReview,
    );
    final pending = change.state != MmChangeState.approved;
    final level = change.level;
    // 서버 규칙(MMC): L3와 등급 미확인 변경은 사유가 있어야 승인한다.
    final needsReason = level == MmChangeLevel.l3 || level == null;
    final reasonFilled = _reason.text.trim().isNotEmpty;
    final canApprove =
        writable && pending && !_busy && (!needsReason || reasonFilled);
    final canHold = writable && change.state == MmChangeState.pending && !_busy;
    final before = change.before;
    final after = change.after;
    final status = _changeStatus(change);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            MmPortrait(
              asset: change.portraitAsset,
              width: 56,
              height: 56,
              missing: change.iconMissing,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: mmText(
                          change.target,
                          key: const ValueKey('mm-diff-detail-target'),
                          style:
                              (change.targetMono ? mmMonoStyle : mmStrongStyle)
                                  .copyWith(fontSize: AppType.titleMediumSize),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (level == null)
                        const Text('—', style: mmMutedStyle)
                      else
                        MmTag(level.label, tone: _levelTone(level)),
                      const SizedBox(width: 6),
                      _mmStatusBadge(status, maxWidth: 160),
                    ],
                  ),
                  const SizedBox(height: 6),
                  mmText(
                    '${change.field} · ${level?.meaning ?? '등급 확인되지 않음'}',
                    style: mmMutedStyle,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _factTile([
          if (change.facts.isEmpty) ...[
            MmFact('전', value: before),
            MmFact('후', value: after, source: change.source),
          ] else
            ...change.facts,
          if (before != null && after != null)
            MmFact('전 → 후', diffFrom: before, diffTo: after),
          if (change.reason case final reason?) MmFact('기록된 사유', value: reason),
        ]),
        MmCaption(needsReason ? '사유 · 한 줄 (L3는 필수)' : '사유 · 한 줄 (선택)'),
        MmTextField(
          key: const ValueKey('mm-diff-reason'),
          controller: _reason,
          height: 40,
          enabled: writable && pending,
          hint: writable
              ? '예: 저장소 students의 묶음 키가 레이사와 같음'
              : '실제 모드에서는 승인하지 않습니다',
          semanticLabel: '사유',
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            mmGuardedButton(
              key: const ValueKey('mm-diff-hold'),
              label: '보류',
              onPressed: canHold
                  ? () => _write(
                      (snapshotId) => widget.preview.holdChange(
                        change.id,
                        reason: _reason.text,
                        snapshotId: snapshotId,
                      ),
                      title: '보류 저장',
                      what: [
                        ('무엇을', '보류 · ${change.target} · ${change.field}'),
                        ('사유', _reasonText),
                      ],
                    )
                  : null,
              reason: !writable
                  ? _mmWriteOff(context, MmWriteCapability.changesReview)
                  : '승인 대기 중인 변경만 보류할 수 있습니다.',
            ),
            mmGuardedButton(
              key: const ValueKey('mm-diff-approve'),
              label: '승인',
              icon: Icons.check,
              height: 42,
              variant: TonalButtonVariant.primary,
              onPressed: canApprove
                  ? () => _write(
                      (snapshotId) => widget.preview.approveChanges(
                        [change.id],
                        reason: _reason.text,
                        snapshotId: snapshotId,
                      ),
                      title: '승인 저장',
                      what: [
                        ('무엇을', '승인 · ${change.target} · ${change.field}'),
                        ('사유', _reasonText),
                      ],
                    )
                  : null,
              reason: !writable
                  ? _mmWriteOff(context, MmWriteCapability.changesReview)
                  : !pending
                  ? '이미 승인한 변경입니다.'
                  : "L3 · 등급 미확인 변경은 사유를 적으면 '승인'이 켜집니다(빈 값은 받지 않습니다).",
            ),
          ],
        ),
        if (needsReason && pending && writable)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: mmText("사유를 적으면 '승인'이 켜집니다", style: mmMutedStyle),
          ),
        if (change.noteLine case final line?) ...[
          const MmCaption('변경 기록 초안에 들어갈 줄'),
          MmTile(
            padding: const EdgeInsets.all(10),
            child: Text(
              '· $line',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: mmBodyStyle,
            ),
          ),
        ],
        if (change.related.isNotEmpty) ...[
          MmCaption('같은 대상의 다른 변경 ${change.related.length}'),
          _factTile(change.related, labelWidth: 110),
        ],
        const MmCaption('등급 기준'),
        MmTile(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (level, text)
                  in change.kind == MmChangeKind.item
                      ? mmCandidateLevelLegend
                      : const [
                          (
                            MmChangeLevel.l1,
                            '값만 바뀜 — 스탯 숫자 · 친화도 · 비용. 일괄 승인할 수 있습니다.',
                          ),
                          (
                            MmChangeLevel.l2,
                            '새 항목 · 이름 — 학생 · 아이템 추가, 한글명 변경. 한 줄씩 승인합니다.',
                          ),
                          (
                            MmChangeLevel.l3,
                            '구조 · 연결 · 삭제 — 폼 묶음 · 공유 관계 · 삭제. 한 줄씩 사유를 적고 승인합니다.',
                          ),
                        ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MmTag(level.label, tone: _levelTone(level)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: mmMutedStyle.copyWith(
                            fontSize: AppType.popoverBodySize,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- MMC D1: ⑥ JP 추가 후보(학생 · 아이템) ------------------------------------------------

/// ⑥ 기준이 없을 때(새 JP 버전이 저장소에 없음) 빈 상태 문구(CF 결정 11-24).
const mmNoNewJpVersionText = '아직 적재된 새 JP 버전이 없습니다';

/// ⑥ 아이템 후보 행의 등급 기준(CF 결정 11-24 — detect labels `level`: L1 순수 추가 · L2 사람 확인 필요).
const mmCandidateLevelLegend = [
  (MmChangeLevel.l1, '순수 추가 — 키 · 분류가 정해진 새 아이템. 일괄 승인할 수 있습니다.'),
  (MmChangeLevel.l2, '사람 확인 필요 — 키가 비었거나 다른 행과 겹치는 새 아이템. 한 줄씩 승인합니다.'),
];

/// 학생 후보 행 안내(사용자 결정 11-24 — 학생은 승인 길이 없다).
const mmStudentCandidateNote = '보기 전용 — 학생 추가는 감지될 때마다 사람이 id를 정해 따로 진행합니다';

/// R-39: 새 버전 없이 고정 버전의 예전 학생만 후보로 낸 Page인가(사유 `catalog_gap_only`). 해석기가 `to` null Page의 행은
/// 그 사유가 있을 때만 · 학생뿐 · total ≥ 1로 보증하므로 `to` null인데 total이 있으면 그 Page다.
bool mmCandidatesCatalogGap(MmDetectRead<MmCandidates> read) {
  final data = read.data;
  return data != null && data.to == null && data.total > 0;
}

/// 검증 수준 한 줄(CF 11-23 ⑤(d) — ⑥ 후보에 반드시 보인다).
String mmItemSourceLine(MmCandidatesItemSource? source) {
  if (source == null) return '아이템 표: 비교하지 않음';
  String side(MmCandidatesItemSide? value) =>
      value == null ? '표 없음' : '${value.kind} · ${value.verification.label}';
  return '아이템 표: 고정 쪽 ${side(source.from)} → 새 쪽 ${side(source.to)}';
}

class _MmCandidatesPanel extends StatefulWidget {
  const _MmCandidatesPanel({
    super.key,
    required this.preview,
    required this.changeIds,
    required this.onShowChange,
    required this.onClose,
  });

  final MetadataPreviewSource preview;

  /// 지금 ⑥ 표에 읽힌 변경 행 id(아이템 후보는 같은 id의 행으로 잇는다).
  final Set<String> changeIds;
  final ValueChanged<String> onShowChange;
  final VoidCallback onClose;

  @override
  State<_MmCandidatesPanel> createState() => _MmCandidatesPanelState();
}

class _MmCandidatesPanelState extends State<_MmCandidatesPanel> {
  MmDetectRead<MmCandidates>? _read;
  Object? _error;
  bool _loading = true;
  bool _unsupported = false;

  /// null = 전체.
  MmCandidateKind? _kind;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final kind = _kind;
      final read = await widget.preview.updateCandidates(
        query: '',
        kinds: [?kind],
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _read = read;
        _unsupported = read == null;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  void _pick(MmCandidateKind? kind) {
    if (_kind == kind) return;
    _kind = kind;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final read = _read;
    final data = read?.data;
    final to = data?.to;
    final gap = read != null && mmCandidatesCatalogGap(read);
    return MmSection(
      key: const ValueKey('mm-candidates'),
      title: 'JP 추가 후보',
      subtitle: data == null
          ? null
          : to != null
          ? '${data.from.versionId} → ${to.versionId}'
          : gap
          ? '${data.from.versionId} · 예전 학생'
          : null,
      badges: [
        if (read != null && read.partial)
          const MmBadge(MmBadgeKind.unknown, label: '일부 확인 전', small: true),
      ],
      trailing: [
        // R-39: 학생 추가 승인 화면(승인 · 보류는 사람만). 출처가 그 화면을 가질 때만(지금은 Mock 미리보기).
        if (widget.preview case final MmAdditionsHost host
            when host.additions != null) ...[
          MmButton(
            key: const ValueKey('mm-candidates-additions'),
            label: '학생 추가 승인',
            onPressed: () => showMmStudentAdditions(context, host.additions!),
          ),
          const SizedBox(width: 6),
        ],
        MmButton(
          key: const ValueKey('mm-candidates-close'),
          label: '닫기',
          onPressed: widget.onClose,
        ),
      ],
      child: _ScrollBody(
        keyPrefix: 'mm-candidates',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (kind, label) in [
                  (null, '전체'),
                  (MmCandidateKind.student, MmCandidateKind.student.label),
                  (MmCandidateKind.item, MmCandidateKind.item.label),
                ])
                  MmButton(
                    key: ValueKey('mm-candidates-kind-${kind?.wire ?? 'all'}'),
                    label: label,
                    height: 28,
                    variant: _kind == kind
                        ? TonalButtonVariant.primary
                        : TonalButtonVariant.normal,
                    // R-39: 예전 학생 Page는 학생 행만 온다(아이템만 고르면 백엔드가 0행 catalog_gap_only를 낸다).
                    onPressed: _loading || (gap && kind == MmCandidateKind.item)
                        ? null
                        : () => _pick(kind),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ..._body(read, data),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(MmDetectRead<MmCandidates>? read, MmCandidates? data) {
    if (_loading) {
      return const [LinearProgressIndicator(minHeight: 2)];
    }
    final error = _error;
    if (error != null) {
      return [
        MmEmptyTable(
          key: const ValueKey('mm-candidates-error'),
          title: '후보를 읽지 못했습니다',
          message: error is MmReadRemoteError ? error.type.text : '$error',
          kind: MmBadgeKind.blocked,
          action: MmButton(label: '다시 읽기', onPressed: _load),
        ),
      ];
    }
    if (_unsupported || read == null) {
      return const [
        MmEmptyTable(
          key: ValueKey('mm-candidates-unsupported'),
          title: '이 연결은 JP 추가 후보를 읽지 않습니다',
        ),
      ];
    }
    final reasons = [
      for (final reason in read.reasons)
        mmText('· $reason', style: mmMutedStyle),
    ];
    if (data == null) {
      return [
        MmEmptyTable(
          key: const ValueKey('mm-candidates-unavailable'),
          title: '후보를 만들지 못했습니다',
          message: read.reasons.join(' · '),
        ),
      ];
    }
    final to = data.to;
    if (to == null && mmCandidatesCatalogGap(read)) {
      // R-39: 새 버전은 없고 고정 버전의 예전 학생(카탈로그 밖)만 후보다.
      return [
        mmText(
          '고정 버전 ${data.from.versionId} · ${data.from.verification.label} · 새 버전 없음',
          key: const ValueKey('mm-candidates-gap-source'),
          style: mmMutedStyle,
        ),
        ...reasons,
        const SizedBox(height: 8),
        ..._table(data),
      ];
    }
    if (to == null) {
      return [
        ...reasons,
        const SizedBox(height: 6),
        const MmEmptyTable(
          key: ValueKey('mm-candidates-empty'),
          title: mmNoNewJpVersionText,
          kind: MmBadgeKind.ok,
        ),
      ];
    }
    final counts = data.counts;
    final rule = data.rule;
    return [
      mmText(
        '고정 쪽 ${data.from.verification.label} · 새 쪽 ${to.verification.label}',
        key: const ValueKey('mm-candidates-verification'),
        style: mmMutedStyle,
      ),
      mmText(
        mmItemSourceLine(data.itemSource),
        key: const ValueKey('mm-candidates-item-source'),
        style: mmMutedStyle,
      ),
      if (counts != null)
        mmText(
          '학생 ${counts.students} · 아이템 ${counts.items} · 제외 학생 ${counts.excluded} · 제외 아이템 '
          '${counts.itemExcluded} · 사라진 학생 ${counts.removed}',
          key: const ValueKey('mm-candidates-counts'),
          style: mmMutedStyle,
        ),
      if (rule != null)
        mmText(
          '학생 판정 ${[for (final filter in rule.filters) filter.wire].join('·')}'
          '${rule.s3Fallback ? ' (S3 대체)' : ''} · 기존 학생 ${rule.covered} / ${rule.catalogStudents}',
          key: const ValueKey('mm-candidates-rule'),
          style: mmMutedStyle,
        ),
      ...reasons,
      const SizedBox(height: 8),
      ..._table(data),
    ];
  }

  /// 후보 표 + 더 있음 한 줄(새 버전 비교 · R-39 예전 학생 Page가 같이 쓴다).
  List<Widget> _table(MmCandidates data) {
    return [
      MmTable(
        keyPrefix: 'mm-candidates-table',
        shrinkWrap: true,
        rowHeight: 34,
        columns: const [
          MmColumn('종류', width: 58),
          MmColumn('등급', width: 104),
          MmColumn('이름 · 원본 행', flex: 3),
          MmColumn('처리', flex: 3),
        ],
        rowCount: data.candidates.length,
        rowKey: (index) =>
            ValueKey('mm-candidate-${data.candidates[index].candidateId}'),
        empty: const MmEmptyTable(
          key: ValueKey('mm-candidates-none'),
          title: '조건에 맞는 후보가 없습니다',
          kind: MmBadgeKind.ok,
        ),
        cells: (index) => _cells(data.candidates[index]),
      ),
      if (data.nextCursor != null)
        mmText(
          '앞 ${data.candidates.length}개만 보입니다 · 전체 ${data.total}',
          key: const ValueKey('mm-candidates-more'),
          style: mmMutedStyle,
        ),
    ];
  }

  List<Widget> _cells(MmCandidate candidate) {
    final student = candidate.kind == MmCandidateKind.student;
    final linked = widget.changeIds.contains(candidate.candidateId);
    return [
      mmText(candidate.kind.label),
      mmFit(
        MmTag(
          '${candidate.level.wire} ${candidate.level.label}',
          tone: candidate.level == MmCandidateLevel.l1
              ? MmTagTone.gray
              : MmTagTone.blue,
        ),
      ),
      mmText(
        student
            ? '${candidate.label} · ${candidate.devName ?? '개발 이름 없음'} · #${candidate.sourceRowId}'
            : '${candidate.label} · ${candidate.itemKey ?? '키 없음'} · ${candidate.category?.label ?? '—'}',
      ),
      if (student)
        mmText(
          mmStudentCandidateNote,
          key: ValueKey('mm-candidate-note-${candidate.candidateId}'),
          style: mmMutedStyle,
        )
      else if (linked)
        mmFit(
          MmButton(
            key: ValueKey('mm-candidate-show-${candidate.candidateId}'),
            label: '변경 행 보기',
            height: 26,
            onPressed: () => widget.onShowChange(candidate.candidateId),
          ),
        )
      else
        mmText(
          '변경 목록에 아직 없음',
          key: ValueKey('mm-candidate-unlinked-${candidate.candidateId}'),
          style: mmMutedStyle,
        ),
    ];
  }
}
