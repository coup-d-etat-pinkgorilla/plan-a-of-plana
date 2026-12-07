// R-39 학생 추가 승인 strict 해석기 시험: MMC 계약 네 파일(M4 착지 `contracts/developer-tools-metadata-additions-v1.*` —
// 초안 5와 예시 · 거절 · labels 바이트가 같고 schema는 설명 4곳만 다르다)을 직접 읽는다(복사 0).
// - 예시 8은 모두 받고, 요청은 우리 요청 꼴과 바이트까지 같다. 오류 7은 정의(`error` · `error_write`)대로 읽힌다.
// - 거절 22는 모두 거절한다(요청 7 · 응답 10 · 오류 5, 해석기 규칙 2건 포함).
// - schema의 닫힌 enum · const와 프론트 enum이 같고, labels 문구가 프론트에 고정된 것과 같다.
// - 화면 검사: screen_checkable 9코드(앞뒤 공백 제거 + ASCII 소문자 + 전체 일치), 옷 안내(묶음 있음 · null).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_additions_mock_data.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = '../contracts/developer-tools-metadata-additions-v1';

Object? _decode(String path) => jsonDecode(File(path).readAsStringSync());

final _fixtures = _decode('$_base.fixtures.json')! as Map<String, dynamic>;
final _rejects =
    _decode('$_base.reject.fixtures.json')! as Map<String, dynamic>;
final _labels = _decode('$_base.labels.json')! as Map<String, dynamic>;
final _schema = _decode('$_base.schema.json')! as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

List<Map<String, dynamic>> _list(String key, [Map<String, dynamic>? from]) => [
  for (final item in (from ?? _fixtures)[key] as List)
    item as Map<String, dynamic>,
];

Map<String, dynamic> _case(String id) =>
    _copy(_list('cases').firstWhere((item) => item['id'] == id));

Map<String, dynamic> _def(String name) =>
    (_schema[r'$defs'] as Map<String, dynamic>)[name] as Map<String, dynamic>;

List<String> _enum(Object? node) => [
  for (final value in node! as List) '$value',
];

Matcher get _rejected => throwsA(isA<MmReadFormatException>());

/// 메서드 이름 → 응답 해석기.
Object _parse(String method, Object? message) => switch (method) {
  MmAdditionsMethod.formGet => parseMmAdditionFormResponse(message),
  MmAdditionsMethod.approvalsGet => parseMmAdditionApprovalsResponse(message),
  MmAdditionsMethod.approve ||
  MmAdditionsMethod.hold => parseMmAdditionWriteResponse(message),
  _ => throw StateError('모르는 메서드 $method'),
};

/// fixture 요청을 우리 요청 꼴로 다시 만든다(어긋나면 [MmReadFormatException]).
Map<String, Object?> _rebuild(Map<String, dynamic> request) {
  final params = (request['params'] as Map).cast<String, Object?>();
  return switch (request['method']) {
    MmAdditionsMethod.formGet => MmAdditionRequest.formGet(
      params['candidate_id']! as String,
    ).toJson(),
    MmAdditionsMethod.approvalsGet => MmAdditionRequest.approvalsGet().toJson(),
    MmAdditionsMethod.approve => MmAdditionRequest.approve(
      candidateId: params['candidate_id']! as String,
      studentId: params['student_id']! as String,
      displayName: params['display_name']! as String,
      group: params['group']! as String,
      variant: params['variant'] as String?,
      hasFavoriteItem: MmAdditionFavorite.byWire[params['has_favorite_item']]!,
      reason: params['reason'] as String?,
      expectedSnapshotId: params['expected_snapshot_id']! as String,
      krRelease: params['kr_release'] as String?,
    ).toJson(),
    MmAdditionsMethod.hold => MmAdditionRequest.hold(
      candidateId: params['candidate_id']! as String,
      reason: params['reason']! as String,
      expectedSnapshotId: params['expected_snapshot_id']! as String,
    ).toJson(),
    _ => throw StateError('모르는 메서드 ${request['method']}'),
  };
}

MmAdditionRules _rules([void Function(Map<String, dynamic> rules)? edit]) {
  final item = _case('form_get_new');
  final rules =
      ((item['response']['result'] as Map<String, dynamic>)['data']
              as Map<String, dynamic>)['rules']
          as Map<String, dynamic>;
  edit?.call(rules);
  return MmAdditionRules.fromJson(rules, 'rules');
}

List<String> _codes(
  MmAdditionRules rules, {
  String id = 'mika',
  String name = '미카',
}) => [
  for (final problem in mmAdditionScreenCheck(
    rules,
    studentId: id,
    displayName: name,
  ).problems)
    problem.wire,
];

void main() {
  test('계약 초안 5: 예시 8 · 오류 7 · 거절 22 · 해석기 규칙 2 · labels 10표', () {
    expect(_fixtures['draft'], 5);
    expect(_rejects['draft'], 5);
    expect(_list('cases'), hasLength(8));
    expect(_list('errors'), hasLength(7));
    expect(_list('rejects', _rejects), hasLength(22));
    expect((_rejects['decoder_rules'] as Map).keys.toSet(), {
      'students_ids_equal_taken_ids',
      'students_ids_unique',
    });
    expect({
      for (final item in _list('cases')) item['method'],
    }, MmAdditionsMethod.all.toSet());
    expect(_labels.keys.toSet(), {
      'problem_code',
      'check_note',
      'notice_code',
      'notice_code_group_null',
      'phase',
      'state',
      'reason',
      'counts',
      'input_help',
      'kr_release',
    });
  });

  test('예시 8: 응답은 모두 받고 요청은 우리 요청 꼴과 같다', () {
    for (final item in _list('cases')) {
      final id = item['id'] as String;
      final request = item['request'] as Map<String, dynamic>;
      expect(jsonEncode(_rebuild(request)), jsonEncode(request), reason: id);
      expect(
        jsonEncode(MmAdditionRequest.fromJson(request).toJson()),
        jsonEncode(request),
        reason: id,
      );
      final parsed = _parse(item['method'] as String, item['response']);
      final result = item['response']['result'] as Map<String, dynamic>;
      switch (parsed) {
        case final MmAdditionPage<Object?> page:
          expect(page.availability.wire, result['availability'], reason: id);
          expect(page.snapshotId, result['snapshot_id'], reason: id);
          expect(
            [for (final reason in page.reasons) reason.wire],
            result['unavailable_reasons'],
            reason: id,
          );
        case final MmAdditionWritePage page:
          expect(page.snapshotId, result['snapshot_id'], reason: id);
          expect(
            page.previousSnapshotId,
            result['previous_snapshot_id'],
            reason: id,
          );
          expect(
            [for (final notice in page.data.notices) notice.wire],
            (result['data'] as Map)['notices'],
            reason: id,
          );
        default:
          fail('$id: 모르는 결과');
      }
    }
  });

  test('예시 값: 폼 · 승인 목록 · 쓰기 영수증이 그대로 읽힌다', () {
    final form = parseMmAdditionFormResponse(
      _case('form_get_new')['response'],
    ).data!;
    expect(form.candidateId, 'cand.student.10003');
    expect(form.phase, MmAdditionPhase.candidate);
    expect(form.approval, isNull);
    expect(form.canApprove.enabled, isTrue);
    expect(form.canHold.enabled, isFalse);
    expect(form.helper.devName, 'CH0350');
    expect(form.rules.blockedVerified, isFalse);
    expect(form.rules.students, hasLength(5));
    expect(form.rules.student('tester')!.group, isNull);
    expect(form.rules.atApprove.map((code) => code.wire), [
      'id_derived_taken',
      'id_locked',
      'already_installed',
      'request_shape',
    ]);

    final installed = parseMmAdditionFormResponse(
      _case('form_get_installed')['response'],
    ).data!;
    expect(installed.phase, MmAdditionPhase.installed);
    expect(installed.canApprove.enabled || installed.canHold.enabled, isFalse);

    final approvals = parseMmAdditionApprovalsResponse(
      _case('approvals_get')['response'],
    ).data!;
    expect(approvals.approvals, hasLength(5));
    expect(
      {
        for (final count in MmAdditionCount.values)
          count.wire: approvals.counts[count],
      },
      {
        'approved': 3,
        'held': 1,
        'invalid': 1,
        'awaiting_install': 1,
        'installed': 1,
      },
    );
    expect(approvals.approvals.where((row) => row.approved), hasLength(3));

    final empty = parseMmAdditionApprovalsResponse(
      _case('approvals_get_no_new_version')['response'],
    );
    expect(empty.data!.toVersionId, isNull);
    expect(empty.reasons, [MmAdditionReason.noNewVersion]);

    final written = parseMmAdditionWriteResponse(
      _case('approve_written')['response'],
    );
    expect(written.data.receipt.revision, 7);
    expect(written.data.view.state, MmAdditionState.approved);
    expect(written.data.notices, [MmAdditionNotice.idCostumeHint]);
  });

  test(
    '오류 7: 읽기 오류는 MmReadRemoteError, 쓰기 오류는 문제 코드를 단 MmAdditionWriteError',
    () {
      for (final item in _list('errors')) {
        final id = item['id'] as String;
        final response = item['response'] as Map<String, dynamic>;
        final error = response['error'] as Map<String, dynamic>;
        if (item['definition'] == 'error') {
          for (final method in item['methods'] as List) {
            expect(
              () => _parse(method as String, response),
              throwsA(
                isA<MmReadRemoteError>()
                    .having((e) => e.type.wire, 'type', error['type'])
                    .having((e) => e is MmAdditionWriteError, 'write', isFalse),
              ),
              reason: id,
            );
          }
          continue;
        }
        final details = error['details'] as Map<String, dynamic>?;
        expect(
          () => parseMmAdditionWriteResponse(response),
          throwsA(
            isA<MmAdditionWriteError>()
                .having((e) => e.type.wire, 'type', error['type'])
                .having(
                  (e) => [for (final problem in e.problems) problem.wire],
                  'problems',
                  details?['problems'] ?? <String>[],
                ),
          ),
          reason: id,
        );
      }
    },
  );

  test('거절 22: 요청 · 응답 · 오류 모두 거절한다(해석기 규칙 2건 포함)', () {
    final methods = {
      for (final item in _list('cases')) item['id']: item['method'] as String,
    };
    final rejects = _list('rejects', _rejects);
    expect(
      rejects.where((item) => item['rule'] != null).map((item) => item['id']),
      unorderedEquals(['rules_student_not_taken', 'rules_student_twice']),
    );
    for (final item in rejects) {
      final id = item['id'] as String;
      final document = item['document'];
      switch (item['part']) {
        case 'request':
          expect(
            () => MmAdditionRequest.fromJson(document),
            _rejected,
            reason: id,
          );
        case 'response':
          expect(
            () => _parse(methods[item['base_case']]!, document),
            _rejected,
            reason: id,
          );
        case 'error':
          expect(
            () => item['definition'] == 'error'
                ? parseMmAdditionFormResponse(document)
                : parseMmAdditionWriteResponse(document),
            _rejected,
            reason: id,
          );
        default:
          fail('$id: 모르는 part ${item['part']}');
      }
    }
  });

  test(
    'schema보다 한 걸음 더 · 경계: 문제 코드 순서 · 승인 행 칸 · 쓰기 unavailable · state_revision',
    () {
      // 문제 코드는 표 순서.
      final twoProblems = _copy(
        _list('errors').firstWhere(
          (item) => item['id'] == 'error_validation_two_problems',
        )['response'],
      );
      (twoProblems['error']['details']['problems'] as List)
        ..clear()
        ..addAll(['name_taken', 'id_taken']);
      expect(() => parseMmAdditionWriteResponse(twoProblems), _rejected);
      // 승인 행은 묶음이 있다.
      final approvals = _case('approvals_get')['response'];
      ((approvals['result']['data']['approvals'] as List).first
              as Map<String, dynamic>)['group'] =
          null;
      expect(() => parseMmAdditionApprovalsResponse(approvals), _rejected);
      // 예전 꼴(details 없는 쓰기 Validation)과 읽기 Page의 state_revision.
      final form = _case('form_get_new')['response'];
      form['result']['state_revision'] = 3;
      expect(() => parseMmAdditionFormResponse(form), _rejected);
      // 학생 표 id가 taken_ids보다 적어도 거절(같은 집합).
      expect(
        () => _rules(
          (rules) => (rules['students'] as List).removeWhere(
            (row) => (row as Map)['id'] == 'tester',
          ),
        ),
        _rejected,
      );
      // kr_release는 날짜 · released · null만.
      final approve = _case('approve_written')['response'];
      approve['result']['data']['view']['kr_release'] = '2026-13-01';
      expect(() => parseMmAdditionWriteResponse(approve), _rejected);
      approve['result']['data']['view']['kr_release'] = '2027-01-05';
      expect(
        parseMmAdditionWriteResponse(approve).data.view.krRelease,
        '2027-01-05',
      );
      approve['result']['data']['view']['kr_release'] = 'released';
      expect(
        parseMmAdditionWriteResponse(approve).data.view.krRelease,
        'released',
      );
      // 요청을 만들 때도 막는다.
      expect(
        () => MmAdditionRequest.approve(
          candidateId: 'cand.student.10003',
          studentId: 'Shiroko',
          displayName: '시로코',
          group: '시로코',
          variant: null,
          hasFavoriteItem: MmAdditionFavorite.no,
          reason: null,
          expectedSnapshotId: 'a' * 64,
          krRelease: null,
        ),
        _rejected,
      );
      expect(
        () => MmAdditionRequest.hold(
          candidateId: 'cand.student.10003',
          reason: '',
          expectedSnapshotId: 'a' * 64,
        ),
        _rejected,
      );
      expect(() => MmAdditionRequest.formGet('cand.item.gift.3'), _rejected);
    },
  );

  test('schema enum · const = 프론트 enum', () {
    expect(
      _enum(_def('problem_code')['enum']),
      MmAdditionProblem.values.map((value) => value.wire),
    );
    expect(
      _enum(_def('notice_code')['enum']),
      MmAdditionNotice.values.map((value) => value.wire),
    );
    expect(
      _enum(_def('reason')['enum']),
      MmAdditionReason.values.map((value) => value.wire),
    );
    expect(
      _enum(_def('phase')['enum']),
      MmAdditionPhase.values.map((value) => value.wire),
    );
    expect(
      _enum(_def('favorite')['enum']),
      MmAdditionFavorite.values.map((value) => value.wire),
    );
    final approval = _def('approval')['properties'] as Map<String, dynamic>;
    expect(
      _enum((approval['state'] as Map)['enum']),
      MmAdditionState.values.map((value) => value.wire),
    );
    final counts =
        (_def('data_approvals_get')['properties'] as Map)['counts'] as Map;
    expect(
      (counts['properties'] as Map).keys,
      MmAdditionCount.values.map((value) => value.wire),
    );
    final errorType =
        ((_def('error_write')['properties'] as Map)['error']
                as Map)['properties']
            as Map;
    expect(
      _enum((errorType['type'] as Map)['enum']).toSet(),
      MmReadErrorType.values.map((value) => value.wire).toSet(),
    );
    final rules = _def('rules')['properties'] as Map<String, dynamic>;
    expect(
      (rules['id_pattern'] as Map)['const'],
      MmAdditionRuleConst.idPattern,
    );
    expect(
      (rules['machine_pattern'] as Map)['const'],
      MmAdditionRuleConst.machinePattern,
    );
    expect((rules['id_min_length'] as Map)['const'], 2);
    expect((rules['id_max_length'] as Map)['const'], 32);
    expect(
      _enum((rules['screen_checkable'] as Map)['const']),
      mmAdditionScreenCheckable.map((value) => value.wire),
    );
    final krRelease = _def('kr_release')['anyOf'] as List;
    expect(
      ((krRelease.first as Map)['pattern'] as String),
      r'^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$',
    );
    final receipt = _def('receipt')['properties'] as Map;
    expect(
      (((receipt['storage'] as Map)['properties'] as Map)['display']
          as Map)['const'],
      MmAdditionReceipt.storageDisplay,
    );
  });

  test('labels 문구 = 프론트 고정 문구', () {
    Map<String, dynamic> table(String key) =>
        _labels[key] as Map<String, dynamic>;
    expect(table('problem_code'), {
      for (final value in MmAdditionProblem.values) value.wire: value.text,
    });
    expect(table('notice_code'), {
      for (final value in MmAdditionNotice.values) value.wire: value.text,
    });
    expect(table('notice_code_group_null'), {
      'id_costume_hint': mmAdditionCostumeHintGroupNull,
    });
    expect(table('phase'), {
      for (final value in MmAdditionPhase.values) value.wire: value.label,
    });
    expect(table('state'), {
      for (final value in MmAdditionState.values) value.wire: value.label,
    });
    expect(table('reason'), {
      for (final value in MmAdditionReason.values) value.wire: value.text,
    });
    expect(table('counts'), {
      for (final value in MmAdditionCount.values) value.wire: value.label,
    });
    expect(table('check_note'), {'at_approve': MmAdditionText.checkAtApprove});
    expect(table('input_help'), {
      'student_id': MmAdditionText.helpStudentId,
      'display_name': MmAdditionText.helpDisplayName,
      'kr_release': MmAdditionText.helpKrRelease,
    });
    expect(table('kr_release'), {
      'released': MmAdditionText.krReleased,
      'null': MmAdditionText.krNull,
    });
    expect(mmAdditionKrReleaseLabel(null), MmAdditionText.krNull);
    expect(mmAdditionKrReleaseLabel('released'), MmAdditionText.krReleased);
    expect(mmAdditionKrReleaseLabel('2026-12-06'), '2026-12-06');
  });

  test('Mock 시작 자료 = 계약 예시 그대로(7건)', () {
    final mock = jsonDecode(mmAdditionsMockFixtureJson) as Map<String, dynamic>;
    expect(mock['draft'], _fixtures['draft']);
    final cases = _list('cases', mock);
    expect(cases, hasLength(7));
    for (final item in cases) {
      expect(
        jsonEncode(item),
        jsonEncode(_case(item['id'] as String)),
        reason: item['id'] as String,
      );
    }
  });

  group('화면 검사(screen_checkable 9코드)', () {
    test('통과하는 새 id · 이름은 문제 0', () {
      expect(_codes(_rules()), isEmpty);
      expect(
        _codes(_rules(), id: 'shiroko_swimsuit', name: '시로코(수영복)'),
        isEmpty,
      );
    });

    test('id_shape: 꼴 · 길이 2~32 · 대문자는 꼴에서 걸린다', () {
      final rules = _rules();
      for (final id in [
        '',
        'a',
        '1abc',
        '_abc',
        'abc_',
        'a__b',
        'mi-ka',
        'mika san',
        'a' * 33,
        'Mika',
      ]) {
        expect(_codes(rules, id: id), contains('id_shape'), reason: id);
      }
      expect(_codes(rules, id: 'ab'), isEmpty);
      expect(_codes(rules, id: 'a' * 32), isEmpty);
      expect(_codes(rules, id: 'mika_2'), isEmpty);
      // 앞뒤 공백은 빼고 잰다.
      expect(_codes(rules, id: '  mika  '), isEmpty);
    });

    test('거둔 꼴 · 이미 있음 · 별명 · 금지 · 옷 이름만 · 같은 업데이트', () {
      final rules = _rules(
        (rules) => rules
          ..['aliases'] = ['shiro']
          ..['batch_ids'] = ['kei']
          ..['costumes'] = [
            ...rules['costumes'] as List,
            {'segment': 'new_year', 'variant': '새해', 'count': 10},
          ],
      );
      expect(_codes(rules, id: 'jp_10003'), ['id_machine_form']);
      expect(_codes(rules, id: 'ch_350'), ['id_machine_form']);
      expect(_codes(rules, id: 'cand_7'), ['id_machine_form']);
      expect(_codes(rules, id: 'hoshino'), ['id_taken']);
      expect(_codes(rules, id: ' HOSHINO '), ['id_shape', 'id_taken']);
      expect(_codes(rules, id: 'shiro'), ['id_alias']);
      expect(_codes(rules, id: 'swimsuit'), ['id_blocked', 'id_costume_only']);
      expect(_codes(rules, id: 'new_year'), ['id_costume_only']);
      expect(_codes(rules, id: 'kei'), ['id_batch_duplicate']);
      // 전체 일치만(부분 포함은 걸지 않는다).
      expect(_codes(rules, id: 'hoshin'), isEmpty);
      expect(_codes(rules, id: 'hoshino_dress'), isEmpty);
      expect(_codes(rules, id: 'swimsuit_x'), isEmpty);
    });

    test('name_shape · name_taken: 앞뒤 공백 제거 + ASCII 소문자 + 전체 일치', () {
      final rules = _rules(
        (rules) => rules['taken_display_names'] = [
          ...rules['taken_display_names'] as List,
          'mika',
        ],
      );
      expect(_codes(rules, name: ''), ['name_shape']);
      expect(_codes(rules, name: '   '), ['name_shape']);
      expect(_codes(rules, name: '가' * 101), ['name_shape']);
      expect(_codes(rules, name: '가' * 100), isEmpty);
      expect(_codes(rules, name: '미\u0007카'), ['name_shape']);
      expect(_codes(rules, name: '  호시노 '), ['name_taken']);
      expect(_codes(rules, name: '시험 학생'), ['name_taken']);
      expect(_codes(rules, name: 'MIKA'), ['name_taken']);
      expect(_codes(rules, name: '호시'), isEmpty);
      expect(_codes(rules, name: '호시노(드레스)'), isEmpty);
      expect(mmAdditionAsciiLower('ÀBc호시노'), 'Àbc호시노');
    });

    test('화면이 못 재는 4코드는 내지 않는다', () {
      final rules = _rules();
      for (final id in ['hoshino', 'swimsuit', 'jp_1', 'A', 'kei_two']) {
        final codes = _codes(rules, id: id, name: '');
        for (final code in rules.atApprove) {
          expect(codes, isNot(contains(code.wire)), reason: id);
        }
      }
    });
  });

  group('옷 안내(id_costume_hint)', () {
    MmAdditionHint? hint(String id, [MmAdditionRules? rules]) =>
        mmAdditionScreenCheck(
          rules ?? _rules(),
          studentId: id,
          displayName: '미카',
        ).hint;

    test('기본 id 행으로 {base_name} · {group}을 채운다', () {
      final value = hint('hoshino_dress')!;
      expect(value, (baseId: 'hoshino', baseName: '호시노', group: '호시노'));
      expect(
        mmAdditionHintText(value),
        "'hoshino'(호시노)의 다른 옷으로 보입니다. 묶음은 '호시노'입니다.",
      );
      expect(
        mmAdditionHintText(hint('shiroko_swimsuit')!),
        "'shiroko'(시로코)의 다른 옷으로 보입니다. 묶음은 '시로코'입니다.",
      );
      // 첫 밑줄 앞 마디만 본다.
      expect(hint('hoshino_new_year')!.baseId, 'hoshino');
      // 앞뒤 공백 제거 + ASCII 소문자로 잰다.
      expect(hint(' hoshino_dress ')!.baseId, 'hoshino');
    });

    test('group이 null이면 묶음 없는 문구', () {
      expect(
        mmAdditionHintText(hint('tester_two')!),
        "'tester'(시험 학생)의 다른 옷으로 보입니다.",
      );
    });

    test('기본 id가 카탈로그에 없거나 밑줄이 없거나 꼴이 틀리면 안내 없음', () {
      expect(hint('kei_two'), isNull);
      expect(hint('hoshino'), isNull);
      expect(hint('hatsune_miku'), isNull);
      expect(hint('hoshino_'), isNull);
      expect(hint('hoshino__x'), isNull);
    });
  });

  test('표시 이름 나누기: X(Y) → 묶음 X · 옷 Y', () {
    expect(mmAdditionSplitName('시로코(수영복)'), (group: '시로코', variant: '수영복'));
    expect(mmAdditionSplitName(' 호시노 (드레스) '), (group: '호시노', variant: '드레스'));
    expect(mmAdditionSplitName('케이'), (group: '케이', variant: null));
    expect(mmAdditionSplitName('시험 학생'), (group: '시험 학생', variant: null));
    expect(mmAdditionSplitName('(수영복)'), (group: '(수영복)', variant: null));
    expect(mmAdditionSplitName('시로코*테러'), (group: '시로코*테러', variant: null));
  });
}
