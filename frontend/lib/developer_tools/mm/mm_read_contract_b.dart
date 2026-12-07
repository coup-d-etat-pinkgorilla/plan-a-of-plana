// 메타데이터 관리 도구 MM B 읽기 9 메서드 strict 계약(MMB, XB `contracts/developer-tools-metadata-read-b-v1.schema.json`
// revision 2 · wire 1, 커밋 `97f016f05`, 표시 규칙 `debug/xb_mmb_read_20261112/cf-handoff-v2.md`).
// revision 3(MMC D1b, 추가만): `b_change.kind` item과 ⑥ 후보 투영 Page 사유 6종([MmUnavailableReason] 끝 6개).
//
// A(`mm_read_contract.dart`)와 같은 방식이다: 요청은 exact `{version: 1, method, params}`이고 보내기 전에 계약 모양을 검사한다.
// 응답은 키 집합 · 타입 · null 위치 · 닫힌 enum · 길이 한도(문자열 4096 · cursor 2048 · 해상도 이름 32 · 배열 한도)가 어긋나면
// [MmReadFormatException]이다. `status.code` · facet `id` · 성장 `segment`는 열린 문자열이다(분기 0).
//
// schema보다 한 걸음 더 보는 것(화면이 깨지지 않게 · 계약 인계의 runtime 규칙):
// - 선물 4단은 id 4종이 한 번씩이어야 한다(화면은 id로 고정 순서에 놓는다).
// - 성장 표의 줄 칸 수는 열 수와 같아야 한다.
// - `resolution_labels`의 id는 겹치지 않고 `resolutions`와 같은 집합이어야 한다(인계 v2 "runtime 검증").
// - 미리보기 `template_id` · `snapshot_id`가 보낸 값과 같은지는 화면이 그림을 그리기 전에 대조한다(다르면 표시 차단 — 예외 아님).
part of 'mm_read_contract.dart';

/// B 읽기 9 메서드 이름.
abstract final class MmReadMethodB {
  static const overview = 'metadata.manager.overview.get';
  static const studentsDetail = 'metadata.manager.students.detail.get';
  static const studentsGifts = 'metadata.manager.students.gifts.get';
  static const studentsGrowth = 'metadata.manager.students.growth.get';
  static const installationsLinks = 'metadata.manager.installations.links.get';
  static const recognition = 'metadata.manager.recognition.get';
  static const changes = 'metadata.manager.changes.get';
  static const updatePlan = 'metadata.manager.update.plan.get';
  static const releasePlan = 'metadata.manager.release.plan.get';

  static const all = [
    overview,
    studentsDetail,
    studentsGifts,
    studentsGrowth,
    installationsLinks,
    recognition,
    changes,
    updatePlan,
    releasePlan,
  ];
}

/// 문자열 최대 길이(코드 포인트).
const mmReadTextMaxLength = 4096;

/// 해상도 표시 이름 최대 길이.
const mmReadResolutionLabelMaxLength = 32;

/// PNG 한도(파일 1 MiB · 각 변 2048 · 픽셀 1,048,576).
const mmReadPngMaxBytes = 1048576;
const mmReadPngMaxSide = 2048;
const mmReadPngMaxPixels = 1048576;

/// base64 PNG 문자열 최대 길이(1 MiB의 base64).
const mmReadPngDataMaxLength = 1398104;

final _bId = RegExp(r'^[a-zA-Z0-9_.:-]+$');
final _base64 = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');

/// 해상도 3종(닫힌 enum — 요청 · 행 · 요약 · 기록이 모두 같은 ID를 쓴다).
enum MmReadResolution {
  r1280('1280x720'),
  r1920('1920x1080'),
  r2560('2560x1440');

  const MmReadResolution(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 선물 4단(고정 순서 · 이름 · 접힘).
enum MmReadGiftTierId {
  favorite('favorite', '최애', false),
  liked('liked', '좋아함', false),
  okay('okay', '괜찮음', false),
  normal('normal', '보통', true);

  const MmReadGiftTierId(this.wire, this.label, this.collapsed);

  final String wire;
  final String label;
  final bool collapsed;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 성장 8종(분류는 이 id로만 — `segment`는 표시용).
enum MmReadGrowthId {
  level('level'),
  exSkill('ex_skill'),
  normalSkills('normal_skills'),
  equipment('equipment'),
  weapon('weapon'),
  potential('potential'),
  star('star'),
  bond('bond');

  const MmReadGrowthId(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 변경 등급 L1 · L2 · L3(null = 모름).
enum MmReadChangeLevel {
  l1('L1'),
  l2('L2'),
  l3('L3');

  const MmReadChangeLevel(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 변경 · 기록 승인 상태(unknown = 기록 없음).
enum MmReadChangeState {
  pending('pending'),
  approved('approved'),
  held('held'),
  unknown('unknown');

  const MmReadChangeState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 변경 분류(`item` = ⑥ 아이템 후보 투영, read-b revision 3 — 학생 후보는 ⑥ 변경 행으로 오지 않는다).
enum MmReadChangeKind {
  student('student'),
  stat('stat'),
  gift('gift'),
  currency('currency'),
  name('name'),
  item('item');

  const MmReadChangeKind(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 업데이트 단계 상태(unknown = 실행 기록 없음).
enum MmReadStepState {
  done('done'),
  current('current'),
  locked('locked'),
  failed('failed'),
  unknown('unknown');

  const MmReadStepState(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 템플릿 표현 3종.
enum MmReadRepresentation {
  normalizedGrid('normalized_grid'),
  detail('detail'),
  registeredTemplate('registered_template');

  const MmReadRepresentation(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};
}

// --- B 모양 검사 -----------------------------------------------------------------

extension _ObjB on _Obj {
  /// 문자열(최대 [max] 코드 포인트).
  String text(String key, {int max = mmReadTextMaxLength}) {
    final value = string(key);
    if (mmReadLength(value) > max) {
      throw MmReadFormatException('${at(key)}: $max자를 넘습니다');
    }
    return value;
  }

  String? nullableText(String key, {int max = mmReadTextMaxLength}) {
    if (raw(key) == null) return null;
    return text(key, max: max);
  }

  /// 식별자(`^[a-zA-Z0-9_.:-]+$`, 1 ~ 256자).
  String id(String key) {
    final value = string(key);
    if (value.isEmpty || value.length > 256 || !_bId.hasMatch(value)) {
      throw MmReadFormatException('${at(key)}: 식별자 모양이 아닙니다');
    }
    return value;
  }

  String? nullableId(String key) {
    if (raw(key) == null) return null;
    return id(key);
  }

  String sha(String key) {
    final value = string(key);
    if (!_sha256.hasMatch(value)) {
      throw MmReadFormatException('${at(key)}: SHA-256 모양이 아닙니다');
    }
    return value;
  }

  /// 수(정수 · 실수, bool 제외).
  double number(String key, {double? min, double? max}) {
    final value = raw(key);
    if (value is! num ||
        (min != null && value < min) ||
        (max != null && value > max)) {
      throw MmReadFormatException('${at(key)}: 범위 안 수가 아닙니다');
    }
    return value.toDouble();
  }

  double? nullableNumber(String key, {double? min, double? max}) {
    if (raw(key) == null) return null;
    return number(key, min: min, max: max);
  }

  /// 정수(아래 · 위 한도 선택, 음수 허용).
  int anyInteger(String key) {
    final value = raw(key);
    if (value is! int) throw MmReadFormatException('${at(key)}: 정수가 아닙니다');
    return value;
  }

  MmReadStatus status(String key) => MmReadStatus.fromJson(raw(key), at(key));

  MmReadStatus? nullableStatus(String key) =>
      raw(key) == null ? null : status(key);

  MmReadSource source(String key) => MmReadSource.fromJson(raw(key), at(key));

  MmReadSource? nullableSource(String key) =>
      MmReadSource.nullable(raw(key), at(key));

  MmReadAsset? nullableAsset(String key) =>
      MmReadAsset.nullable(raw(key), at(key));

  /// 배열(최대 [max]개).
  List<T> bounded<T>(
    String key,
    int max,
    T Function(Object? raw, String path) parse,
  ) {
    if (list(key).length > max) {
      throw MmReadFormatException('${at(key)}: $max개를 넘습니다');
    }
    return objects(key, parse);
  }

  List<String> texts(String key) => [
    for (final (index, value) in strings(key).indexed)
      if (mmReadLength(value) > mmReadTextMaxLength)
        throw MmReadFormatException('${at(key)}[$index]: 4096자를 넘습니다')
      else
        value,
  ];

  /// 다음 cursor(null 또는 2048자 이하).
  String? cursor(String key) {
    final value = nullableString(key);
    if (value != null && mmReadLength(value) > mmReadCursorMaxLength) {
      throw MmReadFormatException('${at(key)}: 2048자를 넘습니다');
    }
    return value;
  }

  /// 해상도 ID 배열(최대 3, 겹침 0).
  List<MmReadResolution> resolutions(String key) {
    final values = list(key);
    if (values.length > 3) {
      throw MmReadFormatException('${at(key)}: 3개를 넘습니다');
    }
    final result = [
      for (final (index, value) in values.indexed)
        if (value is String && MmReadResolution.byWire[value] != null)
          MmReadResolution.byWire[value]!
        else
          throw MmReadFormatException('${at(key)}[$index]: 해상도 ID가 아닙니다'),
    ];
    if (result.toSet().length != result.length) {
      throw MmReadFormatException('${at(key)}: 해상도 ID가 겹칩니다');
    }
    return result;
  }
}

List<MmReadFacet> _facets(_Obj object, String key) =>
    object.objects(key, MmReadFacet.fromJson);

// --- 공통 B 꼴 -------------------------------------------------------------------

/// 키 · 값 한 줄(`b_fact`).
@immutable
class MmReadBFact {
  const MmReadBFact({
    required this.id,
    required this.label,
    required this.value,
    required this.note,
    required this.mono,
    required this.status,
    required this.source,
    required this.diffFrom,
    required this.diffTo,
  });

  factory MmReadBFact.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'label',
      'value',
      'note',
      'mono',
      'status',
      'source',
      'diff_from',
      'diff_to',
    });
    return MmReadBFact(
      id: object.id('id'),
      label: object.text('label'),
      value: object.nullableText('value'),
      note: object.nullableText('note'),
      mono: object.boolean('mono'),
      status: object.status('status'),
      source: object.nullableSource('source'),
      diffFrom: object.nullableText('diff_from'),
      diffTo: object.nullableText('diff_to'),
    );
  }

  final String id;
  final String label;
  final String? value;
  final String? note;
  final bool mono;
  final MmReadStatus status;
  final MmReadSource? source;
  final String? diffFrom;
  final String? diffTo;
}

/// 로그 한 줄(`b_log`). at null = 시각 모름.
@immutable
class MmReadBLog {
  const MmReadBLog({
    required this.at,
    required this.text,
    required this.status,
  });

  factory MmReadBLog.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'at', 'text', 'status'});
    return MmReadBLog(
      at: object.nullableText('at'),
      text: object.text('text'),
      status: object.status('status'),
    );
  }

  final String? at;
  final String text;
  final MmReadStatus status;
}

// --- ① overview.get ------------------------------------------------------------

@immutable
class MmReadBCheck {
  const MmReadBCheck({
    required this.id,
    required this.name,
    required this.note,
    required this.value,
    required this.valueNote,
    required this.diffFrom,
    required this.diffTo,
    required this.mono,
    required this.source,
    required this.status,
  });

  factory MmReadBCheck.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'name',
      'note',
      'value',
      'value_note',
      'diff_from',
      'diff_to',
      'mono',
      'source',
      'status',
    });
    return MmReadBCheck(
      id: object.id('id'),
      name: object.text('name'),
      note: object.nullableText('note'),
      value: object.nullableText('value'),
      valueNote: object.nullableText('value_note'),
      diffFrom: object.nullableText('diff_from'),
      diffTo: object.nullableText('diff_to'),
      mono: object.boolean('mono'),
      source: object.nullableSource('source'),
      status: object.status('status'),
    );
  }

  final String id;
  final String name;
  final String? note;
  final String? value;
  final String? valueNote;
  final String? diffFrom;
  final String? diffTo;
  final bool mono;
  final MmReadSource? source;
  final MmReadStatus status;
}

@immutable
class MmReadBCheckGroup {
  const MmReadBCheckGroup({
    required this.id,
    required this.title,
    required this.targetTabId,
    required this.items,
    required this.topIssue,
    required this.footNote,
    required this.kpis,
    required this.coverage,
  });

  factory MmReadBCheckGroup.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'title',
      'target_tab_id',
      'items',
      'top_issue',
      'foot_note',
      'kpis',
      'coverage',
    });
    return MmReadBCheckGroup(
      id: object.id('id'),
      title: object.text('title'),
      targetTabId: object.integer('target_tab_id', min: 1, max: 9),
      items: object.objects('items', MmReadBCheck.fromJson),
      topIssue: object.nullableStatus('top_issue'),
      footNote: object.nullableText('foot_note'),
      kpis: object.objects('kpis', (raw, path) {
        final kpi = _Obj(raw, path, const {'label', 'value'});
        return (kpi.text('label'), kpi.nullableText('value'));
      }),
      coverage: object.objects('coverage', (raw, path) {
        final coverage = _Obj(raw, path, const {'label', 'percent'});
        return (
          coverage.text('label'),
          coverage.nullableNumber('percent', min: 0, max: 100),
        );
      }),
    );
  }

  final String id;
  final String title;
  final int targetTabId;
  final List<MmReadBCheck> items;
  final MmReadStatus? topIssue;
  final String? footNote;

  /// (이름, 값 — 모르면 null).
  final List<(String, String?)> kpis;

  /// (이름, % — 모르면 null).
  final List<(String, double?)> coverage;
}

@immutable
class MmReadBCheckRun {
  const MmReadBCheckRun({
    required this.at,
    required this.dataVersion,
    required this.blocked,
    required this.warned,
    required this.change,
    required this.durationMs,
  });

  factory MmReadBCheckRun.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'at',
      'data_version',
      'blocked',
      'warned',
      'change',
      'duration_ms',
    });
    return MmReadBCheckRun(
      at: object.nullableText('at'),
      dataVersion: object.nullableText('data_version'),
      blocked: object.nullableInteger('blocked'),
      warned: object.nullableInteger('warned'),
      change: object.nullableText('change'),
      durationMs: object.nullableInteger('duration_ms'),
    );
  }

  final String? at;
  final String? dataVersion;
  final int? blocked;
  final int? warned;
  final String? change;
  final int? durationMs;
}

/// `overview.get` data.
@immutable
class MmReadBOverview {
  const MmReadBOverview({
    required this.groups,
    required this.runs,
    required this.baseRelease,
    required this.checkedAt,
    required this.durationMs,
    required this.acknowledged,
  });

  factory MmReadBOverview.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'groups',
      'runs',
      'base_release',
      'checked_at',
      'duration_ms',
      'acknowledged',
    });
    return MmReadBOverview(
      groups: object.objects('groups', MmReadBCheckGroup.fromJson),
      runs: object.objects('runs', MmReadBCheckRun.fromJson),
      baseRelease: object.nullableText('base_release'),
      checkedAt: object.nullableText('checked_at'),
      durationMs: object.nullableInteger('duration_ms'),
      acknowledged: object.objects('acknowledged', (raw, path) {
        final item = _Obj(raw, path, const {'check_id', 'reason'});
        return (item.id('check_id'), item.text('reason'));
      }),
    );
  }

  final List<MmReadBCheckGroup> groups;
  final List<MmReadBCheckRun> runs;
  final String? baseRelease;
  final String? checkedAt;
  final int? durationMs;

  /// (점검 id, 사유).
  final List<(String, String)> acknowledged;
}

// --- ② students.detail.get ------------------------------------------------------

@immutable
class MmReadBAssetTile {
  const MmReadBAssetTile({
    required this.label,
    required this.status,
    required this.addressKey,
    required this.note,
    required this.preview,
  });

  factory MmReadBAssetTile.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'label',
      'status',
      'address_key',
      'note',
      'preview',
    });
    return MmReadBAssetTile(
      label: object.text('label'),
      status: object.status('status'),
      addressKey: object.nullableText('address_key'),
      note: object.nullableText('note'),
      preview: object.nullableAsset('preview'),
    );
  }

  final String label;
  final MmReadStatus status;
  final String? addressKey;
  final String? note;
  final MmReadAsset? preview;
}

@immutable
class MmReadBAssetBundle {
  const MmReadBAssetBundle({
    required this.label,
    required this.status,
    required this.bundle,
    required this.texture,
    required this.note,
  });

  factory MmReadBAssetBundle.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'label',
      'status',
      'bundle',
      'texture',
      'note',
    });
    return MmReadBAssetBundle(
      label: object.text('label'),
      status: object.status('status'),
      bundle: object.nullableText('bundle'),
      texture: object.nullableText('texture'),
      note: object.nullableText('note'),
    );
  }

  final String label;
  final MmReadStatus status;
  final String? bundle;
  final String? texture;
  final String? note;
}

@immutable
class MmReadBHistory {
  const MmReadBHistory({
    required this.at,
    required this.field,
    required this.before,
    required this.after,
    required this.source,
    required this.level,
    required this.state,
    required this.status,
  });

  factory MmReadBHistory.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'at',
      'field',
      'before',
      'after',
      'source',
      'level',
      'state',
      'status',
    });
    return MmReadBHistory(
      at: object.nullableText('at'),
      field: object.text('field'),
      before: object.nullableText('before'),
      after: object.nullableText('after'),
      source: object.source('source'),
      level: object.nullableChoice('level', MmReadChangeLevel.byWire),
      state: object.choice('state', MmReadChangeState.byWire),
      status: object.status('status'),
    );
  }

  final String? at;
  final String field;
  final String? before;
  final String? after;
  final MmReadSource source;
  final MmReadChangeLevel? level;
  final MmReadChangeState state;
  final MmReadStatus status;
}

/// `students.detail.get` data. basic · forms는 A 꼴 그대로.
@immutable
class MmReadBStudentDetail {
  const MmReadBStudentDetail({
    required this.studentId,
    required this.headline,
    required this.basic,
    required this.forms,
    required this.assets,
    required this.bundles,
    required this.assetScope,
    required this.assetNote,
    required this.history,
  });

  factory MmReadBStudentDetail.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'student_id',
      'headline',
      'basic',
      'forms',
      'assets',
      'bundles',
      'asset_scope',
      'asset_note',
      'history',
    });
    return MmReadBStudentDetail(
      studentId: object.studentId('student_id'),
      headline: object.nullableText('headline'),
      basic: MmReadStudentBasic.fromJson(
        object.raw('basic'),
        object.at('basic'),
      ),
      forms: MmReadStudentForms.fromJson(
        object.raw('forms'),
        object.at('forms'),
      ),
      assets: object.objects('assets', MmReadBAssetTile.fromJson),
      bundles: object.objects('bundles', MmReadBAssetBundle.fromJson),
      assetScope: object.nullableText('asset_scope'),
      assetNote: object.nullableText('asset_note'),
      history: object.objects('history', MmReadBHistory.fromJson),
    );
  }

  final String studentId;
  final String? headline;
  final MmReadStudentBasic basic;
  final MmReadStudentForms forms;
  final List<MmReadBAssetTile> assets;
  final List<MmReadBAssetBundle> bundles;
  final String? assetScope;
  final String? assetNote;
  final List<MmReadBHistory> history;
}

// --- ② students.gifts.get -------------------------------------------------------

@immutable
class MmReadBGift {
  const MmReadBGift({
    required this.itemId,
    required this.name,
    required this.personal,
    required this.favor,
    required this.source,
    required this.icon,
    required this.likedBy,
    required this.status,
  });

  factory MmReadBGift.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'item_id',
      'name',
      'personal',
      'favor',
      'source',
      'icon',
      'liked_by',
      'status',
    });
    return MmReadBGift(
      itemId: object.id('item_id'),
      name: object.nullableText('name'),
      personal: object.nullableBoolean('personal'),
      favor: object.nullableInteger('favor'),
      source: object.source('source'),
      icon: object.nullableAsset('icon'),
      likedBy: object.nullableObjects('liked_by', (raw, path) {
        final student = _Obj(raw, path, const {'student_id', 'name'});
        return (student.studentId('student_id'), student.nullableText('name'));
      }),
      status: object.status('status'),
    );
  }

  final String itemId;
  final String? name;

  /// 개인 선물인가(모르면 null).
  final bool? personal;

  /// 경험치(모르면 null).
  final int? favor;
  final MmReadSource source;
  final MmReadAsset? icon;

  /// (학생 id, 이름). 모르면 null(빈 목록 = 없음).
  final List<(String, String?)>? likedBy;
  final MmReadStatus status;
}

@immutable
class MmReadBGiftTier {
  const MmReadBGiftTier(this.id, this.gifts);

  factory MmReadBGiftTier.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'id', 'label', 'collapsed', 'gifts'});
    final id = object.choice('id', MmReadGiftTierId.byWire);
    object.constant('label', id.label);
    object.constant('collapsed', id.collapsed);
    return MmReadBGiftTier(id, object.objects('gifts', MmReadBGift.fromJson));
  }

  final MmReadGiftTierId id;
  final List<MmReadBGift> gifts;
}

/// `students.gifts.get` data.
@immutable
class MmReadBGifts {
  const MmReadBGifts({
    required this.studentId,
    required this.tiers,
    required this.source,
    required this.calcVersion,
    required this.sharedWith,
    required this.groupId,
    required this.manualCount,
    required this.unclassified,
  });

  factory MmReadBGifts.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'student_id',
      'tiers',
      'source',
      'calc_version',
      'shared_with',
      'group_id',
      'manual_count',
      'unclassified',
    });
    if (object.list('tiers').length != 4) {
      throw MmReadFormatException('${object.at('tiers')}: 4단이 아닙니다');
    }
    final tiers = object.objects('tiers', MmReadBGiftTier.fromJson);
    final byId = {for (final tier in tiers) tier.id: tier};
    if (byId.length != 4) {
      throw MmReadFormatException('${object.at('tiers')}: 4단 id가 겹칩니다');
    }
    return MmReadBGifts(
      studentId: object.studentId('student_id'),
      tiers: [for (final id in MmReadGiftTierId.values) byId[id]!],
      source: object.source('source'),
      calcVersion: object.nullableText('calc_version'),
      sharedWith: object.raw('shared_with') == null
          ? null
          : object.studentIds('shared_with'),
      groupId: object.nullableText('group_id'),
      manualCount: object.nullableInteger('manual_count'),
      unclassified: object.objects('unclassified', MmReadBGift.fromJson),
    );
  }

  final String studentId;

  /// 고정 순서(최애 · 좋아함 · 괜찮음 · 보통).
  final List<MmReadBGiftTier> tiers;
  final MmReadSource source;
  final String? calcVersion;

  /// 같은 선호를 쓰는 학생 id. null = 모름, 빈 목록 = 없음.
  final List<String>? sharedWith;
  final String? groupId;
  final int? manualCount;
  final List<MmReadBGift> unclassified;
}

// --- ② students.growth.get ------------------------------------------------------

/// 성장 칸 3상태.
sealed class MmReadBGrowthCell {
  const MmReadBGrowthCell();

  factory MmReadBGrowthCell.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'state', 'value'});
    final state = object.string('state');
    switch (state) {
      case 'value':
        return MmReadBGrowthValue(object.integer('value'));
      case 'not_used':
      case 'missing':
        if (object.raw('value') != null) {
          throw MmReadFormatException('${object.at('value')}: null이어야 합니다');
        }
        return state == 'not_used'
            ? const MmReadBGrowthNotUsed()
            : const MmReadBGrowthMissing();
    }
    throw MmReadFormatException(
      '${object.at('state')}: value / not_used / missing 중 하나가 아닙니다',
    );
  }
}

/// 값(확인된 0 포함).
final class MmReadBGrowthValue extends MmReadBGrowthCell {
  const MmReadBGrowthValue(this.value);

  final int value;
}

/// 쓰지 않음.
final class MmReadBGrowthNotUsed extends MmReadBGrowthCell {
  const MmReadBGrowthNotUsed();
}

/// 원천 빈칸.
final class MmReadBGrowthMissing extends MmReadBGrowthCell {
  const MmReadBGrowthMissing();
}

@immutable
class MmReadBGrowthRow {
  const MmReadBGrowthRow({
    required this.stage,
    required this.credit,
    required this.cells,
  });

  factory MmReadBGrowthRow.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'stage', 'credit', 'cells'});
    return MmReadBGrowthRow(
      stage: object.text('stage'),
      credit: MmReadBGrowthCell.fromJson(
        object.raw('credit'),
        object.at('credit'),
      ),
      cells: object.objects('cells', MmReadBGrowthCell.fromJson),
    );
  }

  final String stage;
  final MmReadBGrowthCell credit;
  final List<MmReadBGrowthCell> cells;
}

@immutable
class MmReadBGrowthColumn {
  const MmReadBGrowthColumn({
    required this.label,
    required this.itemId,
    required this.icon,
  });

  final String? label;
  final String? itemId;
  final MmReadAsset? icon;
}

@immutable
class MmReadBGrowthTable {
  const MmReadBGrowthTable({
    required this.title,
    required this.range,
    required this.columns,
    required this.rows,
    required this.sum,
    required this.note,
    required this.source,
  });

  factory MmReadBGrowthTable.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'title',
      'range',
      'columns',
      'rows',
      'sum',
      'note',
      'source',
    });
    final columns = object.objects('columns', (raw, path) {
      final column = _Obj(raw, path, const {'label', 'item_id', 'icon'});
      return MmReadBGrowthColumn(
        label: column.nullableText('label'),
        itemId: column.nullableId('item_id'),
        icon: column.nullableAsset('icon'),
      );
    });
    final rows = object.objects('rows', MmReadBGrowthRow.fromJson);
    final sum = object.raw('sum') == null
        ? null
        : MmReadBGrowthRow.fromJson(object.raw('sum'), object.at('sum'));
    for (final (index, row) in [...rows, ?sum].indexed) {
      if (row.cells.length != columns.length) {
        throw MmReadFormatException(
          '${object.at('rows')}[$index]: 칸 수가 열 수(${columns.length})와 다릅니다',
        );
      }
    }
    return MmReadBGrowthTable(
      title: object.text('title'),
      range: object.text('range'),
      columns: columns,
      rows: rows,
      sum: sum,
      note: object.nullableText('note'),
      source: object.source('source'),
    );
  }

  final String title;
  final String range;
  final List<MmReadBGrowthColumn> columns;
  final List<MmReadBGrowthRow> rows;
  final MmReadBGrowthRow? sum;
  final String? note;
  final MmReadSource source;
}

@immutable
class MmReadBGrowthCategory {
  const MmReadBGrowthCategory({
    required this.id,
    required this.label,
    required this.segment,
    required this.status,
    required this.note,
    required this.tables,
  });

  factory MmReadBGrowthCategory.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'label',
      'segment',
      'status',
      'note',
      'tables',
    });
    return MmReadBGrowthCategory(
      id: object.choice('id', MmReadGrowthId.byWire),
      label: object.text('label'),
      segment: object.text('segment'),
      status: object.status('status'),
      note: object.nullableText('note'),
      tables: object.objects('tables', MmReadBGrowthTable.fromJson),
    );
  }

  final MmReadGrowthId id;
  final String label;

  /// 표시용 자유 문자열(분기 0).
  final String segment;
  final MmReadStatus status;
  final String? note;
  final List<MmReadBGrowthTable> tables;
}

@immutable
class MmReadBGrowthTotal {
  const MmReadBGrowthTotal({
    required this.itemId,
    required this.name,
    required this.total,
    required this.source,
    required this.status,
    required this.icon,
    required this.note,
  });

  factory MmReadBGrowthTotal.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'item_id',
      'name',
      'total',
      'source',
      'status',
      'icon',
      'note',
    });
    return MmReadBGrowthTotal(
      itemId: object.id('item_id'),
      name: object.nullableText('name'),
      total: object.nullableInteger('total'),
      source: object.source('source'),
      status: object.status('status'),
      icon: object.nullableAsset('icon'),
      note: object.nullableText('note'),
    );
  }

  final String itemId;
  final String? name;
  final int? total;
  final MmReadSource source;
  final MmReadStatus status;
  final MmReadAsset? icon;
  final String? note;
}

/// `students.growth.get` data.
@immutable
class MmReadBGrowth {
  const MmReadBGrowth({
    required this.studentId,
    required this.calcVersion,
    required this.categories,
    required this.totals,
  });

  factory MmReadBGrowth.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'student_id',
      'calc_version',
      'categories',
      'totals',
    });
    return MmReadBGrowth(
      studentId: object.studentId('student_id'),
      calcVersion: object.nullableText('calc_version'),
      categories: object.objects('categories', MmReadBGrowthCategory.fromJson),
      totals: object.objects('totals', MmReadBGrowthTotal.fromJson),
    );
  }

  final String studentId;
  final String? calcVersion;
  final List<MmReadBGrowthCategory> categories;
  final List<MmReadBGrowthTotal> totals;
}

// --- ④ installations.links.get ---------------------------------------------------

@immutable
class MmReadBInstallFolder {
  const MmReadBInstallFolder({
    required this.label,
    required this.pathDisplay,
    required this.found,
    required this.note,
  });

  factory MmReadBInstallFolder.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'label',
      'path_display',
      'found',
      'note',
    });
    return MmReadBInstallFolder(
      label: object.text('label'),
      pathDisplay: object.nullableText('path_display'),
      found: object.choice('found', MmReadInstall.byWire),
      note: object.nullableText('note'),
    );
  }

  final String label;
  final String? pathDisplay;
  final MmReadInstall found;
  final String? note;
}

@immutable
class MmReadBLinkRun {
  const MmReadBLinkRun({
    required this.status,
    required this.text,
    required this.progress,
    required this.failed,
    required this.counts,
  });

  factory MmReadBLinkRun.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'status',
      'text',
      'progress',
      'failed',
      'counts',
    });
    return MmReadBLinkRun(
      status: object.status('status'),
      text: object.text('text'),
      progress: object.nullableNumber('progress', min: 0, max: 1),
      failed: object.nullableNumber('failed', min: 0, max: 1),
      counts: object.objects('counts', MmReadStatus.fromJson),
    );
  }

  final MmReadStatus status;
  final String text;

  /// null = 실행 안 함.
  final double? progress;
  final double? failed;
  final List<MmReadStatus> counts;
}

@immutable
class MmReadBLinkRow {
  const MmReadBLinkRow({
    required this.id,
    required this.label,
    required this.plannerPath,
    required this.status,
    required this.addressKey,
    required this.addressNote,
    required this.bundle,
    required this.bundleNote,
    required this.texture,
    required this.detailNote,
    required this.facts,
    required this.explanation,
  });

  factory MmReadBLinkRow.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'label',
      'planner_path',
      'status',
      'address_key',
      'address_note',
      'bundle',
      'bundle_note',
      'texture',
      'detail_note',
      'facts',
      'explanation',
    });
    return MmReadBLinkRow(
      id: object.id('id'),
      label: object.text('label'),
      plannerPath: object.nullableText('planner_path'),
      status: object.status('status'),
      addressKey: object.nullableText('address_key'),
      addressNote: object.nullableText('address_note'),
      bundle: object.nullableText('bundle'),
      bundleNote: object.nullableText('bundle_note'),
      texture: object.nullableText('texture'),
      detailNote: object.nullableText('detail_note'),
      facts: object.objects('facts', MmReadBFact.fromJson),
      explanation: object.nullableText('explanation'),
    );
  }

  final String id;
  final String label;
  final String? plannerPath;
  final MmReadStatus status;
  final String? addressKey;
  final String? addressNote;
  final String? bundle;
  final String? bundleNote;
  final String? texture;
  final String? detailNote;
  final List<MmReadBFact> facts;
  final String? explanation;
}

@immutable
class MmReadBFolderSearch {
  const MmReadBFolderSearch({
    required this.headline,
    required this.note,
    required this.searched,
    required this.effects,
  });

  factory MmReadBFolderSearch.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'headline',
      'note',
      'searched',
      'effects',
    });
    return MmReadBFolderSearch(
      headline: object.text('headline'),
      note: object.nullableText('note'),
      searched: object.objects('searched', MmReadBFact.fromJson),
      effects: object.objects('effects', MmReadBFact.fromJson),
    );
  }

  final String headline;
  final String? note;
  final List<MmReadBFact> searched;
  final List<MmReadBFact> effects;
}

@immutable
class MmReadBLinkFailure {
  const MmReadBLinkFailure({
    required this.status,
    required this.label,
    required this.bundle,
    required this.reason,
  });

  final MmReadStatus status;
  final String label;
  final String? bundle;
  final String reason;
}

@immutable
class MmReadBLinkFailures {
  const MmReadBLinkFailures({
    required this.headline,
    required this.note,
    required this.failures,
    required this.log,
  });

  factory MmReadBLinkFailures.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'headline',
      'note',
      'failures',
      'log',
    });
    return MmReadBLinkFailures(
      headline: object.text('headline'),
      note: object.text('note'),
      failures: object.objects('failures', (raw, path) {
        final failure = _Obj(raw, path, const {
          'status',
          'label',
          'bundle',
          'reason',
          'retry',
        });
        failure.constant('retry', false);
        return MmReadBLinkFailure(
          status: failure.status('status'),
          label: failure.text('label'),
          bundle: failure.nullableText('bundle'),
          reason: failure.text('reason'),
        );
      }),
      log: object.objects('log', MmReadBLog.fromJson),
    );
  }

  final String headline;
  final String note;
  final List<MmReadBLinkFailure> failures;
  final List<MmReadBLog> log;
}

/// `installations.links.get` data. rows · next_cursor · total · facet은 서버 목록(검색 · 필터 · 분류 · cursor가 거는 것).
@immutable
class MmReadBLinks {
  const MmReadBLinks({
    required this.folders,
    required this.run,
    required this.scope,
    required this.rows,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.categories,
    required this.impact,
    required this.impactNote,
    required this.impactFacts,
    required this.supplementTitle,
    required this.supplement,
    required this.folderSearch,
    required this.failures,
  });

  factory MmReadBLinks.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'folders',
      'run',
      'scope',
      'rows',
      'next_cursor',
      'total',
      'filters',
      'categories',
      'impact',
      'impact_note',
      'impact_facts',
      'supplement_title',
      'supplement',
      'folder_search',
      'failures',
    });
    return MmReadBLinks(
      folders: object.objects('folders', MmReadBInstallFolder.fromJson),
      run: MmReadBLinkRun.fromJson(object.raw('run'), object.at('run')),
      scope: object.nullableText('scope'),
      rows: object.objects('rows', MmReadBLinkRow.fromJson),
      nextCursor: object.cursor('next_cursor'),
      total: object.nullableInteger('total'),
      filters: _facets(object, 'filters'),
      categories: _facets(object, 'categories'),
      impact: object.status('impact'),
      impactNote: object.nullableText('impact_note'),
      impactFacts: object.objects('impact_facts', MmReadBFact.fromJson),
      supplementTitle: object.nullableText('supplement_title'),
      supplement: object.objects('supplement', MmReadBFact.fromJson),
      folderSearch: object.raw('folder_search') == null
          ? null
          : MmReadBFolderSearch.fromJson(
              object.raw('folder_search'),
              object.at('folder_search'),
            ),
      failures: object.raw('failures') == null
          ? null
          : MmReadBLinkFailures.fromJson(
              object.raw('failures'),
              object.at('failures'),
            ),
    );
  }

  final List<MmReadBInstallFolder> folders;
  final MmReadBLinkRun run;
  final String? scope;
  final List<MmReadBLinkRow> rows;
  final String? nextCursor;
  final int? total;
  final List<MmReadFacet> filters;
  final List<MmReadFacet> categories;
  final MmReadStatus impact;
  final String? impactNote;
  final List<MmReadBFact> impactFacts;
  final String? supplementTitle;
  final List<MmReadBFact> supplement;
  final MmReadBFolderSearch? folderSearch;
  final MmReadBLinkFailures? failures;
}

// --- ⑤ recognition.get ----------------------------------------------------------

@immutable
class MmReadBCoverageCategory {
  const MmReadBCoverageCategory({
    required this.id,
    required this.label,
    required this.usage,
    required this.status,
    required this.percent,
    required this.found,
    required this.total,
    required this.byResolution,
  });

  factory MmReadBCoverageCategory.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'label',
      'usage',
      'status',
      'percent',
      'found',
      'total',
      'by_resolution',
    });
    return MmReadBCoverageCategory(
      id: object.id('id'),
      label: object.text('label'),
      usage: object.text('usage'),
      status: object.status('status'),
      percent: object.nullableNumber('percent', min: 0, max: 100),
      found: object.nullableInteger('found'),
      total: object.nullableInteger('total'),
      byResolution: object.objects('by_resolution', (raw, path) {
        final item = _Obj(raw, path, const {'resolution_id', 'percent'});
        return (
          item.choice('resolution_id', MmReadResolution.byWire),
          item.nullableNumber('percent', min: 0, max: 100),
        );
      }),
    );
  }

  final String id;
  final String label;
  final String usage;
  final MmReadStatus status;
  final double? percent;
  final int? found;
  final int? total;

  /// (해상도 ID, % — 모르면 null). 배열 위치가 아니라 ID로 잇는다.
  final List<(MmReadResolution, double?)> byResolution;
}

@immutable
class MmReadBTemplateDetail {
  const MmReadBTemplateDetail({
    required this.title,
    required this.uiAsset,
    required this.uiAssetKey,
    required this.uiAssetPreview,
    required this.resolutions,
    required this.paths,
    required this.method,
    required this.scanEffect,
  });

  factory MmReadBTemplateDetail.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'title',
      'ui_asset',
      'ui_asset_key',
      'ui_asset_preview',
      'resolutions',
      'paths',
      'method',
      'scan_effect',
    });
    return MmReadBTemplateDetail(
      title: object.text('title'),
      uiAsset: object.status('ui_asset'),
      uiAssetKey: object.nullableText('ui_asset_key'),
      uiAssetPreview: object.nullableAsset('ui_asset_preview'),
      resolutions: object.objects('resolutions', (raw, path) {
        final item = _Obj(raw, path, const {'resolution_id', 'status'});
        return (
          item.choice('resolution_id', MmReadResolution.byWire),
          item.status('status'),
        );
      }),
      paths: object.objects('paths', MmReadBFact.fromJson),
      method: object.nullableText('method'),
      scanEffect: object.nullableText('scan_effect'),
    );
  }

  final String title;
  final MmReadStatus uiAsset;
  final String? uiAssetKey;
  final MmReadAsset? uiAssetPreview;
  final List<(MmReadResolution, MmReadStatus)> resolutions;
  final List<MmReadBFact> paths;
  final String? method;
  final String? scanEffect;
}

@immutable
class MmReadBTemplateGap {
  const MmReadBTemplateGap({
    required this.id,
    required this.category,
    required this.target,
    required this.template,
    required this.templateCount,
    required this.uiAsset,
    required this.method,
    required this.status,
    required this.isNew,
    required this.missing,
    required this.rebuild,
    required this.mono,
    required this.portrait,
    required this.detail,
  });

  factory MmReadBTemplateGap.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'category',
      'target',
      'template',
      'template_count',
      'ui_asset',
      'method',
      'status',
      'is_new',
      'missing',
      'rebuild',
      'mono',
      'portrait',
      'detail',
    });
    return MmReadBTemplateGap(
      id: object.id('id'),
      category: object.text('category'),
      target: object.text('target'),
      template: object.status('template'),
      templateCount: object.nullableText('template_count'),
      uiAsset: object.status('ui_asset'),
      method: object.nullableText('method'),
      status: object.status('status'),
      isNew: object.nullableBoolean('is_new'),
      missing: object.nullableBoolean('missing'),
      rebuild: object.nullableBoolean('rebuild'),
      mono: object.boolean('mono'),
      portrait: object.nullableAsset('portrait'),
      detail: object.raw('detail') == null
          ? null
          : MmReadBTemplateDetail.fromJson(
              object.raw('detail'),
              object.at('detail'),
            ),
    );
  }

  final String id;
  final String category;
  final String target;
  final MmReadStatus template;
  final String? templateCount;
  final MmReadStatus uiAsset;
  final String? method;
  final MmReadStatus status;
  final bool? isNew;
  final bool? missing;
  final bool? rebuild;
  final bool mono;
  final MmReadAsset? portrait;
  final MmReadBTemplateDetail? detail;
}

@immutable
class MmReadBTemplateRun {
  const MmReadBTemplateRun({
    required this.at,
    required this.category,
    required this.count,
    required this.resolutions,
    required this.method,
    required this.check,
  });

  factory MmReadBTemplateRun.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'at',
      'category',
      'count',
      'resolutions',
      'method',
      'check',
    });
    return MmReadBTemplateRun(
      at: object.nullableText('at'),
      category: object.text('category'),
      count: object.nullableInteger('count'),
      resolutions: object.resolutions('resolutions'),
      method: object.nullableText('method'),
      check: object.status('check'),
    );
  }

  final String? at;
  final String category;
  final int? count;
  final List<MmReadResolution> resolutions;
  final String? method;
  final MmReadStatus check;
}

/// 너비 · 높이(각 1 ~ 2048).
@immutable
class MmReadBDimensions {
  const MmReadBDimensions(this.width, this.height);

  factory MmReadBDimensions.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'width', 'height'});
    return MmReadBDimensions(
      object.integer('width', min: 1, max: mmReadPngMaxSide),
      object.integer('height', min: 1, max: mmReadPngMaxSide),
    );
  }

  static MmReadBDimensions? nullable(Object? raw, String path) =>
      raw == null ? null : MmReadBDimensions.fromJson(raw, path);

  final int width;
  final int height;
}

/// 만든 조건(recipe). 값은 서버 그대로(보정 0).
@immutable
class MmReadBRecipe {
  const MmReadBRecipe({
    required this.generatorId,
    required this.generatorSha256,
    required this.specSha256,
    required this.inputFingerprint,
    required this.backgroundKey,
    required this.iconKey,
    required this.iconScale,
    required this.offsetUnits,
    required this.alpha,
    required this.cropPx,
    required this.normalization,
    required this.status,
  });

  factory MmReadBRecipe.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'generator_id',
      'generator_sha256',
      'spec_sha256',
      'input_fingerprint',
      'background_key',
      'icon_key',
      'icon_scale',
      'offset_units',
      'alpha',
      'crop_px',
      'normalization',
      'status',
    });
    final offset = object.raw('offset_units');
    final crop = object.raw('crop_px');
    return MmReadBRecipe(
      generatorId: object.id('generator_id'),
      generatorSha256: object.nullableSha('generator_sha256'),
      specSha256: object.nullableSha('spec_sha256'),
      inputFingerprint: object.nullableSha('input_fingerprint'),
      backgroundKey: object.nullableText('background_key'),
      iconKey: object.nullableText('icon_key'),
      iconScale: object.nullableNumber('icon_scale'),
      offsetUnits: offset == null
          ? null
          : () {
              final units = _Obj(offset, object.at('offset_units'), const {
                'x',
                'y',
              });
              return (units.number('x'), units.number('y'));
            }(),
      alpha: object.nullableNumber('alpha'),
      cropPx: crop == null
          ? null
          : () {
              final box = _Obj(crop, object.at('crop_px'), const {
                'left',
                'top',
                'right',
                'bottom',
              });
              return (
                box.anyInteger('left'),
                box.anyInteger('top'),
                box.anyInteger('right'),
                box.anyInteger('bottom'),
              );
            }(),
      normalization: MmReadBDimensions.nullable(
        object.raw('normalization'),
        object.at('normalization'),
      ),
      status: object.status('status'),
    );
  }

  final String generatorId;
  final String? generatorSha256;
  final String? specSha256;
  final String? inputFingerprint;
  final String? backgroundKey;
  final String? iconKey;
  final double? iconScale;

  /// (x, y).
  final (double, double)? offsetUnits;
  final double? alpha;

  /// (left, top, right, bottom).
  final (int, int, int, int)? cropPx;
  final MmReadBDimensions? normalization;
  final MmReadStatus status;
}

@immutable
class MmReadBTemplateRow {
  const MmReadBTemplateRow({
    required this.id,
    required this.identity,
    required this.label,
    required this.categoryId,
    required this.representation,
    required this.resolution,
    required this.dimensions,
    required this.pixelSha256,
    required this.status,
    required this.source,
    required this.recipe,
  });

  factory MmReadBTemplateRow.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'identity',
      'label',
      'category_id',
      'role',
      'variant',
      'representation',
      'resolution_id',
      'dimensions',
      'pixel_sha256',
      'status',
      'source',
      'recipe',
    });
    object.constant('role', 'recognition');
    object.constant('variant', 'runtime');
    return MmReadBTemplateRow(
      id: object.id('id'),
      identity: object.id('identity'),
      label: object.nullableText('label'),
      categoryId: object.id('category_id'),
      representation: object.choice(
        'representation',
        MmReadRepresentation.byWire,
      ),
      resolution: object.choice('resolution_id', MmReadResolution.byWire),
      dimensions: MmReadBDimensions.nullable(
        object.raw('dimensions'),
        object.at('dimensions'),
      ),
      pixelSha256: object.nullableSha('pixel_sha256'),
      status: object.status('status'),
      source: object.source('source'),
      recipe: object.raw('recipe') == null
          ? null
          : MmReadBRecipe.fromJson(object.raw('recipe'), object.at('recipe')),
    );
  }

  final String id;
  final String identity;
  final String? label;
  final String categoryId;
  final MmReadRepresentation representation;
  final MmReadResolution resolution;
  final MmReadBDimensions? dimensions;

  /// 목록에서는 생성 전이라 보통 null.
  final String? pixelSha256;
  final MmReadStatus status;
  final MmReadSource source;
  final MmReadBRecipe? recipe;
}

/// base64 PNG(메모리 전달). 화면이 그리기 전에 SHA · 크기 · 한도를 다시 대조한다.
@immutable
class MmReadBPng {
  const MmReadBPng({
    required this.data,
    required this.sha256,
    required this.pixelSha256,
    required this.dimensions,
  });

  factory MmReadBPng.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'mime',
      'encoding',
      'data',
      'sha256',
      'pixel_sha256',
      'dimensions',
    });
    object.constant('mime', 'image/png');
    object.constant('encoding', 'base64');
    final data = object.string('data');
    if (data.length < 4 ||
        data.length > mmReadPngDataMaxLength ||
        !_base64.hasMatch(data)) {
      throw MmReadFormatException('${object.at('data')}: base64 PNG 모양이 아닙니다');
    }
    return MmReadBPng(
      data: data,
      sha256: object.sha('sha256'),
      pixelSha256: object.sha('pixel_sha256'),
      dimensions: MmReadBDimensions.fromJson(
        object.raw('dimensions'),
        object.at('dimensions'),
      ),
    );
  }

  final String data;
  final String sha256;
  final String pixelSha256;
  final MmReadBDimensions dimensions;
}

/// 고른 템플릿 미리보기(목록 availability와 따로).
@immutable
class MmReadBTemplatePreview {
  const MmReadBTemplatePreview({
    required this.templateId,
    required this.snapshotId,
    required this.image,
    required this.status,
    required this.reasons,
  });

  factory MmReadBTemplatePreview.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'template_id',
      'snapshot_id',
      'image',
      'status',
      'unavailable_reasons',
    });
    final reasons = object.list('unavailable_reasons');
    if (reasons.length > 1 ||
        reasons.any(
          (reason) =>
              reason != MmUnavailableReason.templatePreviewUnavailable.wire,
        )) {
      throw MmReadFormatException(
        '${object.at('unavailable_reasons')}: 미리보기 사유는 template_preview_unavailable 하나뿐입니다',
      );
    }
    final image = object.raw('image') == null
        ? null
        : MmReadBPng.fromJson(object.raw('image'), object.at('image'));
    if ((image == null) != (reasons.length == 1)) {
      throw MmReadFormatException(
        '${object.at('unavailable_reasons')}: 그림이 없으면 사유 1개, 있으면 0개여야 합니다',
      );
    }
    return MmReadBTemplatePreview(
      templateId: object.id('template_id'),
      snapshotId: object.sha('snapshot_id'),
      image: image,
      status: object.status('status'),
      reasons: [
        if (reasons.isNotEmpty) MmUnavailableReason.templatePreviewUnavailable,
      ],
    );
  }

  final String templateId;
  final String snapshotId;
  final MmReadBPng? image;
  final MmReadStatus status;
  final List<MmUnavailableReason> reasons;
}

/// `recognition.get` data. 검색 · 필터 · 분류 · cursor는 templates(와 그 total · facet)에만 걸린다.
@immutable
class MmReadBRecognition {
  const MmReadBRecognition({
    required this.resolutions,
    required this.categories,
    required this.gaps,
    required this.runs,
    required this.bundleVersion,
    required this.templates,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.templateCategories,
    required this.preview,
    required this.resolutionLabels,
    required this.truncatedGaps,
    required this.truncatedCategories,
    required this.truncatedRuns,
  });

  factory MmReadBRecognition.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'resolutions',
      'categories',
      'gaps',
      'runs',
      'bundle_version',
      'templates',
      'next_cursor',
      'total',
      'filters',
      'template_categories',
      'preview',
      'resolution_labels',
      'summary_truncated',
    });
    final resolutions = object.resolutions('resolutions');
    final labels = object.bounded('resolution_labels', 3, (raw, path) {
      final label = _Obj(raw, path, const {'id', 'label'});
      return (
        label.choice('id', MmReadResolution.byWire),
        label.text('label', max: mmReadResolutionLabelMaxLength),
      );
    });
    final labelIds = {for (final (id, _) in labels) id};
    if (labelIds.length != labels.length ||
        !setEquals(labelIds, resolutions.toSet())) {
      throw MmReadFormatException(
        '${object.at('resolution_labels')}: 해상도 ID 집합이 resolutions와 다릅니다',
      );
    }
    final truncated = _Obj(
      object.raw('summary_truncated'),
      object.at('summary_truncated'),
      const {'gaps', 'categories', 'runs'},
    );
    return MmReadBRecognition(
      resolutions: resolutions,
      categories: object.bounded(
        'categories',
        32,
        MmReadBCoverageCategory.fromJson,
      ),
      gaps: object.bounded('gaps', 200, MmReadBTemplateGap.fromJson),
      runs: object.bounded('runs', 50, MmReadBTemplateRun.fromJson),
      bundleVersion: object.nullableText('bundle_version'),
      templates: object.bounded(
        'templates',
        mmReadPageLimit,
        MmReadBTemplateRow.fromJson,
      ),
      nextCursor: object.cursor('next_cursor'),
      total: object.nullableInteger('total'),
      filters: _facets(object, 'filters'),
      templateCategories: _facets(object, 'template_categories'),
      preview: object.raw('preview') == null
          ? null
          : MmReadBTemplatePreview.fromJson(
              object.raw('preview'),
              object.at('preview'),
            ),
      resolutionLabels: {for (final (id, label) in labels) id: label},
      truncatedGaps: truncated.boolean('gaps'),
      truncatedCategories: truncated.boolean('categories'),
      truncatedRuns: truncated.boolean('runs'),
    );
  }

  final List<MmReadResolution> resolutions;
  final List<MmReadBCoverageCategory> categories;
  final List<MmReadBTemplateGap> gaps;
  final List<MmReadBTemplateRun> runs;
  final String? bundleVersion;
  final List<MmReadBTemplateRow> templates;
  final String? nextCursor;
  final int? total;
  final List<MmReadFacet> filters;
  final List<MmReadFacet> templateCategories;
  final MmReadBTemplatePreview? preview;

  /// 해상도 ID → 표시 이름.
  final Map<MmReadResolution, String> resolutionLabels;
  final bool truncatedGaps;
  final bool truncatedCategories;
  final bool truncatedRuns;
}

// --- ⑥ changes.get --------------------------------------------------------------

@immutable
class MmReadBChange {
  const MmReadBChange({
    required this.id,
    required this.level,
    required this.state,
    required this.kind,
    required this.target,
    required this.field,
    required this.source,
    required this.status,
    required this.before,
    required this.after,
    required this.deleted,
    required this.targetMono,
    required this.subject,
    required this.reason,
    required this.noteLine,
    required this.portrait,
    required this.facts,
    required this.related,
  });

  factory MmReadBChange.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'id',
      'level',
      'state',
      'kind',
      'target',
      'field',
      'source',
      'status',
      'before',
      'after',
      'deleted',
      'target_mono',
      'subject',
      'reason',
      'note_line',
      'portrait',
      'facts',
      'related',
    });
    return MmReadBChange(
      id: object.id('id'),
      level: object.nullableChoice('level', MmReadChangeLevel.byWire),
      state: object.choice('state', MmReadChangeState.byWire),
      kind: object.choice('kind', MmReadChangeKind.byWire),
      target: object.text('target'),
      field: object.text('field'),
      source: object.source('source'),
      status: object.status('status'),
      before: object.nullableText('before'),
      after: object.nullableText('after'),
      deleted: object.boolean('deleted'),
      targetMono: object.boolean('target_mono'),
      subject: object.nullableText('subject'),
      reason: object.nullableText('reason'),
      noteLine: object.nullableText('note_line'),
      portrait: object.nullableAsset('portrait'),
      facts: object.objects('facts', MmReadBFact.fromJson),
      related: object.objects('related', MmReadBFact.fromJson),
    );
  }

  final String id;
  final MmReadChangeLevel? level;
  final MmReadChangeState state;
  final MmReadChangeKind kind;
  final String target;
  final String field;
  final MmReadSource source;
  final MmReadStatus status;
  final String? before;
  final String? after;
  final bool deleted;
  final bool targetMono;
  final String? subject;
  final String? reason;
  final String? noteLine;
  final MmReadAsset? portrait;
  final List<MmReadBFact> facts;
  final List<MmReadBFact> related;
}

/// `changes.get` data.
@immutable
class MmReadBChanges {
  const MmReadBChanges({
    required this.bases,
    required this.baseId,
    required this.changes,
    required this.nextCursor,
    required this.total,
    required this.filters,
    required this.categories,
  });

  factory MmReadBChanges.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'bases',
      'base_id',
      'changes',
      'next_cursor',
      'total',
      'filters',
      'categories',
    });
    return MmReadBChanges(
      bases: object.objects('bases', (raw, path) {
        final base = _Obj(raw, path, const {'id', 'label'});
        return (base.id('id'), base.text('label'));
      }),
      baseId: object.nullableId('base_id'),
      changes: object.objects('changes', MmReadBChange.fromJson),
      nextCursor: object.cursor('next_cursor'),
      total: object.nullableInteger('total'),
      filters: _facets(object, 'filters'),
      categories: _facets(object, 'categories'),
    );
  }

  /// (id, 표시 이름).
  final List<(String, String)> bases;
  final String? baseId;
  final List<MmReadBChange> changes;
  final String? nextCursor;
  final int? total;
  final List<MmReadFacet> filters;
  final List<MmReadFacet> categories;
}

// --- ⑧ update.plan.get ----------------------------------------------------------

@immutable
class MmReadBUpdateStep {
  const MmReadBUpdateStep({
    required this.number,
    required this.title,
    required this.state,
    required this.status,
    required this.when,
    required this.output,
    required this.sha256,
    required this.log,
    required this.facts,
  });

  factory MmReadBUpdateStep.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'number',
      'title',
      'state',
      'status',
      'when',
      'output',
      'sha256',
      'log',
      'facts',
      'executable',
    });
    object.constant('executable', false);
    return MmReadBUpdateStep(
      number: object.integer('number', min: 1, max: 99),
      title: object.text('title'),
      state: object.choice('state', MmReadStepState.byWire),
      status: object.status('status'),
      when: object.nullableText('when'),
      output: object.nullableText('output'),
      sha256: object.nullableSha('sha256'),
      log: object.objects('log', MmReadBLog.fromJson),
      facts: object.objects('facts', MmReadBFact.fromJson),
    );
  }

  final int number;
  final String title;
  final MmReadStepState state;
  final MmReadStatus status;
  final String? when;
  final String? output;
  final String? sha256;
  final List<MmReadBLog> log;
  final List<MmReadBFact> facts;
}

@immutable
class MmReadBUpdateRun {
  const MmReadBUpdateRun({
    required this.version,
    required this.game,
    required this.period,
    required this.steps,
    required this.release,
  });

  factory MmReadBUpdateRun.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'version',
      'game',
      'period',
      'steps',
      'release',
    });
    return MmReadBUpdateRun(
      version: object.nullableText('version'),
      game: object.nullableText('game'),
      period: object.nullableText('period'),
      steps: object.nullableText('steps'),
      release: object.status('release'),
    );
  }

  final String? version;
  final String? game;
  final String? period;
  final String? steps;
  final MmReadStatus release;
}

/// `update.plan.get` data(계획 읽기만 — 모든 단계 `executable: false`).
@immutable
class MmReadBUpdatePlan {
  const MmReadBUpdatePlan({
    required this.title,
    required this.steps,
    required this.history,
  });

  factory MmReadBUpdatePlan.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'title', 'steps', 'history'});
    return MmReadBUpdatePlan(
      title: object.text('title'),
      steps: object.objects('steps', MmReadBUpdateStep.fromJson),
      history: object.objects('history', MmReadBUpdateRun.fromJson),
    );
  }

  final String title;
  final List<MmReadBUpdateStep> steps;
  final List<MmReadBUpdateRun> history;
}

// --- ⑨ release.plan.get ---------------------------------------------------------

@immutable
class MmReadBBundleCheck {
  const MmReadBBundleCheck({
    required this.id,
    required this.label,
    required this.status,
    required this.checked,
  });

  factory MmReadBBundleCheck.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'id', 'label', 'status', 'checked'});
    return MmReadBBundleCheck(
      id: object.id('id'),
      label: object.text('label'),
      status: object.status('status'),
      checked: object.nullableBoolean('checked'),
    );
  }

  final String id;
  final String label;
  final MmReadStatus status;

  /// null = 확인 여부 모름(false = 확인된 미체크).
  final bool? checked;
}

@immutable
class MmReadBArtifact {
  const MmReadBArtifact({
    required this.label,
    required this.name,
    required this.sizeBytes,
    required this.sha256,
    required this.status,
  });

  factory MmReadBArtifact.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'label',
      'name',
      'size_bytes',
      'sha256',
      'status',
    });
    return MmReadBArtifact(
      label: object.text('label'),
      name: object.nullableText('name'),
      sizeBytes: object.nullableInteger('size_bytes'),
      sha256: object.nullableSha('sha256'),
      status: object.status('status'),
    );
  }

  final String label;
  final String? name;
  final int? sizeBytes;
  final String? sha256;
  final MmReadStatus status;
}

@immutable
class MmReadBReleaseRecord {
  const MmReadBReleaseRecord({
    required this.version,
    required this.data,
    required this.at,
    required this.check,
    required this.acknowledged,
  });

  factory MmReadBReleaseRecord.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'version',
      'data',
      'at',
      'check',
      'acknowledged',
    });
    return MmReadBReleaseRecord(
      version: object.nullableText('version'),
      data: object.nullableText('data'),
      at: object.nullableText('at'),
      check: object.status('check'),
      acknowledged: object.nullableText('acknowledged'),
    );
  }

  final String? version;
  final String? data;
  final String? at;
  final MmReadStatus check;
  final String? acknowledged;
}

/// `release.plan.get` data.
@immutable
class MmReadBReleasePlan {
  const MmReadBReleasePlan({
    required this.version,
    required this.dataVersion,
    required this.snapshot,
    required this.firstRun,
    required this.history,
    required this.bundles,
    required this.noteTitle,
    required this.noteLines,
    required this.noteAcknowledged,
    required this.planned,
    required this.artifacts,
    required this.builtAt,
  });

  factory MmReadBReleasePlan.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'version',
      'data_version',
      'snapshot',
      'first_run',
      'history',
      'bundles',
      'note_title',
      'note_lines',
      'note_acknowledged',
      'planned',
      'artifacts',
      'built_at',
    });
    return MmReadBReleasePlan(
      version: object.nullableText('version'),
      dataVersion: object.nullableText('data_version'),
      snapshot: object.objects('snapshot', MmReadBFact.fromJson),
      firstRun: object.objects('first_run', MmReadBFact.fromJson),
      history: object.objects('history', MmReadBReleaseRecord.fromJson),
      bundles: object.objects('bundles', MmReadBBundleCheck.fromJson),
      noteTitle: object.nullableText('note_title'),
      noteLines: object.texts('note_lines'),
      noteAcknowledged: object.texts('note_acknowledged'),
      planned: object.objects('planned', MmReadBArtifact.fromJson),
      artifacts: object.nullableObjects('artifacts', MmReadBArtifact.fromJson),
      builtAt: object.nullableText('built_at'),
    );
  }

  final String? version;
  final String? dataVersion;
  final List<MmReadBFact> snapshot;
  final List<MmReadBFact> firstRun;
  final List<MmReadBReleaseRecord> history;
  final List<MmReadBBundleCheck> bundles;
  final String? noteTitle;
  final List<String> noteLines;
  final List<String> noteAcknowledged;
  final List<MmReadBArtifact> planned;
  final List<MmReadBArtifact>? artifacts;
  final String? builtAt;
}

// --- 요청 ---------------------------------------------------------------------

/// B 요청(exact `{version: 1, method, params}`). 보내기 전에 계약 모양을 검사한다.
@immutable
class MmReadRequestB {
  const MmReadRequestB._(this.method, this.params);

  const MmReadRequestB.overview() : this._(MmReadMethodB.overview, const {});

  const MmReadRequestB.updatePlan()
    : this._(MmReadMethodB.updatePlan, const {});

  const MmReadRequestB.releasePlan()
    : this._(MmReadMethodB.releasePlan, const {});

  factory MmReadRequestB.studentsDetail(String studentId) =>
      MmReadRequestB._(MmReadMethodB.studentsDetail, _student(studentId));

  factory MmReadRequestB.studentsGifts(String studentId) =>
      MmReadRequestB._(MmReadMethodB.studentsGifts, _student(studentId));

  factory MmReadRequestB.studentsGrowth(String studentId) =>
      MmReadRequestB._(MmReadMethodB.studentsGrowth, _student(studentId));

  factory MmReadRequestB.installationsLinks({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    int limit = mmReadPageLimit,
  }) => MmReadRequestB._(
    MmReadMethodB.installationsLinks,
    _list(query, filterIds, categoryIds, cursor, limit),
  );

  /// [previewId]가 있으면 [snapshotId]도 있어야 한다(목록 첫 Page의 snapshot).
  factory MmReadRequestB.recognition({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    required MmReadResolution resolution,
    String? previewId,
    String? snapshotId,
    int limit = mmReadPageLimit,
  }) {
    if (previewId != null &&
        (previewId.isEmpty ||
            previewId.length > 256 ||
            !_bId.hasMatch(previewId))) {
      throw const MmReadFormatException('params.preview_id: 모양이 다릅니다');
    }
    if (snapshotId != null && !_sha256.hasMatch(snapshotId)) {
      throw const MmReadFormatException('params.snapshot_id: 모양이 다릅니다');
    }
    if (previewId != null && snapshotId == null) {
      throw const MmReadFormatException(
        'params.snapshot_id: preview_id에는 snapshot이 필요합니다',
      );
    }
    return MmReadRequestB._(MmReadMethodB.recognition, {
      ..._list(query, filterIds, categoryIds, cursor, limit),
      'resolution_id': resolution.wire,
      'preview_id': previewId,
      'snapshot_id': snapshotId,
    });
  }

  factory MmReadRequestB.changes({
    required String query,
    required List<String> filterIds,
    required List<String> categoryIds,
    required String? cursor,
    required String? baseId,
    int limit = mmReadPageLimit,
  }) {
    if (baseId != null &&
        (baseId.isEmpty || baseId.length > 256 || !_bId.hasMatch(baseId))) {
      throw const MmReadFormatException('params.base_id: 모양이 다릅니다');
    }
    return MmReadRequestB._(MmReadMethodB.changes, {
      ..._list(query, filterIds, categoryIds, cursor, limit),
      'base_id': baseId,
    });
  }

  static Map<String, Object?> _student(String studentId) {
    if (!_studentId.hasMatch(studentId)) {
      throw const MmReadFormatException('params.student_id: 모양이 다릅니다');
    }
    return {'student_id': studentId};
  }

  static Map<String, Object?> _list(
    String query,
    List<String> filterIds,
    List<String> categoryIds,
    String? cursor,
    int limit,
  ) {
    MmReadRequest._checkList(query, cursor, limit);
    return {
      'query': query,
      'filter_ids': List<String>.unmodifiable(filterIds),
      'category_ids': List<String>.unmodifiable(categoryIds),
      'cursor': cursor,
      'limit': limit,
    };
  }

  final String method;
  final Map<String, Object?> params;

  Map<String, Object?> toJson() => {
    'version': mmReadProtocolVersion,
    'method': method,
    'params': params,
  };
}
