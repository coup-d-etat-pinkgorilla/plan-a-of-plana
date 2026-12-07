// MMB process 시험: 실제 Python 백엔드(stdio — [ToolBackendClient]가 Process.start로 띄운다)로 B 읽기 9 메서드 + ⑤ 미리보기 한 번을
// 보내고 strict decoder로 읽는다. 목록 3개(④ · ⑤ · ⑥)는 첫 페이지만 읽는다(더 보기는 위젯 시험 몫).
// PX2 격리: 합성 사용자 폴더 · 저장소 · LOCALAPPDATA(`fixtures/isolated_backend_env.dart`) + disconnected store
// (`BA_CLIENT_DATA_DIR` = 없는 임시 경로). 실제 사용자 폴더 · 공유 store · lock 쓰기 0. fe_gate는 process 묶음에서
// `--concurrency=1`로 하나씩 돌린다. 쓰기 RPC 0.
// 빈 격리 루트에는 합성 cache가 없어 등록본 목록과 partial 사유만 보일 수 있다(XB 인계) — 그 상태를 기대값으로 삼는다:
// 미리보기는 그림이 오면 SHA · 크기 · 한도 · id · snapshot 대조를 통과해야 하고, 그림이 없으면 미리보기 전용 사유 하나다.
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_template_png.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

void main() {
  test(
    '실제 백엔드 B 읽기 9 메서드 + 미리보기 한 번: strict decode · id · snapshot 대조',
    () async {
      final env = IsolatedBackendEnv.create(label: 'mmb_');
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

      final overview = await client.overviewGet();
      expect(overview.availability, isNot(MmReadAvailability.available));

      // 학생 하나(A 목록 첫 행)로 상세 · 선물 · 성장.
      final students = await client.studentsList(
        query: '',
        server: MmReadServer.all,
        filterIds: const [],
        categoryIds: const [],
        cursor: null,
      );
      final id = students.data!.rows.first.studentId;
      final detail = await client.studentsDetailGet(id);
      expect(detail.data?.studentId, anyOf(isNull, id));
      final gifts = await client.studentsGiftsGet(id);
      if (gifts.data case final data?) {
        expect([
          for (final tier in data.tiers) tier.id,
        ], MmReadGiftTierId.values);
      }
      final growth = await client.studentsGrowthGet(id);
      if (growth.data case final data?) {
        expect(
          data.categories.map((category) => category.id).toSet(),
          MmReadGrowthId.values.toSet(),
        );
      }

      final links = await client.installationsLinksGet(
        query: '',
        filterIds: const [],
        categoryIds: const [],
        cursor: null,
      );
      expect(links.availability, isNotNull);

      final changes = await client.changesGet(
        query: '',
        filterIds: const [],
        categoryIds: const [],
        cursor: null,
        baseId: null,
      );
      expect(changes.availability, isNotNull);

      final update = await client.updatePlanGet();
      if (update.data case final data?) {
        expect(data.steps, isNotEmpty);
      }
      final release = await client.releasePlanGet();
      expect(release.availability, isNotNull);

      // ⑤ 목록 첫 페이지 → 첫 템플릿 미리보기(같은 snapshot).
      final recognition = await client.recognitionGet(
        query: '',
        filterIds: const [],
        categoryIds: const [],
        cursor: null,
        resolution: MmReadResolution.r1920,
      );
      final page = recognition.data;
      final snapshot = recognition.snapshotId;
      if (page != null && page.templates.isNotEmpty && snapshot != null) {
        final template = page.templates.first;
        final previewPage = await client.recognitionGet(
          query: '',
          filterIds: const [],
          categoryIds: const [],
          cursor: null,
          resolution: MmReadResolution.r1920,
          previewId: template.id,
          snapshotId: snapshot,
          limit: 1,
        );
        final preview = previewPage.data!.preview!;
        expect(preview.templateId, template.id);
        expect(preview.snapshotId, snapshot);
        expect(previewPage.snapshotId, snapshot);
        if (preview.image case final image?) {
          final check = mmCheckTemplatePng(
            responseTemplateId: preview.templateId,
            responseSnapshotId: preview.snapshotId,
            expectedTemplateId: template.id,
            expectedSnapshotId: snapshot,
            pageSnapshotId: previewPage.snapshotId,
            data: image.data,
            sha256: image.sha256,
            width: image.dimensions.width,
            height: image.dimensions.height,
          );
          expect(check.ok, isTrue, reason: check.problems.join('\n'));
        } else {
          expect(preview.reasons, [
            MmUnavailableReason.templatePreviewUnavailable,
          ]);
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
