// MTW 실제 모드 시험(가짜 백엔드 — `DeveloperToolServices.forClient`가 고르는 계약 source 그대로): ⑤ 세 번째 보기 "생성 검수(초안)".
// 커밋된 contracts fixture(A · B · M1 · 생성 검수 — 생성 검수 fixture는 `contracts/` 바로 아래)를 직접 읽어 기본 응답으로 쓰고,
// 시험마다 `generation.get` 응답을 바꾼다.
// - 고를 때만 읽는다 · 첫 요청 7 params · 고정 안내 · 적용 · 승격 · 설치 버튼 0 · 쓰기 RPC 0 · RPC = A 9 + B 9 + 생성 검수 1(+ 기존 6).
// - 더 보기 2 ~ 3페이지(total · facet은 서버 값, 더 보기는 목록 snapshot과 함께), 조건이 바뀌면 처음부터 · 늦은 응답 버림,
//   StaleSnapshot 한 번 → 처음부터, 두 번 → 오류 + 다시 읽기.
// - ⑤ 공용 비교 위치(템플릿 목록 ↔ 생성 검수) · `target.other`는 요청에서 빼고 안내.
// - 미리보기 정상 · 차단 5종 · 실패여도 목록 유지 · 목록 밖 선택 · NotFound · 고른 중 StaleSnapshot.
// - parity different 경고 · null SHA '—' · coverage 32 · 인벤토리 이동 · 원본 없음 사유 · 실제 모드 예시 자료 0.
// - Mock 미리보기(2페이지 · 상태 3 · parity 3 · 커버리지 일부 · 합성 PNG · 실패 장면 · NotFound 없음) · 빈 Mock(백엔드 준비 전).
// 실제 시간 대기 0(Completer · 즉시 끝나는 Future).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_template_png.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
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
final _generationFixture = _json(
  '../contracts/developer-tools-metadata-generation-v1.fixtures.json',
);
final _writeFixture = _json(
  '../contracts/developer-tools-metadata-write-v1.fixtures.json',
);

final _m1Methods = {
  for (final item in _m1Fixture['responses'] as List)
    (item as Map)['method'] as String,
};

/// 기본 응답: A 9 · B 9(첫 9 사례 — method마다 하나) · 기존 6 · MMC 쓰기 표(기록 쓰기 꺼짐 사례).
final Map<String, Object?> _defaults = {
  for (final item in _aFixture['cases'] as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item in (_bFixture['cases'] as List).take(9))
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item in _m1Fixture['responses'] as List)
    (item as Map)['method'] as String: item['message'],
  MmWriteMethod.capabilities: (_writeFixture['cases'] as List)
      .cast<Map>()
      .firstWhere(
        (item) => item['id'] == 'write_capabilities_no_user_folder',
      )['response'],
};

/// 생성 검수 정상 fixture 하나의 사본.
Map<String, dynamic> _generationCase(String name) => _copy(
  (_generationFixture['valid'] as List).cast<Map>().firstWhere(
    (item) => item['name'] == name,
  )['instance'],
);

final _snapshot = 'a' * 64;

/// fixture `all_five_recipe_kinds`의 행(id로 찾는다)을 본으로 id · 이름만 바꾼다(기본 = 글꼴 초안 `fixture.2`).
Map<String, Object?> _row(
  String id, {
  String? label,
  String from = 'fixture.2',
}) {
  final rows =
      (_generationCase('all_five_recipe_kinds')['result']['data']
              as Map)['rows']
          as List;
  return _copy(rows.firstWhere((row) => (row as Map)['id'] == from))
    ..['id'] = id
    ..['label'] = label ?? '생성 $id';
}

/// fixture 미리보기 성공(1 × 1)을 [templateId] · [snapshot]으로.
Map<String, Object?> _preview(String templateId, {String? snapshot}) =>
    _copy(
        (_generationCase('preview_success')['result']['data']
            as Map)['preview'],
      )
      ..['template_id'] = templateId
      ..['snapshot_id'] = snapshot ?? _snapshot;

/// `generation.get` 응답(본 = fixture `all_five_recipe_kinds` — 커버리지 32 · facet은 fixture 그대로, 바꾼 것만 덮는다).
Map<String, Object?> _generation({
  List<Map<String, Object?>>? rows,
  int? total,
  String? next,
  List<int>? filterCounts,
  int? categoryCount,
  Object? preview,
  String? snapshot,
}) {
  final response = _generationCase('all_five_recipe_kinds');
  final result = response['result'] as Map<String, dynamic>;
  result['snapshot_id'] = snapshot ?? _snapshot;
  final data = result['data'] as Map<String, dynamic>;
  if (rows != null) data['rows'] = rows;
  data['total'] = total ?? (data['rows'] as List).length;
  data['next_cursor'] = next;
  if (filterCounts != null) {
    for (final (index, facet) in (data['filters'] as List).indexed) {
      (facet as Map)['count'] = filterCounts[index];
    }
  }
  if (categoryCount != null) {
    for (final facet in data['categories'] as List) {
      (facet as Map)['count'] = categoryCount;
    }
  }
  data['preview'] = preview;
  return response;
}

Map<String, Object?> _error(String type) => {
  'version': 1,
  'ok': false,
  'error': {'type': type, 'message': '시험 오류'},
};

typedef _Handler = FutureOr<Object?> Function(Map<String, Object?> params);

/// 생성 검수 가짜: 목록은 [rows], 미리보기는 [preview](없으면 고른 id의 정상 그림).
_Handler _generationHandler({
  required List<Map<String, Object?>> rows,
  Object? Function(Map<String, Object?> params)? preview,
}) => (params) {
  final previewId = params['preview_id'] as String?;
  return _generation(
    rows: rows,
    preview: previewId == null
        ? null
        : (preview?.call(params) ?? _preview(previewId)),
  );
};

/// 실제 백엔드 자리: 레거시(`call`) + envelope 전송(기존 6 · A 9 · B 9 · 생성 검수 1). 보낸 요청을 남긴다.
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

  List<Map<String, Object?>> get generationLists => [
    for (final params in paramsOf(MmReadMethodGeneration.get))
      if (params['preview_id'] == null) params,
  ];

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

/// Mock 대표 문자열(실제 모드에는 offstage 포함 어디에도 없어야 한다).
const _mockStrings = [
  'mock.',
  '예시 · 생성 검수 그림',
  '예시 · 합성 그림 · 실행 인식 미적용',
  '예시 · 검수 이미지 실패 장면',
  'a1b2c3d4e5f60718',
  'mock/fonts',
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
  DeveloperToolServices services, {
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    DeveloperToolApp.services(toolId: 'metadata-manager', services: services),
  );
  await tester.pumpAndSettle();
}

/// 실제 모드로 열고 ⑤ → 생성 검수(초안)로.
Future<void> _openGeneration(
  WidgetTester tester,
  _Backend backend, {
  bool settle = true,
}) async {
  await _pump(tester, DeveloperToolServices.forClient(backend));
  await _tapKey(tester, 'mm-rail-recognition');
  await tester.tap(find.text('생성 검수(초안)'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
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

/// 드롭다운([key])을 열고 [label]로 시작하는 항목을 고른다.
Future<void> _choose(WidgetTester tester, String key, String label) async {
  await _tapKey(tester, key);
  await tester.tap(find.textContaining(label).last);
  await tester.pumpAndSettle();
}

MmFilterChip _chip(WidgetTester tester, String key) =>
    tester.widget<MmFilterChip>(find.byKey(ValueKey(key)));

Finder _keysStarting(String prefix, {bool skipOffstage = true}) =>
    find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(prefix),
      skipOffstage: skipOffstage,
    );

Finder _inKey(String key, Finder matching) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: matching,
  matchRoot: true,
);

/// "표시 n / 전체 total" 줄(key는 그 Text에 있다).
String _countText(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('mm-generation-count')))
    .data!;

void main() {
  testWidgets(
    '고를 때만 읽는다 · 첫 요청 7 params · 고정 안내 · 적용 · 승격 · 설치 버튼 0 · 쓰기 RPC 0 · RPC = A 9 + B 9 + 1(+ 기존 6)',
    (tester) async {
      final backend = _Backend({
        MmReadMethodGeneration.get: _generationHandler(
          rows: [_row('gen_a'), _row('gen_b')],
        ),
      });
      await _pump(tester, DeveloperToolServices.forClient(backend));
      await _tapKey(tester, 'mm-rail-recognition');
      // ⑤를 열어도 생성 검수 요청은 없다(세 번째 보기를 고를 때만).
      expect(backend.paramsOf(MmReadMethodGeneration.get), isEmpty);
      expect(find.text('생성 검수(초안)'), findsOneWidget);
      await tester.tap(find.text('생성 검수(초안)'));
      await tester.pumpAndSettle();
      expect(backend.paramsOf(MmReadMethodGeneration.get), [
        {
          'query': '',
          'filter_ids': <Object?>[],
          'target_ids': <Object?>[],
          'cursor': null,
          'limit': 100,
          'preview_id': null,
          'snapshot_id': null,
        },
      ]);
      expect(
        find.byKey(const ValueKey('mm-generation-fixed-notice')),
        findsOneWidget,
      );
      expect(find.text('생성 검수 그림은 실행 인식에 쓰이지 않습니다.'), findsOneWidget);
      expect(_keysStarting('mm-generation-row-'), findsNWidgets(2));
      // fixture Page는 partial(사유 2) — 머리 배지 + 사유.
      expect(
        find.byKey(const ValueKey('mm-generation-partial')),
        findsOneWidget,
      );
      // 적용 · 승격 · 설치 버튼 0(행을 골라도).
      await _tapKey(tester, 'mm-generation-row-gen_a');
      for (final button in tester.widgetList<TonalButton>(
        find.descendant(
          of: find.byKey(const ValueKey('mm-generation')),
          matching: find.byType(TonalButton),
        ),
      )) {
        expect(button.label, isNot(matches(RegExp('적용|승격|설치'))));
      }
      final methods = backend.requests
          .map((request) => request['method'])
          .toSet();
      expect(
        methods.difference({
          ...MmReadMethod.all,
          ...MmReadMethodB.all,
          ..._m1Methods,
          MmReadMethodGeneration.get,
          MmWriteMethod.capabilities,
        }),
        isEmpty,
      );
      expect(backend.legacy, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('더 보기 3페이지 · total · facet은 서버 값 그대로 · 더 보기는 목록 snapshot과 함께', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethodGeneration.get: (params) => switch (params['cursor']) {
        null => _generation(
          rows: [_row('gen_a'), _row('gen_b')],
          total: 99,
          next: 'c1',
          filterCounts: [77, 5, 3],
          categoryCount: 9,
        ),
        'c1' => _generation(
          rows: [_row('gen_c'), _row('gen_d')],
          total: 99,
          next: 'c2',
          filterCounts: [77, 5, 3],
        ),
        _ => _generation(
          rows: [_row('gen_e')],
          total: 99,
          filterCounts: [77, 5, 3],
        ),
      },
    });
    await _openGeneration(tester, backend);
    expect(_keysStarting('mm-generation-row-'), findsNWidgets(2));
    expect(_countText(tester), startsWith('표시 2 / 전체 99'));
    // facet 수는 서버 값(행 수 2와 다르다).
    expect(_chip(tester, 'mm-generation-filter-all').count, '99');
    expect(_chip(tester, 'mm-generation-filter-runtime_renderer').count, '77');
    expect(_chip(tester, 'mm-generation-filter-bank_decode').count, '5');
    expect(_chip(tester, 'mm-generation-filter-draft').count, '3');
    // 서버 facet 이름 그대로(fixture label).
    expect(
      _chip(tester, 'mm-generation-filter-runtime_renderer').label,
      'runtime_renderer',
    );
    await _tapKey(tester, 'mm-generation-more');
    await _tapKey(tester, 'mm-generation-more');
    expect(_keysStarting('mm-generation-row-'), findsNWidgets(5));
    expect(_countText(tester), startsWith('표시 5 / 전체 99'));
    expect(find.byKey(const ValueKey('mm-generation-more')), findsNothing);
    final lists = backend.generationLists;
    expect([for (final params in lists) params['cursor']], [null, 'c1', 'c2']);
    expect(
      [for (final params in lists) params['snapshot_id']],
      [null, _snapshot, _snapshot],
    );
    // 자동으로 끝까지 읽지 않았다(누를 때만).
    expect(lists, hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('조건이 바뀌면 처음부터 읽고, 늦게 온 앞 요청 결과는 버린다(검색 · 상태 필터)', (tester) async {
    final pending = <String, Completer<Object?>>{};
    final backend = _Backend({
      MmReadMethodGeneration.get: (params) {
        final key = '${params['query']}|${params['filter_ids']}';
        return (pending[key] = Completer<Object?>()).future;
      },
    });
    await _openGeneration(tester, backend, settle: false);
    await _enter(tester, 'mm-generation-search', 'b');
    expect(backend.generationLists.map((p) => p['query']), ['', 'b']);
    // 뒤 요청이 먼저 오고, 앞 요청이 늦게 온다.
    pending['b|[]']!.complete(_generation(rows: [_row('gen_b')]));
    await tester.pumpAndSettle();
    pending['|[]']!.complete(_generation(rows: [_row('gen_late')]));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mm-generation-row-gen_b')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-generation-row-gen_late')),
      findsNothing,
    );
    // 상태 필터도 조건이다(처음부터 · 서버 id 그대로 보낸다).
    await tester.tap(find.byKey(const ValueKey('mm-generation-filter-draft')));
    await tester.pump();
    expect(backend.generationLists.last['filter_ids'], ['draft']);
    expect(backend.generationLists.last['cursor'], isNull);
    pending['b|[draft]']!.complete(_generation(rows: [_row('gen_draft')]));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mm-generation-row-gen_draft')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('StaleSnapshot 한 번이면 처음부터 다시 읽어 성공, 두 번이면 오류 + 다시 읽기', (
    tester,
  ) async {
    var stale = 1;
    final backend = _Backend({
      MmReadMethodGeneration.get: (params) {
        if (stale > 0) {
          stale -= 1;
          return _error('StaleSnapshot');
        }
        return _generation(rows: [_row('gen_a')]);
      },
    });
    await _openGeneration(tester, backend);
    expect(
      find.byKey(const ValueKey('mm-generation-row-gen_a')),
      findsOneWidget,
    );
    expect(backend.generationLists, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());

    stale = 2;
    final again = _Backend({
      MmReadMethodGeneration.get: (params) {
        if (stale > 0) {
          stale -= 1;
          return _error('StaleSnapshot');
        }
        return _generation(rows: [_row('gen_b')]);
      },
    });
    await _openGeneration(tester, again);
    expect(find.byKey(const ValueKey('mm-generation-stale')), findsOneWidget);
    expect(find.text('다시 읽기 필요'), findsOneWidget);
    expect(_keysStarting('mm-generation-row-'), findsNothing);
    await tester.tap(_inKey('mm-generation-stale', find.byType(TonalButton)));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mm-generation-row-gen_b')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('mm-generation-stale')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '⑤ 공용 비교 위치: 템플릿 목록 → 생성 검수 · 생성 검수 → 템플릿 목록, target.other는 빼고 안내',
    (tester) async {
      // ⑤ 템플릿 목록 facet에 target.* 두 개(그중 기타 · 미확인).
      final recognition = _copy(_defaults[MmReadMethodB.recognition]);
      ((recognition['result'] as Map)['data'] as Map)['template_categories'] = [
        {'id': 'target.combat', 'label': '학생 기본 정보 · 전투 수치', 'count': 1},
        {'id': 'target.other', 'label': '비교 위치 미확인', 'count': 2},
      ];
      final backend = _Backend({
        MmReadMethodB.recognition: (_) => recognition,
        MmReadMethodGeneration.get: _generationHandler(rows: [_row('gen_a')]),
      });
      await _pump(tester, DeveloperToolServices.forClient(backend));
      await _tapKey(tester, 'mm-rail-recognition');
      await _choose(tester, 'mm-template-target', '학생 기본 정보 · 전투 수치');
      await tester.tap(find.text('생성 검수(초안)'));
      await tester.pumpAndSettle();
      expect(backend.generationLists.last['target_ids'], ['target.combat']);
      expect(
        find.byKey(const ValueKey('mm-generation-other-notice')),
        findsNothing,
      );

      // 기타(미확인)는 생성 검수 계약에 없다 — 요청에서 빼고 안내.
      await tester.tap(find.text('템플릿 목록 · 미리보기'));
      await tester.pumpAndSettle();
      await _choose(tester, 'mm-template-target', '비교 위치 미확인');
      await tester.tap(find.text('생성 검수(초안)'));
      await tester.pumpAndSettle();
      expect(backend.generationLists.last['target_ids'], isEmpty);
      expect(
        find.byKey(const ValueKey('mm-generation-other-notice')),
        findsOneWidget,
      );
      expect(find.text('기타(미확인) 위치는 생성 검수에 없습니다'), findsOneWidget);

      // 생성 검수에서 고른 위치는 ⑤ 템플릿 목록도 쓴다(공용). 항목 32 + 2라 메뉴를 굴리지 않고 고르기 콜백을 부른다.
      final dropdown = tester.widget<DropdownButton<String>>(
        find.byKey(const ValueKey('mm-generation-target')),
      );
      expect([
        for (final item in dropdown.items!) item.value,
      ], containsAll(['', 'target.star', 'target.other']));
      dropdown.onChanged!('target.star');
      await tester.pumpAndSettle();
      expect(backend.generationLists.last['target_ids'], ['target.star']);
      expect(
        find.byKey(const ValueKey('mm-generation-other-notice')),
        findsNothing,
      );
      await tester.tap(find.text('템플릿 목록 · 미리보기'));
      await tester.pumpAndSettle();
      expect(
        backend.paramsOf(MmReadMethodB.recognition).last['category_ids'],
        contains('target.star'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '미리보기 정상: 요청 · 그림 · 확대 · 배경 · 대조 결과 · 상세(basis 뜻 · recipe 그대로 · 핀)',
    (tester) async {
      final backend = _Backend({
        MmReadMethodGeneration.get: _generationHandler(
          rows: [_row('gen_a'), _row('gen_b')],
        ),
      });
      await _openGeneration(tester, backend);
      await _tapKey(tester, 'mm-generation-row-gen_a');
      final sent = backend.paramsOf(MmReadMethodGeneration.get).last;
      expect(sent['preview_id'], 'gen_a');
      expect(sent['snapshot_id'], _snapshot);
      expect(sent['cursor'], isNull);
      expect(sent['limit'], 1);
      expect(
        find.byKey(const ValueKey('mm-generation-preview-ok')),
        findsOneWidget,
      );
      expect(
        _inKey('mm-generation-preview', find.byType(Image)),
        findsOneWidget,
      );
      expect(
        tester.widget<MmTemplateImage>(find.byType(MmTemplateImage)).zoom,
        2,
      );
      await tester.tap(_inKey('mm-generation-zoom', find.text('4×')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MmTemplateImage>(find.byType(MmTemplateImage)).zoom,
        4,
      );
      final image = tester.widget<Image>(
        _inKey('mm-generation-preview', find.byType(Image)),
      );
      expect(image.filterQuality, FilterQuality.none);
      await tester.tap(_inKey('mm-generation-background', find.text('밝게')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MmTemplateImage>(find.byType(MmTemplateImage)).background,
        MmPngBackground.light,
      );
      expect(
        _inKey('mm-generation-preview-facts', find.text('대조 일치')),
        findsOneWidget,
      );
      expect(
        _inKey('mm-generation-preview-facts', find.text('대조 안 함')),
        findsOneWidget,
      );
      // 상세: 상태 · parity · basis 한국어 뜻 · recipe 키 · 값 그대로 · 핀(root · 경로 · SHA 앞 12자).
      expect(
        _inKey(
          'mm-generation-detail',
          find.text('중앙 정렬 28px 글꼴 초안 · 게임 배치 미검증'),
        ),
        findsOneWidget,
      );
      expect(
        _inKey('mm-generation-detail', find.text('확인 안 함')),
        findsOneWidget,
      );
      expect(_inKey('mm-generation-recipe', find.text('검수표본')), findsOneWidget);
      expect(
        _inKey('mm-generation-recipe', find.text('[255, 255, 255, 255]')),
        findsOneWidget,
      );
      expect(
        _inKey(
          'mm-generation-pins',
          find.textContaining('synthetic/font.ttf', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        _inKey(
          'mm-generation-pins',
          find.textContaining('111111111111…', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '미리보기 차단 5종: SHA · 크기 · 한도 · template_id · snapshot이 다르면 그림 대신 안내 · 목록은 그대로',
    (tester) async {
      Map<String, Object?> image(Map<String, Object?> change) => {
        ...((_preview('x')['image'])! as Map<String, Object?>),
        ...change,
      };
      final cases = <String, Object? Function(Map<String, Object?> params)>{
        'SHA': (params) =>
            _preview(params['preview_id']! as String)
              ..['image'] = image({'sha256': 'b' * 64}),
        '크기': (params) =>
            _preview(params['preview_id']! as String)
              ..['image'] = image({
                'dimensions': {'width': 2, 'height': 1},
              }),
        '한도': (params) =>
            _preview(params['preview_id']! as String)
              ..['image'] = image({
                'dimensions': {'width': 2048, 'height': 1024},
              }),
        'template_id': (_) => _preview('other_row'),
      };
      for (final MapEntry(key: name, value: preview) in cases.entries) {
        final backend = _Backend({
          MmReadMethodGeneration.get: _generationHandler(
            rows: [_row('gen_a')],
            preview: preview,
          ),
        });
        await _openGeneration(tester, backend);
        await _tapKey(tester, 'mm-generation-row-gen_a');
        _expectBlocked(tester, name);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      // snapshot: 응답 Page · 미리보기 snapshot이 보낸 목록 snapshot과 다르다.
      final backend = _Backend({
        MmReadMethodGeneration.get: (params) => params['preview_id'] == null
            ? _generation(rows: [_row('gen_a')])
            : _generation(
                rows: [_row('gen_a')],
                snapshot: 'c' * 64,
                preview: _preview(
                  params['preview_id']! as String,
                  snapshot: 'c' * 64,
                ),
              ),
      });
      await _openGeneration(tester, backend);
      await _tapKey(tester, 'mm-generation-row-gen_a');
      _expectBlocked(tester, 'snapshot');
      expect(
        find.textContaining('응답 snapshot이 목록 snapshot과 다릅니다'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    '미리보기 실패 · 목록 밖 선택 · NotFound · 고른 중 StaleSnapshot: 목록 · Page는 그대로',
    (tester) async {
      final failed =
          (_generationCase('preview_failure_list_preserved')['result']['data']
              as Map)['preview'];
      var mode = 'failed';
      final backend = _Backend({
        MmReadMethodGeneration.get: (params) {
          final previewId = params['preview_id'] as String?;
          if (previewId != null && mode == 'notfound') {
            return _error('NotFound');
          }
          if (previewId != null && mode == 'stale') {
            return _error('StaleSnapshot');
          }
          final rows = params['query'] == ''
              ? [_row('gen_a'), _row('gen_b')]
              : [_row('gen_b')];
          return _generation(
            rows: rows,
            preview: previewId == null
                ? null
                : (_copy(failed)..['template_id'] = previewId),
          );
        },
      });
      await _openGeneration(tester, backend);
      await _tapKey(tester, 'mm-generation-row-gen_a');
      expect(
        find.byKey(const ValueKey('mm-generation-preview-failed')),
        findsOneWidget,
      );
      expect(find.text('검수 이미지를 만들지 못했습니다.'), findsOneWidget);
      // 실패는 미리보기 칸에만 — 목록 · partial 배지는 그대로.
      expect(_keysStarting('mm-generation-row-'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('mm-generation-partial')),
        findsOneWidget,
      );

      // 목록 조건을 바꿔 고른 행이 목록에서 빠져도 미리보기는 그대로(목록 밖 선택).
      await _enter(tester, 'mm-generation-search', 'b');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mm-generation-row-gen_a')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('mm-generation-preview-failed')),
        findsOneWidget,
      );
      expect(_inKey('mm-generation-preview', find.text('gen_a')), findsWidgets);

      // 모르는 id(NotFound)는 미리보기 칸 오류.
      mode = 'notfound';
      await _tapKey(tester, 'mm-generation-row-gen_b');
      expect(
        find.byKey(const ValueKey('mm-generation-preview-error')),
        findsOneWidget,
      );
      expect(find.textContaining('(NotFound)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mm-generation-row-gen_b')),
        findsOneWidget,
      );

      // 고른 중 StaleSnapshot → 목록부터 다시 읽고 선택을 푼다.
      mode = 'stale';
      final before = backend.generationLists.length;
      await _tapKey(tester, 'mm-generation-row-gen_b');
      expect(backend.generationLists.length, before + 1);
      expect(
        find.byKey(const ValueKey('mm-generation-preview-empty')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('parity different 경고 · null SHA는 — · 생성된 SHA는 앞 12자', (
    tester,
  ) async {
    final runtime =
        (_generationCase('runtime_parity_different')['result']['data']
                as Map)['rows']
            as List;
    final different = _copy(runtime.first)..['id'] = 'gen_runtime';
    final hashed = _row('gen_hashed')
      ..['png_sha256'] = 'd' * 64
      ..['pixel_sha256'] = 'e' * 64
      ..['dimensions'] = {'width': 24, 'height': 32};
    final backend = _Backend({
      MmReadMethodGeneration.get: _generationHandler(
        rows: [different, _row('gen_plain'), hashed],
      ),
    });
    await _openGeneration(tester, backend);
    final badge = tester.widget<MmBadge>(
      find.byKey(const ValueKey('mm-generation-parity-gen_runtime')),
    );
    expect(badge.kind, MmBadgeKind.warn);
    expect(badge.label, '다름');
    expect(find.byTooltip('실행 그림과 다름 · 승인 근거 아님'), findsOneWidget);
    expect(
      tester
          .widget<MmBadge>(
            find.byKey(const ValueKey('mm-generation-parity-gen_plain')),
          )
          .label,
      '확인 안 함',
    );
    expect(
      tester
          .widget<MmTag>(
            find.byKey(const ValueKey('mm-generation-state-gen_runtime')),
          )
          .label,
      '실행 숫자 생성기',
    );
    expect(
      tester
          .widget<MmTag>(
            find.byKey(const ValueKey('mm-generation-state-gen_plain')),
          )
          .label,
      '초안',
    );
    // 목록 SHA null은 '—'(생성 전), 값이 있으면 앞 12자.
    expect(_inKey('mm-generation-row-gen_plain', find.text('—')), findsWidgets);
    expect(
      _inKey('mm-generation-row-gen_hashed', find.text('dddddddddddd…')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-generation-row-gen_hashed', find.text('24 × 32')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-generation-row-gen_runtime');
    expect(
      find.byKey(const ValueKey('mm-generation-different')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-generation-different', find.text('실행 그림과 다름 · 승인 근거 아님')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('커버리지 32 · 수 · 사유 한국어 · 원본 없음 3 · 인벤토리 "⑤ 템플릿 목록에서 보기" 이동', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethodGeneration.get: _generationHandler(rows: [_row('gen_a')]),
    });
    await _openGeneration(tester, backend);
    expect(
      _keysStarting('mm-generation-coverage-target.', skipOffstage: false)
          .evaluate()
          .where(
            (element) => !(element.widget.key! as ValueKey<String>).value
                .startsWith('mm-generation-coverage-reason-'),
          )
          .length,
      32,
    );
    for (final (target, reason) in [
      ('target.student_portrait', '학생 초상 원본과 합성 배치 연결이 필요합니다.'),
      ('target.tactical_student', '전술대항전 초상 원본과 합성 배치 연결이 필요합니다.'),
      ('target.attributes', '속성 아이콘 원본과 합성 배치 연결이 필요합니다.'),
      ('target.student_level', '검수용 생성 정의가 있습니다. 실기 통과를 뜻하지 않습니다.'),
      ('target.inventory_grid', '기존 ⑤ 템플릿 목록의 인벤토리 생성기를 사용합니다.'),
    ]) {
      expect(
        tester
            .widget<Text>(
              find.byKey(
                ValueKey('mm-generation-coverage-reason-$target'),
                skipOffstage: false,
              ),
            )
            .data,
        reason,
        reason: target,
      );
    }
    final portrait = find.byKey(
      const ValueKey('mm-generation-coverage-target.student_portrait'),
      skipOffstage: false,
    );
    expect(
      find.descendant(
        of: portrait,
        matching: find.text('원본 없음'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    final level = find.byKey(
      const ValueKey('mm-generation-coverage-target.student_level'),
      skipOffstage: false,
    );
    expect(
      find.descendant(
        of: level,
        matching: find.text('생성 정의 있음'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    // 수(실행 숫자 · 은행 · 초안 — fixture student_level은 1 · 0 · 0).
    expect(
      find.descendant(
        of: level,
        matching: find.textContaining('실행 숫자 1', findRichText: true),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    // 이동 버튼은 기존 ⑤ 생성기 3곳에만.
    expect(
      _keysStarting('mm-generation-open-templates-', skipOffstage: false),
      findsNWidgets(3),
    );
    await _tapKey(tester, 'mm-generation-open-templates-target.inventory_grid');
    expect(find.byKey(const ValueKey('mm-generation')), findsNothing);
    expect(find.byKey(const ValueKey('mm-templates')), findsOneWidget);
    expect(
      backend.paramsOf(MmReadMethodB.recognition).last['category_ids'],
      contains('target.inventory_grid'),
    );
    expect(
      tester
          .widget<DropdownButton<String>>(
            find.byKey(const ValueKey('mm-template-target')),
          )
          .value,
      'target.inventory_grid',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable은 빈 상태 + 사유, 실제 모드에는 예시 자료 0', (tester) async {
    final backend = _Backend({
      MmReadMethodGeneration.get: (_) => {
        'version': 1,
        'ok': true,
        'result': {
          'schema_version': 1,
          'availability': 'unavailable',
          'snapshot_id': _snapshot,
          'state_revision': null,
          'data': null,
          'unavailable_reasons': ['generation_inputs_unavailable'],
        },
      },
    });
    await _openGeneration(tester, backend);
    expect(
      find.byKey(const ValueKey('mm-generation-unavailable')),
      findsOneWidget,
    );
    expect(find.textContaining('생성 검수 입력 자료를 읽을 수 없습니다.'), findsWidgets);
    expect(_keysStarting('mm-generation-row-'), findsNothing);
    _expectNoMockStrings();
    await tester.pumpWidget(const SizedBox.shrink());

    final normal = _Backend({
      MmReadMethodGeneration.get: _generationHandler(rows: [_row('gen_a')]),
    });
    await _openGeneration(tester, normal);
    await _tapKey(tester, 'mm-generation-row-gen_a');
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Mock 미리보기: 2페이지 · 상태 3 · parity 3 · 커버리지 일부 · 합성 PNG · 실패 장면, 빈 Mock은 백엔드 준비 전',
    (tester) async {
      await _pump(tester, DeveloperToolServices.mockPreview());
      await _tapKey(tester, 'mm-rail-recognition');
      await tester.tap(find.text('생성 검수(초안)'));
      await tester.pumpAndSettle();
      expect(_countText(tester), startsWith('표시 100 / 전체 130'));
      await _tapKey(tester, 'mm-generation-more');
      expect(_countText(tester), startsWith('표시 130 / 전체 130'));
      expect(
        _chip(tester, 'mm-generation-filter-runtime_renderer').count,
        '30',
      );
      expect(_chip(tester, 'mm-generation-filter-bank_decode').count, '20');
      expect(_chip(tester, 'mm-generation-filter-draft').count, '80');
      expect(
        _keysStarting('mm-generation-coverage-reason-', skipOffstage: false),
        findsNWidgets(19),
      );
      // 표는 보이는 줄만 만든다 — 검색으로 좁혀서 본다(Mock 검색도 id · 이름 · 위치).
      MmBadge parity(String id) => tester.widget<MmBadge>(
        find.byKey(ValueKey('mm-generation-parity-$id')),
      );
      await _enter(tester, 'mm-generation-search', 'relationship_rank.runtime');
      await tester.pumpAndSettle();
      expect(_countText(tester), startsWith('표시 10 / 전체 10'));
      expect(parity('mock.relationship_rank.runtime.7').label, '다름');
      expect(parity('mock.relationship_rank.runtime.1').label, '같음');
      await _enter(tester, 'mm-generation-search', 'basic_skill.draft.0');
      await tester.pumpAndSettle();
      expect(parity('mock.basic_skill.draft.0').label, '확인 안 함');
      await _tapKey(tester, 'mm-generation-row-mock.basic_skill.draft.0');
      expect(
        find.byKey(const ValueKey('mm-generation-preview-ok')),
        findsOneWidget,
      );
      await _enter(tester, 'mm-generation-search', 'compose.3');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'mm-generation-row-mock.star.compose.3');
      expect(
        find.byKey(const ValueKey('mm-generation-preview-failed')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());

      await _pump(tester, const DeveloperToolServices.mock());
      await _tapKey(tester, 'mm-rail-recognition');
      await tester.tap(find.text('생성 검수(초안)'));
      await tester.pumpAndSettle();
      expect(_inKey('mm-generation-list', find.text('백엔드 준비 전')), findsWidgets);
      expect(_keysStarting('mm-generation-row-'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

void _expectBlocked(WidgetTester tester, String name) {
  expect(
    find.byKey(const ValueKey('mm-generation-preview-blocked')),
    findsOneWidget,
    reason: name,
  );
  expect(find.text('미리보기를 확인할 수 없습니다'), findsOneWidget, reason: name);
  expect(
    _inKey('mm-generation-preview', find.byType(Image)),
    findsNothing,
    reason: name,
  );
  expect(find.byType(MmTemplateImage), findsNothing, reason: name);
  // 목록 · Page는 그대로.
  expect(
    find.byKey(const ValueKey('mm-generation-row-gen_a')),
    findsOneWidget,
    reason: name,
  );
  expect(tester.takeException(), isNull, reason: name);
}
