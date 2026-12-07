// ⑨ 배포(MM2, 시안 MM-Release): ① 통과 여부 · 데이터 스냅샷 · 첫 실행 추출 명세 요약 · 배포 기록 | 배포본(만들기 · 동봉물 확인 ·
// 변경 기록 초안 · 만든 뒤 산출물).
//
// "배포본 만들기"는 ① 배포 점검이 통과(막힘 0 + 경고 모두 확인함 — MM1 ①의 상태를 그대로 읽는다)하고 동봉물 확인이 모두 켜졌을 때만
// 켜진다(사용자 결정 3). 실제 모드(MMB)는 `release.plan.get` 계획 그대로 — 기록 · 산출물 · 승인이 없으면 null('—') · unknown이고,
// 동봉물 `checked: null`은 "확인 여부 모름"(확인된 미체크와 구분), ① 점검에 모름이 있으면 잠김이다. 만들기는 꺼져 있다(쓰기 표
// 사유 — 사용자 PC 실행 전용 · 별도 승인). Mock 미리보기는 만들기 · 체크를 메모리에서만 한다(파일 쓰기 · 실제 포장 0).
// MMC: 동봉물 체크는 쓰기 표가 켜면(실제 모드 = 사용자 폴더의 검토 기록) 확인 대화상자를 거쳐 본 ⑨ Page의 snapshot으로 쓴다.
// 모름(null)도 그때는 체크 상자로 보인다. "미리보기 실행"(`release.build.dry_run`, 쓰기 0)은 준비 상태 · 산출물 · 바뀔 자리를 보인다.
// 변경 기록 초안은 ⑥에서 승인된 변경의 줄과 ①에서 확인한 경고(사유)로 채워진다.
part of '../metadata_manager_page.dart';

class _ReleaseTab extends StatefulWidget {
  const _ReleaseTab({
    super.key,
    required this.preview,
    required this.revision,
    required this.overview,
    required this.onGo,
  });

  final MetadataPreviewSource preview;
  final int revision;

  /// ① 배포 점검(MM1 ①과 같은 값).
  final _Load<MmOverview?> overview;
  final ValueChanged<MetadataManagerTab> onGo;

  @override
  State<_ReleaseTab> createState() => _ReleaseTabState();
}

class _ReleaseTabState extends State<_ReleaseTab>
    with _PreviewReader<_ReleaseTab, MmRead<MmReleasePlan>> {
  String? _error;
  bool _busy = false;

  /// 미리보기 실행(MMC): 결과 · 실패 · 진행 중 · 세대 번호(늦은 응답 버림).
  MmDryRunPlan? _dryRun;
  String? _dryRunError;
  bool _previewing = false;
  int _dryRunGeneration = 0;

  @override
  Future<MmRead<MmReleasePlan>?> readPreview() => widget.preview.releasePlan();

  @override
  void initState() {
    super.initState();
    loadPreview();
  }

  @override
  void didUpdateWidget(_ReleaseTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      // 자료가 바뀌면 앞 미리보기 결과는 지운다(본 계획과 다를 수 있다).
      _dryRunGeneration += 1;
      _dryRun = null;
      _dryRunError = null;
      _previewing = false;
      loadPreview(keep: true);
    }
  }

  /// [capability]가 있으면(기록을 남기는 쓰기) 무엇이 어디에 남는지 확인한 뒤, 본 ⑨ Page의 snapshot으로 쓴다.
  Future<void> _write(
    Future<void> Function(String? snapshotId) action, {
    MmWriteCapability? capability,
    String title = '',
    List<(String, String)> what = const [],
  }) async {
    if (_busy) return;
    if (capability != null) {
      final confirmed = await _mmConfirmWrite(
        context,
        preview: widget.preview,
        capability: capability,
        title: title,
        what: what,
      );
      if (!confirmed || !mounted || _busy) return;
    }
    final snapshotId = preview.value?.snapshotId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(snapshotId);
      if (!mounted) return;
      setState(() => _busy = false);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _preview() async {
    if (_previewing) return;
    final generation = ++_dryRunGeneration;
    final snapshotId = preview.value?.snapshotId;
    setState(() {
      _previewing = true;
      _dryRun = null;
      _dryRunError = null;
    });
    try {
      final plan = await widget.preview.previewRelease(snapshotId: snapshotId);
      if (!mounted || generation != _dryRunGeneration) return;
      setState(() {
        _previewing = false;
        _dryRun = plan;
      });
    } on Object catch (error) {
      if (!mounted || generation != _dryRunGeneration) return;
      setState(() {
        _previewing = false;
        _dryRunError = error.toString();
      });
    }
  }

  /// 배포본 미리보기 실행 버튼 · 결과(쓰기 0).
  List<Widget> _dryRunBlock(MmReleasePlan? plan) {
    final canPreview =
        plan != null &&
        _mmCanWrite(context, widget.preview, MmWriteCapability.releaseDryRun);
    final result = _dryRun;
    return [
      const MmCaption('미리보기 실행 · 아무것도 쓰지 않음'),
      Row(
        children: [
          mmGuardedButton(
            key: const ValueKey('mm-release-dry-run'),
            label: '미리보기 실행',
            icon: Icons.visibility_outlined,
            height: 34,
            onPressed: canPreview && !_previewing ? _preview : null,
            reason: plan == null
                ? '배포 계획을 읽은 뒤 켜집니다.'
                : canPreview
                ? '미리보기를 실행하는 중입니다.'
                : _mmWriteOff(context, MmWriteCapability.releaseDryRun),
          ),
        ],
      ),
      if (_previewing)
        const Padding(
          key: ValueKey('mm-release-dry-run-loading'),
          padding: EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(minHeight: 2),
        ),
      if (result != null) ...[
        const SizedBox(height: 8),
        _MmDryRunPanel(plan: result, keyPrefix: 'mm-release-dry-run-result'),
      ],
      _writeError(
        _dryRunError,
        key: const ValueKey('mm-release-dry-run-error'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final status = _previewStatus(
      preview,
      keyPrefix: 'mm-release',
      onRetry: loadPreview,
    );
    if (status != null) return status;
    final read = preview.value;
    final plan = read?.data;
    final overview = widget.overview.value;
    final counts = overview == null ? null : _OverviewCounts.of(overview);
    return _panes([
      _Pane(_leftSection(read, plan, counts)),
      _Pane(_bundleSection(plan, counts)),
    ]);
  }

  /// ① 통과 여부 한 줄. 실제 모드는 확인되지 않은 점검이 있으면 통과로 보지 않는다.
  Widget _gate(_OverviewCounts? counts) {
    final (MmBadgeKind kind, String text) = switch (counts) {
      null => (
        MmBadgeKind.unknown,
        '① 배포 점검이 백엔드 준비 전이라 통과 여부를 알 수 없습니다 — 배포본 만들기는 꺼져 있습니다',
      ),
      final c when c.blocked > 0 => (
        MmBadgeKind.blocked,
        '① 배포 점검 막힘 ${c.blocked} · 경고 ${c.warned} — 막힘을 해결해야 만들 수 있습니다',
      ),
      final c when !c.verifiable => (
        MmBadgeKind.unknown,
        '① 배포 점검에 확인되지 않은 점검이 있어 통과 여부를 알 수 없습니다 — 배포본 만들기는 꺼져 있습니다',
      ),
      final c when !c.releasable => (
        MmBadgeKind.warn,
        '① 배포 점검 경고 ${c.warned - c.acknowledged}개 확인 안 함 — 경고마다 사유 한 줄을 적고 확인해야 합니다',
      ),
      final c => (
        MmBadgeKind.ok,
        c.warned == 0
            ? '① 배포 점검 통과 — 막힘 0 · 경고 0'
            : '① 배포 점검 통과 — 막힘 0 · 경고 ${c.warned} 모두 확인함',
      ),
    };
    return Row(
      key: const ValueKey('mm-release-gate'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: MmTopIssue(kind: kind, text: text),
        ),
        const SizedBox(width: 10),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: MmButton(
            key: const ValueKey('mm-release-go-overview'),
            label: '① 배포 점검',
            height: 30,
            onPressed: () => widget.onGo(MetadataManagerTab.overview),
          ),
        ),
      ],
    );
  }

  Widget _leftSection(
    MmRead<MmReleasePlan>? read,
    MmReleasePlan? plan,
    _OverviewCounts? counts,
  ) {
    final releasable = counts?.releasable ?? false;
    return MmSection(
      key: const ValueKey('mm-release'),
      title: '⑨ 배포',
      subtitle: plan == null
          ? (read == null ? '백엔드 준비 전' : '배포 계획을 읽을 수 없습니다')
          : '${plan.version ?? '—'} · 데이터 ${plan.dataVersion ?? '—'}',
      badges: [
        releasable
            ? const MmBadge(
                MmBadgeKind.ok,
                key: ValueKey('mm-release-open'),
                label: '열림',
              )
            : const MmBadge(
                MmBadgeKind.blocked,
                key: ValueKey('mm-release-locked'),
                label: '잠김',
              ),
        ..._mmPartialBadges(read, key: 'release'),
      ],
      child: _ScrollBody(
        keyPrefix: 'mm-release-left',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _gate(counts),
            if (read != null && plan == null)
              _MmUnavailableState(reasons: read.reasons, keyName: 'release'),
            const MmCaption('데이터 스냅샷'),
            if (plan == null)
              const MmPendingState(what: '데이터 스냅샷 내용')
            else
              _factTile(
                key: const ValueKey('mm-release-snapshot'),
                plan.snapshot,
              ),
            const MmCaption('첫 실행 추출 명세 요약'),
            if (plan == null)
              const MmPendingState(what: '첫 실행 추출 명세(그림 수 · 크기)')
            else
              _factTile(
                key: const ValueKey('mm-release-firstrun'),
                plan.firstRun,
              ),
            const MmCaption('배포 기록'),
            if (plan == null)
              const MmPendingState(what: '배포 기록')
            else
              MmTable(
                keyPrefix: 'mm-release-history',
                shrinkWrap: true,
                rowHeight: 34,
                columns: const [
                  MmColumn('버전', width: 90),
                  MmColumn('데이터', width: 190, hideBelow: 520),
                  MmColumn('만든 때', width: 110),
                  MmColumn('점검', flex: 2),
                  MmColumn('확인한 경고', width: 120, alignEnd: true),
                ],
                rowCount: plan.history.length,
                empty: const MmEmptyTable(
                  key: ValueKey('mm-release-history-empty'),
                  title: '배포 기록 없음',
                ),
                cells: (index) {
                  final record = plan.history[index];
                  return [
                    mmText(record.version ?? '—', style: mmStrongStyle),
                    mmText(record.data ?? '—', style: mmMonoStyle),
                    mmText(record.at ?? '—'),
                    mmFit(
                      MmBadge(
                        record.check.$1,
                        label: record.check.$2,
                        small: true,
                      ),
                    ),
                    mmText(record.acknowledged ?? '—', style: mmMutedStyle),
                  ];
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _bundleSection(MmReleasePlan? plan, _OverviewCounts? counts) {
    // 만들기는 Mock 메모리 진행만(실제 빌드는 사용자 PC 실행 전용 · 별도 승인), 동봉물 체크는 쓰기 표가 켜면.
    final writable = widget.preview.writable;
    final canCheck = _mmCanWrite(
      context,
      widget.preview,
      MmWriteCapability.releaseBundleCheck,
    );
    final passed = counts?.releasable ?? false;
    // 확인 여부를 모르는(null) 동봉물은 확인된 것으로 치지 않는다.
    final bundlesChecked =
        plan != null && plan.bundles.every((bundle) => bundle.checked == true);
    final canBuild =
        writable && plan != null && passed && bundlesChecked && !_busy;
    final String reason;
    if (!writable || plan == null) {
      reason =
          '${_mmWriteOff(context, MmWriteCapability.releaseBuild)} 배포본은 이 창에서 만들지 않습니다(포장 0).';
    } else if (counts == null) {
      reason = '① 배포 점검 결과가 없습니다.';
    } else if (counts.blocked > 0) {
      reason = '① 배포 점검에서 막힘을 해결하면 켜집니다.';
    } else if (!counts.releasable) {
      reason = "경고마다 사유 한 줄을 적고 '확인함'을 눌러야 켜집니다.";
    } else if (!bundlesChecked) {
      reason = '동봉물 확인을 모두 켜야 켜집니다.';
    } else {
      reason = '만드는 중입니다.';
    }
    final built = plan?.artifacts;
    return MmSection(
      key: const ValueKey('mm-release-bundle'),
      title: '배포본',
      subtitle: '앱 ZIP · 데이터 ZIP · 업데이트 목록',
      child: _ScrollBody(
        keyPrefix: 'mm-release-right',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MmCaption(built == null ? '만들기 전' : '만든 뒤'),
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    boxShadow: canBuild
                        ? const [
                            BoxShadow(
                              color: Color.fromRGBO(242, 179, 239, 0.45),
                              blurRadius: 22,
                            ),
                          ]
                        : null,
                  ),
                  child: mmGuardedButton(
                    key: const ValueKey('mm-release-build'),
                    label: '배포본 만들기',
                    icon: Icons.inventory_2_outlined,
                    height: 46,
                    fontSize: AppType.titleSmallSize,
                    variant: TonalButtonVariant.primary,
                    onPressed: canBuild
                        ? () => _write((_) => widget.preview.buildRelease())
                        : null,
                    reason: reason,
                  ),
                ),
                const SizedBox(width: 12),
                if (counts != null && counts.blocked > 0)
                  MmBadge(
                    MmBadgeKind.blocked,
                    label: '막힘',
                    count: counts.blocked,
                  )
                else if (counts != null && !counts.releasable)
                  MmBadge(
                    MmBadgeKind.warn,
                    label: '확인 안 한 경고',
                    count: counts.warned - counts.acknowledged,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '막힘 0 · 경고를 모두 확인하고 동봉물을 모두 확인했을 때만 켜집니다 · 만들면 해시 · 크기가 아래 표에 채워지고 배포 기록에 점검 결과가 함께 저장됩니다',
                    key: const ValueKey('mm-release-build-note'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: mmMutedStyle,
                  ),
                ),
              ],
            ),
            _writeError(_error, key: const ValueKey('mm-release-error')),
            ..._dryRunBlock(plan),
            const MmCaption('동봉물 확인'),
            if (plan == null)
              const MmPendingState(what: '동봉물 확인(글꼴 공지 · 라이선스 · 산출물 검사)')
            else
              MmTile(
                key: const ValueKey('mm-release-bundles'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final bundle in plan.bundles)
                      MmKeyValueRow(
                        label: '',
                        labelWidth: 0,
                        value: Row(
                          children: [
                            switch (bundle.checked) {
                              // 확인 여부를 모름(false = 확인된 미체크와 구분). 체크를 쓸 수 없으면 모름 배지만.
                              null when !canCheck => MmBadge(
                                MmBadgeKind.unknown,
                                key: ValueKey(
                                  'mm-release-bundle-unknown-${bundle.id}',
                                ),
                                label: '—',
                                small: true,
                              ),
                              final checked => MmCheckBox(
                                key: ValueKey('mm-release-bundle-${bundle.id}'),
                                checked: checked ?? false,
                                label: bundle.label,
                                onChanged: canCheck && !_busy && built == null
                                    ? (checked) => _write(
                                        (snapshotId) =>
                                            widget.preview.setBundleCheck(
                                              bundle.id,
                                              checked: checked,
                                              snapshotId: snapshotId,
                                            ),
                                        capability: MmWriteCapability
                                            .releaseBundleCheck,
                                        title: '동봉물 확인 저장',
                                        what: [
                                          (
                                            '무엇을',
                                            '${bundle.label} · ${checked ? '확인함' : '확인 해제'}',
                                          ),
                                        ],
                                      )
                                    : null,
                              ),
                            },
                            const SizedBox(width: 10),
                            Expanded(
                              child: mmText(
                                bundle.checked == null
                                    ? '${bundle.label} · 확인 여부 모름'
                                    : bundle.label,
                              ),
                            ),
                          ],
                        ),
                        trailing: MmBadge(
                          bundle.state.$1,
                          label: bundle.state.$2,
                          small: true,
                        ),
                      ),
                  ],
                ),
              ),
            const MmCaption('변경 기록 초안 · ⑥에서 승인된 변경으로 채움'),
            if (plan == null)
              const MmPendingState(what: '변경 기록(릴리스 노트) 초안')
            else
              Container(
                key: const ValueKey('mm-release-notes'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xff0b121b),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: MmColors.tileLine),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    mmText(
                      plan.noteTitle ?? '—',
                      style: mmStrongStyle.copyWith(
                        color: AppColors.accentText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (plan.noteLines.isEmpty)
                      mmText('· 승인된 변경이 아직 없습니다', style: mmMutedStyle)
                    else
                      for (final line in plan.noteLines)
                        mmText('· $line', style: mmBodyStyle),
                    for (final line in plan.noteAcknowledged)
                      mmText('· $line', style: mmMutedStyle),
                  ],
                ),
              ),
            MmCaption(built == null ? '만들 산출물' : '만든 뒤'),
            if (plan == null)
              const MmPendingState(what: '앱 ZIP · 데이터 ZIP 이름 · 크기 · 해시')
            else ...[
              if (plan.builtAt case final at?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    key: const ValueKey('mm-release-built'),
                    children: [
                      const MmBadge(MmBadgeKind.ok, label: '만든 뒤'),
                      const SizedBox(width: 10),
                      Expanded(
                        child: mmText(
                          '배포본을 만들었습니다 · $at',
                          style: mmStrongStyle.copyWith(
                            fontSize: AppType.titleSmallSize,
                          ),
                        ),
                      ),
                      mmGuardedButton(
                        key: const ValueKey('mm-release-open-folder'),
                        label: '폴더 열기',
                        height: 30,
                        onPressed: null,
                        reason: widget.preview.isPreview
                            ? 'Mock 미리보기는 파일을 만들지 않아 열 폴더가 없습니다.'
                            : _mmWriteOff(
                                context,
                                MmWriteCapability.releaseBuild,
                              ),
                      ),
                    ],
                  ),
                ),
              MmTable(
                keyPrefix: 'mm-release-artifacts',
                shrinkWrap: true,
                rowHeight: 36,
                columns: const [
                  MmColumn('', width: 96),
                  MmColumn('이름', flex: 3),
                  MmColumn('크기', width: 80, alignEnd: true),
                  MmColumn('해시', width: 170, hideBelow: 560),
                  MmColumn('', width: 84),
                ],
                rowCount: (built ?? plan.planned).length,
                cells: (index) {
                  final artifact = (built ?? plan.planned)[index];
                  return [
                    mmText(artifact.label),
                    mmText(artifact.name ?? '—', style: mmMonoStyle),
                    mmText(artifact.size ?? '—'),
                    mmText(artifact.hash ?? '—', style: mmMonoStyle),
                    mmFit(
                      MmBadge(
                        artifact.state.$1,
                        label: artifact.state.$2,
                        small: true,
                      ),
                    ),
                  ];
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
