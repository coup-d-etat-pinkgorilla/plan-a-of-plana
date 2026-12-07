// MMA 읽기 9 메서드 strict decoder 시험(XB MM A `contracts/developer-tools-metadata-read-v1.schema.json`, 커밋 `1b1040138`).
// 커밋된 `contracts/fixtures/developer_tools_metadata_read_v1.json`을 직접 읽어(복사 0) 9 메서드 요청 · 응답과 오류 예시를 통과시키고,
// 모르는 키 · 빠진 키 · 타입 · null 위치 · 열린 enum 값 · `enabled:true` capability · version bool · availability 규칙 위반을 거부한다.
// `status.code` · facet `id`는 열린 문자열이라 새 값도 받는다. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture() =>
    jsonDecode(
          File(
            '../contracts/fixtures/developer_tools_metadata_read_v1.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

/// JSON 깊은 복사(시험마다 고쳐 쓴다).
Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// method → data 해석기.
final Map<String, Object? Function(Object? raw, String path)> _parsers = {
  MmReadMethod.capabilities: MmReadCapabilities.fromJson,
  MmReadMethod.status: MmReadStatusData.fromJson,
  MmReadMethod.studentsList: MmReadStudentList.fromJson,
  MmReadMethod.studentsBasicGet: MmReadStudentBasic.fromJson,
  MmReadMethod.studentsFormsGet: MmReadStudentForms.fromJson,
  MmReadMethod.studentsAliasesGet: MmReadStudentAliases.fromJson,
  MmReadMethod.studentsAliasesIndex: MmReadAliasIndex.fromJson,
  MmReadMethod.itemsList: MmReadItemList.fromJson,
  MmReadMethod.sourcesGet: MmReadSources.fromJson,
};

/// 계약대로 다시 만든 요청(fixture 요청 params로).
MmReadRequest _request(String method, Map<String, dynamic> params) =>
    switch (method) {
      MmReadMethod.capabilities => const MmReadRequest.capabilities(),
      MmReadMethod.status => const MmReadRequest.status(),
      MmReadMethod.studentsAliasesIndex =>
        const MmReadRequest.studentsAliasesIndex(),
      MmReadMethod.sourcesGet => const MmReadRequest.sourcesGet(),
      MmReadMethod.studentsBasicGet => MmReadRequest.studentsBasicGet(
        params['student_id'] as String,
      ),
      MmReadMethod.studentsFormsGet => MmReadRequest.studentsFormsGet(
        params['student_id'] as String,
      ),
      MmReadMethod.studentsAliasesGet => MmReadRequest.studentsAliasesGet(
        params['student_id'] as String,
      ),
      MmReadMethod.studentsList => MmReadRequest.studentsList(
        query: params['query'] as String,
        server: MmReadServer.values.byName(params['server'] as String),
        filterIds: (params['filter_ids'] as List).cast<String>(),
        categoryIds: (params['category_ids'] as List).cast<String>(),
        cursor: params['cursor'] as String?,
        limit: params['limit'] as int,
      ),
      MmReadMethod.itemsList => MmReadRequest.itemsList(
        query: params['query'] as String,
        filterIds: (params['filter_ids'] as List).cast<String>(),
        categoryIds: (params['category_ids'] as List).cast<String>(),
        cursor: params['cursor'] as String?,
        limit: params['limit'] as int,
      ),
      _ => throw StateError('모르는 메서드 $method'),
    };

void main() {
  final fixture = _fixture();
  final cases = {
    for (final item in fixture['cases'] as List)
      ((item as Map)['request'] as Map)['method'] as String: item,
  };

  Map<String, dynamic> responseOf(String method) =>
      _copy((cases[method] as Map)['response']);

  Object? parse(String method, Object? message) =>
      parseMmReadResponse(message, _parsers[method]!);

  group('fixture(커밋된 contracts 파일 직접)', () {
    test('9 메서드가 모두 있고 요청은 exact envelope 그대로다', () {
      expect(cases.keys.toSet(), MmReadMethod.all.toSet());
      for (final entry in cases.entries) {
        final request = entry.value['request'] as Map;
        expect(
          _request(
            entry.key,
            (request['params'] as Map).cast<String, dynamic>(),
          ).toJson(),
          request,
          reason: entry.key,
        );
      }
    });

    test('9 메서드 응답이 모두 strict하게 통과한다', () {
      for (final method in MmReadMethod.all) {
        final page = parseMmReadResponse(responseOf(method), _parsers[method]!);
        expect(page.data, isNotNull, reason: method);
      }
    });

    test('값을 그대로 담는다(서버 null · 열린 code · 사유 · capability 사유)', () {
      final list = parseMmReadResponse(
        responseOf(MmReadMethod.studentsList),
        MmReadStudentList.fromJson,
      );
      expect(list.availability, MmReadAvailability.partial);
      expect(list.reasons, [MmUnavailableReason.verificationIncomplete]);
      expect(list.data!.total, 3);
      expect(list.data!.categories, isEmpty);
      expect(
        [for (final facet in list.data!.filters) facet.id],
        ['needs_review', 'missing_ui', 'has_alias'],
      );
      final first = list.data!.rows.first;
      expect(first.studentId, 'test_a');
      expect(first.jp, MmReadRelease.unknown);
      expect(first.attack, isNull);
      expect(first.status.kind, MmReadStatusKind.warn);
      expect(first.status.code, 'not_verified');

      final capabilities = parseMmReadResponse(
        responseOf(MmReadMethod.capabilities),
        MmReadCapabilities.fromJson,
      );
      expect(capabilities.data!.disabledReasons.keys.toSet(), {
        ...MmReadCapability.values,
      });
      expect(capabilities.data!.disabledReasons.values.toSet(), {
        '읽기 전용 단계입니다.',
      });

      final index = parseMmReadResponse(
        responseOf(MmReadMethod.studentsAliasesIndex),
        MmReadAliasIndex.fromJson,
      );
      expect(index.reasons, [
        MmUnavailableReason.blockedStandaloneReviewPending,
      ]);
      expect(index.data!.blockedStandalone, ['가상 복장']);

      final items = parseMmReadResponse(
        responseOf(MmReadMethod.itemsList),
        MmReadItemList.fromJson,
      );
      expect(items.data!.categories, hasLength(11));
      expect(items.data!.rows.first.scanState, MmReadScanState.unknown);
    });

    test('오류 예시는 error.type으로만 나뉜다(message는 해석하지 않는다)', () {
      for (final item in fixture['errors'] as List) {
        final request = (item as Map)['request'] as Map;
        final expected = ((item['response'] as Map)['error'] as Map)['type'];
        expect(
          () => parse(request['method'] as String, _copy(item['response'])),
          throwsA(
            isA<MmReadRemoteError>().having(
              (error) => error.type.wire,
              'type',
              expected,
            ),
          ),
        );
      }
    });
  });

  group('거부(계약 위반 = FormatException)', () {
    void rejects(String method, void Function(Map<String, dynamic> m) edit) {
      final message = responseOf(method);
      edit(message);
      expect(
        () => parse(method, message),
        throwsA(isA<FormatException>()),
        reason: method,
      );
    }

    Map<String, dynamic> result(Map<String, dynamic> m) =>
        m['result'] as Map<String, dynamic>;
    Map<String, dynamic> data(Map<String, dynamic> m) =>
        result(m)['data'] as Map<String, dynamic>;

    test('모르는 키 · 빠진 키', () {
      rejects(MmReadMethod.studentsList, (m) => data(m)['extra'] = 1);
      rejects(MmReadMethod.studentsList, (m) => data(m).remove('total'));
      rejects(MmReadMethod.status, (m) => m['extra'] = true);
      rejects(MmReadMethod.status, (m) => result(m).remove('snapshot_id'));
      rejects(MmReadMethod.itemsList, (m) {
        ((data(m)['rows'] as List).first as Map)['extra'] = null;
      });
      rejects(MmReadMethod.studentsList, (m) {
        ((data(m)['rows'] as List).first as Map).remove('problems');
      });
    });

    test('열린 enum 값: 새 unavailable_reason · availability · status.kind', () {
      rejects(MmReadMethod.studentsList, (m) {
        result(m)['unavailable_reasons'] = ['new_reason'];
      });
      rejects(MmReadMethod.studentsList, (m) {
        result(m)['availability'] = 'maybe';
      });
      rejects(MmReadMethod.studentsList, (m) {
        (((data(m)['rows'] as List).first as Map)['status'] as Map)['kind'] =
            'info';
      });
      rejects(MmReadMethod.studentsList, (m) {
        ((data(m)['rows'] as List).first as Map)['kr'] = 'soon';
      });
      rejects(MmReadMethod.itemsList, (m) {
        ((data(m)['rows'] as List).first as Map)['category'] = 'furniture';
      });
      rejects(MmReadMethod.sourcesGet, (m) {
        ((data(m)['generated'] as List).first as Map)['source'] = {
          'state': 'guessed',
          'kind': null,
          'version_id': null,
          'sha256': null,
          'relative_ref': null,
        };
      });
    });

    test('capability enabled:true · 빠진 사유 · version bool', () {
      rejects(MmReadMethod.capabilities, (m) {
        (data(m)['aliases_edit'] as Map)['enabled'] = true;
      });
      rejects(MmReadMethod.capabilities, (m) {
        (data(m)['forms_edit'] as Map)['disabled_reason'] = '';
      });
      rejects(
        MmReadMethod.capabilities,
        (m) => data(m).remove('release_build'),
      );
      rejects(MmReadMethod.status, (m) {
        ((data(m)['capabilities'] as Map)['checks_start'] as Map)['enabled'] =
            true;
      });
      rejects(MmReadMethod.status, (m) => m['version'] = true);
      rejects(MmReadMethod.status, (m) => result(m)['schema_version'] = true);
      expect(
        () => parse(MmReadMethod.status, {
          'version': true,
          'ok': false,
          'error': {'type': 'Validation', 'message': 'x'},
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('타입 · null 위치', () {
      rejects(MmReadMethod.studentsList, (m) => data(m)['rows'] = null);
      rejects(MmReadMethod.studentsList, (m) => data(m)['total'] = '3');
      rejects(MmReadMethod.studentsList, (m) => data(m)['total'] = -1);
      rejects(MmReadMethod.studentsList, (m) {
        ((data(m)['rows'] as List).first as Map)['student_id'] = 'Bad-Id';
      });
      rejects(MmReadMethod.studentsList, (m) {
        ((data(m)['rows'] as List).first as Map)['completeness'] = null;
      });
      rejects(MmReadMethod.itemsList, (m) {
        ((data(m)['rows'] as List).first as Map)['manual'] = null;
      });
      rejects(MmReadMethod.sourcesGet, (m) => data(m)['path_redacted'] = false);
      rejects(MmReadMethod.studentsAliasesIndex, (m) {
        data(m)['blocked_standalone_verified'] = true;
      });
      rejects(MmReadMethod.studentsAliasesGet, (m) {
        data(m)['storage_ref'] = r'C:\Users\x\aliases.json';
      });
      rejects(MmReadMethod.studentsBasicGet, (m) {
        (((data(m)['fields'] as List).first as Map)['field'] as Map)['value'] =
            {'nested': 1};
      });
    });

    test(
      'availability 규칙: available 사유 0 · partial 사유 1+ · unavailable data null',
      () {
        rejects(MmReadMethod.capabilities, (m) {
          result(m)['unavailable_reasons'] = ['catalog_unavailable'];
        });
        rejects(MmReadMethod.studentsList, (m) {
          result(m)['unavailable_reasons'] = <String>[];
        });
        rejects(MmReadMethod.studentsList, (m) {
          result(m)['availability'] = 'unavailable';
        });
        rejects(MmReadMethod.studentsList, (m) {
          result(m)['availability'] = 'unavailable';
          result(m)['data'] = null;
          result(m)['unavailable_reasons'] = <String>[];
        });
        final unavailable = responseOf(MmReadMethod.studentsList);
        result(unavailable)['availability'] = 'unavailable';
        result(unavailable)['data'] = null;
        result(unavailable)['unavailable_reasons'] = ['catalog_unavailable'];
        final page = parseMmReadResponse(
          unavailable,
          MmReadStudentList.fromJson,
        );
        expect(page.data, isNull);
        expect(page.reasons, [MmUnavailableReason.catalogUnavailable]);
      },
    );

    test('모르는 error.type · 모양이 다른 오류', () {
      for (final error in [
        {'type': 'Weird', 'message': 'x'},
        {'type': 'NotFound'},
        {'type': 'NotFound', 'message': 'x', 'extra': 1},
      ]) {
        expect(
          () => parse(MmReadMethod.status, {
            'version': 1,
            'ok': false,
            'error': error,
          }),
          throwsA(isA<FormatException>()),
          reason: '$error',
        );
      }
    });
  });

  group('열린 문자열(받는다)', () {
    test('status.code · facet id는 새 값도 받는다(분기 0)', () {
      final message = responseOf(MmReadMethod.studentsList);
      final data =
          (message['result'] as Map<String, dynamic>)['data']
              as Map<String, dynamic>;
      (((data['rows'] as List).first as Map)['status'] as Map)['code'] =
          'brand_new_code';
      ((data['filters'] as List).first as Map)['id'] = 'brand_new_filter';
      final page = parseMmReadResponse(message, MmReadStudentList.fromJson);
      expect(page.data!.rows.first.status.code, 'brand_new_code');
      expect(page.data!.filters.first.id, 'brand_new_filter');
    });
  });

  group('요청(보내기 전에 막는다)', () {
    test('검색어 200자 · student id 모양 · limit 1 ~ 200 · cursor 2048자', () {
      MmReadRequest list({
        String query = '',
        int limit = 200,
        String? cursor,
      }) => MmReadRequest.studentsList(
        query: query,
        server: MmReadServer.all,
        filterIds: const [],
        categoryIds: const [],
        cursor: cursor,
        limit: limit,
      );
      expect(list(query: '가' * 200).params['query'], '가' * 200);
      expect(() => list(query: '가' * 201), throwsA(isA<FormatException>()));
      expect(() => list(limit: 0), throwsA(isA<FormatException>()));
      expect(() => list(limit: 201), throwsA(isA<FormatException>()));
      expect(() => list(cursor: 'c' * 2049), throwsA(isA<FormatException>()));
      expect(
        () => MmReadRequest.studentsBasicGet('Bad-Id'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MmReadRequest.studentsAliasesGet(''),
        throwsA(isA<FormatException>()),
      );
    });

    test('사유 10종의 한국어 뜻은 wire 문서 표 그대로다', () {
      expect({
        for (final reason in MmUnavailableReason.aPage)
          reason.wire: reason.text,
      }, _reasonTable);
    });
  });
}

/// `debug/xb_mma_20261105/wire-contract.md` "닫힌 unavailable_reasons" 표.
const _reasonTable = {
  'catalog_unavailable': '학생 카탈로그를 읽을 수 없습니다.',
  'inventory_unavailable': '아이템 카탈로그를 읽을 수 없습니다.',
  'aliases_unavailable': '별명 자료를 읽을 수 없습니다.',
  'store_status_unavailable': '저장소 상태를 확인할 수 없습니다.',
  'blocked_standalone_review_pending': '단독 사용 제한어 검토가 끝나지 않았습니다.',
  'checks_not_implemented': '배포 점검 기능이 아직 준비되지 않았습니다.',
  'field_provenance_unverified': '필드별 출처가 아직 검증되지 않았습니다.',
  'shared_relations_unverified': '공유 관계 일부가 아직 검증되지 않았습니다.',
  'source_verification_unavailable': '출처 검증 결과를 확인할 수 없습니다.',
  'verification_incomplete': '일부 항목의 검증이 끝나지 않았습니다.',
};
