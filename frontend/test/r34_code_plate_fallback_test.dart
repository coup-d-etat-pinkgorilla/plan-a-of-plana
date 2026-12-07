// R-34(CF 몫): 정사각 배경 7장을 사용자 PC에서 만든 그림 세대에서 읽는다.
// - 세대 manifest는 이 7개 키(지금 앱 키 그대로)만 네 묶음 꼴 밖에서 받는다.
// - 성공 행이 있으면 만든 그림을 쓴다. 행이 없거나 실패 행이면 코드 판이다.
// - 행은 있는데 파일이 행과 맞지 않거나 디코드에 실패하면 회색 자리 표시가 아니라 코드 판이다(다른 게임 그림은 자리 표시).
// - 개발용 사본 출처는 이 키를 주지 않는다.
// 그림 · manifest는 모두 합성이다(게임 그림 아님).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/game_art_sources.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/services/ui_asset_generation.dart';
import 'package:ba_planner_v7/ui/kit/code_plate.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 합성 단색 PNG(96×24).
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAGAAAAAYCAIAAACKi2/DAAAAOklEQVR42u3QAQ0AAAgDoAc1hEEMbQMDODYSkOrhEAWCBAkSJEiQIEEIEiRIkCBBggQhSJAgQYIEfbAlCxi1wlD3ZgAAAABJRU5ErkJggg==',
);

/// PNG 서명은 맞지만 디코드할 수 없는 바이트.
final _broken = [
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  ...List.filled(40, 7),
];

const _square = 'assets/item_backgrounds/square_purple.png';
const _portrait = 'assets/student_portraits/mika.png';

/// manifest 원본 바이트(행: 키 → 파일 바이트, null이면 실패 행).
List<int> _manifestBytes(Map<String, List<int>?> rows) => utf8.encode(
  jsonEncode({
    'version': 1,
    'catalog_sha256': 'a' * 64,
    'bundle_revision': 'r34-test',
    'recipe_sha256': 'b' * 64,
    'entries': {
      for (final MapEntry(:key, :value) in rows.entries)
        key: value == null
            ? {'status': 'failed', 'reason': 'integrity_failed'}
            : {
                'status': 'available',
                'sha256': sha256Hex(value),
                'bytes': value.length,
              },
    },
  }),
);

AssetUiManifest _manifest(Map<String, List<int>?> rows) {
  final bytes = _manifestBytes(rows);
  return AssetUiManifest.parse(bytes, generationSha256: sha256Hex(bytes));
}

/// 세대 폴더에 [files]를 쓰고 앱 루트와 같은 사슬(세대 → 번들)을 만든다.
GameArtSource _source(
  Directory root,
  AssetUiManifest manifest,
  Map<String, List<int>> files,
) {
  for (final MapEntry(:key, :value) in files.entries) {
    File('${root.path}/${uiAssetRelativePath(manifest.generationSha256, key)}')
      ..createSync(recursive: true)
      ..writeAsBytesSync(value);
  }
  return ChainedGameArtSource([
    GeneratedGameArtSource(userRoot: root.path, manifest: manifest),
    GameArtScope.fallback,
  ]);
}

Future<void> _pumpImage(
  WidgetTester tester,
  GameArtSource source,
  String key,
) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GameArtScope(
          source: source,
          child: Center(
            child: GameImage(key, width: 126, height: 102, label: '미카'),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  });
  await tester.pump();
}

/// 지금 그려진 [Image] 중 [T] 그림을 쓰는 것.
Finder _imageOf<T>() =>
    find.byWidgetPredicate((widget) => widget is Image && widget.image is T);

/// 만든 그림이 실제로 그려졌는가(오류 없이 프레임을 받았는가).
bool _painted(WidgetTester tester) {
  final raw = find.descendant(
    of: _imageOf<VerifiedGameArtFileImage>(),
    matching: find.byType(RawImage),
  );
  return (tester.widget<RawImage>(raw.first)).image != null;
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('r34_plate_'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('세대 manifest', () {
    test('판 키(8개, R-69 분홍 판 포함)는 코드 판 키와 같고 manifest 행으로 받는다', () {
      expect(uiAssetPlateKeys, codePlateKeys.keys.toSet());
      final manifest = _manifest({
        for (final key in uiAssetPlateKeys) key: _png,
        _portrait: null,
      });
      expect(manifest.entries.keys.toSet(), {...uiAssetPlateKeys, _portrait});
      expect(manifest.availableCount, 8);
    });

    test('같은 폴더의 다른 키는 여전히 거부', () {
      for (final key in [
        'assets/item_backgrounds/square_red.png',
        'assets/student_bond_backgrounds/square.png',
        'assets/studio_features/plan_a_title.png',
        'assets/item_backgrounds/Square.png',
      ]) {
        expect(
          () => _manifest({key: _png}),
          throwsFormatException,
          reason: key,
        );
      }
    });
  });

  group('GameImage', () {
    testWidgets('성공 행 + 맞는 파일 → 만든 그림을 쓴다', (tester) async {
      final manifest = _manifest({_square: _png});
      await _pumpImage(
        tester,
        _source(root, manifest, {_square: _png}),
        _square,
      );
      expect(_imageOf<VerifiedGameArtFileImage>(), findsOneWidget);
      expect(_painted(tester), isTrue);
      expect(_imageOf<CodePlateImage>(), findsNothing);
      expect(find.byType(GameImagePlaceholder), findsNothing);
    });

    testWidgets('행이 없거나 실패 행 → 코드 판', (tester) async {
      for (final manifest in [
        _manifest({_portrait: _png}),
        _manifest({_square: null}),
      ]) {
        await _pumpImage(tester, _source(root, manifest, const {}), _square);
        expect(_imageOf<VerifiedGameArtFileImage>(), findsNothing);
        final plate = tester.widget<Image>(_imageOf<CodePlateImage>());
        expect((plate.image as CodePlateImage).key, _square);
        expect(find.byType(GameImagePlaceholder), findsNothing);
      }
    });

    testWidgets('파일이 행과 다르거나 디코드에 실패하면 회색 자리 표시가 아니라 코드 판', (tester) async {
      final cases = <String, (List<int>, List<int>)>{
        // (manifest 행의 바이트, 실제 파일)
        '바이트 다름': (_png, [..._png.take(_png.length - 1), 0]),
        '길이 다름': (_png, [..._png, 0]),
        '디코드 실패': (_broken, _broken),
      };
      for (final MapEntry(key: name, value: (row, file)) in cases.entries) {
        final manifest = _manifest({_square: row});
        await _pumpImage(
          tester,
          _source(root, manifest, {_square: file}),
          _square,
        );
        expect(_imageOf<CodePlateImage>(), findsOneWidget, reason: name);
        expect(
          (tester.widget<Image>(_imageOf<CodePlateImage>()).image
                  as CodePlateImage)
              .tone,
          CodePlateTone.purple,
          reason: name,
        );
        expect(find.byType(GameImagePlaceholder), findsNothing, reason: name);
        expect(tester.takeException(), isNull, reason: name);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('다른 게임 그림은 실패하면 그대로 회색 자리 표시', (tester) async {
      final manifest = _manifest({_portrait: _png});
      await _pumpImage(
        tester,
        _source(root, manifest, {_portrait: _broken}),
        _portrait,
      );
      expect(find.byType(GameImagePlaceholder), findsOneWidget);
      expect(_imageOf<CodePlateImage>(), findsNothing);
    });
  });

  test('개발용 사본 출처는 판 키를 주지 않는다(파일이 있어도)', () {
    for (final key in uiAssetPlateKeys) {
      File('${root.path}/$key')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_png);
      expect(
        DirectoryGameArtSource(root.path).resolve(key),
        isNull,
        reason: key,
      );
    }
    // 같은 사본 폴더의 게임 그림은 준다(대조).
    File('${root.path}/$_portrait')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_png);
    expect(
      DirectoryGameArtSource(root.path).resolve(_portrait),
      isA<FileImage>(),
    );
  });
}
