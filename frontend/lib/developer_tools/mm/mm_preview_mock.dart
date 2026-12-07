// Mock 미리보기 예시 자료(MM1, FD-184). `BA_PLANNER_DEVELOPER_TOOL_MOCK=true` + `BA_PLANNER_DEVELOPER_TOOL_PREVIEW=true`일 때만 쓴다.
//
// 시안 page `metadata`(캔버스 1793761188-dfea)의 예시 값을 [MetadataPreviewSource] 임시 꼴로 옮겼다. 학생 · 아이템 이름은 게임 것,
// student id · item id · 수량 · 버전은 **시안 예시**(실제 값 아님)다. 경로는 일반 예시만, 키 값 · 닉네임 · UID · 친구 코드 · 실제
// 사용자 경로는 없다. 쓰기(별명 적용 · 경고 확인함)는 이 객체 메모리 안에서만 바뀐다(파일 쓰기 0, 다시 열면 처음 값).
// 장면 [MmPreviewScene]: 점검 막힘(MM-Overview) · 점검 통과(MM-Overview-Ready).
// MMA: 목록은 서버 facet · 이어 읽기 꼴([MmStudentPage] · [MmItemPage])로 준다. facet · 수 · 거르기 · 정렬은 **Mock 안에서만** 계산하고
// 지금 화면 그대로다(학생 필터 6 · AND, 아이템 분류 11 · 필터 5 · 문제 먼저, 수 = 예시 전체 기준). 실제 모드는 이 규칙을 쓰지 않는다.
// R-39: ⑥ JP 추가 후보 칸의 "학생 추가 승인"은 [MmAdditionsSource.mock](MMC 계약 초안 5 예시에서 시작)을 연다.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'mm_additions_source.dart';
import 'mm_parts.dart';
import 'mm_preview_source.dart';
import 'mm_read_contract.dart';
import 'mm_tabs.dart';

/// 미리보기 장면.
enum MmPreviewScene {
  blocked('점검 막힘'),
  ready('점검 통과');

  const MmPreviewScene(this.label);

  final String label;
}

/// 예시 자료 출처(시안 예시 버전).
const _students = MmStoreSource('students', 'jp-1.74.0');
const _items = MmStoreSource('items', 'jp-1.74.0');
const _gifts = MmStoreSource('gifts', 'jp-1.74.0');
const _manual = MmManualSource();

/// 학생 한 줄 예시(이름 · id · 학교 · 공격 · 방어 · 폼 · KR 출시).
typedef _Row = (String, String, String, String, String, int, bool);

const List<_Row> _rows = [
  ('나구사', 'student_10120', '백귀야행', '진동', '탄력', 1, true),
  ('네루(교복)', 'student_10081', '밀레니엄', '폭발', '경장', 2, true),
  ('네루(바니걸)', 'student_10066', '밀레니엄', '관통', '경장', 2, true),
  ('노노미', 'student_10007', '아비도스', '관통', '경장', 2, true),
  ('노노미(수영복)', 'student_10085', '아비도스', '신비', '경장', 2, true),
  ('노도카', 'student_10044', '붉은겨울', '관통', '경장', 2, true),
  ('노도카(온천)', 'student_10098', '붉은겨울', '폭발', '중장', 2, true),
  ('노아', 'student_10040', '밀레니엄', '관통', '특수', 2, true),
  ('노아(파자마)', 'student_10113', '밀레니엄', '신비', '탄력', 2, false),
  ('노조미', 'student_10070', '하이랜더', '폭발', '경장', 1, true),
  ('니야', 'student_10097', '백귀야행', '신비', '특수', 1, true),
  ('레이사', 'student_10035', '트리니티', '관통', '중장', 2, true),
  ('레이사(매지컬)', 'student_10112', '트리니티', '진동', '특수', 2, false),
  ('렌게', 'student_10052', '백귀야행', '관통', '경장', 2, true),
  ('렌게(수영복)', 'student_10102', '백귀야행', '진동', '중장', 2, true),
  ('루미', 'student_10076', '산해경', '폭발', '탄력', 1, true),
  ('리오', 'student_10101', '밀레니엄', '신비', '중장', 2, true),
  ('리오(무장)', 'student_10156', '밀레니엄', '진동', '특수', 2, true),
  ('마리', 'student_10031', '트리니티', '신비', '경장', 3, true),
  ('마리(아이돌)', 'student_10087', '트리니티', '신비', '특수', 3, true),
  ('마리(체육복)', 'student_10060', '트리니티', '관통', '경장', 3, true),
  ('마리나', 'student_10072', '붉은겨울', '폭발', '중장', 2, true),
  ('마리나(치파오)', 'student_10108', '붉은겨울', '진동', '탄력', 2, true),
  ('마시로', 'student_10016', '트리니티', '관통', '특수', 2, true),
  ('마시로(수영복)', 'student_10057', '트리니티', '관통', '경장', 2, true),
  ('마코토', 'student_10063', '게헨나', '폭발', '탄력', 1, true),
  ('마키', 'student_10014', '밀레니엄', '폭발', '경장', 2, true),
  ('마키(캠핑)', 'student_10090', '밀레니엄', '관통', '경장', 2, true),
  ('메구', 'student_10074', '붉은겨울', '폭발', '특수', 1, true),
  ('모모이', 'student_10017', '밀레니엄', '폭발', '경장', 2, true),
  ('모모이(메이드)', 'student_10094', '밀레니엄', '신비', '탄력', 2, true),
  ('모미지', 'student_10069', '붉은겨울', '관통', '경장', 1, true),
  ('모에', 'student_10078', 'SRT', '폭발', '중장', 1, true),
  ('무츠키', 'student_10011', '게헨나', '폭발', '경장', 2, true),
  ('무츠키(새해)', 'student_10079', '게헨나', '관통', '경장', 2, true),
  ('슌(수영복)', 'student_10104', '산해경', '신비', '중장', 2, true),
  ('호시노(무장)', 'student_10161', '아비도스', '신비', '중장', 3, true),
];

/// 시안 예시 별명(저장된 값).
const Map<String, List<String>> _initialAliases = {
  'student_10112': ['매지컬 레이사', '마법소녀 레이사', '레이사 매지컬', '레이사'],
  'student_10035': ['우자와 레이사'],
  'student_10087': ['아이돌 마리', '마법소녀'],
  'student_10094': ['메이드 모모이', '마법소녀'],
  'student_10085': ['수영복 노노미', '수영복'],
  'student_10057': ['수영복 마시로', '수영복'],
  'student_10102': ['수영복 렌게', '수영복'],
  'student_10104': ['수영복 슌', '수영복'],
  'student_10161': ['무장 호시노', '무장'],
  'student_10156': ['무장 리오', '무장'],
  'student_10120': ['나구사'],
};

const Map<String, String> _aliasRules = {
  '레이사': "이름이 정확히 '레이사'인 학생이 먼저 · 검색은 둘 다",
  '수영복': '단독으로는 맞추지 않음 · 다른 말과 함께일 때만',
  '무장': '단독으로는 맞추지 않음',
};

/// 시안 예시 값으로 채운 미리보기 자료. 쓰기는 메모리 안에서만.
class MockMetadataPreviewSource extends ChangeNotifier
    implements MetadataPreviewSource, MmAdditionsHost {
  MockMetadataPreviewSource({this._scene = MmPreviewScene.blocked})
    : _aliases = {
        for (final entry in _initialAliases.entries)
          entry.key: List.of(entry.value),
      };

  MmPreviewScene _scene;
  final Map<String, List<String>> _aliases;

  /// R-39 학생 추가 승인 Mock(계약 예시에서 시작, 승인 · 보류는 이 메모리 안에서만).
  @override
  late final MmAdditionsSource additions = MmAdditionsSource.mock();
  final Map<MmPreviewScene, Map<String, String>> _acknowledged = {
    for (final scene in MmPreviewScene.values) scene: {},
  };

  // MM2 메모리 쓰기(파일 쓰기 0).
  MmLinksScene _linksScene = MmLinksScene.normal;
  final Map<String, String> _itemNames = {};
  final Map<String, (MmChangeState, String?)> _changeStates = {};
  int _stepsDone = 4;
  final Map<String, bool> _bundleChecks = {};
  bool _built = false;

  MmPreviewScene get scene => _scene;

  set scene(MmPreviewScene value) {
    if (value == _scene) return;
    _scene = value;
    notifyListeners();
  }

  /// ④ 게임 폴더 연결 상태 장면(정상 · 설치 폴더 못 찾음 · 일부 실패).
  MmLinksScene get linksScene => _linksScene;

  set linksScene(MmLinksScene value) {
    if (value == _linksScene) return;
    _linksScene = value;
    notifyListeners();
  }

  /// ⑧ 업데이트: 완료한 단계 수(점검 통과 장면은 7).
  int get _done => _ready ? 7 : _stepsDone;

  /// 잠금 갱신(⑧ 5단계)이 끝났는가.
  bool get _lockUpdated => _done >= 5;

  /// 지금 장면의 확인함 기록(시험용).
  Map<String, String> get acknowledged =>
      Map.unmodifiable(_acknowledged[_scene]!);

  @override
  bool get isPreview => true;

  @override
  bool get writable => true;

  bool get _ready => _scene == MmPreviewScene.ready;

  @override
  Future<MmRead<MmCapabilities>?> capabilities() async => null;

  @override
  Future<MmRead<MmToolStatus>?> toolStatus() async =>
      MmRead.available(_toolStatus());

  MmToolStatus _toolStatus() => MmToolStatus(
    storeConnected: true,
    lockVersion: _lockUpdated ? 'jp-1.74.0-91c3d05a' : 'jp-1.73.0-e2baf70e',
    installJp: MmFound.found,
    installSteam: _linksScene == MmLinksScene.folderMissing
        ? MmFound.missing
        : MmFound.found,
    lastChecked: _ready ? '11-03 22:40' : '11-03 21:12',
    railBadges: {
      ...(_ready
          ? const {
              MetadataManagerTab.students: MmRailBadge(MmBadgeKind.ok),
              MetadataManagerTab.items: MmRailBadge(MmBadgeKind.ok),
              MetadataManagerTab.assets: MmRailBadge(MmBadgeKind.ok),
              MetadataManagerTab.recognition: MmRailBadge(
                MmBadgeKind.ok,
                '확인 1',
              ),
              MetadataManagerTab.diff: MmRailBadge(MmBadgeKind.ok),
              MetadataManagerTab.sources: MmRailBadge(MmBadgeKind.ok, '확인 1'),
            }
          : const {
              MetadataManagerTab.students: MmRailBadge(
                MmBadgeKind.blocked,
                '1',
              ),
              MetadataManagerTab.items: MmRailBadge(MmBadgeKind.warn, '8'),
              MetadataManagerTab.assets: MmRailBadge(MmBadgeKind.blocked, '1'),
              MetadataManagerTab.recognition: MmRailBadge(
                MmBadgeKind.warn,
                '2',
              ),
              MetadataManagerTab.diff: MmRailBadge(MmBadgeKind.warn, '2'),
              MetadataManagerTab.sources: MmRailBadge(MmBadgeKind.blocked, '1'),
            }),
      MetadataManagerTab.updates: MmRailBadge(
        _done == 7 ? MmBadgeKind.ok : MmBadgeKind.warn,
        '$_done/7',
      ),
    },
  );

  @override
  Future<MmOverview?> overview() async => MmOverview(
    groups: _ready ? _readyGroups : _blockedGroups,
    runs: _ready ? [_readyRun, ..._runs] : _runs,
    baseRelease: 'v7.0.3 (jp-1.72.1)',
    checkedAt: _ready ? '11-03 22:40' : '11-03 21:12',
    duration: _ready ? null : '48초',
    acknowledged: Map.unmodifiable(_acknowledged[_scene]!),
  );

  @override
  Future<void> acknowledgeWarning(
    String checkId,
    String reason, {
    String? snapshotId,
  }) async {
    final trimmed = reason.trim();
    if (trimmed.isEmpty) {
      throw const MetadataPreviewReadOnly('확인 사유 한 줄이 필요합니다.');
    }
    _acknowledged[_scene]![checkId] = trimmed;
    notifyListeners();
  }

  /// Mock 페이지 cursor = 다음 시작 위치. 모르는 값이면 서버처럼 StaleSnapshot.
  static int _offset(String? cursor) {
    if (cursor == null) return 0;
    final offset = int.tryParse(cursor);
    if (offset == null || offset < 0) {
      throw const MmReadRemoteError(
        type: MmReadErrorType.staleSnapshot,
        message: 'Mock cursor',
      );
    }
    return offset;
  }

  @override
  Future<MmRead<MmStudentPage>?> studentPage(
    MmStudentQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async {
    final all = [for (final row in _rows) _summary(row)];
    final text = query.query.trim().toLowerCase();
    final byName = MmStudentFilter.values.asNameMap();
    final filters = {for (final id in query.filterIds) ?byName[id]};
    final matched = [
      for (final row in all)
        if ((text.isEmpty ||
                row.name.toLowerCase().contains(text) ||
                row.studentId.toLowerCase().contains(text) ||
                (row.aliases ?? const <String>[]).any(
                  (alias) => alias.toLowerCase().contains(text),
                )) &&
            switch (query.server) {
              MmServerScope.all => true,
              MmServerScope.kr => row.kr == MmRelease.released,
              MmServerScope.jp => row.jp == MmRelease.released,
            } &&
            filters.every(row.flags.contains))
          row,
    ];
    final start = math.min(_offset(cursor), matched.length);
    final end = math.min(start + limit, matched.length);
    return MmRead.available(
      MmStudentPage(
        rows: matched.sublist(start, end),
        nextCursor: end < matched.length ? '$end' : null,
        total: all.length,
        filters: [
          for (final filter in MmStudentFilter.values)
            MmFacet(
              filter.name,
              filter.label,
              all.where((row) => row.flags.contains(filter)).length,
            ),
        ],
        categories: const [],
      ),
    );
  }

  MmStudentSummary _summary(_Row row) {
    final (name, id, school, attack, defense, forms, kr) = row;
    final aliases = List<String>.unmodifiable(_aliases[id] ?? const <String>[]);
    // 같이 쓰는 별명: 다른 학생의 별명이나 이름과 같은 별명(겹침은 허용 — 태그).
    final shared = aliases.any(
      (alias) =>
          _aliases.entries.any(
            (entry) => entry.key != id && entry.value.contains(alias),
          ) ||
          _rows.any((other) => other.$2 != id && other.$1 == alias),
    );
    final (completeness, status, tag, lastChange, problems) = switch (id) {
      'student_10112' => (
        const [
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.blocked,
          MmBadgeKind.warn,
        ],
        MmBadgeKind.blocked,
        MmStudentTag.added,
        '11-03 · 신규',
        const [
          MmStudentProblem(
            MmBadgeKind.blocked,
            '엘레프가 KR 설치본에 없고 JP 보충 팩에도 없음',
            MmJump.installLinks,
          ),
          MmStudentProblem(
            MmBadgeKind.warn,
            '인식 템플릿 없음 (이름 · 초상)',
            MmJump.recognition,
          ),
          MmStudentProblem(
            MmBadgeKind.manual,
            'KR 미출시 · KR 이름 수동 값 없음',
            MmJump.detail,
          ),
        ],
      ),
      'student_10113' => (
        const [
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.warn,
        ],
        MmBadgeKind.warn,
        MmStudentTag.added,
        '11-03 · 신규',
        const [
          MmStudentProblem(
            MmBadgeKind.warn,
            '인식 템플릿 없음 (이름 · 초상)',
            MmJump.recognition,
          ),
        ],
      ),
      'student_10087' => (
        const [
          MmBadgeKind.ok,
          MmBadgeKind.manual,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
        ],
        MmBadgeKind.manual,
        null,
        '10-21 · 선물',
        const [
          MmStudentProblem(MmBadgeKind.manual, '선물 친화도 수동 값 1', MmJump.gifts),
        ],
      ),
      'student_10161' => (
        const [
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
        ],
        MmBadgeKind.ok,
        MmStudentTag.changed,
        '11-03 · 스탯 3',
        const <MmStudentProblem>[],
      ),
      _ => (
        const [
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
          MmBadgeKind.ok,
        ],
        MmBadgeKind.ok,
        null,
        '10-14 · 스탯',
        const <MmStudentProblem>[],
      ),
    };
    final group = name.contains('(')
        ? name.substring(0, name.indexOf('('))
        : name;
    return MmStudentSummary(
      studentId: id,
      name: name,
      tag: tag,
      school: school,
      aliases: aliases,
      attack: attack,
      defense: defense,
      formCount: forms,
      kr: kr ? MmRelease.released : MmRelease.unreleased,
      jp: MmRelease.released,
      completeness: completeness,
      lastChange: lastChange,
      status: status,
      groupLabel: forms > 1 ? '$group 묶음' : null,
      source: _students,
      flags: {
        if (completeness.contains(MmBadgeKind.blocked)) MmStudentFilter.missing,
        if (tag != null) MmStudentFilter.changed,
        if (tag == MmStudentTag.added) MmStudentFilter.added,
        if (!kr) MmStudentFilter.krUnreleased,
        if (forms > 1) MmStudentFilter.hasForms,
        if (shared) MmStudentFilter.sharedAlias,
      },
      problems: problems,
    );
  }

  _Row? _row(String id) {
    for (final row in _rows) {
      if (row.$2 == id) return row;
    }
    return null;
  }

  @override
  Future<MmStudentDetail?> studentDetail(String studentId) async {
    final row = _row(studentId);
    if (row == null) return null;
    if (studentId == 'student_10112') return _reisaMagicalDetail;
    final (name, id, school, attack, defense, _, kr) = row;
    return MmStudentDetail(
      studentId: id,
      headline: '메타데이터는 저장소에서 생성 · KR 값은 수동',
      basic: [
        MmBasicField(label: '학교', value: school, source: _students),
        MmBasicField(label: '공격 속성', attributes: attack, source: _students),
        MmBasicField(label: '방어 속성', attributes: defense, source: _students),
        MmBasicField(
          label: 'KR 출시',
          badge: kr ? (MmBadgeKind.ok, '출시') : (MmBadgeKind.manual, '미출시'),
          source: _manual,
        ),
        MmBasicField(
          label: 'JP 출시',
          badge: (MmBadgeKind.ok, '출시'),
          source: _students,
        ),
      ],
      members: [
        MmFormMember(
          name: name,
          label: '기본',
          studentId: id,
          attack: attack,
          defense: defense,
          kr: kr ? MmRelease.released : MmRelease.unreleased,
          status: MmBadgeKind.ok,
        ),
      ],
      shares: const [],
      assets: [
        MmAssetTile(
          label: '초상',
          status: _verdictOk,
          addressKey: 'UIs/01_Common/01_Character/Student_Portrait_$id',
        ),
        MmAssetTile(
          label: '엘레프',
          status: _verdictOk,
          addressKey: 'UIs/01_Common/02_Item/Item_Icon_SecretStone_$id',
        ),
      ],
      bundles: const [],
      assetScope: '설치본 Steam · 읽기 전용 점검 11-03 21:10',
      historyBase: 'jp-1.72.1',
      history: const [],
    );
  }

  /// Mock은 [studentDetail]이 상세 전체다(실제 모드만 `students.detail.get`).
  @override
  Future<MmRead<MmStudentRecord>?> studentRecord(String studentId) async =>
      null;

  @override
  Future<MmRead<List<MmBasicField>>?> studentBasic(String studentId) async {
    final detail = await studentDetail(studentId);
    return detail == null ? null : MmRead.available(detail.basic);
  }

  @override
  Future<MmRead<MmStudentForms>?> studentForms(String studentId) async {
    final detail = await studentDetail(studentId);
    return detail == null
        ? null
        : MmRead.available(
            MmStudentForms(
              groupId: detail.groupId,
              members: detail.members,
              shares: detail.shares,
            ),
          );
  }

  @override
  Future<MmRead<MmStudentAliases>?> aliases(String studentId) async {
    if (_row(studentId) == null) return null;
    return MmRead.available(
      MmStudentAliases(
        studentId: studentId,
        aliases: List.unmodifiable(_aliases[studentId] ?? const <String>[]),
        storePath: 'metadata/aliases/student-aliases.json',
        schema: 1,
      ),
    );
  }

  @override
  Future<MmRead<MmAliasIndex>?> aliasIndex() async => MmRead.available(
    MmAliasIndex(
      names: {for (final row in _rows) row.$2: row.$1},
      aliases: {
        for (final entry in _aliases.entries)
          entry.key: List.unmodifiable(entry.value),
      },
      rules: _aliasRules,
    ),
  );

  @override
  Future<void> applyAliases(
    String studentId,
    List<String> aliases, {
    String? snapshotId,
  }) async {
    if (_row(studentId) == null) {
      throw MetadataPreviewReadOnly('모르는 학생 $studentId');
    }
    _aliases[studentId] = mmNormalizeAliases(aliases).aliases;
    notifyListeners();
  }

  @override
  Future<MmRead<MmStudentGifts>?> gifts(String studentId) async {
    final row = _row(studentId);
    if (row == null) return null;
    if (studentId == 'student_10112') {
      return const MmRead.available(_reisaMagicalGifts);
    }
    return MmRead.available(
      MmStudentGifts(
        studentId: studentId,
        source: _gifts,
        calcVersion: 'calc-jp-1.74.0',
        sharedWith: const [],
        groupSource: _students,
        manualCount: 0,
        tiers: const [
          MmGiftTier(
            kind: MmGiftTierKind.favorite,
            gifts: [
              MmGift(
                itemId: 'item_gift_5021',
                name: '[선물 이름 A]',
                personal: true,
                favor: 60,
                source: _gifts,
                jpName: _jpName,
                jpSource: _items,
              ),
            ],
          ),
          MmGiftTier(kind: MmGiftTierKind.liked, gifts: []),
          MmGiftTier(kind: MmGiftTierKind.okay, gifts: []),
          MmGiftTier(
            kind: MmGiftTierKind.normal,
            gifts: [
              MmGift(
                itemId: 'item_gift_5301',
                name: '[선물 이름 F]',
                personal: false,
                favor: 20,
                source: _gifts,
                jpName: _jpName,
                jpSource: _items,
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Future<MmRead<MmStudentGrowth>?> growth(String studentId) async {
    if (_row(studentId) == null) return null;
    if (studentId == 'student_10112') {
      return MmRead.available(_reisaMagicalGrowth);
    }
    return MmRead.available(
      MmStudentGrowth(
        studentId: studentId,
        calcVersion: 'calc-jp-1.74.0',
        source: const MmGeneratedSource('growth_cost'),
        categories: [
          for (final category in _reisaMagicalGrowth.categories)
            MmGrowthCategory(
              kind: category.kind,
              label: category.label,
              segment: category.segment,
              status: MmBadgeKind.ok,
              note: category.note,
              tables: [
                for (final table in category.tables)
                  MmGrowthTable(
                    title: table.title,
                    range: table.range,
                    columns: [
                      for (final column in table.columns)
                        MmGrowthColumn(
                          column.label ?? '오파츠',
                          itemId: column.itemId,
                        ),
                    ],
                    rows: [
                      for (final row in table.rows)
                        MmGrowthRow(
                          stage: row.stage,
                          credit: row.credit,
                          cells: [
                            for (final cell in row.cells)
                              cell is MmGrowthMissing
                                  ? const MmGrowthAmount('최상급 4')
                                  : cell,
                          ],
                        ),
                    ],
                  ),
              ],
            ),
        ],
        totals: const [
          MmGrowthTotal(
            name: '크레딧',
            itemId: 'credit',
            total: '51,204,500',
            source: MmGeneratedSource('growth_cost'),
            status: MmBadgeKind.ok,
          ),
        ],
      ),
    );
  }

  // --- MM2 -----------------------------------------------------------------------

  @override
  Future<MmRead<MmItemPage>?> itemPage(
    MmItemQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async {
    final rows = _itemCatalogRows();
    final text = query.query.trim().toLowerCase();
    final byName = _MockItemFilter.values.asNameMap();
    final filters = {for (final id in query.filterIds) ?byName[id]};
    final category = MmItemCategory.values.asNameMap()[query.categoryId];
    final matched = _itemsProblemFirst([
      for (final row in rows)
        if ((query.categoryId == null || row.category == category) &&
            filters.every((filter) => filter.matches(row)) &&
            (text.isEmpty ||
                row.itemId.toLowerCase().contains(text) ||
                (row.name ?? '').toLowerCase().contains(text)))
          row,
    ]);
    final start = math.min(_offset(cursor), matched.length);
    final end = math.min(start + limit, matched.length);
    int count(bool Function(MmItemRow row) test) => rows.where(test).length;
    return MmRead.available(
      MmItemPage(
        rows: matched.sublist(start, end),
        nextCursor: end < matched.length ? '$end' : null,
        total: rows.length,
        source: _items,
        newCount: count((row) => row.isNew),
        filters: [
          for (final filter in _MockItemFilter.values)
            MmFacet(filter.name, filter.label, count(filter.matches)),
        ],
        categories: [
          for (final category in MmItemCategory.values)
            MmFacet(
              category.name,
              category.label,
              count((row) => row.category == category),
            ),
        ],
        states: [
          MmItemStateCount(
            '정상',
            count((row) => _mockItemKind(row) == MmBadgeKind.ok),
            kind: MmBadgeKind.ok,
          ),
          MmItemStateCount(
            '한글명 없음',
            count(_MockItemFilter.noKorean.matches),
            kind: MmBadgeKind.warn,
          ),
          MmItemStateCount(
            '아이콘 없음',
            count(_MockItemFilter.noIcon.matches),
            kind: MmBadgeKind.warn,
          ),
          MmItemStateCount(
            '그림 없음 (설치본)',
            count(_MockItemFilter.noArt.matches),
            kind: MmBadgeKind.blocked,
          ),
          MmItemStateCount(
            '수동 값',
            count(_MockItemFilter.manual.matches),
            kind: MmBadgeKind.manual,
          ),
        ],
      ),
    );
  }

  List<MmItemRow> _itemCatalogRows() => [
    for (final row in _itemRows)
      if (_itemNames[row.itemId] case final name?)
        MmItemRow(
          itemId: row.itemId,
          category: row.category,
          name: name,
          nameState: MmNameState.korean,
          iconState: row.iconState,
          scan: row.scan,
          source: _manual,
          usedBy: row.usedBy,
          isNew: row.isNew,
          manual: true,
          categoryNote: row.categoryNote,
          usage: row.usage,
          addressKey: row.addressKey,
          jpName: row.jpName,
          krNote: '$name (수동 · 미리보기 메모리)',
          lineLabel: row.lineLabel,
          line: row.line,
          previews: [
            for (final (label, where) in row.previews)
              (label.replaceAll(row.name ?? row.itemId, name), where),
          ],
        )
      else
        row,
  ];

  @override
  Future<void> saveItemName(
    String itemId,
    String name, {
    String? snapshotId,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const MetadataPreviewReadOnly('한글명이 비어 있습니다.');
    }
    if (!_itemRows.any((row) => row.itemId == itemId)) {
      throw MetadataPreviewReadOnly('모르는 아이템 $itemId');
    }
    _itemNames[itemId] = trimmed;
    notifyListeners();
  }

  /// ④ 한 페이지: 검색 · 필터(AND) · facet 수는 **Mock 안에서만** 계산한다(facet 수 = 장면 전체 기준 — 지금 화면 그대로).
  @override
  Future<MmRead<MmInstallLinks>?> installLinkPage(
    MmListQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async {
    final scene = switch (_linksScene) {
      MmLinksScene.normal => _linksNormal,
      MmLinksScene.folderMissing => _linksFolderMissing,
      MmLinksScene.partialFailure => _linksPartial,
    };
    final all = scene.rows;
    final text = query.query.trim().toLowerCase();
    bool accepts(MmLinkRow row, String id) => switch (id) {
      'notOk' =>
        row.status.$1 == MmBadgeKind.blocked ||
            row.status.$1 == MmBadgeKind.warn,
      _ => row.status.$2 == MmVerdict.values.asNameMap()[id]?.label,
    };
    final matched = [
      for (final row in _linksProblemFirst(all))
        if ((text.isEmpty ||
                row.label.toLowerCase().contains(text) ||
                (row.plannerPath ?? '').toLowerCase().contains(text) ||
                (row.addressKey ?? '').toLowerCase().contains(text)) &&
            query.filterIds.every((id) => accepts(row, id)))
          row,
    ];
    final start = _offset(cursor);
    final end = math.min(start + limit, matched.length);
    return MmRead.available(
      MmInstallLinks(
        folders: scene.folders,
        run: scene.run,
        scope: scene.scope,
        rows: matched.sublist(math.min(start, matched.length), end),
        nextCursor: end < matched.length ? '$end' : null,
        total: matched.length,
        filters: [
          MmFacet(
            'notOk',
            '정상 아님',
            all.where((row) => accepts(row, 'notOk')).length,
          ),
          for (final verdict in _verdictChipOrder)
            MmFacet(
              verdict.name,
              verdict.label,
              all.where((row) => accepts(row, verdict.name)).length,
            ),
        ],
        impact: scene.impact,
        impactNote: scene.impactNote,
        impactFacts: scene.impactFacts,
        supplementTitle: scene.supplementTitle,
        supplement: scene.supplement,
        folderSearch: scene.folderSearch,
        failures: scene.failures,
      ),
    );
  }

  /// ⑤ 한 페이지: 템플릿 목록 검색 · 필터 · 분류 · 해상도와 미리보기(코드로 만든 작은 합성 PNG)를 **Mock 안에서만** 만든다.
  @override
  Future<MmRead<MmRecognition>?> recognitionPage(
    MmRecognitionQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmReadPageLimit,
  }) async {
    final snapshot = _mockSnapshot(query.resolutionId);
    if (previewId != null && snapshotId != snapshot) {
      throw const MmReadRemoteError(
        type: MmReadErrorType.staleSnapshot,
        message: 'Mock snapshot',
      );
    }
    final all = _mockTemplates(query.resolutionId);
    final text = query.query.trim().toLowerCase();
    final matched = [
      for (final row in all)
        if ((text.isEmpty ||
                row.id.toLowerCase().contains(text) ||
                (row.label ?? '').toLowerCase().contains(text)) &&
            query.filterIds.every((id) => _mockTemplateFilter(row, id)) &&
            query.categoryIds.every((id) => row.categoryId == id))
          row,
    ];
    final start = _offset(cursor);
    final end = math.min(start + limit, matched.length);
    return MmRead.available(
      MmRecognition(
        resolutions: _recognition.resolutions,
        categories: _recognition.categories,
        gaps: _recognition.gaps,
        runs: _recognition.runs,
        bundleVersion: _recognition.bundleVersion,
        templates: matched.sublist(math.min(start, matched.length), end),
        nextCursor: end < matched.length ? '$end' : null,
        total: matched.length,
        filters: [
          for (final (id, label) in _mockTemplateFilters)
            MmFacet(
              id,
              label,
              all.where((row) => _mockTemplateFilter(row, id)).length,
            ),
        ],
        templateCategories: [
          for (final (id, label) in _mockTemplateCategories)
            MmFacet(id, label, all.where((row) => row.categoryId == id).length),
        ],
        preview: previewId == null
            ? null
            : _mockPreview(previewId, query.resolutionId, snapshot),
        snapshotId: snapshot,
      ),
    );
  }

  /// ⑤ 생성 검수 한 페이지(MTW): 검색 · 상태 · 비교 위치 · 페이지 · facet 수 · 미리보기(코드로 만든 작은 합성 PNG)를 **Mock 안에서만**
  /// 만든다. 규칙은 계약 인계와 같다(행 id 순, 상태끼리 OR · 위치끼리 OR · 둘은 AND, facet 수는 그 축만 뺀 조건). 실제 게임 픽셀 · 파일
  /// 읽기 0.
  @override
  Future<MmRead<MmGeneration>?> generationPage(
    MmGenerationQuery query, {
    String? cursor,
    String? previewId,
    String? snapshotId,
    int limit = mmGenerationPageLimit,
  }) async {
    if ((previewId != null || cursor != null) &&
        snapshotId != _mockGenerationSnapshot) {
      throw const MmReadRemoteError(
        type: MmReadErrorType.staleSnapshot,
        message: 'Mock generation snapshot',
      );
    }
    final all = _mockGenerationRows;
    final text = query.query.trim().toLowerCase();
    final base = [
      for (final row in all)
        if (text.isEmpty ||
            row.id.contains(text) ||
            row.label.toLowerCase().contains(text) ||
            row.target.contains(text))
          row,
    ];
    bool picked(
      MmGenerationRow row,
      List<String> states,
      List<String> targets,
    ) =>
        (states.isEmpty || states.contains(row.state.wire)) &&
        (targets.isEmpty || targets.contains(row.target));
    final selected = [
      for (final row in base)
        if (picked(row, query.filterIds, query.targetIds)) row,
    ];
    final start = math.min(_offset(cursor), selected.length);
    final end = math.min(start + limit, selected.length);
    final MmGenerationPreview? preview;
    if (previewId == null) {
      preview = null;
    } else {
      final row = all.where((row) => row.id == previewId).firstOrNull;
      if (row == null) {
        throw const MmReadRemoteError(
          type: MmReadErrorType.notFound,
          message: 'Mock generation id',
        );
      }
      preview = _mockGenerationPreview(row);
    }
    return MmRead(
      availability: MmReadAvailability.partial,
      reasons: const [
        MmUnavailableReason.draftLayoutUnverified,
        MmUnavailableReason.generationSourceMissing,
      ],
      data: MmGeneration(
        snapshotId: _mockGenerationSnapshot,
        rows: selected.sublist(start, end),
        total: selected.length,
        nextCursor: end < selected.length ? '$end' : null,
        filters: [
          for (final state in MmReadGenerationState.values)
            MmFacet(
              state.wire,
              _mockGenerationStateLabel(state),
              base
                  .where((row) => picked(row, [state.wire], query.targetIds))
                  .length,
            ),
        ],
        targets: [
          for (final (target, label) in _mockGenerationTargets)
            MmFacet(
              target,
              label,
              base
                  .where((row) => picked(row, query.filterIds, [target]))
                  .length,
            ),
        ],
        coverage: _mockGenerationCoverage(),
        preview: preview,
      ),
    );
  }

  List<MmChange> _changesFor(String baseId) => [
    for (final change in [
      ..._changes,
      if (baseId == _olderBase.id) ..._olderChanges,
    ])
      if (_changeStates[change.id] case (final state, final reason))
        _withState(change, state, reason)
      else
        change,
  ];

  /// ⑥ 한 페이지: 분류 · 승인 대기 · 보류 필터(AND) · facet 수는 **Mock 안에서만** 계산한다(수 = 기준 배포 전체 기준).
  @override
  Future<MmRead<MmDiffReview>?> diffPage(
    MmDiffQuery query, {
    String? cursor,
    int limit = mmReadPageLimit,
  }) async {
    final base = query.baseId ?? _bases.first.id;
    final all = _changesFor(base);
    bool accepts(MmChange change, String id) => switch (id) {
      'pending' => change.state == MmChangeState.pending,
      'held' => change.state == MmChangeState.held,
      _ => change.kind.name == id,
    };
    final text = query.query.trim().toLowerCase();
    // Mock 정렬(지금 화면 그대로): 등급 ↓(L3 먼저) · 승인 대기 먼저 · 원래 순서.
    final sorted = all.indexed.toList()
      ..sort((a, b) {
        final level = (b.$2.level?.index ?? -1).compareTo(
          a.$2.level?.index ?? -1,
        );
        if (level != 0) return level;
        final pendingA = a.$2.state == MmChangeState.pending;
        final pendingB = b.$2.state == MmChangeState.pending;
        if (pendingA != pendingB) return pendingA ? -1 : 1;
        return a.$1.compareTo(b.$1);
      });
    final matched = [
      for (final (_, change) in sorted)
        if ((text.isEmpty ||
                change.target.toLowerCase().contains(text) ||
                change.field.toLowerCase().contains(text)) &&
            query.filterIds.every((id) => accepts(change, id)))
          change,
    ];
    final start = _offset(cursor);
    final end = math.min(start + limit, matched.length);
    return MmRead.available(
      MmDiffReview(
        bases: _bases,
        baseId: base,
        changes: matched.sublist(math.min(start, matched.length), end),
        nextCursor: end < matched.length ? '$end' : null,
        total: matched.length,
        filters: [
          for (final kind in MmChangeKind.mock)
            MmFacet(
              kind.name,
              kind.label,
              all.where((change) => accepts(change, kind.name)).length,
            ),
          MmFacet(
            'pending',
            '승인 대기',
            all.where((change) => accepts(change, 'pending')).length,
          ),
          MmFacet(
            'held',
            '보류',
            all.where((change) => accepts(change, 'held')).length,
          ),
        ],
      ),
    );
  }

  @override
  Future<void> approveChanges(
    List<String> ids, {
    String? reason,
    String? snapshotId,
  }) async {
    final all = {
      for (final change in _changesFor(_olderBase.id)) change.id: change,
    };
    final changes = [
      for (final id in ids)
        all[id] ?? (throw MetadataPreviewReadOnly('모르는 변경 $id')),
    ];
    final trimmed = reason?.trim();
    if (changes.length > 1 &&
        changes.any((change) => change.level != MmChangeLevel.l1)) {
      throw const MetadataPreviewReadOnly('일괄 승인은 L1만 할 수 있습니다.');
    }
    for (final change in changes) {
      if (change.level == MmChangeLevel.l3 &&
          (trimmed == null || trimmed.isEmpty)) {
        throw const MetadataPreviewReadOnly('L3 승인은 사유 한 줄이 필요합니다.');
      }
    }
    final recorded = changes.length > 1
        ? '일괄'
        : (trimmed == null || trimmed.isEmpty ? null : trimmed);
    for (final change in changes) {
      _changeStates[change.id] = (MmChangeState.approved, recorded);
    }
    notifyListeners();
  }

  @override
  Future<void> holdChange(
    String id, {
    String? reason,
    String? snapshotId,
  }) async {
    if (!_changesFor(_olderBase.id).any((change) => change.id == id)) {
      throw MetadataPreviewReadOnly('모르는 변경 $id');
    }
    final trimmed = reason?.trim();
    _changeStates[id] = (
      MmChangeState.held,
      trimmed == null || trimmed.isEmpty ? null : trimmed,
    );
    notifyListeners();
  }

  @override
  Future<MmRead<MmSourcesOverview>?> sourcesOverview() async =>
      MmRead.available(_sourcesOverview());

  MmSourcesOverview _sourcesOverview() => MmSourcesOverview(
    storeRoot: r'D:\ba-client-data',
    lockVersion: _lockUpdated ? 'jp-1.74.0-91c3d05a' : 'jp-1.73.0-e2baf70e',
    latestVersion: 'jp-1.74.0-91c3d05a',
    behind: _lockUpdated ? null : (MmBadgeKind.warn, '1단계 뒤'),
    keyPresent: true,
    kinds: _kindRows,
    checkedVersion: 'jp-1.74.0',
    checks: _sourceChecks,
    generated: _ready ? _generatedReady : _generatedBlocked,
  );

  // --- MMC D1 예시: ⑧ 감지 · ⑥ 추가 후보(메모리 — 실제 설치본 · 저장소를 읽지 않는다) -----------------

  @override
  Future<MmDetectRead<MmDetectResult>?> updateDetect(MmDetectMode mode) async {
    final full = mode == MmDetectMode.full;
    MmDetectFile file(
      MmDetectFileName name,
      int size, {
      bool changed = false,
    }) => MmDetectFile(
      name: name,
      state: !full
          ? MmDetectFileState.notHashed
          : changed
          ? MmDetectFileState.changed
          : MmDetectFileState.same,
      size: size,
      pinnedSize: changed ? size - 4096 : size,
    );
    return MmDetectRead(
      availability: MmReadAvailability.available,
      data: MmDetectResult(
        mode: mode,
        verdict: full ? MmDetectVerdict.updated : MmDetectVerdict.unconfirmed,
        rootSource: MmDetectRootSource.storeManifest,
        pinned: const MmDetectPinned(
          versionId: 'jp-1.73.0-mock',
          clientVersion: '1.73.0',
        ),
        installed: MmDetectInstalled(
          clientVersion: '1.74.0',
          versionId: full ? 'jp-1.74.0-mock' : null,
          registered: full ? true : null,
        ),
        files: [
          file(MmDetectFileName.gameAssembly, 98304000),
          file(MmDetectFileName.globalMetadata, 31457280),
          file(MmDetectFileName.excelDb, 52428800, changed: true),
          file(MmDetectFileName.excelZip, 26214400, changed: true),
          file(MmDetectFileName.levelSkillSchema, 1048576),
          file(MmDetectFileName.logicEffectSchema, 2097152),
        ],
        stage: full
            ? const MmDetectStage(
                id: MmDetectStageId.detectable,
                tablesOf: null,
                tablesLoaded: true,
                keyFile: null,
                keyUnverified: null,
                keyCheckedAt: null,
                tablesWrittenAt: null,
              )
            : null,
        checkedAt: '2026-12-06T01:02:03Z',
        durationMs: full ? 41250 : 12,
      ),
    );
  }

  @override
  Future<MmDetectRead<MmCandidates>?> updateCandidates({
    required String query,
    required List<MmCandidateKind> kinds,
    String? cursor,
    String? snapshotId,
  }) async {
    final text = query.trim().toLowerCase();
    final rows = [
      for (final candidate in _mockCandidates)
        if ((kinds.isEmpty || kinds.contains(candidate.kind)) &&
            (text.isEmpty ||
                candidate.label.toLowerCase().contains(text) ||
                candidate.candidateId.contains(text) ||
                (candidate.devName?.toLowerCase().contains(text) ?? false) ||
                (candidate.itemKey?.toLowerCase().contains(text) ?? false)))
          candidate,
    ];
    int count(MmCandidateKind kind) =>
        rows.where((row) => row.kind == kind).length;
    return MmDetectRead(
      availability: MmReadAvailability.available,
      data: MmCandidates(
        from: const MmCandidatesFrom(versionId: 'jp-1.73.0-mock'),
        versions: const [
          MmCandidatesVersion(
            versionId: 'jp-1.74.0-mock',
            clientVersion: '1.74.0',
          ),
        ],
        to: const MmCandidatesTo(versionId: 'jp-1.74.0-mock'),
        counts: const MmCandidatesCounts(
          students: 2,
          items: 3,
          excluded: 3,
          itemExcluded: 4,
          removed: 0,
        ),
        rule: const MmCandidatesRule(
          filters: [
            MmCandidateRuleFilter.s1,
            MmCandidateRuleFilter.s2,
            MmCandidateRuleFilter.s3,
          ],
          s3Fallback: false,
          catalogStudents: 270,
          covered: 270,
          missing: [],
          catalogGap: 0,
        ),
        excluded: const MmCandidatesExcluded(
          counts: [
            (MmCandidateExclusion.formOrVariantRow, 1),
            (MmCandidateExclusion.npc, 1),
            (MmCandidateExclusion.notReleased, 1),
          ],
          sample: [],
        ),
        removed: const [],
        itemSource: const MmCandidatesItemSource(
          from: MmCandidatesItemSide(
            kind: 'exceldb-json.r26.r1',
            verification: MmCandidateVerification.lock,
          ),
          to: MmCandidatesItemSide(
            kind: 'exceldb-json',
            verification: MmCandidateVerification.storeInternal,
          ),
        ),
        itemExcluded: const MmCandidatesItemExcluded(
          counts: [
            (MmCandidateItemExclusion.event, 2),
            (MmCandidateItemExclusion.inCatalog, 2),
          ],
          sample: [],
        ),
        candidates: rows,
        nextCursor: null,
        total: rows.length,
        categories: [
          MmReadFacet(
            id: 'student',
            label: '학생',
            count: count(MmCandidateKind.student),
          ),
          MmReadFacet(
            id: 'item',
            label: '아이템',
            count: count(MmCandidateKind.item),
          ),
        ],
        checkedAt: '2026-12-06T01:02:03Z',
        durationMs: 860,
      ),
    );
  }

  @override
  Future<MmRead<MmUpdatePlan>?> updatePlan() async => MmRead.available(
    MmUpdatePlan(
      title: '게임 패치 뒤 · JP 1.73.0 → 1.74.0',
      steps: [
        for (final (index, step) in _steps.indexed) step.at(index + 1, _done),
      ],
      history: _updateHistory,
    ),
  );

  /// Mock 미리보기 실행: 메모리 진행도 바꾸지 않는다(예시 계획만).
  @override
  Future<MmDryRunPlan> previewUpdateStep(
    int number, {
    String? snapshotId,
  }) async {
    if (number < 1 || number > _steps.length) {
      throw MetadataPreviewReadOnly('모르는 단계 $number');
    }
    final blocked = [
      for (var before = 1; before < number; before++)
        if (before > _done) '앞 단계 ${_mockCircled(before)}이 아직 끝나지 않았습니다.',
    ];
    return MmDryRunPlan(
      title: '$number단계 · ${_steps[number - 1].title}',
      ready: blocked.isEmpty,
      blockedBy: blocked,
      wouldRun: ['예시 · mock-step-$number --check'],
      changes: [
        MmDryRunEntry(
          '공용 저장소 · 추가',
          'example/step-$number',
          '예시 · 실제 실행 때만 생기는 변경',
        ),
      ],
    );
  }

  @override
  Future<void> runUpdateStep(int number) async {
    if (_ready || number != _done + 1 || number > 7) {
      throw const MetadataPreviewReadOnly('앞 단계가 모두 완료일 때만 이 단계를 실행할 수 있습니다.');
    }
    _stepsDone = number;
    notifyListeners();
  }

  bool _checked(String id) => _bundleChecks[id] ?? true;

  /// 지금 장면의 ① 통과 여부(막힘 0 + 경고 모두 확인함).
  bool get _overviewPassed {
    final acknowledged = _acknowledged[_scene]!;
    final items = (_ready ? _readyGroups : _blockedGroups).expand(
      (group) => group.items,
    );
    return items.every(
      (item) =>
          item.kind != MmBadgeKind.blocked &&
          (item.kind != MmBadgeKind.warn || acknowledged.containsKey(item.id)),
    );
  }

  @override
  Future<MmRead<MmReleasePlan>?> releasePlan() async =>
      MmRead.available(_releasePlan());

  MmReleasePlan _releasePlan() {
    final acknowledged = _acknowledged[_scene]!;
    final names = {
      for (final item in (_ready ? _readyGroups : _blockedGroups).expand(
        (group) => group.items,
      ))
        item.id: item.name,
    };
    final approved = [
      for (final change in _changesFor(_bases.first.id))
        if (change.state == MmChangeState.approved) ?change.noteLine,
    ];
    return MmReleasePlan(
      version: 'v7.0.4',
      dataVersion: 'jp-1.74.0',
      snapshot: _snapshotFacts,
      firstRun: _firstRunFacts,
      history: _releaseHistory,
      bundles: [
        for (final bundle in _bundles)
          MmBundleCheck(
            id: bundle.id,
            label: bundle.label,
            state: bundle.state,
            checked: _checked(bundle.id),
          ),
      ],
      noteTitle: 'v7.0.4 · 데이터 jp-1.74.0',
      noteLines: [
        for (final (index, line) in approved.indexed)
          if (approved.indexOf(line) == index) line,
      ],
      noteAcknowledged: [
        for (final MapEntry(key: id, value: reason) in acknowledged.entries)
          '확인한 경고 · ${names[id] ?? id} — $reason',
      ],
      planned: _plannedArtifacts,
      artifacts: _built ? _builtArtifacts : null,
      builtAt: _built ? '11-03 22:47 (미리보기)' : null,
    );
  }

  @override
  Future<void> setBundleCheck(
    String id, {
    required bool checked,
    String? snapshotId,
  }) async {
    if (!_bundles.any((bundle) => bundle.id == id)) {
      throw MetadataPreviewReadOnly('모르는 동봉물 $id');
    }
    _bundleChecks[id] = checked;
    notifyListeners();
  }

  /// Mock 미리보기 실행: 만들지 않고 준비 상태 · 예시 산출물만 돌려준다.
  @override
  Future<MmDryRunPlan> previewRelease({String? snapshotId}) async {
    final unchecked = _bundles.where((bundle) => !_checked(bundle.id)).length;
    final blocked = [
      if (!_overviewPassed) '① 배포 점검: 막힘 0 · 경고를 모두 확인해야 합니다.',
      if (unchecked > 0)
        '동봉물 ${_bundles.length}개 중 $unchecked개를 아직 확인하지 않았습니다.',
    ];
    return MmDryRunPlan(
      title: '배포본 만들기',
      ready: blocked.isEmpty,
      blockedBy: blocked,
      wouldRun: const [
        '예시 · build_windows_release',
        '예시 · sync_windows_release -CheckOnly',
      ],
      artifacts: [
        for (final artifact in _plannedArtifacts)
          MmDryRunEntry(artifact.label, artifact.name, '예시 · 만들지 않음'),
      ],
      changes: const [
        MmDryRunEntry('배포 산출물 · 교체', 'example-release', '예시 · 실제 빌드 때만 바뀝니다.'),
      ],
    );
  }

  @override
  Future<void> buildRelease() async {
    if (!_overviewPassed) {
      throw const MetadataPreviewReadOnly('① 배포 점검: 막힘 0 · 경고를 모두 확인해야 합니다.');
    }
    if (!_bundles.every((bundle) => _checked(bundle.id))) {
      throw const MetadataPreviewReadOnly('동봉물을 모두 확인해야 합니다.');
    }
    _built = true;
    notifyListeners();
  }
}

/// Mock ③ 필터 칩(시안 순서 · Mock facet id = 이름). 실제 모드 칩은 서버 `filters`다.
enum _MockItemFilter {
  noKorean('한글명 없음'),
  noIcon('아이콘 없음'),
  noArt('그림 없음'),
  manual('수동 값'),
  noScan('스캔 인식 안 됨');

  const _MockItemFilter(this.label);

  final String label;

  bool matches(MmItemRow row) => switch (this) {
    noKorean => row.nameState != MmNameState.korean,
    noIcon => row.iconState == MmIconState.missing,
    noArt => row.iconState == MmIconState.installMissing,
    manual => row.manual,
    noScan => row.scan == MmScanState.noTemplate,
  };
}

/// Mock 행의 대표 상태(문제 먼저 정렬). 스캔 대상이 아닌 것은 문제가 아니다.
MmBadgeKind _mockItemKind(MmItemRow row) => MmBadgeKind.worst([
  row.nameState.kind,
  row.iconState.kind,
  if (row.scan != MmScanState.notScanned) row.scan.kind,
]);

int _mockItemRank(MmBadgeKind kind) => switch (kind) {
  MmBadgeKind.blocked => 0,
  MmBadgeKind.warn => 1,
  MmBadgeKind.unknown => 2,
  MmBadgeKind.manual => 3,
  MmBadgeKind.ok => 4,
};

/// 문제 먼저(막힘 → 경고 → …), 같은 상태 안에서는 신규 먼저, 그다음 원래 순서(Mock 정렬).
List<MmItemRow> _itemsProblemFirst(List<MmItemRow> rows) {
  final indexed = rows.indexed.toList();
  indexed.sort((a, b) {
    final rank = _mockItemRank(
      _mockItemKind(a.$2),
    ).compareTo(_mockItemRank(_mockItemKind(b.$2)));
    if (rank != 0) return rank;
    if (a.$2.isNew != b.$2.isNew) return a.$2.isNew ? -1 : 1;
    return a.$1.compareTo(b.$1);
  });
  return [for (final (_, row) in indexed) row];
}

/// ④ 게임 폴더 연결 미리보기 상태 장면(④ 탭 안에서 고른다 — 사용자 결정 2).
enum MmLinksScene {
  normal('정상'),
  folderMissing('설치 폴더 못 찾음'),
  partialFailure('일부 실패');

  const MmLinksScene(this.label);

  final String label;
}

/// 판정 "정상"(Mock 자산 타일).
const _verdictOk = (MmBadgeKind.ok, '정상');

/// 원본 이름(JP) 칸 예시(Mock 선물).
const _jpName = '저장소에 있음 · 번역 전';

/// ④ 필터 칩 순서(시안).
const _verdictChipOrder = [
  MmVerdict.ok,
  MmVerdict.missingInKr,
  MmVerdict.jpSupplement,
  MmVerdict.missingKey,
  MmVerdict.bundleRenamed,
  MmVerdict.bundleHashChanged,
  MmVerdict.textureMissing,
  MmVerdict.manual,
];

/// ④ Mock 정렬(막힘 → 경고 → 보충 · 해시 → 수동 → 정상).
const _verdictSortOrder = [
  MmVerdict.missingKey,
  MmVerdict.textureMissing,
  MmVerdict.missingInKr,
  MmVerdict.bundleRenamed,
  MmVerdict.jpSupplement,
  MmVerdict.bundleHashChanged,
  MmVerdict.manual,
  MmVerdict.ok,
];

int _verdictRank(MmLinkRow row) => _verdictSortOrder.indexWhere(
  (verdict) => mmVerdictStatus(verdict) == row.status,
);

List<MmLinkRow> _linksProblemFirst(List<MmLinkRow> rows) {
  final indexed = rows.indexed.toList()
    ..sort((a, b) {
      final order = _verdictRank(a.$2).compareTo(_verdictRank(b.$2));
      return order != 0 ? order : a.$1.compareTo(b.$1);
    });
  return [for (final (_, row) in indexed) row];
}

// --- ⑤ 템플릿 목록 · 미리보기 예시(Mock 안에서만 — 실제 게임 픽셀 · 파일 읽기 0) -------------------

/// Mock snapshot(해상도마다 다름 — 해상도를 바꾸면 처음부터 읽는다).
String _mockSnapshot(String resolutionId) =>
    (resolutionId.hashCode.toUnsigned(32).toRadixString(16).padLeft(8, '0') * 8)
        .substring(0, 64);

const _mockTemplateFilters = [
  ('synthetic', '합성 생성기'),
  ('registered', '등록 템플릿'),
  ('unknown', '확인 전'),
];

const _mockTemplateCategories = [
  ('student_name', '학생 이름'),
  ('portrait', '초상'),
  ('item', '아이템 타일'),
  ('equipment', '장비'),
];

bool _mockTemplateFilter(MmTemplateRow row, String id) => switch (id) {
  'synthetic' => row.source is MmGeneratedSource,
  'registered' => row.source is MmStoreSource,
  'unknown' => row.status.$1 == MmBadgeKind.unknown,
  _ => false,
};

/// 예시 템플릿 목록(해상도마다 같은 이름 · 다른 id).
List<MmTemplateRow> _mockTemplates(String resolutionId) {
  final suffix = resolutionId.split('x').last;
  const recipe = MmTemplateRecipe(
    generatorId: 'mock_synth_generator',
    generatorSha256:
        '1111111111111111111111111111111111111111111111111111111111111111',
    specSha256:
        '2222222222222222222222222222222222222222222222222222222222222222',
    inputFingerprint:
        '3333333333333333333333333333333333333333333333333333333333333333',
    backgroundKey: 'Mock_Card_Background_C',
    iconKey: 'Mock_Icon',
    iconScale: 1.06,
    offsetUnits: (3.5, 1.2),
    alpha: 1,
    normalization: (96, 96),
    status: (MmBadgeKind.unknown, '예시 · 생성 정의만'),
  );
  return [
    for (final (index, (category, label)) in [
      ('equipment', '장비 · 머리핀 T10'),
      ('equipment', '장비 · 가방 T9'),
      ('item', '아이템 · 기술 노트 (최상급) · 트리니티'),
      ('item', '아이템 · 전술 교육 BD (최상급) · 트리니티'),
      ('portrait', '초상 · 레이사(매지컬)'),
      ('portrait', '초상 · 노아(파자마)'),
      ('student_name', '학생 이름 · 레이사(매지컬)'),
      ('student_name', '학생 이름 · 호시노(무장)'),
    ].indexed)
      MmTemplateRow(
        id: 'mock_tpl_${index + 1}_$suffix',
        identity: 'mock_identity_${index + 1}',
        label: label,
        categoryId: category,
        representation: index.isEven ? '정규화 격자' : '상세',
        resolutionId: resolutionId,
        dimensions: index.isEven ? (96, 96) : (128, 128),
        status: index < 4
            ? (MmBadgeKind.unknown, '현재 생성기 정의 · 생성 및 인식 검증 전')
            : (MmBadgeKind.ok, '등록된 인식 자산'),
        source: index < 4
            ? const MmGeneratedSource('mock_synth_generator')
            : const MmStoreSource('recognition', 'tpl-2026.11.03'),
        versionId: index < 4 ? 'mock-synth-v1' : 'tpl-2026.11.03',
        recipe: index < 4 ? recipe : null,
      ),
  ];
}

/// 고른 템플릿의 미리보기(코드로 만든 4 × 4 체크무늬 PNG — 실제 게임 픽셀 · 사용자 자료 0).
MmTemplatePreview _mockPreview(
  String id,
  String resolutionId,
  String snapshot,
) {
  final known = _mockTemplates(resolutionId).any((row) => row.id == id);
  if (!known) {
    return MmTemplatePreview(
      templateId: id,
      snapshotId: snapshot,
      image: null,
      status: const (MmBadgeKind.unknown, '예시 · 이 템플릿은 미리보기가 없습니다'),
      reasons: const [MmUnavailableReason.templatePreviewUnavailable],
    );
  }
  final png = mmMockCheckerPng();
  return MmTemplatePreview(
    templateId: id,
    snapshotId: snapshot,
    image: MmTemplatePng(
      data: png.base64,
      sha256: png.sha256,
      pixelSha256: png.pixelSha256,
      width: png.width,
      height: png.height,
    ),
    status: const (MmBadgeKind.unknown, '예시 · 합성 그림 · 인식 검증 전'),
  );
}

// --- ⑤ 생성 검수(초안) 예시(MTW — Mock 안에서만: 코드로 만든 행 130 · 4 × 4 합성 PNG, 파일 읽기 0) ----------

/// Mock 생성 검수 snapshot(고정 64자리).
const _mockGenerationSnapshot =
    'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

/// 미리보기를 일부러 실패로 돌려주는 예시 행(실패 화면 확인용).
const _mockGenerationFailedId = 'mock.star.compose.3';

/// 상태 facet 글(서버 facet label 자리 — Mock 안에서만).
String _mockGenerationStateLabel(MmReadGenerationState state) =>
    switch (state) {
      MmReadGenerationState.runtimeRenderer => '실행 숫자 생성기',
      MmReadGenerationState.bankDecode => '등록 마스크 복원',
      MmReadGenerationState.draft => '새 합성 초안',
    };

/// 예시가 다루는 비교 위치(32곳 가운데 일부 — 계약 순서).
const _mockGenerationTargets = [
  ('target.student_portrait', '학생 식별 · 초상'),
  ('target.student_level', '학생 기본 정보 · 레벨'),
  ('target.relationship_rank', '학생 기본 정보 · 인연 랭크'),
  ('target.weapon_level', '학생 기본 정보 · 전용무기 레벨'),
  ('target.combat', '학생 기본 정보 · HP / ATK / DEF / HEAL'),
  ('target.basic_skill', '학생 기본 정보 · 스킬'),
  ('target.level_menu', '학생 성장 창 · 레벨'),
  ('target.skill_menu', '학생 스킬 창 · 레벨 / 확인'),
  ('target.star', '학생 성급'),
  ('target.potential', '학생 잠재력'),
  ('target.attributes', '학생 속성'),
  ('target.weapon_menu_level', '전용무기 창 · 레벨'),
  ('target.weapon_state', '전용무기 · 보유 상태 / 잠금'),
  ('target.equipment_level', '학생 장비 창 · 레벨'),
  ('target.equipment_tier', '학생 장비 창 · 티어'),
  ('target.inventory_grid', '인벤토리 목록 · 아이콘'),
  ('target.inventory_count', '인벤토리 목록 · 수량'),
  ('target.inventory_detail_icon', '인벤토리 상세 · 아이콘'),
  ('target.tactical_student', '전술대항전 · 학생'),
];

MmGenerationPin _mockPin(String root, String path, String hex) =>
    MmGenerationPin(root: root, path: path, sha256: hex * 64);

/// 예시 행 130개(행 id 순 — 100개씩 두 페이지). 실행 숫자 30 · 은행 복원 20 · 초안 80.
final List<MmGenerationRow> _mockGenerationRows = () {
  final png = mmMockCheckerPng();
  const status = (MmBadgeKind.unknown, '예시 · 생성 검수 그림 · 실행 인식 미적용');
  final rows = <MmGenerationRow>[];
  for (final (field, label) in const [
    ('student_level', '레벨'),
    ('weapon_level', '전용무기 레벨'),
    ('relationship_rank', '인연 랭크'),
  ]) {
    for (var digit = 0; digit < 10; digit++) {
      final different =
          (field == 'relationship_rank' && digit == 7) ||
          (field == 'student_level' && digit == 3);
      rows.add(
        MmGenerationRow(
          id: 'mock.$field.runtime.$digit',
          target: 'target.$field',
          label: '예시 · 실행 숫자 · $label $digit',
          state: MmReadGenerationState.runtimeRenderer,
          parity: different
              ? MmReadGenerationParity.different
              : MmReadGenerationParity.equal,
          basis: MmReadGenerationBasis.runtimeRenderer,
          recipe: MmGenerationRecipe(
            kind: MmReadGenerationRecipeKind.runtimeNumeric,
            entries: [
              ('entry.numeric_field', field),
              ('entry.layout_width', field == 'relationship_rank' ? '3' : '2'),
              ('entry.position', '0'),
              ('entry.digit', '$digit'),
              ('entry.font_size', '25'),
            ],
            pins: [
              ('font', _mockPin('registered', 'mock/fonts/numeric.ttf', 'a')),
              ('spec', _mockPin('registered', 'mock/spec/numeric.json', 'b')),
            ],
          ),
          dimensions: (png.width, png.height),
          pngSha256: png.sha256,
          pixelSha256: png.pixelSha256,
          status: status,
        ),
      );
    }
  }
  for (final field in const ['student_level', 'equipment_level']) {
    for (var index = 0; index < 10; index++) {
      rows.add(
        MmGenerationRow(
          id: 'mock.$field.bank.$index',
          target: 'target.$field',
          label: '예시 · 은행 복원 · $field $index',
          state: MmReadGenerationState.bankDecode,
          parity: MmReadGenerationParity.notChecked,
          basis: MmReadGenerationBasis.bankDecode,
          recipe: MmGenerationRecipe(
            kind: MmReadGenerationRecipeKind.bank,
            entries: [
              ('index', '$index'),
              ('field', field),
              ('size', '[12, 16]'),
              ('record_sha256', 'c' * 64),
            ],
            pins: [
              ('source', _mockPin('registered', 'mock/banks/$field.json', 'd')),
            ],
          ),
          dimensions: (12, 16),
          status: status,
        ),
      );
    }
  }
  for (final (target, label) in const [
    ('combat', 'HP'),
    ('basic_skill', '스킬'),
    ('level_menu', '성장 레벨'),
    ('skill_menu', '스킬 레벨'),
    ('potential', '잠재력'),
    ('weapon_menu_level', '전용무기 창 레벨'),
  ]) {
    for (var index = 0; index < 10; index++) {
      rows.add(
        MmGenerationRow(
          id: 'mock.$target.draft.$index',
          target: 'target.$target',
          label: '예시 · 글꼴 초안 · $label $index',
          state: MmReadGenerationState.draft,
          parity: MmReadGenerationParity.notChecked,
          basis: MmReadGenerationBasis.draftText,
          recipe: MmGenerationRecipe(
            kind: MmReadGenerationRecipeKind.text,
            entries: [
              ('size', '[128, 64]'),
              ('text', '예시 표본 $index'),
              ('font_size', '28'),
              ('fill', '[255, 255, 255, 255]'),
              ('stroke', '1'),
              ('outline', '[80, 88, 120, 255]'),
              ('shear', '0'),
            ],
            pins: [
              ('font', _mockPin('registered', 'mock/fonts/medium.ttf', 'e')),
            ],
          ),
          dimensions: (128, 64),
          status: status,
        ),
      );
    }
  }
  for (var index = 0; index < 10; index++) {
    final stars = index % 5 + 1;
    rows.add(
      MmGenerationRow(
        id: 'mock.star.compose.$index',
        target: 'target.star',
        label: '예시 · 별 반복 초안 · $stars성',
        state: MmReadGenerationState.draft,
        parity: MmReadGenerationParity.notChecked,
        basis: MmReadGenerationBasis.draftStar,
        recipe: MmGenerationRecipe(
          kind: MmReadGenerationRecipeKind.compose,
          entries: [
            ('size', '[180, 36]'),
            for (var layer = 0; layer < stars; layer++) ...[
              ('layers[$layer].at', '[${layer * 36}, 2]'),
              ('layers[$layer].size', '[32, 32]'),
            ],
          ],
          pins: [
            for (var layer = 0; layer < stars; layer++)
              (
                'layers[$layer].source',
                _mockPin('extracted', 'mock/sprites/star.png', 'f'),
              ),
          ],
        ),
        dimensions: (180, 36),
        status: status,
      ),
    );
  }
  for (final target in const ['weapon_state', 'equipment_tier']) {
    for (var index = 0; index < 5; index++) {
      rows.add(
        MmGenerationRow(
          id: 'mock.$target.sprite.$index',
          target: 'target.$target',
          label: '예시 · 스프라이트 초안 · $target $index',
          state: MmReadGenerationState.draft,
          parity: MmReadGenerationParity.notChecked,
          basis: MmReadGenerationBasis.draftSprite,
          recipe: MmGenerationRecipe(
            kind: MmReadGenerationRecipeKind.sprite,
            entries: const [('size', '[96, 80]')],
            pins: [
              (
                'source',
                _mockPin('extracted', 'mock/sprites/$target-$index.png', '1'),
              ),
            ],
          ),
          dimensions: (96, 80),
          status: status,
        ),
      );
    }
  }
  rows.sort((a, b) => a.id.compareTo(b.id));
  return List<MmGenerationRow>.unmodifiable(rows);
}();

/// 예시 위치별 커버리지(32곳 가운데 일부 — 생성 정의 있음 · 기존 ⑤ 생성기 · 원본 없음 세 상태).
List<MmGenerationCoverage> _mockGenerationCoverage() => [
  for (final (target, label) in _mockGenerationTargets)
    () {
      final counts = {
        for (final state in MmReadGenerationState.values)
          state: _mockGenerationRows
              .where((row) => row.target == target && row.state == state)
              .length,
      };
      final (state, reason) = switch (target) {
        'target.inventory_grid' ||
        'target.inventory_count' ||
        'target.inventory_detail_icon' => (
          MmReadGenerationCoverageState.existingRecognitionGenerator,
          MmReadGenerationCoverageReason.existingInventoryGenerator,
        ),
        'target.student_portrait' => (
          MmReadGenerationCoverageState.missingSource,
          MmReadGenerationCoverageReason.portraitMissing,
        ),
        'target.tactical_student' => (
          MmReadGenerationCoverageState.missingSource,
          MmReadGenerationCoverageReason.tacticalPortraitMissing,
        ),
        'target.attributes' => (
          MmReadGenerationCoverageState.missingSource,
          MmReadGenerationCoverageReason.attributeMissing,
        ),
        _ => (
          MmReadGenerationCoverageState.generated,
          MmReadGenerationCoverageReason.recipesAvailable,
        ),
      };
      return MmGenerationCoverage(
        target: target,
        label: label,
        state: state,
        reason: reason,
        counts: counts,
      );
    }(),
];

/// 고른 예시 행의 미리보기(코드로 만든 4 × 4 체크무늬 PNG). [_mockGenerationFailedId]는 미리보기 실패로 돌려준다.
MmGenerationPreview _mockGenerationPreview(MmGenerationRow row) {
  if (row.id == _mockGenerationFailedId) {
    return MmGenerationPreview(
      templateId: row.id,
      snapshotId: _mockGenerationSnapshot,
      image: null,
      status: const (MmBadgeKind.unknown, '예시 · 검수 이미지 실패 장면'),
      reasons: const [MmReadGenerationPreviewReason.templatePreviewUnavailable],
    );
  }
  final png = mmMockCheckerPng();
  return MmGenerationPreview(
    templateId: row.id,
    snapshotId: _mockGenerationSnapshot,
    image: MmTemplatePng(
      data: png.base64,
      sha256: png.sha256,
      pixelSha256: png.pixelSha256,
      width: png.width,
      height: png.height,
    ),
    status: const (MmBadgeKind.unknown, '예시 · 합성 그림 · 실행 인식 미적용'),
  );
}

MmChange _withState(MmChange change, MmChangeState state, String? reason) =>
    MmChange(
      id: change.id,
      level: change.level,
      state: state,
      kind: change.kind,
      target: change.target,
      targetMono: change.targetMono,
      subject: change.subject,
      field: change.field,
      before: change.before,
      after: change.after,
      deleted: change.deleted,
      reason: reason,
      source: change.source,
      noteLine: change.noteLine,
      portraitAsset: change.portraitAsset,
      iconMissing: change.iconMissing,
      facts: change.facts,
      related: change.related,
    );

// --- ① 배포 점검 예시 ---------------------------------------------------------------

const _runs = [
  MmCheckRun(
    at: '11-03 21:12',
    dataVersion: 'jp-1.73.0-e2baf70e',
    blocked: 2,
    warned: 6,
    change: 'KR에 없는 그림 1 새로 생김 · 생성 파일 불일치 새로 생김',
    duration: '48초',
  ),
  MmCheckRun(
    at: '11-03 19:40',
    dataVersion: 'jp-1.73.0-e2baf70e',
    blocked: 3,
    warned: 7,
    change: "새 학생 2명 메타데이터 추가로 '메타데이터에 없는 새 학생' 해결",
    duration: '51초',
  ),
  MmCheckRun(
    at: '11-01 10:05',
    dataVersion: 'jp-1.72.1-0c4a7e19',
    blocked: 0,
    warned: 0,
    change: 'v7.0.3 배포 직전 점검',
    duration: '44초',
  ),
];

const _readyRun = MmCheckRun(
  at: '11-03 22:40',
  dataVersion: 'jp-1.74.0-91c3d05a',
  blocked: 0,
  warned: 2,
  change: '잠금 갱신 · 레이사(매지컬) 엘레프 JP 보충 팩 포함 · 생성 파일 다시 만듦',
  duration: '46초',
);

MmCheckGroup _missingGroup({required bool ready}) => MmCheckGroup(
  id: 'a',
  title: '누락 · 미연결',
  target: MetadataManagerTab.students,
  topIssue: ready
      ? (MmBadgeKind.ok, '빠진 학생 · 아이템 · 그림이 없습니다')
      : (
          MmBadgeKind.blocked,
          '레이사(매지컬)의 엘레프가 KR 설치본에 없고 JP 보충 팩에도 없음 — 사용자 PC에서 그림이 빕니다',
        ),
  footNote: ready ? null : '한글명 없음 8은 ③ 아이템 · 재화에서 채웁니다',
  items: [
    const MmCheckItem(
      id: 'a-new-students',
      kind: MmBadgeKind.ok,
      name: '메타데이터에 없는 새 학생',
      value: '0',
      valueNote: '(이번 패치 신규 2명 반영됨)',
    ),
    const MmCheckItem(
      id: 'a-new-items',
      kind: MmBadgeKind.ok,
      name: '메타데이터에 없는 새 아이템',
      value: '0',
      valueNote: '(신규 11개 반영됨)',
    ),
    const MmCheckItem(
      id: 'a-portraits',
      kind: MmBadgeKind.ok,
      name: '초상 그림 누락',
      value: '0',
    ),
    ready
        ? const MmCheckItem(
            id: 'a-kr-missing',
            kind: MmBadgeKind.ok,
            name: 'KR에 없는 그림 · JP 보충 팩에 없음',
            value: '0',
            valueNote: '(JP 보충 팩 1)',
          )
        : const MmCheckItem(
            id: 'a-kr-missing',
            kind: MmBadgeKind.blocked,
            name: 'KR에 없는 그림 · JP 보충 팩에 없음',
            value: '1 · 레이사(매지컬) 엘레프',
          ),
    const MmCheckItem(
      id: 'a-icons',
      kind: MmBadgeKind.ok,
      name: '아이템 아이콘 · 학교 로고 누락',
      value: '0 · 0',
    ),
    ready
        ? const MmCheckItem(
            id: 'a-korean-names',
            kind: MmBadgeKind.ok,
            name: '한글명 없음',
            value: '0',
          )
        : const MmCheckItem(
            id: 'a-korean-names',
            kind: MmBadgeKind.warn,
            name: '한글명 없음',
            value: '8',
            valueNote: '(선물 3 · 오파츠 1 id 그대로 · 무기 부품 T1~T4 영문)',
          ),
    const MmCheckItem(
      id: 'a-blank-tables',
      kind: MmBadgeKind.ok,
      name: '선물 목록 · 성장 재화 표 빈 칸',
      value: '0 · 0',
    ),
    const MmCheckItem(
      id: 'a-forms',
      kind: MmBadgeKind.ok,
      name: '학생 폼 연결',
      value: '끊김 0',
      valueNote: '(묶음 61)',
    ),
  ],
);

MmCheckGroup _sourceGroup({required bool ready}) => MmCheckGroup(
  id: 'b',
  title: '출처 · 생성 파일 · 계산 데이터',
  target: MetadataManagerTab.sources,
  topIssue: ready
      ? (MmBadgeKind.warn, 'KR 수동 값 갱신 3 — 사유를 적고 확인하면 배포할 수 있습니다')
      : (MmBadgeKind.blocked, '학생 메타데이터 생성본이 저장소에서 다시 만든 결과와 다릅니다 (필드 2)'),
  footNote: "경고는 사유 한 줄을 적고 '확인함' — 모두 확인해야 배포됩니다",
  items: [
    const MmCheckItem(
      id: 'b-missing-source',
      kind: MmBadgeKind.ok,
      name: '출처 누락',
      note: '(값은 있는데 출처 기록 없음)',
      value: '0 필드',
    ),
    const MmCheckItem(
      id: 'b-kr-manual',
      kind: MmBadgeKind.warn,
      name: 'KR 수동 값 갱신 3',
      value: '3',
      source: _manual,
    ),
    ready
        ? const MmCheckItem(
            id: 'b-generated',
            kind: MmBadgeKind.ok,
            name: '생성 파일 일치',
            note: '(학생 메타데이터)',
            value: '같음',
            source: MmGeneratedSource(),
          )
        : const MmCheckItem(
            id: 'b-generated',
            kind: MmBadgeKind.blocked,
            name: '생성 파일 일치',
            note: '(학생 메타데이터)',
            value: '다름 · 필드 2',
            source: MmGeneratedSource(),
          ),
    MmCheckItem(
      id: 'b-calc',
      kind: MmBadgeKind.ok,
      name: '계산 데이터',
      note: '(성장 비용 · 장비 진행 · 선물 친화도)',
      value: ready ? 'calc-jp-1.74.0' : 'calc-jp-1.73.0',
      mono: true,
      source: const MmGeneratedSource(),
    ),
    const MmCheckItem(
      id: 'b-tutorial',
      kind: MmBadgeKind.ok,
      name: '튜토리얼 · 연습 계정 데이터',
      value: '학생 7 · 아이템 42 모두 있음',
    ),
    const MmCheckItem(
      id: 'b-alias-format',
      kind: MmBadgeKind.ok,
      name: '별명 형식',
      note: '(빈 값 · 같은 학생 안 중복)',
      value: '0',
    ),
  ],
);

MmCheckGroup _lockGroup({required bool ready}) => MmCheckGroup(
  id: 'c',
  title: '버전 · 잠금',
  target: MetadataManagerTab.updates,
  topIssue: ready
      ? (MmBadgeKind.ok, '잠금 · 카탈로그 · 스냅샷이 모두 jp-1.74.0')
      : (MmBadgeKind.warn, "잠금이 저장소 최신보다 1단계 뒤 — ⑧ 업데이트의 '잠금 갱신'이 남았습니다"),
  footNote: ready ? null : '저장소 최신 카탈로그는 r418 · 잠금을 갱신하면 함께 바뀝니다',
  items: [
    const MmCheckItem(
      id: 'c-client-jp',
      kind: MmBadgeKind.ok,
      name: '게임 클라이언트 · JP',
      value: '1.74.0',
      mono: true,
      source: MmStoreSource('설치본', 'JP'),
    ),
    const MmCheckItem(
      id: 'c-client-kr',
      kind: MmBadgeKind.manual,
      name: '게임 클라이언트 · KR',
      value: '1.73.2',
      mono: true,
      source: _manual,
    ),
    ready
        ? const MmCheckItem(
            id: 'c-lock-latest',
            kind: MmBadgeKind.ok,
            name: '데이터 잠금 ↔ 저장소 최신',
            value: 'jp-1.74.0-91c3d05a',
            valueNote: '같음',
            mono: true,
          )
        : const MmCheckItem(
            id: 'c-lock-latest',
            kind: MmBadgeKind.warn,
            name: '데이터 잠금 ↔ 저장소 최신',
            diffFrom: 'jp-1.73.0-e2baf70e',
            diffTo: 'jp-1.74.0-91c3d05a',
          ),
    MmCheckItem(
      id: 'c-catalog',
      kind: MmBadgeKind.ok,
      name: '카탈로그 revision',
      note: ready ? null : '(잠금과 일치)',
      value: ready ? 'r418' : 'r412',
      mono: true,
      source: MmStoreSource('catalog', ready ? 'jp-1.74.0' : 'jp-1.73.0'),
    ),
    MmCheckItem(
      id: 'c-compat',
      kind: MmBadgeKind.ok,
      name: '앱 ↔ 데이터 호환',
      value: ready
          ? '앱 7.0.4 · latest-app 7.0.4 · latest-data jp-1.74.0'
          : '앱 7.0.3 · latest-app 7.0.3 · latest-data jp-1.73.0',
    ),
    MmCheckItem(
      id: 'c-snapshot',
      kind: MmBadgeKind.ok,
      name: '데이터 스냅샷 버전',
      value: ready ? 'snap-jp-1.74.0-01' : 'snap-jp-1.73.0-03',
      mono: true,
      source: const MmGeneratedSource(),
    ),
  ],
);

MmCheckGroup _changesGroup({required bool ready}) => MmCheckGroup(
  id: 'd',
  title: '지난 배포 대비 변경',
  target: MetadataManagerTab.diff,
  topIssue: ready
      ? (MmBadgeKind.ok, 'L3 4건 모두 사유와 함께 승인됨')
      : (MmBadgeKind.warn, 'L3 2건은 한 줄씩 사유를 적어야 승인됩니다 (폼 묶음 변경 · 선물 삭제)'),
  footNote: '승인된 변경은 ⑨ 배포의 변경 기록 초안이 됩니다',
  kpis: const [
    ('학생', '14'),
    ('스탯', '38'),
    ('선물', '6'),
    ('재화', '3'),
    ('이름', '5'),
  ],
  items: [
    const MmCheckItem(
      id: 'd-base',
      kind: MmBadgeKind.ok,
      name: '기준 배포',
      value: 'v7.0.3 · jp-1.72.1',
      mono: true,
    ),
    const MmCheckItem(
      id: 'd-l1',
      kind: MmBadgeKind.ok,
      name: 'L1 승인 대기',
      note: '(값만 바뀜 · 일괄 승인 가능)',
      value: '0 / 47',
    ),
    const MmCheckItem(
      id: 'd-l2',
      kind: MmBadgeKind.ok,
      name: 'L2 승인 대기',
      note: '(새 항목 · 이름)',
      value: '0 / 15',
    ),
    ready
        ? const MmCheckItem(
            id: 'd-l3',
            kind: MmBadgeKind.ok,
            name: 'L3 승인 대기',
            note: '(구조 · 연결 · 삭제)',
            value: '0 / 4',
          )
        : const MmCheckItem(
            id: 'd-l3',
            kind: MmBadgeKind.warn,
            name: 'L3 승인 대기',
            note: '(구조 · 연결 · 삭제)',
            value: '2 / 4',
          ),
  ],
);

MmCheckGroup _recognitionGroup({required bool ready}) => MmCheckGroup(
  id: 'e',
  title: '인식 템플릿 커버리지',
  target: MetadataManagerTab.recognition,
  topIssue: ready
      ? (MmBadgeKind.warn, '노아(파자마)의 이름 · 초상 템플릿이 없습니다 — 스캔에서 \'확인 필요\'로 나옵니다')
      : (MmBadgeKind.warn, "새 학생 2명의 이름 · 초상 템플릿이 없습니다 — 스캔에서 '확인 필요'로 나옵니다"),
  coverage: [
    MmCoverage('학생 이름', ready ? 99.5 : 99.1),
    MmCoverage('초상', ready ? 99.5 : 99.1),
    const MmCoverage('아이템 타일', 100),
    const MmCoverage('장비', 100),
    MmCoverage('전용무기', ready ? 98.2 : 97.1),
    const MmCoverage('인연 숫자', 100),
    const MmCoverage('전술 로비', 98.8),
  ],
  items: [
    MmCheckItem(
      id: 'e-new-templates',
      kind: MmBadgeKind.warn,
      name: '새 학생 중 템플릿 없음',
      value: ready ? '1 · 노아(파자마)' : '2 · 레이사(매지컬) · 노아(파자마)',
    ),
    ready
        ? const MmCheckItem(
            id: 'e-under-98',
            kind: MmBadgeKind.ok,
            name: '98% 미만 분류',
            value: '0',
          )
        : const MmCheckItem(
            id: 'e-under-98',
            kind: MmBadgeKind.warn,
            name: '98% 미만 분류',
            value: '1 · 전용무기 97.1%',
          ),
    const MmCheckItem(
      id: 'e-new-items',
      kind: MmBadgeKind.ok,
      name: '새 아이템 중 템플릿 없음',
      value: '0',
    ),
  ],
);

const _bundleGroup = MmCheckGroup(
  id: 'f',
  title: '배포 동봉물 · 개인정보',
  target: MetadataManagerTab.release,
  topIssue: (MmBadgeKind.ok, '키 · 게임 원본 · 개인정보가 산출물에 없습니다'),
  footNote: "'모름'은 아직 만들지 않은 값 · 막지 않습니다",
  items: [
    MmCheckItem(
      id: 'f-font-notice',
      kind: MmBadgeKind.ok,
      name: '글꼴 공지',
      note: '(Pretendard · 경기천년제목)',
      value: '있음',
    ),
    MmCheckItem(
      id: 'f-license',
      kind: MmBadgeKind.ok,
      name: '라이선스 파일',
      value: '있음',
    ),
    MmCheckItem(
      id: 'f-zip-hash',
      kind: MmBadgeKind.unknown,
      name: '데이터 ZIP · JP 보충 팩 해시',
      value: '—',
      valueNote: '배포본을 만들면 기록',
    ),
    MmCheckItem(
      id: 'f-key',
      kind: MmBadgeKind.ok,
      name: '산출물의 복호화 키',
      value: '0',
    ),
    MmCheckItem(
      id: 'f-raw',
      kind: MmBadgeKind.ok,
      name: '산출물의 게임 원본 파일',
      value: '0',
    ),
    MmCheckItem(
      id: 'f-personal',
      kind: MmBadgeKind.ok,
      name: '산출물의 계정 정보 · 경로 속 사용자 이름',
      value: '0 · 0',
    ),
  ],
);

final _blockedGroups = List<MmCheckGroup>.unmodifiable([
  _missingGroup(ready: false),
  _sourceGroup(ready: false),
  _lockGroup(ready: false),
  _changesGroup(ready: false),
  _recognitionGroup(ready: false),
  _bundleGroup,
]);

final _readyGroups = List<MmCheckGroup>.unmodifiable([
  _missingGroup(ready: true),
  _sourceGroup(ready: true),
  _lockGroup(ready: true),
  _changesGroup(ready: true),
  _recognitionGroup(ready: true),
  _bundleGroup,
]);

// --- ② 레이사(매지컬) 예시 ---------------------------------------------------------

const _reisaMagicalDetail = MmStudentDetail(
  studentId: 'student_10112',
  groupId: 'group_reisa',
  headline: '이번 패치 신규 · 메타데이터는 저장소에서 생성 · KR 값은 수동',
  basic: [
    MmBasicField(
      label: '학교',
      value: '트리니티',
      source: _students,
      origin: [
        '저장소 kind students · 버전 jp-1.74.0-91c3d05a',
        '원본: JP 클라이언트 학생 표 · 추출 11-03 19:22',
      ],
    ),
    MmBasicField(label: '역할', source: _students),
    MmBasicField(label: '포지션', source: _students),
    MmBasicField(label: '무기', source: _students),
    MmBasicField(
      label: '공격 속성',
      attributes: '진동',
      source: _students,
      origin: [
        '저장소 kind students · 버전 jp-1.74.0-91c3d05a',
        '원본: JP 클라이언트 학생 표 · 추출 11-03 19:22',
        '지난 배포 jp-1.72.1에는 없던 값 (신규)',
      ],
    ),
    MmBasicField(label: '방어 속성', attributes: '특수', source: _students),
    MmBasicField(
      label: '애장품 · JP',
      badge: (MmBadgeKind.ok, '있음'),
      source: _students,
    ),
    MmBasicField(
      label: '애장품 · KR',
      badge: (MmBadgeKind.unknown, '—'),
      note: 'KR 미출시',
      source: _manual,
    ),
    MmBasicField(
      label: 'KR 출시',
      badge: (MmBadgeKind.manual, '미출시'),
      source: _manual,
    ),
    MmBasicField(label: 'KR 이름', value: '— · 수동 값 없음', source: _manual),
    MmBasicField(
      label: 'JP 출시',
      badge: (MmBadgeKind.ok, '출시'),
      note: '2026-10-29',
      source: _students,
    ),
    MmBasicField(
      label: '스탯 (Lv.90 기준)',
      value: 'HP 52,410 · ATK 6,120 · DEF 380 · HEAL 4,410',
      mono: true,
      source: MmGeneratedSource('calc-jp-1.74.0'),
    ),
  ],
  members: [
    MmFormMember(
      name: '레이사',
      label: '기본',
      studentId: 'student_10035',
      attack: '관통',
      defense: '중장',
      kr: MmRelease.released,
      status: MmBadgeKind.ok,
    ),
    MmFormMember(
      name: '레이사(매지컬)',
      label: '매지컬',
      studentId: 'student_10112',
      attack: '진동',
      defense: '특수',
      kr: MmRelease.unreleased,
      status: MmBadgeKind.blocked,
      tag: MmStudentTag.added,
    ),
  ],
  shares: [
    MmFormShare(
      label: '인연 (호감도)',
      shared: true,
      note: '두 폼이 같은 값을 씀',
      source: _students,
    ),
    MmFormShare(label: '선물 선호', shared: true, source: _gifts),
    MmFormShare(label: '애장품', shared: false, source: _students),
    MmFormShare(label: '엘레프', shared: false, source: _items),
  ],
  assetScope: '설치본 Steam · 읽기 전용 점검 11-03 21:10',
  historyBase: 'jp-1.72.1',
  assets: [
    MmAssetTile(
      label: '초상',
      status: _verdictOk,
      addressKey: 'UIs/01_Common/01_Character/Student_Portrait_Reisa_Magical',
      note: '설치본 Steam · 번들 해시 같음',
    ),
    MmAssetTile(
      label: '엘레프',
      status: (MmBadgeKind.blocked, 'KR에 없음'),
      addressKey: 'UIs/01_Common/02_Item/Item_Icon_SecretStone_Reisa_Magical',
      note: 'KR 카탈로그에 없음 — JP 보충 팩에 넣으면 첫 실행 때 GitHub에서 받습니다',
    ),
    MmAssetTile(
      label: '전신 일러스트',
      status: _verdictOk,
      addressKey: 'UIs/03_Scenario/01_Character/Reisa_Magical_Spr',
      note: '튜토리얼 · 학생 상세에서 씀',
    ),
    MmAssetTile(
      label: '학교 로고',
      status: _verdictOk,
      addressKey: 'UIs/01_Common/04_School/School_Icon_Trinity',
      note: '묶음 공통',
    ),
  ],
  assetNote: '엘레프 그림이 비면 인벤토리 · 성장 재화 표의 이 칸이 빈 그림 자리로 나옵니다',
  bundles: [
    MmAssetBundle(
      label: '초상',
      bundle: 'ui-student-portrait-reisa_magical_assets_all.bundle',
      texture: 'Student_Portrait_Reisa_Magical',
      status: _verdictOk,
    ),
    MmAssetBundle(
      label: '엘레프',
      note: '— · JP 보충 팩에 넣을 차례',
      status: (MmBadgeKind.blocked, 'KR에 없음'),
    ),
    MmAssetBundle(
      label: '전신 일러스트',
      bundle: 'scenario-character-reisa_magical_assets_all.bundle',
      texture: 'Reisa_Magical_Spr',
      status: _verdictOk,
    ),
    MmAssetBundle(
      label: '학교 로고',
      bundle: 'ui-school-icon_assets_all.bundle',
      texture: 'School_Icon_Trinity',
      status: _verdictOk,
    ),
  ],
  history: [
    MmHistoryRow(
      at: '11-03 19:22',
      field: '학생 추가',
      before: '없음',
      after: 'student_10112',
      source: _students,
      level: 'L2',
      state: '승인',
    ),
    MmHistoryRow(
      at: '11-03 19:22',
      field: '스탯 4',
      before: '없음',
      after: 'Lv.90 표',
      source: MmGeneratedSource('calc'),
      level: 'L1',
      state: '승인',
    ),
    MmHistoryRow(
      at: '11-03 19:22',
      field: '선물 선호',
      before: '없음',
      after: '레이사와 공유',
      source: _gifts,
      level: 'L2',
      state: '승인',
    ),
    MmHistoryRow(
      at: '11-03 19:24',
      field: '폼 묶음',
      before: '없음',
      after: 'group_reisa',
      source: _students,
      level: 'L3',
      state: '승인 대기',
      kind: MmBadgeKind.warn,
    ),
    MmHistoryRow(
      at: '11-03 20:02',
      field: 'KR 출시',
      before: '없음',
      after: '미출시',
      source: _manual,
      level: 'L2',
      state: '승인',
    ),
    MmHistoryRow(
      at: '11-03 21:10',
      field: '엘레프 주소 키',
      before: null,
      after: '— · KR 카탈로그에 없음 · JP에는 있음',
      source: _items,
      level: null,
      state: '막힘',
      kind: MmBadgeKind.blocked,
    ),
  ],
);

const _liked = ['나기사', '나츠', '마리', '마시로', '레이사', '레이사(매지컬)'];

const _reisaMagicalGifts = MmStudentGifts(
  studentId: 'student_10112',
  source: _gifts,
  calcVersion: 'calc-jp-1.74.0',
  sharedWith: ['레이사 묶음'],
  groupId: 'group_reisa',
  groupSource: _students,
  manualCount: 1,
  tiers: [
    MmGiftTier(
      kind: MmGiftTierKind.favorite,
      gifts: [
        MmGift(
          itemId: 'item_gift_5021',
          name: '[선물 이름 A]',
          personal: true,
          favor: 60,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5022',
          name: '[선물 이름 B]',
          personal: true,
          favor: 60,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
      ],
    ),
    MmGiftTier(
      kind: MmGiftTierKind.liked,
      gifts: [
        MmGift(
          itemId: 'item_gift_5104',
          name: '[선물 이름 C]',
          personal: true,
          favor: 40,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5107',
          icon: MmFound.missing,
          personal: true,
          favor: 40,
          source: _gifts,
          likedBy: _liked,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5110',
          name: '[선물 이름 D]',
          personal: true,
          favor: 40,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5203',
          name: '[선물 이름 E]',
          personal: false,
          favor: 40,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
      ],
    ),
    MmGiftTier(kind: MmGiftTierKind.okay, gifts: []),
    MmGiftTier(
      kind: MmGiftTierKind.normal,
      gifts: [
        MmGift(
          itemId: 'item_gift_5301',
          name: '[선물 이름 F]',
          personal: false,
          favor: 20,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5302',
          icon: MmFound.missing,
          personal: false,
          favor: 20,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5303',
          name: '[선물 이름 G]',
          personal: false,
          favor: 20,
          source: _manual,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5304',
          icon: MmFound.missing,
          personal: false,
          favor: 20,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5305',
          name: '[선물 이름 H]',
          personal: false,
          favor: 20,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
        MmGift(
          itemId: 'item_gift_5306',
          name: '[선물 이름 I]',
          personal: false,
          favor: 20,
          source: _gifts,
          jpName: _jpName,
          jpSource: _items,
        ),
      ],
    ),
  ],
);

const _note = MmGrowthColumn('기술 노트 · 트리니티', itemId: 'item_note_trinity');
const _bd = MmGrowthColumn('전술 교육 BD · 트리니티', itemId: 'item_bd_trinity');
const _ooparts = MmGrowthColumn(
  null,
  itemId: 'item_ooparts_118',
  iconMissing: true,
);
const _secret = MmGrowthColumn('비의서', itemId: 'item_secret_note');

/// 표가 빈 칸(Mock 예시 표기 — [_gRow]가 [MmGrowthMissing]으로 옮긴다).
const _blank = '\u0000blank';

/// Mock 칸: null = 쓰지 않음, [_blank] = 빈 칸, 그 밖 = 값.
MmGrowthCell _gCell(String? value) => switch (value) {
  null => const MmGrowthNotUsed(),
  _blank => const MmGrowthMissing(),
  final text => MmGrowthAmount(text),
};

/// Mock 표 한 줄(예시 문자열 → 3상태 칸).
MmGrowthRow _gRow({
  required String stage,
  required String? credit,
  required List<String?> cells,
}) => MmGrowthRow(
  stage: stage,
  credit: _gCell(credit),
  cells: [for (final cell in cells) _gCell(cell)],
);

final _reisaMagicalGrowth = MmStudentGrowth(
  studentId: 'student_10112',
  calcVersion: 'calc-jp-1.74.0',
  source: const MmGeneratedSource('growth_cost'),
  categories: [
    MmGrowthCategory(
      kind: MmGrowthKind.level,
      label: '레벨',
      segment: '레벨',
      status: MmBadgeKind.ok,
      note: '1 → 90 · 경험치 · 크레딧',
      tables: [
        MmGrowthTable(
          title: '레벨',
          range: '1 → 90',
          columns: [MmGrowthColumn('활동 보고서', itemId: 'item_report')],
          rows: [
            _gRow(stage: '1 → 30', credit: '204,000', cells: ['초급 120']),
            _gRow(stage: '30 → 60', credit: '1,830,000', cells: ['일반 210']),
            _gRow(stage: '60 → 90', credit: '6,120,000', cells: ['상급 340']),
          ],
        ),
      ],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.exSkill,
      label: 'EX 스킬',
      segment: '스킬',
      status: MmBadgeKind.ok,
      note: '4단계 · 재화 3종',
      tables: [
        MmGrowthTable(
          title: 'EX 스킬',
          range: '1 → 5',
          columns: [_note, _bd, _ooparts, _secret],
          rows: [
            _gRow(
              stage: 'EX 1 → 2',
              credit: '80,000',
              cells: [null, '초급 12', '초급 4', null],
            ),
            _gRow(
              stage: 'EX 2 → 3',
              credit: '500,000',
              cells: [null, '일반 12', '일반 6', null],
            ),
            _gRow(
              stage: 'EX 3 → 4',
              credit: '3,000,000',
              cells: [null, '상급 12', '상급 8', null],
            ),
            _gRow(
              stage: 'EX 4 → 5',
              credit: '10,000,000',
              cells: [null, '최상급 8', '최상급 12', null],
            ),
          ],
        ),
      ],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.normalSkills,
      label: '일반 · 패시브 · 서브',
      segment: '스킬',
      status: MmBadgeKind.blocked,
      note: '9단계 · 1칸 빔',
      tables: [
        MmGrowthTable(
          title: '일반 · 패시브 · 서브 스킬',
          range: '1 → 10 · 세 스킬이 같은 표',
          columns: [_note, _bd, _ooparts, _secret],
          rows: [
            _gRow(
              stage: '일반 1 → 2',
              credit: '5,000',
              cells: ['초급 5', null, null, null],
            ),
            _gRow(
              stage: '일반 2 → 3',
              credit: '7,500',
              cells: ['초급 8', null, null, null],
            ),
            _gRow(
              stage: '일반 3 → 4',
              credit: '60,000',
              cells: ['일반 5', null, '초급 3', null],
            ),
            _gRow(
              stage: '일반 4 → 5',
              credit: '90,000',
              cells: ['일반 8', null, '초급 5', null],
            ),
            _gRow(
              stage: '일반 5 → 6',
              credit: '300,000',
              cells: ['상급 5', null, '일반 3', null],
            ),
            _gRow(
              stage: '일반 6 → 7',
              credit: '450,000',
              cells: ['상급 8', null, '일반 5', null],
            ),
            _gRow(
              stage: '일반 7 → 8',
              credit: '1,500,000',
              cells: ['최상급 5', null, '상급 3', null],
            ),
            _gRow(
              stage: '일반 8 → 9',
              credit: '2,400,000',
              cells: ['최상급 8', null, '상급 5', null],
            ),
            _gRow(
              stage: '일반 9 → 10',
              credit: '4,000,000',
              cells: [null, null, _blank, '1'],
            ),
          ],
          sum: _gRow(
            stage: '합계 · 한 벌',
            credit: '22,392,500',
            cells: ['노트 52', 'BD 44', '오파츠 54 · 1칸 빔', '1'],
          ),
          note:
              '합계 한 벌 = EX 1 → 5 + 스킬 하나 1 → 10 · 수량은 시안 예시 · 한 칸이 비면 그 단계의 계획 계산이 멈추므로 막힘으로 봅니다',
        ),
      ],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.equipment,
      label: '장비',
      segment: '장비',
      status: MmBadgeKind.ok,
      note: '3칸 · T1 → T10',
      tables: [],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.weapon,
      label: '전용무기',
      segment: '전용무기',
      status: MmBadgeKind.unknown,
      note: 'KR 미출시 · JP 표만',
      tables: [],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.potential,
      label: '잠재',
      segment: '잠재',
      status: MmBadgeKind.ok,
      note: '3종 · 25단계',
      tables: [],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.star,
      label: '성급',
      segment: '성급',
      status: MmBadgeKind.ok,
      note: '엘레프 · 1★ → 5★',
      tables: [],
    ),
    MmGrowthCategory(
      kind: MmGrowthKind.bond,
      label: '인연',
      segment: '인연',
      status: MmBadgeKind.ok,
      note: '1 → 50 · 레이사와 공유',
      tables: [],
    ),
  ],
  totals: [
    MmGrowthTotal(
      name: '크레딧',
      itemId: 'credit',
      total: '51,204,500',
      source: MmGeneratedSource('growth_cost'),
      status: MmBadgeKind.ok,
    ),
    MmGrowthTotal(
      name: '기술 노트 · 트리니티 (초급 → 최상급)',
      itemId: 'item_note_trinity_1~4',
      total: '156',
      source: _items,
      status: MmBadgeKind.ok,
    ),
    MmGrowthTotal(
      name: '전술 교육 BD · 트리니티 (초급 → 최상급)',
      itemId: 'item_bd_trinity_1~4',
      total: '44',
      source: _items,
      status: MmBadgeKind.ok,
    ),
    MmGrowthTotal(
      itemId: 'item_ooparts_118_1~4',
      iconMissing: true,
      total: '132',
      note: '· 1칸 빔',
      source: _items,
      status: MmBadgeKind.warn,
    ),
    MmGrowthTotal(
      name: '레이사(매지컬)의 엘레프',
      itemId: 'item_eleph_10112',
      iconMissing: true,
      total: '330',
      source: _items,
      status: MmBadgeKind.blocked,
      statusLabel: '그림 없음',
    ),
  ],
);

// --- MM2 · ③ 아이템 · 재화 예시 ---------------------------------------------------------

const _weaponLine = [
  'item_weapon_part_1',
  'item_weapon_part_2',
  'item_weapon_part_3',
  'item_weapon_part_4',
];

MmItemRow _weaponPart(int tier) => MmItemRow(
  itemId: 'item_weapon_part_$tier',
  category: MmItemCategory.material,
  name: 'Weapon Parts (T$tier)',
  nameState: MmNameState.english,
  iconState: MmIconState.present,
  scan: MmScanState.recognized,
  source: _items,
  usedBy: 120,
  categoryNote: '무기 부품 · 강화 재료',
  usage: '전용무기 강화 · 학생 120',
  addressKey: 'UIs/01_Common/02_Item/Item_Icon_WeaponPart_$tier',
  jpName: '저장소에 있음',
  krNote: '— · KR 클라이언트 표는 키가 필요해 읽지 않음',
  lineLabel: 'T$tier',
  line: _weaponLine,
  previews: [
    ('Weapon Parts (T$tier)', '인벤토리 · 장비 탭'),
    ('Weapon Parts (T$tier) × 40', '성장 재화 · 전용무기'),
    ('Weapon Parts (T$tier)', '스캔 결과 검토'),
  ],
);

MmItemRow _giftNoName(String id, int usedBy) => MmItemRow(
  itemId: id,
  category: MmItemCategory.gift,
  nameState: MmNameState.idOnly,
  iconState: MmIconState.missing,
  scan: MmScanState.noTemplate,
  source: _items,
  usedBy: usedBy,
  isNew: true,
  categoryNote: '선물 · 이번 패치 신규',
  usage: '인연 선물 · 학생 $usedBy',
  jpName: '저장소에 있음',
  krNote: '— · 한글명을 수동으로 채워야 함',
  previews: [(id, '선물 리스트 · 인연')],
);

MmItemRow _okItem(
  String id,
  MmItemCategory category,
  String name, {
  int? usedBy,
  MmScanState scan = MmScanState.recognized,
  bool manual = false,
  String? addressKey,
}) => MmItemRow(
  itemId: id,
  category: category,
  name: name,
  nameState: MmNameState.korean,
  iconState: MmIconState.present,
  scan: scan,
  source: manual ? _manual : _items,
  usedBy: usedBy,
  manual: manual,
  categoryNote: category.label,
  addressKey: addressKey,
  jpName: '저장소에 있음',
  krNote: manual ? '$name (수동)' : name,
  previews: [(name, '인벤토리')],
);

final List<MmItemRow> _itemRows = List.unmodifiable([
  _okItem(
    'equip_hairpin_t10',
    MmItemCategory.equipment,
    '머리핀 T10',
    usedBy: 214,
    addressKey: 'UIs/01_Common/03_Equipment/Equipment_Icon_Hairpin_Tier10',
  ),
  _okItem('equip_hat_t10', MmItemCategory.equipment, '모자 T10', usedBy: 214),
  _okItem(
    'item_blueprint_hat_t10',
    MmItemCategory.blueprint,
    '모자 설계도 T10',
    usedBy: 214,
  ),
  _weaponPart(1),
  _weaponPart(2),
  _weaponPart(3),
  _weaponPart(4),
  _okItem('item_report_3', MmItemCategory.report, '활동 보고서 (최상급)', usedBy: 214),
  _okItem(
    'item_note_trinity_3',
    MmItemCategory.note,
    '기술 노트 (최상급) · 트리니티',
    usedBy: 31,
  ),
  _okItem(
    'item_bd_trinity_3',
    MmItemCategory.bd,
    '전술 교육 BD (최상급) · 트리니티',
    usedBy: 31,
  ),
  _okItem(
    'item_ooparts_nebra_4',
    MmItemCategory.ooparts,
    '네브라 디스크 (최상급)',
    usedBy: 18,
  ),
  _okItem(
    'item_workbook_2',
    MmItemCategory.workbook,
    '워크북 (상급)',
    usedBy: 214,
    manual: true,
  ),
  _giftNoName('item_gift_5107', 6),
  _giftNoName('item_gift_5302', 214),
  _giftNoName('item_gift_5305', 214),
  _okItem('item_gift_4410', MmItemCategory.gift, '고급 찻잎', usedBy: 214),
  const MmItemRow(
    itemId: 'item_eleph_10112',
    category: MmItemCategory.eleph,
    name: '레이사(매지컬)의 엘레프',
    nameState: MmNameState.korean,
    iconState: MmIconState.installMissing,
    scan: MmScanState.noTemplate,
    source: _items,
    usedBy: 1,
    isNew: true,
    categoryNote: '엘레프 · 이번 패치 신규',
    usage: '성장 재화 · 레이사(매지컬)',
    addressKey: 'UIs/01_Common/02_Item/Item_Icon_SecretStone_Reisa_Magical',
    jpName: '저장소에 있음',
    krNote: '레이사(매지컬)의 엘레프 (수동)',
    previews: [('레이사(매지컬)의 엘레프', '성장 재화 · 엘레프')],
  ),
  _okItem(
    'item_eleph_10035',
    MmItemCategory.eleph,
    '레이사의 엘레프',
    usedBy: 1,
    manual: true,
  ),
  _okItem('credit', MmItemCategory.currency, '크레딧', usedBy: 214),
  _okItem(
    'item_pyroxene',
    MmItemCategory.currency,
    '청휘석',
    scan: MmScanState.notScanned,
  ),
  const MmItemRow(
    itemId: 'item_exchange_ticket',
    category: MmItemCategory.currency,
    name: 'Exchange Ticket',
    nameState: MmNameState.english,
    iconState: MmIconState.missing,
    scan: MmScanState.notScanned,
    source: _items,
    categoryNote: '재화 · 교환',
    jpName: '저장소에 있음',
    krNote: '— · 한글명을 수동으로 채워야 함',
    previews: [('Exchange Ticket', '인벤토리 · 재화')],
  ),
]);

// --- MM2 · ④ 게임 폴더 연결 예시 ------------------------------------------------------

const _steamPath = r'C:\Program Files (x86)\Steam\steamapps\common\BlueArchive';
const _jpPath = r'D:\Games\BlueArchive_JP';

MmLinkRow _link(
  String label,
  String path,
  String key,
  String bundle,
  MmVerdict verdict,
) => MmLinkRow(
  id: path,
  label: label,
  plannerPath: path,
  status: mmVerdictStatus(verdict),
  meaning: verdict.meaning,
  addressKey: key,
  bundle: bundle,
  texture: key,
  facts: [
    MmFact('플래너 그림 경로', value: path, mono: true),
    MmFact(
      'Steam (KR) 카탈로그',
      value: 'r418 · 주소 키 있음',
      badge: (MmBadgeKind.ok, '있음'),
    ),
    MmFact('번들 파일', value: bundle, mono: true),
    MmFact('텍스처 이름', value: key, mono: true),
    MmFact('판정', value: verdict.meaning, badge: (verdict.kind, verdict.label)),
  ],
);

final List<MmLinkRow> _linkRows = List.unmodifiable([
  MmLinkRow(
    id: 'assets/items/eleph/10112.png',
    label: '엘레프 · 레이사(매지컬)',
    plannerPath: 'assets/items/eleph/10112.png',
    status: mmVerdictStatus(MmVerdict.missingInKr),
    meaning: MmVerdict.missingInKr.meaning,
    addressKey: 'Item_Icon_SecretStone_Reisa_Magical',
    bundleNote: '— · KR 카탈로그에 없음',
    detailNote: 'KR에 없음 · JP 보충 팩에 없음',
    facts: const [
      MmFact('플래너 그림 경로', value: 'assets/items/eleph/10112.png', mono: true),
      MmFact(
        'Steam (KR) 카탈로그',
        value: 'r418 · 주소 키 없음',
        badge: (MmBadgeKind.blocked, '없음'),
      ),
      MmFact(
        'JP 카탈로그',
        value: 'r421 · 같은 주소 키 있음',
        badge: (MmBadgeKind.ok, '있음'),
      ),
      MmFact('KR 출시', value: '미출시', source: _manual),
      MmFact(
        'JP 보충 팩',
        value: 'jp-supplement-jp-1.74.0',
        mono: true,
        note: '· 아직 없음',
        badge: (MmBadgeKind.blocked, '막힘'),
      ),
    ],
    explanation:
        'KR 클라이언트에서 추출하면 JP에만 있는 그림은 나오지 않습니다. JP 설치본에서 뽑아 JP 보충 팩에 넣으면 사용자 앱이 첫 실행 때 GitHub에서 받아 채웁니다. KR에 출시되어 Steam 카탈로그에 생기면 다음 배포에서 보충 팩에서 빠집니다.',
  ),
  _link(
    '초상 · 마리(아이돌)',
    'assets/student_portraits/10087.png',
    'Student_Portrait_Mari_Idol',
    'jp-supplement · ui-student-portrait-mari_idol',
    MmVerdict.jpSupplement,
  ),
  _link(
    '엘레프 · 마리(아이돌)',
    'assets/items/eleph/10087.png',
    'Item_Icon_SecretStone_Mari_Idol',
    'jp-supplement · ui-item-icon-secretstone',
    MmVerdict.jpSupplement,
  ),
  _link(
    '초상 · 노아(파자마)',
    'assets/student_portraits/10113.png',
    'Student_Portrait_Noa_Pajama',
    'ui-student-portrait-noa_pajama_assets_all.bundle',
    MmVerdict.bundleHashChanged,
  ),
  _link(
    '아이템 · 크레딧',
    'assets/items/currency/credit.png',
    'Item_Icon_Currency_Gold',
    'ui-item-icon-currency_assets_all.bundle',
    MmVerdict.bundleHashChanged,
  ),
  _link(
    '학교 로고 · 트리니티',
    'assets/schools/trinity.png',
    'School_Icon_Trinity',
    'ui-school-icon_assets_all.bundle',
    MmVerdict.bundleHashChanged,
  ),
  MmLinkRow(
    id: 'assets/tutorial/plana_stand.png',
    label: '프라나 · 튜토리얼 서 있는 그림',
    plannerPath: 'assets/tutorial/plana_stand.png',
    status: mmVerdictStatus(MmVerdict.manual),
    meaning: MmVerdict.manual.meaning,
    addressNote: '— (Spine 묶음)',
    bundle: 'scenario-character-plana_assets_all.bundle',
    texture: 'Plana_Spr',
    facts: const [
      MmFact('플래너 그림 경로', value: 'assets/tutorial/plana_stand.png', mono: true),
      MmFact('지정 방법', value: '주소 키 대신 번들 · 텍스처를 직접 지정', source: _manual),
    ],
  ),
  _link(
    '초상 · 레이사(매지컬)',
    'assets/student_portraits/10112.png',
    'Student_Portrait_Reisa_Magical',
    'ui-student-portrait-reisa_magical_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '초상 · 네루(바니걸)',
    'assets/student_portraits/10066.png',
    'Student_Portrait_Neru_Bunny',
    'ui-student-portrait-neru_bunny_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '엘레프 · 노아(파자마)',
    'assets/items/eleph/10113.png',
    'Item_Icon_SecretStone_Noa_Pajama',
    'ui-item-icon-secretstone_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '아이템 · 기술 노트 (최상급) · 트리니티',
    'assets/items/note/trinity_3.png',
    'Item_Icon_SkillBook_Trinity_3',
    'ui-item-icon-skillbook_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '아이템 · 전술 교육 BD (최상급) · 트리니티',
    'assets/items/bd/trinity_3.png',
    'Item_Icon_ExSkill_Trinity_3',
    'ui-item-icon-exskill_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '장비 · 머리핀 T10',
    'assets/equipment/hairpin_t10.png',
    'Equipment_Icon_Hairpin_Tier10',
    'ui-equipment-icon_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '무기 부품 · T1',
    'assets/items/material/weapon_part_1.png',
    'Item_Icon_WeaponPart_1',
    'ui-item-icon-material_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '학교 로고 · 밀레니엄',
    'assets/schools/millennium.png',
    'School_Icon_Millennium',
    'ui-school-icon_assets_all.bundle',
    MmVerdict.ok,
  ),
  _link(
    '초상 · 호시노(무장)',
    'assets/student_portraits/10161.png',
    'Student_Portrait_Hoshino_Armed',
    'ui-student-portrait-hoshino_armed_assets_all.bundle',
    MmVerdict.ok,
  ),
]);

const _folderSteam = MmInstallFolder(
  label: 'Steam (KR) 설치',
  path: _steamPath,
  found: MmFound.found,
  note: '첫 실행 추출 기준',
);
const _folderJp = MmInstallFolder(
  label: 'JP 설치',
  path: _jpPath,
  found: MmFound.found,
);

const _linksImpactFacts = [
  MmFact('추출 목록', value: 'KR 설치본 3,405 + JP 보충 팩 6 → 7'),
  MmFact(
    '빈 그림 자리',
    value: '1 → 0',
    note: '· 넣으면 사라짐',
    badge: (MmBadgeKind.blocked, '막힘'),
  ),
  MmFact('JP 보충 팩 크기', value: '2.1 MB → 2.4 MB', note: '· GitHub 릴리스 첨부'),
];

const _linksSupplement = [
  MmFact('마리(아이돌)', value: '초상 · 엘레프', badge: (MmBadgeKind.manual, 'KR 미출시')),
  MmFact('그 외 2명', value: '초상 · 엘레프 4', badge: (MmBadgeKind.manual, 'KR 미출시')),
];

final _linksNormal = MmInstallLinks(
  folders: const [_folderSteam, _folderJp],
  run: const MmLinkRun(
    kind: MmBadgeKind.ok,
    label: '완료',
    text: '3,412 / 3,412 · 41초 · 11-03 21:10 · Steam 설치본 · 읽기 전용',
    progress: 1,
  ),
  scope: 'Steam 설치본 · 카탈로그 r418',
  rows: _linkRows,
  impact: (
    MmBadgeKind.blocked,
    '첫 실행 추출 3,412개 = KR 설치본 3,405 + JP 보충 팩 6 · 1개는 KR에도 보충 팩에도 없어 사용자 PC에서 빕니다 (레이사(매지컬)의 엘레프)',
  ),
  impactNote: '번들 해시만 바뀐 3개는 새 파일을 그대로 추출 · 그 그림으로 만든 템플릿 1개 다시 만들기 권장 → ⑤',
  impactFacts: _linksImpactFacts,
  supplementTitle: 'JP 보충 팩 · 지금 6',
  supplement: _linksSupplement,
);

const _linksFolderMissing = MmInstallLinks(
  folders: [
    MmInstallFolder(
      label: 'Steam (KR) 설치',
      path: _steamPath,
      found: MmFound.missing,
      note: '첫 실행 추출 기준',
    ),
    _folderJp,
  ],
  run: MmLinkRun(
    kind: MmBadgeKind.blocked,
    label: '시작할 수 없음',
    text: 'Steam 설치 폴더를 못 찾아 점검을 시작하지 않았습니다',
    progress: 0,
  ),
  scope: 'Steam 설치본 · 카탈로그 —',
  rows: [],
  impact: (MmBadgeKind.unknown, '설치 폴더를 못 찾아 첫 실행 추출 목록을 셀 수 없습니다'),
  folderSearch: MmFolderSearch(
    headline: 'Steam 설치 폴더를 못 찾았습니다 — 점검을 시작할 수 없습니다',
    note:
        'Steam 라이브러리를 다른 드라이브로 옮겼거나 게임을 지웠을 수 있습니다. 설치 폴더(BlueArchive)를 직접 고르면 그 안의 카탈로그가 있는지 확인한 뒤 경로를 바꿉니다.',
    searched: [
      MmFact(_steamPath, mono: true, badge: (MmBadgeKind.blocked, '폴더 없음')),
      MmFact(
        r'D:\SteamLibrary\steamapps\common\BlueArchive',
        mono: true,
        badge: (MmBadgeKind.blocked, '폴더 없음'),
      ),
      MmFact(
        'Steam 라이브러리 목록 (libraryfolders.vdf)',
        badge: (MmBadgeKind.unknown, '항목 없음'),
      ),
      MmFact('지난 점검에 쓴 경로', badge: (MmBadgeKind.blocked, '폴더 없음')),
    ],
    effects: [
      MmFact(
        '① 배포 점검',
        value: "게임 폴더 연결 묶음 '모름' · 배포를 막음",
        badge: (MmBadgeKind.blocked, '막힘'),
      ),
      MmFact(
        '② 학생 · 자산 상태',
        value: "그림 상태가 모두 '모름'",
        badge: (MmBadgeKind.unknown, '모름'),
      ),
      MmFact(
        '⑤ 인식 템플릿',
        value: '자산에서 만들기 꺼짐',
        badge: (MmBadgeKind.unknown, '모름'),
      ),
    ],
  ),
);

final _linksPartial = MmInstallLinks(
  folders: const [_folderSteam, _folderJp],
  run: const MmLinkRun(
    kind: MmBadgeKind.warn,
    label: '점검 중',
    text: '2,148 / 3,412 · 63% · 남은 시간 약 15초',
    progress: 0.63,
    failed: 0.006,
    counts: [
      (MmBadgeKind.ok, '정상 2,145'),
      (MmBadgeKind.blocked, '실패 2'),
      (MmBadgeKind.warn, '건너뜀 1'),
      (MmBadgeKind.unknown, '판정 대기 1,264'),
    ],
  ),
  scope: 'Steam 설치본 · 카탈로그 r418 · 점검 중',
  rows: _linkRows.sublist(7),
  impact: (
    MmBadgeKind.warn,
    '점검이 끝나지 않아 첫 실행 추출 목록을 아직 셀 수 없습니다 · 실패한 번들은 판정 모름',
  ),
  failures: const MmLinkFailures(
    headline: '점검 중 일부 실패 — 번들 2개를 읽지 못했습니다',
    note: "실패한 번들은 판정 '모름'으로 남고, 남아 있는 동안 배포를 막습니다. 게임을 끄고 '실패만 다시'를 누르면 됩니다.",
    failures: [
      MmLinkFailure(
        kind: MmBadgeKind.blocked,
        label: '읽기 실패',
        bundle: 'ui-student-portrait-neru_bunny_assets_all.bundle',
        reason: '파일이 잠겨 있음 — 게임이 실행 중일 수 있습니다',
        retry: true,
      ),
      MmLinkFailure(
        kind: MmBadgeKind.blocked,
        label: '읽기 실패',
        bundle: 'ui-item-icon-secretstone_assets_all.bundle',
        reason: '파일이 잠겨 있음',
        retry: true,
      ),
      MmLinkFailure(
        kind: MmBadgeKind.warn,
        label: '건너뜀',
        bundle: 'scenario-character-plana_assets_all.bundle',
        reason: 'Spine 묶음 · 수동 항목이라 제외',
      ),
    ],
    log: [
      MmLogLine('21:09:41', '카탈로그 읽음 · Steam r418 · 항목 3,412'),
      MmLogLine('21:09:52', '학생 초상 214 / 214', tag: (MmBadgeKind.ok, '정상')),
      MmLogLine(
        '21:10:03',
        'ui-student-portrait-neru_bunny … 잠김',
        tag: (MmBadgeKind.blocked, '실패'),
      ),
      MmLogLine(
        '21:10:03',
        'ui-item-icon-secretstone … 잠김',
        tag: (MmBadgeKind.blocked, '실패'),
      ),
      MmLogLine(
        '21:10:04',
        'scenario-character-plana … 수동 항목',
        tag: (MmBadgeKind.warn, '건너뜀'),
      ),
    ],
  ),
);

// --- MM2 · ⑤ 인식 템플릿 예시 -------------------------------------------------------

const _resolutions = [
  ('1280x720', '1280×720'),
  ('1920x1080', '1920×1080'),
  ('2560x1440', '2560×1440'),
];

const _templateMissing = (MmBadgeKind.warn, '템플릿 없음');
const _uiPresent = (MmBadgeKind.ok, '있음');

const _reisaNameDetail = MmTemplateDetail(
  title: '레이사(매지컬) · 이름',
  uiAsset: (MmBadgeKind.ok, '있음'),
  uiAssetKey: 'UIs/01_Common/01_Character/Student_Portrait_Reisa_Magical',
  uiAssetPreview: 'assets/student_portraits/10112.png',
  resolutions: [
    ('1280×720', MmBadgeKind.warn, '없음'),
    ('1920×1080', MmBadgeKind.warn, '없음'),
    ('2560×1440', MmBadgeKind.warn, '없음'),
  ],
  paths: [
    MmFact(
      '1280x720',
      value: 'student_name/student_10112.png',
      mono: true,
      badge: (MmBadgeKind.warn, '없음'),
    ),
    MmFact(
      '1920x1080',
      value: 'student_name/student_10112.png',
      mono: true,
      badge: (MmBadgeKind.warn, '없음'),
    ),
    MmFact(
      '2560x1440',
      value: 'student_name/student_10112.png',
      mono: true,
      badge: (MmBadgeKind.warn, '없음'),
    ),
  ],
  method:
      'UI 자산(위)을 학생 스캔 화면 배치에 맞춰 해상도 3개로 합성합니다. 만든 뒤 실제 게임 화면 캡처 1장으로 맞는지 확인합니다.',
  scanEffect: "학생 스캔 결과 검토에 '확인 필요'로 나오고, 사용자가 직접 고릅니다",
);

const _recognition = MmRecognition(
  resolutions: _resolutions,
  bundleVersion: 'tpl-2026.11.03',
  categories: [
    MmCoverageCategory(
      label: '학생 이름',
      usage: '학생 탭 · 스캔 결과 검토',
      kind: MmBadgeKind.warn,
      percent: 99.1,
      found: 212,
      total: 214,
      byResolution: {'1280x720': 99.1, '1920x1080': 99.1, '2560x1440': 99.1},
    ),
    MmCoverageCategory(
      label: '초상',
      usage: '전술대항전 · 덱 스캔',
      kind: MmBadgeKind.warn,
      percent: 99.1,
      found: 212,
      total: 214,
      byResolution: {'1280x720': 99.1, '1920x1080': 99.1, '2560x1440': 99.1},
    ),
    MmCoverageCategory(
      label: '아이템 타일',
      usage: '인벤토리 스캔 (긴 이미지)',
      kind: MmBadgeKind.ok,
      percent: 100,
      found: 1107,
      total: 1107,
      byResolution: {'1280x720': 100, '1920x1080': 100, '2560x1440': 100},
    ),
    MmCoverageCategory(
      label: '장비',
      usage: '학생 스캔 · 장비 칸',
      kind: MmBadgeKind.ok,
      percent: 100,
      found: 412,
      total: 412,
      byResolution: {'1280x720': 100, '1920x1080': 100, '2560x1440': 100},
    ),
    MmCoverageCategory(
      label: '전용무기',
      usage: '학생 스캔 · 전용무기',
      kind: MmBadgeKind.warn,
      percent: 97.1,
      found: 167,
      total: 172,
      byResolution: {'1280x720': 97.1, '1920x1080': 97.1, '2560x1440': 97.1},
    ),
    MmCoverageCategory(
      label: '인연 숫자',
      usage: '학생 스캔 · 인연',
      kind: MmBadgeKind.ok,
      percent: 100,
      found: 50,
      total: 50,
      byResolution: {'1280x720': 100, '1920x1080': 100, '2560x1440': 100},
    ),
    MmCoverageCategory(
      label: '전술 로비',
      usage: '전술대항전 로비',
      kind: MmBadgeKind.warn,
      percent: 98.8,
      found: 162,
      total: 164,
      byResolution: {'1280x720': 98.2, '1920x1080': 98.8, '2560x1440': 98.8},
    ),
  ],
  gaps: [
    MmTemplateGap(
      id: 'gap-name-10112',
      category: '학생 이름',
      target: '레이사(매지컬)',
      portraitAsset: 'assets/student_portraits/10112.png',
      isNew: true,
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: _uiPresent,
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
      detail: _reisaNameDetail,
    ),
    MmTemplateGap(
      id: 'gap-portrait-10112',
      category: '초상',
      target: '레이사(매지컬)',
      portraitAsset: 'assets/student_portraits/10112.png',
      isNew: true,
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: _uiPresent,
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
    ),
    MmTemplateGap(
      id: 'gap-name-10113',
      category: '학생 이름',
      target: '노아(파자마)',
      portraitAsset: 'assets/student_portraits/10113.png',
      isNew: true,
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: _uiPresent,
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
    ),
    MmTemplateGap(
      id: 'gap-portrait-10113',
      category: '초상',
      target: '노아(파자마)',
      portraitAsset: 'assets/student_portraits/10113.png',
      isNew: true,
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: _uiPresent,
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
    ),
    MmTemplateGap(
      id: 'gap-weapon-10161',
      category: '전용무기',
      target: '호시노(무장)',
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: _uiPresent,
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
    ),
    MmTemplateGap(
      id: 'gap-weapon-10156',
      category: '전용무기',
      target: '리오(무장)',
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: _uiPresent,
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
    ),
    MmTemplateGap(
      id: 'gap-weapon-10087',
      category: '전용무기',
      target: '마리(아이돌)',
      template: _templateMissing,
      templateCount: '0 / 3',
      uiAsset: (MmBadgeKind.ok, 'JP 보충 팩'),
      method: '자산에서 만들기',
      status: MmBadgeKind.warn,
    ),
    MmTemplateGap(
      id: 'gap-lobby-10112',
      category: '전술 로비',
      target: '로비 슬롯 · 레이사(매지컬)',
      template: (MmBadgeKind.warn, '일부 없음'),
      templateCount: '2 / 3',
      uiAsset: _uiPresent,
      method: '수동 캡처',
      status: MmBadgeKind.warn,
      statusLabel: '1280×720 빠짐',
    ),
    MmTemplateGap(
      id: 'gap-tile-5107',
      category: '아이템 타일',
      target: 'item_gift_5107',
      mono: true,
      template: (MmBadgeKind.ok, '있음'),
      templateCount: '3 / 3',
      uiAsset: (MmBadgeKind.warn, '없음'),
      method: '③에서 아이콘 채우기',
      status: MmBadgeKind.warn,
      missing: false,
    ),
    MmTemplateGap(
      id: 'gap-tile-5302',
      category: '아이템 타일',
      target: 'item_gift_5302',
      mono: true,
      template: (MmBadgeKind.ok, '있음'),
      templateCount: '3 / 3',
      uiAsset: (MmBadgeKind.warn, '없음'),
      method: '③에서 아이콘 채우기',
      status: MmBadgeKind.warn,
      missing: false,
    ),
    MmTemplateGap(
      id: 'gap-tile-credit',
      category: '아이템 타일',
      target: '크레딧',
      template: (MmBadgeKind.ok, '있음'),
      templateCount: '3 / 3',
      uiAsset: (MmBadgeKind.ok, '번들 해시 바뀜'),
      method: '다시 만들기',
      status: MmBadgeKind.ok,
      statusLabel: '권장',
      missing: false,
      rebuild: true,
    ),
  ],
  runs: [
    MmTemplateRun(
      at: '11-03 19:30',
      category: '아이템 타일',
      count: '11',
      resolutions: '3',
      method: '자산에서 만들기',
      check: (MmBadgeKind.ok, '캡처로 확인함'),
    ),
    MmTemplateRun(
      at: '11-03 19:28',
      category: '장비',
      count: '6',
      resolutions: '3',
      method: '자산에서 만들기',
      check: (MmBadgeKind.ok, '캡처로 확인함'),
    ),
    MmTemplateRun(
      at: '10-30 14:02',
      category: '학생 이름 · 초상',
      count: '4',
      resolutions: '3',
      method: '자산에서 만들기',
      check: (MmBadgeKind.ok, '캡처로 확인함'),
    ),
    MmTemplateRun(
      at: '10-30 13:55',
      category: '전술 로비',
      count: '2',
      resolutions: '2',
      method: '수동 캡처',
      check: (MmBadgeKind.warn, '1280×720 빠짐'),
    ),
    MmTemplateRun(
      at: '10-21 09:40',
      category: '인연 숫자',
      count: '50',
      resolutions: '3',
      method: '자산에서 만들기',
      check: (MmBadgeKind.ok, '캡처로 확인함'),
    ),
  ],
);

// --- MM2 · ⑥ 변경 검토 예시 ---------------------------------------------------------

const _olderBase = MmReleaseBase('v7.0.2', 'v7.0.2 · jp-1.72.0 (10-24)');
const _bases = [
  MmReleaseBase('v7.0.3', 'v7.0.3 · jp-1.72.1 (11-01)'),
  _olderBase,
];

const _changes = [
  MmChange(
    id: 'chg-reisa-group',
    level: MmChangeLevel.l3,
    state: MmChangeState.pending,
    kind: MmChangeKind.student,
    target: '레이사(매지컬)',
    subject: '폼 묶음',
    field: '폼 묶음',
    before: '없음',
    after: 'group_reisa',
    source: _students,
    portraitAsset: 'assets/student_portraits/10112.png',
    noteLine: '레이사(매지컬)은 레이사와 같은 폼 묶음 (인연 · 선물 선호 공유)',
    facts: [
      MmFact('전', value: '묶음 없음 (신규 학생)'),
      MmFact(
        '후',
        value: 'group_reisa',
        mono: true,
        note: '· 레이사와 같은 묶음',
        source: _students,
      ),
      MmFact('함께 바뀌는 것', value: '인연 공유 · 선물 선호 공유'),
      MmFact('영향', value: '계획에서 두 폼의 인연 목표가 하나로 합쳐짐'),
    ],
    related: [
      MmFact(
        '학생 추가',
        value: 'student_10112',
        mono: true,
        badge: (MmBadgeKind.ok, 'L2 승인'),
      ),
      MmFact('스탯 4', value: 'Lv.90 표', badge: (MmBadgeKind.ok, 'L1')),
      MmFact('선물 선호', value: '레이사와 공유', badge: (MmBadgeKind.ok, 'L2 승인')),
      MmFact('KR 출시', value: '미출시 (수동)', badge: (MmBadgeKind.ok, 'L2 승인')),
    ],
  ),
  MmChange(
    id: 'chg-gift-4410',
    level: MmChangeLevel.l3,
    state: MmChangeState.pending,
    kind: MmChangeKind.gift,
    target: 'item_gift_4410',
    targetMono: true,
    subject: '공통 선물에서 삭제',
    field: '공통 선물',
    before: '공통 +20',
    after: '삭제',
    deleted: true,
    source: _gifts,
    iconMissing: true,
    noteLine: '공통 선물에서 item_gift_4410 빠짐',
    facts: [
      MmFact('전', value: '공통 선물 · 친화도 +20'),
      MmFact('후', value: '공통 선물 목록에 없음', source: _gifts),
      MmFact('영향', value: '선물 리스트 · 인연 계산에서 이 선물이 빠짐'),
    ],
  ),
  MmChange(
    id: 'chg-noa-kr',
    level: MmChangeLevel.l3,
    state: MmChangeState.approved,
    kind: MmChangeKind.student,
    target: '노아(파자마)',
    subject: 'KR 출시',
    field: 'KR 출시',
    before: '출시',
    after: '미출시',
    reason: 'KR 공지 기준 — 아직 출시 전',
    source: _manual,
    portraitAsset: 'assets/student_portraits/10113.png',
    noteLine: '노아(파자마) KR 출시 표시를 미출시로 바로잡음',
  ),
  MmChange(
    id: 'chg-mari-supplement',
    level: MmChangeLevel.l3,
    state: MmChangeState.approved,
    kind: MmChangeKind.student,
    target: '마리(아이돌)',
    subject: '그림 출처',
    field: '그림 출처',
    before: 'KR 설치본',
    after: 'JP 보충 팩',
    reason: 'KR 카탈로그에 없음 · 보충 팩으로',
    source: _students,
    portraitAsset: 'assets/student_portraits/10087.png',
    noteLine: '마리(아이돌) 초상 · 엘레프를 JP 보충 팩으로 받음',
  ),
  MmChange(
    id: 'chg-add-reisa',
    level: MmChangeLevel.l2,
    state: MmChangeState.approved,
    kind: MmChangeKind.student,
    target: '레이사(매지컬)',
    subject: '학생 추가',
    field: '학생',
    before: '없음',
    after: 'student_10112',
    source: _students,
    portraitAsset: 'assets/student_portraits/10112.png',
    noteLine: '새 학생 — 레이사(매지컬)',
  ),
  MmChange(
    id: 'chg-add-noa',
    level: MmChangeLevel.l2,
    state: MmChangeState.approved,
    kind: MmChangeKind.student,
    target: '노아(파자마)',
    subject: '학생 추가',
    field: '학생',
    before: '없음',
    after: 'student_10113',
    source: _students,
    portraitAsset: 'assets/student_portraits/10113.png',
    noteLine: '새 학생 — 노아(파자마)',
  ),
  MmChange(
    id: 'chg-name-weapon-1',
    level: MmChangeLevel.l2,
    state: MmChangeState.pending,
    kind: MmChangeKind.name,
    target: 'item_weapon_part_1',
    targetMono: true,
    subject: '한글명',
    field: '한글명',
    before: 'Weapon Parts (T1)',
    after: '무기 부품 (T1)',
    source: _manual,
    noteLine: '아이템 한글명 — 무기 부품 (T1)',
  ),
  MmChange(
    id: 'chg-stat-reisa-atk',
    level: MmChangeLevel.l1,
    state: MmChangeState.pending,
    kind: MmChangeKind.stat,
    target: '레이사(매지컬)',
    subject: 'Lv.90',
    field: '공격력',
    before: '5,812',
    after: '5,904',
    source: _students,
    portraitAsset: 'assets/student_portraits/10112.png',
    noteLine: '학생 스탯 갱신 — 레이사(매지컬)',
  ),
  MmChange(
    id: 'chg-stat-reisa-hp',
    level: MmChangeLevel.l1,
    state: MmChangeState.pending,
    kind: MmChangeKind.stat,
    target: '레이사(매지컬)',
    subject: 'Lv.90',
    field: '최대 HP',
    before: '41,220',
    after: '42,018',
    source: _students,
    portraitAsset: 'assets/student_portraits/10112.png',
    noteLine: '학생 스탯 갱신 — 레이사(매지컬)',
  ),
  MmChange(
    id: 'chg-stat-hoshino-def',
    level: MmChangeLevel.l1,
    state: MmChangeState.pending,
    kind: MmChangeKind.stat,
    target: '호시노(무장)',
    subject: 'Lv.90',
    field: '방어력',
    before: '1,104',
    after: '1,120',
    source: _students,
    noteLine: '학생 스탯 갱신 — 호시노(무장)',
  ),
  MmChange(
    id: 'chg-favor-5107',
    level: MmChangeLevel.l1,
    state: MmChangeState.pending,
    kind: MmChangeKind.gift,
    target: 'item_gift_5107',
    targetMono: true,
    subject: '친화도',
    field: '친화도',
    before: '+40',
    after: '+60',
    source: _gifts,
    iconMissing: true,
    noteLine: '선물 친화도 갱신 1건',
  ),
  MmChange(
    id: 'chg-cost-credit',
    level: MmChangeLevel.l1,
    state: MmChangeState.approved,
    kind: MmChangeKind.currency,
    target: 'credit',
    targetMono: true,
    subject: '장비 T10 비용',
    field: '장비 T10 비용',
    before: '2,400,000',
    after: '2,200,000',
    reason: '일괄',
    source: MmGeneratedSource('growth_cost'),
    noteLine: '성장 비용 갱신 — 장비 T10 크레딧',
  ),
  MmChange(
    id: 'chg-cost-nebra',
    level: MmChangeLevel.l1,
    state: MmChangeState.approved,
    kind: MmChangeKind.currency,
    target: 'item_ooparts_nebra_4',
    targetMono: true,
    subject: '전용무기 Lv.40 비용',
    field: '전용무기 Lv.40 비용',
    before: '24',
    after: '20',
    reason: '일괄',
    source: MmGeneratedSource('growth_cost'),
    noteLine: '성장 비용 갱신 — 전용무기 오파츠',
  ),
];

/// 더 오래된 기준 배포(v7.0.2)에서만 보이는 변경.
const _olderChanges = [
  MmChange(
    id: 'chg-stat-noa-def',
    level: MmChangeLevel.l1,
    state: MmChangeState.approved,
    kind: MmChangeKind.stat,
    target: '노아',
    subject: 'Lv.90',
    field: '방어력',
    before: '1,020',
    after: '1,036',
    reason: '일괄',
    source: _students,
    noteLine: '학생 스탯 갱신 — 노아',
  ),
  MmChange(
    id: 'chg-name-pyroxene',
    level: MmChangeLevel.l2,
    state: MmChangeState.approved,
    kind: MmChangeKind.name,
    target: 'item_pyroxene',
    targetMono: true,
    subject: '한글명',
    field: '한글명',
    before: 'Pyroxene',
    after: '청휘석',
    source: _manual,
    noteLine: '아이템 한글명 — 청휘석',
  ),
];

// --- MM2 · ⑦ 출처 예시 -------------------------------------------------------------

const _kindRows = [
  MmKindRow(
    kind: 'students',
    locked: 'jp-1.73.0',
    latest: 'jp-1.74.0',
    items: '212 → 214',
    state: (MmBadgeKind.ok, '검증 통과'),
  ),
  MmKindRow(
    kind: 'items',
    locked: 'jp-1.73.0',
    latest: 'jp-1.74.0',
    items: '1,096 → 1,107',
    state: (MmBadgeKind.ok, '검증 통과'),
  ),
  MmKindRow(
    kind: 'gifts',
    locked: 'jp-1.73.0',
    latest: 'jp-1.74.0',
    items: '64',
    state: (MmBadgeKind.ok, '검증 통과'),
  ),
  MmKindRow(
    kind: 'growth_cost',
    locked: 'jp-1.73.0',
    latest: 'jp-1.74.0',
    items: '9 표',
    state: (MmBadgeKind.ok, '검증 통과'),
  ),
  MmKindRow(
    kind: 'equipment',
    locked: 'jp-1.73.0',
    latest: 'jp-1.74.0',
    items: '412',
    state: (MmBadgeKind.ok, '검증 통과'),
  ),
  MmKindRow(
    kind: 'catalog',
    locked: 'r412',
    latest: 'r418',
    items: '3,398 → 3,412',
    state: (MmBadgeKind.ok, '검증 통과'),
  ),
  MmKindRow(
    kind: 'aliases',
    locked: 'v7-local',
    latest: 'v7-local',
    items: '412',
    state: (MmBadgeKind.manual, '앱 쪽 수동'),
  ),
  MmKindRow(
    kind: 'kr_manual',
    locked: 'v7-local',
    latest: 'v7-local',
    items: '38',
    state: (MmBadgeKind.warn, '갱신 필요 3'),
  ),
];

const _sourceChecks = [
  MmFact('스키마 · kind 7', badge: (MmBadgeKind.ok, '통과')),
  MmFact('참조 무결성 · 학생 → 아이템 · 선물 → 아이템', badge: (MmBadgeKind.ok, '통과')),
  MmFact('중복 id', badge: (MmBadgeKind.ok, '0')),
  MmFact('값은 있는데 출처 기록 없음', badge: (MmBadgeKind.ok, '0 필드')),
  MmFact('한글명 없음', badge: (MmBadgeKind.warn, '8 · ③에서 채움')),
];

const _generatedBlocked = [
  MmFact(
    '학생 메타데이터 생성본',
    value: 'students.generated.json',
    mono: true,
    badge: (MmBadgeKind.blocked, '재생성과 다름 · 필드 2'),
  ),
  MmFact(
    '다른 필드',
    value: '레이사(매지컬).bond_group · 노아(파자마).kr_release',
    mono: true,
  ),
  MmFact('원인', value: '생성본을 만든 뒤 수동 값 2개가 바뀜'),
];

const _generatedReady = [
  MmFact(
    '학생 메타데이터 생성본',
    value: 'students.generated.json',
    mono: true,
    badge: (MmBadgeKind.ok, '재생성과 같음'),
  ),
  MmFact('다시 만든 때', value: '11-03 22:36'),
];

// --- MM2 · ⑧ 업데이트 예시 ---------------------------------------------------------

/// 단계 하나의 두 모습(끝난 뒤 · 끝나기 전).
class _StepSpec {
  const _StepSpec({
    required this.title,
    required this.doneWhen,
    required this.doneOutput,
    required this.waitingWhen,
    this.waitingOutput,
    this.hash,
    this.log = const [],
    this.facts = const [],
  });

  final String title;
  final String doneWhen;
  final String doneOutput;
  final String waitingWhen;
  final String? waitingOutput;
  final String? hash;
  final List<MmLogLine> log;
  final List<MmFact> facts;

  MmUpdateStep at(int number, int done) {
    final state = number <= done
        ? MmStepState.done
        : number == done + 1
        ? MmStepState.current
        : MmStepState.locked;
    final finished = state == MmStepState.done;
    return MmUpdateStep(
      number: number,
      title: title,
      state: state,
      when: finished ? doneWhen : waitingWhen,
      output: finished ? doneOutput : waitingOutput,
      hash: finished ? hash : null,
      log: finished ? log : [MmLogLine('—', '아직 실행하지 않았습니다')],
      facts: facts,
    );
  }
}

/// 단계 번호 표기(①~⑨, 그 밖은 숫자).
String _mockCircled(int number) =>
    number >= 1 && number <= 9 ? '①②③④⑤⑥⑦⑧⑨'[number - 1] : '$number';

const _steps = [
  _StepSpec(
    title: '새 버전 등록',
    doneWhen: 'JP 1.74.0 · 11-03 18:55',
    doneOutput: 'jp-1.74.0 등록',
    waitingWhen: '설치본 버전 확인 뒤 등록',
    log: [
      MmLogLine('18:55:02', '설치본 버전 확인 · JP 1.74.0'),
      MmLogLine('18:55:04', 'jp-1.74.0 등록', tag: (MmBadgeKind.ok, '완료')),
    ],
  ),
  _StepSpec(
    title: '추출',
    doneWhen: 'JP 설치본 · 11-03 19:02 → 19:20 · 18분',
    doneOutput: '추출 2,604 파일 · 키 사용 (값 기록 안 함)',
    waitingWhen: '등록 뒤에 켜짐',
    hash: 'sha256 7c1e…a04f',
    log: [
      MmLogLine('19:02:11', '추출 시작 · JP 설치본 · 클라이언트 1.74.0'),
      MmLogLine('19:02:12', '키 확인 · 값은 기록하지 않음', tag: (MmBadgeKind.ok, '설정됨')),
      MmLogLine(
        '19:20:47',
        '파일 2,604 · 산출물 해시 sha256 7c1e…a04f',
        tag: (MmBadgeKind.ok, '완료'),
      ),
    ],
  ),
  _StepSpec(
    title: '저장소 적재',
    doneWhen: '11-03 19:22',
    doneOutput: 'kind 7 · 새 항목 13 · 바뀐 항목 52',
    waitingWhen: '추출 뒤에 켜짐',
    hash: 'sha256 91c3…d05a',
    log: [
      MmLogLine('19:22:05', '저장소 적재 · kind 7', tag: (MmBadgeKind.ok, '검증 통과')),
    ],
  ),
  _StepSpec(
    title: '차이 검토',
    doneWhen: '66건 계산 · 승인은 ⑥ 변경 검토에서',
    doneOutput: '66건 · 승인 64 · 대기 2',
    waitingWhen: '적재 뒤에 켜짐',
    log: [
      MmLogLine('19:24:30', '차이 계산 · 66건 (L1 47 · L2 15 · L3 4)'),
      MmLogLine(
        '21:12:40',
        'L3 승인 대기 2 · 잠금 갱신은 할 수 있음',
        tag: (MmBadgeKind.warn, '경고'),
      ),
    ],
  ),
  _StepSpec(
    title: '잠금 갱신',
    doneWhen: '11-03 22:31 (미리보기)',
    doneOutput: 'ba-data.lock · jp-1.73.0 → jp-1.74.0',
    waitingWhen: '고정 버전을 jp-1.74.0으로 · 되돌릴 수 있음',
    waitingOutput: 'ba-data.lock · jp-1.73.0 → jp-1.74.0',
    hash: 'sha256 e2c4…19ab',
    log: [
      MmLogLine(
        '22:31:10',
        '잠금 갱신 · jp-1.74.0-91c3d05a',
        tag: (MmBadgeKind.ok, '완료'),
      ),
    ],
    facts: [
      MmFact(
        '잠금 갱신 미리보기',
        diffFrom: 'jp-1.73.0-e2baf70e',
        diffTo: 'jp-1.74.0-91c3d05a',
        mono: true,
      ),
      MmFact(
        '함께 바뀌는 것',
        value: '카탈로그 r412 → r418 · 계산 데이터 calc-jp-1.74.0 · 앱 데이터 버전',
      ),
      MmFact('되돌리기', value: '지난 잠금 3개 보관 · 한 번에 되돌림'),
    ],
  ),
  _StepSpec(
    title: '앱 데이터 동기화',
    doneWhen: '11-03 22:34 (미리보기)',
    doneOutput: '생성물 12 · 학생 메타데이터 다시 만듦',
    waitingWhen: '잠금 갱신 뒤에 켜짐',
    hash: 'sha256 4d0a…7c3e',
    log: [
      MmLogLine('22:34:02', '앱 데이터 동기화 · 생성물 12', tag: (MmBadgeKind.ok, '완료')),
    ],
  ),
  _StepSpec(
    title: '배포 스냅샷',
    doneWhen: '11-03 22:38 (미리보기)',
    doneOutput: 'snap-jp-1.74.0-01',
    waitingWhen: '동기화 뒤에 켜짐',
    hash: 'sha256 b04d…7e93',
    log: [
      MmLogLine(
        '22:38:20',
        '배포 스냅샷 · snap-jp-1.74.0-01',
        tag: (MmBadgeKind.ok, '완료'),
      ),
    ],
  ),
];

const _updateHistory = [
  MmUpdateRun(
    version: 'jp-1.73.0-e2baf70e',
    game: 'JP 1.73.0',
    period: '11-02 20:10 → 11-02 21:02',
    steps: '7 / 7',
    release: (MmBadgeKind.ok, '배포 안 함'),
  ),
  MmUpdateRun(
    version: 'jp-1.72.1-0c4a7e19',
    game: 'JP 1.72.1',
    period: '10-20 19:40 → 10-20 20:31',
    steps: '7 / 7',
    release: (MmBadgeKind.ok, 'v7.0.3'),
  ),
];

// --- MM2 · ⑨ 배포 예시(이름 · 크기 · 해시는 꾸민 예시 — 실제 배포물 아님) ---------------------

const _snapshotFacts = [
  MmFact(
    '데이터 스냅샷',
    value: 'snap-jp-1.74.0-01',
    mono: true,
    source: MmGeneratedSource(),
  ),
  MmFact('데이터 버전 (잠금)', value: 'jp-1.74.0-91c3d05a', mono: true),
  MmFact(
    '카탈로그',
    value: 'r418',
    mono: true,
    source: MmStoreSource('catalog', 'jp-1.74.0'),
  ),
  MmFact(
    '계산 데이터',
    value: 'calc-jp-1.74.0',
    mono: true,
    source: MmGeneratedSource(),
  ),
  MmFact('담긴 것', value: '학생 214 · 아이템 1,107 · 선물 64 · 별명 412 · KR 수동 값 38'),
  MmFact(
    '데이터 ZIP에 없는 것',
    value: '게임 그림 (JP 보충 팩만 따로) · 게임 원본 번들 · 복호화 키',
    badge: (MmBadgeKind.ok, '0'),
  ),
];

const _firstRunFacts = [
  MmFact(
    '첫 실행 추출 명세',
    value: 'first-run-extract.json',
    mono: true,
    source: MmGeneratedSource(),
  ),
  MmFact('그림 수', value: '3,412', note: '· KR 설치본 3,405 + JP 보충 팩 7'),
  MmFact('추출 크기', value: '186.4 MB', note: '· 사용자 PC 기준'),
  MmFact(
    'JP 보충 팩',
    value: 'jp-supplement-jp-1.74.0.zip',
    mono: true,
    note: '· KR 미출시 3명 · 그림 7 · 첫 실행 때 GitHub에서 받음',
    badge: (MmBadgeKind.ok, '정상'),
  ),
  MmFact('추출 대상', value: 'Steam (KR) 설치본 · 키 없이 읽는 파일만 · JP에만 있는 그림은 보충 팩'),
];

const _releaseHistory = [
  MmReleaseRecord(
    version: 'v7.0.3',
    data: 'jp-1.72.1-0c4a7e19',
    at: '11-01 10:20',
    check: (MmBadgeKind.ok, '막힘 0 · 경고 0'),
    acknowledged: '0',
  ),
  MmReleaseRecord(
    version: 'v7.0.2',
    data: 'jp-1.72.0-4be1f2a7',
    at: '10-24 23:05',
    check: (MmBadgeKind.ok, '막힘 0 · 경고 1'),
    acknowledged: '1',
  ),
  MmReleaseRecord(
    version: 'v7.0.1',
    data: 'jp-1.71.2-9d07c3e2',
    at: '10-18 21:40',
    check: (MmBadgeKind.ok, '막힘 0 · 경고 3'),
    acknowledged: '3',
  ),
];

const _bundles = [
  MmBundleCheck(
    id: 'font-notice',
    label: '글꼴 공지 · Pretendard · 경기천년제목',
    state: (MmBadgeKind.ok, '정상'),
    checked: true,
  ),
  MmBundleCheck(
    id: 'license',
    label: '라이선스 파일',
    state: (MmBadgeKind.ok, '정상'),
    checked: true,
  ),
  MmBundleCheck(
    id: 'artifact-scan',
    label: '산출물 검사 · 키 · 게임 원본 · 계정 정보 · 사용자 이름 경로 0',
    state: (MmBadgeKind.ok, '정상'),
    checked: true,
  ),
  MmBundleCheck(
    id: 'update-list',
    label: '업데이트 목록의 latest-app · latest-data',
    state: (MmBadgeKind.ok, '정상'),
    checked: true,
  ),
];

const _notBuilt = (MmBadgeKind.unknown, '만들기 전');
const _builtState = (MmBadgeKind.ok, '만듦');

const _plannedArtifacts = [
  MmArtifact(
    label: '앱 ZIP',
    name: 'BAPlanner-example-7.0.4-win-x64.zip',
    size: '—',
    hash: '—',
    state: _notBuilt,
  ),
  MmArtifact(
    label: '데이터 ZIP',
    name: 'BAPlanner-example-data-jp-1.74.0.zip',
    size: '—',
    hash: '—',
    state: _notBuilt,
  ),
  MmArtifact(
    label: 'JP 보충 팩',
    name: 'BAPlanner-example-jp-supplement-jp-1.74.0.zip',
    size: '—',
    hash: '—',
    state: _notBuilt,
  ),
  MmArtifact(
    label: '업데이트 목록',
    name: 'latest.json',
    size: '—',
    hash: '—',
    state: _notBuilt,
  ),
];

const _builtArtifacts = [
  MmArtifact(
    label: '앱 ZIP',
    name: 'BAPlanner-example-7.0.4-win-x64.zip',
    size: '84.2 MB',
    hash: 'sha256 3f9a…c21e',
    state: _builtState,
  ),
  MmArtifact(
    label: '데이터 ZIP',
    name: 'BAPlanner-example-data-jp-1.74.0.zip',
    size: '12.7 MB',
    hash: 'sha256 b04d…7e93',
    state: _builtState,
  ),
  MmArtifact(
    label: 'JP 보충 팩',
    name: 'BAPlanner-example-jp-supplement-jp-1.74.0.zip',
    size: '2.4 MB',
    hash: 'sha256 9e27…41bd',
    state: _builtState,
  ),
  MmArtifact(
    label: '업데이트 목록',
    name: 'latest.json',
    size: '2 KB',
    hash: 'sha256 51ce…0a88',
    state: _builtState,
  ),
];

/// MMC D1 예시 후보(학생 2 · 아이템 3). 학생은 보기 전용이고, 아이템은 ⑥ 변경 행과 id로 잇는다.
const _mockCandidateSource = MmCandidateSource(
  kind: 'exceldb-json',
  versionId: 'jp-1.74.0-mock',
  sha256: null,
  relativeRef: 'CharacterExcel.json',
);

const _mockCandidates = [
  MmCandidate(
    candidateId: 'cand.student.20099',
    kind: MmCandidateKind.student,
    level: MmCandidateLevel.l1,
    label: '예시 학생(수영복)',
    characterId: 20099,
    devName: 'CH0299',
    itemKey: null,
    category: null,
    sourceRowId: 20099,
    filled: [
      MmCandidateFact(
        id: 'school',
        label: '학교',
        value: 'Trinity',
        table: 'CharacterExcel.json',
      ),
    ],
    empty: [
      MmCandidateEmpty(
        id: 'student_id',
        label: '학생 id',
        owner: MmCandidateOwner.human,
      ),
    ],
    source: _mockCandidateSource,
  ),
  MmCandidate(
    candidateId: 'cand.student.20100',
    kind: MmCandidateKind.student,
    level: MmCandidateLevel.l2,
    label: '#20100',
    characterId: 20100,
    devName: null,
    itemKey: null,
    category: null,
    sourceRowId: 20100,
    filled: [],
    empty: [
      MmCandidateEmpty(
        id: 'dev_name',
        label: '개발 이름',
        owner: MmCandidateOwner.sourceMissing,
      ),
    ],
    source: _mockCandidateSource,
  ),
  MmCandidate(
    candidateId: 'cand.item.equipment.3',
    kind: MmCandidateKind.item,
    level: MmCandidateLevel.l2,
    label: '장비 원본 행 #3',
    characterId: null,
    devName: null,
    itemKey: null,
    category: MmCandidateCategory.equipment,
    sourceRowId: 3,
    filled: [],
    empty: [
      MmCandidateEmpty(
        id: 'key',
        label: '인벤토리 키',
        owner: MmCandidateOwner.xbPending,
      ),
    ],
    source: MmCandidateSource(
      kind: 'exceldb-json',
      versionId: 'jp-1.74.0-mock',
      sha256: null,
      relativeRef: 'EquipmentExcel.json',
    ),
  ),
  MmCandidate(
    candidateId: 'cand.item.present.5002',
    kind: MmCandidateKind.item,
    level: MmCandidateLevel.l1,
    label: '예시 선물',
    characterId: null,
    devName: null,
    itemKey: 'Item_Icon_Favor_Mock_2',
    category: MmCandidateCategory.present,
    sourceRowId: 5002,
    filled: [],
    empty: [],
    source: MmCandidateSource(
      kind: 'exceldb-json',
      versionId: 'jp-1.74.0-mock',
      sha256: null,
      relativeRef: 'ItemExcel.json',
    ),
  ),
  MmCandidate(
    candidateId: 'cand.item.tech_notes.6001',
    kind: MmCandidateKind.item,
    level: MmCandidateLevel.l1,
    label: '예시 기술 노트',
    characterId: null,
    devName: null,
    itemKey: 'Item_Icon_SkillBook_Mock_0',
    category: MmCandidateCategory.techNotes,
    sourceRowId: 6001,
    filled: [],
    empty: [],
    source: MmCandidateSource(
      kind: 'exceldb-json',
      versionId: 'jp-1.74.0-mock',
      sha256: null,
      relativeRef: 'ItemExcel.json',
    ),
  ),
];
