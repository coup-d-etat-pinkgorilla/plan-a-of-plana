import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'app_service.dart';

String redactDiagnosticText(String value) {
  // Bearer 규칙이 먼저다: 'Authorization: Bearer xyz'에서 필드 규칙은 공백 앞 'Bearer'까지만 가린다(MMC 12-04 16:44).
  final bearer = value.replaceAll(
    RegExp(r'bearer\s+\S+', caseSensitive: false),
    'Bearer <redacted>',
  );
  final fields = bearer.replaceAllMapped(
    RegExp(
      r'(token|password|secret|authorization)\s*[:=]\s*\S+',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)}=<redacted>',
  );
  final options = fields.replaceAllMapped(
    RegExp(
      r'(--?(?:token|password|secret|authorization))(?:\s+|=)\S+',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)}=<redacted>',
  );
  return redactUserProfilePath(options);
}

/// R-33 ②(CM 2026-11-25 16:35): 진단 보고서에 들어가는 경로(실행 파일 · 작업 폴더 · 백엔드 오류 기록)의 사용자 폴더를
/// 자리표시로 바꾼다. 경로에 Windows 사용자 이름이 들어가기 때문이다. 이 사용자의 폴더([userProfile], 기본은 환경의
/// `USERPROFILE`)와 그 밖의 `X:\Users\이름` 꼴을 모두 바꾼다(빗금 방향 · 대소문자 무관).
const diagnosticUserProfilePlaceholder = '%USERPROFILE%';

final _windowsUserFolder = RegExp(
  r'[A-Za-z]:[\\/]+Users[\\/]+[^\\/:*?"<>|\r\n]+',
  caseSensitive: false,
);

String redactUserProfilePath(String value, {String? userProfile}) {
  var result = value;
  final profile = userProfile ?? _environmentUserProfile();
  if (profile != null && profile.length > 3) {
    for (final form in {profile, profile.replaceAll('\\', '/')}) {
      result = result.replaceAll(
        RegExp(RegExp.escape(form), caseSensitive: false),
        diagnosticUserProfilePlaceholder,
      );
    }
  }
  return result.replaceAll(
    _windowsUserFolder,
    diagnosticUserProfilePlaceholder,
  );
}

String? _environmentUserProfile() {
  try {
    final value = Platform.environment['USERPROFILE'];
    return value == null || value.isEmpty ? null : value;
  } on Object {
    return null;
  }
}

List<String> redactDiagnosticArguments(List<String> values) {
  final result = <String>[];
  var redactNext = false;
  final secretOption = RegExp(
    r'^--?(?:token|password|secret|authorization)$',
    caseSensitive: false,
  );
  for (final value in values) {
    if (redactNext) {
      result.add('<redacted>');
      redactNext = false;
    } else {
      result.add(redactDiagnosticText(value));
      redactNext = secretOption.hasMatch(value);
    }
  }
  return List.unmodifiable(result);
}

@immutable
class BackendLaunchInfo {
  const BackendLaunchInfo({
    required this.configured,
    required this.resolved,
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
  });

  const BackendLaunchInfo.unresolved({
    this.configured = false,
    this.executable = 'default Python launcher',
    this.workingDirectory = 'auto-detect on connect',
  }) : resolved = false,
       arguments = const [];

  final bool configured;
  final bool resolved;
  final String executable;
  final List<String> arguments;
  final String workingDirectory;

  BackendLaunchInfo redacted() => BackendLaunchInfo(
    configured: configured,
    resolved: resolved,
    executable: redactDiagnosticText(executable),
    arguments: redactDiagnosticArguments(arguments),
    workingDirectory: redactDiagnosticText(workingDirectory),
  );
}

@immutable
class BackendDiagnostics {
  const BackendDiagnostics({
    required this.protocolVersion,
    required this.connection,
    required this.processGeneration,
    required this.launch,
    required this.lifecycle,
    required this.stderr,
  });

  final int protocolVersion;
  final BackendConnection connection;
  final int processGeneration;
  final BackendLaunchInfo launch;
  final List<String> lifecycle;
  final List<String> stderr;

  BackendDiagnostics copyWith({
    BackendConnection? connection,
    int? processGeneration,
    BackendLaunchInfo? launch,
    List<String>? lifecycle,
    List<String>? stderr,
  }) => BackendDiagnostics(
    protocolVersion: protocolVersion,
    connection: connection ?? this.connection,
    processGeneration: processGeneration ?? this.processGeneration,
    launch: launch ?? this.launch,
    lifecycle: lifecycle ?? this.lifecycle,
    stderr: stderr ?? this.stderr,
  );
}

abstract interface class DiagnosticsService {
  ValueListenable<BackendDiagnostics> get diagnostics;

  String buildDiagnosticsReport({
    required bool? scannerReady,
    required int scannerTargetCount,
  });
}
