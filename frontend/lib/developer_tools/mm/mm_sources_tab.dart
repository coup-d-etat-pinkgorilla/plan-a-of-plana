// ⑦ 출처(MM2, 시안 MM-Sources-Update의 출처 절 — CF 결정: ⑦ · ⑧ 두 탭, 각 탭 전체 폭). 지금 저장소 탭(M2)을 새 모양으로 옮겼다.
//
// - 실제 모드: 지금 기능 그대로 — `store.status`(저장소 위치 · 연결 · lock 고정 버전 · extract · 빠진 kind) · `store.versions`(등록된 버전)
//   · `store.diff`(from · to, 기존 보고서 L1 · L2 · L3) 호출 · 인자 · 결과 표시 · 기존 key를 줄이지 않는다. 저장소 최신과 차이 · 키 상태 ·
//   검증 결과 · 생성 파일 일치는 기존 메서드에 없어 "백엔드 준비 전"이다(Dart가 "최신" · 통과를 새로 정하지 않는다).
// - Mock 미리보기: 임시 꼴 [MmSourcesOverview] 예시로 저장소 연결 · 자료 종류 · 검증 · 생성 파일 칸을 채운다. 등록된 버전 · 버전 차이는
//   기존 메서드 자리라 지금 Mock 그대로(저장소 미연결)다 — 예시를 섞지 않는다.
// - 실제 모드(MMA): 위 기존 칸은 그대로 두고, A `sources.get`으로 저장소 최신 · 복호화 키 있음(값 0) · 자료 종류 · 검증 결과 · 생성 파일
//   일치를 채운다(서버 null은 '—', 미검증은 서버 `status.text` 그대로, partial이면 "일부 확인 전" + 사유). 실제 경로는 받지 않는다.
// - 복호화 키는 어떤 모드에서도 값을 받지 않는다(가림 표시 "설정됨 / 없음"만).
part of '../metadata_manager_page.dart';

class _SourcesTab extends StatefulWidget {
  const _SourcesTab({
    super.key,
    required this.service,
    required this.preview,
    required this.revision,
  });

  final MetadataManagerService service;
  final MetadataPreviewSource preview;
  final int revision;

  @override
  State<_SourcesTab> createState() => _SourcesTabState();
}

class _SourcesTabState extends State<_SourcesTab>
    with _PreviewReader<_SourcesTab, MmRead<MmSourcesOverview>> {
  _Load<StoreStatus> _status = const _Load.loading();
  _Load<StoreVersions> _versions = const _Load.loading();
  _Load<StoreDiff>? _diff;
  StoreServer? _server;
  String? _fromId;
  String? _toId;

  /// 늦게 온 앞 요청의 응답이 새 결과를 덮지 않게 한다.
  int _loadGeneration = 0;
  int _diffGeneration = 0;

  @override
  Future<MmRead<MmSourcesOverview>?> readPreview() =>
      widget.preview.sourcesOverview();

  @override
  void initState() {
    super.initState();
    _load();
    loadPreview();
  }

  @override
  void didUpdateWidget(_SourcesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.service, widget.service)) {
      _diff = null;
      _diffGeneration += 1;
      _load();
    }
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      loadPreview(keep: true);
    }
  }

  void _load() {
    final generation = ++_loadGeneration;
    _status = const _Load.loading();
    _versions = const _Load.loading();
    widget.service.storeStatus().then(
      (value) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() => _status = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() => _status = _Load.error(error));
      },
    );
    widget.service.storeVersions().then(
      (value) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _versions = _Load.value(value);
          _pickDefaults(value);
        });
      },
      onError: (Object error) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() => _versions = _Load.error(error));
      },
    );
  }

  void _reload() => setState(() {
    _diff = null;
    _diffGeneration += 1;
    _load();
  });

  /// 비교 대상을 바꿨다: 읽던 · 읽은 결과를 버린다.
  void _clearDiff() {
    _diff = null;
    _diffGeneration += 1;
  }

  List<StoreVersion> _versionsOf(StoreVersions versions, StoreServer server) =>
      [
        for (final version in versions.versions)
          if (version.server == server) version,
      ];

  /// 기본 비교: 버전이 둘 이상인 첫 서버의 고정 버전(없으면 첫 버전) → 마지막 다른 버전.
  void _pickDefaults(StoreVersions versions) {
    for (final server in StoreServer.values) {
      final list = _versionsOf(versions, server);
      if (list.length < 2) continue;
      final from = list.firstWhere(
        (version) => version.pinned,
        orElse: () => list.first,
      );
      final to = list.lastWhere(
        (version) => version.versionId != from.versionId,
      );
      _server = server;
      _fromId = from.versionId;
      _toId = to.versionId;
      return;
    }
    _server = null;
    _fromId = null;
    _toId = null;
  }

  void _readDiff() {
    final server = _server;
    final fromId = _fromId;
    final toId = _toId;
    if (server == null || fromId == null || toId == null) return;
    final generation = ++_diffGeneration;
    setState(() => _diff = const _Load.loading());
    widget.service
        .storeDiff(
          StoreVersionRef(server: server, versionId: fromId),
          StoreVersionRef(server: server, versionId: toId),
        )
        .then(
          (value) {
            if (!mounted || generation != _diffGeneration) return;
            setState(() => _diff = _Load.value(value));
          },
          onError: (Object error) {
            if (!mounted || generation != _diffGeneration) return;
            setState(() => _diff = _Load.error(error));
          },
        );
  }

  /// A `sources.get`이 unavailable이면 사유 빈 상태, 아직 없으면 "백엔드 준비 전".
  Widget _aEmpty(MmRead<MmSourcesOverview>? read, String what, String key) {
    if (read != null && read.data == null) {
      return _MmUnavailableState(reasons: read.reasons, keyName: key);
    }
    if (preview.error case final error?) {
      return _failure(
        error,
        key: ValueKey('mm-sources-$key-error'),
        emptyChip: '읽지 않음',
        onRetry: () => loadPreview(),
      );
    }
    return MmPendingState(what: what);
  }

  @override
  Widget build(BuildContext context) {
    final read = preview.value;
    final data = read?.data;
    // Mock 미리보기만 예시 칸으로 바꾼다. 실제 모드는 기존 칸 + A 자료.
    final overview = widget.preview.isPreview ? data : null;
    final real = widget.preview.isPreview ? null : data;
    final checkedVersion = overview?.checkedVersion;
    final realChecked = real?.checkedVersion;
    final left = <Widget>[
      MmSection(
        key: const ValueKey('mm-sources-store'),
        title: '⑦ 출처',
        subtitle: '공유 저장소 · 잠금 고정 · 키 값은 표시하지 않음',
        badges: [
          if (overview != null)
            MmSourceChip(
              MmStoreSource('ba-client-data', overview.lockVersion ?? '—'),
            ),
          if (!widget.preview.isPreview)
            ..._mmPartialBadges(read, key: 'sources'),
        ],
        trailing: [
          MmButton(
            key: const ValueKey('metadata-manager-sources-reload'),
            label: '다시 읽기',
            icon: Icons.refresh,
            onPressed: _reload,
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MmCaption('저장소 연결'),
            ...(overview == null
                ? _statusSection(real)
                : [_previewStore(overview)]),
          ],
        ),
      ),
      const SizedBox(height: 16),
      MmSection(
        key: const ValueKey('mm-sources-kinds'),
        title: '자료 종류',
        subtitle: overview == null ? 'lock의 extract(kind)' : 'kind · 잠금 · 최신',
        badges: [
          if (!widget.preview.isPreview)
            ..._mmPartialBadges(read, key: 'sources-kinds'),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: overview == null
              ? [
                  ..._extractsSection(),
                  const MmCaption('자료 종류 (sources.get)'),
                  if (real == null)
                    _aEmpty(read, '자료 종류 · 잠금 · 최신', 'kinds')
                  else if (real.kinds.isEmpty)
                    const Text(
                      '서버가 알려 준 자료 종류가 없습니다(sources.get).',
                      key: ValueKey('mm-sources-kinds-empty'),
                      style: mmMutedStyle,
                    )
                  else
                    _previewKinds(real),
                ]
              : [_previewKinds(overview)],
        ),
      ),
      const SizedBox(height: 16),
      MmSection(
        key: const ValueKey('mm-sources-checks'),
        title: switch ((overview, real)) {
          (MmSourcesOverview(), _) => '검증 결과 · ${checkedVersion ?? '—'}',
          (null, MmSourcesOverview()) when realChecked != null =>
            '검증 결과 · snapshot ${_shortHash(realChecked)}',
          _ => '검증 결과',
        },
        badges: [
          if (!widget.preview.isPreview)
            ..._mmPartialBadges(read, key: 'sources-checks'),
        ],
        child: switch ((overview, real)) {
          (final MmSourcesOverview overview, _) => _factTile(
            overview.checks,
            labelWidth: 320,
          ),
          (null, final MmSourcesOverview real) => _factTile(
            real.checks,
            key: const ValueKey('mm-sources-checks-real'),
            labelWidth: 320,
          ),
          _ => _aEmpty(
            read,
            '저장소 검증 결과(스키마 · 참조 무결성 · 중복 id · 출처 기록)',
            'checks',
          ),
        },
      ),
      const SizedBox(height: 16),
      MmSection(
        key: const ValueKey('mm-sources-generated'),
        title: '생성 파일 일치',
        badges: [
          if (!widget.preview.isPreview)
            ..._mmPartialBadges(read, key: 'sources-generated'),
        ],
        child: overview == null
            ? real == null
                  ? _aEmpty(read, '생성 파일 일치(재생성과 비교)', 'generated')
                  : _factTile(
                      real.generated,
                      key: const ValueKey('mm-sources-generated-real'),
                    )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _factTile(overview.generated),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: mmGuardedButton(
                      key: const ValueKey('mm-sources-regenerate'),
                      label: '다시 만들기',
                      onPressed: null,
                      reason: '생성 파일 다시 만들기는 ⑧ 업데이트의 6단계(앱 데이터 동기화)에서 합니다.',
                    ),
                  ),
                ],
              ),
      ),
    ];
    final right = <Widget>[
      MmSection(
        key: const ValueKey('mm-sources-versions'),
        title: '등록된 버전',
        subtitle: 'store.versions · manifest만 확인',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (overview != null) _existingNote(),
            ..._versionsSection(),
          ],
        ),
      ),
      const SizedBox(height: 16),
      MmSection(
        key: const ValueKey('mm-sources-diff'),
        title: '버전 차이 (기존 보고서)',
        subtitle: 'store.diff · 새로 비교하지 않음',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _diffSection(),
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 1500) {
          return SingleChildScrollView(
            key: const ValueKey('metadata-manager-sources'),
            padding: const EdgeInsets.only(right: 12, bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [...left, const SizedBox(height: 16), ...right],
            ),
          );
        }
        return Row(
          key: const ValueKey('metadata-manager-sources'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 9,
              child: SingleChildScrollView(
                key: const ValueKey('mm-sources-left'),
                padding: const EdgeInsets.only(right: 8, bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: left,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 13,
              child: SingleChildScrollView(
                key: const ValueKey('mm-sources-right'),
                padding: const EdgeInsets.only(right: 8, bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: right,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Mock 미리보기에서 기존 메서드 자리를 알린다.
  Widget _existingNote() => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: mmText(
      '기존 메서드 자리 — Mock 미리보기는 이 칸에 예시를 섞지 않습니다(지금 Mock 그대로)',
      key: const ValueKey('mm-sources-existing-note'),
      style: mmMutedStyle,
    ),
  );

  // --- 저장소 연결 ---------------------------------------------------------------

  Widget _previewStore(MmSourcesOverview overview) => MmTile(
    key: const ValueKey('mm-sources-store-preview'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FactRow(
          MmFact(
            '저장소 위치',
            value: overview.storeRoot,
            mono: true,
            badge: (MmBadgeKind.ok, '연결됨'),
          ),
        ),
        const _FactRow(
          MmFact(
            '잠금 파일',
            value: 'ba-data.lock',
            mono: true,
            source: MmGeneratedSource(),
          ),
        ),
        _FactRow(MmFact('고정 버전', value: overview.lockVersion, mono: true)),
        _FactRow(
          MmFact(
            '저장소 최신',
            value: overview.latestVersion,
            mono: true,
            badge: overview.behind,
          ),
        ),
        MmKeyValueRow(
          label: '복호화 키',
          value: MmMasked(present: overview.keyPresent ?? false),
        ),
        const _FactRow(
          MmFact('키를 쓰는 곳', value: '추출 단계 (저장소 쪽 도구) · 이 창은 키를 읽지 않음'),
        ),
      ],
    ),
  );

  /// 저장소 최신 · 복호화 키 줄: 실제 모드는 A `sources.get` 값(모르면 '—' · "확인되지 않음"), 없으면 "백엔드 준비 전".
  List<Widget> _sourcesRows(MmSourcesOverview? real) {
    if (real == null) {
      return const [
        MmKeyValueRow(
          label: '저장소 최신',
          value: Text('—', style: mmMutedStyle),
          trailing: MmPendingBadge(small: true),
        ),
        MmKeyValueRow(
          label: '복호화 키',
          value: Text('— · 키 상태는 값 없이도 아직 읽지 않음', style: mmMutedStyle),
          trailing: MmPendingBadge(small: true),
        ),
      ];
    }
    final latest = real.latestVersion;
    final behind = real.behind;
    final keyPresent = real.keyPresent;
    return [
      MmKeyValueRow(
        key: const ValueKey('mm-sources-latest'),
        label: '저장소 최신',
        value: latest == null
            ? const Text('— · 확인되지 않음', style: mmMutedStyle)
            : mmText(latest, style: mmMonoStyle),
        trailing: behind == null
            ? null
            : MmBadge(behind.$1, label: behind.$2, small: true),
      ),
      MmKeyValueRow(
        key: const ValueKey('mm-sources-key'),
        label: '복호화 키',
        value: keyPresent == null
            ? const Text('— · 확인되지 않음(값은 받지 않음)', style: mmMutedStyle)
            : MmMasked(present: keyPresent),
      ),
    ];
  }

  List<Widget> _statusSection(MmSourcesOverview? real) {
    final status = _status;
    if (status.loading) return const [LinearProgressIndicator(minHeight: 2)];
    if (status.error case final error?) {
      return [
        _failure(
          error,
          key: const ValueKey('metadata-manager-status-error'),
          emptyChip: '저장소 미연결',
          onRetry: _reload,
        ),
      ];
    }
    final value = status.value!;
    return [
      if (value.connected)
        const _Notice(
          key: ValueKey('metadata-manager-store-connected'),
          chip: '저장소 연결됨',
          tone: AppTones.ok,
          message: '공용 클라이언트 자료 저장소를 찾았습니다. 해시는 다시 계산하지 않았습니다(not_verified).',
        )
      else
        const _Notice(
          key: ValueKey('metadata-manager-store-disconnected'),
          chip: '저장소 미연결',
          message:
              '저장소 폴더를 찾지 못했습니다. 기존 기능은 그대로 동작합니다. 아래 고정 버전은 ba-data.lock에서 읽은 값입니다.',
        ),
      const SizedBox(height: 8),
      MmTile(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MmKeyValueRow(
              label: '저장소 위치',
              value: SelectableText(
                value.storeRoot,
                maxLines: 1,
                style: mmMonoStyle,
              ),
            ),
            const _FactRow(MmFact('잠금 파일', value: 'ba-data.lock', mono: true)),
            const _FactRow(MmFact('검증', value: '해시 다시 계산 안 함 · not_verified')),
            ..._sourcesRows(real),
            const _FactRow(
              MmFact('키를 쓰는 곳', value: '추출 단계 (저장소 쪽 도구) · 이 창은 키를 읽지 않음'),
            ),
          ],
        ),
      ),
      const MmCaption('lock 고정 버전'),
      MmTable(
        keyPrefix: 'mm-sources-pins',
        shrinkWrap: true,
        rowHeight: 34,
        columns: const [
          MmColumn('서버', width: 64),
          MmColumn('고정 버전', flex: 3),
          MmColumn('클라이언트', flex: 2, hideBelow: 560),
          MmColumn('번들', flex: 2, hideBelow: 640),
          MmColumn('파일', flex: 5),
        ],
        rowCount: value.pins.length,
        rowKey: (index) => ValueKey(
          'metadata-manager-pin-${value.pins.keys.elementAt(index).wire}',
        ),
        cells: (index) {
          final entry = value.pins.entries.elementAt(index);
          return [
            MmTag(entry.key.wire.toUpperCase()),
            mmText(entry.value.versionId, style: mmMonoStyle),
            mmText('클라이언트 ${entry.value.clientVersion ?? '—'}'),
            mmText('번들 ${entry.value.bundleRevision ?? '—'}'),
            mmText(
              '파일 ${entry.value.files.length}개 · '
              '${entry.value.files.entries.map((file) => '${file.key} ${_shortHash(file.value)}').join(', ')}',
              style: mmMonoStyle,
            ),
          ];
        },
        empty: const Padding(
          padding: EdgeInsets.all(10),
          child: Text('lock에 고정 버전이 없습니다.', style: mmMutedStyle),
        ),
      ),
    ];
  }

  // --- 자료 종류 -----------------------------------------------------------------
  // (줄 key는 [mmSourcesKindRowKey] — 같은 kind가 서버마다 한 줄씩 온다.)

  Widget _previewKinds(MmSourcesOverview overview) => MmTable(
    keyPrefix: 'mm-sources-kind-table',
    shrinkWrap: true,
    rowHeight: 34,
    columns: const [
      MmColumn('자료 종류 (kind)', flex: 2),
      MmColumn('잠금', width: 96),
      MmColumn('최신', width: 96),
      MmColumn('항목', width: 110, hideBelow: 520),
      MmColumn('검증', width: 110),
    ],
    rowCount: overview.kinds.length,
    rowKey: (index) => ValueKey(mmSourcesKindRowKey(overview.kinds, index)),
    toneOf: (index) => overview.kinds[index].state.$1 == MmBadgeKind.warn
        ? MmRowTone.warn
        : MmRowTone.normal,
    cells: (index) {
      final row = overview.kinds[index];
      return [
        mmText(row.kind, style: mmMonoStyle),
        mmText(row.locked, style: mmMonoStyle),
        mmText(row.latest, style: mmMonoStyle),
        mmText(row.items),
        mmFit(MmBadge(row.state.$1, label: row.state.$2, small: true)),
      ];
    },
  );

  List<Widget> _extractsSection() {
    final value = _status.value;
    if (value == null) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text('저장소 상태를 읽은 뒤 채웁니다.', style: mmMutedStyle),
        ),
      ];
    }
    return [
      Row(
        children: [
          mmText('빠진 kind', style: mmCapStyle),
          const SizedBox(width: 10),
          Expanded(
            child: value.missingKinds.isEmpty
                ? const Text('없음', style: mmBodyStyle)
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final kind in value.missingKinds)
                        BaChip(
                          key: ValueKey('metadata-manager-missing-$kind'),
                          label: kind,
                          tone: AppTones.warn,
                        ),
                    ],
                  ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (value.extracts.isEmpty)
        const Text('lock에 extract가 없습니다.', style: mmMutedStyle)
      else
        MmTable(
          keyPrefix: 'mm-sources-extracts',
          shrinkWrap: true,
          rowHeight: 34,
          columns: const [
            MmColumn('서버', width: 64),
            MmColumn('자료 종류 (kind)', flex: 2),
            MmColumn('잠금', flex: 2),
            MmColumn('최신', width: 70),
            MmColumn('경로', flex: 4, hideBelow: 640),
            MmColumn('항목 · 검증', flex: 3),
          ],
          rowCount: value.extracts.length,
          rowKey: (index) => ValueKey('metadata-manager-extract-$index'),
          cells: (index) {
            final extract = value.extracts[index];
            return [
              MmTag(extract.server.wire.toUpperCase()),
              mmText(extract.kind, style: mmMonoStyle),
              mmText(extract.versionId, style: mmMonoStyle),
              const Tooltip(
                message: '저장소 최신과 비교하는 값은 백엔드 준비 전입니다',
                child: Text('—', style: mmMutedStyle),
              ),
              mmText(extract.path, style: mmMonoStyle),
              mmText(
                '출처 ${_shortHash(extract.provenanceSha256)} · 파일 ${extract.files.length}개 · not_verified',
                style: mmMonoStyle,
              ),
            ];
          },
        ),
    ];
  }

  // --- 등록된 버전 · 차이(지금 그대로) ---------------------------------------------------

  List<Widget> _versionsSection() {
    final versions = _versions;
    if (versions.loading) return const [LinearProgressIndicator(minHeight: 2)];
    if (versions.error case final error?) {
      return [
        _failure(
          error,
          key: const ValueKey('metadata-manager-versions-error'),
          emptyChip: '저장소 미연결',
          onRetry: _reload,
        ),
      ];
    }
    final value = versions.value!;
    if (value.state == StoreConnection.disconnected) {
      return const [
        _Notice(
          key: ValueKey('metadata-manager-versions-disconnected'),
          chip: '저장소 미연결',
          message: '저장소에 연결되지 않아 등록된 버전을 읽을 수 없습니다.',
        ),
      ];
    }
    if (value.versions.isEmpty) {
      return const [Text('등록된 버전이 없습니다.', style: mmMutedStyle)];
    }
    return [
      MmTable(
        keyPrefix: 'mm-sources-version-table',
        shrinkWrap: true,
        rowHeight: 34,
        columns: const [
          MmColumn('서버', width: 64),
          MmColumn('버전', flex: 3),
          MmColumn('고정', width: 96),
          MmColumn('클라이언트', flex: 2, hideBelow: 620),
          MmColumn('번들', flex: 2, hideBelow: 720),
          MmColumn('manifest', flex: 4),
        ],
        rowCount: value.versions.length,
        rowKey: (index) {
          final version = value.versions[index];
          return ValueKey(
            'metadata-manager-version-${version.server.wire}-${version.versionId}',
          );
        },
        cells: (index) {
          final version = value.versions[index];
          return [
            MmTag(version.server.wire.toUpperCase()),
            mmText(version.versionId, style: mmMonoStyle),
            version.pinned
                ? mmFit(
                    const MmBadge(
                      MmBadgeKind.ok,
                      label: 'lock 고정',
                      small: true,
                    ),
                  )
                : const SizedBox.shrink(),
            mmText('클라이언트 ${version.clientVersion ?? '—'}'),
            mmText('번들 ${version.bundleRevision ?? '—'}'),
            mmText(
              'manifest ${_shortHash(version.manifestSha256)} · manifest만 확인',
              style: mmMonoStyle,
            ),
          ];
        },
      ),
    ];
  }

  List<Widget> _diffSection() {
    final versions = _versions.value;
    final server = _server;
    final fromId = _fromId;
    final toId = _toId;
    final List<StoreVersion> choices = versions == null || server == null
        ? const <StoreVersion>[]
        : _versionsOf(versions, server);
    final servers = <StoreServer>[
      if (versions != null)
        for (final candidate in StoreServer.values)
          if (_versionsOf(versions, candidate).length >= 2) candidate,
    ];
    final ready = server != null && fromId != null && toId != null;
    final diff = _diff;
    return [
      const Text(
        '저장소에 이미 있는 차이 보고서만 읽습니다. 새로 비교하지 않고, 보고서가 없거나 저장소에 연결되지 않은 것을 "차이 0"으로 보지 않습니다.',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: mmMutedStyle,
      ),
      const SizedBox(height: 10),
      if (servers.isEmpty)
        const Text(
          '같은 서버에 등록된 버전이 둘 이상 있어야 비교할 수 있습니다.',
          key: ValueKey('metadata-manager-diff-unavailable'),
          style: mmBodyStyle,
        )
      else ...[
        SkewSegmented<StoreServer>(
          key: const ValueKey('metadata-manager-diff-server'),
          height: 30,
          fontSize: AppType.bodySmallSize,
          segments: [
            for (final candidate in servers)
              SkewSegment(
                value: candidate,
                label: candidate.wire.toUpperCase(),
              ),
          ],
          selected: server,
          onChanged: (value) {
            final list = _versionsOf(versions!, value);
            setState(() {
              _server = value;
              _fromId = list.first.versionId;
              _toId = list.last.versionId;
              _clearDiff();
            });
          },
        ),
        const SizedBox(height: 10),
        _versionPicker(
          key: const ValueKey('metadata-manager-diff-from'),
          label: '이전',
          choices: choices,
          selected: fromId,
          onChanged: (id) => setState(() {
            _fromId = id;
            _clearDiff();
          }),
        ),
        const SizedBox(height: 8),
        _versionPicker(
          key: const ValueKey('metadata-manager-diff-to'),
          label: '다음',
          choices: choices,
          selected: toId,
          onChanged: (id) => setState(() {
            _toId = id;
            _clearDiff();
          }),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: TonalButton(
            key: const ValueKey('metadata-manager-diff-read'),
            label: '기존 보고서 읽기',
            icon: Icons.difference_outlined,
            variant: TonalButtonVariant.primary,
            height: 36,
            fontSize: AppType.popoverBodySize,
            onPressed: ready && fromId != toId ? _readDiff : null,
          ),
        ),
      ],
      const SizedBox(height: 12),
      if (diff != null)
        if (diff.loading)
          const LinearProgressIndicator(minHeight: 2)
        else if (diff.error case final error?)
          _failure(
            error,
            key: const ValueKey('metadata-manager-diff-error'),
            emptyChip: '저장소 미연결',
            onRetry: _readDiff,
          )
        else
          _diffResult(diff.value!),
    ];
  }

  Widget _versionPicker({
    required Key key,
    required String label,
    required List<StoreVersion> choices,
    required String? selected,
    required ValueChanged<String> onChanged,
  }) => Row(
    children: [
      SizedBox(width: 48, child: Text(label, style: mmMutedStyle)),
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SkewSegmented<String>(
            key: key,
            height: 30,
            fontSize: AppType.bodySmallSize,
            segments: [
              for (final version in choices)
                SkewSegment(
                  value: version.versionId,
                  label: version.pinned
                      ? '${version.versionId} · 고정'
                      : version.versionId,
                ),
            ],
            selected: selected,
            onChanged: onChanged,
          ),
        ),
      ),
    ],
  );

  Widget _diffResult(StoreDiff diff) {
    final report = diff.report;
    final header = switch (diff.state) {
      StoreDiffState.available => const _Notice(
        key: ValueKey('metadata-manager-diff-available'),
        chip: '보고서 있음',
        tone: AppTones.ok,
        message: '저장소의 기존 보고서를 읽었습니다. 보고서 지문만 확인했습니다(report_identity_only).',
      ),
      StoreDiffState.missing => const _Notice(
        key: ValueKey('metadata-manager-diff-missing'),
        chip: '보고서 없음',
        message: '두 버전의 기존 보고서가 저장소에 없습니다. 차이 0이 아닙니다(아직 비교하지 않았습니다).',
      ),
      StoreDiffState.disconnected => const _Notice(
        key: ValueKey('metadata-manager-diff-disconnected'),
        chip: '저장소 미연결',
        message: '저장소에 연결되지 않아 보고서를 읽을 수 없습니다. 차이 0이 아닙니다.',
      ),
    };
    final levelTwo = [
      for (final kind
          in report?.levelTwoExtracts.entries ??
              const <MapEntry<String, Map<String, Object?>>>[])
        for (final table in kind.value.entries)
          (kind.key, table.key, table.value),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        mmText('${diff.from} → ${diff.to}', style: mmMonoStyle),
        const SizedBox(height: 4),
        mmText('범위: ${diff.coverage}', style: mmMutedStyle),
        if (report != null) ...[
          const SizedBox(height: 10),
          mmText(
            '생성 ${report.generatedUtc} · ${report.a} → ${report.b}',
            style: mmMutedStyle,
          ),
          MmCaption('L1 파일 ${report.levelOneFiles.length}개'),
          MmTable(
            keyPrefix: 'mm-sources-diff-l1',
            shrinkWrap: true,
            rowHeight: 32,
            columns: const [
              MmColumn('파일', flex: 4),
              MmColumn('변화', width: 120),
            ],
            rowCount: report.levelOneFiles.length,
            rowKey: (index) => ValueKey(
              'metadata-manager-diff-l1-${report.levelOneFiles.keys.elementAt(index)}',
            ),
            cells: (index) {
              final entry = report.levelOneFiles.entries.elementAt(index);
              return [
                mmText(entry.key, style: mmMonoStyle),
                MmTag(
                  entry.value.wire,
                  tone: entry.value == StoreFileChange.same
                      ? MmTagTone.gray
                      : MmTagTone.warn,
                ),
              ];
            },
          ),
          MmCaption('L2 extract ${report.levelTwoExtracts.length}개'),
          MmTable(
            keyPrefix: 'mm-sources-diff-l2',
            shrinkWrap: true,
            rowHeight: 32,
            columns: const [
              MmColumn('kind', flex: 2),
              MmColumn('표', flex: 3),
              MmColumn('행 차이', flex: 6),
            ],
            rowCount: levelTwo.length,
            rowKey: (index) => ValueKey(
              'metadata-manager-diff-l2-${levelTwo[index].$1}-${levelTwo[index].$2}',
            ),
            cells: (index) {
              final (kind, table, value) = levelTwo[index];
              return [
                mmText(kind),
                mmText(table, style: mmMonoStyle),
                mmText(jsonEncode(value), style: mmMonoStyle),
              ];
            },
          ),
          const MmCaption('L3 동작'),
          SelectableText(report.levelThreeBehavior, style: mmBodyStyle),
        ],
      ],
    );
  }
}

/// ⑦ 자료 종류 표의 줄 key(CF ㉕-c 관리자 화면 M1). `sources.get`은 lock의 extract마다 한 줄을 주므로 같은 kind가 서버마다
/// 한 줄씩 온다(예: JP · Steam의 `cost-effects`). kind만으로 key를 만들면 겹쳐 표 전체가 그려지지 않는다. 처음 나온 줄은
/// 예전 key(`mm-sources-kind-<kind>`) 그대로, 같은 kind의 n번째 줄은 `#n`을 붙인다.
String mmSourcesKindRowKey(List<MmKindRow> kinds, int index) {
  final kind = kinds[index].kind;
  final earlier = kinds.take(index).where((row) => row.kind == kind).length;
  return earlier == 0
      ? 'mm-sources-kind-$kind'
      : 'mm-sources-kind-$kind#${earlier + 1}';
}
