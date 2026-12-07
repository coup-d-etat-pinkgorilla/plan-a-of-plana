// MMC process 시험: 실제 Python 백엔드(stdio — [ToolBackendClient]가 Process.start로 띄운다)로 쓰기 표 · 미리보기 2 · 동봉물 체크
// 쓰기 1 · StaleSnapshot을 보내고 strict decoder로 읽는다.
// PX2 격리: 합성 사용자 폴더 · 저장소 · LOCALAPPDATA(`fixtures/isolated_backend_env.dart`) + disconnected store
// (`BA_CLIENT_DATA_DIR` = 없는 임시 경로). 기록 파일은 임시 BA_PLANNER_USER_DIR 아래에만 생긴다(실제 사용자 폴더 · 공유 store ·
// lock · 저장소 파일 쓰기 0). 미리보기 전후 임시 사용자 폴더의 파일 지문이 같다. fe_gate는 process 묶음에서 `--concurrency=1`로
// 하나씩 돌린다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

/// 폴더 아래 파일 · 폴더 지문(상대 경로 → 파일 바이트 base64, 폴더는 'dir').
Map<String, String> _fingerprint(Directory root) => {
  for (final entity in root.listSync(recursive: true))
    entity.path.substring(root.path.length + 1).replaceAll(r'\', '/'):
        entity is File ? base64Encode(entity.readAsBytesSync()) : 'dir',
};

void main() {
  test(
    '실제 백엔드: 쓰기 표 · 미리보기 2(쓰기 0) · 동봉물 체크(임시 사용자 폴더) · StaleSnapshot',
    () async {
      final env = IsolatedBackendEnv.create(label: 'mmw_');
      addTearDown(env.dispose);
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

      // 쓰기 표: 임시 BA_PLANNER_USER_DIR(명시)라 기록 쓰기가 켜지고, 별명 · 항목 이름 · 실제 실행은 꺼짐.
      final table = (await client.writeCapabilities()).data!.entries;
      for (final capability in const [
        MmWriteCapability.checksAcknowledge,
        MmWriteCapability.changesReview,
        MmWriteCapability.releaseBundleCheck,
        MmWriteCapability.updateDryRun,
        MmWriteCapability.releaseDryRun,
      ]) {
        expect(table[capability]!.enabled, isTrue, reason: capability.wire);
      }
      for (final capability in const [
        MmWriteCapability.aliasesEdit,
        MmWriteCapability.itemNamesEdit,
        MmWriteCapability.updateExecute,
        MmWriteCapability.releaseBuild,
      ]) {
        expect(table[capability]!.enabled, isFalse, reason: capability.wire);
      }
      expect(
        table[MmWriteCapability.releaseBundleCheck]!.storage.display,
        'developer-tools/metadata-manager/review-records.json',
      );

      // 미리보기 2: 쓰기 0 · snapshot 그대로.
      final before = _fingerprint(env.user);
      final plan = await client.releasePlanGet();
      final snapshot = plan.snapshotId!;
      final release = await client.releaseBuildDryRun(
        expectedSnapshotId: snapshot,
      );
      expect(release.snapshotId, snapshot);
      expect(release.data.ready, isFalse);
      expect(release.data.blockedBy, isNotEmpty);
      final update = await client.updatePlanGet();
      final step = await client.updateStepDryRun(
        stepNumber: 1,
        expectedSnapshotId: update.snapshotId!,
      );
      expect(step.data.ready, isTrue);
      expect(step.data.stepNumber, 1);
      expect(_fingerprint(env.user), before);

      // 동봉물 체크 한 번: 기록 파일 하나가 임시 사용자 폴더에만 생긴다.
      final bundle = plan.data!.bundles.first;
      final written = await client.bundleSet(
        bundleId: bundle.id,
        checked: true,
        expectedSnapshotId: snapshot,
      );
      expect(written.previousSnapshotId, snapshot);
      expect(written.snapshotId, isNot(snapshot));
      expect(written.data.receipt.revision, 1);
      expect(written.data.receipt.storage.kind, MmWriteStorageKind.userFolder);
      final record = File(
        '${env.user.path}/developer-tools/metadata-manager/review-records.json',
      );
      final saved =
          jsonDecode(record.readAsStringSync()) as Map<String, dynamic>;
      expect(saved['revision'], 1);
      expect(((saved['bundles'] as Map)[bundle.id] as Map)['checked'], isTrue);
      expect(
        _fingerprint(env.user).keys.where((path) => !before.containsKey(path)),
        [
          'developer-tools',
          'developer-tools/metadata-manager',
          'developer-tools/metadata-manager/review-records.json',
        ],
      );
      final after = await client.releasePlanGet();
      expect(after.snapshotId, written.snapshotId);
      expect(
        after.data!.bundles.firstWhere((row) => row.id == bundle.id).checked,
        isTrue,
      );

      // 본 snapshot이 낡았으면 StaleSnapshot · 파일 그대로.
      final bytes = record.readAsBytesSync();
      await expectLater(
        client.bundleSet(
          bundleId: bundle.id,
          checked: false,
          expectedSnapshotId: snapshot,
        ),
        throwsA(
          isA<MmReadRemoteError>().having(
            (error) => error.type,
            'type',
            MmReadErrorType.staleSnapshot,
          ),
        ),
      );
      expect(record.readAsBytesSync(), bytes);
    },
  );
}
