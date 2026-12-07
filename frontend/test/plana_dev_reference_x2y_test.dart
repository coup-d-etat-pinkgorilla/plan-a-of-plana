// X2Y: 구운 프라나 자료(개발 전용, Git 0)가 있을 때만 재생기 skinning을 XB 정점 덤프와 대조한다.
// 환경 변수 BA_PLANNER_PLANA_DEV_DIR에 plana-baked-v0.json · vertex-reference.json 폴더를 주면 돈다.
// 없으면 이유를 출력하고 건너뛴다(실패로 세지 않는다). 기준은 XB verify_vertices.dart와 같다:
// 표본마다 slot 상태(프레임 0..표본 delta) · 그 프레임 world 행렬로 모든 mesh를 skinning, double · Float32 최대 거리 ≤ 1e-4,
// 보이기(활성 attachment == mesh attachment)도 같아야 한다.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ba_planner_v7/ui/plana/plana_baked.dart';
import 'package:ba_planner_v7/ui/plana/plana_pose.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final directory = Platform.environment['BA_PLANNER_PLANA_DEV_DIR'];
  final skipReason = directory == null || directory.isEmpty
      ? 'BA_PLANNER_PLANA_DEV_DIR가 없어 구운 자료 정점 대조를 건너뜁니다(개발 자료는 Git에 없음).'
      : null;
  if (skipReason != null) {
    // ignore: avoid_print
    print(skipReason);
  }

  test(
    'X2Y: 재생기 skinning이 XB 정점 덤프 15표본과 1e-4 안에서 같다',
    () {
      final dir = directory!;
      final model = readPlanaBaked(
        File('$dir/plana-baked-v0.json').readAsStringSync(),
      );
      final reference =
          jsonDecode(File('$dir/vertex-reference.json').readAsStringSync())
              as Map<String, Object?>;
      final pin = reference['source'] as Map<String, Object?>;
      expect(pin['skel_sha256'], model.source.skelSha256);
      expect(pin['atlas_text_sha256'], model.source.atlasTextSha256);
      expect(pin['texture_raw_sha256'], model.source.textureRawSha256);
      final tolerance = (reference['tolerance'] as num).toDouble();

      final slots = PlanaSlotState(model);
      final out = Float64List(
        2 * model.meshes.fold<int>(0, (m, e) => math.max(m, e.vertexCount)),
      );
      var maxDouble = 0.0, maxFloat32 = 0.0;
      var points = 0, meshSamples = 0, visibilityMismatches = 0;
      final samples = reference['samples'] as List<Object?>;
      for (final rawSample in samples) {
        final sample = rawSample as Map<String, Object?>;
        final clip = model.clips[sample['clip']]!;
        final frame = sample['frame'] as int;
        slots.seek(clip, frame);
        final world = clip.frames[frame].world;
        for (final rawMesh in sample['meshes'] as List<Object?>) {
          final expected = rawMesh as Map<String, Object?>;
          final mesh = model.meshes[expected['mesh'] as int];
          planaSkinMesh(model, mesh, world, out);
          final wanted = expected['world_vertices'] as List<Object?>;
          expect(wanted.length, mesh.vertexCount);
          for (var v = 0; v < mesh.vertexCount; v++) {
            final point = wanted[v] as List<Object?>;
            final wx = (point[0] as num).toDouble();
            final wy = (point[1] as num).toDouble();
            final x = out[v * 2], y = out[v * 2 + 1];
            maxDouble = math.max(
              maxDouble,
              math.sqrt((x - wx) * (x - wx) + (y - wy) * (y - wy)),
            );
            final f = Float32List.fromList([x, y]);
            maxFloat32 = math.max(
              maxFloat32,
              math.sqrt((f[0] - wx) * (f[0] - wx) + (f[1] - wy) * (f[1] - wy)),
            );
            points++;
          }
          final visible = slots.attachments[mesh.slot] == mesh.attachment;
          if (visible != expected['visible']) visibilityMismatches++;
          meshSamples++;
        }
      }
      // ignore: avoid_print
      print(
        'X2Y reference: samples=${samples.length} meshes=$meshSamples vertices=$points '
        'max_double=$maxDouble max_float32=$maxFloat32 tolerance=$tolerance '
        'visibility_mismatches=$visibilityMismatches',
      );
      expect(visibilityMismatches, 0);
      expect(maxDouble, lessThanOrEqualTo(tolerance));
      expect(maxFloat32, lessThanOrEqualTo(tolerance));
    },
    skip: skipReason ?? false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
