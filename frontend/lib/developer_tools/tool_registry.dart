// 개발자 도구 등록표(M2). `developer_tools_main.dart`의 `--tool` 분기가 이 표를 읽는다.
//
// 도구 하나 = 아래 [developerTools]의 항목 하나(id · 창 제목 · 화면 빌더). 새 도구(예: A2 애니메이션 스펙트럼)는 항목
// 한 줄만 더한다. [DeveloperToolEntry.aliases]는 옛 이름이다: `student-metadata`는 한 릴리스 동안 메타데이터 관리 도구
// 창을 연다 — MM1부터는 ② 학생의 편집기 하위 화면([DeveloperToolEntry.aliasBuilders]).
import 'package:flutter/material.dart';

import 'legacy_tool_pages.dart';
import 'metadata_manager_page.dart';
import 'metadata_manager_service.dart';
import 'mm/mm_contract_source.dart';
import 'mm/mm_preview_mock.dart';
import 'mm/mm_preview_source.dart';
import 'tool_backend_client.dart';

/// 도구 화면이 받는 백엔드: 기존 20 메서드 [client], 메타데이터 관리자 새 6 메서드 [metadataManager], 메타데이터 관리 도구
/// 자료 [preview](실제 = A 읽기 9 메서드 · 그 밖은 "백엔드 준비 전", 스위치 없는 mock은 모두 "백엔드 준비 전").
@immutable
class DeveloperToolServices {
  const DeveloperToolServices({
    required this.client,
    required this.metadataManager,
    this.preview = const PendingMetadataPreviewSource(),
  });

  /// [client] 하나로: envelope 전송을 지원하면 새 메서드도 그 백엔드로 부르고, 메타데이터 관리 도구 실제 모드 자료는 XB MM A 읽기
  /// 9 메서드([ContractMetadataPreviewSource])로 읽는다(MMA). 예시 자료는 섞지 않는다.
  DeveloperToolServices.forClient(ToolBackend client)
    : this(
        client: client,
        metadataManager: metadataManagerServiceFor(client),
        preview: metadataPreviewSourceFor(client),
      );

  /// mock 모드: Python 백엔드 없이 연다(편집기는 빈 목록, 새 메서드는 부르지 않음).
  const DeveloperToolServices.mock()
    : this(
        client: const MockToolBackend(),
        metadataManager: const OfflineMetadataManagerService.mock(),
      );

  /// mock + 미리보기(`BA_PLANNER_DEVELOPER_TOOL_PREVIEW=true`): 시안 예시 자료를 메모리 안에서만 쓴다.
  DeveloperToolServices.mockPreview()
    : this(
        client: const MockToolBackend(),
        metadataManager: const OfflineMetadataManagerService.mock(),
        preview: MockMetadataPreviewSource(),
      );

  final ToolBackend client;
  final MetadataManagerService metadataManager;
  final MetadataPreviewSource preview;
}

typedef DeveloperToolBuilder = Widget Function(DeveloperToolServices services);

/// 등록된 도구 하나.
@immutable
class DeveloperToolEntry {
  const DeveloperToolEntry({
    required this.id,
    required this.title,
    required this.builder,
    this.aliases = const [],
    this.aliasBuilders = const {},
  });

  /// `--tool=<id>` 값.
  final String id;

  /// 창 제목.
  final String title;
  final DeveloperToolBuilder builder;

  /// 옛 `--tool` 이름.
  final List<String> aliases;

  /// 옛 이름마다 다른 화면(없으면 [builder]).
  final Map<String, DeveloperToolBuilder> aliasBuilders;

  bool matches(String name) => name == id || aliases.contains(name);

  /// [name]으로 열 때의 항목(옛 이름의 화면이 따로 있으면 그 화면으로 바꾼다. id · 제목은 그대로).
  DeveloperToolEntry forName(String name) {
    final aliasBuilder = aliasBuilders[name];
    if (aliasBuilder == null) return this;
    return DeveloperToolEntry(
      id: id,
      title: title,
      builder: aliasBuilder,
      aliases: aliases,
      aliasBuilders: aliasBuilders,
    );
  }
}

/// 처음 열 도구(이름이 없거나 모르는 이름일 때).
const defaultDeveloperToolId = 'metadata-manager';

/// 등록표. 도구 1개당 1항목.
final List<DeveloperToolEntry> developerTools = List.unmodifiable([
  DeveloperToolEntry(id: 'metadata-manager', title: 'Plan A of Plana · 메타데이터 관리자', aliases: const ['student-metadata'], builder: (services) => MetadataManagerPage(client: services.client, service: services.metadataManager, preview: services.preview), aliasBuilders: {'student-metadata': (services) => MetadataManagerPage(client: services.client, service: services.metadataManager, preview: services.preview, initialTab: MetadataManagerTab.students, openEditor: true)}),
  DeveloperToolEntry(id: 'student-template', title: 'Plan A of Plana · 학생 템플릿 추출기', builder: (services) => TemplateExtractorPage(client: services.client)),
  DeveloperToolEntry(id: 'inventory-grid', title: 'Plan A of Plana · 인벤토리 그리드 매치 검사기', builder: (services) => GridInspectorPage(client: services.client)),
]);

/// [name](id 또는 옛 이름)의 도구. 없거나 모르면 [defaultDeveloperToolId].
DeveloperToolEntry developerToolFor(String? name) {
  final wanted = name?.trim() ?? '';
  for (final entry in developerTools) {
    if (wanted.isNotEmpty && entry.matches(wanted)) {
      return entry.forName(wanted);
    }
  }
  return developerTools.firstWhere(
    (entry) => entry.id == defaultDeveloperToolId,
  );
}
