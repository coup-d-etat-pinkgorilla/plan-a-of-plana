// R-39 학생 추가 출처 시험.
// - Mock 출처: 계약 예시에서 시작하고, 예시 요청(`approve_written` → `hold_written`)을 차례로 보내면 예시 응답이 그대로 돌아온다.
//   그 사이 `form.get` · `approvals.get`도 예시(`form_get_approved` · `approvals_get`)와 같다. 거절은 계약 오류 꼴(문제 코드)이다.
// - 실제 출처(연결 전): 감지 `update.candidates.get`(학생만)으로 후보를 읽고, 응답이 요청과 어긋나면(다른 후보 · 다른 snapshot)
//   계약 위반으로 본다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_additions_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = '../contracts/developer-tools-metadata-additions-v1';

final _fixtures =
    jsonDecode(File('$_base.fixtures.json').readAsStringSync())
        as Map<String, dynamic>;

final _detect =
    jsonDecode(
          File(
            '../contracts/developer-tools-metadata-detect-v1.fixtures.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _case(String id, [Map<String, dynamic>? from]) =>
    jsonDecode(
          jsonEncode(
            ((from ?? _fixtures)['cases'] as List).firstWhere(
              (item) => (item as Map)['id'] == id,
            ),
          ),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _error(String id) =>
    jsonDecode(
          jsonEncode(
            (_fixtures['errors'] as List).firstWhere(
              (item) => (item as Map)['id'] == id,
            ),
          ),
        )
        as Map<String, dynamic>;

/// 키 순서를 맞춘 JSON(값 비교).
String _canon(Object? value) => jsonEncode(_sorted(value));

Object? _sorted(Object? value) => switch (value) {
  Map() => {
    for (final key in value.keys.map((key) => '$key').toList()..sort())
      key: _sorted(value[key]),
  },
  List() => [for (final item in value) _sorted(item)],
  _ => value,
};

Map<String, Object?> _request(String id) =>
    (_case(id)['request'] as Map).cast<String, Object?>();

Object? _response(String id) => _case(id)['response'];

Map<String, Object?> _formRequest(String candidateId) =>
    MmAdditionRequest.formGet(candidateId).toJson();

class _Fake implements ToolEnvelopeTransport {
  _Fake(this.answer);

  final Object? Function(Map<String, Object?> request) answer;
  final sent = <Map<String, Object?>>[];

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    sent.add(request);
    return jsonDecode(jsonEncode(answer(request)));
  }
}

List<String> _problems(Object? response) => [
  for (final problem
      in (((response! as Map)['error'] as Map)['details'] as Map)['problems']
          as List)
    '$problem',
];

void main() {
  group('Mock 출처', () {
    test('시작 폼 = form_get_new · 설치 대기 · 설치됨 예시', () async {
      final mock = MockMmAdditionsTransport();
      for (final (id, candidate) in [
        ('form_get_new', 'cand.student.10003'),
        ('form_get_awaiting_install', 'cand.student.20063'),
        ('form_get_installed', 'cand.student.10001'),
      ]) {
        expect(
          _canon(await mock.send(_formRequest(candidate))),
          _canon(_response(id)),
          reason: id,
        );
      }
    });

    test('예시 요청을 차례로 보내면 예시 응답이 그대로 돌아온다', () async {
      final mock = MockMmAdditionsTransport();
      final approved = await mock.send(_request('approve_written'));
      expect(_canon(approved), _canon(_response('approve_written')));
      expect(
        _canon(await mock.send(_formRequest('cand.student.10003'))),
        _canon(_response('form_get_approved')),
      );
      expect(
        _canon(await mock.send(_request('approvals_get'))),
        _canon(_response('approvals_get')),
      );
      final held = await mock.send(_request('hold_written'));
      expect(_canon(held), _canon(_response('hold_written')));
      // 보류 뒤 목록은 예시와 달라지고(20063 보류) snapshot도 바뀐다.
      final after = parseMmAdditionApprovalsResponse(
        await mock.send(_request('approvals_get')),
      );
      expect(after.data!.counts[MmAdditionCount.held], 2);
      expect(after.data!.counts[MmAdditionCount.awaitingInstall], 0);
      expect(
        after.snapshotId,
        isNot(
          '4481c86dedce107c35e02434b9b0bbcf75b6e9dd531f770f26ce66ae7d6dcfd2',
        ),
      );
    });

    test('같은 승인을 다시 보내면 쓰지 않고 성공(같은 revision · snapshot)', () async {
      final mock = MockMmAdditionsTransport();
      final first = parseMmAdditionWriteResponse(
        await mock.send(_request('approve_written')),
      );
      final again = _request('approve_written');
      (again['params']! as Map)['expected_snapshot_id'] = first.snapshotId;
      final second = parseMmAdditionWriteResponse(await mock.send(again));
      expect(second.data.receipt.revision, first.data.receipt.revision);
      expect(second.snapshotId, first.snapshotId);
      expect(second.previousSnapshotId, first.snapshotId);
    });

    test(
      '거절: 꼴 · 후보 없음 · 낡은 snapshot · 설치됨 · 승인된 id 바꾸기 · 같은 업데이트 id · 보류할 승인 없음',
      () async {
        final mock = MockMmAdditionsTransport();
        final form = parseMmAdditionFormResponse(
          await mock.send(_formRequest('cand.student.10003')),
        );
        Map<String, Object?> approve(
          String candidate,
          String id,
          String snapshot, {
          String name = '미카',
        }) => {
          'version': 1,
          'method': MmAdditionsMethod.approve,
          'params': {
            'candidate_id': candidate,
            'student_id': id,
            'display_name': name,
            'group': name,
            'variant': null,
            'has_favorite_item': 'no',
            'reason': null,
            'expected_snapshot_id': snapshot,
            'kr_release': null,
          },
        };
        // 꼴이 틀린 요청(대문자 id) → request_shape.
        expect(
          _problems(
            await mock.send(
              approve('cand.student.10003', 'Mika', form.snapshotId!),
            ),
          ),
          ['request_shape'],
        );
        // 계약 거절 예시의 요청도 같다.
        final rejects =
            jsonDecode(File('$_base.reject.fixtures.json').readAsStringSync())
                as Map<String, dynamic>;
        for (final item in rejects['rejects'] as List) {
          final map = item as Map<String, dynamic>;
          if (map['part'] != 'request') continue;
          final document = (map['document'] as Map).cast<String, Object?>();
          final response = await mock.send(document);
          if (MmAdditionsMethod.writes.contains(document['method'])) {
            expect(_problems(response), [
              'request_shape',
            ], reason: map['id'] as String);
          } else {
            expect(
              () => parseMmAdditionApprovalsResponse(response),
              throwsA(isA<MmReadRemoteError>()),
              reason: map['id'] as String,
            );
          }
        }
        // 후보 없음.
        await expectLater(
          () async => parseMmAdditionWriteResponse(
            await mock.send(
              approve('cand.student.1', 'mika', form.snapshotId!),
            ),
          ),
          throwsA(
            isA<MmAdditionWriteError>().having(
              (e) => e.type,
              'type',
              MmReadErrorType.notFound,
            ),
          ),
        );
        // 낡은 snapshot.
        expect(
          _canon(
            await mock.send(approve('cand.student.10003', 'mika', 'f' * 64)),
          ),
          _canon(_error('error_stale')['response']),
        );
        // 화면 9코드 → 백엔드도 같은 코드(이미 있는 id · 이름 둘).
        expect(
          _problems(
            await mock.send(
              approve(
                'cand.student.10003',
                'hoshino',
                form.snapshotId!,
                name: '호시노',
              ),
            ),
          ),
          ['id_taken', 'name_taken'],
        );
        // 같은 업데이트의 다른 기록 id(보류로 풀린 id도 예약) → id_batch_duplicate.
        expect(
          _problems(
            await mock.send(
              approve('cand.student.10003', 'tester_two', form.snapshotId!),
            ),
          ),
          ['id_batch_duplicate'],
        );
        // 설치됨 → already_installed(예시와 같은 꼴).
        final installed = parseMmAdditionFormResponse(
          await mock.send(_formRequest('cand.student.10001')),
        );
        expect(
          _problems(
            await mock.send(
              approve(
                'cand.student.10001',
                'serika_new_year',
                installed.snapshotId!,
              ),
            ),
          ),
          ['already_installed'],
        );
        // 승인된 id를 다른 id로 → id_locked. 보류 뒤에는 된다.
        final awaiting = parseMmAdditionFormResponse(
          await mock.send(_formRequest('cand.student.20063')),
        );
        expect(
          _problems(
            await mock.send(
              approve('cand.student.20063', 'kei_two', awaiting.snapshotId!),
            ),
          ),
          ['id_locked'],
        );
        final held = parseMmAdditionWriteResponse(
          await mock.send(_request('hold_written')),
        );
        final relocked = parseMmAdditionWriteResponse(
          await mock.send(
            approve('cand.student.20063', 'kei_two', held.snapshotId),
          ),
        );
        expect(relocked.data.view.studentId, 'kei_two');
        // 승인이 없는 후보는 보류할 수 없다(NotFound).
        final hold = MmAdditionRequest.hold(
          candidateId: 'cand.student.10003',
          reason: '확인',
          expectedSnapshotId: form.snapshotId!,
        ).toJson();
        await expectLater(
          () async => parseMmAdditionWriteResponse(await mock.send(hold)),
          throwsA(
            isA<MmAdditionWriteError>()
                .having((e) => e.type, 'type', MmReadErrorType.notFound)
                .having((e) => e.problems, 'problems', isEmpty),
          ),
        );
      },
    );

    test('Mock 출처 후보 목록: 설치된 학생은 빠지고 승인 목록 순서', () async {
      final source = MmAdditionsSource.mock();
      expect(source.isPreview, isTrue);
      final list = await source.candidates();
      expect(list.rows.map((row) => row.candidateId), [
        'cand.student.10003',
        'cand.student.20064',
        'cand.student.20063',
        'cand.student.20065',
      ]);
      // 10003은 시작에 승인 기록이 없다(승인 목록 4줄).
      final approvals = await source.approvals();
      expect(approvals.data!.approvals, hasLength(4));
    });
  });

  group('실제 출처(연결 전 — 가짜 transport)', () {
    test('후보 목록은 감지 update.candidates.get(학생만)에서 · 이어 읽기', () async {
      final fake = _Fake((request) {
        if (request['method'] != MmReadMethodDetect.candidates) {
          throw StateError('${request['method']}');
        }
        final cursor = (request['params']! as Map)['cursor'];
        if (cursor == null) return _case('candidates_new', _detect)['response'];
        final next = _case('candidates_next_page', _detect)['response'];
        if (cursor == 'c3ludGhldGljLWN1cnNvci02') {
          // 마지막 페이지: 더 없음.
          ((next as Map)['result']['data'] as Map)['next_cursor'] = null;
        }
        return next;
      });
      final source = MmAdditionsSource.backend(fake);
      expect(source.isPreview, isFalse);
      final list = await source.candidates();
      expect(list.rows.map((row) => row.candidateId), [
        'cand.student.10003',
        'cand.student.20063',
      ]);
      expect(list.rows.last.devName, 'CH0350');
      expect(list.truncated, isFalse);
      expect(fake.sent, hasLength(3));
      final first = fake.sent.first['params']! as Map;
      expect(first['kind_ids'], ['student']);
      expect(first['limit'], mmDetectCandidatesPageLimit);
      expect(first['cursor'], isNull);
      expect(first['snapshot_id'], isNull);
      final second = fake.sent[1]['params']! as Map;
      expect(second['cursor'], 'c3ludGhldGljLWN1cnNvci01');
      expect(second['snapshot_id'], '3' * 64);
      expect(list.oldStudentsOnly, isFalse);
      expect(list.versionId, isNotNull);
    });

    test(
      'R-39: 새 버전이 없으면(to null · catalog_gap_only) 고정 버전의 예전 학생이 후보',
      () async {
        final fake = _Fake(
          (_) => _case('candidates_old_students', _detect)['response'],
        );
        final list = await MmAdditionsSource.backend(fake).candidates();
        expect(list.rows.map((row) => row.candidateId), ['cand.student.10150']);
        expect(list.rows.single.characterId, 10150);
        expect(list.rows.single.devName, 'OldJp_default');
        expect(list.oldStudentsOnly, isTrue);
        expect(list.versionId, 'jp-1.73.0-f41a2a65');
        expect(list.reasons, [
          MmCandidatesReason.catalogGapOnly.text,
          MmCandidatesReason.noNewVersion.text,
        ]);
        expect(list.truncated, isFalse);
        expect(fake.sent, hasLength(1));
        expect((fake.sent.single['params']! as Map)['kind_ids'], ['student']);

        // 예전 학생이 없으면(no_new_version만) 후보 0 · 예전 학생 표시 없음.
        final none = await MmAdditionsSource.backend(
          _Fake((_) => _case('candidates_no_new_version', _detect)['response']),
        ).candidates();
        expect(none.rows, isEmpty);
        expect(none.oldStudentsOnly, isFalse);
        expect(none.versionId, isNull);
      },
    );

    test(
      'form · approvals · approve · hold: 예시 응답을 그대로 읽고 요청은 예시 요청과 같다',
      () async {
        final fake = _Fake((request) {
          final method = request['method'];
          final id = switch (method) {
            MmAdditionsMethod.formGet => 'form_get_new',
            MmAdditionsMethod.approvalsGet => 'approvals_get',
            MmAdditionsMethod.approve => 'approve_written',
            _ => 'hold_written',
          };
          return _response(id);
        });
        final source = MmAdditionsSource.backend(fake);
        final form = await source.form('cand.student.10003');
        expect(form.snapshotId, startsWith('c0ca42f8'));
        expect((await source.approvals()).data!.approvals, hasLength(5));
        final approve = (_request('approve_written')['params']! as Map)
            .cast<String, Object?>();
        final written = await source.approve(
          candidateId: approve['candidate_id']! as String,
          studentId: approve['student_id']! as String,
          displayName: approve['display_name']! as String,
          group: approve['group']! as String,
          variant: approve['variant'] as String?,
          hasFavoriteItem: MmAdditionFavorite.no,
          reason: null,
          expectedSnapshotId: approve['expected_snapshot_id']! as String,
          krRelease: null,
        );
        expect(written.data.receipt.revision, 7);
        final hold = (_request('hold_written')['params']! as Map)
            .cast<String, Object?>();
        await source.hold(
          candidateId: hold['candidate_id']! as String,
          reason: hold['reason']! as String,
          expectedSnapshotId: hold['expected_snapshot_id']! as String,
        );
        expect(fake.sent.map(jsonEncode).toList(), [
          jsonEncode(_request('form_get_new')),
          jsonEncode(_request('approvals_get')),
          jsonEncode(_request('approve_written')),
          jsonEncode(_request('hold_written')),
        ]);
      },
    );

    test('요청과 어긋난 응답(다른 후보 · 다른 snapshot · 승인 대신 보류)은 계약 위반', () async {
      final source = MmAdditionsSource.backend(
        _Fake(
          (request) => switch (request['method']) {
            MmAdditionsMethod.formGet => _response('form_get_installed'),
            MmAdditionsMethod.approve => _response('hold_written'),
            _ => _response('approve_written'),
          },
        ),
      );
      await expectLater(
        source.form('cand.student.10003'),
        throwsA(isA<MmReadFormatException>()),
      );
      await expectLater(
        source.approve(
          candidateId: 'cand.student.20063',
          studentId: 'kei',
          displayName: '케이',
          group: '케이',
          variant: null,
          hasFavoriteItem: MmAdditionFavorite.no,
          reason: null,
          expectedSnapshotId:
              'c28985211bbf5befc80a9e167ba7fff4f46ac46d1e11888603bf21f2a4ee7f86',
          krRelease: null,
        ),
        throwsA(isA<MmReadFormatException>()),
      );
      await expectLater(
        source.hold(
          candidateId: 'cand.student.10003',
          reason: '확인',
          expectedSnapshotId: 'f' * 64,
        ),
        throwsA(isA<MmReadFormatException>()),
      );
    });

    test('쓰기 오류 예시는 문제 코드 그대로 · 읽기 오류는 종류만', () async {
      for (final id in [
        'error_validation_id_taken',
        'error_validation_two_problems',
        'error_validation_installed',
        'error_validation_request_shape',
        'error_stale',
        'error_unavailable',
      ]) {
        final error = _error(id);
        final source = MmAdditionsSource.backend(
          _Fake((_) => error['response']),
        );
        final details =
            ((error['response'] as Map)['error'] as Map)['details'] as Map?;
        await expectLater(
          source.hold(
            candidateId: 'cand.student.20063',
            reason: '확인',
            expectedSnapshotId: 'f' * 64,
          ),
          throwsA(
            isA<MmAdditionWriteError>().having(
              (e) => [for (final problem in e.problems) problem.wire],
              'problems',
              details?['problems'] ?? <String>[],
            ),
          ),
          reason: id,
        );
      }
      final notFound = MmAdditionsSource.backend(
        _Fake((_) => _error('error_form_not_found')['response']),
      );
      await expectLater(
        notFound.form('cand.student.1'),
        throwsA(
          isA<MmReadRemoteError>().having(
            (e) => e.type,
            'type',
            MmReadErrorType.notFound,
          ),
        ),
      );
    });
  });
}
