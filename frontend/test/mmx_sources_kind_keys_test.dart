// CF ㉕-c 관리자 화면 M1: ⑦ 자료 종류 표 — `sources.get`이 JP · Steam에 같은 kind(`cost-effects`)를 한 줄씩 주어도 줄 key가
// 겹치지 않고 표가 그려진다(실제 백엔드 훑기 `mmx_screen_sweep_process_test`가 찾은 겹침 key 예외).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_page.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_source.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MmKindRow _row(String kind, String locked) => MmKindRow(
  kind: kind,
  locked: locked,
  latest: '—',
  items: '—',
  state: (MmBadgeKind.unknown, '아직 검증되지 않았습니다.'),
);

const _status = {
  'kind': 'unknown',
  'code': 'not_verified',
  'text': '아직 검증되지 않았습니다.',
};

Map<String, Object?> _kind(String kind, String version) => {
  'kind': kind,
  'locked_version': version,
  'latest_version': null,
  'item_count': null,
  'status': _status,
};

/// `sources.get`만 실제 꼴로 답하고, 나머지는 실패로 답하는 가짜 백엔드(⑦ 탭은 그 밖 실패를 각 칸에 보인다).
class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
    if (method == 'metadata.manager.sources.get') {
      // 커밋된 A 계약 fixture의 sources.get 답에 kinds만 바꾼다.
      final fixture =
          jsonDecode(
                File(
                  '../contracts/fixtures/developer_tools_metadata_read_v1.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final response = (fixture['cases'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere(
            (c) => (c['request'] as Map)['method'] == method,
          )['response'];
      final copy = jsonDecode(jsonEncode(response)) as Map<String, dynamic>;
      (copy['result'] as Map)['data']['kinds'] = [
        _kind('exceldb-json', 'jp-1.73.0-e2baf70e'),
        _kind('cost-effects', 'jp-1.73.0-e2baf70e'),
        _kind('cost-effects', 'steam-r464491-bbe68ad3'),
      ];
      return copy;
    }
    throw StateError('not in this test: $method');
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) => Future.error(StateError('not in this test: $method'));
}

void main() {
  test('같은 kind의 두 번째 줄부터 #n을 붙이고, 처음 줄은 예전 key 그대로', () {
    final kinds = [
      _row('exceldb-json', 'jp-1'),
      _row('cost-effects', 'jp-1'),
      _row('cost-effects', 'steam-1'),
      _row('cost-effects', 'steam-2'),
    ];
    final keys = [
      for (var i = 0; i < kinds.length; i++) mmSourcesKindRowKey(kinds, i),
    ];
    expect(keys, [
      'mm-sources-kind-exceldb-json',
      'mm-sources-kind-cost-effects',
      'mm-sources-kind-cost-effects#2',
      'mm-sources-kind-cost-effects#3',
    ]);
    expect(keys.toSet(), hasLength(keys.length));
  });

  testWidgets('⑦ 출처: 서버마다 같은 kind가 와도 자료 종류 표가 그려진다', (tester) async {
    tester.view.physicalSize = const Size(2560, 1392);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      DeveloperToolApp.services(
        toolId: 'metadata-manager',
        services: DeveloperToolServices.forClient(_Backend()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const ValueKey('mm-rail-sources')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('mm-sources-kind-cost-effects')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-sources-kind-cost-effects#2')),
      findsOneWidget,
    );
    expect(find.text('steam-r464491-bbe68ad3'), findsOneWidget);
  });
}
