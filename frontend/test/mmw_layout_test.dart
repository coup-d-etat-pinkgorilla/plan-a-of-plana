// MMC 넘침 시험: 세 모드(실제 가짜 백엔드 · 빈 Mock · Mock 미리보기) × 2560×1392 · 1920×1080 · 1400×900에서 ⑧ 단계 미리보기 결과 ·
// ⑨ 배포본 미리보기 결과 · 쓰기 확인 대화상자(⑨ 동봉물 체크 · ① 경고 확인) 넘침 0. 실제 모드는 커밋된 contracts fixture(A · B · M1 ·
// 쓰기)를 직접 읽고, 미리보기 결과는 막힌 이유가 여러 줄인 긴 경우로 그린다. 실제 모드 예시 자료 0. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

final _writeFixture = _json(
  '../contracts/developer-tools-metadata-write-v1.fixtures.json',
);

Map<String, dynamic> _writeCase(String id) => _copy(
  (_writeFixture['cases'] as List).cast<Map>().firstWhere(
    (item) => item['id'] == id,
  )['response'],
);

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
  MmWriteMethod.capabilities: _writeCase('write_capabilities_proposed'),
};

const _long = '아주 긴 서버 문구 — 좁은 창에서도 말줄임으로 한 칸 안에 머물러야 하고 옆 칸을 밀어내지 않아야 합니다';

Map<String, dynamic> _readData(String method) =>
    _copy(((_responses[method]! as Map)['result'] as Map)['data']);

Map<String, Object?> _page(Object? data) => {
  'version': 1,
  'ok': true,
  'result': {
    'schema_version': 1,
    'availability': 'partial',
    'snapshot_id': 'a' * 64,
    'state_revision': null,
    'data': data,
    'unavailable_reasons': ['verification_incomplete'],
  },
};

/// 미리보기 응답(보낸 snapshot 그대로) — 막힌 이유 · 바뀔 자리가 길고 여러 줄.
Map<String, dynamic> _dryRun(String caseId, Map<String, Object?> params) {
  final response = _writeCase(caseId);
  final result = response['result'] as Map<String, dynamic>;
  result['previous_snapshot_id'] = params['expected_snapshot_id'];
  result['snapshot_id'] = params['expected_snapshot_id'];
  final plan = (result['data'] as Map)['plan'] as Map<String, dynamic>;
  if (params['step_number'] case final int number) {
    plan['step_number'] = number;
  }
  plan['ready'] = false;
  plan['blocked_by'] = [for (var i = 1; i <= 8; i++) '$_long · $i'];
  for (final change in plan['expected_changes'] as List) {
    (change as Map)['note'] = _long;
  }
  return response;
}

class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
    final params = (request['params']! as Map).cast<String, Object?>();
    final Object? response = switch (method) {
      MmReadMethodB.updatePlan => _page(() {
        final data = _readData(method);
        final step = (data['steps'] as List).first as Map;
        data['steps'] = [
          for (var number = 1; number <= 9; number++)
            {...step, 'number': number, 'title': '$_long $number'},
        ];
        return data;
      }()),
      MmReadMethodB.releasePlan => _page(() {
        final data = _readData(method);
        final bundle = (data['bundles'] as List).first as Map;
        data['bundles'] = [
          for (final id in ['snapshot', 'first_run', 'release'])
            {...bundle, 'id': id, 'label': '$_long $id', 'checked': null},
        ];
        return data;
      }()),
      MmWriteMethod.updateStepDryRun => _dryRun(
        'update_step_dry_run_blocked',
        params,
      ),
      MmWriteMethod.releaseBuildDryRun => _dryRun(
        'release_build_dry_run_blocked',
        params,
      ),
      _ => _responses[method],
    };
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
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _check(WidgetTester tester, String what) {
  expect(tester.takeException(), isNull, reason: what);
}

/// ⑧ 마지막 단계 미리보기 · ⑨ 배포본 미리보기(버튼이 켜져 있으면 실행하고 결과까지).
Future<void> _sweepDryRuns(WidgetTester tester, {required int lastStep}) async {
  await _tapKey(tester, 'mm-rail-updates');
  _check(tester, '⑧');
  final step = find.byKey(ValueKey('mm-update-step-$lastStep'));
  if (step.evaluate().isNotEmpty) {
    await _tapKey(tester, 'mm-update-step-$lastStep');
    final button = tester.widget<MmButton>(
      find.byKey(const ValueKey('mm-update-dry-run')),
    );
    if (button.onPressed != null) {
      await _tapKey(tester, 'mm-update-dry-run');
      expect(
        find.byKey(const ValueKey('mm-update-dry-run-result')),
        findsOneWidget,
      );
    }
  }
  _check(tester, '⑧ 미리보기 결과');
  await _tapKey(tester, 'mm-rail-release');
  final release = tester.widget<MmButton>(
    find.byKey(const ValueKey('mm-release-dry-run')),
  );
  if (release.onPressed != null) {
    await _tapKey(tester, 'mm-release-dry-run');
    expect(
      find.byKey(const ValueKey('mm-release-dry-run-result')),
      findsOneWidget,
    );
  }
  _check(tester, '⑨ 미리보기 결과');
}

void main() {
  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name 실제 모드(긴 막힌 이유 · 확인 대화상자): 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.forClient(_Backend()), size);
      await _sweepDryRuns(tester, lastStep: 9);
      await _tapKey(tester, 'mm-release-bundle-release');
      expect(find.byKey(const ValueKey('mm-write-confirm')), findsOneWidget);
      _check(tester, '⑨ 확인 대화상자');
      await _tapKey(tester, 'mm-write-confirm-cancel');
      expect(find.byKey(const ValueKey('mm-write-confirm')), findsNothing);
      // 실제 모드 예시 자료 0(Mock 미리보기에만 있는 문자열 — fixture의 "합성 예시"는 계약 예시라 남는다).
      for (final text in const [
        'Mock 미리보기 · 메모리에만',
        '예시 · mock-step-',
        '예시 · build_windows_release',
        'example-release',
      ]) {
        expect(
          find.textContaining(text, findRichText: true, skipOffstage: false),
          findsNothing,
          reason: text,
        );
      }
    });

    testWidgets('$name 빈 Mock: 미리보기 버튼 꺼짐 · 넘침 0', (tester) async {
      await _pump(tester, const DeveloperToolServices.mock(), size);
      await _sweepDryRuns(tester, lastStep: 9);
      expect(
        tester
            .widget<MmButton>(find.byKey(const ValueKey('mm-release-dry-run')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('$name Mock 미리보기(① 확인 대화상자 · 미리보기 2): 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.mockPreview(), size);
      await _tapKey(tester, 'mm-ack-open-b-kr-manual');
      await tester.enterText(
        find.byKey(const ValueKey('mm-ack-reason-b-kr-manual')),
        _long,
      );
      await tester.pump();
      await _tapKey(tester, 'mm-ack-b-kr-manual');
      expect(find.byKey(const ValueKey('mm-write-confirm')), findsOneWidget);
      _check(tester, '① 확인 대화상자');
      await _tapKey(tester, 'mm-write-confirm-cancel');
      await _sweepDryRuns(tester, lastStep: 7);
    });
  }
}
