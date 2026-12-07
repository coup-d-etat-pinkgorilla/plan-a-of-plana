// EV 7(MMC 2026-12-04 16:44): 관리자 권한으로 켠 게임은 스캐너가 시작에서 `target_elevated`로 거절한다. 프런트는 그
// 코드를 아는 목록에 두고(끊지 않음 · R-99), 시작 거절과 끝 사유에서 같은 한국어 안내를 보인다.
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_error_codes.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('target_elevated is a known scanner code with one Korean guidance', () {
    expect(scannerBackendErrorCodes, contains('target_elevated'));
    expect(
      PlanningProtocolClient.knownErrorCodes('scanner.session.start'),
      contains('target_elevated'),
    );
    expect(scannerTargetElevatedText, contains('관리자 권한'));
    expect(scanEndCodeText('target_elevated'), scannerTargetElevatedText);
  });

  test('a start rejected for an elevated game shows the guidance', () {
    final elevated = BackendRemoteException(
      code: 'target_elevated',
      message: 'target runs elevated',
      retryable: false,
    );
    expect(scanStartErrorText(elevated), scannerTargetElevatedText);
    final other = BackendRemoteException(
      code: 'target_not_found',
      message: 'gone',
      retryable: false,
    );
    expect(scanStartErrorText(other), startsWith('Could not start scan: '));
  });
}
