// R-41 F10(CF 몫): 학생 애장품 칸을 게임 아이콘으로 그린다.
// - 키는 XB 제안 `assets/equipment_icons/favorite_<student_id>.png`(T1 · T2 같은 그림)이고 첫 실행 그림 키 규칙에 맞는다.
// - 그림이 출처에 있으면 장비 칸과 같은 짜임(위 T 글자, 가운데 배경 판 + 아이콘)이다.
// - 그림이 없거나 읽기에 실패하면, 잠김 · '-' · 빈 값이면 예전 글자 칸 그대로다(golden 출처에는 이 키가 없다).
// - 학생 상세(`StudentStatusIndicators` container-6)와 계획 요소 상세(`PlanElementBuilder`) 두 호출부를 본다.
// 그림은 모두 합성이다(게임 그림 아님).
import 'dart:convert';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/services/ui_asset_generation.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/widgets/plan_element_builder.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/synthetic_game_art.dart';

const _favoriteKeyPrefix = 'assets/equipment_icons/favorite_';

/// 애장품 그림만 빼고 나머지 게임 그림은 합성으로 준다(애장품 그림이 "없는" 사용자 설치본).
class _WithoutFavoriteArt extends GameArtSource {
  const _WithoutFavoriteArt();

  @override
  ImageProvider? resolve(String key) => key.startsWith(_favoriteKeyPrefix)
      ? null
      : syntheticGameArt.resolve(key);
}

/// 읽기에 실패하는 그림(출처는 키를 주지만 디코드 · 읽기가 실패한 경우).
class _FailingImage extends ImageProvider<_FailingImage> {
  _FailingImage();

  @override
  Future<_FailingImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _FailingImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    Future<ImageInfo>.error(StateError('favorite icon unreadable')),
  );
}

/// 애장품 키에는 읽기에 실패하는 그림을, 나머지는 합성 그림을 준다.
class _FailingFavoriteArt extends GameArtSource {
  _FailingFavoriteArt();

  final failing = _FailingImage();

  @override
  ImageProvider? resolve(String key) => key.startsWith(_favoriteKeyPrefix)
      ? failing
      : syntheticGameArt.resolve(key);
}

StudentCatalogEntry _student({bool hasFavoriteItem = true}) =>
    StudentCatalogEntry(
      studentId: 'aru',
      displayName: '아루',
      templateName: 'aru.png',
      group: '아루',
      variant: null,
      school: 'Gehenna',
      rarity: '3',
      attackType: 'Explosive',
      defenseType: 'Light',
      combatClass: 'striker',
      role: 'dealer',
      position: 'back',
      equipmentSlot1: 'Hat',
      equipmentSlot2: 'Hairpin',
      equipmentSlot3: 'Watch',
      hasFavoriteItem: hasFavoriteItem,
      searchTags: const [],
      krSearchTags: const [],
    );

Map<String, dynamic> _values(String? equip4) => {
  'level': 90,
  'bond_rank': 30,
  'student_star': 5,
  'weapon_state': 'weapon_equipped',
  'weapon_star': 1,
  'weapon_level': 30,
  'ex_skill': 3,
  'skill1': 4,
  'skill2': 4,
  'skill3': 4,
  'equip1': 'T7',
  'equip2': 'T6',
  'equip3': 'T5',
  'equip4': equip4,
  'equip1_level': 70,
  'equip2_level': 63,
  'equip3_level': 55,
};

/// 학생 상세의 상태 표시(container-6 = 장비 · 애장품)를 [source] 아래에 그린다. [source]가 null이면 출처 없음(번들 출처).
Future<void> _pumpDetail(
  WidgetTester tester, {
  GameArtSource? source,
  StudentCatalogEntry? student,
  String? equip4 = 'T2',
}) async {
  await tester.binding.setSurfaceSize(const Size(1100, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  const canvas = Size(760, 640);
  final content = MaterialApp(
    theme: BAPlannerTheme.dark(),
    home: Scaffold(
      body: Center(
        child: SizedBox.fromSize(
          size: canvas,
          child: StudentStatusIndicators(
            canvasSize: canvas,
            student: student ?? _student(),
            values: _values(equip4),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    source == null ? content : GameArtScope(source: source, child: content),
  );
  await tester.pump();
}

Finder _key(String key) => find.byKey(ValueKey(key));

String? _favoriteText(WidgetTester tester) =>
    tester.widget<Text>(_key('student-detail-favorite-value')).data;

/// 애장품 칸의 그림 위젯이 읽는 그림 키.
String? _favoriteImageKey(WidgetTester tester) => gameArtKeyOf(
  tester.widget<Image>(_key('student-detail-favorite-image')).image,
);

/// 애장품 칸의 '애장품' 글자(글자 칸은 머리글, 아이콘 짜임은 아래 이름 줄).
final _favoriteHeader = find.descendant(
  of: find.byType(StudentEquipmentStatus),
  matching: find.text('애장품'),
);

/// 예전 글자 칸(머리글 '애장품' + 큰 글자 또는 자물쇠)이 그려졌고 아이콘 짜임은 없다.
void _expectTextSlot() {
  expect(_favoriteHeader, findsOneWidget);
  expect(_key('student-detail-favorite-icon-slot'), findsNothing);
  expect(_key('student-detail-favorite-icon'), findsNothing);
}

PlanningStudentSeed _planSeed() => PlanningStudentSeed(
  handoffId: 'handoff-f10',
  studentId: 'hoshino',
  metadata: const {
    'student_id': 'hoshino',
    'display_name': '호시노',
    'rarity': '3',
    'school': 'Abydos',
    'equipment_slot_1': 'Shoes',
    'equipment_slot_2': 'Bag',
    'equipment_slot_3': 'Charm',
    'has_favorite_item': 'yes',
  },
  currentValues: const {
    'level': 90,
    'bond_rank': 20,
    'student_star': 5,
    'weapon_level': 0,
    'weapon_star': 0,
    'ex_skill': 1,
    'skill1': 1,
    'skill2': 1,
    'skill3': 1,
    'equip1': 'T1',
    'equip2': 'T1',
    'equip3': 'T1',
    'equip4': 'T2',
    'equip1_level': 1,
    'equip2_level': 1,
    'equip3_level': 1,
    'stat_hp': 0,
    'stat_atk': 0,
    'stat_heal': 0,
  },
);

Future<void> _pumpPlan(WidgetTester tester, {GameArtSource? source}) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final content = MaterialApp(
    theme: BAPlannerTheme.dark(),
    home: Scaffold(
      body: PlanElementBuilder(
        seed: _planSeed(),
        unassignedItems: const [],
        hasPlanElements: false,
        initialStages: const [],
        onConfirm: (_) {},
        onRenameUnassigned: (_, _) {},
        onDeleteUnassigned: (_) {},
        onExitToPlan: () {},
        onOpenPhaseEditor: () {},
      ),
    ),
  );
  await tester.pumpWidget(
    source == null ? content : GameArtScope(source: source, child: content),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('키', () {
    test('XB 제안 키이고 게임 그림 폴더 · 첫 실행 그림 키 규칙에 맞는다', () {
      final key = GameAssets.favoriteItemIcon('aru');
      expect(key, 'assets/equipment_icons/favorite_aru.png');
      expect(gameArtKindOf(key), GameArtKind.gameArt);
      // 번들 출처(배포본 · golden)는 이 키를 주지 않는다 → 글자 칸.
      expect(GameArtScope.fallback.resolve(key), isNull);
      // 첫 실행 세대 manifest가 이 키를 행으로 받는다(키 규칙은 바꾸지 않았다).
      final bytes = utf8.encode(
        jsonEncode({
          'version': 1,
          'catalog_sha256': 'a' * 64,
          'bundle_revision': 'r41-f10-test',
          'recipe_sha256': 'b' * 64,
          'entries': {
            key: {'status': 'available', 'sha256': 'c' * 64, 'bytes': 10},
          },
        }),
      );
      final manifest = AssetUiManifest.parse(
        bytes,
        generationSha256: sha256Hex(bytes),
      );
      expect(manifest.entries.keys, [key]);
    });
  });

  group('학생 상세', () {
    testWidgets('그림이 있으면 T 글자 + 가운데 아이콘(장비 칸 짜임)', (tester) async {
      await _pumpDetail(tester, source: syntheticGameArt);

      expect(_key('student-detail-favorite-icon-slot'), findsOneWidget);
      expect(_key('student-detail-favorite-icon'), findsOneWidget);
      expect(_favoriteImageKey(tester), GameAssets.favoriteItemIcon('aru'));
      expect(_favoriteText(tester), 'T2');
      expect(_key('student-detail-favorite-locked'), findsNothing);
      // 아이콘 짜임은 위에 T 글자, 아래(장비 칸의 레벨 줄 자리)에 '애장품' 이름이 선다.
      expect(_key('student-detail-favorite-icon-label'), findsOneWidget);
      expect(_favoriteHeader, findsOneWidget);
      // 아이콘 칸은 장비 칸과 같은 크기다.
      final equipmentIcon = tester.getSize(
        find
            .descendant(
              of: _key('student-detail-equipment-0'),
              matching: find.byType(FractionallySizedBox),
            )
            .first,
      );
      expect(
        tester.getSize(_key('student-detail-favorite-icon')),
        equipmentIcon,
      );
    });

    testWidgets('그림이 없으면 예전 글자 칸 그대로', (tester) async {
      for (final source in <GameArtSource?>[null, const _WithoutFavoriteArt()]) {
        await _pumpDetail(tester, source: source);

        _expectTextSlot();
        expect(_key('student-detail-favorite-image'), findsNothing);
        expect(_favoriteText(tester), 'T2');
        expect(_key('student-detail-favorite-locked'), findsNothing);
      }
    });

    testWidgets('잠김이면 자물쇠, 아이콘 없음', (tester) async {
      for (final locked in const ['love_locked', 'level_locked', 'locked']) {
        await _pumpDetail(tester, source: syntheticGameArt, equip4: locked);

        _expectTextSlot();
        expect(_key('student-detail-favorite-image'), findsNothing);
        expect(_key('student-detail-favorite-locked'), findsOneWidget);
        expect(_key('student-detail-favorite-value'), findsNothing);
      }
    });

    testWidgets("애장품이 없는 학생 · 빈 상태는 '-', 아이콘 없음", (tester) async {
      // 데이터상 애장품이 없는 학생: 키를 넘기지 않고 값은 '-'.
      await _pumpDetail(
        tester,
        source: syntheticGameArt,
        student: _student(hasFavoriteItem: false),
      );
      _expectTextSlot();
      expect(_key('student-detail-favorite-image'), findsNothing);
      expect(_favoriteText(tester), '-');
      final status = tester.widget<StudentEquipmentStatus>(
        find.byType(StudentEquipmentStatus),
      );
      expect(status.favoriteItemAssetPath, isNull);

      // 애장품은 있지만 아직 없음('-') · 알 수 없음('')이면 키가 있어도 아이콘을 그리지 않는다.
      for (final (equip4, text) in const [
        (null, '-'),
        ('none', '-'),
        ('mystery', ''),
      ]) {
        await _pumpDetail(tester, source: syntheticGameArt, equip4: equip4);
        _expectTextSlot();
        expect(_key('student-detail-favorite-image'), findsNothing);
        expect(_favoriteText(tester), text);
      }
    });

    testWidgets('읽기에 실패하면 글자 칸으로 돌아간다', (tester) async {
      await _pumpDetail(tester, source: _FailingFavoriteArt());
      await tester.pump();

      _expectTextSlot();
      expect(_favoriteText(tester), 'T2');
      expect(_key('student-detail-favorite-locked'), findsNothing);
    });
  });

  group('계획 요소 상세', () {
    testWidgets('seed의 학생 id로 키를 넘기고 그림이 있으면 아이콘', (tester) async {
      await _pumpPlan(tester, source: syntheticGameArt);

      final status = tester.widget<StudentEquipmentStatus>(
        find.byType(StudentEquipmentStatus),
      );
      expect(
        status.favoriteItemAssetPath,
        GameAssets.favoriteItemIcon('hoshino'),
      );
      expect(_key('student-detail-favorite-icon-slot'), findsOneWidget);
      expect(_favoriteImageKey(tester), GameAssets.favoriteItemIcon('hoshino'));
      expect(_favoriteText(tester), 'T2');
    });

    testWidgets('그림이 없으면 글자 칸 그대로', (tester) async {
      await _pumpPlan(tester);

      _expectTextSlot();
      expect(_key('student-detail-favorite-image'), findsNothing);
      expect(_favoriteText(tester), 'T2');
    });
  });
}
