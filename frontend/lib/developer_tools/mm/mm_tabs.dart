// 메타데이터 관리 도구의 왼쪽 레일 9탭(MM1, 시안 page `metadata`).
//
// 순서 · 묶음 · 글자는 시안 레일 그대로다. [MetadataManagerTab.assets]는 ④ 게임 폴더 연결(지금 자산 매핑 표),
// [MetadataManagerTab.sources]는 ⑦ 출처(지금 저장소 상태 · 버전 · 차이)다 — 이름은 옛 탭 이름을 그대로 둔다.

/// 레일 묶음.
enum MetadataManagerRailGroup {
  check('점검'),
  metadata('메타데이터'),
  links('연결 · 인식'),
  release('갱신 · 배포');

  const MetadataManagerRailGroup(this.label);

  final String label;
}

/// 탭.
enum MetadataManagerTab {
  overview('배포 점검', 'overview', MetadataManagerRailGroup.check),
  students('학생', 'students', MetadataManagerRailGroup.metadata),
  items('아이템 · 재화', 'items', MetadataManagerRailGroup.metadata),
  assets('게임 폴더 연결', 'install-links', MetadataManagerRailGroup.links),
  recognition('인식 템플릿', 'recognition', MetadataManagerRailGroup.links),
  diff('변경 검토', 'diff', MetadataManagerRailGroup.release),
  sources('출처', 'sources', MetadataManagerRailGroup.release),
  updates('업데이트', 'updates', MetadataManagerRailGroup.release),
  release('배포', 'release', MetadataManagerRailGroup.release);

  const MetadataManagerTab(this.label, this.keyName, this.group);

  final String label;

  /// 레일 버튼 key(`mm-rail-<keyName>`)에 쓰는 이름.
  final String keyName;
  final MetadataManagerRailGroup group;

  /// 번호(1 ~ 9).
  int get number => index + 1;
}

/// 탭 글자(① 배포 점검 …). 레일 버튼의 의미 라벨이고, 탭으로 가는 버튼 글자도 이 꼴이다.
String metadataManagerTabLabel(MetadataManagerTab tab) =>
    '${'①②③④⑤⑥⑦⑧⑨'[tab.index]} ${tab.label}';
