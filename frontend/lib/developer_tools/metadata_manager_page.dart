// 메타데이터 관리 도구 창(`--tool=metadata-manager`, M2 → MM1 개편, 시안 page `metadata` · FD-184).
//
// 도구 머리(도구 이름 · 저장소 연결 · 데이터 버전(잠금) · 게임 설치 · 마지막 점검 · 배포 준비) + 왼쪽 레일 9탭.
// - ① 배포 점검(첫 화면, `mm/mm_overview_tab.dart`) · ② 학생(목록 · 요약 · 상세 · 별명 · 선물 · 성장 재화 · 편집기, `mm/mm_students_tab.dart`
//   외): MM1에서 새로 그렸다.
// - ③ 아이템 · 재화(`mm/mm_items_tab.dart`) · ④ 게임 폴더 연결(`mm/mm_links_tab.dart`, 지금 `asset_map.list` · `asset_map.check` 그대로)
//   · ⑤ 인식 템플릿(`mm/mm_recognition_tab.dart`) · ⑥ 변경 검토(`mm/mm_diff_tab.dart`) · ⑦ 출처(`mm/mm_sources_tab.dart`, 지금
//   `store.status` · `store.versions` · `store.diff` 그대로) · ⑧ 업데이트(`mm/mm_updates_tab.dart`) · ⑨ 배포(`mm/mm_release_tab.dart`):
//   MM2에서 새로 그렸다. 옛 자리 key(`mm-placeholder-*` · `metadata-manager-updates-placeholder` · `metadata-manager-release-placeholder`)는
//   탭 바깥에 그대로 둔다.
// 자료 규칙(FD-184): 지금 있는 자료는 기존 메서드로만 읽는다(기존 20 메서드 + 새 6 메서드, 새 RPC 0). 없는 자료는 임시 꼴
// [MetadataPreviewSource] 뒤에 있고, Mock 미리보기([MockMetadataPreviewSource])만 예시 자료를 채운다. 실제 백엔드 모드는
// [PendingMetadataPreviewSource]라 예시 자료가 섞이지 않는다 — 없는 값은 '—'(모름) · "백엔드 준비 전", 쓰기는 꺼져 있다.
// mock 모드(서비스 [OfflineMetadataManagerService])면 새 메서드를 부르지 않고 "저장소 미연결 · 빈 상태"로 그린다.
// MMA: 실제 모드의 [MetadataPreviewSource]는 XB MM A 읽기 9 메서드 구현(`mm/mm_contract_source.dart`)이라 도구 머리 · 쓰기 꺼짐
// 사유 · ② 목록 · 기본 · 폼 · 별명 · ③ 목록 · ⑦ 요약이 실제 값이다(partial은 "일부 확인 전" + 사유, unavailable은 빈 상태 + 사유).
// A에 없는 자료는 지금처럼 "백엔드 준비 전"이다.
// UI는 v7 키트(`ui/kit`)와 `mm/mm_parts.dart`만 쓴다. 개발자 도구는 golden 범위 밖이다.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../app/theme.dart';
import '../ui/kit/ba_chip.dart';
import '../ui/kit/buttons.dart';
import '../ui/kit/diagonal_scrollbar.dart';
import '../ui/kit/skew_controls.dart';
import 'legacy_tool_pages.dart';
import 'metadata_manager_dto.dart';
import 'metadata_manager_service.dart';
import 'mm/mm_additions_source.dart' show MmAdditionsHost;
import 'mm/mm_additions_view.dart' show showMmStudentAdditions;
import 'mm/mm_parts.dart';
import 'mm/mm_preview_mock.dart';
import 'mm/mm_preview_source.dart';
import 'mm/mm_student_rows.dart';
import 'mm/mm_tabs.dart';
import 'tool_backend_client.dart';

export 'mm/mm_tabs.dart';

part 'mm/mm_shell.dart';
part 'mm/mm_overview_tab.dart';
part 'mm/mm_students_tab.dart';
part 'mm/mm_student_detail.dart';
part 'mm/mm_student_aliases.dart';
part 'mm/mm_student_gifts.dart';
part 'mm/mm_student_growth.dart';
part 'mm/mm_tab_common.dart';
part 'mm/mm_items_tab.dart';
part 'mm/mm_links_tab.dart';
part 'mm/mm_recognition_tab.dart';
part 'mm/mm_template_gallery.dart';
part 'mm/mm_diff_tab.dart';
part 'mm/mm_sources_tab.dart';
part 'mm/mm_updates_tab.dart';
part 'mm/mm_release_tab.dart';
part 'mm/mm_read_states.dart';

const _bodyStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.bodySmallSize,
  height: 1.35,
  color: AppColors.text,
);

/// 해시 앞 12자리(전체는 보고서 · lock에 있다).
String _shortHash(String value) =>
    value.length <= 12 ? value : '${value.substring(0, 12)}…';

/// 오류 문구. 서버 실패는 `type: message`(읽기 9 메서드는 종류별 고정 안내), 계약 불일치 · 그 밖은 그대로.
String _errorText(Object error) => switch (error) {
  MetadataManagerRemoteError(:final type, :final message) => '$type: $message',
  MmReadRemoteError(:final type) => '${type.text} (${type.wire})',
  _ => error.toString(),
};

/// 메타데이터 관리 도구 창 본문.
class MetadataManagerPage extends StatefulWidget {
  const MetadataManagerPage({
    super.key,
    required this.client,
    required this.service,
    this.preview = const PendingMetadataPreviewSource(),
    this.initialTab = MetadataManagerTab.overview,
    this.openEditor = false,
  });

  /// 기존 20 메서드(② 학생의 목록 · 상세 · 편집기).
  final ToolBackend client;

  /// 새 6 메서드.
  final MetadataManagerService service;

  /// 지금 백엔드에 없는 자료(임시 꼴). 실제 모드 · 스위치 없는 Mock은 [PendingMetadataPreviewSource].
  final MetadataPreviewSource preview;
  final MetadataManagerTab initialTab;

  /// ② 학생을 편집기 하위 화면으로 연다(옛 이름 `student-metadata`).
  final bool openEditor;

  @override
  State<MetadataManagerPage> createState() => _MetadataManagerPageState();
}

class _MetadataManagerPageState extends State<MetadataManagerPage> {
  late MetadataManagerTab _tab = widget.initialTab;

  /// 한 번이라도 연 탭(처음 열 때 읽고, 그 뒤에는 상태를 둔다).
  late final Set<MetadataManagerTab> _opened = {widget.initialTab};

  /// 도구 머리 · ① 배포 점검이 함께 쓰는 `store.status`(실제 값).
  _Load<StoreStatus> _store = const _Load.loading();

  /// 도구 머리 · 레일 배지(실제 모드 = A `status`, Mock = 예시, 준비 전 = null).
  _Load<MmRead<MmToolStatus>?> _toolStatus = const _Load.loading();

  /// 쓰기 꺼짐 사유(실제 모드 = A `capabilities`).
  _Load<MmRead<MmCapabilities>?> _capabilities = const _Load.loading();
  _Load<MmOverview?> _overview = const _Load.loading();

  /// 미리보기 자료가 바뀐 횟수(탭이 다시 읽는다).
  int _revision = 0;
  int _storeGeneration = 0;
  int _previewGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.preview.addListener(_previewChanged);
    _loadStore();
    _loadPreview();
  }

  @override
  void didUpdateWidget(MetadataManagerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.preview, widget.preview)) {
      oldWidget.preview.removeListener(_previewChanged);
      widget.preview.addListener(_previewChanged);
      _previewChanged();
    }
    if (!identical(oldWidget.service, widget.service)) _loadStore();
  }

  @override
  void dispose() {
    widget.preview.removeListener(_previewChanged);
    super.dispose();
  }

  void _previewChanged() {
    if (!mounted) return;
    setState(() {
      _revision += 1;
      _loadPreview();
    });
  }

  void _loadStore() {
    final generation = ++_storeGeneration;
    _store = const _Load.loading();
    widget.service.storeStatus().then(
      (value) {
        if (!mounted || generation != _storeGeneration) return;
        setState(() => _store = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _storeGeneration) return;
        setState(() => _store = _Load.error(error));
      },
    );
  }

  void _loadPreview() {
    final generation = ++_previewGeneration;
    _toolStatus = const _Load.loading();
    _overview = const _Load.loading();
    widget.preview.toolStatus().then(
      (value) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => _toolStatus = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => _toolStatus = _Load.error(error));
      },
    );
    widget.preview.capabilities().then(
      (value) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => _capabilities = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => _capabilities = _Load.error(error));
      },
    );
    widget.preview.overview().then(
      (value) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => _overview = _Load.value(value));
      },
      onError: (Object error) {
        if (!mounted || generation != _previewGeneration) return;
        setState(() => _overview = _Load.error(error));
      },
    );
  }

  /// "다시 점검": 실제 값(`store.status`)과 미리보기 자료를 다시 읽는다.
  void _recheck() => setState(() {
    _revision += 1;
    _loadStore();
    _loadPreview();
  });

  void _select(MetadataManagerTab tab) {
    setState(() {
      _tab = tab;
      _opened.add(tab);
    });
  }

  Widget _tabBody(MetadataManagerTab tab) {
    if (!_opened.contains(tab)) return const SizedBox.shrink();
    return switch (tab) {
      MetadataManagerTab.overview => _OverviewTab(
        key: const ValueKey('mm-overview'),
        preview: widget.preview,
        overview: _overview,
        store: _store,
        offline: widget.service.offlineLabel,
        onGo: _select,
        onRecheck: _recheck,
      ),
      MetadataManagerTab.students => _StudentsTab(
        key: const ValueKey('mm-tab-students'),
        client: widget.client,
        service: widget.service,
        preview: widget.preview,
        revision: _revision,
        openEditor: widget.openEditor,
        onGo: _select,
      ),
      MetadataManagerTab.assets => _AssetsTab(
        key: const ValueKey('mm-tab-links'),
        service: widget.service,
        preview: widget.preview,
        revision: _revision,
      ),
      MetadataManagerTab.sources => _SourcesTab(
        key: const ValueKey('mm-tab-sources'),
        service: widget.service,
        preview: widget.preview,
        revision: _revision,
      ),
      // 옛 자리 key는 탭 바깥에 그대로 둔다(기존 key를 바꾸지 않는다).
      MetadataManagerTab.items => KeyedSubtree(
        key: const ValueKey('mm-placeholder-items'),
        child: _ItemsTab(
          key: const ValueKey('mm-tab-items'),
          preview: widget.preview,
          revision: _revision,
        ),
      ),
      MetadataManagerTab.recognition => KeyedSubtree(
        key: const ValueKey('mm-placeholder-recognition'),
        child: _RecognitionTab(
          key: const ValueKey('mm-tab-recognition'),
          preview: widget.preview,
          revision: _revision,
        ),
      ),
      MetadataManagerTab.diff => KeyedSubtree(
        key: const ValueKey('mm-placeholder-diff'),
        child: _DiffTab(
          key: const ValueKey('mm-tab-diff'),
          preview: widget.preview,
          revision: _revision,
        ),
      ),
      MetadataManagerTab.updates => KeyedSubtree(
        key: const ValueKey('metadata-manager-updates-placeholder'),
        child: _UpdatesTab(
          key: const ValueKey('mm-tab-updates'),
          preview: widget.preview,
          revision: _revision,
        ),
      ),
      MetadataManagerTab.release => KeyedSubtree(
        key: const ValueKey('metadata-manager-release-placeholder'),
        child: _ReleaseTab(
          key: const ValueKey('mm-tab-release'),
          preview: widget.preview,
          revision: _revision,
          overview: _overview,
          onGo: _select,
        ),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview.value;
    final toolStatus = _toolStatus.value;
    final railBadges = <MetadataManagerTab, MmRailBadge>{
      ...?toolStatus?.data?.railBadges,
      if (overview != null) ..._overviewRailBadges(overview),
    };
    final layout = LayoutBuilder(
      builder: (context, constraints) {
        final railWidth = (constraints.maxWidth * 0.112).clamp(220.0, 286.0);
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ToolHead(
                store: _store,
                toolStatus: toolStatus,
                toolStatusError: _toolStatus.error,
                overview: overview,
                preview: widget.preview,
                offline: widget.service.offlineLabel,
                onRecheck: _recheck,
              ),
              const SizedBox(height: 18),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: railWidth,
                      child: _ToolRail(
                        selected: _tab,
                        badges: railBadges,
                        onSelect: _select,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: IndexedStack(
                        index: _tab.index,
                        sizing: StackFit.expand,
                        children: [
                          for (final tab in MetadataManagerTab.values)
                            _tabBody(tab),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    return _MmCapabilityScope(
      capabilities: _capabilities.value?.data,
      child: layout,
    );
  }
}

/// 안내 · 빈 상태 한 덩어리.
class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.chip,
    required this.message,
    this.tone = AppTones.warn,
    this.onRetry,
  });

  final String chip;
  final String message;
  final AppTone tone;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final onRetry = this.onRetry;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BaChip(label: chip, tone: tone),
          const SizedBox(width: 10),
          Expanded(child: SelectableText(message, style: _bodyStyle)),
          if (onRetry != null) ...[
            const SizedBox(width: 10),
            TonalButton(
              label: '다시 읽기',
              icon: Icons.refresh,
              height: 30,
              fontSize: AppType.bodySmallSize,
              onPressed: onRetry,
            ),
          ],
        ],
      ),
    );
  }
}

/// 실패를 화면 안내로: mock · 연결 없음은 빈 상태, 그 밖은 오류.
Widget _failure(
  Object error, {
  required Key key,
  required String emptyChip,
  VoidCallback? onRetry,
}) {
  if (error is MetadataManagerUnavailable) {
    return _Notice(key: key, chip: emptyChip, message: error.message);
  }
  return _Notice(
    key: key,
    chip:
        error is MetadataManagerProtocolException ||
            error is MmReadFormatException
        ? '계약 불일치'
        : '읽기 실패',
    message: _errorText(error),
    tone: AppTones.danger,
    onRetry: onRetry,
  );
}

/// 읽은 결과 하나(읽는 중 · 결과 · 실패).
@immutable
class _Load<T> {
  const _Load.loading() : value = null, error = null, loading = true;
  const _Load.value(T this.value) : error = null, loading = false;
  const _Load.error(Object this.error) : value = null, loading = false;

  final T? value;
  final Object? error;
  final bool loading;
}
