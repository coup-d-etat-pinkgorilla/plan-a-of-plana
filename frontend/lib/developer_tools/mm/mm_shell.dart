// 도구 머리 · 왼쪽 레일(MM1, 시안 MM-Overview `.thead` · `.rail`).
// MMA: 실제 모드는 A `status`(저장소 연결 · 잠금 · 게임 설치 · 마지막 점검 · 배포 준비 kind/text · 레일 배지)를 그대로 그린다.
// 서버 null은 '—'(저장소 연결 null이면 기존 `store.status`), partial이면 배포 준비 옆에 "일부 확인 전" + 사유.
part of '../metadata_manager_page.dart';

/// 도구 머리(`.thead` 108): 도구 이름 · 저장소 · 데이터 버전(잠금) · 게임 설치 · 마지막 점검 · 배포 준비 · 다시 점검.
class _ToolHead extends StatelessWidget {
  const _ToolHead({
    required this.store,
    required this.toolStatus,
    required this.toolStatusError,
    required this.overview,
    required this.preview,
    required this.offline,
    required this.onRecheck,
  });

  final _Load<StoreStatus> store;
  final MmRead<MmToolStatus>? toolStatus;

  /// `status` 읽기 실패(계약 불일치 등).
  final Object? toolStatusError;
  final MmOverview? overview;
  final MetadataPreviewSource preview;
  final String? offline;
  final VoidCallback onRecheck;

  MmToolStatus? get _status => toolStatus?.data;

  Widget _storeBadge() {
    if (_status?.storeConnected case final connected?) {
      return connected
          ? const MmBadge(MmBadgeKind.ok, label: '연결됨')
          : const MmBadge(MmBadgeKind.unknown, label: '미연결');
    }
    final store = this.store;
    if (store.loading) return const MmBadge(MmBadgeKind.unknown, label: '읽는 중');
    final value = store.value;
    return value != null && value.connected
        ? const MmBadge(MmBadgeKind.ok, label: '연결됨')
        : const MmBadge(MmBadgeKind.unknown, label: '미연결');
  }

  String? _lockVersion() {
    if (_status?.lockVersion case final version?) return version;
    final pins = store.value?.pins;
    if (pins == null || pins.isEmpty) return null;
    return (pins[StoreServer.jp] ?? pins.values.first).versionId;
  }

  List<Widget> _installBadges() {
    final status = _status;
    Widget badge(String server, MmFound found) => switch (found) {
      MmFound.found => MmBadge(MmBadgeKind.ok, label: '$server 찾음'),
      MmFound.missing => MmBadge(MmBadgeKind.blocked, label: '$server 못 찾음'),
      MmFound.unknown => MmBadge(MmBadgeKind.unknown, label: '$server —'),
    };
    return [
      badge('JP', status?.installJp ?? MmFound.unknown),
      badge('Steam', status?.installSteam ?? MmFound.unknown),
    ];
  }

  List<Widget> _releaseBadges() {
    // 실제 모드(MMB `overview.get`)는 서버 `status.release_readiness`를 그대로 보인다(점검 수로 다시 판정하지 않는다).
    final overview = this.overview?.fromServer == true ? null : this.overview;
    final error = toolStatusError;
    if (overview == null && error != null) {
      return [
        Tooltip(
          key: const ValueKey('mm-head-error'),
          message: _errorText(error),
          child: const MmBadge(MmBadgeKind.blocked, label: '읽기 실패'),
        ),
      ];
    }
    final read = toolStatus;
    if (overview == null && read != null) {
      if (read.data?.releaseReadiness case (final kind, final text)) {
        return [
          Tooltip(
            message: text,
            child: MmBadge(
              kind,
              key: const ValueKey('mm-head-readiness'),
              label: text,
            ),
          ),
          ..._mmPartialBadges(read, key: 'head'),
        ];
      }
      if (read.data == null) {
        return [
          Tooltip(
            key: const ValueKey('mm-unavailable-head'),
            message: _mmReasonText(read.reasons),
            child: const MmBadge(MmBadgeKind.unknown, label: '백엔드 준비 전'),
          ),
        ];
      }
    }
    if (overview == null) {
      return const [MmBadge(MmBadgeKind.unknown, label: '백엔드 준비 전')];
    }
    final counts = _OverviewCounts.of(overview);
    return [
      if (counts.blocked > 0)
        MmBadge(MmBadgeKind.blocked, label: '막힘', count: counts.blocked)
      else if (counts.releasable)
        const MmBadge(MmBadgeKind.ok, label: '준비됨'),
      if (counts.warned > 0)
        MmBadge(MmBadgeKind.warn, label: '경고', count: counts.warned),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final lock = _lockVersion();
    final preview = this.preview;
    final offline = this.offline;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 1800;
        final gap = compact ? 14.0 : 22.0;
        final groups = <Widget>[
          _HeadItem(
            key: const ValueKey('mm-head-store'),
            caption: '저장소',
            children: [_storeBadge()],
          ),
          _HeadItem(
            key: const ValueKey('mm-head-lock'),
            caption: '데이터 버전 (잠금)',
            children: [_LockVersion(lock)],
          ),
          _HeadItem(
            key: const ValueKey('mm-head-install'),
            caption: '게임 설치',
            children: _installBadges(),
          ),
          if (constraints.maxWidth >= 1350)
            _HeadItem(
              key: const ValueKey('mm-head-last-check'),
              caption: '마지막 점검',
              children: [mmText(_status?.lastChecked ?? '—')],
            ),
          _HeadItem(
            key: const ValueKey('mm-head-release'),
            caption: '배포 준비',
            children: _releaseBadges(),
          ),
        ];
        return Container(
          height: 108,
          decoration: BoxDecoration(
            color: const Color.fromRGBO(29, 42, 58, 0.8),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: MmColors.sectionLine),
          ),
          padding: EdgeInsets.only(left: 22, right: compact ? 18 : 40),
          child: Row(
            children: [
              const _HeadIcon(),
              SizedBox(width: gap),
              Flexible(
                flex: 3,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    mmText(
                      '메타데이터 관리 도구',
                      style: mmDisplayStyle.copyWith(
                        fontSize: AppType.headlineLargeSize,
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 5),
                      mmText(
                        '학생 · 아이템 메타데이터와 그림 연결 점검 · 배포본 만들기',
                        style: mmMutedStyle,
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: gap),
              Container(
                width: 1,
                height: 52,
                color: const Color.fromRGBO(113, 199, 244, 0.22),
              ),
              SizedBox(width: gap),
              Expanded(
                flex: 9,
                child: ClipRect(
                  child: _HeadGroupsRow(gap: gap, children: groups),
                ),
              ),
              SizedBox(width: gap),
              // MMP2 ②: 좁은 머리(1800 미만)에서 Mock 미리보기면 칩(모드 · 미리보기)을 위, 장면 고르기를 아래로 쌓는다.
              // 전에는 한 줄에 칩 둘 · 장면 고르기 · 다시 점검이 약 480을 써 머리 항목이 "JP…" · "막…"까지 줄었다.
              if (compact &&
                  preview.isPreview &&
                  preview is MockMetadataPreviewSource) ...[
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (offline != null) ...[
                          BaChip(
                            key: const ValueKey('metadata-manager-offline'),
                            label: offline,
                            tone: AppTones.warn,
                          ),
                          const SizedBox(width: 8),
                        ],
                        const BaChip(
                          key: ValueKey('mm-preview-chip'),
                          label: '미리보기 · 예시 자료',
                          tone: AppTones.pink,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _SceneSwitch(source: preview),
                  ],
                ),
                const SizedBox(width: 12),
              ] else ...[
                if (offline != null) ...[
                  BaChip(
                    key: const ValueKey('metadata-manager-offline'),
                    label: offline,
                    tone: AppTones.warn,
                  ),
                  const SizedBox(width: 8),
                ],
                if (preview.isPreview) ...[
                  const BaChip(
                    key: ValueKey('mm-preview-chip'),
                    label: '미리보기 · 예시 자료',
                    tone: AppTones.pink,
                  ),
                  const SizedBox(width: 8),
                  if (preview is MockMetadataPreviewSource) ...[
                    _SceneSwitch(source: preview),
                    const SizedBox(width: 8),
                  ],
                ],
              ],
              MmButton(
                key: const ValueKey('mm-recheck'),
                label: '다시 점검',
                icon: Icons.refresh,
                height: 38,
                onPressed: onRecheck,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 머리 항목 줄(MMP1 #4). 항목마다 제 폭(글자 · 배지 전부)을 주고, 모자라면 가장 넓은 항목부터 같은 폭까지 줄인다(작은 항목은
/// 그대로). 전에는 항목 5개가 남은 폭을 똑같이 나눠, 자리가 남는데도 "Steam 찾음" · 배포 준비 배지가 아이콘만 남았다.
class _HeadGroupsRow extends MultiChildRenderObjectWidget {
  const _HeadGroupsRow({required this.gap, required super.children});

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHeadGroupsRow(gap);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeadGroupsRow renderObject,
  ) => renderObject.gap = gap;
}

class _HeadGroupsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeadGroupsRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeadGroupsParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeadGroupsParentData> {
  _RenderHeadGroupsRow(this._gap);

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeadGroupsParentData) {
      child.parentData = _HeadGroupsParentData();
    }
  }

  List<RenderBox> get _children {
    final children = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      children.add(child);
      child = childAfter(child);
    }
    return children;
  }

  /// 항목 폭: 합이 [available]을 넘으면 가장 넓은 것부터 같은 상한 c까지 줄인다(`Σ min(wᵢ, c) = available`).
  static List<double> _widths(List<double> natural, double available) {
    final total = natural.fold(0.0, (sum, width) => sum + width);
    if (total <= available) return natural;
    final sorted = [...natural]..sort();
    var rest = math.max(0.0, available);
    var cap = 0.0;
    for (var index = 0; index < sorted.length; index++) {
      final left = sorted.length - index;
      final share = rest / left;
      if (sorted[index] >= share) {
        cap = share;
        break;
      }
      rest -= sorted[index];
      cap = sorted[index];
    }
    return [for (final width in natural) math.min(width, cap)];
  }

  @override
  void performLayout() {
    final children = _children;
    final gaps = _gap * math.max(0, children.length - 1);
    final natural = [
      for (final child in children)
        child.getMaxIntrinsicWidth(double.infinity).ceilToDouble(),
    ];
    final widths = _widths(natural, constraints.maxWidth - gaps);
    var height = 0.0;
    for (final (index, child) in children.indexed) {
      child.layout(
        BoxConstraints(
          maxWidth: widths[index],
          maxHeight: constraints.maxHeight,
        ),
        parentUsesSize: true,
      );
      height = math.max(height, child.size.height);
    }
    var x = 0.0;
    for (final child in children) {
      final data = child.parentData! as _HeadGroupsParentData;
      data.offset = Offset(x, (height - child.size.height) / 2);
      x += child.size.width + _gap;
    }
    size = constraints.constrain(Size(math.max(0, x - _gap), height));
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) {
    final children = _children;
    return children.fold(
          0.0,
          (sum, child) => sum + child.getMaxIntrinsicWidth(height),
        ) +
        _gap * math.max(0, children.length - 1);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _children.fold(
    0.0,
    (height, child) => math.max(height, child.getMinIntrinsicHeight(width)),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _children.fold(
    0.0,
    (height, child) => math.max(height, child.getMaxIntrinsicHeight(width)),
  );

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

/// 미리보기 장면 고르기(Mock 미리보기에서만).
class _SceneSwitch extends StatelessWidget {
  const _SceneSwitch({required this.source});

  final MockMetadataPreviewSource source;

  @override
  Widget build(BuildContext context) => SkewSegmented<MmPreviewScene>(
    key: const ValueKey('mm-preview-scene'),
    height: 30,
    fontSize: AppType.bodySmallSize,
    segments: [
      for (final scene in MmPreviewScene.values)
        SkewSegment(value: scene, label: scene.label),
    ],
    selected: source.scene,
    onChanged: (scene) => source.scene = scene,
  );
}

class _HeadIcon extends StatelessWidget {
  const _HeadIcon({this.kind});

  /// 요약 줄 아이콘이면 상태(색). 머리면 null(분홍).
  final MmBadgeKind? kind;

  @override
  Widget build(BuildContext context) {
    final kind = this.kind;
    return Transform(
      transform: Matrix4.skewX(-0.176),
      alignment: Alignment.center,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: kind == null
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xff6b3e6c), Color(0xff4a3552)],
                )
              : null,
          color: kind?.background,
          border: Border.all(
            color: kind == null
                ? const Color.fromRGBO(242, 179, 239, 0.45)
                : kind.iconColor.withValues(alpha: 0.4),
          ),
        ),
        child: Transform(
          transform: Matrix4.skewX(0.176),
          alignment: Alignment.center,
          child: kind == null
              ? const Icon(
                  Icons.dataset_outlined,
                  size: 22,
                  color: AppColors.accentText,
                )
              : Center(child: MmBadgeGlyph(kind, size: 20)),
        ),
      ),
    );
  }
}

/// 머리 항목 하나(`.hk`: cap 11 · 값 13/600).
class _HeadItem extends StatelessWidget {
  const _HeadItem({super.key, required this.caption, required this.children});

  final String caption;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      mmText(caption, style: mmCapStyle),
      const SizedBox(height: 6),
      SizedBox(
        height: 24,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index > 0) const SizedBox(width: 6),
              Flexible(child: child),
            ],
          ],
        ),
      ),
    ],
  );
}

/// 잠금 버전 상자(`.lockv`).
class _LockVersion extends StatelessWidget {
  const _LockVersion(this.version);

  final String? version;

  @override
  Widget build(BuildContext context) {
    final version = this.version;
    if (version == null) return const Text('—', style: mmMutedStyle);
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: MmColors.field,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color.fromRGBO(113, 199, 244, 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, size: 13, color: MmColors.manualText),
          const SizedBox(width: 6),
          Flexible(
            child: mmText(
              version,
              style: mmMonoStyle.copyWith(color: MmColors.manualText),
            ),
          ),
        ],
      ),
    );
  }
}

/// 왼쪽 레일(`.rail`): 묶음 글자 · 번호 탭 9개 · 바닥 글.
class _ToolRail extends StatelessWidget {
  const _ToolRail({
    required this.selected,
    required this.badges,
    required this.onSelect,
  });

  final MetadataManagerTab selected;
  final Map<MetadataManagerTab, MmRailBadge> badges;
  final ValueChanged<MetadataManagerTab> onSelect;

  /// 탭 · 묶음 줄을 위에서부터 놓는다(시안: 묶음 글자 18 → 탭 44, 탭 간격 46, 묶음 사이 16).
  List<Widget> _items(double width) {
    final items = <Widget>[];
    var top = 18.0;
    MetadataManagerRailGroup? group;
    for (final tab in MetadataManagerTab.values) {
      if (tab.group != group) {
        if (group != null) {
          top += 16 - 6;
          items.add(const SizedBox(height: 10));
        }
        group = tab.group;
        items.add(
          Padding(
            padding: const EdgeInsets.only(left: 18, bottom: 12),
            child: Text(
              tab.group.label,
              style: mmCapStyle.copyWith(
                fontWeight: AppType.bold,
                color: MmColors.groupText,
                letterSpacing: 0.2,
              ),
            ),
          ),
        );
        top += 26;
      }
      // 오른쪽 끝이 10° 사선을 따라 줄어든다(시안 폭 249 → 165).
      final buttonWidth = (width - 37 - (top - 44) * 0.1763).clamp(
        140.0,
        width - 20,
      );
      items.add(
        Padding(
          padding: const EdgeInsets.only(left: 10, bottom: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            // MMP1 #7: 사선 폭보다 글자 · 배지가 길면 레일 폭(-20)까지 넓힌다(좁은 창에서 "게임 폴…" · "업데…" 말줄임 방지).
            // 2560×1392처럼 사선 폭에 다 들어가면 지금과 같다.
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: buttonWidth,
                maxWidth: math.max(buttonWidth, width - 20),
              ),
              child: IntrinsicWidth(
                child: _RailButton(
                  tab: tab,
                  selected: tab == selected,
                  badge: badges[tab],
                  onPressed: () => onSelect(tab),
                ),
              ),
            ),
          ),
        ),
      );
      top += 46;
    }
    return items;
  }

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('mm-rail'),
    decoration: BoxDecoration(
      color: const Color.fromRGBO(29, 42, 58, 0.8),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: MmColors.sectionLine),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final items = _items(constraints.maxWidth);
        const footer = Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('배포자 전용 개발 도구', style: mmCapStyle),
              SizedBox(height: 6),
              Text(
                '배포본에 들어가지 않습니다.\n게임 파일은 읽기만 합니다.',
                style: TextStyle(
                  fontFamily: AppFonts.body,
                  fontFamilyFallback: AppFonts.fallback,
                  fontSize: AppType.captionPlusSize,
                  height: 1.55,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        );
        if (constraints.maxHeight >= 660) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 18),
              ...items,
              const Spacer(),
              footer,
            ],
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.only(top: 18, bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          ),
        );
      },
    ),
  );
}

/// 레일 탭 하나(`.rt` 40: 번호 상자 20 · 글자 13.5/600 · 배지).
class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.tab,
    required this.selected,
    required this.badge,
    required this.onPressed,
  });

  final MetadataManagerTab tab;
  final bool selected;
  final MmRailBadge? badge;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final badge = this.badge;
    return Semantics(
      button: true,
      selected: selected,
      label: metadataManagerTabLabel(tab),
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('mm-rail-${tab.keyName}'),
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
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
                Transform(
                  transform: Matrix4.skewX(-0.176),
                  alignment: Alignment.center,
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.accent
                          : const Color.fromRGBO(10, 16, 24, 0.6),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '${tab.number}',
                      style: TextStyle(
                        fontFamily: AppFonts.body,
                        fontFamilyFallback: AppFonts.fallback,
                        fontSize: AppType.captionPlusSize,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: selected
                            ? AppColors.onAccent
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: mmText(
                    tab.label,
                    style: TextStyle(
                      fontFamily: AppFonts.body,
                      fontFamilyFallback: AppFonts.fallback,
                      fontSize: AppType.bodyPlusSize,
                      height: 1.2,
                      fontWeight: selected ? AppType.bold : AppType.semiBold,
                      color: selected
                          ? AppColors.text
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 6),
                  _RailBadge(badge),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RailBadge extends StatelessWidget {
  const _RailBadge(this.badge);

  final MmRailBadge badge;

  @override
  Widget build(BuildContext context) {
    final label = badge.label;
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: const Color.fromRGBO(10, 16, 24, 0.55),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MmBadgeGlyph(badge.kind, size: 10),
          if (label != null) ...[
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontFamily: AppFonts.body,
                fontFamilyFallback: AppFonts.fallback,
                fontSize: AppType.captionSize,
                height: 1.1,
                fontWeight: AppType.bold,
                color: badge.kind.foreground,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
