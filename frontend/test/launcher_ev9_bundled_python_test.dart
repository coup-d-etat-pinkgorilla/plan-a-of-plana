// EV 9 (CM 2026-12-04 14:00 · 런처 다섯): 배포판은 함께 든 Python으로만 엔진을 켠다. 그 파일이 빠지면 설치된 Python(`py -3.11`)으로
// 대신 켜지 않고, 압축을 새 폴더에 다시 풀라는 이유로 시작에 실패한다. 개발 빌드(release-manifest.json 없음)는 그대로다.
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late String app;
  late String backend;

  String join(List<String> parts) => parts.join(Platform.pathSeparator);

  setUp(() {
    root = Directory.systemTemp.createTempSync('ba-ev9-');
    app = join([root.path, 'app']);
    backend = join([app, 'backend']);
    File(join([backend, 'core', 'backend_process.py']))
      ..createSync(recursive: true)
      ..writeAsStringSync('');
    File(join([app, 'ba_planner_v7.exe'])).writeAsStringSync('inert');
  });

  tearDown(() => root.deleteSync(recursive: true));

  BackendProcessConfig resolve() => BackendProcessConfig.resolve(
    backendDirectory: backend,
    resolvedExecutable: join([app, 'ba_planner_v7.exe']),
  );

  void writeManifest() =>
      File(join([root.path, 'release-manifest.json'])).writeAsStringSync('{}');

  test('a distribution without its bundled Python names the missing file and never falls back', () {
    writeManifest();
    expect(
      BackendProcessConfig.isDistributionExecutable(
        join([app, 'ba_planner_v7.exe']),
      ),
      isTrue,
    );
    expect(
      resolve,
      throwsA(
        isA<BackendFilesMissingException>().having(
          (error) => '$error',
          'message',
          allOf(
            contains(r'app\backend\.venv\Scripts\python.exe'),
            contains('새 폴더에 모두 풀고'),
          ),
        ),
      ),
    );
  });

  test('a distribution with its bundled Python starts it', () {
    writeManifest();
    final python = File(join([backend, '.venv', 'Scripts', 'python.exe']))
      ..createSync(recursive: true)
      ..writeAsStringSync('inert');
    final config = resolve();
    expect(config.executable, python.absolute.path);
    expect(config.arguments, ['-m', 'core.backend_process']);
  });

  test('a development build keeps the installed Python fallback', () {
    // release/ 개발 빌드와 같은 모양: 이웃에 release-manifest.json이 없다.
    expect(
      BackendProcessConfig.isDistributionExecutable(
        join([app, 'ba_planner_v7.exe']),
      ),
      isFalse,
    );
    final config = resolve();
    expect(config.executable, Platform.isWindows ? 'py' : 'python3');
    // 설정에서 고른 Python도 그대로 쓴다(배포판이어도).
    writeManifest();
    expect(
      BackendProcessConfig.resolve(
        pythonExecutable: r'C:\chosen\python.exe',
        backendDirectory: backend,
        resolvedExecutable: join([app, 'ba_planner_v7.exe']),
      ).executable,
      r'C:\chosen\python.exe',
    );
  });

  test('only an app folder beside a release manifest is a distribution', () {
    writeManifest();
    final elsewhere = join([root.path, 'release', 'ba_planner_v7.exe']);
    expect(BackendProcessConfig.isDistributionExecutable(elsewhere), isFalse);
    expect(
      BackendProcessConfig.isDistributionExecutable(
        join([root.path, 'APP', 'ba_planner_v7.exe']),
      ),
      isTrue,
    );
  });
}
