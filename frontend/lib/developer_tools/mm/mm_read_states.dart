// MMA 읽기 상태 조각: 쓰기 꺼짐 사유(capabilities) 전달, partial "일부 확인 전" 배지 + 사유, unavailable 빈 상태 + 사유, 목록 이어 읽기.
//
// 사유 글은 닫힌 10종의 한국어 뜻([MmUnavailableReason.text], wire-contract.md 표)만 쓴다 — 서버 message를 해석하지 않는다.
part of '../metadata_manager_page.dart';

/// 페이지가 읽은 쓰기 capability를 탭들에 내려 준다.
class _MmCapabilityScope extends InheritedWidget {
  const _MmCapabilityScope({required this.capabilities, required super.child});

  final MmCapabilities? capabilities;

  static MmCapabilities? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_MmCapabilityScope>()
      ?.capabilities;

  /// 빌드 밖(버튼 콜백 · 대화상자)에서 한 번 읽는다(의존 등록 없음).
  static MmCapabilities? peek(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_MmCapabilityScope>()?.capabilities;

  @override
  bool updateShouldNotify(_MmCapabilityScope oldWidget) =>
      !identical(oldWidget.capabilities, capabilities);
}

/// 쓰기 버튼이 꺼진 이유: 실제 모드는 서버 쓰기 표(`write.capabilities`)의 `disabled_reason`, 없으면 지금 사유.
String _mmWriteOff(BuildContext context, MmWriteCapability capability) =>
    _MmCapabilityScope.of(context)?.reason(capability) ?? _mmWriteOffReason;

/// 이 쓰기를 지금 할 수 있는가: Mock 미리보기(메모리 쓰기 전부)이거나, 실제 모드에서 서버 쓰기 표가 켠 것.
bool _mmCanWrite(
  BuildContext context,
  MetadataPreviewSource preview,
  MmWriteCapability capability,
) =>
    preview.writable ||
    (_MmCapabilityScope.of(context)?.isEnabled(capability) ?? false);

/// 사유 글(닫힌 10종 → 고정 한국어).
String _mmReasonText(List<MmUnavailableReason> reasons) =>
    reasons.map((reason) => reason.text).join('\n');

/// partial이면 묶음 머리에 붙는 "일부 확인 전" 배지 + 사유. 아니면 빈 목록.
List<Widget> _mmPartialBadges(MmRead<Object?>? read, {required String key}) {
  if (read == null || !read.partial) return const [];
  final text = _mmReasonText(read.reasons);
  return [
    Tooltip(
      key: ValueKey('mm-partial-$key'),
      message: text,
      child: const MmBadge(MmBadgeKind.unknown, label: '일부 확인 전', small: true),
    ),
    mmInfo('일부 확인 전 사유', [
      for (final reason in read.reasons) reason.text,
    ], title: '일부 확인 전'),
  ];
}

/// unavailable(data null)의 빈 상태: "백엔드 준비 전"과 같은 모양 + 사유.
class _MmUnavailableState extends StatelessWidget {
  const _MmUnavailableState({required this.reasons, required this.keyName});

  final List<MmUnavailableReason> reasons;
  final String keyName;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: MmEmptyTable(
      key: ValueKey('mm-unavailable-$keyName'),
      title: '백엔드 준비 전',
      message: reasons.map((reason) => reason.text).join(' · '),
    ),
  );
}

/// 한 조건으로 끝까지 이어 읽은 결과.
@immutable
class _MmPaged<P> {
  const _MmPaged({
    required this.pages,
    required this.availability,
    required this.reasons,
    this.snapshotId,
  });

  /// 자료가 없다(준비 전 — Pending source).
  const _MmPaged.pending()
    : pages = const [],
      availability = null,
      reasons = const [],
      snapshotId = null;

  /// 읽은 순서대로. unavailable · 준비 전이면 비어 있다.
  final List<P> pages;

  /// null = 준비 전.
  final MmReadAvailability? availability;
  final List<MmUnavailableReason> reasons;

  /// 첫 페이지 snapshot(MMC 쓰기가 "본 목록"으로 싣는다).
  final String? snapshotId;

  bool get pending => availability == null;

  P? get last => pages.isEmpty ? null : pages.last;

  /// 화면 상태(사유 · availability · snapshot)만.
  MmRead<Object?> get read => MmRead(
    availability: availability!,
    data: last,
    reasons: reasons,
    snapshotId: snapshotId,
  );
}

/// [read]로 cursor null부터 다음 cursor가 null이 될 때까지 차례로 읽는다.
///
/// - `StaleSnapshot`이면 처음부터 한 번 다시 읽고, 또 나면 그 오류를 던진다(화면은 오류 상태 + 다시 읽기).
/// - [alive]가 false가 되면(조건이 바뀜 · 닫힘) 그 자리에서 멈추고 null — 늦게 온 응답은 버린다.
/// - 같은 cursor가 되풀이되면 계약 위반([MmReadFormatException])으로 멈춘다(끝없이 읽지 않는다).
Future<_MmPaged<P>?> _mmReadAll<P>({
  required Future<MmRead<P>?> Function(String? cursor) read,
  required String? Function(P page) next,
  required bool Function() alive,
}) async {
  for (var attempt = 0; ; attempt++) {
    try {
      final pages = <P>[];
      final reasons = <MmUnavailableReason>{};
      var availability = MmReadAvailability.available;
      final seen = <String>{};
      String? cursor;
      String? snapshotId;
      do {
        final result = await read(cursor);
        if (!alive()) return null;
        if (result == null) return const _MmPaged.pending();
        if (cursor == null) snapshotId = result.snapshotId;
        reasons.addAll(result.reasons);
        final data = result.data;
        if (result.availability == MmReadAvailability.unavailable ||
            data == null) {
          return _MmPaged(
            pages: const [],
            availability: MmReadAvailability.unavailable,
            reasons: _sortedReasons(reasons),
          );
        }
        if (result.partial) availability = MmReadAvailability.partial;
        pages.add(data);
        cursor = next(data);
        if (cursor != null && !seen.add(cursor)) {
          throw const MmReadFormatException('next_cursor가 되풀이됩니다');
        }
      } while (cursor != null);
      return _MmPaged(
        pages: pages,
        availability: availability,
        reasons: _sortedReasons(reasons),
        snapshotId: snapshotId,
      );
    } on MmReadRemoteError catch (error) {
      if (error.type != MmReadErrorType.staleSnapshot || attempt >= 1) {
        rethrow;
      }
      if (!alive()) return null;
    }
  }
}

List<MmUnavailableReason> _sortedReasons(Set<MmUnavailableReason> reasons) =>
    List.unmodifiable(reasons.toList()..sort((a, b) => a.index - b.index));

/// 서버 목록(MMB ④ · ⑤ · ⑥): 첫 페이지 cursor null, `더 보기`를 누를 때만 다음 페이지를 이어 붙인다(끝까지 자동으로 읽지 않는다).
///
/// - 조건(검색 · 필터 · 분류 · 해상도 · 기준)이 바뀌면 [serverRestart]로 처음부터 읽고, 앞 요청 결과는 세대 번호로 버린다.
/// - `StaleSnapshot`이면 처음부터 한 번 다시 읽는다. 또 나면 [serverError]에 그 오류가 남는다(화면은 오류 + 다시 읽기).
/// - 같은 cursor가 되풀이되면 계약 위반([MmReadFormatException])으로 멈춘다.
/// - total · facet은 서버 값만 쓴다(마지막 페이지 것). 화면이 행 수로 다시 세지 않는다.
mixin _MmServerList<W extends StatefulWidget, P> on State<W> {
  int _serverGeneration = 0;
  final Set<String> _serverCursors = {};

  /// 읽은 페이지(순서대로). 처음 읽는 중 · 준비 전 · unavailable이면 비어 있다.
  List<P> serverPages = const [];

  /// availability · 사유(페이지를 합친 것). null = 아직 없음 · 준비 전.
  MmRead<Object?>? serverRead;

  /// 준비 전(Pending source — 읽기가 null).
  bool serverPending = false;
  bool serverLoading = true;
  bool serverMoreLoading = false;
  Object? serverError;
  Object? serverMoreError;

  /// 한 페이지 읽기([cursor] null = 첫 페이지). null이면 준비 전.
  Future<MmRead<P>?> readServerPage(String? cursor);

  /// 다음 cursor.
  String? serverNextCursor(P page);

  /// 첫 페이지를 받았을 때(예: snapshot 기억 · 선택 정리). setState 안에서 부른다.
  void onServerFirstPage(P page) {}

  P? get serverLast => serverPages.isEmpty ? null : serverPages.last;

  bool get serverHasMore {
    final last = serverLast;
    return last != null && serverNextCursor(last) != null;
  }

  static bool _stale(Object error) =>
      error is MmReadRemoteError && error.type == MmReadErrorType.staleSnapshot;

  /// 처음부터 읽는다(setState 안에서 또는 initState에서 부른다).
  void serverRestart({int attempt = 0}) {
    final generation = ++_serverGeneration;
    _serverCursors.clear();
    serverPages = const [];
    serverRead = null;
    serverPending = false;
    serverLoading = true;
    serverMoreLoading = false;
    serverError = null;
    serverMoreError = null;
    readServerPage(null).then(
      (read) {
        if (!mounted || generation != _serverGeneration) return;
        setState(() {
          serverLoading = false;
          if (read == null) {
            serverPending = true;
            return;
          }
          final data = read.data;
          serverRead = MmRead(
            availability: data == null
                ? MmReadAvailability.unavailable
                : read.availability,
            data: null,
            reasons: read.reasons,
            // 목록 snapshot(MMC 쓰기가 "본 목록"으로 싣는다).
            snapshotId: read.snapshotId,
          );
          if (data != null) {
            serverPages = List.unmodifiable([data]);
            onServerFirstPage(data);
            final next = serverNextCursor(data);
            if (next != null) _serverCursors.add(next);
          }
        });
      },
      onError: (Object error) {
        if (!mounted || generation != _serverGeneration) return;
        if (_stale(error) && attempt == 0) {
          setState(() => serverRestart(attempt: 1));
          return;
        }
        setState(() {
          serverLoading = false;
          serverError = error;
        });
      },
    );
  }

  /// `더 보기`: 다음 한 페이지를 이어 붙인다.
  void serverMore() {
    final last = serverLast;
    final cursor = last == null ? null : serverNextCursor(last);
    if (cursor == null || serverMoreLoading) return;
    final generation = _serverGeneration;
    setState(() {
      serverMoreLoading = true;
      serverMoreError = null;
    });
    readServerPage(cursor).then(
      (read) {
        if (!mounted || generation != _serverGeneration) return;
        setState(() {
          serverMoreLoading = false;
          final data = read?.data;
          if (read == null || data == null) {
            // 이어 읽다 자료가 사라졌다 — 목록 자리를 unavailable로.
            serverPages = const [];
            serverRead = MmRead(
              availability: MmReadAvailability.unavailable,
              data: null,
              reasons: read?.reasons ?? const [],
            );
            return;
          }
          final next = serverNextCursor(data);
          if (next != null && !_serverCursors.add(next)) {
            serverError = const MmReadFormatException('next_cursor가 되풀이됩니다');
            serverPages = const [];
            return;
          }
          serverPages = List.unmodifiable([...serverPages, data]);
          final previous = serverRead;
          serverRead = MmRead(
            availability:
                previous?.partial == true ||
                    read.availability == MmReadAvailability.partial
                ? MmReadAvailability.partial
                : MmReadAvailability.available,
            data: null,
            reasons: _sortedReasons({...?previous?.reasons, ...read.reasons}),
          );
        });
      },
      onError: (Object error) {
        if (!mounted || generation != _serverGeneration) return;
        setState(() {
          serverMoreLoading = false;
          if (_stale(error)) {
            // 읽는 사이 자료가 바뀌었다 — 처음부터 한 번 다시 읽는다.
            serverRestart(attempt: 1);
          } else {
            serverMoreError = error;
          }
        });
      },
    );
  }

  /// 진행 중 요청의 결과를 버린다(dispose).
  void serverDispose() => _serverGeneration += 1;
}

/// 서버 목록 칩: "전체"(고른 필터 0 · 수 = 서버 total) + 서버 `filters` + 서버 `categories`(하나만) 그대로.
List<Widget> _mmServerChips({
  required String keyPrefix,
  required List<MmFacet> filters,
  required List<MmFacet> categories,
  required Set<String> selectedFilters,
  required Set<String> selectedCategories,
  required int? total,
  required ValueChanged<VoidCallback> change,
  bool additionalSelection = false,
  VoidCallback? onClear,
}) {
  String count(int? value) => value == null ? '—' : '$value';
  return [
    MmFilterChip(
      key: ValueKey('$keyPrefix-filter-all'),
      label: '전체',
      count: count(total),
      selected:
          selectedFilters.isEmpty &&
          selectedCategories.isEmpty &&
          !additionalSelection,
      onChanged: (_) => change(() {
        selectedFilters.clear();
        selectedCategories.clear();
        onClear?.call();
      }),
    ),
    for (final facet in filters)
      MmFilterChip(
        key: ValueKey('$keyPrefix-filter-${facet.id}'),
        label: facet.label,
        count: count(facet.count),
        selected: selectedFilters.contains(facet.id),
        onChanged: (on) => change(
          () => on
              ? selectedFilters.add(facet.id)
              : selectedFilters.remove(facet.id),
        ),
      ),
    for (final facet in categories)
      MmFilterChip(
        key: ValueKey('$keyPrefix-category-${facet.id}'),
        label: facet.label,
        count: count(facet.count),
        selected: selectedCategories.contains(facet.id),
        onChanged: (on) => change(() {
          selectedCategories.clear();
          if (on) selectedCategories.add(facet.id);
        }),
      ),
  ];
}

/// 고른 facet id를 응답 순서대로(응답에 없는 것은 뒤에).
List<String> _mmOrderedIds(Set<String> selected, List<MmFacet> facets) => [
  for (final facet in facets)
    if (selected.contains(facet.id)) facet.id,
  for (final id in selected)
    if (!facets.any((facet) => facet.id == id)) id,
];

/// 목록 끝 `더 보기` · 이어 읽기 실패 · 끝 안내 · 서버 수("표시 n / 전체 total").
Widget _mmMoreFooter({
  required String keyPrefix,
  required int shown,
  required int? total,
  required bool hasMore,
  required bool loading,
  required Object? error,
  required VoidCallback onMore,
  String? note,
}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    if (error != null)
      _failure(
        error,
        key: ValueKey('$keyPrefix-more-error'),
        emptyChip: '빈 상태',
        onRetry: onMore,
      ),
    Row(
      children: [
        Expanded(
          child: mmText(
            ['표시 $shown / 전체 ${total ?? '—'}', ?note].join(' · '),
            key: ValueKey('$keyPrefix-count'),
            style: mmMutedStyle,
          ),
        ),
        if (hasMore) ...[
          const SizedBox(width: 10),
          MmButton(
            key: ValueKey('$keyPrefix-more'),
            label: loading ? '읽는 중' : '더 보기',
            icon: Icons.expand_more,
            height: 30,
            onPressed: loading ? null : onMore,
          ),
        ],
      ],
    ),
  ],
);

/// 목록 읽기 실패 안내: StaleSnapshot 두 번이면 "다시 읽기 필요", 그 밖은 지금 오류 안내.
Widget _mmListFailure(
  Object error, {
  required String keyPrefix,
  required VoidCallback onRetry,
}) {
  if (error is MmReadRemoteError &&
      error.type == MmReadErrorType.staleSnapshot) {
    return _Notice(
      key: ValueKey('$keyPrefix-stale'),
      chip: '다시 읽기 필요',
      message: '${error.type.text} 처음부터 다시 읽었지만 또 바뀌었습니다.',
      tone: AppTones.danger,
      onRetry: onRetry,
    );
  }
  return _failure(
    error,
    key: ValueKey('$keyPrefix-error'),
    emptyChip: '빈 상태',
    onRetry: onRetry,
  );
}
