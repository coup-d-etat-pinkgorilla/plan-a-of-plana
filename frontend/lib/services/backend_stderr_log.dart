// R-103(CM 2026-12-04 00:50): 외부 테스터 ㉑의 '엔진이 끊겼다'를 다음에는 추정 없이 읽기 위해, 엔진 stderr 끝부분과
// 연결 기록을 사용자 폴더의 기록 파일로 남긴다. 화면의 진단 복사와 같은 값을 쓴다 — 이미 가림 규칙(토큰 · 비밀 값 ·
// 사용자 폴더 경로)을 거쳤고 줄마다 300자 · stderr 50줄 · 연결 기록 30줄까지다. 그림 · 계정 자료는 없다.
// - 파일: `<사용자 폴더>/logs/backend-stderr.log`. 앱을 켤 때 지난 실행의 파일은 `backend-stderr.previous.log`로
//   옮긴다(엔진이 끊겨 앱을 다시 켜도 그 기록이 남는다).
// - 사용자 폴더가 아직 없으면(엔진이 만들기 전 · 위치 거절) 아무것도 만들지 않는다.
// - 쓰기 실패는 앱을 멈추지 않는다(조용히 건너뛴다).
// 신고 ZIP에 싣는 것은 ZIP을 만드는 백엔드 몫이다(MMC 요청).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'diagnostics_service.dart';

const backendStderrLogFolder = 'logs';
const backendStderrLogName = 'backend-stderr.log';
const backendStderrPreviousLogName = 'backend-stderr.previous.log';

/// 기록 파일 본문. 화면 진단 복사와 같은 가린 값만 쓴다.
String backendStderrLogText(BackendDiagnostics value, DateTime written) =>
    [
      'Plan A of Plana backend log v1',
      'written=${written.toUtc().toIso8601String()}',
      'protocol=${value.protocolVersion}',
      'connection=${value.connection.name}',
      'process_generation=${value.processGeneration}',
      'lifecycle:',
      ...value.lifecycle.map((item) => '- $item'),
      'stderr:',
      ...value.stderr.map((item) => '- $item'),
      '',
    ].join('\n');

class BackendStderrLog {
  BackendStderrLog({
    required this.userRoot,
    required this.diagnostics,
    this.delay = const Duration(seconds: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final String userRoot;
  final ValueListenable<BackendDiagnostics> diagnostics;
  final Duration delay;
  final DateTime Function() _clock;
  Timer? _timer;
  bool _started = false;
  bool _disposed = false;

  String get _folder =>
      '$userRoot${Platform.pathSeparator}$backendStderrLogFolder';
  String get path => '$_folder${Platform.pathSeparator}$backendStderrLogName';
  String get previousPath =>
      '$_folder${Platform.pathSeparator}$backendStderrPreviousLogName';

  /// 지난 실행의 파일을 옮기고 진단이 바뀔 때마다(묶어서) 쓴다. 사용자 폴더가 없는 동안은 쓰지 않는다.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    try {
      // 첫 실행은 엔진이 사용자 폴더를 만든 뒤부터 쓴다(쓸 때마다 다시 본다).
      final current = File(path);
      if (current.existsSync()) current.renameSync(previousPath);
    } on FileSystemException {
      // 옮기지 못해도 이번 실행은 덮어쓴다.
    }
    diagnostics.addListener(_changed);
  }

  void _changed() {
    if (_disposed) return;
    _timer ??= Timer(delay, () {
      _timer = null;
      write();
    });
  }

  /// 지금 값을 바로 쓴다(시험 · 끝낼 때).
  void write() {
    if (_disposed) return;
    try {
      if (!Directory(userRoot).existsSync()) return;
      Directory(_folder).createSync();
      File(path).writeAsStringSync(
        backendStderrLogText(diagnostics.value, _clock()),
        flush: true,
      );
    } on FileSystemException {
      // 기록 파일은 돕는 것일 뿐이다.
    }
  }

  void dispose() {
    if (_disposed) return;
    if (_timer != null) {
      _timer!.cancel();
      _timer = null;
      write();
    }
    _disposed = true;
    if (_started) diagnostics.removeListener(_changed);
  }
}
