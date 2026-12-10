// U9 화면 안전망(1.0.1 A4 · CM 12-10 12:00): 이름을 풀지 못한 재료(`category: unresolved` · `resource_key: unresolved:…`)는
// 원문을 진짜 재료 이름처럼 그리지 않고 `이름 없는 재료 (<원문>)`으로 보인다. 풀린 재료와 옛 응답(카테고리 없음)은 그대로다.
import 'package:ba_planner_v7/ui/models/growth_calculator_adapter.dart';
import 'package:ba_planner_v7/ui/models/plan_flow_draft.dart';
import 'package:ba_planner_v7/ui/models/resource_label.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('unresolved materials get the 이름 없는 재료 label with the raw text', () {
    expect(
      resourceLabel(
        category: 'unresolved',
        resourceKey: 'unresolved:redwinter note T5',
        displayName: 'redwinter note T5',
      ),
      '이름 없는 재료 (redwinter note T5)',
    );
    // 키만 보고도 안다.
    expect(
      resourceLabel(
        resourceKey: 'unresolved:redwinter note T5',
        displayName: 'redwinter note T5',
      ),
      '이름 없는 재료 (redwinter note T5)',
    );
    // 이름이 비면 키의 원문을 쓴다. 두 번 거쳐도 겹치지 않는다.
    expect(
      resourceLabel(
        category: 'unresolved',
        resourceKey: 'unresolved:x',
        displayName: ' ',
      ),
      '이름 없는 재료 (x)',
    );
    expect(
      resourceLabel(category: 'unresolved', displayName: '이름 없는 재료 (x)'),
      '이름 없는 재료 (x)',
    );
  });

  test('resolved materials and old payloads keep their names', () {
    expect(
      resourceLabel(
        category: 'skill_book',
        resourceKey: 'item:1',
        displayName: '기술 노트',
      ),
      '기술 노트',
    );
    expect(resourceLabel(displayName: '기술 노트'), '기술 노트');
    expect(wireResourceLabel({'item_id': '5'}), '5');
    expect(wireResourceLabel(const {}), '알 수 없는 재화');
  });

  test('model sites: growth calculator rows and plan stage resources', () {
    final row = GrowthCalculatorResourceRow.fromWire({
      'resource_key': 'unresolved:redwinter note T5',
      'item_id': null,
      'display_name': 'redwinter note T5',
      'category': 'unresolved',
      'required': 3,
      'owned': null,
    });
    expect(row.displayName, '이름 없는 재료 (redwinter note T5)');
    expect(row.itemId, isNull);

    final phases = planFlowPhaseResources({
      'phase_results': [
        {
          'phase_id': 'p1',
          'resources': [
            {
              'resource_key': 'unresolved:redwinter note T5',
              'display_name': 'redwinter note T5',
              'category': 'unresolved',
              'required': 3,
            },
            {
              'resource_key': 'item:10',
              'item_id': '10',
              'display_name': '기술 노트',
              'category': 'skill_book',
              'required': 1,
            },
          ],
        },
      ],
    });
    expect(phases['p1']!.map((r) => r.name), [
      '이름 없는 재료 (redwinter note T5)',
      '기술 노트',
    ]);
  });
}
