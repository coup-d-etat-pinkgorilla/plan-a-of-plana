// ⑧ 업데이트(MM2, 시안 MM-Sources-Update의 업데이트 절 — CF 결정: ⑧ 탭 전체 폭): 게임 패치 뒤 고정 순서 체크리스트 | 고른 단계 상세 · 로그.
//
// 실제 모드(MMB): `update.plan.get` 계획 그대로 — 단계 수 · 이름 · 상태(서버 status, 실행 기록이 없으면 unknown)를 서버가 준 대로
// 그린다(화면이 단계 수를 고정하지 않는다). 모든 단계는 `executable: false`라 실행 버튼이 꺼지고 (i)에 쓰기 표 사유("사용자 PC
// 실행 전용 · 별도 승인")가 보인다.
// MMC: 고른 단계 상세에 "미리보기 실행"(`update.step.dry_run` — 쓰기 0, 본 ⑧ Page의 snapshot)을 둔다. 결과는 준비 상태 · 막힌 이유 ·
// 실제 실행 때 쓸 도구 · 바뀔 자리이고, 그 단계를 고를 때만 보인다.
// Mock 미리보기는 예시 계획 · 메모리 진행. 규칙: 앞 단계가 모두 초록(완료)일 때만 다음 단계의 실행 버튼이 켜진다(임의 순서 실행 금지).
// MMC D1: 단계 목록 위 'JP 업데이트 감지' 카드 — 누를 때만 `update.detect`(빠른 확인 · 지문 확인)를 읽고, 판정 · 고정 기록 대비
// 설치본 · 파일 6개 상태 · 사유를 그대로 보인다(읽기만, 쓰기 0). 비교 기준은 고정 기록(lock)이라는 검증 수준을 늘 함께 보인다.
part of '../metadata_manager_page.dart';

/// 단계 상태 칸(서버 status 그대로, Mock은 상태 이름 · 색).
MmStatus _stepStatus(MmUpdateStep step) =>
    step.status ?? (step.state.kind, step.state.label);

class _UpdatesTab extends StatefulWidget {
  const _UpdatesTab({super.key, required this.preview, required this.revision});

  final MetadataPreviewSource preview;
  final int revision;

  @override
  State<_UpdatesTab> createState() => _UpdatesTabState();
}

class _UpdatesTabState extends State<_UpdatesTab>
    with _PreviewReader<_UpdatesTab, MmRead<MmUpdatePlan>> {
  int? _selected;
  String? _error;
  bool _running = false;

  /// 미리보기 실행(MMC): 결과 · 대상 단계 · 실패 · 진행 중 · 세대 번호(늦은 응답 버림).
  MmDryRunPlan? _dryRun;
  int? _dryRunStep;
  String? _dryRunError;
  bool _previewing = false;
  int _dryRunGeneration = 0;

  /// MMC D1 감지: 결과 · 진행 중 · 실패 · 연결이 모름 · 세대 번호(늦은 응답 버림).
  MmDetectRead<MmDetectResult>? _detect;
  bool _detecting = false;
  String? _detectError;
  bool _detectUnsupported = false;
  int _detectGeneration = 0;

  @override
  Future<MmRead<MmUpdatePlan>?> readPreview() => widget.preview.updatePlan();

  @override
  void initState() {
    super.initState();
    loadPreview();
  }

  @override
  void didUpdateWidget(_UpdatesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        !identical(oldWidget.preview, widget.preview)) {
      // 자료가 바뀌면 앞 미리보기 결과는 지운다(본 계획과 다를 수 있다).
      _dryRunGeneration += 1;
      _dryRun = null;
      _dryRunStep = null;
      _dryRunError = null;
      _previewing = false;
      loadPreview(keep: true);
    }
  }

  Future<void> _preview(int number) async {
    if (_previewing) return;
    final generation = ++_dryRunGeneration;
    final snapshotId = preview.value?.snapshotId;
    setState(() {
      _previewing = true;
      _dryRun = null;
      _dryRunStep = number;
      _dryRunError = null;
    });
    try {
      final plan = await widget.preview.previewUpdateStep(
        number,
        snapshotId: snapshotId,
      );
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

  /// 실행할 수 있는 단계이고(계약 `executable`), 앞 단계가 모두 완료이고 이 단계가 아직 끝나지 않았는가.
  static bool _runnable(MmUpdatePlan plan, MmUpdateStep step) =>
      step.executable &&
      step.state != MmStepState.done &&
      plan.steps
          .where((other) => other.number < step.number)
          .every((other) => other.state == MmStepState.done);

  Future<void> _run(int number) async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      await widget.preview.runUpdateStep(number);
      if (!mounted) return;
      setState(() {
        _running = false;
        _selected = number;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _previewStatus(
      preview,
      keyPrefix: 'mm-updates',
      onRetry: loadPreview,
    );
    if (status != null) return status;
    final read = preview.value;
    final plan = read?.data;
    return LayoutBuilder(
      builder: (context, constraints) => _panes([
        _Pane(_stepsSection(read, plan)),
        _Pane(
          _detailSection(plan),
          width: _paneWidth(constraints.maxWidth, 0.36, 360, 760),
        ),
      ]),
    );
  }

  Future<void> _runDetect(MmDetectMode mode) async {
    if (_detecting) return;
    final generation = ++_detectGeneration;
    setState(() {
      _detecting = true;
      _detectError = null;
    });
    try {
      final read = await widget.preview.updateDetect(mode);
      if (!mounted || generation != _detectGeneration) return;
      setState(() {
        _detecting = false;
        _detect = read;
        _detectUnsupported = read == null;
      });
    } on Object catch (error) {
      if (!mounted || generation != _detectGeneration) return;
      setState(() {
        _detecting = false;
        _detectError = error is MmReadRemoteError
            ? error.type.text
            : error.toString();
      });
    }
  }

  static MmBadgeKind _verdictKind(MmDetectVerdict verdict) => switch (verdict) {
    MmDetectVerdict.updated => MmBadgeKind.warn,
    MmDetectVerdict.same => MmBadgeKind.ok,
    MmDetectVerdict.noInstall ||
    MmDetectVerdict.unconfirmed => MmBadgeKind.unknown,
  };

  /// R-50 멈춘 지점의 근거 한 줄(표의 버전 · 키 파일 · 두 시각(UTC) · 표 적재). 근거가 없으면 null.
  static String? _stageBasis(MmDetectStage? stage) {
    if (stage == null) return null;
    final parts = [
      if (stage.tablesOf case final version?) '설치본 표 = $version의 표',
      if (stage.keyFile case final keyFile?) keyFile.label,
      if (stage.keyCheckedAt case final at?) '키 확인 $at',
      if (stage.tablesWrittenAt case final at?) '새 자료 $at',
      if (stage.tablesLoaded case final loaded?) '표 적재 ${loaded ? '됨' : '안 됨'}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _detectCard() {
    final read = _detect;
    final result = read?.data;
    final muted = mmMutedStyle.copyWith(fontSize: AppType.popoverBodySize);
    return MmTile(
      key: const ValueKey('mm-detect'),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              mmText('JP 업데이트 감지', style: mmBodyStyle),
              mmText('설치본 6개 파일을 고정 기록(lock)과 비교합니다 · 읽기만', style: muted),
              MmButton(
                key: const ValueKey('mm-detect-quick'),
                label: MmDetectMode.quick.label,
                height: 28,
                onPressed: _detecting
                    ? null
                    : () => _runDetect(MmDetectMode.quick),
              ),
              MmButton(
                key: const ValueKey('mm-detect-full'),
                label: MmDetectMode.full.label,
                height: 28,
                onPressed: _detecting
                    ? null
                    : () => _runDetect(MmDetectMode.full),
              ),
            ],
          ),
          if (_detecting) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(minHeight: 2),
          ],
          if (_detectError case final error?) ...[
            const SizedBox(height: 8),
            mmText(
              '감지를 읽지 못했습니다 · $error',
              key: const ValueKey('mm-detect-error'),
              style: muted,
            ),
          ],
          if (_detectUnsupported) ...[
            const SizedBox(height: 8),
            mmText(
              '이 연결은 감지를 읽지 않습니다',
              key: const ValueKey('mm-detect-unsupported'),
              style: muted,
            ),
          ],
          if (read != null && !_detecting) ...[
            const SizedBox(height: 8),
            if (result != null) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  MmBadge(
                    _verdictKind(result.verdict),
                    key: const ValueKey('mm-detect-verdict'),
                    label: result.verdict.label,
                    small: true,
                  ),
                  mmText(
                    '${result.mode.label} · ${result.checkedAt} · ${result.durationMs}ms',
                    style: muted,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              // R-50: 판정 배지 아래 첫 줄 = 멈춘 지점과 다음 손(null이면 quick · full 안내). 다음 손은 길어서 줄을 넘긴다.
              Text(
                result.stage?.id.text ??
                    (result.mode == MmDetectMode.quick
                        ? MmDetectStageUnknown.quick
                        : MmDetectStageUnknown.full),
                key: const ValueKey('mm-detect-stage'),
                style: mmBodyStyle,
              ),
              if (_stageBasis(result.stage) case final basis?)
                mmText(
                  basis,
                  key: const ValueKey('mm-detect-stage-basis'),
                  style: muted,
                ),
              if (result.stage?.keyUnverified == true)
                Text(
                  mmDetectKeyUnverifiedNote,
                  key: const ValueKey('mm-detect-stage-note'),
                  style: muted,
                ),
              const SizedBox(height: 4),
              mmText(
                '고정 ${result.pinned.versionId} (${result.pinned.clientVersion ?? '—'}) · 설치본 '
                '${result.installed.clientVersion ?? '—'}'
                '${result.installed.versionId == null ? '' : ' · ${result.installed.versionId} · 등록 ${result.installed.registered == true ? '됨' : '안 됨'}'}',
                key: const ValueKey('mm-detect-versions'),
                style: muted,
              ),
              mmText(
                '설치 위치 근거: ${result.rootSource.label} · 비교 기준: 고정 기록(lock)으로 검증',
                key: const ValueKey('mm-detect-basis'),
                style: muted,
              ),
              for (final file in result.files)
                mmText(
                  '${file.name.wire} · ${file.state.label} · ${file.size ?? '—'} / 고정 ${file.pinnedSize ?? '—'}',
                  key: ValueKey('mm-detect-file-${file.name.wire}'),
                  style: mmMonoStyle,
                ),
            ],
            for (final reason in read.reasons)
              mmText('· $reason', style: muted),
          ],
        ],
      ),
    );
  }

  MmUpdateStep? _selectedStep(MmUpdatePlan plan) {
    final selected = _selected;
    MmUpdateStep? current;
    for (final step in plan.steps) {
      if (step.number == selected) return step;
      if (step.state == MmStepState.current) current = step;
    }
    return current ?? plan.steps.lastOrNull;
  }

  Widget _stepsSection(MmRead<MmUpdatePlan>? read, MmUpdatePlan? plan) {
    final done = plan?.steps
        .where((step) => step.state == MmStepState.done)
        .length;
    final total = plan?.steps.length;
    return MmSection(
      key: const ValueKey('mm-updates'),
      title: '⑧ 업데이트',
      subtitle: plan?.title ?? '게임 패치 뒤 · 단계 상태는 백엔드 준비 전',
      badges: [
        if (read == null)
          const MmPendingBadge()
        else if (plan != null)
          MmBadge(
            done == total ? MmBadgeKind.ok : MmBadgeKind.warn,
            label: '$done / $total',
          ),
        ..._mmPartialBadges(read, key: 'updates'),
      ],
      child: _ScrollBody(
        keyPrefix: 'mm-updates-steps',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '고정 순서 · 앞 단계가 초록일 때만 다음 버튼이 켜집니다 · L3 승인 대기는 ① 배포 점검에서 경고로 셉니다',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: mmMutedStyle.copyWith(
                      fontSize: AppType.popoverBodySize,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                mmText(
                  plan == null ? '진행 —' : '진행 $done / $total',
                  key: const ValueKey('mm-update-progress'),
                  style: mmMutedStyle,
                ),
              ],
            ),
            const SizedBox(height: 10),
            _detectCard(),
            const SizedBox(height: 10),
            // 단계 수 · 이름은 서버 계획 그대로(자리 표시 단계를 그리지 않는다).
            if (read == null)
              const MmPendingState(
                key: ValueKey('mm-updates-pending'),
                what: '업데이트 단계',
              )
            else if (plan == null)
              _MmUnavailableState(reasons: read.reasons, keyName: 'updates')
            else
              for (final step in plan.steps) _stepRow(plan, step),
            _writeError(_error, key: const ValueKey('mm-update-error')),
            const MmCaption('지난 업데이트'),
            if (plan == null)
              const MmPendingState(what: '지난 업데이트 기록')
            else
              MmTable(
                keyPrefix: 'mm-update-history',
                shrinkWrap: true,
                rowHeight: 32,
                columns: const [
                  MmColumn('데이터 버전', width: 200),
                  MmColumn('게임', width: 100, hideBelow: 640),
                  MmColumn('시작 → 끝', flex: 3),
                  MmColumn('단계', width: 70),
                  MmColumn('배포', width: 140),
                ],
                rowCount: plan.history.length,
                empty: const MmEmptyTable(
                  key: ValueKey('mm-update-history-empty'),
                  title: '실행 기록 없음',
                ),
                cells: (index) {
                  final run = plan.history[index];
                  return [
                    mmText(run.version ?? '—', style: mmMonoStyle),
                    mmText(run.game ?? '—'),
                    mmText(run.period ?? '—'),
                    mmText(run.steps ?? '—'),
                    mmFit(
                      MmBadge(
                        run.release.$1,
                        label: run.release.$2,
                        small: true,
                      ),
                    ),
                  ];
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _stepFrame({
    required int number,
    required bool current,
    required bool selected,
    required Widget numberBox,
    required Widget title,
    required Widget output,
    required Widget hash,
    required Widget action,
    VoidCallback? onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: GestureDetector(
      key: ValueKey('mm-update-step-$number'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: current
              ? const Color.fromRGBO(52, 36, 58, 0.7)
              : MmColors.tile,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: current || selected
                ? const Color.fromRGBO(242, 179, 239, 0.7)
                : MmColors.tileLine,
            width: current || selected ? 1.5 : 1,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 860;
            return Row(
              children: [
                SizedBox(width: 34, child: numberBox),
                const SizedBox(width: 12),
                SizedBox(width: wide ? 200 : 170, child: title),
                const SizedBox(width: 12),
                Expanded(child: output),
                if (wide) ...[
                  const SizedBox(width: 12),
                  SizedBox(width: 200, child: hash),
                ],
                const SizedBox(width: 12),
                SizedBox(
                  width: 150,
                  child: Align(alignment: Alignment.centerRight, child: action),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _stepTitle(String title, Widget badge, String? when) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: mmStrongStyle.copyWith(fontSize: AppType.titleSmallSize),
      ),
      const SizedBox(height: 5),
      badge,
      if (when != null) ...[
        const SizedBox(height: 4),
        mmText(
          when,
          style: mmMutedStyle.copyWith(fontSize: AppType.captionPlusSize),
        ),
      ],
    ],
  );

  Widget _stepRow(MmUpdatePlan plan, MmUpdateStep step) {
    final current = step.state == MmStepState.current;
    final runnable = _runnable(plan, step);
    final writable = widget.preview.writable;
    final selected = _selectedStep(plan)?.number == step.number;
    final Widget action;
    if (step.state == MmStepState.done) {
      action = MmButton(
        key: ValueKey('mm-update-log-${step.number}'),
        label: '로그',
        height: 30,
        onPressed: () => setState(() => _selected = step.number),
      );
    } else {
      action = mmGuardedButton(
        key: ValueKey('mm-update-run-${step.number}'),
        label: '실행',
        height: current ? 38 : 30,
        variant: current
            ? TonalButtonVariant.primary
            : TonalButtonVariant.normal,
        onPressed: writable && runnable && !_running
            ? () => _run(step.number)
            : null,
        // 실제 모드(`executable: false`)는 서버 쓰기 표 사유 그대로(사용자 PC 실행 전용 · 별도 승인).
        reason: !writable || !step.executable
            ? _mmWriteOff(context, MmWriteCapability.updateExecute)
            : '앞 단계가 모두 초록(완료)일 때만 켜집니다.',
      );
    }
    final status = _stepStatus(step);
    final output = step.output;
    final hash = step.hash;
    return _stepFrame(
      number: step.number,
      current: current,
      selected: selected && !current,
      onTap: () => setState(() => _selected = step.number),
      numberBox: MmStepNumber(step.number, kind: status.$1, current: current),
      title: _stepTitle(
        step.title,
        _mmStatusBadge(status, maxWidth: 110),
        step.when,
      ),
      output: output == null
          ? mmText('—', style: mmMutedStyle)
          : mmText(
              output,
              style: mmMonoStyle.copyWith(fontSize: AppType.bodySmallSize),
            ),
      hash: mmText(
        hash ?? '—',
        style: hash == null ? mmMutedStyle : mmMonoStyle,
      ),
      action: action,
    );
  }

  /// 고른 단계의 미리보기 실행 버튼 · 결과(쓰기 0).
  List<Widget> _dryRunBlock(MmUpdateStep step) {
    final canPreview = _mmCanWrite(
      context,
      widget.preview,
      MmWriteCapability.updateDryRun,
    );
    final mine = _dryRunStep == step.number;
    final plan = mine ? _dryRun : null;
    return [
      const MmCaption('미리보기 실행 · 아무것도 쓰지 않음'),
      Row(
        children: [
          mmGuardedButton(
            key: const ValueKey('mm-update-dry-run'),
            label: '미리보기 실행',
            icon: Icons.visibility_outlined,
            height: 34,
            onPressed: canPreview && !_previewing
                ? () => _preview(step.number)
                : null,
            reason: canPreview
                ? '미리보기를 실행하는 중입니다.'
                : _mmWriteOff(context, MmWriteCapability.updateDryRun),
          ),
        ],
      ),
      if (_previewing && mine)
        const Padding(
          key: ValueKey('mm-update-dry-run-loading'),
          padding: EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(minHeight: 2),
        ),
      if (plan != null) ...[
        const SizedBox(height: 8),
        _MmDryRunPanel(plan: plan, keyPrefix: 'mm-update-dry-run-result'),
      ],
      _writeError(
        mine ? _dryRunError : null,
        key: const ValueKey('mm-update-dry-run-error'),
      ),
      const SizedBox(height: 10),
    ];
  }

  Widget _detailSection(MmUpdatePlan? plan) {
    final step = plan == null ? null : _selectedStep(plan);
    return MmSection(
      key: const ValueKey('mm-update-detail'),
      title: step == null ? '단계 상세' : '${step.number}단계 · ${step.title}',
      subtitle: step == null ? null : _stepStatus(step).$2,
      child: _ScrollBody(
        keyPrefix: 'mm-update-detail',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (plan == null || step == null)
              const MmPendingState(what: '단계 상태 · 로그 · 산출물 해시')
            else ...[
              _factTile([
                MmFact('상태', badge: _stepStatus(step)),
                MmFact('시각 · 보충', value: step.when),
                MmFact('결과', value: step.output, mono: true),
                MmFact('산출물 해시', value: step.hash, mono: true),
                ...step.facts,
              ], labelWidth: 120),
              ..._dryRunBlock(step),
              MmCaption('로그 · ${step.number}단계 ${step.title}'),
              MmLogBox(
                key: const ValueKey('mm-update-log'),
                lines: _logLines(step.log),
              ),
              const SizedBox(height: 10),
              Text(
                '키를 쓰는 단계도 키 값은 로그에 남기지 않습니다 · 단계마다 기존 스크립트를 그대로 부르고 종료 코드 · 산출물 해시를 기록합니다(M5)',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: mmMutedStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
