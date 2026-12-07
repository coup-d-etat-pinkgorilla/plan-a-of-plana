// MMP2 ④ · ③ 시험.
// ④ 실제 모드(가짜 백엔드 = 커밋된 contracts fixture)에서 아이템 행 · 상세의 그림 자리가 `MmReadItem.icon.relative_path`를
//   그대로 받는다(`icon` null이면 null → 자리 표시자). `missing` · `installMissing` 테두리 · "아이콘 없음" 규칙은 그대로다.
//   번들에 없는 그림(`gift_a`)은 기존 GameImage 실패 표시(자리 표시자)로 그려지고 예외가 없다.
// ③ 별명 미리보기 전 안내 문구가 위치(왼쪽 · 위)를 말하지 않는다.
// 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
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

/// fixture 아이템 행(item_id → icon_state, icon.relative_path).
final Map<String, (String, String?)> _fixtureItems = () {
  final page =
      ((_responses['metadata.manager.items.list']! as Map)['result']
              as Map)['data']
          as Map;
  return {
    for (final row in page['rows'] as List)
      (row as Map)['item_id'] as String: (
        row['icon_state'] as String,
        (row['icon'] as Map?)?['relative_path'] as String?,
      ),
  };
}();

class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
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

Future<void> _pump(WidgetTester tester, DeveloperToolServices services) async {
  tester.view.physicalSize = const Size(1920, 1080);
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
  expect(finder, findsOneWidget, reason: key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

MmPortrait _portraitIn(WidgetTester tester, Finder scope) =>
    tester.widget<MmPortrait>(
      find.descendant(of: scope, matching: find.byType(MmPortrait)),
    );

void main() {
  testWidgets('④ 실제 모드: 아이템 행 · 상세 그림 자리가 fixture icon.relative_path를 받는다', (
    tester,
  ) async {
    // fixture가 두 경우(경로 있음 · null)를 모두 담고 있어야 이 시험이 뜻이 있다.
    expect(_fixtureItems.values.where((item) => item.$2 != null), isNotEmpty);
    expect(_fixtureItems.values.where((item) => item.$2 == null), isNotEmpty);

    await _pump(tester, DeveloperToolServices.forClient(_Backend()));
    await _tapKey(tester, 'mm-rail-items');

    for (final MapEntry(key: id, value: (iconState, path))
        in _fixtureItems.entries) {
      final row = find.byKey(ValueKey('mm-items-row-$id'));
      expect(row, findsOneWidget, reason: id);
      final portrait = _portraitIn(tester, row);
      expect(portrait.asset, path, reason: id);
      expect(
        portrait.missing,
        iconState == 'missing' || iconState == 'install_missing',
        reason: id,
      );
    }

    for (final MapEntry(key: id, value: (iconState, path))
        in _fixtureItems.entries) {
      await _tapKey(tester, 'mm-items-row-$id');
      final detail = find.byWidgetPredicate(
        (widget) => widget is MmPortrait && widget.width == 56,
      );
      expect(detail, findsOneWidget, reason: id);
      final portrait = tester.widget<MmPortrait>(detail);
      expect(portrait.asset, path, reason: id);
      final missing = iconState == 'missing' || iconState == 'install_missing';
      expect(portrait.missing, missing, reason: id);
      expect(portrait.missingLabel, missing ? '아이콘 없음' : null, reason: id);
      expect(tester.takeException(), isNull, reason: id);
    }
  });

  testWidgets('④ Mock 미리보기: 아이템 그림 자리는 경로 없이 자리 표시자 그대로', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-items');
    final portraits = tester.widgetList<MmPortrait>(
      find.descendant(
        of: find.byKey(const ValueKey('mm-items')),
        matching: find.byType(MmPortrait),
      ),
    );
    expect(portraits, isNotEmpty);
    expect(portraits.where((portrait) => portrait.asset != null), isEmpty);
  });

  testWidgets('③ 별명 미리보기 전 안내는 위치를 말하지 않는다', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-students');
    await _tapKey(tester, 'mm-student-row-student_10112');
    await _tapKey(tester, 'mm-summary-aliases');
    final idle = find.byKey(const ValueKey('mm-aliases-diff-idle'));
    expect(idle, findsOneWidget);
    expect(
      find.descendant(
        of: idle,
        matching: find.text("별명을 고친 뒤 '미리보기'를 누르면 전 → 후가 나옵니다."),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('왼쪽에서 별명'), findsNothing);
  });
}
