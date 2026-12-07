// MM2 ③ 아이템 · 재화 · ④ 게임 폴더 연결 시험(시안 MM-Items · MM-Install-Links · MM-Install-Links-Missing).
// ③ 분류 · 문제 먼저 정렬 · 필터(한글명 없음 · 아이콘 없음) · 한글명 저장(Mock 메모리), ④ 실제 모드의 `asset_map.list` · `asset_map.check`
// 호출 · 인자 · 결과 필드가 MM1 전과 같음, 판정 필터 · 수 · 항목 상세, 못 찾음 · 일부 실패 상태, 폴더 바꾸기 꺼짐, 실제 모드 예시 자료 0.
// 실제 시간 대기 0(가짜 전송 · 즉시 끝나는 Future).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_mock.dart';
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

/// ③ · ④는 레거시 메서드를 부르지 않는다.
class _NoLegacy implements ToolBackend {
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async => throw StateError('Unexpected legacy method $method');
}

/// MM2 Mock 대표 문자열(실제 모드 · 빈 Mock에는 없어야 한다).
const _previewStrings = [
  'item_weapon_part_1',
  'Weapon Parts (T1)',
  'item_gift_5107',
  'Item_Icon_SecretStone_Reisa_Magical',
  'BlueArchive_JP',
  'r418',
  'jp-supplement-jp-1.74.0',
];

void _expectNoPreviewStrings() {
  for (final text in _previewStrings) {
    expect(
      find.textContaining(text, findRichText: true, skipOffstage: false),
      findsNothing,
      reason: text,
    );
  }
}

Future<void> _pump(WidgetTester tester, DeveloperToolServices services) async {
  tester.view.physicalSize = const Size(2560, 1392);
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

double _top(WidgetTester tester, String key) =>
    tester.getTopLeft(find.byKey(ValueKey(key))).dy;

MmFilterChip _chip(WidgetTester tester, String key) =>
    tester.widget<MmFilterChip>(find.byKey(ValueKey(key)));

MmButton _button(WidgetTester tester, String key) =>
    tester.widget<MmButton>(find.byKey(ValueKey(key)));

Finder _inKey(String key, Finder matching) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: matching,
  matchRoot: true,
);

void main() {
  testWidgets('③ 미리보기: 분류 · 문제 먼저 정렬 · 필터 두 개 · 한글명 저장(메모리)', (tester) async {
    final services = DeveloperToolServices.mockPreview();
    await _pump(tester, services);
    await _tapKey(tester, 'mm-rail-items');
    expect(find.byKey(const ValueKey('mm-items-table')), findsOneWidget);
    expect(find.textContaining('표시 21 / 21'), findsOneWidget);

    // 문제 먼저: 막힘(그림 없음) → 경고 중 신규 → 경고 → 정상.
    final order = [
      'mm-items-row-item_eleph_10112',
      'mm-items-row-item_gift_5107',
      'mm-items-row-item_gift_5305',
      'mm-items-row-item_weapon_part_1',
      'mm-items-row-item_exchange_ticket',
      'mm-items-row-equip_hairpin_t10',
      'mm-items-row-item_pyroxene',
    ];
    for (var index = 1; index < order.length; index++) {
      expect(
        _top(tester, order[index - 1]) < _top(tester, order[index]),
        isTrue,
        reason: '${order[index - 1]} → ${order[index]}',
      );
    }

    // 분류.
    await _tapKey(tester, 'mm-items-category-currency');
    expect(find.textContaining('표시 3 / 21'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-items-row-item_exchange_ticket')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-items-row-equip_hairpin_t10')),
      findsNothing,
    );
    await _tapKey(tester, 'mm-items-category-all');

    // 필터: 한글명 없음 8 · 아이콘 없음 4, 둘 다 = 4.
    expect(_chip(tester, 'mm-items-filter-noKorean').count, '8');
    expect(_chip(tester, 'mm-items-filter-noIcon').count, '4');
    await _tapKey(tester, 'mm-items-filter-noKorean');
    expect(find.textContaining('표시 8 / 21'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-items-row-item_eleph_10112')),
      findsNothing,
    );
    await _tapKey(tester, 'mm-items-filter-noIcon');
    expect(find.textContaining('표시 4 / 21'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-items-row-item_weapon_part_1')),
      findsNothing,
    );
    await _tapKey(tester, 'mm-items-filter-noKorean');
    expect(find.textContaining('표시 4 / 21'), findsOneWidget);
    await _tapKey(tester, 'mm-items-filter-noIcon');
    expect(find.textContaining('표시 21 / 21'), findsOneWidget);

    // 고른 아이템 → 한글명 저장(빈 값이면 꺼짐) → 행이 한글 · 수동으로.
    await _tapKey(tester, 'mm-items-row-item_weapon_part_1');
    expect(
      _inKey('mm-items-detail-name', find.text('Weapon Parts (T1)')),
      findsOneWidget,
    );
    expect(_button(tester, 'mm-items-name-save').onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('mm-items-name-field')),
      '   ',
    );
    await tester.pump();
    expect(_button(tester, 'mm-items-name-save').onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('mm-items-name-field')),
      '무기 부품 (T1)',
    );
    await tester.pump();
    expect(_button(tester, 'mm-items-name-save').onPressed, isNotNull);
    await _tapKey(tester, 'mm-items-name-save');
    // MMC: 쓰기 전 확인 대화상자 → 저장.
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(
      _inKey('mm-items-row-item_weapon_part_1', find.text('무기 부품 (T1)')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-items-row-item_weapon_part_1', find.text('한글')),
      findsOneWidget,
    );
    expect(_chip(tester, 'mm-items-filter-noKorean').count, '7');
    expect(tester.takeException(), isNull);
  });

  testWidgets('③ 실제 모드: 백엔드 준비 전 · 호출 0 · 필터 꺼짐 · 예시 자료 0', (tester) async {
    final transport = _fixtureTransport();
    await _pump(
      tester,
      DeveloperToolServices(
        client: _NoLegacy(),
        metadataManager: ProtocolMetadataManagerService(transport),
      ),
    );
    await _tapKey(tester, 'mm-rail-items');
    expect(transport.requests.map((request) => request['method']), [
      'store.status',
    ]);
    expect(_inKey('mm-items', find.text('백엔드 준비 전')), findsWidgets);
    for (final filter in ['noKorean', 'noIcon']) {
      expect(_chip(tester, 'mm-items-filter-$filter').onChanged, isNull);
    }
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '④ 실제 모드: asset_map.list · asset_map.check 호출 · 인자 · 결과 필드가 MM1 전과 같다',
    (tester) async {
      final transport = _fixtureTransport();
      await _pump(
        tester,
        DeveloperToolServices(
          client: _NoLegacy(),
          metadataManager: ProtocolMetadataManagerService(transport),
        ),
      );
      await _tapKey(tester, 'mm-rail-install-links');
      // MM1 전과 같은 순서 · 인자.
      expect(transport.requests, [
        {'version': 1, 'method': 'store.status', 'params': <String, Object?>{}},
        {
          'version': 1,
          'method': 'asset_map.list',
          'params': <String, Object?>{},
        },
        {
          'version': 1,
          'method': 'asset_map.check',
          'params': {'scope': 'all'},
        },
      ]);
      // 결과 필드: 경로 · 역할 · 매핑 · 로컬 파일 · 주소 키 · 번들 · 텍스처 · 실물, 요약 · 수 · 안내.
      const row = 'metadata-manager-asset-ui-frontend/assets/TEST_ONLY.txt';
      expect(find.byKey(const ValueKey(row)), findsOneWidget);
      for (final text in [
        'frontend/assets/TEST_ONLY.txt',
        'UI',
        '수동',
        '로컬 누락',
        '실물 확인 안 됨',
      ]) {
        expect(_inKey(row, find.text(text)), findsOneWidget, reason: text);
      }
      expect(_inKey(row, find.text('—')), findsNWidgets(3));
      expect(find.text('실물 검증 아님(M4 필요)'), findsOneWidget);
      expect(
        find.text(
          'asset-map v1 · M0 초안 · 매핑 1개(M0_mapping_draft; physical_not_verified)',
        ),
        findsOneWidget,
      );
      expect(find.text('1개 중 1개 표시 · 로컬 누락 1 · 수동 1'), findsOneWidget);
      await _tapKey(tester, 'metadata-manager-filter-manual');
      expect(find.text('1개 중 1개 표시 · 로컬 누락 1 · 수동 1'), findsOneWidget);

      // 항목 상세는 기존 값 그대로(asset_map.list의 메모 · 클라이언트).
      await _tapKey(tester, row);
      expect(
        _inKey(
          'mm-links-detail-facts',
          find.text('TEST_ONLY; physical/source unverified'),
        ),
        findsOneWidget,
      );
      expect(
        _inKey('mm-links-detail-facts', find.text('STEAM')),
        findsOneWidget,
      );

      // 점검 실행 = 지금 범위로 asset_map.check 다시 읽기, 범위 바꾸면 그 범위로.
      await _tapKey(tester, 'mm-links-run');
      await tester.tap(find.text('UI').first);
      await tester.pumpAndSettle();
      expect(transport.requests.skip(3).map((request) => request['params']), [
        {'scope': 'all'},
        {'scope': 'ui'},
      ]);
      expect(
        transport.requests.skip(3).map((request) => request['method']),
        everyElement('asset_map.check'),
      );

      // 쓰기 꺼짐 · 없는 자료는 준비 전 · 예시 자료 0.
      for (final key in ['mm-links-change-steam', 'mm-links-change-jp']) {
        expect(_button(tester, key).onPressed, isNull, reason: key);
      }
      expect(_inKey('mm-links-impact', find.text('백엔드 준비 전')), findsOneWidget);
      _expectNoPreviewStrings();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('④ 미리보기: 판정 필터 · 수 · 항목 상세 · 첫 실행 영향 · 폴더 바꾸기 꺼짐', (
    tester,
  ) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-install-links');
    expect(find.byKey(const ValueKey('mm-links-table')), findsOneWidget);
    expect(
      _inKey('mm-links-impact', find.textContaining('첫 실행 추출 3,412개')),
      findsOneWidget,
    );
    const counts = {
      'all': '16',
      'notOk': '1',
      'ok': '9',
      'missingInKr': '1',
      'jpSupplement': '2',
      'missingKey': '0',
      'bundleRenamed': '0',
      'bundleHashChanged': '3',
      'textureMissing': '0',
      'manual': '1',
    };
    for (final MapEntry(:key, :value) in counts.entries) {
      expect(_chip(tester, 'mm-links-filter-$key').count, value, reason: key);
    }
    // 첫 줄(막힘)이 기본으로 고른 항목이다.
    expect(
      _inKey('mm-links-detail-name', find.text('엘레프 · 레이사(매지컬)')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-links-detail-facts', find.text('r421 · 같은 주소 키 있음')),
      findsOneWidget,
    );

    // MMB: 필터 칩은 서버 facet(여러 개 AND)이고 수는 서버 total(지금 조건의 전체)이다.
    await _tapKey(tester, 'mm-links-filter-bundleHashChanged');
    expect(find.textContaining('표시 3 / 전체 3'), findsOneWidget);
    await _tapKey(tester, 'mm-links-row-assets/schools/trinity.png');
    expect(
      _inKey('mm-links-detail-name', find.text('학교 로고 · 트리니티')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-links-filter-bundleHashChanged');
    await _tapKey(tester, 'mm-links-filter-notOk');
    expect(find.textContaining('표시 1 / 전체 1'), findsOneWidget);
    await _tapKey(tester, 'mm-links-filter-all');
    expect(find.textContaining('표시 16 / 전체 16'), findsOneWidget);

    for (final key in ['mm-links-change-steam', 'mm-links-change-jp']) {
      expect(_button(tester, key).onPressed, isNull, reason: key);
    }
    expect(_button(tester, 'mm-links-run').onPressed, isNotNull);
    expect(find.text(_readOnly), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('④ 미리보기 상태: 설치 폴더 못 찾음 · 점검 중 일부 실패', (tester) async {
    final services = DeveloperToolServices.mockPreview();
    final source = services.preview as MockMetadataPreviewSource;
    await _pump(tester, services);
    await _tapKey(tester, 'mm-rail-install-links');

    await tester.tap(_inKey('mm-links-scene', find.text('설치 폴더 못 찾음')));
    await tester.pumpAndSettle();
    expect(source.linksScene, MmLinksScene.folderMissing);
    expect(find.byKey(const ValueKey('mm-links-missing')), findsOneWidget);
    expect(find.text('Steam 설치 폴더를 못 찾았습니다 — 점검을 시작할 수 없습니다'), findsOneWidget);
    expect(_button(tester, 'mm-links-run').onPressed, isNull);
    expect(_button(tester, 'mm-links-pick-folder').onPressed, isNull);
    expect(_inKey('mm-head-install', find.text('Steam 못 찾음')), findsOneWidget);
    expect(find.text(_readOnly), findsNWidgets(2));

    await tester.tap(_inKey('mm-links-scene', find.text('일부 실패')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mm-links-partial')), findsOneWidget);
    expect(find.text('점검 중 일부 실패 — 번들 2개를 읽지 못했습니다'), findsOneWidget);
    expect(find.text('읽기 실패'), findsNWidgets(2));
    expect(_inKey('mm-links-partial', find.text('실패 2')), findsOneWidget);
    expect(_inKey('mm-head-install', find.text('Steam 찾음')), findsOneWidget);

    await tester.tap(_inKey('mm-links-scene', find.text('정상')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mm-links-table')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('② 상세의 "④ 게임 폴더 연결에서 보기"는 ④로 간다(MM2 자리 문구 0)', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-student_10112');
    await _tapKey(tester, 'mm-summary-detail');
    expect(
      find.textContaining('MM2에서 만듭니다', skipOffstage: false),
      findsNothing,
    );
    await _tapKey(tester, 'mm-detail-go-links');
    expect(find.byKey(const ValueKey('mm-links-table')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('스위치 없는 Mock: ③ · ④는 지금 빈 상태 그대로(예시 자료 0)', (tester) async {
    await _pump(tester, const DeveloperToolServices.mock());
    await _tapKey(tester, 'mm-rail-items');
    expect(_inKey('mm-items', find.text('백엔드 준비 전')), findsWidgets);
    await _tapKey(tester, 'mm-rail-install-links');
    expect(
      find.byKey(const ValueKey('metadata-manager-assets-error')),
      findsOneWidget,
    );
    expect(find.text('빈 상태'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('mm-links-scene')), findsNothing);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });
}

const _readOnly = '읽기 전용 접근입니다 — 게임 파일을 바꾸거나 옮기지 않습니다.';
