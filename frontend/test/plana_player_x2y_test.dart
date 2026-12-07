// X2Y: 프라나 재생기(lib/ui/plana/) — 게임 자료 없이 손으로 만든 작은 가짜 rig로 읽기 · 자세 · 그리기 · 확인 화면을 시험한다.
// 가짜 rig: 뼈 3(root · arm · tip) · slot 2(그리는 순서가 index와 반대) · mesh 2(가중 normal 1 · 비가중 additive 1)
// · slot 교체 1(glow: 없음 → 'glow') · 투명 0 1. 클립 'idle'(반복 4프레임) · 'once'(한 번 3프레임).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/ui/plana/plana_baked.dart';
import 'package:ba_planner_v7/ui/plana/plana_dev_screen.dart';
import 'package:ba_planner_v7/ui/plana/plana_player.dart';
import 'package:ba_planner_v7/ui/plana/plana_pose.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _sha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

List<List<double>> _world(int f) => [
  [1, 0, 0, 0, 1, 0],
  [1, 0, 10.0 * f, 0, 1, 0],
  // tip: 90도 회전 + (5, 0).
  [0, -1, 5, 1, 0, 0],
];

Map<String, Object?> _frame(int f, List<Map<String, Object?>> changes) => {
  'time': f / 30,
  'bone_world': _world(f),
  'slot_changes': changes,
};

Map<String, Object?> _rig() => {
  'format': 'ba-plana-baked',
  'format_version': 0,
  'source': {
    'skel_sha256': _sha,
    'atlas_text_sha256': _sha,
    'texture_raw_sha256': _sha,
    'texture_width': 4,
    'texture_height': 4,
    'texture_format': 25,
  },
  'atlas': {
    'page': {
      'file': 'fake-texture.png',
      'size': [4, 4],
    },
  },
  'bones': [
    {'name': 'root', 'parent': null},
    {'name': 'arm', 'parent': 0},
    {'name': 'tip', 'parent': 1},
  ],
  'slots': [
    {
      'name': 'body',
      'bone': 1,
      'setup_order': 1,
      'blend': 'normal',
      'setup_attachment': 'body',
      'color': [1, 1, 1, 1],
    },
    {
      'name': 'glow',
      'bone': 2,
      'setup_order': 0,
      'blend': 'additive',
      'setup_attachment': null,
      'color': [1, 1, 1, 1],
    },
  ],
  'meshes': [
    {
      'id': 0,
      'name': 'body',
      'slot': 0,
      'attachment': 'body',
      'weighted': true,
      'vertices': [
        [
          [1, 1, 2, 0.25],
          [2, 3, 4, 0.75],
        ],
        [
          [1, 0, 0, 1],
        ],
        [
          [1, 1, 0, 1],
        ],
      ],
      'uv': [0, 0, 1, 0, 0, 1],
      'triangles': [0, 1, 2],
      'color': [1, 1, 1, 1],
    },
    {
      'id': 1,
      'name': 'glow',
      'slot': 1,
      'attachment': 'glow',
      'weighted': false,
      'vertices': [
        [2, 0],
        [0, 0],
        [0, 2],
      ],
      'uv': [0.5, 0.5, 1, 1, 0.5, 1],
      'triangles': [0, 1, 2],
      'color': [1, 1, 1, 1],
    },
  ],
  'clips': {
    'idle': {
      'fps': 30,
      'frame_count': 4,
      'base_loop_start_frame': 0,
      'base_loop_end_frame': 3,
      'base_playable_frames': 3,
      'repeat': true,
      'overlay': null,
      'frames': [
        _frame(0, [
          {
            'slot': 0,
            'attachment': 'body',
            'rgba': [1, 1, 1, 1],
          },
          {
            'slot': 1,
            'attachment': null,
            'rgba': [1, 1, 1, 1],
          },
        ]),
        _frame(1, [
          {
            'slot': 1,
            'attachment': 'glow',
            'rgba': [1, 0.5, 0.5, 0.5],
          },
        ]),
        _frame(2, [
          {
            'slot': 0,
            'attachment': 'body',
            'rgba': [1, 1, 1, 0],
          },
        ]),
        _frame(3, []),
      ],
    },
    'once': {
      'fps': 30,
      'frame_count': 3,
      'base_loop_start_frame': 0,
      'base_loop_end_frame': 2,
      'base_playable_frames': 2,
      'repeat': false,
      'overlay': 'Blink',
      'frames': [
        _frame(0, [
          {
            'slot': 0,
            'attachment': 'body',
            'rgba': [1, 1, 1, 1],
          },
          {
            'slot': 1,
            'attachment': 'glow',
            'rgba': [1, 1, 1, 1],
          },
        ]),
        _frame(1, []),
        _frame(2, []),
      ],
    },
  },
};

/// JSON으로 한 번 돌린 깊은 사본(값 바꾸기 시험용).
Map<String, dynamic> _copy() =>
    jsonDecode(jsonEncode(_rig())) as Map<String, dynamic>;

PlanaModel _model() => readPlanaBakedJson(_rig());

Future<ui.Image> _image(WidgetTester tester) async =>
    (await tester.runAsync(() => createTestImage(width: 4, height: 4)))!;

void _expectRejected(
  String reason,
  void Function(Map<String, dynamic> data) mutate,
) {
  final data = _copy();
  mutate(data);
  expect(
    () => readPlanaBakedJson(data),
    throwsA(isA<PlanaFormatException>()),
    reason: reason,
  );
}

Map<String, dynamic> _clip(Map<String, dynamic> data, String name) =>
    (data['clips'] as Map<String, dynamic>)[name] as Map<String, dynamic>;

Map<String, dynamic> _firstFrame(Map<String, dynamic> data) =>
    (_clip(data, 'idle')['frames'] as List<dynamic>)[0] as Map<String, dynamic>;

Map<String, dynamic> _mesh(Map<String, dynamic> data, int index) =>
    (data['meshes'] as List<dynamic>)[index] as Map<String, dynamic>;

Map<String, dynamic> _slot(Map<String, dynamic> data, int index) =>
    (data['slots'] as List<dynamic>)[index] as Map<String, dynamic>;

void main() {
  group('읽기(v0)', () {
    test('가짜 rig를 읽어 모델을 만든다', () {
      final model = _model();
      expect(model.bones.length, 3);
      expect(model.bones[2].parent, 1);
      expect(model.slots[1].blend, PlanaBlend.additive);
      expect(model.drawOrder, [1, 0]);
      expect(model.meshFor(0, 'body'), 0);
      expect(model.meshFor(1, 'glow'), 1);
      expect(model.meshFor(1, null), isNull);
      expect(model.meshFor(1, 'none'), isNull);
      expect(model.clips.keys, ['idle', 'once']);
      expect(model.clips['idle']!.playableFrames, 3);
      expect(model.clips['once']!.overlay, 'Blink');
      expect(model.meshes[0].influenceStart, [0, 2, 3, 4]);
      expect(model.meshes[0].influenceBone, [1, 2, 1, 1]);
      expect(model.textureFile, 'fake-texture.png');
      expect(model.source.textureFormat, 25);
    });

    test('잘못된 입력은 거부한다', () {
      _expectRejected('format', (d) => d['format'] = 'other');
      _expectRejected('version', (d) => d['format_version'] = 1);
      _expectRejected(
        'source pin',
        (d) =>
            (d['source'] as Map<String, dynamic>).remove('texture_raw_sha256'),
      );
      _expectRejected(
        'pin 모양',
        (d) => (d['source'] as Map<String, dynamic>)['skel_sha256'] = 'ABC',
      );
      _expectRejected(
        'triangle index',
        (d) => (_mesh(d, 0)['triangles'] as List<dynamic>)[0] = 3,
      );
      _expectRejected('비유한 행렬', (d) {
        final world = _firstFrame(d)['bone_world'] as List<dynamic>;
        (world[0] as List<dynamic>)[0] = double.nan;
      });
      _expectRejected('부모 index', (d) {
        ((d['bones'] as List<dynamic>)[1] as Map<String, dynamic>)['parent'] =
            1;
      });
      _expectRejected('weight 합', (d) {
        final vertex = (_mesh(d, 0)['vertices'] as List<dynamic>)[1];
        ((vertex as List<dynamic>)[0] as List<dynamic>)[3] = 0.5;
      });
      _expectRejected(
        '첫 프레임 slot 누락',
        (d) => (_firstFrame(d)['slot_changes'] as List<dynamic>).removeLast(),
      );
      _expectRejected('setup_order 겹침', (d) => _slot(d, 1)['setup_order'] = 1);
      _expectRejected('blend', (d) => _slot(d, 1)['blend'] = 'multiply');
      _expectRejected(
        'bone_world 길이',
        (d) => (_firstFrame(d)['bone_world'] as List<dynamic>).removeLast(),
      );
      _expectRejected(
        'frame_count',
        (d) => _clip(d, 'idle')['frame_count'] = 5,
      );
      _expectRejected(
        'uv 길이',
        (d) => (_mesh(d, 1)['uv'] as List<dynamic>).removeLast(),
      );
      _expectRejected('같은 mesh 열쇠', (d) {
        _mesh(d, 1)
          ..['slot'] = 0
          ..['attachment'] = 'body';
      });
      _expectRejected('rgba 모양', (d) {
        final change = (_firstFrame(d)['slot_changes'] as List<dynamic>)[0];
        ((change as Map<String, dynamic>)['rgba'] as List<dynamic>)
            .removeLast();
      });
    });

    test('JSON이 아니면 형식 오류', () {
      expect(
        () => readPlanaBaked('{not json'),
        throwsA(isA<PlanaFormatException>()),
      );
      expect(readPlanaBaked(jsonEncode(_rig())).clips.length, 2);
    });
  });

  group('자세', () {
    test('프레임 고르기: 반복은 이음매 프레임을 건너뛰고, 한 번은 끝에서 멈춘다', () {
      final model = _model();
      final idle = model.clips['idle']!;
      final once = model.clips['once']!;
      expect(planaFrameAt(idle, 0).index, 0);
      final mid = planaFrameAt(idle, 2.5);
      expect(mid.index, 2);
      expect(mid.fraction, closeTo(0.5, 1e-12));
      expect(planaFrameAt(idle, 3).index, 0);
      expect(planaFrameAt(idle, 299).index, 2);
      expect(planaFrameAt(idle, 299).ended, isFalse);
      expect(planaFrameAt(idle, -4).index, 0);
      expect(planaFrameAt(once, 1.5).index, 1);
      expect(planaFrameAt(once, 2).ended, isTrue);
      expect(planaFrameAt(once, 50).index, 2);
      expect(planaLastShownFrame(idle), 2);
      expect(planaLastShownFrame(once), 2);
    });

    test('slot 상태: delta를 차례로 쓰고, 뒤로 가거나 클립이 바뀌면 처음부터', () {
      final model = _model();
      final idle = model.clips['idle']!;
      final state = PlanaSlotState(model)..seek(idle, 0);
      expect(state.attachments, ['body', null]);
      state.seek(idle, 1);
      expect(state.attachments, ['body', 'glow']);
      expect(state.colors.sublist(4, 8), [1, 0.5, 0.5, 0.5]);
      state.seek(idle, 2);
      expect(state.colors[3], 0);
      state.seek(idle, 0);
      expect(state.attachments, ['body', null]);
      expect(state.colors[3], 1);
      state.seek(idle, 2);
      state.seek(model.clips['once']!, 0);
      expect(state.attachments, ['body', 'glow']);
      expect(state.colors.sublist(0, 8), [1, 1, 1, 1, 1, 1, 1, 1]);
    });

    test('skinning: 가중은 influence 합, 비가중은 slot bone, 선형 보간은 행렬을 섞는다', () {
      final model = _model();
      final idle = model.clips['idle']!;
      final out = Float64List(6);
      planaSkinMesh(model, model.meshes[0], idle.frames[0].world, out);
      // 0.25 × arm(1, 2) + 0.75 × tip(-4 + 5, 3) = (1, 2.75).
      expect(out[0], closeTo(1, 1e-12));
      expect(out[1], closeTo(2.75, 1e-12));
      expect(out.sublist(2, 6), [0, 0, 1, 0]);
      planaSkinMesh(model, model.meshes[0], idle.frames[1].world, out);
      expect(out[0], closeTo(3.5, 1e-12));
      planaSkinMesh(model, model.meshes[1], idle.frames[0].world, out);
      expect(out, [5, 2, 5, 0, 3, 0]);

      final scratch = Float64List(model.bones.length * 6);
      final stepped = planaWorldAt(
        idle,
        const PlanaFramePosition(0, 0.5),
        PlanaInterpolation.step,
        scratch,
      );
      expect(identical(stepped, idle.frames[0].world), isTrue);
      final blended = planaWorldAt(
        idle,
        const PlanaFramePosition(0, 0.5),
        PlanaInterpolation.linear,
        scratch,
      );
      planaSkinMesh(model, model.meshes[0], blended, out);
      expect(out[0], closeTo(2.25, 1e-12));
      // 마지막 프레임은 다음이 없어 그대로.
      final end = planaWorldAt(
        model.clips['once']!,
        const PlanaFramePosition(2, 0.5),
        PlanaInterpolation.linear,
        scratch,
      );
      expect(end[8], 20);
    });

    test('색 = slot RGBA × mesh RGBA(ARGB)', () {
      final color = planaVertexColor(
        Float64List.fromList([1, 0.5, 0.5, 0.5]),
        0,
        Float64List.fromList([1, 1, 0.5, 1]),
      );
      expect(color, 0x80ff8040);
      expect(
        planaVertexColor(
          Float64List.fromList([2, -1, 1, 1]),
          0,
          Float64List.fromList([1, 1, 1, 1]),
        ),
        0xffff00ff,
      );
    });

    test('그리기 묶음: setup_order 순서 · blend마다 나눔 · 숨김과 투명 0은 빠진다', () {
      final model = _model();
      final idle = model.clips['idle']!;
      final builder = PlanaPoseBuilder(
        model,
        textureWidth: 4,
        textureHeight: 4,
      );
      final first = builder.build(idle, const PlanaFramePosition(0, 0));
      expect(first.meshCount, 1);
      expect(first.batches.single.blend, PlanaBlend.normal);
      expect(first.batches.single.textureCoordinates, [0, 0, 4, 0, 0, 4]);
      expect(first.bounds, const Rect.fromLTRB(0, 0, 1, 2.75));

      final second = builder.build(idle, const PlanaFramePosition(1, 0));
      expect(second.meshCount, 2);
      expect(second.vertexCount, 6);
      expect(second.batches.map((b) => b.blend), [
        PlanaBlend.additive,
        PlanaBlend.normal,
      ]);
      expect(second.batches[0].colors.first.toUnsigned(32), 0x80ff8080);
      expect(second.batches[0].positions, [5, 2, 5, 0, 3, 0]);
      // 묶음마다 index는 그 묶음 첫 정점 기준.
      expect(second.batches[1].indices, [0, 1, 2]);
      expect(second.batches[1].positions[0], closeTo(3.5, 1e-6));

      final third = builder.build(idle, const PlanaFramePosition(2, 0));
      expect(third.meshCount, 1);
      expect(third.batches.single.blend, PlanaBlend.additive);

      // 뒤로 가면 처음부터 다시 적용(glow 다시 숨김).
      expect(builder.build(idle, const PlanaFramePosition(0, 0)).meshCount, 1);
      expect(planaModelBounds(model), const Rect.fromLTRB(0, 0, 5, 2.75));
    });
  });

  group('재생 상태', () {
    test('앞으로 밀기 · 속도 · 한 프레임씩 · 한 번 클립 끝 · 클립 전환', () {
      final model = _model();
      final playback = PlanaPlayback(clip: model.clips['idle']!);
      addTearDown(playback.dispose);
      var notified = 0;
      playback.addListener(() => notified++);
      playback.advance(const Duration(milliseconds: 50));
      expect(playback.frames, closeTo(1.5, 1e-9));
      expect(playback.position.index, 1);
      playback.speed = 0.5;
      playback.advance(const Duration(milliseconds: 100));
      expect(playback.frames, closeTo(3, 1e-9));
      expect(playback.position.index, 0);
      playback.step(-1);
      expect(playback.playing, isFalse);
      expect(playback.position.index, 2);
      playback.step(1);
      expect(playback.position.index, 0);
      playback.advance(const Duration(seconds: 1));
      expect(playback.position.index, 0, reason: '멈춤 중에는 밀지 않는다');
      playback.seekFrame(9);
      expect(playback.position.index, 2);
      expect(notified, greaterThan(0));

      playback
        ..clip = model.clips['once']!
        ..speed = 1
        ..playing = true;
      expect(playback.frames, 0);
      playback.advance(const Duration(seconds: 1));
      expect(playback.position.index, 2);
      expect(playback.playing, isFalse);
      playback.playing = true;
      expect(playback.frames, 0, reason: '끝난 한 번 클립을 다시 틀면 처음부터');
      playback.interpolation = PlanaInterpolation.linear;
      expect(playback.interpolation, PlanaInterpolation.linear);
    });
  });

  group('재생기 위젯', () {
    testWidgets('Ticker(가짜 시계)로 재생하고 프레임마다 그린다', (tester) async {
      final model = _model();
      final texture = await _image(tester);
      addTearDown(texture.dispose);
      final playback = PlanaPlayback(clip: model.clips['idle']!);
      addTearDown(playback.dispose);
      final stats = PlanaRenderStats();
      await tester.pumpWidget(
        Center(
          child: SizedBox(
            width: 200,
            height: 200,
            child: PlanaPlayer(
              model: model,
              texture: texture,
              playback: playback,
              stats: stats,
            ),
          ),
        ),
      );
      expect(stats.frameIndex, 0);
      expect(stats.meshCount, 1);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 34));
      expect(playback.position.index, 1);
      expect(stats.frameIndex, 1);
      expect(stats.meshCount, 2);
      expect(stats.batchCount, 2);
      expect(stats.sampleCount, greaterThanOrEqualTo(2));
      playback.playing = false;
      await tester.pump(const Duration(seconds: 1));
      expect(playback.position.index, 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('움직임 줄이기 설정이면 첫 프레임에 멈춘다', (tester) async {
      final model = _model();
      final texture = await _image(tester);
      addTearDown(texture.dispose);
      final playback = PlanaPlayback(clip: model.clips['idle']!);
      addTearDown(playback.dispose);
      final stats = PlanaRenderStats();
      Widget player({required bool respect}) => MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Center(
          child: SizedBox(
            width: 120,
            height: 120,
            child: PlanaPlayer(
              model: model,
              texture: texture,
              playback: playback,
              stats: stats,
              respectReduceMotion: respect,
            ),
          ),
        ),
      );
      await tester.pumpWidget(player(respect: true));
      await tester.pump(const Duration(seconds: 1));
      expect(playback.frames, 0);
      expect(stats.frameIndex, 0);
      // 개발 화면에서 끄면 재생한다.
      await tester.pumpWidget(player(respect: false));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 40));
      expect(playback.frames, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('개발 확인 화면', () {
    testWidgets('폴더 읽기: 구운 JSON의 클립을 모으고 다른 JSON은 이유와 함께 건너뛴다', (tester) async {
      final library = (await tester.runAsync(() async {
        final dir = Directory.systemTemp.createTempSync('x2y_plana_');
        final texture = await createTestImage(width: 4, height: 4);
        final png = await texture.toByteData(format: ui.ImageByteFormat.png);
        texture.dispose();
        File(
          '${dir.path}/fake-texture.png',
        ).writeAsBytesSync(png!.buffer.asUint8List());
        File('${dir.path}/rig.json').writeAsStringSync(jsonEncode(_rig()));
        File('${dir.path}/reference.json').writeAsStringSync('{"format":"x"}');
        return loadPlanaDevLibrary(dir.path);
      }))!;
      expect(library.entries.map((e) => e.clip.name), ['idle', 'once']);
      expect(library.entries.first.file, 'rig.json');
      expect(library.entries.first.texture.width, 4);
      expect(
        identical(library.entries[0].texture, library.entries[1].texture),
        isTrue,
      );
      expect(library.skipped.keys, ['reference.json']);
      expect(
        library.entries.first.worldRect,
        const Rect.fromLTRB(0, 0, 5, 2.75),
      );
      library.entries.first.texture.dispose();
    });

    testWidgets('클립 목록 · 한 프레임씩 · 클립 전환', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final model = _model();
      final texture = await _image(tester);
      final library = PlanaDevLibrary(
        entries: [
          for (final clip in model.clips.values)
            PlanaDevEntry(
              file: 'rig.json',
              model: model,
              clip: clip,
              texture: texture,
              worldRect: planaModelBounds(model),
            ),
        ],
        skipped: const {'reference.json': 'format이 ba-plana-baked가 아닙니다'},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlanaDevScreen(directory: 'fake', loader: (_) async => library),
        ),
      );
      await tester.pump();
      expect(find.text('idle'), findsOneWidget);
      expect(find.text('once'), findsOneWidget);
      expect(find.text('건너뜀: reference.json'), findsOneWidget);
      expect(find.text('멈춤'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plana-dev-play')));
      await tester.pump();
      expect(find.text('재생'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plana-dev-step-forward')));
      await tester.pump();
      expect(find.text('프레임 1 / 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plana-dev-step-back')));
      await tester.tap(find.byKey(const ValueKey('plana-dev-step-back')));
      await tester.pump();
      expect(find.text('프레임 2 / 2'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plana-dev-clip-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('얹은 클립 Blink'), findsOneWidget);
      await tester.tap(find.text('선형'));
      await tester.tap(find.text('부분 4×'));
      await tester.tap(find.text('체크무늬'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('plana-dev-viewer')));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      // 화면을 내려 Timer · Ticker · 텍스처를 정리한다.
      await tester.pumpWidget(const SizedBox());
    });
  });
}
