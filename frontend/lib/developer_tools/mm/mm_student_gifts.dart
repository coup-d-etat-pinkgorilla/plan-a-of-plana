// ② 선물 리스트(MM1, 시안 MM-Student-Gifts — 선호 등급별 · 이름 · 아이콘 없음 3).
//
// 등급 4단(최애 · 좋아함 · 괜찮음 · 보통 — 고정 순서, 보통만 접힘) + 그 아래 "분류 안 됨"(분류 근거가 없는 선물), 행 = 아이콘 · 이름 ·
// item id · 구분(개인 / 공통) · 친화도 · 출처 · 상태. 한글명이 없으면 id 그대로 노랑으로, 아이콘이 없으면 빗금 자리로 보인다.
// 오른쪽 = 같은 학생의 다른 폼과 공유 · 요약 · 고른 선물.
// 실제 모드(MMB): `students.gifts.get` 그대로. 모르는 값(개인/공통 · 경험치 · 아이콘 · 좋아하는 학생 · 수동 수 · 공유)은 '—' ·
// "확인되지 않음"이고 0 · 없음으로 채우지 않는다. 공유는 "모름"(null)과 "없음"(빈 목록)을 다르게 보인다.
part of '../metadata_manager_page.dart';

/// 선물 필터(한 학생의 선물 안에서 거른다 — 서버 목록이 아니다).
enum _GiftFilter {
  all('전체'),
  personal('개인'),
  common('공통'),
  noName('이름 없음'),
  noIcon('아이콘 없음');

  const _GiftFilter(this.label);

  final String label;

  bool accepts(MmGift gift) => switch (this) {
    all => true,
    personal => gift.personal == true,
    common => gift.personal == false,
    noName => gift.name == null,
    noIcon => gift.iconMissing,
  };
}

class _StudentGiftsView extends StatefulWidget {
  const _StudentGiftsView({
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
  State<_StudentGiftsView> createState() => _StudentGiftsViewState();
}

class _StudentGiftsViewState extends State<_StudentGiftsView> {
  _Load<MmRead<MmStudentGifts>?> _gifts = const _Load.loading();
  _GiftFilter _filter = _GiftFilter.all;
  String? _selectedItem;
  int _generation = 0;

  /// 펼친 접힘 단(처음엔 보통만 접혀 있다).
  final Set<MmGiftTierKind> _opened = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_StudentGiftsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        oldWidget.student.studentId != widget.student.studentId) {
      _load();
    }
  }

  @override
  void dispose() {
    _generation += 1;
    super.dispose();
  }

  void _load() {
    final generation = ++_generation;
    widget.preview
        .gifts(widget.student.studentId)
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            final data = value?.data;
            setState(() {
              _gifts = _Load.value(value);
              // 처음 고를 선물: 문제가 있는 첫 선물(시안의 고른 행).
              _selectedItem ??= data?.gifts
                  .where((gift) => gift.state != MmBadgeKind.ok)
                  .map((gift) => gift.itemId)
                  .firstOrNull;
            });
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _gifts = _Load.error(error));
          },
        );
  }

  bool _collapsed(MmGiftTier tier) =>
      tier.collapsed && !_opened.contains(tier.kind);

  @override
  Widget build(BuildContext context) {
    final gifts = _gifts;
    if (gifts.loading) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (gifts.error case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('mm-gifts-error'),
          emptyChip: '빈 상태',
          onRetry: () => setState(_load),
        ),
      );
    }
    final read = gifts.value;
    final value = read?.data;
    if (read == null || value == null) {
      return MmSection(
        key: const ValueKey('mm-gifts'),
        title: '선물 리스트',
        subtitle: '${widget.student.name} · 선호 등급별',
        badges: [if (read == null) const MmPendingBadge()],
        child: read == null
            ? const MmPendingState(what: '학생별 선물 표')
            : _MmUnavailableState(reasons: read.reasons, keyName: 'gifts'),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = (constraints.maxWidth * 0.33).clamp(340.0, 618.0);
        final summary = _summary(value);
        // MMP1 #6: 좁으면 표 · 요약을 한 스크롤(공용 사선 스크롤바)에 차례로 둔다. 전에는 스크롤바 없는 바깥 목록 안에 높이 760의
        // 안쪽 목록을 넣어(창보다 높음) 표 아래가 두 번 스크롤해야 보였다.
        if (constraints.maxWidth < 1000) {
          return _ScrollBody(
            keyPrefix: 'mm-gifts-narrow',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _list(read, value, scroll: false),
                const SizedBox(height: 16),
                SizedBox(height: 760, child: summary),
              ],
            ),
          );
        }
        final list = _list(read, value, scroll: true);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: list),
            const SizedBox(width: 16),
            SizedBox(width: side, child: summary),
          ],
        );
      },
    );
  }

  /// [scroll]이면 등급 묶음이 섹션 안에서 스크롤하고(남은 높이), 아니면 내용 높이만 갖는다(바깥이 스크롤).
  Widget _list(
    MmRead<MmStudentGifts> read,
    MmStudentGifts value, {
    required bool scroll,
  }) {
    final all = value.gifts.toList();
    final missing = all
        .where((gift) => gift.name == null || gift.iconMissing)
        .length;
    final tiers = Column(
      key: const ValueKey('mm-gifts-tiers'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final tier in value.tiers) ..._tier(tier),
        ..._unclassified(value.unclassified),
      ],
    );
    return MmSection(
      key: const ValueKey('mm-gifts'),
      title: '선물 리스트',
      subtitle: '${widget.student.name} · 선호 등급별',
      badges: [
        if (missing > 0)
          MmBadge(MmBadgeKind.warn, label: '한글명 · 아이콘 없음', count: missing),
        ..._mmPartialBadges(read, key: 'gifts'),
        MmSourceChip(value.source),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final filter in _GiftFilter.values)
                MmFilterChip(
                  key: ValueKey('mm-gifts-filter-${filter.name}'),
                  label: filter.label,
                  count: '${all.where(filter.accepts).length}',
                  selected: _filter == filter,
                  onChanged: (_) => setState(() => _filter = filter),
                ),
              if (widget.preview.isPreview) ...[
                const SizedBox(width: 6),
                const Text(
                  '이름 칸의 [ ]는 시안 자리 · 실제는 저장소 한글명',
                  style: mmMutedStyle,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          if (scroll)
            Expanded(
              // MMP1 #6: 등급 묶음에도 공용 사선 스크롤바(전에는 스크롤바 없음).
              child: _ScrollBody(keyPrefix: 'mm-gifts-tiers', child: tiers),
            )
          else
            tiers,
        ],
      ),
    );
  }

  /// 단 머리(막대 색 · 이름 · 수 · 접힘 단추).
  Widget _tierHead({
    required Key key,
    required String label,
    required Color color,
    required int count,
    bool? collapsed,
    VoidCallback? onToggle,
  }) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: 6, bottom: 8),
    child: Row(
      children: [
        Container(
          width: 5,
          height: 16,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: mmStrongStyle.copyWith(
            fontSize: AppType.titleSmallSize,
            fontWeight: AppType.bold,
          ),
        ),
        const SizedBox(width: 8),
        Text('$count개', style: mmMutedStyle),
        if (collapsed != null) ...[
          const SizedBox(width: 8),
          MmButton(
            key: ValueKey('mm-gifts-toggle-$label'),
            label: collapsed ? '펼치기' : '접기',
            icon: collapsed ? Icons.expand_more : Icons.expand_less,
            height: 24,
            fontSize: AppType.bodySmallSize,
            variant: TonalButtonVariant.ghost,
            onPressed: onToggle,
          ),
        ],
      ],
    ),
  );

  List<Widget> _tier(MmGiftTier tier) {
    final gifts = tier.gifts.where(_filter.accepts).toList();
    final collapsed = _collapsed(tier);
    return [
      _tierHead(
        key: ValueKey('mm-gifts-tier-${tier.label}'),
        label: tier.label,
        color: switch (tier.tone) {
          0 => AppColors.accent,
          1 => AppColors.primary,
          2 => AppColors.success,
          _ => AppColors.textMuted,
        },
        count: gifts.length,
        collapsed: tier.collapsed ? collapsed : null,
        onToggle: () => setState(
          () => collapsed ? _opened.add(tier.kind) : _opened.remove(tier.kind),
        ),
      ),
      if (collapsed)
        const SizedBox.shrink()
      else if (gifts.isEmpty)
        Padding(
          key: ValueKey('mm-gifts-tier-empty-${tier.label}'),
          padding: const EdgeInsets.only(left: 13, bottom: 6),
          child: const Text('없음', style: mmMutedStyle),
        )
      else
        _giftTable('mm-gifts-table-${tier.label}', gifts),
      const SizedBox(height: 10),
    ];
  }

  /// 분류 근거가 없는 선물(4단 아래 따로).
  List<Widget> _unclassified(List<MmGift> unclassified) {
    final gifts = unclassified.where(_filter.accepts).toList();
    return [
      _tierHead(
        key: const ValueKey('mm-gifts-unclassified'),
        label: '분류 안 됨',
        color: MmColors.sectionLine,
        count: gifts.length,
      ),
      if (gifts.isEmpty)
        const Padding(
          padding: EdgeInsets.only(left: 13, bottom: 6),
          child: Text('없음', style: mmMutedStyle),
        )
      else
        _giftTable('mm-gifts-table-unclassified', gifts),
      const SizedBox(height: 10),
    ];
  }

  Widget _giftTable(String keyPrefix, List<MmGift> gifts) => MmTable(
    keyPrefix: keyPrefix,
    shrinkWrap: true,
    rowHeight: 38,
    columns: const [
      MmColumn('', width: 40),
      MmColumn('이름'),
      MmColumn('item id', width: 150, hideBelow: 640),
      MmColumn('구분', width: 56),
      MmColumn('친화도', width: 64),
      MmColumn('출처', width: 150, hideBelow: 780),
      MmColumn('상태', width: 70),
    ],
    rowCount: gifts.length,
    rowKey: (index) => ValueKey('mm-gift-row-${gifts[index].itemId}'),
    toneOf: (index) {
      final gift = gifts[index];
      if (gift.itemId == _selectedItem) return MmRowTone.selected;
      return gift.state == MmBadgeKind.ok ? MmRowTone.normal : MmRowTone.warn;
    },
    onTap: (index) => setState(() => _selectedItem = gifts[index].itemId),
    cells: (index) {
      final gift = gifts[index];
      final name = gift.name;
      final personal = gift.personal;
      final favor = gift.favor;
      final status = gift.status;
      return [
        MmPortrait(
          asset: gift.iconAsset,
          width: 30,
          height: 30,
          radius: 3,
          missing: gift.iconMissing,
        ),
        name == null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: mmText(
                      gift.itemId,
                      style: mmMonoStyle.copyWith(color: MmColors.warnText),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text('· 한글명 없음', style: mmMutedStyle),
                ],
              )
            : Text(
                name,
                style: mmBodyStyle.copyWith(fontWeight: AppType.semiBold),
              ),
        Text(gift.itemId, style: mmMonoStyle),
        mmFit(
          BaChip(
            label: switch (personal) {
              true => '개인',
              false => '공통',
              null => '—',
            },
            tone: personal == true ? AppTones.pink : AppTones.gray,
            height: 20,
          ),
        ),
        Text(
          favor == null ? '—' : '+$favor',
          style: favor == null ? mmMutedStyle : mmStrongStyle,
        ),
        MmSourceChip(gift.source),
        status == null
            ? MmBadge(gift.state, small: true)
            : _mmStatusBadge(status, maxWidth: 70),
      ];
    },
  );

  Widget _summary(MmStudentGifts value) {
    final all = value.gifts.toList();
    final personal = all.where((gift) => gift.personal == true).length;
    final common = all.where((gift) => gift.personal == false).length;
    final unknownKind = all.length - personal - common;
    final noName = all.where((gift) => gift.name == null).length;
    final noIcon = all.where((gift) => gift.iconMissing).length;
    final manualCount = value.manualCount;
    final calcVersion = value.calcVersion;
    MmGift? selected;
    String? selectedTier;
    for (final tier in value.tiers) {
      for (final gift in tier.gifts) {
        if (gift.itemId == _selectedItem) {
          selected = gift;
          selectedTier = tier.label;
        }
      }
    }
    for (final gift in value.unclassified) {
      if (gift.itemId == _selectedItem) {
        selected = gift;
        selectedTier = '분류 안 됨';
      }
    }
    final sharedWith = value.sharedWith;
    final groupSource = value.groupSource;
    final shared = sharedWith != null && sharedWith.isNotEmpty;
    return MmSection(
      key: const ValueKey('mm-gifts-summary'),
      title: '공유 · 요약',
      subtitle: '같은 학생의 다른 폼 · 고른 선물',
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: _ScrollBody(
        keyPrefix: 'mm-gifts-summary',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MmTile(
              key: const ValueKey('mm-gifts-shared'),
              selected: shared,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    switch (sharedWith) {
                      null => Icons.help_outline,
                      [] => Icons.person_outline,
                      _ => Icons.link,
                    },
                    size: 20,
                    color: AppColors.accentText,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        mmText(switch (sharedWith) {
                          null => '공유 여부 확인되지 않음',
                          [] => '공유하는 폼 없음',
                          final names => '${names.join(' · ')}과 공유',
                        }, style: mmStrongStyle),
                        const SizedBox(height: 3),
                        mmText(switch (sharedWith) {
                          null => '같은 선호 목록을 쓰는 학생을 알 수 없음',
                          [] => '이 학생만 쓰는 선호 목록',
                          _ => '두 폼이 같은 선호 목록을 씀',
                        }, style: mmMutedStyle),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            MmTile(
              child: Column(
                children: [
                  if (value.groupId case final groupId?)
                    MmKeyValueRow(
                      label: '공유 기준',
                      value: mmText(groupId, style: mmMonoStyle),
                      trailing: groupSource == null
                          ? const Text('—', style: mmMutedStyle)
                          : MmSourceChip(groupSource),
                    ),
                  MmKeyValueRow(
                    label: '개인 선물',
                    value: Text(
                      unknownKind == 0
                          ? '$personal'
                          : '확인 $personal · 미확인 $unknownKind',
                    ),
                    trailing: MmBadge(
                      unknownKind == 0 ? MmBadgeKind.ok : MmBadgeKind.unknown,
                      small: true,
                    ),
                  ),
                  MmKeyValueRow(
                    label: '선물 수',
                    value: Text(
                      unknownKind == 0
                          ? '${all.length} (개인 $personal · 공통 $common)'
                          : '${all.length} (개인 $personal · 공통 $common · 모름 $unknownKind)',
                    ),
                  ),
                  MmKeyValueRow(
                    label: '한글명 없음',
                    value: Text('$noName · id 그대로'),
                    trailing: MmBadge(
                      noName == 0 ? MmBadgeKind.ok : MmBadgeKind.warn,
                      small: true,
                    ),
                  ),
                  MmKeyValueRow(
                    label: '아이콘 없음',
                    value: Text('$noIcon'),
                    trailing: MmBadge(
                      noIcon == 0 ? MmBadgeKind.ok : MmBadgeKind.warn,
                      small: true,
                    ),
                  ),
                  MmKeyValueRow(
                    label: '수동 값',
                    value: Text(
                      manualCount == null ? '— · 친화도' : '$manualCount · 친화도',
                    ),
                    trailing: MmBadge(
                      manualCount == null
                          ? MmBadgeKind.unknown
                          : MmBadgeKind.manual,
                      small: true,
                    ),
                  ),
                  MmKeyValueRow(
                    label: '친화도 표 버전',
                    value: mmText(calcVersion ?? '—', style: mmMonoStyle),
                    trailing: const MmSourceChip(MmGeneratedSource()),
                  ),
                ],
              ),
            ),
            if (selected != null) ...[
              const SizedBox(height: 14),
              Row(
                key: const ValueKey('mm-gifts-selected'),
                children: [
                  MmPortrait(
                    asset: selected.iconAsset,
                    width: 40,
                    height: 40,
                    radius: 4,
                    missing: selected.iconMissing,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        mmText(
                          selected.name ?? selected.itemId,
                          style: mmMonoStyle,
                        ),
                        const SizedBox(height: 3),
                        mmText(
                          '고른 선물 · $selectedTier ${switch (selected.favor) {
                            null => '—',
                            final favor => '+$favor',
                          }}',
                          style: mmMutedStyle,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              MmTile(
                child: Column(
                  children: [
                    MmKeyValueRow(
                      label: '한글명',
                      value: Text(selected.name ?? '— · 없음'),
                      trailing: MmBadge(
                        selected.name == null
                            ? MmBadgeKind.warn
                            : MmBadgeKind.ok,
                        small: true,
                      ),
                    ),
                    MmKeyValueRow(
                      label: '아이콘 주소 키',
                      value: Text(switch (selected.icon) {
                        MmFound.found => '있음',
                        MmFound.missing => '— · 없음',
                        MmFound.unknown => '—',
                      }),
                      trailing: MmBadge(switch (selected.icon) {
                        MmFound.found => MmBadgeKind.ok,
                        MmFound.missing => MmBadgeKind.warn,
                        MmFound.unknown => MmBadgeKind.unknown,
                      }, small: true),
                    ),
                    MmKeyValueRow(
                      label: '원본 이름 (JP)',
                      value: Text(selected.jpName ?? '—'),
                      trailing: switch (selected.jpSource) {
                        null => null,
                        final source => MmSourceChip(source),
                      },
                    ),
                  ],
                ),
              ),
              if (selected.likedBy case final likedBy?) ...[
                if (likedBy.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('이 선물을 좋아하는 학생 ${likedBy.length}', style: mmCapStyle),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final name in likedBy) MmAliasChip(name, height: 26),
                    ],
                  ),
                ],
              ] else ...[
                const SizedBox(height: 10),
                const Text(
                  '이 선물을 좋아하는 학생 · 확인되지 않음',
                  key: ValueKey('mm-gifts-liked-unknown'),
                  style: mmCapStyle,
                ),
              ],
            ],
            if (noName + noIcon > 0) ...[
              const SizedBox(height: 14),
              const Text('빠진 이름 · 아이콘 채우기', style: mmCapStyle),
              const SizedBox(height: 6),
              Text(
                'id 그대로인 선물 $noName개는 ③ 아이템 · 재화에서 한글명(수동)과 아이콘 주소 키를 채웁니다. 채우면 모든 학생의 선물 리스트에 함께 반영됩니다.',
                style: mmMutedStyle,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: MmButton(
                  key: const ValueKey('mm-gifts-fill'),
                  label: '③ 아이템 · 재화에서 채우기',
                  icon: Icons.arrow_forward,
                  onPressed: () => widget.onGo(MetadataManagerTab.items),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
