// 개발용 화면을 배포본에서 숨기는 공용 판정(사용자 결정 2026-11-24 22:14 R-DEV-UI-HIDE · CM 11-25 07:55 ④).
//
// 배포본(release 빌드)에서는 빼고, 개발 실행(debug · profile)에서는 그대로 둔다:
// - 머리의 개발 상태 패널(묶음 C, `app_shell.dart`)
// - Ctrl+Shift+D 화면 요소 이름표(`debug/debug_label_host.dart`)
// - 설정 '고급 진단'의 Adaptive-Sync 진입. 진단 복사는 신고에 쓰여 남긴다.
// 시험은 debug 빌드라 [debugDevelopmentUiOverride]로 배포본을 흉내 낸다.
import 'package:flutter/foundation.dart' show kReleaseMode;

/// 시험용: null이면 빌드 종류를 따른다.
bool? debugDevelopmentUiOverride;

/// 개발용 화면을 둘 수 있는가.
bool get developmentUiAvailable => debugDevelopmentUiOverride ?? !kReleaseMode;

/// 점검 빌드(CM 2026-12-05 12:55 — 사용자 UI 마지막 점검): `--dart-define=BA_PLANNER_REVIEW_LABELS=true`로 빌드하면 배포
/// 빌드에서도 Ctrl+Shift+D 이름표만 켤 수 있다. 개발 상태 패널 · Adaptive-Sync 진입은 그대로 숨는다. 이 값 없이 만든 배포본은
/// 바뀌지 않는다(R-DEV-UI-HIDE 그대로).
const reviewLabelsBuild = bool.fromEnvironment('BA_PLANNER_REVIEW_LABELS');

/// 시험용: null이면 [reviewLabelsBuild]를 따른다.
bool? debugReviewLabelsOverride;

/// 이름표(Ctrl+Shift+D)를 켤 수 있는가 — 개발 실행이거나 점검 빌드.
bool get debugLabelsAvailable =>
    developmentUiAvailable || (debugReviewLabelsOverride ?? reviewLabelsBuild);
