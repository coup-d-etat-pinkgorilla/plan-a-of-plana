// X2Z: `plana.assets.status` 엄격 해석과 튜토리얼 프라나 움직임 연결.
// - status: 계약 fixture 세 상태 · 모양 틀림(문구 · toString에 경로 0) · Mock 기본 missing.
// - 그림 읽기([TutorialPlanaFigure]): ready → 그림, missing · pin_mismatch · 실패 · 시간 초과 · 자료 못 읽음 → 그림 0,
//   늦은 응답은 generation으로 버리고 늦게 온 이미지는 정리한다.
// - 튜토리얼 덧그림: ready면 대사 그림 자리에 재생기, 줄이 바뀌면 표정 bank만 바뀌고 phase는 잇는다, 움직임 줄이기 → 정지,
//   읽는 중 · missing → 대사 띠만, 그만두기로 끝나거나 덧그림이 내려가면 Ticker · 이미지 정리.
// 가짜 rig v1(시험 안에서 만든 바이트)와 2×2 시험 이미지만 쓴다 — 게임 자료 0.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/plana_assets_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/ui/plana/plana_baked.dart';
import 'package:ba_planner_v7/ui/plana/plana_player.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_dialogue.dart';
import 'package:ba_planner_v7/ui/tutorial/plana_expression_clips.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_overlay.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_plana_figure.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/plana_v1_fake_rig.dart';

const _hold = Duration(milliseconds: 60);

/// 가짜 rig 표정 bank 매핑(시험용 — 앱 상수와 별개).
const _choice = PlanaExpressionChoice(
  sourceClips: {PlanaExpression.neutral: '00', PlanaExpression.troubled: '01'},
  blink: false,
);

Map<String, Object?> _fixture(String id) {
  final fixture =
      jsonDecode(
            File(
              '../contracts/fixtures/plana_assets_v1.json',
            ).readAsStringSync(),
          )
          as Map<String, Object?>;
  final response = (fixture['responses'] as List<Object?>)
      .cast<Map<String, Object?>>()
      .singleWhere((r) => r['id'] == 'fixture-$id');
  return jsonDecode(jsonEncode(response['payload'])) as Map<String, Object?>;
}

PlanaAssetsStatus _status(String id) =>
    PlanaAssetsStatus.fromWire(_fixture(id));

PlanaModel _fakeModel(List<String> ids) => FakeV1Bundle().read().model(ids);

class _Service extends MockAppService {
  _Service(this.respond);

  Future<PlanaAssetsStatus> Function() respond;
  int calls = 0;

  @override
  Future<PlanaAssetsStatus> planaAssetsStatus() {
    calls++;
    return respond();
  }
}

class _Loaders {
  _Loaders(this.image);

  ui.Image image;
  int models = 0;
  int textures = 0;
  List<String>? clipIds;
  Completer<ui.Image>? textureGate;

  Future<PlanaModel> model(PlanaBundlePaths bundle, List<String> ids) async {
    models++;
    clipIds = ids;
    return _fakeModel(ids);
  }

  Future<ui.Image> texture(PlanaTextureFile file) {
    textures++;
    return textureGate?.future ?? Future.value(image);
  }

  TutorialPlanaFigure figure(
    MockAppService service, {
    Duration timeout = planaAssetsStatusTimeout,
  }) => TutorialPlanaFigure(
    service: service,
    choice: _choice,
    modelLoader: model,
    textureLoader: texture,
    statusTimeout: timeout,
  );
}

Future<ui.Image> _image(WidgetTester tester) async => (await tester.runAsync(
  () => createTestImage(width: 2, height: 2, cache: false),
))!;

void main() {
  group('X2Z plana.assets.status', () {
    test('계약 fixture 세 상태를 읽는다 — 경로는 그리기 입력으로만', () {
      final ready = _status('ready');
      expect(ready.state, PlanaAssetsState.ready);
      expect(ready.reason, 'ready');
      expect(ready.bundle!.manifest, 'Z:/synthetic-plana/manifest.json');
      expect(ready.bundle!.clips, 'Z:/synthetic-plana/clips.bin');
      expect(ready.texture!.path, 'Z:/synthetic-plana/texture.png');
      expect(ready.texture!.width, 2);
      final missing = _status('missing');
      expect(missing.state, PlanaAssetsState.missing);
      expect(missing.reason, 'assets_not_prepared');
      expect(missing.texture, isNull);
      expect(missing.bundle, isNotNull);
      final mismatch = _status('pin_mismatch');
      expect(mismatch.state, PlanaAssetsState.pinMismatch);
      expect(mismatch.reason, 'installed_source_mismatch');
      for (final status in [ready, missing, mismatch]) {
        expect('$status', isNot(contains('synthetic')));
        expect('${status.bundle}', isNot(contains('synthetic')));
        expect('${status.texture}', isNot(contains('synthetic')));
      }
      expect('$ready', 'PlanaAssetsStatus(ready, ready)');
      expect(isValidPlanaAssetsStatusPayload(_fixture('ready')), isTrue);
    });

    test('모양 틀림은 FormatException — 문구에 경로 0', () {
      final cases = <String, void Function(Map<String, Object?>)>{
        'extra key': (v) => v['extra'] = 1,
        'missing key': (v) => v.remove('atlas'),
        'format 2': (v) => v['format_version'] = 2,
        'unknown state': (v) => v['state'] = 'ok',
        'unknown reason': (v) => v['reason'] = 'gone',
        'required 3': (v) => v['required'] = 3,
        'available 1': (v) => v['available'] = 1,
        'failed 1': (v) => v['failed'] = 1,
        'pin': (v) => v['source_pin_id'] = 'xyz',
        'source key': (v) => (v['actual_source'] as Map).remove('mip_count'),
        'source range': (v) =>
            (v['expected_source'] as Map)['texture_width'] = 0,
        'ready no texture': (v) => v['texture'] = null,
        'ready reason': (v) => v['reason'] = 'cache_invalid',
        'ready failed': (v) => v['failed'] = 2,
        'texture keys': (v) => (v['texture'] as Map)['extra'] = 1,
        'texture bytes': (v) => (v['texture'] as Map)['bytes'] = 0,
        'control char path': (v) =>
            (v['bundle'] as Map)['clips_path'] = 'Z:/synthetic-plana/\u0007x',
        'DEL path': (v) =>
            (v['texture'] as Map)['path'] = 'Z:/synthetic-plana/\u007fx',
        'empty path': (v) => (v['atlas'] as Map)['path'] = '',
        'bundle keys': (v) => (v['bundle'] as Map).remove('geometry_path'),
      };
      for (final entry in cases.entries) {
        final wire = _fixture('ready');
        entry.value(wire);
        expect(
          () => PlanaAssetsStatus.fromWire(wire),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              isNot(contains('synthetic')),
            ),
          ),
          reason: entry.key,
        );
        expect(isValidPlanaAssetsStatusPayload(wire), isFalse);
      }
      final missing = _fixture('missing')
        ..['texture'] = _fixture('ready')['texture'];
      expect(() => PlanaAssetsStatus.fromWire(missing), throwsFormatException);
      final mismatch = _fixture('pin_mismatch')
        ..['reason'] = 'assets_not_prepared';
      expect(() => PlanaAssetsStatus.fromWire(mismatch), throwsFormatException);
      final mismatchFailed = _fixture('pin_mismatch')..['failed'] = 0;
      expect(
        () => PlanaAssetsStatus.fromWire(mismatchFailed),
        throwsFormatException,
      );
      expect(() => PlanaAssetsStatus.fromWire(const []), throwsFormatException);
      // 오류 응답 모양은 성공 payload가 아니다(클라이언트가 오류로 다룬다).
      expect(
        isValidPlanaAssetsStatusPayload({
          'error': {'code': 'plana_unavailable', 'message': 'x', 'details': {}},
        }),
        isFalse,
      );
      expect(planaAssetsErrorWireCodes, contains('plana_unavailable'));
    });

    test('Mock 기본은 그림 없음(missing)', () async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final status = await service.planaAssetsStatus();
      expect(status.state, PlanaAssetsState.missing);
      expect(status.bundle, isNull);
      expect(status.texture, isNull);
    });

    test('표정 매핑: 고른 표정은 bank, 고르지 않은 표정은 대기 클립 · 깜빡임은 blink bank', () {
      expect(_choice.clipIdFor(PlanaExpression.neutral), 'hold:00');
      expect(_choice.clipIdFor(PlanaExpression.smile), planaIdleClipId);
      expect(_choice.clipIds, ['src:Idle_01', 'hold:00', 'hold:01']);
      const blink = PlanaExpressionChoice(
        sourceClips: {PlanaExpression.neutral: '00'},
        blink: true,
      );
      expect(blink.clipIdFor(PlanaExpression.neutral), 'blink:00');
      // 줄 지정: 있으면 그 bank, 없거나 범위 밖이면 표정 짝.
      const lines = PlanaExpressionChoice(
        sourceClips: {PlanaExpression.neutral: '00'},
        blink: false,
        lines: {
          'plana-01': ['07', null],
        },
      );
      expect(
        lines.clipIdForLine('plana-01', 0, PlanaExpression.neutral),
        'hold:07',
      );
      expect(
        lines.clipIdForLine('plana-01', 1, PlanaExpression.neutral),
        'hold:00',
      );
      expect(
        lines.clipIdForLine('plana-01', 5, PlanaExpression.smile),
        planaIdleClipId,
      );
      expect(lines.clipIds, ['src:Idle_01', 'hold:00', 'hold:07']);
    });

    test('앱 상수(사용자 선택): 모든 장면 · 줄에 맞고, TU에서 고른 줄별 표정으로 깜빡인다', () {
      const choice = planaExpressionChoice;
      expect(choice.blink, isTrue);
      expect(planaHoldLabels, hasLength(22));
      expect(choice.lines.keys.toSet(), tutorialScenes.keys.toSet());
      const expectedLines = {
        'plana-01': '03 06 18 02 03',
        'plana-02': '03 15',
        'plana-03': '02 02',
        'plana-04': '08 04 11 02 15',
        'plana-05': '16 09',
        'plana-06': '99 11',
        'plana-07': '02 13',
        'plana-08': '02 05 03 02',
        'plana-08c': '02 02 15',
        'plana-08g': '99 02 02',
        'plana-08d': '02 15 99',
        'plana-08e': '02 03 03',
        'plana-08f': '18 02 03',
        'plana-09': '03 03 03',
        'plana-09c': '16 02 15',
        'plana-09d': '02 02 03',
        'plana-10': '99 02',
        'plana-11': '17 02 14',
        'plana-quit': '13 12',
      };
      for (final entry in choice.lines.entries) {
        expect(
          entry.value,
          hasLength(tutorialScenes[entry.key]!.lines.length),
          reason: entry.key,
        );
        expect(
          entry.value.join(' '),
          expectedLines[entry.key],
          reason: entry.key,
        );
        for (final source in entry.value) {
          expect(planaHoldLabels, contains(source), reason: entry.key);
        }
      }
      for (final source in choice.sourceClips.values) {
        expect(planaHoldLabels, contains(source));
      }
      expect(choice.clipIds.first, planaIdleClipId);
      final expectedSources = {
        ...choice.sourceClips.values,
        for (final row in expectedLines.values) ...row.split(' '),
      };
      expect(
        choice.clipIds.skip(1),
        unorderedEquals(expectedSources.map((source) => 'blink:$source')),
      );
      expect(choice.clipIds.skip(1), everyElement(startsWith('blink:')));
    });
  });

  group('X2Z 그림 읽기', () {
    testWidgets('ready → 대기 + 고른 bank만 읽고 그림이 준비된다', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final service = _Service(() async => _status('ready'));
      addTearDown(service.dispose);
      final figure = loaders.figure(service);
      addTearDown(figure.dispose);
      final states = <TutorialPlanaFigureState>[];
      figure.addListener(() => states.add(figure.state));
      await figure.start();
      expect(figure.state, TutorialPlanaFigureState.ready);
      expect(states, [
        TutorialPlanaFigureState.loading,
        TutorialPlanaFigureState.ready,
      ]);
      expect(loaders.clipIds, ['src:Idle_01', 'hold:00', 'hold:01']);
      expect(figure.clipFor(PlanaExpression.neutral)!.name, 'hold:00');
      expect(figure.clipFor(PlanaExpression.troubled)!.name, 'hold:01');
      expect(figure.clipFor(PlanaExpression.smile)!.name, planaIdleClipId);
      expect(figure.playback!.clip.name, planaIdleClipId);
      expect(figure.worldRect.isEmpty, isFalse);
      // 이미 준비됐으면 다시 읽지 않는다.
      await figure.start();
      expect(service.calls, 1);
      final image = figure.texture!;
      figure.clear();
      expect(figure.state, TutorialPlanaFigureState.idle);
      expect(image.debugDisposed, isTrue);
      expect(figure.playback, isNull);
    });

    testWidgets(
      'missing · pin_mismatch · 실패 · 시간 초과 · 자료 못 읽음 → 그림 0(이유 코드만)',
      (tester) async {
        final loaders = _Loaders(await _image(tester));
        for (final (respond, reason) in [
          (() async => _status('missing'), 'assets_not_prepared'),
          (() async => _status('pin_mismatch'), 'installed_source_mismatch'),
          (
            () async => throw BackendRemoteException(
              code: 'plana_unavailable',
              message: 'Plana asset status is unavailable',
            ),
            TutorialPlanaFigureReason.statusFailed,
          ),
          (
            () async => throw const FormatException('plana status: keys'),
            TutorialPlanaFigureReason.statusFailed,
          ),
        ]) {
          final service = _Service(respond);
          addTearDown(service.dispose);
          final figure = loaders.figure(service);
          addTearDown(figure.dispose);
          await figure.start();
          expect(figure.state, TutorialPlanaFigureState.unavailable);
          expect(figure.reason, reason);
          expect(figure.model, isNull);
        }
        expect(loaders.models, 0);

        // 시간 초과.
        final never = _Service(() => Completer<PlanaAssetsStatus>().future);
        addTearDown(never.dispose);
        final slow = loaders.figure(never, timeout: const Duration(seconds: 2));
        addTearDown(slow.dispose);
        unawaited(slow.start());
        await tester.pump();
        expect(slow.state, TutorialPlanaFigureState.loading);
        await tester.pump(const Duration(seconds: 2));
        expect(slow.state, TutorialPlanaFigureState.unavailable);
        expect(slow.reason, TutorialPlanaFigureReason.statusTimeout);

        // 번들을 못 읽음(형식 오류) · 텍스처 크기 다름.
        final ready = _Service(() async => _status('ready'));
        addTearDown(ready.dispose);
        final broken = TutorialPlanaFigure(
          service: ready,
          choice: _choice,
          modelLoader: (_, _) async =>
              throw const PlanaFormatException('clips.bin 꼬리 바이트'),
          textureLoader: loaders.texture,
        );
        addTearDown(broken.dispose);
        await broken.start();
        expect(broken.reason, TutorialPlanaFigureReason.bundleUnreadable);
        final wrongSize = await tester.runAsync(
          () => createTestImage(width: 4, height: 4, cache: false),
        );
        final sized = TutorialPlanaFigure(
          service: ready,
          choice: _choice,
          modelLoader: loaders.model,
          textureLoader: (_) async => wrongSize!,
        );
        addTearDown(sized.dispose);
        await sized.start();
        expect(sized.reason, TutorialPlanaFigureReason.textureUnreadable);
        expect(wrongSize!.debugDisposed, isTrue);
      },
    );

    testWidgets('늦은 응답은 버리고, 늦게 온 이미지는 정리한다', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final gate = Completer<PlanaAssetsStatus>();
      final service = _Service(() => gate.future);
      addTearDown(service.dispose);
      final figure = loaders.figure(service);
      addTearDown(figure.dispose);
      unawaited(figure.start());
      await tester.pump();
      figure.clear();
      gate.complete(_status('ready'));
      await tester.pump();
      expect(figure.state, TutorialPlanaFigureState.idle);
      expect(loaders.models, 0);

      // 텍스처를 기다리는 동안 정리 → 늦게 온 이미지 dispose.
      final late = await _image(tester);
      loaders.textureGate = Completer<ui.Image>();
      final second = _Service(() async => _status('ready'));
      addTearDown(second.dispose);
      final other = loaders.figure(second);
      unawaited(other.start());
      await tester.pump();
      expect(loaders.textures, 1);
      other.dispose();
      loaders.textureGate!.complete(late);
      await tester.pump();
      expect(late.debugDisposed, isTrue);
    });
  });

  group('X2Z 튜토리얼 덧그림', () {
    Future<(TutorialSession, MockAppService)> start(
      WidgetTester tester,
      PlanaAssetsStatus status, {
      bool reduceMotion = false,
    }) async {
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (reduceMotion) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      final service = MockAppService()..mockPlanaAssetsStatus = status;
      addTearDown(service.dispose);
      final session = TutorialSession(service: service, completeHold: _hold);
      addTearDown(session.dispose);
      final origin = (await service.listProfiles()).singleWhere(
        (profile) => profile.selected,
      );
      unawaited(session.start(origin));
      await tester.pump(_hold);
      return (session, service);
    }

    Widget host(TutorialSession session, _Loaders loaders) => MediaQuery(
      data: MediaQueryData(
        size: const Size(2560, 1392),
        disableAnimations: WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations,
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TutorialHost(
          session: session,
          figureFactory: (service) => loaders.figure(service as MockAppService),
          child: const SizedBox.expand(),
        ),
      ),
    );

    testWidgets('ready: 그림 자리에 재생기, 줄이 바뀌면 표정 bank만 바뀌고 phase는 잇는다, 그만두면 정리', (
      tester,
    ) async {
      final loaders = _Loaders(await _image(tester));
      final (session, _) = await start(tester, _status('ready'));
      await tester.pumpWidget(host(session, loaders));
      await tester.pump();
      await tester.pump();
      final flow = session.flow!;
      expect(flow.phase, TutorialPhase.dialogue);
      expect(flow.scene!.lines[0].expression, PlanaExpression.neutral);
      expect(find.byKey(PlanaDialogueOverlay.figureKey), findsOneWidget);
      expect(find.byKey(TutorialPlanaFigureView.playerKey), findsOneWidget);
      final player = tester.widget<PlanaPlayer>(
        find.byKey(TutorialPlanaFigureView.playerKey),
      );
      final playback = player.playback;
      expect(playback.clip.name, 'hold:00');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      final before = playback.frames;
      expect(before, greaterThan(0));

      // 줄 1(곤란) — 클립만 바뀌고 흐른 양은 이어진다(0으로 돌아가지 않음).
      expect(flow.scene!.lines[1].expression, PlanaExpression.troubled);
      flow.advanceLine();
      await tester.pump();
      expect(playback.clip.name, 'hold:01');
      expect(playback.frames, greaterThanOrEqualTo(before));
      expect(
        identical(
          tester
              .widget<PlanaPlayer>(
                find.byKey(TutorialPlanaFigureView.playerKey),
              )
              .playback,
          playback,
        ),
        isTrue,
      );
      // 줄 2(기본)로 돌아오면 hold:00 — 여전히 같은 playback.
      flow.advanceLine();
      await tester.pump();
      expect(playback.clip.name, 'hold:00');
      expect(playback.frames, greaterThanOrEqualTo(before));

      // 그만두기 → 확인 → 그만둘 때 장면 → 끝: 그림 정리.
      final texture = loaders.image;
      flow.requestQuit();
      await tester.pump();
      flow.confirmQuit();
      await tester.pump();
      expect(flow.phase, TutorialPhase.quitDialogue);
      var guard = 0;
      while (session.flow != null &&
          session.flow!.phase == TutorialPhase.quitDialogue &&
          guard++ < 20) {
        session.flow!.advanceLine();
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.pump(_hold);
      await tester.pump(_hold);
      expect(find.byKey(TutorialPlanaFigureView.playerKey), findsNothing);
      expect(texture.debugDisposed, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('움직임 줄이기면 정지 프레임(Ticker 0), 덧그림이 내려가면 이미지 정리', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final (session, _) = await start(
        tester,
        _status('ready'),
        reduceMotion: true,
      );
      await tester.pumpWidget(host(session, loaders));
      await tester.pump();
      await tester.pump();
      final playback = tester
          .widget<PlanaPlayer>(find.byKey(TutorialPlanaFigureView.playerKey))
          .playback;
      await tester.pump(const Duration(seconds: 1));
      expect(playback.frames, 0);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(loaders.image.debugDisposed, isTrue);
    });

    testWidgets('missing · 읽는 중이면 대사 띠만(그림 자리 0)', (tester) async {
      final loaders = _Loaders(await _image(tester));
      final (session, _) = await start(tester, _status('missing'));
      await tester.pumpWidget(host(session, loaders));
      await tester.pump();
      await tester.pump();
      expect(session.flow!.phase, TutorialPhase.dialogue);
      expect(find.byKey(PlanaDialogueOverlay.bandKey), findsOneWidget);
      expect(find.byKey(PlanaDialogueOverlay.figureKey), findsNothing);
      expect(loaders.models, 0);
      await tester.pumpWidget(const SizedBox());

      // 읽는 중: 텍스처를 기다리는 동안 그림 0, 오면 나타난다.
      final loading = _Loaders(await _image(tester));
      loading.textureGate = Completer<ui.Image>();
      final (second, _) = await start(tester, _status('ready'));
      await tester.pumpWidget(host(second, loading));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(PlanaDialogueOverlay.bandKey), findsOneWidget);
      expect(find.byKey(PlanaDialogueOverlay.figureKey), findsNothing);
      loading.textureGate!.complete(loading.image);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(TutorialPlanaFigureView.playerKey), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(loading.image.debugDisposed, isTrue);
    });
  });
}
