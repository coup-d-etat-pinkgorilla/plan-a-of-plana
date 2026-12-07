// MTW process 시험: 실제 Python 백엔드(stdio — [ToolBackendClient]가 Process.start로 띄운다)로 ⑤ 생성 검수
// `metadata.manager.generation.get` 목록 한 번 + 같은 snapshot 미리보기 한 번을 보내고 strict decoder로 읽는다.
// PX2 격리: 합성 사용자 폴더 · 저장소 · LOCALAPPDATA(`fixtures/isolated_backend_env.dart`) + disconnected store
// (`BA_CLIENT_DATA_DIR` = 없는 임시 경로). 실제 사용자 폴더 · 공유 store · lock 쓰기 0. fe_gate는 process 묶음에서
// `--concurrency=1`로 하나씩 돌린다. 쓰기 RPC 0.
// 빈 격리 루트에는 추출 입력이 없어 `generation_inputs_unavailable`(unavailable) · 빈 목록 · partial이 나올 수 있다 — 모두 기대값이다:
// 목록 Page는 늘 64자리 snapshot이고, 미리보기는 그림이 오면 id · snapshot · 파일 SHA · IHDR 크기 · 한도 대조를 통과해야 하며, 그림이
// 없으면 미리보기 전용 사유 하나다(그림 유무 두 경우 모두 허용).
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_template_png.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

void main() {
  test(
    '실제 백엔드 generation.get 목록 + 같은 snapshot 미리보기: strict decode · id · snapshot 대조',
    () async {
      final env = IsolatedBackendEnv.create(label: 'mtw_');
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

      final list = await client.generationGet(
        query: '',
        filterIds: const [],
        targetIds: const [],
        cursor: null,
        limit: mmGenerationPageLimit,
        previewId: null,
        snapshotId: null,
      );
      final snapshot = list.snapshotId!;
      expect(snapshot, matches(RegExp(r'^[a-f0-9]{64}$')));
      final data = list.data;
      if (data == null) {
        expect(list.availability, MmReadAvailability.unavailable);
        expect(
          list.reasons,
          contains(MmUnavailableReason.generationInputsUnavailable),
        );
      } else {
        expect(data.coverage, hasLength(32));
        expect(data.categories, hasLength(32));
      }

      // 같은 snapshot으로 미리보기 한 번(행이 없으면 계약 모양의 id로 — 입력이 없으면 Page가 unavailable이다).
      final previewId = data == null || data.rows.isEmpty
          ? 'fixture.0'
          : data.rows.first.id;
      final page = await client.generationGet(
        query: '',
        filterIds: const [],
        targetIds: const [],
        cursor: null,
        limit: 1,
        previewId: previewId,
        snapshotId: snapshot,
      );
      expect(page.snapshotId, snapshot);
      final previewData = page.data;
      if (previewData == null) {
        expect(page.availability, MmReadAvailability.unavailable);
        expect(data, isNull);
        return;
      }
      final preview = previewData.preview!;
      expect(preview.templateId, previewId);
      expect(preview.snapshotId, snapshot);
      if (preview.image case final image?) {
        final check = mmCheckTemplatePng(
          responseTemplateId: preview.templateId,
          responseSnapshotId: preview.snapshotId,
          expectedTemplateId: previewId,
          expectedSnapshotId: snapshot,
          pageSnapshotId: page.snapshotId,
          data: image.data,
          sha256: image.sha256,
          width: image.dimensions.width,
          height: image.dimensions.height,
        );
        expect(check.ok, isTrue, reason: check.problems.join('\n'));
      } else {
        expect(preview.reasons, [
          MmReadGenerationPreviewReason.templatePreviewUnavailable,
        ]);
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
