// CM 12-08 01:50 ㉕-c (EV 12-07 18:52 R2 · 21:24 R7): 설정 '일본 서버 선행 학생 초상' 줄 ↔ 런처가 남기는 두 파일.
// - R7: 런처는 앱 업데이트로 바뀌지 않는다. 앱은 이번 시작의 환경 변수(BA_PLANNER_LAUNCHER) 또는 설정 폴더의
//   `launcher.json`이 초상 받기를 말할 때만 '받기'를 켜고, 아니면(앞 판 런처) 새 폴더 안내를 보인다 — 이미 둔 요청도.
// - R2: 런처 결과 파일의 `reason`(없음 · 연결 · 다른 파일 · 저장 · 채널)마다 줄 글이 다르다. 모르는 까닭은 예전 글.
// 파일은 시험마다 만든 임시 폴더에만 쓴다 — 환경은 주입한 맵만 쓰고 실제 %LOCALAPPDATA%는 열지도 쓰지도 않는다.
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/update_preferences.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_folder_picker.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _sep = Platform.pathSeparator;

const _launcher11 =
    '{"schemaVersion":1,"launcherVersion":"1.1.0",'
    '"features":["portrait_pack","portrait_pack_reason","portrait_pack_channel"]}';

String _p(List<String> parts) => parts.join(_sep);

Directory _temp() {
  final directory = Directory.systemTemp.createTempSync('ba_planner_g25c_');
  addTearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  return directory;
}

String _install(Directory temp) {
  final root = _p([temp.path, 'install']);
  Directory(_p([root, 'app'])).createSync(recursive: true);
  final executable = _p([root, 'app', 'ba_planner_v7.exe']);
  File(executable).writeAsStringSync('');
  File(_p([root, 'update-channel.json'])).writeAsStringSync('{}');
  File(
    _p([root, 'app', '.ba_planner_install.json']),
  ).writeAsStringSync('{"appVersion":"1.0.0"}');
  return executable;
}

String _update(Directory temp, String name) =>
    _p([temp.path, 'user', 'update', name]);

void _write(Directory temp, String name, String text) {
  Directory(_p([temp.path, 'user', 'update'])).createSync(recursive: true);
  File(_update(temp, name)).writeAsStringSync(text);
}

UpdatePreferences _prefs(Directory temp, {String? launcher}) =>
    UpdatePreferences.resolve(
      environment: {
        updateUserDirVariable: _p([temp.path, 'user']),
        launcherInfoVariable: ?launcher,
      },
      executable: _install(temp),
    );

class _NoPicker implements FirstRunFolderPicker {
  @override
  Future<String?> pick({String? initialDirectory}) async => null;
}

String _description(WidgetTester tester) =>
    tester
        .widget<Text>(
          find.byKey(const ValueKey('settings-portrait-pack-description')),
        )
        .data ??
    '';

bool _enabled(WidgetTester tester) {
  for (final item in tester.widgetList<Semantics>(
    find.descendant(
      of: find.byKey(const ValueKey('settings-portrait-pack-request')),
      matching: find.byType(Semantics),
    ),
  )) {
    final enabled = item.properties.enabled;
    if (enabled != null) return enabled;
  }
  return true;
}

Future<void> _pumpSettings(
  WidgetTester tester,
  UpdatePreferences preferences,
) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final service = MockAppService(
    assetPreparationStep: const Duration(milliseconds: 20),
  );
  addTearDown(service.dispose);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: SettingsPage(
          service: service,
          onOpenScan: () {},
          onOpenDiagnostics: () {},
          onProfileChanged: () {},
          onRecoveryCompleted: () {},
          folderPicker: _NoPicker(),
          updatePreferences: preferences,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final row = find.byKey(const ValueKey('settings-portrait-pack'));
  await tester.scrollUntilVisible(
    row,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'constants match the launcher (DistributionUpdater.cs LauncherInfo)',
    () {
      expect(launcherInfoFileName, 'launcher.json');
      expect(launcherInfoVariable, 'BA_PLANNER_LAUNCHER');
      expect(launcherFeaturePortraitPack, 'portrait_pack');
      expect(portraitPackFailureReasons, {
        'none',
        'connection',
        'mismatch',
        'save',
        'channel',
      });
      expect(settingsPortraitPackFailedReasons.keys.toSet(), {
        ...portraitPackFailureReasons,
      });
    },
  );

  test('R7: the start environment first, else launcher.json, else off', () {
    final temp = _temp();
    expect(_prefs(temp).portraitPackSupported, isFalse);
    expect(_prefs(temp, launcher: _launcher11).portraitPackSupported, isTrue);
    _write(temp, launcherInfoFileName, _launcher11);
    expect(_prefs(temp).portraitPackSupported, isTrue);
    // 이번 시작의 환경이 먼저다(예: 옛 폴더의 1.0.0 런처가 연 앱 — 기능 없음).
    expect(
      _prefs(
        temp,
        launcher: '{"schemaVersion":1,"launcherVersion":"1.0.0","features":[]}',
      ).portraitPackSupported,
      isFalse,
    );
    // 읽지 못하는 환경 값은 없는 것과 같다.
    expect(_prefs(temp, launcher: 'nope').portraitPackSupported, isTrue);
    for (final bad in [
      'not json',
      '[]',
      '{"schemaVersion":2,"features":["portrait_pack"]}',
      '{"schemaVersion":1,"features":"portrait_pack"}',
      '{"schemaVersion":1,"features":[1]}',
    ]) {
      _write(temp, launcherInfoFileName, bad);
      expect(_prefs(temp).portraitPackSupported, isFalse, reason: bad);
    }
  });

  test('R2: last reason is read only from the known set', () {
    final temp = _temp();
    final prefs = _prefs(temp, launcher: _launcher11);
    expect(prefs.portraitPackLastReason, isNull);
    for (final reason in portraitPackFailureReasons) {
      _write(
        temp,
        portraitPackResultName,
        '{"schemaVersion":1,"outcome":"failed","reason":"$reason",'
        '"checkedAt":"2026-12-08T01:00:00Z"}',
      );
      expect(prefs.portraitPackLastOutcome, 'failed');
      expect(prefs.portraitPackLastReason, reason);
    }
    _write(
      temp,
      portraitPackResultName,
      '{"schemaVersion":1,"outcome":"failed","reason":"surprise"}',
    );
    expect(prefs.portraitPackLastReason, isNull);
  });

  testWidgets('R7: an older launcher keeps 받기 off and says how to fix it', (
    tester,
  ) async {
    final temp = _temp();
    await _pumpSettings(tester, _prefs(temp));
    expect(_description(tester), settingsPortraitPackLauncherTooOld);
    expect(find.text('받기'), findsOneWidget);
    expect(_enabled(tester), isFalse);
    expect(File(_update(temp, portraitPackFlagName)).existsSync(), isFalse);
  });

  testWidgets('R7: a request left for an older launcher is not "받기 예정"', (
    tester,
  ) async {
    final temp = _temp();
    _write(temp, portraitPackFlagName, '');
    await _pumpSettings(tester, _prefs(temp));
    expect(_description(tester), settingsPortraitPackLauncherTooOld);
    expect(find.text('받기 예정'), findsNothing);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('R7: launcher.json alone turns 받기 on', (tester) async {
    final temp = _temp();
    _write(temp, launcherInfoFileName, _launcher11);
    await _pumpSettings(tester, _prefs(temp));
    expect(_description(tester), settingsPortraitPackDescription);
    expect(_enabled(tester), isTrue);
    await tester.tap(
      find.byKey(const ValueKey('settings-portrait-pack-request')),
    );
    await tester.pump();
    expect(File(_update(temp, portraitPackFlagName)).existsSync(), isTrue);
    expect(_description(tester), settingsPortraitPackPending);
  });

  testWidgets('R7: a pack already in place still shows 받음', (tester) async {
    final temp = _temp();
    final pack = File(
      _p([temp.path, 'user', 'ui-assets', 'packs', 'jp-portrait-eleven.zip']),
    )..createSync(recursive: true);
    pack.writeAsBytesSync(List.filled(portraitPackBytes, 0));
    await _pumpSettings(tester, _prefs(temp));
    expect(_description(tester), settingsPortraitPackPresent);
    expect(find.text('받음'), findsOneWidget);
  });

  for (final reason in [...portraitPackFailureReasons, null, 'surprise']) {
    testWidgets('R2: failure reason $reason has its own line', (tester) async {
      final temp = _temp();
      _write(
        temp,
        portraitPackResultName,
        '{"schemaVersion":1,"outcome":"failed",'
        '${reason == null ? '' : '"reason":"$reason",'}'
        '"checkedAt":"2026-12-08T01:00:00Z"}',
      );
      await _pumpSettings(tester, _prefs(temp, launcher: _launcher11));
      expect(
        _description(tester),
        settingsPortraitPackFailedReasons[reason] ?? settingsPortraitPackFailed,
      );
      expect(_enabled(tester), isTrue);
    });
  }
}
