// U5(㉕-c · CM 12-08 01:50 · MMC 12-07 19:08 ④ 권장안 (나)): 두 꼴 학생(호시노(무장))의 둘째 꼴은 저장소에 따로
// 행(`hoshino_battle#2`)으로 남는다(백엔드 `student_matcher_adapter._scan_with_forms`). 저장 꼴 · 성장 내보내기
// id(10098 · 10099)는 그대로 두고, 화면만 그 행을 기본 학생에 묶어 한 학생으로 보이고 센다. 자료는 지우지 않는다.

import '../../services/repository_service.dart';

/// 둘째 꼴 행의 기본 학생 id(`hoshino_battle#2` → `hoshino_battle`). 꼴 표지가 없으면 그대로다.
String studentBaseId(String studentId) {
  final mark = studentId.indexOf('#');
  return mark > 0 ? studentId.substring(0, mark) : studentId;
}

/// `id#n` 꼴의 둘째 꼴 행인가.
bool isStudentFormRow(String studentId) => studentId.indexOf('#') > 0;

/// 화면에 보일 행: 기본 행이 함께 있는 둘째 꼴 행을 뺀다. 기본 행이 없으면 숨기지 않는다(자료를 감추지 않는다).
List<T> shownStudentRows<T>(Iterable<T> rows, String Function(T row) idOf) {
  final list = rows.toList(growable: false);
  final ids = {for (final row in list) idOf(row)};
  return [
    for (final row in list)
      if (!isStudentFormRow(idOf(row)) ||
          !ids.contains(studentBaseId(idOf(row))))
        row,
  ];
}

/// 학생 수: 기본 행이 함께 있는 둘째 꼴 행은 세지 않는다. 그 밖의 id(같은 id · 미식별 `unknown` 포함)는 행마다 센다.
int studentRowCount(Iterable<String> ids) =>
    shownStudentRows(ids, (id) => id).length;

/// 둘째 꼴 행 표시 이름: `호시노(무장) · 둘째 꼴`. 기본 학생 이름을 모르면 null.
String? studentFormRowName(String studentId, String? Function(String) nameOf) {
  if (!isStudentFormRow(studentId)) return null;
  final base = nameOf(studentBaseId(studentId));
  return base == null ? null : '$base · 둘째 꼴';
}

extension RepositoryStateShownStudents on RepositoryState {
  /// 학생 목록 · 수 글자에 쓰는 확정 학생(둘째 꼴 행 제외). 저장 · 계산에 보내는 값은 [RepositoryState.students]다.
  List<ConfirmedStudentState> get shownStudents =>
      shownStudentRows(students, (student) => student.studentId);
}
