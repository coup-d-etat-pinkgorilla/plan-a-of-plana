// EV 12-06 16:56 1-4 · 1-5(CF 문구안): 스캔 시작 거절 줄에 할 일 한 마디를 붙인다.
// - 1-4 관리자 권한: 늘 관리자로 켜지는 PC(속성 → 호환성 · 관리자로 켠 런처)도 풀 수 있게 한 문장을 더한다.
// - 1-5 시간 초과 · 끊김: 사유 뒤에 할 일을 붙인다. 인식 준비 사유(시작 줄 상세)는 그대로다.
import 'dart:async';

import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_error_codes.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('관리자 권한 안내는 호환성 설정과 런처까지 말한다', () {
    expect(scannerTargetElevatedText, contains('호환성'));
    expect(scannerTargetElevatedText, contains('런처'));
    expect(scanEndCodeText('target_elevated'), scannerTargetElevatedText);
    expect(
      scanStartRefusalText(
        BackendRemoteException(code: 'target_elevated', message: 'x'),
      ),
      '스캔을 시작하지 못했습니다 — $scannerTargetElevatedText',
    );
  });

  test('시간 초과 거절은 잠시 뒤 다시 누르라고 한다', () {
    expect(
      scanStartRefusalText(TimeoutException('start')),
      '스캔을 시작하지 못했습니다 — 응답이 시간 안에 오지 않았습니다. $scanStartTimeoutHint',
    );
  });

  test('끊김 거절은 다시 연결하라고 한다', () {
    expect(
      scanStartRefusalText(BackendDisconnectedException('gone')),
      '스캔을 시작하지 못했습니다 — 계산 엔진 연결이 끊겼습니다. $scanStartDisconnectedHint',
    );
  });

  test('인식 준비 사유와 그 밖의 거절은 그대로', () {
    expect(scanReadinessFailureText(TimeoutException('ready')), '응답이 시간 안에 오지 않았습니다');
    expect(
      scanReadinessFailureText(BackendDisconnectedException('gone')),
      '계산 엔진 연결이 끊겼습니다',
    );
    expect(
      scanStartRefusalText(
        BackendRemoteException(code: 'target_not_found', message: 'secret'),
      ),
      '스캔을 시작하지 못했습니다 — 게임 창을 찾지 못했습니다',
    );
    expect(
      scanStartRefusalText(const FormatException('x')),
      '스캔을 시작하지 못했습니다 — 응답 꼴이 맞지 않습니다',
    );
  });
}
