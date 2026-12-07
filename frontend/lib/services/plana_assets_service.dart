// X2Z: 프라나 그림 자료 상태 `plana.assets.status`(contracts/plana-assets-v1.md · plana-assets-v1.schema.json).
//
// - 요청 payload `{}`, 읽기만. 응답은 schema `$defs.status` 그대로 엄격히 본다(12키 · format 1 · reason 11개 · pin · source
//   8키 범위 · bundle · texture · atlas 키와 경로 꼴 · 수 · 상태별 allOf). 하나라도 어긋나면 FormatException.
// - 경로(bundle 세 파일 · 텍스처 · atlas)는 그리기 입력으로만 모델에 둔다. 로그 · 오류 문구 · 신고 · status 문서에 쓰지 않는다:
//   FormatException 문구에 값을 넣지 않고, 모델의 toString은 상태 · 이유 코드만 보인다.
// - 오류 응답(`plana_unavailable` · `invalid_payload`, 옛 백엔드의 `unknown_method`)과 시간 초과는 호출한 쪽이 '그림 없음'으로
//   다룬다(튜토리얼은 대사 띠만 — 막히지 않는다).
// - Mock 기본은 missing(그림 없음, [PlanaAssetsStatus.mockMissing]).
import 'planning_protocol_client.dart';
import 'app_service.dart';

const planaAssetsStatusMethod = 'plana.assets.status';

/// 상태 요청 시간 한도(튜토리얼 시작을 막지 않는다 — 넘으면 대사 띠만).
const planaAssetsStatusTimeout = Duration(seconds: 10);

/// `plana.assets.status` 오류 코드(schema) + 옛 백엔드의 미지원.
const planaAssetsErrorWireCodes = {
  'invalid_payload',
  'plana_unavailable',
  'unknown_method',
};

enum PlanaAssetsState {
  ready('ready'),
  missing('missing'),
  pinMismatch('pin_mismatch');

  const PlanaAssetsState(this.wireName);
  final String wireName;
}

/// 이유 코드(schema `reason` enum 그대로).
const planaAssetsReasons = {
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

/// 구운 번들 세 파일의 로컬 경로(그리기 입력만).
class PlanaBundlePaths {
  const PlanaBundlePaths({
    required this.manifest,
    required this.geometry,
    required this.clips,
  });

  final String manifest;
  final String geometry;
  final String clips;

  @override
  String toString() => 'PlanaBundlePaths(…)';
}

/// 준비된 텍스처(그리기 입력만).
class PlanaTextureFile {
  const PlanaTextureFile({
    required this.path,
    required this.bytes,
    required this.sha256,
    required this.width,
    required this.height,
  });

  final String path;
  final int bytes;
  final String sha256;
  final int width;
  final int height;

  @override
  String toString() => 'PlanaTextureFile(${width}x$height)';
}

class PlanaAssetsStatus {
  const PlanaAssetsStatus({
    required this.state,
    required this.reason,
    required this.sourcePinId,
    required this.bundle,
    required this.texture,
  });

  /// Mock 기본: 그림 없음(번들도 없음).
  static const mockMissing = PlanaAssetsStatus(
    state: PlanaAssetsState.missing,
    reason: 'bundle_missing',
    sourcePinId: null,
    bundle: null,
    texture: null,
  );

  final PlanaAssetsState state;

  /// 이유 코드([planaAssetsReasons]) — 진단에는 이것만 쓴다.
  final String reason;
  final String? sourcePinId;
  final PlanaBundlePaths? bundle;

  /// ready일 때만 있다.
  final PlanaTextureFile? texture;

  bool get ready => state == PlanaAssetsState.ready;

  factory PlanaAssetsStatus.fromWire(Object? wire) {
    if (wire is! Map) {
      throw const FormatException('plana status: not an object');
    }
    final value = wire.cast<String, Object?>();
    if (!_exactKeys(value, _statusKeys)) {
      throw const FormatException('plana status: keys');
    }
    if (value['format_version'] != 1) {
      throw const FormatException('plana status: format_version must be 1');
    }
    final state = switch (value['state']) {
      'ready' => PlanaAssetsState.ready,
      'missing' => PlanaAssetsState.missing,
      'pin_mismatch' => PlanaAssetsState.pinMismatch,
      _ => throw const FormatException('plana status: unknown state'),
    };
    final reason = value['reason'];
    if (reason is! String || !planaAssetsReasons.contains(reason)) {
      throw const FormatException('plana status: unknown reason');
    }
    final pin = value['source_pin_id'];
    if (pin != null && !_isSha(pin)) {
      throw const FormatException('plana status: source_pin_id');
    }
    final expected = _source(value['expected_source'], 'expected_source');
    final actual = _source(value['actual_source'], 'actual_source');
    if (value['required'] != 2) {
      throw const FormatException('plana status: required must be 2');
    }
    final available = value['available'];
    if (available != 0 && available != 2) {
      throw const FormatException('plana status: available must be 0 or 2');
    }
    final failed = value['failed'];
    if (failed != null && failed != 0 && failed != 2) {
      throw const FormatException('plana status: failed must be null, 0 or 2');
    }
    final bundle = _bundle(value['bundle']);
    final texture = _texture(value['texture']);
    final atlas = _atlas(value['atlas']);
    switch (state) {
      case PlanaAssetsState.ready:
        if (reason != 'ready' ||
            available != 2 ||
            failed != 0 ||
            pin == null ||
            !expected ||
            !actual ||
            bundle == null ||
            texture == null ||
            !atlas) {
          throw const FormatException(
            'plana status: ready needs reason ready, 2 / 0 files, a pin, sources and paths',
          );
        }
      case PlanaAssetsState.missing || PlanaAssetsState.pinMismatch:
        if (available != 0 || texture != null || atlas) {
          throw const FormatException(
            'plana status: not ready needs 0 files and no texture or atlas',
          );
        }
        if (state == PlanaAssetsState.pinMismatch &&
            ((reason != 'bundle_invalid' &&
                    reason != 'installed_source_mismatch') ||
                failed != 2)) {
          throw const FormatException(
            'plana status: pin_mismatch needs a source mismatch reason and 2 failed',
          );
        }
    }
    return PlanaAssetsStatus(
      state: state,
      reason: reason,
      sourcePinId: pin as String?,
      bundle: bundle,
      texture: texture,
    );
  }

  @override
  String toString() => 'PlanaAssetsStatus(${state.wireName}, $reason)';
}

/// 성공 응답 모양이 맞는가(프로토콜 클라이언트의 응답 검사).
bool isValidPlanaAssetsStatusPayload(Map<String, dynamic> payload) {
  try {
    PlanaAssetsStatus.fromWire(payload);
    return true;
  } on FormatException {
    return false;
  }
}

abstract interface class PlanaAssetsService {
  /// `plana.assets.status`. 오류 응답 · 형식 오류 · 시간 초과는 예외로 온다.
  Future<PlanaAssetsStatus> planaAssetsStatus();
}

/// AppService가 프라나 그림 상태를 지원하면 그 서비스(아니면 null — 대사 띠만).
extension AppServicePlanaAssets on AppService {
  PlanaAssetsService? get planaAssets {
    final service = this;
    return service is PlanaAssetsService ? service as PlanaAssetsService : null;
  }
}

/// 실제 백엔드 연결.
class PlanaAssetsProtocolClient implements PlanaAssetsService {
  const PlanaAssetsProtocolClient(this._client);

  final PlanningProtocolClient _client;

  @override
  Future<PlanaAssetsStatus> planaAssetsStatus() async =>
      PlanaAssetsStatus.fromWire(
        await _client.send(
          planaAssetsStatusMethod,
          const {},
          timeout: planaAssetsStatusTimeout,
        ),
      );
}

const _statusKeys = {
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

const _sourceKeys = {
  'skel_sha256',
  'atlas_text_sha256',
  'texture_raw_sha256',
  'texture_width',
  'texture_height',
  'texture_format',
  'texture_raw_bytes',
  'mip_count',
};

final _shaPattern = RegExp(r'^[0-9a-f]{64}$');

/// 경로 꼴: 1..32767자, 제어 문자 · DEL 없음.
final _pathPattern = RegExp(r'^[^\u0000-\u001f\u007f]+$');

bool _isSha(Object? value) => value is String && _shaPattern.hasMatch(value);

bool _exactKeys(Map<String, Object?> value, Set<String> keys) =>
    value.length == keys.length && keys.every(value.containsKey);

bool _intIn(Object? value, int min, int max) =>
    value is int && value >= min && value <= max;

/// null이면 false, 맞는 source 객체면 true, 그 밖은 FormatException.
bool _source(Object? value, String label) {
  if (value == null) return false;
  if (value is! Map) throw FormatException('plana status: $label');
  final source = value.cast<String, Object?>();
  if (!_exactKeys(source, _sourceKeys) ||
      !_isSha(source['skel_sha256']) ||
      !_isSha(source['atlas_text_sha256']) ||
      !_isSha(source['texture_raw_sha256']) ||
      !_intIn(source['texture_width'], 1, 16384) ||
      !_intIn(source['texture_height'], 1, 16384) ||
      !_intIn(source['texture_format'], 1, 256) ||
      !_intIn(source['texture_raw_bytes'], 1, 268435456) ||
      !_intIn(source['mip_count'], 1, 32)) {
    throw FormatException('plana status: $label');
  }
  return true;
}

String _path(Object? value, String label) {
  if (value is! String ||
      value.length > 32767 ||
      !_pathPattern.hasMatch(value)) {
    throw FormatException('plana status: $label path');
  }
  return value;
}

PlanaBundlePaths? _bundle(Object? value) {
  if (value == null) return null;
  if (value is! Map) throw const FormatException('plana status: bundle');
  final bundle = value.cast<String, Object?>();
  if (!_exactKeys(bundle, const {
    'manifest_path',
    'geometry_path',
    'clips_path',
  })) {
    throw const FormatException('plana status: bundle keys');
  }
  return PlanaBundlePaths(
    manifest: _path(bundle['manifest_path'], 'bundle'),
    geometry: _path(bundle['geometry_path'], 'bundle'),
    clips: _path(bundle['clips_path'], 'bundle'),
  );
}

PlanaTextureFile? _texture(Object? value) {
  if (value == null) return null;
  if (value is! Map) throw const FormatException('plana status: texture');
  final texture = value.cast<String, Object?>();
  if (!_exactKeys(texture, const {
        'path',
        'bytes',
        'sha256',
        'width',
        'height',
      }) ||
      !_intIn(texture['bytes'], 1, 32000000) ||
      !_isSha(texture['sha256']) ||
      !_intIn(texture['width'], 1, 16384) ||
      !_intIn(texture['height'], 1, 16384)) {
    throw const FormatException('plana status: texture');
  }
  return PlanaTextureFile(
    path: _path(texture['path'], 'texture'),
    bytes: texture['bytes'] as int,
    sha256: texture['sha256'] as String,
    width: texture['width'] as int,
    height: texture['height'] as int,
  );
}

/// atlas는 그리기에 쓰지 않는다(UV는 구운 값) — 모양만 본다. 있으면 true.
bool _atlas(Object? value) {
  if (value == null) return false;
  if (value is! Map) throw const FormatException('plana status: atlas');
  final atlas = value.cast<String, Object?>();
  if (!_exactKeys(atlas, const {'path', 'bytes', 'sha256'}) ||
      !_intIn(atlas['bytes'], 1, 32000000) ||
      !_isSha(atlas['sha256'])) {
    throw const FormatException('plana status: atlas');
  }
  _path(atlas['path'], 'atlas');
  return true;
}
