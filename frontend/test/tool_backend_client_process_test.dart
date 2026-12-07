import 'dart:io';

import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

void main() {
  test(
    'metadata JSON is decoded as UTF-8 across the Python process boundary',
    () async {
      final backend = Directory('../backend').absolute.path;
      // ToolBackendClient는 startBackendProcess를 거치지 않아 시작 검사가 없다 — 여기서 같은 검사를 한다(PX2).
      final environment = isolatedBackendEnvironment(label: 'tool_');
      expect(backendIsolationProblems(environment), isEmpty);
      final client = ToolBackendClient(
        backendDirectory: backend,
        environment: environment,
      );

      final result = await client.call('metadata.list', {'query': 'hoshino'});
      final students = (result['students'] as List).cast<Map>();

      expect(students, isNotEmpty);
      expect(
        students.any((student) => student['display_name'] == '호시노'),
        isTrue,
      );
    },
  );
}
