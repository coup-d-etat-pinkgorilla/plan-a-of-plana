// SF1 ②(XB 실기 2026-11-04 01:49): 입력 전용 구간 operation · reason 설명(백엔드 실제 사용 기준, 사용자 결정 3), 일시정지
// 사유 코드 · 이유 줄 · 끝난 구간 결과 문구, 승인 직전 전경 권한 진단 줄 문구 — wire enum마다 정확히 한 문구(표 전부).
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:flutter_test/flutter_test.dart';

const _operations = {
  ScannerInputSectionOperation.keyFallback: '게임 창을 앞에 두고 키 입력을 보냅니다',
  ScannerInputSectionOperation.panelTransaction:
      '게임 창을 클릭합니다(학생 넘기기 · 상세 패널 열고 닫기 등)',
  ScannerInputSectionOperation.scroll: '게임 창 목록을 스크롤합니다',
  ScannerInputSectionOperation.drag: '게임 창 목록을 끌어서 넘깁니다',
  ScannerInputSectionOperation.captureForeground: '게임 창을 앞으로 가져와 화면을 읽습니다',
  ScannerInputSectionOperation.recovery: '스캔이 바꾼 게임 화면을 원래대로 되돌립니다',
};

const _reasons = {
  ScannerInputSectionReason.backgroundUnavailable:
      '게임 창을 뒤에 둔 채로는 할 수 없는 동작입니다',
  ScannerInputSectionReason.detailRequired: '클릭은 게임 창을 앞에 두고 보내야 합니다',
  ScannerInputSectionReason.navigationRequired: '목록을 넘기려면 게임 창을 직접 조작해야 합니다',
  ScannerInputSectionReason.recoveryRequired: '화면을 되돌리려면 게임 창을 직접 조작해야 합니다',
};

const _pauseCodes = {
  ScannerPauseReason.user: '일시정지 요청',
  ScannerPauseReason.inputDetected: '마우스 · 키보드 입력 감지',
  ScannerPauseReason.targetMinimized: '게임 창 최소화',
  ScannerPauseReason.inputSectionDeclined: '입력 전용 구간 거절',
  ScannerPauseReason.inputSectionExpired: '입력 전용 구간 시간 초과',
  ScannerPauseReason.inputSectionUnavailable: '입력 전용 구간 안전 조건 확인 실패',
  ScannerPauseReason.inputFocusChanged: '다른 창이 앞으로 나옴',
  ScannerPauseReason.inputGeometryChanged: '게임 창 크기 · 위치 바뀜',
  // R-42(`session_input_v1` 세션만): 게임 창 입력 대기(자동 재개).
  ScannerPauseReason.gameInputDetected: '게임 창 입력 감지 · 입력 대기',
};

const _outcomes = {
  ScannerInputSectionOutcome.completed: '마침',
  ScannerInputSectionOutcome.declined: '거절함',
  ScannerInputSectionOutcome.expired: '시간이 지남',
  ScannerInputSectionOutcome.interrupted: '입력이 감지되어 중단됨',
  ScannerInputSectionOutcome.cancelled: '취소됨',
  ScannerInputSectionOutcome.targetChanged: '게임 창 상태가 바뀌어 중단됨',
  ScannerInputSectionOutcome.failed: '안전 조건을 확인하지 못해 중단됨',
};

const _shortOperations = {
  ScannerInputSectionOperation.keyFallback: '키 입력',
  ScannerInputSectionOperation.panelTransaction: '클릭',
  ScannerInputSectionOperation.scroll: '스크롤',
  ScannerInputSectionOperation.drag: '끌기',
  ScannerInputSectionOperation.captureForeground: '앞 창 캡처',
  ScannerInputSectionOperation.recovery: '화면 되돌리기',
};

const _sent = ' · 승인은 그대로 보냈습니다';

const _grants = {
  ForegroundGrantCode.notForeground: '전경 권한 전달 안 함: 플래너가 앞 창이 아닙니다$_sent',
  ForegroundGrantCode.noProcess: '전경 권한 전달 안 함: 계산 엔진 프로세스를 모릅니다$_sent',
  ForegroundGrantCode.invalidPid:
      '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(invalid_pid)$_sent',
  ForegroundGrantCode.notChild:
      '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(not_child)$_sent',
  ForegroundGrantCode.interpreterNotFound:
      '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(interpreter_not_found)$_sent',
  ForegroundGrantCode.interpreterAmbiguous:
      '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(interpreter_ambiguous)$_sent',
  ForegroundGrantCode.queryFailed:
      '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(query_failed)$_sent',
  ForegroundGrantCode.unavailable: '전경 권한 전달 안 함: 권한 채널을 쓸 수 없습니다$_sent',
  ForegroundGrantCode.timeout: '전경 권한 전달 안 함: 권한 채널이 답하지 않았습니다$_sent',
  ForegroundGrantCode.invalidResponse:
      '전경 권한 전달 안 함: 권한 채널 응답 꼴이 맞지 않습니다$_sent',
};

ScannerInputSection _ended(
  ScannerInputSectionOperation operation,
  ScannerInputSectionOutcome outcome,
) => ScannerInputSection(
  leaseId: '00000000-0000-4000-8000-000000000001',
  state: ScannerInputSectionState.ended,
  operation: operation,
  reason: ScannerInputSectionReason.detailRequired,
  outcome: outcome,
);

void main() {
  test('operation 설명 표: wire enum 6개 전부 · 문구 하나씩', () {
    expect(
      _operations.keys.toSet(),
      ScannerInputSectionOperation.values.toSet(),
    );
    for (final MapEntry(:key, :value) in _operations.entries) {
      expect(scanInputSectionOperationText(key), value, reason: key.wireName);
    }
    // 옛 문구(상세 패널만 가리키던 click 설명)는 더 없다.
    expect(
      scanInputSectionOperationText(
        ScannerInputSectionOperation.panelTransaction,
      ),
      isNot(contains('패널을 열어 읽고 닫습니다')),
    );
  });

  test('reason 설명 표: wire enum 4개 전부 · detail_required는 모든 click에 맞는 문구', () {
    expect(_reasons.keys.toSet(), ScannerInputSectionReason.values.toSet());
    for (final MapEntry(:key, :value) in _reasons.entries) {
      expect(scanInputSectionReasonText(key), value, reason: key.wireName);
    }
    expect(
      scanInputSectionReasonText(ScannerInputSectionReason.detailRequired),
      isNot(contains('상세 정보')),
    );
  });

  test('일시정지 사유 코드 표: wire 사유 9개 전부(focus · geometry는 opt-in, game_input_detected는 R-42 사유)', () {
    expect(_pauseCodes.keys.toSet(), ScannerPauseReason.values.toSet());
    for (final MapEntry(:key, :value) in _pauseCodes.entries) {
      expect(scanPauseReasonCodeText(key), value, reason: key.wireName);
      expect(scanPauseDetailText(key, null), '사유: $value(${key.wireName})');
    }
    expect(scanPauseDetailText(null, null), '사유 코드를 받지 못했습니다');
  });

  test('끝난 구간 결과 · 짧은 동작 표 전부, 이유 줄에 사실만 붙는다', () {
    expect(_outcomes.keys.toSet(), ScannerInputSectionOutcome.values.toSet());
    expect(
      _shortOperations.keys.toSet(),
      ScannerInputSectionOperation.values.toSet(),
    );
    for (final MapEntry(:key, :value) in _outcomes.entries) {
      expect(scanInputSectionOutcomeText(key), value, reason: key.wireName);
    }
    for (final MapEntry(:key, :value) in _shortOperations.entries) {
      expect(scanInputSectionOperationShortText(key), value);
    }
    expect(
      scanPauseDetailText(
        ScannerPauseReason.inputDetected,
        _ended(
          ScannerInputSectionOperation.panelTransaction,
          ScannerInputSectionOutcome.interrupted,
        ),
      ),
      '사유: 마우스 · 키보드 입력 감지(input_detected) · '
      '직전 입력 전용 구간(클릭): 입력이 감지되어 중단됨(interrupted)',
    );
    expect(
      scanPauseDetailText(
        ScannerPauseReason.inputSectionUnavailable,
        _ended(
          ScannerInputSectionOperation.keyFallback,
          ScannerInputSectionOutcome.targetChanged,
        ),
      ),
      '사유: 입력 전용 구간 안전 조건 확인 실패(input_section_unavailable) · '
      '직전 입력 전용 구간(키 입력): 게임 창 상태가 바뀌어 중단됨(target_changed)',
    );
    // 사유 문구는 추측하지 않는다 — 백엔드가 확인해 보낸 SF1 (a) 사유 둘 말고는 어떤 이유 줄에도 focus · 다른 창 같은 말이
    // 없다(구간 결과 `target_changed`만으로 focus를 짐작하지 않는다).
    for (final reason in ScannerPauseReason.values.where(
      (item) =>
          item != ScannerPauseReason.inputFocusChanged &&
          item != ScannerPauseReason.inputGeometryChanged,
    )) {
      for (final outcome in ScannerInputSectionOutcome.values) {
        final text = scanPauseDetailText(
          reason,
          _ended(ScannerInputSectionOperation.panelTransaction, outcome),
        );
        expect(text, isNot(contains('포커스')));
        expect(text, isNot(contains('다른 창')));
      }
    }
  });

  test('전경 권한 진단 줄 표: 결과 코드 12개 전부, PID 값 없음', () {
    expect(
      scanForegroundGrantText(
        const ForegroundGrantResult(
          ForegroundGrantCode.granted,
          target: ForegroundGrantTarget.child,
        ),
      ),
      '전경 권한 전달: 성공(스캐너 프로세스)',
    );
    expect(
      scanForegroundGrantText(
        const ForegroundGrantResult(
          ForegroundGrantCode.granted,
          target: ForegroundGrantTarget.self,
        ),
      ),
      '전경 권한 전달: 성공(계산 엔진 프로세스)',
    );
    expect(
      scanForegroundGrantText(
        const ForegroundGrantResult(
          ForegroundGrantCode.allowFailed,
          target: ForegroundGrantTarget.child,
          lastError: 5,
        ),
      ),
      '전경 권한 전달: 실패(오류 5)$_sent',
    );
    expect({
      ..._grants.keys,
      ForegroundGrantCode.granted,
      ForegroundGrantCode.allowFailed,
    }, ForegroundGrantCode.values.toSet());
    for (final MapEntry(:key, :value) in _grants.entries) {
      expect(
        scanForegroundGrantText(ForegroundGrantResult(key)),
        value,
        reason: key.wireName,
      );
    }
  });
}
