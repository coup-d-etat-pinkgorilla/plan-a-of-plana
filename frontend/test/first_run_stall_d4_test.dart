// ㉕-d D4: 첫 실행 · 그림 준비 창의 '같은 단계를 처리하는 중 · N초'(글 규칙만 — 패널 동작은 기존 first-run 시험 · golden이 본다).
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('5초 전에는 그대로, 5초부터 같은 단계 · 초(내림)', () {
    const caption = '화면 그림을 준비하는 중';
    expect(firstRunStallAfter, const Duration(seconds: 5));
    expect(firstRunStallCaption(caption, Duration.zero), caption);
    expect(
      firstRunStallCaption(caption, const Duration(milliseconds: 4999)),
      caption,
    );
    expect(
      firstRunStallCaption(caption, const Duration(seconds: 5)),
      '화면 그림을 준비하는 중 · 같은 단계를 처리하는 중 · 5초',
    );
    expect(
      firstRunStallCaption(caption, const Duration(seconds: 59, milliseconds: 900)),
      '화면 그림을 준비하는 중 · 같은 단계를 처리하는 중 · 59초',
    );
    expect(
      firstRunStallCaption(caption, const Duration(seconds: 65)),
      '화면 그림을 준비하는 중 · 같은 단계를 처리하는 중 · 1분 5초',
    );
    expect(
      firstRunStallCaption(caption, const Duration(minutes: 60)),
      '화면 그림을 준비하는 중 · 같은 단계를 처리하는 중 · 60분',
    );
  });
}
