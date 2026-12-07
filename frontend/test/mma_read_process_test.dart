// MMA process 시험: 실제 Python 백엔드(stdio — [ToolBackendClient]가 Process.start로 띄운다)로 읽기 9 메서드를 보내고 strict
// decoder로 읽는다. 학생 · 아이템 목록은 next_cursor가 null이 될 때까지 이어 읽어 total과 맞춘다.
// PX2 격리: 합성 사용자 폴더 · 저장소 · LOCALAPPDATA(`fixtures/isolated_backend_env.dart`) + disconnected store
// (`BA_CLIENT_DATA_DIR` = 없는 임시 경로). 실제 사용자 폴더 · 공유 store · lock 쓰기 0. fe_gate는 process 묶음에서
// `--concurrency=1`로 하나씩 돌린다. 쓰기 RPC 0.
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

void main() {
  test(
    '실제 백엔드 읽기 9 메서드: strict decode · 목록은 끝까지 이어 읽어 total과 같다',
    () async {
      final env = IsolatedBackendEnv.create(label: 'mma_');
      final environment = {
        ...env.environment,
        'BA_CLIENT_DATA_DIR':
            '${env.root.path}${Platform.pathSeparator}no-client-store',
      };
      // ToolBackendClient는 startBackendProcess를 거치지 않아 시작 검사가 없다 — 여기서 같은 검사를 한다(PX2).
      expect(backendIsolationProblems(environment), isEmpty);
      final client = MetadataReadClient(
        ToolBackendClient(
          backendDirectory: Directory('../backend').absolute.path,
          environment: environment,
        ),
      );

      final capabilities = await client.capabilities();
      expect(
        capabilities.data!.disabledReasons.keys.toSet(),
        MmReadCapability.values.toSet(),
      );

      final status = await client.status();
      expect(status.data, isNotNull);

      final sources = await client.sourcesGet();
      expect(sources.availability, isNot(MmReadAvailability.available));

      final students = <MmReadStudent>[];
      int? studentTotal;
      var studentPages = 0;
      String? cursor;
      do {
        final page = await client.studentsList(
          query: '',
          server: MmReadServer.all,
          filterIds: const [],
          categoryIds: const [],
          cursor: cursor,
        );
        final data = page.data!;
        students.addAll(data.rows);
        studentTotal = data.total;
        cursor = data.nextCursor;
        studentPages += 1;
      } while (cursor != null && studentPages < 20);
      expect(cursor, isNull);
      expect(students, hasLength(studentTotal));
      expect(studentPages, (studentTotal / mmReadPageLimit).ceil());
      expect(
        students.map((row) => row.studentId).toSet(),
        hasLength(studentTotal),
      );

      final id = students.first.studentId;
      final basic = await client.studentsBasicGet(id);
      expect(basic.data!.studentId, id);
      final forms = await client.studentsFormsGet(id);
      expect(forms.data!.members, isNotEmpty);
      final aliases = await client.studentsAliasesGet(id);
      expect(aliases.data!.studentId, id);
      final index = await client.studentsAliasesIndex();
      expect(index.data!.byStudent, hasLength(studentTotal));

      var itemCount = 0;
      int? itemTotal;
      var itemPages = 0;
      cursor = null;
      do {
        final page = await client.itemsList(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: cursor,
        );
        final data = page.data!;
        itemCount += data.rows.length;
        itemTotal = data.total;
        cursor = data.nextCursor;
        itemPages += 1;
        expect(data.categories, hasLength(11));
      } while (cursor != null && itemPages < 20);
      expect(cursor, isNull);
      expect(itemCount, itemTotal);
      expect(itemPages, (itemTotal / mmReadPageLimit).ceil());

      // 없는 학생은 서버가 NotFound로 알린다(message는 해석하지 않는다).
      await expectLater(
        client.studentsBasicGet('mma_absent_student'),
        throwsA(
          isA<MmReadRemoteError>().having(
            (error) => error.type,
            'type',
            MmReadErrorType.notFound,
          ),
        ),
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
