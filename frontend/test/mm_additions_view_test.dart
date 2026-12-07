// R-39 학생 추가 승인 화면 시험(golden 없음). Mock 출처(계약 예시 — `contracts/`)와 가짜 transport로 돈다 — 실제 시간 대기 0.
// - 후보 목록 → 후보 하나 열기 → 입력하는 대로 검사(9코드) · 화면이 못 재는 4코드 줄 · 옷 안내(묶음 있음 · null)
// - 단추 상태: phase · can_approve · can_hold를 따른다. 설치 뒤에는 꺼지고 already_installed 문구.
// - 승인 거절은 details.problems를 문구표로 보인다(서버 message 0). 승인 목록 counts.
// - ⑥ JP 추가 후보 칸: Mock 미리보기에는 "학생 추가 승인" 단추가 있고 창이 열린다.
// - R-39 감지 계약: `to` null 예전 학생 Page(catalog_gap_only)에서도 ⑥ 학생 행과 진입이 보인다. 애장품 칸은 '애장품(한국판)'.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_additions_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_additions_view.dart';
import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_mock.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = '../contracts/developer-tools-metadata-additions-v1';

final _fixtures =
    jsonDecode(File('$_base.fixtures.json').readAsStringSync())
        as Map<String, dynamic>;
final _labels =
    jsonDecode(File('$_base.labels.json').readAsStringSync())
        as Map<String, dynamic>;

Object? _response(String id) => jsonDecode(
  jsonEncode(
    ((_fixtures['cases'] as List).firstWhere(
          (item) => (item as Map)['id'] == id,
        )
        as Map)['response'],
  ),
);

Object? _errorResponse(String id) => jsonDecode(
  jsonEncode(
    ((_fixtures['errors'] as List).firstWhere(
          (item) => (item as Map)['id'] == id,
        )
        as Map)['response'],
  ),
);

String _label(String table, String code) =>
    (_labels[table] as Map<String, dynamic>)[code] as String;

const _new = 'cand.student.10003';
const _awaiting = 'cand.student.20063';
const _installed = 'cand.student.10001';

Future<void> _pump(WidgetTester tester, MmAdditionsSource source) async {
  tester.view.physicalSize = const Size(1700, 1500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: MmStudentAdditionsView(source: source),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

MmButton _button(WidgetTester tester, String key) =>
    tester.widget<MmButton>(find.byKey(ValueKey(key)));

bool _enabled(WidgetTester tester, String key) =>
    _button(tester, key).onPressed != null;

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

bool _shown(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

Future<void> _approveConfirmed(WidgetTester tester) async {
  await _tap(tester, 'mm-add-approve');
  expect(find.byKey(const ValueKey('mm-add-confirm')), findsOneWidget);
  await _tap(tester, 'mm-add-confirm-ok');
}

class _Fake implements ToolEnvelopeTransport {
  _Fake(this.answers);

  final Map<String, Object? Function()> answers;
  final sent = <Map<String, Object?>>[];

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    sent.add(request);
    return answers[request['method']]!();
  }
}

/// R-39: 감지 계약의 예전 학생 Page(`to` null · catalog_gap_only)를 ⑥ 후보로 내는 Mock 미리보기.
class _OldStudentsPreview extends MockMetadataPreviewSource {
  @override
  Future<MmDetectRead<MmCandidates>?> updateCandidates({
    required String query,
    required List<MmCandidateKind> kinds,
    String? cursor,
    String? snapshotId,
  }) async {
    final detect =
        jsonDecode(
              File(
                '../contracts/developer-tools-metadata-detect-v1.fixtures.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final page = parseMmCandidatesResponse(
      ((detect['cases'] as List).firstWhere(
            (item) => (item as Map)['id'] == 'candidates_old_students',
          )
          as Map)['response'],
    );
    return MmDetectRead(
      availability: page.availability,
      data: page.data,
      reasons: [for (final reason in page.reasons) reason.text],
      snapshotId: page.snapshotId,
    );
  }
}

MmAdditionsSource _fakeSource(_Fake fake) => MmAdditionsSource(
  transport: fake,
  isPreview: false,
  candidates: () async => const MmAdditionCandidateList(
    rows: [
      MmAdditionCandidate(
        candidateId: _new,
        characterId: 10003,
        label: '合成テスト生徒',
        devName: 'CH0350',
      ),
    ],
    reasons: [],
    truncated: false,
  ),
);

void main() {
  testWidgets('후보 목록 → 열기 → 즉시 검사 · 옷 안내 → 승인 → 안내 · 승인 목록 counts', (
    tester,
  ) async {
    final source = MmAdditionsSource.mock();
    await _pump(tester, source);
    for (final id in [
      _new,
      'cand.student.20064',
      _awaiting,
      'cand.student.20065',
      _installed,
    ]) {
      expect(
        find.byKey(ValueKey('mm-add-row-$id')),
        findsOneWidget,
        reason: id,
      );
    }
    expect(find.byKey(const ValueKey('mm-add-form-none')), findsOneWidget);
    // 줄 상태: 보류 · 풀림 · 승인.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-row-state-cand.student.20065')),
        matching: find.text(_label('counts', 'invalid')),
      ),
      findsOneWidget,
    );

    await _tap(tester, 'mm-add-row-$_new');
    expect(find.byKey(const ValueKey('mm-add-form')), findsOneWidget);
    expect(find.text('合成テスト生徒'), findsWidgets);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-phase')),
        matching: find.text(_label('phase', 'candidate')),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey('mm-add-reason-blocked_standalone_review_pending'),
      ),
      findsOneWidget,
    );
    // 입력 도움 3줄 · 화면이 못 재는 4코드 + "승인할 때 한 번 더 확인합니다".
    expect(find.text(_label('input_help', 'student_id')), findsOneWidget);
    expect(find.text(_label('input_help', 'display_name')), findsOneWidget);
    expect(find.text(_label('input_help', 'kr_release')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-at-approve')),
        matching: find.text(_label('check_note', 'at_approve')),
      ),
      findsOneWidget,
    );
    for (final code in [
      'id_derived_taken',
      'id_locked',
      'already_installed',
      'request_shape',
    ]) {
      expect(
        _text(tester, 'mm-add-at-approve-$code'),
        '· ${_label('problem_code', code)}',
      );
    }
    // 빈 칸: id · 이름 꼴 문제, 승인 꺼짐, 보류는 서버 사유로 꺼짐.
    expect(_shown('mm-add-problem-id_shape'), isTrue);
    expect(_shown('mm-add-problem-name_shape'), isTrue);
    expect(_enabled(tester, 'mm-add-approve'), isFalse);
    expect(_enabled(tester, 'mm-add-hold'), isFalse);

    // 입력하는 대로: 대문자 · 앞뒤 공백 → 꼴 + 이미 있음(소문자로 견줌), 이미 있는 이름.
    await _type(tester, 'mm-add-id', ' Hoshino ');
    await _type(tester, 'mm-add-name', ' 호시노 ');
    expect(
      _text(tester, 'mm-add-problem-id_shape'),
      _label('problem_code', 'id_shape'),
    );
    expect(
      _text(tester, 'mm-add-problem-id_taken'),
      _label('problem_code', 'id_taken'),
    );
    expect(
      _text(tester, 'mm-add-problem-name_taken'),
      _label('problem_code', 'name_taken'),
    );
    expect(_shown('mm-add-hint'), isFalse);
    // 거둔 꼴 · 옷 이름만(금지 + 옷 마디: 같은 문구는 한 줄).
    await _type(tester, 'mm-add-id', 'jp_10003');
    expect(_shown('mm-add-problem-id_machine_form'), isTrue);
    await _type(tester, 'mm-add-id', 'swimsuit');
    expect(_shown('mm-add-problem-id_blocked'), isTrue);
    expect(_shown('mm-add-problem-id_costume_only'), isFalse);
    expect(find.text(_label('problem_code', 'id_blocked')), findsOneWidget);
    expect(_enabled(tester, 'mm-add-approve'), isFalse);

    // 통과 + 옷 안내(묶음 있음).
    await _type(tester, 'mm-add-id', 'shiroko_swimsuit');
    await _type(tester, 'mm-add-name', '시로코(수영복)');
    for (final code in mmAdditionScreenCheckable) {
      expect(_shown('mm-add-problem-${code.wire}'), isFalse, reason: code.wire);
    }
    expect(
      _text(tester, 'mm-add-hint'),
      "'shiroko'(시로코)의 다른 옷으로 보입니다. 묶음은 '시로코'입니다.",
    );
    expect(_text(tester, 'mm-add-split'), '묶음 시로코 · 옷 수영복');
    expect(_enabled(tester, 'mm-add-approve'), isTrue);
    // 한국 출시: 날짜 꼴이 틀리면 승인 꺼짐, 기본은 JP 전용(null).
    await _tap(tester, 'mm-add-kr-date');
    await _type(tester, 'mm-add-kr-date-field', '2026/12/06');
    expect(_shown('mm-add-kr-date-problem'), isTrue);
    expect(_enabled(tester, 'mm-add-approve'), isFalse);
    await _tap(tester, 'mm-add-kr-null');
    expect(_enabled(tester, 'mm-add-approve'), isTrue);

    await _approveConfirmed(tester);
    expect(find.byKey(const ValueKey('mm-add-written')), findsOneWidget);
    expect(
      _text(tester, 'mm-add-notice-id_costume_hint'),
      "'shiroko'(시로코)의 다른 옷으로 보입니다. 묶음은 '시로코'입니다.",
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-current-state')),
        matching: find.text(_label('state', 'approved')),
      ),
      findsOneWidget,
    );
    // 승인 뒤에는 보류할 수 있다.
    await _type(tester, 'mm-add-reason', '이름 다시 확인');
    expect(_enabled(tester, 'mm-add-hold'), isTrue);
    // Mock이 받은 승인 요청 = 계약 예시 요청.
    final mock = source.transport as MockMmAdditionsTransport;
    final approve = mock.sent.lastWhere(
      (request) => request['method'] == MmAdditionsMethod.approve,
    );
    expect(
      jsonEncode(approve),
      jsonEncode(
        ((_fixtures['cases'] as List).firstWhere(
              (item) => (item as Map)['id'] == 'approve_written',
            )
            as Map)['request'],
      ),
    );

    // 승인 목록: 예시 approvals_get과 같은 counts.
    await _tap(tester, 'mm-add-tab-approvals');
    for (final (code, count) in [
      ('approved', 3),
      ('held', 1),
      ('invalid', 1),
      ('awaiting_install', 1),
      ('installed', 1),
    ]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('mm-add-count-$code')),
          matching: find.text('${_label('counts', code)} $count'),
        ),
        findsOneWidget,
        reason: code,
      );
    }
    expect(
      find.byKey(const ValueKey('mm-add-approval-cand.student.10003')),
      findsOneWidget,
    );
    expect(find.text(_label('kr_release', 'null')), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('옷 안내: 기본 학생의 묶음이 null이면 묶음 없는 문구', (tester) async {
    await _pump(tester, MmAdditionsSource.mock());
    await _tap(tester, 'mm-add-row-$_new');
    await _type(tester, 'mm-add-id', 'tester_two');
    expect(
      _text(tester, 'mm-add-hint'),
      _label(
        'notice_code_group_null',
        'id_costume_hint',
      ).replaceAll('{base_id}', 'tester').replaceAll('{base_name}', '시험 학생'),
    );
    expect(_text(tester, 'mm-add-hint'), isNot(contains('묶음은')));
    await _type(tester, 'mm-add-id', 'kei_two');
    expect(_shown('mm-add-hint'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('단추 상태: 설치 대기는 승인 · 보류(사유 필수), 설치됨은 둘 다 꺼짐 + already_installed', (
    tester,
  ) async {
    await _pump(tester, MmAdditionsSource.mock());
    await _tap(tester, 'mm-add-row-$_awaiting');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-phase')),
        matching: find.text(_label('phase', 'awaiting_install')),
      ),
      findsOneWidget,
    );
    // 지금 승인이 칸에 채워진다.
    expect(find.text('kei'), findsWidgets);
    expect(_enabled(tester, 'mm-add-approve'), isTrue);
    expect(_enabled(tester, 'mm-add-hold'), isFalse);
    await _type(tester, 'mm-add-reason', 'id를 다시 정함');
    expect(_enabled(tester, 'mm-add-hold'), isTrue);
    await _tap(tester, 'mm-add-hold');
    await _tap(tester, 'mm-add-confirm-ok');
    expect(find.byKey(const ValueKey('mm-add-written')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-current-state')),
        matching: find.text(_label('state', 'held')),
      ),
      findsOneWidget,
    );
    // 보류 뒤: 다시 보류는 꺼지고(서버 사유) 승인은 된다.
    expect(_enabled(tester, 'mm-add-hold'), isFalse);
    expect(_enabled(tester, 'mm-add-approve'), isTrue);

    await _tap(tester, 'mm-add-row-$_installed');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-add-phase')),
        matching: find.text(_label('phase', 'installed')),
      ),
      findsOneWidget,
    );
    expect(
      _text(tester, 'mm-add-installed'),
      _label('problem_code', 'already_installed'),
    );
    expect(_enabled(tester, 'mm-add-approve'), isFalse);
    expect(_enabled(tester, 'mm-add-hold'), isFalse);
    for (final key in ['mm-add-id', 'mm-add-name', 'mm-add-reason']) {
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(TextField),
        ),
      );
      expect(field.enabled, isFalse, reason: key);
    }
    expect(_enabled(tester, 'mm-add-kr-released'), isFalse);
    // 꺼짐 이유는 단추 옆 (i)에 있다.
    expect(find.byKey(const ValueKey('mm-add-approve-off')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('승인 거절: 화면이 못 잰 코드(id_locked)를 문구표로 보이고 서버 문구는 보이지 않는다', (
    tester,
  ) async {
    await _pump(tester, MmAdditionsSource.mock());
    await _tap(tester, 'mm-add-row-$_awaiting');
    await _type(tester, 'mm-add-id', 'kei_two');
    expect(_enabled(tester, 'mm-add-approve'), isTrue);
    await _approveConfirmed(tester);
    expect(find.byKey(const ValueKey('mm-add-write-error')), findsOneWidget);
    expect(
      _text(tester, 'mm-add-write-problem-id_locked'),
      _label('problem_code', 'id_locked'),
    );
    expect(find.textContaining('mock validation'), findsNothing);
    expect(find.byKey(const ValueKey('mm-add-written')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '승인 거절(가짜 transport): 문제 코드 둘 · 낡은 snapshot은 종류 문구 · 서버 message 0',
    (tester) async {
      var approve = 'error_validation_two_problems';
      final fake = _Fake({
        MmAdditionsMethod.formGet: () => _response('form_get_new'),
        MmAdditionsMethod.approvalsGet: () =>
            _response('approvals_get_no_new_version'),
        MmAdditionsMethod.approve: () => _errorResponse(approve),
      });
      await _pump(tester, _fakeSource(fake));
      // 승인 목록이 비어도(no_new_version) 감지 후보는 보인다.
      await _tap(tester, 'mm-add-row-$_new');
      await _type(tester, 'mm-add-id', 'mika');
      await _type(tester, 'mm-add-name', '미카');
      await _approveConfirmed(tester);
      expect(
        _text(tester, 'mm-add-write-problem-id_taken'),
        _label('problem_code', 'id_taken'),
      );
      expect(
        _text(tester, 'mm-add-write-problem-name_taken'),
        _label('problem_code', 'name_taken'),
      );
      expect(
        find.textContaining('student_id and display_name taken'),
        findsNothing,
      );

      approve = 'error_stale';
      await _approveConfirmed(tester);
      expect(
        _text(tester, 'mm-add-write-type'),
        MmReadErrorType.staleSnapshot.text,
      );
      expect(find.textContaining('expected_snapshot_id differs'), findsNothing);

      approve = 'error_validation_request_shape';
      await _approveConfirmed(tester);
      expect(
        _text(tester, 'mm-add-write-problem-request_shape'),
        _label('problem_code', 'request_shape'),
      );
      expect(find.textContaining('kr_release is not'), findsNothing);
      // 보낸 승인 요청은 form.get snapshot을 싣는다.
      final sent = fake.sent.lastWhere(
        (request) => request['method'] == MmAdditionsMethod.approve,
      );
      expect(
        (sent['params']! as Map)['expected_snapshot_id'],
        'c0ca42f8f6a5ad575369fec243e1e457a8dc4f98f6477e8b7365b5a7aff6eb08',
      );
      expect((sent['params']! as Map)['kr_release'], isNull);

      await _tap(tester, 'mm-add-tab-approvals');
      expect(
        find.byKey(const ValueKey('mm-add-reason-no_new_version')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mm-add-approvals-none')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('폼 읽기 실패: 종류 문구만(서버 message 0) · 계약과 다른 응답은 고정 문구', (
    tester,
  ) async {
    var form = _errorResponse('error_form_not_found');
    final fake = _Fake({
      MmAdditionsMethod.formGet: () => form,
      MmAdditionsMethod.approvalsGet: () => _response('approvals_get'),
    });
    await _pump(tester, _fakeSource(fake));
    await _tap(tester, 'mm-add-row-$_new');
    expect(find.byKey(const ValueKey('mm-add-form-error')), findsOneWidget);
    expect(find.text(MmReadErrorType.notFound.text), findsOneWidget);
    expect(find.textContaining('no such candidate'), findsNothing);
    form = _response('form_get_installed');
    await tester.tap(find.text('다시 읽기').last);
    await tester.pumpAndSettle();
    expect(find.text(MmAdditionsUiText.shapeFailed), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑥ JP 추가 후보(Mock 미리보기): "학생 추가 승인" 단추로 창이 열리고 닫힌다', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2560, 1392);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      DeveloperToolApp.services(
        toolId: 'metadata-manager',
        services: DeveloperToolServices.mockPreview(),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'mm-rail-diff');
    await _tap(tester, 'mm-diff-candidates-open');
    expect(
      find.byKey(const ValueKey('mm-candidates-additions')),
      findsOneWidget,
    );
    await _tap(tester, 'mm-candidates-additions');
    expect(find.byKey(const ValueKey('mm-add-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-add-row-$_new')), findsOneWidget);
    await _tap(tester, 'mm-add-close');
    expect(find.byKey(const ValueKey('mm-add-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R-39 예전 학생 목록: 고정 버전 기준 줄 · 애장품(한국판) 칸', (tester) async {
    final fake = _Fake({
      MmAdditionsMethod.formGet: () => _response('form_get_new'),
      MmAdditionsMethod.approvalsGet: () =>
          _response('approvals_get_no_new_version'),
    });
    await _pump(
      tester,
      MmAdditionsSource(
        transport: fake,
        isPreview: false,
        candidates: () async => MmAdditionCandidateList(
          rows: const [
            MmAdditionCandidate(
              candidateId: _new,
              characterId: 10003,
              label: '合成テスト生徒',
              devName: 'CH0350',
            ),
          ],
          reasons: [
            MmCandidatesReason.catalogGapOnly.text,
            MmCandidatesReason.noNewVersion.text,
          ],
          truncated: false,
          oldStudentsOnly: true,
          versionId: 'jp-1.73.0-f41a2a65',
        ),
      ),
    );
    expect(
      _text(tester, 'mm-add-list-old-students'),
      MmAdditionsUiText.oldStudents('jp-1.73.0-f41a2a65'),
    );
    expect(
      _text(tester, 'mm-add-list-reason-0'),
      '· ${MmCandidatesReason.catalogGapOnly.text}',
    );
    await _tap(tester, 'mm-add-row-$_new');
    expect(find.text('애장품(한국판)'), findsOneWidget);
    expect(find.text('애장품'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '⑥ R-39 예전 학생 Page(to null · catalog_gap_only): 학생 행과 "학생 추가 승인" 진입이 보이고 창이 열린다',
    (tester) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        DeveloperToolApp.services(
          toolId: 'metadata-manager',
          services: DeveloperToolServices(
            client: const MockToolBackend(),
            metadataManager: const OfflineMetadataManagerService.mock(),
            preview: _OldStudentsPreview(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'mm-rail-diff');
      await _tap(tester, 'mm-diff-candidates-open');
      expect(find.byKey(const ValueKey('mm-candidates-empty')), findsNothing);
      expect(
        find.byKey(const ValueKey('mm-candidate-cand.student.10150')),
        findsOneWidget,
      );
      expect(
        _text(tester, 'mm-candidates-gap-source'),
        contains('jp-1.73.0-f41a2a65'),
      );
      expect(_enabled(tester, 'mm-candidates-kind-item'), isFalse);
      expect(_enabled(tester, 'mm-candidates-kind-student'), isTrue);
      await _tap(tester, 'mm-candidates-additions');
      expect(find.byKey(const ValueKey('mm-add-dialog')), findsOneWidget);
      await _tap(tester, 'mm-add-close');
      expect(find.byKey(const ValueKey('mm-add-dialog')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
