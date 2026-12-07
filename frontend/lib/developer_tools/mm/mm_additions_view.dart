// 학생 추가 승인 화면(R-39, MMC 계약 초안 5 · 설계 `regen/design.md` 2 · 3 · 7 · 9).
//
// - 왼쪽: 학생 추가 후보 목록(감지 후보 + 승인 목록의 상태 · 단계). 줄을 누르면 오른쪽에 그 후보 하나를 연다(`form.get` 1회).
// - 오른쪽: 도움 표시(일본어 이름 · 개발 이름 · 학교) + 입력 칸 둘(학생 id · 한국어 표시 이름) + 한국 출시(날짜 · 출시됨 · JP 전용)
//   + 애장품(한국판 값 — CM R-37) + 사유. 입력하는 대로 `rules`로 잰다(screen_checkable 9코드, 앞뒤 공백 제거 + ASCII 소문자 + 전체 일치). 화면이 못
//   재는 코드에는 "승인할 때 한 번 더 확인합니다"를 붙인다. 다른 옷 안내는 `rules.students`의 기본 id 행으로 채운다.
// - 승인 · 보류 단추는 phase와 `can_approve` · `can_hold`를 따른다. 설치 뒤에는 꺼지고 `already_installed` 문구를 보인다.
//   승인이 거절되면 `details.problems`를 문구표로 보인다(백엔드 원문 0).
// - 위 "승인 목록"은 `approvals.get`(counts 5칸 · 행)이다.
// 문구는 계약 labels(`mm_read_contract_additions.dart`에 고정)에서 온다. 이 파일이 새로 쓴 문구는 단추 · 칸 이름과 안내 몇 줄이다.
import 'package:flutter/material.dart';

import '../../ui/kit/buttons.dart';
import 'mm_additions_source.dart';
import 'mm_parts.dart';
import 'mm_read_contract.dart';

/// 화면이 새로 쓴 문구(내부 용어 없이).
abstract final class MmAdditionsUiText {
  static const title = '학생 추가 승인';
  static const candidatesTab = '추가 후보';
  static const approvalsTab = '승인 목록';
  static const pickCandidate = '왼쪽에서 학생 후보를 고르세요';
  static const noCandidates = '승인할 학생 후보가 없습니다';
  static const readFailed = '읽지 못했습니다';
  static const shapeFailed = '받은 자료의 꼴이 맞지 않습니다. 화면을 다시 열어 주세요.';
  static const fixProblems = '위 문제를 고치면 승인할 수 있습니다.';
  static const dateShape = '날짜는 2026-12-06 꼴로 씁니다.';
  static const reasonShape = '사유는 100자 안에서 씁니다.';
  static const holdNeedsReason = '보류할 때는 사유를 적습니다.';
  static const busy = '저장하는 중입니다.';
  static const reopen = '화면을 다시 열어 주세요.';
  static const approveOff = '지금은 승인할 수 없습니다.';
  static const holdOff = '지금은 보류할 수 없습니다.';
  static const written = '저장했습니다.';
  static const writeRefused = '저장하지 않았습니다';
  static const whereMock = 'Mock 미리보기 · 메모리에만 반영합니다(파일에 쓰지 않음)';
  static const whereUser = '사용자 폴더';

  /// R-39: 새 버전이 없어 고정 버전의 예전 학생만 후보일 때(감지 `catalog_gap_only`).
  static String oldStudents(String? versionId) =>
      '예전 학생 · 고정 버전 ${versionId ?? '—'} 기준입니다. 승인은 이 버전에 묶이고, 설치 전에 고정 버전이 바뀌면 다시 승인합니다.';
}

/// 학생 추가 승인 화면 전체(후보 목록 · 후보 하나 · 승인 목록).
class MmStudentAdditionsView extends StatefulWidget {
  const MmStudentAdditionsView({super.key, required this.source, this.onClose});

  final MmAdditionsSource source;
  final VoidCallback? onClose;

  @override
  State<MmStudentAdditionsView> createState() => _MmStudentAdditionsViewState();
}

enum _AdditionsPane { candidates, approvals }

/// 목록 한 줄(감지 후보 또는 승인 기록만 남은 학생).
class _AdditionRow {
  const _AdditionRow({
    required this.candidateId,
    this.candidate,
    this.approval,
  });

  final String candidateId;
  final MmAdditionCandidate? candidate;
  final MmAdditionApproval? approval;
}

String _errorText(Object error) => switch (error) {
  MmReadRemoteError() => error.type.text,
  _ => MmAdditionsUiText.shapeFailed,
};

class _MmStudentAdditionsViewState extends State<MmStudentAdditionsView> {
  _AdditionsPane _pane = _AdditionsPane.candidates;
  bool _loading = true;
  int _generation = 0;
  MmAdditionCandidateList? _candidates;
  Object? _candidatesError;
  MmAdditionPage<MmAdditionApprovals>? _approvals;
  Object? _approvalsError;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() => _loading = true);
    MmAdditionCandidateList? candidates;
    Object? candidatesError;
    MmAdditionPage<MmAdditionApprovals>? approvals;
    Object? approvalsError;
    try {
      candidates = await widget.source.candidates();
    } on Object catch (error) {
      candidatesError = error;
    }
    try {
      approvals = await widget.source.approvals();
    } on Object catch (error) {
      approvalsError = error;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading = false;
      _candidates = candidates;
      _candidatesError = candidatesError;
      _approvals = approvals;
      _approvalsError = approvalsError;
    });
  }

  List<_AdditionRow> get _rows {
    final approvals = {
      for (final row
          in _approvals?.data?.approvals ?? const <MmAdditionApproval>[])
        row.candidateId: row,
    };
    final rows = <_AdditionRow>[];
    final seen = <String>{};
    for (final candidate
        in _candidates?.rows ?? const <MmAdditionCandidate>[]) {
      if (!seen.add(candidate.candidateId)) continue;
      rows.add(
        _AdditionRow(
          candidateId: candidate.candidateId,
          candidate: candidate,
          approval: approvals[candidate.candidateId],
        ),
      );
    }
    for (final approval in approvals.values) {
      if (!seen.add(approval.candidateId)) continue;
      rows.add(
        _AdditionRow(candidateId: approval.candidateId, approval: approval),
      );
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final onClose = widget.onClose;
    return Column(
      key: const ValueKey('mm-add'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final (pane, label, key) in const [
              (
                _AdditionsPane.candidates,
                MmAdditionsUiText.candidatesTab,
                'mm-add-tab-candidates',
              ),
              (
                _AdditionsPane.approvals,
                MmAdditionsUiText.approvalsTab,
                'mm-add-tab-approvals',
              ),
            ]) ...[
              MmButton(
                key: ValueKey(key),
                label: label,
                height: 30,
                variant: _pane == pane
                    ? TonalButtonVariant.primary
                    : TonalButtonVariant.normal,
                onPressed: () => setState(() => _pane = pane),
              ),
              const SizedBox(width: 6),
            ],
            const Spacer(),
            if (widget.source.isPreview) ...[
              const MmTag('미리보기 · 예시 자료', tone: MmTagTone.pink),
              const SizedBox(width: 8),
            ],
            MmButton(
              key: const ValueKey('mm-add-reload'),
              label: '다시 읽기',
              icon: Icons.refresh,
              height: 30,
              onPressed: _loading ? null : _load,
            ),
            if (onClose != null) ...[
              const SizedBox(width: 6),
              MmButton(
                key: const ValueKey('mm-add-close'),
                label: '닫기',
                height: 30,
                onPressed: onClose,
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: switch (_pane) {
            _AdditionsPane.candidates => _candidatesPane(),
            _AdditionsPane.approvals => _approvalsPane(),
          },
        ),
      ],
    );
  }

  Widget _candidatesPane() {
    final selected = _selected;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 400, child: _listSection()),
        const SizedBox(width: 12),
        Expanded(
          child: selected == null
              ? const MmSection(
                  title: MmAdditionsUiText.title,
                  child: Center(
                    child: MmEmptyTable(
                      key: ValueKey('mm-add-form-none'),
                      title: MmAdditionsUiText.pickCandidate,
                    ),
                  ),
                )
              : MmAdditionFormPane(
                  key: ValueKey('mm-add-form-$selected'),
                  source: widget.source,
                  candidateId: selected,
                  onWritten: _load,
                ),
        ),
      ],
    );
  }

  Widget _listSection() {
    final candidates = _candidates;
    final rows = _rows;
    final error = _candidatesError;
    return MmSection(
      key: const ValueKey('mm-add-list'),
      title: MmAdditionsUiText.candidatesTab,
      subtitle: _approvals?.data?.toVersionId,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (error != null)
              _line(
                '후보 목록을 ${MmAdditionsUiText.readFailed} · ${_errorText(error)}',
                key: 'mm-add-list-error',
                style: mmMutedStyle.copyWith(color: MmColors.blockedText),
              ),
            for (final (index, reason)
                in (candidates?.reasons ?? const <String>[]).indexed)
              _line('· $reason', key: 'mm-add-list-reason-$index'),
            if (candidates != null && candidates.oldStudentsOnly)
              _line(
                MmAdditionsUiText.oldStudents(candidates.versionId),
                key: 'mm-add-list-old-students',
              ),
            if (candidates?.truncated ?? false)
              _line('앞부분만 보입니다', key: 'mm-add-list-truncated'),
            const SizedBox(height: 6),
            MmTable(
              keyPrefix: 'mm-add-rows',
              shrinkWrap: true,
              rowHeight: 52,
              columns: const [MmColumn('후보', flex: 3), MmColumn('상태', flex: 2)],
              rowCount: rows.length,
              rowKey: (index) =>
                  ValueKey('mm-add-row-${rows[index].candidateId}'),
              toneOf: (index) => rows[index].candidateId == _selected
                  ? MmRowTone.selected
                  : MmRowTone.normal,
              onTap: (index) =>
                  setState(() => _selected = rows[index].candidateId),
              empty: _loading
                  ? null
                  : const MmEmptyTable(
                      key: ValueKey('mm-add-rows-none'),
                      title: MmAdditionsUiText.noCandidates,
                      kind: MmBadgeKind.ok,
                    ),
              cells: (index) => _rowCells(rows[index]),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _rowCells(_AdditionRow row) {
    final candidate = row.candidate;
    final approval = row.approval;
    final title = candidate == null
        ? (approval?.displayName ?? row.candidateId)
        : candidate.label;
    final sub = candidate == null
        ? '${approval?.studentId ?? '—'} · #${approval?.characterId}'
        : '${candidate.devName ?? '—'} · #${candidate.characterId}';
    return [
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mmText(title, style: mmStrongStyle),
          mmText(sub, style: mmMutedStyle),
        ],
      ),
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mmFit(
            _stateTag(approval, key: 'mm-add-row-state-${row.candidateId}'),
          ),
          mmText(
            (approval?.phase ?? MmAdditionPhase.candidate).label,
            style: mmMutedStyle,
          ),
        ],
      ),
    ];
  }

  Widget _approvalsPane() {
    final read = _approvals;
    final error = _approvalsError;
    final data = read?.data;
    return MmSection(
      key: const ValueKey('mm-add-approvals'),
      title: MmAdditionsUiText.approvalsTab,
      subtitle: data?.toVersionId,
      badges: [
        if (read != null && read.partial)
          const MmBadge(MmBadgeKind.unknown, label: '일부 확인 전', small: true),
      ],
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (error != null)
              MmEmptyTable(
                key: const ValueKey('mm-add-approvals-error'),
                title: '승인 목록을 ${MmAdditionsUiText.readFailed}',
                message: _errorText(error),
                kind: MmBadgeKind.blocked,
              ),
            if (read != null)
              for (final reason in read.reasons)
                _line('· ${reason.text}', key: 'mm-add-reason-${reason.wire}'),
            if (data != null) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final count in MmAdditionCount.values)
                    MmTag(
                      '${count.label} ${data.counts[count]}',
                      key: ValueKey('mm-add-count-${count.wire}'),
                      tone: count == MmAdditionCount.invalid
                          ? MmTagTone.warn
                          : MmTagTone.gray,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              MmTable(
                keyPrefix: 'mm-add-approvals-table',
                shrinkWrap: true,
                rowHeight: 34,
                columns: const [
                  MmColumn('후보', flex: 2),
                  MmColumn('학생 id', flex: 2),
                  MmColumn('표시 이름', flex: 2),
                  MmColumn('상태', flex: 2),
                  MmColumn('단계', flex: 3),
                  MmColumn('한국 출시', flex: 2),
                  MmColumn('사유', flex: 2),
                ],
                rowCount: data.approvals.length,
                rowKey: (index) => ValueKey(
                  'mm-add-approval-${data.approvals[index].candidateId}',
                ),
                empty: const MmEmptyTable(
                  key: ValueKey('mm-add-approvals-none'),
                  title: '승인한 학생이 없습니다',
                  kind: MmBadgeKind.ok,
                ),
                cells: (index) {
                  final row = data.approvals[index];
                  return [
                    mmText('#${row.characterId}', style: mmMonoStyle),
                    mmText(row.studentId ?? '—', style: mmMonoStyle),
                    mmText(row.displayName ?? '—'),
                    mmFit(_stateTag(row)),
                    mmText(row.phase.label),
                    mmText(mmAdditionKrReleaseLabel(row.krRelease)),
                    mmText(row.reason ?? '—', style: mmMutedStyle),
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

/// 상태 꼬리표: 승인 · 보류 · 후보가 바뀌어 풀림 · 없음.
Widget _stateTag(MmAdditionApproval? approval, {String? key}) {
  final ValueKey<String>? tagKey = key == null ? null : ValueKey(key);
  if (approval == null) {
    return MmTag('—', key: tagKey, tone: MmTagTone.gray);
  }
  if (!approval.subjectValid) {
    return MmTag(
      MmAdditionCount.invalid.label,
      key: tagKey,
      tone: MmTagTone.warn,
    );
  }
  return MmTag(
    approval.state.label,
    key: tagKey,
    tone: approval.state == MmAdditionState.approved
        ? MmTagTone.ok
        : MmTagTone.gray,
  );
}

/// 여러 줄 글(말줄임 없이 감싼다).
Widget _line(String text, {String? key, TextStyle style = mmMutedStyle}) =>
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(text, key: key == null ? null : ValueKey(key), style: style),
    );

/// 한국 출시 고르기.
enum _KrMode { jpOnly, released, date }

/// 후보 하나(`form.get`): 도움 표시 · 입력 · 즉시 검사 · 승인 · 보류.
class MmAdditionFormPane extends StatefulWidget {
  const MmAdditionFormPane({
    super.key,
    required this.source,
    required this.candidateId,
    this.onWritten,
  });

  final MmAdditionsSource source;
  final String candidateId;

  /// 승인 · 보류가 저장된 뒤(목록을 다시 읽는다).
  final VoidCallback? onWritten;

  @override
  State<MmAdditionFormPane> createState() => _MmAdditionFormPaneState();
}

class _MmAdditionFormPaneState extends State<MmAdditionFormPane> {
  final _id = TextEditingController();
  final _name = TextEditingController();
  final _date = TextEditingController();
  final _reason = TextEditingController();

  bool _loading = true;
  MmAdditionPage<MmAdditionForm>? _page;
  Object? _error;
  _KrMode _kr = _KrMode.jpOnly;
  MmAdditionFavorite _favorite = MmAdditionFavorite.no;
  bool _busy = false;

  /// 마지막 쓰기 결과.
  MmAdditionWriteError? _refused;
  Object? _writeFailed;
  MmAdditionWritePage? _written;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    _date.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final page = await widget.source.form(widget.candidateId);
      if (!mounted) return;
      final approval = page.data?.approval;
      _id.text = approval?.studentId ?? '';
      _name.text = approval?.displayName ?? '';
      final kr = approval?.krRelease;
      _kr = switch (kr) {
        null => _KrMode.jpOnly,
        mmAdditionKrReleased => _KrMode.released,
        _ => _KrMode.date,
      };
      _date.text = _kr == _KrMode.date ? kr! : '';
      _favorite = approval?.hasFavoriteItem ?? MmAdditionFavorite.no;
      _reason.text = '';
      setState(() {
        _loading = false;
        _page = page;
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  String? get _krValue => switch (_kr) {
    _KrMode.jpOnly => null,
    _KrMode.released => mmAdditionKrReleased,
    _KrMode.date => _date.text.trim(),
  };

  bool get _krValid =>
      _kr != _KrMode.date || mmAdditionIsKrDate(_date.text.trim());

  String? get _reasonValue {
    final reason = _reason.text.trim();
    return reason.isEmpty ? null : reason;
  }

  bool get _reasonValid {
    final reason = _reasonValue;
    return reason == null || mmAdditionIsShortText(reason);
  }

  String? _approveOff(
    MmAdditionPage<MmAdditionForm> page,
    MmAdditionCheck check,
  ) {
    final form = page.data!;
    if (form.phase == MmAdditionPhase.installed) {
      return MmAdditionProblem.alreadyInstalled.text;
    }
    if (!form.canApprove.enabled) {
      return form.canApprove.disabledReason ?? MmAdditionsUiText.approveOff;
    }
    if (page.snapshotId == null) return MmAdditionsUiText.reopen;
    if (!check.ok) return MmAdditionsUiText.fixProblems;
    if (!_krValid) return MmAdditionsUiText.dateShape;
    if (!_reasonValid) return MmAdditionsUiText.reasonShape;
    if (_busy) return MmAdditionsUiText.busy;
    return null;
  }

  String? _holdOff(MmAdditionPage<MmAdditionForm> page) {
    final form = page.data!;
    if (form.phase == MmAdditionPhase.installed) {
      return MmAdditionProblem.alreadyInstalled.text;
    }
    if (!form.canHold.enabled) {
      return form.canHold.disabledReason ?? MmAdditionsUiText.holdOff;
    }
    if (page.snapshotId == null) return MmAdditionsUiText.reopen;
    if (_reasonValue == null) return MmAdditionsUiText.holdNeedsReason;
    if (!_reasonValid) return MmAdditionsUiText.reasonShape;
    if (_busy) return MmAdditionsUiText.busy;
    return null;
  }

  Future<bool> _confirm(String title, List<(String, String)> what) async {
    final where = widget.source.isPreview
        ? MmAdditionsUiText.whereMock
        : '${MmAdditionsUiText.whereUser} · ${MmAdditionReceipt.storageDisplay}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) =>
          _MmAdditionConfirm(title: title, what: what, where: where),
    );
    return confirmed ?? false;
  }

  Future<void> _write(Future<MmAdditionWritePage> Function() call) async {
    setState(() {
      _busy = true;
      _refused = null;
      _writeFailed = null;
      _written = null;
    });
    MmAdditionWritePage? written;
    MmAdditionWriteError? refused;
    Object? failed;
    try {
      written = await call();
    } on MmAdditionWriteError catch (error) {
      refused = error;
    } on Object catch (error) {
      failed = error;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (written != null) {
      await _load();
      if (!mounted) return;
      setState(() => _written = written);
      widget.onWritten?.call();
      return;
    }
    setState(() {
      _refused = refused;
      _writeFailed = failed;
    });
  }

  Future<void> _approve(MmAdditionPage<MmAdditionForm> page) async {
    final form = page.data!;
    final id = _id.text.trim();
    final name = _name.text.trim();
    final split = mmAdditionSplitName(name);
    final kr = _krValue;
    final ok = await _confirm(MmAdditionsUiText.title, [
      ('학생 id', id),
      ('표시 이름', name),
      ('묶음 · 옷', '${split.group} · ${split.variant ?? '없음'}'),
      ('한국 출시', mmAdditionKrReleaseLabel(kr)),
      ('애장품(한국판)', _favorite == MmAdditionFavorite.yes ? '있음' : '없음'),
    ]);
    if (!ok || !mounted) return;
    await _write(
      () => widget.source.approve(
        candidateId: form.candidateId,
        studentId: id,
        displayName: name,
        group: split.group,
        variant: split.variant,
        hasFavoriteItem: _favorite,
        reason: _reasonValue,
        expectedSnapshotId: page.snapshotId!,
        krRelease: kr,
      ),
    );
  }

  Future<void> _hold(MmAdditionPage<MmAdditionForm> page) async {
    final form = page.data!;
    final reason = _reasonValue!;
    final ok = await _confirm('승인 풀기(보류)', [
      ('학생 id', form.approval?.studentId ?? '—'),
      ('사유', reason),
    ]);
    if (!ok || !mounted) return;
    await _write(
      () => widget.source.hold(
        candidateId: form.candidateId,
        reason: reason,
        expectedSnapshotId: page.snapshotId!,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final form = page?.data;
    if (_loading && page == null) {
      return const MmSection(
        title: MmAdditionsUiText.title,
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    final error = _error;
    if (error != null || page == null) {
      return MmSection(
        title: MmAdditionsUiText.title,
        child: MmEmptyTable(
          key: const ValueKey('mm-add-form-error'),
          title: '후보를 ${MmAdditionsUiText.readFailed}',
          message: error == null ? null : _errorText(error),
          kind: MmBadgeKind.blocked,
          action: MmButton(label: '다시 읽기', onPressed: _load),
        ),
      );
    }
    if (form == null) {
      return MmSection(
        title: MmAdditionsUiText.title,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final reason in page.reasons)
              _line('· ${reason.text}', key: 'mm-add-reason-${reason.wire}'),
            const MmEmptyTable(
              key: ValueKey('mm-add-form-unavailable'),
              title: '이 후보를 열 수 없습니다',
            ),
          ],
        ),
      );
    }
    final helper = form.helper;
    final installed = form.phase == MmAdditionPhase.installed;
    final check = mmAdditionScreenCheck(
      form.rules,
      studentId: _id.text,
      displayName: _name.text,
    );
    final approveOff = _approveOff(page, check);
    final holdOff = _holdOff(page);
    final split = mmAdditionSplitName(_name.text);
    final hint = check.hint;
    final shownProblems = <String>{};
    return MmSection(
      key: const ValueKey('mm-add-form'),
      title: helper.label,
      subtitle: [
        helper.devName ?? '—',
        helper.schoolLabel ?? helper.schoolRaw ?? '—',
        '#${form.characterId}',
        form.toVersionId,
      ].join(' · '),
      badges: [
        MmTag(
          form.phase.label,
          key: const ValueKey('mm-add-phase'),
          tone: installed ? MmTagTone.gray : MmTagTone.blue,
        ),
        if (page.partial)
          const MmBadge(MmBadgeKind.unknown, label: '일부 확인 전', small: true),
      ],
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            for (final reason in page.reasons)
              _line('· ${reason.text}', key: 'mm-add-reason-${reason.wire}'),
            if (form.approval case final approval?) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  _stateTag(approval, key: 'mm-add-current-state'),
                  const SizedBox(width: 8),
                  Expanded(
                    child: mmText(
                      '${approval.studentId ?? '—'} · ${approval.displayName ?? '—'} · 한국 출시 '
                      '${mmAdditionKrReleaseLabel(approval.krRelease)}',
                      key: const ValueKey('mm-add-current'),
                      style: mmMutedStyle,
                    ),
                  ),
                ],
              ),
            ],
            if (installed) ...[
              const SizedBox(height: 8),
              _line(
                MmAdditionProblem.alreadyInstalled.text,
                key: 'mm-add-installed',
                style: mmStrongStyle.copyWith(color: MmColors.warnText),
              ),
            ],
            const MmCaption('학생 id'),
            MmTextField(
              key: const ValueKey('mm-add-id'),
              controller: _id,
              hint: 'hoshino',
              enabled: !installed && !_busy,
              semanticLabel: '학생 id',
              onChanged: (_) => setState(() {}),
            ),
            _line(MmAdditionText.helpStudentId),
            const MmCaption('한국어 표시 이름'),
            MmTextField(
              key: const ValueKey('mm-add-name'),
              controller: _name,
              hint: '호시노',
              enabled: !installed && !_busy,
              semanticLabel: '한국어 표시 이름',
              onChanged: (_) => setState(() {}),
            ),
            _line(MmAdditionText.helpDisplayName),
            _line(
              '묶음 ${split.group.isEmpty ? '—' : split.group} · 옷 ${split.variant ?? '없음'}',
              key: 'mm-add-split',
              style: mmBodyStyle,
            ),
            const SizedBox(height: 6),
            for (final problem in check.problems)
              if (shownProblems.add(problem.text))
                _line(
                  problem.text,
                  key: 'mm-add-problem-${problem.wire}',
                  style: mmBodyStyle.copyWith(color: MmColors.blockedText),
                ),
            if (hint != null)
              _line(
                mmAdditionHintText(hint),
                key: 'mm-add-hint',
                style: mmBodyStyle.copyWith(color: MmColors.manualText),
              ),
            _atApprove(form.rules),
            const MmCaption('한국 출시'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (mode, label, key) in const [
                  (_KrMode.jpOnly, MmAdditionText.krNull, 'mm-add-kr-null'),
                  (
                    _KrMode.released,
                    MmAdditionText.krReleased,
                    'mm-add-kr-released',
                  ),
                  (_KrMode.date, '날짜', 'mm-add-kr-date'),
                ])
                  MmButton(
                    key: ValueKey(key),
                    label: label,
                    height: 28,
                    variant: _kr == mode
                        ? TonalButtonVariant.primary
                        : TonalButtonVariant.normal,
                    onPressed: installed || _busy
                        ? null
                        : () => setState(() => _kr = mode),
                  ),
              ],
            ),
            if (_kr == _KrMode.date) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: 200,
                child: MmTextField(
                  key: const ValueKey('mm-add-kr-date-field'),
                  controller: _date,
                  hint: '2026-12-06',
                  enabled: !installed && !_busy,
                  semanticLabel: '한국 출시일',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (!_krValid)
                _line(
                  MmAdditionsUiText.dateShape,
                  key: 'mm-add-kr-date-problem',
                  style: mmBodyStyle.copyWith(color: MmColors.blockedText),
                ),
            ],
            _line(MmAdditionText.helpKrRelease),
            const MmCaption('애장품(한국판)'),
            Wrap(
              spacing: 6,
              children: [
                for (final (value, label) in const [
                  (MmAdditionFavorite.no, '애장품 없음'),
                  (MmAdditionFavorite.yes, '애장품 있음'),
                ])
                  MmButton(
                    key: ValueKey('mm-add-favorite-${value.wire}'),
                    label: label,
                    height: 28,
                    variant: _favorite == value
                        ? TonalButtonVariant.primary
                        : TonalButtonVariant.normal,
                    onPressed: installed || _busy
                        ? null
                        : () => setState(() => _favorite = value),
                  ),
              ],
            ),
            const MmCaption('사유'),
            MmTextField(
              key: const ValueKey('mm-add-reason'),
              controller: _reason,
              hint: '보류할 때 꼭 적습니다(승인은 비워도 됩니다)',
              enabled: !installed && !_busy,
              semanticLabel: '사유',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                mmGuardedButton(
                  key: const ValueKey('mm-add-approve'),
                  label: '승인',
                  variant: TonalButtonVariant.primary,
                  reason: approveOff ?? '',
                  onPressed: approveOff == null ? () => _approve(page) : null,
                ),
                mmGuardedButton(
                  key: const ValueKey('mm-add-hold'),
                  label: '보류(승인 풀기)',
                  reason: holdOff ?? '',
                  onPressed: holdOff == null ? () => _hold(page) : null,
                ),
              ],
            ),
            if (approveOff != null && !installed)
              _line(approveOff, key: 'mm-add-approve-off'),
            ..._result(form),
          ],
        ),
      ),
    );
  }

  /// 화면이 못 재는 코드(rules에 없는 것) — 승인 때 백엔드가 다시 잰다.
  Widget _atApprove(MmAdditionRules rules) {
    final codes = rules.atApprove;
    if (codes.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('mm-add-at-approve'),
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _line(MmAdditionText.checkAtApprove, style: mmStrongStyle),
          for (final code in codes)
            _line('· ${code.text}', key: 'mm-add-at-approve-${code.wire}'),
        ],
      ),
    );
  }

  List<Widget> _result(MmAdditionForm form) {
    final refused = _refused;
    final failed = _writeFailed;
    final written = _written;
    final danger = mmBodyStyle.copyWith(color: MmColors.blockedText);
    if (refused != null) {
      final shown = <String>{};
      return [
        const SizedBox(height: 10),
        Column(
          key: const ValueKey('mm-add-write-error'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _line(MmAdditionsUiText.writeRefused, style: mmStrongStyle),
            if (refused.problems.isEmpty)
              _line(refused.type.text, key: 'mm-add-write-type', style: danger)
            else
              for (final problem in refused.problems)
                if (shown.add(problem.text))
                  _line(
                    problem.text,
                    key: 'mm-add-write-problem-${problem.wire}',
                    style: danger,
                  ),
          ],
        ),
      ];
    }
    if (failed != null) {
      return [
        const SizedBox(height: 10),
        _line(
          '${MmAdditionsUiText.writeRefused} · ${_errorText(failed)}',
          key: 'mm-add-write-failed',
          style: danger,
        ),
      ];
    }
    if (written == null) return const [];
    final view = written.data.view;
    final hint = mmAdditionScreenCheck(
      form.rules,
      studentId: view.studentId ?? '',
      displayName: view.displayName ?? '',
    ).hint;
    return [
      const SizedBox(height: 10),
      Column(
        key: const ValueKey('mm-add-written'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _line(
            '${MmAdditionsUiText.written} ${view.state.label} · ${view.studentId ?? '—'}',
            style: mmStrongStyle.copyWith(color: MmColors.okText),
          ),
          for (final notice in written.data.notices)
            if (notice != MmAdditionNotice.idCostumeHint)
              _line(notice.text, key: 'mm-add-notice-${notice.wire}')
            else if (hint != null)
              _line(
                mmAdditionHintText(hint),
                key: 'mm-add-notice-${notice.wire}',
              ),
        ],
      ),
    ];
  }
}

/// 쓰기 전 확인(무엇을 · 어디에). 취소 · 바깥 누름은 false.
class _MmAdditionConfirm extends StatelessWidget {
  const _MmAdditionConfirm({
    required this.title,
    required this.what,
    required this.where,
  });

  final String title;
  final List<(String, String)> what;
  final String where;

  @override
  Widget build(BuildContext context) => Dialog(
    key: const ValueKey('mm-add-confirm'),
    backgroundColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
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
                        for (final (label, value) in what)
                          MmKeyValueRow(
                            label: label,
                            labelWidth: 110,
                            value: Text(value, style: mmBodyStyle),
                          ),
                        MmKeyValueRow(
                          label: '어디에',
                          labelWidth: 110,
                          value: Text(where, style: mmMonoStyle),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      MmButton(
                        key: const ValueKey('mm-add-confirm-cancel'),
                        label: '취소',
                        onPressed: () => Navigator.pop(context, false),
                      ),
                      const SizedBox(width: 8),
                      MmButton(
                        key: const ValueKey('mm-add-confirm-ok'),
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

/// ⑥ JP 추가 후보 칸에서 여는 학생 추가 승인 창.
Future<void> showMmStudentAdditions(
  BuildContext context,
  MmAdditionsSource source,
) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    key: const ValueKey('mm-add-dialog'),
    backgroundColor: const Color(0xff15202c),
    insetPadding: const EdgeInsets.all(32),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: MmColors.sectionLine),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: MmStudentAdditionsView(
        source: source,
        onClose: () => Navigator.pop(context),
      ),
    ),
  ),
);
