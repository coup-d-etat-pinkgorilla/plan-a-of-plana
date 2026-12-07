// X5U 스캔 신고 띠 · 머리 버튼(시안 Scan-Report-Band, F4).
//
// 띠: 결과 검토 보드 가운데 목록 섹션 위(막지 않음) — 섹션 위 16에서 높이 52, 제목 · 분류 · 목록은 76 아래로 밀린다(시안
// 제목 229.2 → 305.2). 경고 바탕 평행사변형 + 띠 문구([scanReportBandText], SRB1: "이번 스캔에서 3칸을 읽지 못했고
// 5칸은 보조 방식으로 읽었습니다 — …"처럼 칸 종류별) + `신고하기` + 닫기. 문제 칸(못 읽은 칸 + 확정 못 한 칸 + 보조 방식으로
// 읽은 칸)이 0이면 띠를 그리지 않고 머리 쪽 `스캔 문제 신고` 버튼(조용한 진입)만 둔다. 보드는 서비스를 모른다 — 두 위젯만
// 받는다.
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../kit/buttons.dart';
import '../../kit/diagonal_row.dart';
import '../../kit/kit_pressable.dart';

/// 띠 자리(섹션 안 시안 값 — 보드의 세로 비율로 줄인다).
const scanReportBandTop = 16.0;
const scanReportBandHeight = 52.0;

/// 띠가 있을 때 제목 · 분류 · 목록을 내리는 값(시안 305.2 − 229.2).
const scanReportBandShift = 76.0;

/// 띠 왼쪽(띠 아래 높이의 사선에서) · 오른쪽(띠 위 높이의 사선에서) 여백.
const scanReportBandLeftGap = 24.0;
const scanReportBandRightGap = 30.0;

/// 시안 띠 바탕 `rgba(255,198,109,.10)` · 테두리.
const _bandFill = Color.fromRGBO(255, 198, 109, 0.10);
const _bandBorder = Color.fromRGBO(255, 198, 109, 0.32);

/// 띠 문구(SRB1, 사용자 결정 2026-11-07). 못 읽은 칸 → 확정 못 한 칸 → 보조 방식으로 읽은 칸 순서로 0이 아닌 부분만
/// "고 "로 잇는다. 예: (0, 0, 83) → "이번 스캔에서 83칸은 보조 방식으로 읽었습니다 — 신고하면 다음 버전 개선에 씁니다."
/// 셋이 모두 0이면 예전 문구("0칸을 읽지 못했습니다")다 — 스캔 탭은 이때 띠를 그리지 않는다. 숫자는 요약 값 그대로
/// 쓴다(음수는 요약 decoder가 거부한다).
String scanReportBandText({
  required int failedSlots,
  required int unconfirmedCells,
  required int fallbackCells,
}) {
  final parts = [
    if (failedSlots != 0) '$failedSlots칸을 읽지 못했',
    if (unconfirmedCells != 0) '$unconfirmedCells칸을 확정하지 못했',
    if (fallbackCells != 0) '$fallbackCells칸은 보조 방식으로 읽었',
  ];
  final body = parts.isEmpty ? '0칸을 읽지 못했' : parts.join('고 ');
  return '이번 스캔에서 $body습니다 — 신고하면 다음 버전 개선에 씁니다.';
}

class ScanReportBand extends StatelessWidget {
  const ScanReportBand({
    super.key,
    required this.failedSlots,
    required this.unconfirmedCells,
    required this.fallbackCells,
    required this.onReport,
    required this.onDismiss,
    this.message,
    this.actionLabel = '신고하기',
    this.maxLines = 1,
    this.detail,
  });

  /// 신고 요약의 못 읽은 칸 · 확정 못 한 칸 · 보조 방식으로 읽은 칸([scanReportBandText]).
  final int failedSlots;
  final int unconfirmedCells;
  final int fallbackCells;
  final VoidCallback onReport;
  final VoidCallback onDismiss;

  /// X2R: 띠 문구를 바꾼다(학생 스캔 끝 사유). null이면 시안 문구([scanReportBandText]).
  final String? message;

  /// 버튼 글자(X2R 끝 사유 띠는 '신고 파일 만들기').
  final String actionLabel;
  final int maxLines;

  /// X2AD: 문구 아래 안내 한 줄(입력 문제로 멈춘 까닭). 있으면 문구도 한 줄로 줄인다. null이면 지금 띠 그대로.
  final String? detail;

  /// 띠 문구(그리고 [detail]이 있으면 그 아래 한 줄).
  Widget _text() {
    final detail = this.detail;
    final text = Text(
      message ??
          scanReportBandText(
            failedSlots: failedSlots,
            unconfirmedCells: unconfirmedCells,
            fallbackCells: fallbackCells,
          ),
      key: const ValueKey('scan-report-band-text'),
      maxLines: detail == null ? maxLines : 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontFamily: AppFonts.body,
        fontFamilyFallback: AppFonts.fallback,
        fontSize: 14.5,
        height: 1.2,
        fontWeight: AppType.bold,
        color: AppColors.text,
      ),
    );
    if (detail == null) return text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        text,
        Text(
          detail,
          key: const ValueKey('scan-report-band-detail'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: AppFonts.body,
            fontFamilyFallback: AppFonts.fallback,
            fontSize: 12.5,
            height: 1.2,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '스캔 신고 띠',
      child: CustomPaint(
        painter: const DiagonalRowPainter(
          variant: DiagonalRowVariant.row,
          look: DiagonalRowLook(
            fill: _bandFill,
            border: _bandBorder,
            borderWidth: 2,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 19.2),
          child: Row(
            children: [
              const Icon(
                Icons.flag_outlined,
                size: 18,
                color: AppColors.warning,
              ),
              const SizedBox(width: 10),
              Expanded(child: _text()),
              const SizedBox(width: 12),
              TonalButton(
                key: const ValueKey('scan-report-band-open'),
                label: actionLabel,
                icon: Icons.outlined_flag,
                variant: TonalButtonVariant.primary,
                height: 34,
                onPressed: onReport,
              ),
              const SizedBox(width: 8),
              KitPressable(
                key: const ValueKey('scan-report-band-close'),
                semanticLabel: '띠 닫기',
                onPressed: onDismiss,
                builder: (context, state) => Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Color.fromRGBO(
                      255,
                      255,
                      255,
                      state.hovered ? 0.12 : 0.06,
                    ),
                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                  ),
                  child: const Icon(
                    Icons.close,
                    size: 16,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 머리 쪽 상시 `스캔 문제 신고` 버튼(시안 Scan-Report-Band 머리). 문제 칸이 0이어도 끝난 세션이면 보인다.
class ScanReportHeaderButton extends StatelessWidget {
  const ScanReportHeaderButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TonalButton(
    key: const ValueKey('scan-report-header-open'),
    label: '스캔 문제 신고',
    icon: Icons.outlined_flag,
    variant: TonalButtonVariant.ghost,
    height: 30,
    horizontalPadding: 12,
    fontSize: AppType.bodySmallSize,
    onPressed: onPressed,
  );
}
