// 1.0.1 I-C1(EV K3 · CM 12:00 A4): 아이템 검토 판 적용 안내 글이 일괄 승인 단추를 먼저 말한다.
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('적용 안내 글은 확인 필요가 흔하다는 것과 일괄 승인 단추를 말한다', () {
    expect(scanItemApplyNoteText, contains("대부분 '확인 필요'로 나옵니다"));
    expect(scanItemApplyNoteText, contains('왼쪽 단추로 한 번에 승인'));
    expect(scanItemApplyNoteText, contains('이전 값으로 둡니다'));
  });
}
