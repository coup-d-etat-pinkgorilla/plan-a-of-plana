// R-BUNDLE-15(사용자 결정 2026-11-24 20:40 · CM 20:42):
// - 정사각 배경 7장은 코드로 그린 판이다(파일 없음, 키 · 크기 그대로).
// - 번들 그림은 홈 메뉴 7장 + 앱 로고 1장, 모두 8개 파일뿐이다(포장 허용 목록).
// - 홈 메뉴 그림 파일이 없어도 홈 화면은 깨지지 않는다(그 칸만 빈 그림 표시).
import 'dart:async';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/kit/code_plate.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 포장 허용 목록(CM 20:42): 번들에 남는 그림 파일 8개.
const _bundledImages = {
  'assets/home_menu/inventory.png',
  'assets/home_menu/plan.png',
  'assets/home_menu/pvp.png',
  'assets/home_menu/scan.png',
  'assets/home_menu/shittim.png',
  'assets/home_menu/statistics.png',
  'assets/home_menu/students.png',
  'assets/studio_features/plan_a_title.png',
};

/// 홈 메뉴 그림만 없는 파일로 돌리는 출처(파일을 지웠을 때와 같다).
class _MissingHomeMenu extends GameArtSource {
  const _MissingHomeMenu();

  @override
  ImageProvider? resolve(String key) => key.startsWith('assets/home_menu/')
      ? const GameArtAssetImage('assets/home_menu/__missing__.png')
      : GameArtScope.fallback.resolve(key);
}

void main() {
  test('the eight square backgrounds are code plates, not files', () {
    // R-69: 애용품 분홍 판이 더해져 8이다.
    expect(codePlateKeys, hasLength(8));
    for (final key in codePlateKeys.keys) {
      expect(gameArtKindOf(key), GameArtKind.codePlate, reason: key);
      expect(File(key).existsSync(), isFalse, reason: key);
      final image = GameArtScope.fallback.resolve(key);
      expect(image, isA<CodePlateImage>(), reason: key);
      expect((image! as CodePlateImage).key, key);
    }
    for (final key in _bundledImages) {
      expect(gameArtKindOf(key), GameArtKind.sourceCheck, reason: key);
    }
  });

  test('only the eight allowed images stay in the bundle', () {
    final images = Directory('assets')
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path.replaceAll(r'\', '/'))
        .where((path) => RegExp(r'\.(png|jpe?g|webp|gif|bmp)$').hasMatch(path))
        .toSet();
    expect(images, _bundledImages);
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('assets/item_backgrounds/')));
    expect(pubspec, isNot(contains('assets/student_bond_backgrounds/')));
  });

  testWidgets('a code plate renders at the old 252x204 size', (tester) async {
    late ImageInfo info;
    await tester.runAsync(() async {
      final stream = const CodePlateImage(
        CodePlateTone.purple,
      ).resolve(ImageConfiguration.empty);
      final done = Completer<ImageInfo>();
      stream.addListener(
        ImageStreamListener((value, _) => done.complete(value)),
      );
      info = await done.future;
    });
    expect((info.image.width, info.image.height), (252, 204));
    expect(
      const CodePlateImage(CodePlateTone.purple, key: 'a'),
      const CodePlateImage(CodePlateTone.purple, key: 'b'),
    );
  });

  testWidgets('home still works when the home menu images are missing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = MockAppService();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      BAPlannerApp(service: service, gameArtSource: const _MissingHomeMenu()),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.broken_image_outlined), findsWidgets);
  });
}
