// 메타데이터 관리 도구 읽기 클라이언트(MMA A 9 + MMB B 9 + MTW 생성 검수 1). [ToolEnvelopeTransport](기존 strict envelope 경로)로
// exact 요청을 보내고 응답 전체를 `mm_read_contract.dart`(B는 part `mm_read_contract_b.dart`, 생성 검수는 part
// `mm_read_contract_generation.dart`)로 검사한다. 쓰기 RPC · 19개 밖 메서드는 없다.
import 'package:flutter/foundation.dart';

import '../tool_backend_client.dart';
import 'mm_read_contract.dart';

/// 읽기 9 메서드.
class MetadataReadClient {
  const MetadataReadClient(this.transport);

  final ToolEnvelopeTransport transport;

  Future<MmReadPage<T>> _call<T>(
    MmReadRequest request,
    T Function(Object? raw, String path) parse,
  ) async {
    final message = await transport.send(request.toJson());
    return parseMmReadResponse(message, parse);
  }

  Future<MmReadPage<MmReadCapabilities>> capabilities() =>
      _call(const MmReadRequest.capabilities(), MmReadCapabilities.fromJson);

  Future<MmReadPage<MmReadStatusData>> status() =>
      _call(const MmReadRequest.status(), MmReadStatusData.fromJson);

  Future<MmReadPage<MmReadStudentList>> studentsList({
    required String query,
    required MmReadServer server,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    int limit = mmReadPageLimit,
  }) async => _call(
    MmReadRequest.studentsList(
      query: query,
      server: server,
      filterIds: filterIds,
      categoryIds: categoryIds,
      cursor: cursor,
      limit: limit,
    ),
    MmReadStudentList.fromJson,
  );

  Future<MmReadPage<MmReadStudentBasic>> studentsBasicGet(
    String studentId,
  ) async => _call(
    MmReadRequest.studentsBasicGet(studentId),
    MmReadStudentBasic.fromJson,
  );

  Future<MmReadPage<MmReadStudentForms>> studentsFormsGet(
    String studentId,
  ) async => _call(
    MmReadRequest.studentsFormsGet(studentId),
    MmReadStudentForms.fromJson,
  );

  Future<MmReadPage<MmReadStudentAliases>> studentsAliasesGet(
    String studentId,
  ) async => _call(
    MmReadRequest.studentsAliasesGet(studentId),
    MmReadStudentAliases.fromJson,
  );

  Future<MmReadPage<MmReadAliasIndex>> studentsAliasesIndex() => _call(
    const MmReadRequest.studentsAliasesIndex(),
    MmReadAliasIndex.fromJson,
  );

  Future<MmReadPage<MmReadItemList>> itemsList({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    int limit = mmReadPageLimit,
  }) async => _call(
    MmReadRequest.itemsList(
      query: query,
      filterIds: filterIds,
      categoryIds: categoryIds,
      cursor: cursor,
      limit: limit,
    ),
    MmReadItemList.fromJson,
  );

  Future<MmReadPage<MmReadSources>> sourcesGet() =>
      _call(const MmReadRequest.sourcesGet(), MmReadSources.fromJson);

  // --- MMB: B 읽기 9 메서드(Page 사유 = `b_page_reason` 23종) ---------------------

  Future<MmReadPage<T>> _callB<T>(
    MmReadRequestB request,
    T Function(Object? raw, String path) parse,
  ) async {
    final message = await transport.send(request.toJson());
    return parseMmReadResponse(
      message,
      parse,
      allowed: MmUnavailableReason.bPage,
    );
  }

  Future<MmReadPage<MmReadBOverview>> overviewGet() =>
      _callB(const MmReadRequestB.overview(), MmReadBOverview.fromJson);

  Future<MmReadPage<MmReadBStudentDetail>> studentsDetailGet(
    String studentId,
  ) async => _callB(
    MmReadRequestB.studentsDetail(studentId),
    MmReadBStudentDetail.fromJson,
  );

  Future<MmReadPage<MmReadBGifts>> studentsGiftsGet(String studentId) async =>
      _callB(MmReadRequestB.studentsGifts(studentId), MmReadBGifts.fromJson);

  Future<MmReadPage<MmReadBGrowth>> studentsGrowthGet(String studentId) async =>
      _callB(MmReadRequestB.studentsGrowth(studentId), MmReadBGrowth.fromJson);

  Future<MmReadPage<MmReadBLinks>> installationsLinksGet({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    int limit = mmReadPageLimit,
  }) async => _callB(
    MmReadRequestB.installationsLinks(
      query: query,
      filterIds: filterIds,
      categoryIds: categoryIds,
      cursor: cursor,
      limit: limit,
    ),
    MmReadBLinks.fromJson,
  );

  Future<MmReadPage<MmReadBRecognition>> recognitionGet({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    required MmReadResolution resolution,
    String? previewId,
    String? snapshotId,
    int limit = mmReadPageLimit,
  }) async => _callB(
    MmReadRequestB.recognition(
      query: query,
      filterIds: filterIds,
      categoryIds: categoryIds,
      cursor: cursor,
      resolution: resolution,
      previewId: previewId,
      snapshotId: snapshotId,
      limit: limit,
    ),
    MmReadBRecognition.fromJson,
  );

  Future<MmReadPage<MmReadBChanges>> changesGet({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    required String? baseId,
    int limit = mmReadPageLimit,
  }) async => _callB(
    MmReadRequestB.changes(
      query: query,
      filterIds: filterIds,
      categoryIds: categoryIds,
      cursor: cursor,
      baseId: baseId,
      limit: limit,
    ),
    MmReadBChanges.fromJson,
  );

  Future<MmReadPage<MmReadBUpdatePlan>> updatePlanGet() =>
      _callB(const MmReadRequestB.updatePlan(), MmReadBUpdatePlan.fromJson);

  Future<MmReadPage<MmReadBReleasePlan>> releasePlanGet() =>
      _callB(const MmReadRequestB.releasePlan(), MmReadBReleasePlan.fromJson);

  // --- MTW: ⑤ 생성 검수(초안) 읽기 1 메서드(Page 사유 = 생성 검수 3종) ------------------

  /// `generation.get` 한 번. params 7개를 모두 보낸다([previewId] · [cursor]에는 [snapshotId]가 필요하다).
  Future<MmReadPage<MmReadGeneration>> generationGet({
    required String query,
    required List<String> filterIds,
    required List<String> targetIds,
    required String? cursor,
    required int limit,
    required String? previewId,
    required String? snapshotId,
  }) async {
    final request = MmReadRequestGeneration(
      query: query,
      filterIds: filterIds,
      targetIds: targetIds,
      cursor: cursor,
      limit: limit,
      previewId: previewId,
      snapshotId: snapshotId,
    );
    final message = await transport.send(request.toJson());
    return parseMmReadGenerationResponse(message);
  }

  // --- MMC D1: ⑧ JP 업데이트 감지 · ⑥ 추가 후보 읽기 2 메서드(detect-v1) ----------------------

  /// `update.detect` 한 번(방식 하나만 — 경로 인자 0).
  Future<MmDetectPage<MmDetectResult, MmDetectReason>> updateDetect(
    MmDetectMode mode,
  ) async {
    final message = await transport.send(
      MmReadRequestDetect.detect(mode).toJson(),
    );
    return parseMmDetectResponse(message);
  }

  /// `update.candidates.get` 한 번([cursor]에는 [snapshotId]가 필요하다).
  Future<MmDetectPage<MmCandidates, MmCandidatesReason>> updateCandidatesGet({
    required String? toVersionId,
    required List<MmCandidateKind> kinds,
    required String query,
    required String? cursor,
    required String? snapshotId,
    int limit = mmDetectCandidatesPageLimit,
  }) async {
    final message = await transport.send(
      MmReadRequestDetect.candidates(
        toVersionId: toVersionId,
        kinds: kinds,
        query: query,
        cursor: cursor,
        limit: limit,
        snapshotId: snapshotId,
      ).toJson(),
    );
    return parseMmCandidatesResponse(message);
  }

  // --- MMC: 쓰기 표 1 + 쓰기 6 + 미리보기 2 ------------------------------------------

  /// 쓰기 표 13키(A `capabilities`와 따로 — 화면의 쓰기 버튼은 이것만 본다).
  Future<MmReadPage<MmWriteCapabilities>> writeCapabilities() async =>
      parseMmWriteCapabilitiesResponse(
        await transport.send(const MmWriteRequest.capabilities().toJson()),
      );

  Future<MmWritePage<T>> _callWrite<T>(
    MmWriteRequest request,
    T Function(Object? raw, String path) parse, {
    required Set<MmUnavailableReason> allowed,
    bool dryRun = false,
  }) async {
    final message = await transport.send(request.toJson());
    return parseMmWriteResponse(
      message,
      parse,
      allowed: allowed,
      expectedSnapshotId: request.expectedSnapshotId!,
      dryRun: dryRun,
    );
  }

  /// 응답이 요청과 맞지 않으면(다른 대상 · 다른 값) 계약 위반.
  static void _same(bool value, String message) {
    if (!value) throw MmReadFormatException('result.data: $message');
  }

  Future<MmWritePage<MmWriteResult<MmReadBOverview>>> checksAcknowledge({
    required String checkId,
    required String reason,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.acknowledge(
        checkId: checkId,
        reason: reason,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.acknowledged,
      allowed: MmUnavailableReason.bPage,
    );
    _same(
      page.data.view.acknowledged.any((entry) => entry.$1 == checkId),
      '확인한 점검($checkId)이 보기에 없습니다',
    );
    return page;
  }

  Future<MmWritePage<MmWriteResult<MmReadStudentAliases>>> aliasesSet({
    required String studentId,
    required List<String> aliases,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.aliasesSet(
        studentId: studentId,
        aliases: aliases,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.aliases,
      allowed: MmUnavailableReason.aPage,
    );
    _same(page.data.view.studentId == studentId, '다른 학생의 별명입니다');
    return page;
  }

  Future<MmWritePage<MmWriteResult<MmReadItem>>> itemNameSet({
    required String itemId,
    required String name,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.itemNameSet(
        itemId: itemId,
        name: name,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.itemName,
      allowed: MmUnavailableReason.aPage,
    );
    _same(page.data.view.itemId == itemId, '다른 항목입니다');
    return page;
  }

  Future<MmWritePage<MmWriteResult<List<MmReadBChange>>>> changesApprove({
    required List<String> changeIds,
    required String? reason,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.approve(
        changeIds: changeIds,
        reason: reason,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.approved,
      allowed: MmUnavailableReason.bPage,
    );
    _same(
      listEquals([for (final change in page.data.view) change.id], changeIds) &&
          page.data.view.every(
            (change) => change.state == MmReadChangeState.approved,
          ),
      '승인한 변경 목록이 요청과 다릅니다',
    );
    return page;
  }

  Future<MmWritePage<MmWriteResult<MmReadBChange>>> changesHold({
    required String changeId,
    required String? reason,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.hold(
        changeId: changeId,
        reason: reason,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.held,
      allowed: MmUnavailableReason.bPage,
    );
    _same(
      page.data.view.id == changeId &&
          page.data.view.state == MmReadChangeState.held,
      '보류한 변경이 요청과 다릅니다',
    );
    return page;
  }

  Future<MmWritePage<MmWriteResult<MmReadBReleasePlan>>> bundleSet({
    required String bundleId,
    required bool checked,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.bundleSet(
        bundleId: bundleId,
        checked: checked,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.bundle,
      allowed: MmUnavailableReason.bPage,
    );
    _same(
      page.data.view.bundles.any(
        (bundle) => bundle.id == bundleId && bundle.checked == checked,
      ),
      '체크한 동봉물이 보기에 없습니다',
    );
    return page;
  }

  Future<MmWritePage<MmDryRunStep>> updateStepDryRun({
    required int stepNumber,
    required String expectedSnapshotId,
  }) async {
    final page = await _callWrite(
      MmWriteRequest.updateStepDryRun(
        stepNumber: stepNumber,
        expectedSnapshotId: expectedSnapshotId,
      ),
      MmWriteData.step,
      allowed: MmUnavailableReason.bPage,
      dryRun: true,
    );
    _same(page.data.stepNumber == stepNumber, '다른 단계의 미리보기입니다');
    return page;
  }

  Future<MmWritePage<MmDryRunRelease>> releaseBuildDryRun({
    required String expectedSnapshotId,
  }) => _callWrite(
    MmWriteRequest.releaseBuildDryRun(expectedSnapshotId: expectedSnapshotId),
    MmWriteData.release,
    allowed: MmUnavailableReason.bPage,
    dryRun: true,
  );
}
