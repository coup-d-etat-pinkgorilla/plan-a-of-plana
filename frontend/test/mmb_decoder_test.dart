// MMB strict decoder 시험: 커밋된 contracts fixture(48 사례 + 오류 10)를 직접 읽어(복사 0) 통과 사례는 모두 통과하고, 요청은
// fixture 요청과 바이트 단위로 같은 꼴을 만들고, 어긋난 응답(모르는 키 · 빠진 키 · 닫힌 enum 밖 값 · Page 사유 자리의 미리보기
// 전용 사유 · cursor 2049자 · `executable: true` · recipe `scale` 키 · 타입 · null 위치)은 모두 거부한다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_preview_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

final _fixture = _json(
  '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
);

List<Map<String, dynamic>> get _cases => [
  for (final item in _fixture['cases'] as List) item as Map<String, dynamic>,
];

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// 메서드 이름 → 응답 decoder.
MmReadPage<Object?> _parse(String method, Object? message) => switch (method) {
  MmReadMethodB.overview => parseMmReadResponse(
    message,
    MmReadBOverview.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.studentsDetail => parseMmReadResponse(
    message,
    MmReadBStudentDetail.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.studentsGifts => parseMmReadResponse(
    message,
    MmReadBGifts.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.studentsGrowth => parseMmReadResponse(
    message,
    MmReadBGrowth.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.installationsLinks => parseMmReadResponse(
    message,
    MmReadBLinks.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.recognition => parseMmReadResponse(
    message,
    MmReadBRecognition.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.changes => parseMmReadResponse(
    message,
    MmReadBChanges.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.updatePlan => parseMmReadResponse(
    message,
    MmReadBUpdatePlan.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  MmReadMethodB.releasePlan => parseMmReadResponse(
    message,
    MmReadBReleasePlan.fromJson,
    allowed: MmUnavailableReason.bPage,
  ),
  _ => throw StateError('모르는 메서드 $method'),
};

/// fixture 요청을 우리 요청 꼴로 다시 만든다.
Map<String, Object?> _rebuild(Map<String, dynamic> request) {
  final method = request['method'] as String;
  final params = (request['params'] as Map).cast<String, Object?>();
  List<String> ids(String key) => (params[key]! as List).cast<String>();
  return switch (method) {
    MmReadMethodB.overview => const MmReadRequestB.overview().toJson(),
    MmReadMethodB.studentsDetail => MmReadRequestB.studentsDetail(
      params['student_id']! as String,
    ).toJson(),
    MmReadMethodB.studentsGifts => MmReadRequestB.studentsGifts(
      params['student_id']! as String,
    ).toJson(),
    MmReadMethodB.studentsGrowth => MmReadRequestB.studentsGrowth(
      params['student_id']! as String,
    ).toJson(),
    MmReadMethodB.installationsLinks => MmReadRequestB.installationsLinks(
      query: params['query']! as String,
      filterIds: ids('filter_ids'),
      categoryIds: ids('category_ids'),
      cursor: params['cursor'] as String?,
      limit: params['limit']! as int,
    ).toJson(),
    MmReadMethodB.recognition => MmReadRequestB.recognition(
      query: params['query']! as String,
      filterIds: ids('filter_ids'),
      categoryIds: ids('category_ids'),
      cursor: params['cursor'] as String?,
      limit: params['limit']! as int,
      resolution: MmReadResolution.byWire[params['resolution_id']]!,
      previewId: params['preview_id'] as String?,
      snapshotId: params['snapshot_id'] as String?,
    ).toJson(),
    MmReadMethodB.changes => MmReadRequestB.changes(
      query: params['query']! as String,
      filterIds: ids('filter_ids'),
      categoryIds: ids('category_ids'),
      cursor: params['cursor'] as String?,
      limit: params['limit']! as int,
      baseId: params['base_id'] as String?,
    ).toJson(),
    MmReadMethodB.updatePlan => const MmReadRequestB.updatePlan().toJson(),
    MmReadMethodB.releasePlan => const MmReadRequestB.releasePlan().toJson(),
    _ => throw StateError('모르는 메서드 $method'),
  };
}

/// 사례 하나를 찾는다.
Map<String, dynamic> _case(String id) =>
    _copy(_cases.firstWhere((item) => item['id'] == id));

Map<String, dynamic> _data(Map<String, dynamic> item) =>
    (item['response']['result'] as Map<String, dynamic>)['data']
        as Map<String, dynamic>;

/// [mutate]로 바꾼 응답이 거부되는가.
void _expectRejected(String caseId, void Function(Map<String, dynamic>) edit) {
  final item = _case(caseId);
  edit(item);
  final method = item['request']['method'] as String;
  expect(
    () => _parse(method, item['response']),
    throwsA(isA<FormatException>()),
    reason: caseId,
  );
}

void main() {
  test('fixture: 48 사례 · 9 메서드 · 사유 14종이 모두 있다(복사 아님, contracts 직접)', () {
    expect(_cases, hasLength(48));
    expect({
      for (final item in _cases) item['request']['method'],
    }, MmReadMethodB.all.toSet());
    final reasons = {
      for (final item in _cases)
        ...((item['response']['result'] as Map)['unavailable_reasons'] as List),
    };
    // B 14종(A 10 뒤 · MTW 생성 검수 3종 앞).
    for (final reason in MmUnavailableReason.values.skip(10).take(14)) {
      if (reason == MmUnavailableReason.templatePreviewUnavailable) continue;
      expect(reasons, contains(reason.wire));
    }
  });

  test('통과 사례 48개가 모두 통과하고, 요청은 fixture 요청과 같은 꼴이다', () {
    for (final item in _cases) {
      final method = item['request']['method'] as String;
      final page = _parse(method, item['response']);
      expect(
        page.availability.wire,
        (item['response']['result'] as Map)['availability'],
        reason: item['id'] as String,
      );
      expect(
        jsonEncode(_rebuild(item['request'] as Map<String, dynamic>)),
        jsonEncode(item['request']),
        reason: item['id'] as String,
      );
    }
  });

  test('오류 응답 10종은 error.type으로만 나뉜다', () {
    for (final error in _fixture['errors'] as List) {
      final type = (error as Map)['error']['type'] as String;
      expect(
        () => _parse(MmReadMethodB.overview, error),
        throwsA(
          isA<MmReadRemoteError>().having((e) => e.type.wire, 'type', type),
        ),
      );
    }
  });

  test(
    'read-b revision 3: schema b_page_reason · b_change.kind와 Dart가 같다(MMC D1b, contracts 직접)',
    () {
      final defs =
          _json(
                '../contracts/developer-tools-metadata-read-b-v1.schema.json',
              )[r'$defs']
              as Map<String, dynamic>;
      final pageReasons = {
        for (final value in defs['b_page_reason']['enum'] as List) '$value',
      };
      expect({
        for (final reason in MmUnavailableReason.bPage) reason.wire,
      }, pageReasons);
      final kinds = {
        for (final value
            in defs['b_change']['properties']['kind']['enum'] as List)
          '$value',
      };
      expect({for (final kind in MmReadChangeKind.values) kind.wire}, kinds);
      for (final kind in MmReadChangeKind.values) {
        expect(MmChangeKind.values.byName(kind.name).name, kind.name);
      }
      expect(MmChangeKind.mock, isNot(contains(MmChangeKind.item)));
      // ⑥ 후보 투영 6종은 열거 끝 6개이고, 화면 분류(MmChangeKind)도 item을 안다(실제 응답에서 이름 대응이 멈추지 않는다).
      expect(
        [for (final reason in MmUnavailableReason.values.skip(27)) reason.wire],
        [
          'candidate_versions_ambiguous',
          'candidates_unavailable',
          'gift_source_not_extracted',
          'identity_invalid',
          'item_table_not_extracted',
          'rule_parity_failed',
        ],
      );
      for (final reason in MmUnavailableReason.values.skip(27)) {
        expect(reason.text, isNotEmpty, reason: reason.wire);
      }
    },
  );

  test('사유 33종: A 10 + B 14 + 생성 3 + ⑥ 후보 6, 한국어 문구는 XB 표 그대로 · B Page는 29종', () {
    // XB 사유 표(`debug/xb_mmb_read_20261112/unavailable-reasons-ko.json`, git 밖, SHA-256
    // 82ab5245ffdc2f7eaf26e8702b13b0f3b8501c8197d8dc23bedb90cfe50c341f)를 줄끝만 CRLF → LF로 바꿔 옮긴 fixture다
    // (키 순서 · 문구는 같다).
    // 백엔드 · contracts에는 이 한국어 문구 원천이 없어서, HEAD만 푼 checkout에서도 읽히도록 테스트 쪽에 둔다.
    final table = _json('test/fixtures/mm_unavailable_reasons_ko.json');
    expect(MmUnavailableReason.values, hasLength(33));
    expect(MmUnavailableReason.aPage, hasLength(10));
    expect(MmUnavailableReason.bPage, hasLength(29));
    expect(MmUnavailableReason.generationPage, hasLength(3));
    expect(
      MmUnavailableReason.bPage,
      isNot(contains(MmUnavailableReason.templatePreviewUnavailable)),
    );
    expect(
      MmUnavailableReason.bPage.intersection(
        MmUnavailableReason.generationPage,
      ),
      isEmpty,
    );
    final b = MmUnavailableReason.values.skip(10).take(14).toList();
    expect({for (final reason in b) reason.wire}, table.keys.toSet());
    for (final reason in b) {
      expect(reason.text, table[reason.wire], reason: reason.wire);
    }
  });

  test('선물 4단은 고정 순서 · 성장 칸 3상태 · 해상도 이름은 ID로 잇는다', () {
    final gifts =
        _parse(
              MmReadMethodB.studentsGifts,
              _case('gifts_unclassified')['response'],
            ).data!
            as MmReadBGifts;
    expect([for (final tier in gifts.tiers) tier.id], MmReadGiftTierId.values);
    expect(gifts.unclassified, hasLength(1));
    expect(gifts.sharedWith, isNull);
    expect(gifts.manualCount, isNull);

    // 순서를 뒤집어 보내도 고정 순서로 읽는다.
    final reversed = _case('gifts_unclassified');
    final tiers = _data(reversed)['tiers'] as List;
    _data(reversed)['tiers'] = tiers.reversed.toList();
    final again =
        _parse(MmReadMethodB.studentsGifts, reversed['response']).data!
            as MmReadBGifts;
    expect([for (final tier in again.tiers) tier.id], MmReadGiftTierId.values);

    final recognition =
        _parse(
              MmReadMethodB.recognition,
              _case('recognition_get')['response'],
            ).data!
            as MmReadBRecognition;
    expect(recognition.resolutionLabels[MmReadResolution.r1920], '1920 × 1080');
  });

  group('거부', () {
    test('모르는 키 · 빠진 키(Page · data · 안쪽 꼴)', () {
      _expectRejected('overview_get', (item) => _data(item)['extra'] = 1);
      _expectRejected('overview_get', (item) => _data(item).remove('runs'));
      _expectRejected(
        'recognition_get',
        (item) => (_data(item)['templates'] as List).first['extra'] = null,
      );
      _expectRejected(
        'students_gifts_get',
        (item) => _data(item).remove('unclassified'),
      );
      _expectRejected(
        'update_plan_get',
        (item) => (item['response']['result'] as Map)['extra'] = true,
      );
    });

    test(
      '닫힌 enum 밖 값: 새 사유 · resolution ID · cell 상태 · step state · status.kind',
      () {
        _expectRejected(
          'reason_gift_tier_unverified',
          (item) => (item['response']['result'] as Map)['unavailable_reasons'] =
              ['new_reason'],
        );
        _expectRejected(
          'recognition_get',
          (item) => (_data(item)['templates'] as List).first['resolution_id'] =
              'synthetic_a',
        );
        _expectRejected(
          'recognition_get',
          (item) => _data(item)['resolutions'] = ['1280x720', '800x600'],
        );
        _expectRejected('students_growth_get', (item) {
          final table =
              ((_data(item)['categories'] as List).first['tables'] as List)
                      .first
                  as Map;
          (table['rows'] as List).first['credit'] = {
            'state': 'blank',
            'value': null,
          };
        });
        _expectRejected(
          'update_plan_get',
          (item) => (_data(item)['steps'] as List).first['state'] = 'skipped',
        );
        _expectRejected(
          'overview_get',
          (item) =>
              (item['response']['result'] as Map)['availability'] = 'gone',
        );
        _expectRejected(
          'students_gifts_get',
          (item) => (_data(item)['tiers'] as List).first['label'] = '아주 좋아함',
        );
      },
    );

    test('Page 사유 자리의 template_preview_unavailable', () {
      _expectRejected(
        'reason_recognition_assets_unavailable',
        (item) => (item['response']['result'] as Map)['unavailable_reasons'] = [
          'template_preview_unavailable',
        ],
      );
      _expectRejected(
        'recognition_get_unavailable',
        (item) => (item['response']['result'] as Map)['unavailable_reasons'] = [
          'template_preview_unavailable',
        ],
      );
    });

    test('A Page는 B 사유를 받지 않는다(A 계약 그대로)', () {
      final message = {
        'version': 1,
        'ok': true,
        'result': {
          'schema_version': 1,
          'availability': 'unavailable',
          'snapshot_id': null,
          'state_revision': null,
          'data': null,
          'unavailable_reasons': ['gift_model_unavailable'],
        },
      };
      expect(
        () => parseMmReadResponse(message, MmReadSources.fromJson),
        throwsA(isA<FormatException>()),
      );
    });

    test('cursor 2049자(응답 · 요청)', () {
      final long = 'c' * 2049;
      for (final id in [
        'installations_links_get',
        'recognition_get',
        'changes_get',
      ]) {
        _expectRejected(id, (item) => _data(item)['next_cursor'] = long);
      }
      expect(
        () => MmReadRequestB.installationsLinks(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: long,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MmReadRequestB.recognition(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: long,
          resolution: MmReadResolution.r1920,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MmReadRequestB.changes(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: long,
          baseId: null,
        ),
        throwsA(isA<FormatException>()),
      );
      // 2048자는 받는다.
      final ok = _case('changes_get');
      _data(ok)['next_cursor'] = 'c' * 2048;
      expect(
        (_parse(MmReadMethodB.changes, ok['response']).data! as MmReadBChanges)
            .nextCursor,
        hasLength(2048),
      );
    });

    test('executable: true · recipe scale 키 · 쓰기 capability 자리 없음', () {
      _expectRejected(
        'update_plan_get',
        (item) => (_data(item)['steps'] as List).first['executable'] = true,
      );
      _expectRejected('recognition_get', (item) {
        final recipe =
            (_data(item)['templates'] as List).first['recipe'] as Map;
        recipe['scale'] = 1.0;
      });
      _expectRejected('recognition_get', (item) {
        final recipe =
            (_data(item)['templates'] as List).first['recipe'] as Map;
        recipe['scale'] = recipe.remove('icon_scale');
      });
      _expectRejected(
        'installations_links_get',
        (item) => _data(item)['capabilities'] = {'enabled': true},
      );
    });

    test('타입 · null 위치 · 범위', () {
      _expectRejected('overview_get', (item) => _data(item)['runs'] = null);
      _expectRejected('update_plan_get', (item) => _data(item)['title'] = null);
      _expectRejected(
        'update_plan_get',
        (item) => (_data(item)['steps'] as List).first['number'] = '1',
      );
      _expectRejected(
        'release_plan_get',
        (item) => _data(item)['note_lines'] = [1],
      );
      _expectRejected('students_growth_get', (item) {
        final table =
            ((_data(item)['categories'] as List).first['tables'] as List).first
                as Map;
        (table['rows'] as List).first['credit'] = {
          'state': 'value',
          'value': -1,
        };
      });
      _expectRejected('students_growth_get', (item) {
        final table =
            ((_data(item)['categories'] as List).first['tables'] as List).first
                as Map;
        (table['rows'] as List).first['credit'] = {
          'state': 'missing',
          'value': 0,
        };
      });
      _expectRejected(
        'students_growth_get',
        (item) => (_data(item)['categories'] as List).first['id'] = 'skills',
      );
    });

    test('미리보기: 사유 조합 · 전용 사유 밖 · 그림 있는데 사유', () {
      _expectRejected('preview_failed_list_available', (item) {
        final preview = _data(item)['preview'] as Map;
        preview['unavailable_reasons'] = <String>[];
      });
      _expectRejected('preview_failed_list_available', (item) {
        final preview = _data(item)['preview'] as Map;
        preview['unavailable_reasons'] = ['verification_incomplete'];
      });
      _expectRejected('recognition_preview_synthetic_pixel', (item) {
        final preview = _data(item)['preview'] as Map;
        preview['unavailable_reasons'] = ['template_preview_unavailable'];
      });
      _expectRejected('recognition_preview_synthetic_pixel', (item) {
        final image = (_data(item)['preview'] as Map)['image'] as Map;
        image['mime'] = 'image/jpeg';
      });
      _expectRejected('recognition_preview_synthetic_pixel', (item) {
        final image = (_data(item)['preview'] as Map)['image'] as Map;
        image['data'] = 'not base64!';
      });
      _expectRejected('recognition_preview_synthetic_pixel', (item) {
        final image = (_data(item)['preview'] as Map)['image'] as Map;
        image['dimensions'] = {'width': 4096, 'height': 1};
      });
    });

    test('해상도 이름 ID 집합 · 배열 한도', () {
      _expectRejected(
        'recognition_get',
        (item) => (_data(item)['resolution_labels'] as List).removeLast(),
      );
      _expectRejected('recognition_get', (item) {
        final labels = _data(item)['resolution_labels'] as List;
        labels.first['label'] = 'x' * 33;
      });
      _expectRejected('recognition_get', (item) {
        final gaps = _data(item)['gaps'] as List;
        _data(item)['gaps'] = [
          for (var index = 0; index < 201; index++)
            gaps.isEmpty ? {} : gaps.first,
        ];
      });
    });

    test('요청: preview_id에는 snapshot 필요 · 모양이 다른 id', () {
      expect(
        () => MmReadRequestB.recognition(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: null,
          resolution: MmReadResolution.r1920,
          previewId: 'tpl_a',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MmReadRequestB.recognition(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: null,
          resolution: MmReadResolution.r1920,
          previewId: 'a/b',
          snapshotId: 'a' * 64,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MmReadRequestB.studentsGifts('Bad-Id'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MmReadRequestB.changes(
          query: 'x' * 201,
          filterIds: const [],
          categoryIds: const [],
          cursor: null,
          baseId: null,
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
