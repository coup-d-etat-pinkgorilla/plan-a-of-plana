// MMC 실제 모드 쓰기 시험(가짜 백엔드 — `DeveloperToolServices.forClient`가 고르는 계약 source 그대로). 커밋된 contracts
// fixture(A · B · M1 · 쓰기)를 직접 읽어 기본 응답으로 쓴다. 쓰기 표는 사용자 결정 D1 ~ D4 그대로(켜짐 5 — 경고 확인 · 승인/보류 ·
// 동봉물 체크 · 미리보기 2).
// - 쓰기는 확인 대화상자(무엇을 · 어디에 = 사용자 폴더 상대 경로)를 거친다. 취소 = 쓰기 RPC 0. 저장 = 본 Page의 snapshot을 싣고,
//   성공하면 페이지가 다시 읽는다(쓰기 표 · 해당 읽기 재요청).
// - StaleSnapshot은 서버 문구 + 다시 읽기, 그 밖 거절(Validation)은 서버 문구만. 미리보기 2개는 쓰기 0 · 다시 읽기 0이고, 결과는
//   준비 상태 · 막힌 이유 · 실행 도구 · 산출물 · 바뀔 자리. 늦게 온 미리보기 응답은 자료가 바뀌면 버린다.
// - 꺼진 쓰기(별명 D4 · 항목 이름 D3 · 실제 실행 2)는 꺼진 채 서버 사유. 실제 모드에 Mock 문자열 0.
// 실제 시간 대기 0(Completer · 즉시 끝나는 Future).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

final _aFixture = _json(
  '../contracts/fixtures/developer_tools_metadata_read_v1.json',
);
final _bFixture = _json(
  '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
);
final _m1Fixture = _json(
  '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
);
final _writeFixture = _json(
  '../contracts/developer-tools-metadata-write-v1.fixtures.json',
);

const _readSnapshot =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _nextSnapshot =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _thirdSnapshot =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
const _records =
    '사용자 폴더 · developer-tools/metadata-manager/review-records.json';

Map<String, dynamic> _writeCase(String id) => _copy(
  (_writeFixture['cases'] as List).cast<Map>().firstWhere(
    (item) => item['id'] == id,
  )['response'],
);

/// 기본 응답: A 9 · B 9(첫 9 사례) · 기존 6 · 쓰기 표(D1 ~ D4 그대로 — 켜짐 5).
final Map<String, Object?> _defaults = {
  for (final item in _aFixture['cases'] as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item in (_bFixture['cases'] as List).take(9))
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item in _m1Fixture['responses'] as List)
    (item as Map)['method'] as String: item['message'],
  MmWriteMethod.capabilities: _writeCase('write_capabilities_proposed'),
};

/// B 기본 사례의 data 사본.
Map<String, dynamic> _bData(String method) =>
    _copy(((_defaults[method]! as Map)['result'] as Map)['data']);

Map<String, Object?> _status(String kind, String text) => {
  'kind': kind,
  'code': 'synthetic_$kind',
  'text': text,
};

/// 읽기 Page envelope.
Map<String, Object?> _page(
  Object? data, {
  String snapshot = _readSnapshot,
  String availability = 'partial',
  List<String> reasons = const ['verification_incomplete'],
}) => {
  'version': 1,
  'ok': true,
  'result': {
    'schema_version': 1,
    'availability': availability,
    'snapshot_id': snapshot,
    'state_revision': null,
    'data': data,
    'unavailable_reasons': reasons,
  },
};

/// 쓰기 fixture 응답을 보낸 snapshot에 맞춘다(쓰기 = 새 snapshot, 미리보기 = 그대로).
Map<String, dynamic> _writeOk(
  String caseId,
  Map<String, Object?> params, {
  bool dryRun = false,
  void Function(Map<String, dynamic> data)? edit,
}) {
  final response = _writeCase(caseId);
  final result = response['result'] as Map<String, dynamic>;
  final expected = params['expected_snapshot_id']! as String;
  result['previous_snapshot_id'] = expected;
  result['snapshot_id'] = dryRun
      ? expected
      : expected == _nextSnapshot
      ? _thirdSnapshot
      : _nextSnapshot;
  edit?.call(result['data'] as Map<String, dynamic>);
  return response;
}

Map<String, Object?> _error(String type, String message) => {
  'version': 1,
  'ok': false,
  'error': {'type': type, 'message': message},
};

typedef _Handler = FutureOr<Object?> Function(Map<String, Object?> params);

/// 실제 백엔드 자리: 보낸 요청을 남긴다.
class _Backend implements ToolBackend, ToolEnvelopeTransport {
  _Backend([Map<String, _Handler> handlers = const {}])
    : handlers = {...handlers};

  final Map<String, _Handler> handlers;
  final requests = <Map<String, Object?>>[];
  final legacy = <String>[];

  List<Map<String, Object?>> paramsOf(String method) => [
    for (final request in requests)
      if (request['method'] == method)
        (request['params']! as Map).cast<String, Object?>(),
  ];

  int count(String method) => paramsOf(method).length;

  Set<String> get writeMethods => {
    for (final request in requests)
      if (MmWriteMethod.all.contains(request['method']) &&
          request['method'] != MmWriteMethod.capabilities)
        request['method']! as String,
  };

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    requests.add(jsonDecode(jsonEncode(request)) as Map<String, Object?>);
    final method = request['method']! as String;
    final params = (request['params']! as Map).cast<String, Object?>();
    final handler = handlers[method];
    final response = handler != null
        ? await handler(params)
        : _defaults[method];
    if (response == null) throw StateError('Unexpected $method');
    return jsonDecode(jsonEncode(response));
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    legacy.add(method);
    throw StateError('Unexpected legacy $method');
  }
}

/// Mock에만 있는 문자열(실제 모드에는 offstage 포함 어디에도 없어야 한다).
const _mockStrings = [
  'Mock 미리보기 · 메모리에만',
  '예시 · mock-step-',
  '예시 · build_windows_release',
  'example-release',
];

void _expectNoMockStrings() {
  for (final text in _mockStrings) {
    expect(
      find.textContaining(text, findRichText: true, skipOffstage: false),
      findsNothing,
      reason: text,
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Backend backend, {
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    DeveloperToolApp.services(
      toolId: 'metadata-manager',
      services: DeveloperToolServices.forClient(backend),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final field = find.byKey(ValueKey(key));
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
  );
  await tester.enterText(editable.evaluate().isEmpty ? field : editable, text);
  await tester.pump();
}

MmButton _button(WidgetTester tester, String key) =>
    tester.widget<MmButton>(find.byKey(ValueKey(key)));

List<String> _popoverTexts(WidgetTester tester) => [
  for (final popover in tester.widgetList<InfoPopover>(
    find.byType(InfoPopover, skipOffstage: false),
  ))
    for (final child in popover.children)
      if (child is InfoPopoverText && child.text != null) child.text!,
];

/// 확인 대화상자 한 줄의 값 글(앞 Text는 이름 칸).
String _confirmText(WidgetTester tester, String key) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Text),
      ),
    )
    .last
    .data!;

/// ⑨ 배포 계획(동봉물 2개 — 상태는 [checked]).
Map<String, Object?> _releasePlan(Map<String, bool?> checked) {
  final data = _bData(MmReadMethodB.releasePlan);
  final bundle = (data['bundles'] as List).first as Map;
  data['bundles'] = [
    for (final MapEntry(:key, :value) in checked.entries)
      {...bundle, 'id': key, 'label': '동봉물 $key', 'checked': value},
  ];
  return data;
}

void main() {
  testWidgets(
    '⑨ 동봉물 체크: 확인 대화상자(무엇을 · 어디에) · 취소 = RPC 0 · 저장 = 본 snapshot · 성공 뒤 다시 읽기',
    (tester) async {
      var checked = <String, bool?>{'snapshot': null, 'first_run': null};
      var snapshot = _readSnapshot;
      final backend = _Backend({
        MmReadMethodB.releasePlan: (_) =>
            _page(_releasePlan(checked), snapshot: snapshot),
        MmWriteMethod.bundleSet: (params) {
          final id = params['bundle_id']! as String;
          checked = {...checked, id: params['checked']! as bool};
          snapshot = _nextSnapshot;
          return _writeOk(
            'release_bundle_set_checked',
            params,
            edit: (data) => data['view'] = _releasePlan(checked),
          );
        },
      });
      await _pump(tester, backend);
      await _tapKey(tester, 'mm-rail-release');
      // 모름(null)도 체크를 쓸 수 있으면 체크 상자로 보인다.
      expect(
        find.byKey(const ValueKey('mm-release-bundle-unknown-snapshot')),
        findsNothing,
      );
      final plansBefore = backend.count(MmReadMethodB.releasePlan);
      final capsBefore = backend.count(MmWriteMethod.capabilities);

      await _tapKey(tester, 'mm-release-bundle-snapshot');
      expect(find.byKey(const ValueKey('mm-write-confirm')), findsOneWidget);
      expect(
        _confirmText(tester, 'mm-write-confirm-what-0'),
        '동봉물 snapshot · 확인함',
      );
      expect(_confirmText(tester, 'mm-write-confirm-where'), _records);
      await _tapKey(tester, 'mm-write-confirm-cancel');
      expect(backend.writeMethods, isEmpty);

      await _tapKey(tester, 'mm-release-bundle-snapshot');
      await _tapKey(tester, 'mm-write-confirm-save');
      expect(backend.paramsOf(MmWriteMethod.bundleSet), [
        {
          'bundle_id': 'snapshot',
          'checked': true,
          'expected_snapshot_id': _readSnapshot,
        },
      ]);
      // 성공 뒤 페이지가 다시 읽는다(쓰기 표 · ⑨ 계획).
      expect(
        backend.count(MmReadMethodB.releasePlan),
        greaterThan(plansBefore),
      );
      expect(
        backend.count(MmWriteMethod.capabilities),
        greaterThan(capsBefore),
      );
      // 다음 쓰기는 새 snapshot으로.
      await _tapKey(tester, 'mm-release-bundle-first_run');
      await _tapKey(tester, 'mm-write-confirm-save');
      expect(
        backend.paramsOf(MmWriteMethod.bundleSet).last['expected_snapshot_id'],
        _nextSnapshot,
      );
      expect(backend.writeMethods, {MmWriteMethod.bundleSet});
      _expectNoMockStrings();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('⑨ StaleSnapshot은 서버 문구 + 다시 읽기, Validation은 서버 문구만', (
    tester,
  ) async {
    var reply = _error('StaleSnapshot', '다른 곳에서 자료가 바뀌었습니다. 다시 읽은 뒤 시도하세요.');
    final backend = _Backend({
      MmReadMethodB.releasePlan: (_) => _page(_releasePlan({'snapshot': null})),
      MmWriteMethod.bundleSet: (_) => reply,
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-release');
    var plans = backend.count(MmReadMethodB.releasePlan);
    await _tapKey(tester, 'mm-release-bundle-snapshot');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(
      find.text('다른 곳에서 자료가 바뀌었습니다. 다시 읽은 뒤 시도하세요. (StaleSnapshot)'),
      findsOneWidget,
    );
    expect(backend.count(MmReadMethodB.releasePlan), greaterThan(plans));

    reply = _error('Validation', '바뀐 내용이 없습니다.');
    plans = backend.count(MmReadMethodB.releasePlan);
    await _tapKey(tester, 'mm-release-bundle-snapshot');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(find.text('바뀐 내용이 없습니다. (Validation)'), findsOneWidget);
    expect(backend.count(MmReadMethodB.releasePlan), plans);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑨ 미리보기 실행: 쓰기 0 · 다시 읽기 0 · 준비 상태 · 막힌 이유 · 산출물 · 바뀔 자리', (
    tester,
  ) async {
    final backend = _Backend({
      MmWriteMethod.releaseBuildDryRun: (params) =>
          _writeOk('release_build_dry_run_blocked', params, dryRun: true),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-release');
    // 실제 빌드는 꺼진 채 서버 사유.
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    expect(
      _popoverTexts(
        tester,
      ).where((text) => text.startsWith('사용자 PC 실행 전용 · 별도 승인')),
      isNotEmpty,
    );
    final plans = backend.count(MmReadMethodB.releasePlan);
    await _tapKey(tester, 'mm-release-dry-run');
    expect(backend.paramsOf(MmWriteMethod.releaseBuildDryRun), [
      {'expected_snapshot_id': _readSnapshot},
    ]);
    final result = find.byKey(const ValueKey('mm-release-dry-run-result'));
    expect(result, findsOneWidget);
    expect(
      find.descendant(of: result, matching: find.text('아직 실행할 수 없음')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: result,
        matching: find.text('① 배포 점검: 확인하지 않은 경고가 1개 있습니다.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: result,
        matching: find.textContaining(
          'synthetic-release.zip',
          findRichText: true,
        ),
      ),
      findsWidgets,
    );
    expect(backend.writeMethods, {MmWriteMethod.releaseBuildDryRun});
    expect(backend.count(MmReadMethodB.releasePlan), plans);
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑨ 늦게 온 미리보기 응답은 쓰기 뒤(자료가 바뀌면) 버린다', (tester) async {
    final pending = Completer<Object?>();
    final backend = _Backend({
      MmReadMethodB.releasePlan: (_) => _page(_releasePlan({'snapshot': null})),
      MmWriteMethod.releaseBuildDryRun: (_) => pending.future,
      MmWriteMethod.bundleSet: (params) => _writeOk(
        'release_bundle_set_checked',
        params,
        edit: (data) => data['view'] = _releasePlan({'snapshot': true}),
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-release');
    await tester.tap(find.byKey(const ValueKey('mm-release-dry-run')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('mm-release-dry-run-loading')),
      findsOneWidget,
    );
    // 진행 막대가 도는 동안은 pumpAndSettle 대신 가짜 시간만 넘긴다.
    await tester.tap(find.byKey(const ValueKey('mm-release-bundle-snapshot')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('mm-write-confirm-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(backend.paramsOf(MmWriteMethod.bundleSet), hasLength(1));
    // 쓰기 뒤 자료가 바뀌어 진행 중 미리보기는 버려졌다(진행 막대도 사라짐).
    expect(
      find.byKey(const ValueKey('mm-release-dry-run-loading')),
      findsNothing,
    );
    pending.complete(
      _writeOk(
        'release_build_dry_run_ready',
        backend.paramsOf(MmWriteMethod.releaseBuildDryRun).single,
        dryRun: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mm-release-dry-run-result')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑧ 미리보기 실행: 고른 단계 · 본 snapshot · 결과 · 실제 실행은 꺼진 채 사유', (
    tester,
  ) async {
    final plan = _bData(MmReadMethodB.updatePlan);
    final step = (plan['steps'] as List).first as Map;
    plan['steps'] = [
      for (var number = 1; number <= 3; number++)
        {
          ...step,
          'number': number,
          'title': '서버 단계 $number',
          'state': 'unknown',
          'status': _status('unknown', '실행 기록 없음'),
        },
    ];
    final backend = _Backend({
      MmReadMethodB.updatePlan: (_) => _page(plan),
      MmWriteMethod.updateStepDryRun: (params) =>
          _writeOk('update_step_dry_run_blocked', params, dryRun: true),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-updates');
    for (var number = 1; number <= 3; number++) {
      expect(_button(tester, 'mm-update-run-$number').onPressed, isNull);
    }
    expect(_popoverTexts(tester), contains('사용자 PC 실행 전용 · 별도 승인'));
    await _tapKey(tester, 'mm-update-step-3');
    await _tapKey(tester, 'mm-update-dry-run');
    expect(backend.paramsOf(MmWriteMethod.updateStepDryRun), [
      {'step_number': 3, 'expected_snapshot_id': _readSnapshot},
    ]);
    final result = find.byKey(const ValueKey('mm-update-dry-run-result'));
    expect(
      find.descendant(of: result, matching: find.text('앞 단계 ②가 아직 끝나지 않았습니다.')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: result,
        matching: find.text('synthetic/update_step --step=3 --check'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: result,
        matching: find.text(
          '미리보기는 아무것도 쓰지 않습니다. 실제 실행은 사용자 PC에서 따로 승인한 뒤에만 합니다.',
        ),
      ),
      findsOneWidget,
    );
    // 다른 단계를 고르면 그 단계 결과가 아니므로 보이지 않는다.
    await _tapKey(tester, 'mm-update-step-1');
    expect(result, findsNothing);
    expect(backend.writeMethods, {MmWriteMethod.updateStepDryRun});
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('① 경고 확인: 사유 → 확인 대화상자 → 본 ① snapshot으로 쓰고 다시 읽는다', (
    tester,
  ) async {
    var acknowledged = <Map<String, Object?>>[];
    Map<String, dynamic> overview() {
      final data = _bData(MmReadMethodB.overview);
      final group = (data['groups'] as List).first as Map;
      final item = (group['items'] as List).first as Map;
      group['items'] = [
        {
          ...item,
          'id': 'synthetic_warn',
          'name': '합성 경고',
          'status': _status('warn', '합성 경고'),
        },
      ];
      data['acknowledged'] = acknowledged;
      return data;
    }

    final backend = _Backend({
      MmReadMethodB.overview: (_) => _page(overview()),
      MmWriteMethod.checksAcknowledge: (params) {
        acknowledged = [
          {'check_id': params['check_id'], 'reason': params['reason']},
        ];
        return _writeOk(
          'checks_acknowledge',
          params,
          edit: (data) => data['view'] = overview(),
        );
      },
    });
    await _pump(tester, backend);
    final overviews = backend.count(MmReadMethodB.overview);
    await _tapKey(tester, 'mm-ack-open-synthetic_warn');
    await _enter(tester, 'mm-ack-reason-synthetic_warn', '  다음 패치 뒤 다시 본다 ');
    await _tapKey(tester, 'mm-ack-synthetic_warn');
    expect(_confirmText(tester, 'mm-write-confirm-what-0'), '확인함 기록 · 합성 경고');
    expect(_confirmText(tester, 'mm-write-confirm-what-1'), '다음 패치 뒤 다시 본다');
    expect(_confirmText(tester, 'mm-write-confirm-where'), _records);
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(backend.paramsOf(MmWriteMethod.checksAcknowledge), [
      {
        'check_id': 'synthetic_warn',
        'reason': '다음 패치 뒤 다시 본다',
        'expected_snapshot_id': _readSnapshot,
      },
    ]);
    expect(backend.count(MmReadMethodB.overview), greaterThan(overviews));
    expect(find.textContaining('다음 패치 뒤 다시 본다'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑥ 승인 · 보류: 목록 snapshot · 사유 · 확인 대화상자 · 등급 미확인은 사유 필수', (
    tester,
  ) async {
    final changes = _bData(MmReadMethodB.changes);
    final change = (changes['changes'] as List).first as Map;
    changes['changes'] = [
      {...change, 'id': 'chg_l1', 'level': 'L1', 'target': '대상 가'},
      {...change, 'id': 'chg_none', 'level': null, 'target': '대상 나'},
    ];
    final backend = _Backend({
      MmReadMethodB.changes: (_) => _page(changes),
      MmWriteMethod.changesApprove: (params) => _writeOk(
        'changes_approve_single',
        params,
        edit: (data) => data['changes'] = [
          for (final id in params['change_ids']! as List)
            {
              ...((data['changes'] as List).first as Map),
              'id': id,
              'state': 'approved',
              'reason': params['reason'],
            },
        ],
      ),
      MmWriteMethod.changesHold: (params) => _writeOk(
        'changes_hold',
        params,
        edit: (data) => data['change'] = {
          ...(data['change'] as Map),
          'id': params['change_id'],
          'state': 'held',
          'reason': params['reason'],
        },
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-diff');
    // 등급 미확인: 사유가 비면 승인 꺼짐(서버 규칙과 같다).
    await _tapKey(tester, 'mm-diff-row-chg_none');
    expect(_button(tester, 'mm-diff-approve').onPressed, isNull);
    await _tapKey(tester, 'mm-diff-hold');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(backend.paramsOf(MmWriteMethod.changesHold), [
      {
        'change_id': 'chg_none',
        'reason': null,
        'expected_snapshot_id': _readSnapshot,
      },
    ]);
    await _tapKey(tester, 'mm-diff-row-chg_l1');
    await _enter(tester, 'mm-diff-reason', '원천 확인');
    await _tapKey(tester, 'mm-diff-approve');
    expect(
      _confirmText(tester, 'mm-write-confirm-what-0'),
      startsWith('승인 · 대상 가'),
    );
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(backend.paramsOf(MmWriteMethod.changesApprove), [
      {
        'change_ids': ['chg_l1'],
        'reason': '원천 확인',
        'expected_snapshot_id': _readSnapshot,
      },
    ]);
    expect(backend.writeMethods, {
      MmWriteMethod.changesHold,
      MmWriteMethod.changesApprove,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('꺼진 쓰기는 꺼진 채 서버 사유: 별명(D4) · 항목 이름(D3) · 쓰기 RPC 0', (
    tester,
  ) async {
    final backend = _Backend();
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    await _tapKey(tester, 'mm-summary-detail');
    await _tapKey(tester, 'mm-detail-aliases');
    expect(_button(tester, 'mm-aliases-add').onPressed, isNull);
    expect(
      _popoverTexts(tester),
      contains('별명 단독 금지 목록 검토(CM) 완료 전에는 별명을 쓰지 않습니다.'),
    );
    await _tapKey(tester, 'mm-rail-items');
    await _tapKey(tester, 'mm-items-row-gift_a');
    expect(_popoverTexts(tester), contains('항목 이름을 수동으로 저장할 경로가 아직 없습니다.'));
    expect(backend.writeMethods, isEmpty);
    expect(backend.paramsOf(MmReadMethod.capabilities), isEmpty);
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });
}
