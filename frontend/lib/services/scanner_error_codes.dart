// R-99(CM 2026-12-04 00:50): 백엔드 `backend/core`가 `ScannerError`로 낼 수 있는 코드 가운데 R-99 전 프런트
// `scanner` 허용 목록에 없던 것 전부. 외부 테스터 ㉑에서 `unsupported_scan_resolution`(R-46 — 1280×720 창만)이
// 목록에 없어 프런트가 백엔드를 끊었다. 목록 밖 코드는 이제 끊지 않지만(일반 오류 + 진단 한 줄), 아는 코드는
// 목록에 둔다. `test/r99_scanner_error_codes_test.dart`가 백엔드 소스에서 코드를 다시 뽑아 이 목록과 견준다 —
// 새 코드가 생기면 그 시험이 여기에 더하라고 알린다. 대부분은 스캔 도중 안에서 잡혀 종료 이벤트가 되지만, 요청
// 처리 중에 빠져나오면 응답 오류로 온다.
const scannerBackendErrorCodes = <String>{
  // 시작 · 창 크기(R-46) — `ScanResolutionBlock`이 안내로 바꾼다.
  'unsupported_scan_resolution',
  'windows_unsupported',
  // EV 7(MMC 12-04 16:44): 관리자 권한으로 켠 게임은 입력이 막혀 시작에서 거절한다.
  'target_elevated',
  // R-101(CM 12-04 19:15): 게임 창 모니터의 배율이 100%가 아니면 시작에서 거절한다(창 크기 검사보다 먼저 · 입력 0).
  'unsupported_display_scale',
  // 인식 자료 준비 · 카탈로그.
  'asset_cache_invalid',
  'asset_catalog_failed',
  'asset_prepare_cancelled',
  'asset_prepare_job_not_found',
  'asset_prepare_unavailable',
  'assets_missing',
  'invalid_game_dir',
  'catalog_revision_mismatch',
  'catalog_revision_missing',
  // 취소 · 입력 구간.
  'cancelled',
  'control_not_allowed',
  'input_after_finished',
  'input_busy',
  'input_failed',
  'input_focus_changed',
  'input_geometry_changed',
  'input_guard_unavailable',
  'input_partial',
  'input_release_failed',
  'input_restore_failed',
  'input_section_unavailable',
  'input_transition_unverified',
  'input_unavailable',
  // 입력 구간이 멈춘 사유(`cooperative_input.py` `SectionStopped` → `cooperative_native.py`가 코드로 올린다).
  'input_detected',
  'input_section_declined',
  'input_section_expired',
  'user',
  // 학생 목록 · 학생 정보 창.
  'entry_unconfirmed',
  'form_read_failed',
  'form_restore_failed',
  'form_student_changed',
  'form_unconfirmed',
  'identity_override_not_allowed',
  'identity_override_conflict',
  'identity_override_mismatch',
  'identity_override_unverified',
  'identity_unconfirmed',
  'navigation_limit',
  'navigation_unconfirmed',
  'panel_active',
  'panel_not_active',
  'panel_open_failed',
  'panel_read_failed',
  'panel_restore_failed',
  'panel_student_changed',
  'panel_target_changed',
  'panel_timeout',
  'panel_unconfirmed',
  'panel_wrong_start',
  'student_list_filtered',
  'student_list_required',
  'student_list_unread',
  // 인벤토리(상세 다시 읽기 · 긴 이미지 · 쪽 걷기).
  'count_shadow_unavailable',
  'inventory_category_unconfirmed',
  'inventory_detail_unconfirmed',
  'inventory_filter_unconfirmed',
  'inventory_offline_incomplete',
  'inventory_page_active',
  'inventory_page_changed',
  'inventory_page_inactive',
  'inventory_page_unknown',
  'inventory_prepare_unconfirmed',
  'inventory_profile_mismatch',
  'inventory_profile_required',
  'inventory_restore_failed',
  'inventory_scroll_unsettled',
  'inventory_scroll_unverified',
  'inventory_selection_unknown',
  'inventory_slot_invalid',
  'inventory_sort_unconfirmed',
  'inventory_tab_unconfirmed',
  'quantity_crop_too_large',
  'quantity_crop_unavailable',
  'slot_not_found',
  // 검토 · 신고.
  'revalidation_unavailable',
  'invalid_report',
};

/// ㉓(CM 12-05 16:10): 창 테두리를 끌어 크기를 맞추면 게임 화면이 늘어 흐려질 수 있다 — 배율 · 1280×720 · 16:9 안내에 붙인다.
const scanWindowSizeHint = '창 크기는 게임 설정에서 고르세요(테두리를 끌지 마세요)';

/// R-101(CM 12-04 19:15) `unsupported_display_scale`의 앱 문구. [scalePercent]는 details `scale_percent`(못 읽으면 null).
/// 1.0은 게임 창이 놓인 모니터의 배율 100%에서만 스캔한다. 앱 화면 자체는 배율과 상관없이 쓸 수 있다(R-105 B-1).
String scannerDisplayScaleText(int? scalePercent) =>
    '${scalePercent == null ? 'Windows 디스플레이 배율이 100%가 아닙니다' : 'Windows 디스플레이 배율이 $scalePercent%입니다'}. '
    '스캔은 100%에서만 됩니다. 설정 → 시스템 → 디스플레이 → 배율을 100%로 바꾸거나, 게임 창을 배율 100%인 모니터로 '
    '옮긴 뒤 다시 시작하세요. $scanWindowSizeHint. 앱 화면은 배율과 상관없이 쓸 수 있습니다.';

/// EV 7 `target_elevated`의 앱 문구(시작 거절 · 끝 사유 같은 문장). EV 12-06 16:56 1-4: 늘 관리자로 켜지는 PC
/// (게임 · 바로 가기의 속성 → 호환성 · 관리자로 켠 런처)도 풀 수 있게 런처와 호환성 설정을 같이 말한다.
const scannerTargetElevatedText =
    '게임이 관리자 권한으로 실행 중이라 스캔 입력이 막힙니다. 게임과 런처를 끄고 일반 권한으로 다시 켜 주세요'
    '(속성 → 호환성의 관리자 권한 실행은 끄기).';

/// EV 12-06 16:56 1-5: 시작 요청이 시간 안에 답을 못 받았을 때 거절 줄에 붙이는 할 일.
const scanStartTimeoutHint = '잠시 뒤 다시 누르세요(처음 켠 직후나 백신 검사 중이면 오래 걸릴 수 있습니다).';

/// EV 12-06 16:56 1-5: 시작 중 엔진 연결이 끊겼을 때 거절 줄에 붙이는 할 일(덮개의 '다시 연결').
const scanStartDisconnectedHint = '다시 연결한 뒤 다시 시작하세요.';
