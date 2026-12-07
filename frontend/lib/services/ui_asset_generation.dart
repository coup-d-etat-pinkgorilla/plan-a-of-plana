// R-13 화면 그림 세대 manifest(XB F5b 제안 `debug/xb_f5_contract_20261119/ui-manifest-v1.schema.json` — 계약 대조용).
//
// 게시 세대는 사용자 루트 아래 `ui-assets/v1/<generation_sha256>/`이고, 그 폴더 `manifest.json`의 **원본 바이트** SHA-256이
// 폴더 이름과 같다. 파일은 키 그대로(`assets/...png`) 그 폴더 아래에 있다. 인식 폴더와는 따로다.
//
// 거부(FormatException — 그 세대는 쓰지 않는다): 원본 SHA 다름 · UTF-8 아님 · JSON 중복 키 · 키 집합 차이 · version ≠ 1 ·
// 해시 꼴 · 빈 entries · 키 경로 꼴(`assets/` 아래 네 묶음, 영숫자 · `_` · `-`, `.png`, 250자) · 대소문자만 다른 키 ·
// Windows 예약 장치명(CON · PRN · AUX · NUL · COM1-9 · LPT1-9) · 행 꼴(available: sha256 · bytes ≥ 1 / failed: 사유 5종).
// 파일을 읽을 때는 [AssetUiManifestEntry.accepts]로 길이 · SHA · PNG 시그니처를 다시 본다. 실패한 키 · 맞지 않는 파일은
// 그림 자리만 비우고 이름 · 수치는 그대로 보인다(화면 쪽 몫).
import 'dart:convert';

import 'asset_preparation_service.dart';
import 'sha256.dart';

/// 세대 폴더의 사용자 루트 기준 상대 위치.
String uiAssetGenerationDirectory(String generationSha256) =>
    'ui-assets/v1/$generationSha256';

/// 키 하나의 사용자 루트 기준 상대 위치(키는 [AssetUiManifest]가 검사한 것만 넣는다).
String uiAssetRelativePath(String generationSha256, String key) =>
    '${uiAssetGenerationDirectory(generationSha256)}/$key';

/// 실패 행의 사유(제안 manifest schema 5종).
enum AssetUiFailureReason {
  sourceMissing('source_missing'),
  sourceAmbiguous('source_ambiguous'),
  recipeMissing('recipe_missing'),
  decodeFailed('decode_failed'),
  integrityFailed('integrity_failed');

  const AssetUiFailureReason(this.wireName);
  final String wireName;

  static AssetUiFailureReason fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown ui asset failure: $value'),
  );
}

/// manifest 행 하나: 성공이면 [sha256] · [bytes], 실패면 [reason]만.
class AssetUiManifestEntry {
  const AssetUiManifestEntry.available({
    required String this.sha256,
    required int this.bytes,
  }) : reason = null;

  const AssetUiManifestEntry.failed(AssetUiFailureReason this.reason)
    : sha256 = null,
      bytes = null;

  final String? sha256;
  final int? bytes;
  final AssetUiFailureReason? reason;

  bool get available => reason == null;

  static const _pngSignature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

  /// 읽은 파일이 이 행과 맞는가(성공 행 · 길이 · SHA · PNG 시그니처). 디코딩 확인은 그리는 쪽이 한다.
  bool accepts(List<int> data) {
    if (!available || data.length != bytes) return false;
    for (var i = 0; i < _pngSignature.length; i++) {
      if (data.length <= i || data[i] != _pngSignature[i]) return false;
    }
    return sha256Hex(data) == sha256;
  }
}

final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final _keyPattern = RegExp(
  r'^assets/(?:(?:student_portraits|student_elephs|equipment_icons)/|item_icons/[A-Za-z0-9_-]+/)[A-Za-z0-9_-]+\.png$',
);
final _reservedName = RegExp(r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])$');

/// R-34: 정사각 배경의 키(XB `ui_art_sources.PLATES` · 화면 `codePlateKeys`와 같다). 위 네 묶음 꼴 밖이지만 이 키만은
/// 세대 manifest 행으로 받는다(만든 그림이 있으면 코드 판 대신 그린다). 그 밖의 같은 폴더 키는 여전히 거부다.
/// R-69: 애용품 분홍 판(`square_pink.png`)을 더해 8개다 — 만드는 목록(XB · MMC)에 같은 키로 한 줄이 더해진다.
const uiAssetPlateKeys = {
  'assets/item_backgrounds/square.png',
  'assets/item_backgrounds/square_purple.png',
  'assets/item_backgrounds/square_yellow.png',
  'assets/student_bond_backgrounds/square_blue.png',
  'assets/student_bond_backgrounds/square_purple.png',
  'assets/student_bond_backgrounds/square_yellow.png',
  'assets/studio_features/square.png',
  'assets/item_backgrounds/square_pink.png',
};

/// 게시 세대 manifest. [entries]의 키 순서는 받은 그대로다.
class AssetUiManifest {
  const AssetUiManifest._({
    required this.generationSha256,
    required this.catalogSha256,
    required this.bundleRevision,
    required this.recipeSha256,
    required this.entries,
  });

  final String generationSha256;
  final String catalogSha256;
  final String bundleRevision;
  final String recipeSha256;
  final Map<String, AssetUiManifestEntry> entries;

  int get availableCount => entries.values.where((e) => e.available).length;
  int get failedCount => entries.length - availableCount;

  /// [bytes]는 `manifest.json` 원본 바이트, [generationSha256]은 그 세대 폴더 이름(status `ui_images.generation_sha256`).
  factory AssetUiManifest.parse(
    List<int> bytes, {
    required String generationSha256,
  }) {
    if (!_sha256Pattern.hasMatch(generationSha256) ||
        sha256Hex(bytes) != generationSha256) {
      throw const FormatException(
        'ui manifest bytes do not match the generation',
      );
    }
    final String text;
    try {
      text = const Utf8Decoder().convert(bytes);
    } on FormatException {
      throw const FormatException('ui manifest is not UTF-8');
    }
    final Object? decoded = jsonDecode(text);
    _rejectDuplicateKeys(text);
    if (decoded is! Map) {
      throw const FormatException('ui manifest must be an object');
    }
    const keys = {
      'version',
      'catalog_sha256',
      'bundle_revision',
      'recipe_sha256',
      'entries',
    };
    if (decoded.length != keys.length || !keys.every(decoded.containsKey)) {
      throw const FormatException('ui manifest keys differ');
    }
    if (decoded['version'] != 1) {
      throw const FormatException('ui manifest version must be 1');
    }
    String sha(String key) {
      final value = decoded[key];
      if (value is! String || !_sha256Pattern.hasMatch(value)) {
        throw FormatException('ui manifest $key must be a sha256');
      }
      return value;
    }

    final revision = decoded['bundle_revision'];
    if (revision is! String ||
        revision.isEmpty ||
        revision.runes.length > 128) {
      throw const FormatException('ui manifest bundle_revision is invalid');
    }
    final rawEntries = decoded['entries'];
    if (rawEntries is! Map || rawEntries.isEmpty) {
      throw const FormatException(
        'ui manifest entries must be a nonempty object',
      );
    }
    final folded = <String>{};
    final entries = <String, AssetUiManifestEntry>{};
    for (final MapEntry(:key, :value) in rawEntries.entries) {
      final name = key as String;
      if (name.length > 250 ||
          !(_keyPattern.hasMatch(name) || uiAssetPlateKeys.contains(name))) {
        throw const FormatException('ui manifest key is not an asset path');
      }
      if (!folded.add(name.toLowerCase())) {
        throw const FormatException('ui manifest keys differ only by case');
      }
      for (final part in name.split('/')) {
        final stem = part.split('.').first.toLowerCase();
        if (_reservedName.hasMatch(stem)) {
          throw const FormatException('ui manifest key uses a device name');
        }
      }
      entries[name] = _entry(value);
    }
    return AssetUiManifest._(
      generationSha256: generationSha256,
      catalogSha256: sha('catalog_sha256'),
      bundleRevision: revision,
      recipeSha256: sha('recipe_sha256'),
      entries: Map.unmodifiable(entries),
    );
  }

  /// 이 manifest가 status `ui_images`(ready · partial)와 같은 세대 · 출처 · 규칙 · 수인가.
  bool matches(AssetUiImagesStatus status) =>
      status.state.published &&
      status.generationSha256 == generationSha256 &&
      status.catalogSha256 == catalogSha256 &&
      status.bundleRevision == bundleRevision &&
      status.recipeSha256 == recipeSha256 &&
      status.total == entries.length &&
      status.available == availableCount &&
      status.failed == failedCount;

  static AssetUiManifestEntry _entry(Object? value) {
    if (value is! Map) {
      throw const FormatException('ui manifest entry must be an object');
    }
    switch (value['status']) {
      case 'available':
        final sha256 = value['sha256'];
        final bytes = value['bytes'];
        if (value.length != 3 ||
            sha256 is! String ||
            !_sha256Pattern.hasMatch(sha256) ||
            bytes is! int ||
            bytes < 1) {
          throw const FormatException('ui manifest available entry is invalid');
        }
        return AssetUiManifestEntry.available(sha256: sha256, bytes: bytes);
      case 'failed':
        if (value.length != 2 || !value.containsKey('reason')) {
          throw const FormatException('ui manifest failed entry is invalid');
        }
        return AssetUiManifestEntry.failed(
          AssetUiFailureReason.fromWire(value['reason']),
        );
      default:
        throw const FormatException('ui manifest entry status is invalid');
    }
  }
}

/// 이미 문법이 맞는 JSON [text]에서 같은 객체 안의 중복 키를 거부한다(`jsonDecode`는 뒤 값을 조용히 남긴다).
void _rejectDuplicateKeys(String text) {
  final stack = <Set<String>?>[];
  var expectKey = false;
  var i = 0;
  while (i < text.length) {
    final c = text.codeUnitAt(i);
    if (c == 0x22) {
      final start = i++;
      while (text.codeUnitAt(i) != 0x22) {
        i += text.codeUnitAt(i) == 0x5c ? 2 : 1;
      }
      i++;
      if (expectKey) {
        final key = jsonDecode(text.substring(start, i)) as String;
        if (!stack.last!.add(key)) {
          throw const FormatException('ui manifest has a duplicate JSON key');
        }
        expectKey = false;
      }
      continue;
    }
    if (c == 0x7b) {
      stack.add(<String>{});
      expectKey = true;
    } else if (c == 0x5b) {
      stack.add(null);
      expectKey = false;
    } else if (c == 0x7d || c == 0x5d) {
      stack.removeLast();
      expectKey = false;
    } else if (c == 0x2c) {
      expectKey = stack.isNotEmpty && stack.last != null;
    }
    i++;
  }
}
