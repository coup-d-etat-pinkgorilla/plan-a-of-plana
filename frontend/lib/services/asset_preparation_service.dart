// F2 첫 실행 인식 캐시 준비(`contracts/asset-preparation-v1.*`)의 Dart 쪽: 엄격 요청 검사 · 응답/이벤트 DTO ·
// 오류 해독 · 작업 cursor · Process 클라이언트.
//
// - 알파-1은 인식 캐시만 준비한다(D-ALPHA-SPLIT). 화면 그림은 번들 그대로다.
// - 추출 단계(validating · icons · sprites · fonts)의 진행 단위는 번들이다(`unit: "bundles"`). done/total은 그 단계의
//   번들 수이고 아이콘 수가 아니다. total이 null이면 분모 · % · 남은 시간을 숨긴다. 작업 전체의 고정 분모(예: 1,330)는 없다.
// - F2N: `catalog` 단계는 `unit: "files"`이고 done/total은 명세 항목을 점검한 수다(만든 그림 수 · 전체 비율이 아니다).
//   complete는 마지막 단계의 단위를 그대로 둔다. 번들과 파일을 합친 비율은 만들지 않는다.
// - F2N: status `native`(스캐너 필수 인식 자료)는 `cache`(F2 보조 추출)와 다른 값이다. `cache.ready`는 스캔 준비를 뜻하지
//   않는다. 작업의 created · available · reused · failed는 F2 수 그대로이고 native 수와 합치지 않는다.
// - X2AA(`contracts/plana-assets-v1.md`): 추출 뒤 `plana` 단계(`unit: "files"`, 0/2 · 1/2 · 2/2)가 프라나 그림 두 파일을
//   준비하고, 그 수는 작업 끝 합계에 더해진다. 실패하면 partial + `plana_assets_missing` · `plana_pin_mismatch`. status의 선택
//   키 `plana`(구운 manifest가 있을 때만)는 상태 · 수만 읽는다([AssetPlanaStatus]) — 경로(bundle · texture · atlas)는 모델 ·
//   로그 · 오류 문구에 담지 않는다(재생기용 `plana.assets.status`는 따로).
// - nullable 수(total · created · reused · failed, 캐시 failed)는 null 그대로 둔다. null은 "모름"이고 0이 아니다.
// - start 응답이 그 작업의 이벤트보다 먼저다. 고른 job_id · generation의 증가하는 sequence만 받고, 빈틈은 snapshot으로
//   메운다(snapshot cursor가 권위값). 백엔드 재시작 뒤에는 이전 작업을 되살리지 않는다 — status를 다시 읽는다.
// - cancel 응답의 `cancel_requested`는 요청 접수일 뿐 terminal이 아니다.
// - PA1(XB R8 `assets.prepare.start {"scope":"plana"}`): start는 정확히 `{}`(전체) 또는 `{"scope":"plana"}`(프라나 그림 두
//   파일만)다. 프라나 작업의 job · snapshot · event · status `last_result`에만 선택 키 `scope: "plana"`가 붙는다(그 밖 값 ·
//   null은 FormatException). 프라나 작업은 단계 plana → complete, 단위 files, total 2, partial 없음이고 수는 그림 두 파일뿐이다
//   — 인식 준비가 끝났다는 뜻이 아니다.
// - R-13(XB F5b 제안 `debug/xb_f5_contract_20261119/` — 계약 대조용, 아직 contracts 밖): 전체 작업은 인식 · 프라나 뒤
//   `ui_images` 단계(`unit: "files"`, done/total은 이번 세대의 화면 그림 키 수)를 지난다. 화면 그림이 빠지면 complete
//   partial에만 `ui_assets_missing`이 붙는다(프라나 범위 작업 · 진행 중 · 성공에는 없다). status의 선택 키 `ui_images`는
//   게시 세대가 있을 때 ready · partial과 세대 · 출처 · 수(total = available + failed)를, 없을 때 missing · stale · unknown ·
//   invalid와 모두 null을 준다([AssetUiImagesStatus]). 세대 manifest는 `ui_asset_generation.dart`가 읽는다.
// - R-28-UI(XB 2차 초안 `debug/xb_r28_resolution_20261123/`, 11-24 01:20 — 계약 대조용, 아직 contracts 밖): 1280×720이 아닌
//   16:9 창은 해상도 전용 인벤토리 제목 4파일을 사용자 PC에서 만든다. start `{"scope":"inventory_titles","resolution":{w,h}}`
//   ([AssetInventoryTitlesPreparation]). 이 작업의 job · snapshot · event · status `job`에는 `scope: "inventory_titles"`와
//   `resolution`이 함께 있고(다른 작업은 `resolution` 없음), 단계 catalog · complete, 단위 files, total 4, done ≤ 4, available
//   0 · 4, partial 없음, 수는 null · 0~4, 사유는 상태별 규칙이다. status `last_result`(전체 준비의 마지막 결과)에는 오지 않는다.
//   준비 오류 `unsupported_window_aspect_ratio`(details `{width, height}`)를 받는다. 판정식은 정수 `w*9 == h*16`, 픽셀
//   상한 `w*h ≤ 16,777,216`이다([AssetPrepareResolution]).
import 'dart:async';

import 'app_service.dart';
import 'planning_protocol_client.dart';

const assetPrepareStatusMethod = 'assets.prepare.status';

/// 1.0.1 A4 '1-30 기한'(I-T1 진단 요청 1-30 · MMC 02:07 · 03:20): `assets.prepare.status`는 설치본 발견 읽기라 느린 PC의
/// 첫 호출이 약 10초 걸려 기본 기한(10초)에 걸렸다. 읽기만 하는 요청이므로 기한을 30초로 둔다(부르는 세 갈래 — 그림 출처 ·
/// 준비 컨트롤러 · 프라나 자동 — 의 스스로 다시 시도는 그대로).
const assetPrepareStatusTimeout = Duration(seconds: 30);
const assetPrepareGameDirSetMethod = 'assets.prepare.game_dir.set';
const assetPrepareStartMethod = 'assets.prepare.start';
const assetPrepareCancelMethod = 'assets.prepare.cancel';
const assetPrepareSnapshotMethod = 'assets.prepare.snapshot';
const assetPrepareEventMethod = 'assets.prepare.event';

const assetPrepareMethods = {
  assetPrepareStatusMethod,
  assetPrepareGameDirSetMethod,
  assetPrepareStartMethod,
  assetPrepareCancelMethod,
  assetPrepareSnapshotMethod,
};

/// 계약 오류 코드 8개(schema `$defs.error.code` — R-28 `unsupported_window_aspect_ratio`는 XB 2차 초안, 계약 자리 확정 대기).
/// 이 밖의 코드는 프로토콜 오류다.
const assetPrepareErrorWireCodes = {
  'invalid_payload',
  'scanner_busy',
  'asset_prepare_busy',
  'invalid_game_dir',
  'asset_prepare_job_not_found',
  'asset_prepare_unavailable',
  'asset_prepare_io_error',
  'unsupported_window_aspect_ratio',
};

enum AssetGameDirSource {
  auto('auto'),
  user('user'),
  none('none');

  const AssetGameDirSource(this.wireName);
  final String wireName;

  static AssetGameDirSource fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown game folder source: $value'),
  );
}

/// 게임 폴더가 쓸 수 없는 이유(status `game_dir.reason`, `invalid_game_dir` 오류의 `details.reason`).
enum AssetGameDirReason {
  gameDirNotFound('game_dir_not_found'),
  notBlueArchive('not_blue_archive'),
  catalogMissing('catalog_missing'),
  catalogInvalid('catalog_invalid'),
  bundleRevisionMissing('bundle_revision_missing'),
  bundleRevisionInvalid('bundle_revision_invalid'),

  /// Catalog · Preload · GameData 세 BundleRevision이 서로 다르다.
  bundleRevisionMismatch('bundle_revision_mismatch'),
  gameDirUnreadable('game_dir_unreadable');

  const AssetGameDirReason(this.wireName);
  final String wireName;

  static AssetGameDirReason fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown game folder reason: $value'),
  );
}

/// 인식 캐시 상태. unknown · invalid · stale의 수 0은 "0개 추출 성공"이 아니다(failed는 null).
enum AssetCacheState {
  missing('missing'),
  unknown('unknown'),
  invalid('invalid'),
  stale('stale'),
  ready('ready'),

  /// 선택 아이콘 일부가 없다. 준비를 다시 하면 재시도한다.
  partial('partial');

  const AssetCacheState(this.wireName);
  final String wireName;

  static AssetCacheState fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown asset cache state: $value'),
  );
}

enum AssetPrepareJobState {
  running('running'),

  /// 취소 요청을 받았고 아직 끝나지 않았다(조작은 계속 busy).
  cancelling('cancelling'),
  succeeded('succeeded'),
  partial('partial'),
  failed('failed'),
  cancelled('cancelled');

  const AssetPrepareJobState(this.wireName);
  final String wireName;

  bool get isTerminal =>
      this != AssetPrepareJobState.running &&
      this != AssetPrepareJobState.cancelling;

  static AssetPrepareJobState fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown asset job state: $value'),
  );
}

enum AssetPrepareStage {
  validating('validating'),
  icons('icons'),
  sprites('sprites'),
  fonts('fonts'),

  /// F2N: 스캐너 필수 인식 자료 명세 점검(`unit: "files"`).
  catalog('catalog'),
  complete('complete'),

  /// X2AA: 프라나 그림 두 파일 준비(`unit: "files"`, 추출 뒤 · catalog 앞).
  plana('plana'),

  /// R-13: 화면 그림(초상 · 엘레프 · 아이템 · 장비) 세대 준비(`unit: "files"`, 인식 · 프라나 뒤).
  uiImages('ui_images');

  const AssetPrepareStage(this.wireName);
  final String wireName;

  static AssetPrepareStage fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown asset job stage: $value'),
  );
}

/// 작업 진행 단위(schema `job.unit`). catalog · plana 단계는 files, 추출 네 단계는 bundles, complete는 마지막 단계 것.
enum AssetPrepareUnit {
  bundles('bundles'),

  /// 명세 항목 점검 수(만든 그림 수가 아니다).
  files('files');

  const AssetPrepareUnit(this.wireName);
  final String wireName;

  static AssetPrepareUnit fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown asset job unit: $value'),
  );

  /// [stage]가 요구하는 단위. complete는 [previous](마지막 단계의 단위)를 둔다.
  static AssetPrepareUnit forStage(
    AssetPrepareStage stage,
    AssetPrepareUnit previous,
  ) => switch (stage) {
    AssetPrepareStage.catalog ||
    AssetPrepareStage.plana ||
    AssetPrepareStage.uiImages => AssetPrepareUnit.files,
    AssetPrepareStage.complete => previous,
    _ => AssetPrepareUnit.bundles,
  };
}

enum AssetPrepareReasonCode {
  assetsMissing('assets_missing'),

  /// F2N: 추출은 됐지만 스캐너 필수 인식 자료가 모자라 partial로 끝났다(수는 status `native`).
  nativeAssetsMissing('native_assets_missing'),
  cancelled('cancelled'),
  assetCacheInvalid('asset_cache_invalid'),
  assetExtractFailed('asset_extract_failed'),
  resultNotSaved('result_not_saved'),

  /// X2AA: 프라나 그림 원본을 찾지 못해 partial(그림 두 파일이 failed에 든다).
  planaAssetsMissing('plana_assets_missing'),

  /// X2AA: 설치본 프라나 원본이 구운 자료의 pin과 맞지 않아 partial.
  planaPinMismatch('plana_pin_mismatch'),

  /// R-13: 화면 그림 일부 · 전부를 준비하지 못했다(complete partial에만 — 키별 사유는 세대 manifest).
  uiAssetsMissing('ui_assets_missing');

  const AssetPrepareReasonCode(this.wireName);
  final String wireName;

  static AssetPrepareReasonCode fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown asset job reason: $value'),
  );
}

enum AssetPrepareEventKind { progress, terminal }

/// PA1: `assets.prepare.start` 범위. [full]은 예전 `{}` 그대로(인식 + 프라나 + native), [plana]는 `{"scope":"plana"}`,
/// R-28 [inventoryTitles]는 `{"scope":"inventory_titles","resolution":{…}}`.
enum AssetPrepareScope {
  full,

  /// 프라나 그림 두 파일만(인식 캐시 · native는 보지 않는다).
  plana,

  /// R-28: 한 창 크기의 인벤토리 제목 4파일만(전체 준비 · 프라나와 별개).
  inventoryTitles;

  /// start 요청 payload. [inventoryTitles]는 [resolution]이 있어야 하고, 다른 범위는 없어야 한다.
  Map<String, dynamic> toStartPayload([AssetPrepareResolution? resolution]) {
    if ((this == AssetPrepareScope.inventoryTitles) != (resolution != null)) {
      throw ArgumentError('resolution goes with the inventory_titles scope only');
    }
    return switch (this) {
      AssetPrepareScope.full => const {},
      AssetPrepareScope.plana => const {'scope': 'plana'},
      AssetPrepareScope.inventoryTitles => {
        'scope': 'inventory_titles',
        'resolution': resolution!.toWire(),
      },
    };
  }
}

/// R-28: 게임 창 클라이언트 크기(양의 정수). [isSupported]는 XB 계약의 판정식 그대로다.
class AssetPrepareResolution {
  const AssetPrepareResolution(this.width, this.height);

  /// 캡처 픽셀 상한(XB 2차 초안 — 지금 캡처와 같다).
  static const maxPixels = 16777216;

  final int width;
  final int height;

  /// 정확한 16:9(정수 `w*9 == h*16`, 오차 0)이고 픽셀 상한 안이다.
  bool get isSupported =>
      width >= 1 &&
      height >= 1 &&
      width * height <= maxPixels &&
      width * 9 == height * 16;

  factory AssetPrepareResolution.fromWire(Object? wire, String label) {
    final value = _object(wire, label);
    _requireKeys(value, const {'width', 'height'}, label);
    int side(String key) {
      final raw = value[key];
      if (raw is! int || raw < 1) {
        throw FormatException('$label.$key must be a positive integer');
      }
      return raw;
    }

    return AssetPrepareResolution(side('width'), side('height'));
  }

  Map<String, dynamic> toWire() => {'width': width, 'height': height};

  @override
  bool operator ==(Object other) =>
      other is AssetPrepareResolution &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => '$width×$height';
}

/// start payload를 검사한다: 정확히 `{}` · `{"scope":"plana"}` · `{"scope":"inventory_titles","resolution":{…}}`. 그 밖은
/// FormatException.
AssetPrepareScope parseAssetPrepareStartPayload(Object? payload) =>
    parseAssetPrepareStartRequest(payload).scope;

/// [parseAssetPrepareStartPayload]와 같고, 해상도 준비면 그 크기도 돌려준다.
({AssetPrepareScope scope, AssetPrepareResolution? resolution})
parseAssetPrepareStartRequest(Object? payload) {
  final value = _object(payload, 'start payload');
  if (value.isEmpty) return (scope: AssetPrepareScope.full, resolution: null);
  final titles = value.containsKey('resolution');
  _requireKeys(
    value,
    titles ? const {'scope', 'resolution'} : const {'scope'},
    'start payload',
  );
  final scope = _scopeFromWire(value['scope']);
  if ((scope == AssetPrepareScope.inventoryTitles) != titles) {
    throw const FormatException(
      'start payload resolution goes with inventory_titles only',
    );
  }
  return (
    scope: scope,
    resolution: titles
        ? AssetPrepareResolution.fromWire(
            value['resolution'],
            'start payload.resolution',
          )
        : null,
  );
}

/// 작업 · 요청의 선택 키 `scope`(값은 "plana" · "inventory_titles").
AssetPrepareScope _scopeFromWire(Object? value) => switch (value) {
  'plana' => AssetPrepareScope.plana,
  'inventory_titles' => AssetPrepareScope.inventoryTitles,
  _ => throw const FormatException(
    'scope must be "plana" or "inventory_titles" when supplied',
  ),
};

enum AssetPrepareErrorCode {
  invalidPayload('invalid_payload'),

  /// 스캔이 진행 중(일시정지 포함)이라 준비 · 폴더 변경을 받지 않는다.
  scannerBusy('scanner_busy'),

  /// 준비 · 폴더 변경이 진행 중이다. 스캔 시작도 이 코드로 거절된다.
  busy('asset_prepare_busy'),

  /// 폴더가 쓸 수 없다. 이유는 [AssetPrepareFailure.reason].
  invalidGameDir('invalid_game_dir'),

  /// 지금 작업이 아니다(재시작 뒤 옛 cursor 포함). status를 다시 읽는다.
  jobNotFound('asset_prepare_job_not_found'),
  unavailable('asset_prepare_unavailable'),
  ioError('asset_prepare_io_error'),

  /// R-28: 준비 요청의 창 크기가 16:9가 아니다([AssetPrepareFailure.resolution]).
  unsupportedAspectRatio('unsupported_window_aspect_ratio');

  const AssetPrepareErrorCode(this.wireName);
  final String wireName;
}

/// 백엔드 오류를 계약 코드로 해독한다. 계약 밖 오류면 null.
class AssetPrepareFailure {
  const AssetPrepareFailure(this.code, {this.reason, this.resolution});

  final AssetPrepareErrorCode code;
  final AssetGameDirReason? reason;

  /// R-28 `unsupported_window_aspect_ratio`의 details 크기(그 밖은 null).
  final AssetPrepareResolution? resolution;

  static AssetPrepareFailure? fromError(Object error) {
    if (error is! BackendRemoteException) return null;
    for (final code in AssetPrepareErrorCode.values) {
      if (code.wireName != error.code) continue;
      final rawReason = error.details?['reason'];
      AssetGameDirReason? reason;
      for (final item in AssetGameDirReason.values) {
        if (item.wireName == rawReason) reason = item;
      }
      AssetPrepareResolution? resolution;
      if (code == AssetPrepareErrorCode.unsupportedAspectRatio) {
        try {
          resolution = AssetPrepareResolution.fromWire(
            error.details,
            'error.details',
          );
        } on FormatException {
          resolution = null;
        }
      }
      return AssetPrepareFailure(
        code,
        reason: reason,
        resolution: resolution,
      );
    }
    return null;
  }
}

final _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');
final _dataVersionPattern = RegExp(r'^(jp|steam)-[a-z0-9][a-z0-9._-]*$');

bool _exactKeys(Map<dynamic, dynamic> value, Set<String> keys) =>
    value.length == keys.length && keys.every(value.containsKey);

Map<String, dynamic> _object(Object? value, String label) {
  if (value is! Map) throw FormatException('$label must be an object');
  return Map<String, dynamic>.from(value);
}

void _requireKeys(Map<String, dynamic> value, Set<String> keys, String label) {
  if (!_exactKeys(value, keys)) {
    throw FormatException(
      '$label keys must be ${keys.toList()..sort()} (got ${value.keys.toList()..sort()})',
    );
  }
}

String _boundedString(Object? value, String label, {int maxLength = 128}) {
  if (value is! String || value.isEmpty || value.runes.length > maxLength) {
    throw FormatException('$label must be a 1..$maxLength character string');
  }
  return value;
}

String? _nullableBoundedString(Object? value, String label) =>
    value == null ? null : _boundedString(value, label);

String? _nullableSha256(Object? value, String label) {
  if (value == null) return null;
  if (value is! String || !_sha256Pattern.hasMatch(value)) {
    throw FormatException('$label must be a lowercase sha256 or null');
  }
  return value;
}

int _count(Object? value, String label, {int minimum = 0}) {
  if (value is! int || value < minimum) {
    throw FormatException('$label must be an integer >= $minimum');
  }
  return value;
}

/// null은 "모름"으로 그대로 둔다(0으로 바꾸지 않는다).
int? _nullableCount(Object? value, String label) =>
    value == null ? null : _count(value, label);

bool _flag(Object? value, String label) {
  if (value is! bool) throw FormatException('$label must be a boolean');
  return value;
}

/// `game_dir.set`의 path(schema: null 또는 1..32767자, 백엔드는 공백뿐 · NUL도 거부).
String? _gameDirPath(Object? value) {
  if (value == null) return null;
  if (value is! String ||
      value.trim().isEmpty ||
      value.runes.length > 32767 ||
      value.contains('\u0000')) {
    throw const FormatException('path must be null or a nonempty path');
  }
  return value;
}

/// `assets.prepare.game_dir.set` 요청. null은 자동 탐색으로 되돌린다.
class AssetGameDirRequest {
  AssetGameDirRequest(String? path) : path = _gameDirPath(path);

  final String? path;

  Map<String, dynamic> toWire() => {'path': path};

  static AssetGameDirRequest fromWire(Object? wire) {
    final value = _object(wire, 'game_dir.set payload');
    _requireKeys(value, const {'path'}, 'game_dir.set payload');
    if (value['path'] != null && value['path'] is! String) {
      throw const FormatException('path must be null or a nonempty path');
    }
    return AssetGameDirRequest(value['path'] as String?);
  }
}

/// 작업 cursor(`start` 응답, `cancel` · `snapshot` 요청). generation은 정수만(boolean 거부).
class AssetPrepareJobRef {
  AssetPrepareJobRef({required String jobId, required int generation})
    : jobId = _boundedString(jobId, 'job_id'),
      generation = _count(generation, 'generation', minimum: 1);

  final String jobId;
  final int generation;

  factory AssetPrepareJobRef.fromWire(Object? wire) {
    final value = _object(wire, 'job cursor');
    _requireKeys(value, const {'job_id', 'generation'}, 'job cursor');
    final generation = value['generation'];
    if (generation is! int) {
      throw const FormatException('generation must be an integer');
    }
    return AssetPrepareJobRef(
      jobId: _boundedString(value['job_id'], 'job_id'),
      generation: generation,
    );
  }

  Map<String, dynamic> toWire() => {'job_id': jobId, 'generation': generation};

  bool matches(AssetPrepareJob job) =>
      job.jobId == jobId && job.generation == generation;

  @override
  bool operator ==(Object other) =>
      other is AssetPrepareJobRef &&
      other.jobId == jobId &&
      other.generation == generation;

  @override
  int get hashCode => Object.hash(jobId, generation);

  @override
  String toString() => 'AssetPrepareJobRef($jobId, $generation)';
}

class AssetGameDir {
  const AssetGameDir({
    required this.path,
    required this.source,
    required this.valid,
    required this.reason,
    required this.catalogSha256,
    required this.bundleRevision,
  });

  /// 고른 게임 폴더(없으면 null). 사용자 지정은 나중에 패치 · 이동으로 무효가 돼도 남는다.
  final String? path;
  final AssetGameDirSource source;
  final bool valid;
  final AssetGameDirReason? reason;
  final String? catalogSha256;
  final String? bundleRevision;

  factory AssetGameDir.fromWire(Object? wire) {
    final value = _object(wire, 'game_dir');
    _requireKeys(value, const {
      'path',
      'source',
      'valid',
      'reason',
      'catalog_sha256',
      'bundle_revision',
    }, 'game_dir');
    final path = value['path'];
    if (path != null &&
        (path is! String || path.isEmpty || path.runes.length > 32767)) {
      throw const FormatException('game_dir.path must be a path or null');
    }
    final reason = value['reason'];
    return AssetGameDir(
      path: path as String?,
      source: AssetGameDirSource.fromWire(value['source']),
      valid: _flag(value['valid'], 'game_dir.valid'),
      reason: reason == null ? null : AssetGameDirReason.fromWire(reason),
      catalogSha256: _nullableSha256(
        value['catalog_sha256'],
        'game_dir.catalog_sha256',
      ),
      bundleRevision: _nullableBoundedString(
        value['bundle_revision'],
        'game_dir.bundle_revision',
      ),
    );
  }

  Map<String, dynamic> toWire() => {
    'path': path,
    'source': source.wireName,
    'valid': valid,
    'reason': reason?.wireName,
    'catalog_sha256': catalogSha256,
    'bundle_revision': bundleRevision,
  };
}

class AssetCacheStatus {
  const AssetCacheStatus({
    required this.state,
    required this.catalogSha256,
    required this.bundleRevision,
    required this.icons,
    required this.sprites,
    required this.fonts,
    required this.failed,
  });

  final AssetCacheState state;
  final String? catalogSha256;
  final String? bundleRevision;
  final int icons;
  final int sprites;
  final int fonts;

  /// 없는 선택 아이콘 수. null은 모름(unknown · invalid · stale · missing).
  final int? failed;

  factory AssetCacheStatus.fromWire(Object? wire) {
    final value = _object(wire, 'cache');
    _requireKeys(value, const {
      'state',
      'catalog_sha256',
      'bundle_revision',
      'icons',
      'sprites',
      'fonts',
      'failed',
    }, 'cache');
    return AssetCacheStatus(
      state: AssetCacheState.fromWire(value['state']),
      catalogSha256: _nullableSha256(
        value['catalog_sha256'],
        'cache.catalog_sha256',
      ),
      bundleRevision: _nullableBoundedString(
        value['bundle_revision'],
        'cache.bundle_revision',
      ),
      icons: _count(value['icons'], 'cache.icons'),
      sprites: _count(value['sprites'], 'cache.sprites'),
      fonts: _count(value['fonts'], 'cache.fonts'),
      failed: _nullableCount(value['failed'], 'cache.failed'),
    );
  }

  Map<String, dynamic> toWire() => {
    'state': state.wireName,
    'catalog_sha256': catalogSha256,
    'bundle_revision': bundleRevision,
    'icons': icons,
    'sprites': sprites,
    'fonts': fonts,
    'failed': failed,
  };
}

/// F2N 스캐너 필수 인식 자료(native catalog) 상태(schema `$defs.native.state`).
enum AssetNativeState {
  unknown('unknown'),
  missing('missing'),
  invalid('invalid'),

  /// 필수 자료 일부가 없다(missing > 0). 이 상태로는 무이미지 배포가 스캐너를 만들지 않는다.
  partial('partial'),
  ready('ready');

  const AssetNativeState(this.wireName);
  final String wireName;

  /// partial · ready만 정수 수를 갖는다(unknown · missing · invalid는 네 수 모두 null).
  bool get hasCounts =>
      this == AssetNativeState.partial || this == AssetNativeState.ready;

  static AssetNativeState fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown native asset state: $value'),
  );
}

/// status `native`: 정확히 `state` · `required` · `available` · `missing` · `generated`. 어기면 [FormatException].
///
/// - unknown · missing · invalid: 네 수 모두 null(모름 — 0으로 보이지 않는다).
/// - partial · ready: 정수. required ≥ 1, available + missing = required, ready면 missing 0, partial이면 missing ≥ 1.
/// - generated는 이 PC에서 만들거나 복사한 필수 그림 · 글꼴 수다. [AssetCacheStatus]의 F2 수와 합치지 않는다.
class AssetNativeStatus {
  AssetNativeStatus({
    required this.state,
    required this.required,
    required this.available,
    required this.missing,
    required this.generated,
  }) {
    final counts = [required, available, missing, generated];
    if (!state.hasCounts) {
      if (counts.any((count) => count != null)) {
        throw FormatException(
          'native.${state.wireName} counts must all be null',
        );
      }
      return;
    }
    final total = required;
    final have = available;
    final lack = missing;
    final made = generated;
    if (total == null || have == null || lack == null || made == null) {
      throw FormatException(
        'native.${state.wireName} counts must all be integers',
      );
    }
    if (total < 1 || have < 0 || lack < 0 || made < 0) {
      throw const FormatException(
        'native.required must be >= 1 and other counts >= 0',
      );
    }
    if (have + lack != total) {
      throw const FormatException(
        'native.available + native.missing must equal native.required',
      );
    }
    if (state == AssetNativeState.ready && lack != 0) {
      throw const FormatException('native.ready requires missing 0');
    }
    if (state == AssetNativeState.partial && lack < 1) {
      throw const FormatException('native.partial requires missing > 0');
    }
  }

  /// 모름(백엔드가 아직 판단하지 않음). Dart 쪽 기본값으로만 쓴다 — wire 해독은 키 다섯 개를 모두 요구한다.
  const AssetNativeStatus.unknown()
    : state = AssetNativeState.unknown,
      required = null,
      available = null,
      missing = null,
      generated = null;

  final AssetNativeState state;
  final int? required;
  final int? available;
  final int? missing;
  final int? generated;

  /// 스캐너 필수 자료가 모두 있다. `cache.ready`(F2 보조 추출)와 다르다.
  bool get ready => state == AssetNativeState.ready;

  factory AssetNativeStatus.fromWire(Object? wire) {
    final value = _object(wire, 'native');
    _requireKeys(value, const {
      'state',
      'required',
      'available',
      'missing',
      'generated',
    }, 'native');
    return AssetNativeStatus(
      state: AssetNativeState.fromWire(value['state']),
      required: _nullableCount(value['required'], 'native.required'),
      available: _nullableCount(value['available'], 'native.available'),
      missing: _nullableCount(value['missing'], 'native.missing'),
      generated: _nullableCount(value['generated'], 'native.generated'),
    );
  }

  Map<String, dynamic> toWire() => {
    'state': state.wireName,
    'required': required,
    'available': available,
    'missing': missing,
    'generated': generated,
  };
}

/// X2AA status `plana`의 상태(`contracts/plana-assets-v1.schema.json` `$defs.status.state`).
enum AssetPlanaState {
  ready('ready'),

  /// 구운 자료나 설치본 원본 · 준비한 그림이 없다(대사 띠만).
  missing('missing'),

  /// 설치본 원본이 구운 자료의 pin과 맞지 않는다(대사 띠만).
  pinMismatch('pin_mismatch');

  const AssetPlanaState(this.wireName);
  final String wireName;

  static AssetPlanaState fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown plana asset state: $value'),
  );
}

const _planaStatusKeys = {
  'format_version',
  'state',
  'reason',
  'source_pin_id',
  'expected_source',
  'actual_source',
  'required',
  'available',
  'failed',
  'bundle',
  'texture',
  'atlas',
};

const _planaReasons = {
  'ready',
  'bundle_missing',
  'bundle_invalid',
  'installation_missing',
  'assets_not_prepared',
  'installation_changed',
  'cache_invalid',
  'cache_unowned',
  'installed_source_mismatch',
  'preparation_failed',
  'cancelled',
};

/// status `plana`(구운 manifest가 있을 때만 오는 선택 키): 상태와 그림 두 파일의 수만 둔다. wire는 schema
/// `$defs.status` 그대로 엄격히 검사하지만(12키 · pin · source · 경로 꼴 · 상태별 규칙), 경로(bundle · texture · atlas)와
/// pin은 담지 않는다 — 첫 실행 화면은 '프라나 그림' 한 줄만 쓴다. 검사 실패 문구에도 값(경로)을 넣지 않는다.
class AssetPlanaStatus {
  const AssetPlanaStatus({
    required this.state,
    required this.required,
    required this.available,
    required this.failed,
    this.reason,
    this.sourcePinId,
  });

  final AssetPlanaState state;

  /// PA1: status 이유 코드(schema `reason` 11개 중 하나 — 자동 준비 자격 판단과 진단 한 줄에만 쓴다). Dart 쪽 대역이
  /// 넣지 않으면 null(모름).
  final String? reason;

  /// PA1: 구운 자료의 expected source pin id(sha256, 경로가 아니다). 모르면 null — 자동 준비를 하지 않는다.
  final String? sourcePinId;

  /// 준비할 그림 파일 수(계약상 2).
  final int required;

  /// 준비된 그림 파일 수(0 또는 2).
  final int available;

  /// 준비하지 못한 그림 파일 수(0 · 2, 준비를 시도하지 않았으면 null — 모름).
  final int? failed;

  bool get ready => state == AssetPlanaState.ready;

  factory AssetPlanaStatus.fromWire(Object? wire) {
    final value = _object(wire, 'plana');
    _requireKeys(value, _planaStatusKeys, 'plana');
    if (value['format_version'] != 1) {
      throw const FormatException('plana.format_version must be 1');
    }
    final state = AssetPlanaState.fromWire(value['state']);
    final reason = value['reason'];
    if (!_planaReasons.contains(reason)) {
      throw const FormatException('Unknown plana asset reason');
    }
    final pin = value['source_pin_id'];
    if (pin != null && (pin is! String || !_sha256Pattern.hasMatch(pin))) {
      throw const FormatException(
        'plana.source_pin_id must be a sha256 or null',
      );
    }
    final expected = _planaSource(value['expected_source'], 'expected_source');
    final actual = _planaSource(value['actual_source'], 'actual_source');
    final ready = state == AssetPlanaState.ready;
    final bundle = _planaBundle(value['bundle'], strict: ready);
    final texture = _planaFile(
      value['texture'],
      'texture',
      dimensions: true,
      strict: ready,
    );
    final atlas = _planaFile(value['atlas'], 'atlas', strict: ready);
    if (value['required'] != 2) {
      throw const FormatException('plana.required must be 2');
    }
    final available = value['available'];
    if (available != 0 && available != 2) {
      throw const FormatException('plana.available must be 0 or 2');
    }
    final failed = value['failed'];
    if (failed != null && failed != 0 && failed != 2) {
      throw const FormatException('plana.failed must be null, 0 or 2');
    }
    switch (state) {
      case AssetPlanaState.ready:
        if (reason != 'ready' ||
            available != 2 ||
            failed != 0 ||
            pin == null ||
            !expected ||
            !actual ||
            !bundle ||
            !texture ||
            !atlas) {
          throw const FormatException(
            'plana.ready needs reason ready, 2 / 0 files, a pin, sources and paths',
          );
        }
      case AssetPlanaState.missing || AssetPlanaState.pinMismatch:
        if (available != 0 || texture || atlas) {
          throw FormatException(
            'plana.${state.wireName} needs 0 files and no texture or atlas',
          );
        }
        if (state == AssetPlanaState.pinMismatch &&
            ((reason != 'bundle_invalid' &&
                    reason != 'installed_source_mismatch') ||
                failed != 2)) {
          throw const FormatException(
            'plana.pin_mismatch needs a source mismatch reason and 2 failed',
          );
        }
    }
    return AssetPlanaStatus(
      state: state,
      required: 2,
      available: available as int,
      failed: failed as int?,
      reason: reason as String,
      sourcePinId: pin as String?,
    );
  }
}

const _planaSourceKeys = {
  'skel_sha256',
  'atlas_text_sha256',
  'texture_raw_sha256',
  'texture_width',
  'texture_height',
  'texture_format',
  'texture_raw_bytes',
  'mip_count',
};

bool _planaInt(Object? value, int minimum, int maximum) =>
    value is int && value >= minimum && value <= maximum;

bool _planaHashes(Map<dynamic, dynamic> value, List<String> keys) =>
    keys.every((key) {
      final hash = value[key];
      return hash is String && _sha256Pattern.hasMatch(hash);
    });

/// source pin 객체를 검사한다. null이면 false, 맞는 객체면 true.
bool _planaSource(Object? value, String label) {
  if (value == null) return false;
  if (value is! Map ||
      !_exactKeys(value, _planaSourceKeys) ||
      !_planaHashes(value, const [
        'skel_sha256',
        'atlas_text_sha256',
        'texture_raw_sha256',
      ]) ||
      !_planaInt(value['texture_width'], 1, 16384) ||
      !_planaInt(value['texture_height'], 1, 16384) ||
      !_planaInt(value['texture_format'], 1, 256) ||
      !_planaInt(value['texture_raw_bytes'], 1, 268435456) ||
      !_planaInt(value['mip_count'], 1, 32)) {
    throw FormatException('plana.$label is invalid');
  }
  return true;
}

/// 경로 꼴(1..32767자, 제어 문자 없음 — ready면 DEL도 없음)만 본다. 값은 담지 않는다.
bool _planaPath(Object? value, {required bool strict}) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= 32767 &&
    !value.runes.any((rune) => rune < 0x20 || (strict && rune == 0x7f));

/// bundle 객체를 검사한다. null이면 false, 맞는 객체면 true.
bool _planaBundle(Object? value, {required bool strict}) {
  if (value == null) return false;
  const keys = {'manifest_path', 'geometry_path', 'clips_path'};
  if (value is! Map ||
      !_exactKeys(value, keys) ||
      !keys.every((key) => _planaPath(value[key], strict: strict))) {
    throw const FormatException('plana.bundle is invalid');
  }
  return true;
}

/// texture · atlas 객체를 검사한다. null이면 false, 맞는 객체면 true.
bool _planaFile(
  Object? value,
  String label, {
  bool dimensions = false,
  required bool strict,
}) {
  if (value == null) return false;
  final keys = {
    'path',
    'bytes',
    'sha256',
    if (dimensions) ...{'width', 'height'},
  };
  if (value is! Map ||
      !_exactKeys(value, keys) ||
      !_planaPath(value['path'], strict: strict) ||
      !_planaInt(value['bytes'], 1, 32000000) ||
      !_planaHashes(value, const ['sha256']) ||
      (dimensions &&
          (!_planaInt(value['width'], 1, 16384) ||
              !_planaInt(value['height'], 1, 16384)))) {
    throw FormatException('plana.$label is invalid');
  }
  return true;
}

/// 설치본 데이터 snapshot 메타(M6). 모두 nullable이고 `jp_update_required`는 항상 null이다(로컬 근거로 JP 갱신
/// 필요를 말하지 않는다). [steamMatchesSnapshot]도 로컬 비교일 뿐이다.
class AssetPrepareMetadata {
  const AssetPrepareMetadata({
    required this.dataVersionId,
    required this.dataSnapshotSha256,
    required this.steamBundleRevision,
    required this.steamMatchesSnapshot,
  });

  final String? dataVersionId;
  final String? dataSnapshotSha256;
  final String? steamBundleRevision;
  final bool? steamMatchesSnapshot;

  factory AssetPrepareMetadata.fromWire(Object? wire) {
    final value = _object(wire, 'metadata');
    _requireKeys(value, const {
      'data_version_id',
      'data_snapshot_sha256',
      'steam_bundle_revision',
      'steam_matches_snapshot',
      'jp_update_required',
    }, 'metadata');
    if (value['jp_update_required'] != null) {
      throw const FormatException('metadata.jp_update_required must be null');
    }
    final version = value['data_version_id'];
    if (version != null &&
        (version is! String || !_dataVersionPattern.hasMatch(version))) {
      throw const FormatException('metadata.data_version_id is invalid');
    }
    final matches = value['steam_matches_snapshot'];
    if (matches != null && matches is! bool) {
      throw const FormatException(
        'metadata.steam_matches_snapshot must be a boolean or null',
      );
    }
    return AssetPrepareMetadata(
      dataVersionId: version as String?,
      dataSnapshotSha256: _nullableSha256(
        value['data_snapshot_sha256'],
        'metadata.data_snapshot_sha256',
      ),
      steamBundleRevision: _nullableBoundedString(
        value['steam_bundle_revision'],
        'metadata.steam_bundle_revision',
      ),
      steamMatchesSnapshot: matches as bool?,
    );
  }

  Map<String, dynamic> toWire() => {
    'data_version_id': dataVersionId,
    'data_snapshot_sha256': dataSnapshotSha256,
    'steam_bundle_revision': steamBundleRevision,
    'steam_matches_snapshot': steamMatchesSnapshot,
    'jp_update_required': null,
  };
}

const _jobKeys = {
  'job_id',
  'generation',
  'sequence',
  'state',
  'stage',
  'done',
  'total',
  'unit',
  'created',
  'available',
  'reused',
  'failed',
  'reason_codes',
};

/// 작업 snapshot(status `job` · `last_result`, snapshot 응답, 이벤트 본문).
class AssetPrepareJob {
  AssetPrepareJob({
    required this.jobId,
    required this.generation,
    required this.sequence,
    required this.state,
    required this.stage,
    required this.done,
    required this.total,
    required this.created,
    required this.available,
    required this.reused,
    required this.failed,
    required List<AssetPrepareReasonCode> reasonCodes,
    this.unit = AssetPrepareUnit.bundles,
    this.scope = AssetPrepareScope.full,
    this.resolution,
  }) : reasonCodes = List.unmodifiable(reasonCodes) {
    if ((scope == AssetPrepareScope.inventoryTitles) != (resolution != null)) {
      throw const FormatException(
        'job.resolution goes with the inventory_titles scope only',
      );
    }
    if (scope == AssetPrepareScope.inventoryTitles) {
      _checkInventoryTitlesScope();
    }
    if (stage != AssetPrepareStage.complete &&
        unit != AssetPrepareUnit.forStage(stage, unit)) {
      throw FormatException(
        'job.unit ${unit.wireName} does not match stage ${stage.wireName}',
      );
    }
    if (scope == AssetPrepareScope.plana) _checkPlanaScope();
    if (reasonCodes.contains(AssetPrepareReasonCode.uiAssetsMissing) &&
        (stage != AssetPrepareStage.complete ||
            state != AssetPrepareJobState.partial ||
            scope != AssetPrepareScope.full)) {
      throw const FormatException(
        'ui_assets_missing needs a full-scope job that ended complete/partial',
      );
    }
  }

  /// PA1 schema `if required scope`: 단계 plana · complete, 단위 files, partial 없음, total 2, done ≤ 2, available 0 · 2,
  /// created · reused · failed는 null · 0 · 2.
  void _checkPlanaScope() {
    bool fileCount(int? value) => value == null || value == 0 || value == 2;
    if ((stage != AssetPrepareStage.plana &&
            stage != AssetPrepareStage.complete) ||
        unit != AssetPrepareUnit.files ||
        state == AssetPrepareJobState.partial ||
        total != 2 ||
        done > 2 ||
        (available != 0 && available != 2) ||
        !fileCount(created) ||
        !fileCount(reused) ||
        !fileCount(failed)) {
      throw const FormatException(
        'plana-scoped job needs stage plana/complete, files, total 2 and 0/2 counts',
      );
    }
  }

  /// R-28 schema `if required scope inventory_titles`: 단계 catalog · complete, 단위 files, partial 없음, total 4, done ≤ 4,
  /// available 0 · 4, 수는 null · 0~4. running · cancelling · succeeded는 사유 0, cancelled는 `cancelled`만, failed는 사유 1 이상
  /// (`cancelled` 없음)이고 사유는 5종(`assets_missing` · `asset_extract_failed` · `asset_cache_invalid` · `result_not_saved` ·
  /// `cancelled`)뿐이다.
  void _checkInventoryTitlesScope() {
    bool fileCount(int? value) => value == null || (value >= 0 && value <= 4);
    const allowed = {
      AssetPrepareReasonCode.assetsMissing,
      AssetPrepareReasonCode.assetExtractFailed,
      AssetPrepareReasonCode.assetCacheInvalid,
      AssetPrepareReasonCode.resultNotSaved,
      AssetPrepareReasonCode.cancelled,
    };
    final reasonsOk = switch (state) {
      AssetPrepareJobState.running ||
      AssetPrepareJobState.cancelling ||
      AssetPrepareJobState.succeeded => reasonCodes.isEmpty,
      AssetPrepareJobState.cancelled =>
        reasonCodes.length == 1 &&
            reasonCodes.single == AssetPrepareReasonCode.cancelled,
      AssetPrepareJobState.failed =>
        reasonCodes.isNotEmpty &&
            !reasonCodes.contains(AssetPrepareReasonCode.cancelled),
      AssetPrepareJobState.partial => false,
    };
    if ((stage != AssetPrepareStage.catalog &&
            stage != AssetPrepareStage.complete) ||
        unit != AssetPrepareUnit.files ||
        state == AssetPrepareJobState.partial ||
        total != 4 ||
        done > 4 ||
        (available != 0 && available != 4) ||
        !fileCount(created) ||
        !fileCount(reused) ||
        !fileCount(failed) ||
        !reasonCodes.every(allowed.contains) ||
        !reasonsOk) {
      throw const FormatException(
        'inventory_titles job needs stage catalog/complete, files, total 4, 0..4 counts and its reason rules',
      );
    }
  }

  /// start가 막 받아들여진 작업(백엔드 초기 snapshot과 같은 값). 프라나 범위는 plana 단계 · files · total 2로 시작한다.
  factory AssetPrepareJob.started(
    AssetPrepareJobRef ref, {
    AssetPrepareScope scope = AssetPrepareScope.full,
    AssetPrepareResolution? resolution,
  }) {
    if (scope == AssetPrepareScope.inventoryTitles) {
      return AssetPrepareJob(
        jobId: ref.jobId,
        generation: ref.generation,
        sequence: 0,
        state: AssetPrepareJobState.running,
        stage: AssetPrepareStage.catalog,
        done: 0,
        total: 4,
        created: null,
        available: 0,
        reused: null,
        failed: null,
        reasonCodes: const [],
        unit: AssetPrepareUnit.files,
        scope: scope,
        resolution: resolution,
      );
    }
    final plana = scope == AssetPrepareScope.plana;
    return AssetPrepareJob(
      jobId: ref.jobId,
      generation: ref.generation,
      sequence: 0,
      state: AssetPrepareJobState.running,
      stage: plana ? AssetPrepareStage.plana : AssetPrepareStage.validating,
      done: 0,
      total: plana ? 2 : null,
      created: null,
      available: 0,
      reused: null,
      failed: null,
      reasonCodes: const [],
      unit: plana ? AssetPrepareUnit.files : AssetPrepareUnit.bundles,
      scope: scope,
    );
  }

  final String jobId;
  final int generation;
  final int sequence;
  final AssetPrepareJobState state;
  final AssetPrepareStage stage;

  /// 이 단계에서 끝낸 수([unit] 단위 — 아이콘 수가 아니다).
  final int done;

  /// 이 단계의 분모([unit] 단위). null이면 분모 · % · 남은 시간을 숨긴다.
  final int? total;

  /// done/total의 단위. catalog 단계는 files(명세 항목 점검 수), 추출 단계는 bundles.
  final AssetPrepareUnit unit;

  /// 새로 만든 파일 수. null은 모름(진행 중, 또는 실패 · 취소로 셀 수 없음).
  final int? created;

  /// 검증 · 게시된 파일 수(처음 0).
  final int available;

  /// 이전 캐시에서 그대로 쓴 파일 수. null은 모름.
  final int? reused;

  /// 없는 선택 아이콘 수. null은 모름.
  final int? failed;
  final List<AssetPrepareReasonCode> reasonCodes;

  /// PA1: 작업 범위(wire 선택 키 `scope` — 프라나 작업에만 있다). 예전 · 전체 작업은 [AssetPrepareScope.full].
  final AssetPrepareScope scope;

  bool get planaScope => scope == AssetPrepareScope.plana;

  /// R-28: 해상도 전용 제목 준비 작업인가(첫 실행 · 설정의 전체 준비 진행에 넣지 않는다).
  bool get inventoryTitlesScope => scope == AssetPrepareScope.inventoryTitles;

  /// R-28: 이 작업이 준비하는 창 크기([inventoryTitles] 범위에만 있다).
  final AssetPrepareResolution? resolution;

  AssetPrepareJobRef get ref =>
      AssetPrepareJobRef(jobId: jobId, generation: generation);

  factory AssetPrepareJob.fromWire(Object? wire) {
    final value = _object(wire, 'job');
    _requireKeys(value, _jobKeysOf(value), 'job');
    return _jobFromChecked(value);
  }

  static AssetPrepareJob _jobFromChecked(Map<String, dynamic> value) {
    final rawReasons = value['reason_codes'];
    if (rawReasons is! List) {
      throw const FormatException('job.reason_codes must be a list');
    }
    final reasons = rawReasons
        .map(AssetPrepareReasonCode.fromWire)
        .toList(growable: false);
    if (reasons.toSet().length != reasons.length) {
      throw const FormatException('job.reason_codes must be unique');
    }
    final generation = value['generation'];
    if (generation is! int) {
      throw const FormatException('job.generation must be an integer');
    }
    return AssetPrepareJob(
      jobId: _boundedString(value['job_id'], 'job.job_id'),
      generation: _count(generation, 'job.generation', minimum: 1),
      sequence: _count(value['sequence'], 'job.sequence'),
      state: AssetPrepareJobState.fromWire(value['state']),
      stage: AssetPrepareStage.fromWire(value['stage']),
      done: _count(value['done'], 'job.done'),
      total: _nullableCount(value['total'], 'job.total'),
      created: _nullableCount(value['created'], 'job.created'),
      available: _count(value['available'], 'job.available'),
      reused: _nullableCount(value['reused'], 'job.reused'),
      failed: _nullableCount(value['failed'], 'job.failed'),
      reasonCodes: reasons,
      unit: AssetPrepareUnit.fromWire(value['unit']),
      scope: value.containsKey('scope')
          ? _scopeFromWire(value['scope'])
          : AssetPrepareScope.full,
      resolution: value.containsKey('resolution')
          ? AssetPrepareResolution.fromWire(
              value['resolution'],
              'job.resolution',
            )
          : null,
    );
  }

  Map<String, dynamic> toWire() => {
    'job_id': jobId,
    'generation': generation,
    'sequence': sequence,
    'state': state.wireName,
    'stage': stage.wireName,
    'done': done,
    'total': total,
    'unit': unit.wireName,
    'created': created,
    'available': available,
    'reused': reused,
    'failed': failed,
    'reason_codes': [for (final reason in reasonCodes) reason.wireName],
    if (planaScope) 'scope': 'plana',
    if (inventoryTitlesScope) 'scope': 'inventory_titles',
    if (resolution != null) 'resolution': resolution!.toWire(),
  };
}

/// job 키: 정해진 13개, 선택 키 `scope` · `resolution`이 있으면 그것까지(값 · 짝은 [AssetPrepareJob]이 본다).
Set<String> _jobKeysOf(Map<String, dynamic> value) => {
  ..._jobKeys,
  for (final optional in const ['scope', 'resolution'])
    if (value.containsKey(optional)) optional,
};

/// `assets.prepare.event`(작업 snapshot + event_kind). progress는 running · cancelling과 complete가 아닌 단계,
/// terminal은 끝난 상태와 complete 단계다(schema `allOf`). sequence는 1부터다.
///
/// [recovered]는 빈틈을 snapshot으로 메운 값이다(wire 이벤트가 아니라 snapshot cursor).
class AssetPrepareEvent {
  AssetPrepareEvent({
    required this.kind,
    required this.job,
    this.recovered = false,
  });

  /// 빈틈 복구 snapshot을 이벤트 자리에 둔다. 끝난 상태면 terminal로 본다.
  factory AssetPrepareEvent.recovered(AssetPrepareJob job) => AssetPrepareEvent(
    kind: job.state.isTerminal
        ? AssetPrepareEventKind.terminal
        : AssetPrepareEventKind.progress,
    job: job,
    recovered: true,
  );

  final AssetPrepareEventKind kind;
  final AssetPrepareJob job;
  final bool recovered;

  bool get isTerminal => kind == AssetPrepareEventKind.terminal;

  factory AssetPrepareEvent.fromWire(Object? wire) {
    final value = _object(wire, 'event payload');
    _requireKeys(value, {..._jobKeysOf(value), 'event_kind'}, 'event payload');
    final kind = switch (value['event_kind']) {
      'progress' => AssetPrepareEventKind.progress,
      'terminal' => AssetPrepareEventKind.terminal,
      final other => throw FormatException('Unknown asset event kind: $other'),
    };
    final job = AssetPrepareJob._jobFromChecked(
      Map<String, dynamic>.from(value)..remove('event_kind'),
    );
    final terminal = kind == AssetPrepareEventKind.terminal;
    if (job.sequence < 1 ||
        job.state.isTerminal != terminal ||
        (job.stage == AssetPrepareStage.complete) != terminal) {
      throw FormatException(
        'Asset event ${kind.name} has state ${job.state.wireName} / stage ${job.stage.wireName}',
      );
    }
    return AssetPrepareEvent(kind: kind, job: job);
  }

  Map<String, dynamic> toWire() => {'event_kind': kind.name, ...job.toWire()};
}

class AssetPrepareStatus {
  const AssetPrepareStatus({
    required this.gameDir,
    required this.cache,
    required this.busy,
    required this.scannerBusy,
    required this.job,
    required this.lastResult,
    required this.metadata,
    this.native = const AssetNativeStatus.unknown(),
    this.plana,
    this.uiImages,
  });

  final AssetGameDir gameDir;

  /// F2 보조 추출(아이콘 · 스캔용 그림 · 글꼴) 캐시. ready여도 스캐너 필수 자료가 다 있다는 뜻이 아니다([native]).
  final AssetCacheStatus cache;

  /// F2N 스캐너 필수 인식 자료. wire에서는 필수 키다(생성자 기본값 unknown은 Dart 시험 대역 호환용 — 모름).
  final AssetNativeStatus native;

  /// X2AA 프라나 그림(선택 키 — 구운 manifest가 없으면 null이고 예전 응답과 같다). 상태 · 수만 둔다.
  final AssetPlanaStatus? plana;

  /// R-13 화면 그림 세대(선택 키 — 없으면 null이고 예전 백엔드 응답이다).
  final AssetUiImagesStatus? uiImages;

  /// 준비나 폴더 변경이 실행 권한을 갖고 있다.
  final bool busy;

  /// 스캔(일시정지 포함)이 실행 권한을 갖고 있다.
  final bool scannerBusy;

  /// 지금 백엔드의 작업(없으면 null). 재시작 뒤에는 null — 옛 작업은 되살리지 않는다.
  final AssetPrepareJob? job;

  /// 저장된 마지막 끝난 결과(없으면 null).
  final AssetPrepareJob? lastResult;
  final AssetPrepareMetadata metadata;

  factory AssetPrepareStatus.fromWire(Object? wire) {
    final value = _object(wire, 'status');
    const keys = {
      'game_dir',
      'cache',
      'busy',
      'scanner_busy',
      'job',
      'last_result',
      'metadata',
      'native',
    };
    _requireKeys(value, {
      ...keys,
      for (final optional in const ['plana', 'ui_images'])
        if (value.containsKey(optional)) optional,
    }, 'status');
    return AssetPrepareStatus(
      gameDir: AssetGameDir.fromWire(value['game_dir']),
      cache: AssetCacheStatus.fromWire(value['cache']),
      busy: _flag(value['busy'], 'status.busy'),
      scannerBusy: _flag(value['scanner_busy'], 'status.scanner_busy'),
      job: value['job'] == null ? null : AssetPrepareJob.fromWire(value['job']),
      lastResult: value['last_result'] == null
          ? null
          : _lastResultFromWire(value['last_result']),
      metadata: AssetPrepareMetadata.fromWire(value['metadata']),
      native: AssetNativeStatus.fromWire(value['native']),
      plana: value.containsKey('plana')
          ? AssetPlanaStatus.fromWire(value['plana'])
          : null,
      uiImages: value.containsKey('ui_images')
          ? AssetUiImagesStatus.fromWire(value['ui_images'])
          : null,
    );
  }

  /// 예전 모양으로 쓴다. [plana]는 경로를 담지 않은 읽기 전용 요약이라 wire로 되돌리지 않는다.
  Map<String, dynamic> toWire() => {
    'game_dir': gameDir.toWire(),
    'cache': cache.toWire(),
    'busy': busy,
    'scanner_busy': scannerBusy,
    'job': job?.toWire(),
    'last_result': lastResult?.toWire(),
    'metadata': metadata.toWire(),
    'native': native.toWire(),
    if (uiImages != null) 'ui_images': uiImages!.toWire(),
  };
}

/// status `last_result`: 전체 준비의 마지막 결과다. R-28 해상도 제목 작업은 오지 않는다(XB 2차 초안).
AssetPrepareJob _lastResultFromWire(Object? wire) {
  final job = AssetPrepareJob.fromWire(wire);
  if (job.inventoryTitlesScope) {
    throw const FormatException(
      'status.last_result never carries an inventory_titles job',
    );
  }
  return job;
}

/// R-13 status `ui_images`의 상태.
enum AssetUiImagesState {
  /// 게시 세대가 있고 모든 키를 준비했다.
  ready('ready'),

  /// 게시 세대가 있고 일부(또는 전부) 키를 준비하지 못했다 — 빈 자리는 그림 자리로 둔다.
  partial('partial'),

  /// 게시 세대가 없다.
  missing('missing'),

  /// 출처(카탈로그 · 번들)나 UI 규칙이 바뀌어 게시 세대를 쓰지 않는다.
  stale('stale'),

  /// 게임 출처를 확인할 수 없다.
  unknown('unknown'),

  /// 게시 명세가 손상됐다.
  invalid('invalid');

  const AssetUiImagesState(this.wireName);
  final String wireName;

  /// 세대 · 출처 · 수가 있는 상태(ready · partial). 나머지는 모두 null이다.
  bool get published => this == ready || this == partial;

  static AssetUiImagesState fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown ui_images state: $value'),
  );
}

const _uiImagesKeys = {
  'state',
  'generation_sha256',
  'catalog_sha256',
  'bundle_revision',
  'recipe_sha256',
  'total',
  'available',
  'failed',
};

/// R-13 status `ui_images`(선택 키). ready · partial은 세대 · 출처 · 규칙 해시와 수(total ≥ 1, total = available + failed,
/// ready는 failed 0, partial은 failed ≥ 1)를, 그 밖 네 상태는 여덟 값 모두 null이다. 로컬 경로 · 파일 내용은 없다.
class AssetUiImagesStatus {
  const AssetUiImagesStatus._({
    required this.state,
    this.generationSha256,
    this.catalogSha256,
    this.bundleRevision,
    this.recipeSha256,
    this.total,
    this.available,
    this.failed,
  });

  final AssetUiImagesState state;

  /// 게시 세대 폴더 이름(`ui-assets/v1/<generation_sha256>/`) — 그 폴더 `manifest.json` 원본 바이트 SHA-256과 같다.
  final String? generationSha256;
  final String? catalogSha256;
  final String? bundleRevision;
  final String? recipeSha256;
  final int? total;
  final int? available;
  final int? failed;

  factory AssetUiImagesStatus.fromWire(Object? wire) {
    final value = _object(wire, 'ui_images');
    _requireKeys(value, _uiImagesKeys, 'ui_images');
    final state = AssetUiImagesState.fromWire(value['state']);
    if (!state.published) {
      if (_uiImagesKeys.any((key) => key != 'state' && value[key] != null)) {
        throw FormatException(
          'ui_images ${state.wireName} must have null generation, source and counts',
        );
      }
      return AssetUiImagesStatus._(state: state);
    }
    String sha(String key) {
      final digest = _nullableSha256(value[key], 'ui_images.$key');
      if (digest == null) {
        throw FormatException('ui_images.$key must be a sha256');
      }
      return digest;
    }

    final total = _count(value['total'], 'ui_images.total', minimum: 1);
    final available = _count(value['available'], 'ui_images.available');
    final failed = _count(
      value['failed'],
      'ui_images.failed',
      minimum: state == AssetUiImagesState.partial ? 1 : 0,
    );
    if (state == AssetUiImagesState.ready && failed != 0) {
      throw const FormatException('ui_images ready must have failed 0');
    }
    if (total != available + failed) {
      throw const FormatException(
        'ui_images.total must equal available + failed',
      );
    }
    return AssetUiImagesStatus._(
      state: state,
      generationSha256: sha('generation_sha256'),
      catalogSha256: sha('catalog_sha256'),
      bundleRevision: _boundedString(
        value['bundle_revision'],
        'ui_images.bundle_revision',
      ),
      recipeSha256: sha('recipe_sha256'),
      total: total,
      available: available,
      failed: failed,
    );
  }

  Map<String, dynamic> toWire() => {
    'state': state.wireName,
    'generation_sha256': generationSha256,
    'catalog_sha256': catalogSha256,
    'bundle_revision': bundleRevision,
    'recipe_sha256': recipeSha256,
    'total': total,
    'available': available,
    'failed': failed,
  };
}

/// `assets.prepare.cancel` 응답. [cancelRequested]가 true여도 terminal이 아니다(조작은 terminal까지 busy).
/// false면 이미 끝난 작업이다.
class AssetPrepareCancelResult {
  const AssetPrepareCancelResult({
    required this.job,
    required this.cancelRequested,
  });

  final AssetPrepareJobRef job;
  final bool cancelRequested;

  factory AssetPrepareCancelResult.fromWire(Object? wire) {
    final value = _object(wire, 'cancel response');
    _requireKeys(value, const {
      'job_id',
      'generation',
      'cancel_requested',
    }, 'cancel response');
    return AssetPrepareCancelResult(
      job: AssetPrepareJobRef.fromWire({
        'job_id': value['job_id'],
        'generation': value['generation'],
      }),
      cancelRequested: _flag(value['cancel_requested'], 'cancel_requested'),
    );
  }

  Map<String, dynamic> toWire() => {
    ...job.toWire(),
    'cancel_requested': cancelRequested,
  };
}

AssetPrepareJob parseAssetPrepareSnapshot(Object? wire) {
  final value = _object(wire, 'snapshot response');
  _requireKeys(value, const {'job'}, 'snapshot response');
  return AssetPrepareJob.fromWire(value['job']);
}

/// 요청 payload 검사(모르는 키 · boolean generation 거부). 틀리면 [FormatException].
void validateAssetPrepareRequestPayload(String method, Object? payload) {
  final value = _object(payload, '$method payload');
  switch (method) {
    case assetPrepareStatusMethod:
      _requireKeys(value, const <String>{}, '$method payload');
    case assetPrepareStartMethod:
      parseAssetPrepareStartPayload(value);
    case assetPrepareGameDirSetMethod:
      AssetGameDirRequest.fromWire(value);
    case assetPrepareCancelMethod || assetPrepareSnapshotMethod:
      AssetPrepareJobRef.fromWire(value);
    default:
      throw FormatException('Unknown asset preparation method: $method');
  }
}

/// 성공 응답 payload를 해독한다(메서드별). 틀리면 [FormatException].
Object parseAssetPrepareSuccessPayload(String method, Object? payload) =>
    switch (method) {
      assetPrepareStatusMethod ||
      assetPrepareGameDirSetMethod => AssetPrepareStatus.fromWire(payload),
      assetPrepareStartMethod => AssetPrepareJobRef.fromWire(payload),
      assetPrepareCancelMethod => AssetPrepareCancelResult.fromWire(payload),
      assetPrepareSnapshotMethod => parseAssetPrepareSnapshot(payload),
      _ => throw FormatException('Unknown asset preparation method: $method'),
    };

bool isValidAssetPrepareSuccessPayload(String method, Object? payload) {
  try {
    parseAssetPrepareSuccessPayload(method, payload);
    return true;
  } on Object {
    return false;
  }
}

/// 계약 오류 payload(`{error:{code,message,details}}`, details는 `{}` 또는 `{reason}`, R-28 `unsupported_window_aspect_ratio`만
/// `{width, height}` 양의 정수).
bool isValidAssetPrepareErrorPayload(Object? payload) {
  if (payload is! Map || !_exactKeys(payload, const {'error'})) return false;
  final error = payload['error'];
  if (error is! Map ||
      !_exactKeys(error, const {'code', 'message', 'details'}) ||
      !assetPrepareErrorWireCodes.contains(error['code']) ||
      error['message'] is! String) {
    return false;
  }
  final details = error['details'];
  if (details is! Map) return false;
  if (error['code'] == AssetPrepareErrorCode.unsupportedAspectRatio.wireName) {
    try {
      AssetPrepareResolution.fromWire(details, 'error.details');
      return true;
    } on FormatException {
      return false;
    }
  }
  if (details.isEmpty) return true;
  if (!_exactKeys(details, const {'reason'})) return false;
  return AssetGameDirReason.values.any(
    (item) => item.wireName == details['reason'],
  );
}

bool isValidAssetPrepareEventEnvelope(Object? message) {
  if (message is! Map ||
      !_exactKeys(message, const {'protocol', 'type', 'method', 'payload'}) ||
      message['protocol'] != 1 ||
      message['type'] != 'event' ||
      message['method'] != assetPrepareEventMethod) {
    return false;
  }
  try {
    AssetPrepareEvent.fromWire(message['payload']);
    return true;
  } on Object {
    return false;
  }
}

/// 계약 schema 전체(요청 · 응답 · 이벤트 봉투)와 같은 판정. 계약 fixture 왕복 시험이 쓴다.
bool isValidAssetPreparationProtocolMessage(Object? message) {
  if (message is! Map) return false;
  if (message['type'] == 'event') {
    return isValidAssetPrepareEventEnvelope(message);
  }
  if (!_exactKeys(message, const {
        'protocol',
        'id',
        'method',
        'type',
        'payload',
      }) ||
      message['protocol'] != 1 ||
      !assetPrepareMethods.contains(message['method'])) {
    return false;
  }
  final id = message['id'];
  if (id is! String || id.isEmpty || id.runes.length > 128) return false;
  final method = message['method'] as String;
  final payload = message['payload'];
  switch (message['type']) {
    case 'request':
      try {
        validateAssetPrepareRequestPayload(method, payload);
        return true;
      } on Object {
        return false;
      }
    case 'response':
      return isValidAssetPrepareSuccessPayload(method, payload) ||
          isValidAssetPrepareErrorPayload(payload);
    default:
      return false;
  }
}

enum AssetPrepareEventDecision {
  accepted,
  stale,
  duplicateOrOutOfOrder,
  snapshotRequired,
  afterTerminal,
}

/// 한 작업의 이벤트 cursor. 고른 job_id · generation에서 lastSequence+1만 받는다.
class AssetPrepareEventCursor {
  AssetPrepareEventCursor(this.job);

  final AssetPrepareJobRef job;
  int lastSequence = 0;
  bool terminal = false;

  AssetPrepareEventDecision consume(AssetPrepareEvent event) {
    if (!job.matches(event.job)) return AssetPrepareEventDecision.stale;
    if (terminal) return AssetPrepareEventDecision.afterTerminal;
    final sequence = event.job.sequence;
    if (sequence <= lastSequence) {
      return AssetPrepareEventDecision.duplicateOrOutOfOrder;
    }
    if (sequence != lastSequence + 1) {
      return AssetPrepareEventDecision.snapshotRequired;
    }
    lastSequence = sequence;
    if (event.isTerminal) terminal = true;
    return AssetPrepareEventDecision.accepted;
  }

  /// snapshot cursor를 권위값으로 받아들인다. 앞으로 나아갔으면 true.
  ///
  /// 끝난 상태의 snapshot은 cursor를 닫지 않는다: 백엔드는 끝난 상태를 기록한 뒤 terminal 이벤트를 다음 sequence로
  /// 내므로, 그 이벤트(사유 코드 포함)를 여전히 받는다.
  bool reconcile(AssetPrepareJob snapshot) {
    if (!job.matches(snapshot)) {
      throw const FormatException('Asset snapshot is for another job');
    }
    if (snapshot.sequence <= lastSequence) return false;
    lastSequence = snapshot.sequence;
    return true;
  }
}

/// start 경합 버퍼 · cursor 거르기 · 빈틈 snapshot 복구를 한곳에서 한다. Process와 Mock이 같은 규칙을 쓴다.
///
/// - start 응답 전에 온 이벤트는 start가 끝날 때까지 잡아 두었다가 그 작업 것만 순서대로 넣는다.
/// - 지금 작업 밖(옛 job · generation) · 중복 · terminal 뒤 이벤트는 버린다.
/// - 빈틈이면 snapshot을 한 번 요청하고, 그동안 온 이벤트는 잡아 두었다가 snapshot cursor 뒤의 것만 넣는다.
///   snapshot이 실패하면 cursor를 버리고 오류를 낸다(구독자는 status를 다시 읽는다).
/// - [reset](연결 끊김 · 재시작)은 cursor와 버퍼를 모두 버린다. 늦게 온 snapshot 응답은 버린다.
class AssetPrepareEventFilter {
  AssetPrepareEventFilter(this._snapshot);

  final Future<AssetPrepareJob> Function(AssetPrepareJobRef job) _snapshot;
  final StreamController<AssetPrepareEvent> _events =
      StreamController.broadcast();
  AssetPrepareEventCursor? _cursor;
  final List<AssetPrepareEvent> _startBuffer = [];
  final List<AssetPrepareEvent> _recoveryBuffer = [];
  int _pendingStarts = 0;
  bool _recovering = false;
  int _epoch = 0;

  Stream<AssetPrepareEvent> get events => _events.stream;

  AssetPrepareJobRef? get currentJob => _cursor?.job;

  void beginStart() => _pendingStarts += 1;

  /// start가 끝났다. [job]이 있으면 새 cursor로 바꾸고 잡아 둔 그 작업 이벤트를 넣는다.
  void endStart(AssetPrepareJobRef? job) {
    if (_pendingStarts > 0) _pendingStarts -= 1;
    if (job != null) {
      _epoch += 1;
      _recovering = false;
      _recoveryBuffer.clear();
      _cursor = AssetPrepareEventCursor(job);
    }
    if (_pendingStarts > 0) return;
    final buffered = List<AssetPrepareEvent>.of(_startBuffer)
      ..sort((a, b) => a.job.sequence.compareTo(b.job.sequence));
    _startBuffer.clear();
    for (final event in buffered) {
      add(event);
    }
  }

  /// 지금 작업이 없거나 다른 작업이면 [job]을 고른다(status에서 본 진행 중 작업에 붙을 때). snapshot cursor를 맞춘다.
  void adopt(AssetPrepareJob job) {
    final cursor = _cursor;
    if (cursor == null || cursor.job != job.ref) {
      _epoch += 1;
      _recovering = false;
      _recoveryBuffer.clear();
      _cursor = AssetPrepareEventCursor(job.ref)..reconcile(job);
      return;
    }
    cursor.reconcile(job);
  }

  void add(AssetPrepareEvent event) {
    if (_events.isClosed) return;
    final cursor = _cursor;
    if (_pendingStarts > 0 &&
        (cursor == null || !cursor.job.matches(event.job))) {
      _startBuffer.add(event);
      return;
    }
    if (cursor == null) return;
    if (_recovering) {
      if (cursor.job.matches(event.job)) _recoveryBuffer.add(event);
      return;
    }
    switch (cursor.consume(event)) {
      case AssetPrepareEventDecision.accepted:
        _events.add(event);
      case AssetPrepareEventDecision.snapshotRequired:
        _recoveryBuffer.add(event);
        unawaited(_recover(cursor));
      case AssetPrepareEventDecision.stale ||
          AssetPrepareEventDecision.duplicateOrOutOfOrder ||
          AssetPrepareEventDecision.afterTerminal:
        break;
    }
  }

  Future<void> _recover(AssetPrepareEventCursor cursor) async {
    _recovering = true;
    final epoch = _epoch;
    AssetPrepareJob snapshot;
    try {
      snapshot = await _snapshot(cursor.job);
      if (!cursor.job.matches(snapshot)) {
        throw const FormatException('Asset snapshot is for another job');
      }
    } catch (error, stackTrace) {
      if (epoch != _epoch || !identical(_cursor, cursor)) return;
      _recovering = false;
      _recoveryBuffer.clear();
      _cursor = null;
      if (!_events.isClosed) _events.addError(error, stackTrace);
      return;
    }
    if (epoch != _epoch || !identical(_cursor, cursor) || _events.isClosed) {
      return;
    }
    if (cursor.reconcile(snapshot)) {
      _events.add(AssetPrepareEvent.recovered(snapshot));
    }
    _recovering = false;
    final buffered = List<AssetPrepareEvent>.of(_recoveryBuffer)
      ..sort((a, b) => a.job.sequence.compareTo(b.job.sequence));
    _recoveryBuffer.clear();
    for (final event in buffered) {
      add(event);
    }
  }

  void reset() {
    _epoch += 1;
    _cursor = null;
    _startBuffer.clear();
    _recoveryBuffer.clear();
    _pendingStarts = 0;
    _recovering = false;
  }

  Future<void> close() async {
    reset();
    await _events.close();
  }
}

/// F2 준비 서비스 경계. Process와 Mock이 구현한다.
abstract interface class AssetPreparationService {
  /// 고른 작업의 받아들인 이벤트(거르기 · 빈틈 복구 뒤). 복구 실패는 오류로 온다 — status를 다시 읽는다.
  Stream<AssetPrepareEvent> get assetPrepareEvents;

  Future<AssetPrepareStatus> assetPrepareStatus();

  /// 사용자 폴더 지정(null = 자동 탐색으로 되돌림). 쓸 수 없는 폴더는 저장하지 않고 `invalid_game_dir`(이유 포함).
  Future<AssetPrepareStatus> setAssetGameDir(String? path);

  /// 명시적 시작. 진행 중이면 `asset_prepare_busy`, 스캔 중이면 `scanner_busy`, 폴더가 쓸 수 없으면 `invalid_game_dir`.
  /// PA1: [scope] plana는 `{"scope":"plana"}`(프라나 그림만 — 구운 자료가 없으면 `asset_prepare_unavailable`), 기본은 `{}`.
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  });

  Future<AssetPrepareCancelResult> cancelAssetPreparation(
    AssetPrepareJobRef job,
  );

  /// 지금 작업 snapshot. 이 cursor로 이벤트를 다시 맞춘다(옛 cursor면 `asset_prepare_job_not_found`).
  Future<AssetPrepareJob> assetPrepareSnapshot(AssetPrepareJobRef job);
}

/// R-28: 한 창 크기의 인벤토리 제목 4파일 준비(선택 기능 — 지원하는 서비스만 구현한다, 기존 대역은 그대로).
abstract interface class AssetInventoryTitlesPreparation {
  /// `{"scope":"inventory_titles","resolution":{…}}`. 16:9가 아니면 `unsupported_window_aspect_ratio`, 진행 중이면
  /// `asset_prepare_busy`, 스캔 중이면 `scanner_busy`. 진행 · 끝은 기존 `assets.prepare.event`(이 작업의 scope · resolution).
  Future<AssetPrepareJobRef> startInventoryTitlesPreparation(
    AssetPrepareResolution resolution,
  );
}

/// F2 service entry point, without breaking existing AppService test doubles.
extension AppServiceAssetPreparation on AppService {
  /// 준비를 지원하지 않는 서비스면 null.
  AssetPreparationService? get assetPreparation {
    final service = this;
    return service is AssetPreparationService
        ? service as AssetPreparationService
        : null;
  }
}

/// Process 쪽 RPC 5개와 이벤트 구독. [PlanningProtocolClient.assetPreparationEvents]만 듣는다(스캐너 이벤트와 분리).
class AssetPreparationProtocolClient
    implements AssetPreparationService, AssetInventoryTitlesPreparation {
  AssetPreparationProtocolClient(this._client) {
    _filter = AssetPrepareEventFilter(_snapshotWire);
    _subscription = _client.assetPreparationEvents.listen(_handleEnvelope);
    _client.connection.addListener(_handleConnection);
  }

  final PlanningProtocolClient _client;
  late final AssetPrepareEventFilter _filter;
  late final StreamSubscription<Map<String, dynamic>> _subscription;

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => _filter.events;

  void _handleConnection() {
    if (_client.connection.value != BackendConnection.connected) {
      _filter.reset();
    }
  }

  void _handleEnvelope(Map<String, dynamic> envelope) {
    // 봉투는 클라이언트가 이미 엄격히 검사했다.
    _filter.add(AssetPrepareEvent.fromWire(envelope['payload']));
  }

  Future<Object> _send(
    String method,
    Map<String, dynamic> payload, {
    Duration? timeout,
  }) async {
    validateAssetPrepareRequestPayload(method, payload);
    return parseAssetPrepareSuccessPayload(
      method,
      await _client.send(method, payload, timeout: timeout),
    );
  }

  Future<AssetPrepareJob> _snapshotWire(AssetPrepareJobRef job) async {
    final snapshot =
        await _send(assetPrepareSnapshotMethod, job.toWire())
            as AssetPrepareJob;
    if (!job.matches(snapshot)) {
      throw const FormatException('Asset snapshot is for another job');
    }
    return snapshot;
  }

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async =>
      await _send(
            assetPrepareStatusMethod,
            const {},
            timeout: assetPrepareStatusTimeout,
          )
          as AssetPrepareStatus;

  @override
  Future<AssetPrepareStatus> setAssetGameDir(String? path) async =>
      await _send(
            assetPrepareGameDirSetMethod,
            AssetGameDirRequest(path).toWire(),
          )
          as AssetPrepareStatus;

  @override
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  }) async {
    _filter.beginStart();
    AssetPrepareJobRef? job;
    try {
      job =
          await _send(assetPrepareStartMethod, scope.toStartPayload())
              as AssetPrepareJobRef;
      return job;
    } finally {
      _filter.endStart(job);
    }
  }

  @override
  Future<AssetPrepareJobRef> startInventoryTitlesPreparation(
    AssetPrepareResolution resolution,
  ) async {
    _filter.beginStart();
    AssetPrepareJobRef? job;
    try {
      job =
          await _send(
                assetPrepareStartMethod,
                AssetPrepareScope.inventoryTitles.toStartPayload(resolution),
              )
              as AssetPrepareJobRef;
      return job;
    } finally {
      _filter.endStart(job);
    }
  }

  @override
  Future<AssetPrepareCancelResult> cancelAssetPreparation(
    AssetPrepareJobRef job,
  ) async {
    final result =
        await _send(assetPrepareCancelMethod, job.toWire())
            as AssetPrepareCancelResult;
    if (result.job != job) {
      throw const FormatException('Asset cancel response is for another job');
    }
    return result;
  }

  @override
  Future<AssetPrepareJob> assetPrepareSnapshot(AssetPrepareJobRef job) async {
    final snapshot = await _snapshotWire(job);
    _filter.adopt(snapshot);
    return snapshot;
  }

  Future<void> dispose() async {
    _client.connection.removeListener(_handleConnection);
    await _subscription.cancel();
    await _filter.close();
  }
}
