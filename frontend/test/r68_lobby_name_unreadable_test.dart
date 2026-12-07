// ⑬ AW-43(감사 11-29 · CM 19:05): 기본 설치에는 상대 이름 판독 자료가 없어 로비 스캔의 이름 칸이 늘 빈다 — 이때는 '다시
// 스캔'이 아니라 다시 스캔해도 같다는 것과 기록 작성에서 직접 적는 길을 안내한다. 순위 · 검토 사정은 예전 문구 그대로다.
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/tactical_lobby_scanner_service.dart';
import 'package:ba_planner_v7/ui/tactical/tactical_lobby_view.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tactical_lobby_fe9c_fixture.dart';

ScannerCandidate _candidate(Map<String, dynamic> payload) => ScannerCandidate(
  id: 'lobby-candidate-r68',
  sessionId: 'r68-session-1',
  generation: 1,
  revision: 1,
  kind: ScannerKind.tacticalLobby,
  payload: payload,
  evidence: const [],
  reviewRequired: false,
  approved: false,
  audit: const [],
);

TacticalLobbyScanCandidate _decode(Map<String, dynamic> payload) =>
    TacticalLobbyScanCandidate.fromScannerCandidate(_candidate(payload));

void main() {
  test('이름 칸이 빈 로비 결과(기본 설치)는 다시 스캔이 아니라 사실대로 안내한다', () {
    final blank = _decode(
      fe9cLobbyPayload(
        reviewStatus: 'review_required',
        rows: [
          for (final row in fe9cLobbyRows)
            (
              name: '',
              rank: row.rank,
              first: row.first,
              sp1: row.sp1,
              sp2: row.sp2,
            ),
        ],
      ),
    );
    expect(
      tacticalLobbyCandidateBlocker(blank),
      tacticalLobbyNameUnreadableText,
    );
    expect(tacticalLobbyNameUnreadableText, contains('다시 스캔해도 같습니다'));
    expect(tacticalLobbyNameUnreadableText, isNot(contains('다시 스캔해 주십시오')));
    expect(tacticalLobbyNameUnreadableText, contains('기록 작성'));
  });

  test('스캔 전 안내(빈 카드 · 시작 단추)도 기본 설치는 저장되지 않는다고 말한다(⑭)', () {
    for (final text in [tacticalLobbyEmptyText, tacticalLobbyHint]) {
      expect(text, contains('기본 설치에는 상대 이름 판독 자료가 없어'));
      expect(text, contains('저장되지 않습니다'));
      expect(text, isNot(contains('읽어 저장합니다')));
    }
    expect(tacticalLobbyEmptyText, contains('기록 작성'));
    expect(tacticalLobbyHint, contains('공개 슬롯(1번 · SP1 · SP2)'));
  });

  test('한 명만 이름이 비어도 같은 안내 · 이름이 다 있으면 예전 규칙 그대로', () {
    final one = _decode(
      fe9cLobbyPayload(
        rows: [
          fe9cLobbyRows[0],
          (name: ' ', rank: 31, first: 'aru', sp1: 'hibiki', sp2: 'ako'),
          fe9cLobbyRows[2],
        ],
      ),
    );
    expect(tacticalLobbyCandidateBlocker(one), tacticalLobbyNameUnreadableText);
    expect(tacticalLobbyCandidateBlocker(_decode(fe9cLobbyPayload())), isNull);
    expect(
      tacticalLobbyCandidateBlocker(
        _decode(fe9cLobbyPayload(reviewStatus: 'review_required')),
      ),
      tacticalLobbyReviewText,
    );
    expect(
      tacticalLobbyCandidateBlocker(
        _decode(fe9cLobbyPayload(currentRank: null)),
      ),
      tacticalLobbyReviewText,
    );
  });
}
