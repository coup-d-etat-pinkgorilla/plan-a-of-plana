// 메타데이터 관리 도구 ⑤ 세 번째 보기 "생성 검수(초안)" strict 계약(MTW, XB
// `contracts/developer-tools-metadata-generation-v1.schema.json` — MTW2 v2 바이트, 커밋 `18a8718ae`, CF 대조 통과
// 2026-11-14 11:24, 인계 `debug/xb_mtw3_connect_20261114/handoff.md` · `debug/xb_mtw2_contract_20261114/handoff.md`).
//
// A · B와 같은 방식이다: 요청은 exact `{version: 1, method, params}`이고 params 7개가 모두 있다(보내기 전에 계약 모양을 검사한다).
// 응답은 키 집합 · 타입 · null 위치 · 닫힌 enum(target 32 · 행 상태 3 · runtime_parity 3 · coverage 상태 3 · 사유 · basis 6 ·
// recipe kind 6 · pin root 2) · 상태 ↔ parity · recipe 종류 · basis 묶음 · `apply_supported: true` · cursor 2048 · 경로 패턴 ·
// 크기 한도가 어긋나면 [MmReadFormatException]이다. Page 사유는 3종([MmUnavailableReason.generationPage])만 받는다.
//
// schema보다 한 걸음 더 보는 것(semantic-reject 가운데 응답 하나만으로 볼 수 있는 것 — 인계의 runtime 규칙):
// - Page 안 행 id가 겹치지 않는다.
// - compose 층이 캔버스 밖으로 나가지 않는다(층 at + 층 size ≤ 캔버스 size — 서버 `check_row`와 같은 식).
// - 미리보기 `snapshot_id`가 Page `snapshot_id`와 같다.
// 요청과 묶인 대조(미리보기 `template_id` == 보낸 preview_id, snapshot == 보낸 snapshot)와 PNG 대조(base64 · SHA · IHDR 크기 · 한도)는
// 화면이 그리기 전에 한다(다르면 그림 차단 — 예외 아님, MMB와 같음). 픽셀 SHA는 대조하지 않는다(MMB와 같음 — 사실로만 보인다).
// recipe는 키 · 값 그대로 옮긴다(해석 · 실행 0).
// R-02(XB `debug/xb_rank_install_20261119/cf-handoff.md`): runtime_renderer 행은 두 갈래 중 하나다 — runtime_numeric recipe +
// `core.student_numeric_renderer`, 또는 tactical_rank recipe + `tools.export_tactical_rank_assets` + `target.tactical_rank`
// (schema `row` runtime_renderer `oneOf`). 갈래를 섞으면 계약 위반이다.
// 행 상태가 늘면(MTW12 `prepared_local`) [MmReadGenerationState]에 값 하나와 [_stateRule] 분기 하나만 더한다 — 상태 수 · 위치를
// 가정하지 않는다(facet은 "상태마다 정확히 하나", coverage counts 키는 "상태 집합과 같음"으로 본다).
part of 'mm_read_contract.dart';

/// 생성 검수 읽기 1 메서드 이름.
abstract final class MmReadMethodGeneration {
  static const get = 'metadata.manager.generation.get';

  static const all = [get];
}

/// 생성 검수 목록 한 번에 읽는 행 수(계약 최대는 [mmReadPageLimit]).
const mmGenerationPageLimit = 100;

/// 계약 수 최대(`2147483647`).
const mmGenerationCountMax = 2147483647;

/// 생성 정의 id(`^[a-z0-9_.-]{1,128}$`).
final _generationId = RegExp(r'^[a-z0-9_.-]{1,128}$');

/// 경로 핀 상대 경로: ASCII 구간 · `/` 구분 · 빈 구간 · `.` · `..` 없음(최대 512자).
final _generationPath = RegExp(
  r'^(?!\.{1,2}(?:/|$))[A-Za-z0-9_.-]+(?:/(?!\.{1,2}(?:/|$))[A-Za-z0-9_.-]+)*$',
);

/// 글꼴 초안 글자(제어 문자 없음).
final _generationText = RegExp(r'^[^\x00-\x1f\x7f]+$');

/// 비교 위치 32종(`target.*` — ⑤ facet id와 같은 꼴). `target.other`(미확인)는 이 계약에 없다.
const mmGenerationTargets = <String>[
  'target.student_portrait',
  'target.student_level',
  'target.relationship_rank',
  'target.weapon_level',
  'target.combat',
  'target.basic_skill',
  'target.level_menu',
  'target.skill_menu',
  'target.star',
  'target.potential',
  'target.attributes',
  'target.entry',
  'target.panel',
  'target.weapon_menu_level',
  'target.weapon_menu_star',
  'target.weapon_state',
  'target.equipment_level',
  'target.equipment_tier',
  'target.equipment_flag',
  'target.equipment_favorite',
  'target.equipment_control',
  'target.equipment_background',
  'target.inventory_grid',
  'target.inventory_count',
  'target.inventory_detail_icon',
  'target.inventory_detail_name',
  'target.inventory_detail_count',
  'target.inventory_page',
  'target.inventory_navigation',
  'target.tactical_student',
  'target.tactical_rank',
  'target.tactical_name',
];

final _generationTargetSet = Set<String>.unmodifiable(mmGenerationTargets);

/// [id]가 생성 검수 계약의 비교 위치 32종 가운데 하나인가.
bool mmGenerationIsTarget(String id) => _generationTargetSet.contains(id);

/// 행 상태(닫힌 enum). 상태가 늘면 값 하나 + [_stateRule] 분기 + 화면 문구만 더한다.
enum MmReadGenerationState {
  runtimeRenderer('runtime_renderer'),
  bankDecode('bank_decode'),
  draft('draft');

  const MmReadGenerationState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 실행 그림과의 동등 판정(`runtime_renderer`만 equal · different, 나머지는 not_checked).
enum MmReadGenerationParity {
  equal('equal'),
  different('different'),
  notChecked('not_checked');

  const MmReadGenerationParity(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 생성 근거 6종과 한국어 뜻(XB `labels.json` `basis` 표 그대로 프론트에 고정).
enum MmReadGenerationBasis {
  runtimeRenderer('core.student_numeric_renderer', '현재 실행 숫자 생성기와 동일한 생성 경로'),
  bankDecode(
    'registered_bitset_decode_not_new_font_synthesis',
    '등록된 비트 마스크 복원 · 새 글꼴 합성 아님',
  ),
  draftText(
    'draft_medium28_centered_not_game_geometry',
    '중앙 정렬 28px 글꼴 초안 · 게임 배치 미검증',
  ),
  draftStar(
    'extracted_star_art_draft32px_spacing36px',
    '추출한 별 원본 · 32px 크기와 36px 간격 초안',
  ),
  draftSprite(
    'extracted_sprite_draft96x80_not_runtime_roi',
    '추출 스프라이트 · 96×80 크기 초안 · 실행 ROI 아님',
  ),
  tacticalRank(
    'tools.export_tactical_rank_assets',
    '전술 순위 배포 생성기 · 등록된 그림과 픽셀 대조',
  );

  const MmReadGenerationBasis(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 비교 위치 하나의 커버리지 상태.
enum MmReadGenerationCoverageState {
  generated('generated'),
  existingRecognitionGenerator('existing_recognition_generator'),
  missingSource('missing_source');

  const MmReadGenerationCoverageState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 커버리지 사유 5종과 한국어 뜻(XB `labels.json` `coverage_reasons` 표 그대로).
enum MmReadGenerationCoverageReason {
  recipesAvailable(
    'generation_recipes_available',
    '검수용 생성 정의가 있습니다. 실기 통과를 뜻하지 않습니다.',
  ),
  existingInventoryGenerator(
    'existing_inventory_generator',
    '기존 ⑤ 템플릿 목록의 인벤토리 생성기를 사용합니다.',
  ),
  portraitMissing(
    'portrait_source_and_layout_missing',
    '학생 초상 원본과 합성 배치 연결이 필요합니다.',
  ),
  tacticalPortraitMissing(
    'tactical_portrait_source_and_layout_missing',
    '전술대항전 초상 원본과 합성 배치 연결이 필요합니다.',
  ),
  attributeMissing(
    'attribute_source_and_layout_missing',
    '속성 아이콘 원본과 합성 배치 연결이 필요합니다.',
  );

  const MmReadGenerationCoverageReason(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 미리보기 전용 사유(XB `labels.json` `preview_reasons` 표 그대로 — B 미리보기 사유와 wire는 같고 뜻 글은 이 계약 것).
enum MmReadGenerationPreviewReason {
  templatePreviewUnavailable(
    'template_preview_unavailable',
    '검수 이미지를 만들지 못했습니다.',
  );

  const MmReadGenerationPreviewReason(this.wire, this.text);

  final String wire;
  final String text;

  static final byWire = {for (final value in values) value.wire: value};
}

/// recipe 종류 6종.
enum MmReadGenerationRecipeKind {
  runtimeNumeric('runtime_numeric'),
  bank('bank'),
  text('text'),
  sprite('sprite'),
  compose('compose'),
  tacticalRank('tactical_rank');

  const MmReadGenerationRecipeKind(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 경로 핀 root 2종.
enum MmReadGenerationPinRoot {
  registered('registered'),
  extracted('extracted');

  const MmReadGenerationPinRoot(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 행 상태가 허용하는 parity · recipe 종류 · basis(schema `row` if/then 그대로).
({
  Set<MmReadGenerationParity> parity,
  Set<MmReadGenerationRecipeKind> kinds,
  Set<MmReadGenerationBasis> basis,
})
_stateRule(MmReadGenerationState state) => switch (state) {
  MmReadGenerationState.runtimeRenderer => (
    parity: const {
      MmReadGenerationParity.equal,
      MmReadGenerationParity.different,
    },
    kinds: const {
      MmReadGenerationRecipeKind.runtimeNumeric,
      MmReadGenerationRecipeKind.tacticalRank,
    },
    basis: const {
      MmReadGenerationBasis.runtimeRenderer,
      MmReadGenerationBasis.tacticalRank,
    },
  ),
  MmReadGenerationState.bankDecode => (
    parity: const {MmReadGenerationParity.notChecked},
    kinds: const {MmReadGenerationRecipeKind.bank},
    basis: const {MmReadGenerationBasis.bankDecode},
  ),
  MmReadGenerationState.draft => (
    parity: const {MmReadGenerationParity.notChecked},
    kinds: const {
      MmReadGenerationRecipeKind.text,
      MmReadGenerationRecipeKind.sprite,
      MmReadGenerationRecipeKind.compose,
    },
    basis: const {
      MmReadGenerationBasis.draftText,
      MmReadGenerationBasis.draftStar,
      MmReadGenerationBasis.draftSprite,
    },
  ),
};

/// 커버리지 상태가 허용하는 사유(schema `coverage_item` if/then 그대로).
Set<MmReadGenerationCoverageReason> _coverageReasons(
  MmReadGenerationCoverageState state,
) => switch (state) {
  MmReadGenerationCoverageState.generated => const {
    MmReadGenerationCoverageReason.recipesAvailable,
  },
  MmReadGenerationCoverageState.existingRecognitionGenerator => const {
    MmReadGenerationCoverageReason.existingInventoryGenerator,
  },
  MmReadGenerationCoverageState.missingSource => const {
    MmReadGenerationCoverageReason.portraitMissing,
    MmReadGenerationCoverageReason.tacticalPortraitMissing,
    MmReadGenerationCoverageReason.attributeMissing,
  },
};

/// 원본 없음 사유가 묶인 비교 위치(그 밖 사유는 null).
String? _coverageReasonTarget(MmReadGenerationCoverageReason reason) =>
    switch (reason) {
      MmReadGenerationCoverageReason.portraitMissing =>
        'target.student_portrait',
      MmReadGenerationCoverageReason.tacticalPortraitMissing =>
        'target.tactical_student',
      MmReadGenerationCoverageReason.attributeMissing => 'target.attributes',
      _ => null,
    };

/// 기존 ⑤ 인벤토리 생성기를 쓰는 비교 위치 3곳.
const _existingGeneratorTargets = {
  'target.inventory_grid',
  'target.inventory_detail_icon',
  'target.inventory_count',
};

// --- 모양 검사 -------------------------------------------------------------------

extension _ObjGeneration on _Obj {
  /// 생성 정의 id(`^[a-z0-9_.-]{1,128}$`).
  String generationId(String key) {
    final value = string(key);
    if (!_generationId.hasMatch(value)) {
      throw MmReadFormatException('${at(key)}: 생성 정의 id 모양이 아닙니다');
    }
    return value;
  }

  /// 비교 위치 32종 가운데 하나.
  String generationTarget(String key) {
    final value = string(key);
    if (!_generationTargetSet.contains(value)) {
      throw MmReadFormatException('${at(key)}: 비교 위치 32종이 아닙니다');
    }
    return value;
  }

  /// 0 ~ 2147483647 정수.
  int count(String key) => integer(key, max: mmGenerationCountMax);

  /// 정수 [length]개(각 [min] ~ [max]) 배열.
  List<int> ints(String key, int length, {required int min, required int max}) {
    final values = list(key);
    if (values.length != length) {
      throw MmReadFormatException('${at(key)}: 정수 $length개가 아닙니다');
    }
    return [
      for (final (index, value) in values.indexed)
        if (value is int && value >= min && value <= max)
          value
        else
          throw MmReadFormatException(
            '${at(key)}[$index]: $min ~ $max 정수가 아닙니다',
          ),
    ];
  }

  /// 크기 `[너비, 높이]`(각 1 ~ 2048).
  List<int> size(String key) => ints(key, 2, min: 1, max: mmReadPngMaxSide);

  /// 경로 핀.
  MmReadGenerationPin pin(String key) =>
      MmReadGenerationPin.fromJson(raw(key), at(key));
}

/// 표시용 값 글자: 받은 값 그대로(배열은 `[a, b]`).
String _generationValue(Object? value) => switch (value) {
  final List<Object?> list => '[${list.map(_generationValue).join(', ')}]',
  _ => '$value',
};

// --- data 꼴 -------------------------------------------------------------------

/// 경로 핀(root 2종 + 상대 경로 + SHA-256). 절대 경로 · `..` · 역슬래시 · 빈 구간은 계약 위반이다.
@immutable
class MmReadGenerationPin {
  const MmReadGenerationPin({
    required this.root,
    required this.path,
    required this.sha256,
  });

  factory MmReadGenerationPin.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'root', 'path', 'sha256'});
    final value = object.string('path');
    if (mmReadLength(value) > 512 || !_generationPath.hasMatch(value)) {
      throw MmReadFormatException('${object.at('path')}: 상대 경로 모양이 아닙니다');
    }
    return MmReadGenerationPin(
      root: object.choice('root', MmReadGenerationPinRoot.byWire),
      path: value,
      sha256: object.sha('sha256'),
    );
  }

  final MmReadGenerationPinRoot root;
  final String path;
  final String sha256;
}

/// 생성 정의(recipe). 종류별로 닫힌 꼴이고, 화면에는 키 · 값([entries])과 경로 핀([pins])으로만 옮긴다(해석 · 실행 0).
sealed class MmReadGenerationRecipe {
  const MmReadGenerationRecipe();

  /// [raw]의 `kind`로 종류를 고른다. 모르는 종류 · 키 집합 차이는 계약 위반이다.
  factory MmReadGenerationRecipe.fromJson(Object? raw, String path) {
    final kind = raw is Map ? raw['kind'] : null;
    return switch (kind is String
        ? MmReadGenerationRecipeKind.byWire[kind]
        : null) {
      MmReadGenerationRecipeKind.runtimeNumeric =>
        MmReadGenerationRuntimeNumeric.fromJson(raw, path),
      MmReadGenerationRecipeKind.bank => MmReadGenerationBank.fromJson(
        raw,
        path,
      ),
      MmReadGenerationRecipeKind.text => MmReadGenerationText.fromJson(
        raw,
        path,
      ),
      MmReadGenerationRecipeKind.sprite => MmReadGenerationSprite.fromJson(
        raw,
        path,
      ),
      MmReadGenerationRecipeKind.compose => MmReadGenerationCompose.fromJson(
        raw,
        path,
      ),
      MmReadGenerationRecipeKind.tacticalRank =>
        MmReadGenerationTacticalRank.fromJson(raw, path),
      null => throw MmReadFormatException(
        '$path.kind: recipe 종류 ${MmReadGenerationRecipeKind.values.map((kind) => kind.wire).join(' / ')} 중 하나가 아닙니다',
      ),
    };
  }

  MmReadGenerationRecipeKind get kind;

  /// 표시용 키 · 값(경로 핀 빼고, 받은 값 그대로).
  List<(String, String)> get entries;

  /// 경로 핀(키, 핀).
  List<(String, MmReadGenerationPin)> get pins;
}

/// `runtime_numeric`: 현재 실행 숫자 생성기 입력(글꼴 · spec 핀 + 자리).
final class MmReadGenerationRuntimeNumeric extends MmReadGenerationRecipe {
  const MmReadGenerationRuntimeNumeric({
    required this.numericField,
    required this.layoutWidth,
    required this.position,
    required this.digit,
    required this.fontSize,
    required this.font,
    required this.spec,
  });

  factory MmReadGenerationRuntimeNumeric.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'entry', 'font', 'spec'});
    object.constant('kind', MmReadGenerationRecipeKind.runtimeNumeric.wire);
    final entry = _Obj(object.raw('entry'), object.at('entry'), const {
      'numeric_field',
      'layout_width',
      'position',
      'digit',
      'font_size',
    });
    final field = entry.string('numeric_field');
    if (!const {
      'student_level',
      'weapon_level',
      'relationship_rank',
    }.contains(field)) {
      throw MmReadFormatException(
        '${entry.at('numeric_field')}: 실행 숫자 칸 3종이 아닙니다',
      );
    }
    final width = entry.integer('layout_width', min: 1, max: 3);
    final position = entry.integer('position', max: 2);
    if (position > width - 1) {
      throw MmReadFormatException(
        '${entry.at('position')}: 자리 수 $width보다 작아야 합니다',
      );
    }
    if (field != 'relationship_rank' && width > 2) {
      throw MmReadFormatException(
        '${entry.at('layout_width')}: $field는 두 자리까지입니다',
      );
    }
    final digit = entry.string('digit');
    if (!RegExp(r'^[0-9]$').hasMatch(digit)) {
      throw MmReadFormatException('${entry.at('digit')}: 숫자 한 자가 아닙니다');
    }
    return MmReadGenerationRuntimeNumeric(
      numericField: field,
      layoutWidth: width,
      position: position,
      digit: digit,
      fontSize: entry.integer('font_size', min: 1, max: 128),
      font: object.pin('font'),
      spec: object.pin('spec'),
    );
  }

  final String numericField;
  final int layoutWidth;
  final int position;
  final String digit;
  final int fontSize;
  final MmReadGenerationPin font;
  final MmReadGenerationPin spec;

  @override
  MmReadGenerationRecipeKind get kind =>
      MmReadGenerationRecipeKind.runtimeNumeric;

  @override
  List<(String, String)> get entries => [
    ('entry.numeric_field', numericField),
    ('entry.layout_width', '$layoutWidth'),
    ('entry.position', '$position'),
    ('entry.digit', digit),
    ('entry.font_size', '$fontSize'),
  ];

  @override
  List<(String, MmReadGenerationPin)> get pins => [
    ('font', font),
    ('spec', spec),
  ];
}

/// `bank`: 등록 비트 은행 한 항목(비트열 원문 대신 `record_sha256`).
final class MmReadGenerationBank extends MmReadGenerationRecipe {
  const MmReadGenerationBank({
    required this.source,
    required this.index,
    required this.field,
    required this.size,
    required this.recordSha256,
  });

  factory MmReadGenerationBank.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'kind',
      'source',
      'index',
      'field',
      'size',
      'record_sha256',
    });
    object.constant('kind', MmReadGenerationRecipeKind.bank.wire);
    final field = object.string('field');
    if (!const {
      'student_level',
      'weapon_level',
      'relationship_rank',
      'equipment_level',
    }.contains(field)) {
      throw MmReadFormatException('${object.at('field')}: 은행 칸 4종이 아닙니다');
    }
    return MmReadGenerationBank(
      source: object.pin('source'),
      index: object.integer('index', max: 100000),
      field: field,
      size: object.size('size'),
      recordSha256: object.sha('record_sha256'),
    );
  }

  final MmReadGenerationPin source;
  final int index;
  final String field;
  final List<int> size;
  final String recordSha256;

  @override
  MmReadGenerationRecipeKind get kind => MmReadGenerationRecipeKind.bank;

  @override
  List<(String, String)> get entries => [
    ('index', '$index'),
    ('field', field),
    ('size', _generationValue(size)),
    ('record_sha256', recordSha256),
  ];

  @override
  List<(String, MmReadGenerationPin)> get pins => [('source', source)];
}

/// `text`: 글꼴 문자열 초안.
final class MmReadGenerationText extends MmReadGenerationRecipe {
  const MmReadGenerationText({
    required this.size,
    required this.text,
    required this.font,
    required this.fontSize,
    required this.fill,
    required this.stroke,
    required this.outline,
    required this.shear,
  });

  factory MmReadGenerationText.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'kind',
      'size',
      'text',
      'font',
      'font_size',
      'fill',
      'stroke',
      'outline',
      'shear',
    });
    object.constant('kind', MmReadGenerationRecipeKind.text.wire);
    final text = object.string('text');
    if (text.isEmpty ||
        mmReadLength(text) > 128 ||
        !_generationText.hasMatch(text)) {
      throw MmReadFormatException('${object.at('text')}: 글자 모양이 아닙니다');
    }
    final shear = object.raw('shear');
    if (shear is! num || shear < -1 || shear > 1) {
      throw MmReadFormatException('${object.at('shear')}: -1 ~ 1 수가 아닙니다');
    }
    return MmReadGenerationText(
      size: object.size('size'),
      text: text,
      font: object.pin('font'),
      fontSize: object.integer('font_size', min: 1, max: 256),
      fill: object.ints('fill', 4, min: 0, max: 255),
      stroke: object.integer('stroke', max: 12),
      outline: object.ints('outline', 4, min: 0, max: 255),
      shear: shear,
    );
  }

  final List<int> size;
  final String text;
  final MmReadGenerationPin font;
  final int fontSize;
  final List<int> fill;
  final int stroke;
  final List<int> outline;

  /// 받은 수 그대로(정수 · 실수).
  final num shear;

  @override
  MmReadGenerationRecipeKind get kind => MmReadGenerationRecipeKind.text;

  @override
  List<(String, String)> get entries => [
    ('size', _generationValue(size)),
    ('text', text),
    ('font_size', '$fontSize'),
    ('fill', _generationValue(fill)),
    ('stroke', '$stroke'),
    ('outline', _generationValue(outline)),
    ('shear', '$shear'),
  ];

  @override
  List<(String, MmReadGenerationPin)> get pins => [('font', font)];
}

/// `tactical_rank`: 전술 순위 배포 생성기 입력(R-02). 표본은 글자 시트 또는 5 ~ 8위, 글꼴은 `extracted` 핀이다.
final class MmReadGenerationTacticalRank extends MmReadGenerationRecipe {
  const MmReadGenerationTacticalRank({
    required this.sample,
    required this.font,
  });

  factory MmReadGenerationTacticalRank.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'sample', 'font'});
    object.constant('kind', MmReadGenerationRecipeKind.tacticalRank.wire);
    final sample = object.string('sample');
    if (!samples.contains(sample)) {
      throw MmReadFormatException(
        '${object.at('sample')}: 전술 순위 표본 ${samples.join(' / ')} 중 하나가 아닙니다',
      );
    }
    final font = object.pin('font');
    if (font.root != MmReadGenerationPinRoot.extracted) {
      throw MmReadFormatException(
        '${object.at('font')}.root: 전술 순위 글꼴은 extracted 핀이어야 합니다',
      );
    }
    return MmReadGenerationTacticalRank(sample: sample, font: font);
  }

  /// schema `tactical_rank.sample` enum.
  static const samples = ['glyph_sheet', '5', '6', '7', '8'];

  final String sample;
  final MmReadGenerationPin font;

  @override
  MmReadGenerationRecipeKind get kind =>
      MmReadGenerationRecipeKind.tacticalRank;

  @override
  List<(String, String)> get entries => [('sample', sample)];

  @override
  List<(String, MmReadGenerationPin)> get pins => [('font', font)];
}

/// `sprite`: 추출 스프라이트 하나(크기 맞춤 초안).
final class MmReadGenerationSprite extends MmReadGenerationRecipe {
  const MmReadGenerationSprite({required this.size, required this.source});

  factory MmReadGenerationSprite.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'size', 'source'});
    object.constant('kind', MmReadGenerationRecipeKind.sprite.wire);
    return MmReadGenerationSprite(
      size: object.size('size'),
      source: object.pin('source'),
    );
  }

  final List<int> size;
  final MmReadGenerationPin source;

  @override
  MmReadGenerationRecipeKind get kind => MmReadGenerationRecipeKind.sprite;

  @override
  List<(String, String)> get entries => [('size', _generationValue(size))];

  @override
  List<(String, MmReadGenerationPin)> get pins => [('source', source)];
}

/// `compose`: 스프라이트 층 1 ~ 8개(한 단계 — 층 안 compose 0). 층은 캔버스 안이어야 한다.
final class MmReadGenerationCompose extends MmReadGenerationRecipe {
  const MmReadGenerationCompose({required this.size, required this.layers});

  factory MmReadGenerationCompose.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'size', 'layers'});
    object.constant('kind', MmReadGenerationRecipeKind.compose.wire);
    final size = object.size('size');
    final layers = object.list('layers');
    if (layers.isEmpty || layers.length > 8) {
      throw MmReadFormatException('${object.at('layers')}: 층이 1 ~ 8개가 아닙니다');
    }
    return MmReadGenerationCompose(
      size: size,
      layers: [
        for (final (index, item) in layers.indexed)
          () {
            final layerPath = '${object.at('layers')}[$index]';
            final layer = _Obj(item, layerPath, const {'at', 'recipe'});
            final at = layer.ints('at', 2, min: 0, max: 2047);
            final sprite = MmReadGenerationSprite.fromJson(
              layer.raw('recipe'),
              layer.at('recipe'),
            );
            for (var axis = 0; axis < 2; axis++) {
              if (at[axis] + sprite.size[axis] > size[axis]) {
                throw MmReadFormatException('$layerPath: 층이 캔버스 밖으로 나갑니다');
              }
            }
            return (at: at, sprite: sprite);
          }(),
      ],
    );
  }

  final List<int> size;
  final List<({List<int> at, MmReadGenerationSprite sprite})> layers;

  @override
  MmReadGenerationRecipeKind get kind => MmReadGenerationRecipeKind.compose;

  @override
  List<(String, String)> get entries => [
    ('size', _generationValue(size)),
    for (final (index, layer) in layers.indexed) ...[
      ('layers[$index].at', _generationValue(layer.at)),
      ('layers[$index].size', _generationValue(layer.sprite.size)),
    ],
  ];

  @override
  List<(String, MmReadGenerationPin)> get pins => [
    for (final (index, layer) in layers.indexed)
      ('layers[$index].source', layer.sprite.source),
  ];
}

/// 생성 검수 목록 한 행. 상태 ↔ parity · recipe 종류 · basis 묶음은 schema 그대로 본다.
@immutable
class MmReadGenerationRow {
  const MmReadGenerationRow({
    required this.id,
    required this.target,
    required this.label,
    required this.state,
    required this.parity,
    required this.basis,
    required this.recipe,
    required this.dimensions,
    required this.pngSha256,
    required this.pixelSha256,
    required this.status,
  });

  factory MmReadGenerationRow.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'target',
      'label',
      'state',
      'runtime_parity',
      'basis',
      'recipe',
      'resolution_id',
      'dimensions',
      'png_sha256',
      'pixel_sha256',
      'status',
    });
    if (object.raw('resolution_id') != null) {
      throw MmReadFormatException('${object.at('resolution_id')}: null이어야 합니다');
    }
    final state = object.choice('state', MmReadGenerationState.byWire);
    final parity = object.choice(
      'runtime_parity',
      MmReadGenerationParity.byWire,
    );
    final basis = object.choice('basis', MmReadGenerationBasis.byWire);
    final recipe = MmReadGenerationRecipe.fromJson(
      object.raw('recipe'),
      object.at('recipe'),
    );
    final rule = _stateRule(state);
    if (!rule.parity.contains(parity)) {
      throw MmReadFormatException(
        '${object.at('runtime_parity')}: ${state.wire} 행에 ${parity.wire}는 올 수 없습니다',
      );
    }
    if (!rule.kinds.contains(recipe.kind)) {
      throw MmReadFormatException(
        '${object.at('recipe')}: ${state.wire} 행에 ${recipe.kind.wire} recipe는 올 수 없습니다',
      );
    }
    if (!rule.basis.contains(basis)) {
      throw MmReadFormatException(
        '${object.at('basis')}: ${state.wire} 행에 ${basis.wire}는 올 수 없습니다',
      );
    }
    final target = object.generationTarget('target');
    final tacticalRecipe =
        recipe.kind == MmReadGenerationRecipeKind.tacticalRank;
    if (tacticalRecipe != (basis == MmReadGenerationBasis.tacticalRank)) {
      throw MmReadFormatException(
        '${object.at('basis')}: ${recipe.kind.wire} recipe에 ${basis.wire}는 올 수 없습니다',
      );
    }
    if (tacticalRecipe && target != 'target.tactical_rank') {
      throw MmReadFormatException(
        '${object.at('target')}: tactical_rank recipe는 target.tactical_rank 행에만 옵니다',
      );
    }
    return MmReadGenerationRow(
      id: object.generationId('id'),
      target: target,
      label: object.text('label'),
      state: state,
      parity: parity,
      basis: basis,
      recipe: recipe,
      dimensions: MmReadBDimensions.nullable(
        object.raw('dimensions'),
        object.at('dimensions'),
      ),
      pngSha256: object.nullableSha('png_sha256'),
      pixelSha256: object.nullableSha('pixel_sha256'),
      status: object.status('status'),
    );
  }

  final String id;
  final String target;
  final String label;
  final MmReadGenerationState state;
  final MmReadGenerationParity parity;
  final MmReadGenerationBasis basis;
  final MmReadGenerationRecipe recipe;
  final MmReadBDimensions? dimensions;

  /// 생성 전(고르지 않은 초안 · 은행 행)이면 null.
  final String? pngSha256;
  final String? pixelSha256;
  final MmReadStatus status;
}

/// 비교 위치 하나의 커버리지(검색 · 필터 · 페이지와 무관한 고정 요약).
@immutable
class MmReadGenerationCoverage {
  const MmReadGenerationCoverage({
    required this.target,
    required this.label,
    required this.counts,
    required this.state,
    required this.reason,
  });

  factory MmReadGenerationCoverage.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'target',
      'label',
      'counts',
      'state',
      'reason',
    });
    final target = object.generationTarget('target');
    final countsObject = _Obj(object.raw('counts'), object.at('counts'), {
      for (final state in MmReadGenerationState.values) state.wire,
    });
    final counts = {
      for (final state in MmReadGenerationState.values)
        state: countsObject.count(state.wire),
    };
    final state = object.choice('state', MmReadGenerationCoverageState.byWire);
    final reason = object.choice(
      'reason',
      MmReadGenerationCoverageReason.byWire,
    );
    if (!_coverageReasons(state).contains(reason)) {
      throw MmReadFormatException(
        '${object.at('reason')}: ${state.wire}에 ${reason.wire}는 올 수 없습니다',
      );
    }
    final reasonTarget = _coverageReasonTarget(reason);
    if (reasonTarget != null && reasonTarget != target) {
      throw MmReadFormatException(
        '${object.at('target')}: ${reason.wire}는 $reasonTarget에만 붙습니다',
      );
    }
    final anyCount = counts.values.any((count) => count > 0);
    switch (state) {
      case MmReadGenerationCoverageState.generated:
        if (!anyCount) {
          throw MmReadFormatException(
            '${object.at('counts')}: generated는 수가 하나 이상 1 이상이어야 합니다',
          );
        }
      case MmReadGenerationCoverageState.existingRecognitionGenerator:
        if (!_existingGeneratorTargets.contains(target)) {
          throw MmReadFormatException(
            '${object.at('target')}: 기존 ⑤ 생성기는 인벤토리 3곳에만 붙습니다',
          );
        }
        if (anyCount) {
          throw MmReadFormatException('${object.at('counts')}: 수가 모두 0이어야 합니다');
        }
      case MmReadGenerationCoverageState.missingSource:
        if (anyCount) {
          throw MmReadFormatException('${object.at('counts')}: 수가 모두 0이어야 합니다');
        }
    }
    return MmReadGenerationCoverage(
      target: target,
      label: object.text('label'),
      counts: Map.unmodifiable(counts),
      state: state,
      reason: reason,
    );
  }

  final String target;
  final String label;

  /// 행 상태 → 수(키 집합 = [MmReadGenerationState.values]).
  final Map<MmReadGenerationState, int> counts;
  final MmReadGenerationCoverageState state;
  final MmReadGenerationCoverageReason reason;
}

/// 필터 · 비교 위치 한 칸(id는 닫힌 값, label은 서버 한국어 문구, count는 서버 값).
@immutable
class MmReadGenerationFacet {
  const MmReadGenerationFacet({
    required this.id,
    required this.label,
    required this.count,
  });

  final String id;
  final String label;
  final int count;
}

/// facet 배열: [ids]의 값이 하나씩 정확히 한 번(순서는 서버 그대로).
List<MmReadGenerationFacet> _generationFacets(
  _Obj object,
  String key,
  List<String> ids,
) {
  final facets = [
    for (final (index, raw) in object.list(key).indexed)
      () {
        final facet = _Obj(raw, '${object.at(key)}[$index]', const {
          'id',
          'label',
          'count',
        });
        final id = facet.string('id');
        if (!ids.contains(id)) {
          throw MmReadFormatException('${facet.at('id')}: 닫힌 id가 아닙니다');
        }
        return MmReadGenerationFacet(
          id: id,
          label: facet.text('label'),
          count: facet.count('count'),
        );
      }(),
  ];
  final seen = {for (final facet in facets) facet.id};
  if (facets.length != ids.length || seen.length != ids.length) {
    throw MmReadFormatException(
      '${object.at(key)}: id ${ids.length}개가 하나씩 있어야 합니다',
    );
  }
  return facets;
}

/// 고른 생성 정의 미리보기(목록 availability와 따로 — 실패는 이 칸에만).
@immutable
class MmReadGenerationPreview {
  const MmReadGenerationPreview({
    required this.templateId,
    required this.snapshotId,
    required this.image,
    required this.status,
    required this.reasons,
  });

  factory MmReadGenerationPreview.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'template_id',
      'snapshot_id',
      'image',
      'status',
      'unavailable_reasons',
    });
    final reasons = [
      for (final (index, item) in object.list('unavailable_reasons').indexed)
        if (item is String &&
            MmReadGenerationPreviewReason.byWire[item] != null)
          MmReadGenerationPreviewReason.byWire[item]!
        else
          throw MmReadFormatException(
            '${object.at('unavailable_reasons')}[$index]: 미리보기 사유는 template_preview_unavailable 하나뿐입니다',
          ),
    ];
    if (reasons.length > 1) {
      throw MmReadFormatException(
        '${object.at('unavailable_reasons')}: 미리보기 사유는 많아야 1개입니다',
      );
    }
    final image = object.raw('image') == null
        ? null
        : MmReadBPng.fromJson(object.raw('image'), object.at('image'));
    if ((image == null) != reasons.isNotEmpty) {
      throw MmReadFormatException(
        '${object.at('unavailable_reasons')}: 그림이 없으면 사유 1개, 있으면 0개여야 합니다',
      );
    }
    return MmReadGenerationPreview(
      templateId: object.generationId('template_id'),
      snapshotId: object.sha('snapshot_id'),
      image: image,
      status: object.status('status'),
      reasons: List.unmodifiable(reasons),
    );
  }

  final String templateId;
  final String snapshotId;
  final MmReadBPng? image;
  final MmReadStatus status;
  final List<MmReadGenerationPreviewReason> reasons;
}

/// `generation.get` data. 검색 · 상태 · 비교 위치 · cursor는 rows(와 그 total · facet)에만 걸리고, coverage는 고정 요약이다.
@immutable
class MmReadGeneration {
  const MmReadGeneration({
    required this.rows,
    required this.total,
    required this.nextCursor,
    required this.filters,
    required this.categories,
    required this.coverage,
    required this.preview,
  });

  factory MmReadGeneration.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'apply_supported',
      'rows',
      'total',
      'next_cursor',
      'filters',
      'categories',
      'coverage',
      'preview',
    });
    object.constant('apply_supported', false);
    final rows = object.bounded(
      'rows',
      mmReadPageLimit,
      MmReadGenerationRow.fromJson,
    );
    final ids = {for (final row in rows) row.id};
    if (ids.length != rows.length) {
      throw MmReadFormatException('${object.at('rows')}: 행 id가 겹칩니다');
    }
    final next = object.cursor('next_cursor');
    if (next != null && next.isEmpty) {
      throw MmReadFormatException('${object.at('next_cursor')}: 빈 문자열입니다');
    }
    final coverage = object.objects(
      'coverage',
      MmReadGenerationCoverage.fromJson,
    );
    final covered = {for (final item in coverage) item.target};
    if (coverage.length != mmGenerationTargets.length ||
        covered.length != mmGenerationTargets.length) {
      throw MmReadFormatException(
        '${object.at('coverage')}: 비교 위치 32곳이 하나씩 있어야 합니다',
      );
    }
    return MmReadGeneration(
      rows: rows,
      total: object.count('total'),
      nextCursor: next,
      filters: _generationFacets(object, 'filters', [
        for (final state in MmReadGenerationState.values) state.wire,
      ]),
      categories: _generationFacets(object, 'categories', mmGenerationTargets),
      coverage: coverage,
      preview: object.raw('preview') == null
          ? null
          : MmReadGenerationPreview.fromJson(
              object.raw('preview'),
              object.at('preview'),
            ),
    );
  }

  final List<MmReadGenerationRow> rows;
  final int total;
  final String? nextCursor;

  /// 상태 facet(행 상태마다 하나 — 서버 순서).
  final List<MmReadGenerationFacet> filters;

  /// 비교 위치 facet(32곳 — 서버 순서).
  final List<MmReadGenerationFacet> categories;
  final List<MmReadGenerationCoverage> coverage;
  final MmReadGenerationPreview? preview;
}

/// `generation.get` 응답 envelope를 읽는다. Page는 snapshot이 늘 있고(64자리), `state_revision`은 null, 사유는 생성 검수 3종이
/// 겹치지 않게만 온다. 미리보기 snapshot은 Page snapshot과 같아야 한다. `ok: false`면 [MmReadRemoteError].
MmReadPage<MmReadGeneration> parseMmReadGenerationResponse(Object? message) {
  final page = parseMmReadResponse(
    message,
    MmReadGeneration.fromJson,
    allowed: MmUnavailableReason.generationPage,
  );
  final snapshot = page.snapshotId;
  if (snapshot == null) {
    throw const MmReadFormatException(
      'result.snapshot_id: 생성 검수 Page는 snapshot이 있어야 합니다',
    );
  }
  if (page.stateRevision != null) {
    throw const MmReadFormatException('result.state_revision: null이어야 합니다');
  }
  if (page.reasons.toSet().length != page.reasons.length) {
    throw const MmReadFormatException('result.unavailable_reasons: 사유가 겹칩니다');
  }
  final preview = page.data?.preview;
  if (preview != null && preview.snapshotId != snapshot) {
    throw const MmReadFormatException(
      'result.data.preview.snapshot_id: Page snapshot과 다릅니다',
    );
  }
  return page;
}

// --- 요청 ---------------------------------------------------------------------

/// 생성 검수 요청(exact `{version: 1, method, params}`, params 7개 모두). 보내기 전에 계약 모양을 검사한다.
@immutable
class MmReadRequestGeneration {
  const MmReadRequestGeneration._(this.params);

  /// [previewId] 또는 [cursor]가 있으면 [snapshotId]도 있어야 한다(목록 첫 Page의 snapshot).
  factory MmReadRequestGeneration({
    required String query,
    required List<String> filterIds,
    required List<String> targetIds,
    required String? cursor,
    required int limit,
    required String? previewId,
    required String? snapshotId,
  }) {
    MmReadRequest._checkList(query, cursor, limit);
    if (cursor != null && cursor.isEmpty) {
      throw const MmReadFormatException('params.cursor: 빈 문자열입니다');
    }
    if (filterIds.toSet().length != filterIds.length ||
        filterIds.any((id) => MmReadGenerationState.byWire[id] == null)) {
      throw const MmReadFormatException('params.filter_ids: 행 상태가 아니거나 겹칩니다');
    }
    if (targetIds.toSet().length != targetIds.length ||
        targetIds.any((id) => !_generationTargetSet.contains(id))) {
      throw const MmReadFormatException(
        'params.target_ids: 비교 위치 32종이 아니거나 겹칩니다',
      );
    }
    if (previewId != null && !_generationId.hasMatch(previewId)) {
      throw const MmReadFormatException('params.preview_id: 모양이 다릅니다');
    }
    if (snapshotId != null && !_sha256.hasMatch(snapshotId)) {
      throw const MmReadFormatException('params.snapshot_id: 모양이 다릅니다');
    }
    if ((previewId != null || cursor != null) && snapshotId == null) {
      throw const MmReadFormatException(
        'params.snapshot_id: preview_id · cursor에는 snapshot이 필요합니다',
      );
    }
    return MmReadRequestGeneration._({
      'query': query,
      'filter_ids': List<String>.unmodifiable(filterIds),
      'target_ids': List<String>.unmodifiable(targetIds),
      'cursor': cursor,
      'limit': limit,
      'preview_id': previewId,
      'snapshot_id': snapshotId,
    });
  }

  String get method => MmReadMethodGeneration.get;

  final Map<String, Object?> params;

  Map<String, Object?> toJson() => {
    'version': mmReadProtocolVersion,
    'method': method,
    'params': params,
  };
}
