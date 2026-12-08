/// R-33 ①: 배포 런처가 사용자 루트 `update/last-result.json`에 쓰는 마지막 갱신 결과를 엄격하게 읽는다.
///
/// 계약은 `contracts/release-package-v1.md` "Last launcher update result"(XB 2026-11-24,
/// `debug/xb_release_channel_20261124/contract.md`)와 런처 `DistributionUpdater.cs` `Record`다. 앱은 이 파일을
/// 읽기만 한다 — 쓰지 않고 네트워크도 쓰지 않는다.
///
/// - 파일이 없으면 [UpdateLastResultAbsent](첫 설치 · 아직 확인한 적 없음).
/// - 읽기 실패 · 손상 · 모르는 키 · 모르는 값 · 맞지 않는 조합은 모두 [UpdateLastResultUnreadable]이다. 원문 · 경로 ·
///   예외 문구는 밖으로 내지 않는다.
library;

import 'dart:convert';
import 'dart:io';

/// 런처가 쓰는 결과 파일 이름(`DistributionUpdater.cs` `Record`). 위치는 [updatePreferencesRoot] 폴더 바로 아래.
const updateLastResultFileName = 'last-result.json';

/// 앱이 읽는 결과 파일 schema(런처는 업데이트로 바뀌지 않으므로 1.0 런처의 v1이 계속 온다).
const updateLastResultSchemaVersion = 1;

/// 결과 파일 크기 한도. 런처 기록은 200바이트 안팎이다 — 이보다 크면 손상으로 본다.
const _sizeLimit = 65536;

const _keys = {'schemaVersion', 'checkedAtUtc', 'outcome', 'reason', 'version'};

/// `checkedAtUtc`: UTC 초 단위 `yyyy-MM-ddTHH:mm:ssZ` 하나만(소수 초 · 다른 시간대 표기는 거절).
final _checkedAtPattern = RegExp(
  r'^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z$',
);

/// 앱 버전 문법(`DistributionUpdater.cs` `VersionSyntax`).
final _appVersionPattern = RegExp(
  r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$',
);

/// 자료 버전 `dataVersionId` 문법(`DistributionUpdater.cs` descriptor 검사).
final _dataVersionPattern = RegExp(r'^(jp|steam)-[a-z0-9][a-z0-9._-]*$');

/// 결과 종류(계약 `outcome` 다섯 값).
enum UpdateOutcome {
  upToDate('up_to_date'),
  updatedApp('updated_app'),
  updatedData('updated_data'),
  rolledBack('rolled_back'),
  failed('failed');

  const UpdateOutcome(this.wire);

  final String wire;
}

/// 실패 · 되돌림 사유(계약 `reason` 여섯 값 — R9 `launcher_too_old`는 런처 1.1.0부터).
enum UpdateFailureReason {
  channelInvalid('channel_invalid'),
  downloadFailed('download_failed'),
  verificationFailed('verification_failed'),
  installFailed('install_failed'),
  recoveryFailed('recovery_failed'),

  /// R9(㉕-c): 릴리스가 이 런처보다 새 런처를 요구한다(`minLauncher`). `failed`에만 온다.
  launcherTooOld('launcher_too_old');

  const UpdateFailureReason(this.wire);

  final String wire;
}

/// 결과 종류마다 허용하는 사유. 비어 있으면 `reason`은 null이어야 한다.
const _allowedReasons = <UpdateOutcome, Set<UpdateFailureReason>>{
  UpdateOutcome.upToDate: {},
  UpdateOutcome.updatedApp: {},
  UpdateOutcome.updatedData: {},
  // 되돌림은 실제 복구를 유발한 설치 · 검증 실패만.
  UpdateOutcome.rolledBack: {
    UpdateFailureReason.installFailed,
    UpdateFailureReason.verificationFailed,
  },
  UpdateOutcome.failed: {...UpdateFailureReason.values},
};

/// 결과 파일을 읽은 결과.
sealed class UpdateLastResultRead {
  const UpdateLastResultRead();
}

/// 파일이 없다(확인 기록 없음).
final class UpdateLastResultAbsent extends UpdateLastResultRead {
  const UpdateLastResultAbsent();
}

/// 읽지 못했거나 계약에 맞지 않는다(확인 기록을 읽을 수 없음). 까닭은 일부러 담지 않는다.
final class UpdateLastResultUnreadable extends UpdateLastResultRead {
  const UpdateLastResultUnreadable();
}

/// 계약에 맞는 마지막 결과.
final class UpdateLastResult extends UpdateLastResultRead {
  const UpdateLastResult({
    required this.checkedAtUtc,
    required this.outcome,
    this.reason,
    this.version,
  });

  /// 확인한 때(UTC, 초 단위).
  final DateTime checkedAtUtc;
  final UpdateOutcome outcome;

  /// [UpdateOutcome.failed] · [UpdateOutcome.rolledBack]에서만 있다.
  final UpdateFailureReason? reason;

  /// 앱 갱신 · 되돌림은 설치된 앱 버전, 자료 갱신은 설치된 dataVersionId. 최신 · 실패에서는 null.
  final String? version;
}

/// [directory](런처 `preferencesRoot`)의 결과 파일을 읽는다. 없으면 [UpdateLastResultAbsent], 그 밖의 실패는 모두
/// [UpdateLastResultUnreadable]이다(예외를 던지지 않는다).
UpdateLastResultRead readUpdateLastResult(String directory) {
  final path = directory.endsWith('/') || directory.endsWith(r'\')
      ? '$directory$updateLastResultFileName'
      : '$directory${Platform.pathSeparator}$updateLastResultFileName';
  try {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return const UpdateLastResultAbsent();
    }
    if (type != FileSystemEntityType.file) {
      return const UpdateLastResultUnreadable();
    }
    final file = File(path);
    if (file.lengthSync() > _sizeLimit) {
      return const UpdateLastResultUnreadable();
    }
    return parseUpdateLastResult(file.readAsBytesSync());
  } on FileSystemException {
    return const UpdateLastResultUnreadable();
  }
}

/// 결과 파일 바이트를 계약대로 해석한다. 맞지 않으면 [UpdateLastResultUnreadable].
///
/// - BOM 없는 UTF-8 JSON 객체 하나. 키는 `schemaVersion` · `checkedAtUtc` · `outcome` · `reason`(값 null 가능) 필수,
///   `version` 선택 — 그 밖의 키는 거절.
/// - `schemaVersion`은 정수 1. `checkedAtUtc`는 실제 있는 UTC 시각의 `yyyy-MM-ddTHH:mm:ssZ`.
/// - `reason`: `failed`는 여섯 사유 중 하나, `rolled_back`은 `install_failed` · `verification_failed`, 나머지는 null.
/// - `version`: `updated_app` · `rolled_back`은 앱 버전 문법, `updated_data`는 dataVersionId 문법일 때만(생략 가능).
///   `up_to_date` · `failed`에 있으면 거절한다. null 값도 런처가 쓰지 않으므로 거절한다.
UpdateLastResultRead parseUpdateLastResult(List<int> bytes) {
  if (bytes.length > _sizeLimit) return const UpdateLastResultUnreadable();
  // 런처는 BOM 없이 쓴다(`UTF8Encoding(false)`). Dart 해석기는 BOM을 넘기므로 따로 거절한다.
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return const UpdateLastResultUnreadable();
  }
  final Object? value;
  try {
    value = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return const UpdateLastResultUnreadable();
  }
  if (value is! Map<String, dynamic>) return const UpdateLastResultUnreadable();
  if (!_keys.containsAll(value.keys) ||
      !value.containsKey('schemaVersion') ||
      !value.containsKey('checkedAtUtc') ||
      !value.containsKey('outcome') ||
      !value.containsKey('reason')) {
    return const UpdateLastResultUnreadable();
  }
  final schema = value['schemaVersion'];
  if (schema is! int || schema != updateLastResultSchemaVersion) {
    return const UpdateLastResultUnreadable();
  }
  final checkedAt = _checkedAt(value['checkedAtUtc']);
  final outcome = _outcome(value['outcome']);
  if (checkedAt == null || outcome == null) {
    return const UpdateLastResultUnreadable();
  }

  final allowed = _allowedReasons[outcome]!;
  final rawReason = value['reason'];
  final UpdateFailureReason? reason;
  if (allowed.isEmpty) {
    if (rawReason != null) return const UpdateLastResultUnreadable();
    reason = null;
  } else {
    reason = _reason(rawReason);
    if (reason == null || !allowed.contains(reason)) {
      return const UpdateLastResultUnreadable();
    }
  }

  String? version;
  if (value.containsKey('version')) {
    final rawVersion = value['version'];
    final pattern = switch (outcome) {
      UpdateOutcome.updatedApp ||
      UpdateOutcome.rolledBack => _appVersionPattern,
      UpdateOutcome.updatedData => _dataVersionPattern,
      UpdateOutcome.upToDate || UpdateOutcome.failed => null,
    };
    if (pattern == null ||
        rawVersion is! String ||
        !pattern.hasMatch(rawVersion)) {
      return const UpdateLastResultUnreadable();
    }
    version = rawVersion;
  }

  return UpdateLastResult(
    checkedAtUtc: checkedAt,
    outcome: outcome,
    reason: reason,
    version: version,
  );
}

DateTime? _checkedAt(Object? raw) {
  if (raw is! String) return null;
  final match = _checkedAtPattern.firstMatch(raw);
  if (match == null) return null;
  final parts = [for (var i = 1; i <= 6; i++) int.parse(match.group(i)!)];
  final time = DateTime.utc(
    parts[0],
    parts[1],
    parts[2],
    parts[3],
    parts[4],
    parts[5],
  );
  // 2026-02-30 · 24:00:00 같은 넘친 값은 DateTime이 다음 날로 넘기므로 되돌려 대조한다.
  if (time.year != parts[0] ||
      time.month != parts[1] ||
      time.day != parts[2] ||
      time.hour != parts[3] ||
      time.minute != parts[4] ||
      time.second != parts[5]) {
    return null;
  }
  return time;
}

UpdateOutcome? _outcome(Object? raw) {
  for (final outcome in UpdateOutcome.values) {
    if (outcome.wire == raw) return outcome;
  }
  return null;
}

UpdateFailureReason? _reason(Object? raw) {
  for (final reason in UpdateFailureReason.values) {
    if (reason.wire == raw) return reason;
  }
  return null;
}
