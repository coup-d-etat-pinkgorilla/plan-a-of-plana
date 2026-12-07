// MMC 쓰기 decoder 시험: 커밋된 쓰기 계약 4파일(`contracts/developer-tools-metadata-write-v1.*.json`)을 직접 읽는다(복사 0).
// 정상 20건은 요청 · 응답 모두 strict decoder를 지나고, 거절 70건 가운데 응답 · 오류는 모두 decoder가 거부하며, 요청은 builder가
// 거부하거나 꼴 자체를 만들 수 없다(키 · method · version을 builder가 정한다). schema 닫힌 enum ↔ 프론트 enum, labels 문구,
// client가 볼 수 있는 대조 규칙(보낸 snapshot · 쓰기 뒤 snapshot 바뀜 · 미리보기 snapshot 그대로 · 영수증 capability · 응답 대상)도 본다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

final _schema = _json(
  '../contracts/developer-tools-metadata-write-v1.schema.json',
);
final _fixtures = _json(
  '../contracts/developer-tools-metadata-write-v1.fixtures.json',
);
final _rejects = _json(
  '../contracts/developer-tools-metadata-write-v1.reject.fixtures.json',
);
final _labels = _json(
  '../contracts/developer-tools-metadata-write-v1.labels.json',
);

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

List<Map<String, dynamic>> get _cases =>
    (_fixtures['cases'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _case(String id) =>
    _copy(_cases.firstWhere((item) => item['id'] == id));

Map<String, dynamic> get _defs => _schema[r'$defs'] as Map<String, dynamic>;

List<String> _enum(String def, [List<String> path = const []]) {
  Object? node = _defs[def];
  for (final key in path) {
    node = (node! as Map)[key];
  }
  return ((node! as Map)['enum'] as List).cast<String>();
}

/// 요청 꼴 그대로 builder로 다시 만든다(꼴을 만들 수 없으면 cast · 계약 예외).
MmWriteRequest _build(Map<String, dynamic> request) {
  final params = (request['params'] as Map).cast<String, Object?>();
  String expected() => params['expected_snapshot_id']! as String;
  return switch (request['method']) {
    MmWriteMethod.capabilities => const MmWriteRequest.capabilities(),
    MmWriteMethod.checksAcknowledge => MmWriteRequest.acknowledge(
      checkId: params['check_id']! as String,
      reason: params['reason']! as String,
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.aliasesSet => MmWriteRequest.aliasesSet(
      studentId: params['student_id']! as String,
      aliases: (params['aliases']! as List).cast<String>(),
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.itemNameSet => MmWriteRequest.itemNameSet(
      itemId: params['item_id']! as String,
      name: params['name']! as String,
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.changesApprove => MmWriteRequest.approve(
      changeIds: (params['change_ids']! as List).cast<String>(),
      reason: params['reason'] as String?,
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.changesHold => MmWriteRequest.hold(
      changeId: params['change_id']! as String,
      reason: params['reason'] as String?,
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.bundleSet => MmWriteRequest.bundleSet(
      bundleId: params['bundle_id']! as String,
      checked: params['checked']! as bool,
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.updateStepDryRun => MmWriteRequest.updateStepDryRun(
      stepNumber: params['step_number']! as int,
      expectedSnapshotId: expected(),
    ),
    MmWriteMethod.releaseBuildDryRun => MmWriteRequest.releaseBuildDryRun(
      expectedSnapshotId: expected(),
    ),
    _ => throw ArgumentError('모르는 method ${request['method']}'),
  };
}

/// 메서드별 응답 decoder(쓰기 표는 읽기 Page 꼴).
Object _decode(String method, Object? response, String? expected) =>
    switch (method) {
      MmWriteMethod.capabilities => parseMmWriteCapabilitiesResponse(response),
      MmWriteMethod.checksAcknowledge => parseMmWriteResponse(
        response,
        MmWriteData.acknowledged,
        allowed: MmUnavailableReason.bPage,
        expectedSnapshotId: expected!,
      ),
      MmWriteMethod.aliasesSet => parseMmWriteResponse(
        response,
        MmWriteData.aliases,
        allowed: MmUnavailableReason.aPage,
        expectedSnapshotId: expected!,
      ),
      MmWriteMethod.itemNameSet => parseMmWriteResponse(
        response,
        MmWriteData.itemName,
        allowed: MmUnavailableReason.aPage,
        expectedSnapshotId: expected!,
      ),
      MmWriteMethod.changesApprove => parseMmWriteResponse(
        response,
        MmWriteData.approved,
        allowed: MmUnavailableReason.bPage,
        expectedSnapshotId: expected!,
      ),
      MmWriteMethod.changesHold => parseMmWriteResponse(
        response,
        MmWriteData.held,
        allowed: MmUnavailableReason.bPage,
        expectedSnapshotId: expected!,
      ),
      MmWriteMethod.bundleSet => parseMmWriteResponse(
        response,
        MmWriteData.bundle,
        allowed: MmUnavailableReason.bPage,
        expectedSnapshotId: expected!,
      ),
      MmWriteMethod.updateStepDryRun => parseMmWriteResponse(
        response,
        MmWriteData.step,
        allowed: MmUnavailableReason.bPage,
        expectedSnapshotId: expected!,
        dryRun: true,
      ),
      MmWriteMethod.releaseBuildDryRun => parseMmWriteResponse(
        response,
        MmWriteData.release,
        allowed: MmUnavailableReason.bPage,
        expectedSnapshotId: expected!,
        dryRun: true,
      ),
      _ => throw ArgumentError('모르는 method $method'),
    };

String? _expectedOf(Map<String, dynamic> item) =>
    ((item['request'] as Map)['params'] as Map)['expected_snapshot_id']
        as String?;

/// 요청 꼴이 builder가 만들 수 있는 모양인가(키 · method · version이 계약 그대로).
bool _representable(Map<String, dynamic> request) {
  if (request.keys.toSet().difference({
        'version',
        'method',
        'params',
      }).isNotEmpty ||
      request['version'] != 1 ||
      !MmWriteMethod.all.contains(request['method'])) {
    return false;
  }
  final method = (request['method'] as String).substring(
    'metadata.manager.'.length,
  );
  final keys =
      (((_defs['request_${method.replaceAll('.', '_')}'] as Map)['properties']
              as Map)['params']
          as Map)['required'];
  final params = (request['params'] as Map).keys.toSet();
  return params.length == (keys as List? ?? const []).length &&
      params.containsAll(keys ?? const []);
}

/// 보낸 요청에 정해 둔 응답을 돌려주는 전송.
class _Transport implements ToolEnvelopeTransport {
  _Transport(this.reply);

  final Object? Function(Map<String, Object?> request) reply;
  final requests = <Map<String, Object?>>[];

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    requests.add(_copy(request));
    return _copy(reply(request));
  }
}

void main() {
  test('정상 20건: 요청은 builder와 바이트가 같고, 응답은 메서드별 strict decoder를 지난다', () {
    expect(_cases, hasLength(20));
    expect({
      for (final item in _cases) item['method'],
    }, MmWriteMethod.all.toSet());
    for (final item in _cases) {
      final request = item['request'] as Map<String, dynamic>;
      expect(
        jsonEncode(_build(request).toJson()),
        jsonEncode(request),
        reason: item['id'] as String,
      );
      _decode(item['method'] as String, item['response'], _expectedOf(item));
    }
  });

  test('정상 응답의 뜻: 쓰기 표 · 영수증 · 바뀐 보기 · 미리보기 계획', () {
    final caps =
        _decode(
              MmWriteMethod.capabilities,
              _case('write_capabilities_proposed')['response'],
              null,
            )
            as MmReadPage<MmWriteCapabilities>;
    final entries = caps.data!.entries;
    expect(
      {
        for (final MapEntry(:key, :value) in entries.entries)
          if (value.enabled) key,
      },
      {
        MmWriteCapability.checksAcknowledge,
        MmWriteCapability.changesReview,
        MmWriteCapability.releaseBundleCheck,
        MmWriteCapability.updateDryRun,
        MmWriteCapability.releaseDryRun,
      },
    );
    expect(
      entries[MmWriteCapability.updateExecute]!.disabledReason,
      '사용자 PC 실행 전용 · 별도 승인',
    );
    expect(
      entries[MmWriteCapability.checksAcknowledge]!.storage.display,
      'developer-tools/metadata-manager/review-records.json',
    );
    expect(
      entries[MmWriteCapability.checksAcknowledge]!.storage.kind,
      MmWriteStorageKind.userFolder,
    );

    final ack = _case('checks_acknowledge');
    final page =
        _decode(ack['method'] as String, ack['response'], _expectedOf(ack))
            as MmWritePage<MmWriteResult<MmReadBOverview>>;
    expect(page.previousSnapshotId, _expectedOf(ack));
    expect(page.snapshotId, isNot(page.previousSnapshotId));
    expect(page.data.receipt.capability, MmWriteCapability.checksAcknowledge);
    expect(page.data.receipt.revision, 1);
    expect(page.data.view.acknowledged.single.$1, 'synthetic_warn');

    final step = _case('update_step_dry_run_blocked');
    final dry =
        _decode(step['method'] as String, step['response'], _expectedOf(step))
            as MmWritePage<MmDryRunStep>;
    expect(dry.snapshotId, dry.previousSnapshotId);
    expect(dry.data.ready, isFalse);
    expect(dry.data.blockedBy, isNotEmpty);
    expect(dry.data.expectedChanges.first.kind, MmDryRunChangeKind.store);

    final release = _case('release_build_dry_run_ready');
    final plan =
        _decode(
              release['method'] as String,
              release['response'],
              _expectedOf(release),
            )
            as MmWritePage<MmDryRunRelease>;
    expect(plan.data.ready, isTrue);
    expect(plan.data.expectedArtifacts, isNotEmpty);
  });

  test('오류 10종은 종류로만 읽는다', () {
    final errors = (_fixtures['errors'] as List).cast<Map<String, dynamic>>();
    expect(errors, hasLength(10));
    for (final error in errors) {
      expect(
        () => _decode(MmWriteMethod.bundleSet, error, 'a' * 64),
        throwsA(
          isA<MmReadRemoteError>().having(
            (e) => e.type.wire,
            'type',
            (error['error'] as Map)['type'],
          ),
        ),
      );
    }
  });

  test('거절 70건: 응답 · 오류는 decoder가 거부, 요청은 builder가 거부하거나 꼴 자체를 만들 수 없다', () {
    final rejects = (_rejects['rejects'] as List).cast<Map<String, dynamic>>();
    expect(rejects, hasLength(70));
    var decoder = 0, builder = 0, unrepresentable = 0;
    for (final reject in rejects) {
      final id = reject['id'] as String;
      final document = reject['document'] as Map<String, dynamic>;
      final base = reject['base_case'] as String?;
      switch (reject['part']) {
        case 'request':
          if (!_representable(document)) {
            unrepresentable += 1;
            continue;
          }
          expect(
            () => _build(document),
            throwsA(anyOf(isA<FormatException>(), isA<TypeError>())),
            reason: id,
          );
          builder += 1;
        default:
          final method = base == null
              ? MmWriteMethod.bundleSet
              : _case(base)['method'] as String;
          final expected = base == null ? 'a' * 64 : _expectedOf(_case(base));
          expect(
            () => _decode(method, document, expected),
            throwsA(isA<FormatException>()),
            reason: id,
          );
          decoder += 1;
      }
    }
    expect(decoder + builder + unrepresentable, 70);
    expect(builder, greaterThanOrEqualTo(15));
    expect(unrepresentable, lessThanOrEqualTo(12));
  });

  test(
    'client가 볼 수 있는 대조: 보낸 snapshot · snapshot 바뀜 · 미리보기 그대로 · 영수증 capability · 중복 사유',
    () {
      final ack = _case('checks_acknowledge');
      final expected = _expectedOf(ack)!;
      Object decodeAck(Map<String, dynamic> response, [String? sent]) =>
          _decode(MmWriteMethod.checksAcknowledge, response, sent ?? expected);
      // 다른 snapshot을 보냈는데 previous가 다르면.
      expect(
        () => decodeAck(_copy(ack['response']), 'c' * 64),
        throwsA(isA<FormatException>()),
      );
      // 쓰기인데 snapshot이 그대로면.
      final same = _copy(ack['response']);
      (same['result'] as Map)['snapshot_id'] = expected;
      expect(() => decodeAck(same), throwsA(isA<FormatException>()));
      // 영수증 capability가 다른 쓰기의 것이면.
      final wrong = _copy(ack['response']);
      (((wrong['result'] as Map)['data'] as Map)['receipt']
              as Map)['capability'] =
          'changes_review';
      expect(() => decodeAck(wrong), throwsA(isA<FormatException>()));
      // 같은 사유 두 번.
      final partial = _case('checks_acknowledge_partial');
      final doubled = _copy(partial['response']);
      (doubled['result'] as Map)['unavailable_reasons'] = [
        'check_history_unavailable',
        'check_history_unavailable',
      ];
      expect(() => decodeAck(doubled), throwsA(isA<FormatException>()));
      // 미리보기인데 snapshot이 바뀌면.
      final step = _case('update_step_dry_run_ready');
      final moved = _copy(step['response']);
      (moved['result'] as Map)['snapshot_id'] = 'd' * 64;
      expect(
        () => _decode(MmWriteMethod.updateStepDryRun, moved, _expectedOf(step)),
        throwsA(isA<FormatException>()),
      );
      // 쓰기 표가 partial · snapshot 없음이면.
      final caps = _case('write_capabilities_proposed');
      final noSnapshot = _copy(caps['response']);
      (noSnapshot['result'] as Map)['snapshot_id'] = null;
      expect(
        () => _decode(MmWriteMethod.capabilities, noSnapshot, null),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('client 응답 대상 대조: 승인 목록 · 보류 대상 · 동봉물 값 · 단계 번호 · 확인한 점검', () async {
    Future<void> rejects(
      String caseId,
      Future<Object?> Function(MetadataReadClient client) call,
    ) async {
      final item = _case(caseId);
      final client = MetadataReadClient(_Transport((_) => item['response']));
      await expectLater(call(client), throwsA(isA<FormatException>()));
    }

    const snapshot =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    await rejects(
      'changes_approve_batch',
      (client) => client.changesApprove(
        changeIds: const ['synthetic_l1_b', 'synthetic_l1_a'],
        reason: null,
        expectedSnapshotId: snapshot,
      ),
    );
    await rejects(
      'changes_hold',
      (client) => client.changesHold(
        changeId: 'synthetic_l1_a',
        reason: null,
        expectedSnapshotId: snapshot,
      ),
    );
    await rejects(
      'release_bundle_set_checked',
      (client) => client.bundleSet(
        bundleId: 'synthetic_a',
        checked: false,
        expectedSnapshotId: snapshot,
      ),
    );
    await rejects(
      'update_step_dry_run_ready',
      (client) =>
          client.updateStepDryRun(stepNumber: 2, expectedSnapshotId: snapshot),
    );
    await rejects(
      'checks_acknowledge',
      (client) => client.checksAcknowledge(
        checkId: 'synthetic_ok',
        reason: '사유',
        expectedSnapshotId: snapshot,
      ),
    );
    // 맞는 대상이면 그대로 지난다(요청 꼴도 fixture와 같다).
    final item = _case('changes_approve_batch');
    final transport = _Transport((_) => item['response']);
    final page = await MetadataReadClient(transport).changesApprove(
      changeIds: const ['synthetic_l1_a', 'synthetic_l1_b'],
      reason: null,
      expectedSnapshotId: snapshot,
    );
    expect(page.data.view.map((change) => change.id), [
      'synthetic_l1_a',
      'synthetic_l1_b',
    ]);
    expect(jsonEncode(transport.requests.single), jsonEncode(item['request']));
  });

  test('builder는 보내기 전에 막는다(한 줄 · 길이 · 중복 · 모양)', () {
    const sha =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final failures = <void Function()>[
      () => MmWriteRequest.acknowledge(
        checkId: 'x',
        reason: '',
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.acknowledge(
        checkId: 'x',
        reason: 'a\nb',
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.acknowledge(
        checkId: 'x',
        reason: 'a',
        expectedSnapshotId: 'A' * 64,
      ),
      () => MmWriteRequest.aliasesSet(
        studentId: 'test_a',
        aliases: const ['가', '가'],
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.aliasesSet(
        studentId: 'test_a',
        aliases: ['가' * 101],
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.approve(
        changeIds: const [],
        reason: null,
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.approve(
        changeIds: [for (var i = 0; i < 201; i++) 'c$i'],
        reason: null,
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.hold(
        changeId: 'with space',
        reason: null,
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.bundleSet(
        bundleId: '',
        checked: true,
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.updateStepDryRun(
        stepNumber: 0,
        expectedSnapshotId: sha,
      ),
      () => MmWriteRequest.itemNameSet(
        itemId: 'gift_b',
        name: '',
        expectedSnapshotId: sha,
      ),
    ];
    for (final failure in failures) {
      expect(failure, throwsA(isA<FormatException>()));
    }
  });

  test('schema 닫힌 enum ↔ 프론트 enum · 메서드 · labels 문구', () {
    expect(_enum('capability_key'), [
      for (final capability in MmWriteCapability.values) capability.wire,
    ]);
    expect(_enum('receipt_capability').toSet(), {
      for (final capability in MmWriteCapability.recording) capability.wire,
    });
    expect(_enum('storage', ['properties', 'kind']), [
      for (final kind in MmWriteStorageKind.values) kind.wire,
    ]);
    expect(_enum('dry_run_change', ['properties', 'kind']), [
      for (final kind in MmDryRunChangeKind.values) kind.wire,
    ]);
    expect(_enum('dry_run_change', ['properties', 'change']), [
      for (final kind in MmDryRunChangeType.values) kind.wire,
    ]);
    expect(_enum('dry_run_artifact', ['properties', 'kind']), [
      for (final kind in MmDryRunArtifactKind.values) kind.wire,
    ]);
    expect(
      _enum('error', ['properties', 'error', 'properties', 'type']).toSet(),
      {for (final type in MmReadErrorType.values) type.wire},
    );
    expect({
      for (final MapEntry(:key, :value) in _defs.entries)
        if (key.startsWith('request_'))
          (((value as Map)['properties'] as Map)['method'] as Map)['const'],
    }, MmWriteMethod.all.toSet());
    expect((_labels['capabilities'] as Map).keys.toList(), [
      for (final capability in MmWriteCapability.values) capability.wire,
    ]);
    expect(_labels['storage_kinds'], {
      for (final kind in MmWriteStorageKind.values) kind.wire: kind.label,
    });
    expect(
      (_labels['disabled_reasons'] as Map)['user_pc_only'],
      '사용자 PC 실행 전용 · 별도 승인',
    );
  });
}
