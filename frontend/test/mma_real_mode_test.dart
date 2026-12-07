// MMA 실제 모드 시험(가짜 백엔드 — `DeveloperToolServices.forClient`가 고르는 계약 source 그대로). 커밋된 contracts fixture를 직접
// 읽어 기본 응답으로 쓰고, 시험마다 메서드 응답을 바꾼다.
// - 이어 읽기(3페이지 → 한 목록, total · facet 수는 서버 값 — 일부러 행 수와 다르게), 조건이 바뀌면 처음부터 · 늦게 온 응답 버림,
//   StaleSnapshot 한 번 → 처음부터 다시 읽어 성공, 두 번 → 오류 상태(다시 읽기), 서버 facet 칩 그대로, 분류 하나만, server 인자,
//   검색어 200자 제한, partial 배지 + 사유 10종, unavailable 빈 상태, 쓰기 버튼 꺼짐 + capabilities 사유, A 밖 탭은 준비 전 그대로,
//   ④ · ⑦ 기존 호출 보존, A 9개 밖 새 RPC 0, 실제 모드 예시 자료 0.
// 실제 시간 대기 0(Completer · 즉시 끝나는 Future, 진행 표시가 도는 동안은 pump만).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_contract_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

final _readFixture = _json(
  '../contracts/fixtures/developer_tools_metadata_read_v1.json',
);
final _m1Fixture = _json(
  '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
);

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// 읽기 9 메서드 fixture 응답(method → envelope).
final Map<String, Object?> _readResponses = {
  for (final item in _readFixture['cases'] as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
};

/// 기존 새 6 메서드 fixture 응답(④ · ⑦).
final Map<String, Object?> _m1Responses = {
  for (final item in _m1Fixture['responses'] as List)
    (item as Map)['method'] as String: item['message'],
};

/// MMB: B 읽기 9 메서드 기본 응답(커밋된 B fixture 첫 9 사례 — method마다 하나).
final Map<String, Object?> _bResponses = {
  for (final item
      in (_json(
                '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
              )['cases']
              as List)
          .take(9))
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
};

/// MMC: 쓰기 표 기본 응답(기록 쓰기 꺼짐 사례 — 지금 화면과 같은 모양, 미리보기 실행 2개만 켜짐).
final Map<String, Object?> _writeResponses = {
  MmWriteMethod.capabilities:
      (_json(
                '../contracts/developer-tools-metadata-write-v1.fixtures.json',
              )['cases']
              as List)
          .cast<Map>()
          .firstWhere(
            (item) => item['id'] == 'write_capabilities_no_user_folder',
          )['response'],
};

Map<String, dynamic> _fixtureData(String method) =>
    _copy(((_readResponses[method]! as Map)['result'] as Map)['data']);

/// 성공 Page envelope.
Map<String, Object?> _ok(
  Object? data, {
  String availability = 'available',
  List<String> reasons = const [],
}) => {
  'version': 1,
  'ok': true,
  'result': {
    'schema_version': 1,
    'availability': availability,
    'snapshot_id': 'a' * 64,
    'state_revision': null,
    'data': data,
    'unavailable_reasons': reasons,
  },
};

Map<String, Object?> _error(String type) => {
  'version': 1,
  'ok': false,
  'error': {'type': type, 'message': '시험 오류'},
};

Map<String, Object?> _facet(String id, String label, int? count) => {
  'id': id,
  'label': label,
  'count': count,
};

/// fixture 첫 학생 행을 본으로 id · 이름만 바꾼다.
Map<String, Object?> _student(String id, String name) {
  final rows = _fixtureData(MmReadMethod.studentsList)['rows'] as List;
  return _copy(rows.first)
    ..['student_id'] = id
    ..['name'] = name;
}

Map<String, Object?> _studentList(
  List<Map<String, Object?>> rows, {
  String? next,
  int? total,
  List<Map<String, Object?>>? filters,
  List<Map<String, Object?>> categories = const [],
}) => {
  'rows': rows,
  'next_cursor': next,
  'total': total ?? rows.length,
  'filters':
      filters ??
      [
        _facet('needs_review', '검토 필요', 99),
        _facet('missing_ui', 'UI 자산 없음', null),
        _facet('has_alias', '별명 있음', 7),
      ],
  'categories': categories,
};

/// fixture 첫 아이템 행을 본으로 바꾼다.
Map<String, Object?> _item(
  String id, {
  String category = 'gift',
  String? name = '이름',
  String nameState = 'korean',
}) {
  final rows = _fixtureData(MmReadMethod.itemsList)['rows'] as List;
  return _copy(rows.first)
    ..['item_id'] = id
    ..['category'] = category
    ..['name'] = name
    ..['name_state'] = nameState;
}

typedef _Handler = FutureOr<Object?> Function(Map<String, Object?> params);

/// 실제 백엔드 자리: 레거시 20 메서드(`call`) + envelope 전송(새 6 메서드 · 읽기 9 메서드). 보낸 요청을 남긴다.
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

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    requests.add(jsonDecode(jsonEncode(request)) as Map<String, Object?>);
    final method = request['method']! as String;
    final params = (request['params']! as Map).cast<String, Object?>();
    final handler = handlers[method];
    final response = handler != null
        ? await handler(params)
        : _readResponses[method] ??
              _m1Responses[method] ??
              _bResponses[method] ??
              _writeResponses[method];
    if (response == null) throw StateError('Unexpected $method');
    return jsonDecode(jsonEncode(response));
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    legacy.add(method);
    if (method == 'metadata.debug.get') {
      return {
        'student_id': params['student_id'],
        'display_name': '가상 가',
        'template_name': 'test_a.png',
        'server': 'KR',
        'assets': {
          'portrait': true,
          'portrait_asset': null,
          'eleph': false,
          'eleph_asset': null,
          'match_found': 0,
          'match_total': 1,
        },
        'forms': <dynamic>[],
        'form_count': 0,
        'fields': <dynamic>[],
      };
    }
    throw StateError('Unexpected legacy $method');
  }
}

/// Mock 대표 문자열(실제 모드에는 offstage 포함 어디에도 없어야 한다).
const _mockStrings = [
  '레이사(매지컬)',
  'student_10112',
  '매지컬 레이사',
  'item_weapon_part_1',
  'Weapon Parts (T1)',
  'jp-1.73.0-e2baf70e',
  'jp-1.74.0-91c3d05a',
  r'D:\ba-client-data',
  'v7.0.3 (jp-1.72.1)',
  'calc-jp-1.74.0',
  'BlueArchive_JP',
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
  bool settle = true,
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
  if (settle) await tester.pumpAndSettle();
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool settle = true,
}) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await tester.pump();
}

MmFilterChip _chip(WidgetTester tester, String key) =>
    tester.widget<MmFilterChip>(find.byKey(ValueKey(key)));

Finder _keysStarting(String prefix) => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith(prefix),
);

/// 화면의 (i) 팝오버 본문 글(열지 않아도 위젯에 있다).
List<String> _popoverTexts(WidgetTester tester) => [
  for (final popover in tester.widgetList<InfoPopover>(
    find.byType(InfoPopover, skipOffstage: false),
  ))
    for (final child in popover.children)
      if (child is InfoPopoverText && child.text != null) child.text!,
];

void main() {
  test('forClient: envelope 전송이 있으면 실제 모드 source는 읽기 9 메서드 계약 source다', () {
    final services = DeveloperToolServices.forClient(_Backend());
    expect(services.preview, isA<ContractMetadataPreviewSource>());
    expect(services.preview.isPreview, isFalse);
    expect(services.preview.writable, isFalse);
  });

  testWidgets('이어 읽기: 3페이지 → 한 목록, total · facet 수는 서버 값 그대로', (tester) async {
    final backend = _Backend({
      MmReadMethod.studentsList: (params) => switch (params['cursor']) {
        null => _ok(
          _studentList(
            [_student('s1', '학생 일'), _student('s2', '학생 이')],
            next: 'p2',
            total: 42,
          ),
        ),
        'p2' => _ok(
          _studentList(
            [_student('s3', '학생 삼'), _student('s4', '학생 사')],
            next: 'p3',
            total: 42,
          ),
        ),
        _ => _ok(_studentList([_student('s5', '학생 오')], total: 42)),
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');

    final pages = backend.paramsOf(MmReadMethod.studentsList);
    expect([for (final page in pages) page['cursor']], [null, 'p2', 'p3']);
    expect({for (final page in pages) page['limit']}, {200});
    expect(_keysStarting('mm-student-row-'), findsNWidgets(5));
    expect(find.text('표시 5 / 전체 42'), findsOneWidget);
    // 칩은 서버 facet 그대로(수를 다시 세지 않는다 — 99 · '—' · 7).
    expect(_keysStarting('mm-students-filter-'), findsNWidgets(3));
    expect(_chip(tester, 'mm-students-filter-needs_review').count, '99');
    expect(_chip(tester, 'mm-students-filter-missing_ui').count, '—');
    expect(_chip(tester, 'mm-students-filter-has_alias').count, '7');
    expect(_chip(tester, 'mm-students-filter-has_alias').label, '별명 있음');
    expect(tester.takeException(), isNull);
  });

  testWidgets('조건이 바뀌면 처음부터 읽고, 늦게 온 앞 요청 결과는 버린다', (tester) async {
    final slow = Completer<Object?>();
    final backend = _Backend({
      MmReadMethod.studentsList: (params) {
        if ((params['filter_ids']! as List).isNotEmpty) {
          return _ok(_studentList([_student('filtered', '필터 결과')]));
        }
        if (params['query'] == '' &&
            params['cursor'] == null &&
            !slow.isCompleted) {
          return slow.future;
        }
        if (params['query'] == '나중' && params['cursor'] == null) {
          return _ok(_studentList([_student('new_one', '새 조건')], next: 'q2'));
        }
        if (params['cursor'] == 'q2') {
          return _ok(_studentList([_student('new_two', '새 조건 둘')]));
        }
        throw StateError('Unexpected params $params');
      },
    });
    await _pump(tester, backend, settle: false);
    await tester.pump();
    await _tapKey(tester, 'mm-rail-students', settle: false);
    expect(find.byKey(const ValueKey('mm-students-loading')), findsWidgets);

    await _enter(tester, 'mm-students-search', '나중');
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('mm-student-row-new_one')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-student-row-new_two')),
      findsOneWidget,
    );

    // 앞 조건(검색어 없음)의 늦은 응답이 와도 새 조건 화면을 덮지 않는다.
    slow.complete(_ok(_studentList([_student('stale_one', '늦은 응답')])));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('mm-student-row-stale_one')),
      findsNothing,
    );
    expect(find.text('표시 2 / 전체 1'), findsOneWidget);

    // 필터를 바꾸면 cursor null부터 다시(필터 id는 받은 그대로).
    await _tapKey(tester, 'mm-students-filter-has_alias');
    final last = backend.paramsOf(MmReadMethod.studentsList).last;
    expect(last['cursor'], isNull);
    expect(last['query'], '나중');
    expect(last['filter_ids'], ['has_alias']);
    expect(
      find.byKey(const ValueKey('mm-student-row-filtered')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('mm-student-row-new_one')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('StaleSnapshot 한 번이면 처음부터 다시 읽어 끝까지 보인다', (tester) async {
    var staleLeft = 1;
    final backend = _Backend({
      MmReadMethod.studentsList: (params) {
        if (params['cursor'] == null) {
          return _ok(_studentList([_student('a1', '첫 줄')], next: 'n2'));
        }
        if (staleLeft > 0) {
          staleLeft -= 1;
          return _error('StaleSnapshot');
        }
        return _ok(_studentList([_student('a2', '둘째 줄')]));
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    expect(
      [
        for (final page in backend.paramsOf(MmReadMethod.studentsList))
          page['cursor'],
      ],
      [null, 'n2', null, 'n2'],
    );
    expect(find.byKey(const ValueKey('mm-student-row-a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-student-row-a2')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-students-stale')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('StaleSnapshot이 두 번이면 목록 자리에 오류 상태 + 다시 읽기', (tester) async {
    var stale = true;
    final backend = _Backend({
      MmReadMethod.studentsList: (params) {
        if (params['cursor'] == null) {
          return _ok(_studentList([_student('b1', '첫 줄')], next: 'n2'));
        }
        return stale
            ? _error('StaleSnapshot')
            : _ok(_studentList([_student('b2', '둘째 줄')]));
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    expect(backend.paramsOf(MmReadMethod.studentsList), hasLength(4));
    expect(find.byKey(const ValueKey('mm-students-stale')), findsOneWidget);
    expect(find.text('다시 읽기 필요'), findsOneWidget);
    expect(_keysStarting('mm-student-row-'), findsNothing);

    stale = false;
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mm-students-stale')),
        matching: find.text('다시 읽기'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mm-students-stale')), findsNothing);
    expect(find.byKey(const ValueKey('mm-student-row-b2')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server 인자(전체 · KR · JP) · 검색어 200자 제한 · 분류 칩도 서버 것', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethod.studentsList: (params) => _ok(
        _studentList(
          [_student('c1', '학생')],
          categories: [_facet('school_x', '서버 분류', 3)],
        ),
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    expect(backend.paramsOf(MmReadMethod.studentsList).last['server'], 'all');

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mm-students-server')),
        matching: find.text('KR'),
      ),
    );
    await tester.pumpAndSettle();
    expect(backend.paramsOf(MmReadMethod.studentsList).last['server'], 'kr');
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mm-students-server')),
        matching: find.text('JP'),
      ),
    );
    await tester.pumpAndSettle();
    expect(backend.paramsOf(MmReadMethod.studentsList).last['server'], 'jp');

    await _enter(tester, 'mm-students-search', '가' * 250);
    await tester.pumpAndSettle();
    final query = backend.paramsOf(MmReadMethod.studentsList).last['query']!;
    expect((query as String).runes.length, 200);
    expect(
      backend
          .paramsOf(MmReadMethod.studentsList)
          .every((params) => (params['query']! as String).runes.length <= 200),
      isTrue,
    );

    await _tapKey(tester, 'mm-students-category-school_x');
    expect(backend.paramsOf(MmReadMethod.studentsList).last['category_ids'], [
      'school_x',
    ]);
    expect(_chip(tester, 'mm-students-category-school_x').count, '3');
    expect(tester.takeException(), isNull);
  });

  testWidgets('③ 분류는 하나만 · 분류 칸 · 필터 칩 · 수는 서버 그대로 · 이름 없으면 id 복제 0', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethod.itemsList: (params) => _ok({
        'rows': [
          _item('item_named', name: '이름 있음'),
          _item('item_nameless', name: null, nameState: 'id_only'),
        ],
        'next_cursor': null,
        'total': 9,
        'filters': [
          _facet('missing_icon', '아이콘 없음(서버)', 4),
          _facet('unknown', '미검증', 8),
        ],
        'categories': [
          _facet('gift', '선물(서버)', 5),
          _facet('currency', '재화(서버)', 0),
        ],
        'new_count': null,
      }),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-items');
    expect(backend.paramsOf(MmReadMethod.itemsList).single, {
      'query': '',
      'filter_ids': <String>[],
      'category_ids': <String>[],
      'cursor': null,
      'limit': 200,
    });
    // 분류 칸 = 전체 + 서버 2개(프론트 11칸 고정 0), 수는 서버 값.
    expect(_keysStarting('mm-items-category-'), findsNWidgets(3));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-items-categories')),
        matching: find.text('선물(서버)'),
      ),
      findsOneWidget,
    );
    expect(find.text('9'), findsWidgets);
    expect(_keysStarting('mm-items-filter-'), findsNWidgets(2));
    expect(_chip(tester, 'mm-items-filter-unknown').count, '8');
    expect(find.text('전체 9 · 신규 —'), findsOneWidget);

    await _tapKey(tester, 'mm-items-category-gift');
    expect(backend.paramsOf(MmReadMethod.itemsList).last['category_ids'], [
      'gift',
    ]);
    await _tapKey(tester, 'mm-items-category-currency');
    expect(backend.paramsOf(MmReadMethod.itemsList).last['category_ids'], [
      'currency',
    ]);
    await _tapKey(tester, 'mm-items-category-all');
    expect(
      backend.paramsOf(MmReadMethod.itemsList).last['category_ids'],
      isEmpty,
    );
    await _tapKey(tester, 'mm-items-filter-missing_icon');
    expect(backend.paramsOf(MmReadMethod.itemsList).last['filter_ids'], [
      'missing_icon',
    ]);

    // name=null이면 id는 id 칸에만 있다(이름 칸은 '—').
    final nameless = find.byKey(const ValueKey('mm-items-row-item_nameless'));
    expect(
      find.descendant(of: nameless, matching: find.text('item_nameless')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: nameless, matching: find.text('id 그대로')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: nameless, matching: find.text('확인되지 않음')),
      findsWidgets,
      reason: 'scan_state unknown',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial: "일부 확인 전" 배지 + 사유 10종 고정 문구, unavailable: 빈 상태 + 사유', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethod.studentsList: (params) => _ok(
        _studentList([_student('d1', '학생')]),
        availability: 'partial',
        reasons: [for (final reason in MmUnavailableReason.aPage) reason.wire],
      ),
      MmReadMethod.itemsList: (params) => _ok(
        null,
        availability: 'unavailable',
        reasons: ['inventory_unavailable'],
      ),
      MmReadMethod.sourcesGet: (params) => _ok(
        null,
        availability: 'unavailable',
        reasons: ['store_status_unavailable'],
      ),
    });
    await _pump(tester, backend);
    // 도구 머리: fixture status는 partial(checks_not_implemented).
    expect(
      tester
          .widget<Tooltip>(find.byKey(const ValueKey('mm-partial-head')))
          .message,
      '배포 점검 기능이 아직 준비되지 않았습니다.',
    );
    expect(find.text('아직 검증되지 않았습니다.'), findsWidgets);

    await _tapKey(tester, 'mm-rail-students');
    expect(
      tester
          .widget<Tooltip>(find.byKey(const ValueKey('mm-partial-students')))
          .message,
      _reasonTexts.join('\n'),
    );
    expect(find.text('일부 확인 전'), findsWidgets);
    final texts = _popoverTexts(tester);
    for (final text in _reasonTexts) {
      expect(texts, contains(text));
    }
    expect(find.byKey(const ValueKey('mm-student-row-d1')), findsOneWidget);

    await _tapKey(tester, 'mm-rail-items');
    expect(find.byKey(const ValueKey('mm-unavailable-items')), findsOneWidget);
    expect(find.text('아이템 카탈로그를 읽을 수 없습니다.'), findsOneWidget);
    expect(find.text('백엔드 준비 전'), findsWidgets);

    await _tapKey(tester, 'mm-rail-sources');
    expect(find.byKey(const ValueKey('mm-unavailable-checks')), findsOneWidget);
    expect(find.text('저장소 상태를 확인할 수 없습니다.'), findsWidgets);
    // 기존 칸(store.status)은 그대로.
    expect(
      find.byKey(const ValueKey('metadata-manager-store-connected')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('쓰기 버튼은 모두 꺼져 있고 (i) 사유는 서버 쓰기 표(write.capabilities) 그대로', (
    tester,
  ) async {
    // MMC: 쓰기 버튼은 쓰기 표만 본다(A capabilities는 부르지 않는다).
    Map<String, Object?> capabilities() => {
      for (final capability in MmWriteCapability.values)
        capability.wire: {
          'enabled': false,
          'disabled_reason': 'R:${capability.wire}',
          'storage': {'kind': 'none', 'display': null},
        },
    };
    final backend = _Backend({
      MmWriteMethod.capabilities: (params) => _ok(capabilities()),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    await _tapKey(tester, 'mm-summary-detail');
    expect(
      tester
          .widget<MmButton>(find.byKey(const ValueKey('mm-detail-forms-edit')))
          .onPressed,
      isNull,
    );
    expect(_popoverTexts(tester), contains('R:forms_edit'));
    await _tapKey(tester, 'mm-detail-aliases');
    expect(
      tester
          .widget<MmButton>(find.byKey(const ValueKey('mm-aliases-add')))
          .onPressed,
      isNull,
    );
    expect(_popoverTexts(tester), contains('R:aliases_edit'));

    await _tapKey(tester, 'mm-rail-items');
    await _tapKey(tester, 'mm-items-row-gift_a');
    expect(_popoverTexts(tester), contains('R:item_names_edit'));

    await _tapKey(tester, 'mm-rail-install-links');
    await _tapKey(tester, 'mm-rail-updates');
    await _tapKey(tester, 'mm-rail-release');
    final texts = _popoverTexts(tester);
    expect(
      texts.where((text) => text.startsWith('R:installations_edit')),
      isNotEmpty,
    );
    expect(texts, contains('R:update_execute'));
    expect(
      texts.where((text) => text.startsWith('R:release_build')),
      isNotEmpty,
    );
    // 쓰기 RPC 0: 보낸 요청은 모두 읽기다(MMB: A 9 + B 9 + 기존 6, MMC: 쓰기 표 1).
    final sent = backend.requests.map((request) => request['method']).toSet();
    expect(
      sent,
      everyElement(
        isIn({
          ...MmReadMethod.all,
          ...MmReadMethodB.all,
          ..._m1Responses.keys,
          MmWriteMethod.capabilities,
        }),
      ),
    );
    expect(sent, contains(MmWriteMethod.capabilities));
    expect(sent, isNot(contains(MmReadMethod.capabilities)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('MMB: B 탭은 B 읽기로 · ④ · ⑦ 기존 호출 보존 · 새 RPC = A 9 + B 9 · 예시 자료 0', (
    tester,
  ) async {
    final backend = _Backend();
    await _pump(tester, backend);
    // MMB: ① 배포 점검은 B `overview.get`(fixture = 모름 1 · partial) — 배포 가능 문구 0.
    expect(find.textContaining('배포할 수 있습니다'), findsNothing);
    expect(find.byKey(const ValueKey('mm-partial-overview')), findsOneWidget);
    for (final tab in [
      'items',
      'install-links',
      'recognition',
      'diff',
      'sources',
      'updates',
      'release',
    ]) {
      await _tapKey(tester, 'mm-rail-$tab');
      expect(tester.takeException(), isNull, reason: tab);
    }
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    await _tapKey(tester, 'mm-summary-detail');
    expect(find.byKey(const ValueKey('mm-detail-record')), findsOneWidget);
    await _tapKey(tester, 'mm-students-back');
    await _tapKey(tester, 'mm-summary-gifts');
    expect(find.byKey(const ValueKey('mm-partial-gifts')), findsOneWidget);
    await _tapKey(tester, 'mm-students-back');
    await _tapKey(tester, 'mm-summary-growth');
    expect(find.byKey(const ValueKey('mm-partial-growth')), findsOneWidget);

    final methods = backend.requests.map((request) => request['method']);
    // MMB: B 읽기 9개를 모두 부른다(⑤ 미리보기 없음 — 행을 고르지 않았다).
    expect(methods.toSet(), containsAll(MmReadMethodB.all));
    // ④ · ⑦ 기존 호출 그대로(인자 그대로).
    for (final method in [
      'store.status',
      'store.versions',
      'asset_map.list',
      'asset_map.check',
    ]) {
      expect(methods, contains(method), reason: method);
    }
    expect(backend.paramsOf('asset_map.check').first, {'scope': 'all'});
    // 새 RPC는 A 9 + B 9개 + 쓰기 표 1(MMC)뿐, 쓰기 0, ②는 metadata.debug.list · metadata.source.view를 부르지 않는다.
    expect(
      methods.toSet().difference({
        ...MmReadMethod.all,
        ...MmReadMethodB.all,
        MmWriteMethod.capabilities,
        'store.status',
        'store.versions',
        'store.diff',
        'asset_map.list',
        'asset_map.check',
      }),
      isEmpty,
    );
    expect(methods, isNot(contains('metadata.source.view')));
    expect(backend.legacy, isNot(contains('metadata.debug.list')));
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑦ 실제 모드: 기존 칸 + sources.get(최신 · 키 · 자료 종류 · 검증 · 생성 파일)', (
    tester,
  ) async {
    final backend = _Backend();
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-sources');
    expect(backend.paramsOf(MmReadMethod.sourcesGet), [<String, Object?>{}]);
    expect(
      find.byKey(const ValueKey('metadata-manager-store-connected')),
      findsOneWidget,
    );
    expect(find.text('— · 확인되지 않음'), findsOneWidget);
    expect(find.text('— · 확인되지 않음(값은 받지 않음)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-sources-kinds-empty')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-sources-checks-real')),
      findsOneWidget,
    );
    expect(find.text('출처 검증'), findsOneWidget);
    expect(find.text('학생 카탈로그 생성 영수증'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-partial-sources')), findsOneWidget);
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('계약 위반 응답은 "계약 불일치"로 보이고 화면이 값을 지어내지 않는다', (tester) async {
    final backend = _Backend({
      MmReadMethod.studentsList: (params) {
        final data = _studentList([_student('e1', '학생')]);
        (data['rows']! as List<Map<String, Object?>>).first['kr'] = 'soon';
        return _ok(data);
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    expect(find.byKey(const ValueKey('mm-students-error')), findsOneWidget);
    expect(find.text('계약 불일치'), findsOneWidget);
    expect(_keysStarting('mm-student-row-'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// 닫힌 사유 10종 한국어 뜻(wire-contract.md 표 순서 = enum 순서).
final _reasonTexts = [
  for (final reason in MmUnavailableReason.aPage) reason.text,
];
