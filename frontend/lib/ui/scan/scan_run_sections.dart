part of 'scan_tab_sections.dart';

// 학생 진행 화면 3섹션(FE8-g2, 시안 Scan-Student-Run, I-scan §3). 섹션 path · 레일은 고르기와 같다.
// - 왼쪽 레일: 고르기와 같고 최근 스캔 첫 행에 지금 실행(`.btn.sel-pink`)을 넣는다. 진행 중에는 창을 바꾸지 않는다(창 행 ·
//   `게임 창 다시 선택`을 끈다 — 예전 스캔 화면도 진행 중에는 창 선택을 껐다).
// - 가운데: 제목 줄(제목 + (i) + 백그라운드 칩 + 일시정지/이어서 + 중지), 큰 진행 수치, 진행 막대, `지금 읽는 학생` · `지금까지`
//   타일, `방금 읽은 학생` 행 6개, 각주(일시정지 사유 · 세션 오류도 이 자리). CP1b: 입력 전용 구간이 열려 있는 동안은
//   `방금 읽은 학생` 자리를 확인 패널([_InputSectionPanel])이 대신한다.
// - 오른쪽: `확인 필요`(진행 중에는 셀 수 없어 '—'), `백그라운드 스캔` 3줄, `다른 탭에서 보이는 모습`(머리글 칩 예시), 아래 버튼 2개.
// 값은 FB-10 고정 범위만 쓴다([ScanRunNumbers] · [scanRunVisible] 등, scan_run_logic.dart).

/// 학생 진행 3섹션. [onOpenStudents]가 없으면 `학생 탭으로 이동`을 끈다(셸 연결은 app_shell 몫).
class ScanRunWorkspace extends StatelessWidget {
  const ScanRunWorkspace({super.key, required this.view, this.onOpenStudents});

  final ScanPickView view;
  final VoidCallback? onOpenStudents;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      // 시안 그리기 순서: 가운데 → 왼쪽 → 오른쪽.
      return Stack(
        children: [
          Positioned.fill(
            child: ScanSectionMotion(
              slot: ScanSectionSlot.center,
              child: _RunSection(size: size, view: view),
            ),
          ),
          Positioned.fill(
            child: ScanSectionMotion(
              slot: ScanSectionSlot.left,
              child: _RailSection(size: size, view: view, live: true),
            ),
          ),
          Positioned.fill(
            child: ScanSectionMotion(
              slot: ScanSectionSlot.right,
              child: _RunDetailSection(
                size: size,
                view: view,
                onOpenStudents: onOpenStudents,
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// 레일 최근 스캔 첫 행: 지금 실행(시안 `학생 전체 · 진행 중 / 34 / 128명 / 백그라운드`, `.btn.sel-pink`). 누를 수 없다.
class _LiveRecentRow extends StatelessWidget {
  const _LiveRecentRow({required this.controller});

  final ScanSessionController controller;

  @override
  Widget build(BuildContext context) {
    final row = scanRunRecentRow(controller);
    return _RailRow(
      key: const ValueKey('scan-recent-row-live'),
      height: ScanMetrics.recentHeight,
      variant: RailButtonVariant.selectedPink,
      semanticLabel: '${row.title} · ${row.subtitle} · 게임 창 사용',
      onPressed: null,
      child: Row(
        children: [
          const Icon(Icons.person_outline, size: 16, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.title,
                  key: const ValueKey('scan-recent-row-live-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.bodyPlusSize,
                    weight: AppType.bold,
                    height: 1.2,
                  ),
                ),
                Text(
                  row.subtitle,
                  key: const ValueKey('scan-recent-row-live-count'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(AppType.captionPlusSize, color: _muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const BaChip(label: '게임 창 사용'),
        ],
      ),
    );
  }
}

// --- 세로 맞춤(S6FL2) ----------------------------------------------------------------

/// S6FL2: 섹션 안 세로 줄 하나(시안 좌표 위 [top] · 높이 [height]). [droppable]은 마지막 수단에서 아래부터 뺄 수 있는 줄,
/// [shrinkable]은 마지막 수단에서 남은 높이까지 줄일 수 있는 줄이다.
class _FitRow {
  const _FitRow(
    this.top,
    this.height, {
    this.droppable = false,
    this.shrinkable = false,
  });

  final double top;
  final double height;
  final bool droppable;
  final bool shrinkable;
}

/// S6FL2: 섹션 세로 맞춤(사용자 결정 2026-11-05). 시안 위치 × [scale]로 놓아 마지막 줄이 섹션 높이 안에 끝나면 지금 배치
/// 그대로다(같은 식 — 픽셀 같음). 아니면(배너로 섹션이 낮아져 scale 하한 0.4에 걸림) 요소 높이 · 글자는 [scale] 그대로 두고
/// 줄 사이 세로 간격만 같은 비율로 줄인다. 간격 0으로도 넘치면 [_FitRow.droppable] 줄을 아래부터 빼고, 그래도 넘치면
/// [_FitRow.shrinkable] 줄을 남은 높이까지 줄인다(그 밖은 섹션 clip에 맡긴다).
class _SectionFit {
  _SectionFit._(this._tops, this._heights, this.fitted);

  factory _SectionFit({
    required double top,
    required double height,
    required double scale,
    required List<_FitRow> rows,
  }) {
    final last = rows.last;
    if ((last.top + last.height) * scale <= height) {
      return _SectionFit._(
        [for (final row in rows) top + row.top * scale],
        [for (final row in rows) row.height * scale],
        false,
      );
    }
    final kept = [for (final _ in rows) true];
    final sizes = [for (final row in rows) row.height];
    final room = height / scale;
    double used() => [
      for (final (i, size) in sizes.indexed)
        if (kept[i]) size,
    ].fold(0.0, (sum, size) => sum + size);
    var gaps = 0.0;
    var end = 0.0;
    for (final row in rows) {
      gaps += math.max(0.0, row.top - end);
      end = row.top + row.height;
    }
    var spacing = gaps <= 0 ? 0.0 : ((room - used()) / gaps).clamp(0.0, 1.0);
    if (used() > room) {
      spacing = 0;
      for (var i = rows.length - 1; i >= 0 && used() > room; i -= 1) {
        if (rows[i].droppable) kept[i] = false;
      }
      for (var i = 0; i < rows.length && used() > room; i += 1) {
        if (rows[i].shrinkable && kept[i]) {
          sizes[i] = math.max(0.0, sizes[i] - (used() - room));
        }
      }
    }
    final tops = <double?>[];
    final heights = <double>[];
    var y = 0.0;
    end = 0.0;
    for (final (i, row) in rows.indexed) {
      y += math.max(0.0, row.top - end) * spacing;
      end = row.top + row.height;
      if (!kept[i]) {
        tops.add(null);
        heights.add(0);
        continue;
      }
      tops.add(top + y * scale);
      heights.add(sizes[i] * scale);
      y += sizes[i];
    }
    return _SectionFit._(tops, heights, true);
  }

  final List<double?> _tops;
  final List<double> _heights;

  /// 지금 배치로는 넘쳐서 간격을 줄였는가(false면 지금 배치 그대로).
  final bool fitted;

  /// [index] 줄의 화면 위 y(마지막 수단으로 뺐으면 null).
  double? top(int index) => _tops[index];

  /// [index] 줄의 화면 높이.
  double height(int index) => _heights[index];

  /// [index] 줄이 시안 높이 [designHeight]보다 줄었는가([scale] 기준).
  bool shrunk(int index, double designHeight, double scale) =>
      _heights[index] < designHeight * scale;
}

// --- 가운데 진행 ------------------------------------------------------------------

class _RunSection extends StatelessWidget {
  const _RunSection({required this.size, required this.view});

  final Size size;
  final ScanPickView view;

  @override
  Widget build(BuildContext context) {
    final controller = view.controller;
    final points = _polygon(size, scanPickSectionId);
    final top = points[0].dy;
    final bottom = points[3].dy;
    final scale = ScanMetrics.scaleFor(bottom - top);
    double leftEdge(double y) => _edgeX(points[0], points[3], y);
    double rightEdge(double y) => _edgeX(points[1], points[2], y);
    final sectionPhase = controller.inputSectionPhase;
    // S6FL2: 줄 순서 = 제목 · 큰 수치 · 막대 · 타일 · (확인 패널 | 머리 + 행 6개) · 각주.
    final fit = _SectionFit(
      top: top,
      height: bottom - top,
      scale: scale,
      rows: [
        const _FitRow(ScanMetrics.titleTop, ScanMetrics.titleHeight),
        const _FitRow(ScanMetrics.runNumbersTop, ScanMetrics.runNumbersHeight),
        const _FitRow(ScanMetrics.runBarTop, ScanMetrics.runBarHeight),
        const _FitRow(ScanMetrics.runTileTop, ScanMetrics.runTileHeight),
        if (sectionPhase != null)
          const _FitRow(
            ScanMetrics.runRecentHeaderTop,
            _inputSectionPanelHeight,
            shrinkable: true,
          )
        else ...[
          const _FitRow(
            ScanMetrics.runRecentHeaderTop,
            ScanMetrics.labelHeight,
          ),
          for (var i = 0; i < scanRunRecentRows; i += 1)
            _FitRow(
              ScanMetrics.runRecentTop + ScanMetrics.runRecentPitch * i,
              ScanMetrics.runRecentHeight,
              droppable: true,
            ),
        ],
        const _FitRow(ScanMetrics.runNoteTop, ScanMetrics.runNoteHeight),
      ],
    );
    const recentSlot = 5;
    final noteSlot = sectionPhase != null ? 5 : 5 + scanRunRecentRows;

    /// 줄 하나(왼쪽은 줄 아래 높이의 사선에서, 오른쪽은 줄 위 높이의 사선에서 [gap]). [slot]은 [fit] 줄 번호.
    Rect band(int slot, double gap) {
      final y = fit.top(slot)!;
      final h = fit.height(slot);
      final left = leftEdge(y + h) + gap;
      return Rect.fromLTRB(left, y, math.max(left, rightEdge(y) - gap), y + h);
    }

    Widget scaled(Rect rect, Widget child, {Key? key}) => Positioned.fromRect(
      key: key,
      rect: rect,
      child: SectionScaledBox(scale: scale, child: child),
    );

    final numbers = ScanRunNumbers(
      current: controller.progressCurrent,
      total: controller.progressTotal,
      mode: scanRunMode(controller),
    );
    final session = controller.session;
    final remaining = numbers.remaining(
      startedAt: session == null
          ? null
          : controller.recentDetail(session)?.startedAt,
      now: controller.now(),
    );
    final observed = controller.observedStudentIds;
    final titleLeft = points[0].dx + ScanMetrics.titleLeftInset;
    final titleRight = points[1].dx - ScanMetrics.titleRightInset;
    final children = <Widget>[
      Positioned(
        left: titleLeft,
        top: fit.top(0),
        width: math.max(0.0, titleRight - titleLeft),
        height: fit.height(0),
        child: SectionScaledBox(
          scale: scale,
          child: _RunTitleRow(controller: controller),
        ),
      ),
      scaled(
        band(1, ScanMetrics.runNumbersEdgeGap),
        _RunNumbers(numbers: numbers, remaining: remaining),
      ),
      scaled(
        band(2, ScanMetrics.runBarEdgeGap),
        Center(
          child: SkewBar(
            key: const ValueKey('scan-run-bar'),
            fraction: numbers.fraction,
            color: AppColors.accent,
            height: ScanMetrics.runBarTrackHeight,
            style: const SkewBarStyle(
              trackColor: Color.fromRGBO(255, 255, 255, 0.08),
            ),
          ),
        ),
      ),
      ..._tiles(band(3, ScanMetrics.bandEdgeGap), scale, numbers),
      if (sectionPhase != null)
        scaled(
          band(4, ScanMetrics.bandEdgeGap),
          _InputSectionPanel(
            key: const ValueKey('scan-input-section-panel'),
            controller: controller,
            phase: sectionPhase,
            scroll: fit.shrunk(4, _inputSectionPanelHeight, scale),
          ),
        )
      else ...[
        scaled(
          band(4, ScanMetrics.labelEdgeGap),
          _RunRecentHeader(caption: scanRunRecentCaption(observed.length)),
        ),
        if (observed.isEmpty && fit.top(recentSlot) != null)
          scaled(
            band(recentSlot, ScanMetrics.bandEdgeGap),
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '아직 읽은 학생이 없습니다.',
                  key: const ValueKey('scan-run-recent-empty'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(AppType.bodySize, color: _muted),
                ),
              ),
            ),
          ),
        for (final (index, studentId)
            in observed.take(scanRunRecentRows).indexed)
          // S6FL2: 마지막 수단으로 뺀 행은 그리지 않는다(아래부터).
          if (fit.top(recentSlot + index) != null)
            scaled(
              band(recentSlot + index, ScanMetrics.bandEdgeGap),
              _RunStudentRow(
                studentId: studentId,
                name: scanStudentName(studentId, controller.studentCatalog),
              ),
              key: ValueKey('scan-run-recent-$studentId'),
            ),
      ],
      scaled(
        band(noteSlot, ScanMetrics.labelEdgeGap),
        _RunNote(controller: controller),
      ),
    ];
    return SectionFrame(
      section: scanSection(scanPickSectionId),
      surfaceKey: const ValueKey('scan-run-surface'),
      children: children,
    );
  }

  /// `지금 읽는 학생` · `지금까지` 타일: 폭 비율 669.6 : 826.9, 평행사변형 변 사이 [ScanMetrics.studentTileGap].
  List<Widget> _tiles(Rect band, double scale, ScanRunNumbers numbers) {
    final controller = view.controller;
    final cut = diagonalCutDepth(band.height);
    final gap = ScanMetrics.studentTileGap * scale;
    final total = band.width + cut - gap;
    final liveWidth =
        total *
        ScanMetrics.runLiveTileWidth /
        (ScanMetrics.runLiveTileWidth + ScanMetrics.runSoFarTileWidth);
    final liveId = controller.liveFeedbackStudentId;
    return [
      Positioned(
        key: const ValueKey('scan-run-live-tile'),
        left: band.left,
        top: band.top,
        width: liveWidth,
        height: band.height,
        child: SectionScaledBox(
          scale: scale,
          child: _RunTile(
            child: _LiveStudent(
              studentId: liveId,
              name: liveId == null
                  ? '—'
                  : scanStudentName(liveId, controller.studentCatalog),
            ),
          ),
        ),
      ),
      Positioned.fromRect(
        key: const ValueKey('scan-run-so-far-tile'),
        rect: Rect.fromLTRB(
          band.left + liveWidth - cut + gap,
          band.top,
          band.right,
          band.bottom,
        ),
        child: SectionScaledBox(
          scale: scale,
          child: _RunTile(child: _SoFar(numbers: numbers)),
        ),
      ),
    ];
  }
}

/// 제목 줄: 제목 + (i) · 백그라운드 칩(일시정지면 wn `일시정지`) · 일시정지/이어서(FD-142, fb10a) · 중지.
class _RunTitleRow extends StatelessWidget {
  const _RunTitleRow({required this.controller});

  final ScanSessionController controller;

  @override
  Widget build(BuildContext context) {
    final running = controller.stage == ScanSessionStage.running;
    final control = controller.control;
    final paused = running && control == ScannerControlState.paused;
    // R-42: 자동 재개 대기는 '이어서' 없이 '멈춘 채 두기'(R-86 · 누르면 사용자 일시정지로 바뀐다)다.
    final autoWait = controller.autoResumeWait;
    final resumes = paused && !autoWait;
    final VoidCallback? onPause = !running || controller.controlBusy
        ? null
        : switch (control) {
            ScannerControlState.paused when autoWait => () => unawaited(
              controller.pause(),
            ),
            ScannerControlState.paused => () => unawaited(controller.resume()),
            ScannerControlState.running => () => unawaited(controller.pause()),
            _ => null,
          };
    return Row(
      children: [
        Expanded(
          child: _HelpTitle(
            title: scanRunTitle(scanRunMode(controller)),
            fontSize: AppType.headlineSize,
            width: 340,
            help: scanRunHelpText(controller.session),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: BaChip(
              key: const ValueKey('scan-run-mode-chip'),
              label: autoWait
                  ? scanAutoResumeStatusText(
                      focus: controller.autoResumeFocusWait,
                    )
                  : paused
                  ? '일시정지'
                  : '게임 창 사용',
              tone: paused ? AppTones.warn : AppTones.info,
              leading: const Icon(Icons.layers_outlined),
            ),
          ),
        ),
        const SizedBox(width: 10),
        TonalButton(
          key: ValueKey(resumes ? 'scan-run-resume' : 'scan-run-pause'),
          label: scanRunPauseLabel(controller),
          icon: resumes ? Icons.play_arrow_rounded : Icons.pause_rounded,
          height: 34,
          onPressed: onPause,
        ),
        const SizedBox(width: 8),
        TonalButton(
          key: const ValueKey('scan-run-cancel'),
          label: controller.stage == ScanSessionStage.cancelling
              ? '중지하는 중…'
              : '중지',
          icon: Icons.stop_rounded,
          variant: TonalButtonVariant.danger,
          height: 34,
          onPressed: running ? () => unawaited(controller.cancel()) : null,
        ),
      ],
    );
  }
}

/// 큰 진행 수치: `34` `/ 128명` · `27%` · `남은 시간 약 6분`. total을 모르면 뒤 셋을 그리지 않는다. 1명 스캔은 `/ 4단계`이고
/// 남은 시간이 없다(S6FL, [ScanRunNumbers]).
class _RunNumbers extends StatelessWidget {
  const _RunNumbers({required this.numbers, required this.remaining});

  final ScanRunNumbers numbers;
  final Duration? remaining;

  @override
  Widget build(BuildContext context) {
    final totalText = numbers.totalText;
    final percentText = numbers.percentText;
    final remaining = this.remaining;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          numbers.currentText,
          key: const ValueKey('scan-run-current'),
          maxLines: 1,
          style: kitDisplayStyle(
            60,
            color: AppColors.text,
          ).copyWith(height: 1, fontWeight: AppType.bold),
        ),
        if (totalText != null) ...[
          const SizedBox(width: 10),
          Text(
            totalText,
            key: const ValueKey('scan-run-total'),
            maxLines: 1,
            style: _body(AppType.titleLargeSize, color: _muted),
          ),
        ],
        const Spacer(),
        if (percentText != null)
          Text(
            percentText,
            key: const ValueKey('scan-run-percent'),
            maxLines: 1,
            style: _body(AppType.bodyLargeSize, weight: AppType.bold),
          ),
        if (remaining != null) ...[
          const SizedBox(width: 10),
          Text(
            scanRemainingText(remaining),
            key: const ValueKey('scan-run-remaining'),
            maxLines: 1,
            style: _body(AppType.popoverBodySize, color: _muted),
          ),
        ],
      ],
    );
  }
}

/// 진행 화면 타일(`.tile` 평행사변형): 안쪽은 사선 깊이 + 10.
class _RunTile extends StatelessWidget {
  const _RunTile({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inset = diagonalCutDepth(ScanMetrics.runTileHeight) + 10;
    return DiagonalRow(
      variant: DiagonalRowVariant.tile,
      padding: EdgeInsets.fromLTRB(inset, 16, inset, 16),
      child: child,
    );
  }
}

/// `지금 읽는 학생`: 마지막 feedback 학생(관측값). 성장 5값은 identify `values = {}`라 '—'(FB-10 고정 범위 밖).
class _LiveStudent extends StatelessWidget {
  const _LiveStudent({required this.studentId, required this.name});

  final String? studentId;
  final String name;

  @override
  Widget build(BuildContext context) {
    final studentId = this.studentId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SubHeader('지금 읽는 학생', fontSize: AppType.microSize),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StudentCards(
              studentIds: [?studentId],
              cards: 1,
              cardSize: const Size(136, 110),
              overlap: 0,
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    key: const ValueKey('scan-run-live-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: kitDisplayStyle(AppType.panelTitleSize),
                  ),
                  const SizedBox(height: 6),
                  for (final field in scanRunLiveFields)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 62,
                            child: Text(
                              field,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _body(AppType.bodyPlusSize, color: _muted),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              '—',
                              key: ValueKey('scan-run-live-$field'),
                              maxLines: 1,
                              style: _body(
                                AppType.bodyPlusSize,
                                weight: AppType.bold,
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
        ),
      ],
    );
  }
}

/// `지금까지 · 34명`(FB-10 `progress.current`, 1명 스캔은 `단계`) + KPI 4칸('—', FD-156) + 확정값 안내.
class _SoFar extends StatelessWidget {
  const _SoFar({required this.numbers});

  /// 진행 수 · 단위(1명 스캔은 `단계`, S6FL).
  final ScanRunNumbers numbers;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SubHeader(
            numbers.soFarText,
            key: const ValueKey('scan-run-so-far'),
            fontSize: AppType.microSize,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final (index, label) in scanRunKpiLabels.indexed) ...[
              if (index > 0) const SizedBox(width: 14),
              Expanded(
                child: KpiTile(
                  key: ValueKey('scan-run-kpi-$label'),
                  label: label,
                  value: '—',
                  valueColor: _muted,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '확정값은 아직 바뀌지 않았습니다. 끝나면 결과 검토에서 적용합니다.',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.bodySmallSize, color: _muted),
        ),
      ],
    );
  }
}

/// `방금 읽은 학생` 머리: 분홍 사선 막대 + 제목(dsp 16) + `최근 순 · n명 중 k명`, 아래 룰.
class _RunRecentHeader extends StatelessWidget {
  const _RunRecentHeader({required this.caption});

  final String caption;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const TitleBar(width: 6, height: 18),
          const SizedBox(width: 8),
          Text(
            '방금 읽은 학생',
            maxLines: 1,
            style: kitDisplayStyle(AppType.titleSize),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              caption,
              key: const ValueKey('scan-run-recent-caption'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.bodySmallSize, color: _muted),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      const TitleRule(),
    ],
  );
}

/// `방금 읽은 학생` 행(`.row` h62): 카드 · 이름 · 차이. 차이 · 분류 칩은 진행 중 후보가 있어야 알 수 있어 '—' · 숨김(FD-156).
class _RunStudentRow extends StatelessWidget {
  const _RunStudentRow({required this.studentId, required this.name});

  final String studentId;
  final String name;

  @override
  Widget build(BuildContext context) {
    final inset = diagonalCutDepth(ScanMetrics.runRecentHeight) + 10;
    return DiagonalRow(
      variant: DiagonalRowVariant.row,
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Row(
        children: [
          _StudentCards(
            studentIds: [studentId],
            cards: 1,
            cardSize: const Size(57, 46),
            overlap: 0,
          ),
          const SizedBox(width: 14),
          SizedBox(
            width: 120,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.titleSmallSize, weight: AppType.bold),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              '—',
              maxLines: 1,
              style: _body(AppType.bodySize, color: _muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// 각주: 평소엔 시안 문구, 일시정지면 사유(wn), 세션 오류면 오류(dg) + `진행 다시 읽기`(스냅숏 복구 — 예전 스캔 화면의
/// Recover snapshot과 같은 동작).
class _RunNote extends StatelessWidget {
  const _RunNote({required this.controller});

  final ScanSessionController controller;

  @override
  Widget build(BuildContext context) {
    final error = controller.sessionError;
    final paused = controller.pausedLabel;
    final (text, color) = error != null
        ? (error, AppColors.danger)
        : paused != null
        ? (paused, AppTones.warn.foreground)
        : (scanRunNoteTextFor(controller.session), _muted);
    // SF1: 일시정지면 첫 줄은 사유 문구, 둘째 줄은 받은 사유 코드 · 직전 구간 결과(같은 두 줄 높이).
    final detail = error == null ? controller.pausedDetail : null;
    final style = _body(AppType.popoverBodySize, color: color, height: 1.2);
    final note = Text(
      text,
      key: const ValueKey('scan-run-note'),
      maxLines: detail == null ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    return Row(
      children: [
        Icon(
          Icons.info_outline,
          size: 16,
          color: error != null ? AppColors.danger : AppColors.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: detail == null
              ? note
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    note,
                    Text(
                      detail,
                      key: const ValueKey('scan-pause-reason-detail'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _body(
                        AppType.popoverBodySize,
                        color: _muted,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
        ),
        if (error != null && controller.session != null) ...[
          const SizedBox(width: 10),
          TonalButton(
            key: const ValueKey('scan-run-recover'),
            label: controller.recovering ? '읽는 중…' : '진행 다시 읽기',
            height: 28,
            horizontalPadding: 12,
            fontSize: AppType.bodySmallSize,
            onPressed: controller.recovering
                ? null
                : () => unawaited(controller.recoverSnapshot()),
          ),
        ],
      ],
    );
  }
}

/// 진행 화면 각주 평소 문구(C4 사용자 결정 ③, 두 줄).
const scanRunNoteText = '게임 창이 앞으로 나오니 기다려 주십시오.\n클릭이 필요한 구간은 승인을 묻습니다.';

/// R-42(XB 계약안): `session_input_v1` 세션의 각주. 구간 승인이 없으므로 둘째 줄은 자동 재개를 사실대로 말한다.
/// ⑥-c(CM 11-28 15:00 ②): 1.0의 약속 — 다른 창을 누르거나 게임을 건드려도 스캔은 죽지 않고, 손을 떼면 스스로 이어간다.
const scanRunNoteTextSessionInput =
    '게임 창이 앞으로 나오니 기다려 주십시오.\n다른 창을 누르거나 게임을 건드려도 손을 떼면 스스로 이어갑니다.';

/// 각주 평소 문구. 협상한 입력 정책이 `session_input_v1`이면 [scanRunNoteTextSessionInput], 그 밖(C안 · 옛 세션 · 시작 전)은
/// [scanRunNoteText] 그대로다.
String scanRunNoteTextFor(ScannerSession? session) =>
    session?.sessionInput == true
    ? scanRunNoteTextSessionInput
    : scanRunNoteText;

/// 진행 화면 제목 `(i)` 도움말(C안 · 옛 세션 · 시작 전).
const scanRunHelpTextSections =
    '스캔하는 동안 게임 창이 앞으로 나오니 끝날 때까지 기다려 주십시오. 게임 창에 마우스 · 키보드를 '
    '입력하면 스캔이 멈춥니다. 클릭이 필요한 구간은 승인을 묻습니다. 승인한 구간에서는 마우스 · 키보드를 '
    '쓰지 마십시오.';

/// R-42: `session_input_v1` 세션의 `(i)` 도움말. 구간 승인 대신 자동 재개 · 사용자 일시정지를 사실대로 말한다.
/// ⑥-c(CM 11-28 15:00 ②): 1.0의 약속 문장 — PC를 쓰지 않는 것이 기본 · 실수해도 죽지 않음 · 손을 떼면 스스로 이어감.
const scanRunHelpTextSessionInput =
    '스캔하는 동안에는 PC를 쓰지 않는 것이 기본입니다. 실수로 다른 창을 누르거나 게임 창에 마우스 · 키보드를 '
    '입력해도 스캔은 잠시 멈출 뿐이고, 손을 떼면 스스로 이어갑니다(3초 뒤). 일시정지(잠시 멈춘 동안에는 '
    '\'멈춘 채 두기\')를 누르면 \'이어서\'를 누를 때까지 멈춰 있습니다.';

/// 진행 화면 제목 `(i)` 도움말(협상한 입력 정책에 따라).
String scanRunHelpText(ScannerSession? session) => session?.sessionInput == true
    ? scanRunHelpTextSessionInput
    : scanRunHelpTextSections;

/// 확인 패널 높이(`방금 읽은 학생` 머리 위 → 마지막 행 아래, 섹션 좌표).
const _inputSectionPanelHeight =
    ScanMetrics.runRecentTop +
    ScanMetrics.runRecentPitch * (scanRunRecentRows - 1) +
    ScanMetrics.runRecentHeight -
    ScanMetrics.runRecentHeaderTop;

/// CP1b 입력 전용 구간 확인 패널(학생 진행 화면만). 단계는 [ScanSessionController.inputSectionPhase](event · snapshot
/// 권위값, receipt는 같은 lease가 requested일 때 arming 문구만). 남은 시간은 참고 표시다 — 만료 · 권한은 서버가 정한다.
class _InputSectionPanel extends StatefulWidget {
  const _InputSectionPanel({
    super.key,
    required this.controller,
    required this.phase,
    this.scroll = false,
  });

  final ScanSessionController controller;
  final ScanInputSectionPhase phase;

  /// S6FL2: 낮은 섹션에서 패널 높이를 시안보다 줄였다(마지막 수단) — 내용을 세로 스크롤로 둔다(글자 크기 그대로).
  final bool scroll;

  @override
  State<_InputSectionPanel> createState() => _InputSectionPanelState();
}

class _InputSectionPanelState extends State<_InputSectionPanel> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(_InputSectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  /// 참고 countdown이 있을 때만 1초마다 다시 그린다.
  void _syncTicker() {
    if (widget.controller.inputSectionLimit == null) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final phase = widget.phase;
    final section = controller.inputSection;
    final status = switch (phase) {
      ScanInputSectionPhase.requested => '클릭이 필요한 구간입니다 · 승인을 기다립니다',
      ScanInputSectionPhase.arming => '마우스 · 키보드에서 손을 떼 주세요',
      ScanInputSectionPhase.active => '입력 전용 구간 진행 중 · 손대지 마세요',
    };
    final guide =
        controller.inputSectionNotice ??
        switch (phase) {
          ScanInputSectionPhase.requested =>
            '승인하면 손을 뗀 뒤 0.5초 기다렸다가 게임 창을 직접 조작합니다. 거절하면 일시정지합니다.',
          ScanInputSectionPhase.arming =>
            '손을 떼고 0.5초가 지나면 시작합니다. 그동안 마우스 · 키보드를 움직이면 일시정지합니다.',
          ScanInputSectionPhase.active =>
            '최대 30초 동안 게임 창을 직접 조작합니다. 마우스 · 키보드를 움직이면 일시정지합니다.',
        };
    final detail = section == null
        ? ''
        : '${scanInputSectionOperationText(section.operation)}. '
              '${scanInputSectionReasonText(section.reason)}.';
    final countdown = _countdownText(controller);
    final tone = phase == ScanInputSectionPhase.requested
        ? AppTones.info
        : AppTones.warn;
    final inset = diagonalCutDepth(_inputSectionPanelHeight) + 10;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.pan_tool_outlined, size: 22, color: tone.foreground),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                status,
                key: const ValueKey('scan-input-section-status'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _body(
                  AppType.headlineSize,
                  weight: AppType.bold,
                  color: tone.foreground,
                ),
              ),
            ),
            if (countdown != null) ...[
              const SizedBox(width: 12),
              BaChip(
                key: const ValueKey('scan-input-section-countdown'),
                label: countdown,
                tone: AppTones.gray,
              ),
            ],
          ],
        ),
        const SizedBox(height: 18),
        Text(
          detail,
          key: const ValueKey('scan-input-section-detail'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.bodyPlusSize, height: 1.35),
        ),
        const SizedBox(height: 10),
        Text(
          guide,
          key: const ValueKey('scan-input-section-guide'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.bodySize, color: _muted, height: 1.35),
        ),
        // SF1: 승인 직전 전경 권한 전달 결과(같은 lease의 arming · active에서만, 버튼 자리).
        if (controller.inputSectionForegroundGrant case final grant?) ...[
          const SizedBox(height: 10),
          Text(
            scanForegroundGrantText(grant),
            key: const ValueKey('scan-input-section-foreground-grant'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(
              AppType.bodySize,
              color: grant.granted ? _muted : AppTones.warn.foreground,
              height: 1.35,
            ),
          ),
        ],
        if (phase == ScanInputSectionPhase.requested) ...[
          const SizedBox(height: 22),
          Row(
            children: [
              TonalButton(
                key: const ValueKey('scan-input-section-approve'),
                label: '승인',
                icon: Icons.check_rounded,
                variant: TonalButtonVariant.primary,
                height: 40,
                onPressed: controller.canAnswerInputSection
                    ? () => unawaited(controller.approveInputSection())
                    : null,
              ),
              const SizedBox(width: 10),
              TonalButton(
                key: const ValueKey('scan-input-section-decline'),
                label: '거절',
                icon: Icons.close_rounded,
                height: 40,
                onPressed: controller.canAnswerInputSection
                    ? () => unawaited(controller.declineInputSection())
                    : null,
              ),
            ],
          ),
        ],
      ],
    );
    return DiagonalRow(
      variant: DiagonalRowVariant.tile,
      padding: EdgeInsets.fromLTRB(inset, 24, inset, 24),
      child: widget.scroll
          ? SingleChildScrollView(
              key: const ValueKey('scan-input-section-panel-scroll'),
              primary: false,
              child: content,
            )
          : content,
    );
  }

  /// 참고 남은 시간(요청 60초 · 구간 30초에서 처음 본 시각부터, 0 아래로는 내려가지 않는다). 없으면 null.
  static String? _countdownText(ScanSessionController controller) {
    final limit = controller.inputSectionLimit;
    final since = controller.inputSectionSince;
    if (limit == null || since == null) return null;
    final left = limit - controller.now().difference(since);
    final seconds = left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
    return controller.inputSectionPhase == ScanInputSectionPhase.active
        ? '구간 상한 약 $seconds초 · 참고'
        : '남은 시간 약 $seconds초 · 참고';
  }
}

// --- 오른쪽 안내 ------------------------------------------------------------------

class _RunDetailSection extends StatelessWidget {
  const _RunDetailSection({
    required this.size,
    required this.view,
    required this.onOpenStudents,
  });

  final Size size;
  final ScanPickView view;
  final VoidCallback? onOpenStudents;

  @override
  Widget build(BuildContext context) {
    final controller = view.controller;
    final points = _polygon(size, scanDetailSectionId);
    final top = points[0].dy;
    final bottom = points[1].dy;
    final right = points[0].dx;
    final scale = ScanMetrics.scaleFor(bottom - top);
    double leftEdge(double y) => _edgeX(points[3], points[2], y);
    Rect block(double offset, double height, double inset) {
      final y = top + offset * scale;
      final h = height * scale;
      final left = leftEdge(y + h / 2) + inset;
      return Rect.fromLTRB(left, y, math.max(left, right - inset), y + h);
    }

    /// 사선 행 · 버튼(왼쪽은 줄 아래 높이의 사선에서 24, 오른쪽 22). [y]는 화면 좌표.
    Rect edgeRow(double y, double height) {
      final h = height * scale;
      final left = leftEdge(y + h) + ScanMetrics.detailButtonEdgeGap;
      return Rect.fromLTRB(
        left,
        y,
        math.max(left, right - ScanMetrics.detailButtonRight),
        y + h,
      );
    }

    Widget placed(Rect rect, Widget child, {Key? key}) => Positioned.fromRect(
      key: key,
      rect: rect,
      child: SectionScaledBox(
        scale: scale,
        child: _MinBox(minWidth: 200, child: child),
      ),
    );

    const title = ScanMetrics.detailTitleInset;
    const content = ScanMetrics.detailContentInset;
    final (targetChip, targetTone) = scanRunTargetChip(controller);
    final background = [
      ('게임 창', targetChip, targetTone),
      ('입력', '게임 창에 하면 멈춤', AppTones.warn),
      ('최소화', '하면 일시정지', AppTones.warn),
    ];
    final current = controller.progressCurrent;
    final children = <Widget>[
      placed(
        block(
          ScanMetrics.detailHeaderTop,
          ScanMetrics.detailHeaderHeight,
          title,
        ),
        const _DetailHeader(title: '확인 필요', chip: '—', tone: AppTones.warn),
        key: const ValueKey('scan-run-review-header'),
      ),
      placed(
        block(
          ScanMetrics.detailSummaryTop,
          ScanMetrics.runReviewNoteHeight,
          content,
        ),
        Text(
          '스캔이 끝난 뒤 결과 검토에서 고칩니다. 지금은 미리 볼 수만 있습니다.',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.popoverBodySize, color: _muted, height: 1.35),
        ),
      ),
      placed(
        block(
          ScanMetrics.runBackgroundTitleTop,
          ScanMetrics.detailBlockTitleHeight,
          title,
        ),
        const _BlockTitle('스캔 중 게임 창'),
      ),
      for (final (index, (label, chip, tone)) in background.indexed)
        Positioned.fromRect(
          key: ValueKey('scan-run-background-$index'),
          rect: edgeRow(
            top +
                (ScanMetrics.runBackgroundTop +
                        ScanMetrics.runBackgroundPitch * index) *
                    scale,
            ScanMetrics.runBackgroundHeight,
          ),
          child: SectionScaledBox(
            scale: scale,
            child: _MinBox(
              minWidth: 200,
              child: DiagonalRow(
                variant: DiagonalRowVariant.plain,
                padding: EdgeInsets.only(
                  left: diagonalCutDepth(ScanMetrics.runBackgroundHeight) + 12,
                  right: 14,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _body(AppType.bodySize, color: _muted),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: BaChip(label: chip, tone: tone),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      placed(
        block(
          ScanMetrics.runOtherTabTitleTop,
          ScanMetrics.detailBlockTitleHeight,
          title,
        ),
        const _BlockTitle('다른 탭에서 보이는 모습'),
      ),
      placed(
        block(
          ScanMetrics.runOtherTabTop,
          ScanMetrics.runOtherTabHeight,
          content,
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HeaderChipSample(status: ScanHeaderStatus.of(controller)),
            const SizedBox(height: 8),
            Text(
              '머리글 오른쪽의 연결 표시 자리에 나옵니다. 누르면 이 화면으로 옵니다.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.bodySmallSize, color: _muted),
            ),
          ],
        ),
        key: const ValueKey('scan-run-other-tab'),
      ),
      Positioned.fromRect(
        rect: edgeRow(
          bottom - ScanMetrics.runStudentsButtonFromBottom * scale,
          ScanMetrics.detailButtonHeight,
        ),
        child: SectionScaledBox(
          scale: scale,
          child: _DetailButton(
            title: '학생 탭으로 이동',
            note: '스캔은 그대로 계속됩니다',
            icon: Icons.person_outline,
            buttonKey: const ValueKey('scan-run-open-students'),
            onPressed: onOpenStudents,
          ),
        ),
      ),
      // 미리 검토는 진행 중 후보(고정 범위 밖)와 새 검토 화면(FE8-g4)이 있어야 열 수 있어 끈다.
      Positioned.fromRect(
        rect: edgeRow(
          bottom - ScanMetrics.detailButtonFromBottom * scale,
          ScanMetrics.detailButtonHeight,
        ),
        child: SectionScaledBox(
          scale: scale,
          child: _DetailButton(
            title: '지금까지 읽은 ${current ?? '—'}명 미리 검토',
            note: '적용은 스캔이 끝난 뒤',
            icon: Icons.visibility_outlined,
            variant: RailButtonVariant.primary,
            buttonKey: const ValueKey('scan-run-preview'),
            onPressed: null,
          ),
        ),
      ),
    ];
    return SectionFrame(
      section: scanSection(scanDetailSectionId),
      surfaceKey: const ValueKey('scan-run-detail-surface'),
      children: children,
    );
  }
}

/// `다른 탭에서 보이는 모습` 칩 예시: 머리글 진행 칩과 같은 모양 · 값이지만 누를 수 없고 머리글 칩의 key를 쓰지 않는다.
class _HeaderChipSample extends StatelessWidget {
  const _HeaderChipSample({required this.status});

  final ScanHeaderStatus status;

  @override
  Widget build(BuildContext context) {
    final paused = status.activity == ScanHeaderActivity.paused;
    final base = paused ? AppColors.warning : AppColors.accent;
    final foreground = paused ? AppTones.warn.foreground : AppColors.accentText;
    final fraction = status.fraction;
    return Semantics(
      label: status.chipLabel,
      child: ExcludeSemantics(
        child: Container(
          key: const ValueKey('scan-run-chip-sample'),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: base.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: base.withValues(alpha: 0.55)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppSection.scan.icon, size: 14, color: foreground),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  status.chipLabel,
                  key: const ValueKey('scan-run-chip-sample-label'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: AppType.bodySmall.copyWith(
                    color: foreground,
                    fontWeight: AppType.semiBold,
                  ),
                ),
              ),
              if (fraction != null) ...[
                const SizedBox(width: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: SizedBox(
                    width: 60,
                    height: 5,
                    child: ColoredBox(
                      color: Colors.white.withValues(alpha: 0.12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: fraction,
                          heightFactor: 1,
                          child: ColoredBox(color: base),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
