// MM2 넘침 시험: 2560×1392 · 1920×1080 · 1400×900 × 세 모드(미리보기 · 실제 · 빈 Mock)에서 ③ ~ ⑨ 모든 탭과 주요 상태(행 고름 ·
// ④ 상태 장면 3 · ⑤ 필터 · ⑥ 기준 배포 · ⑧ 단계 진행 · ⑨ 만든 뒤)를 열며 넘침(FlutterError) 0. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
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

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final response = responses[request['method']];
    if (response == null) throw StateError('Unexpected ${request['method']}');
    return jsonDecode(jsonEncode(response));
  }
}

class _NoLegacy implements ToolBackend {
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async => throw StateError('Unexpected legacy method $method');
}

DeveloperToolServices _real() => DeveloperToolServices(
  client: _NoLegacy(),
  metadataManager: ProtocolMetadataManagerService(
    _FakeTransport({
      for (final item in _fixture()['responses'] as List)
        (item as Map)['method'] as String: item['message'],
    }),
  ),
);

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

Future<void> _tapIn(WidgetTester tester, String key, String text) async {
  await tester.tap(
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text)),
  );
  await tester.pumpAndSettle();
}

const _mm2Tabs = [
  'items',
  'install-links',
  'recognition',
  'diff',
  'sources',
  'updates',
  'release',
];

void main() {
  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final name = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('$name 미리보기: ③ ~ ⑨ · 주요 상태 넘침 0', (tester) async {
      final services = DeveloperToolServices.mockPreview();
      final source = services.preview as MockMetadataPreviewSource;
      await _pump(tester, services, size);
      void check(String where) =>
          expect(tester.takeException(), isNull, reason: where);

      for (final tab in _mm2Tabs) {
        await _tapKey(tester, 'mm-rail-$tab');
        check(tab);
      }
      // ③ 행 고름 · 필터.
      await _tapKey(tester, 'mm-rail-items');
      await _tapKey(tester, 'mm-items-row-item_weapon_part_1');
      check('③ 고른 아이템');
      await _tapKey(tester, 'mm-items-filter-noKorean');
      await _tapKey(tester, 'mm-items-category-material');
      check('③ 필터 · 분류');
      // ④ 행 · 상태 장면 3.
      await _tapKey(tester, 'mm-rail-install-links');
      await _tapKey(tester, 'mm-links-filter-manual');
      await _tapKey(tester, 'mm-links-row-assets/tutorial/plana_stand.png');
      check('④ 수동 항목');
      for (final scene in ['설치 폴더 못 찾음', '일부 실패', '정상']) {
        await _tapIn(tester, 'mm-links-scene', scene);
        check('④ $scene');
      }
      // ⑤ 템플릿 목록 · 미리보기(MMB, 먼저 보이는 화면): 행 고름 · 4× · 밝게.
      await _tapKey(tester, 'mm-rail-recognition');
      await _tapKey(tester, 'mm-templates-row-mock_tpl_1_1080');
      expect(
        find.byKey(const ValueKey('mm-template-preview-ok')),
        findsOneWidget,
      );
      await _tapIn(tester, 'mm-template-zoom', '4×');
      await _tapIn(tester, 'mm-template-background', '밝게');
      check('⑤ 미리보기 4×');
      // ⑤ 커버리지 · 빠진 템플릿(전환 뒤): 필터 · 행.
      await tester.tap(find.text('커버리지 · 빠진 템플릿'));
      await tester.pumpAndSettle();
      await _tapKey(tester, 'mm-recognition-filter-all');
      check('⑤ 전체');
      await _tapKey(tester, 'mm-recognition-filter-rebuild');
      await _tapKey(tester, 'mm-recognition-row-gap-tile-credit');
      check('⑤ 다시 만들기 권장');
      // ⑥ 행 · 기준 배포.
      await _tapKey(tester, 'mm-rail-diff');
      await _tapKey(tester, 'mm-diff-row-chg-gift-4410');
      await _tapIn(tester, 'mm-diff-base', 'v7.0.2');
      check('⑥ 기준 배포 v7.0.2');
      // ⑧ 단계 진행.
      await _tapKey(tester, 'mm-rail-updates');
      await _tapKey(tester, 'mm-update-run-5');
      await _tapKey(tester, 'mm-update-log-1');
      check('⑧ 5단계 뒤');
      // ⑨ 만든 뒤(Mock 메모리: 점검 통과 장면 + 경고 확인함).
      source.scene = MmPreviewScene.ready;
      await source.acknowledgeWarning('b-kr-manual', '사유 하나');
      await source.acknowledgeWarning('e-new-templates', '사유 둘');
      await source.buildRelease();
      await tester.pumpAndSettle();
      await _tapKey(tester, 'mm-rail-release');
      expect(find.byKey(const ValueKey('mm-release-built')), findsOneWidget);
      check('⑨ 만든 뒤');
      await _tapKey(tester, 'mm-rail-sources');
      check('⑦ 점검 통과 장면');
    });

    testWidgets('$name 실제 모드: ③ ~ ⑨ 넘침 0', (tester) async {
      await _pump(tester, _real(), size);
      for (final tab in _mm2Tabs) {
        await _tapKey(tester, 'mm-rail-$tab');
        expect(tester.takeException(), isNull, reason: tab);
      }
      await _tapKey(tester, 'mm-rail-install-links');
      await _tapKey(
        tester,
        'metadata-manager-asset-ui-frontend/assets/TEST_ONLY.txt',
      );
      expect(tester.takeException(), isNull, reason: '④ 고른 항목');
      await _tapKey(tester, 'mm-rail-sources');
      await _tapKey(tester, 'metadata-manager-diff-read');
      expect(tester.takeException(), isNull, reason: '⑦ 기존 보고서');
    });

    testWidgets('$name 빈 Mock: ③ ~ ⑨ 넘침 0', (tester) async {
      await _pump(tester, const DeveloperToolServices.mock(), size);
      for (final tab in _mm2Tabs) {
        await _tapKey(tester, 'mm-rail-$tab');
        expect(tester.takeException(), isNull, reason: tab);
      }
    });
  }
}
