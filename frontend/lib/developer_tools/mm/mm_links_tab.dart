// ④ 게임 폴더 연결(MM2, 시안 MM-Install-Links · MM-Install-Links-Missing). 지금 자산 매핑 탭(M2)을 새 모양으로 옮겼다.
//
// - 실제 모드(MMB, 사용자 결정 2026-11-13 2): 위 칸 = `installations.links.get`의 설치 폴더 · 진행 + 지금 `asset_map.check` 점검 줄
//   (범위 · 다시 읽기) 그대로. 아래 칸은 "연결 목록(서버) | 구조 점검(asset_map)" 전환이고 서버 목록이 기본이다. 서버 목록은
//   검색 · 필터 · 분류 · total을 서버 facet 그대로 그리고 `더 보기`로 한 페이지씩 이어 붙인다(행 key = wire `id`). 지금 기능
//   (`asset_map.list` · `asset_map.check` 호출 · 인자 · 결과 필드 · 필터 · 기존 key)은 구조 점검 쪽에 그대로 있다.
// - Mock 미리보기: 같은 꼴의 예시(정상 · 설치 폴더 못 찾음 · 일부 실패 — 탭 안에서 고른다, 사용자 결정 2). facet · 페이지는 Mock 안에서 센다.
// - 쓰기(폴더 바꾸기 · 보충 팩에 넣기 · 경로 직접 지정)는 모든 모드에서 꺼져 있다(파일 쓰기 0). 게임 파일은 읽기만 한다.
part of '../metadata_manager_page.dart';

/// 자산 표 필터(실제 모드, 지금 그대로).
enum _AssetFilter { missing, manual }

/// 실제 모드 아래 칸 전환.
enum _LinksView {
  server('연결 목록 (서버)'),
  structure('구조 점검 (asset_map)');

  const _LinksView(this.label);

  final String label;
}

const _readOnlyNotice = '읽기 전용 접근입니다 — 게임 파일을 바꾸거나 옮기지 않습니다.';

class _AssetsTab extends StatefulWidget {
  const _AssetsTab({
    super.key,
    required this.service,
    required this.preview,
    required this.revision,
  });

  final MetadataManagerService service;
  final MetadataPreviewSource preview;
  final int revision;

  @override
  State<_AssetsTab> createState() => _AssetsTabState();
}

class _AssetsTabState extends State<_AssetsTab>
    with _MmServerList<_AssetsTab, MmInstallLinks> {
  _Load<AssetMapList> _list = const _Load.loading();
  _Load<AssetCheck> _check = const _Load.loading();
  AssetCheckScope _scope = AssetCheckScope.all;
  final Set<_AssetFilter> _filters = {};
  int _listGeneration = 0;
  int _checkGeneration = 0;

  /// 실제 모드에서 고른 행(역할|경로).
  String? _selectedAsset;

  // 서버 목록(MMB).
  final _search = TextEditingController();
  final Set<String> _linkFilters = {};
  final Set<String> _linkCategories = {};

  /// 고른 행(wire `id`).
  String? _selectedLink;
  _LinksView _view = _LinksView.server;

  MmListQuery get _linkQuery {
    final first = serverPages.firstOrNull;
    return MmListQuery(
      query: _search.text,
      filterIds: _mmOrderedIds(_linkFilters, first?.filters ?? const []),
      categoryIds: _mmOrderedIds(
        _linkCategories,
        first?.categories ?? const [],
      ),
    );
  }

  @override
  Future<MmRead<MmInstallLinks>?> readServerPage(String? cursor) =>
      widget.preview.installLinkPage(_linkQuery, cursor: cursor);

  @override
  String? serverNextCursor(MmInstallLinks page) => page.nextCursor;

  @override
  void initState() {
    super.initState();
    _loadList();
    _loadCheck();
    serverRestart();
  }

  @override
  void didUpdateWidget(_AssetsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.service, widget.service)) {
      _loadList();
      _loadCheck();
    }
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      serverRestart();
    }
  }

  @override
  void dispose() {
    serverDispose();
    _listGeneration += 1;
    _checkGeneration += 1;
    _search.dispose();
    super.dispose();
  }

  /// 조건을 바꾸고 처음부터 읽는다(앞 요청 결과는 버린다).
  void _change(VoidCallback change) => setState(() {
    change();
    _selectedLink = null;
    serverRestart();
  });

  /// 읽은 페이지의 행(순서 그대로 — 화면이 다시 거르거나 정렬하지 않는다).
  List<MmLinkRow> get _serverRows => [
    for (final page in serverPages) ...page.rows,
  ];

  void _loadList() {
    final generation = ++_listGeneration;
    _list = const _Load.loading();
    widget.service.assetMapList().then(
      (value) {
        if (!mounted || generation != _listGeneration) return;
        setState(() => _list = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _listGeneration) return;
        setState(() => _list = _Load.error(error));
      },
    );
  }

  void _loadCheck() {
    final generation = ++_checkGeneration;
    _check = const _Load.loading();
    widget.service
        .assetMapCheck(_scope)
        .then(
          (value) {
            if (!mounted || generation != _checkGeneration) return;
            setState(() => _check = _Load.value(value));
          },
          onError: (Object error) {
            if (!mounted || generation != _checkGeneration) return;
            setState(() => _check = _Load.error(error));
          },
        );
  }

  void _reload() => setState(() {
    _loadList();
    _loadCheck();
  });

  /// "점검 실행"(실제 모드): 지금 범위로 `asset_map.check`를 다시 읽는다.
  void _runCheck() => setState(_loadCheck);

  static String _identity(AssetRole role, String path) =>
      '${role.name}|${path.toLowerCase()}';

  @override
  Widget build(BuildContext context) {
    final links = serverPages.firstOrNull;
    final real = !widget.preview.isPreview;
    // Mock: 첫 페이지 전에는 지금처럼 탭 전체가 읽는 중 · 실패.
    if (!real && links == null && !serverPending) {
      final error = serverError;
      if (error != null) {
        return Align(
          alignment: Alignment.topLeft,
          child: _mmListFailure(
            error,
            keyPrefix: 'mm-links',
            onRetry: () => setState(serverRestart),
          ),
        );
      }
      if (serverRead == null) {
        return const Align(
          alignment: Alignment.topCenter,
          child: LinearProgressIndicator(minHeight: 2),
        );
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final detailWidth = _paneWidth(width, 0.29, 340, 644);
        final structure = _panes([
          _Pane(_realResults()),
          _Pane(_realDetail(), width: detailWidth),
        ]);
        final Widget lower;
        if (serverPending) {
          lower = structure;
        } else if (!real) {
          lower = _serverLower(links, width, detailWidth);
        } else {
          lower = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SkewSegmented<_LinksView>(
                  key: const ValueKey('mm-links-view'),
                  height: 30,
                  fontSize: AppType.bodySmallSize,
                  horizontalPadding: 12,
                  segments: [
                    for (final view in _LinksView.values)
                      SkewSegment(value: view, label: view.label),
                  ],
                  selected: _view,
                  onChanged: (view) => setState(() => _view = view),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _view == _LinksView.structure
                    ? structure
                    : _serverLower(links, width, detailWidth),
              ),
            ],
          );
        }
        return Column(
          key: const ValueKey('mm-links'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _topSection(links),
            const SizedBox(height: 16),
            Expanded(child: lower),
          ],
        );
      },
    );
  }

  /// 서버 목록 아래 칸(설치 폴더 못 찾음 · 일부 실패 · 결과 + 고른 항목).
  Widget _serverLower(MmInstallLinks? links, double width, double detailWidth) {
    if (links?.folderSearch case final search?) {
      return _folderMissing(links!, search);
    }
    if (links?.failures case final failures?) {
      return _panes([
        _Pane(_partialFailure(failures)),
        _Pane(_previewResults(links), width: width * 0.42),
      ]);
    }
    return _panes([
      _Pane(_previewResults(links)),
      _Pane(_previewDetail(links), width: detailWidth),
    ]);
  }

  // --- 위: 설치 폴더 · 점검 실행 ----------------------------------------------------

  /// [noteSlot]이면 꼬리표 자리를 늘 둔다(MMP1 #12 — 한 줄에만 꼬리표가 있어도 두 경로 칸의 오른쪽 끝이 맞게).
  Widget _folderRow(
    MmInstallFolder? folder,
    String label,
    String key, {
    required bool noteSlot,
  }) {
    final found = folder?.found ?? MmFound.unknown;
    final path = folder?.path;
    final note = folder?.note;
    return Padding(
      key: ValueKey('mm-links-folder-$key'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: mmText(
              folder?.label ?? label,
              style: mmCapStyle.copyWith(fontSize: AppType.bodySmallSize),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: MmColors.field,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: const Color.fromRGBO(113, 199, 244, 0.25),
                ),
              ),
              child: path == null
                  ? mmText(
                      folder == null ? '— · 설치 폴더 설정값은 백엔드 준비 전' : '—',
                      style: mmMutedStyle,
                    )
                  : mmText(path, style: mmMonoStyle),
            ),
          ),
          const SizedBox(width: 10),
          switch (found) {
            MmFound.found => const MmBadge(
              MmBadgeKind.ok,
              label: '찾음',
              small: true,
            ),
            MmFound.missing => const MmBadge(
              MmBadgeKind.blocked,
              label: '못 찾음',
              small: true,
            ),
            MmFound.unknown => const MmBadge(
              MmBadgeKind.unknown,
              label: '—',
              small: true,
            ),
          },
          const SizedBox(width: 10),
          mmGuardedButton(
            key: ValueKey('mm-links-change-$key'),
            label: '폴더 바꾸기',
            onPressed: null,
            reason: widget.preview.isPreview
                ? 'Mock 미리보기에서는 폴더를 고르지 않습니다(파일 쓰기 0). 설치 폴더 설정은 XB 계약 뒤에 켭니다.'
                : '${_mmWriteOff(context, MmWriteCapability.installationsEdit)} 설치 폴더는 읽기 전용 설정값입니다.',
          ),
          if (noteSlot) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 132,
              child: Align(
                alignment: Alignment.centerLeft,
                child: note == null ? null : MmTag(note, tone: MmTagTone.pink),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _topSection(MmInstallLinks? links) {
    final source = widget.preview;
    final folders = links?.folders ?? const <MmInstallFolder>[];
    MmInstallFolder? folder(int index) =>
        index < folders.length ? folders[index] : null;
    final noteSlot = folders.any((folder) => folder.note != null);
    return MmSection(
      key: const ValueKey('mm-links-top'),
      title: '게임 폴더 연결 점검',
      subtitle: '플래너 그림 경로 ↔ 주소 키 ↔ 번들 파일 ↔ 텍스처 · 게임 파일은 읽기만 합니다',
      trailing: [
        mmInfo('읽기 전용', [
          '점검은 설치 폴더의 카탈로그와 번들 머리만 읽습니다. 게임 파일을 바꾸거나 옮기지 않으며, 복호화 키가 필요한 파일은 열지 않습니다.',
        ], title: '읽기 전용'),
        if (source is MockMetadataPreviewSource)
          SkewSegmented<MmLinksScene>(
            key: const ValueKey('mm-links-scene'),
            height: 28,
            fontSize: AppType.bodySmallSize,
            horizontalPadding: 10,
            segments: [
              for (final scene in MmLinksScene.values)
                SkewSegment(value: scene, label: scene.label),
            ],
            selected: source.linksScene,
            onChanged: (scene) => source.linksScene = scene,
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _folderRow(folder(0), 'Steam (KR) 설치', 'steam', noteSlot: noteSlot),
          _folderRow(folder(1), 'JP 설치', 'jp', noteSlot: noteSlot),
          // 서버가 설치 폴더를 더 주면 그대로 잇는다(자리 2개로 자르지 않는다).
          for (var index = 2; index < folders.length; index++)
            _folderRow(
              folder(index),
              folders[index].label,
              'folder-$index',
              noteSlot: noteSlot,
            ),
          if (links != null) _previewRun(links.run),
          // 실제 모드: 지금 asset_map 점검 줄(범위 · 다시 읽기)을 그대로 둔다.
          if (links == null || !widget.preview.isPreview) ...[
            if (links != null) const SizedBox(height: 10),
            _realRun(),
          ],
          const SizedBox(height: 6),
          mmText(
            _readOnlyNotice,
            key: const ValueKey('mm-links-readonly'),
            style: mmMutedStyle,
          ),
        ],
      ),
    );
  }

  Widget _realRun() {
    final check = _check;
    final value = check.value;
    final String text;
    if (check.loading) {
      text = '읽는 중 · asset_map.check';
    } else if (value != null) {
      text =
          '완료 · ${value.rows.length}행 · 구조 · 로컬 파일만 확인(local_structure_only) · 실물 점검은 M4';
    } else {
      text = '읽지 못함';
    }
    return Row(
      children: [
        MmButton(
          key: const ValueKey('mm-links-run'),
          label: '점검 실행',
          icon: Icons.play_arrow_rounded,
          height: 40,
          variant: TonalButtonVariant.primary,
          onPressed: check.loading ? null : _runCheck,
        ),
        const SizedBox(width: 12),
        SkewSegmented<AssetCheckScope>(
          key: const ValueKey('metadata-manager-assets-scope'),
          height: 30,
          fontSize: AppType.bodySmallSize,
          segments: const [
            SkewSegment(value: AssetCheckScope.all, label: '전체'),
            SkewSegment(value: AssetCheckScope.ui, label: 'UI'),
            SkewSegment(value: AssetCheckScope.recognition, label: '인식'),
          ],
          selected: _scope,
          onChanged: (scope) => setState(() {
            _scope = scope;
            _loadCheck();
          }),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              mmText(
                text,
                key: const ValueKey('mm-links-progress'),
                style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
              ),
              const SizedBox(height: 6),
              check.loading
                  ? const LinearProgressIndicator(minHeight: 2)
                  : MmProgressBar(
                      progress: value == null ? 0 : 1,
                      color: AppColors.success,
                    ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        MmButton(
          key: const ValueKey('metadata-manager-assets-reload'),
          label: '다시 읽기',
          icon: Icons.refresh,
          onPressed: _reload,
        ),
      ],
    );
  }

  /// 서버(또는 Mock) 진행 줄. 실제 모드는 실행 단추 없이 상태만(점검 실행은 아래 asset_map 줄 — 쓰기 · probe 0).
  Widget _previewRun(MmLinkRun run) {
    final real = !widget.preview.isPreview;
    final cannotStart = run.kind == MmBadgeKind.blocked;
    final progress = run.progress;
    return Row(
      key: real ? const ValueKey('mm-links-server-run') : null,
      children: [
        if (!real) ...[
          mmGuardedButton(
            key: const ValueKey('mm-links-run'),
            label: '점검 실행',
            icon: Icons.play_arrow_rounded,
            height: 40,
            variant: TonalButtonVariant.primary,
            onPressed: cannotStart ? null : () => setState(serverRestart),
            reason: '설치 폴더를 못 찾아 점검을 시작할 수 없습니다.',
          ),
          const SizedBox(width: 12),
        ] else ...[
          SizedBox(width: 120, child: mmText('서버 점검 기록', style: mmCapStyle)),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _mmStatusBadge((run.kind, run.label), maxWidth: 240),
                  const SizedBox(width: 10),
                  Expanded(
                    child: mmText(
                      run.text,
                      key: ValueKey(
                        real ? 'mm-links-server-progress' : 'mm-links-progress',
                      ),
                      style: mmMutedStyle.copyWith(
                        fontSize: AppType.popoverBodySize,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // 진행을 모르면(실행 안 함) 막대를 0으로 그리지 않는다.
              if (progress == null)
                mmText(
                  '진행 — · 실행하지 않았습니다',
                  key: const ValueKey('mm-links-progress-unknown'),
                  style: mmMutedStyle,
                )
              else
                MmProgressBar(
                  progress: progress,
                  failed: run.failed ?? 0,
                  color: progress >= 1 ? AppColors.success : AppColors.primary,
                ),
              if (run.counts.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    for (final (kind, label) in run.counts) ...[
                      Flexible(
                        child: mmText(
                          label,
                          style: mmMutedStyle.copyWith(color: kind.foreground),
                        ),
                      ),
                      const SizedBox(width: 14),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // --- 실제 모드 결과(지금 기능 그대로) ---------------------------------------------------

  Widget _realResults() {
    final check = _check;
    final list = _list;
    final mapByIdentity = <String, AssetMapEntry>{
      for (final entry in list.value?.assets ?? const <AssetMapEntry>[])
        _identity(entry.role, entry.plannerPath): entry,
    };
    final rows = check.value?.rows ?? const <AssetCheckRow>[];
    final missingCount = rows
        .where((row) => row.localFile == AssetLocalFile.missing)
        .length;
    final manualCount = rows
        .where((row) => row.mapping == AssetMappingSource.manual)
        .length;
    final visible = [
      for (final row in rows)
        if ((!_filters.contains(_AssetFilter.missing) ||
                row.localFile == AssetLocalFile.missing) &&
            (!_filters.contains(_AssetFilter.manual) ||
                row.mapping == AssetMappingSource.manual))
          row,
    ];
    final Widget table;
    if (check.loading) {
      table = const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    } else if (check.error case final error?) {
      table = Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('metadata-manager-assets-error'),
          emptyChip: '빈 상태',
          onRetry: _reload,
        ),
      );
    } else {
      final selected = _selectedAsset;
      table = MmTable(
        keyPrefix: 'metadata-manager-assets-table',
        rowHeight: 34,
        columns: const [
          MmColumn('플래너 그림 경로', flex: 5),
          MmColumn('역할', width: 64, hideBelow: 800),
          MmColumn('매핑', width: 80),
          MmColumn('로컬 파일', width: 104),
          MmColumn('주소 키', flex: 3),
          MmColumn('번들 파일', flex: 3, hideBelow: 900),
          MmColumn('텍스처 이름', flex: 2, hideBelow: 1000),
          MmColumn('판정', width: 132),
        ],
        rowCount: visible.length,
        rowKey: (index) => ValueKey(
          'metadata-manager-asset-${visible[index].role.name}-${visible[index].plannerPath}',
        ),
        toneOf: (index) {
          final row = visible[index];
          if (_identity(row.role, row.plannerPath) == selected) {
            return MmRowTone.selected;
          }
          return row.localFile == AssetLocalFile.missing
              ? MmRowTone.blocked
              : MmRowTone.normal;
        },
        onTap: (index) => setState(
          () => _selectedAsset = _identity(
            visible[index].role,
            visible[index].plannerPath,
          ),
        ),
        cells: (index) {
          final row = visible[index];
          final entry = mapByIdentity[_identity(row.role, row.plannerPath)];
          return [
            mmText(row.plannerPath, style: mmMonoStyle),
            MmTag(row.role == AssetRole.ui ? 'UI' : '인식'),
            row.mapping == AssetMappingSource.manual
                ? const MmBadge(MmBadgeKind.manual, label: '수동', small: true)
                : const MmTag('catalog', tone: MmTagTone.gray),
            row.localFile == AssetLocalFile.missing
                ? const MmBadge(
                    MmBadgeKind.blocked,
                    label: '로컬 누락',
                    small: true,
                  )
                : const MmBadge(MmBadgeKind.ok, label: '로컬 있음', small: true),
            mmText(entry?.addressKey ?? '—', style: mmMonoStyle),
            mmText(entry?.bundle ?? '—', style: mmMonoStyle),
            mmText(entry?.textureName ?? '—', style: mmMonoStyle),
            // M1: physical_state = not_verified(실물 검증은 M4).
            mmFit(
              const MmBadge(
                MmBadgeKind.unknown,
                label: '실물 확인 안 됨',
                small: true,
              ),
            ),
          ];
        },
        empty: const Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              '표시할 자산이 없습니다.',
              key: ValueKey('metadata-manager-assets-empty'),
              style: mmMutedStyle,
            ),
          ),
        ),
      );
    }
    return MmSection(
      key: const ValueKey('mm-links-results'),
      title: '연결 결과',
      subtitle: 'asset-map 구조 · 로컬 파일 점검(local_structure_only)',
      badges: [
        if (rows.isNotEmpty && missingCount > 0)
          MmBadge(MmBadgeKind.blocked, label: '로컬 누락', count: missingCount),
        if (manualCount > 0)
          MmBadge(MmBadgeKind.manual, label: '수동', count: manualCount),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Notice(
            key: ValueKey('metadata-manager-assets-m4-note'),
            chip: '실물 검증 아님(M4 필요)',
            message:
                'M1 검사는 asset-map 구조와 로컬 파일이 있는지만 봅니다(local_structure_only). 주소 키 · 번들 · 텍스처가 지금 게임 파일과 맞는지는 M4 검증기가 확인합니다.',
          ),
          Row(
            key: const ValueKey('mm-links-impact'),
            children: [
              const MmPendingBadge(small: true),
              const SizedBox(width: 8),
              Expanded(
                child: mmText(
                  '첫 실행 추출 목록에 주는 영향 — 판정 8종(M4)이 있어야 셉니다',
                  style: mmMutedStyle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (list.error case final error?)
            _failure(
              error,
              key: const ValueKey('metadata-manager-asset-list-error'),
              emptyChip: '빈 상태',
              onRetry: _reload,
            )
          else if (list.value case final value?)
            mmText(
              'asset-map v1 · M0 초안 · 매핑 ${value.assets.length}개(M0_mapping_draft; physical_not_verified)',
              key: const ValueKey('metadata-manager-asset-list-summary'),
              style: mmMutedStyle,
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SkewToggleChip(
                key: const ValueKey('metadata-manager-filter-missing'),
                label: '누락',
                count: missingCount,
                selected: _filters.contains(_AssetFilter.missing),
                onChanged: (on) => setState(
                  () => on
                      ? _filters.add(_AssetFilter.missing)
                      : _filters.remove(_AssetFilter.missing),
                ),
              ),
              SkewToggleChip(
                key: const ValueKey('metadata-manager-filter-manual'),
                label: '수동',
                count: manualCount,
                selected: _filters.contains(_AssetFilter.manual),
                onChanged: (on) => setState(
                  () => on
                      ? _filters.add(_AssetFilter.manual)
                      : _filters.remove(_AssetFilter.manual),
                ),
              ),
              // 이름 변경 · 해시 변경은 M4 실물 검증의 판정(bundle-renamed · bundle-hash-changed)이다.
              const Tooltip(
                message: 'M4 실물 검증이 있어야 판정할 수 있습니다.',
                child: SkewToggleChip(
                  key: ValueKey('metadata-manager-filter-renamed'),
                  label: '이름 변경 · M4 필요',
                  selected: false,
                  onChanged: null,
                ),
              ),
              const Tooltip(
                message: 'M4 실물 검증이 있어야 판정할 수 있습니다.',
                child: SkewToggleChip(
                  key: ValueKey('metadata-manager-filter-hash'),
                  label: '해시 변경 · M4 필요',
                  selected: false,
                  onChanged: null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          mmText(
            '${rows.length}개 중 ${visible.length}개 표시 · 로컬 누락 $missingCount · 수동 $manualCount',
            key: const ValueKey('metadata-manager-assets-count'),
            style: mmMutedStyle,
          ),
          const SizedBox(height: 8),
          Expanded(child: table),
        ],
      ),
    );
  }

  Widget _realDetail() {
    final selected = _selectedAsset;
    AssetCheckRow? row;
    for (final candidate in _check.value?.rows ?? const <AssetCheckRow>[]) {
      if (_identity(candidate.role, candidate.plannerPath) == selected) {
        row = candidate;
      }
    }
    AssetMapEntry? entry;
    for (final candidate in _list.value?.assets ?? const <AssetMapEntry>[]) {
      if (_identity(candidate.role, candidate.plannerPath) == selected) {
        entry = candidate;
      }
    }
    return MmSection(
      key: const ValueKey('mm-links-detail'),
      title: '고른 항목',
      subtitle: row == null ? null : '구조 점검 값 그대로',
      child: _ScrollBody(
        keyPrefix: 'mm-links-detail',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row == null)
              const MmEmptyTable(
                title: '표에서 항목을 고르세요',
                message: '고른 항목의 asset-map 값(주소 키 · 번들 · 텍스처 · 메모)이 여기 보입니다.',
              )
            else
              _factTile(key: const ValueKey('mm-links-detail-facts'), [
                MmFact('플래너 그림 경로', value: row.plannerPath, mono: true),
                MmFact(
                  '역할',
                  value: row.role == AssetRole.ui ? 'UI 자산' : '인식 템플릿',
                ),
                MmFact(
                  '매핑',
                  value: row.mapping == AssetMappingSource.manual
                      ? '수동'
                      : '카탈로그 역추적',
                ),
                MmFact(
                  '로컬 파일',
                  value: row.localFile == AssetLocalFile.missing ? '없음' : '있음',
                ),
                MmFact('주소 키', value: entry?.addressKey, mono: true),
                MmFact('번들 파일', value: entry?.bundle, mono: true),
                MmFact('텍스처 이름', value: entry?.textureName, mono: true),
                MmFact('클라이언트', value: entry?.clientKind.wire.toUpperCase()),
                MmFact('메모', value: entry?.note),
                const MmFact('판정', value: '— · M4 실물 검증 전'),
              ]),
            const MmCaption('첫 실행 추출 목록에 주는 영향'),
            const MmPendingState(what: '첫 실행 추출 목록 영향(판정 8종)'),
          ],
        ),
      ),
    );
  }

  // --- 서버 목록(MMB · Mock 같은 꼴) ---------------------------------------------------

  /// 목록 자리 안내(첫 읽기 중 · 실패 · unavailable). 표를 그릴 수 있으면 null.
  Widget? _serverNotice() {
    if (serverError case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _mmListFailure(
          error,
          keyPrefix: 'mm-links',
          onRetry: () => setState(serverRestart),
        ),
      );
    }
    final read = serverRead;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return _MmUnavailableState(reasons: read.reasons, keyName: 'links');
    }
    if (serverLoading || serverPages.isEmpty) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(
          key: ValueKey('mm-links-loading'),
          minHeight: 2,
        ),
      );
    }
    return null;
  }

  Widget _previewResults(MmInstallLinks? links) {
    final preview = widget.preview.isPreview;
    final rows = _serverRows;
    final notice = _serverNotice();
    final first = links;
    final last = serverLast;
    final selected = _selectedLink ?? rows.firstOrNull?.id;
    int countOf(MmVerdict verdict) =>
        rows.where((row) => row.status == mmVerdictStatus(verdict)).length;
    final blocked = rows
        .where((row) => row.status.$1 == MmBadgeKind.blocked)
        .length;
    return MmSection(
      key: const ValueKey('mm-links-results'),
      title: '연결 결과',
      subtitle: first?.scope,
      badges: [
        // Mock만: 예시 전체 한 페이지에서 센 배지(실제 모드는 서버 facet · total만 쓴다 — 행 수로 다시 세지 않는다).
        if (preview && blocked > 0)
          MmBadge(MmBadgeKind.blocked, label: '막힘', count: blocked),
        if (preview && countOf(MmVerdict.jpSupplement) > 0)
          MmBadge(
            MmBadgeKind.ok,
            label: 'JP 보충',
            count: countOf(MmVerdict.jpSupplement),
          ),
        if (preview && countOf(MmVerdict.manual) > 0)
          MmBadge(
            MmBadgeKind.manual,
            label: '수동',
            count: countOf(MmVerdict.manual),
          ),
        ..._mmPartialBadges(serverRead, key: 'links'),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (first != null) ...[
            MmTopIssue(
              key: const ValueKey('mm-links-impact'),
              kind: first.impact.$1,
              text: first.impact.$2,
            ),
            if (first.impactNote case final note?)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: mmText(note, style: mmMutedStyle),
              ),
          ],
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MmSearchField(
                key: const ValueKey('mm-links-search'),
                controller: _search,
                hint: '그림 경로 · 주소 키 검색',
                width: 220,
                maxLength: mmReadQueryMaxLength,
                onChanged: (_) => _change(() {}),
              ),
              ..._mmServerChips(
                keyPrefix: 'mm-links',
                filters: first?.filters ?? const [],
                categories: first?.categories ?? const [],
                selectedFilters: _linkFilters,
                selectedCategories: _linkCategories,
                total: last?.total,
                change: _change,
              ),
              mmInfo('번들 해시 바뀜이란', [
                '번들 해시는 카탈로그가 번들 파일마다 적어 두는 내용 지문입니다. 패치에서 그 번들이 다시 빌드되면 주소 키 · 텍스처 이름이 같아도 지문이 바뀝니다.',
                '추출: 주소 키로 찾으므로 새 파일을 그대로 뽑습니다 — 그림이 비지 않습니다.',
                "할 일: 이 그림으로 만든 인식 템플릿은 '다시 만들기 권장'으로 표시합니다.",
              ], width: 380),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child:
                notice ??
                MmTable(
                  keyPrefix: 'mm-links-table',
                  rowHeight: 34,
                  columns: const [
                    MmColumn('플래너 그림', flex: 3),
                    MmColumn('주소 키', flex: 3),
                    MmColumn('번들 파일', flex: 3, hideBelow: 760),
                    MmColumn('텍스처 이름', flex: 2, hideBelow: 960),
                    MmColumn('판정', width: 132),
                  ],
                  rowCount: rows.length,
                  rowKey: (index) => ValueKey('mm-links-row-${rows[index].id}'),
                  toneOf: (index) {
                    final row = rows[index];
                    if (row.id == selected) return MmRowTone.selected;
                    return switch (row.status.$1) {
                      MmBadgeKind.blocked => MmRowTone.blocked,
                      MmBadgeKind.warn => MmRowTone.warn,
                      _ => MmRowTone.normal,
                    };
                  },
                  onTap: (index) =>
                      setState(() => _selectedLink = rows[index].id),
                  cells: (index) {
                    final row = rows[index];
                    return [
                      mmText(row.label),
                      row.addressKey == null
                          ? mmText(row.addressNote ?? '—', style: mmMutedStyle)
                          : mmText(row.addressKey!, style: mmMonoStyle),
                      row.bundle == null
                          ? mmText(row.bundleNote ?? '—', style: mmMutedStyle)
                          : mmText(row.bundle!, style: mmMonoStyle),
                      mmText(row.texture ?? '—', style: mmMonoStyle),
                      mmFit(
                        MmBadge(
                          row.status.$1,
                          label: row.status.$2,
                          small: true,
                        ),
                      ),
                    ];
                  },
                  empty: const MmEmptyTable(
                    title: '조건에 맞는 항목이 없습니다',
                    kind: MmBadgeKind.ok,
                  ),
                ),
          ),
          const SizedBox(height: 6),
          _mmMoreFooter(
            keyPrefix: 'mm-links',
            shown: rows.length,
            total: last?.total,
            hasMore: serverHasMore,
            loading: serverMoreLoading,
            error: serverMoreError,
            onMore: serverMore,
            note: preview
                ? '정렬: 판정 (막힘 → 경고 → 보충 · 해시 → 수동 → 정상) · 수동 = 주소 키 대신 직접 지정한 경로'
                : '정렬: 서버 순서',
          ),
        ],
      ),
    );
  }

  Widget _previewDetail(MmInstallLinks? links) {
    final rows = _serverRows;
    final selectedId = _selectedLink ?? rows.firstOrNull?.id;
    MmLinkRow? row;
    for (final candidate in rows) {
      if (candidate.id == selectedId) row = candidate;
    }
    final actionReason = widget.preview.isPreview
        ? 'JP 보충 팩 · 수동 경로 지정은 저장 위치 · 형식이 XB 계약 전이라 꺼 두었습니다(Mock 미리보기도 쓰지 않음).'
        : _mmWriteOff(context, MmWriteCapability.installationsEdit);
    return MmSection(
      key: const ValueKey('mm-links-detail'),
      title: '고른 항목',
      subtitle: row?.detailNote ?? row?.meaning,
      child: _ScrollBody(
        keyPrefix: 'mm-links-detail',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row != null) ...[
              Row(
                children: [
                  MmPortrait(
                    width: 56,
                    height: 56,
                    radius: 6,
                    missing: row.status.$1 == MmBadgeKind.blocked,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        mmText(
                          row.label,
                          key: const ValueKey('mm-links-detail-name'),
                          style: mmStrongStyle.copyWith(
                            fontSize: AppType.titleSize,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _mmStatusBadge(row.status, maxWidth: 260),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _factTile(
                key: const ValueKey('mm-links-detail-facts'),
                row.facts,
              ),
              if (row.explanation case final explanation?) ...[
                const SizedBox(height: 10),
                Text(
                  explanation,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: mmMutedStyle.copyWith(
                    fontSize: AppType.popoverBodySize,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (row.status == mmVerdictStatus(MmVerdict.missingInKr))
                    mmGuardedButton(
                      key: const ValueKey('mm-links-supplement'),
                      label: 'JP 보충 팩에 넣기',
                      onPressed: null,
                      reason: actionReason,
                    ),
                  mmGuardedButton(
                    key: const ValueKey('mm-links-manual-path'),
                    label: '경로 직접 지정 (수동)',
                    onPressed: null,
                    reason: actionReason,
                  ),
                ],
              ),
            ] else
              const MmEmptyTable(title: '표에서 항목을 고르세요'),
            if (links != null) ...[
              const MmCaption('첫 실행 추출 목록에 주는 영향'),
              if (links.impactFacts.isEmpty)
                mmText(links.impact.$2, style: mmMutedStyle)
              else
                _factTile(links.impactFacts),
              if (links.supplementTitle case final title?) ...[
                MmCaption(title),
                _factTile(links.supplement),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _folderMissing(MmInstallLinks links, MmFolderSearch search) {
    const pickReason =
        'Mock 미리보기에서는 폴더를 고르지 않습니다(파일 쓰기 0). 설치 폴더 설정은 XB 계약 뒤에 켭니다.';
    return MmSection(
      key: const ValueKey('mm-links-missing'),
      title: '설치 폴더를 못 찾음',
      subtitle: 'Steam 경로가 비었을 때',
      badges: const [MmBadge(MmBadgeKind.blocked, label: '못 찾음')],
      child: LayoutBuilder(
        builder: (context, constraints) {
          final left = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MmTopIssue(kind: MmBadgeKind.blocked, text: search.headline),
              if (search.note case final note?)
                Text(
                  note,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: mmMutedStyle.copyWith(
                    fontSize: AppType.popoverBodySize,
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  mmGuardedButton(
                    key: const ValueKey('mm-links-pick-folder'),
                    label: '폴더 고르기',
                    onPressed: null,
                    reason: pickReason,
                    variant: TonalButtonVariant.primary,
                  ),
                  MmButton(
                    key: const ValueKey('mm-links-search-again'),
                    label: '다시 찾기',
                    onPressed: () => setState(serverRestart),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              MmTile(
                padding: const EdgeInsets.all(10),
                child: mmText(_readOnlyNotice, style: mmMutedStyle),
              ),
            ],
          );
          final right = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MmCaption('찾아본 곳'),
              _factTile(search.searched, labelWidth: 360),
              const MmCaption('다른 탭에 주는 영향'),
              _factTile(search.effects),
            ],
          );
          return _ScrollBody(
            keyPrefix: 'mm-links-missing',
            child: constraints.maxWidth >= 900
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: left),
                      const SizedBox(width: 18),
                      Expanded(child: right),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [left, const SizedBox(height: 12), right],
                  ),
          );
        },
      ),
    );
  }

  Widget _partialFailure(MmLinkFailures failures) {
    const controlReason = '미리보기 장면입니다 — 점검 멈춤 · 다시 · 계속은 M4 실행기가 붙은 뒤에 켭니다.';
    final failed = failures.failures
        .where((failure) => failure.kind == MmBadgeKind.blocked)
        .length;
    return MmSection(
      key: const ValueKey('mm-links-partial'),
      title: '점검 중 일부 실패',
      subtitle: '번들을 읽지 못했을 때',
      badges: [MmBadge(MmBadgeKind.warn, label: '실패', count: failed)],
      child: _ScrollBody(
        keyPrefix: 'mm-links-partial',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MmTopIssue(kind: MmBadgeKind.warn, text: failures.headline),
            Text(
              failures.note,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, label) in const [
                  ('mm-links-retry-failed', '실패만 다시'),
                  ('mm-links-failure-log', '실패 로그 열기'),
                  ('mm-links-continue', '끝까지 계속'),
                ])
                  mmGuardedButton(
                    key: ValueKey(key),
                    label: label,
                    onPressed: null,
                    reason: controlReason,
                  ),
              ],
            ),
            const MmCaption('실패 · 건너뜀'),
            MmTable(
              keyPrefix: 'mm-links-failures',
              shrinkWrap: true,
              rowHeight: 38,
              columns: const [
                MmColumn('', width: 96),
                MmColumn('번들 파일', flex: 6),
                MmColumn('이유', flex: 5, hideBelow: 520),
              ],
              rowCount: failures.failures.length,
              toneOf: (index) =>
                  failures.failures[index].kind == MmBadgeKind.blocked
                  ? MmRowTone.blocked
                  : MmRowTone.warn,
              cells: (index) {
                final failure = failures.failures[index];
                return [
                  mmFit(
                    MmBadge(failure.kind, label: failure.label, small: true),
                  ),
                  mmText(failure.bundle ?? '—', style: mmMonoStyle),
                  mmText(failure.reason),
                ];
              },
            ),
            const MmCaption('점검 로그'),
            MmLogBox(lines: _logLines(failures.log)),
            const SizedBox(height: 10),
            MmTile(
              padding: const EdgeInsets.all(10),
              child: mmText(_readOnlyNotice, style: mmMutedStyle),
            ),
          ],
        ),
      ),
    );
  }
}
