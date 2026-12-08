// R-33 ①: 설정 "마지막 업데이트 확인" 줄 ↔ 런처 결과 파일 `update/last-result.json`
// (contracts/release-package-v1.md "Last launcher update result", debug/xb_release_channel_20261124/contract.md).
// - 해석: XB fixture 7개(test/fixtures/update_last_result/ — 정상 5 수용 · 손상 2 거절)와 계약 경계(모르는 키 · 값 · 조합,
//   시각 꼴, 버전 문법)를 엄격하게 본다.
// - 화면: 결과 종류마다 문구, 파일 없음, 손상(원문 · 경로 없이 한 줄), 개발 실행 · 채널 없음이면 줄 없음, 읽기만 함, 넘침 0.
// 파일은 시험마다 만든 임시 폴더에만 쓴다 — 환경은 주입한 맵만 쓰고 실제 %LOCALAPPDATA%는 열지도 쓰지도 않는다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/update_last_result.dart';
import 'package:ba_planner_v7/services/update_preferences.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_folder_picker.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _sep = Platform.pathSeparator;

String _p(List<String> parts) => parts.join(_sep);

/// XB fixture 사본(원본 `debug/xb_release_channel_20261124/fixtures/`와 같은 바이트).
List<int> _fixture(String name) => File(
  _p(['test', 'fixtures', 'update_last_result', name]),
).readAsBytesSync();

UpdateLastResultRead _parse(String json) =>
    parseUpdateLastResult(utf8.encode(json));

UpdateLastResult _accepted(UpdateLastResultRead read) {
  expect(read, isA<UpdateLastResult>());
  return read as UpdateLastResult;
}

/// 계약 정상 기록 하나를 바꿔 만든다(키를 지우려면 값에 [_drop]).
const _drop = Object();

String _record(Map<String, Object?> changes) {
  final record = <String, Object?>{
    'schemaVersion': 1,
    'checkedAtUtc': '2026-11-24T13:10:14Z',
    'outcome': 'failed',
    'reason': 'download_failed',
  };
  changes.forEach((key, value) {
    if (identical(value, _drop)) {
      record.remove(key);
    } else {
      record[key] = value;
    }
  });
  return jsonEncode(record);
}

/// 시험이 따로 계산한 로컬 시각 글자(`yyyy-MM-dd HH:mm:ss`).
String _local(DateTime utc) {
  final local = utc.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

Directory _temp() {
  final directory = Directory.systemTemp.createTempSync('ba_planner_r33_');
  addTearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  return directory;
}

/// 런처 배포 설치 모양(`update_preferences_f4_test.dart`와 같은 규칙): `<root>\app\ba_planner_v7.exe` + 채널 + 버전.
String _install(
  Directory temp, {
  bool channel = true,
  bool syncScript = false,
}) {
  final root = _p([temp.path, 'install']);
  Directory(_p([root, 'app'])).createSync(recursive: true);
  final executable = _p([root, 'app', 'ba_planner_v7.exe']);
  File(executable).writeAsStringSync('');
  if (channel) {
    File(_p([root, 'app', 'update-channel.json'])).writeAsStringSync('{}');
  }
  if (syncScript) {
    Directory(_p([root, 'frontend', 'tool'])).createSync(recursive: true);
    File(
      _p([root, 'frontend', 'tool', 'sync_windows_release.ps1']),
    ).writeAsStringSync('');
  }
  File(
    _p([root, 'app', '.ba_planner_install.json']),
  ).writeAsStringSync('{"appVersion":"1.0.0"}');
  return executable;
}

String _updateDir(Directory temp) => _p([temp.path, 'user', 'update']);

/// 사용자 루트 `update/last-result.json`에 [bytes]를 둔다.
void _writeResult(Directory temp, List<int> bytes) {
  Directory(_updateDir(temp)).createSync(recursive: true);
  File(
    _p([_updateDir(temp), updateLastResultFileName]),
  ).writeAsBytesSync(bytes);
}

UpdatePreferences _preferences(
  Directory temp, {
  bool channel = true,
  bool syncScript = false,
}) => UpdatePreferences.resolve(
  environment: {
    updateUserDirVariable: _p([temp.path, 'user']),
  },
  executable: _install(temp, channel: channel, syncScript: syncScript),
);

class _NoPicker implements FirstRunFolderPicker {
  @override
  Future<String?> pick({String? initialDirectory}) async => null;
}

const _rowKey = ValueKey('settings-update-result');
const _descriptionKey = ValueKey('settings-update-result-description');

Text _description(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(_descriptionKey));

Future<void> _pumpSettings(
  WidgetTester tester,
  UpdatePreferences preferences, {
  Size size = const Size(1280, 720),
}) async {
  tester.view.physicalSize = size;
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
}

void main() {
  group('XB fixtures', () {
    final checked13 = DateTime.utc(2026, 11, 24, 13, 10, 13);
    final checked14 = DateTime.utc(2026, 11, 24, 13, 10, 14);

    test('up_to_date.json is accepted without reason or version', () {
      final result = _accepted(
        parseUpdateLastResult(_fixture('up_to_date.json')),
      );
      expect(result.outcome, UpdateOutcome.upToDate);
      expect(result.checkedAtUtc, checked13);
      expect(result.checkedAtUtc.isUtc, isTrue);
      expect(result.reason, isNull);
      expect(result.version, isNull);
    });

    test('updated_app.json carries the installed app version', () {
      final result = _accepted(
        parseUpdateLastResult(_fixture('updated_app.json')),
      );
      expect(result.outcome, UpdateOutcome.updatedApp);
      expect(result.checkedAtUtc, checked13);
      expect(result.reason, isNull);
      expect(result.version, '2.0.0');
    });

    test('updated_data.json carries the installed dataVersionId', () {
      final result = _accepted(
        parseUpdateLastResult(_fixture('updated_data.json')),
      );
      expect(result.outcome, UpdateOutcome.updatedData);
      expect(result.checkedAtUtc, checked13);
      expect(result.reason, isNull);
      expect(result.version, 'jp-test-2');
    });

    test('rolled_back.json carries the verified recovery reason', () {
      final result = _accepted(
        parseUpdateLastResult(_fixture('rolled_back.json')),
      );
      expect(result.outcome, UpdateOutcome.rolledBack);
      expect(result.checkedAtUtc, checked14);
      expect(result.reason, UpdateFailureReason.installFailed);
      expect(result.version, '1.0.0');
    });

    test('failed.json carries the failure reason and no version', () {
      final result = _accepted(parseUpdateLastResult(_fixture('failed.json')));
      expect(result.outcome, UpdateOutcome.failed);
      expect(result.checkedAtUtc, checked14);
      expect(result.reason, UpdateFailureReason.downloadFailed);
      expect(result.version, isNull);
    });

    test('invalid-schema.json (schemaVersion 2) is rejected', () {
      expect(
        parseUpdateLastResult(_fixture('invalid-schema.json')),
        isA<UpdateLastResultUnreadable>(),
      );
    });

    test('truncated.json is rejected', () {
      expect(
        parseUpdateLastResult(_fixture('truncated.json')),
        isA<UpdateLastResultUnreadable>(),
      );
    });
  });

  group('strict contract', () {
    test('every failure reason is accepted for failed', () {
      for (final reason in UpdateFailureReason.values) {
        expect(
          _accepted(_parse(_record({'reason': reason.wire}))).reason,
          reason,
        );
      }
    });

    test('rolled_back accepts only install and verification failures', () {
      for (final reason in UpdateFailureReason.values) {
        final read = _parse(
          _record({'outcome': 'rolled_back', 'reason': reason.wire}),
        );
        if (reason == UpdateFailureReason.installFailed ||
            reason == UpdateFailureReason.verificationFailed) {
          expect(_accepted(read).reason, reason);
        } else {
          expect(read, isA<UpdateLastResultUnreadable>(), reason: reason.wire);
        }
      }
      expect(
        _parse(_record({'outcome': 'rolled_back', 'reason': null})),
        isA<UpdateLastResultUnreadable>(),
      );
    });

    test('version is optional where the contract allows it', () {
      expect(
        _accepted(
          _parse(_record({'outcome': 'updated_app', 'reason': null})),
        ).version,
        isNull,
      );
      expect(
        _accepted(
          _parse(_record({'outcome': 'updated_data', 'reason': null})),
        ).version,
        isNull,
      );
      expect(
        _accepted(
          _parse(
            _record({
              'outcome': 'updated_app',
              'reason': null,
              'version': '7.0.0-alpha.1',
            }),
          ),
        ).version,
        '7.0.0-alpha.1',
      );
    });

    final rejected = <String, String>{
      'unknown key': _record({'detail': 'x'}),
      'missing reason key': _record({'outcome': 'up_to_date', 'reason': _drop}),
      'missing checkedAtUtc': _record({'checkedAtUtc': _drop}),
      'missing schemaVersion': _record({'schemaVersion': _drop}),
      'missing outcome': _record({'outcome': _drop}),
      'schemaVersion as double': _record({'schemaVersion': 1.0}),
      'schemaVersion as string': _record({'schemaVersion': '1'}),
      'unknown outcome': _record({'outcome': 'updated', 'reason': null}),
      'unknown reason': _record({'reason': 'disk_full'}),
      'failed without reason': _record({'reason': null}),
      'reason on up_to_date': _record({'outcome': 'up_to_date'}),
      'reason on updated_app': _record({'outcome': 'updated_app'}),
      'version on failed': _record({'version': '1.0.0'}),
      'version on up_to_date': _record({
        'outcome': 'up_to_date',
        'reason': null,
        'version': '1.0.0',
      }),
      'null version': _record({
        'outcome': 'updated_app',
        'reason': null,
        'version': null,
      }),
      'data id as app version': _record({
        'outcome': 'updated_app',
        'reason': null,
        'version': 'jp-test-2',
      }),
      'app version as data id': _record({
        'outcome': 'updated_data',
        'reason': null,
        'version': '2.0.0',
      }),
      'path-like version': _record({
        'outcome': 'rolled_back',
        'reason': 'install_failed',
        'version': r'C:\Users\x',
      }),
      'fractional seconds': _record({'checkedAtUtc': '2026-11-24T13:10:14.5Z'}),
      'offset time zone': _record({
        'checkedAtUtc': '2026-11-24T22:10:14+09:00',
      }),
      'no zone': _record({'checkedAtUtc': '2026-11-24T13:10:14'}),
      'minutes only': _record({'checkedAtUtc': '2026-11-24T13:10Z'}),
      'impossible date': _record({'checkedAtUtc': '2026-02-30T13:10:14Z'}),
      'hour 24': _record({'checkedAtUtc': '2026-11-24T24:00:00Z'}),
      'number time': _record({'checkedAtUtc': 1764000000}),
      'array': '[]',
      'null': 'null',
      'empty': '',
    };
    rejected.forEach((name, json) {
      test('rejects $name', () {
        expect(_parse(json), isA<UpdateLastResultUnreadable>());
      });
    });

    test('rejects a byte order mark and invalid UTF-8', () {
      final valid = utf8.encode(_record({}));
      expect(
        parseUpdateLastResult([0xEF, 0xBB, 0xBF, ...valid]),
        isA<UpdateLastResultUnreadable>(),
      );
      expect(
        parseUpdateLastResult([...valid.take(10), 0xFF, ...valid.skip(10)]),
        isA<UpdateLastResultUnreadable>(),
      );
    });

    test('rejects a file larger than the size limit', () {
      final padded = '${_record({})}${' ' * 70000}';
      expect(_parse(padded), isA<UpdateLastResultUnreadable>());
    });
  });

  group('readUpdateLastResult', () {
    test('a missing file is absent, not unreadable', () {
      final temp = _temp();
      expect(readUpdateLastResult(temp.path), isA<UpdateLastResultAbsent>());
      expect(
        readUpdateLastResult(_p([temp.path, 'missing'])),
        isA<UpdateLastResultAbsent>(),
      );
    });

    test('a folder in place of the file is unreadable', () {
      final temp = _temp();
      Directory(_p([temp.path, updateLastResultFileName])).createSync();
      expect(
        readUpdateLastResult(temp.path),
        isA<UpdateLastResultUnreadable>(),
      );
    });

    test('reads the launcher file bytes', () {
      final temp = _temp();
      File(
        _p([temp.path, updateLastResultFileName]),
      ).writeAsBytesSync(_fixture('updated_data.json'));
      expect(_accepted(readUpdateLastResult(temp.path)).version, 'jp-test-2');
    });
  });

  test('checked time is shown in the local time zone to the second', () {
    final utc = DateTime.utc(2026, 11, 24, 13, 10, 14);
    expect(settingsUpdateCheckedAtText(utc), _local(utc));
  });

  group('settings row', () {
    final cases = <String, String>{
      'up_to_date.json':
          '${_local(DateTime.utc(2026, 11, 24, 13, 10, 13))} · 최신입니다',
      'updated_app.json':
          '${_local(DateTime.utc(2026, 11, 24, 13, 10, 13))} · '
          '앱을 2.0.0 버전으로 바꿨습니다',
      'updated_data.json':
          '${_local(DateTime.utc(2026, 11, 24, 13, 10, 13))} · '
          '자료를 jp-test-2 버전으로 바꿨습니다',
      'rolled_back.json':
          '${_local(DateTime.utc(2026, 11, 24, 13, 10, 14))} · '
          '새 버전에 문제가 있어 이전 버전(1.0.0)으로 되돌렸습니다 — 새 버전을 설치하지 못했습니다',
      'failed.json':
          '${_local(DateTime.utc(2026, 11, 24, 13, 10, 14))} · '
          '확인하지 못했습니다 — 새 버전을 내려받지 못했습니다',
    };
    cases.forEach((fixture, expected) {
      testWidgets('$fixture shows its outcome line', (tester) async {
        final temp = _temp();
        _writeResult(temp, _fixture(fixture));
        await _pumpSettings(tester, _preferences(temp));
        expect(find.byKey(_rowKey), findsOneWidget);
        expect(find.text(settingsUpdateResultTitle), findsOneWidget);
        expect(_description(tester).data, expected);
        expect(
          _description(tester).style?.color,
          fixture == 'failed.json'
              ? AppTones.danger.foreground
              : AppColors.textMuted,
        );
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == expected,
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    });

    // R9(㉕-c): 새 런처가 필요한 릴리스 — 사유 글 한 줄만(좁은 창에서도 넘침 없이, 전문은 툴팁).
    for (final size in const [Size(1280, 720), Size(800, 600)]) {
      testWidgets('launcher_too_old says a new launcher is needed at $size', (
        tester,
      ) async {
        final temp = _temp();
        _writeResult(
          temp,
          utf8.encode(_record({'reason': 'launcher_too_old'})),
        );
        await _pumpSettings(tester, _preferences(temp), size: size);
        final expected =
            '${_local(DateTime.utc(2026, 11, 24, 13, 10, 14))} · '
            '새 런처가 필요합니다 — 릴리스에서 앱 ZIP을 받아 새 폴더에 풀어 주세요';
        expect(_description(tester).data, expected);
        expect(_description(tester).style?.color, AppTones.danger.foreground);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == expected,
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    test('outcome lines without a version keep the generic wording', () {
      final at = DateTime.utc(2026, 11, 24, 13, 10, 14);
      String line(UpdateOutcome outcome, [UpdateFailureReason? reason]) =>
          settingsUpdateOutcomeText(
            UpdateLastResult(
              checkedAtUtc: at,
              outcome: outcome,
              reason: reason,
            ),
          );
      expect(line(UpdateOutcome.updatedApp), '앱을 새 버전으로 바꿨습니다');
      expect(line(UpdateOutcome.updatedData), '자료를 새 버전으로 바꿨습니다');
      expect(
        line(UpdateOutcome.rolledBack, UpdateFailureReason.verificationFailed),
        '새 버전에 문제가 있어 이전 버전으로 되돌렸습니다 — 받은 파일이 검사를 통과하지 못했습니다',
      );
      for (final reason in UpdateFailureReason.values) {
        final text = line(UpdateOutcome.failed, reason);
        // R9(㉕-c): 새 런처가 필요하면 사유 글만(앞의 '확인하지 못했습니다' 없이).
        expect(
          text,
          reason == UpdateFailureReason.launcherTooOld
              ? '새 런처가 필요합니다 — 릴리스에서 앱 ZIP을 받아 새 폴더에 풀어 주세요'
              : '확인하지 못했습니다 — ${settingsUpdateReasonText[reason]}',
        );
        expect(text, isNot(contains(reason.wire)));
      }
    });

    testWidgets('no file yet: no record', (tester) async {
      final temp = _temp();
      await _pumpSettings(tester, _preferences(temp));
      expect(_description(tester).data, settingsUpdateResultAbsent);
      // 읽기만 한다 — 설정 폴더를 만들지 않는다.
      expect(Directory(_p([temp.path, 'user'])).existsSync(), isFalse);
    });

    for (final fixture in const ['invalid-schema.json', 'truncated.json']) {
      testWidgets('$fixture: one safe line without raw text or paths', (
        tester,
      ) async {
        final temp = _temp();
        _writeResult(temp, _fixture(fixture));
        await _pumpSettings(tester, _preferences(temp));
        expect(_description(tester).data, settingsUpdateResultUnreadable);
        expect(_description(tester).style?.color, AppColors.textMuted);
        for (final raw in [
          temp.path,
          'last-result',
          'schemaVersion',
          'download_failed',
          'Exception',
        ]) {
          expect(find.textContaining(raw), findsNothing, reason: raw);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a folder in place of the file reads as unreadable', (
      tester,
    ) async {
      final temp = _temp();
      Directory(
        _p([_updateDir(temp), updateLastResultFileName]),
      ).createSync(recursive: true);
      await _pumpSettings(tester, _preferences(temp));
      expect(_description(tester).data, settingsUpdateResultUnreadable);
    });

    testWidgets('the app only reads the result file', (tester) async {
      final temp = _temp();
      final bytes = _fixture('rolled_back.json');
      _writeResult(temp, bytes);
      await _pumpSettings(tester, _preferences(temp));
      final names = Directory(
        _updateDir(temp),
      ).listSync().map((entry) => entry.uri.pathSegments.last).toList();
      expect(names, [updateLastResultFileName]);
      expect(
        File(
          _p([_updateDir(temp), updateLastResultFileName]),
        ).readAsBytesSync(),
        bytes,
      );
    });

    testWidgets('development run: no row', (tester) async {
      final temp = _temp();
      _writeResult(temp, _fixture('failed.json'));
      await _pumpSettings(tester, _preferences(temp, syncScript: true));
      expect(find.byKey(_rowKey), findsNothing);
      expect(find.text(settingsUpdateResultTitle), findsNothing);
    });

    testWidgets('install without a channel: no row', (tester) async {
      final temp = _temp();
      _writeResult(temp, _fixture('failed.json'));
      await _pumpSettings(tester, _preferences(temp, channel: false));
      expect(find.byKey(_rowKey), findsNothing);
    });

    testWidgets('installed without a user folder: no row', (tester) async {
      final temp = _temp();
      await _pumpSettings(
        tester,
        UpdatePreferences.resolve(
          environment: const {},
          executable: _install(temp),
        ),
      );
      expect(find.byKey(_rowKey), findsNothing);
    });

    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      testWidgets('the longest line does not overflow at $size', (
        tester,
      ) async {
        final temp = _temp();
        _writeResult(temp, _fixture('rolled_back.json'));
        await _pumpSettings(tester, _preferences(temp), size: size);
        expect(find.byKey(_rowKey), findsOneWidget);
        expect(_description(tester).maxLines, 1);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
