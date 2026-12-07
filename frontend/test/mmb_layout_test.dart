// MMB 넘침 시험: 세 모드(실제 가짜 백엔드 · 빈 Mock · Mock 미리보기) × 2560×1392 · 1920×1080 · 1400×900에서 ① 배포 점검 ·
// ② 상세 · 선물 · 성장 · ④ 게임 폴더 연결(서버 목록 · 구조 점검) · ⑤ 템플릿 목록 · 미리보기 · 커버리지 · ⑥ · ⑧ · ⑨ 넘침 0.
// 실제 모드는 커밋된 contracts fixture(A · B · M1)를 직접 읽고 B 응답을 모두 partial(Page 사유 23종)로 바꿔 배지 · 사유가 가장
// 많은 꼴로 본다. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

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

/// B Page 사유 23종을 모두 붙인 partial(data는 그대로).
Object? _allPartial(Object? response) {
  final copy = jsonDecode(jsonEncode(response)) as Map<String, dynamic>;
  final result = copy['result'] as Map<String, dynamic>;
  result['availability'] = 'partial';
  result['unavailable_reasons'] = [
    for (final reason in MmUnavailableReason.bPage) reason.wire,
  ];
  return copy;
}

/// ⑤ 미리보기는 fixture 합성 그림(1 × 1)을 고른 id로.
Object? _withPreview(Object? response, Map<String, Object?> params) {
  final copy = _allPartial(response)! as Map<String, dynamic>;
  final previewId = params['preview_id'] as String?;
  if (previewId == null) return copy;
  final fixture = _json(
    '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
  );
  final preview = (fixture['cases'] as List).cast<Map>().firstWhere(
    (item) => item['id'] == 'recognition_preview_synthetic_pixel',
  )['response']['result']['data']['preview'];
  (copy['result']['data'] as Map)['preview'] = {
    ...(preview as Map),
    'template_id': previewId,
    'snapshot_id': params['snapshot_id'],
  };
  return copy;
}

/// 실제 백엔드 자리(레거시 + envelope 전송).
class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
    final params = (request['params']! as Map).cast<String, Object?>();
    final response = _responses[method];
    if (response == null) throw StateError('Unexpected $method');
    if (method == MmReadMethodB.recognition) {
      return _withPreview(response, params);
    }
    return MmReadMethodB.all.contains(method)
        ? _allPartial(response)
        : jsonDecode(jsonEncode(response));
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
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
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

/// ① · ② 선물 · 성장 · ④ · ⑤ · ⑥ · ⑧ · ⑨를 돌며 넘침을 본다. [studentId]가 있으면 ② 상세 · 선물 · 성장도.
Future<void> _sweep(
  WidgetTester tester, {
  required String? studentId,
  required String? templateId,
  required bool real,
}) async {
  void check(String where) =>
      expect(tester.takeException(), isNull, reason: where);
  await _tapKey(tester, 'mm-rail-overview');
  check('①');
  if (studentId != null) {
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-$studentId');
    for (final view in ['detail', 'gifts', 'growth']) {
      await _tapKey(tester, 'mm-summary-$view');
      check('② $view');
      await _tapKey(tester, 'mm-students-back');
    }
  }
  await _tapKey(tester, 'mm-rail-install-links');
  check('④');
  if (real) {
    await _tapText(tester, '구조 점검 (asset_map)');
    check('④ 구조 점검');
    await _tapText(tester, '연결 목록 (서버)');
  }
  await _tapKey(tester, 'mm-rail-recognition');
  check('⑤ 목록');
  if (templateId != null) {
    await _tapKey(tester, 'mm-templates-row-$templateId');
    check('⑤ 미리보기');
    await tester.tap(find.text('4×'));
    await tester.pumpAndSettle();
    check('⑤ 4×');
  }
  await _tapText(tester, '커버리지 · 빠진 템플릿');
  check('⑤ 커버리지');
  await _tapKey(tester, 'mm-rail-diff');
  check('⑥');
  await _tapKey(tester, 'mm-rail-updates');
  check('⑧');
  await _tapKey(tester, 'mm-rail-release');
  check('⑨');
}

void main() {
  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name 실제 모드(B · 모두 partial): 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.forClient(_Backend()), size);
      await _sweep(
        tester,
        studentId: 'test_a',
        templateId: 'synthetic_a',
        real: true,
      );
    });

    testWidgets('$name 빈 Mock: 넘침 0', (tester) async {
      await _pump(tester, const DeveloperToolServices.mock(), size);
      await _sweep(tester, studentId: null, templateId: null, real: false);
    });

    testWidgets('$name Mock 미리보기: 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.mockPreview(), size);
      await _sweep(
        tester,
        studentId: 'student_10112',
        templateId: 'mock_tpl_1_1080',
        real: false,
      );
    });
  }
}
