// AS1: I6 엘리그마 아이콘 반입(XB 패킷 2026-11-02, 바이트 그대로) · S9 학생 그리드 선명도(안 C 장치 픽셀 맞춤 +
// 확대 / 축소 품질 분기, 안 B 그릴 물리 크기 맞춤 디코드 — 원본을 먼저 그리고 맞춤 그림으로 바꾼다) · 튜토리얼 7-2c 대사.
// 가짜 시간만 쓴다(그림 디코드는 `runAsync` 안 완료 대기, 시간 대기 0).
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:ba_planner_v7/ui/models/planning_resource_assets.dart';
import 'package:ba_planner_v7/ui/pages/inventory_page.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/widgets/asset_image_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/synthetic_game_art.dart';

const _packetSha =
    'cfeae75167f4d9523271010dd0979daca510b01f5b5b52e9ad5463361e6a22d1';
const _eligmaPath = 'assets/item_icons/currency/Item_Icon_SecretStone.png';
const _portrait = 'assets/student_portraits/aru.png';

/// R-13 2단계 ④: 게임 그림은 저장소에 없다 — 개발용 사본 폴더가 있을 때만 XB 패킷 바이트를 대조한다.
final _devArt = Platform.environment['BA_PLANNER_DEV_ART_DIR'];

/// 초상 원본 크기(실제 252×204 — S9 맞춤 디코드가 기대는 크기, 시험은 같은 크기의 합성 그림).
const _portraitSize = Size(252, 204);
const _profileId = '000000000000000000000001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('I6 eligma icon', () {
    test(
      'the dev copy file is the XB packet bytes',
      () {
        final bytes = File('$_devArt/$_eligmaPath').readAsBytesSync();
        expect(bytes.length, 39420);
        expect(_sha256Hex(bytes), _packetSha);
      },
      skip: _devArt == null || !File('$_devArt/$_eligmaPath').existsSync()
          ? '개발용 사본(BA_PLANNER_DEV_ART_DIR)이 없다'
          : false,
    );

    test('R-13: the icon is not bundled (user PC generation only)', () async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      expect(manifest.listAssets(), isNot(contains(_eligmaPath)));
      expect(File(_eligmaPath).existsSync(), isFalse);
    });

    test('the shared resolver maps only the exact eligma id', () {
      expect(GameAssets.eligmaIcon, _eligmaPath);
      expect(
        planningResourceIconAsset(
          category: 'eligma',
          itemId: 'Item_Icon_SecretStone',
        ),
        _eligmaPath,
      );
      expect(
        planningResourceIconAsset(
          category: 'currencies',
          itemId: 'Item_Icon_SecretStone',
        ),
        _eligmaPath,
      );
      // 엘레프 키는 엘레프 경로 그대로, 엘리그마 분류여도 엘레프 id는 엘리그마가 아니다.
      expect(
        planningResourceIconAsset(
          category: 'student_eleph',
          itemId: 'Item_Icon_SecretStone_ayane',
        ),
        'assets/student_elephs/Item_Icon_SecretStone_ayane.png',
      );
      expect(
        planningResourceIconAsset(
          category: 'eligma',
          itemId: 'Item_Icon_SecretStone_ayane',
        ),
        isNull,
      );
      expect(planningResourceIconAsset(category: 'eligma'), isNull);
      expect(
        planningResourceIconAsset(category: 'credits'),
        GameAssets.creditIcon,
      );
    });

    testWidgets('the inventory currency card shows the eligma image', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(2560, 1392));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService(
        repositoryStates: {
          _profileId: {
            'profile_id': _profileId,
            'revision': 0,
            'students': <dynamic>[],
            'inventory': {
              'version': 1,
              'entries': [
                {
                  'key': 'credits',
                  'item_id': null,
                  'quantity': '1000',
                  'name': '크레딧',
                },
                {
                  'key': 'Item_Icon_SecretStone',
                  'item_id': 'Item_Icon_SecretStone',
                  'quantity': '1240',
                },
              ],
            },
            'goals': {'version': 1, 'goals': <dynamic>[]},
          },
        },
      );
      await tester.pumpWidget(withSyntheticGameArt(_inventory(service)));
      await tester.pumpAndSettle();
      Iterable<String> assetsIn(String key) => tester
          .widgetList<Image>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(Image),
            ),
          )
          .map((image) => gameArtKeyOf(image.image))
          .whereType<String>();
      expect(
        assetsIn('inventory-currency-Item_Icon_SecretStone'),
        contains(_eligmaPath),
      );
      expect(
        assetsIn('inventory-currency-credits'),
        contains(GameAssets.creditIcon),
      );
    });
  });

  group('S9 pixel snapping', () {
    test('snapped rects land on whole device pixels at 1, 1.25 and 1.5', () {
      const rects = [
        Rect.fromLTWH(10.3, 7.71, 196.74, 159.27),
        Rect.fromLTWH(0.49, 0.51, 57.82, 46.81),
        Rect.fromLTWH(-3.33, 120.125, 133.55, 108.11),
      ];
      for (final scale in const [1.0, 1.25, 1.5]) {
        final toDevice = Matrix4.translationValues(13.37, 7.91, 0)
          ..multiply(Matrix4.diagonal3Values(scale, scale, 1));
        for (final rect in rects) {
          final snapped = assetImageGridSnapRect(rect, toDevice);
          final topLeft = MatrixUtils.transformPoint(toDevice, snapped.topLeft);
          final width = snapped.width * scale;
          final height = snapped.height * scale;
          for (final value in [topLeft.dx, topLeft.dy, width, height]) {
            expect(
              (value - value.roundToDouble()).abs(),
              lessThan(1e-6),
              reason: 'scale $scale rect $rect value $value',
            );
          }
          // 움직임은 반 장치 픽셀 안, 크기 변화는 한 장치 픽셀 안.
          expect(
            (snapped.left - rect.left).abs() * scale,
            lessThanOrEqualTo(0.5 + 1e-9),
          );
          expect(
            (snapped.top - rect.top).abs() * scale,
            lessThanOrEqualTo(0.5 + 1e-9),
          );
          expect((width - rect.width * scale).abs(), lessThanOrEqualTo(0.5));
        }
      }
    });

    test('same-size cells snap to the same pixel size', () {
      final toDevice = Matrix4.translationValues(0.4, 0, 0)
        ..multiply(Matrix4.diagonal3Values(1.25, 1.25, 1));
      final widths = [
        for (var column = 0; column < 7; column++)
          assetImageGridSnapRect(
                Rect.fromLTWH(column * 206.87, 0, 196.74, 159.27),
                toDevice,
              ).width *
              1.25,
      ];
      for (final width in widths) {
        expect(width, moreOrLessEquals(246, epsilon: 1e-6));
      }
    });

    test('rotated or skewed transforms are left as they are', () {
      const rect = Rect.fromLTWH(10.3, 7.71, 96.2, 77.9);
      expect(assetImageGridSnapRect(rect, Matrix4.rotationZ(0.2)), rect);
      expect(assetImageGridSnapRect(rect, Matrix4.skewX(0.17)), rect);
    });

    test('enlarging uses high quality, reducing uses mipmapped medium', () {
      expect(assetImageGridFilterQuality(1.12), FilterQuality.high);
      expect(assetImageGridFilterQuality(1.68), FilterQuality.high);
      expect(assetImageGridFilterQuality(1.0), FilterQuality.medium);
      expect(assetImageGridFilterQuality(0.78), FilterQuality.medium);
      expect(assetImageGridFilterQuality(0.2), FilterQuality.medium);
    });
  });

  group('S9 fitted decode', () {
    test(
      'decode widths round up to 16 px steps and never pass the original',
      () {
        expect(assetImageGridDecodeStep, 16);
        expect(assetImageGridDecodeWidth(196.74, 252), 208);
        expect(assetImageGridDecodeWidth(193.0, 252), 208);
        expect(assetImageGridDecodeWidth(57.82, 252), 64);
        expect(assetImageGridDecodeWidth(240, 252), 240);
        // 원본 이상이면 원본(확대 디코드 0).
        expect(assetImageGridDecodeWidth(241, 252), isNull);
        expect(assetImageGridDecodeWidth(282.77, 252), isNull);
        expect(assetImageGridDecodeWidth(0, 252), isNull);
        expect(assetImageGridDecodeWidth(double.nan, 252), isNull);
        for (var width = 1.0; width < 260; width += 0.75) {
          final decode = assetImageGridDecodeWidth(width, 252);
          if (decode == null) continue;
          expect(decode % 16, 0);
          expect(decode, lessThan(252));
          expect(decode, greaterThanOrEqualTo(width));
        }
      },
    );

    test('the same step gives the same cache key', () async {
      Future<Object> key(int width) => assetImageGridFittedProvider(
        const AssetImage(_portrait),
        width,
      ).obtainKey(ImageConfiguration.empty);
      expect(await key(208), await key(208));
      expect(
        await key(assetImageGridDecodeWidth(193.2, 252)!),
        await key(assetImageGridDecodeWidth(207.9, 252)!),
      );
      expect(await key(208), isNot(await key(224)));
      expect(
        await key(208),
        isNot(
          await const AssetImage(_portrait).obtainKey(ImageConfiguration.empty),
        ),
      );
    });

    testWidgets(
      'a reduced grid asks for one fitted decode at its device width',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.5;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_grid(width: 100, height: 81));
        final element = tester.element(find.byType(AssetImageGrid));
        await tester.runAsync(
          () => precacheImage(
            SyntheticGameArtImage(_portrait, _portraitSize),
            element,
          ),
        );
        final providers = await _fittedProviders(tester, element);
        // 100 논리 px × 1.5 = 150 장치 px → 160 단계.
        expect(providers, hasLength(1));
        final fitted = providers.single as ResizeImage;
        expect(fitted.width, 160);
        expect(fitted.height, isNull);
        await tester.runAsync(() => precacheImage(fitted, element));
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull);
        // 같은 크기로 다시 그려도 새 디코드를 청하지 않는다.
        await tester.pumpWidget(_grid(width: 100, height: 81));
        await tester.pump();
        expect(assetImageGridFittedProvidersOf(element).single, same(fitted));
      },
    );

    testWidgets('a grid drawn larger than the original keeps the original', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.5;
      addTearDown(tester.view.reset);
      // 200 논리 px × 1.5 = 300 장치 px > 원본 252.
      await tester.pumpWidget(_grid(width: 200, height: 162));
      final element = tester.element(find.byType(AssetImageGrid));
      await tester.runAsync(
        () => precacheImage(
          SyntheticGameArtImage(_portrait, _portraitSize),
          element,
        ),
      );
      final providers = await _fittedProviders(tester, element);
      expect(providers, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  test('7-2c asks for the + button and keeps its highlight', () {
    final step = tutorialSteps['7-2c']!;
    expect(step.title, '+ 버튼을 눌러 2단계를 만들고, 스킬을 M/M/7/7로 맞춰 주십시오.');
    expect(step.highlightKey, TutorialTargets.planMakiAddStage);
  });
}

Widget _inventory(AppService service) => MaterialApp(
  home: Scaffold(
    body: InventoryPage(service: service, onOpenPlan: () {}, onOpenScan: () {}),
  ),
);

/// 같은 출처 한 개(다시 그려도 출처가 바뀌지 않아야 맞춤 디코드를 다시 청하지 않는다).
const _gridArt = ChainedGameArtSource([
  SyntheticGameArtSource(sizes: {_portrait: _portraitSize}),
  GameArtScope.fallback,
]);

Widget _grid({required double width, required double height}) =>
    GameArtScope(source: _gridArt, child: _gridApp(width, height));

Widget _gridApp(double width, double height) => MaterialApp(
  home: Align(
    alignment: Alignment.topLeft,
    child: Padding(
      padding: const EdgeInsets.only(left: 10.3, top: 7.7),
      child: SizedBox(
        width: width,
        height: height,
        child: const AssetImageGrid(
          items: [AssetImageGridItem(asset: _portrait, column: 0, row: 0)],
        ),
      ),
    ),
  ),
);

/// 원본이 들어와 한 번 그린 뒤(프레임 뒤에 맞춤 디코드를 청한다) 청한 맞춤 그림들.
Future<List<ImageProvider<Object>>> _fittedProviders(
  WidgetTester tester,
  Element element,
) async {
  for (var frame = 0; frame < 4; frame++) {
    await tester.pump();
  }
  return assetImageGridFittedProvidersOf(element);
}

/// SHA-256(FIPS 180-4) 16진수. 시험 의존성을 늘리지 않으려고 여기에 둔다.
String _sha256Hex(Uint8List message) {
  const k = <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];
  final h = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;
  final bitLength = message.length * 8;
  final padded = BytesBuilder()
    ..add(message)
    ..addByte(0x80);
  while ((padded.length + 8) % 64 != 0) {
    padded.addByte(0);
  }
  final lengthBytes = ByteData(8)..setUint64(0, bitLength);
  padded.add(lengthBytes.buffer.asUint8List());
  final data = ByteData.sublistView(padded.toBytes());
  final w = List<int>.filled(64, 0);
  for (var chunk = 0; chunk < data.lengthInBytes; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = data.getUint32(chunk + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3];
    var e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }
  return h.map((word) => word.toRadixString(16).padLeft(8, '0')).join();
}
