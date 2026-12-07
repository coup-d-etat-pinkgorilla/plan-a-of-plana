// X2Z: 구운 프라나 v1 자료(개발 전용, Git 0)가 있을 때만 v1 읽기 + 재생기 skinning을 XB 정점 reference와 대조하고,
// 튜토리얼이 읽는 묶음의 읽기 시간 · 메모리를 잰다(출력만 — 기대값 아님).
// 환경 변수 BA_PLANNER_PLANA_V1_DIR에 manifest.json · geometry.json · clips.bin 폴더, BA_PLANNER_PLANA_V1_REFERENCE에
// vertex-reference.json을 주면 돈다. 없으면 이유를 출력하고 건너뛴다(실패로 세지 않는다).
// 기준은 XB verify_vertices_v1.dart와 같다: 표본마다 slot 상태(프레임 0..표본 delta) · 그 프레임 world 행렬로 표본 mesh를
// skinning, double · Float32 최대 거리 ≤ tolerance(1e-4), 보이기(활성 attachment == mesh attachment)도 같아야 한다.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ba_planner_v7/ui/plana/plana_baked.dart';
import 'package:ba_planner_v7/ui/plana/plana_baked_v1.dart';
import 'package:ba_planner_v7/ui/plana/plana_pose.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_expression_clips.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final directory = Platform.environment['BA_PLANNER_PLANA_V1_DIR'] ?? '';
  final referencePath =
      Platform.environment['BA_PLANNER_PLANA_V1_REFERENCE'] ?? '';
  final skipReason = directory.isEmpty || referencePath.isEmpty
      ? 'BA_PLANNER_PLANA_V1_DIR · BA_PLANNER_PLANA_V1_REFERENCE가 없어 v1 정점 대조를 건너뜁니다'
            '(구운 자료는 Git에 없음).'
      : null;
  if (skipReason != null) {
    // ignore: avoid_print
    print(skipReason);
  }

  String file(String name) => '$directory${Platform.pathSeparator}$name';

  test(
    'X2Z: v1 읽기 + skinning이 XB 정점 reference 전 표본과 1e-4 안에서 같다',
    () {
      final bundle = readPlanaBakedV1(
        manifest: File(file('manifest.json')).readAsBytesSync(),
        geometry: File(file('geometry.json')).readAsBytesSync(),
        clips: File(file('clips.bin')).readAsBytesSync(),
      );
      final reference =
          jsonDecode(File(referencePath).readAsStringSync())
              as Map<String, Object?>;
      expect(reference['source_pin_id'], bundle.sourcePinId);
      final tolerance = (reference['tolerance'] as num).toDouble();
      final geometry = bundle.geometry;
      final out = Float64List(
        2 * geometry.meshes.fold<int>(0, (m, e) => math.max(m, e.vertexCount)),
      );
      var maxDouble = 0.0, maxFloat32 = 0.0;
      var points = 0, meshSamples = 0, visibilityMismatches = 0;
      final clipsSeen = <String>{};
      String? lastId;
      PlanaModel? model;
      PlanaClip? clip;
      PlanaSlotState? slots;
      final samples = reference['samples'] as List<Object?>;
      for (final rawSample in samples) {
        final sample = rawSample as Map<String, Object?>;
        final id = sample['clip'] as String;
        if (id != lastId) {
          final decoded = bundle.decode(id, allFrames: true);
          model = PlanaModel(
            bones: geometry.bones,
            slots: geometry.slots,
            meshes: geometry.meshes,
            clips: {id: decoded},
            source: bundle.source,
            pageWidth: geometry.pageWidth,
            pageHeight: geometry.pageHeight,
            textureFile: geometry.textureFile,
          );
          clip = decoded;
          slots = PlanaSlotState(model);
          lastId = id;
          clipsSeen.add(id);
        }
        final frame = sample['frame'] as int;
        slots!.seek(clip!, frame);
        final world = clip.frames[frame].world;
        for (final rawMesh in sample['meshes'] as List<Object?>) {
          final expected = rawMesh as Map<String, Object?>;
          final mesh = geometry.meshes[expected['mesh'] as int];
          planaSkinMesh(model!, mesh, world, out);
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
        'X2Z reference: samples=${samples.length} clips=${clipsSeen.length} '
        'meshes=$meshSamples vertices=$points max_double=$maxDouble '
        'max_float32=$maxFloat32 tolerance=$tolerance '
        'visibility_mismatches=$visibilityMismatches',
      );
      expect(clipsSeen.length, bundle.clips.length);
      expect(visibilityMismatches, 0);
      expect(maxDouble, lessThanOrEqualTo(tolerance));
      expect(maxFloat32, lessThanOrEqualTo(tolerance));
    },
    skip: skipReason ?? false,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'X2Z: 튜토리얼 묶음(튜토리얼이 읽는 클립 · 있으면 idle + hold 6 · + hold 22) 읽기 시간 · 메모리(isolate, 출력만)',
    () async {
      final holds = [
        for (var i = 0; i <= 20; i++) 'hold:${i.toString().padLeft(2, '0')}',
        'hold:99',
      ];
      // R-44: 사용자 PC가 만드는 기본 묶음은 튜토리얼이 읽는 클립(idle + blink 22)만 담는다. hold 묶음은 전체 묶음에만 있다.
      final available = readPlanaBakedV1(
        manifest: File(file('manifest.json')).readAsBytesSync(),
        geometry: File(file('geometry.json')).readAsBytesSync(),
        clips: File(file('clips.bin')).readAsBytesSync(),
      ).clips.keys.toSet();
      for (final ids in [
        planaExpressionChoice.clipIds,
        if (available.containsAll(holds)) ['src:Idle_01', ...holds.take(6)],
        if (available.containsAll(holds)) ['src:Idle_01', ...holds],
      ]) {
        final load = await loadPlanaBakedV1(
          manifestPath: file('manifest.json'),
          geometryPath: file('geometry.json'),
          clipsPath: file('clips.bin'),
          clipIds: ids,
        );
        // ignore: avoid_print
        print(
          'X2Z load: clips=${ids.length} read_ms=${(load.readMicros / 1000).toStringAsFixed(1)} '
          'file_bytes=${load.fileBytes} decoded_bytes=${load.decodedBytes} '
          'descriptors=${load.descriptors.length}',
        );
        expect(load.model.clips.length, ids.length);
      }
    },
    skip: skipReason ?? false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
