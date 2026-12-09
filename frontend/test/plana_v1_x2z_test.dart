// X2Z: 프라나 구운 v1 읽기 — 가짜 rig 세 파일(시험 안에서 만든다, 게임 자료 0)로 정상 읽기 · 거부 조건마다 · 기준 idle 빼기와
// 시간 차분 왕복 · 재생 구간 · descriptor 값 · 재생기 연결(표정 bank 바꿈에서 phase 유지)을 본다.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/ui/plana/plana_baked.dart';
import 'package:ba_planner_v7/ui/plana/plana_baked_v1.dart';
import 'package:ba_planner_v7/ui/plana/plana_player.dart';
import 'package:ba_planner_v7/ui/plana/plana_pose.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/plana_v1_fake_rig.dart';

Matcher _rejects(String fragment) => throwsA(
  isA<PlanaFormatException>().having(
    (error) => error.message,
    'message',
    contains(fragment),
  ),
);

Uint8List _replace(Uint8List bytes, String from, String to) {
  final text = utf8.decode(bytes);
  expect(text, contains(from));
  return Uint8List.fromList(utf8.encode(text.replaceFirst(from, to)));
}

void main() {
  group('X2Z v1 읽기 — 정상', () {
    test('세 파일을 읽고 descriptor 값 · rig · source pin을 담는다', () {
      final bundle = FakeV1Bundle().read();
      expect(bundle.sourcePinId, planaSourcePinDigest(fakeV1Source));
      expect(bundle.sourceClips, ['Idle_01', '00']);
      expect(bundle.clips.keys, [
        'src:Idle_01',
        'src:00',
        'hold:00',
        'hold:01',
        'blink:00',
      ]);
      final hold = bundle.clips['hold:00']!;
      expect(hold.kind, PlanaV1Kind.expression);
      expect(hold.variant, PlanaV1Variant.hold);
      expect(hold.base, 'src:Idle_01');
      expect(hold.sharedPhase, isTrue);
      expect(hold.repeat, isTrue);
      expect(hold.playFrames, 4);
      final blink = bundle.clips['blink:00']!;
      expect(blink.variant, PlanaV1Variant.holdBlink);
      expect(blink.defaultEnabled, isFalse);
      expect(blink.blinkWindow, (start: 0.03, end: 0.06));
      final oneShot = bundle.clips['src:00']!;
      expect(oneShot.oneShot, isTrue);
      expect(oneShot.sharedPhase, isFalse);
      expect(oneShot.playFrames, 2);
      expect(bundle.geometry.bones, hasLength(2));
      expect(bundle.geometry.meshes, hasLength(3));
      expect(bundle.geometry.pageWidth, 4);
      expect(bundle.source.textureWidth, 4);
    });

    test('기준 idle 빼기 · 시간 차분을 거꾸로 풀면 원래 값(정수화 그대로)이다', () {
      final bundle = FakeV1Bundle().read();
      for (final id in ['src:Idle_01', 'hold:00', 'hold:01', 'blink:00']) {
        final clip = bundle.decode(id);
        expect(clip.frameCount, fakeV1Frames, reason: id);
        for (var f = 0; f < fakeV1Frames; f++) {
          final expected = fakeV1World(id, f);
          for (var i = 0; i < expected.length; i++) {
            expect(
              clip.frames[f].world[i],
              fakeV1Quantize(expected[i]) / 1e9,
              reason: '$id f$f i$i',
            );
          }
          expect(clip.frames[f].time, f / fakeV1Fps);
        }
      }
      // 기준 클립만 정수 행렬로 보관한다.
      expect(bundle.cachedBytes, fakeV1Frames * fakeV1BoneCount * 6 * 8);
    });

    test('반복 bank는 play_duration까지 돌고, 한 번 클립은 play 구간 끝 뒤 프레임을 담지 않는다', () {
      final bundle = FakeV1Bundle().read();
      final hold = bundle.decode('hold:00');
      expect(hold.repeat, isTrue);
      expect(hold.loopStart, 0);
      expect(hold.loopEnd, 4);
      expect(planaFrameAt(hold, 4.5).index, 0);
      final once = bundle.decode('src:00');
      expect(once.repeat, isFalse);
      expect(once.frameCount, 3);
      expect(planaFrameAt(once, 10).ended, isTrue);
      expect(planaFrameAt(once, 10).index, 2);
      final whole = bundle.decode('src:00', allFrames: true);
      expect(whole.frameCount, fakeV1Frames);
    });

    test('slot 변화 · 모델 · skinning · 그리기 묶음이 v0와 같은 재생기로 돈다', () {
      final model = FakeV1Bundle().read().model(['src:Idle_01', 'hold:00']);
      expect(model.clips.keys, ['src:Idle_01', 'hold:00']);
      final builder = PlanaPoseBuilder(
        model,
        textureWidth: 4,
        textureHeight: 4,
      );
      final hold = model.clips['hold:00']!;
      final first = builder.build(hold, const PlanaFramePosition(0, 0));
      expect(first.meshCount, 2);
      expect(first.batches.map((b) => b.blend), [
        PlanaBlend.normal,
        PlanaBlend.additive,
      ]);
      // 프레임 2에서 body slot이 body_alt로 바뀐다.
      builder.build(hold, const PlanaFramePosition(2, 0));
      expect(builder.slots.attachments[0], 'body_alt');
      // body(비가중, bone 1): 정점 (10, 20) → tx 1.123456789, ty 0.5 + 2.
      final out = Float64List(6);
      final world = hold.frames[2].world;
      planaSkinMesh(model, model.meshes[0], world, out);
      expect(out[4], closeTo(10 + 1.123456789, 1e-12));
      expect(out[5], closeTo(20 + 2 * 0.25 + 2, 1e-12));
    });

    test('표정 bank를 바꾸면 클립만 바뀌고 흐른 양(phase)은 그대로다', () {
      final model = FakeV1Bundle().read().model([
        'src:Idle_01',
        'hold:00',
        'hold:01',
      ]);
      final playback = PlanaPlayback(clip: model.clips['src:Idle_01']!);
      addTearDown(playback.dispose);
      playback.advance(const Duration(milliseconds: 100));
      final frames = playback.frames;
      expect(frames, closeTo(3, 1e-9));
      var notified = 0;
      playback.addListener(() => notified++);
      playback.holdClip(model.clips['hold:01']!);
      expect(playback.frames, frames);
      expect(playback.clip.name, 'hold:01');
      expect(playback.position.index, 3);
      expect(notified, 1);
      // 같은 클립은 알림 없음 · 예전 setter는 처음부터.
      playback.holdClip(model.clips['hold:01']!);
      expect(notified, 1);
      playback.clip = model.clips['hold:00']!;
      expect(playback.frames, 0);
    });

    test('파일 경로로 isolate에서 읽고 시간 · 메모리를 잰다', () async {
      final dir = Directory.systemTemp.createTempSync('x2z_plana_v1_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final fake = FakeV1Bundle();
      String write(String name, Uint8List bytes) {
        final file = File('${dir.path}${Platform.pathSeparator}$name')
          ..writeAsBytesSync(bytes);
        return file.path;
      }

      final load = await loadPlanaBakedV1(
        manifestPath: write('manifest.json', fake.manifest),
        geometryPath: write('geometry.json', fake.geometry),
        clipsPath: write('clips.bin', fake.clips),
        clipIds: ['src:Idle_01', 'hold:00', 'hold:00'],
      );
      expect(load.model.clips.keys, ['src:Idle_01', 'hold:00']);
      expect(load.descriptors, hasLength(5));
      expect(
        load.fileBytes,
        fake.manifest.length + fake.geometry.length + fake.clips.length,
      );
      expect(load.decodedBytes, greaterThan(0));
      expect(load.readMicros, greaterThanOrEqualTo(0));
      // 없는 파일 — 문구에 경로가 없다.
      await expectLater(
        loadPlanaBakedV1(
          manifestPath: '${dir.path}${Platform.pathSeparator}none.json',
          geometryPath: '${dir.path}${Platform.pathSeparator}none.json',
          clipsPath: '${dir.path}${Platform.pathSeparator}none.bin',
          clipIds: ['src:Idle_01'],
        ),
        throwsA(
          isA<PlanaFormatException>().having(
            (error) => error.message,
            'message',
            allOf(contains('읽지 못했습니다'), isNot(contains(dir.path))),
          ),
        ),
      );
    });
  });

  group('X2Z v1 읽기 — 거부', () {
    test('버전 · 형식 · 인코딩', () {
      expect(
        () => FakeV1Bundle(editManifest: (m) => m['format_version'] = 2).read(),
        _rejects('지원하지 않는 format_version: 2'),
      );
      expect(
        () => FakeV1Bundle(editManifest: (m) => m['format'] = 'x').read(),
        _rejects('ba-plana-baked'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) => m['matrix_encoding'] = 'raw',
        ).read(),
        _rejects('matrix_encoding'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) => m['quantization_scale'] = 1000,
        ).read(),
        _rejects('quantization_scale'),
      );
      // v0 읽기는 v1을 세 파일로 안내한다.
      expect(
        () => readPlanaBakedJson({
          'format': 'ba-plana-baked',
          'format_version': 1,
        }),
        _rejects('세 파일'),
      );
    });

    test('pin 없음 · pin 틀림 · source_pin_id 불일치', () {
      for (final key in [
        'skel_sha256',
        'atlas_text_sha256',
        'texture_raw_sha256',
        'texture_raw_bytes',
        'mip_count',
      ]) {
        expect(
          () => FakeV1Bundle(
            editManifest: (m) => (m['source'] as Map).remove(key),
          ).read(),
          _rejects('source pin 누락: $key'),
          reason: key,
        );
      }
      expect(
        () =>
            FakeV1Bundle(editManifest: (m) => m.remove('source_pin_id')).read(),
        _rejects('source_pin_id'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) => m['source_pin_id'] = 'a' * 64,
        ).read(),
        _rejects('source_pin_id가 source pin과 다릅니다'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) => (m['files'] as Map).remove('clips.bin'),
        ).read(),
        _rejects('files.clips.bin'),
      );
    });

    test('비유한 값 · 범위 · 잘못된 index', () {
      final fake = FakeV1Bundle();
      final infinite = _replace(
        fake.manifest,
        '"duration":0.13333333333333333',
        '"duration":1e400',
      );
      expect(
        () => readPlanaBakedV1(
          manifest: infinite,
          geometry: fake.geometry,
          clips: fake.clips,
        ),
        _rejects('유한한 수가 아닙니다'),
      );
      expect(
        () => FakeV1Bundle(
          editGeometry: (g) => ((g['slots'] as List)[0] as Map)['bone'] = 9,
        ).read(),
        _rejects('잘못된 index'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) =>
              ((m['clips'] as Map)['hold:00'] as Map)['play_duration'] = 1.0,
        ).read(),
        _rejects('play_duration 범위'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) =>
              ((m['clips'] as Map)['hold:00'] as Map)['bone_count'] = 3,
        ).read(),
        _rejects('bone_count가 geometry와 다릅니다'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) =>
              ((m['clips'] as Map)['hold:00'] as Map)['base'] = 'hold:01',
        ).read(),
        _rejects('base가 다시 base를 가집니다'),
      );
      // slot 기록: 범위 밖 색 · 없는 attachment · 첫 프레임 빠짐.
      String slots(Object? first) => jsonEncode([first, [], [], [], []]);
      for (final (json, fragment) in [
        (
          slots([
            {
              'slot': 0,
              'attachment': 'body',
              'rgba': [1.0, 1.0, 1.0, 1.5],
            },
            {
              'slot': 1,
              'attachment': 'glow',
              'rgba': [1.0, 1.0, 1.0, 1.0],
            },
          ]),
          'RGBA 범위',
        ),
        (
          slots([
            {
              'slot': 0,
              'attachment': 'glow',
              'rgba': [1.0, 1.0, 1.0, 1.0],
            },
            {
              'slot': 1,
              'attachment': 'glow',
              'rgba': [1.0, 1.0, 1.0, 1.0],
            },
          ]),
          'slot에 없는 attachment',
        ),
        (
          slots([
            {
              'slot': 0,
              'attachment': 'body',
              'rgba': [1.0, 1.0, 1.0, 1.0],
            },
          ]),
          '첫 프레임이 모든 slot을 담지 않습니다',
        ),
        (
          slots([
            {
              'slot': 5,
              'attachment': null,
              'rgba': [1.0, 1.0, 1.0, 1.0],
            },
          ]),
          '잘못된 slot index',
        ),
        (jsonEncode([[], []]), 'slot 프레임 수'),
      ]) {
        final bundle = FakeV1Bundle(slotJson: {'hold:00': json}).read();
        expect(() => bundle.decode('hold:00'), _rejects(fragment));
      }
    });

    test('겹친 chunk · 잘린 chunk · 꼬리 바이트 · magic', () {
      expect(
        () => FakeV1Bundle(
          editManifest: (m) {
            final clips = m['clips'] as Map;
            (clips['hold:00'] as Map)['offset'] =
                ((clips['hold:00'] as Map)['offset'] as int) - 1;
          },
        ).read(),
        _rejects('겹칩니다'),
      );
      expect(
        () => FakeV1Bundle(
          editClips: (bytes) =>
              Uint8List.sublistView(bytes, 0, bytes.length - 3),
        ).read(),
        _rejects('잘렸습니다'),
      );
      expect(
        () => FakeV1Bundle(
          editClips: (bytes) => Uint8List.fromList([...bytes, 0]),
        ).read(),
        _rejects('clips.bin 꼬리 바이트'),
      );
      expect(
        () => FakeV1Bundle(
          editClips: (bytes) => Uint8List.fromList(bytes)..[5] = 0x32,
        ).read(),
        _rejects('magic'),
      );
      // chunk 머리 길이가 descriptor 길이와 다르다.
      final bundle = FakeV1Bundle(
        editClips: (bytes) {
          final copy = Uint8List.fromList(bytes);
          ByteData.sublistView(copy).setUint32(8, 1, Endian.little);
          return copy;
        },
      );
      expect(() => bundle.read().decode('src:Idle_01'), _rejects('checksum'));
    });

    test('checksum: 파일 pin · chunk SHA', () {
      final fake = FakeV1Bundle();
      final flipped = Uint8List.fromList(fake.geometry)
        ..[fake.geometry.length - 2] ^= 0x01;
      expect(
        () => readPlanaBakedV1(
          manifest: fake.manifest,
          geometry: flipped,
          clips: fake.clips,
        ),
        _rejects('geometry.json checksum이 다릅니다'),
      );
      expect(
        () => readPlanaBakedV1(
          manifest: fake.manifest,
          geometry: Uint8List.fromList([...fake.geometry, 0x20]),
          clips: fake.clips,
        ),
        _rejects('geometry.json 길이가 pin과 다릅니다'),
      );
      final bundle = FakeV1Bundle(keepChunkSha: true).read();
      expect(() => bundle.decode('hold:00'), _rejects('chunk checksum이 다릅니다'));
    });

    test(
      '행렬 stream: token 1 · 길이 0 run · 과긴 varint · overflow · 넘치는 run · 꼬리 · 잘림',
      () {
        Uint8List bytes(List<int> values) => Uint8List.fromList(values);
        for (final (stream, fragment) in [
          ([1], '예약된 token 1'),
          ([0, 0], '길이 0 run'),
          ([0x82, 0x00], '과긴 varint'),
          (
            [0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01],
            'varint overflow',
          ),
          (
            [0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00],
            '10바이트를 넘는 varint',
          ),
          ([0, 5], 'run이 원소 수를 넘습니다'),
          ([0, 4, 3], '행렬 stream 꼬리 바이트'),
          ([0x83], 'varint가 잘렸습니다'),
          ([0, 2], 'varint가 잘렸습니다'),
          // 2^54 차분: double 정확 범위를 넘는다.
          (
            [0x81, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01],
            'integer overflow',
          ),
        ]) {
          expect(
            () => planaV1DecodeMatrixStream(bytes(stream), 4),
            _rejects(fragment),
            reason: '$stream',
          );
        }
        // run은 프레임 경계를 넘어도 된다.
        expect(planaV1DecodeMatrixStream(bytes([3, 0, 2, 4]), 4), [
          1,
          0,
          0,
          -2,
        ]);
        expect(
          () => planaV1DecodeMatrixStream(
            bytes([0, 1]),
            planaV1MaxClipElements + 1,
          ),
          _rejects('원소 수 한도 초과'),
        );
        // 누적 · 기준 더하기에서 넘침.
        expect(
          () => planaV1UndoTemporal(Int64List.fromList([1 << 53, 1 << 53]), 1),
          _rejects('integer overflow'),
        );
        expect(
          () => planaV1AddBase(Int64List(2), Int64List(3)),
          _rejects('기준 클립 길이'),
        );
        // 묶음 안 stream도 같은 검사(token 1)를 거친다.
        final bundle = FakeV1Bundle(
          streams: {
            'hold:01': [1],
          },
        ).read();
        expect(() => bundle.decode('hold:01'), _rejects('예약된 token 1'));
      },
    );

    test('한도 초과는 할당 전에 거부한다', () {
      expect(
        () => planaV1CheckSizes(planaV1MaxManifestBytes + 1, 1, 1),
        _rejects('manifest 크기 한도 초과'),
      );
      expect(
        () => planaV1CheckSizes(1, planaV1MaxGeometryBytes + 1, 1),
        _rejects('geometry 크기 한도 초과'),
      );
      expect(
        () => planaV1CheckSizes(1, 1, planaV1MaxBundleBytes),
        _rejects('번들 크기 한도 초과'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) =>
              ((m['clips'] as Map)['hold:00'] as Map)['frame_count'] =
                  planaV1MaxFrames + 1,
        ).read(),
        _rejects('frame_count 한도 초과'),
      );
      expect(
        () => FakeV1Bundle(
          editManifest: (m) {
            final clips = m['clips'] as Map;
            for (var i = 0; i <= planaV1MaxClips; i++) {
              clips['extra:$i'] = clips['hold:00'];
            }
          },
        ).read(),
        _rejects('clips 한도 초과'),
      );
    });
  });
}
