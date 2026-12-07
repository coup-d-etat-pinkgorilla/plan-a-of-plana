// MM1 틀 시험: ④ 게임 폴더 연결 · ⑦ 출처에 지금 자산 · 저장소 기능이 그대로(기존 서비스 호출 그대로), ③ · ⑤ · ⑥ · ⑧ · ⑨ 화면(MM2 — 호출 0),
// 그리고 세 모드(미리보기 · 실제 · 빈 Mock) × 2560×1392 · 1920×1080 · 1400×900에서 모든 탭 · ② 하위 화면 넘침 0.
// 실제 시간 대기 0(가짜 전송 · 즉시 끝나는 Future).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_page.dart';
import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_contract_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture() =>
    jsonDecode(
          File(
            '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

class _FakeTransport implements ToolEnvelopeTransport {
  _FakeTransport(this.responses);

  final Map<String, Object?> responses;
  final requests = <Map<String, Object?>>[];

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    requests.add(request);
    final response = responses[request['method']];
    if (response == null) throw StateError('Unexpected ${request['method']}');
    return jsonDecode(jsonEncode(response));
  }
}

_FakeTransport _fixtureTransport() => _FakeTransport({
  for (final item in _fixture()['responses'] as List)
    (item as Map)['method'] as String: item['message'],
});

/// MMA: 실제 모드 ② · ③ · ⑦ · 도구 머리는 A 읽기 9 메서드(커밋된 `contracts/` fixture를 직접 읽는다).
_FakeTransport _readTransport() => _FakeTransport({
  for (final item
      in (jsonDecode(
                File(
                  '../contracts/fixtures/developer_tools_metadata_read_v1.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)['cases']
          as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
});

const _assets = {
  'portrait': true,
  'portrait_asset': 'assets/student_portraits/hoshino.png',
  'eleph': false,
  'eleph_asset': null,
  'match_found': 0,
  'match_total': 1,
};

class _LegacyClient implements ToolBackend {
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    switch (method) {
      case 'metadata.debug.list':
        return {
          'rows': [
            {
              'student_id': 'hoshino',
              'display_name': '호시노',
              'server': 'KR',
              'group': '호시노',
              'variant': '—',
              'school': '아비도스',
              'rarity': '—',
              'attack_type': '관통',
              'defense_type': '중장',
              'role': '—',
              'position': '—',
              'weapon_type': '—',
              'favorite_item_jp': '—',
              'favorite_item_kr': '—',
              'multi_form_count': 2,
              ..._assets,
            },
          ],
          'counts': {'all': 1, 'kr': 1, 'jp': 0},
          'visible_count': 1,
        };
      case 'metadata.debug.get':
        return {
          'student_id': params['student_id'],
          'display_name': '호시노',
          'template_name': 'hoshino.png',
          'server': 'KR',
          'assets': _assets,
          'forms': [
            {'label': '1', 'template_name': 'hoshino.png'},
            {'label': '2', 'template_name': 'hoshino_1.png'},
          ],
          'form_count': 2,
          'fields': <dynamic>[],
        };
      case 'metadata.list':
        return {
          'fields': [
            {'name': 'student_id', 'label': 'Student ID', 'type': 'text'},
            {'name': 'display_name', 'label': 'Display Name', 'type': 'text'},
          ],
          'students': [
            {
              'student_id': 'hoshino',
              'display_name': '호시노',
              'group': '호시노',
              'template_name': 'hoshino.png',
              'jp_only': false,
            },
          ],
          'total': 1,
        };
      case 'metadata.get':
        return {
          'student_id': params['student_id'],
          'jp_only': false,
          'metadata': {'display_name': '호시노'},
        };
      case 'metadata.forms.get':
        return {
          'student_id': params['student_id'],
          'forms': <dynamic>[],
          'form_count': 0,
        };
    }
    throw StateError('Unexpected legacy method $method');
  }
}

Future<void> _pump(
  WidgetTester tester,
  DeveloperToolServices services,
  Size size,
) async {
  // 넘침이 나면 어느 위젯인지 남긴다(시험 기본 처리기는 그대로 부른다).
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

/// 모든 탭과 ② 하위 화면을 차례로 연다. 열 때마다 넘침(FlutterError) 0을 확인한다.
Future<void> _visitAll(WidgetTester tester, {String? studentId}) async {
  void check(String where) {
    expect(tester.takeException(), isNull, reason: where);
  }

  check('처음 화면');
  for (final tab in MetadataManagerTab.values) {
    await _tapKey(tester, 'mm-rail-${tab.keyName}');
    check(tab.name);
  }
  await _tapKey(tester, 'mm-rail-students');
  if (studentId != null) {
    await _tapKey(tester, 'mm-student-row-$studentId');
    check('요약');
    for (final view in ['detail', 'aliases', 'gifts', 'growth']) {
      await _tapKey(tester, 'mm-summary-$view');
      check(view);
      await _tapKey(tester, 'mm-students-back');
    }
    await _tapKey(tester, 'mm-summary-detail');
    await _tapKey(tester, 'mm-detail-editor');
    check('편집기');
    await _tapKey(tester, 'mm-editor-back');
    check('편집기에서 상세로');
  } else {
    await _tapKey(tester, 'mm-students-add');
    check('편집기(새 학생)');
    await _tapKey(tester, 'mm-editor-back');
  }
}

void main() {
  testWidgets('④ · ⑦은 지금 기능 그대로(기존 서비스 호출), ③ · ⑤ · ⑥ · ⑧ · ⑨는 MM2 화면(호출 0)', (
    tester,
  ) async {
    final transport = _fixtureTransport();
    await _pump(
      tester,
      DeveloperToolServices(
        client: _LegacyClient(),
        metadataManager: ProtocolMetadataManagerService(transport),
      ),
      const Size(2560, 1392),
    );
    // 도구 머리 · ① 배포 점검이 store.status를 한 번 읽는다.
    expect(transport.requests.map((request) => request['method']), [
      'store.status',
    ]);

    await _tapKey(tester, 'mm-rail-sources');
    expect(transport.requests.map((request) => request['method']), [
      'store.status',
      'store.status',
      'store.versions',
    ]);
    expect(
      find.byKey(const ValueKey('metadata-manager-sources')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('metadata-manager-store-connected')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('metadata-manager-pin-jp')),
      findsOneWidget,
    );

    await _tapKey(tester, 'mm-rail-install-links');
    expect(transport.requests.skip(3).map((request) => request['method']), [
      'asset_map.list',
      'asset_map.check',
    ]);
    expect(transport.requests.last, {
      'version': 1,
      'method': 'asset_map.check',
      'params': {'scope': 'all'},
    });
    expect(find.text('실물 검증 아님(M4 필요)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('metadata-manager-assets-table')),
      findsOneWidget,
    );

    // MM2: 자리 → 화면. 옛 자리 key는 탭 바깥에 그대로 있고, "MM2에서 만듭니다." 자리는 남지 않는다.
    const placeholders = {
      'items': ('mm-placeholder-items', 'mm-tab-items'),
      'recognition': ('mm-placeholder-recognition', 'mm-tab-recognition'),
      'diff': ('mm-placeholder-diff', 'mm-tab-diff'),
      'updates': ('metadata-manager-updates-placeholder', 'mm-tab-updates'),
      'release': ('metadata-manager-release-placeholder', 'mm-tab-release'),
    };
    for (final MapEntry(key: rail, value: (oldKey, tabKey))
        in placeholders.entries) {
      await _tapKey(tester, 'mm-rail-$rail');
      expect(find.byKey(ValueKey(oldKey)), findsOneWidget, reason: rail);
      expect(find.byKey(ValueKey(tabKey)), findsOneWidget, reason: rail);
      expect(
        find.text('MM2에서 만듭니다.', skipOffstage: false),
        findsNothing,
        reason: rail,
      );
    }
    // 새 자료가 필요한 탭(③ ⑤ ⑥ ⑧ ⑨)은 실제 모드에서 아무것도 부르지 않는다.
    expect(transport.requests, hasLength(5));
    expect(tester.takeException(), isNull);
  });

  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';
    testWidgets('$name 미리보기: 모든 탭 · ② 하위 화면 넘침 0', (tester) async {
      await _pump(tester, DeveloperToolServices.mockPreview(), size);
      await _visitAll(tester, studentId: 'student_10112');
      await _tapKey(tester, 'mm-rail-overview');
      await tester.tap(find.text('점검 통과'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '점검 통과 장면');
    });

    testWidgets('$name 실제 모드: 모든 탭 · ② 하위 화면 넘침 0', (tester) async {
      await _pump(
        tester,
        DeveloperToolServices(
          client: _LegacyClient(),
          metadataManager: ProtocolMetadataManagerService(_fixtureTransport()),
          preview: ContractMetadataPreviewSource(
            MetadataReadClient(_readTransport()),
          ),
        ),
        size,
      );
      await _visitAll(tester, studentId: 'test_a');
    });

    testWidgets('$name 빈 Mock: 모든 탭 넘침 0', (tester) async {
      await _pump(tester, const DeveloperToolServices.mock(), size);
      await _visitAll(tester);
    });
  }
}
