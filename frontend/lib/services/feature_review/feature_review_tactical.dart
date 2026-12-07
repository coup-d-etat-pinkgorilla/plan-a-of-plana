// MD2: feature-review 검수 시나리오의 전술 v2 기록(공격 13 · 방어 10, 시즌 9 · 10 · 11, 상대 7 + 상대 모름).
//
// 검수 "지금" 2026-11-02 12:00(지역 시각) 기준으로 세 화면이 세는 "최근 30일" 안팎을 섞는다.
// - 공개 시그니처(1번 | SP1 | SP2, `visible_lobby` · `lobby_scan`): 트리니티 두 상대가 미카 | 나기사 | 마시로를 같이 쓴다 —
//   30일 안 공격 기록 7개라 "표본 적음"이 없고, S4 방어 유저가 둘이다. 정의실현부는 10/14 → 10/20 사이 3번 칸을 하스미 →
//   하나코(수영복)로 바꿔 "변경 의심"이 보인다. 밀레니엄 · 게헨나 · 아비도스 · 아리우스 · 백귀야행 시그니처는 1 ~ 2개(표본 적음).
// - 추천: 정의실현부 공격 기록 5개가 모두 완전 · 확인된 덱(스냅샷 5)이고 4개가 같은 공격 덱 A1이다(신뢰도 높음).
// - 자동 족보: 공격 덱 × 상대 덱 쌍마다 하나(Mock 쓰기 규칙).
// - 슬롯: 30일 안 방어 기록 7개(같은 내 방어 덱 MD1, 연패 · 재도전 포함), 30일 밖 2개(이전 덱 MD2), 시각 모름 1개.
// - 시각 정밀도 instant · date · unknown, 시도 1 ~ 3 · 모름, 모름 칸 · 빈칸이 든 덱을 섞는다.
// 학생 id는 번들 학생 목록 id다. 내 덱(공격 덱 · 내 방어 덱)은 보유 학생, 스페셜 칸은 `combat_class` special 학생만 둔다.
// 상대 이름은 실제 닉네임처럼 보이지 않게 학교 동아리 이름을 쓴다.
import '../tactical_v2_service.dart';

TacticalSlotObservation _slot(
  int position,
  String? studentId, {
  String? state,
  String source = 'manual',
}) => TacticalSlotObservation(
  position: position,
  studentId: studentId,
  state: state ?? (studentId == null ? 'unknown' : 'manual'),
  source: source,
  confidence: null,
  reviewStatus: 'confirmed',
  wildcard: false,
);

/// [strikers] 4칸 · [specials] 2칸. null = 모름 칸, `'empty'` = 확인된 빈칸. [lobby]면 1번 · SP1 · SP2 학생 칸을
/// 로비 공개 관측으로 둔다.
TacticalDeckV2 _deck(
  List<String?> strikers,
  List<String?> specials, {
  bool lobby = false,
}) {
  TacticalSlotObservation slot(int position, String? value, bool public) =>
      value == 'empty'
      ? _slot(position, null, state: 'empty')
      : public && lobby && value != null
      ? _slot(position, value, state: 'visible_lobby', source: 'lobby_scan')
      : _slot(position, value);
  return TacticalDeckV2(
    strikers: [
      for (final (index, id) in strikers.indexed) slot(index, id, index == 0),
    ],
    specials: [
      for (final (index, id) in specials.indexed) slot(index, id, true),
    ],
  );
}

/// 상대(identity id → 이름).
const featureReviewTacticalOpponents = <String, String>{
  'fr-opponent-justice': '트리니티 정의실현부',
  'fr-opponent-teaparty': '트리니티 티파티',
  'fr-opponent-cnc': '밀레니엄 C&C',
  'fr-opponent-pandemonium': '게헨나 만마전',
  'fr-opponent-foreclosure': '아비도스 대책위원회',
  'fr-opponent-squad': '아리우스 스쿼드',
  'fr-opponent-shugyobu': '백귀야행 수행부',
};

// 상대 방어 덱(공개 칸 = 로비 스캔).
final _justice = _deck(
  ['mika', 'tsurugi', 'hasumi', 'ichika'],
  ['nagisa', 'mashiro'],
  lobby: true,
);
final _justiceChanged = _deck(
  ['mika', 'tsurugi', 'hanako_swimsuit', 'ichika'],
  ['nagisa', 'mashiro'],
  lobby: true,
);
final _teaParty = _deck(
  ['mika', 'seia', null, 'koharu'],
  ['nagisa', 'mashiro'],
  lobby: true,
);
final _cnc = _deck(
  ['neru', 'asuna', 'karin_bunny_girl', 'akane'],
  ['rio', 'utaha'],
  lobby: true,
);
final _pandemonium = _deck(
  ['hina', 'iori', null, 'empty'],
  ['makoto', 'iroha'],
  lobby: true,
);
final _foreclosure = _deck(
  ['shiroko', 'nonomi', 'serika', 'hoshino'],
  ['ayane', 'shiroko_swimsuit'],
  lobby: true,
);
final _squad = _deck(
  ['saori', 'misaki', 'atsuko', null],
  ['hiyori', 'atsuko_swimsuit'],
  lobby: true,
);
final _shugyobu = _deck(
  ['wakamo', 'izuna', 'tsukuyo', 'michiru'],
  ['kaede', 'mimori_swimsuit'],
  lobby: true,
);

// 내 공격 덱(보유 학생).
final _attackA1 = _deck(
  ['hoshino', 'hina', 'kayoko', 'izuna'],
  ['ayane', 'hibiki'],
);
final _attackA2 = _deck(
  ['aris', 'kazusa', 'haruna', 'eimi'],
  ['himari', 'ako'],
);
final _attackA3 = _deck(
  ['hoshino_swimsuit', 'hina_swimsuit', 'kikyou', 'koyuki'],
  ['hanako', 'hare'],
);
final _attackPartial = _deck(['aru', 'haruna', null, null], ['ako', 'empty']);

// 내 방어 덱과 상대 공격 덱(공개 칸 없음).
final _myDefense = _deck(['hina', 'iori', 'aru', 'haruka'], ['hibiki', 'ako']);
final _myDefenseOld = _deck(
  ['hoshino', 'aris', 'kazusa', 'koyuki'],
  ['ayane', 'himari'],
);
final _cncAttack = _deck(
  ['neru', 'asuna', 'akane', 'karin_bunny_girl'],
  ['utaha', 'rio'],
);
final _squadAttack = _deck(
  ['saori', 'misaki', null, null],
  ['hiyori', 'atsuko_swimsuit'],
);
final _pandemoniumAttack = _deck(
  ['hina', 'kasumi', 'iori', null],
  ['makoto', 'iroha'],
);
final _shugyobuAttack = _deck(
  ['wakamo', 'tsukuyo', null, null],
  ['kaede', null],
);
final _foreclosureAttack = _deck(
  ['shiroko', 'nonomi', 'serika', 'hoshino'],
  ['ayane', 'shiroko_swimsuit'],
);
final _anonymousAttack = _deck(
  ['mutsuki', 'kayoko', null, null],
  ['ayane', null],
);

TacticalMatchInputV2 _match(
  String id,
  String kind,
  String? at,
  String season,
  String? opponent,
  String result,
  TacticalDeckV2 attack,
  TacticalDeckV2 defense, {
  int? attempts = 1,
  String notes = '',
}) => TacticalMatchInputV2(
  id: id,
  kind: kind,
  occurredAt: at,
  occurredPrecision: at == null
      ? 'unknown'
      : at.endsWith('T00:00:00+09:00')
      ? 'date'
      : 'instant',
  season: season,
  opponentIdentityId: opponent,
  opponentDisplayName: opponent == null
      ? null
      : featureReviewTacticalOpponents[opponent],
  result: result,
  attackDeck: attack,
  defenseDeck: defense,
  notes: notes,
  attemptCount: attempts,
);

/// 저장 순서대로의 기록(첫 저장 revision 0, 하나씩 오른다).
List<TacticalMatchInputV2> featureReviewTacticalMatches() => [
  // 공격 13(마지막 fr-match-23은 아리우스 상대).
  _match(
    'fr-match-01',
    'attack',
    '2026-10-08T21:05:00+09:00',
    '10',
    'fr-opponent-justice',
    'loss',
    _attackA2,
    _justice,
    attempts: 3,
    notes: '미카 EX에 앞줄이 무너졌습니다.',
  ),
  _match(
    'fr-match-02',
    'attack',
    '2026-10-14T20:40:00+09:00',
    '10',
    'fr-opponent-justice',
    'win',
    _attackA1,
    _justice,
    attempts: 2,
  ),
  _match(
    'fr-match-03',
    'attack',
    '2026-10-20T22:15:00+09:00',
    '10',
    'fr-opponent-justice',
    'win',
    _attackA1,
    _justiceChanged,
    notes: '3번 칸이 하나코(수영복)로 바뀌었습니다.',
  ),
  _match(
    'fr-match-04',
    'attack',
    '2026-10-26T21:30:00+09:00',
    '10',
    'fr-opponent-justice',
    'win',
    _attackA1,
    _justiceChanged,
  ),
  _match(
    'fr-match-05',
    'attack',
    '2026-11-01T20:50:00+09:00',
    '11',
    'fr-opponent-justice',
    'win',
    _attackA1,
    _justiceChanged,
  ),
  _match(
    'fr-match-06',
    'attack',
    '2026-10-22T21:10:00+09:00',
    '10',
    'fr-opponent-teaparty',
    'loss',
    _attackA3,
    _teaParty,
    attempts: 2,
  ),
  _match(
    'fr-match-07',
    'attack',
    '2026-10-29T00:00:00+09:00',
    '10',
    'fr-opponent-teaparty',
    'win',
    _attackA1,
    _teaParty,
  ),
  _match(
    'fr-match-08',
    'attack',
    '2026-10-10T19:45:00+09:00',
    '10',
    'fr-opponent-cnc',
    'loss',
    _attackA3,
    _cnc,
    attempts: 3,
  ),
  _match(
    'fr-match-09',
    'attack',
    '2026-10-24T21:20:00+09:00',
    '10',
    'fr-opponent-cnc',
    'win',
    _attackA2,
    _cnc,
    attempts: 2,
  ),
  _match(
    'fr-match-10',
    'attack',
    '2026-10-16T00:00:00+09:00',
    '10',
    'fr-opponent-pandemonium',
    'win',
    _attackPartial,
    _pandemonium,
  ),
  _match(
    'fr-match-11',
    'attack',
    '2026-09-20T22:00:00+09:00',
    '9',
    'fr-opponent-foreclosure',
    'win',
    _attackA2,
    _foreclosure,
    notes: '지난 시즌 기록입니다.',
  ),
  _match(
    'fr-match-12',
    'attack',
    null,
    '10',
    'fr-opponent-shugyobu',
    'loss',
    _attackA3,
    _shugyobu,
    attempts: null,
  ),
  _match(
    'fr-match-23',
    'attack',
    '2026-10-21T22:30:00+09:00',
    '10',
    'fr-opponent-squad',
    'loss',
    _attackA2,
    _squad,
    attempts: 2,
  ),
  // 방어 10.
  _match(
    'fr-match-13',
    'defense',
    '2026-10-12T23:10:00+09:00',
    '10',
    'fr-opponent-pandemonium',
    'win',
    _pandemoniumAttack,
    _myDefense,
  ),
  _match(
    'fr-match-14',
    'defense',
    '2026-10-18T22:40:00+09:00',
    '10',
    'fr-opponent-squad',
    'loss',
    _squadAttack,
    _myDefense,
    attempts: 2,
  ),
  _match(
    'fr-match-15',
    'defense',
    '2026-10-19T21:55:00+09:00',
    '10',
    'fr-opponent-squad',
    'win',
    _squadAttack,
    _myDefense,
    notes: '같은 상대가 다시 와서 막았습니다.',
  ),
  _match(
    'fr-match-16',
    'defense',
    '2026-10-25T20:30:00+09:00',
    '10',
    'fr-opponent-cnc',
    'loss',
    _cncAttack,
    _myDefense,
  ),
  _match(
    'fr-match-17',
    'defense',
    '2026-10-27T22:05:00+09:00',
    '10',
    'fr-opponent-cnc',
    'loss',
    _cncAttack,
    _myDefense,
    attempts: null,
  ),
  _match(
    'fr-match-18',
    'defense',
    '2026-10-31T00:00:00+09:00',
    '10',
    'fr-opponent-shugyobu',
    'win',
    _shugyobuAttack,
    _myDefense,
  ),
  _match(
    'fr-match-19',
    'defense',
    '2026-11-01T09:20:00+09:00',
    '11',
    null,
    'win',
    _anonymousAttack,
    _myDefense,
    notes: '상대 이름을 확인하지 못했습니다.',
  ),
  _match(
    'fr-match-20',
    'defense',
    '2026-09-15T21:00:00+09:00',
    '9',
    'fr-opponent-foreclosure',
    'win',
    _foreclosureAttack,
    _myDefenseOld,
  ),
  _match(
    'fr-match-21',
    'defense',
    '2026-09-28T00:00:00+09:00',
    '9',
    'fr-opponent-justice',
    'loss',
    _foreclosureAttack,
    _myDefenseOld,
  ),
  _match(
    'fr-match-22',
    'defense',
    null,
    '10',
    'fr-opponent-foreclosure',
    'win',
    _foreclosureAttack,
    _myDefense,
    attempts: 2,
  ),
];

/// 엑셀 가져오기 검수용 CSV 행(머리글 1행 + 기록 4 + 빈 행 1). Mock은 파일을 읽지 않고 이 행을 고른 `.csv`의 내용으로 쓴다.
/// 확인 필요 문자열: 기존 상대 이름 "트리니티 정의실현부"(기존 상대 제안), 상대 덱 "?", 결과 "승(2트)", 학생 이름 "수영복 하나코"
/// (Mock은 학생 이름을 읽지 않음), 새 상대 "검수 상대 C".
List<List<String>> featureReviewTacticalExcelRows() => const [
  [
    '날짜', '구분', '상대', //
    'opponent_striker_1', 'opponent_striker_2', 'opponent_striker_3',
    'opponent_striker_4', 'opponent_special_1', 'opponent_special_2',
    'own_striker_1', 'own_striker_2', 'own_striker_3', 'own_striker_4',
    'own_special_1', 'own_special_2', //
    '결과', '시도', '비고',
  ],
  [
    '2026-10-05', '공격', '트리니티 정의실현부', //
    'mika', 'tsurugi', 'hasumi', '?', 'nagisa', 'mashiro', //
    'hoshino', 'hina', 'kayoko', 'izuna', 'ayane', 'hibiki', //
    '승(2트)', '', '',
  ],
  [
    '2026-10-05', '공격', '트리니티 정의실현부', //
    'mika', 'tsurugi', '수영복 하나코', 'ichika', 'nagisa', 'mashiro', //
    'aris', 'kazusa', 'haruna', 'eimi', 'himari', 'ako', //
    '패', '1', '',
  ],
  [
    '2026-10-04', '방어', '검수 상대 C', //
    'neru', 'asuna', '', '?', 'rio', '', //
    'hina', 'iori', 'aru', 'haruka', 'hibiki', 'ako', //
    '승', '1', '상대 2번 확인 못 함',
  ],
  [
    '2026-10-03', '공격', '밀레니엄 C&C', //
    'neru', 'asuna', 'karin_bunny_girl', 'akane', 'rio', 'utaha', //
    'aris', 'kazusa', 'haruna', 'eimi', 'himari', 'ako', //
    '승', '1', '',
  ],
  ['', '', '', '', '', '', '', '', '', '', '', '', '', '', '', '', '', ''],
];
