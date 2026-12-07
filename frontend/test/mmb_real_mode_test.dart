// MMB 실제 모드 시험(가짜 백엔드 — `DeveloperToolServices.forClient`가 고르는 계약 source 그대로). 커밋된 contracts fixture
// (A · B · M1)를 직접 읽어 기본 응답으로 쓰고, 시험마다 메서드 응답을 바꾼다.
// - ④ · ⑤ · ⑥ 서버 목록: 첫 페이지 cursor null, `더 보기`로 한 페이지씩 이어 붙임(자동으로 끝까지 읽지 않음), total · facet은 서버 값,
//   조건이 바뀌면 처음부터 · 늦은 응답 버림, StaleSnapshot 한 번 → 처음부터 다시, 두 번 → 오류 상태.
// - ⑤ 미리보기: SHA · 크기 맞으면 그림, 다르면(SHA · 크기 · 한도 · template_id · snapshot) 차단, 실패여도 목록 유지, 목록 밖 선택,
//   확대 · 배경, recipe · runtime 안내, 고른 중 StaleSnapshot이면 목록부터 다시 · 선택 풀기.
// - unknown · null 보존: ① 모름이면 배포 가능 문구 0 · ⑨ 잠김, 선물 공유 모름 ↔ 없음, 성장 3상태 · id 분류, ⑥ 빈 기준, ⑧ 서버 9단계 ·
//   실행 꺼짐, 사유 14종 문구, 요약 일부 안내, 하드코딩 문자열 0, 예시 자료 0, 쓰기 RPC 0.
// 실제 시간 대기 0(Completer · 즉시 끝나는 Future).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/developer_tools/metadata_manager_page.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_additions_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_template_png.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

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

final _detectFixture = _json(
  '../contracts/developer-tools-metadata-detect-v1.fixtures.json',
);

final _additionsFixture = _json(
  '../contracts/developer-tools-metadata-additions-v1.fixtures.json',
);

/// R-39 학생 추가 계약 예시 사례 하나의 응답 사본.
Map<String, dynamic> _additionsCase(String id) => _copy(
  (_additionsFixture['cases'] as List).cast<Map>().firstWhere(
    (item) => item['id'] == id,
  )['response'],
);

/// MMC D1 detect-v1 fixture 사례 하나의 응답 사본.
Map<String, dynamic> _detectCase(String id) => _copy(
  (_detectFixture['cases'] as List).cast<Map>().firstWhere(
    (item) => item['id'] == id,
  )['response'],
);

/// 키가 붙은 [Text]의 글자.
String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// 기본 응답: A 9 · B 9(첫 9 사례 — method마다 하나) · 기존 6 · MMC 쓰기 표(기록 쓰기 꺼짐 사례 — 지금 화면 모양).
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

/// B 사례 하나의 envelope 사본.
Map<String, dynamic> _bCase(String id) => _copy(
  (_bFixture['cases'] as List).cast<Map>().firstWhere(
    (item) => item['id'] == id,
  )['response'],
);

/// B 기본 사례의 data 사본.
Map<String, dynamic> _bData(String method) =>
    _copy(((_defaults[method]! as Map)['result'] as Map)['data']);

const _snapshot =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

Map<String, Object?> _ok(
  Object? data, {
  String availability = 'available',
  List<String> reasons = const [],
  String? snapshot = _snapshot,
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

Map<String, Object?> _error(String type) => {
  'version': 1,
  'ok': false,
  'error': {'type': type, 'message': '시험 오류'},
};

Map<String, Object?> _status(String kind, String text) => {
  'kind': kind,
  'code': 'test',
  'text': text,
};

Map<String, Object?> _facet(String id, String label, int? count) => {
  'id': id,
  'label': label,
  'count': count,
};

Map<String, Object?> _linkRow(String id) => {
  'id': id,
  'label': '연결 $id',
  'planner_path': null,
  'status': _status('unknown', '확인 전'),
  'address_key': null,
  'address_note': null,
  'bundle': null,
  'bundle_note': null,
  'texture': null,
  'detail_note': null,
  'facts': <Object?>[],
  'explanation': null,
};

Map<String, Object?> _links(
  List<Map<String, Object?>> rows, {
  String? next,
  int? total,
  List<Map<String, Object?>>? filters,
  List<Map<String, Object?>> categories = const [],
}) => {
  ..._bData(MmReadMethodB.installationsLinks),
  'rows': rows,
  'next_cursor': next,
  'total': total,
  'filters':
      filters ??
      [
        _facet('unknown', '확인 전', 99),
        _facet('manual', '수동', null),
        _facet('mapped', '연결됨', 7),
      ],
  'categories': categories,
};

/// fixture 템플릿 행을 본으로 id · 이름만 바꾼다.
Map<String, Object?> _template(String id, {String? label}) {
  final rows = _bData(MmReadMethodB.recognition)['templates'] as List;
  return _copy(rows.first)
    ..['id'] = id
    ..['label'] = label ?? '템플릿 $id';
}

Map<String, Object?> _recognition(
  List<Map<String, Object?>> rows, {
  String? next,
  int? total,
  Object? preview,
  List<Map<String, Object?>> filters = const [],
  List<Map<String, Object?>> categories = const [],
}) => {
  ..._bData(MmReadMethodB.recognition),
  'templates': rows,
  'next_cursor': next,
  'total': total,
  'filters': filters,
  'template_categories': categories,
  'preview': preview,
};

/// fixture 합성 미리보기(1 × 1)를 [templateId] · [snapshot]으로.
Map<String, Object?> _preview(
  String templateId, {
  String snapshot = _snapshot,
}) {
  final data =
      _bCase('recognition_preview_synthetic_pixel')['result']['data'] as Map;
  return _copy(data['preview'])
    ..['template_id'] = templateId
    ..['snapshot_id'] = snapshot;
}

Map<String, Object?> _change(String id) {
  final changes = _bData(MmReadMethodB.changes)['changes'] as List;
  return _copy(changes.first)
    ..['id'] = id
    ..['target'] = '대상 $id';
}

Map<String, Object?> _changes(
  List<Map<String, Object?>> rows, {
  String? next,
  int? total,
}) => {
  ..._bData(MmReadMethodB.changes),
  'changes': rows,
  'next_cursor': next,
  'total': total,
};

typedef _Handler = FutureOr<Object?> Function(Map<String, Object?> params);

/// 실제 백엔드 자리: 레거시(`call`) + envelope 전송(기존 6 · A 9 · B 9). 보낸 요청을 남긴다.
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
  'item_weapon_part_1',
  'jp-1.73.0-e2baf70e',
  'jp-1.74.0',
  'jp-1.72.1',
  'calc-jp-1.74.0',
  'tpl-2026.11.03',
  'mock_tpl_',
  'Mock_Card_Background_C',
  'v7.0.3 · jp-1.72.1 (11-01)',
  '게임 패치 뒤 · JP 1.73.0 → 1.74.0',
  '저장소에 있음 · 번역 전',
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

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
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

MmFilterChip _chip(WidgetTester tester, String key) =>
    tester.widget<MmFilterChip>(find.byKey(ValueKey(key)));

Finder _keysStarting(String prefix) => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith(prefix),
);

Finder _inKey(String key, Finder matching) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: matching,
  matchRoot: true,
);

/// 화면의 (i) 팝오버 본문 글(열지 않아도 위젯에 있다).
List<String> _popoverTexts(WidgetTester tester) => [
  for (final popover in tester.widgetList<InfoPopover>(
    find.byType(InfoPopover, skipOffstage: false),
  ))
    for (final child in popover.children)
      if (child is InfoPopoverText && child.text != null) child.text!,
];

/// ⑤ 템플릿 목록 가짜(목록은 [rows], 미리보기는 [preview]가 만든다).
_Handler _recognitionHandler({
  required List<Map<String, Object?>> rows,
  Object? Function(Map<String, Object?> params)? preview,
}) => (params) {
  final previewId = params['preview_id'] as String?;
  return _ok(
    _recognition(
      rows,
      total: rows.length,
      preview: previewId == null
          ? null
          : (preview?.call(params) ?? _preview(previewId)),
    ),
  );
};

void main() {
  testWidgets(
    '260 large portraits load as bounded thumbnails while detail retains original',
    (tester) async {
      final png = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(
          const Rect.fromLTWH(0, 0, 1024, 512),
          Paint()..color = Colors.blue,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(1024, 512);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      });
      final backend = _Backend({
        MmReadMethodB.recognition: (params) {
          Map<String, Object?>? value;
          if (params['preview_id'] != null) {
            value = _preview(params['preview_id']! as String);
            final image = (value['image']! as Map).cast<String, Object?>();
            image['data'] = base64Encode(png!);
            image['sha256'] = mmSha256Hex(png);
            image['dimensions'] = {'width': 1024, 'height': 512};
            value['image'] = image;
          }
          final more = params['cursor'] != null;
          return _ok(
            _recognition(
              [
                for (var i = more ? 200 : 0; i < (more ? 260 : 200); i++)
                  _template('portrait_$i'),
              ],
              total: 260,
              next: more ? null : 'portraits-next',
              preview: value,
            ),
          );
        },
      });
      await _pump(tester, backend);
      await _tapKey(tester, 'mm-rail-recognition');
      await _tapKey(tester, 'mm-templates-more');
      expect(find.text('그림 260 / 260 · 표시 260 · 확인 필요 0'), findsOneWidget);
      final thumbnail = find.byType(MmTemplateThumbnail).first;
      final image = tester.widget<Image>(
        find.descendant(of: thumbnail, matching: find.byType(Image)),
      );
      final decoded = await tester.runAsync(() async {
        final result = Completer<Size>();
        final stream = image.image.resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener(
          (info, _) {
            if (!result.isCompleted) {
              result.complete(
                Size(info.image.width.toDouble(), info.image.height.toDouble()),
              );
            }
            info.dispose();
          },
          onError: (Object error, StackTrace? stack) {
            if (!result.isCompleted) result.completeError(error, stack);
          },
        );
        stream.addListener(listener);
        try {
          return await result.future.timeout(const Duration(seconds: 10));
        } finally {
          stream.removeListener(listener);
        }
      });
      expect(decoded, const Size(256, 128));
      await _tapKey(tester, 'mm-templates-row-portrait_0');
      final detail = tester.widget<MmTemplateImage>(
        find.byType(MmTemplateImage),
      );
      expect(detail.width, 1024);
      expect(detail.height, 512);
      expect(detail.bytes, png);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'comparison location combines with category and survives paging and resolution',
    (tester) async {
      final backend = _Backend({
        MmReadMethodB.recognition: (params) {
          final selected = (params['category_ids']! as List).contains(
            'target.student_level',
          );
          final id = selected
              ? (params['cursor'] == null ? 'level_1' : 'level_2')
              : 'portrait';
          return _ok(
            _recognition(
              [_template(id)],
              total: selected ? 2 : 3,
              next: selected && params['cursor'] == null ? 'next-level' : null,
              preview: params['preview_id'] == null
                  ? null
                  : _preview(params['preview_id']! as String),
              filters: [_facet('synthetic', '합성 템플릿', 2)],
              categories: [
                _facet('student', '학생', 3),
                _facet('target.student_level', '학생 기본 정보 · 레벨', 2),
                _facet('target.student_portrait', '학생 식별 · 초상', 1),
              ],
            ),
          );
        },
      });
      await _pump(tester, backend, size: const Size(1266, 714));
      await _tapKey(tester, 'mm-rail-recognition');
      expect(
        tester.getCenter(find.text('비교 위치')).dy,
        closeTo(
          tester.getCenter(find.byKey(const ValueKey('mm-template-target'))).dy,
          1,
        ),
      );
      await _tapKey(tester, 'mm-template-target');
      await tester.tap(find.text('학생 기본 정보 · 레벨 · 2').last);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'mm-templates-category-student');
      await _tapKey(tester, 'mm-templates-filter-synthetic');
      expect(backend.paramsOf(MmReadMethodB.recognition).last['category_ids'], [
        'student',
        'target.student_level',
      ]);
      expect(backend.paramsOf(MmReadMethodB.recognition).last['filter_ids'], [
        'synthetic',
      ]);
      await _tapKey(tester, 'mm-templates-more');
      expect(find.text('템플릿 level_1'), findsOneWidget);
      expect(find.text('템플릿 level_2'), findsOneWidget);
      expect(find.text('템플릿 portrait'), findsNothing);
      await tester.tap(find.text('2560 × 1440'));
      await tester.pumpAndSettle();
      final lists = backend
          .paramsOf(MmReadMethodB.recognition)
          .where((p) => p['preview_id'] == null);
      expect(lists.last['cursor'], isNull);
      expect(lists.last['category_ids'], ['student', 'target.student_level']);
      await _tapKey(tester, 'mm-templates-filter-all');
      expect(
        backend.paramsOf(MmReadMethodB.recognition).last['category_ids'],
        isEmpty,
      );
      expect(find.text('템플릿 portrait'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('넓은 표도 세로 레일 · 첫 로딩과 내용 변경 즉시 손잡이 갱신', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final count = ValueNotifier(100);
    addTearDown(count.dispose);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 1000,
            height: 300,
            child: ValueListenableBuilder<int>(
              valueListenable: count,
              builder: (context, rows, _) => MmTable(
                keyPrefix: 'rail-check',
                columns: const [MmColumn('이름'), MmColumn('상태', width: 140)],
                rowCount: rows,
                cells: (i) => [
                  Text('학생 $i'),
                  TextButton(
                    key: ValueKey('status-$i'),
                    onPressed: () => taps++,
                    child: const Text('전체 상태 확인'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    DiagonalScrollbarPainter painter() =>
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('rail-check-diagonal-scrollbar')),
                )
                .painter!
            as DiagonalScrollbarPainter;
    expect(painter().maxScrollExtent, greaterThan(0));
    expect(painter().handleHeight, lessThan(268));
    expect(
      painter().trackPoint(const Size(1000, 268), 10).dx,
      painter().trackPoint(const Size(1000, 268), 258).dx,
    );
    await tester.tap(find.byKey(const ValueKey('status-0')));
    await tester.pumpAndSettle();
    expect(taps, 1);
    final thumb = tester.getCenter(
      find.byKey(const ValueKey('rail-check-scrollbar-handle-center')),
    );
    await tester.dragFrom(thumb, const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(painter().offset, greaterThan(0));
    count.value = 2;
    await tester.pumpAndSettle();
    expect(painter().maxScrollExtent, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('그리드는 클릭 없이 PNG를 검증해 표시하고 스크롤로 다음 카드를 탐색한다', (tester) async {
    final backend = _Backend({
      MmReadMethodB.recognition: _recognitionHandler(
        rows: [for (var i = 0; i < 40; i++) _template('grid_$i')],
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    expect(find.byType(MmTemplateThumbnail), findsWidgets);
    expect(find.text('그림 40 / 40 · 표시 40 · 확인 필요 0'), findsOneWidget);
    final scrollbar = tester.widget<Scrollbar>(
      find.byKey(const ValueKey('mm-gallery-scrollbar')),
    );
    expect(scrollbar.thumbVisibility, isTrue);
    await tester.drag(
      find.byKey(const ValueKey('mm-gallery-grid')),
      const Offset(0, -1000),
    );
    await tester.pumpAndSettle();
    expect(scrollbar.controller!.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('그리드 PNG 불일치는 카드만 차단하고 정상 카드와 상세는 유지한다', (tester) async {
    final backend = _Backend({
      MmReadMethodB.recognition: _recognitionHandler(
        rows: [_template('good'), _template('bad')],
        preview: (params) =>
            _preview(params['preview_id'] == 'bad' ? 'wrong' : 'good'),
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    expect(find.byType(MmTemplateThumbnail), findsOneWidget);
    expect(find.text('그림 2 / 2 · 표시 1 · 확인 필요 1'), findsOneWidget);
    await _tapKey(tester, 'mm-templates-row-good');
    expect(
      find.byKey(const ValueKey('mm-template-preview-ok')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-gallery-close-detail');
    expect(find.byKey(const ValueKey('mm-template-preview')), findsNothing);
    expect(find.byType(MmTemplateThumbnail), findsOneWidget);
  });

  testWidgets('그리드 요청 3개 제한 · 멈춤 · 해상도 변경 후 이전 PNG 폐기', (tester) async {
    final pending = <(Map<String, Object?>, Completer<Object?>)>[];
    final backend = _Backend({
      MmReadMethodB.recognition: (params) {
        if (params['preview_id'] == null) {
          return _ok(
            _recognition([
              for (var i = 0; i < 8; i++)
                _template('${params['resolution_id']}_$i'),
            ], total: 8),
          );
        }
        final completer = Completer<Object?>();
        pending.add((params, completer));
        return completer.future;
      },
    });
    void completeBatch() {
      final batch = pending.toList();
      pending.clear();
      for (final (params, completer) in batch) {
        completer.complete(
          _ok(
            _recognition(
              [],
              preview: _preview(params['preview_id']! as String),
            ),
          ),
        );
      }
    }

    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    expect(pending.length, 3);
    await _tapKey(tester, 'mm-gallery-pause');
    completeBatch();
    await tester.pumpAndSettle();
    expect(pending, isEmpty);
    expect(find.text('그림 3 / 8 · 표시 3 · 확인 필요 0'), findsOneWidget);
    await _tapKey(tester, 'mm-gallery-pause');
    expect(pending.length, 3);
    await tester.tap(find.text('1280 × 720'));
    await tester.pumpAndSettle();
    // Old requests still occupy the shared budget; no new burst on filter changes.
    expect(pending.length, 3);
    completeBatch();
    await tester.pumpAndSettle();
    expect(find.byType(MmTemplateThumbnail), findsNothing);
    expect(pending.length, 3);
    for (var round = 0; round < 4 && pending.isNotEmpty; round++) {
      expect(pending.length, lessThanOrEqualTo(3));
      completeBatch();
      await tester.pumpAndSettle();
    }
    expect(pending, isEmpty);
    expect(find.text('그림 8 / 8 · 표시 8 · 확인 필요 0'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-templates-row-1920x1080_0')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('④ 더 보기: 첫 페이지만 읽고 누를 때 이어 붙인다 · total · facet은 서버 값 그대로', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethodB.installationsLinks: (params) => switch (params['cursor']) {
        null => _ok(
          _links(
            [_linkRow('a'), _linkRow('b')],
            next: 'p2',
            total: 42,
            categories: [_facet('ui', 'UI', 5), _facet('recognition', '인식', 6)],
          ),
        ),
        'p2' => _ok(
          _links([_linkRow('c'), _linkRow('d')], next: 'p3', total: 42),
        ),
        _ => _ok(_links([_linkRow('e')], total: 42)),
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-install-links');

    // 첫 페이지만(끝까지 자동으로 읽지 않는다).
    expect(backend.paramsOf(MmReadMethodB.installationsLinks), hasLength(1));
    expect(_keysStarting('mm-links-row-'), findsNWidgets(2));
    expect(find.text('표시 2 / 전체 42 · 정렬: 서버 순서'), findsOneWidget);
    // 칩은 서버 facet 그대로(행 수로 다시 세지 않는다 — 99 · '—' · 7, 분류 5 · 6).
    expect(_chip(tester, 'mm-links-filter-all').count, '42');
    expect(_chip(tester, 'mm-links-filter-unknown').count, '99');
    expect(_chip(tester, 'mm-links-filter-manual').count, '—');
    expect(_chip(tester, 'mm-links-filter-mapped').label, '연결됨');
    expect(_chip(tester, 'mm-links-category-ui').count, '5');
    expect(_chip(tester, 'mm-links-category-recognition').count, '6');

    await _tapKey(tester, 'mm-links-more');
    expect(_keysStarting('mm-links-row-'), findsNWidgets(4));
    await _tapKey(tester, 'mm-links-more');
    expect(_keysStarting('mm-links-row-'), findsNWidgets(5));
    expect(find.byKey(const ValueKey('mm-links-more')), findsNothing);
    expect(find.text('표시 5 / 전체 42 · 정렬: 서버 순서'), findsOneWidget);
    expect(
      [
        for (final page in backend.paramsOf(MmReadMethodB.installationsLinks))
          page['cursor'],
      ],
      [null, 'p2', 'p3'],
    );
    // 행 key = wire id.
    expect(find.byKey(const ValueKey('mm-links-row-e')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑤ · ⑥ 더 보기도 같은 규칙(2페이지 이어 붙임 · total은 서버 값)', (tester) async {
    final backend = _Backend({
      MmReadMethodB.recognition: (params) => params['cursor'] == null
          ? _ok(
              _recognition(
                [_template('t1'), _template('t2')],
                next: 'r2',
                total: 30,
              ),
            )
          : _ok(_recognition([_template('t3')], total: 30)),
      MmReadMethodB.changes: (params) => params['cursor'] == null
          ? _ok(_changes([_change('c1')], next: 'd2', total: 9))
          : _ok(_changes([_change('c2'), _change('c3')], total: 9)),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    expect(_keysStarting('mm-templates-row-'), findsNWidgets(2));
    await _tapKey(tester, 'mm-templates-more');
    expect(_keysStarting('mm-templates-row-'), findsNWidgets(3));
    expect(find.textContaining('표시 3 / 전체 30'), findsOneWidget);

    await _tapKey(tester, 'mm-rail-diff');
    expect(_keysStarting('mm-diff-row-'), findsNWidgets(1));
    await _tapKey(tester, 'mm-diff-more');
    expect(_keysStarting('mm-diff-row-'), findsNWidgets(3));
    expect(find.textContaining('표시 3 / 전체 9'), findsOneWidget);
    expect(
      [
        for (final page in backend.paramsOf(MmReadMethodB.changes))
          page['cursor'],
      ],
      [null, 'd2'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('조건이 바뀌면 처음부터 읽고, 늦게 온 앞 요청 결과는 버린다(④ 검색 · 필터)', (tester) async {
    final slow = Completer<Object?>();
    final backend = _Backend({
      MmReadMethodB.installationsLinks: (params) {
        if ((params['filter_ids']! as List).isNotEmpty) {
          return _ok(_links([_linkRow('filtered')], total: 1));
        }
        if (params['query'] == '' && !slow.isCompleted) return slow.future;
        if (params['query'] == '나중') {
          return _ok(_links([_linkRow('new_one')], next: 'n2', total: 2));
        }
        return _ok(_links([_linkRow('other')], total: 1));
      },
    });
    await _pump(tester, backend, settle: false);
    await tester.pump();
    await _tapKey(tester, 'mm-rail-install-links', settle: false);
    expect(find.byKey(const ValueKey('mm-links-loading')), findsOneWidget);

    await _enter(tester, 'mm-links-search', '나중');
    await tester.pump();
    expect(find.byKey(const ValueKey('mm-links-row-new_one')), findsOneWidget);
    // 늦게 온 앞 요청(검색어 '')의 결과는 버린다.
    slow.complete(_ok(_links([_linkRow('stale_old')], total: 1)));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('mm-links-row-stale_old')), findsNothing);
    expect(find.byKey(const ValueKey('mm-links-row-new_one')), findsOneWidget);

    await _tapKey(tester, 'mm-links-filter-unknown');
    final last = backend.paramsOf(MmReadMethodB.installationsLinks).last;
    expect(last['filter_ids'], ['unknown']);
    expect(last['cursor'], isNull);
    expect(last['query'], '나중');
    expect(find.byKey(const ValueKey('mm-links-row-filtered')), findsOneWidget);
    // 검색어 200자를 넘으면 입력에서 막는다.
    await _enter(tester, 'mm-links-search', 'x' * 205);
    await tester.pumpAndSettle();
    expect(
      (backend.paramsOf(MmReadMethodB.installationsLinks).last['query']!
              as String)
          .length,
      200,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('StaleSnapshot 한 번이면 처음부터 다시 읽어 성공, 두 번이면 오류 상태 + 다시 읽기(⑥)', (
    tester,
  ) async {
    var calls = 0;
    var alwaysStale = false;
    final backend = _Backend({
      MmReadMethodB.changes: (params) {
        calls += 1;
        if (alwaysStale) return _error('StaleSnapshot');
        if (params['cursor'] == 'd2' && calls == 2) {
          return _error('StaleSnapshot');
        }
        if (calls == 1 && params['cursor'] == null) {
          return _ok(_changes([_change('c1')], next: 'd2', total: 2));
        }
        return params['cursor'] == null
            ? _ok(_changes([_change('c1')], next: 'd2', total: 2))
            : _ok(_changes([_change('c2')], total: 2));
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-diff');
    expect(_keysStarting('mm-diff-row-'), findsNWidgets(1));
    // 더 보기 중 StaleSnapshot → 처음부터 한 번 다시 읽는다(첫 페이지부터).
    await _tapKey(tester, 'mm-diff-more');
    expect(
      [
        for (final page in backend.paramsOf(MmReadMethodB.changes))
          page['cursor'],
      ],
      [null, 'd2', null],
    );
    expect(_keysStarting('mm-diff-row-'), findsNWidgets(1));
    await _tapKey(tester, 'mm-diff-more');
    expect(_keysStarting('mm-diff-row-'), findsNWidgets(2));

    // 두 번 연속이면 오류 상태 + 다시 읽기.
    alwaysStale = true;
    await _enter(tester, 'mm-diff-search', '바뀜');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mm-diff-stale')), findsOneWidget);
    expect(find.text('다시 읽기 필요'), findsOneWidget);
    alwaysStale = false;
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mm-diff-stale')),
        matching: find.text('다시 읽기'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mm-diff-stale')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑤ 미리보기 정상: SHA · 크기가 맞으면 그림 · 확대 · 배경 · recipe · runtime 안내', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethodB.recognition: _recognitionHandler(
        rows: [
          _template('synthetic_a', label: '합성 A'),
          _template('tpl_b'),
        ],
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    // 해상도는 이름으로 보이고 ID로 보낸다(처음 1920 × 1080).
    expect(
      backend
          .paramsOf(MmReadMethodB.recognition)
          .where((p) => p['preview_id'] == null)
          .single['resolution_id'],
      '1920x1080',
    );
    expect(find.text('1280 × 720'), findsOneWidget);
    // 목록 행의 픽셀 SHA는 생성 전이면 '—'이다(fixture는 값이 있어 그 줄임이 보인다).
    await _tapKey(tester, 'mm-templates-row-synthetic_a');
    final sent = backend.paramsOf(MmReadMethodB.recognition).last;
    expect(sent['preview_id'], 'synthetic_a');
    expect(sent['snapshot_id'], _snapshot);
    expect(sent['cursor'], isNull);
    expect(sent['resolution_id'], '1920x1080');
    expect(
      find.byKey(const ValueKey('mm-template-preview-ok')),
      findsOneWidget,
    );
    expect(_inKey('mm-template-preview', find.byType(Image)), findsOneWidget);
    expect(
      tester.widget<MmTemplateImage>(find.byType(MmTemplateImage)).zoom,
      2,
    );
    await tester.tap(_inKey('mm-template-zoom', find.text('4×')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MmTemplateImage>(find.byType(MmTemplateImage)).zoom,
      4,
    );
    final image = tester.widget<Image>(
      _inKey('mm-template-preview', find.byType(Image)),
    );
    expect(image.filterQuality, FilterQuality.none);
    await tester.tap(_inKey('mm-template-background', find.text('밝게')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MmTemplateImage>(find.byType(MmTemplateImage)).background,
      MmPngBackground.light,
    );
    // recipe 사실(보정 0 — 분홍 C 배경 키 그대로) · 안내 · 대조 결과.
    expect(
      _inKey('mm-template-recipe', find.text('Synthetic_Pink_Background')),
      findsOneWidget,
    );
    expect(_inKey('mm-template-recipe', find.text('1.06')), findsOneWidget);
    expect(
      _inKey('mm-template-recipe', find.text('x 3.5 · y 1.2')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-template-recipe', find.text('synthetic-v1')),
      findsOneWidget,
    );
    expect(
      _inKey(
        'mm-template-runtime-note',
        find.text(
          'runtime = 현재 생성기 · 등록 정의입니다. 실제 스캔 세션이 고른 은행이나 인식 정확도를 뜻하지 않습니다.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      _inKey('mm-template-preview-facts', find.text('대조 일치')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-template-preview-facts', find.text('대조 안 함')),
      findsOneWidget,
    );
    // 해상도를 바꾸면 ID로 보내고 선택을 푼다.
    await tester.tap(find.text('1280 × 720'));
    await tester.pumpAndSettle();
    expect(
      backend.paramsOf(MmReadMethodB.recognition).last['resolution_id'],
      '1280x720',
    );
    expect(find.byKey(const ValueKey('mm-template-preview')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '⑤ 미리보기 차단: SHA · 크기 · 한도 · template_id · snapshot이 다르면 그림 대신 안내 · 목록은 그대로',
    (tester) async {
      final cases = <String, Object? Function(Map<String, Object?> params)>{
        'SHA': (params) => _preview(params['preview_id']! as String)
          ..['image'] = {
            ...((_preview('x')['image'])! as Map),
            'sha256': 'b' * 64,
          },
        '크기': (params) =>
            _preview(params['preview_id']! as String)
              ..['image'] = {
                ...((_preview('x')['image'])! as Map),
                'dimensions': {'width': 2, 'height': 1},
              },
        '한도': (params) =>
            _preview(params['preview_id']! as String)
              ..['image'] = {
                ...((_preview('x')['image'])! as Map),
                'dimensions': {'width': 2048, 'height': 1024},
              },
        'template_id': (_) => _preview('other_template'),
        'snapshot': (params) =>
            _preview(params['preview_id']! as String, snapshot: 'c' * 64),
      };
      for (final MapEntry(key: name, value: preview) in cases.entries) {
        final backend = _Backend({
          MmReadMethodB.recognition: _recognitionHandler(
            rows: [_template('synthetic_a')],
            preview: preview,
          ),
        });
        await _pump(tester, backend);
        await _tapKey(tester, 'mm-rail-recognition');
        await _tapKey(tester, 'mm-templates-row-synthetic_a');
        expect(
          find.byKey(const ValueKey('mm-template-preview-blocked')),
          findsOneWidget,
          reason: name,
        );
        expect(find.text('미리보기를 확인할 수 없습니다'), findsOneWidget, reason: name);
        expect(
          _inKey('mm-template-preview', find.byType(Image)),
          findsNothing,
          reason: name,
        );
        expect(find.byType(MmTemplateImage), findsNothing, reason: name);
        // 목록 · Page는 그대로.
        expect(
          find.byKey(const ValueKey('mm-templates-row-synthetic_a')),
          findsOneWidget,
          reason: name,
        );
        expect(tester.takeException(), isNull, reason: name);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets('⑤ 미리보기 실패여도 목록 · Page는 그대로, 목록에 없는 템플릿도 고른 채 남는다', (
    tester,
  ) async {
    final failed =
        _bCase('preview_failed_list_available')['result']['data'] as Map;
    final backend = _Backend({
      MmReadMethodB.recognition: (params) {
        final previewId = params['preview_id'] as String?;
        final rows = params['query'] == ''
            ? [_template('synthetic_a'), _template('tpl_b')]
            : [_template('tpl_b')];
        return _ok(
          _recognition(
            rows,
            total: rows.length,
            preview: previewId == null
                ? null
                : (_copy(failed['preview'])..['template_id'] = previewId),
          ),
        );
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    await _tapKey(tester, 'mm-templates-row-synthetic_a');
    expect(
      find.byKey(const ValueKey('mm-template-preview-failed')),
      findsOneWidget,
    );
    expect(
      find.text(MmUnavailableReason.templatePreviewUnavailable.text),
      findsOneWidget,
    );
    // 미리보기 실패는 Page availability를 낮추지 않는다(목록 partial 배지 0).
    expect(find.byKey(const ValueKey('mm-partial-templates')), findsNothing);
    expect(_keysStarting('mm-templates-row-'), findsNWidgets(2));

    // 목록 조건을 바꿔 고른 템플릿이 목록에서 빠져도 미리보기는 그대로(목록 밖 선택).
    await _enter(tester, 'mm-templates-search', 'b');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('mm-templates-row-synthetic_a')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('mm-template-preview-failed')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-template-preview', find.text('synthetic_a')),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑤ 고른 중 StaleSnapshot이면 목록부터 다시 읽고 선택을 푼다', (tester) async {
    final backend = _Backend({
      MmReadMethodB.recognition: (params) => params['preview_id'] != null
          ? _error('StaleSnapshot')
          : _ok(_recognition([_template('synthetic_a')], total: 1)),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-recognition');
    await _tapKey(tester, 'mm-templates-row-synthetic_a');
    final calls = backend.paramsOf(MmReadMethodB.recognition);
    expect(calls.where((call) => call['preview_id'] == null).length, 2);
    expect(find.byKey(const ValueKey('mm-template-preview')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('① 모름이 하나라도 있으면 "배포할 수 있습니다" 0 · ⑨ 잠김, 모두 정상이면 서버 판정대로 열림', (
    tester,
  ) async {
    Map<String, Object?> overview(String kind) {
      final data = _bData(MmReadMethodB.overview);
      final group = (data['groups'] as List).first as Map;
      group['items'] = [
        {
          ...((group['items'] as List).first as Map),
          'id': 'ok_item',
          'status': _status('ok', '정상'),
        },
        {
          ...((group['items'] as List).first as Map),
          'id': 'second_item',
          'status': _status(kind, kind == 'unknown' ? '확인되지 않음' : '정상'),
        },
      ];
      return data;
    }

    var kind = 'unknown';
    final backend = _Backend({
      MmReadMethodB.overview: (_) => _ok(overview(kind)),
    });
    await _pump(tester, backend);
    expect(find.textContaining('배포할 수 있습니다'), findsNothing);
    expect(
      find.textContaining('확인되지 않은 점검이 있어 배포 판정을 할 수 없습니다'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TonalButton>(
            find.byKey(const ValueKey('mm-overview-release')),
          )
          .onPressed,
      isNull,
    );
    await _tapKey(tester, 'mm-rail-release');
    expect(find.byKey(const ValueKey('mm-release-locked')), findsOneWidget);
    expect(
      _inKey('mm-release-gate', find.textContaining('확인되지 않은 점검')),
      findsOneWidget,
    );

    // 모두 정상 · available이면 서버 항목 그대로 열린다.
    kind = 'ok';
    await _tapKey(tester, 'mm-rail-overview');
    await _tapKey(tester, 'mm-recheck');
    expect(find.textContaining('배포할 수 있습니다'), findsOneWidget);
    await _tapKey(tester, 'mm-rail-release');
    expect(find.byKey(const ValueKey('mm-release-open')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('② 선물: 4단 고정 순서 · 보통 접힘 · 분류 안 됨 · 공유 모름 ↔ 없음 · 모르는 값은 —', (
    tester,
  ) async {
    var sharedWith = <String>[];
    final backend = _Backend({
      MmReadMethodB.studentsGifts: (_) {
        final data = _bData(MmReadMethodB.studentsGifts);
        final gift = _copy(((data['tiers'] as List).first as Map)['gifts'][0]);
        data['tiers'] = [
          for (final tier in (data['tiers'] as List).reversed)
            {...(tier as Map), 'gifts': <Object?>[]},
        ];
        data['unclassified'] = [
          {
            ...gift,
            'item_id': 'gift_u1',
            'name': '검수 선물',
            'personal': null,
            'favor': null,
            'icon': {
              'id': 'test_icon',
              'role': 'ui',
              'relative_path':
                  'assets/item_icons/currency/Currency_Icon_Gold.png',
              'availability': 'present',
            },
            'status': _status('unknown', '선호 분류 확인 전'),
          },
        ];
        data['shared_with'] = sharedWith.isEmpty ? <String>[] : null;
        return _ok(data);
      },
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    await _tapKey(tester, 'mm-summary-gifts');
    // 순서를 뒤집어 보내도 최애 · 좋아함 · 괜찮음 · 보통.
    final tops = [
      for (final tier in ['최애', '좋아함', '괜찮음', '보통'])
        tester.getTopLeft(find.byKey(ValueKey('mm-gifts-tier-$tier'))).dy,
    ];
    expect([...tops]..sort(), tops);
    expect(find.byKey(const ValueKey('mm-gifts-toggle-보통')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-gifts-toggle-최애')), findsNothing);
    expect(find.byKey(const ValueKey('mm-gifts-unclassified')), findsOneWidget);
    final row = find.byKey(const ValueKey('mm-gift-row-gift_u1'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('—')), findsWidgets);
    expect(find.text('공유하는 폼 없음'), findsOneWidget);
    expect(find.text('한글명 · 아이콘 없음'), findsNothing);
    expect(find.text('확인 0 · 미확인 1'), findsOneWidget);

    // 공유 모름(null)은 "없음"과 다르게 보인다.
    sharedWith = ['x'];
    await _tapKey(tester, 'mm-students-back');
    await _tapKey(tester, 'mm-summary-gifts');
    expect(find.text('공유 여부 확인되지 않음'), findsOneWidget);
    expect(find.text('공유하는 폼 없음'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('② 성장: 칸 3상태 · id로 분류(segment를 바꿔도 같은 분류) · 합계는 서버 값', (
    tester,
  ) async {
    Map<String, Object?> cell(String state, [int? value]) => {
      'state': state,
      'value': value,
    };
    Map<String, Object?> category(String id, String segment, String title) => {
      'id': id,
      'label': '분류 $id',
      'segment': segment,
      'status': _status('ok', '정상'),
      'note': null,
      'tables': [
        {
          'title': title,
          'range': '1 → 2',
          'columns': [
            {'label': '재화 가', 'item_id': 'item_a', 'icon': null},
            {'label': '재화 나', 'item_id': 'item_b', 'icon': null},
            {'label': '재화 다', 'item_id': 'item_c', 'icon': null},
          ],
          'rows': [
            {
              'stage': '$id 1 → 2',
              'credit': cell('value', 0),
              'cells': [cell('value', 0), cell('not_used'), cell('missing')],
            },
          ],
          'sum': null,
          'note': null,
          'source': {
            'state': 'generated',
            'kind': 'growth',
            'version_id': null,
            'sha256': null,
            'relative_ref': null,
          },
        },
      ],
    };
    final backend = _Backend({
      MmReadMethodB.studentsGrowth: (_) => _ok({
        ..._bData(MmReadMethodB.studentsGrowth),
        'categories': [
          // segment 글자는 서로 바꿔 둔다 — 분류는 id로만.
          category('level', '스킬', '레벨 표'),
          category('ex_skill', '레벨', 'EX 표'),
        ],
        'totals': [
          {
            'item_id': 'item_a',
            'name': '재화 가',
            'total': null,
            'source': {
              'state': 'unverified',
              'kind': null,
              'version_id': null,
              'sha256': null,
              'relative_ref': null,
            },
            'status': _status('unknown', '확인되지 않음'),
            'icon': null,
            'note': null,
          },
        ],
      }),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    await _tapKey(tester, 'mm-summary-growth');
    // 처음 칸 "스킬" = ex_skill(EX 표) — segment가 '스킬'인 level 표가 아니다.
    expect(find.byKey(const ValueKey('mm-growth-table-EX 표')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-growth-table-레벨 표')), findsNothing);
    final row = find.byKey(const ValueKey('mm-growth-row-ex_skill 1 → 2'));
    expect(
      find.descendant(of: row, matching: find.text('0')),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: row, matching: find.text('쓰지 않음')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.byKey(const ValueKey('mm-growth-missing')),
      ),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-growth-seg-레벨');
    expect(find.byKey(const ValueKey('mm-growth-table-레벨 표')), findsOneWidget);
    // 재화별 합계는 서버 값(모르면 '—', 화면이 더하지 않는다).
    expect(_inKey('mm-growth-total-item_a', find.text('—')), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '⑥ 기준이 없으면(bases [] · base_id null · total null) 예외 없이 빈 상태와 사유',
    (tester) async {
      final backend = _Backend({
        MmReadMethodB.changes: (_) => _bCase('reason_baseline_unavailable'),
      });
      await _pump(tester, backend);
      await _tapKey(tester, 'mm-rail-diff');
      expect(find.byKey(const ValueKey('mm-diff-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('mm-partial-diff')), findsOneWidget);
      expect(
        find.textContaining(MmUnavailableReason.baselineUnavailable.text),
        findsWidgets,
      );
      expect(_inKey('mm-diff-base', find.text('—')), findsOneWidget);
      expect(find.textContaining('표시 0 / 전체 —'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '⑥ read-b revision 3: 아이템 후보 행(kind item)과 후보 투영 사유 6종을 예외 없이 보인다',
    (tester) async {
      final projection = [
        for (final reason in MmUnavailableReason.values.skip(27)) reason,
      ];
      expect(projection, hasLength(6));
      final backend = _Backend({
        MmReadMethodB.changes: (_) => _ok(
          _changes([_change('c1')..['kind'] = 'item'], total: 1),
          availability: 'partial',
          reasons: [for (final reason in projection) reason.wire],
        ),
      });
      await _pump(tester, backend);
      await _tapKey(tester, 'mm-rail-diff');
      expect(_keysStarting('mm-diff-row-'), findsNWidgets(1));
      expect(find.byKey(const ValueKey('mm-partial-diff')), findsOneWidget);
      final texts = _popoverTexts(tester);
      // CF 결정(11-24): ⑥ 목록에는 학생 사정인 rule_parity_failed를 보이지 않는다(나머지 5종은 보인다).
      for (final reason in projection) {
        expect(
          texts.contains(reason.text),
          reason != MmUnavailableReason.ruleParityFailed,
          reason: reason.wire,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('⑧ 서버 계획 9단계 그대로 · 모든 실행 버튼 꺼짐 · (i) 사유는 쓰기 표 그대로', (
    tester,
  ) async {
    final step =
        ((_bData(MmReadMethodB.updatePlan)['steps'] as List).first as Map);
    final backend = _Backend({
      MmReadMethodB.updatePlan: (_) => _ok({
        ..._bData(MmReadMethodB.updatePlan),
        'steps': [
          for (var number = 1; number <= 9; number++)
            {
              ...step,
              'number': number,
              'title': '서버 단계 $number',
              'state': 'unknown',
              'status': _status('unknown', '실행 기록 없음'),
            },
        ],
      }),
      // MMC: 쓰기 버튼은 쓰기 표(write.capabilities)만 본다.
      MmWriteMethod.capabilities: (_) => _ok({
        for (final capability in MmWriteCapability.values)
          capability.wire: {
            'enabled': false,
            'disabled_reason': 'R:${capability.wire}',
            'storage': {'kind': 'none', 'display': null},
          },
      }),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-updates');
    for (var number = 1; number <= 9; number++) {
      expect(find.text('서버 단계 $number'), findsOneWidget);
      expect(
        tester
            .widget<MmButton>(find.byKey(ValueKey('mm-update-run-$number')))
            .onPressed,
        isNull,
      );
    }
    expect(find.byKey(const ValueKey('mm-update-run-10')), findsNothing);
    expect(_popoverTexts(tester), contains('R:update_execute'));
    expect(find.text('실행 기록 없음'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('사유 14종 한국어 문구 · 요약 일부 안내 · 하드코딩 문자열 0', (tester) async {
    // B 13종(A 10 뒤 — 끝의 ⑥ 후보 투영 6종은 ⑥ 시험이 따로 본다).
    final bReasons = [
      for (final reason in MmUnavailableReason.bPage.skip(10).take(13))
        reason.wire,
    ];
    final backend = _Backend({
      MmReadMethodB.studentsGifts: (_) => _ok(
        _bData(MmReadMethodB.studentsGifts),
        availability: 'partial',
        reasons: bReasons,
      ),
      MmReadMethodB.recognition: (_) => _ok({
        ..._recognition([_template('synthetic_a')], total: 1),
        'summary_truncated': {'gaps': true, 'categories': false, 'runs': true},
      }),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    await _tapKey(tester, 'mm-summary-detail');
    await _tapKey(tester, 'mm-students-back');
    await _tapKey(tester, 'mm-summary-gifts');
    final texts = _popoverTexts(tester);
    expect(bReasons, hasLength(13));
    // B 14종(A 10 뒤 · MTW 생성 검수 3종 앞).
    for (final reason in MmUnavailableReason.values.skip(10).take(14)) {
      if (reason == MmUnavailableReason.templatePreviewUnavailable) continue;
      expect(texts, contains(reason.text), reason: reason.wire);
    }
    // 하드코딩 표시 0(선물 출처 · 이력 부제).
    for (final text in ['jp-1.74.0', 'jp-1.72.1']) {
      expect(
        find.textContaining(text, findRichText: true, skipOffstage: false),
        findsNothing,
        reason: text,
      );
    }

    await _tapKey(tester, 'mm-rail-recognition');
    await _tapText(tester, '커버리지 · 빠진 템플릿');
    expect(
      find.byKey(const ValueKey('mm-recognition-truncated')),
      findsOneWidget,
    );
    expect(_chip(tester, 'mm-recognition-filter-all').count, '—');
    expect(find.textContaining('요약 일부'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('모든 탭을 돌아도 예시 자료 0 · 쓰기 RPC 0 · A 9 + B 9 + 기존 6 밖 요청 0', (
    tester,
  ) async {
    final backend = _Backend();
    await _pump(tester, backend);
    for (final tab in [
      'students',
      'items',
      'install-links',
      'recognition',
      'diff',
      'sources',
      'updates',
      'release',
      'overview',
    ]) {
      await _tapKey(tester, 'mm-rail-$tab');
      expect(tester.takeException(), isNull, reason: tab);
    }
    await _tapKey(tester, 'mm-rail-recognition');
    await _tapKey(tester, 'mm-templates-row-synthetic_a');
    await _tapText(tester, '커버리지 · 빠진 템플릿');
    await _tapKey(tester, 'mm-rail-install-links');
    await _tapText(tester, '구조 점검 (asset_map)');
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-test_a');
    for (final view in ['detail', 'gifts', 'growth']) {
      await _tapKey(tester, 'mm-summary-$view');
      await _tapKey(tester, 'mm-students-back');
    }
    final methods = backend.requests
        .map((request) => request['method'])
        .toSet();
    expect(methods, containsAll(MmReadMethodB.all));
    // MMC: 쓰기 표 1만 더해진다(쓰기 · 미리보기 RPC 0 — 누르지 않았다).
    expect(
      methods.difference({
        ...MmReadMethod.all,
        ...MmReadMethodB.all,
        MmWriteMethod.capabilities,
        for (final item in _m1Fixture['responses'] as List)
          (item as Map)['method'] as String,
      }),
      isEmpty,
    );
    // ④ asset_map · ⑦ store 기존 호출은 줄지 않았다.
    for (final method in [
      'asset_map.list',
      'asset_map.check',
      'store.status',
    ]) {
      expect(methods, contains(method), reason: method);
    }
    expect(backend.legacy, contains('metadata.debug.get'));
    _expectNoMockStrings();
    expect(tester.takeException(), isNull);
  });

  // --- MMC D1 화면: ⑧ JP 업데이트 감지 · ⑥ 추가 후보(contracts detect-v1 fixture 그대로) -------------

  testWidgets('⑧ 감지: 누를 때만 읽고 판정 · 고정 대비 설치본 · 파일 6개 · 검증 수준 · 사유를 보인다', (
    tester,
  ) async {
    final backend = _Backend({
      MmReadMethodDetect.detect: (params) => _detectCase(
        params['mode'] == 'quick'
            ? 'detect_quick_unconfirmed'
            : 'detect_hash_time_limit',
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-updates');
    expect(find.byKey(const ValueKey('mm-detect')), findsOneWidget);
    expect(backend.paramsOf(MmReadMethodDetect.detect), isEmpty);

    await _tapKey(tester, 'mm-detect-quick');
    expect(backend.paramsOf(MmReadMethodDetect.detect), [
      {'mode': 'quick'},
    ]);
    expect(
      _inKey('mm-detect-verdict', find.text(MmDetectVerdict.unconfirmed.label)),
      findsOneWidget,
    );
    expect(_keysStarting('mm-detect-file-'), findsNWidgets(6));
    expect(find.textContaining('비교 기준: 고정 기록(lock)으로 검증'), findsOneWidget);

    await _tapKey(tester, 'mm-detect-full');
    expect(
      find.textContaining(MmDetectReason.hashTimeLimit.text),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  // R-50(MMC 11-28 23:10): 판정 배지 아래 첫 줄 = 멈춘 지점(labels.stage) · 근거 줄 · 실패 기록 줄, null이면 quick · full 안내.
  testWidgets('⑧ 감지 R-50: 멈춘 지점 한 줄 · 근거 · 실패 기록, quick · 판정 못 함 안내', (
    tester,
  ) async {
    var full = 'detect_stage_key_check_needed';
    final backend = _Backend({
      MmReadMethodDetect.detect: (params) => _detectCase(
        params['mode'] == 'quick' ? 'detect_quick_unconfirmed' : full,
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-updates');
    await _tapKey(tester, 'mm-detect-quick');
    expect(_text(tester, 'mm-detect-stage'), MmDetectStageUnknown.quick);
    expect(find.byKey(const ValueKey('mm-detect-stage-basis')), findsNothing);

    await _tapKey(tester, 'mm-detect-full');
    expect(
      _text(tester, 'mm-detect-stage'),
      MmDetectStageId.keyCheckNeeded.text,
    );
    expect(
      _text(tester, 'mm-detect-stage-basis'),
      '${MmDetectKeyFile.older.label} · 키 확인 2026-12-03T01:02:03Z · '
      '새 자료 2026-12-05T23:02:03Z',
    );
    expect(_text(tester, 'mm-detect-stage-note'), mmDetectKeyUnverifiedNote);

    full = 'detect_stage_data_not_downloaded';
    await _tapKey(tester, 'mm-detect-full');
    expect(
      _text(tester, 'mm-detect-stage'),
      MmDetectStageId.dataNotDownloaded.text,
    );
    expect(
      _text(tester, 'mm-detect-stage-basis'),
      '설치본 표 = jp-1.73.0-f41a2a65의 표',
    );
    expect(find.byKey(const ValueKey('mm-detect-stage-note')), findsNothing);

    full = 'detect_full_stage_unknown';
    await _tapKey(tester, 'mm-detect-full');
    expect(_text(tester, 'mm-detect-stage'), MmDetectStageUnknown.full);
    expect(find.byKey(const ValueKey('mm-detect-stage-basis')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑥ JP 추가 후보: 학생은 보기 전용 안내 · 아이템은 같은 id 변경 행으로 잇고 후보 등급 문구', (
    tester,
  ) async {
    final row = _change('cand.item.present.5002')
      ..['kind'] = 'item'
      ..['level'] = 'L1';
    final backend = _Backend({
      MmReadMethodB.changes: (_) => _ok(_changes([row], total: 1)),
      MmReadMethodDetect.candidates: (params) => _detectCase(
        (params['kind_ids']! as List).isEmpty
            ? 'candidates_new'
            : 'candidates_items_only',
      ),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-diff');
    expect(backend.paramsOf(MmReadMethodDetect.candidates), isEmpty);

    await _tapKey(tester, 'mm-diff-candidates-open');
    expect(find.byKey(const ValueKey('mm-candidates')), findsOneWidget);
    expect(
      _inKey(
        'mm-candidate-note-cand.student.10003',
        find.text(mmStudentCandidateNote),
      ),
      findsOneWidget,
    );
    // 학생 후보 행에는 단추가 없다.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-candidate-cand.student.10003')),
        matching: find.byType(MmButton),
      ),
      findsNothing,
    );
    expect(
      _text(tester, 'mm-candidates-item-source'),
      contains(MmCandidateVerification.storeInternal.label),
    );
    expect(
      _text(tester, 'mm-candidates-verification'),
      contains(MmCandidateVerification.lock.label),
    );

    await _tapKey(tester, 'mm-candidates-kind-item');
    expect(backend.paramsOf(MmReadMethodDetect.candidates).last['kind_ids'], [
      'item',
    ]);
    expect(
      find.byKey(const ValueKey('mm-candidate-unlinked-cand.item.equipment.3')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-candidate-show-cand.item.present.5002');
    expect(find.byKey(const ValueKey('mm-candidates')), findsNothing);
    expect(find.byKey(const ValueKey('mm-diff-detail')), findsOneWidget);
    expect(find.textContaining('순수 추가 — '), findsOneWidget);
    expect(find.textContaining('값만 바뀜 — '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑥ 새 JP 버전이 없으면 ⑥ 표 · 후보 칸 모두 같은 빈 상태 문구', (tester) async {
    final backend = _Backend({
      MmReadMethodB.changes: (_) => _bCase('reason_baseline_unavailable'),
      MmReadMethodDetect.candidates: (_) =>
          _detectCase('candidates_no_new_version'),
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-diff');
    expect(
      _inKey('mm-diff-empty', find.text(mmNoNewJpVersionText)),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-diff-candidates-open');
    expect(
      _inKey('mm-candidates-empty', find.text(mmNoNewJpVersionText)),
      findsOneWidget,
    );
    expect(
      find.textContaining(MmCandidatesReason.noNewVersion.text),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '⑥ R-39 예전 학생(catalog_gap_only): to null이어도 학생 행 · 고정 버전 줄 · 아이템 고르기 꺼짐',
    (tester) async {
      final backend = _Backend({
        MmReadMethodB.changes: (_) => _bCase('reason_baseline_unavailable'),
        MmReadMethodDetect.candidates: (_) =>
            _detectCase('candidates_old_students'),
      });
      await _pump(tester, backend);
      await _tapKey(tester, 'mm-rail-diff');
      await _tapKey(tester, 'mm-diff-candidates-open');
      expect(find.byKey(const ValueKey('mm-candidates-empty')), findsNothing);
      expect(
        find.byKey(const ValueKey('mm-candidate-cand.student.10150')),
        findsOneWidget,
      );
      expect(
        _inKey(
          'mm-candidate-note-cand.student.10150',
          find.text(mmStudentCandidateNote),
        ),
        findsOneWidget,
      );
      expect(
        _text(tester, 'mm-candidates-gap-source'),
        contains('jp-1.73.0-f41a2a65'),
      );
      expect(
        find.textContaining(MmCandidatesReason.catalogGapOnly.text),
        findsOneWidget,
      );
      // 예전 학생 Page는 학생 행만 온다 — 아이템만 고르기는 꺼진다.
      expect(
        tester
            .widget<MmButton>(
              find.byKey(const ValueKey('mm-candidates-kind-item')),
            )
            .onPressed,
        isNull,
      );
      // ⑨ R-59(MMC 11-28 19:43): 실제 모드도 학생 추가 승인 단추가 있다(R-39 1차의 'Mock 미리보기만'을 대체).
      expect(
        find.byKey(const ValueKey('mm-candidates-additions')),
        findsOneWidget,
      );
      expect(backend.paramsOf(MmReadMethodDetect.candidates), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '⑥ 목록에서는 학생 사정인 rule_parity_failed를 보이지 않는다(그 사유만이면 partial 아님)',
    (tester) async {
      final backend = _Backend({
        MmReadMethodB.changes: (_) => _ok(
          _changes([_change('c1')], total: 1),
          availability: 'partial',
          reasons: const ['rule_parity_failed'],
        ),
      });
      await _pump(tester, backend);
      await _tapKey(tester, 'mm-rail-diff');
      expect(_keysStarting('mm-diff-row-'), findsNWidgets(1));
      expect(find.byKey(const ValueKey('mm-partial-diff')), findsNothing);
      expect(
        _popoverTexts(tester),
        isNot(contains(MmUnavailableReason.ruleParityFailed.text)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  // ⑨ R-59(MMC 11-28 19:43 · CM 22:20): 실제 모드도 ⑥ JP 추가 후보 칸에 '학생 추가 승인' 단추가 있다. 창은 같은 연결로
  // 감지 후보 · 승인 목록 · 폼을 읽고, 승인은 사람이 확인을 누를 때만 백엔드에 1건 간다(Mock 메모리 0).
  testWidgets('⑥ ⑨ 실제 모드 학생 추가 승인: 단추 → 창 → 폼 → 확인 뒤 승인 1건이 백엔드로 간다', (
    tester,
  ) async {
    const candidate = 'cand.student.10150';
    final form = _additionsCase('form_get_new');
    final formResult = form['result'] as Map<String, dynamic>;
    (formResult['data'] as Map<String, dynamic>)
      ..['candidate_id'] = candidate
      ..['character_id'] = 10150;
    final formSnapshot = formResult['snapshot_id'] as String;
    final written = _additionsCase('approve_written');
    (((written['result'] as Map<String, dynamic>)['data']
              as Map<String, dynamic>)['view']
          as Map<String, dynamic>)
      ..['candidate_id'] = candidate
      ..['character_id'] = 10150;
    final backend = _Backend({
      MmReadMethodB.changes: (_) => _bCase('reason_baseline_unavailable'),
      MmReadMethodDetect.candidates: (_) =>
          _detectCase('candidates_old_students'),
      MmAdditionsMethod.approvalsGet: (_) =>
          _additionsCase('approvals_get_no_new_version'),
      MmAdditionsMethod.formGet: (_) => form,
      MmAdditionsMethod.approve: (_) => written,
    });
    await _pump(tester, backend);
    await _tapKey(tester, 'mm-rail-diff');
    await _tapKey(tester, 'mm-diff-candidates-open');
    expect(
      find.byKey(const ValueKey('mm-candidates-additions')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-candidates-additions');
    expect(find.byKey(const ValueKey('mm-add-dialog')), findsOneWidget);
    // 창의 후보 목록 · 승인 목록은 백엔드에서 읽는다(⑥ 칸 1 + 창 1).
    expect(backend.paramsOf(MmReadMethodDetect.candidates), hasLength(2));
    expect(backend.paramsOf(MmAdditionsMethod.approvalsGet), hasLength(1));
    expect(find.byKey(const ValueKey('mm-add-row-$candidate')), findsOneWidget);
    await _tapKey(tester, 'mm-add-row-$candidate');
    expect(backend.paramsOf(MmAdditionsMethod.formGet), [
      {'candidate_id': candidate},
    ]);
    expect(find.byKey(const ValueKey('mm-add-form')), findsOneWidget);
    // 입력만으로는 아무것도 보내지 않는다.
    await tester.enterText(
      find.byKey(const ValueKey('mm-add-id')),
      'shiroko_swimsuit',
    );
    await tester.enterText(
      find.byKey(const ValueKey('mm-add-name')),
      '시로코(수영복)',
    );
    await tester.pumpAndSettle();
    await _tapKey(tester, 'mm-add-approve');
    expect(find.byKey(const ValueKey('mm-add-confirm')), findsOneWidget);
    expect(backend.paramsOf(MmAdditionsMethod.approve), isEmpty);
    await _tapKey(tester, 'mm-add-confirm-ok');
    expect(backend.paramsOf(MmAdditionsMethod.approve), [
      {
        'candidate_id': candidate,
        'student_id': 'shiroko_swimsuit',
        'display_name': '시로코(수영복)',
        'group': '시로코',
        'variant': '수영복',
        'has_favorite_item': 'no',
        'reason': null,
        'expected_snapshot_id': formSnapshot,
        'kr_release': null,
      },
    ]);
    expect(find.byKey(const ValueKey('mm-add-written')), findsOneWidget);
    expect(backend.paramsOf(MmAdditionsMethod.hold), isEmpty);
    await _tapKey(tester, 'mm-add-close');
    expect(find.byKey(const ValueKey('mm-add-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑥ ⑨ 실제 모드 학생 추가 창은 Mock 출처가 아니다(같은 연결 · 미리보기 아님)', (
    tester,
  ) async {
    final backend = _Backend();
    final services = DeveloperToolServices.forClient(backend);
    final preview = services.preview;
    expect(preview, isA<MmAdditionsHost>());
    final additions = (preview as MmAdditionsHost).additions!;
    expect(additions.isPreview, isFalse);
    expect(additions.transport, same(backend));
    expect(backend.requests, isEmpty);
  });
}
