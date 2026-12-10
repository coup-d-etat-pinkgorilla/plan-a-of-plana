// U9 화면 안전망(1.0.1 A4 · CM 12-10 12:00 · CF 12-09 night-0109/cf-answers.md §5).
//
// 백엔드는 이름을 풀지 못한 재료를 `resource_key: "unresolved:<원문>"` · `item_id: null` · `category: "unresolved"` ·
// `display_name: <원문>`으로 보낸다(`backend/core/planning_document.py` · `plan_shortages.py`). 화면은 그 원문을 진짜 재료
// 이름처럼 그렸다(12-08 `redwinter note T5`). 이제 모델이 이름을 받는 자리에서 [resourceLabel]을 거쳐
// `이름 없는 재료 (<원문>)`으로 바꾼다 — 원문은 사용자가 알려 줄 수 있게 괄호에 남긴다. 위젯은 고치지 않는다.

/// 이름을 풀지 못한 재료 이름의 앞말.
const unresolvedResourceLabel = '이름 없는 재료';

/// wire의 [category] 또는 [resourceKey]가 이름을 풀지 못한 재료를 가리킨다. 값이 없는 것(옛 응답)은 풀린 것으로 본다.
bool isUnresolvedResource({Object? category, Object? resourceKey}) =>
    category == 'unresolved' ||
    (resourceKey is String && resourceKey.startsWith('unresolved:'));

/// 재료 표시 이름. 풀지 못한 재료면 `이름 없는 재료 (<원문>)`이고, 아니면 [displayName] 그대로다.
String resourceLabel({
  Object? category,
  Object? resourceKey,
  required String displayName,
}) {
  if (!isUnresolvedResource(category: category, resourceKey: resourceKey)) {
    return displayName;
  }
  var raw = displayName.trim();
  if (raw.startsWith('unresolved:')) raw = raw.substring('unresolved:'.length);
  if (raw.isEmpty && resourceKey is String) {
    raw = resourceKey.startsWith('unresolved:')
        ? resourceKey.substring('unresolved:'.length)
        : resourceKey;
  }
  if (raw.isEmpty || raw.startsWith(unresolvedResourceLabel)) {
    return raw.isEmpty ? unresolvedResourceLabel : raw;
  }
  return '$unresolvedResourceLabel ($raw)';
}

/// 계산 응답 재화 줄([row])의 표시 이름: `display_name` → `item_id` → [fallback] 차례로 고른 뒤 [resourceLabel]을 거친다.
String wireResourceLabel(Map<dynamic, dynamic> row, {String? fallback}) =>
    resourceLabel(
      category: row['category'],
      resourceKey: row['resource_key'],
      displayName:
          row['display_name']?.toString() ??
          row['item_id']?.toString() ??
          fallback ??
          '알 수 없는 재화',
    );
