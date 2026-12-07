// ② 학생 상세(MM1, 시안 MM-Student-Detail): 머리 카드 · 기본 정보(값마다 출처 칩 + "이 값은 어디서 왔나") · 폼 묶음 · 인연 공유 ·
// 자산 상태 · 이 학생의 변경 기록, "편집기로 열기"(기존 [MetadataEditorPage], 같은 학생).
//
// 실제 모드(MMA): 기본 정보 = A `students.basic.get`(필드 label · 값 · 출처 그대로, 미입증 출처는 "확인되지 않음", partial이면
// "일부 확인 전" + 사유), 폼 묶음 · 공유 = A `students.forms.get`(모르는 공유는 "확인되지 않음"). 자산 상태는 기존
// `metadata.debug.get`(플래너 자산 폴더 기준, 사용자 결정 2026-11-05), 변경 기록은 "백엔드 준비 전". `metadata.source.view`는 더
// 부르지 않는다. Mock 미리보기: 임시 꼴 [MmStudentDetail] 예시.
part of '../metadata_manager_page.dart';

class _StudentDetailView extends StatefulWidget {
  const _StudentDetailView({
    super.key,
    required this.client,
    required this.service,
    required this.preview,
    required this.student,
    required this.revision,
    required this.onOpen,
    required this.onGo,
  });

  final ToolBackend client;
  final MetadataManagerService service;
  final MetadataPreviewSource preview;
  final MmStudentSummary student;
  final int revision;
  final void Function(_StudentView view, [String? id]) onOpen;

  /// 다른 탭으로 가기(④ 게임 폴더 연결).
  final ValueChanged<MetadataManagerTab> onGo;

  @override
  State<_StudentDetailView> createState() => _StudentDetailViewState();
}

class _StudentDetailViewState extends State<_StudentDetailView> {
  _Load<MmStudentDetail?> _detail = const _Load.loading();
  _Load<MmRead<List<MmBasicField>>?>? _basic;
  _Load<MmRead<MmStudentForms>?>? _forms;
  _Load<MmLegacyDetail>? _legacy;

  /// MMB `students.detail.get`(머리 보충 · 자산 타일 · 번들 · 변경 기록).
  _Load<MmRead<MmStudentRecord>?>? _record;
  final _scroll = ScrollController();
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_StudentDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision ||
        oldWidget.student.studentId != widget.student.studentId) {
      _load();
    }
  }

  @override
  void dispose() {
    _generation += 1;
    _scroll.dispose();
    super.dispose();
  }

  void _load() {
    final generation = ++_generation;
    final id = widget.student.studentId;
    _detail = const _Load.loading();
    widget.preview
        .studentDetail(id)
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            setState(() => _detail = _Load.value(value));
            if (value == null) _loadReal(generation, id);
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _detail = _Load.error(error));
          },
        );
  }

  /// 실제 값: 기본 정보(`students.basic.get`) · 폼 묶음(`students.forms.get`) · 플래너 자산(`metadata.debug.get`) ·
  /// 머리 보충 · 자산 판정 · 번들 · 변경 기록(MMB `students.detail.get`).
  void _loadReal(int generation, String id) {
    setState(() {
      _basic = const _Load.loading();
      _forms = const _Load.loading();
      _legacy = const _Load.loading();
      _record = const _Load.loading();
    });
    widget.preview
        .studentRecord(id)
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            setState(() => _record = _Load.value(value));
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _record = _Load.error(error));
          },
        );
    widget.preview
        .studentBasic(id)
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            setState(() => _basic = _Load.value(value));
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _basic = _Load.error(error));
          },
        );
    widget.preview
        .studentForms(id)
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            setState(() => _forms = _Load.value(value));
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _forms = _Load.error(error));
          },
        );
    widget.client
        .call('metadata.debug.get', {'student_id': id})
        .then(
          (value) {
            if (!mounted || generation != _generation) return;
            try {
              final detail = MmLegacyDetail.fromResult(value);
              setState(() => _legacy = _Load.value(detail));
            } on MmLegacyFormatException catch (error) {
              setState(() => _legacy = _Load.error(error));
            }
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            setState(() => _legacy = _Load.error(error));
          },
        );
  }

  void _reload() => setState(_load);

  @override
  Widget build(BuildContext context) {
    final detailLoad = _detail;
    if (detailLoad.loading) {
      return const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (detailLoad.error case final error?) {
      return Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('mm-detail-error'),
          emptyChip: '빈 상태',
          onRetry: _reload,
        ),
      );
    }
    final detail = detailLoad.value;
    final student = widget.student;
    final record = _record;
    final head = _DetailHead(
      student: student,
      detail: detail,
      record: record?.value?.data,
      onOpen: widget.onOpen,
    );
    final basic = detail == null
        ? _RealBasicSection(
            key: const ValueKey('metadata-manager-source-panel'),
            load: _basic,
            onRetry: _reload,
          )
        : _PreviewBasicSection(detail: detail);
    final history = _HistorySection(
      detail: detail,
      record: record,
      onRetry: _reload,
    );
    final forms = detail == null
        ? _RealFormsSection(
            load: _forms,
            studentId: student.studentId,
            onRetry: _reload,
          )
        : _PreviewFormsSection(detail: detail);
    final assets = detail == null
        ? _RealAssetsSection(
            legacy: _legacy,
            record: record,
            onRetry: _reload,
            onGo: widget.onGo,
          )
        : _PreviewAssetsSection(detail: detail, onGo: widget.onGo);
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= 1400;
        final height = constraints.maxHeight;
        final Widget body;
        if (twoColumns && height >= 820) {
          final leftWidth = (constraints.maxWidth * 0.41).clamp(600.0, 760.0);
          body = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: leftWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 55, child: basic),
                    const SizedBox(height: 16),
                    Expanded(flex: 45, child: history),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 31, child: forms),
                    const SizedBox(height: 16),
                    Expanded(flex: 69, child: assets),
                  ],
                ),
              ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              const SizedBox(height: 16),
              Expanded(child: body),
            ],
          );
        }
        // 좁거나 낮은 창: 한 줄씩 세로로(섹션마다 높이를 정하고 스크롤).
        final gutter = math.max(14.0, mmRailGutter(constraints.biggest));
        return DiagonalScrollbar(
          keyPrefix: 'mm-detail',
          controller: _scroll,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: SingleChildScrollView(
              key: const ValueKey('mm-detail-scroll'),
              controller: _scroll,
              // MMP1 #2: 아래 섹션(기본 정보 · 폼 · 자산 · 변경 기록)은 사선 레일 띠를 비킨다. 머리 카드는 맨 위에만 있어 레일이
              // 오른쪽 끝을 조금 지나므로 지금 여백(14) 그대로 둔다(이름을 자르지 않게).
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: head,
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: EdgeInsets.only(right: gutter),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: 560, child: basic),
                        const SizedBox(height: 16),
                        SizedBox(height: 330, child: forms),
                        const SizedBox(height: 16),
                        SizedBox(height: 560, child: assets),
                        const SizedBox(height: 16),
                        SizedBox(height: 420, child: history),
                      ],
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

/// 머리 카드(시안 1874 × 132, 초상 140 × 113, 이름 30).
class _DetailHead extends StatelessWidget {
  const _DetailHead({
    required this.student,
    required this.detail,
    required this.record,
    required this.onOpen,
  });

  final MmStudentSummary student;
  final MmStudentDetail? detail;

  /// 실제 모드 `students.detail.get`(머리 보충 한 줄).
  final MmStudentRecord? record;
  final void Function(_StudentView view, [String? id]) onOpen;

  @override
  Widget build(BuildContext context) {
    final tag = student.tag;
    final blocked = student.completeness
        .where((kind) => kind == MmBadgeKind.blocked)
        .length;
    final warned = student.completeness
        .where((kind) => kind == MmBadgeKind.warn)
        .length;
    final groupId = detail?.groupId;
    final source = student.source;
    return Container(
      key: const ValueKey('mm-detail-head'),
      constraints: const BoxConstraints(minHeight: 132),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
      decoration: BoxDecoration(
        color: MmColors.section,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MmColors.sectionLine),
      ),
      child: Row(
        children: [
          MmPortrait(
            asset: student.portraitAsset,
            width: 140,
            height: 113,
            radius: 9,
          ),
          const SizedBox(width: 18),
          Expanded(
            flex: 3,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: mmText(
                        student.name,
                        key: const ValueKey('mm-detail-name'),
                        style: mmDisplayStyle.copyWith(
                          fontSize: AppType.displayMediumSize,
                        ),
                      ),
                    ),
                    if (tag != null) ...[
                      const SizedBox(width: 10),
                      BaChip(
                        label: tag.label,
                        tone: tag == MmStudentTag.added
                            ? AppTones.pink
                            : AppTones.warn,
                      ),
                    ],
                    if (blocked > 0) ...[
                      const SizedBox(width: 10),
                      MmBadge(MmBadgeKind.blocked, label: '막힘', count: blocked),
                    ],
                    if (warned > 0) ...[
                      const SizedBox(width: 6),
                      MmBadge(MmBadgeKind.warn, label: '경고', count: warned),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Flexible(
                      child: mmText(student.studentId, style: mmMonoStyle),
                    ),
                    if (groupId != null) ...[
                      const SizedBox(width: 8),
                      const Text('· 묶음', style: mmMutedStyle),
                      const SizedBox(width: 8),
                      Flexible(child: mmText(groupId, style: mmMonoStyle)),
                    ],
                    if (source != null) ...[
                      const SizedBox(width: 8),
                      Flexible(child: MmSourceChip(source)),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                mmText(
                  detail?.headline ??
                      record?.headline ??
                      '실제 값 · 기본 정보 students.basic.get · 폼 students.forms.get · 자산 students.detail.get · metadata.debug.get(플래너 자산 폴더 기준)',
                  key: const ValueKey('mm-detail-headline'),
                  style: mmMutedStyle.copyWith(
                    fontSize: AppType.popoverBodySize,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            flex: 2,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                MmButton(
                  key: const ValueKey('mm-detail-aliases'),
                  label: '별명 편집',
                  height: 36,
                  onPressed: () => onOpen(_StudentView.aliases),
                ),
                MmButton(
                  key: const ValueKey('mm-detail-gifts'),
                  label: '선물',
                  height: 36,
                  onPressed: () => onOpen(_StudentView.gifts),
                ),
                MmButton(
                  key: const ValueKey('mm-detail-growth'),
                  label: '성장 재화',
                  height: 36,
                  onPressed: () => onOpen(_StudentView.growth),
                ),
                MmButton(
                  key: const ValueKey('mm-detail-editor'),
                  label: '편집기로 열기',
                  icon: Icons.edit_note,
                  height: 36,
                  variant: TonalButtonVariant.primary,
                  onPressed: () => onOpen(_StudentView.editor),
                ),
                const Tooltip(
                  message: '백엔드 준비 전 — 저장소 원본을 여는 메서드가 아직 없습니다',
                  child: MmButton(
                    key: ValueKey('mm-detail-raw'),
                    label: '저장소 원본 보기',
                    height: 36,
                    onPressed: null,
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

/// 실제 모드 기본 정보 = "이 값은 어디서 왔나"(A `students.basic.get` — label · 값 · 출처를 그대로).
class _RealBasicSection extends StatelessWidget {
  const _RealBasicSection({
    super.key,
    required this.load,
    required this.onRetry,
  });

  final _Load<MmRead<List<MmBasicField>>?>? load;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final load = this.load;
    final read = load?.value;
    final fields = read?.data;
    final Widget body;
    if (load == null || load.loading) {
      body = const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(minHeight: 2),
      );
    } else if (load.error case final error?) {
      body = Align(
        alignment: Alignment.topLeft,
        child: _failure(
          error,
          key: const ValueKey('mm-detail-basic-error'),
          emptyChip: '읽지 않음',
          onRetry: onRetry,
        ),
      );
    } else if (read == null) {
      body = const Align(
        alignment: Alignment.topCenter,
        child: MmPendingState(what: '학생 기본 정보'),
      );
    } else if (fields == null) {
      body = _MmUnavailableState(
        reasons: read.reasons,
        keyName: 'detail-basic',
      );
    } else {
      body = SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _BasicRows(fields),
            const SizedBox(height: 8),
            const Text(
              "'—'는 서버가 값을 모르는 자리입니다(확인되지 않음) · 실제 값(students.basic.get)",
              style: mmMutedStyle,
            ),
          ],
        ),
      );
    }
    return MmSection(
      title: '기본 정보',
      subtitle: '값마다 출처 · students.basic.get',
      badges: _mmPartialBadges(read, key: 'detail-basic'),
      trailing: [
        mmInfo('이 값은 어디서 왔나', const [
          '필드마다 지금 쓰는 값과 출처를 students.basic.get에서 읽습니다.',
          '출처가 아직 입증되지 않은 값은 "확인되지 않음"으로 둡니다(값을 지어내지 않습니다).',
        ], title: '이 값은 어디서 왔나'),
      ],
      child: body,
    );
  }
}

/// 기본 정보 줄들(`.kvt` 150 / 값 / 출처) — 미리보기 · 실제 모드가 같은 모양을 쓴다.
class _BasicRows extends StatelessWidget {
  const _BasicRows(this.fields);

  final List<MmBasicField> fields;

  Widget _value(MmBasicField field) {
    final badge = field.badge;
    final attributes = field.attributes;
    final value = field.value;
    final note = field.note;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badge != null)
          MmBadge(badge.$1, label: badge.$2, small: true)
        else if (attributes != null)
          MmAttributeChip(attributes)
        else
          Flexible(
            child: mmText(
              value ?? '—',
              style: value == null
                  ? mmMutedStyle
                  : field.mono
                  ? mmMonoStyle
                  : mmBodyStyle.copyWith(fontSize: AppType.bodySize),
            ),
          ),
        if (note != null) ...[
          const SizedBox(width: 6),
          Flexible(child: mmText(note, style: mmMutedStyle)),
        ],
        if (field.origin.isNotEmpty) ...[
          const SizedBox(width: 6),
          mmInfo(
            '${field.label} 출처',
            [
              '${field.label}: ${attributes ?? value ?? badge?.$2 ?? '—'}',
              ...field.origin,
            ],
            title: '이 값은 어디서 왔나',
            width: 340,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => MmTile(
    child: Column(
      children: [
        for (final field in fields)
          MmKeyValueRow(
            key: ValueKey('mm-detail-basic-${field.label}'),
            label: field.label,
            value: _value(field),
            trailing: MmSourceChip(field.source),
          ),
      ],
    ),
  );
}

/// 미리보기 기본 정보(`.kvt` 150 / 값 / 출처).
class _PreviewBasicSection extends StatelessWidget {
  const _PreviewBasicSection({required this.detail});

  final MmStudentDetail detail;

  @override
  Widget build(BuildContext context) => MmSection(
    key: const ValueKey('mm-detail-basic'),
    title: '기본 정보',
    subtitle: '값마다 출처 · (i)에서 원본 위치',
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BasicRows(detail.basic),
          const SizedBox(height: 8),
          const Text(
            "'—'는 시안에서 값을 정하지 않은 자리입니다 · 미리보기 예시 자료",
            style: mmMutedStyle,
          ),
        ],
      ),
    ),
  );
}

/// 이 학생의 변경 기록(시안 열 92 · 104 · 전→후 · 172 · 40 · 84, 행 34).
class _HistorySection extends StatelessWidget {
  const _HistorySection({
    required this.detail,
    required this.record,
    required this.onRetry,
  });

  final MmStudentDetail? detail;

  /// 실제 모드 `students.detail.get`(Mock은 null — [detail]이 전체).
  final _Load<MmRead<MmStudentRecord>?>? record;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    final load = record;
    final read = load?.value;
    final history = detail?.history ?? read?.data?.history;
    final Widget? notice = detail != null
        ? null
        : load == null || load.loading
        ? const LinearProgressIndicator(minHeight: 2)
        : load.error != null
        ? _failure(
            load.error!,
            key: const ValueKey('mm-detail-history-error'),
            emptyChip: '빈 상태',
            onRetry: onRetry,
          )
        : read != null && read.data == null
        ? _MmUnavailableState(reasons: read.reasons, keyName: 'detail-history')
        : null;
    return MmSection(
      key: const ValueKey('mm-detail-history'),
      title: '이 학생의 변경 기록',
      subtitle: '지난 배포 ${detail?.historyBase ?? '—'} 이후 · ⑥ 변경 검토와 같은 기록',
      badges: [
        if (history == null && notice == null) const MmPendingBadge(),
        ..._mmPartialBadges(read, key: 'detail-history'),
      ],
      child: notice != null
          ? Align(alignment: Alignment.topLeft, child: notice)
          : history == null
          ? const MmPendingState(what: '학생별 변경 기록')
          : MmTable(
              keyPrefix: 'mm-detail-history-table',
              rowHeight: 34,
              columns: const [
                MmColumn('시각', width: 92),
                MmColumn('필드', width: 104),
                MmColumn('전 → 후'),
                MmColumn('출처', width: 172, hideBelow: 640),
                MmColumn('등급', width: 40),
                MmColumn('상태', width: 84),
              ],
              rowCount: history.length,
              toneOf: (index) => switch (history[index].kind) {
                MmBadgeKind.blocked => MmRowTone.blocked,
                MmBadgeKind.warn => MmRowTone.warn,
                _ => MmRowTone.normal,
              },
              // 실제 모드의 빈 기록은 "변경 없음"이 아니라 기록 없음(서버 사유가 Page에 있다).
              empty: detail == null
                  ? const MmEmptyTable(
                      key: ValueKey('mm-detail-history-empty'),
                      title: '기록 없음',
                      message: '읽을 수 있는 변경 · 승인 기록이 없습니다.',
                    )
                  : const MmEmptyTable(
                      title: '변경 없음',
                      kind: MmBadgeKind.ok,
                      message: '지난 배포 뒤 바뀐 값이 없습니다.',
                    ),
              cells: (index) {
                final row = history[index];
                final before = row.before;
                final after = row.after;
                final level = row.level;
                return [
                  Text(row.at ?? '—', style: mmMutedStyle),
                  Text(row.field),
                  before == null || after == null
                      ? Text(after ?? before ?? '—', style: mmMutedStyle)
                      : MmDiffCell(before: before, after: after),
                  MmSourceChip(row.source),
                  level == null
                      ? const Text('—', style: mmMutedStyle)
                      : mmFit(
                          BaChip(
                            label: level,
                            height: 20,
                            tone: switch (level) {
                              'L3' => AppTones.pink,
                              'L2' => AppTones.info,
                              _ => AppTones.gray,
                            },
                          ),
                        ),
                  MmBadge(row.kind, label: row.state, small: true),
                ];
              },
            ),
    );
  }
}

/// 미리보기 폼 묶음 · 인연 공유.
class _PreviewFormsSection extends StatelessWidget {
  const _PreviewFormsSection({required this.detail});

  final MmStudentDetail detail;

  @override
  Widget build(BuildContext context) => MmSection(
    key: const ValueKey('mm-detail-forms'),
    title: '폼 묶음 · 인연 공유',
    subtitle: detail.groupId == null
        ? '폼 ${detail.members.length}'
        : '묶음 ${detail.groupId} · 폼 ${detail.members.length}',
    trailing: const [
      Tooltip(
        message: '백엔드 준비 전 — 묶음을 고치는 메서드가 아직 없습니다',
        child: MmButton(label: '묶음 편집', height: 30, onPressed: null),
      ),
    ],
    child: SingleChildScrollView(
      child: _FormsBody(
        studentId: detail.studentId,
        members: detail.members,
        shares: detail.shares,
      ),
    ),
  );
}

/// 폼 구성원 타일 줄 + 공유 줄(미리보기 · 실제 모드가 같은 모양을 쓴다).
class _FormsBody extends StatelessWidget {
  const _FormsBody({
    required this.studentId,
    required this.members,
    required this.shares,
  });

  final String studentId;
  final List<MmFormMember> members;
  final List<MmFormShare> shares;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          for (final (index, member) in members.indexed) ...[
            if (index > 0) const SizedBox(width: 10),
            Expanded(
              child: MmTile(
                selected: member.studentId == studentId,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    MmPortrait(
                      asset: member.portraitAsset,
                      width: 64,
                      height: 64,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: mmText(
                                  member.name,
                                  style: mmStrongStyle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              mmText(member.label, style: mmMutedStyle),
                              if (member.tag case final tag?) ...[
                                const SizedBox(width: 6),
                                BaChip(
                                  label: tag.label,
                                  tone: AppTones.pink,
                                  height: 20,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          mmText(member.studentId, style: mmMonoStyle),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              mmAttributes(member.attack, member.defense),
                              const SizedBox(width: 6),
                              MmBadge(
                                member.kr.kind,
                                label: 'KR ${member.kr.label}',
                                small: true,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: _statusBadge(
                                  member.status,
                                  member.statusText,
                                ),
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
          ],
        ],
      ),
      const SizedBox(height: 10),
      if (shares.isEmpty)
        const Text('같은 묶음의 다른 폼이 없습니다.', style: mmMutedStyle)
      else
        MmTile(
          child: Column(
            children: [
              for (final share in shares)
                MmKeyValueRow(
                  label: share.label,
                  value: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BaChip(
                        label: switch (share.shared) {
                          true => '공유',
                          false => '따로',
                          null => '확인되지 않음',
                        },
                        tone: share.shared == true
                            ? AppTones.ok
                            : AppTones.gray,
                        height: 20,
                      ),
                      if (share.note case final note?) ...[
                        const SizedBox(width: 6),
                        Flexible(child: mmText(note, style: mmMutedStyle)),
                      ],
                    ],
                  ),
                  trailing: MmSourceChip(share.source),
                ),
            ],
          ),
        ),
    ],
  );
}

/// 실제 모드 폼 묶음 · 공유(A `students.forms.get`). 묶음 편집은 꺼져 있다(사유 = 서버 `forms_edit`).
class _RealFormsSection extends StatelessWidget {
  const _RealFormsSection({
    required this.load,
    required this.studentId,
    required this.onRetry,
  });

  final _Load<MmRead<MmStudentForms>?>? load;
  final String studentId;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final load = this.load;
    final read = load?.value;
    final forms = read?.data;
    final Widget body;
    if (load == null || load.loading) {
      body = const LinearProgressIndicator(minHeight: 2);
    } else if (load.error case final error?) {
      body = _failure(
        error,
        key: const ValueKey('mm-detail-forms-error'),
        emptyChip: '빈 상태',
        onRetry: onRetry,
      );
    } else if (read == null) {
      body = const MmPendingState(what: '폼 묶음 · 공유');
    } else if (forms == null) {
      body = _MmUnavailableState(
        reasons: read.reasons,
        keyName: 'detail-forms',
      );
    } else {
      body = _FormsBody(
        studentId: studentId,
        members: forms.members,
        shares: forms.shares,
      );
    }
    return MmSection(
      key: const ValueKey('mm-detail-forms'),
      title: '폼 묶음 · 인연 공유',
      subtitle: switch (forms) {
        null => 'students.forms.get',
        MmStudentForms(:final groupId?) =>
          '묶음 $groupId · 폼 ${forms.members.length}',
        _ => '폼 ${forms.members.length}',
      },
      badges: _mmPartialBadges(read, key: 'detail-forms'),
      trailing: [
        mmGuardedButton(
          key: const ValueKey('mm-detail-forms-edit'),
          label: '묶음 편집',
          height: 30,
          onPressed: null,
          reason: _mmWriteOff(context, MmWriteCapability.formsEdit),
        ),
      ],
      child: SingleChildScrollView(child: body),
    );
  }
}

/// 미리보기 자산 상태(시안 타일 4 + 번들 표).
class _PreviewAssetsSection extends StatelessWidget {
  const _PreviewAssetsSection({required this.detail, required this.onGo});

  final MmStudentDetail detail;
  final ValueChanged<MetadataManagerTab> onGo;

  @override
  Widget build(BuildContext context) => MmSection(
    key: const ValueKey('mm-detail-assets'),
    title: '자산 상태',
    subtitle: detail.assetScope,
    trailing: const [
      Tooltip(
        message: '백엔드 준비 전 — 학생 하나만 다시 점검하는 메서드가 아직 없습니다',
        child: MmButton(label: '이 학생만 다시 점검', height: 30, onPressed: null),
      ),
    ],
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 900 ? 4 : 2;
              final width =
                  (constraints.maxWidth - 10 * (columns - 1)) / columns;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final asset in detail.assets)
                    SizedBox(
                      width: width,
                      child: _AssetTileView(
                        key: ValueKey('mm-detail-asset-${asset.label}'),
                        label: asset.label,
                        status: asset.status,
                        path: asset.addressKey ?? '—',
                        note: asset.note,
                        previewAsset: asset.previewAsset,
                      ),
                    ),
                ],
              );
            },
          ),
          if (detail.assetNote case final note?) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const MmBadge(MmBadgeKind.blocked, small: true),
                const SizedBox(width: 8),
                Expanded(child: mmText(note, style: mmMutedStyle)),
                const SizedBox(width: 8),
                MmButton(
                  key: const ValueKey('mm-detail-go-links'),
                  label: '④ 게임 폴더 연결에서 보기',
                  height: 28,
                  onPressed: () => onGo(MetadataManagerTab.assets),
                ),
              ],
            ),
          ],
          if (detail.bundles.isNotEmpty) ...[
            const SizedBox(height: 10),
            _bundleTable(detail.bundles),
          ],
        ],
      ),
    ),
  );
}

/// 자산 번들 표(Mock · 실제 모드 같은 꼴 — 판정은 status 그대로).
Widget _bundleTable(List<MmAssetBundle> bundles) => MmTable(
  keyPrefix: 'mm-detail-bundles',
  shrinkWrap: true,
  rowHeight: 32,
  columns: const [
    MmColumn('그림', width: 96),
    MmColumn('번들 파일'),
    MmColumn('텍스처', width: 220, hideBelow: 700),
    MmColumn('판정', width: 120),
  ],
  rowCount: bundles.length,
  toneOf: (index) => bundles[index].status.$1 == MmBadgeKind.blocked
      ? MmRowTone.blocked
      : MmRowTone.normal,
  cells: (index) {
    final bundle = bundles[index];
    return [
      Text(bundle.label),
      Text(bundle.bundle ?? bundle.note ?? '—', style: mmMonoStyle),
      Text(bundle.texture ?? '—', style: mmMonoStyle),
      mmFit(MmBadge(bundle.status.$1, label: bundle.status.$2, small: true)),
    ];
  },
);

/// 자산 타일 하나.
class _AssetTileView extends StatelessWidget {
  const _AssetTileView({
    super.key,
    required this.label,
    required this.status,
    required this.path,
    this.note,
    this.previewAsset,
  });

  final String label;

  /// 판정(Mock = 판정 8종 글자, 실제 모드 = 서버 status 그대로).
  final MmStatus? status;
  final String path;
  final String? note;
  final String? previewAsset;

  @override
  Widget build(BuildContext context) {
    final status = this.status;
    final missing = status != null && status.$1 == MmBadgeKind.blocked;
    return MmTile(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: mmText(label, style: mmStrongStyle)),
              if (status != null) _mmStatusBadge(status),
            ],
          ),
          const SizedBox(height: 9),
          MmPortrait(
            asset: previewAsset,
            width: double.infinity,
            height: 120,
            radius: 7,
            missing: missing,
            missingLabel: missing ? '미리보기 없음' : null,
          ),
          const SizedBox(height: 9),
          Text(
            path,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mmMonoStyle.copyWith(fontSize: AppType.captionSize),
          ),
          if (note case final note?) ...[
            const SizedBox(height: 4),
            Text(
              note,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: mmMutedStyle.copyWith(fontSize: AppType.captionPlusSize),
            ),
          ],
        ],
      ),
    );
  }
}

/// 실제 모드 자산 상태: 위 = MMB `students.detail.get`의 자산 타일(서버 status 그대로) · 번들, 아래 = 기존 `metadata.debug.get`
/// "플래너 자산 폴더" 줄(사용자 결정 2026-11-13 1 — 호출 · 값 그대로). 설치본 점검은 ④.
class _RealAssetsSection extends StatelessWidget {
  const _RealAssetsSection({
    required this.legacy,
    required this.record,
    required this.onRetry,
    required this.onGo,
  });

  final _Load<MmLegacyDetail>? legacy;
  final _Load<MmRead<MmStudentRecord>?>? record;
  final VoidCallback onRetry;
  final ValueChanged<MetadataManagerTab> onGo;

  Widget _recordBody() {
    final load = record;
    if (load == null || load.loading) {
      return const LinearProgressIndicator(minHeight: 2);
    }
    if (load.error case final error?) {
      return _failure(
        error,
        key: const ValueKey('mm-detail-record-error'),
        emptyChip: '빈 상태',
        onRetry: onRetry,
      );
    }
    final read = load.value;
    final data = read?.data;
    if (read == null) return const MmPendingState(what: '학생 자산 판정');
    if (data == null) {
      return _MmUnavailableState(
        reasons: read.reasons,
        keyName: 'detail-assets',
      );
    }
    return Column(
      key: const ValueKey('mm-detail-record'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.assetScope case final scope?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: mmText(scope, style: mmMutedStyle),
          ),
        if (data.assets.isEmpty)
          const MmEmptyTable(
            key: ValueKey('mm-detail-record-empty'),
            title: '자산 판정 없음',
            message: '서버가 준 자산 타일이 없습니다.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 900 ? 4 : 2;
              final width =
                  (constraints.maxWidth - 10 * (columns - 1)) / columns;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final (index, asset) in data.assets.indexed)
                    SizedBox(
                      width: width,
                      child: _AssetTileView(
                        key: ValueKey('mm-detail-record-asset-$index'),
                        label: asset.label,
                        status: asset.status,
                        path: asset.addressKey ?? '—',
                        note: asset.note,
                        previewAsset: asset.previewAsset,
                      ),
                    ),
                ],
              );
            },
          ),
        if (data.assetNote case final note?) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: mmText(note, style: mmMutedStyle)),
              const SizedBox(width: 8),
              MmButton(
                key: const ValueKey('mm-detail-go-links'),
                label: '④ 게임 폴더 연결에서 보기',
                height: 28,
                onPressed: () => onGo(MetadataManagerTab.assets),
              ),
            ],
          ),
        ],
        if (data.bundles.isNotEmpty) ...[
          const SizedBox(height: 10),
          _bundleTable(data.bundles),
        ],
      ],
    );
  }

  Widget _legacyLine() {
    final legacy = this.legacy;
    if (legacy == null || legacy.loading) {
      return const LinearProgressIndicator(minHeight: 2);
    }
    if (legacy.error case final error?) {
      return _failure(
        error,
        key: const ValueKey('mm-detail-assets-error'),
        emptyChip: '빈 상태',
        onRetry: onRetry,
      );
    }
    final assets = legacy.value!.assets;
    Widget presence(bool present) => present
        ? const MmBadge(MmBadgeKind.ok, label: '있음', small: true)
        : const MmBadge(MmBadgeKind.blocked, label: '없음', small: true);
    Widget item(String key, String label, Widget badge, String path) => Row(
      key: ValueKey('mm-detail-asset-$key'),
      mainAxisSize: MainAxisSize.min,
      children: [
        mmText(label, style: mmCapStyle),
        const SizedBox(width: 6),
        badge,
        const SizedBox(width: 6),
        Flexible(
          child: mmText(
            path,
            style: mmMonoStyle.copyWith(fontSize: AppType.captionSize),
          ),
        ),
      ],
    );
    return Wrap(
      key: const ValueKey('mm-detail-legacy'),
      spacing: 18,
      runSpacing: 6,
      children: [
        item(
          '초상',
          '초상',
          presence(assets.portrait),
          assets.portraitAsset ?? '— · 플래너 자산 폴더에 없음',
        ),
        item(
          '엘레프',
          '엘레프',
          presence(assets.eleph),
          assets.elephAsset ?? '— · 플래너 자산 폴더에 없음',
        ),
        item(
          '인식',
          '인식 템플릿',
          MmBadge(
            assets.recognitionKind,
            label: '${assets.matchFound} / ${assets.matchTotal}',
            small: true,
          ),
          'backend/assets/recognition/v1/templates/students',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => MmSection(
    key: const ValueKey('mm-detail-assets'),
    title: '자산 상태',
    subtitle: '자산 판정 students.detail.get · 설치본 점검은 ④ 게임 폴더 연결',
    badges: _mmPartialBadges(record?.value, key: 'detail-assets'),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _recordBody(),
          const SizedBox(height: 14),
          mmText('플래너 자산 폴더 (metadata.debug.get)', style: mmCapStyle),
          const SizedBox(height: 6),
          _legacyLine(),
        ],
      ),
    ),
  );
}
