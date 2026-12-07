import 'package:flutter/material.dart';

enum AppSection {
  home('홈', Icons.home_outlined, '오늘의 현황과 빠른 메뉴'),
  students('학생', Icons.groups_2_outlined, '학생 목록과 육성 상태'),
  plan('계획', Icons.fact_check_outlined, '육성 목표와 필요 재화 · 시나리오'),
  inventory('인벤토리', Icons.inventory_2_outlined, '보유 재화와 장비'),
  pvp('전술대항전', Icons.sports_esports_outlined, '전술대항전 기록과 편성'),
  statistics('통계', Icons.query_stats_outlined, '계정 성장 통계'),
  scan('스캔', Icons.document_scanner_outlined, '화면 스캔과 진행 상태'),
  settings('설정', Icons.settings_outlined, '앱 및 연결 설정'),
  adaptiveSync('Adaptive-Sync 진단', Icons.monitor_heart_outlined, '그래픽 표시 진단'),
  sectionTemplateStudio(
    'Section Template Studio',
    Icons.dashboard_customize_outlined,
    '섹션 점유 공간과 형상 조합 검증',
  );

  const AppSection(this.label, this.icon, this.description);

  final String label;
  final IconData icon;
  final String description;

  /// 상단 탭 띠. R-98: 1.0에서는 전술대항전 탭이 없다([tacticalArenaEnabled]).
  static List<AppSection> get primary => [
    home,
    students,
    plan,
    inventory,
    if (tacticalArenaEnabled) pvp,
    statistics,
    scan,
    settings,
  ];
}

/// R-98(사용자 12-03 23:06 · CM 12-04 14:00): 1.0에서는 전술대항전으로 들어가는 길(상단 탭 · 홈 카드 · 홈 스캔 팝업 칸 ·
/// 스캔 탭 도움말 문장)을 숨긴다. 탭 화면 코드 · 백엔드 · 사용자 자료는 그대로 둔다. 다음 판에서 켠다.
const tacticalArenaReleased = false;

/// 시험 전용: 전술 화면을 보는 시험이 켠다(true). null이면 [tacticalArenaReleased]를 따른다.
@visibleForTesting
bool? debugTacticalArenaOverride;

/// 전술대항전으로 들어가는 길을 보일지.
bool get tacticalArenaEnabled =>
    debugTacticalArenaOverride ?? tacticalArenaReleased;
