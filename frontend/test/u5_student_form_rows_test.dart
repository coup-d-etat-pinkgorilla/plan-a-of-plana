// ㉕-c U5(CM 12-08 01:50 · MMC 12-07 19:08 ④ (나)): 호시노(무장)의 둘째 꼴 저장 행 `hoshino_battle#2`는 학생 목록 ·
// 세는 글에서 기본 학생과 한 명이다. 저장 자료는 그대로 두 행이다.
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/statistics/statistics_growth_projection.dart';
import 'package:ba_planner_v7/statistics/statistics_projection.dart';
import 'package:ba_planner_v7/ui/models/student_form_rows.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

RepositoryState _state() => RepositoryState.fromWire({
  'profile_id': '0123456789abcdef01234567',
  'revision': 4,
  'students': [
    for (final id in ['hoshino_battle', 'hoshino_battle#2', 'aru'])
      {
        'version': 1,
        'student_id': id,
        'values': {'level': 70, 'student_star': 3},
      },
  ],
  'inventory': {'version': 1, 'entries': <Object?>[]},
  'goals': {'version': 1, 'goals': <Object?>[]},
});

void main() {
  group('둘째 꼴 행 규칙', () {
    test('기본 id · 둘째 꼴 판정', () {
      expect(studentBaseId('hoshino_battle#2'), 'hoshino_battle');
      expect(studentBaseId('aru'), 'aru');
      expect(isStudentFormRow('hoshino_battle#2'), isTrue);
      expect(isStudentFormRow('aru'), isFalse);
      expect(isStudentFormRow('#2'), isFalse);
    });

    test('기본 행과 함께인 둘째 꼴만 세지 않는다', () {
      expect(studentRowCount(['hoshino_battle', 'hoshino_battle#2', 'aru']), 2);
      // 기본 행이 없으면 숨기지 않는다 · 미식별(`unknown`)은 행마다 센다.
      expect(studentRowCount(['hoshino_battle#2']), 1);
      expect(studentRowCount(['unknown', 'unknown']), 2);
    });

    test('둘째 꼴 행 이름', () {
      String? name(String id) => id == 'hoshino_battle' ? '호시노(무장)' : null;
      expect(studentFormRowName('hoshino_battle#2', name), '호시노(무장) · 둘째 꼴');
      expect(studentFormRowName('hoshino_battle', name), isNull);
      expect(studentFormRowName('nobody#2', name), isNull);
    });
  });

  group('저장 자료는 그대로 · 보이는 목록은 한 명', () {
    test('RepositoryState: students 3행 · shownStudents 2명', () {
      final state = _state();
      expect(state.students.map((s) => s.studentId), [
        'hoshino_battle',
        'hoshino_battle#2',
        'aru',
      ]);
      expect(state.shownStudents.map((s) => s.studentId), [
        'hoshino_battle',
        'aru',
      ]);
    });

    test('통계: 확정 수 · 카탈로그에 없는 학생에 둘째 꼴이 들지 않는다', () {
      final catalog = [
        StudentCatalogEntry.fallback('hoshino_battle'),
        StudentCatalogEntry.fallback('aru'),
      ];
      final statistics = buildStudentStatistics(catalog, _state());
      expect(statistics.confirmedCount, 2);
      expect(statistics.missingCatalogIds, isEmpty);
      final growth = buildStatisticsGrowth(state: _state(), catalog: catalog)!;
      expect(growth.ownedCount, 2);
      expect(
        growth.students.map((s) => s.studentId),
        isNot(contains('hoshino_battle#2')),
      );
    });
  });

  group('스캔 검토 보드 수', () {
    test('분류 버튼 수 · 학생 수는 둘째 꼴 후보를 기본 학생과 한 명으로 센다', () {
      final values = {'level': 80, 'student_star': 3};
      final entries = scanReviewEntries(
        candidates: [
          scanReviewCandidate('c-hoshino', 'hoshino_battle', values),
          scanReviewCandidate('c-hoshino-2', 'hoshino_battle#2', values),
          scanReviewCandidate('c-aru', 'aru', values),
        ],
        currentStudents: const {},
        catalog: const {},
      );
      expect(entries, hasLength(3));
      expect(scanReviewStudentCount(entries), 2);
      expect(scanReviewCounts(entries)[ScanReviewFilter.all], 2);
    });
  });
}
