// ① 배포 점검(MM1, 시안 MM-Overview · MM-Overview-Ready, 사용자 결정 1: 묶음 6개 + 점검 기록).
//
// 맨 위 요약 줄 + "⑨ 배포로 가기"(막힘 0 + 경고 모두 확인함일 때만 켜짐), 묶음 타일 a ~ f(통과 / 경고 / 막힘 수 + 가장 큰 문제 한 줄 +
// 해당 탭으로 가기), 경고 "확인함"(사유 한 줄 필수, Mock 미리보기는 메모리 안에서만), 점검 기록 표.
// 실제 모드(MMB): 묶음 · 기록은 서버 `overview.get` 그대로(서버 판정만 그린다). 확인되지 않은 점검(unknown)이 하나라도 있거나
// Page가 partial이면 "배포할 수 있습니다" 문구와 ⑨ 열림이 나오지 않는다. unavailable이거나 자료가 없으면 지금 자리(c 버전 · 잠금의
// 저장소 연결 · lock 고정 버전만 `store.status` 실제 값, 나머지 "백엔드 준비 전")에 사유를 함께 보인다.
part of '../metadata_manager_page.dart';

/// 점검 수.
@immutable
class _OverviewCounts {
  const _OverviewCounts({
    required this.total,
    required this.passed,
    required this.warned,
    required this.acknowledged,
    required this.blocked,
    required this.unknown,
    required this.verifiable,
  });

  factory _OverviewCounts.of(MmOverview overview) {
    var passed = 0, warned = 0, acknowledged = 0, blocked = 0, unknown = 0;
    for (final item in overview.items) {
      switch (item.kind) {
        case MmBadgeKind.ok || MmBadgeKind.manual:
          passed += 1;
        case MmBadgeKind.warn:
          warned += 1;
          if (overview.acknowledged.containsKey(item.id)) acknowledged += 1;
        case MmBadgeKind.blocked:
          blocked += 1;
        case MmBadgeKind.unknown:
          unknown += 1;
      }
    }
    return _OverviewCounts(
      total: passed + warned + blocked + unknown,
      passed: passed,
      warned: warned,
      acknowledged: acknowledged,
      blocked: blocked,
      unknown: unknown,
      // 실제 모드는 확인되지 않은 점검 · 일부 확인 전 Page가 있으면 판정하지 않는다(Mock은 지금 규칙 그대로).
      verifiable:
          !overview.fromServer ||
          (unknown == 0 &&
              overview.availability == MmReadAvailability.available),
    );
  }

  final int total;

  /// 정상 + 수동.
  final int passed;
  final int warned;
  final int acknowledged;
  final int blocked;
  final int unknown;

  /// 판정할 수 있는가(실제 모드 = 모름 0 · available).
  final bool verifiable;

  /// 막힘 0 + 경고 모두 확인함(+ 실제 모드는 모름 0). 이때만 ⑨ 배포로 갈 수 있다.
  bool get releasable => verifiable && blocked == 0 && acknowledged == warned;
}

/// 묶음 하나의 수.
({int passed, int warned, int blocked, int unknown}) _groupCounts(
  MmCheckGroup group,
) {
  var passed = 0, warned = 0, blocked = 0, unknown = 0;
  for (final item in group.items) {
    switch (item.kind) {
      case MmBadgeKind.ok || MmBadgeKind.manual:
        passed += 1;
      case MmBadgeKind.warn:
        warned += 1;
      case MmBadgeKind.blocked:
        blocked += 1;
      case MmBadgeKind.unknown:
        unknown += 1;
    }
  }
  return (passed: passed, warned: warned, blocked: blocked, unknown: unknown);
}

/// 레일 ① · ⑨ 배지(미리보기 점검 결과에서). 실제 모드는 서버 `status`의 레일 배지를 그대로 둔다(덮지 않는다).
Map<MetadataManagerTab, MmRailBadge> _overviewRailBadges(MmOverview overview) {
  if (overview.fromServer) return const {};
  final counts = _OverviewCounts.of(overview);
  final open = counts.warned - counts.acknowledged;
  return {
    MetadataManagerTab.overview: counts.blocked > 0
        ? MmRailBadge(MmBadgeKind.blocked, '막힘 ${counts.blocked}')
        : open > 0
        ? MmRailBadge(MmBadgeKind.warn, '경고 $open')
        : MmRailBadge(
            MmBadgeKind.ok,
            counts.warned > 0 ? '확인 ${counts.warned}' : null,
          ),
    MetadataManagerTab.release: counts.releasable
        ? const MmRailBadge(MmBadgeKind.ok, '열림')
        : const MmRailBadge(MmBadgeKind.blocked, '잠김'),
  };
}

/// 실제 모드 묶음 자리(시안 글자 · 순서 그대로).
const _overviewSlots = <(String, String, MetadataManagerTab)>[
  ('a', '누락 · 미연결', MetadataManagerTab.students),
  ('b', '출처 · 생성 파일 · 계산 데이터', MetadataManagerTab.sources),
  ('c', '버전 · 잠금', MetadataManagerTab.updates),
  ('d', '지난 배포 대비 변경', MetadataManagerTab.diff),
  ('e', '인식 템플릿 커버리지', MetadataManagerTab.recognition),
  ('f', '배포 동봉물 · 개인정보', MetadataManagerTab.release),
];

/// 실제 모드의 c 버전 · 잠금: 저장소 연결 · lock 고정 버전만 `store.status` 실제 값, 나머지는 '—'.
MmCheckGroup _realLockGroup(_Load<StoreStatus> store) {
  final value = store.value;
  const pending = '백엔드 준비 전';
  return MmCheckGroup(
    id: 'c',
    title: '버전 · 잠금',
    target: MetadataManagerTab.updates,
    footNote: '저장소 연결 · 잠금 고정 버전만 실제 값입니다(store.status)',
    items: [
      if (store.loading)
        const MmCheckItem(
          id: 'c-store',
          kind: MmBadgeKind.unknown,
          name: '저장소 연결',
          value: '읽는 중',
        )
      else if (value == null)
        const MmCheckItem(
          id: 'c-store',
          kind: MmBadgeKind.unknown,
          name: '저장소 연결',
          value: '—',
          valueNote: '읽지 못함',
        )
      else
        MmCheckItem(
          id: 'c-store',
          kind: value.connected ? MmBadgeKind.ok : MmBadgeKind.unknown,
          name: '저장소 연결',
          value: value.connected ? '연결됨' : '미연결',
        ),
      if (value != null)
        for (final entry in value.pins.entries)
          MmCheckItem(
            id: 'c-lock-${entry.key.wire}',
            kind: MmBadgeKind.ok,
            name: '데이터 잠금 · ${entry.key.wire.toUpperCase()}',
            note: '(ba-data.lock)',
            value: entry.value.versionId,
            mono: true,
          ),
      const MmCheckItem(
        id: 'c-lock-latest',
        kind: MmBadgeKind.unknown,
        name: '데이터 잠금 ↔ 저장소 최신',
        value: '—',
        valueNote: pending,
      ),
      const MmCheckItem(
        id: 'c-client',
        kind: MmBadgeKind.unknown,
        name: '게임 클라이언트 · JP · KR',
        value: '—',
        valueNote: pending,
      ),
      const MmCheckItem(
        id: 'c-catalog',
        kind: MmBadgeKind.unknown,
        name: '카탈로그 revision',
        value: '—',
        valueNote: pending,
      ),
      const MmCheckItem(
        id: 'c-compat',
        kind: MmBadgeKind.unknown,
        name: '앱 ↔ 데이터 호환 · 데이터 스냅샷 버전',
        value: '—',
        valueNote: pending,
      ),
    ],
  );
}

class _OverviewTab extends StatefulWidget {
  const _OverviewTab({
    super.key,
    required this.preview,
    required this.overview,
    required this.store,
    required this.offline,
    required this.onGo,
    required this.onRecheck,
  });

  final MetadataPreviewSource preview;
  final _Load<MmOverview?> overview;
  final _Load<StoreStatus> store;
  final String? offline;
  final ValueChanged<MetadataManagerTab> onGo;
  final VoidCallback onRecheck;

  @override
  State<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<_OverviewTab> {
  final _scroll = ScrollController();
  final _reason = TextEditingController();

  /// 사유를 적고 있는 경고 id.
  String? _editing;
  String? _ackError;

  @override
  void dispose() {
    _scroll.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _startAck(String id) => setState(() {
    _editing = id;
    _ackError = null;
    _reason.clear();
  });

  void _cancelAck() => setState(() {
    _editing = null;
    _ackError = null;
  });

  Future<void> _acknowledge(String id) async {
    final reason = _reason.text.trim();
    if (reason.isEmpty) return;
    final overview = widget.overview.value;
    final name =
        overview?.items.where((item) => item.id == id).firstOrNull?.name ?? id;
    // MMC: 무엇이 어디에 남는지 확인한 뒤에만 쓴다(실제 모드 = 사용자 폴더의 검토 기록).
    final confirmed = await _mmConfirmWrite(
      context,
      preview: widget.preview,
      capability: MmWriteCapability.checksAcknowledge,
      title: '경고 확인 저장',
      what: [('무엇을', '확인함 기록 · $name'), ('사유', reason)],
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.preview.acknowledgeWarning(
        id,
        reason,
        snapshotId: overview?.snapshotId,
      );
      if (!mounted) return;
      setState(() {
        _editing = null;
        _ackError = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _ackError = error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final overviewLoad = widget.overview;
    if (overviewLoad.loading) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (overviewLoad.error case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('mm-overview-error'),
          emptyChip: '빈 상태',
          onRetry: widget.onRecheck,
        ),
      );
    }
    final overview = overviewLoad.value;
    return LayoutBuilder(
      builder: (context, constraints) {
        // MMP1 #1 · #2: 칸 수 · 타일 폭은 스크롤 안 실제 폭(오른쪽 레일 띠를 뺀 폭)으로 센다. 전에는 바깥 폭으로 세어 타일 n개가
        // 한 줄에 들어가지 않고 한 칸씩 내려가, 오른쪽 1/3 ~ 1/2이 비었다.
        const gutter = mmVerticalRailGutter;
        final width = constraints.maxWidth - gutter;
        final columns = width >= 1500 ? 3 : (width >= 860 ? 2 : 1);
        final tileWidth = ((width - 16 * (columns - 1)) / columns)
            .floorToDouble();
        final List<Widget> tiles;
        if (overview == null ||
            overview.availability == MmReadAvailability.unavailable) {
          tiles = [
            for (final (id, title, target) in _overviewSlots)
              id == 'c'
                  ? _CheckTile(
                      key: const ValueKey('mm-check-c'),
                      group: _realLockGroup(widget.store),
                      compactBadges: tileWidth < 600,
                      acknowledged: const {},
                      writable: false,
                      editing: null,
                      reason: _reason,
                      ackError: null,
                      onStartAck: _startAck,
                      onCancelAck: _cancelAck,
                      onAcknowledge: _acknowledge,
                      onGo: widget.onGo,
                    )
                  : _PendingCheckTile(
                      key: ValueKey('mm-check-$id'),
                      id: id,
                      title: title,
                      target: target,
                      onGo: widget.onGo,
                    ),
          ];
        } else {
          tiles = [
            for (final group in overview.groups)
              _CheckTile(
                key: ValueKey('mm-check-${group.id}'),
                group: group,
                compactBadges: tileWidth < 600,
                acknowledged: overview.acknowledged,
                writable: _mmCanWrite(
                  context,
                  widget.preview,
                  MmWriteCapability.checksAcknowledge,
                ),
                editing: _editing,
                reason: _reason,
                ackError: _ackError,
                onStartAck: _startAck,
                onCancelAck: _cancelAck,
                onAcknowledge: _acknowledge,
                onGo: widget.onGo,
              ),
          ];
        }
        return MmVerticalScrollbar(
          keyPrefix: 'mm-overview',
          controller: _scroll,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: SingleChildScrollView(
              key: const ValueKey('mm-overview-scroll'),
              controller: _scroll,
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: gutter),
                    child: _SummaryBar(
                      overview: overview,
                      offline: widget.offline,
                      onRelease: () => widget.onGo(MetadataManagerTab.release),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: EdgeInsets.only(right: gutter),
                    child: Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        for (final tile in tiles)
                          SizedBox(width: tileWidth, child: tile),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: EdgeInsets.only(right: gutter),
                    child: _RunsSection(
                      overview:
                          overview?.availability ==
                              MmReadAvailability.unavailable
                          ? null
                          : overview,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 요약 줄(`.sumbar` 88).
class _SummaryBar extends StatelessWidget {
  const _SummaryBar({
    required this.overview,
    required this.offline,
    required this.onRelease,
  });

  final MmOverview? overview;
  final String? offline;
  final VoidCallback onRelease;

  @override
  Widget build(BuildContext context) {
    final overview = this.overview;
    final String title;
    final String subtitle;
    final MmBadgeKind kind;
    final bool releasable;
    final String note;
    if (overview != null &&
        overview.availability == MmReadAvailability.unavailable) {
      kind = MmBadgeKind.unknown;
      releasable = false;
      title = '배포 점검 자료를 읽을 수 없습니다 — 배포 판정을 할 수 없습니다';
      subtitle = overview.reasons.map((reason) => reason.text).join(' · ');
      note = '점검 자료가 없어 배포 판정을 할 수 없습니다';
    } else if (overview == null) {
      kind = MmBadgeKind.unknown;
      releasable = false;
      title = offline != null
          ? '$offline — 배포 점검 자료를 읽지 않았습니다'
          : '실제 백엔드 — 배포 점검 묶음 대부분이 백엔드 준비 전입니다';
      subtitle =
          'c 버전 · 잠금의 저장소 연결 · 잠금 고정 버전만 실제 값입니다 · 나머지 묶음과 점검 기록은 XB 계약 뒤 채웁니다';
      note = '점검 묶음이 백엔드 준비 전이라 배포 판정을 할 수 없습니다';
    } else {
      final counts = _OverviewCounts.of(overview);
      releasable = counts.releasable;
      kind = counts.blocked > 0
          ? MmBadgeKind.blocked
          : releasable
          ? MmBadgeKind.ok
          : !counts.verifiable
          ? MmBadgeKind.unknown
          : MmBadgeKind.warn;
      title = counts.blocked > 0
          ? '막힘 ${counts.blocked} · 경고 ${counts.warned} — 배포 전에 막힘을 해결하세요'
          : !counts.verifiable
          ? '막힘 0 · 경고 ${counts.warned} · 모름 ${counts.unknown} — 확인되지 않은 점검이 있어 배포 판정을 할 수 없습니다'
          : releasable
          ? (counts.warned == 0
                ? '막힘 0 · 경고 0 — 배포할 수 있습니다'
                : '막힘 0 · 경고 ${counts.warned} 모두 확인함 — 배포할 수 있습니다')
          : '막힘 0 · 경고 ${counts.warned} — 경고를 확인하면 배포할 수 있습니다';
      final acked = counts.acknowledged == 0
          ? ''
          : counts.acknowledged == counts.warned
          ? ' (모두 확인함 · 사유 ${counts.acknowledged}줄)'
          : ' (확인함 ${counts.acknowledged})';
      subtitle = [
        '점검 ${counts.total}개 중 통과 ${counts.passed}',
        '경고 ${counts.warned}$acked',
        if (counts.blocked > 0) '막힘 ${counts.blocked}',
        '모름 ${counts.unknown}',
        '기준 배포 ${overview.baseRelease ?? '—'}',
        '점검 ${overview.checkedAt ?? '—'}',
        if (overview.duration case final duration?) '걸린 시간 $duration',
        if (overview.availability == MmReadAvailability.partial) '일부 확인 전',
      ].join(' · ');
      note = releasable
          ? '확인한 경고와 사유는 배포 기록에 함께 남습니다'
          : !counts.verifiable
          ? '확인되지 않은 점검이 있어 ⑨ 배포를 열지 않습니다'
          : "막힘 0 · 경고를 모두 확인해야 ⑨ 배포의 '배포본 만들기'가 켜집니다";
    }
    final gradient = LinearGradient(
      colors: [
        switch (kind) {
          MmBadgeKind.blocked => const Color.fromRGBO(90, 34, 46, 0.85),
          MmBadgeKind.ok => const Color.fromRGBO(24, 76, 62, 0.85),
          MmBadgeKind.warn => const Color.fromRGBO(84, 66, 30, 0.85),
          _ => const Color.fromRGBO(40, 52, 66, 0.85),
        },
        MmColors.section,
      ],
      stops: const [0, 0.46],
    );
    return Container(
      key: const ValueKey('mm-overview-summary'),
      constraints: const BoxConstraints(minHeight: 88),
      padding: const EdgeInsets.fromLTRB(26, 12, 22, 12),
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MmColors.sectionLine),
      ),
      child: Row(
        children: [
          _HeadIcon(kind: kind),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  key: const ValueKey('mm-overview-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mmDisplayStyle.copyWith(fontSize: 23),
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  key: const ValueKey('mm-overview-subtitle'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: mmMutedStyle.copyWith(
                    fontSize: AppType.popoverBodySize,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (overview != null)
                      for (final badge in _mmPartialBadges(
                        MmRead<Object?>(
                          availability: overview.availability,
                          data: null,
                          reasons: overview.reasons,
                        ),
                        key: 'overview',
                      )) ...[badge, const SizedBox(width: 8)],
                    if (!releasable) ...[
                      mmInfo('배포로 가기', [note]),
                      const SizedBox(width: 8),
                    ],
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        boxShadow: releasable
                            ? const [
                                BoxShadow(
                                  color: Color.fromRGBO(242, 179, 239, 0.28),
                                  spreadRadius: 3,
                                ),
                                BoxShadow(
                                  color: Color.fromRGBO(242, 179, 239, 0.45),
                                  blurRadius: 22,
                                ),
                              ]
                            : null,
                      ),
                      child: TonalButton(
                        key: const ValueKey('mm-overview-release'),
                        label: '⑨ 배포로 가기',
                        icon: Icons.rocket_launch_outlined,
                        height: releasable ? 46 : 44,
                        horizontalPadding: 22,
                        fontSize: AppType.titleSmallSize,
                        fontWeight: AppType.bold,
                        variant: releasable
                            ? TonalButtonVariant.primary
                            : TonalButtonVariant.normal,
                        onPressed: releasable ? onRelease : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  note,
                  key: const ValueKey('mm-overview-release-note'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mmMutedStyle.copyWith(
                    fontSize: AppType.captionPlusSize,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 묶음 타일(`.sec` 729 × 440 ~ 456).
class _CheckTile extends StatelessWidget {
  const _CheckTile({
    super.key,
    required this.group,
    required this.acknowledged,
    required this.writable,
    required this.editing,
    required this.reason,
    required this.ackError,
    required this.onStartAck,
    required this.onCancelAck,
    required this.onAcknowledge,
    required this.onGo,
    this.compactBadges = false,
  });

  final MmCheckGroup group;

  /// 좁은 타일(폭 600 미만, 1400 두 칸)이면 머리 배지를 표시 · 수만 보이고 이름은 툴팁으로(MMP2 ⑤).
  final bool compactBadges;
  final Map<String, String> acknowledged;
  final bool writable;
  final String? editing;
  final TextEditingController reason;
  final String? ackError;
  final ValueChanged<String> onStartAck;
  final VoidCallback onCancelAck;
  final ValueChanged<String> onAcknowledge;
  final ValueChanged<MetadataManagerTab> onGo;

  Widget _value(MmCheckItem item) {
    final diffFrom = item.diffFrom;
    final diffTo = item.diffTo;
    if (diffFrom != null && diffTo != null) {
      return MmDiffCell(before: diffFrom, after: diffTo, mono: true);
    }
    final value = item.value;
    final note = item.valueNote;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value != null)
          Flexible(
            child: mmText(
              value,
              style: item.mono
                  ? mmMonoStyle
                  : mmBodyStyle.copyWith(color: AppColors.textSecondary),
            ),
          ),
        if (note != null) ...[
          const SizedBox(width: 5),
          Flexible(child: mmText(note, style: mmMutedStyle)),
        ],
        if (item.source case final source?) ...[
          const SizedBox(width: 8),
          Flexible(child: MmSourceChip(source)),
        ],
      ],
    );
  }

  Widget _item(MmCheckItem item, String writeOff) {
    final isWarn = item.kind == MmBadgeKind.warn;
    final reasonText = acknowledged[item.id];
    if (isWarn && editing == item.id) {
      return _AckEditor(
        key: ValueKey('mm-ack-editor-${item.id}'),
        item: item,
        reason: reason,
        error: ackError,
        onCancel: onCancelAck,
        onAcknowledge: () => onAcknowledge(item.id),
      );
    }
    Widget? trailing;
    if (isWarn && reasonText == null) {
      trailing = writable
          ? MmButton(
              key: ValueKey('mm-ack-open-${item.id}'),
              label: '확인',
              height: 24,
              fontSize: AppType.bodySmallSize,
              onPressed: () => onStartAck(item.id),
            )
          : Tooltip(
              message: writeOff,
              child: MmButton(
                key: ValueKey('mm-ack-open-${item.id}'),
                label: '확인',
                height: 24,
                fontSize: AppType.bodySmallSize,
                onPressed: null,
              ),
            );
    }
    return MmCheckRow(
      key: ValueKey('mm-check-item-${item.id}'),
      kind: reasonText == null ? item.kind : MmBadgeKind.ok,
      badgeLabel: reasonText == null ? item.badgeLabel : '확인함',
      name: item.name,
      note: reasonText == null ? item.note : '· $reasonText',
      value: _value(item),
      trailing: trailing,
    );
  }

  @override
  Widget build(BuildContext context) {
    final counts = _groupCounts(group);
    final topIssue = group.topIssue;
    // MMP2 ⑤: 1400(타일 폭 약 477)에서 배지 3개가 제목("b. 출처 · 생성 파일 · 계산 …")을 잘랐다. 좁은 타일은 표시 · 수만
    // 보이고(색 · 표시가 종류를 말한다) 이름 · 수는 툴팁으로 둔다. 넓은 타일은 지금 그대로.
    Widget badge(MmBadgeKind kind, String label, int count) => compactBadges
        ? Tooltip(
            message: '$label $count',
            child: MmBadge(kind, label: '$count'),
          )
        : MmBadge(kind, label: label, count: count);
    return MmSection(
      title: '${group.id}. ${group.title}',
      badges: [
        if (counts.blocked > 0)
          badge(MmBadgeKind.blocked, '막힘', counts.blocked),
        if (counts.warned > 0) badge(MmBadgeKind.warn, '경고', counts.warned),
        if (counts.unknown > 0)
          badge(MmBadgeKind.unknown, '모름', counts.unknown),
        badge(MmBadgeKind.ok, '통과', counts.passed),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (topIssue != null)
            MmTopIssue(
              key: ValueKey('mm-check-${group.id}-top'),
              kind: topIssue.$1,
              text: topIssue.$2,
            ),
          if (group.kpis.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 2, 10),
              child: Row(
                children: [
                  for (final (index, (label, value)) in group.kpis.indexed) ...[
                    if (index > 0) const SizedBox(width: 8),
                    Expanded(
                      child: MmTile(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            mmText(label, style: mmCapStyle),
                            const SizedBox(height: 4),
                            mmText(
                              value ?? '—',
                              style: mmStrongStyle.copyWith(
                                fontSize: AppType.headlineMediumSize,
                                fontWeight: AppType.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (group.coverage.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: Column(
                children: [
                  for (final coverage in group.coverage) _CoverageRow(coverage),
                ],
              ),
            ),
          for (final item in group.items)
            _item(
              item,
              _mmWriteOff(context, MmWriteCapability.checksAcknowledge),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  group.footNote ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: mmMutedStyle,
                ),
              ),
              const SizedBox(width: 10),
              MmButton(
                key: ValueKey('mm-check-${group.id}-go'),
                label: metadataManagerTabLabel(group.target),
                icon: Icons.arrow_forward,
                onPressed: () => onGo(group.target),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 실제 모드의 빈 묶음.
class _PendingCheckTile extends StatelessWidget {
  const _PendingCheckTile({
    super.key,
    required this.id,
    required this.title,
    required this.target,
    required this.onGo,
  });

  final String id;
  final String title;
  final MetadataManagerTab target;
  final ValueChanged<MetadataManagerTab> onGo;

  @override
  Widget build(BuildContext context) => MmSection(
    title: '$id. $title',
    badges: const [MmPendingBadge()],
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MmPendingState(what: '이 점검 묶음'),
        Row(
          children: [
            const Spacer(),
            MmButton(
              key: ValueKey('mm-check-$id-go'),
              label: metadataManagerTabLabel(target),
              icon: Icons.arrow_forward,
              onPressed: () => onGo(target),
            ),
          ],
        ),
      ],
    ),
  );
}

/// 경고 확인함 입력(`.ackin`): 사유 한 줄 필수.
class _AckEditor extends StatelessWidget {
  const _AckEditor({
    super.key,
    required this.item,
    required this.reason,
    required this.error,
    required this.onCancel,
    required this.onAcknowledge,
  });

  final MmCheckItem item;
  final TextEditingController reason;
  final String? error;
  final VoidCallback onCancel;
  final VoidCallback onAcknowledge;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 2, bottom: 4),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: const Color.fromRGBO(52, 36, 58, 0.6),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(
        color: const Color.fromRGBO(242, 179, 239, 0.6),
        width: 1.5,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const MmBadge(MmBadgeKind.warn, small: true),
            const SizedBox(width: 8),
            Flexible(flex: 2, child: mmText(item.name)),
            const SizedBox(width: 8),
            Expanded(
              flex: 5,
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: reason,
                builder: (context, value, _) => MmTextField(
                  key: ValueKey('mm-ack-reason-${item.id}'),
                  controller: reason,
                  hint: '확인 사유 한 줄',
                  semanticLabel: '확인 사유',
                  height: 30,
                  onSubmitted: (_) {
                    if (value.text.trim().isNotEmpty) onAcknowledge();
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: reason,
              builder: (context, value, _) => MmButton(
                key: ValueKey('mm-ack-${item.id}'),
                label: '확인함',
                icon: Icons.check,
                height: 30,
                variant: TonalButtonVariant.primary,
                onPressed: value.text.trim().isEmpty ? null : onAcknowledge,
              ),
            ),
            const SizedBox(width: 6),
            MmButton(
              key: ValueKey('mm-ack-cancel-${item.id}'),
              label: '취소',
              height: 30,
              variant: TonalButtonVariant.ghost,
              onPressed: onCancel,
            ),
          ],
        ),
        if (error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: mmText(
              error,
              style: mmMutedStyle.copyWith(color: MmColors.blockedText),
            ),
          ),
      ],
    ),
  );
}

/// 커버리지 막대 한 줄(`.cov` 110 / 막대 / 54 · 높이 23).
class _CoverageRow extends StatelessWidget {
  const _CoverageRow(this.coverage);

  final MmCoverage coverage;

  @override
  Widget build(BuildContext context) {
    // 모르면 막대를 비우고 '—'(0%로 그리지 않는다).
    final known = coverage.percent;
    final percent = (known ?? 0).clamp(0, 100).toDouble();
    final color = percent >= 100 ? AppColors.success : AppColors.warning;
    return SizedBox(
      height: 23,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            SizedBox(width: 110, child: mmText(coverage.label)),
            const SizedBox(width: 10),
            Expanded(
              child: Transform(
                transform: Matrix4.skewX(-0.176),
                alignment: Alignment.center,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    height: 10,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: ColoredBox(
                            color: Color.fromRGBO(255, 255, 255, 0.07),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: percent / 100,
                          child: ColoredBox(color: color),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 54,
              child: Text(
                known == null ? '—' : '${percent.toStringAsFixed(1)}%',
                textAlign: TextAlign.right,
                style: known == null ? mmMutedStyle : mmStrongStyle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 점검 기록 표(시안 2220 × 206, 행 30).
class _RunsSection extends StatelessWidget {
  const _RunsSection({required this.overview});

  final MmOverview? overview;

  @override
  Widget build(BuildContext context) {
    final runs = overview?.runs;
    return MmSection(
      key: const ValueKey('mm-check-runs'),
      title: '점검 기록',
      subtitle: '최근 3회 · 점검 결과는 배포 기록에 함께 저장됩니다',
      badges: [if (runs == null) const MmPendingBadge()],
      child: runs == null
          ? const MmPendingState(what: '점검 기록')
          : MmTable(
              keyPrefix: 'mm-check-runs-table',
              shrinkWrap: true,
              rowHeight: 30,
              columns: const [
                MmColumn('시각', width: 120),
                MmColumn('데이터 버전', width: 220, hideBelow: 700),
                MmColumn('결과', width: 260),
                MmColumn('지난 점검과 달라진 점', flex: 1),
                MmColumn('걸린 시간', width: 90, hideBelow: 900),
              ],
              rowCount: math.min(runs.length, 3),
              toneOf: (index) =>
                  index == 0 ? MmRowTone.selected : MmRowTone.normal,
              cells: (index) {
                final run = runs[index];
                final blocked = run.blocked;
                final warned = run.warned;
                return [
                  Text(run.at ?? '—'),
                  Text(run.dataVersion ?? '—', style: mmMonoStyle),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 막힘 · 경고 수를 모르면 '—'(통과로 보이지 않는다).
                      if (blocked == null || warned == null)
                        const MmBadge(
                          MmBadgeKind.unknown,
                          label: '—',
                          small: true,
                        )
                      else ...[
                        if (blocked == 0 && warned == 0)
                          const MmBadge(
                            MmBadgeKind.ok,
                            label: '통과',
                            small: true,
                          ),
                        if (blocked > 0)
                          MmBadge(
                            MmBadgeKind.blocked,
                            label: '막힘',
                            count: blocked,
                            small: true,
                          ),
                        if (blocked > 0 && warned > 0) const SizedBox(width: 6),
                        if (warned > 0)
                          MmBadge(
                            MmBadgeKind.warn,
                            label: '경고',
                            count: warned,
                            small: true,
                          ),
                      ],
                    ],
                  ),
                  Text(run.change ?? '—'),
                  Text(run.duration ?? '—'),
                ];
              },
              empty: const MmEmptyTable(
                key: ValueKey('mm-check-runs-empty'),
                title: '점검 기록이 없습니다',
              ),
            ),
    );
  }
}
