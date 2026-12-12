import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/theory_shortages.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'both theory scopes round-trip with a goal-free inventory and preserve unknown credits',
    () async {
      final config = BackendProcessConfig.resolve(
        backendDirectory: '${Directory.current.parent.path}/backend',
        environment: isolatedBackendEnvironment(label: 'theory'),
      );
      final client = PlanningProtocolClient(
        () => startBackendProcess(config),
        waitForStartupProbe: true,
        startupProbeTimeout: const Duration(seconds: 30),
      );
      final service = ProcessAppService(client);
      addTearDown(service.dispose);
      await service.reconnect();
      final inventory = RepositoryInventoryState.fromEntries([]).toWire();
      final all = await service.calculateTheoryShortages(
        scope: TheoryScope.all,
        currentStudents: [],
        inventory: inventory,
      );
      expect(
        all.incomplete.map((s) => s.id),
        containsAll([
          'hatsune_miku',
          'misaka_mikoto',
          'saten_ruiko',
          'shoukouhou_misaki',
        ]),
      );
      final credits = all.shortages.rows.singleWhere(
        (row) => row.resourceKey == 'credits',
      );
      expect(credits.requiredAmount, greaterThan(0));
      expect(credits.owned, isNull);
      expect(credits.shortage, isNull);
      final empty = await service.calculateTheoryShortages(
        scope: TheoryScope.owned,
        currentStudents: [],
        inventory: inventory,
      );
      expect(empty.shortages.rows, isEmpty);
      expect(empty.incomplete, isEmpty);
      final one = await service.calculateTheoryShortages(
        scope: TheoryScope.owned,
        currentStudents: [
          {'student_id': 'hatsune_miku', 'level': 50},
        ],
        inventory: RepositoryInventoryState.fromEntries([
          {'key': 'credits', 'quantity': '0'},
        ]).toWire(),
      );
      expect(one.incomplete.single.id, 'hatsune_miku');
      final oneCredit = one.shortages.rows.singleWhere(
        (row) => row.resourceKey == 'credits',
      );
      expect(oneCredit.affectedStudentIds, ['hatsune_miku']);
      expect(oneCredit.owned, 0);
      expect(oneCredit.shortage, oneCredit.requiredAmount);
      expect(oneCredit.requiredAmount, lessThan(credits.requiredAmount));
      await expectLater(
        client.send('planning.theory.shortages', {
          'scope': 'bad',
          'current_students': [],
          'inventory': inventory,
        }),
        throwsA(
          isA<BackendRemoteException>().having(
            (e) => e.code,
            'code',
            'invalid_payload',
          ),
        ),
      );
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
