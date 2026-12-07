// 실제 백엔드 모드의 [MetadataPreviewSource](MMA + MMB): XB MM A · B 읽기 18 메서드가 주는 자료만 화면 꼴로 옮긴다.
//
// - A: 도구 머리 · 레일 배지(`status`), ② 학생 목록(`students.list`) · 상세 기본
//   (`students.basic.get`) · 폼 묶음 · 공유(`students.forms.get`) · 별명(`students.aliases.get` · `students.aliases.index`),
//   ③ 아이템 목록(`items.list`), ⑦ 출처 요약(`sources.get`).
// - B(MMB): ① 점검(`overview.get`), ② 상세 보충(`students.detail.get`) · 선물(`students.gifts.get`) · 성장
//   (`students.growth.get`), ④(`installations.links.get`) · ⑤(`recognition.get`) · ⑥(`changes.get`) 서버 목록 한 페이지,
//   ⑧(`update.plan.get`) · ⑨(`release.plan.get`). Mock 예시(`studentDetail`)는 null — 예시 자료 0.
// - MTW: ⑤ 세 번째 보기 "생성 검수(초안)"(`generation.get`) 서버 목록 한 페이지 · 위치별 커버리지 · 미리보기.
// - MMC 쓰기: 쓰기 표 `write.capabilities`(13키 — 켜진 쓰기 · 꺼짐 사유 · 남는 자리, A `capabilities`는 부르지 않는다), 쓰기 6
//   (경고 확인 · 별명 · 항목 이름 · 승인 · 보류 · 동봉물 체크)과 미리보기 2(⑧ 단계 · ⑨ 배포본, 쓰기 0). 화면이 본 Page의
//   snapshot을 싣고, 성공하면 알려서 페이지가 다시 읽는다. 실제 갱신 · 빌드 실행은 RPC 0(사용자 PC 실행 전용 · 별도 승인).
// - ⑨ R-59(MMC 11-28 19:43): 학생 추가 승인 화면([MmAdditionsHost])도 같은 연결로 내보인다 — ⑥ JP 추가 후보 칸의
//   "학생 추가 승인" 단추가 실제 모드에서도 보이고, 학생 추가 4 메서드 · 감지 후보 목록을 백엔드에서 읽고 쓴다.
// - 옮기기만 한다: 색은 `status.kind`, 글은 `status.text`, facet · total은 서버 값 그대로, 서버 null은 null('—').
//   verdict 이름(`code`)으로 나누지 않는다. 시각은 표시용 `MM-dd HH:mm`로만 바꾼다.
import 'package:flutter/foundation.dart';

import '../tool_backend_client.dart';
import 'mm_additions_source.dart';
import 'mm_parts.dart';
import 'mm_preview_source.dart';
import 'mm_read_client.dart';
import 'mm_read_contract.dart';
import 'mm_tabs.dart';

/// [client]가 envelope 전송을 지원하면 계약 source, 아니면 "백엔드 준비 전".
MetadataPreviewSource metadataPreviewSourceFor(ToolBackend client) =>
    client is ToolEnvelopeTransport
    ? ContractMetadataPreviewSource(
        MetadataReadClient(client as ToolEnvelopeTransport),
      )
    : const PendingMetadataPreviewSource();

/// 실제 모드: A 9 · B 9 · 생성 검수 1 읽기 + 쓰기 표 · 쓰기 6 · 미리보기 2(MMC). 쓰기가 성공하면(또는 StaleSnapshot이면)
/// 알려서 페이지가 다시 읽는다.
class ContractMetadataPreviewSource
    with ChangeNotifier
    implements MetadataPreviewSource, MmAdditionsHost {
  ContractMetadataPreviewSource(this.client);

  final MetadataReadClient client;

  /// ⑨ R-59: 학생 추가 승인 출처(같은 연결 — 승인 · 보류는 화면에서 사람만 한다, MCP에는 `approvals.get`만).
  @override
  late final MmAdditionsSource additions = MmAdditionsSource.backend(
    client.transport,
  );

  @override
  bool get isPreview => false;

  @override
  bool get writable => false;

  // --- A 자료 -----------------------------------------------------------------

  @override
  Future<MmRead<MmToolStatus>?> toolStatus() async =>
      _read(await client.status(), _toolStatus);

  /// 쓰기 버튼은 쓰기 표(`write.capabilities`)만 본다 — A `capabilities`(전부 꺼짐)는 부르지 않는다(CF 판단 1).
  @override
  Future<MmRead<MmCapabilities>?> capabilities() async =>
      _read(await client.writeCapabilities(), _capabilities);

  @override
  Future<MmRead<MmStudentPage>?> studentPage(
    MmStudentQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => _read(
    await client.studentsList(
      query: query.query,
      server: query.server.wire,
      filterIds: query.filterIds,
      categoryIds: query.categoryIds,
      cursor: cursor,
      limit: limit,
    ),
    (data) => MmStudentPage(
      rows: [for (final row in data.rows) _student(row)],
      nextCursor: data.nextCursor,
      total: data.total,
      filters: [for (final facet in data.filters) _facet(facet)],
      categories: [for (final facet in data.categories) _facet(facet)],
    ),
  );

  @override
  Future<MmStudentDetail?> studentDetail(String studentId) async => null;

  @override
  Future<MmRead<List<MmBasicField>>?> studentBasic(String studentId) async =>
      _read(
        await client.studentsBasicGet(studentId),
        (data) => [for (final row in data.fields) _basic(row)],
      );

  @override
  Future<MmRead<MmStudentForms>?> studentForms(String studentId) async => _read(
    await client.studentsFormsGet(studentId),
    (data) => MmStudentForms(
      groupId: data.groupId,
      members: [
        for (final member in data.members)
          MmFormMember(
            name: member.name ?? '—',
            label: member.formLabel ?? '—',
            studentId: member.studentId,
            attack: member.attack,
            defense: member.defense,
            kr: _release(member.kr),
            status: mmStatusKind(member.status.kind),
            statusText: member.status.text,
            tag: _tag(member.tag),
          ),
      ],
      shares: [
        for (final share in data.shares)
          MmFormShare(
            label: _shareLabel(share.kind),
            shared: share.shared,
            source: mmSourceOf(share.source),
            note: share.note,
          ),
      ],
    ),
  );

  @override
  Future<MmRead<MmStudentAliases>?> aliases(String studentId) async => _read(
    await client.studentsAliasesGet(studentId),
    (data) => MmStudentAliases(
      studentId: data.studentId,
      aliases: data.aliases,
      storePath: data.storageRef,
      schema: 1,
      revision: data.revision,
      source: mmSourceOf(data.source),
      sharedWith: [
        for (final share in data.sharedWith)
          MmAliasShare(
            alias: share.alias,
            studentIds: share.studentIds,
            rule: '',
          ),
      ],
    ),
  );

  @override
  Future<MmRead<MmAliasIndex>?> aliasIndex() async => _read(
    await client.studentsAliasesIndex(),
    (data) => MmAliasIndex(
      names: {for (final row in data.byStudent) row.studentId: row.name ?? '—'},
      aliases: {for (final row in data.byStudent) row.studentId: row.aliases},
      rules: const {},
      blockedStandalone: data.blockedStandalone,
      blockedVerified: false,
      sharedStudents: {
        for (final share in data.byAlias)
          if (share.studentIds.length > 1) ...share.studentIds,
      },
    ),
  );

  @override
  Future<MmRead<MmItemPage>?> itemPage(
    MmItemQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => _read(
    await client.itemsList(
      query: query.query,
      filterIds: query.filterIds,
      categoryIds: query.categoryIds,
      cursor: cursor,
      limit: limit,
    ),
    (data) => MmItemPage(
      rows: [for (final row in data.rows) _item(row)],
      nextCursor: data.nextCursor,
      total: data.total,
      filters: [for (final facet in data.filters) _facet(facet)],
      categories: [for (final facet in data.categories) _facet(facet)],
      newCount: data.newCount,
      states: [
        for (final facet in data.filters)
          MmItemStateCount(facet.label, facet.count),
      ],
    ),
  );

  @override
  Future<MmRead<MmSourcesOverview>?> sourcesOverview() async =>
      _read(await client.sourcesGet(), _sources);

  // --- B 자료(MMB) -------------------------------------------------------------

  @override
  Future<MmOverview?> overview() async {
    final page = await client.overviewGet();
    final data = page.data;
    return MmOverview(
      groups: data == null
          ? const []
          : [for (final group in data.groups) _checkGroup(group)],
      runs: data == null
          ? const []
          : [for (final run in data.runs) _checkRun(run)],
      baseRelease: data?.baseRelease,
      checkedAt: mmShortTime(data?.checkedAt),
      duration: _duration(data?.durationMs),
      acknowledged: {
        if (data != null)
          for (final (id, reason) in data.acknowledged) id: reason,
      },
      availability: page.availability,
      reasons: page.reasons,
      fromServer: true,
      snapshotId: page.snapshotId,
    );
  }

  @override
  Future<MmRead<MmStudentRecord>?> studentRecord(String studentId) async =>
      _read(await client.studentsDetailGet(studentId), _record);

  @override
  Future<MmRead<MmStudentGifts>?> gifts(String studentId) async =>
      _read(await client.studentsGiftsGet(studentId), _gifts);

  @override
  Future<MmRead<MmStudentGrowth>?> growth(String studentId) async =>
      _read(await client.studentsGrowthGet(studentId), _growth);

  @override
  Future<MmRead<MmInstallLinks>?> installLinkPage(
    MmListQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => _read(
    await client.installationsLinksGet(
      query: query.query,
      filterIds: query.filterIds,
      categoryIds: query.categoryIds,
      cursor: cursor,
      limit: limit,
    ),
    _links,
  );

  @override
  Future<MmRead<MmRecognition>?> recognitionPage(
    MmRecognitionQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmReadPageLimit,
  }) async {
    final resolution = MmReadResolution.byWire[query.resolutionId];
    if (resolution == null) {
      throw MmReadFormatException(
        'params.resolution_id: ${query.resolutionId}는 해상도 ID가 아닙니다',
      );
    }
    final page = await client.recognitionGet(
      query: query.query,
      filterIds: query.filterIds,
      categoryIds: query.categoryIds,
      cursor: cursor,
      resolution: resolution,
      previewId: previewId,
      snapshotId: snapshotId,
      limit: limit,
    );
    return _read(page, (data) => _recognition(data, page.snapshotId));
  }

  // --- 생성 검수(MTW) -----------------------------------------------------------

  @override
  Future<MmRead<MmGeneration>?> generationPage(
    MmGenerationQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmGenerationPageLimit,
  }) async {
    final page = await client.generationGet(
      query: query.query,
      filterIds: query.filterIds,
      targetIds: query.targetIds,
      cursor: cursor,
      limit: limit,
      previewId: previewId,
      snapshotId: snapshotId,
    );
    // 생성 검수 Page는 늘 snapshot이 있다(decoder가 null을 거부한다).
    return _read(page, (data) => _generation(data, page.snapshotId!));
  }

  @override
  Future<MmRead<MmDiffReview>?> diffPage(
    MmDiffQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async => _withoutStudentRuleReason(
    _read(
      await client.changesGet(
        query: query.query,
        filterIds: query.filterIds,
        categoryIds: query.categoryIds,
        cursor: cursor,
        baseId: query.baseId,
        limit: limit,
      ),
      _changes,
    ),
  );

  @override
  Future<MmRead<MmUpdatePlan>?> updatePlan() async =>
      _read(await client.updatePlanGet(), _updatePlan);

  @override
  Future<MmRead<MmReleasePlan>?> releasePlan() async =>
      _read(await client.releasePlanGet(), _releasePlan);

  // --- MMC D1: ⑧ 감지 · ⑥ 추가 후보(detect-v1 — 사유는 labels 문구로 옮긴다) ---------------

  @override
  Future<MmDetectRead<MmDetectResult>?> updateDetect(MmDetectMode mode) async {
    final page = await client.updateDetect(mode);
    return MmDetectRead(
      availability: page.availability,
      data: page.data,
      reasons: [for (final reason in page.reasons) reason.text],
      snapshotId: page.snapshotId,
    );
  }

  @override
  Future<MmDetectRead<MmCandidates>?> updateCandidates({
    required String query,
    required List<MmCandidateKind> kinds,
    String? cursor,
    String? snapshotId,
  }) async {
    final page = await client.updateCandidatesGet(
      toVersionId: null,
      kinds: kinds,
      query: query,
      cursor: cursor,
      snapshotId: snapshotId,
    );
    return MmDetectRead(
      availability: page.availability,
      data: page.data,
      reasons: [for (final reason in page.reasons) reason.text],
      snapshotId: page.snapshotId,
    );
  }

  // --- 쓰기 6 + 미리보기 2(MMC) -------------------------------------------------------

  /// 화면이 본 Page의 snapshot으로 보낸다. 성공하면 알려서 다시 읽게 하고, StaleSnapshot이면 다시 읽게 한 뒤 거절을 그대로 올린다.
  /// [write]가 false면(미리보기) 성공해도 알리지 않는다(아무것도 바뀌지 않았다).
  Future<T> _send<T>(
    String? snapshotId,
    Future<T> Function(String snapshotId) call, {
    bool write = true,
  }) async {
    if (snapshotId == null) {
      throw const MetadataPreviewReadOnly(
        '화면 자료를 다시 읽은 뒤 시도하세요(본 자료의 snapshot이 없습니다).',
      );
    }
    try {
      final result = await call(snapshotId);
      if (write) notifyListeners();
      return result;
    } on MmReadRemoteError catch (error) {
      if (error.type == MmReadErrorType.staleSnapshot) notifyListeners();
      throw MmWriteRejected(error.type, error.message);
    }
  }

  @override
  Future<void> acknowledgeWarning(
    String checkId,
    String reason, {
    String? snapshotId,
  }) => _send(
    snapshotId,
    (snapshot) => client.checksAcknowledge(
      checkId: checkId,
      reason: reason.trim(),
      expectedSnapshotId: snapshot,
    ),
  );

  @override
  Future<void> applyAliases(
    String studentId,
    List<String> aliases, {
    String? snapshotId,
  }) => _send(
    snapshotId,
    (snapshot) => client.aliasesSet(
      studentId: studentId,
      aliases: aliases,
      expectedSnapshotId: snapshot,
    ),
  );

  @override
  Future<void> saveItemName(String itemId, String name, {String? snapshotId}) =>
      _send(
        snapshotId,
        (snapshot) => client.itemNameSet(
          itemId: itemId,
          name: name.trim(),
          expectedSnapshotId: snapshot,
        ),
      );

  @override
  Future<void> approveChanges(
    List<String> ids, {
    String? reason,
    String? snapshotId,
  }) => _send(
    snapshotId,
    (snapshot) => client.changesApprove(
      changeIds: ids,
      reason: _reasonOrNull(reason),
      expectedSnapshotId: snapshot,
    ),
  );

  @override
  Future<void> holdChange(String id, {String? reason, String? snapshotId}) =>
      _send(
        snapshotId,
        (snapshot) => client.changesHold(
          changeId: id,
          reason: _reasonOrNull(reason),
          expectedSnapshotId: snapshot,
        ),
      );

  @override
  Future<void> setBundleCheck(
    String id, {
    required bool checked,
    String? snapshotId,
  }) => _send(
    snapshotId,
    (snapshot) => client.bundleSet(
      bundleId: id,
      checked: checked,
      expectedSnapshotId: snapshot,
    ),
  );

  /// 실제 실행은 사용자 PC 전용 · 별도 승인(`update_execute` 꺼짐) — RPC 0.
  @override
  Future<void> runUpdateStep(int number) =>
      Future.error(const MetadataPreviewReadOnly(_userPcOnly));

  @override
  Future<MmDryRunPlan> previewUpdateStep(int number, {String? snapshotId}) =>
      _send(
        snapshotId,
        (snapshot) async => _stepPlan(
          (await client.updateStepDryRun(
            stepNumber: number,
            expectedSnapshotId: snapshot,
          )).data,
        ),
        write: false,
      );

  /// 실제 빌드는 사용자 PC 전용 · 별도 승인(`release_build` 꺼짐) — RPC 0.
  @override
  Future<void> buildRelease() =>
      Future.error(const MetadataPreviewReadOnly(_userPcOnly));

  @override
  Future<MmDryRunPlan> previewRelease({String? snapshotId}) => _send(
    snapshotId,
    (snapshot) async => _releasePlanDryRun(
      (await client.releaseBuildDryRun(expectedSnapshotId: snapshot)).data,
    ),
    write: false,
  );
}

const _userPcOnly = '사용자 PC 실행 전용 · 별도 승인';

String? _reasonOrNull(String? reason) {
  final trimmed = reason?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

// --- 옮기기 --------------------------------------------------------------------

/// MMC D1 ⑥(CF 결정 11-24): `rule_parity_failed`는 학생 판정 규칙 사정이다. ⑥ 변경 목록에는 아이템 후보만 오므로 이 사유를
/// 보이지 않는다(⑥ 추가 후보 화면은 학생을 보이므로 그대로 보인다). 이 사유 하나 때문의 partial은 available로 읽는다.
MmRead<T> _withoutStudentRuleReason<T>(MmRead<T> read) {
  if (!read.reasons.contains(MmUnavailableReason.ruleParityFailed)) {
    return read;
  }
  final reasons = [
    for (final reason in read.reasons)
      if (reason != MmUnavailableReason.ruleParityFailed) reason,
  ];
  return MmRead(
    availability: reasons.isEmpty && read.partial
        ? MmReadAvailability.available
        : read.availability,
    data: read.data,
    reasons: reasons,
    snapshotId: read.snapshotId,
  );
}

MmRead<T> _read<S, T>(MmReadPage<S> page, T Function(S data) map) {
  final data = page.data;
  return MmRead(
    availability: page.availability,
    data: data == null ? null : map(data),
    reasons: page.reasons,
    snapshotId: page.snapshotId,
  );
}

MmCapabilities _capabilities(MmWriteCapabilities table) => MmCapabilities(
  {
    for (final MapEntry(key: capability, value: entry) in table.entries.entries)
      capability: ?entry.disabledReason,
  },
  enabled: {
    for (final MapEntry(key: capability, value: entry) in table.entries.entries)
      if (entry.enabled) capability,
  },
  storage: {
    for (final MapEntry(key: capability, value: entry) in table.entries.entries)
      capability: entry.storage,
  },
);

String _toolLine(MmDryRunTool tool) => [tool.tool, ...tool.arguments].join(' ');

MmDryRunEntry _changeEntry(MmDryRunChange change) => MmDryRunEntry(
  change.change == MmDryRunChangeType.none
      ? change.kind.label
      : '${change.kind.label} · ${change.change.label}',
  change.target,
  change.note,
);

MmDryRunPlan _stepPlan(MmDryRunStep step) => MmDryRunPlan(
  title: '${step.stepNumber}단계 · ${step.title}',
  ready: step.ready,
  blockedBy: step.blockedBy,
  wouldRun: [for (final tool in step.wouldRun) _toolLine(tool)],
  changes: [for (final change in step.expectedChanges) _changeEntry(change)],
);

MmDryRunPlan _releasePlanDryRun(MmDryRunRelease release) => MmDryRunPlan(
  title: '배포본 만들기',
  ready: release.ready,
  blockedBy: release.blockedBy,
  wouldRun: [for (final tool in release.wouldRun) _toolLine(tool)],
  artifacts: [
    for (final artifact in release.expectedArtifacts)
      MmDryRunEntry(artifact.kind.label, artifact.name, artifact.note),
  ],
  changes: [for (final change in release.expectedChanges) _changeEntry(change)],
);

/// status.kind → 배지 문법(같은 5종).
MmBadgeKind mmStatusKind(MmReadStatusKind kind) => switch (kind) {
  MmReadStatusKind.ok => MmBadgeKind.ok,
  MmReadStatusKind.warn => MmBadgeKind.warn,
  MmReadStatusKind.blocked => MmBadgeKind.blocked,
  MmReadStatusKind.unknown => MmBadgeKind.unknown,
  MmReadStatusKind.manual => MmBadgeKind.manual,
};

(MmBadgeKind, String) _status(MmReadStatus status) =>
    (mmStatusKind(status.kind), status.text);

/// 계약 source → 출처 칩.
MmSource mmSourceOf(MmReadSource source) => switch (source.state) {
  MmReadSourceState.store => MmStoreSource(
    source.kind ?? '—',
    source.versionId ?? '—',
  ),
  MmReadSourceState.manual => const MmManualSource(),
  MmReadSourceState.generated => MmGeneratedSource(source.kind),
  MmReadSourceState.none => const MmNoSource(),
  MmReadSourceState.unverified => const MmUnverifiedSource(),
};

MmRelease _release(MmReadRelease release) => switch (release) {
  MmReadRelease.released => MmRelease.released,
  MmReadRelease.unreleased => MmRelease.unreleased,
  MmReadRelease.unknown => MmRelease.unknown,
};

MmStudentTag? _tag(MmReadTag? tag) => switch (tag) {
  MmReadTag.added => MmStudentTag.added,
  MmReadTag.changed => MmStudentTag.changed,
  null => null,
};

MmFacet _facet(MmReadFacet facet) =>
    MmFacet(facet.id, facet.label, facet.count);

MmFound _found(MmReadInstall install) => switch (install) {
  MmReadInstall.found => MmFound.found,
  MmReadInstall.missing => MmFound.missing,
  MmReadInstall.unknown => MmFound.unknown,
};

String _two(int value) => value.toString().padLeft(2, '0');

/// RFC 3339 → 표시 `MM-dd HH:mm`(이 PC 시각). 없으면 null.
String? mmShortTime(String? value) {
  if (value == null) return null;
  final time = DateTime.tryParse(value)?.toLocal();
  if (time == null) return value;
  return '${_two(time.month)}-${_two(time.day)} ${_two(time.hour)}:${_two(time.minute)}';
}

/// 버전 목록에서 표시할 하나(JP 먼저, 없으면 첫 것). 비었거나 모르면 null.
String? _versionOf(List<MmReadVersion>? versions) {
  if (versions == null || versions.isEmpty) return null;
  for (final version in versions) {
    if (version.server == MmReadVersionServer.jp) return version.versionId;
  }
  return versions.first.versionId;
}

MmToolStatus _toolStatus(MmReadStatusData data) {
  final tabs = {for (final tab in MetadataManagerTab.values) tab.number: tab};
  return MmToolStatus(
    storeConnected: data.storeConnected,
    lockVersion: _versionOf(data.lockVersions),
    installJp: _found(data.installJp),
    installSteam: _found(data.installSteam),
    lastChecked: mmShortTime(data.lastCheckedAt),
    releaseReadiness: _status(data.releaseReadiness),
    railBadges: {
      for (final badge in data.railBadges)
        ?tabs[badge.tabId]: MmRailBadge(
          mmStatusKind(badge.status.kind),
          switch ((badge.completed, badge.total, badge.count)) {
            (final int completed, final int total, _) => '$completed/$total',
            (_, _, final int count) => '$count',
            _ => null,
          },
        ),
    },
  );
}

/// 문제 줄의 가는 곳(탭 번호 → 학생 화면 바로 가기). 모르는 탭이면 null(버튼 없음).
MmJump? _jump(int tabId) => switch (tabId) {
  2 => MmJump.detail,
  3 => MmJump.items,
  4 => MmJump.installLinks,
  5 => MmJump.recognition,
  6 => MmJump.diff,
  _ => null,
};

MmStudentSummary _student(MmReadStudent row) {
  final bySlot = {for (final slot in row.completeness) slot.slot: slot.status};
  final portrait = row.portrait;
  final lastChangeAt = mmShortTime(row.lastChangeAt);
  final fields = row.lastChangeFields;
  final fieldsText = fields == null || fields.isEmpty
      ? null
      : fields.join(', ');
  return MmStudentSummary(
    studentId: row.studentId,
    name: row.name ?? '—',
    tag: _tag(row.tag),
    school: row.school,
    aliases: row.aliases,
    attack: row.attack,
    defense: row.defense,
    formCount: row.formCount,
    kr: _release(row.kr),
    jp: _release(row.jp),
    completeness: [
      for (final slot in MmReadSlot.values)
        bySlot[slot] == null
            ? MmBadgeKind.unknown
            : mmStatusKind(bySlot[slot]!.kind),
    ],
    completenessText: [
      for (final slot in MmReadSlot.values) bySlot[slot]?.text ?? '—',
    ],
    lastChange: lastChangeAt == null
        ? null
        : [lastChangeAt, ?fieldsText].join(' · '),
    status: mmStatusKind(row.status.kind),
    statusText: row.status.text,
    portraitAsset:
        portrait != null &&
            portrait.role == MmReadAssetRole.ui &&
            portrait.availability == MmReadAssetAvailability.present
        ? portrait.relativePath
        : null,
    groupLabel: row.groupLabel,
    source: mmSourceOf(row.source),
    problems: [
      for (final problem in row.problems)
        MmStudentProblem(
          mmStatusKind(problem.status.kind),
          problem.text,
          _jump(problem.targetTabId),
        ),
    ],
  );
}

String _scalarText(Object? value) => switch (value) {
  null => '—',
  true => '예',
  false => '아니오',
  final List<Object?> list => list.map(_scalarText).join(' · '),
  _ => '$value',
};

MmBasicField _basic(MmReadBasicRow row) {
  final field = row.field;
  final badge = row.badge;
  final attributes = row.attributes;
  return MmBasicField(
    label: row.label,
    source: mmSourceOf(field.source),
    value: switch (field.valueState) {
      MmReadValueState.present => _scalarText(field.value),
      MmReadValueState.unknown => null,
      MmReadValueState.notApplicable => '해당 없음',
    },
    badge: badge == null ? null : _status(badge),
    attributes: attributes == null || attributes.isEmpty
        ? null
        : attributes.join(' · '),
    note: field.note,
    mono: row.mono,
    origin: [
      for (final origin in row.origin)
        [
          origin.kind ?? '—',
          origin.versionId ?? '—',
          origin.relativeRef ?? '—',
          '추출 ${mmShortTime(origin.extractedAt) ?? '—'}',
        ].join(' · '),
      for (final comparison in row.comparisons)
        '${comparison.baseReleaseId}: ${switch (comparison.changed) {
          true => '바뀜',
          false => '같음',
          null => '확인되지 않음',
        }}',
    ],
  );
}

String _shareLabel(MmReadShareKind kind) => switch (kind) {
  MmReadShareKind.bond => '인연',
  MmReadShareKind.giftPreference => '선물 선호',
  MmReadShareKind.favoriteGear => '애장품',
  MmReadShareKind.eleph => '엘레프',
};

MmItemRow _item(MmReadItem row) => MmItemRow(
  itemId: row.itemId,
  category: MmItemCategory.values.byName(row.category.name),
  name: row.name,
  nameState: switch (row.nameState) {
    MmReadNameState.korean => MmNameState.korean,
    MmReadNameState.english => MmNameState.english,
    MmReadNameState.idOnly => MmNameState.idOnly,
    MmReadNameState.unknown => MmNameState.unknown,
  },
  iconState: switch (row.iconState) {
    MmReadIconState.present => MmIconState.present,
    MmReadIconState.missing => MmIconState.missing,
    MmReadIconState.installMissing => MmIconState.installMissing,
    MmReadIconState.unknown => MmIconState.unknown,
  },
  scan: switch (row.scanState) {
    MmReadScanState.recognized => MmScanState.recognized,
    MmReadScanState.noTemplate => MmScanState.noTemplate,
    MmReadScanState.notScanned => MmScanState.notScanned,
    MmReadScanState.unknown => MmScanState.unknown,
  },
  source: mmSourceOf(row.source),
  usedBy: row.usedBy,
  isNew: row.isNew ?? false,
  manual: row.manual,
  categoryNote: row.categoryNote,
  usage: row.usage,
  addressKey: row.addressKey,
  jpName: row.jpName,
  krNote: row.krNote,
  lineLabel: row.lineLabel,
  line: row.line,
  previews: row.previews,
  iconAsset: row.icon?.relativePath,
);

MmSourcesOverview _sources(MmReadSources data) {
  final behind = data.behindCount;
  return MmSourcesOverview(
    storeRoot: data.storePathDisplay,
    lockVersion: _versionOf(data.locked),
    latestVersion: _versionOf(data.latest),
    behind: behind == null ? null : (MmBadgeKind.unknown, '고정 버전이 $behind단계 뒤'),
    keyPresent: data.keyPresent,
    kinds: [
      for (final kind in data.kinds)
        MmKindRow(
          kind: kind.kind,
          locked: kind.lockedVersion ?? '—',
          latest: kind.latestVersion ?? '—',
          items: kind.itemCount == null ? '—' : '${kind.itemCount}',
          state: _status(kind.status),
        ),
    ],
    checkedVersion: data.checkedSnapshotId,
    checks: [for (final fact in data.checks) _fact(fact)],
    generated: [for (final fact in data.generated) _fact(fact)],
  );
}

MmFact _fact(MmReadFact fact) {
  final source = fact.source;
  return MmFact(
    fact.label,
    value: fact.value,
    badge: _status(fact.status),
    source: source == null ? null : mmSourceOf(source),
  );
}

// --- B 옮기기(MMB) ---------------------------------------------------------------
//
// 서버 null은 null('—'), 열린 status는 (kind, text) 그대로, 수 · 체크를 0 · false로 채우지 않는다. 시각은 표시용으로만 줄인다.

MmFact _bFact(MmReadBFact fact) {
  final source = fact.source;
  return MmFact(
    fact.label,
    value: fact.value,
    note: fact.note,
    mono: fact.mono,
    badge: _status(fact.status),
    source: source == null ? null : mmSourceOf(source),
    diffFrom: fact.diffFrom,
    diffTo: fact.diffTo,
  );
}

MmLogLine _bLog(MmReadBLog line) =>
    MmLogLine(mmShortTime(line.at), line.text, tag: _status(line.status));

/// 걸린 시간(ms) → 표시. 모르면 null.
String? _duration(int? ms) {
  if (ms == null) return null;
  if (ms < 1000) return '${ms}ms';
  final seconds = ms / 1000;
  if (seconds < 60) return '${seconds.toStringAsFixed(1)}초';
  return '${(seconds / 60).floor()}분 ${(seconds % 60).round()}초';
}

/// 탭 번호(1 ~ 9) → 탭.
MetadataManagerTab _tabOf(int number) =>
    MetadataManagerTab.values.firstWhere((tab) => tab.number == number);

MmCheckGroup _checkGroup(MmReadBCheckGroup group) => MmCheckGroup(
  id: group.id,
  title: group.title,
  target: _tabOf(group.targetTabId),
  items: [
    for (final item in group.items)
      MmCheckItem(
        id: item.id,
        kind: mmStatusKind(item.status.kind),
        badgeLabel: item.status.text,
        name: item.name,
        note: item.note,
        value: item.value,
        valueNote: item.valueNote,
        diffFrom: item.diffFrom,
        diffTo: item.diffTo,
        mono: item.mono,
        source: item.source == null ? null : mmSourceOf(item.source!),
      ),
  ],
  topIssue: group.topIssue == null ? null : _status(group.topIssue!),
  footNote: group.footNote,
  kpis: group.kpis,
  coverage: [
    for (final (label, percent) in group.coverage) MmCoverage(label, percent),
  ],
);

MmCheckRun _checkRun(MmReadBCheckRun run) => MmCheckRun(
  at: mmShortTime(run.at),
  dataVersion: run.dataVersion,
  blocked: run.blocked,
  warned: run.warned,
  change: run.change,
  duration: _duration(run.durationMs),
);

/// UI 자산(있음)일 때만 그림 경로.
String? _uiAsset(MmReadAsset? asset) =>
    asset != null &&
        asset.role == MmReadAssetRole.ui &&
        asset.availability == MmReadAssetAvailability.present
    ? asset.relativePath
    : null;

MmFound _assetFound(MmReadAsset? asset) => switch (asset?.availability) {
  MmReadAssetAvailability.present => MmFound.found,
  MmReadAssetAvailability.missing => MmFound.missing,
  _ => MmFound.unknown,
};

MmStudentRecord _record(MmReadBStudentDetail data) => MmStudentRecord(
  headline: data.headline,
  assets: [
    for (final asset in data.assets)
      MmAssetTile(
        label: asset.label,
        status: _status(asset.status),
        addressKey: asset.addressKey,
        note: asset.note,
        previewAsset: _uiAsset(asset.preview),
      ),
  ],
  bundles: [
    for (final bundle in data.bundles)
      MmAssetBundle(
        label: bundle.label,
        status: _status(bundle.status),
        bundle: bundle.bundle,
        texture: bundle.texture,
        note: bundle.note,
      ),
  ],
  assetScope: data.assetScope,
  assetNote: data.assetNote,
  history: [for (final row in data.history) _history(row)],
);

MmHistoryRow _history(MmReadBHistory row) => MmHistoryRow(
  at: mmShortTime(row.at),
  field: row.field,
  before: row.before,
  after: row.after,
  source: mmSourceOf(row.source),
  level: row.level?.wire,
  state: row.status.text,
  kind: mmStatusKind(row.status.kind),
);

MmGift _gift(MmReadBGift gift) {
  final likedBy = gift.likedBy;
  return MmGift(
    itemId: gift.itemId,
    name: gift.name,
    personal: gift.personal,
    favor: gift.favor,
    source: mmSourceOf(gift.source),
    icon: _assetFound(gift.icon),
    iconAsset: _uiAsset(gift.icon),
    likedBy: likedBy == null
        ? null
        : [for (final (id, name) in likedBy) name ?? id],
    status: _status(gift.status),
  );
}

MmStudentGifts _gifts(MmReadBGifts data) => MmStudentGifts(
  studentId: data.studentId,
  tiers: [
    for (final tier in data.tiers)
      MmGiftTier(
        kind: MmGiftTierKind.values.byName(tier.id.name),
        gifts: [for (final gift in tier.gifts) _gift(gift)],
      ),
  ],
  unclassified: [for (final gift in data.unclassified) _gift(gift)],
  source: mmSourceOf(data.source),
  calcVersion: data.calcVersion,
  sharedWith: data.sharedWith,
  groupId: data.groupId,
  manualCount: data.manualCount,
);

MmGrowthCell _cell(MmReadBGrowthCell cell) => switch (cell) {
  MmReadBGrowthValue(:final value) => MmGrowthAmount('$value'),
  MmReadBGrowthNotUsed() => const MmGrowthNotUsed(),
  MmReadBGrowthMissing() => const MmGrowthMissing(),
};

MmGrowthRow _growthRow(MmReadBGrowthRow row) => MmGrowthRow(
  stage: row.stage,
  credit: _cell(row.credit),
  cells: [for (final cell in row.cells) _cell(cell)],
);

MmStudentGrowth _growth(MmReadBGrowth data) => MmStudentGrowth(
  studentId: data.studentId,
  calcVersion: data.calcVersion,
  categories: [
    for (final category in data.categories)
      MmGrowthCategory(
        kind: MmGrowthKind.values.byName(category.id.name),
        label: category.label,
        segment: category.segment,
        status: mmStatusKind(category.status.kind),
        statusText: category.status.text,
        note: category.note,
        tables: [
          for (final table in category.tables)
            MmGrowthTable(
              title: table.title,
              range: table.range,
              columns: [
                for (final column in table.columns)
                  MmGrowthColumn(
                    column.label,
                    itemId: column.itemId,
                    iconMissing:
                        column.icon?.availability ==
                        MmReadAssetAvailability.missing,
                  ),
              ],
              rows: [for (final row in table.rows) _growthRow(row)],
              sum: table.sum == null ? null : _growthRow(table.sum!),
              note: table.note,
              source: mmSourceOf(table.source),
            ),
        ],
      ),
  ],
  totals: [
    for (final total in data.totals)
      MmGrowthTotal(
        itemId: total.itemId,
        name: total.name,
        total: total.total == null ? null : '${total.total}',
        source: mmSourceOf(total.source),
        status: mmStatusKind(total.status.kind),
        statusLabel: total.status.text,
        iconMissing:
            total.icon?.availability == MmReadAssetAvailability.missing,
        note: total.note,
      ),
  ],
);

MmInstallLinks _links(MmReadBLinks data) {
  final search = data.folderSearch;
  final failures = data.failures;
  return MmInstallLinks(
    folders: [
      for (final folder in data.folders)
        MmInstallFolder(
          label: folder.label,
          found: _found(folder.found),
          path: folder.pathDisplay,
          note: folder.note,
        ),
    ],
    run: MmLinkRun(
      kind: mmStatusKind(data.run.status.kind),
      label: data.run.status.text,
      text: data.run.text,
      progress: data.run.progress,
      failed: data.run.failed,
      counts: [for (final count in data.run.counts) _status(count)],
    ),
    scope: data.scope,
    rows: [
      for (final row in data.rows)
        MmLinkRow(
          id: row.id,
          label: row.label,
          plannerPath: row.plannerPath,
          status: _status(row.status),
          addressKey: row.addressKey,
          addressNote: row.addressNote,
          bundle: row.bundle,
          bundleNote: row.bundleNote,
          texture: row.texture,
          detailNote: row.detailNote,
          facts: [for (final fact in row.facts) _bFact(fact)],
          explanation: row.explanation,
        ),
    ],
    nextCursor: data.nextCursor,
    total: data.total,
    filters: [for (final facet in data.filters) _facet(facet)],
    categories: [for (final facet in data.categories) _facet(facet)],
    impact: _status(data.impact),
    impactNote: data.impactNote,
    impactFacts: [for (final fact in data.impactFacts) _bFact(fact)],
    supplementTitle: data.supplementTitle,
    supplement: [for (final fact in data.supplement) _bFact(fact)],
    folderSearch: search == null
        ? null
        : MmFolderSearch(
            headline: search.headline,
            note: search.note,
            searched: [for (final fact in search.searched) _bFact(fact)],
            effects: [for (final fact in search.effects) _bFact(fact)],
          ),
    failures: failures == null
        ? null
        : MmLinkFailures(
            headline: failures.headline,
            note: failures.note,
            failures: [
              for (final failure in failures.failures)
                MmLinkFailure(
                  kind: mmStatusKind(failure.status.kind),
                  label: failure.label,
                  bundle: failure.bundle,
                  reason: failure.reason,
                ),
            ],
            log: [for (final line in failures.log) _bLog(line)],
          ),
  );
}

String _representation(MmReadRepresentation value) => switch (value) {
  MmReadRepresentation.normalizedGrid => '정규화 격자',
  MmReadRepresentation.detail => '상세',
  MmReadRepresentation.registeredTemplate => '등록 템플릿',
};

MmTemplateRecipe _recipe(MmReadBRecipe recipe) {
  final normalization = recipe.normalization;
  return MmTemplateRecipe(
    generatorId: recipe.generatorId,
    generatorSha256: recipe.generatorSha256,
    specSha256: recipe.specSha256,
    inputFingerprint: recipe.inputFingerprint,
    backgroundKey: recipe.backgroundKey,
    iconKey: recipe.iconKey,
    iconScale: recipe.iconScale,
    offsetUnits: recipe.offsetUnits,
    alpha: recipe.alpha,
    cropPx: recipe.cropPx,
    normalization: normalization == null
        ? null
        : (normalization.width, normalization.height),
    status: _status(recipe.status),
  );
}

MmRecognition _recognition(MmReadBRecognition data, String? snapshotId) {
  String label(MmReadResolution id) => data.resolutionLabels[id] ?? id.wire;
  final preview = data.preview;
  final image = preview?.image;
  return MmRecognition(
    resolutions: [for (final id in data.resolutions) (id.wire, label(id))],
    categories: [
      for (final category in data.categories)
        MmCoverageCategory(
          label: category.label,
          usage: category.usage,
          kind: mmStatusKind(category.status.kind),
          statusText: category.status.text,
          percent: category.percent,
          found: category.found,
          total: category.total,
          byResolution: {
            for (final (id, percent) in category.byResolution) id.wire: percent,
          },
        ),
    ],
    gaps: [
      for (final gap in data.gaps)
        MmTemplateGap(
          id: gap.id,
          category: gap.category,
          target: gap.target,
          template: _status(gap.template),
          templateCount: gap.templateCount,
          uiAsset: _status(gap.uiAsset),
          method: gap.method,
          status: mmStatusKind(gap.status.kind),
          statusLabel: gap.status.text,
          isNew: gap.isNew,
          missing: gap.missing,
          rebuild: gap.rebuild,
          mono: gap.mono,
          portraitAsset: _uiAsset(gap.portrait),
          detail: gap.detail == null
              ? null
              : MmTemplateDetail(
                  title: gap.detail!.title,
                  uiAsset: _status(gap.detail!.uiAsset),
                  uiAssetKey: gap.detail!.uiAssetKey,
                  uiAssetPreview: _uiAsset(gap.detail!.uiAssetPreview),
                  resolutions: [
                    for (final (id, status) in gap.detail!.resolutions)
                      (label(id), mmStatusKind(status.kind), status.text),
                  ],
                  paths: [for (final fact in gap.detail!.paths) _bFact(fact)],
                  method: gap.detail!.method,
                  scanEffect: gap.detail!.scanEffect,
                ),
        ),
    ],
    runs: [
      for (final run in data.runs)
        MmTemplateRun(
          at: mmShortTime(run.at),
          category: run.category,
          count: run.count == null ? null : '${run.count}',
          resolutions: run.resolutions.isEmpty
              ? '—'
              : run.resolutions.map(label).join(' · '),
          method: run.method,
          check: _status(run.check),
        ),
    ],
    bundleVersion: data.bundleVersion,
    templates: [
      for (final row in data.templates)
        MmTemplateRow(
          id: row.id,
          identity: row.identity,
          label: row.label,
          categoryId: row.categoryId,
          representation: _representation(row.representation),
          resolutionId: row.resolution.wire,
          dimensions: row.dimensions == null
              ? null
              : (row.dimensions!.width, row.dimensions!.height),
          pixelSha256: row.pixelSha256,
          status: _status(row.status),
          source: mmSourceOf(row.source),
          versionId: row.source.versionId,
          recipe: row.recipe == null ? null : _recipe(row.recipe!),
        ),
    ],
    nextCursor: data.nextCursor,
    total: data.total,
    filters: [for (final facet in data.filters) _facet(facet)],
    templateCategories: [
      for (final facet in data.templateCategories) _facet(facet),
    ],
    preview: preview == null
        ? null
        : MmTemplatePreview(
            templateId: preview.templateId,
            snapshotId: preview.snapshotId,
            image: image == null
                ? null
                : MmTemplatePng(
                    data: image.data,
                    sha256: image.sha256,
                    pixelSha256: image.pixelSha256,
                    width: image.dimensions.width,
                    height: image.dimensions.height,
                  ),
            status: _status(preview.status),
            reasons: preview.reasons,
          ),
    snapshotId: snapshotId,
    truncatedGaps: data.truncatedGaps,
    truncatedCategories: data.truncatedCategories,
    truncatedRuns: data.truncatedRuns,
  );
}

// --- 생성 검수 옮기기(MTW) ------------------------------------------------------------

MmGenerationPin _generationPin(MmReadGenerationPin pin) =>
    MmGenerationPin(root: pin.root.wire, path: pin.path, sha256: pin.sha256);

MmGeneration _generation(MmReadGeneration data, String snapshotId) {
  final preview = data.preview;
  final image = preview?.image;
  return MmGeneration(
    snapshotId: snapshotId,
    rows: [
      for (final row in data.rows)
        MmGenerationRow(
          id: row.id,
          target: row.target,
          label: row.label,
          state: row.state,
          parity: row.parity,
          basis: row.basis,
          recipe: MmGenerationRecipe(
            kind: row.recipe.kind,
            entries: row.recipe.entries,
            pins: [
              for (final (key, pin) in row.recipe.pins)
                (key, _generationPin(pin)),
            ],
          ),
          dimensions: row.dimensions == null
              ? null
              : (row.dimensions!.width, row.dimensions!.height),
          pngSha256: row.pngSha256,
          pixelSha256: row.pixelSha256,
          status: _status(row.status),
        ),
    ],
    total: data.total,
    nextCursor: data.nextCursor,
    filters: [
      for (final facet in data.filters)
        MmFacet(facet.id, facet.label, facet.count),
    ],
    targets: [
      for (final facet in data.categories)
        MmFacet(facet.id, facet.label, facet.count),
    ],
    coverage: [
      for (final item in data.coverage)
        MmGenerationCoverage(
          target: item.target,
          label: item.label,
          state: item.state,
          reason: item.reason,
          counts: item.counts,
        ),
    ],
    preview: preview == null
        ? null
        : MmGenerationPreview(
            templateId: preview.templateId,
            snapshotId: preview.snapshotId,
            image: image == null
                ? null
                : MmTemplatePng(
                    data: image.data,
                    sha256: image.sha256,
                    pixelSha256: image.pixelSha256,
                    width: image.dimensions.width,
                    height: image.dimensions.height,
                  ),
            status: _status(preview.status),
            reasons: preview.reasons,
          ),
  );
}

MmDiffReview _changes(MmReadBChanges data) => MmDiffReview(
  bases: [for (final (id, label) in data.bases) MmReleaseBase(id, label)],
  baseId: data.baseId,
  changes: [
    for (final change in data.changes)
      MmChange(
        id: change.id,
        level: switch (change.level) {
          MmReadChangeLevel.l1 => MmChangeLevel.l1,
          MmReadChangeLevel.l2 => MmChangeLevel.l2,
          MmReadChangeLevel.l3 => MmChangeLevel.l3,
          null => null,
        },
        state: MmChangeState.values.byName(change.state.name),
        status: _status(change.status),
        kind: MmChangeKind.values.byName(change.kind.name),
        target: change.target,
        field: change.field,
        source: mmSourceOf(change.source),
        before: change.before,
        after: change.after,
        deleted: change.deleted,
        targetMono: change.targetMono,
        subject: change.subject,
        reason: change.reason,
        noteLine: change.noteLine,
        portraitAsset: _uiAsset(change.portrait),
        iconMissing:
            change.portrait?.availability == MmReadAssetAvailability.missing,
        facts: [for (final fact in change.facts) _bFact(fact)],
        related: [for (final fact in change.related) _bFact(fact)],
      ),
  ],
  nextCursor: data.nextCursor,
  total: data.total,
  filters: [for (final facet in data.filters) _facet(facet)],
  categories: [for (final facet in data.categories) _facet(facet)],
);

/// 해시 앞 12자리(전체는 응답에 있다 — 표시만 줄인다).
String? _shortSha(String? sha) =>
    sha == null || sha.length <= 12 ? sha : '${sha.substring(0, 12)}…';

MmUpdatePlan _updatePlan(MmReadBUpdatePlan data) => MmUpdatePlan(
  title: data.title,
  steps: [
    for (final step in data.steps)
      MmUpdateStep(
        number: step.number,
        title: step.title,
        state: MmStepState.values.byName(step.state.name),
        status: _status(step.status),
        when: step.when,
        output: step.output,
        hash: _shortSha(step.sha256),
        log: [for (final line in step.log) _bLog(line)],
        facts: [for (final fact in step.facts) _bFact(fact)],
        executable: false,
      ),
  ],
  history: [
    for (final run in data.history)
      MmUpdateRun(
        version: run.version,
        game: run.game,
        period: run.period,
        steps: run.steps,
        release: _status(run.release),
      ),
  ],
);

/// 바이트 → 표시(KiB · MiB). 모르면 null.
String? _size(int? bytes) {
  if (bytes == null) return null;
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

MmArtifact _artifact(MmReadBArtifact artifact) => MmArtifact(
  label: artifact.label,
  name: artifact.name,
  size: _size(artifact.sizeBytes),
  hash: _shortSha(artifact.sha256),
  state: _status(artifact.status),
);

MmReleasePlan _releasePlan(MmReadBReleasePlan data) {
  final artifacts = data.artifacts;
  return MmReleasePlan(
    version: data.version,
    dataVersion: data.dataVersion,
    snapshot: [for (final fact in data.snapshot) _bFact(fact)],
    firstRun: [for (final fact in data.firstRun) _bFact(fact)],
    history: [
      for (final record in data.history)
        MmReleaseRecord(
          version: record.version,
          data: record.data,
          at: mmShortTime(record.at),
          check: _status(record.check),
          acknowledged: record.acknowledged,
        ),
    ],
    bundles: [
      for (final bundle in data.bundles)
        MmBundleCheck(
          id: bundle.id,
          label: bundle.label,
          state: _status(bundle.status),
          checked: bundle.checked,
        ),
    ],
    noteTitle: data.noteTitle,
    noteLines: data.noteLines,
    noteAcknowledged: data.noteAcknowledged,
    planned: [for (final artifact in data.planned) _artifact(artifact)],
    artifacts: artifacts == null
        ? null
        : [for (final artifact in artifacts) _artifact(artifact)],
    builtAt: mmShortTime(data.builtAt),
  );
}
