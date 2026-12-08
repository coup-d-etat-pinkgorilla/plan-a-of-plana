// ㉕-c 안전망(CM 12-08 01:50 · UA 01:24 U1): 백엔드 성장 계산은 학생 재료(오파츠) 자료가 없어도 멈추지 않고 그 재료만
// 빼고 계산한 뒤 영어 경고를 붙인다(`backend/core/planning_calc.py` `calculate_goal_cost`). 화면은 그 원문 대신 짧은
// 한국어로 보이고 나머지 계산은 그대로 보인다. 자료가 채워져도 이 안전망은 남는다.

/// 백엔드 원문(`planning_calc.py` 914 · 916 · 957 · 959). 바뀌면 이 표도 바꾼다.
const planningOopartsMissingWarning =
    'No ooparts metadata found in student_meta.';
const planningNoStudentIdWarning =
    'No student id available for ooparts lookup.';

/// 학생 줄 표지.
const planningMaterialDataMissingLabel = '재료 자료 없음';

final _unknownCurrent = RegExp(
  r'^Unknown current (\w+): .+; growth cost may be incomplete\.$',
);
final _bondUnavailable = RegExp(r'^Bond growth cost is unavailable: .+\.$');

/// 재료(오파츠) 자료가 없어 그 재료를 빼고 계산한 경고가 있는가.
bool planningWarningsMissMaterials(Iterable<String> warnings) => warnings.any(
  (warning) => switch (warning.trim()) {
    planningOopartsMissingWarning || planningNoStudentIdWarning => true,
    _ => false,
  },
);

/// 경고 한 줄의 사용자 글. 모르는 원문은 그대로 둔다(숨기지 않는다).
String planningWarningText(String warning) {
  final text = warning.trim();
  if (text == planningOopartsMissingWarning) {
    return '$planningMaterialDataMissingLabel — 이 학생의 스킬 재료(오파츠) 자료가 아직 없어 그 재료는 빼고 계산했습니다 · '
        '나머지 재화는 그대로 계산합니다';
  }
  if (text == planningNoStudentIdWarning) {
    return '$planningMaterialDataMissingLabel — 학생을 알 수 없어 스킬 재료(오파츠)는 빼고 계산했습니다';
  }
  if (_unknownCurrent.firstMatch(text) case final match?) {
    return '지금 값을 모르는 칸(${match.group(1)})이 있어 성장 비용이 덜 셈될 수 있습니다';
  }
  if (_bondUnavailable.hasMatch(text)) {
    return '인연 성장 비용은 계산하지 못했습니다';
  }
  return warning;
}

/// 화면에 보일 경고 목록(사용자 글 · 같은 글은 한 번).
List<String> planningWarningTexts(Iterable<String> warnings) => [
  ...{for (final warning in warnings) planningWarningText(warning)},
];
