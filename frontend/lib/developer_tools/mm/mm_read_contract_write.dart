// 메타데이터 관리 도구 쓰기 strict 계약(MMC, `contracts/developer-tools-metadata-write-v1.schema.json`, CF 2026-11-17 18:38 B0
// 수용 · 사용자 결정 D1 ~ D4).
//
// - 메서드 9 = 쓰기 표 `write.capabilities` + 쓰기 6(경고 확인 · 별명 · 항목 이름 · 변경 승인 · 보류 · 동봉물 체크) + 미리보기 2(갱신 단계 ·
//   릴리스 빌드). 요청은 exact `{version: 1, method, params}`이고 쓰기 · 미리보기는 모두 `expected_snapshot_id`(화면이 본 Page의
//   snapshot)를 싣는다. 보내기 전에 모양을 검사한다.
// - 쓰기 Page = 읽기 Page 6키 + `previous_snapshot_id`(= 보낸 snapshot). availability는 available/partial만이다. 바뀐 보기는 승인된
//   읽기 decoder(A 별명 · 아이템, B 점검 · 변경 · 배포)로 그대로 읽는다. 영수증 capability는 메서드마다 하나로 고정한다.
// - 미리보기는 snapshot == previous(쓰기 0)이고 `written: false` · `requires_user_pc: true`가 고정이다. 실제 갱신 · 릴리스 실행
//   메서드는 없다(`update_execute` · `release_build`는 늘 꺼짐).
// - capability 13키(A 9 + 새 4)는 `write.capabilities` 하나에서만 온다(A `capabilities`는 전부 false 그대로 — CF 판단 1).
part of 'mm_read_contract.dart';

/// 쓰기 표 1 + 쓰기 6 + 미리보기 2.
abstract final class MmWriteMethod {
  static const capabilities = 'metadata.manager.write.capabilities';
  static const checksAcknowledge = 'metadata.manager.checks.acknowledge';
  static const aliasesSet = 'metadata.manager.students.aliases.set';
  static const itemNameSet = 'metadata.manager.items.name.set';
  static const changesApprove = 'metadata.manager.changes.approve';
  static const changesHold = 'metadata.manager.changes.hold';
  static const bundleSet = 'metadata.manager.release.bundle.set';
  static const updateStepDryRun = 'metadata.manager.update.step.dry_run';
  static const releaseBuildDryRun = 'metadata.manager.release.build.dry_run';

  static const all = [
    capabilities,
    checksAcknowledge,
    aliasesSet,
    itemNameSet,
    changesApprove,
    changesHold,
    bundleSet,
    updateStepDryRun,
    releaseBuildDryRun,
  ];
}

/// 쓰기 capability 13키(계약 고정 순서 — A 9키 뒤에 새 4키).
enum MmWriteCapability {
  aliasesEdit('aliases_edit'),
  itemNamesEdit('item_names_edit'),
  installationsEdit('installations_edit'),
  assetsCheck('assets_check'),
  checksStart('checks_start'),
  changesReview('changes_review'),
  updateExecute('update_execute'),
  releaseBuild('release_build'),
  formsEdit('forms_edit'),
  checksAcknowledge('checks_acknowledge'),
  releaseBundleCheck('release_bundle_check'),
  updateDryRun('update_dry_run'),
  releaseDryRun('release_dry_run');

  const MmWriteCapability(this.wire);

  final String wire;

  static final byWire = {for (final value in values) value.wire: value};

  /// 영수증에 나올 수 있는 5종(실제로 무언가를 남기는 쓰기).
  static const recording = {
    aliasesEdit,
    itemNamesEdit,
    changesReview,
    checksAcknowledge,
    releaseBundleCheck,
  };
}

/// 쓰기가 남는 자리 3종.
enum MmWriteStorageKind {
  repository('repository', '저장소 파일'),
  userFolder('user_folder', '사용자 폴더'),
  none('none', '쓰지 않음');

  const MmWriteStorageKind(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 상대 경로(절대 경로 · 드라이브 문자 · `.` / `..` 구간 없음, 최대 512자).
final _writePath = RegExp(
  r'^(?!\.{1,2}(?:/|$))[A-Za-z0-9_.-]+(?:/(?!\.{1,2}(?:/|$))[A-Za-z0-9_.-]+)*$',
);

/// 한 줄 글(제어 문자 없음).
final _writeLine = RegExp(r'^[^\x00-\x1f\x7f]+$');
final _writeArgument = RegExp(r'^[^\x00-\x1f\x7f]*$');
final _writeTool = RegExp(r'^[A-Za-z0-9_.:/-]+$');
final _writeArtifactName = RegExp(r'^[A-Za-z0-9_.-]+$');
final _writeUtc = RegExp(
  r'^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(\.\d+)?Z$',
);

/// 영수증 판 상한(계약 2^31 - 1).
const mmWriteMaxRevision = 2147483647;

/// 학생 한 명의 별명 수 · 한 번에 승인하는 변경 수 상한.
const mmWriteMaxAliases = 32;
const mmWriteMaxChanges = 200;

bool _isWritePath(String value) =>
    value.length <= 512 && _writePath.hasMatch(value);

bool _isLine(String value, int max) =>
    _writeLine.hasMatch(value) && mmReadLength(value) <= max;

extension _ObjWrite on _Obj {
  String line(String key, {int max = mmReadTextMaxLength}) {
    final value = string(key);
    if (!_isLine(value, max)) {
      throw MmReadFormatException('${at(key)}: 한 줄 글($max자 이하)이 아닙니다');
    }
    return value;
  }

  String? nullableLine(String key) {
    if (raw(key) == null) return null;
    return line(key);
  }

  String? writePath(String key) {
    final value = nullableString(key);
    if (value != null && !_isWritePath(value)) {
      throw MmReadFormatException('${at(key)}: 상대 경로 모양이 아닙니다');
    }
    return value;
  }

  void nullConstant(String key) {
    if (raw(key) != null) {
      throw MmReadFormatException('${at(key)}: null이어야 합니다');
    }
  }
}

/// 쓰기가 남는 자리. `none`이면 경로 없음, 그 밖은 저장소 · 사용자 폴더 기준 상대 경로.
@immutable
class MmWriteStorage {
  const MmWriteStorage(this.kind, this.display);

  factory MmWriteStorage.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'display'});
    final kind = object.choice('kind', MmWriteStorageKind.byWire);
    final display = object.writePath('display');
    if ((kind == MmWriteStorageKind.none) != (display == null)) {
      throw MmReadFormatException('$path: none이면 경로가 없고, 그 밖은 경로가 있어야 합니다');
    }
    return MmWriteStorage(kind, display);
  }

  final MmWriteStorageKind kind;
  final String? display;
}

/// capability 한 칸. 켜짐이면 사유 null, 꺼짐이면 사유 한 줄.
@immutable
class MmWriteCapabilityEntry {
  const MmWriteCapabilityEntry({
    required this.enabled,
    required this.disabledReason,
    required this.storage,
  });

  factory MmWriteCapabilityEntry.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'enabled',
      'disabled_reason',
      'storage',
    });
    final enabled = object.boolean('enabled');
    final reason = object.nullableLine('disabled_reason');
    if (enabled != (reason == null)) {
      throw MmReadFormatException('$path: 켜짐이면 사유가 없고, 꺼짐이면 사유가 있어야 합니다');
    }
    return MmWriteCapabilityEntry(
      enabled: enabled,
      disabledReason: reason,
      storage: MmWriteStorage.fromJson(
        object.raw('storage'),
        object.at('storage'),
      ),
    );
  }

  final bool enabled;
  final String? disabledReason;
  final MmWriteStorage storage;
}

/// 쓰기 표 13키. 실제 갱신 · 릴리스 실행(`update_execute` · `release_build`)은 늘 꺼짐이다.
@immutable
class MmWriteCapabilities {
  const MmWriteCapabilities(this.entries);

  factory MmWriteCapabilities.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, {
      for (final capability in MmWriteCapability.values) capability.wire,
    });
    final entries = {
      for (final capability in MmWriteCapability.values)
        capability: MmWriteCapabilityEntry.fromJson(
          object.raw(capability.wire),
          object.at(capability.wire),
        ),
    };
    for (final capability in const [
      MmWriteCapability.updateExecute,
      MmWriteCapability.releaseBuild,
    ]) {
      if (entries[capability]!.enabled) {
        throw MmReadFormatException(
          '${object.at(capability.wire)}: 실제 실행은 v1에서 켜질 수 없습니다',
        );
      }
    }
    return MmWriteCapabilities(Map.unmodifiable(entries));
  }

  final Map<MmWriteCapability, MmWriteCapabilityEntry> entries;
}

/// 쓰기 영수증: 무엇을(capability) 어디에(storage) 몇 번째 판으로 언제 남겼나.
@immutable
class MmWriteReceipt {
  const MmWriteReceipt({
    required this.capability,
    required this.storage,
    required this.revision,
    required this.recordedAt,
  });

  factory MmWriteReceipt.fromJson(
    Object? raw,
    String path,
    MmWriteCapability expected,
  ) {
    final object = _Obj(raw, path, const {
      'capability',
      'storage',
      'revision',
      'recorded_at',
    });
    final capability = object.choice('capability', MmWriteCapability.byWire);
    if (!MmWriteCapability.recording.contains(capability) ||
        capability != expected) {
      throw MmReadFormatException(
        '${object.at('capability')}: ${expected.wire}이어야 합니다',
      );
    }
    final storage = MmWriteStorage.fromJson(
      object.raw('storage'),
      object.at('storage'),
    );
    if (storage.kind == MmWriteStorageKind.none) {
      throw MmReadFormatException('${object.at('storage')}: 남긴 자리가 없습니다');
    }
    final recordedAt = object.string('recorded_at');
    if (!_writeUtc.hasMatch(recordedAt)) {
      throw MmReadFormatException(
        '${object.at('recorded_at')}: UTC 시각 모양이 아닙니다',
      );
    }
    return MmWriteReceipt(
      capability: capability,
      storage: storage,
      revision: object.integer('revision', min: 1, max: mmWriteMaxRevision),
      recordedAt: recordedAt,
    );
  }

  final MmWriteCapability capability;
  final MmWriteStorage storage;
  final int revision;
  final String recordedAt;
}

/// 쓰기 결과 = 영수증 + 바뀐 보기(승인된 읽기 꼴).
@immutable
class MmWriteResult<V> {
  const MmWriteResult(this.receipt, this.view);

  final MmWriteReceipt receipt;
  final V view;

  static MmWriteResult<V> Function(Object? raw, String path) parser<V>(
    MmWriteCapability capability,
    String key,
    V Function(Object? raw, String path) parse,
  ) => (raw, path) {
    final object = _Obj(raw, path, {'receipt', key});
    return MmWriteResult(
      MmWriteReceipt.fromJson(
        object.raw('receipt'),
        object.at('receipt'),
        capability,
      ),
      parse(object.raw(key), object.at(key)),
    );
  };
}

/// 승인 응답의 바뀐 변경 1 ~ 200개.
List<MmReadBChange> _writeChanges(Object? raw, String path) {
  if (raw is! List || raw.isEmpty || raw.length > mmWriteMaxChanges) {
    throw MmReadFormatException('$path: 변경 1 ~ $mmWriteMaxChanges개가 아닙니다');
  }
  return List.unmodifiable([
    for (final (index, item) in raw.indexed)
      MmReadBChange.fromJson(item, '$path[$index]'),
  ]);
}

/// 미리보기가 실제 실행 때 쓸 도구 한 줄.
@immutable
class MmDryRunTool {
  const MmDryRunTool(this.tool, this.arguments);

  factory MmDryRunTool.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'tool', 'arguments'});
    final tool = object.string('tool');
    if (tool.isEmpty || tool.length > 256 || !_writeTool.hasMatch(tool)) {
      throw MmReadFormatException('${object.at('tool')}: 도구 이름 모양이 아닙니다');
    }
    final arguments = object.strings('arguments');
    if (arguments.length > 32 ||
        arguments.any(
          (value) =>
              mmReadLength(value) > 512 || !_writeArgument.hasMatch(value),
        )) {
      throw MmReadFormatException('${object.at('arguments')}: 인자 모양이 아닙니다');
    }
    return MmDryRunTool(tool, List.unmodifiable(arguments));
  }

  final String tool;
  final List<String> arguments;
}

/// 바뀔 자리 6종.
enum MmDryRunChangeKind {
  store('store', '공용 저장소'),
  lock('lock', '잠금 파일'),
  repository('repository', '저장소 파일'),
  userFolder('user_folder', '사용자 폴더'),
  releaseOutput('release_output', '배포 산출물'),
  none('none', '바뀌지 않음');

  const MmDryRunChangeKind(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 바뀌는 방법 4종.
enum MmDryRunChangeType {
  add('add', '추가'),
  modify('modify', '수정'),
  replace('replace', '교체'),
  none('none', '—');

  const MmDryRunChangeType(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

/// 실제 실행 때 바뀔 것 한 줄(미리보기는 아무것도 쓰지 않는다).
@immutable
class MmDryRunChange {
  const MmDryRunChange({
    required this.kind,
    required this.target,
    required this.change,
    required this.note,
  });

  factory MmDryRunChange.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'kind', 'target', 'change', 'note'});
    final kind = object.choice('kind', MmDryRunChangeKind.byWire);
    final target = object.writePath('target');
    final change = object.choice('change', MmDryRunChangeType.byWire);
    final none = kind == MmDryRunChangeKind.none;
    if (none != (target == null) ||
        none != (change == MmDryRunChangeType.none)) {
      throw MmReadFormatException(
        '$path: none이면 대상 · 변경이 없고, 그 밖은 둘 다 있어야 합니다',
      );
    }
    return MmDryRunChange(
      kind: kind,
      target: target,
      change: change,
      note: object.text('note'),
    );
  }

  final MmDryRunChangeKind kind;
  final String? target;
  final MmDryRunChangeType change;
  final String note;
}

/// 산출물 종류 8종.
enum MmDryRunArtifactKind {
  executable('executable', '실행 파일'),
  folder('folder', '폴더'),
  zip('zip', '압축'),
  manifest('manifest', '목록'),
  snapshot('snapshot', '스냅샷'),
  spec('spec', '명세'),
  changelog('changelog', '변경 기록'),
  checksum('checksum', '해시');

  const MmDryRunArtifactKind(this.wire, this.label);

  final String wire;
  final String label;

  static final byWire = {for (final value in values) value.wire: value};
}

@immutable
class MmDryRunArtifact {
  const MmDryRunArtifact({
    required this.name,
    required this.kind,
    required this.note,
  });

  factory MmDryRunArtifact.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {'name', 'kind', 'note'});
    final name = object.string('name');
    if (name.isEmpty ||
        name.length > 256 ||
        !_writeArtifactName.hasMatch(name)) {
      throw MmReadFormatException('${object.at('name')}: 산출물 이름 모양이 아닙니다');
    }
    return MmDryRunArtifact(
      name: name,
      kind: object.choice('kind', MmDryRunArtifactKind.byWire),
      note: object.text('note'),
    );
  }

  final String name;
  final MmDryRunArtifactKind kind;
  final String note;
}

/// 준비됨이면 막힘 0, 막힘이면 이유 1개 이상(최대 32줄).
List<String> _dryRunBlockers(_Obj object, bool ready) {
  final blocked = [
    for (final (index, item) in object.list('blocked_by').indexed)
      if (item is String && _isLine(item, mmReadTextMaxLength))
        item
      else
        throw MmReadFormatException(
          '${object.at('blocked_by')}[$index]: 한 줄 글이 아닙니다',
        ),
  ];
  if (blocked.length > 32 || ready != blocked.isEmpty) {
    throw MmReadFormatException(
      '${object.at('blocked_by')}: 준비됨이면 비고, 막힘이면 1 ~ 32줄이어야 합니다',
    );
  }
  return List.unmodifiable(blocked);
}

List<T> _dryRunList<T>(
  _Obj object,
  String key,
  int max,
  T Function(Object? raw, String path) parse,
) {
  final values = object.objects(key, parse);
  if (values.length > max) {
    throw MmReadFormatException('${object.at(key)}: $max개를 넘습니다');
  }
  return List.unmodifiable(values);
}

/// 갱신 단계 미리보기(쓰기 0). 실제 실행은 사용자 PC 전용 · 별도 승인이다.
@immutable
class MmDryRunStep {
  const MmDryRunStep({
    required this.stepNumber,
    required this.title,
    required this.ready,
    required this.blockedBy,
    required this.wouldRun,
    required this.expectedChanges,
  });

  factory MmDryRunStep.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'step_number',
      'title',
      'ready',
      'blocked_by',
      'would_run',
      'expected_changes',
      'requires_user_pc',
      'written',
    });
    object.constant('requires_user_pc', true);
    object.constant('written', false);
    final ready = object.boolean('ready');
    return MmDryRunStep(
      stepNumber: object.integer('step_number', min: 1, max: 99),
      title: object.text('title'),
      ready: ready,
      blockedBy: _dryRunBlockers(object, ready),
      wouldRun: _dryRunList(object, 'would_run', 16, MmDryRunTool.fromJson),
      expectedChanges: _dryRunList(
        object,
        'expected_changes',
        64,
        MmDryRunChange.fromJson,
      ),
    );
  }

  final int stepNumber;
  final String title;
  final bool ready;
  final List<String> blockedBy;
  final List<MmDryRunTool> wouldRun;
  final List<MmDryRunChange> expectedChanges;
}

/// 릴리스 빌드 미리보기(쓰기 0).
@immutable
class MmDryRunRelease {
  const MmDryRunRelease({
    required this.ready,
    required this.blockedBy,
    required this.wouldRun,
    required this.expectedArtifacts,
    required this.expectedChanges,
  });

  factory MmDryRunRelease.fromJson(Object? raw, String path) {
    final object = _Obj(raw, path, const {
      'ready',
      'blocked_by',
      'would_run',
      'expected_artifacts',
      'expected_changes',
      'requires_user_pc',
      'written',
    });
    object.constant('requires_user_pc', true);
    object.constant('written', false);
    final ready = object.boolean('ready');
    return MmDryRunRelease(
      ready: ready,
      blockedBy: _dryRunBlockers(object, ready),
      wouldRun: _dryRunList(object, 'would_run', 16, MmDryRunTool.fromJson),
      expectedArtifacts: _dryRunList(
        object,
        'expected_artifacts',
        32,
        MmDryRunArtifact.fromJson,
      ),
      expectedChanges: _dryRunList(
        object,
        'expected_changes',
        64,
        MmDryRunChange.fromJson,
      ),
    );
  }

  final bool ready;
  final List<String> blockedBy;
  final List<MmDryRunTool> wouldRun;
  final List<MmDryRunArtifact> expectedArtifacts;
  final List<MmDryRunChange> expectedChanges;
}

T Function(Object? raw, String path) _plan<T>(
  T Function(Object? raw, String path) parse,
) => (raw, path) {
  final object = _Obj(raw, path, const {'plan'});
  return parse(object.raw('plan'), object.at('plan'));
};

/// 쓰기 · 미리보기 Page: 읽기 Page 6키 + `previous_snapshot_id`. availability는 available/partial만.
@immutable
class MmWritePage<T> {
  const MmWritePage({
    required this.availability,
    required this.snapshotId,
    required this.previousSnapshotId,
    required this.data,
    required this.reasons,
  });

  final MmReadAvailability availability;
  final String snapshotId;
  final String previousSnapshotId;
  final T data;
  final List<MmUnavailableReason> reasons;
}

/// envelope를 읽어 `result`를 돌려준다. `ok: false`면 [MmReadRemoteError].
Object? _writeEnvelopeResult(Object? message) {
  if (message is! Map) {
    throw const MmReadFormatException('envelope: 객체가 아닙니다');
  }
  final ok = message['ok'];
  if (ok is! bool) {
    throw const MmReadFormatException('envelope.ok: bool이 아닙니다');
  }
  final envelope = _Obj(
    message,
    'envelope',
    ok ? const {'version', 'ok', 'result'} : const {'version', 'ok', 'error'},
  );
  envelope.constant('version', mmReadProtocolVersion);
  if (!ok) {
    final error = _Obj(envelope.raw('error'), 'envelope.error', const {
      'type',
      'message',
    });
    throw MmReadRemoteError(
      type: error.choice('type', MmReadErrorType.byWire),
      message: error.string('message'),
    );
  }
  return envelope.raw('result');
}

/// 쓰기 · 미리보기 응답을 읽는다. [expectedSnapshotId] = 보낸 snapshot. 쓰기는 snapshot이 바뀌고([dryRun] false),
/// 미리보기는 그대로다([dryRun] true).
MmWritePage<T> parseMmWriteResponse<T>(
  Object? message,
  T Function(Object? raw, String path) parse, {
  required Set<MmUnavailableReason> allowed,
  required String expectedSnapshotId,
  bool dryRun = false,
}) {
  final object = _Obj(_writeEnvelopeResult(message), 'result', const {
    'schema_version',
    'availability',
    'snapshot_id',
    'previous_snapshot_id',
    'state_revision',
    'data',
    'unavailable_reasons',
  });
  object.constant('schema_version', 1);
  final availability = object.choice('availability', const {
    'available': MmReadAvailability.available,
    'partial': MmReadAvailability.partial,
  });
  final snapshot = object.sha('snapshot_id');
  final previous = object.sha('previous_snapshot_id');
  object.nullConstant('state_revision');
  final reasons = [
    for (final (index, item) in object.list('unavailable_reasons').indexed)
      if (item is String && allowed.contains(MmUnavailableReason.byWire[item]))
        MmUnavailableReason.byWire[item]!
      else
        throw MmReadFormatException(
          '${object.at('unavailable_reasons')}[$index]: 이 Page의 닫힌 사유 ${allowed.length}종이 아닙니다',
        ),
  ];
  if (reasons.toSet().length != reasons.length) {
    throw MmReadFormatException(
      '${object.at('unavailable_reasons')}: 같은 사유가 두 번 있습니다',
    );
  }
  if ((availability == MmReadAvailability.available) != reasons.isEmpty) {
    throw MmReadFormatException(
      '${object.at('unavailable_reasons')}: available은 사유 0, partial은 사유 1개 이상이어야 합니다',
    );
  }
  if (previous != expectedSnapshotId) {
    throw MmReadFormatException(
      '${object.at('previous_snapshot_id')}: 보낸 snapshot과 다릅니다',
    );
  }
  if (dryRun != (snapshot == previous)) {
    throw MmReadFormatException(
      dryRun
          ? '${object.at('snapshot_id')}: 미리보기는 snapshot이 바뀌지 않아야 합니다'
          : '${object.at('snapshot_id')}: 쓰기 뒤 snapshot이 그대로입니다',
    );
  }
  return MmWritePage(
    availability: availability,
    snapshotId: snapshot,
    previousSnapshotId: previous,
    data: parse(object.raw('data'), object.at('data')),
    reasons: List.unmodifiable(reasons),
  );
}

/// `write.capabilities` 응답(available · 사유 0 · snapshot 있음 · state_revision null).
MmReadPage<MmWriteCapabilities> parseMmWriteCapabilitiesResponse(
  Object? message,
) {
  final page = parseMmReadResponse(
    message,
    MmWriteCapabilities.fromJson,
    allowed: const {},
  );
  if (page.availability != MmReadAvailability.available ||
      page.snapshotId == null ||
      page.stateRevision != null) {
    throw const MmReadFormatException(
      'result: 쓰기 표는 available · snapshot 있음 · state_revision null이어야 합니다',
    );
  }
  return page;
}

// --- 요청 ---------------------------------------------------------------------

void _requireWrite(bool value, String message) {
  if (!value) throw MmReadFormatException('params.$message');
}

bool _isWriteId(String value) =>
    value.isNotEmpty && value.length <= 256 && _bId.hasMatch(value);

/// exact 쓰기 요청. 보내기 전에 계약 모양을 검사한다.
@immutable
class MmWriteRequest {
  const MmWriteRequest._(this.method, this.params);

  const MmWriteRequest.capabilities()
    : this._(MmWriteMethod.capabilities, const {});

  factory MmWriteRequest.acknowledge({
    required String checkId,
    required String reason,
    required String expectedSnapshotId,
  }) {
    _requireWrite(_isWriteId(checkId), 'check_id: 식별자 모양이 아닙니다');
    _requireWrite(_isLine(reason, mmReadTextMaxLength), 'reason: 한 줄 글이 아닙니다');
    return MmWriteRequest._(MmWriteMethod.checksAcknowledge, {
      'check_id': checkId,
      'reason': reason,
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.aliasesSet({
    required String studentId,
    required List<String> aliases,
    required String expectedSnapshotId,
  }) {
    _requireWrite(
      mmReadIsStudentId(studentId),
      'student_id: student id 모양이 아닙니다',
    );
    _requireWrite(
      aliases.length <= mmWriteMaxAliases &&
          aliases.toSet().length == aliases.length &&
          aliases.every((alias) => _isLine(alias, 100)),
      'aliases: 별명 $mmWriteMaxAliases개 이하 · 한 줄 100자 이하 · 중복 없음이어야 합니다',
    );
    return MmWriteRequest._(MmWriteMethod.aliasesSet, {
      'student_id': studentId,
      'aliases': List<String>.unmodifiable(aliases),
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.itemNameSet({
    required String itemId,
    required String name,
    required String expectedSnapshotId,
  }) {
    _requireWrite(_isWriteId(itemId), 'item_id: 식별자 모양이 아닙니다');
    _requireWrite(_isLine(name, 100), 'name: 한 줄 100자 이하가 아닙니다');
    return MmWriteRequest._(MmWriteMethod.itemNameSet, {
      'item_id': itemId,
      'name': name,
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.approve({
    required List<String> changeIds,
    required String? reason,
    required String expectedSnapshotId,
  }) {
    _requireWrite(
      changeIds.isNotEmpty &&
          changeIds.length <= mmWriteMaxChanges &&
          changeIds.toSet().length == changeIds.length &&
          changeIds.every(_isWriteId),
      'change_ids: 변경 1 ~ $mmWriteMaxChanges개 · 중복 없음이어야 합니다',
    );
    _requireWrite(
      reason == null || _isLine(reason, mmReadTextMaxLength),
      'reason: 한 줄 글이 아닙니다',
    );
    return MmWriteRequest._(MmWriteMethod.changesApprove, {
      'change_ids': List<String>.unmodifiable(changeIds),
      'reason': reason,
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.hold({
    required String changeId,
    required String? reason,
    required String expectedSnapshotId,
  }) {
    _requireWrite(_isWriteId(changeId), 'change_id: 식별자 모양이 아닙니다');
    _requireWrite(
      reason == null || _isLine(reason, mmReadTextMaxLength),
      'reason: 한 줄 글이 아닙니다',
    );
    return MmWriteRequest._(MmWriteMethod.changesHold, {
      'change_id': changeId,
      'reason': reason,
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.bundleSet({
    required String bundleId,
    required bool checked,
    required String expectedSnapshotId,
  }) {
    _requireWrite(_isWriteId(bundleId), 'bundle_id: 식별자 모양이 아닙니다');
    return MmWriteRequest._(MmWriteMethod.bundleSet, {
      'bundle_id': bundleId,
      'checked': checked,
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.updateStepDryRun({
    required int stepNumber,
    required String expectedSnapshotId,
  }) {
    _requireWrite(
      stepNumber >= 1 && stepNumber <= 99,
      'step_number: 1 ~ 99가 아닙니다',
    );
    return MmWriteRequest._(MmWriteMethod.updateStepDryRun, {
      'step_number': stepNumber,
      'expected_snapshot_id': _expected(expectedSnapshotId),
    });
  }

  factory MmWriteRequest.releaseBuildDryRun({
    required String expectedSnapshotId,
  }) => MmWriteRequest._(MmWriteMethod.releaseBuildDryRun, {
    'expected_snapshot_id': _expected(expectedSnapshotId),
  });

  static String _expected(String value) {
    _requireWrite(
      _sha256.hasMatch(value),
      'expected_snapshot_id: SHA-256 모양이 아닙니다',
    );
    return value;
  }

  final String method;
  final Map<String, Object?> params;

  /// 보낸 snapshot(쓰기 표는 null).
  String? get expectedSnapshotId => params['expected_snapshot_id'] as String?;

  Map<String, Object?> toJson() => {
    'version': mmReadProtocolVersion,
    'method': method,
    'params': params,
  };
}

/// 메서드별 응답 decoder(바뀐 보기는 승인된 읽기 decoder 그대로).
abstract final class MmWriteData {
  static final acknowledged = MmWriteResult.parser(
    MmWriteCapability.checksAcknowledge,
    'view',
    MmReadBOverview.fromJson,
  );
  static final aliases = MmWriteResult.parser(
    MmWriteCapability.aliasesEdit,
    'view',
    MmReadStudentAliases.fromJson,
  );
  static final itemName = MmWriteResult.parser(
    MmWriteCapability.itemNamesEdit,
    'item',
    MmReadItem.fromJson,
  );
  static final approved = MmWriteResult.parser(
    MmWriteCapability.changesReview,
    'changes',
    _writeChanges,
  );
  static final held = MmWriteResult.parser(
    MmWriteCapability.changesReview,
    'change',
    MmReadBChange.fromJson,
  );
  static final bundle = MmWriteResult.parser(
    MmWriteCapability.releaseBundleCheck,
    'view',
    MmReadBReleasePlan.fromJson,
  );
  static final step = _plan(MmDryRunStep.fromJson);
  static final release = _plan(MmDryRunRelease.fromJson);
}
