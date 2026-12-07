// 학생 추가 승인 화면의 출처(R-39, MMC 계약 초안 5). 화면은 이 클래스만 본다.
//
// - [MmAdditionsSource]는 [ToolEnvelopeTransport]로 exact 요청을 보내고 응답 전체를 `mm_read_contract_additions.dart`로 검사한다.
//   후보 목록은 감지 계약 `update.candidates.get`(학생만)으로 읽는다. 승인 · 보류는 화면에서 사람만 한다(MCP에는 `approvals.get`만).
//   새 버전이 없으면(`to` null) 감지 사유 `catalog_gap_only` Page의 예전 학생(고정 버전) 행이 후보다(R-39 감지 계약).
// - Mock 미리보기([MmAdditionsSource.mock])는 같은 길을 [MockMmAdditionsTransport]로 간다: 계약 예시(fixtures)를 시작 자료로
//   wire JSON을 만들어 돌려주므로 Mock 자료도 strict 해석기를 지난다. 승인 · 보류는 Mock 메모리 안에서만 상태를 바꾼다(파일 0).
// - 실제 모드는 `ContractMetadataPreviewSource`가 [MmAdditionsSource.backend]를 [MmAdditionsHost]로 내보인다(⑨ R-59).
import 'dart:convert';

import '../tool_backend_client.dart';
import 'mm_additions_mock_data.dart';
import 'mm_read_contract.dart';

/// 학생 추가 출처를 가진 미리보기 출처(⑥ JP 추가 후보 칸이 "학생 추가 승인" 단추를 보인다). null이면 단추가 없다.
abstract interface class MmAdditionsHost {
  MmAdditionsSource? get additions;
}

/// 목록의 후보 한 줄(감지 `update.candidates.get` 학생 행).
class MmAdditionCandidate {
  const MmAdditionCandidate({
    required this.candidateId,
    required this.characterId,
    required this.label,
    required this.devName,
  });

  final String candidateId;
  final int characterId;

  /// 일본어 이름(감지 label).
  final String label;
  final String? devName;
}

/// 후보 목록(사유는 감지 계약 문구 그대로).
class MmAdditionCandidateList {
  const MmAdditionCandidateList({
    required this.rows,
    required this.reasons,
    required this.truncated,
    this.oldStudentsOnly = false,
    this.versionId,
  });

  final List<MmAdditionCandidate> rows;
  final List<String> reasons;

  /// 너무 많아 앞부분만 읽었다.
  final bool truncated;

  /// R-39: 새 버전이 없어(`to` null) 고정 버전의 예전 학생만 후보다(감지 사유 `catalog_gap_only`).
  final bool oldStudentsOnly;

  /// 후보 행을 잰 JP 버전(새 버전이 있으면 그 버전, `to` null 예전 학생 Page면 고정 버전). 모르면 null.
  final String? versionId;
}

/// 학생 추가 읽기 2 · 쓰기 2 + 후보 목록.
class MmAdditionsSource {
  MmAdditionsSource({
    required this.transport,
    required this.isPreview,
    required this._candidates,
  });

  /// 실제 백엔드(같은 transport로 감지 후보 목록도 읽는다).
  factory MmAdditionsSource.backend(ToolEnvelopeTransport transport) =>
      MmAdditionsSource(
        transport: transport,
        isPreview: false,
        candidates: () => _backendCandidates(transport),
      );

  /// Mock 미리보기(계약 예시에서 시작, 메모리 안에서만 바뀜).
  factory MmAdditionsSource.mock() {
    final transport = MockMmAdditionsTransport();
    return MmAdditionsSource(
      transport: transport,
      isPreview: true,
      candidates: () async => transport.candidateList(),
    );
  }

  final ToolEnvelopeTransport transport;

  /// Mock 미리보기인가(확인 창이 "메모리에만 반영"이라고 쓴다).
  final bool isPreview;
  final Future<MmAdditionCandidateList> Function() _candidates;

  /// 감지 후보 목록 최대 페이지 수(200 × 5).
  static const maxCandidatePages = 5;

  Future<MmAdditionCandidateList> candidates() => _candidates();

  static Future<MmAdditionCandidateList> _backendCandidates(
    ToolEnvelopeTransport transport,
  ) async {
    final rows = <MmAdditionCandidate>[];
    final reasons = <String>[];
    String? cursor;
    String? snapshotId;
    var oldStudentsOnly = false;
    String? versionId;
    MmAdditionCandidateList done() => MmAdditionCandidateList(
      rows: List.unmodifiable(rows),
      reasons: List.unmodifiable(reasons),
      truncated: cursor != null,
      oldStudentsOnly: oldStudentsOnly,
      versionId: versionId,
    );
    for (var page = 0; page < maxCandidatePages; page++) {
      final read = parseMmCandidatesResponse(
        await transport.send(
          MmReadRequestDetect.candidates(
            toVersionId: null,
            kinds: const [MmCandidateKind.student],
            query: '',
            cursor: cursor,
            limit: mmDetectCandidatesPageLimit,
            snapshotId: snapshotId,
          ).toJson(),
        ),
      );
      final data = read.data;
      if (page == 0) {
        reasons.addAll([for (final reason in read.reasons) reason.text]);
        snapshotId = read.snapshotId;
        // R-39: `to` null이어도 catalog_gap_only면 예전 학생 행이 온다(해석기가 학생 행만 · total ≥ 1을 보증).
        oldStudentsOnly = read.reasons.contains(
          MmCandidatesReason.catalogGapOnly,
        );
        versionId =
            data?.to?.versionId ??
            (oldStudentsOnly ? data?.from.versionId : null);
      }
      if (data == null) break;
      for (final candidate in data.candidates) {
        final characterId = candidate.characterId;
        if (candidate.kind != MmCandidateKind.student || characterId == null) {
          continue;
        }
        rows.add(
          MmAdditionCandidate(
            candidateId: candidate.candidateId,
            characterId: characterId,
            label: candidate.label,
            devName: candidate.devName,
          ),
        );
      }
      cursor = data.nextCursor;
      if (cursor == null || snapshotId == null) return done();
    }
    return done();
  }

  static void _same(bool value, String message) {
    if (!value) throw MmReadFormatException('result.data: $message');
  }

  /// 후보 하나의 폼(도움 표시 · 규칙표 · 지금 승인 · 단추).
  Future<MmAdditionPage<MmAdditionForm>> form(String candidateId) async {
    final page = parseMmAdditionFormResponse(
      await transport.send(MmAdditionRequest.formGet(candidateId).toJson()),
    );
    final data = page.data;
    if (data != null) {
      _same(data.candidateId == candidateId, '다른 후보의 폼입니다');
    }
    return page;
  }

  /// 승인 목록.
  Future<MmAdditionPage<MmAdditionApprovals>> approvals() async =>
      parseMmAdditionApprovalsResponse(
        await transport.send(MmAdditionRequest.approvalsGet().toJson()),
      );

  Future<MmAdditionWritePage> _write(MmAdditionRequest request) async {
    final page = parseMmAdditionWriteResponse(
      await transport.send(request.toJson()),
    );
    _same(
      page.previousSnapshotId == request.expectedSnapshotId,
      'previous_snapshot_id가 보낸 snapshot과 다릅니다',
    );
    _same(page.data.view.candidateId == request.candidateId, '다른 후보의 승인 행입니다');
    return page;
  }

  /// 승인. 거절이면 [MmAdditionWriteError](Validation이면 문제 코드).
  Future<MmAdditionWritePage> approve({
    required String candidateId,
    required String studentId,
    required String displayName,
    required String group,
    required String? variant,
    required MmAdditionFavorite hasFavoriteItem,
    required String? reason,
    required String expectedSnapshotId,
    required String? krRelease,
  }) async {
    final page = await _write(
      MmAdditionRequest.approve(
        candidateId: candidateId,
        studentId: studentId,
        displayName: displayName,
        group: group,
        variant: variant,
        hasFavoriteItem: hasFavoriteItem,
        reason: reason,
        expectedSnapshotId: expectedSnapshotId,
        krRelease: krRelease,
      ),
    );
    final view = page.data.view;
    _same(
      view.state == MmAdditionState.approved && view.studentId == studentId,
      '승인한 id의 승인 행이 아닙니다',
    );
    return page;
  }

  /// 보류(= 승인 풀기, 사유 필수).
  Future<MmAdditionWritePage> hold({
    required String candidateId,
    required String reason,
    required String expectedSnapshotId,
  }) async {
    final page = await _write(
      MmAdditionRequest.hold(
        candidateId: candidateId,
        reason: reason,
        expectedSnapshotId: expectedSnapshotId,
      ),
    );
    _same(page.data.view.state == MmAdditionState.held, '보류 행이 아닙니다');
    return page;
  }
}

// --- Mock -----------------------------------------------------------------------------------------------------

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

bool _sameJson(Object? a, Object? b) =>
    jsonEncode(_sorted(a)) == jsonEncode(_sorted(b));

Object? _sorted(Object? value) => switch (value) {
  Map() => {
    for (final key in value.keys.map((key) => '$key').toList()..sort())
      key: _sorted(value[key]),
  },
  List() => [for (final item in value) _sorted(item)],
  _ => value,
};

class _MockRecord {
  _MockRecord(this.page);

  /// form.get result(Page 전체 — data 안에 approval · 단추가 있다).
  Map<String, dynamic> page;

  Map<String, dynamic> get data => page['data'] as Map<String, dynamic>;
  String get snapshotId => page['snapshot_id'] as String;
  Map<String, dynamic>? get approval =>
      data['approval'] as Map<String, dynamic>?;
}

/// Mock 백엔드: 계약 예시에서 시작해 학생 추가 4 메서드에 wire JSON으로 답한다(파일 · 저장소 0).
///
/// - 시작: 10003 새 후보(`form_get_new`) · 20063 설치 대기(`form_get_awaiting_install`) · 10001 설치됨(`form_get_installed`) ·
///   20064 보류 · 20065 풀림(`approvals_get` 행에 `form_get_new` 규칙표를 붙인 폼).
/// - 쓰기는 백엔드 규칙을 흉내 낸다: 요청 꼴(`request_shape`) → 후보 없음(NotFound) → snapshot(StaleSnapshot) → 설치됨
///   (`already_installed`) → 화면 9코드 + 같은 버전의 다른 기록 id(`id_batch_duplicate`) + 승인된 id 바꾸기(`id_locked`).
///   이름 비교는 화면과 같은 정규화(앞뒤 공백 · ASCII 소문자)만 한다 — 실제 백엔드는 NFC · casefold까지 잰다.
/// - 결과가 계약 예시와 같으면 snapshot도 예시 값을 쓴다. 그래서 `approve_written` → `hold_written`을 차례로 보내면 예시 응답이
///   바이트까지 같게 돌아오고, 그 뒤 `approvals.get`은 `approvals_get` 예시와 같다.
class MockMmAdditionsTransport implements ToolEnvelopeTransport {
  MockMmAdditionsTransport() {
    final fixtures =
        jsonDecode(mmAdditionsMockFixtureJson) as Map<String, dynamic>;
    for (final item in fixtures['cases'] as List) {
      final map = item as Map<String, dynamic>;
      _cases[map['id'] as String] = map;
    }
    Map<String, dynamic> result(String id) =>
        _copy((_cases[id]!['response'] as Map)['result']);
    for (final id in const [
      'form_get_new',
      'form_get_awaiting_install',
      'form_get_installed',
    ]) {
      final page = result(id);
      final data = page['data'] as Map<String, dynamic>;
      _records[data['candidate_id'] as String] = _MockRecord(page);
    }
    final approvalsData =
        result('approvals_get')['data'] as Map<String, dynamic>;
    _toVersionId = approvalsData['to_version_id'] as String;
    for (final row in approvalsData['approvals'] as List) {
      final approval = row as Map<String, dynamic>;
      final candidateId = approval['candidate_id'] as String;
      _order.add(candidateId);
      if (_records.containsKey(candidateId) ||
          candidateId == 'cand.student.10003') {
        continue;
      }
      final page = result('form_get_new');
      final data = page['data'] as Map<String, dynamic>;
      data['candidate_id'] = candidateId;
      data['character_id'] = approval['character_id'];
      data['approval'] = _copy(approval);
      data['phase'] = approval['phase'];
      data['can_hold'] = _holdOff;
      page['snapshot_id'] = _nextSnapshot();
      _records[candidateId] = _MockRecord(page);
    }
  }

  static const _recordedAt = '2026-12-06T03:04:05Z';
  static const _holdOffReason = '승인한 뒤에만 보류할 수 있습니다.';
  static Map<String, Object?> get _holdOff => {
    'enabled': false,
    'disabled_reason': _holdOffReason,
  };

  final Map<String, Map<String, dynamic>> _cases = {};
  final Map<String, _MockRecord> _records = {};

  /// 승인 목록 순서(예시 순서).
  final List<String> _order = [];
  late final String _toVersionId;
  int _snapshots = 0;
  int _revision = 6;

  /// 보낸 요청(시험이 본다).
  final List<Map<String, Object?>> sent = [];

  String _nextSnapshot() => (++_snapshots).toRadixString(16).padLeft(64, 'a');

  /// Mock 후보 목록(승인 목록 순서, 설치된 학생은 감지 후보에서 빠진다).
  MmAdditionCandidateList candidateList() => MmAdditionCandidateList(
    rows: [
      for (final id in _order)
        if (_records[id] case final record?
            when record.data['phase'] != 'installed')
          MmAdditionCandidate(
            candidateId: id,
            characterId: record.data['character_id'] as int,
            label:
                (record.data['helper'] as Map<String, dynamic>)['label']
                    as String,
            devName:
                (record.data['helper'] as Map<String, dynamic>)['dev_name']
                    as String?,
          ),
    ],
    reasons: const [],
    truncated: false,
  );

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final copy = _copy(request);
    sent.add(copy);
    final method = copy['method'];
    final write = MmAdditionsMethod.writes.contains(method);
    final MmAdditionRequest parsed;
    try {
      parsed = MmAdditionRequest.fromJson(copy);
    } on MmReadFormatException {
      return write
          ? _validation(const [MmAdditionProblem.requestShape])
          : _error('Validation', 'request does not follow the contract');
    }
    return switch (parsed.method) {
      MmAdditionsMethod.formGet => _formGet(parsed),
      MmAdditionsMethod.approvalsGet => _approvalsGet(),
      MmAdditionsMethod.approve => _approve(parsed),
      _ => _hold(parsed),
    };
  }

  static Map<String, Object?> _error(String type, String message) => {
    'version': 1,
    'ok': false,
    'error': {'type': type, 'message': message},
  };

  static Map<String, Object?> _validation(List<MmAdditionProblem> problems) => {
    'version': 1,
    'ok': false,
    'error': {
      'type': 'Validation',
      'message': 'mock validation',
      'details': {
        'problems': [for (final problem in problems) problem.wire],
      },
    },
  };

  static Map<String, Object?> _ok(Map<String, dynamic> result) => {
    'version': 1,
    'ok': true,
    'result': result,
  };

  Map<String, Object?> _formGet(MmAdditionRequest request) {
    final record = _records[request.candidateId];
    if (record == null) return _error('NotFound', 'no such candidate');
    return _ok(_copy(record.page));
  }

  Map<String, Object?> _approvalsGet() {
    final rows = [
      for (final id in _order)
        if (_records[id]?.approval case final approval?) _copy(approval),
    ];
    int count(bool Function(Map<String, dynamic> row) test) =>
        rows.where(test).length;
    bool valid(Map<String, dynamic> row) => row['subject_valid'] == true;
    bool approved(Map<String, dynamic> row) =>
        valid(row) && row['state'] == 'approved';
    final data = <String, dynamic>{
      'to_version_id': _toVersionId,
      'approvals': rows,
      'counts': {
        'approved': count(approved),
        'held': count((row) => valid(row) && row['state'] == 'held'),
        'invalid': count((row) => !valid(row)),
        'awaiting_install': count(
          (row) => approved(row) && row['phase'] == 'awaiting_install',
        ),
        'installed': count(
          (row) => approved(row) && row['phase'] == 'installed',
        ),
      },
    };
    final example = _copy(
      (_cases['approvals_get']!['response'] as Map)['result'],
    );
    final snapshot = _sameJson(example['data'], data)
        ? example['snapshot_id'] as String
        : _approvalsSnapshot();
    return _ok({
      'schema_version': 1,
      'availability': 'available',
      'snapshot_id': snapshot,
      'state_revision': null,
      'data': data,
      'unavailable_reasons': <String>[],
    });
  }

  /// 승인 목록 snapshot: 기록이 바뀔 때만 바뀐다.
  String _approvalsSnapshot() => _revision.toRadixString(16).padLeft(64, 'b');

  /// 쓰기 앞 공통 검사. 통과하면 null.
  Map<String, Object?>? _guard(MmAdditionRequest request, _MockRecord? record) {
    if (record == null) return _error('NotFound', 'no such candidate');
    if (request.expectedSnapshotId != record.snapshotId) {
      return _error('StaleSnapshot', 'expected_snapshot_id differs');
    }
    if (record.data['phase'] == 'installed') {
      return _validation(const [MmAdditionProblem.alreadyInstalled]);
    }
    return null;
  }

  Map<String, Object?> _approve(MmAdditionRequest request) {
    final record = _records[request.candidateId];
    final refused = _guard(request, record);
    if (refused != null || record == null) return refused!;
    final params = request.params;
    final studentId = params['student_id']! as String;
    final form = parseMmAdditionFormResponse(_ok(_copy(record.page))).data!;
    final check = mmAdditionScreenCheck(
      form.rules,
      studentId: studentId,
      displayName: params['display_name']! as String,
    );
    final approval = record.approval;
    final others = {
      for (final entry in _records.entries)
        if (entry.key != request.candidateId)
          if (entry.value.approval case final other?
              when other['subject_valid'] == true)
            other['student_id'],
    };
    final problems = {
      ...check.problems,
      if (others.contains(studentId)) MmAdditionProblem.idBatchDuplicate,
      if (approval != null &&
          approval['state'] == 'approved' &&
          approval['subject_valid'] == true &&
          approval['student_id'] != studentId)
        MmAdditionProblem.idLocked,
    };
    if (problems.isNotEmpty) {
      return _validation([
        for (final problem in MmAdditionProblem.values)
          if (problems.contains(problem)) problem,
      ]);
    }
    final view = <String, dynamic>{
      'candidate_id': request.candidateId,
      'character_id': record.data['character_id'],
      'state': 'approved',
      'student_id': studentId,
      'display_name': params['display_name'],
      'group': params['group'],
      'variant': params['variant'],
      'has_favorite_item': params['has_favorite_item'],
      'reason': params['reason'],
      'recorded_at': _recordedAt,
      'subject_valid': true,
      'phase': record.data['phase'],
      'kr_release': params['kr_release'],
    };
    return _written(
      record,
      request,
      view,
      canHold: {'enabled': true, 'disabled_reason': null},
      notices: [if (check.hint != null) MmAdditionNotice.idCostumeHint.wire],
      example: 'approve_written',
      formExample: 'form_get_approved',
    );
  }

  Map<String, Object?> _hold(MmAdditionRequest request) {
    final record = _records[request.candidateId];
    final refused = _guard(request, record);
    if (refused != null || record == null) return refused!;
    final approval = record.approval;
    if (approval == null ||
        approval['state'] != 'approved' ||
        approval['subject_valid'] != true) {
      return _error('NotFound', 'no approval to hold');
    }
    final view = _copy(approval)
      ..['state'] = 'held'
      ..['has_favorite_item'] = null
      ..['reason'] = request.params['reason']
      ..['recorded_at'] = _recordedAt;
    return _written(
      record,
      request,
      view,
      canHold: _holdOff,
      notices: const [],
      example: 'hold_written',
    );
  }

  /// 기록을 바꾸고 쓰기 Page를 만든다. 같은 승인을 다시 보내면 쓰지 않고 성공한다(지금 revision).
  Map<String, Object?> _written(
    _MockRecord record,
    MmAdditionRequest request,
    Map<String, dynamic> view, {
    required Map<String, Object?> canHold,
    required List<String> notices,
    required String example,
    String? formExample,
  }) {
    final previous = record.snapshotId;
    final unchanged = _sameJson(record.approval, view);
    if (!unchanged) {
      _revision++;
      final data = record.data
        ..['approval'] = view
        ..['can_hold'] = canHold;
      final written = _copy((_cases[example]!['response'] as Map)['result']);
      final writtenData = written['data'] as Map<String, dynamic>;
      final formWanted = formExample == null
          ? null
          : _copy((_cases[formExample]!['response'] as Map)['result']);
      String snapshot;
      if (written['previous_snapshot_id'] == previous &&
          _sameJson(writtenData['view'], view)) {
        snapshot = written['snapshot_id'] as String;
      } else if (formWanted != null && _sameJson(formWanted['data'], data)) {
        snapshot = formWanted['snapshot_id'] as String;
      } else {
        snapshot = _nextSnapshot();
      }
      record.page['snapshot_id'] = snapshot;
    }
    return _ok({
      'schema_version': 1,
      'availability': 'available',
      'snapshot_id': record.snapshotId,
      'previous_snapshot_id': previous,
      'state_revision': null,
      'data': {
        'receipt': {
          'capability': 'student_additions_review',
          'revision': _revision,
          'recorded_at': _recordedAt,
          'storage': {
            'kind': 'user_folder',
            'display': MmAdditionReceipt.storageDisplay,
          },
        },
        'view': _copy(view),
        'notices': notices,
      },
      'unavailable_reasons': <String>[],
    });
  }
}
