// 배포 동기화(`tool/sync_windows_release.ps1`)의 백엔드 입력 선별:
// - R-KR-480789-PACK: 런타임이 별을 만들 때 여는 배치 JSON(`spec/weapon-growth-stars-v1.json`)은 배포 입력에 남긴다.
// - R-PACK-R18-SYNC: `asset_pack/` 전체 · 전투 DTO · `battle_rules/` · `asset_map/`은 뺀다. 재사용한 release 폴더에 그런
//   파일이나 이전 런타임의 설치 출처 기록이 남아 있으면 지문이 같아도 다시 만든다.
// - R-PACK-GATE4 2회째: 포장기가 거절하는 첫 실행 자산(백엔드 그림 · 인식 글자 배열 · 글꼴 · 마스크 4종 · 전술 이름 견본)도 뺀다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _script() => File('tool/sync_windows_release.ps1').readAsStringSync();

String _predicateBody() {
  final script = _script();
  final start = script.indexOf('function Test-BackendGenerationInput');
  expect(start, isNonNegative);
  final end = script.indexOf('\nfunction ', start + 1);
  return script.substring(start, end);
}

/// 함수 본문의 `$name = @( ... )` 목록에 적힌 따옴표 글자.
List<String> _list(String name) {
  final match = RegExp(
    '\\\$$name = @\\(([^)]*)\\)',
  ).firstMatch(_predicateBody());
  expect(match, isNotNull, reason: name);
  return RegExp(
    r"'([^']+)'",
  ).allMatches(match!.group(1)!).map((m) => m.group(1)!).toList();
}

/// PowerShell 함수와 같은 판정(대소문자 무시).
bool _omitted(String path) {
  final lower = path.toLowerCase();
  if (_list('prefixes').any((p) => lower.startsWith(p.toLowerCase()))) {
    return true;
  }
  if (_list('paths').any((p) => lower == p.toLowerCase())) return true;
  final leaf = lower.substring(lower.lastIndexOf('/') + 1);
  final dot = leaf.lastIndexOf('.');
  final extension = dot < 0 ? '' : leaf.substring(dot);
  if (_list('imageExtensions').contains(extension)) return true;
  if (lower.startsWith('assets/recognition/')) {
    if (_list('recognitionExtensions').contains(extension)) return true;
    if (_list('recognitionNames').contains(leaf)) return true;
  }
  return false;
}

void main() {
  test('the weapon star layout JSON ships with the backend runtime', () {
    expect(
      _omitted('assets/recognition/spec/weapon-growth-stars-v1.json'),
      isFalse,
    );
  });

  test('generation input art and font stay out of the release payload', () {
    for (final path in const [
      'assets/recognition/asset_pack/fonts/GyeonggiTitle-Bold.ttf',
      'assets/recognition/spec/sprites/Common_Icon_Formation_Star_2.png',
      'assets/recognition/spec/student-basic-skills-v1/art.png',
      'assets/recognition/spec/student-skill-menu-v1/backgrounds.png',
      'assets/recognition/spec/student-skill-menu-v1/max.png',
    ]) {
      expect(_omitted(path), isTrue, reason: path);
    }
  });

  test('R18: research and first-run inputs are not copied', () {
    for (final path in const [
      'assets/recognition/asset_pack/manifest.json',
      'assets/recognition/asset_pack/icons-01.zip',
      'core/battle_execution_dto.py',
      'data/battle_rules/v1/bosses/example.json',
      'data/asset_map/example.json',
    ]) {
      expect(_omitted(path), isTrue, reason: path);
    }
    for (final path in const [
      'core/battle_execution.py',
      'data/metadata/v1/student_catalog.json',
      'assets/recognition/spec/item-rarity-v1.json',
    ]) {
      expect(_omitted(path), isFalse, reason: path);
    }
  });

  test('assets the packager refuses are not copied (gate 4 retry)', () {
    for (final path in const [
      'assets/recognition/v1/templates/generated/student_basic_skills/levels.png',
      'assets/recognition/v1/templates/inventory_f9/Item_Icon_A.PNG',
      'assets/recognition/spec/inventory-quantity-rtl-v1.npz',
      'assets/recognition/v1/templates/generated/inventory/detail_name_masks.json',
      'assets/recognition/v1/templates/student_equipment/equipment_level_medium.ttf',
      'assets/recognition/v1/templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf',
      'assets/recognition/v1/templates/tactical_lobby/names/opponent_0.png',
      'assets/recognition/v1/templates/tactical_lobby/name_index.json',
      'assets/ui/example.webp',
    ]) {
      expect(_omitted(path), isTrue, reason: path);
    }
    for (final path in const [
      'assets/recognition/v1/manifest.json',
      'assets/recognition/v1/regions/item_regions.json',
      'assets/recognition/v1/templates/generated/student_static/v1/manifest.json',
      'assets/recognition/v1/templates/generated/student_static/v1/manifest.sha256',
      'assets/recognition/v1/templates/student_numeric_synthetic/renderer_spec.json',
      'assets/ui/display-art-v1.json',
      'data/metadata/v1/catalog.json',
    ]) {
      expect(_omitted(path), isFalse, reason: path);
    }
  });

  test('a reused release folder with omitted inputs is rebuilt', () {
    final script = _script();
    expect(script, contains('function Test-ReleaseBackendHasOmittedInputs'));
    expect(script, contains("direct_url.json"));
    expect(
      script,
      contains(
        '-not (Test-ReleaseBackendHasOmittedInputs (Join-Path \$bundleDestination "backend"))',
      ),
    );
    expect(script, contains(r'tools\build_portable_python.py'));
  });
}
