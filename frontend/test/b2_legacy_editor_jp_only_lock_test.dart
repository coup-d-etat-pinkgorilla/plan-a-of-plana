// B2(CM 2026-12-08 09:40): 옛 메타데이터 편집기의 'JP 전용 학생'은 기존 학생에서 잠기고 까닭이 보인다.
// 새 학생 · 복제 초안에서는 그대로 고른다. 백엔드 거절(`metadata.save` · R-37)은 MMC 시험이 본다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/developer_tools/legacy_tool_pages.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Client implements ToolBackend {
  final saved = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    switch (method) {
      case 'metadata.list':
        return {
          'fields': [
            {'name': 'student_id', 'label': 'Student ID', 'type': 'text'},
            {'name': 'display_name', 'label': 'Display Name', 'type': 'text'},
          ],
          'students': [
            {'student_id': 'hoshino', 'display_name': '호시노', 'jp_only': false},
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
          'forms': const [],
          'form_count': 0,
        };
      case 'metadata.save':
        saved.add(Map<String, dynamic>.from(params));
        return {'student_id': params['student_id']};
    }
    throw StateError('Unexpected method: $method');
  }
}

SwitchListTile _jpOnly(WidgetTester tester) => tester.widget<SwitchListTile>(
  find.byKey(const ValueKey('metadata-editor-jp-only')),
);

void main() {
  testWidgets('an existing student keeps its JP-only switch and says why', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = _Client();
    await tester.pumpWidget(
      MaterialApp(
        theme: BAPlannerTheme.dark(),
        home: Scaffold(body: MetadataEditorPage(client: client)),
      ),
    );
    await tester.pump();

    // 처음(고른 학생 없음 = 새 학생 초안): 고를 수 있고 까닭 줄이 없다.
    expect(_jpOnly(tester).onChanged, isNotNull);
    expect(find.text(metadataJpOnlyLockedText), findsNothing);

    await tester.tap(find.text('호시노').first);
    await tester.pumpAndSettle();
    expect(_jpOnly(tester).onChanged, isNull);
    expect(find.text(metadataJpOnlyLockedText), findsOneWidget);

    // 눌러도 바뀌지 않고, 저장은 지금 값(false)을 그대로 보낸다.
    await tester.tap(find.byKey(const ValueKey('metadata-editor-jp-only')));
    await tester.pump();
    expect(_jpOnly(tester).value, isFalse);
    await tester.ensureVisible(find.text('저장'));
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(client.saved.single['jp_only'], isFalse);

    // 복제 초안은 새 학생이라 다시 고를 수 있다.
    await tester.ensureVisible(find.text('복제하여 새 학생'));
    await tester.tap(find.text('복제하여 새 학생'));
    await tester.pump();
    expect(_jpOnly(tester).onChanged, isNotNull);
    expect(find.text(metadataJpOnlyLockedText), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
