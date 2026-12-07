// PX2: test/ 아래 모든 시험 파일에 걸리는 공용 설정. 실제 백엔드 시작(`startBackendProcess`)마다 격리를 확인하고,
// 격리 없이 시작하려던 시험은 tearDown에서 실패시킨다(시작은 [requireIsolatedBackend]가 막는다).
import 'dart:async';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  debugBackendStartCheck = requireIsolatedBackend;
  tearDown(() {
    if (backendIsolationViolations.isEmpty) return;
    final violations = List<String>.of(backendIsolationViolations);
    backendIsolationViolations.clear();
    fail(violations.join('\n'));
  });
  await testMain();
}
