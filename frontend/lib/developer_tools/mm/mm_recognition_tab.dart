// ⑤ 인식 템플릿(MM2 + MMB, 사용자 결정 2026-11-13 3): 탭 안 전환 "템플릿 목록 · 미리보기 | 커버리지 · 빠진 템플릿", 목록이 먼저.
//
// - 템플릿 목록 · 미리보기(MMB `recognition.get`): 목록은 서버 목록(검색 · 필터 · 분류 facet · total + `더 보기`)이고 해상도는
//   `resolution_labels` 이름으로 보이고 ID로 보낸다. 행을 고르면 `preview_id` = 템플릿 id, `snapshot_id` = 목록 첫 Page의 snapshot으로
//   다시 불러 그 한 장의 PNG를 메모리로 받는다(목록 조건 · 페이지는 그대로, 목록에 없는 것도 고를 수 있다). 그리기 전에 SHA · 크기 · 한도 ·
//   id · snapshot을 대조하고(`mm_template_png.dart`), 다르면 그림 대신 "미리보기를 확인할 수 없습니다"와 다른 항목을 보인다. 미리보기
//   실패는 미리보기 칸에만 보인다(목록 · availability 그대로). 고른 중 StaleSnapshot이면 목록부터 다시 읽고 선택을 푼다.
//   확대 1× · 2× · 4×(보간 없음) · 배경(어둡게 · 밝게 · 체크무늬), recipe 사실(보정 0 — 분홍 C 배경도 그대로).
// - 커버리지 · 빠진 템플릿(MM2 화면 그대로): 같은 응답의 한도 안 요약(검색 · 필터와 무관). 모르는 수는 '—', 해상도는 ID로 잇는다.
//   요약이 한도로 잘렸으면(`summary_truncated`) "요약 일부"를 보이고 배열 크기를 전체 수로 보이지 않는다.
// - 생성 검수(초안)(MTW `generation.get`, 사용자 결정 2026-11-14 · 11-17): 세 번째 보기. 아래 [_GenerationReview] 머리 설명.
//   비교 위치(`target.*`) 고르기는 세 보기가 함께 쓴다. 전환은 늘 보이고, 첫 목록을 읽는 중 · 실패는 템플릿 목록 · 커버리지 자리에만 보인다.
// "자산에서 만들기 · 이 학생만 만들기 · 캡처로 확인"은 모든 모드에서 꺼져 있다(사용자 결정 1 — 스캐너 도구 몫 · XB 계약 전).
// 인식 템플릿과 화면 그림(UI 자산)은 따로 센다 — 그 구분 문구를 늘 보인다.
part of '../metadata_manager_page.dart';

/// 빠진 템플릿 표 고르기(시안 순서 — 한도 안 요약을 화면이 거른다). 모르면(null) 걸리지 않는다.
enum _GapFilter {
  missing('빠진 것'),
  added('새 학생 · 아이템'),
  rebuild('다시 만들기 권장'),
  all('전체');

  const _GapFilter(this.label);

  final String label;

  bool matches(MmTemplateGap gap) => switch (this) {
    missing => gap.missing == true,
    added => gap.isNew == true,
    rebuild => gap.rebuild == true,
    all => true,
  };
}

/// ⑤ 안 전환.
enum _RecognitionView {
  templates('템플릿 목록 · 미리보기'),
  coverage('커버리지 · 빠진 템플릿'),
  generation('생성 검수(초안)');

  const _RecognitionView(this.label);

  final String label;
}

const _templateMakeReason =
    '템플릿 만들기 · 캡처 확인은 스캐너 도구 몫이고 XB 계약 전이라 모든 모드에서 꺼 두었습니다(사용자 결정).';

/// 미리보기 칸 고정 안내.
const _runtimeNotice =
    'runtime = 현재 생성기 · 등록 정의입니다. 실제 스캔 세션이 고른 은행이나 인식 정확도를 뜻하지 않습니다.';

/// 처음 해상도(현재 생성기가 정규화하는 1080p).
const _defaultResolution = '1920x1080';

class _RecognitionTab extends StatefulWidget {
  const _RecognitionTab({
    super.key,
    required this.preview,
    required this.revision,
  });

  final MetadataPreviewSource preview;
  final int revision;

  @override
  State<_RecognitionTab> createState() => _RecognitionTabState();
}

class _RecognitionTabState extends State<_RecognitionTab>
    with _MmServerList<_RecognitionTab, MmRecognition> {
  _RecognitionView _view = _RecognitionView.templates;

  // 커버리지 · 빠진 템플릿.
  _GapFilter _filter = _GapFilter.missing;
  String? _selected;

  // 템플릿 목록.
  final _search = TextEditingController();
  final Set<String> _filters = {};
  final Set<String> _categories = {};
  String _target = '';
  String _resolution = _defaultResolution;
  bool _grid = true;

  /// 목록 첫 Page의 snapshot(미리보기 요청에 쓴다).
  String? _snapshot;

  // 미리보기(목록과 따로).
  MmTemplateRow? _picked;
  String? _pickedSnapshot;
  _Load<MmRead<MmRecognition>?>? _previewLoad;
  MmPngCheck? _check;
  int _previewGeneration = 0;
  int _zoom = 2;
  MmPngBackground _background = MmPngBackground.checker;

  MmRecognitionQuery get _query {
    final first = serverPages.firstOrNull;
    return MmRecognitionQuery(
      resolutionId: _resolution,
      query: _search.text,
      filterIds: _mmOrderedIds(_filters, first?.filters ?? const []),
      categoryIds: _mmOrderedIds({
        ..._categories,
        if (_target.isNotEmpty) _target,
      }, first?.templateCategories ?? const []),
    );
  }

  @override
  Future<MmRead<MmRecognition>?> readServerPage(String? cursor) =>
      widget.preview.recognitionPage(_query, cursor: cursor);

  @override
  String? serverNextCursor(MmRecognition page) => page.nextCursor;

  @override
  void onServerFirstPage(MmRecognition page) => _snapshot = page.snapshotId;

  @override
  void initState() {
    super.initState();
    serverRestart();
  }

  @override
  void didUpdateWidget(_RecognitionTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      _unpick();
      serverRestart();
    }
  }

  @override
  void dispose() {
    serverDispose();
    _previewGeneration += 1;
    _search.dispose();
    super.dispose();
  }

  /// 선택을 풀고 진행 중 미리보기 결과를 버린다.
  void _unpick() {
    _previewGeneration += 1;
    _picked = null;
    _pickedSnapshot = null;
    _previewLoad = null;
    _check = null;
  }

  /// 목록 조건을 바꾸고 처음부터 읽는다(미리보기는 그대로 — 목록과 따로 고른다).
  void _change(VoidCallback change) => setState(() {
    change();
    serverRestart();
  });

  /// 해상도를 바꾸면 목록 · 선택 모두 처음부터.
  void _changeResolution(String id) => setState(() {
    _resolution = id;
    _unpick();
    serverRestart();
  });

  /// 행을 고르면 그 템플릿 미리보기를 다시 부른다(목록 첫 Page snapshot).
  void _pick(MmTemplateRow row) {
    final snapshot = _snapshot;
    final generation = ++_previewGeneration;
    setState(() {
      _picked = row;
      _pickedSnapshot = snapshot;
      _check = null;
      _previewLoad = snapshot == null ? null : const _Load.loading();
    });
    if (snapshot == null) return;
    widget.preview
        .recognitionPage(
          _query,
          previewId: row.id,
          snapshotId: snapshot,
          limit: 1,
        )
        .then(
          (read) {
            if (!mounted || generation != _previewGeneration) return;
            final check = _verify(read, row.id, snapshot);
            setState(() {
              _previewLoad = _Load.value(read);
              _check = check;
            });
          },
          onError: (Object error) {
            if (!mounted || generation != _previewGeneration) return;
            if (error is MmReadRemoteError &&
                error.type == MmReadErrorType.staleSnapshot) {
              // 고른 사이 자료가 바뀌었다 — 목록부터 다시 읽고 선택을 푼다.
              setState(() {
                _unpick();
                serverRestart();
              });
              return;
            }
            setState(() => _previewLoad = _Load.error(error));
          },
        );
  }

  /// 그림이 있는 미리보기를 그리기 전에 대조한다(그림이 없으면 null — 실패 상태로 그린다).
  static MmPngCheck? _verify(
    MmRead<MmRecognition>? read,
    String templateId,
    String snapshot,
  ) {
    final data = read?.data;
    final preview = data?.preview;
    final image = preview?.image;
    if (data == null || preview == null || image == null) return null;
    return mmCheckTemplatePng(
      responseTemplateId: preview.templateId,
      responseSnapshotId: preview.snapshotId,
      expectedTemplateId: templateId,
      expectedSnapshotId: snapshot,
      pageSnapshotId: data.snapshotId,
      data: image.data,
      sha256: image.sha256,
      width: image.width,
      height: image.height,
    );
  }

  /// 생성 검수 보기에서 고른 비교 위치를 ⑤ 공용 고르기로(템플릿 목록도 그 위치로 처음부터 — 템플릿 고르기는 푼다).
  void _shareTarget(String target) => _change(() {
    _target = target;
    _unpick();
  });

  /// 커버리지의 "⑤ 템플릿 목록에서 보기": 그 비교 위치로 템플릿 목록을 연다.
  void _openTemplates(String target) => setState(() {
    _view = _RecognitionView.templates;
    _target = target;
    _unpick();
    serverRestart();
  });

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('mm-recognition'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: SkewSegmented<_RecognitionView>(
          key: const ValueKey('mm-recognition-view'),
          height: 30,
          fontSize: AppType.bodySmallSize,
          horizontalPadding: 12,
          segments: [
            for (final view in _RecognitionView.values)
              SkewSegment(value: view, label: view.label),
          ],
          selected: _view,
          onChanged: (view) => setState(() => _view = view),
        ),
      ),
      const SizedBox(height: 12),
      Expanded(
        child: _view == _RecognitionView.generation
            // 고를 때만 읽는다(⑤를 열 때 생성 검수 요청 0).
            ? _GenerationReview(
                key: const ValueKey('mm-generation-view'),
                preview: widget.preview,
                revision: widget.revision,
                target: _target,
                onTarget: _shareTarget,
                onOpenTemplates: _openTemplates,
              )
            : _templatesBody(),
      ),
    ],
  );

  /// 템플릿 목록 · 미리보기 또는 커버리지 · 빠진 템플릿(같은 `recognition.get` 응답).
  Widget _templatesBody() {
    // 첫 페이지 전: 지금처럼 읽는 중 · 실패(전환은 위에 그대로).
    if (serverPages.isEmpty && !serverPending && serverRead == null) {
      final error = serverError;
      if (error != null) {
        return Align(
          alignment: Alignment.topLeft,
          child: _mmListFailure(
            error,
            keyPrefix: 'mm-recognition',
            onRetry: () => setState(serverRestart),
          ),
        );
      }
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    final recognition = serverPending ? null : serverPages.firstOrNull;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return _view == _RecognitionView.templates
            ? _panes([
                _Pane(_templateList(recognition)),
                if (!_grid || _picked != null)
                  _Pane(
                    _previewPane(recognition),
                    width: _paneWidth(width, _grid ? 0.32 : 0.42, 300, 650),
                  ),
              ])
            : _panes([
                _Pane(
                  _coverageSection(recognition),
                  width: _paneWidth(width, 0.29, 300, 640),
                ),
                _Pane(_gapsSection(recognition)),
                _Pane(
                  _detailSection(recognition),
                  width: _paneWidth(width, 0.25, 260, 548),
                ),
              ]);
      },
    );
  }

  // --- 템플릿 목록 ---------------------------------------------------------------

  /// 목록 자리 안내(준비 전 · 실패 · unavailable · 읽는 중). 표를 그릴 수 있으면 null.
  Widget? _listNotice(MmRecognition? recognition) {
    if (serverPending) return const MmPendingState(what: '인식 템플릿 목록');
    if (serverError case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _mmListFailure(
          error,
          keyPrefix: 'mm-templates',
          onRetry: () => setState(serverRestart),
        ),
      );
    }
    final read = serverRead;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return _MmUnavailableState(reasons: read.reasons, keyName: 'recognition');
    }
    if (serverLoading || recognition == null) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(
          key: ValueKey('mm-templates-loading'),
          minHeight: 2,
        ),
      );
    }
    return null;
  }

  Widget _resolutionPicker(MmRecognition? recognition) {
    final resolutions = recognition?.resolutions ?? const [];
    final options = resolutions.isEmpty
        ? [for (final id in mmResolutionIds) (id, id)]
        : resolutions;
    if (!options.any((option) => option.$1 == _resolution)) {
      return mmText(_resolution, style: mmMonoStyle);
    }
    return SkewSegmented<String>(
      key: const ValueKey('mm-templates-resolution'),
      height: 30,
      fontSize: AppType.bodySmallSize,
      horizontalPadding: 10,
      segments: [
        for (final (id, label) in options) SkewSegment(value: id, label: label),
      ],
      selected: _resolution,
      onChanged: _changeResolution,
    );
  }

  Widget _templateList(MmRecognition? recognition) {
    final rows = [for (final page in serverPages) ...page.templates];
    final last = serverLast;
    final notice = _listNotice(recognition);
    final picked = _picked?.id;
    final locations = [
      for (final facet in recognition?.templateCategories ?? const <MmFacet>[])
        if (facet.id.startsWith('target.')) facet,
    ];
    return MmSection(
      key: const ValueKey('mm-templates'),
      title: '인식 템플릿 목록',
      subtitle: [
        '역할 인식 · 런타임',
        if (recognition?.bundleVersion case final version?) '묶음 $version',
      ].join(' · '),
      badges: [
        if (serverPending) const MmPendingBadge(),
        ..._mmPartialBadges(serverRead, key: 'templates'),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MmSearchField(
                key: const ValueKey('mm-templates-search'),
                controller: _search,
                hint: '템플릿 id · 이름 검색',
                width: 220,
                maxLength: mmReadQueryMaxLength,
                onChanged: (_) => _change(() {}),
              ),
              mmText('해상도', style: mmCapStyle),
              _resolutionPicker(recognition),
              SkewSegmented<bool>(
                key: const ValueKey('mm-template-layout'),
                height: 30,
                segments: const [
                  SkewSegment(value: true, label: '그리드'),
                  SkewSegment(value: false, label: '표'),
                ],
                selected: _grid,
                onChanged: (value) => setState(() => _grid = value),
              ),
              if (_grid && _picked != null)
                TextButton(
                  key: const ValueKey('mm-gallery-close-detail'),
                  onPressed: () => setState(_unpick),
                  child: const Text('상세 닫기'),
                ),
              // 공용 비교 위치가 골라져 있으면(생성 검수에서 고름) 목록에 그 위치 facet이 없어도 보인다("선택 위치 · 자료 없음").
              if (locations.isNotEmpty || _target.isNotEmpty)
                SizedBox(
                  width: 380,
                  child: Row(
                    children: [
                      mmText('비교 위치', style: mmCapStyle),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButton<String>(
                          key: const ValueKey('mm-template-target'),
                          value: _target,
                          isExpanded: true,
                          isDense: true,
                          menuMaxHeight: 420,
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('모든 비교 위치'),
                            ),
                            for (final facet in locations)
                              DropdownMenuItem(
                                value: facet.id,
                                child: Text(
                                  '${facet.label} · ${facet.count ?? '—'}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            if (_target.isNotEmpty &&
                                !locations.any((f) => f.id == _target))
                              DropdownMenuItem(
                                value: _target,
                                child: const Text('선택 위치 · 자료 없음'),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            _change(() {
                              _target = value;
                              _unpick();
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _mmServerChips(
              keyPrefix: 'mm-templates',
              filters: recognition?.filters ?? const [],
              categories: [
                for (final facet
                    in recognition?.templateCategories ?? const <MmFacet>[])
                  if (!facet.id.startsWith('target.')) facet,
              ],
              selectedFilters: _filters,
              selectedCategories: _categories,
              total: last?.total,
              change: _change,
              additionalSelection: _target.isNotEmpty,
              onClear: () => _target = '',
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child:
                notice ??
                (_grid
                    ? _TemplateGallery(
                        source: widget.preview,
                        query: _query,
                        snapshot: _snapshot,
                        rows: rows,
                        selection: picked,
                        onPick: _pick,
                        onReload: () => setState(() {
                          _unpick();
                          serverRestart();
                        }),
                      )
                    : MmTable(
                        keyPrefix: 'mm-templates-table',
                        rowHeight: 36,
                        columns: const [
                          MmColumn('템플릿', flex: 3),
                          MmColumn('분류', width: 120, hideBelow: 700),
                          MmColumn('표현', width: 96, hideBelow: 900),
                          MmColumn('크기', width: 86),
                          MmColumn('픽셀 SHA', width: 120, hideBelow: 1100),
                          MmColumn('출처', width: 150, hideBelow: 1000),
                          MmColumn('상태', width: 140),
                        ],
                        rowCount: rows.length,
                        rowKey: (index) =>
                            ValueKey('mm-templates-row-${rows[index].id}'),
                        toneOf: (index) => rows[index].id == picked
                            ? MmRowTone.selected
                            : MmRowTone.normal,
                        onTap: (index) => _pick(rows[index]),
                        cells: (index) {
                          final row = rows[index];
                          final dimensions = row.dimensions;
                          final pixel = row.pixelSha256;
                          return [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                mmText(
                                  row.label ?? row.id,
                                  style: mmStrongStyle,
                                ),
                                mmText(
                                  row.id,
                                  style: mmMonoStyle.copyWith(
                                    fontSize: AppType.captionSize,
                                  ),
                                ),
                              ],
                            ),
                            mmText(row.categoryId, style: mmMonoStyle),
                            mmText(row.representation),
                            mmText(
                              dimensions == null
                                  ? '—'
                                  : '${dimensions.$1} × ${dimensions.$2}',
                            ),
                            // 목록 행은 생성 전이라 보통 null('—') — 실제 값은 미리보기에서.
                            mmText(
                              pixel == null ? '—' : _shortHash(pixel),
                              style: pixel == null ? mmMutedStyle : mmMonoStyle,
                            ),
                            mmFit(MmSourceChip(row.source)),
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
                          key: ValueKey('mm-templates-empty'),
                          title: '조건에 맞는 템플릿이 없습니다',
                        ),
                      )),
          ),
          const SizedBox(height: 6),
          _mmMoreFooter(
            keyPrefix: 'mm-templates',
            shown: rows.length,
            total: last?.total,
            hasMore: serverHasMore,
            loading: serverMoreLoading,
            error: serverMoreError,
            onMore: serverMore,
            note: _grid
                ? '표시 목록의 그림을 자동으로 불러옵니다 · 카드를 선택하면 상세'
                : '정렬: 서버 순서 · 행을 고르면 상세',
          ),
        ],
      ),
    );
  }

  // --- 미리보기 -------------------------------------------------------------------

  Widget _previewPane(MmRecognition? recognition) {
    final picked = _picked;
    return MmSection(
      key: const ValueKey('mm-template-preview'),
      title: picked == null ? '미리보기' : (picked.label ?? picked.id),
      subtitle: picked == null ? '템플릿 상세' : picked.id,
      child: _ScrollBody(
        keyPrefix: 'mm-template-preview',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (picked == null)
              const MmEmptyTable(
                key: ValueKey('mm-template-preview-empty'),
                title: '목록에서 템플릿을 고르세요',
              )
            else ...[
              _previewImage(picked),
              const MmCaption('만든 조건 (recipe)'),
              _recipeTile(picked),
            ],
            const SizedBox(height: 10),
            MmTile(
              key: const ValueKey('mm-template-runtime-note'),
              padding: const EdgeInsets.all(10),
              child: const Text(_runtimeNotice, style: mmMutedStyle),
            ),
          ],
        ),
      ),
    );
  }

  /// 미리보기 칸(검증 통과면 그림, 아니면 실패 · 차단 안내). 목록 availability와 따로다.
  Widget _previewImage(MmTemplateRow picked) {
    final load = _previewLoad;
    if (load == null) {
      return const _Notice(
        key: ValueKey('mm-template-preview-nosnapshot'),
        chip: '미리보기 없음',
        message: '목록 snapshot이 없어 미리보기를 요청하지 않았습니다.',
      );
    }
    if (load.loading) {
      return const LinearProgressIndicator(
        key: ValueKey('mm-template-preview-loading'),
        minHeight: 2,
      );
    }
    if (load.error case final error?) {
      return _failure(
        error,
        key: const ValueKey('mm-template-preview-error'),
        emptyChip: '빈 상태',
        onRetry: () => _pick(picked),
      );
    }
    final read = load.value;
    final data = read?.data;
    if (read == null) return const MmPendingState(what: '템플릿 미리보기');
    if (data == null) {
      return _MmUnavailableState(
        reasons: read.reasons,
        keyName: 'template-preview',
      );
    }
    final preview = data.preview;
    if (preview == null) {
      return _blocked(['응답에 미리보기가 없습니다']);
    }
    final image = preview.image;
    if (image == null) {
      // 미리보기 실패(목록 · availability는 그대로).
      final mismatch = [
        if (preview.templateId != picked.id) '응답 템플릿 id가 고른 템플릿과 다릅니다',
        if (preview.snapshotId != _pickedSnapshot)
          '응답 snapshot이 목록 snapshot과 다릅니다',
      ];
      return Column(
        key: const ValueKey('mm-template-preview-failed'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MmTopIssue(kind: preview.status.$1, text: preview.status.$2),
          for (final reason in preview.reasons)
            mmText(reason.text, style: mmMutedStyle),
          for (final problem in mismatch)
            mmText(
              problem,
              style: mmMutedStyle.copyWith(color: MmColors.blockedText),
            ),
        ],
      );
    }
    final check = _check;
    final bytes = check?.bytes;
    if (check == null || !check.ok || bytes == null) {
      return _blocked(check?.problems ?? const ['검증하지 않았습니다']);
    }
    return Column(
      key: const ValueKey('mm-template-preview-ok'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            mmText('확대', style: mmCapStyle),
            SkewSegmented<int>(
              key: const ValueKey('mm-template-zoom'),
              height: 28,
              fontSize: AppType.bodySmallSize,
              horizontalPadding: 10,
              segments: [
                for (final zoom in mmPngZooms)
                  SkewSegment(value: zoom, label: '$zoom×'),
              ],
              selected: _zoom,
              onChanged: (zoom) => setState(() => _zoom = zoom),
            ),
            mmText('배경', style: mmCapStyle),
            SkewSegmented<MmPngBackground>(
              key: const ValueKey('mm-template-background'),
              height: 28,
              fontSize: AppType.bodySmallSize,
              horizontalPadding: 10,
              segments: [
                for (final background in MmPngBackground.values)
                  SkewSegment(value: background, label: background.label),
              ],
              selected: _background,
              onChanged: (background) =>
                  setState(() => _background = background),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 300,
          child: MmTemplateImage(
            bytes: bytes,
            width: image.width,
            height: image.height,
            zoom: _zoom,
            background: _background,
          ),
        ),
        const SizedBox(height: 10),
        _factTile(key: const ValueKey('mm-template-preview-facts'), [
          MmFact('상태', badge: preview.status),
          MmFact('크기', value: '${image.width} × ${image.height}'),
          MmFact(
            '파일 SHA-256',
            value: _shortHash(image.sha256),
            mono: true,
            badge: const (MmBadgeKind.ok, '대조 일치'),
          ),
          MmFact(
            '픽셀 SHA-256',
            value: _shortHash(image.pixelSha256),
            mono: true,
            badge: const (MmBadgeKind.unknown, '대조 안 함'),
          ),
          MmFact('snapshot', value: _shortHash(preview.snapshotId), mono: true),
        ], labelWidth: 120),
      ],
    );
  }

  Widget _blocked(List<String> problems) => Column(
    key: const ValueKey('mm-template-preview-blocked'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const MmTopIssue(kind: MmBadgeKind.blocked, text: '미리보기를 확인할 수 없습니다'),
      for (final problem in problems)
        mmText(
          '· $problem',
          style: mmMutedStyle.copyWith(color: MmColors.blockedText),
        ),
    ],
  );

  Widget _recipeTile(MmTemplateRow row) {
    final recipe = row.recipe;
    String? number(double? value) => value?.toString();
    String? sha(String? value) => value == null ? null : _shortHash(value);
    return _factTile(key: const ValueKey('mm-template-recipe'), [
      MmFact('출처 버전', value: row.versionId, mono: true, source: row.source),
      MmFact('표현', value: row.representation),
      if (recipe == null)
        const MmFact('recipe', badge: (MmBadgeKind.unknown, '없음 · 등록 템플릿'))
      else ...[
        MmFact(
          '생성기',
          value: recipe.generatorId,
          mono: true,
          badge: recipe.status,
        ),
        MmFact('생성기 SHA', value: sha(recipe.generatorSha256), mono: true),
        MmFact('spec SHA', value: sha(recipe.specSha256), mono: true),
        MmFact('입력 지문', value: sha(recipe.inputFingerprint), mono: true),
        MmFact('배경 키', value: recipe.backgroundKey, mono: true),
        MmFact('아이콘 키', value: recipe.iconKey, mono: true),
        MmFact('아이콘 배율', value: number(recipe.iconScale)),
        MmFact(
          '위치 보정 (단위)',
          value: switch (recipe.offsetUnits) {
            null => null,
            (final x, final y) => 'x $x · y $y',
          },
        ),
        MmFact('alpha', value: number(recipe.alpha)),
        MmFact(
          '자르기 (px)',
          value: switch (recipe.cropPx) {
            null => null,
            (final left, final top, final right, final bottom) =>
              '왼 $left · 위 $top · 오른 $right · 아래 $bottom',
          },
        ),
        MmFact(
          '정규화',
          value: switch (recipe.normalization) {
            null => null,
            (final width, final height) => '$width × $height',
          },
        ),
      ],
    ], labelWidth: 120);
  }

  // --- 커버리지 · 빠진 템플릿(MM2 화면) ---------------------------------------------------

  /// 새 학생 · 아이템 먼저, 그다음 빠진 것, 원래 순서(한도 안 요약 — 모르면 뒤로).
  List<MmTemplateGap> _visible(MmRecognition recognition) {
    final rows = [
      for (final gap in recognition.gaps)
        if (_filter.matches(gap)) gap,
    ].indexed.toList();
    rows.sort((a, b) {
      final newA = a.$2.isNew == true, newB = b.$2.isNew == true;
      if (newA != newB) return newA ? -1 : 1;
      final missingA = a.$2.missing == true, missingB = b.$2.missing == true;
      if (missingA != missingB) return missingA ? -1 : 1;
      return a.$1.compareTo(b.$1);
    });
    return [for (final (_, gap) in rows) gap];
  }

  /// "인식 템플릿 ≠ 화면 그림(UI 자산)" 구분 문구(모든 모드).
  Widget _distinction() => MmTile(
    key: const ValueKey('mm-recognition-distinction'),
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text.rich(
          const TextSpan(
            children: [
              TextSpan(text: '인식 템플릿 ', style: mmStrongStyle),
              TextSpan(text: '스캐너가 게임 화면과 맞춰 보는 그림. 해상도마다 따로 만들어 앱에 넣습니다.'),
            ],
          ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
        ),
        const SizedBox(height: 8),
        Text.rich(
          const TextSpan(
            children: [
              TextSpan(text: '화면 그림 (UI 자산) ', style: mmStrongStyle),
              TextSpan(text: '앱 화면에 보이는 초상 · 아이콘. 사용자 PC에서 첫 실행 때 추출합니다(④).'),
            ],
          ),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
        ),
        const SizedBox(height: 6),
        mmText('두 칸은 따로 셉니다 — 템플릿이 있어도 화면 그림이 빌 수 있습니다', style: mmCapStyle),
      ],
    ),
  );

  /// "요약 일부" 안내(한도 때문에 일부만 왔을 때 — 배열 크기는 전체 수가 아니다).
  Widget? _truncated(MmRecognition recognition) {
    if (!recognition.truncated) return null;
    final parts = [
      if (recognition.truncatedCategories) '분류',
      if (recognition.truncatedGaps) '빠진 템플릿',
      if (recognition.truncatedRuns) '만든 기록',
    ];
    return Padding(
      key: const ValueKey('mm-recognition-truncated'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          const MmBadge(MmBadgeKind.unknown, label: '요약 일부', small: true),
          const SizedBox(width: 8),
          Expanded(
            child: mmText(
              '${parts.join(' · ')} 요약은 한도까지만 왔습니다 — 줄 수가 전체 수가 아닙니다',
              style: mmMutedStyle,
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverageSection(MmRecognition? recognition) {
    final categories = recognition?.categories ?? const <MmCoverageCategory>[];
    final resolutions = recognition?.resolutions ?? const <(String, String)>[];
    return MmSection(
      key: const ValueKey('mm-recognition-coverage'),
      title: '분류별 커버리지',
      subtitle: recognition == null
          ? '백엔드 준비 전'
          : '해상도 ${resolutions.length} · ${resolutions.map((resolution) => resolution.$2).join(' · ')}',
      badges: [..._mmPartialBadges(serverRead, key: 'recognition')],
      child: _ScrollBody(
        keyPrefix: 'mm-recognition-coverage',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (recognition == null)
              const MmPendingState(what: '분류별 인식 템플릿 커버리지')
            else ...[
              ?_truncated(recognition),
              Column(
                key: const ValueKey('mm-recognition-bars'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, category) in categories.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: MmTile(
                        key: ValueKey('mm-recognition-bar-$index'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: mmText(
                                    category.label,
                                    style: mmStrongStyle.copyWith(
                                      fontSize: AppType.titleSmallSize,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: mmText(
                                    category.usage,
                                    style: mmMutedStyle,
                                  ),
                                ),
                                switch (category.statusText) {
                                  null => MmBadge(category.kind, small: true),
                                  final text => _mmStatusBadge((
                                    category.kind,
                                    text,
                                  ), maxWidth: 120),
                                },
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: MmPercentBar(
                                    percent: category.percent ?? 0,
                                    kind: category.percent == null
                                        ? MmBadgeKind.unknown
                                        : category.kind,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 120,
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: switch (category.percent) {
                                            null => '—',
                                            final percent =>
                                              '${percent.toStringAsFixed(1)}%',
                                          },
                                          style: mmStrongStyle,
                                        ),
                                        TextSpan(
                                          text:
                                              '  ${category.found ?? '—'} / ${category.total ?? '—'}',
                                          style: mmMutedStyle,
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const MmCaption('해상도별'),
              MmTile(
                key: const ValueKey('mm-recognition-resolutions'),
                padding: const EdgeInsets.all(10),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 110),
                        for (final (_, label) in resolutions)
                          Expanded(child: mmText(label, style: mmCapStyle)),
                      ],
                    ),
                    for (final category in categories)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Row(
                          children: [
                            SizedBox(width: 110, child: mmText(category.label)),
                            // 해상도 ID로 잇는다(배열 위치로 묶지 않는다). 없거나 모르면 '—'.
                            for (final (id, _) in resolutions)
                              Expanded(
                                child: Container(
                                  height: 26,
                                  margin: const EdgeInsets.only(right: 8),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: category.kind.background,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: mmText(
                                    switch (category.byResolution[id]) {
                                      null => '—',
                                      final percent =>
                                        '${percent.toStringAsFixed(1)}%',
                                    },
                                    style: mmStrongStyle.copyWith(
                                      fontSize: AppType.bodySmallSize,
                                      color: category.kind.foreground,
                                    ),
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
            const SizedBox(height: 12),
            _distinction(),
          ],
        ),
      ),
    );
  }

  Widget _gapsSection(MmRecognition? recognition) {
    final gaps = recognition?.gaps ?? const <MmTemplateGap>[];
    final visible = recognition == null
        ? const <MmTemplateGap>[]
        : _visible(recognition);
    final selected = _selected ?? visible.firstOrNull?.id;
    final warned = gaps
        .where((gap) => gap.isNew == true && gap.missing == true)
        .length;
    final runs = recognition?.runs ?? const <MmTemplateRun>[];
    final truncatedGaps = recognition?.truncatedGaps ?? false;
    final truncatedRuns = recognition?.truncatedRuns ?? false;
    return MmSection(
      key: const ValueKey('mm-recognition-gaps-section'),
      title: '빠진 템플릿',
      subtitle: truncatedGaps ? '새 학생 · 아이템 먼저 · 요약 일부' : '새 학생 · 아이템 먼저',
      badges: [
        if (recognition == null)
          const MmPendingBadge()
        else if (warned > 0)
          MmBadge(MmBadgeKind.warn, label: '경고', count: warned),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final filter in _GapFilter.values)
                MmFilterChip(
                  key: ValueKey('mm-recognition-filter-${filter.name}'),
                  label: filter.label,
                  // 요약이 잘렸으면 줄 수를 전체 수처럼 보이지 않는다.
                  count: recognition == null
                      ? null
                      : truncatedGaps
                      ? '—'
                      : '${gaps.where(filter.matches).length}',
                  selected: _filter == filter,
                  disabledReason: '인식 템플릿 커버리지는 백엔드 준비 전입니다',
                  onChanged: recognition == null
                      ? null
                      : (_) => setState(() {
                          _filter = filter;
                          _selected = null;
                        }),
                ),
              mmGuardedButton(
                key: const ValueKey('mm-recognition-make-missing'),
                label: truncatedGaps
                    ? '빠진 것 자산에서 만들기'
                    : '빠진 것 자산에서 만들기 (${gaps.where((gap) => gap.missing == true && gap.method == '자산에서 만들기').length})',
                onPressed: null,
                reason: _templateMakeReason,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            flex: 3,
            child: MmTable(
              keyPrefix: 'mm-recognition-gaps',
              rowHeight: 40,
              // MMP1 #10: 분류 꼬리표 · 템플릿 수가 실제로 쓰는 폭에 맞춰 줄이고(104 → 88, 120 → 96) 그만큼 대상 칸을 넓힌다.
              columns: const [
                MmColumn('분류', width: 88),
                MmColumn('대상', flex: 3),
                MmColumn('인식 템플릿', width: 96),
                MmColumn('화면 그림', width: 130, hideBelow: 640),
                MmColumn('만드는 방법', width: 150, hideBelow: 760),
                MmColumn('상태', width: 92),
              ],
              rowCount: visible.length,
              rowKey: (index) =>
                  ValueKey('mm-recognition-row-${visible[index].id}'),
              toneOf: (index) {
                final gap = visible[index];
                if (gap.id == selected) return MmRowTone.selected;
                if (gap.isNew == true) return MmRowTone.warn;
                return MmRowTone.normal;
              },
              onTap: (index) => setState(() => _selected = visible[index].id),
              cells: (index) => _gapCells(visible[index]),
              empty: recognition == null
                  ? const MmPendingState(what: '빠진 템플릿 목록')
                  : const MmEmptyTable(
                      title: '빠진 템플릿이 없습니다',
                      kind: MmBadgeKind.ok,
                    ),
            ),
          ),
          if (recognition != null) ...[
            const SizedBox(height: 6),
            Text(
              "화면 그림만 없는 줄은 스캔은 되고 앱 화면에서만 빕니다 · 번들 해시가 바뀐 그림으로 만든 템플릿은 '다시 만들기 권장'만 붙입니다",
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: mmMutedStyle,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                mmText(
                  '만든 기록',
                  style: mmStrongStyle.copyWith(
                    fontSize: AppType.titleSmallSize,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: mmText(
                    '${truncatedRuns ? '요약 일부 ${runs.length}회' : '최근 ${runs.length}회'} · 템플릿 묶음 버전 ${recognition.bundleVersion ?? '—'}',
                    style: mmMutedStyle,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              flex: 2,
              child: MmTable(
                keyPrefix: 'mm-recognition-runs',
                rowHeight: 34,
                columns: const [
                  MmColumn('시각', width: 110),
                  MmColumn('분류', flex: 2),
                  MmColumn('수', width: 50, alignEnd: true),
                  MmColumn('해상도', width: 60, alignEnd: true),
                  MmColumn('방법', width: 140, hideBelow: 640),
                  MmColumn('확인', width: 150),
                ],
                rowCount: runs.length,
                cells: (index) {
                  final run = runs[index];
                  return [
                    mmText(run.at ?? '—', style: mmMonoStyle),
                    mmText(run.category),
                    mmText(run.count ?? '—'),
                    mmText(run.resolutions),
                    mmText(run.method ?? '—', style: mmMutedStyle),
                    mmFit(
                      MmBadge(run.check.$1, label: run.check.$2, small: true),
                    ),
                  ];
                },
                empty: const MmEmptyTable(
                  key: ValueKey('mm-recognition-runs-empty'),
                  title: '만든 기록 없음',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _gapCells(MmTemplateGap gap) => [
    MmTag(gap.category),
    Row(
      children: [
        if (gap.portraitAsset != null) ...[
          MmPortrait(asset: gap.portraitAsset, width: 24, height: 24),
          const SizedBox(width: 8),
        ],
        // MMP1 #11: 이름이 "신규" 꼬리표와 반씩 나누지 않고 3 : 1(전에는 이름이 "레…"까지 잘렸다).
        Flexible(
          flex: 3,
          child: mmText(
            gap.target,
            style: gap.mono ? mmMonoStyle : mmStrongStyle,
          ),
        ),
        if (gap.isNew == true) ...[
          const SizedBox(width: 6),
          Flexible(
            child: mmFit(const MmTag('신규', tone: MmTagTone.pink, height: 18)),
          ),
        ],
      ],
    ),
    Row(
      children: [
        MmBadgeIcon(gap.template.$1, label: gap.template.$2),
        const SizedBox(width: 4),
        Flexible(child: mmText(gap.templateCount ?? '—', style: mmMutedStyle)),
      ],
    ),
    Row(
      children: [
        MmBadgeIcon(gap.uiAsset.$1, label: gap.uiAsset.$2),
        const SizedBox(width: 4),
        Flexible(child: mmText(gap.uiAsset.$2, style: mmMutedStyle)),
      ],
    ),
    mmText(gap.method ?? '—'),
    gap.rebuild == true
        ? MmTag(gap.statusLabel ?? '권장', tone: MmTagTone.gray)
        : mmFit(MmBadge(gap.status, label: gap.statusLabel, small: true)),
  ];

  Widget _detailSection(MmRecognition? recognition) {
    MmTemplateGap? gap;
    if (recognition != null) {
      final visible = _visible(recognition);
      final selected = _selected ?? visible.firstOrNull?.id;
      for (final candidate in recognition.gaps) {
        if (candidate.id == selected) gap = candidate;
      }
    }
    final detail = gap?.detail;
    return MmSection(
      key: const ValueKey('mm-recognition-detail'),
      title:
          detail?.title ??
          (gap == null ? '고른 항목' : '${gap.target} · ${gap.category}'),
      subtitle: '템플릿과 화면 그림은 따로',
      child: _ScrollBody(
        keyPrefix: 'mm-recognition-detail',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (recognition == null)
              const MmPendingState(what: '템플릿 상세')
            else if (gap == null)
              const MmEmptyTable(title: '표에서 항목을 고르세요')
            else if (detail != null) ...[
              MmTile(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: mmText('화면 그림 · UI 자산', style: mmStrongStyle),
                        ),
                        MmBadge(
                          detail.uiAsset.$1,
                          label: detail.uiAsset.$2,
                          small: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    MmPortrait(
                      asset: detail.uiAssetPreview,
                      width: double.infinity,
                      height: 120,
                    ),
                    const SizedBox(height: 6),
                    mmText(detail.uiAssetKey ?? '—', style: mmMonoStyle),
                  ],
                ),
              ),
              const MmCaption('해상도별'),
              Row(
                children: [
                  for (final (index, (resolution, kind, label))
                      in detail.resolutions.indexed) ...[
                    if (index > 0) const SizedBox(width: 8),
                    Expanded(
                      child: MmTile(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            mmText(resolution, style: mmCapStyle),
                            const SizedBox(height: 4),
                            mmFit(MmBadge(kind, label: label, small: true)),
                            const SizedBox(height: 6),
                            MmPortrait(
                              width: double.infinity,
                              height: 60,
                              missing: kind != MmBadgeKind.ok,
                              missingLabel: kind == MmBadgeKind.ok
                                  ? null
                                  : '템플릿 없음',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              _factTile(detail.paths, labelWidth: 90),
              const MmCaption('자산에서 만들기'),
              Text(
                detail.method ?? '—',
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  mmGuardedButton(
                    key: const ValueKey('mm-recognition-make-one'),
                    label: '이 학생만 만들기',
                    onPressed: null,
                    reason: _templateMakeReason,
                  ),
                  mmGuardedButton(
                    key: const ValueKey('mm-recognition-capture'),
                    label: '캡처로 확인',
                    onPressed: null,
                    reason: _templateMakeReason,
                  ),
                ],
              ),
              const MmCaption('템플릿이 없으면 스캔에서는'),
              Text(
                detail.scanEffect ?? '—',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize),
              ),
            ] else ...[
              _factTile([
                MmFact('분류', value: gap.category),
                MmFact('대상', value: gap.target, mono: gap.mono),
                MmFact('인식 템플릿', value: gap.templateCount, badge: gap.template),
                MmFact('화면 그림 (UI 자산)', badge: gap.uiAsset),
                MmFact('만드는 방법', value: gap.method),
              ]),
              const SizedBox(height: 8),
              mmGuardedButton(
                key: const ValueKey('mm-recognition-make-one'),
                label: '이 항목만 만들기',
                onPressed: null,
                reason: _templateMakeReason,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// --- ⑤ 세 번째 보기 "생성 검수(초안)"(MTW) ---------------------------------------------

/// 고정 안내(사용자 결정 — 적용 · 승격 · 설치 버튼 0).
const _generationNotice = '생성 검수 그림은 실행 인식에 쓰이지 않습니다.';

/// ⑤ 공용 비교 위치가 이 계약에 없는 위치(`target.other` — 기타 · 미확인)일 때(요청에서 뺀다).
const _generationOtherNotice = '기타(미확인) 위치는 생성 검수에 없습니다';

/// 실행 그림과 다른 행 안내(`runtime_parity: different`).
const _generationDifferentNotice = '실행 그림과 다름 · 승인 근거 아님';

/// 행 상태 배지 글(프론트 고정). 상태가 늘면 분기 하나만 더한다.
String _generationStateText(MmReadGenerationState state) => switch (state) {
  MmReadGenerationState.runtimeRenderer => '실행 숫자 생성기',
  MmReadGenerationState.bankDecode => '은행 복원',
  MmReadGenerationState.draft => '초안',
};

/// 행 상태 꼬리표 색(판정 색이 아니라 출처 구분 — 그래서 배지 대신 꼬리표).
MmTagTone _generationStateTone(MmReadGenerationState state) => switch (state) {
  MmReadGenerationState.runtimeRenderer => MmTagTone.blue,
  MmReadGenerationState.bankDecode => MmTagTone.gray,
  MmReadGenerationState.draft => MmTagTone.pink,
};

/// 커버리지 수 이름(행 상태마다).
String _generationCountText(MmReadGenerationState state) => switch (state) {
  MmReadGenerationState.runtimeRenderer => '실행 숫자',
  MmReadGenerationState.bankDecode => '은행',
  MmReadGenerationState.draft => '초안',
};

/// 실행 그림 동등 배지(같음 · 다름 · 확인 안 함). 다름은 경고색.
MmStatus _generationParity(MmReadGenerationParity parity) => switch (parity) {
  MmReadGenerationParity.equal => (MmBadgeKind.ok, '같음'),
  MmReadGenerationParity.different => (MmBadgeKind.warn, '다름'),
  MmReadGenerationParity.notChecked => (MmBadgeKind.unknown, '확인 안 함'),
};

/// 커버리지 상태 꼬리표(생성 정의 있음 · 기존 ⑤ 생성기 · 원본 없음).
(String, MmTagTone) _generationCoverageTag(
  MmReadGenerationCoverageState state,
) => switch (state) {
  MmReadGenerationCoverageState.generated => ('생성 정의 있음', MmTagTone.blue),
  MmReadGenerationCoverageState.existingRecognitionGenerator => (
    '기존 ⑤ 생성기',
    MmTagTone.gray,
  ),
  MmReadGenerationCoverageState.missingSource => ('원본 없음', MmTagTone.warn),
};

/// ⑤ 세 번째 보기 "생성 검수(초안)"(MTW, `generation.get` v1 — CF 대조 2026-11-14 11:24, 사용자 결정 2026-11-14 · 11-17).
///
/// - 고정 안내 "생성 검수 그림은 실행 인식에 쓰이지 않습니다." 적용 · 승격 · 설치 버튼은 없다(`apply_supported: false`).
/// - 목록: 서버 검색(200자) · 상태 facet(서버 `filters` 그대로) · 비교 위치 facet(서버 `categories` 그대로, ⑤ 공용 고르기) ·
///   `더 보기`(cursor + 목록 snapshot, 100행). 조건이 바뀌면 처음부터 읽고 늦은 응답은 세대 번호로 버린다. StaleSnapshot은 한 번
///   처음부터 다시, 또 나면 오류 + 다시 읽기. 한 요청이 생성 모델을 다시 읽어 수 초 걸리므로(XB 실측 목록 3.07초 · 미리보기 3.00초,
///   stdio 한 줄씩) 그림을 저절로 불러오는 그리드 대신 표 + 고른 행 미리보기로 한다.
/// - ⑤ 공용 비교 위치가 `target.other`면 요청에서 빼고 안내한다.
/// - 행: 상태 꼬리표(출처)와 실행 동등 배지(같음 · 다름 · 확인 안 함)를 따로 보인다. 다름은 경고색 + 안내. 목록 SHA null은 '—'.
/// - 미리보기: 고른 행 id · 목록 snapshot으로 다시 읽어(목록 페이지와 상관없이 고를 수 있다) 그리기 전에 MMB와 같이 대조한다
///   (id · snapshot · base64 · 파일 SHA-256 · IHDR 크기 · 1 MiB · 2048 · 1,048,576). 다르면 그림을 막고 다른 항목을 보인다. 픽셀
///   SHA는 "대조 안 함". 실패(그림 null + 전용 사유) · 모르는 id(NotFound)는 미리보기 칸에만 보이고 목록은 그대로다.
/// - 상세: 이름 · 비교 위치 · 상태 · 실행 동등 · 생성 근거 한국어 뜻 · 크기 · recipe(키 · 값 그대로 — 해석 · 실행 0) · 원본 핀
///   (root · 상대 경로 · SHA 앞 12자).
/// - 커버리지(비교 위치별, 검색 · 필터와 무관): 위치 이름 · 상태 · 수(실행 숫자 · 은행 · 초안) · 사유 한국어. 기존 ⑤ 생성기 위치는
///   "⑤ 템플릿 목록에서 보기"로 그 위치의 템플릿 목록을 연다.
class _GenerationReview extends StatefulWidget {
  const _GenerationReview({
    super.key,
    required this.preview,
    required this.revision,
    required this.target,
    required this.onTarget,
    required this.onOpenTemplates,
  });

  final MetadataPreviewSource preview;
  final int revision;

  /// ⑤ 공용 비교 위치('' = 모든 위치).
  final String target;

  /// 이 보기에서 비교 위치를 고르면(⑤ 공용 고르기를 바꾼다 — 바뀐 [target]으로 다시 그려지며 처음부터 읽는다).
  final ValueChanged<String> onTarget;

  /// "⑤ 템플릿 목록에서 보기".
  final ValueChanged<String> onOpenTemplates;

  @override
  State<_GenerationReview> createState() => _GenerationReviewState();
}

class _GenerationReviewState extends State<_GenerationReview>
    with _MmServerList<_GenerationReview, MmGeneration> {
  final _search = TextEditingController();
  final Set<String> _filters = {};

  /// 목록 첫 Page의 snapshot(더 보기 · 미리보기 요청에 쓴다).
  String? _snapshot;

  // 미리보기(목록과 따로).
  MmGenerationRow? _picked;
  String? _pickedSnapshot;
  _Load<MmRead<MmGeneration>?>? _previewLoad;
  MmPngCheck? _check;
  int _previewGeneration = 0;
  int _zoom = 2;
  MmPngBackground _background = MmPngBackground.checker;

  /// ⑤ 공용 비교 위치가 이 계약의 32곳 밖인가(`target.other`) — 그러면 요청에서 뺀다.
  bool get _targetExcluded =>
      widget.target.isNotEmpty && !mmGenerationIsTarget(widget.target);

  /// 비교 위치가 요청에 실리는가.
  bool get _targetApplied => widget.target.isNotEmpty && !_targetExcluded;

  MmGenerationQuery get _query => MmGenerationQuery(
    query: _search.text,
    filterIds: _mmOrderedIds(
      _filters,
      serverPages.firstOrNull?.filters ?? const [],
    ),
    targetIds: [if (_targetApplied) widget.target],
  );

  @override
  Future<MmRead<MmGeneration>?> readServerPage(String? cursor) =>
      widget.preview.generationPage(
        _query,
        cursor: cursor,
        // 더 보기는 목록 첫 Page의 snapshot과 함께 보낸다(계약 — cursor에는 snapshot이 필요하다).
        snapshotId: cursor == null ? null : _snapshot,
      );

  @override
  String? serverNextCursor(MmGeneration page) => page.nextCursor;

  @override
  void onServerFirstPage(MmGeneration page) => _snapshot = page.snapshotId;

  @override
  void initState() {
    super.initState();
    serverRestart();
  }

  @override
  void didUpdateWidget(_GenerationReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      _unpick();
      serverRestart();
    } else if (oldWidget.target != widget.target) {
      // 공용 비교 위치가 바뀌었다 — 목록만 처음부터(미리보기는 그대로 — 목록과 따로 고른다).
      serverRestart();
    }
  }

  @override
  void dispose() {
    serverDispose();
    _previewGeneration += 1;
    _search.dispose();
    super.dispose();
  }

  /// 선택을 풀고 진행 중 미리보기 결과를 버린다.
  void _unpick() {
    _previewGeneration += 1;
    _picked = null;
    _pickedSnapshot = null;
    _previewLoad = null;
    _check = null;
  }

  /// 목록 조건을 바꾸고 처음부터 읽는다(미리보기는 그대로).
  void _change(VoidCallback change) => setState(() {
    change();
    serverRestart();
  });

  /// "전체": 상태 고르기를 풀고, 비교 위치가 실려 있으면 ⑤ 공용 고르기도 푼다(그때는 다시 그려지며 한 번 읽는다).
  void _clearAll() {
    if (_targetApplied) {
      setState(_filters.clear);
      widget.onTarget('');
    } else {
      _change(_filters.clear);
    }
  }

  /// 행을 고르면 그 생성 정의 미리보기를 다시 부른다(목록 첫 Page snapshot, 지금 목록 조건 · cursor null · 1행).
  void _pick(MmGenerationRow row) {
    final snapshot = _snapshot;
    final generation = ++_previewGeneration;
    setState(() {
      _picked = row;
      _pickedSnapshot = snapshot;
      _check = null;
      _previewLoad = snapshot == null ? null : const _Load.loading();
    });
    if (snapshot == null) return;
    widget.preview
        .generationPage(
          _query,
          previewId: row.id,
          snapshotId: snapshot,
          limit: 1,
        )
        .then(
          (read) {
            if (!mounted || generation != _previewGeneration) return;
            final check = _verify(read, row.id, snapshot);
            setState(() {
              _previewLoad = _Load.value(read);
              _check = check;
            });
          },
          onError: (Object error) {
            if (!mounted || generation != _previewGeneration) return;
            if (error is MmReadRemoteError &&
                error.type == MmReadErrorType.staleSnapshot) {
              // 고른 사이 자료가 바뀌었다 — 목록부터 다시 읽고 선택을 푼다.
              setState(() {
                _unpick();
                serverRestart();
              });
              return;
            }
            setState(() => _previewLoad = _Load.error(error));
          },
        );
  }

  /// 그림이 있는 미리보기를 그리기 전에 대조한다(그림이 없으면 null — 실패 상태로 그린다).
  static MmPngCheck? _verify(
    MmRead<MmGeneration>? read,
    String templateId,
    String snapshot,
  ) {
    final data = read?.data;
    final preview = data?.preview;
    final image = preview?.image;
    if (data == null || preview == null || image == null) return null;
    return mmCheckTemplatePng(
      responseTemplateId: preview.templateId,
      responseSnapshotId: preview.snapshotId,
      expectedTemplateId: templateId,
      expectedSnapshotId: snapshot,
      pageSnapshotId: data.snapshotId,
      data: image.data,
      sha256: image.sha256,
      width: image.width,
      height: image.height,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final first = serverPending ? null : serverPages.firstOrNull;
      return Column(
        key: const ValueKey('mm-generation'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _notices(),
          const SizedBox(height: 10),
          Expanded(
            child: _panes([
              _Pane(_listSection(first)),
              _Pane(
                _previewPane(first),
                width: _paneWidth(width, 0.3, 300, 620),
              ),
              _Pane(
                _coverageSection(first),
                width: _paneWidth(width, 0.24, 260, 520),
              ),
            ]),
          ),
        ],
      );
    },
  );

  /// 고정 안내 줄(+ `target.other` 안내).
  Widget _notices() => MmTile(
    key: const ValueKey('mm-generation-notice'),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const MmBadge(MmBadgeKind.unknown, label: '실행 인식 미적용', small: true),
        const Text(
          _generationNotice,
          key: ValueKey('mm-generation-fixed-notice'),
          style: mmStrongStyle,
        ),
        if (_targetExcluded)
          Row(
            key: const ValueKey('mm-generation-other-notice'),
            mainAxisSize: MainAxisSize.min,
            children: [
              const MmBadge(MmBadgeKind.warn, label: '비교 위치', small: true),
              const SizedBox(width: 6),
              Flexible(
                child: mmText(_generationOtherNotice, style: mmMutedStyle),
              ),
            ],
          ),
      ],
    ),
  );

  /// 목록 자리 안내(준비 전 · 실패 · unavailable · 읽는 중). 표를 그릴 수 있으면 null.
  Widget? _listNotice(MmGeneration? first) {
    if (serverPending) return const MmPendingState(what: '생성 검수 목록');
    if (serverError case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _mmListFailure(
          error,
          keyPrefix: 'mm-generation',
          onRetry: () => setState(serverRestart),
        ),
      );
    }
    final read = serverRead;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return KeyedSubtree(
        key: const ValueKey('mm-generation-unavailable'),
        child: _MmUnavailableState(
          reasons: read.reasons,
          keyName: 'generation',
        ),
      );
    }
    if (serverLoading || first == null) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(
          key: ValueKey('mm-generation-loading'),
          minHeight: 2,
        ),
      );
    }
    return null;
  }

  /// 목록 밖 칸(미리보기 · 커버리지)의 자리 안내. 그릴 수 있으면 null.
  Widget? _paneNotice(
    MmGeneration? first, {
    required String what,
    required String keyName,
  }) {
    if (serverPending) return MmPendingState(what: what);
    final read = serverRead;
    if (read != null && read.availability == MmReadAvailability.unavailable) {
      return _MmUnavailableState(reasons: read.reasons, keyName: keyName);
    }
    if (serverError != null) {
      return const MmEmptyTable(
        title: '목록을 읽지 못했습니다',
        message: '목록 칸의 다시 읽기로 처음부터 읽습니다',
      );
    }
    if (first == null) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    return null;
  }

  // --- 목록 -----------------------------------------------------------------------

  Widget _listSection(MmGeneration? first) {
    final rows = [for (final page in serverPages) ...page.rows];
    final last = serverLast;
    final picked = _picked?.id;
    final notice = _listNotice(first);
    final targets = first?.targets ?? const <MmFacet>[];
    String count(int? value) => value == null ? '—' : '$value';
    return MmSection(
      key: const ValueKey('mm-generation-list'),
      title: '생성 검수 목록',
      subtitle: '검수용 생성 정의 · 서버 목록',
      badges: [
        if (serverPending) const MmPendingBadge(),
        if (serverRead?.partial == true)
          KeyedSubtree(
            key: const ValueKey('mm-generation-partial'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _mmPartialBadges(serverRead, key: 'generation'),
            ),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MmSearchField(
                key: const ValueKey('mm-generation-search'),
                controller: _search,
                hint: '생성 정의 id · 이름 · 위치 검색',
                width: 240,
                maxLength: mmReadQueryMaxLength,
                onChanged: (_) => _change(() {}),
              ),
              SizedBox(
                width: 360,
                child: Row(
                  children: [
                    mmText('비교 위치', style: mmCapStyle),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButton<String>(
                        key: const ValueKey('mm-generation-target'),
                        value: widget.target,
                        isExpanded: true,
                        isDense: true,
                        menuMaxHeight: 420,
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('모든 비교 위치'),
                          ),
                          for (final facet in targets)
                            DropdownMenuItem(
                              value: facet.id,
                              child: Text(
                                '${facet.label} · ${count(facet.count)}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          if (widget.target.isNotEmpty &&
                              !targets.any((f) => f.id == widget.target))
                            DropdownMenuItem(
                              value: widget.target,
                              child: Text(
                                _targetExcluded
                                    ? '기타(미확인) · 생성 검수에 없음'
                                    : '선택 위치 · 자료 없음',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null || value == widget.target) return;
                          widget.onTarget(value);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MmFilterChip(
                key: const ValueKey('mm-generation-filter-all'),
                label: '전체',
                count: count(last?.total),
                selected: _filters.isEmpty && !_targetApplied,
                onChanged: (_) => _clearAll(),
              ),
              for (final facet in first?.filters ?? const <MmFacet>[])
                MmFilterChip(
                  key: ValueKey('mm-generation-filter-${facet.id}'),
                  label: facet.label,
                  count: count(facet.count),
                  selected: _filters.contains(facet.id),
                  onChanged: (on) => _change(
                    () =>
                        on ? _filters.add(facet.id) : _filters.remove(facet.id),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child:
                notice ??
                MmTable(
                  keyPrefix: 'mm-generation-table',
                  rowHeight: 40,
                  columns: const [
                    MmColumn('생성 정의', flex: 3),
                    MmColumn('비교 위치', flex: 2, hideBelow: 760),
                    MmColumn('상태', width: 128),
                    MmColumn('실행 동등', width: 108),
                    MmColumn('크기', width: 92, hideBelow: 640),
                    MmColumn('PNG SHA', width: 120, hideBelow: 980),
                    MmColumn('픽셀 SHA', width: 120, hideBelow: 1100),
                  ],
                  rowCount: rows.length,
                  rowKey: (index) =>
                      ValueKey('mm-generation-row-${rows[index].id}'),
                  toneOf: (index) {
                    final row = rows[index];
                    if (row.id == picked) return MmRowTone.selected;
                    if (row.parity == MmReadGenerationParity.different) {
                      return MmRowTone.warn;
                    }
                    return MmRowTone.normal;
                  },
                  onTap: (index) => _pick(rows[index]),
                  cells: (index) => _cells(rows[index], first),
                  empty: const MmEmptyTable(
                    key: ValueKey('mm-generation-empty'),
                    title: '조건에 맞는 생성 정의가 없습니다',
                  ),
                ),
          ),
          const SizedBox(height: 6),
          _mmMoreFooter(
            keyPrefix: 'mm-generation',
            shown: rows.length,
            total: last?.total,
            hasMore: serverHasMore,
            loading: serverMoreLoading,
            error: serverMoreError,
            onMore: serverMore,
            note: '정렬: 서버 순서 · 행을 고르면 미리보기',
          ),
        ],
      ),
    );
  }

  /// 행 칸: 이름 · id / 비교 위치 / 상태 꼬리표 / 실행 동등 배지 / 크기 / PNG SHA / 픽셀 SHA(생성 전 null은 '—').
  List<Widget> _cells(MmGenerationRow row, MmGeneration? first) {
    final dimensions = row.dimensions;
    final png = row.pngSha256;
    final pixel = row.pixelSha256;
    final parity = _generationParity(row.parity);
    return [
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mmText(row.label, style: mmStrongStyle),
          mmText(
            row.id,
            style: mmMonoStyle.copyWith(fontSize: AppType.captionSize),
          ),
        ],
      ),
      mmText(first?.targetLabel(row.target) ?? row.target),
      mmFit(
        MmTag(
          _generationStateText(row.state),
          key: ValueKey('mm-generation-state-${row.id}'),
          tone: _generationStateTone(row.state),
        ),
      ),
      mmFit(
        Tooltip(
          message: row.parity == MmReadGenerationParity.different
              ? _generationDifferentNotice
              : parity.$2,
          child: MmBadge(
            parity.$1,
            key: ValueKey('mm-generation-parity-${row.id}'),
            label: parity.$2,
            small: true,
          ),
        ),
      ),
      mmText(dimensions == null ? '—' : '${dimensions.$1} × ${dimensions.$2}'),
      mmText(
        png == null ? '—' : _shortHash(png),
        style: png == null ? mmMutedStyle : mmMonoStyle,
      ),
      mmText(
        pixel == null ? '—' : _shortHash(pixel),
        style: pixel == null ? mmMutedStyle : mmMonoStyle,
      ),
    ];
  }

  // --- 미리보기 · 상세 -------------------------------------------------------------

  Widget _previewPane(MmGeneration? first) {
    final picked = _picked;
    final notice = picked == null
        ? _paneNotice(
            first,
            what: '생성 검수 미리보기',
            keyName: 'generation-preview-pane',
          )
        : null;
    return MmSection(
      key: const ValueKey('mm-generation-preview'),
      title: picked == null ? '미리보기' : picked.label,
      subtitle: picked == null ? '생성 정의 상세' : picked.id,
      child: _ScrollBody(
        keyPrefix: 'mm-generation-preview',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (picked == null)
              notice ??
                  const MmEmptyTable(
                    key: ValueKey('mm-generation-preview-empty'),
                    title: '목록에서 생성 정의를 고르세요',
                  )
            else ...[
              _previewImage(picked),
              const MmCaption('생성 정의 상세'),
              _detail(picked, first),
              const MmCaption('만든 조건 (recipe) · 받은 그대로'),
              _recipe(picked),
              const MmCaption('원본 핀'),
              _pins(picked),
            ],
          ],
        ),
      ),
    );
  }

  /// 미리보기 칸(검증 통과면 그림, 아니면 실패 · 차단 안내). 목록 availability와 따로다.
  Widget _previewImage(MmGenerationRow picked) {
    final load = _previewLoad;
    if (load == null) {
      return const _Notice(
        key: ValueKey('mm-generation-preview-nosnapshot'),
        chip: '미리보기 없음',
        message: '목록 snapshot이 없어 미리보기를 요청하지 않았습니다.',
      );
    }
    if (load.loading) {
      return const LinearProgressIndicator(
        key: ValueKey('mm-generation-preview-loading'),
        minHeight: 2,
      );
    }
    if (load.error case final error?) {
      return _failure(
        error,
        key: const ValueKey('mm-generation-preview-error'),
        emptyChip: '빈 상태',
        onRetry: () => _pick(picked),
      );
    }
    final read = load.value;
    final data = read?.data;
    if (read == null) return const MmPendingState(what: '생성 검수 미리보기');
    if (data == null) {
      return _MmUnavailableState(
        reasons: read.reasons,
        keyName: 'generation-preview',
      );
    }
    final preview = data.preview;
    if (preview == null) {
      return _blocked(['응답에 미리보기가 없습니다']);
    }
    final image = preview.image;
    if (image == null) {
      // 미리보기 실패(목록 · availability는 그대로).
      final mismatch = [
        if (preview.templateId != picked.id) '응답 생성 정의 id가 고른 행과 다릅니다',
        if (preview.snapshotId != _pickedSnapshot)
          '응답 snapshot이 목록 snapshot과 다릅니다',
      ];
      return Column(
        key: const ValueKey('mm-generation-preview-failed'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MmTopIssue(kind: preview.status.$1, text: preview.status.$2),
          for (final reason in preview.reasons)
            mmText(reason.text, style: mmMutedStyle),
          for (final problem in mismatch)
            mmText(
              problem,
              style: mmMutedStyle.copyWith(color: MmColors.blockedText),
            ),
        ],
      );
    }
    final check = _check;
    final bytes = check?.bytes;
    if (check == null || !check.ok || bytes == null) {
      return _blocked(check?.problems ?? const ['검증하지 않았습니다']);
    }
    return Column(
      key: const ValueKey('mm-generation-preview-ok'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            mmText('확대', style: mmCapStyle),
            SkewSegmented<int>(
              key: const ValueKey('mm-generation-zoom'),
              height: 28,
              fontSize: AppType.bodySmallSize,
              horizontalPadding: 10,
              segments: [
                for (final zoom in mmPngZooms)
                  SkewSegment(value: zoom, label: '$zoom×'),
              ],
              selected: _zoom,
              onChanged: (zoom) => setState(() => _zoom = zoom),
            ),
            mmText('배경', style: mmCapStyle),
            SkewSegmented<MmPngBackground>(
              key: const ValueKey('mm-generation-background'),
              height: 28,
              fontSize: AppType.bodySmallSize,
              horizontalPadding: 10,
              segments: [
                for (final background in MmPngBackground.values)
                  SkewSegment(value: background, label: background.label),
              ],
              selected: _background,
              onChanged: (background) =>
                  setState(() => _background = background),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 300,
          child: MmTemplateImage(
            bytes: bytes,
            width: image.width,
            height: image.height,
            zoom: _zoom,
            background: _background,
          ),
        ),
        const SizedBox(height: 10),
        _factTile(key: const ValueKey('mm-generation-preview-facts'), [
          MmFact('상태', badge: preview.status),
          MmFact('크기', value: '${image.width} × ${image.height}'),
          MmFact(
            '파일 SHA-256',
            value: _shortHash(image.sha256),
            mono: true,
            badge: const (MmBadgeKind.ok, '대조 일치'),
          ),
          MmFact(
            '픽셀 SHA-256',
            value: _shortHash(image.pixelSha256),
            mono: true,
            badge: const (MmBadgeKind.unknown, '대조 안 함'),
          ),
          MmFact('snapshot', value: _shortHash(preview.snapshotId), mono: true),
        ], labelWidth: 120),
      ],
    );
  }

  Widget _blocked(List<String> problems) => Column(
    key: const ValueKey('mm-generation-preview-blocked'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const MmTopIssue(kind: MmBadgeKind.blocked, text: '미리보기를 확인할 수 없습니다'),
      for (final problem in problems)
        mmText(
          '· $problem',
          style: mmMutedStyle.copyWith(color: MmColors.blockedText),
        ),
    ],
  );

  /// 상세: 이름 · id · 비교 위치 · 상태 · 실행 동등 · 생성 근거(한국어 뜻) · 크기 · 목록 SHA · 서버 상태.
  Widget _detail(MmGenerationRow row, MmGeneration? first) {
    final dimensions = row.dimensions;
    final png = row.pngSha256;
    final pixel = row.pixelSha256;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (row.parity == MmReadGenerationParity.different) ...[
          const MmTopIssue(
            key: ValueKey('mm-generation-different'),
            kind: MmBadgeKind.warn,
            text: _generationDifferentNotice,
          ),
          const SizedBox(height: 8),
        ],
        _factTile(key: const ValueKey('mm-generation-detail'), [
          MmFact('이름', value: row.label),
          MmFact('id', value: row.id, mono: true),
          MmFact(
            '비교 위치',
            value: first?.targetLabel(row.target) ?? row.target,
            note: row.target,
          ),
          MmFact(
            '상태',
            value: _generationStateText(row.state),
            note: row.state.wire,
          ),
          MmFact('실행 동등', badge: _generationParity(row.parity)),
          MmFact('생성 근거', value: row.basis.text),
          MmFact(
            '크기',
            value: dimensions == null
                ? null
                : '${dimensions.$1} × ${dimensions.$2}',
          ),
          MmFact(
            'PNG SHA-256',
            value: png == null ? null : _shortHash(png),
            mono: true,
          ),
          MmFact(
            '픽셀 SHA-256',
            value: pixel == null ? null : _shortHash(pixel),
            mono: true,
          ),
          MmFact('서버 상태', badge: row.status),
        ], labelWidth: 110),
      ],
    );
  }

  /// recipe 키 · 값(받은 그대로 — 화면은 해석 · 실행하지 않는다).
  Widget _recipe(MmGenerationRow row) =>
      _factTile(key: const ValueKey('mm-generation-recipe'), [
        MmFact('kind', value: row.recipe.kind.wire, mono: true),
        for (final (key, value) in row.recipe.entries)
          MmFact(key, value: value, mono: true),
      ], labelWidth: 150);

  /// 원본 핀(root · 상대 경로 · SHA 앞 12자).
  Widget _pins(MmGenerationRow row) => MmTile(
    key: const ValueKey('mm-generation-pins'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (row.recipe.pins.isEmpty)
          const MmKeyValueRow(
            label: '핀',
            value: Text('—', style: mmMutedStyle),
          ),
        for (final (key, pin) in row.recipe.pins)
          MmKeyValueRow(
            label: key,
            labelWidth: 150,
            value: Tooltip(
              message: '${pin.root} · ${pin.path} · ${pin.sha256}',
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${pin.root} · ', style: mmMutedStyle),
                    TextSpan(text: pin.path, style: mmMonoStyle),
                    TextSpan(
                      text: ' · ${_shortHash(pin.sha256)}',
                      style: mmMutedStyle,
                    ),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    ),
  );

  // --- 커버리지 --------------------------------------------------------------------

  Widget _coverageSection(MmGeneration? first) {
    final coverage = first?.coverage ?? const <MmGenerationCoverage>[];
    final notice = _paneNotice(
      first,
      what: '비교 위치별 커버리지',
      keyName: 'generation-coverage',
    );
    return MmSection(
      key: const ValueKey('mm-generation-coverage'),
      title: '비교 위치별 커버리지',
      subtitle: first == null
          ? '생성 검수 목록과 같은 응답'
          : '${coverage.length}곳 · 검색 · 필터와 무관',
      child: _ScrollBody(
        keyPrefix: 'mm-generation-coverage',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (notice != null)
              notice
            else
              for (final item in coverage)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _coverageTile(item),
                ),
          ],
        ),
      ),
    );
  }

  Widget _coverageTile(MmGenerationCoverage item) {
    final (tag, tone) = _generationCoverageTag(item.state);
    return MmTile(
      key: ValueKey('mm-generation-coverage-${item.target}'),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: mmText(item.label, style: mmStrongStyle)),
              const SizedBox(width: 8),
              Flexible(child: mmFit(MmTag(tag, tone: tone, height: 20))),
            ],
          ),
          const SizedBox(height: 2),
          mmText(
            item.target,
            style: mmMonoStyle.copyWith(fontSize: AppType.captionSize),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              for (final state in MmReadGenerationState.values)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${_generationCountText(state)} ',
                        style: mmMutedStyle,
                      ),
                      TextSpan(
                        text: '${item.counts[state] ?? '—'}',
                        style: mmStrongStyle,
                      ),
                    ],
                  ),
                  maxLines: 1,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            item.reason.text,
            key: ValueKey('mm-generation-coverage-reason-${item.target}'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: mmMutedStyle,
          ),
          if (item.state ==
              MmReadGenerationCoverageState.existingRecognitionGenerator) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: mmFit(
                MmButton(
                  key: ValueKey('mm-generation-open-templates-${item.target}'),
                  label: '⑤ 템플릿 목록에서 보기',
                  icon: Icons.open_in_new,
                  height: 30,
                  onPressed: () => widget.onOpenTemplates(item.target),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
