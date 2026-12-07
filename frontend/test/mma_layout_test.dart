// MMA 넘침 시험: 세 모드(실제 가짜 백엔드 · 빈 Mock · Mock 미리보기) × 2560×1392 · 1920×1080 · 1400×900에서 도구 머리 · ② 목록 ·
// 상세 · 별명 · ③ 아이템(행 고름) · ⑦ 출처 넘침 0. 실제 모드는 커밋된 contracts fixture를 직접 읽고, 목록 · 출처 · 머리를 모두
// partial(사유 10종)로 바꿔 배지 · 사유가 가장 많은 꼴로 본다. 실제 시간 대기 0.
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
      in _json(
            '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
          )['responses']
          as List)
    (item as Map)['method'] as String: item['message'],
};

/// 모든 사유가 붙은 partial로 바꾼다(data는 그대로).
Object? _allPartial(Object? response) {
  final copy = jsonDecode(jsonEncode(response)) as Map<String, dynamic>;
  final result = copy['result'] as Map<String, dynamic>;
  result['availability'] = 'partial';
  result['unavailable_reasons'] = [
    for (final reason in MmUnavailableReason.aPage) reason.wire,
  ];
  return copy;
}

const _partialMethods = {
  MmReadMethod.status,
  MmReadMethod.studentsList,
  MmReadMethod.studentsBasicGet,
  MmReadMethod.studentsFormsGet,
  MmReadMethod.studentsAliasesGet,
  MmReadMethod.studentsAliasesIndex,
  MmReadMethod.itemsList,
  MmReadMethod.sourcesGet,
};

/// 실제 백엔드 자리(레거시 + envelope 전송).
class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
    final response = _responses[method];
    if (response == null) throw StateError('Unexpected $method');
    return _partialMethods.contains(method)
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

Finder _keysStarting(String prefix) => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith(prefix),
);

/// 머리 · ② · ③ · ⑦을 차례로 연다. 열 때마다 넘침(FlutterError) 0.
Future<void> _visit(WidgetTester tester, {String? studentId}) async {
  void check(String where) =>
      expect(tester.takeException(), isNull, reason: where);

  check('도구 머리');
  await _tapKey(tester, 'mm-rail-students');
  check('② 목록');
  if (studentId != null) {
    await _tapKey(tester, 'mm-student-row-$studentId');
    check('② 요약');
    await _tapKey(tester, 'mm-summary-detail');
    check('② 상세');
    await _tapKey(tester, 'mm-detail-aliases');
    check('② 별명');
    await _tapKey(tester, 'mm-students-back');
  }
  await _tapKey(tester, 'mm-rail-items');
  check('③');
  final rows = _keysStarting('mm-items-row-');
  if (rows.evaluate().isNotEmpty) {
    await tester.tap(rows.first);
    await tester.pumpAndSettle();
    check('③ 고른 아이템');
  }
  await _tapKey(tester, 'mm-rail-sources');
  check('⑦');
}

void main() {
  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name 실제 모드(A · 모두 partial): 머리 · ② · ③ · ⑦ 넘침 0', (
      tester,
    ) async {
      await _pump(tester, DeveloperToolServices.forClient(_Backend()), size);
      expect(find.byKey(const ValueKey('mm-partial-head')), findsOneWidget);
      await _visit(tester, studentId: 'test_a');
      expect(find.byKey(const ValueKey('mm-partial-sources')), findsOneWidget);
    });

    testWidgets('$name 빈 Mock: 머리 · ② · ③ · ⑦ 넘침 0', (tester) async {
      await _pump(tester, const DeveloperToolServices.mock(), size);
      await _visit(tester);
    });

    testWidgets('$name Mock 미리보기: 머리 · ② · ③ · ⑦ 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.mockPreview(), size);
      await _visit(tester, studentId: 'student_10112');
    });
  }
}
