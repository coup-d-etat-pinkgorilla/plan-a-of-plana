// MM2 탭들이 함께 쓰는 조각(키 · 값 줄, 미리보기 자료 읽기, 가로 배치).
part of '../metadata_manager_page.dart';

/// 쓰기가 꺼진 이유(서버 쓰기 표에 사유가 없을 때 — 백엔드 준비 전 · 쓰기 표를 읽지 못함).
const _mmWriteOffReason =
    '서버 쓰기 표가 켠 쓰기만 합니다 — 지금은 쓰기 표가 없거나 읽지 못했습니다. 예시 동작은 Mock 미리보기에서만 됩니다.';

/// 서버 status(또는 Mock 판정) 작은 배지. 서버 글이 길면 [maxWidth]에서 말줄임(짧은 Mock 글은 지금 모양 그대로).
Widget _mmStatusBadge(MmStatus status, {double maxWidth = 220}) =>
    ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Tooltip(
        message: status.$2,
        child: MmBadge(status.$1, label: status.$2, small: true),
      ),
    );

/// 값 글자(고정폭 · 보충).
Widget _mmValue(String? value, {bool mono = false, String? note}) {
  if (value == null && note == null) {
    return const Text('—', style: mmMutedStyle);
  }
  return Text.rich(
    TextSpan(
      children: [
        if (value != null)
          TextSpan(text: value, style: mono ? mmMonoStyle : null),
        if (note != null)
          TextSpan(text: value == null ? note : ' $note', style: mmMutedStyle),
      ],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    softWrap: false,
  );
}

/// [MmFact] 한 줄(`.kvt`).
class _FactRow extends StatelessWidget {
  const _FactRow(this.fact, {this.labelWidth = 150});

  final MmFact fact;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final fact = this.fact;
    final diffFrom = fact.diffFrom;
    final diffTo = fact.diffTo;
    final Widget value = diffFrom != null && diffTo != null
        ? MmDiffCell(before: diffFrom, after: diffTo, mono: fact.mono)
        : _mmValue(fact.value, mono: fact.mono, note: fact.note);
    final source = fact.source;
    final badge = fact.badge;
    return MmKeyValueRow(
      label: fact.label,
      labelWidth: labelWidth,
      value: value,
      trailing: source == null && badge == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (source != null) Flexible(child: MmSourceChip(source)),
                if (source != null && badge != null) const SizedBox(width: 6),
                if (badge case (final kind, final label))
                  Flexible(child: MmBadge(kind, label: label, small: true)),
              ],
            ),
    );
  }
}

/// 키 · 값 줄 묶음 타일(`.tile2`).
Widget _factTile(List<MmFact> facts, {Key? key, double labelWidth = 150}) =>
    MmTile(
      key: key,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final fact in facts) _FactRow(fact, labelWidth: labelWidth),
        ],
      ),
    );

/// 로그 줄 → [MmLogBox] 줄.
List<(String, (MmBadgeKind, String)?, String)> _logLines(
  List<MmLogLine> lines,
) => [for (final line in lines) (line.at ?? '—', line.tag, line.text)];

/// 섹션 본문을 세로로 스크롤한다(높이가 정해진 섹션 안).
class _ScrollBody extends StatefulWidget {
  const _ScrollBody({required this.child, required this.keyPrefix});

  final Widget child;
  final String keyPrefix;

  @override
  State<_ScrollBody> createState() => _ScrollBodyState();
}

class _ScrollBodyState extends State<_ScrollBody> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  // MMP2 ①: 섹션 본문 스크롤은 세로 레일(사선 레일이 아래로 갈수록 본문 수 · 배지 · 버튼 위를 지났다). 오른쪽 여백 12 → 14.
  Widget build(BuildContext context) => MmVerticalScrollbar(
    keyPrefix: widget.keyPrefix,
    controller: _controller,
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: SingleChildScrollView(
        key: ValueKey('${widget.keyPrefix}-scroll'),
        controller: _controller,
        padding: const EdgeInsets.only(right: mmVerticalRailGutter, bottom: 6),
        child: widget.child,
      ),
    ),
  );
}

/// 가로 칸 하나: [width]가 있으면 고정 폭, 없으면 남은 폭.
@immutable
class _Pane {
  const _Pane(this.child, {this.width});

  final Widget child;
  final double? width;
}

/// 칸들을 간격 16으로 가로로 놓는다(높이는 탭 높이를 채운다).
Widget _panes(List<_Pane> panes) => Row(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    for (final (index, pane) in panes.indexed) ...[
      if (index > 0) const SizedBox(width: 16),
      if (pane.width case final width?)
        SizedBox(width: width, child: pane.child)
      else
        Expanded(child: pane.child),
    ],
  ],
);

/// 탭 폭 [width]의 [fraction]을 [min] ~ [max]로.
double _paneWidth(double width, double fraction, double min, double max) =>
    (width * fraction).clamp(min, max);

/// 미리보기 자료 하나를 읽는다. [revision]이 바뀌면(미리보기 자료가 바뀌면) 다시 읽는다.
mixin _PreviewReader<W extends StatefulWidget, T> on State<W> {
  _Load<T?> preview = const _Load.loading();
  int _previewGeneration = 0;

  Future<T?> readPreview();

  void loadPreview({bool keep = false}) {
    final generation = ++_previewGeneration;
    if (!keep) preview = const _Load.loading();
    readPreview().then(
      (value) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => preview = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => preview = _Load.error(error));
      },
    );
  }
}

/// 미리보기 자료를 읽는 중 · 실패 화면(값이 있거나 null이면 null을 돌려준다).
Widget? _previewStatus<T>(
  _Load<T?> load, {
  required String keyPrefix,
  required VoidCallback onRetry,
}) {
  if (load.loading) {
    return const Align(
      alignment: Alignment.topCenter,
      child: LinearProgressIndicator(minHeight: 2),
    );
  }
  if (load.error case final error?) {
    return Align(
      alignment: Alignment.topLeft,
      child: _failure(
        error,
        key: ValueKey('$keyPrefix-error'),
        emptyChip: '빈 상태',
        onRetry: onRetry,
      ),
    );
  }
  return null;
}

// --- MMC 쓰기: 확인 대화상자 · 미리보기 결과 -----------------------------------------------

/// 쓰기 전 확인: 무엇이(`what`) 어디에 바뀌는지 보이고 "저장"을 눌러야 쓴다. 취소 · 바깥 누름은 false.
/// 어디에 = 실제 모드는 서버 쓰기 표의 남는 자리(저장소 파일 · 사용자 폴더 + 상대 경로), Mock은 메모리.
Future<bool> _mmConfirmWrite(
  BuildContext context, {
  required MetadataPreviewSource preview,
  required MmWriteCapability capability,
  required String title,
  required List<(String, String)> what,
}) async {
  final storage = _MmCapabilityScope.peek(context)?.storage[capability];
  final display = storage?.display;
  final where = preview.isPreview
      ? 'Mock 미리보기 · 메모리에만 반영합니다(파일에 쓰지 않음)'
      : storage == null || display == null
      ? '저장 위치를 확인하지 못했습니다'
      : '${storage.kind.label} · $display';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) =>
        _MmConfirmDialog(title: title, what: what, where: where),
  );
  return confirmed ?? false;
}

class _MmConfirmDialog extends StatelessWidget {
  const _MmConfirmDialog({
    required this.title,
    required this.what,
    required this.where,
  });

  final String title;
  final List<(String, String)> what;
  final String where;

  static Widget _line(String text, {TextStyle style = mmBodyStyle}) => Tooltip(
    message: text,
    child: Text(
      text,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: style,
    ),
  );

  @override
  Widget build(BuildContext context) => Dialog(
    key: const ValueKey('mm-write-confirm'),
    backgroundColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xff1b2735),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: MmColors.sectionLine),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MmSectionHead(title: title, subtitle: '저장하기 전에 확인하세요'),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MmTile(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, (label, value)) in what.indexed)
                          MmKeyValueRow(
                            key: ValueKey('mm-write-confirm-what-$index'),
                            label: label,
                            labelWidth: 110,
                            value: _line(value),
                          ),
                        MmKeyValueRow(
                          key: const ValueKey('mm-write-confirm-where'),
                          label: '어디에',
                          labelWidth: 110,
                          value: _line(where, style: mmMonoStyle),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      MmButton(
                        key: const ValueKey('mm-write-confirm-cancel'),
                        label: '취소',
                        onPressed: () => Navigator.pop(context, false),
                      ),
                      const SizedBox(width: 8),
                      MmButton(
                        key: const ValueKey('mm-write-confirm-save'),
                        label: '저장',
                        variant: TonalButtonVariant.primary,
                        onPressed: () => Navigator.pop(context, true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 미리보기 실행 결과(쓰기 0): 준비 상태 · 막힌 이유 · 실제 실행 때 쓸 도구 · 산출물 · 바뀔 자리.
class _MmDryRunPanel extends StatelessWidget {
  const _MmDryRunPanel({required this.plan, required this.keyPrefix});

  final MmDryRunPlan plan;
  final String keyPrefix;

  static List<Widget> _rows(
    String label,
    List<Widget> values,
    String keyPrefix,
  ) => [
    for (final (index, value) in values.indexed)
      MmKeyValueRow(
        key: ValueKey('$keyPrefix-$index'),
        label: index == 0 ? label : '',
        labelWidth: 96,
        value: value,
      ),
  ];

  static Widget _text(String text, {bool mono = false}) => Tooltip(
    message: text,
    child: Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: mono ? mmMonoStyle : mmBodyStyle,
    ),
  );

  static Widget _entry(MmDryRunEntry entry) => _mmValue(
    entry.target,
    mono: true,
    note: '${entry.label} · ${entry.note}',
  );

  @override
  Widget build(BuildContext context) => MmTile(
    key: ValueKey(keyPrefix),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MmKeyValueRow(
          key: ValueKey('$keyPrefix-state'),
          label: '미리보기',
          labelWidth: 96,
          value: Row(
            children: [
              Flexible(
                child: MmBadge(
                  plan.ready ? MmBadgeKind.ok : MmBadgeKind.warn,
                  label: plan.ready ? '실행 준비됨' : '아직 실행할 수 없음',
                  small: true,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(child: _text(plan.title)),
            ],
          ),
        ),
        ..._rows('막힌 이유', [
          for (final line in plan.blockedBy) _text(line),
        ], '$keyPrefix-blocked'),
        ..._rows('실행 도구', [
          for (final tool in plan.wouldRun) _text(tool, mono: true),
        ], '$keyPrefix-tool'),
        ..._rows('산출물', [
          for (final artifact in plan.artifacts) _entry(artifact),
        ], '$keyPrefix-artifact'),
        ..._rows('바뀔 자리', [
          for (final change in plan.changes) _entry(change),
        ], '$keyPrefix-change'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Text(
            '미리보기는 아무것도 쓰지 않습니다. 실제 실행은 사용자 PC에서 따로 승인한 뒤에만 합니다.',
            key: ValueKey('$keyPrefix-notice'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mmMutedStyle,
          ),
        ),
      ],
    ),
  );
}

/// 쓰기 결과 오류 한 줄.
Widget _writeError(String? error, {required Key key}) => error == null
    ? const SizedBox.shrink()
    : Padding(
        key: key,
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          error,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: mmMutedStyle.copyWith(color: MmColors.blockedText),
        ),
      );
