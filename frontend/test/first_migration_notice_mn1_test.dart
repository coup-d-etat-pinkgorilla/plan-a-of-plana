// MN1: 첫 이관 안내(CM 2026-10-24 17:40 문장 2개, CF 자리 결정 "시작 직후"). 판정 규칙(백엔드 `legacy_user_root` ·
// `FOLDERS` · 덮어쓰기) · 조건 표(옛 자료 × 표시 파일 × 덮어쓰기) · 확인 → 표시 파일 · 쓰기 실패 · 기본 꺼짐 · 첫 실행 모달 뒤 ·
// SU1 차단 때 안 뜸 · 1280×720 넘침 0. 실제 사용자 폴더는 쓰지도 읽지도 않는다 — 환경 변수는 모두 합성 값, 폴더는 임시 폴더다.
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/first_migration_notice.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _noticeKey = ValueKey('first-migration-notice');
const _confirmKey = ValueKey('first-migration-notice-confirm');

String _join(String parent, String child) =>
    '$parent${Platform.pathSeparator}$child';

/// 임시 `LOCALAPPDATA` 아래 옛 폴더 `BA Planner`를 만든다. [legacy]는 그 안에 만들 폴더, [v7]이면 v7 폴더도.
({Directory local, FirstMigrationNotice notice}) _fixture({
  List<String> legacy = const ['repository'],
  bool v7 = true,
  bool seen = false,
}) {
  final local = Directory.systemTemp.createTempSync('ba_mn1_');
  addTearDown(() {
    if (local.existsSync()) local.deleteSync(recursive: true);
  });
  final root = Directory(_join(local.path, 'BA Planner'))..createSync();
  for (final name in legacy) {
    Directory(_join(root.path, name)).createSync();
  }
  if (v7) Directory(_join(root.path, 'v7')).createSync();
  final notice = FirstMigrationNotice.fromEnvironment({
    'LOCALAPPDATA': local.path,
  })!;
  if (seen) {
    File(notice.markerPath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('');
  }
  return (local: local, notice: notice);
}

/// 옛 폴더(v7 제외) 안 모든 항목의 상대 경로 · 종류 · 크기.
Map<String, String> _legacyListing(FirstMigrationNotice notice) {
  final root = Directory(notice.legacyRoot);
  final result = <String, String>{};
  for (final entity in root.listSync(recursive: true)) {
    final relative = entity.path.substring(root.path.length + 1);
    if (relative == 'v7' ||
        relative.startsWith('v7${Platform.pathSeparator}')) {
      continue;
    }
    result[relative] = entity is File
        ? 'file:${entity.lengthSync()}'
        : entity.runtimeType.toString();
  }
  return result;
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  fail('Timed out waiting for $finder');
}

Future<void> _settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpTitle(
  WidgetTester tester,
  AppService service, {
  FirstMigrationNotice? notice,
  FirstRunLaunch firstRun = FirstRunLaunch.off,
  Size size = const Size(1280, 720),
}) async {
  _setSize(tester, size);
  await tester.pumpWidget(
    BAPlannerApp(
      service: service,
      showTitle: true,
      firstRun: firstRun,
      firstMigrationNotice: notice,
    ),
  );
}

/// SU1: 이관 실패 상태를 얹고(시험 전용) 계정 읽기를 막는 서비스. [readable]이면 계정은 읽힌다(상태 검사만 남는다).
class _MigrationBlockedService extends MockAppService {
  _MigrationBlockedService({this.readable = false}) {
    _view = ValueNotifier(_blocked(super.state.value));
    super.state.addListener(_mirror);
  }

  final bool readable;
  late final ValueNotifier<AppServiceState> _view;

  static AppServiceState _blocked(AppServiceState value) => value.copyWith(
    userDataMigrationFailure: const UserDataMigrationFailure(
      reason: UserDataMigrationReason.userDataBusy,
      message: '사용자 자료를 옮기지 못했습니다.',
    ),
  );

  @override
  ValueListenable<AppServiceState> get state => _view;

  void _mirror() => _view.value = _blocked(super.state.value);

  @override
  Future<List<RepositoryProfile>> listProfiles() async {
    if (readable) return super.listProfiles();
    throw StateError(userDataMigrationFailedCode);
  }

  @override
  Future<void> dispose() async {
    super.state.removeListener(_mirror);
    _view.dispose();
    await super.dispose();
  }
}

void main() {
  group('rules', () {
    test('legacy root follows backend legacy_user_root', () {
      final sep = Platform.pathSeparator;
      expect(
        firstMigrationLegacyRoot({'LOCALAPPDATA': r'C:\L'}),
        'C:\\L${sep}BA Planner',
      );
      // LOCALAPPDATA가 비면 Path.home()/.ba-planner.
      expect(
        firstMigrationLegacyRoot({
          'LOCALAPPDATA': '',
          'USERPROFILE': r'C:\U',
        }, windows: true),
        'C:\\U$sep.ba-planner',
      );
      expect(
        firstMigrationLegacyRoot({
          'HOMEDRIVE': 'D:',
          'HOMEPATH': r'\H',
        }, windows: true),
        'D:\\H$sep.ba-planner',
      );
      expect(
        firstMigrationLegacyRoot({'HOME': '/h'}, windows: false),
        '/h$sep.ba-planner',
      );
      expect(firstMigrationLegacyRoot(const {}, windows: true), isNull);
      expect(firstMigrationLegacyRoot(const {}, windows: false), isNull);
      expect(
        FirstMigrationNotice.fromEnvironment(const {}, windows: true),
        isNull,
      );
    });

    test('a user or storage override turns the notice off', () {
      const local = {'LOCALAPPDATA': r'C:\L'};
      expect(
        FirstMigrationNotice.fromEnvironment({
          ...local,
          firstMigrationUserDirVariable: r'C:\dev',
        }),
        isNull,
      );
      expect(
        FirstMigrationNotice.fromEnvironment({
          ...local,
          firstMigrationStorageRootVariable: r'C:\store',
        }),
        isNull,
      );
      // 빈 값은 Python `environ.get`처럼 없는 것과 같다.
      final notice = FirstMigrationNotice.fromEnvironment({
        ...local,
        firstMigrationUserDirVariable: '',
        firstMigrationStorageRootVariable: '',
      });
      expect(notice?.legacyRoot, _join(r'C:\L', 'BA Planner'));
      expect(
        notice?.markerPath,
        [
          r'C:\L',
          'BA Planner',
          'v7',
          'notices',
          'first-migration-v1.seen',
        ].join(Platform.pathSeparator),
      );
    });

    test('condition table: legacy data x seen marker', () {
      final cases = <(List<String>, bool, bool)>[
        (const [], false, false),
        (const [], true, false),
        (const ['profiles', 'cache'], false, false),
        for (final folder in firstMigrationLegacyFolders) ...[
          ([folder], false, true),
          ([folder], true, false),
        ],
        (firstMigrationLegacyFolders, false, true),
        (firstMigrationLegacyFolders, true, false),
      ];
      for (final (legacy, seen, expected) in cases) {
        final fixture = _fixture(legacy: legacy, seen: seen);
        expect(
          fixture.notice.shouldShow(),
          expected,
          reason: 'legacy=$legacy seen=$seen',
        );
      }
      // 이관 대상 이름이 파일이어도 "있음"(백엔드 `exists` — 그 뒤 판단은 백엔드가 한다).
      final file = _fixture(legacy: const []);
      File(_join(file.notice.legacyRoot, 'repository')).writeAsStringSync('x');
      expect(file.notice.shouldShow(), isTrue);
      // 옛 폴더 자체가 없으면 안 뜬다.
      final missing = FirstMigrationNotice(
        legacyRoot: _join(_fixture().local.path, 'absent'),
      );
      expect(missing.shouldShow(), isFalse);
    });

    test('confirm writes only the empty marker; the legacy tree is '
        'unchanged', () {
      final fixture = _fixture(
        legacy: const ['repository', 'assets', 'profiles'],
      );
      File(
        _join(_join(fixture.notice.legacyRoot, 'repository'), 'catalog.json'),
      ).writeAsStringSync('{}');
      final before = _legacyListing(fixture.notice);

      expect(fixture.notice.shouldShow(), isTrue);
      expect(fixture.notice.markSeen(), isTrue);

      final marker = File(fixture.notice.markerPath);
      expect(marker.existsSync(), isTrue);
      expect(marker.lengthSync(), 0);
      expect(fixture.notice.shouldShow(), isFalse);
      expect(_legacyListing(fixture.notice), before);
      final v7 = Directory(fixture.notice.userRoot)
          .listSync(recursive: true)
          .map((e) => e.path.substring(fixture.notice.userRoot.length + 1))
          .toList();
      expect(
        v7,
        unorderedEquals([
          'notices',
          _join('notices', 'first-migration-v1.seen'),
        ]),
      );
      // 두 번째 확인도 그대로 성공한다.
      expect(fixture.notice.markSeen(), isTrue);
    });

    test('write failures return false without throwing or creating v7', () {
      // v7 폴더가 아직 없으면 만들지 않는다(백엔드 v7_destination_unrecognised 방지).
      final noV7 = _fixture(v7: false);
      expect(noV7.notice.markSeen(), isFalse);
      expect(Directory(noV7.notice.userRoot).existsSync(), isFalse);
      expect(noV7.notice.shouldShow(), isTrue);

      // notices 자리에 파일이 있으면 쓰지 못한다.
      final blocked = _fixture();
      File(_join(blocked.notice.userRoot, 'notices')).writeAsStringSync('x');
      expect(blocked.notice.markSeen(), isFalse);
      expect(blocked.notice.shouldShow(), isTrue);
    });
  });

  group('title', () {
    testWidgets('off by default: no notice without the argument', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpTitle(tester, service);
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('title-primary-action')),
      );
      await _settleFrames(tester);
      expect(find.byKey(_noticeKey), findsNothing);
    });

    testWidgets('shows the two CM sentences once; confirm writes the '
        'marker and closes', (tester) async {
      final fixture = _fixture();
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpTitle(tester, service, notice: fixture.notice);
      await _pumpUntil(tester, find.byKey(_noticeKey));

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('first-migration-notice-line-0')),
            )
            .data,
        '이전 자료는 그대로 두고 복사해서 씁니다(원본 삭제 없음)',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('first-migration-notice-line-1')),
            )
            .data,
        '잠금·권한 문제로 복사하지 못하면 원본은 그대로이며, 앱을 다시 시작하면 다시 시도합니다',
      );
      expect(find.byKey(_confirmKey), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(_confirmKey));
      await tester.pump();
      expect(find.byKey(_noticeKey), findsNothing);
      expect(File(fixture.notice.markerPath).existsSync(), isTrue);

      // 다음 시작(새 타이틀)에는 뜨지 않는다.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpTitle(tester, service, notice: fixture.notice);
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('title-primary-action')),
      );
      await _settleFrames(tester);
      expect(find.byKey(_noticeKey), findsNothing);
    });

    testWidgets('a seen marker or no legacy data shows nothing', (
      tester,
    ) async {
      for (final fixture in [
        _fixture(seen: true),
        _fixture(legacy: const ['profiles']),
      ]) {
        final service = MockAppService();
        addTearDown(service.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpTitle(tester, service, notice: fixture.notice);
        await _pumpUntil(
          tester,
          find.byKey(const ValueKey('title-primary-action')),
        );
        await _settleFrames(tester);
        expect(find.byKey(_noticeKey), findsNothing);
      }
    });

    testWidgets('a failed write closes quietly and shows again next start', (
      tester,
    ) async {
      final fixture = _fixture(v7: false);
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpTitle(tester, service, notice: fixture.notice);
      await _pumpUntil(tester, find.byKey(_noticeKey));

      await tester.tap(find.byKey(_confirmKey));
      await tester.pump();
      expect(find.byKey(_noticeKey), findsNothing);
      expect(find.byKey(const ValueKey('title-error')), findsNothing);
      expect(tester.takeException(), isNull);
      expect(Directory(fixture.notice.userRoot).existsSync(), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpTitle(tester, service, notice: fixture.notice);
      await _pumpUntil(tester, find.byKey(_noticeKey));
    });

    testWidgets('waits for the first-run modal and appears after it '
        'closes', (tester) async {
      final fixture = _fixture();
      // 계정 있음 + 캐시 없음 → ②만 모달.
      final service = MockAppService(
        assetPreparationStep: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);
      await _pumpTitle(
        tester,
        service,
        notice: fixture.notice,
        firstRun: FirstRunLaunch.auto,
      );
      final modal = find.byKey(const ValueKey('first-run-images-only'));
      for (var attempt = 0; modal.evaluate().isEmpty; attempt++) {
        expect(attempt, lessThan(120), reason: 'modal never opened');
        expect(find.byKey(_noticeKey), findsNothing);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(_noticeKey), findsNothing);

      // 준비가 끝나면 모달이 닫히고 그 뒤에 안내가 뜬다.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(modal, findsNothing);
      await _pumpUntil(tester, find.byKey(_noticeKey));
      expect(tester.takeException(), isNull);
    });

    testWidgets('appears after the gate decides not to open', (tester) async {
      final fixture = _fixture();
      final service = MockAppService(
        assetPreparationScenario: MockAssetPreparationScenario.ready,
        assetPreparationStep: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);
      await _pumpTitle(
        tester,
        service,
        notice: fixture.notice,
        firstRun: FirstRunLaunch.auto,
      );
      await _pumpUntil(tester, find.byKey(_noticeKey));
      expect(find.byKey(const ValueKey('first-run-images-only')), findsNothing);
    });

    testWidgets('SU1 user_data_migration_failed: no notice', (tester) async {
      for (final readable in [false, true]) {
        final fixture = _fixture();
        final service = _MigrationBlockedService(readable: readable);
        addTearDown(service.dispose);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpTitle(tester, service, notice: fixture.notice);
        await _pumpUntil(
          tester,
          find.byKey(const ValueKey('title-primary-action')),
        );
        await _settleFrames(tester);
        expect(
          find.byKey(_noticeKey),
          findsNothing,
          reason: 'readable=$readable',
        );
        expect(File(fixture.notice.markerPath).existsSync(), isFalse);
      }
    });

    testWidgets('hidden while the account manager is open', (tester) async {
      final fixture = _fixture();
      final service = MockAppService();
      addTearDown(service.dispose);
      await _pumpTitle(tester, service, notice: fixture.notice);
      await _pumpUntil(tester, find.byKey(_noticeKey));
      await tester.tap(find.byKey(const ValueKey('title-settings')));
      await tester.pump();
      expect(find.byKey(_noticeKey), findsNothing);
      expect(File(fixture.notice.markerPath).existsSync(), isFalse);
    });

    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      testWidgets('fits the empty top-right corner at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        final fixture = _fixture();
        final service = MockAppService();
        addTearDown(service.dispose);
        await _pumpTitle(tester, service, notice: fixture.notice, size: size);
        await _pumpUntil(tester, find.byKey(_noticeKey));
        expect(tester.takeException(), isNull);

        final panel = tester.getRect(find.byKey(_noticeKey));
        expect(panel.right, lessThanOrEqualTo(size.width));
        expect(panel.top, greaterThanOrEqualTo(0));
        final brand = tester.getRect(
          find.byKey(const ValueKey('title-brand-section')),
        );
        expect(panel.bottom, lessThan(brand.top));
        final account = tester.getRect(
          find.byKey(const ValueKey('title-account-section')),
        );
        expect(panel.left, greaterThan(account.right));
      });
    }
  });
}
