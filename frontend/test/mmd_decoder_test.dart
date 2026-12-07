// MMC D1b 감지 · 후보 strict decoder 시험: 커밋된 contracts 4파일(`contracts/developer-tools-metadata-detect-v1.*`)을 직접 읽는다
// (복사 0).
// - 정상 26(감지 14 — R-50 stage 5 포함 · 후보 12 — R-39 예전 학생 1 포함)은 통과하고, 요청은 fixture 요청과 바이트 단위로 같은 꼴이다. 오류 4는 error.type으로만 나뉜다.
// - 거절 34는 모두 거절한다(요청 4는 우리 요청 꼴로 만들 수 없고, 응답 30은 decoder가 거절한다 — R-50 stage 2 포함).
// - schema의 닫힌 enum과 프론트 enum이 같고, labels.json 17표 한국어 문구가 프론트에 고정된 것과 같다.
// - schema보다 한 걸음 더(CF 2026-11-23 ⑤(a) · 2026-11-24 학생 id 회신): 후보 id 꼴 · 겹침, 제외 counts 순서 · sample 사유,
//   counts.item_excluded 합, 분류 facet, 감지 파일 이름 겹침을 거절한다. 학생 후보는 승인할 수 없다(⑥ 보기 전용).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:flutter_test/flutter_test.dart';

Object? _decode(String path) => jsonDecode(File(path).readAsStringSync());

const _base = '../contracts/developer-tools-metadata-detect-v1';

final _fixtures = _decode('$_base.fixtures.json')! as Map<String, dynamic>;
final _rejects =
    _decode('$_base.reject.fixtures.json')! as Map<String, dynamic>;
final _labels = _decode('$_base.labels.json')! as Map<String, dynamic>;
final _schema = _decode('$_base.schema.json')! as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

List<Map<String, dynamic>> get _cases => [
  for (final item in _fixtures['cases'] as List) item as Map<String, dynamic>,
];

Map<String, dynamic> _case(String id) =>
    _copy(_cases.firstWhere((item) => item['id'] == id));

Map<String, dynamic> _def(String name) =>
    (_schema[r'$defs'] as Map<String, dynamic>)[name] as Map<String, dynamic>;

Set<String> _enum(Object? node) => {
  for (final value in node! as List) '$value',
};

Matcher get _rejected => throwsA(isA<MmReadFormatException>());

/// 메서드 이름 → 응답 decoder.
MmDetectPage<Object?, Enum> _parse(String method, Object? message) =>
    switch (method) {
      MmReadMethodDetect.detect => parseMmDetectResponse(message),
      MmReadMethodDetect.candidates => parseMmCandidatesResponse(message),
      _ => throw StateError('모르는 메서드 $method'),
    };

/// fixture 요청을 우리 요청 꼴로 다시 만든다(어긋나면 [MmReadFormatException]).
Map<String, Object?> _rebuild(Map<String, dynamic> request) {
  final params = (request['params'] as Map).cast<String, Object?>();
  return switch (request['method']) {
    MmReadMethodDetect.detect => MmReadRequestDetect.detect(
      MmDetectMode.byWire[params['mode']] ??
          (throw const MmReadFormatException('params.mode')),
    ).toJson(),
    MmReadMethodDetect.candidates => MmReadRequestDetect.candidates(
      toVersionId: params['to_version_id'] as String?,
      kinds: [
        for (final id in params['kind_ids']! as List)
          MmCandidateKind.byWire[id] ??
              (throw const MmReadFormatException('params.kind_ids')),
      ],
      query: params['query']! as String,
      cursor: params['cursor'] as String?,
      limit: params['limit']! as int,
      snapshotId: params['snapshot_id'] as String?,
    ).toJson(),
    _ => throw StateError('모르는 메서드 ${request['method']}'),
  };
}

/// 요청 문서를 우리 요청 꼴로 똑같이 만들 수 있는가.
bool _buildable(Map<String, dynamic> request) {
  try {
    return jsonEncode(_rebuild(request)) == jsonEncode(request);
  } on MmReadFormatException {
    return false;
  }
}

Map<String, dynamic> _data(Map<String, dynamic> item) =>
    (item['response']['result'] as Map<String, dynamic>)['data']
        as Map<String, dynamic>;

/// [edit]로 바꾼 응답이 거절되는가.
void _expectRejected(String caseId, void Function(Map<String, dynamic>) edit) {
  final item = _case(caseId);
  edit(item);
  expect(
    () => _parse(item['method'] as String, item['response']),
    _rejected,
    reason: caseId,
  );
}

void main() {
  test(
    'fixture: 정상 26 · 오류 4 · 거절 34 · labels 17표를 contracts에서 직접 읽는다(복사 0)',
    () {
      expect(_cases, hasLength(26));
      expect(_fixtures['errors'] as List, hasLength(4));
      expect(_rejects['rejects'] as List, hasLength(34));
      expect({
        for (final item in _cases) item['method'],
      }, MmReadMethodDetect.all.toSet());
      expect(_labels.keys.toSet(), {
        'verdict',
        'mode',
        'file_state',
        'root_source',
        'detect_reason',
        'stage',
        'stage_unknown',
        'key_file',
        'stage_note',
        'candidates_reason',
        'kind',
        'level',
        'owner',
        'exclusion',
        'item_exclusion',
        'verification',
        'category',
      });
    },
  );

  test('정상 26: 응답은 모두 통과 · 요청은 fixture 요청과 같은 꼴', () {
    for (final item in _cases) {
      final id = item['id'] as String;
      final request = item['request'] as Map<String, dynamic>;
      expect(jsonEncode(_rebuild(request)), jsonEncode(request), reason: id);
      final page = _parse(item['method'] as String, item['response']);
      final result = item['response']['result'] as Map<String, dynamic>;
      expect(page.availability.wire, result['availability'], reason: id);
      expect(page.snapshotId, result['snapshot_id'], reason: id);
      expect(
        [for (final reason in page.reasons) (reason as dynamic).wire],
        result['unavailable_reasons'],
        reason: id,
      );
      expect(page.data == null, result['data'] == null, reason: id);
    }
  });

  test('오류 4종은 error.type으로만 나뉜다', () {
    for (final error in _fixtures['errors'] as List) {
      final type = (error as Map)['error']['type'] as String;
      for (final method in MmReadMethodDetect.all) {
        expect(
          () => _parse(method, error),
          throwsA(
            isA<MmReadRemoteError>().having((e) => e.type.wire, 'type', type),
          ),
        );
      }
    }
  });

  test('거절 34: 요청은 만들 수 없고 응답은 decoder가 거절한다', () {
    final methods = {
      for (final item in _cases) item['id'] as String: item['method'] as String,
    };
    for (final reject in (_rejects['rejects'] as List).cast<Map>()) {
      final id = reject['id'] as String;
      final document = _copy(reject['document']);
      if (reject['part'] == 'request') {
        expect(_buildable(document), isFalse, reason: id);
      } else {
        expect(
          () => _parse(methods[reject['base_case']]!, document),
          _rejected,
          reason: id,
        );
      }
    }
  });

  test('schema 닫힌 enum = 프론트 enum', () {
    Set<String> wires(Iterable<dynamic> values) => {
      for (final value in values) value.wire as String,
    };
    expect(wires(MmDetectReason.values), _enum(_def('detect_reason')['enum']));
    expect(
      wires(MmCandidatesReason.values),
      _enum(_def('candidates_reason')['enum']),
    );
    final file = _def('detect_file')['properties'] as Map<String, dynamic>;
    expect(wires(MmDetectFileName.values), _enum(file['name']['enum']));
    expect(wires(MmDetectFileState.values), _enum(file['state']['enum']));
    final detect = _def('data_update_detect')['properties'] as Map;
    expect(wires(MmDetectMode.values), _enum(detect['mode']['enum']));
    expect(wires(MmDetectVerdict.values), _enum(detect['verdict']['enum']));
    expect(
      wires(MmDetectRootSource.values),
      _enum(detect['root_source']['enum']),
    );
    final stage = _def('detect_stage')['properties'] as Map;
    expect(wires(MmDetectStageId.values), _enum(stage['id']['enum']));
    expect(
      wires(MmDetectKeyFile.values),
      _enum((stage['key_file']['anyOf'] as List).first['enum']),
    );
    final candidate = _def('candidate')['properties'] as Map;
    expect(wires(MmCandidateKind.values), _enum(candidate['kind']['enum']));
    expect(wires(MmCandidateLevel.values), _enum(candidate['level']['enum']));
    expect(
      wires(MmCandidateCategory.values),
      _enum((candidate['category']['anyOf'] as List).first['enum']),
    );
    expect(
      wires(MmCandidateOwner.values),
      _enum(_def('empty_fact')['properties']['owner']['enum']),
    );
    expect(
      [for (final value in MmCandidateExclusion.values) value.wire],
      _def('exclusion')['enum'],
      reason: 'enum 순서 = counts 순서',
    );
    expect(
      [for (final value in MmCandidateItemExclusion.values) value.wire],
      _def('item_exclusion')['enum'],
      reason: 'enum 순서 = counts 순서',
    );
    final from =
        (_def('item_source')['properties']['from']['anyOf'] as List).first
            as Map;
    expect(
      wires(MmCandidateVerification.values),
      _enum(from['properties']['verification']['enum']),
    );
    expect(
      wires(MmCandidateRuleFilter.values),
      _enum(_def('rule')['properties']['filters']['items']['enum']),
    );
    expect(
      wires(MmReadErrorType.values),
      _enum(_def('error')['properties']['error']['properties']['type']['enum']),
    );
  });

  test('labels 17표 한국어 문구 = 프론트 고정 문구', () {
    void same(String table, Iterable<dynamic> values, {bool text = false}) {
      final labels = (_labels[table] as Map).cast<String, String>();
      expect(
        {
          for (final value in values)
            value.wire as String: (text ? value.text : value.label) as String,
        },
        labels,
        reason: table,
      );
    }

    same('verdict', MmDetectVerdict.values);
    same('mode', MmDetectMode.values);
    same('file_state', MmDetectFileState.values);
    same('root_source', MmDetectRootSource.values);
    same('detect_reason', MmDetectReason.values, text: true);
    same('stage', MmDetectStageId.values, text: true);
    same('key_file', MmDetectKeyFile.values);
    expect((_labels['stage_unknown'] as Map).cast<String, String>(), {
      'quick': MmDetectStageUnknown.quick,
      'full': MmDetectStageUnknown.full,
    });
    expect((_labels['stage_note'] as Map).cast<String, String>(), {
      'key_unverified': mmDetectKeyUnverifiedNote,
    });
    same('candidates_reason', MmCandidatesReason.values, text: true);
    same('kind', MmCandidateKind.values);
    same('level', MmCandidateLevel.values);
    same('owner', MmCandidateOwner.values);
    same('exclusion', MmCandidateExclusion.values);
    same('item_exclusion', MmCandidateItemExclusion.values);
    same('verification', MmCandidateVerification.values);
    same('category', MmCandidateCategory.values);
  });

  test('R-50 stage: 감지 예시 14개의 stage를 7칸 그대로 읽는다 · quick은 늘 null', () {
    var withStage = 0;
    for (final item in _cases) {
      if (item['method'] != MmReadMethodDetect.detect) continue;
      final id = item['id'] as String;
      final page = parseMmDetectResponse(item['response']);
      final raw = (item['response']['result'] as Map)['data'] as Map?;
      final data = page.data;
      if (raw == null) {
        expect(data, isNull, reason: id);
        continue;
      }
      final wire = raw['stage'] as Map?;
      final stage = data!.stage;
      if (data.mode == MmDetectMode.quick) {
        expect(stage, isNull, reason: id);
      }
      if (wire == null) {
        expect(stage, isNull, reason: id);
        continue;
      }
      withStage += 1;
      expect(stage!.id.wire, wire['id'], reason: id);
      expect(stage.tablesOf, wire['tables_of'], reason: id);
      expect(stage.tablesLoaded, wire['tables_loaded'], reason: id);
      expect(stage.keyFile?.wire, wire['key_file'], reason: id);
      expect(stage.keyUnverified, wire['key_unverified'], reason: id);
      expect(stage.keyCheckedAt, wire['key_checked_at'], reason: id);
      expect(stage.tablesWrittenAt, wire['tables_written_at'], reason: id);
    }
    expect(withStage, 6, reason: '상태 5가지 + 갱신 내용 1');
    expect(
      parseMmDetectResponse(
        _case('detect_stage_key_check_needed')['response'],
      ).data!.stage!.keyFile,
      MmDetectKeyFile.older,
    );
  });

  test('R-50 stage 거절: quick인데 stage · 닫힌 목록 밖 id · 칸 빠짐 · 시각 꼴', () {
    _expectRejected('detect_stage_detectable', (item) {
      ((item['response']['result'] as Map)['data'] as Map).remove('stage');
    });
    _expectRejected('detect_stage_detectable', (item) {
      (((item['response']['result'] as Map)['data'] as Map)['stage'] as Map)
          .remove('tables_loaded');
    });
    _expectRejected('detect_stage_key_check_needed', (item) {
      (((item['response']['result'] as Map)['data'] as Map)['stage']
              as Map)['key_checked_at'] =
          '2026-12-03 01:02:03';
    });
    _expectRejected('detect_stage_key_check_needed', (item) {
      (((item['response']['result'] as Map)['data'] as Map)['stage']
              as Map)['key_file'] =
          'missing';
    });
  });

  test('정상 후보: 학생은 보기 전용 · 아이템만 승인 대상 · 검증 수준을 담는다', () {
    final page = parseMmCandidatesResponse(_case('candidates_new')['response']);
    final data = page.data!;
    expect(data.from.verification, MmCandidateVerification.lock);
    expect(data.to!.verification, MmCandidateVerification.storeInternal);
    expect(data.candidates, isNotEmpty);
    for (final candidate in data.candidates) {
      expect(
        candidate.approvable,
        candidate.kind == MmCandidateKind.item,
        reason: candidate.candidateId,
      );
    }
    expect(data.itemExcluded!.total, data.counts!.itemExcluded);
    expect(
      data.itemSource!.to!.verification,
      MmCandidateVerification.storeInternal,
    );
    final empty = parseMmCandidatesResponse(
      _case('candidates_items_nothing_excluded')['response'],
    ).data!;
    expect(empty.itemExcluded!.counts, isEmpty);
    expect(empty.itemExcluded!.sample, isEmpty);
    expect(empty.counts!.itemExcluded, 0);
  });

  test(
    'R-39 catalog_gap_only: to null · 예전 학생 행 · no_new_version 곁 · 학생은 보기 전용',
    () {
      final page = parseMmCandidatesResponse(
        _case('candidates_old_students')['response'],
      );
      expect(page.availability, MmReadAvailability.partial);
      expect(page.reasons, [
        MmCandidatesReason.catalogGapOnly,
        MmCandidatesReason.noNewVersion,
      ]);
      final data = page.data!;
      expect(data.to, isNull);
      expect(data.counts, isNull);
      expect(data.rule, isNull);
      expect(data.total, greaterThanOrEqualTo(1));
      expect(data.candidates, isNotEmpty);
      for (final candidate in data.candidates) {
        expect(candidate.kind, MmCandidateKind.student);
        expect(candidate.approvable, isFalse);
      }
      // fixture 밖 거절: 사유 없이 행만(전 규칙 그대로) · unavailable에 catalog_gap_only.
      _expectRejected('candidates_old_students', (item) {
        (item['response']['result'] as Map)['unavailable_reasons'] = [
          'no_new_version',
        ];
      });
      _expectRejected('candidates_old_students', (item) {
        final result = item['response']['result'] as Map;
        result['availability'] = 'unavailable';
        result['data'] = null;
      });
      // no_new_version Page(0행)는 그대로 통과한다.
      final empty = parseMmCandidatesResponse(
        _case('candidates_no_new_version')['response'],
      );
      expect(empty.data!.to, isNull);
      expect(empty.data!.candidates, isEmpty);
      expect(empty.reasons, isNot(contains(MmCandidatesReason.catalogGapOnly)));
    },
  );

  test('schema보다 한 걸음 더: 후보 id · 제외 counts · 합 · facet · 파일 이름', () {
    Map<String, dynamic> first(Map<String, dynamic> item) =>
        (_data(item)['candidates'] as List).first as Map<String, dynamic>;

    // 학생 후보 id는 character_id와 같은 수(원본 행도 같다).
    _expectRejected('candidates_new', (item) {
      first(item)['candidate_id'] = 'cand.student.99999';
    });
    _expectRejected('candidates_new', (item) {
      first(item)['source_row_id'] = 1;
    });
    // 아이템 후보 id는 cand.item.<category>.<source_row_id>.
    _expectRejected('candidates_items_only', (item) {
      first(item)['candidate_id'] = 'cand.item.present.3';
    });
    _expectRejected('candidates_items_only', (item) {
      first(item)['source_row_id'] = 4;
    });
    // 후보 id 겹침.
    _expectRejected('candidates_items_only', (item) {
      final rows = _data(item)['candidates'] as List;
      rows[1] = _copy(rows[0]);
    });
    // 제외 counts: 순서 · 겹침.
    _expectRejected('candidates_new', (item) {
      final counts = _data(item)['excluded']['counts'] as List;
      final swap = counts[0];
      counts[0] = counts[1];
      counts[1] = swap;
    });
    _expectRejected('candidates_new', (item) {
      final counts = _data(item)['item_excluded']['counts'] as List;
      counts[1] = _copy(counts[0]);
    });
    // sample 사유는 counts에 있는 사유.
    _expectRejected('candidates_new', (item) {
      final excluded = _data(item)['item_excluded'] as Map;
      (excluded['counts'] as List).removeWhere(
        (row) => row['reason'] == 'in_catalog',
      );
      final counts = _data(item)['counts'] as Map;
      counts['item_excluded'] = (counts['item_excluded'] as int) - 1;
    });
    _expectRejected('candidates_new', (item) {
      final excluded = _data(item)['excluded'] as Map;
      (excluded['counts'] as List).removeWhere((row) => row['reason'] == 'npc');
    });
    // counts.item_excluded = item_excluded.counts 합.
    _expectRejected('candidates_new', (item) {
      (_data(item)['counts'] as Map)['item_excluded'] = 9;
    });
    _expectRejected('candidates_item_table_missing', (item) {
      (_data(item)['counts'] as Map)['item_excluded'] = 1;
    });
    // 분류 facet은 student · item 한 번씩.
    _expectRejected('candidates_new', (item) {
      ((_data(item)['categories'] as List)[1] as Map)['id'] = 'student';
    });
    _expectRejected('candidates_new', (item) {
      ((_data(item)['categories'] as List)[1] as Map)['id'] = 'gift';
    });
    // 감지 파일 이름 겹침.
    _expectRejected('detect_full_updated_content', (item) {
      final files = _data(item)['files'] as List;
      files[1] = _copy(files[0]);
    });
    // proposed_student_id가 null이 아니면 Page 전체를 거절한다.
    _expectRejected('candidates_new', (item) {
      first(item)['proposed_student_id'] = 'new_student';
    });
  });

  test('fixture 밖 거절: 모르는 키 · 사유 겹침 · state_revision · 요청 limit · cursor', () {
    _expectRejected('detect_full_same', (item) {
      _data(item)['extra'] = 1;
    });
    _expectRejected('detect_hash_time_limit', (item) {
      final result = item['response']['result'] as Map;
      result['unavailable_reasons'] = ['hash_time_limit', 'hash_time_limit'];
    });
    _expectRejected('detect_full_same', (item) {
      (item['response']['result'] as Map)['state_revision'] = 1;
    });
    // 감지 사유와 후보 사유는 섞지 않는다.
    _expectRejected('detect_hash_time_limit', (item) {
      (item['response']['result'] as Map)['unavailable_reasons'] = [
        'no_new_version',
      ];
    });
    // read-b ⑥ 투영 사유(candidates_unavailable)는 후보 Page 사유가 아니다.
    _expectRejected('candidates_ambiguous', (item) {
      (item['response']['result'] as Map)['unavailable_reasons'] = [
        'candidates_unavailable',
      ];
    });
    expect(
      () => MmReadRequestDetect.candidates(
        toVersionId: null,
        kinds: const [],
        query: '',
        cursor: null,
        limit: 201,
        snapshotId: null,
      ),
      _rejected,
    );
    expect(
      () => MmReadRequestDetect.candidates(
        toVersionId: null,
        kinds: const [],
        query: '',
        cursor: '',
        limit: 50,
        snapshotId: 'a' * 64,
      ),
      _rejected,
    );
    expect(
      () => MmReadRequestDetect.candidates(
        toVersionId: null,
        kinds: const [MmCandidateKind.item, MmCandidateKind.item],
        query: '',
        cursor: null,
        limit: 50,
        snapshotId: null,
      ),
      _rejected,
    );
  });
}
