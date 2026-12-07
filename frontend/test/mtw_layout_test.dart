// MTW 넘침 시험: 세 모드(실제 가짜 백엔드 · 빈 Mock · Mock 미리보기) × 2560×1392 · 1920×1080 · 1400×900에서 ⑤ 세 번째 보기
// "생성 검수(초안)"의 목록 · 상세(parity 다름 안내 포함) · 미리보기 4× · 실패 미리보기 · 커버리지 · `target.other` 안내 넘침 0.
// 실제 모드는 커밋된 contracts fixture(A · B · M1 · 생성 검수 — 생성 검수 fixture는 `contracts/` 바로 아래)를 직접 읽고, 생성 검수
// Page는 fixture 그대로 partial(사유 2)이다. 실제 모드 예시 자료 0. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

final Map<String, Object?> _responses = {
  for (final item
      in _json(
            '../contracts/fixtures/developer_tools_metadata_read_v1.json',
          )['cases']
          as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item
      in (_json(
                '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
              )['cases']
              as List)
          .take(9))
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item
      in _json(
            '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
          )['responses']
          as List)
    (item as Map)['method'] as String: item['message'],
};

final _generation = _json(
  '../contracts/developer-tools-metadata-generation-v1.fixtures.json',
);

Map<String, dynamic> _generationCase(String name) => _copy(
  (_generation['valid'] as List).cast<Map>().firstWhere(
    (item) => item['name'] == name,
  )['instance'],
);

/// 생성 검수: 목록은 fixture `runtime_parity_different`(26행 · fixture.0이 다름), 미리보기는 fixture 성공 그림 — `fixture.4`만 실패.
Object? _generationResponse(Map<String, Object?> params) {
  final response = _generationCase('runtime_parity_different');
  final previewId = params['preview_id'] as String?;
  if (previewId != null) {
    final source = previewId == 'fixture.4'
        ? 'preview_failure_list_preserved'
        : 'preview_success';
    final preview = _copy(
      (_generationCase(source)['result']['data'] as Map)['preview'],
    )..['template_id'] = previewId;
    ((response['result'] as Map)['data'] as Map)['preview'] = preview;
  }
  return response;
}

/// ⑤ 템플릿 목록 facet에 기타(미확인) 위치를 둔다(생성 검수 안내 확인용).
Object? _recognitionResponse() {
  final response = _copy(_responses[MmReadMethodB.recognition]);
  ((response['result'] as Map)['data'] as Map)['template_categories'] = [
    {'id': 'target.other', 'label': '비교 위치 미확인', 'count': 1},
  ];
  return response;
}

/// 실제 백엔드 자리(envelope 전송).
class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
    final params = (request['params']! as Map).cast<String, Object?>();
    if (method == MmReadMethodGeneration.get) {
      return jsonDecode(jsonEncode(_generationResponse(params)));
    }
    if (method == MmReadMethodB.recognition) {
      return jsonDecode(jsonEncode(_recognitionResponse()));
    }
    final response = _responses[method];
    if (response == null) throw StateError('Unexpected $method');
    return jsonDecode(jsonEncode(response));
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async => throw StateError('Unexpected legacy $method');
}

Future<void> _pump(
  WidgetTester tester,
  DeveloperToolServices services,
  Size size,
) async {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    debugPrint(details.toString());
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    DeveloperToolApp.services(toolId: 'metadata-manager', services: services),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(const ValueKey('mm-generation-search')),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await tester.pumpAndSettle();
}

/// 생성 검수 보기를 돌며 넘침을 본다. [rows]가 있으면 (정상 행, 실패 행) 미리보기 · 4×도.
Future<void> _sweep(
  WidgetTester tester, {
  required (String, String)? rows,
  bool other = false,
}) async {
  void check(String where) =>
      expect(tester.takeException(), isNull, reason: where);
  await _tapKey(tester, 'mm-rail-recognition');
  check('⑤');
  if (other) {
    // 기타(미확인)를 ⑤ 공용 위치로 고른 채 넘어간다.
    await _tapKey(tester, 'mm-template-target');
    await _tapText(tester, '비교 위치 미확인 · 1');
  }
  await _tapText(tester, '생성 검수(초안)');
  check('생성 검수 목록 · 커버리지');
  if (other) {
    expect(
      find.byKey(const ValueKey('mm-generation-other-notice')),
      findsOneWidget,
    );
  }
  if (rows == null) return;
  final (ok, failed) = rows;
  await _search(tester, ok);
  await _tapKey(tester, 'mm-generation-row-$ok');
  check('생성 검수 상세 · 미리보기');
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('mm-generation-zoom')),
      matching: find.text('4×'),
    ),
  );
  await tester.pumpAndSettle();
  check('생성 검수 미리보기 4×');
  await _search(tester, failed);
  await _tapKey(tester, 'mm-generation-row-$failed');
  expect(
    find.byKey(const ValueKey('mm-generation-preview-failed')),
    findsOneWidget,
  );
  check('생성 검수 미리보기 실패');
}

void main() {
  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name 실제 모드(생성 검수 partial · parity 다름 · 기타 위치 안내): 넘침 0', (
      tester,
    ) async {
      await _pump(tester, DeveloperToolServices.forClient(_Backend()), size);
      await _sweep(tester, rows: ('fixture.0', 'fixture.4'), other: true);
      expect(
        find.byKey(const ValueKey('mm-generation-different')),
        findsNothing,
      );
      // 실제 모드 예시 자료 0.
      expect(
        find.textContaining('mock.', findRichText: true, skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('$name 빈 Mock: 넘침 0', (tester) async {
      await _pump(tester, const DeveloperToolServices.mock(), size);
      await _sweep(tester, rows: null);
    });

    testWidgets('$name Mock 미리보기: 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.mockPreview(), size);
      await _sweep(
        tester,
        rows: ('mock.relationship_rank.runtime.7', 'mock.star.compose.3'),
      );
    });
  }
}
