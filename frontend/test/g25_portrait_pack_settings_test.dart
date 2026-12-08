// CM 12-07 10:40 ㉕ 후보: 설정 '일본 서버 선행 학생 초상' 줄 ↔ 런처 `portrait_pack.flag`(DistributionUpdater.cs `PortraitPack`).
// 앱은 요청 파일만 두고(네트워크 0), 팩이 사용자 폴더에 있는지(크기) · 런처의 마지막 결과만 읽는다.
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

String _p(List<String> parts) => parts.join(_sep);

Directory _temp() {
  final directory = Directory.systemTemp.createTempSync('ba_planner_g25_');
  addTearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  return directory;
}

String _install(Directory temp, {bool syncScript = false}) {
  final root = _p([temp.path, 'install']);
  Directory(_p([root, 'app'])).createSync(recursive: true);
  final executable = _p([root, 'app', 'ba_planner_v7.exe']);
  File(executable).writeAsStringSync('');
  File(_p([root, 'update-channel.json'])).writeAsStringSync('{}');
  File(
    _p([root, 'app', '.ba_planner_install.json']),
  ).writeAsStringSync('{"appVersion":"1.0.0"}');
  if (syncScript) {
    Directory(_p([root, 'frontend', 'tool'])).createSync(recursive: true);
    File(
      _p([root, 'frontend', 'tool', 'sync_windows_release.ps1']),
    ).writeAsStringSync('');
  }
  return executable;
}

// ㉕-c R7: 이 시험의 설치는 초상 받기를 아는 런처(1.1.0)가 연 것으로 둔다(모르는 런처는 g25c 시험이 본다).
Map<String, String> _env(Directory temp) => {
  updateUserDirVariable: _p([temp.path, 'user']),
  launcherInfoVariable:
      '{"schemaVersion":1,"launcherVersion":"1.1.0","features":["portrait_pack"]}',
};

String _update(Directory temp, String name) =>
    _p([temp.path, 'user', 'update', name]);

File _pack(Directory temp) => File(
  _p([temp.path, 'user', 'ui-assets', 'packs', 'jp-portrait-eleven.zip']),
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

UpdatePreferences _prefs(Directory temp, {bool syncScript = false}) =>
    UpdatePreferences.resolve(
      environment: _env(temp),
      executable: _install(temp, syncScript: syncScript),
    );

void main() {
  test('constants match the launcher and the backend reader', () {
    expect(portraitPackFlagName, 'portrait_pack.flag');
    expect(portraitPackResultName, 'portrait_pack_last_result.json');
    expect(portraitPackRelativePath, 'ui-assets/packs/jp-portrait-eleven.zip');
    expect(portraitPackBytes, 675005);
    expect(portraitPackStudentCount, 11);
  });

  test('preferences: request · pending · present (size only) · last outcome', () {
    final temp = _temp();
    final prefs = _prefs(temp);
    expect(prefs.portraitPackPresent, isFalse);
    expect(prefs.portraitPackPending, isFalse);
    expect(prefs.portraitPackLastOutcome, isNull);
    prefs.requestPortraitPack();
    expect(File(_update(temp, portraitPackFlagName)).existsSync(), isTrue);
    expect(prefs.portraitPackPending, isTrue);

    _pack(temp).createSync(recursive: true);
    _pack(temp).writeAsBytesSync(List.filled(portraitPackBytes - 1, 0));
    expect(prefs.portraitPackPresent, isFalse);
    _pack(temp).writeAsBytesSync(List.filled(portraitPackBytes, 0));
    expect(prefs.portraitPackPresent, isTrue);

    final result = File(_update(temp, portraitPackResultName));
    result.writeAsStringSync(
      '{"schemaVersion":1,"outcome":"failed","checkedAt":"2026-12-07T01:00:00Z"}',
    );
    expect(prefs.portraitPackLastOutcome, 'failed');
    result.writeAsStringSync('{"outcome":"surprise"}');
    expect(prefs.portraitPackLastOutcome, isNull);
    result.writeAsStringSync('not json');
    expect(prefs.portraitPackLastOutcome, isNull);
  });

  testWidgets('installed: 받기 writes portrait_pack.flag and says when', (
    tester,
  ) async {
    final temp = _temp();
    await _pumpSettings(tester, _prefs(temp));
    expect(_description(tester), settingsPortraitPackDescription);
    expect(find.text('받기'), findsOneWidget);
    expect(_enabled(tester), isTrue);
    await tester.tap(
      find.byKey(const ValueKey('settings-portrait-pack-request')),
    );
    await tester.pump();
    expect(File(_update(temp, portraitPackFlagName)).existsSync(), isTrue);
    expect(_description(tester), settingsPortraitPackPending);
    expect(find.text('받기 예정'), findsOneWidget);
    expect(_enabled(tester), isFalse);
    // 자동 업데이트 요청과 따로다.
    expect(File(_update(temp, checkNowFlagName)).existsSync(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pack in the user folder shows 받음 and no button', (
    tester,
  ) async {
    final temp = _temp();
    _pack(temp).createSync(recursive: true);
    _pack(temp).writeAsBytesSync(List.filled(portraitPackBytes, 0));
    await _pumpSettings(tester, _prefs(temp));
    expect(_description(tester), settingsPortraitPackPresent);
    expect(find.text('받음'), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('the launcher failure is shown and 받기 is offered again', (
    tester,
  ) async {
    final temp = _temp();
    final prefs = _prefs(temp);
    Directory(_p([temp.path, 'user', 'update'])).createSync(recursive: true);
    File(_update(temp, portraitPackResultName)).writeAsStringSync(
      '{"schemaVersion":1,"outcome":"failed","checkedAt":"2026-12-07T01:00:00Z"}',
    );
    await _pumpSettings(tester, prefs);
    expect(_description(tester), settingsPortraitPackFailed);
    expect(_enabled(tester), isTrue);
  });

  testWidgets('development run: off with the same reason, no files', (
    tester,
  ) async {
    final temp = _temp();
    await _pumpSettings(tester, _prefs(temp, syncScript: true));
    expect(
      _description(tester),
      '$settingsPortraitPackDescription · $settingsPortraitPackDisabledReason',
    );
    expect(_enabled(tester), isFalse);
    expect(Directory(_p([temp.path, 'user'])).existsSync(), isFalse);
  });
}
