part of '../metadata_manager_page.dart';

class _GalleryEntry {
  MmPngCheck? check;
  String? error;
  bool done = false;
}

/// Existing single-image RPC, with bounded concurrency and generation isolation.
class _TemplateGallery extends StatefulWidget {
  const _TemplateGallery({
    required this.source,
    required this.query,
    required this.snapshot,
    required this.rows,
    required this.selection,
    required this.onPick,
    required this.onReload,
  });
  final MetadataPreviewSource source;
  final MmRecognitionQuery query;
  final String? snapshot;
  final List<MmTemplateRow> rows;
  final String? selection;
  final ValueChanged<MmTemplateRow> onPick;
  final VoidCallback onReload;

  @override
  State<_TemplateGallery> createState() => _TemplateGalleryState();
}

class _TemplateGalleryState extends State<_TemplateGallery> {
  final _scroll = ScrollController();
  final _entries = <String, _GalleryEntry>{};
  final _queue = <String>[];
  static const _parallel = 3;
  // Includes original compressed PNGs plus a conservative decoded-thumbnail
  // allowance. The student comparison group alone has ~71 MiB of source PNGs.
  static const _memoryLimit = 192 * 1024 * 1024;
  // Limit in-flight Python requests even across filter changes / disposed grids.
  static int _active = 0;
  static final _waiting = <_TemplateGalleryState>{};
  int _generation = 0, _bytes = 0;
  bool _paused = false;
  String? _blocked;

  @override
  void initState() {
    super.initState();
    _append();
  }

  @override
  void didUpdateWidget(_TemplateGallery old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query ||
        old.snapshot != widget.snapshot ||
        !identical(old.source, widget.source)) {
      _generation++;
      _entries.clear();
      _queue.clear();
      _bytes = 0;
      _paused = false;
      _blocked = null;
    }
    _append();
  }

  void _append() {
    for (final row in widget.rows) {
      if (!_entries.containsKey(row.id)) {
        _entries[row.id] = _GalleryEntry();
        _queue.add(row.id);
      }
    }
    _pump();
  }

  void _pump() {
    if (!mounted || _paused || _blocked != null || widget.snapshot == null) {
      return;
    }
    _waiting.add(this);
    while (_active < _parallel && _queue.isNotEmpty) {
      final id = _queue.removeAt(0);
      _active++;
      _read(id, _entries[id]!, _generation);
    }
  }

  Future<void> _read(String id, _GalleryEntry entry, int generation) async {
    final snapshot = widget.snapshot!;
    try {
      final read = await widget.source.recognitionPage(
        widget.query,
        previewId: id,
        snapshotId: snapshot,
        limit: 1,
      );
      if (!mounted || generation != _generation) return;
      final check = _RecognitionTabState._verify(read, id, snapshot);
      if (check?.ok == true) {
        final cost =
            check!.bytes!.length +
            mmThumbnailDecodedBytes(check.width!, check.height!);
        if (_bytes + cost > _memoryLimit) {
          entry.error = '그림 메모리 한도에 도달했습니다';
          _blocked = '그림 메모리 한도에 도달했습니다. 검색이나 분류로 범위를 줄여 주세요.';
        } else {
          entry.check = check;
          _bytes += cost;
        }
      } else {
        entry.error =
            check?.problems.join('\n') ??
            read?.data?.preview?.status.$2 ??
            '미리보기 자료가 없습니다';
      }
    } catch (error) {
      if (!mounted || generation != _generation) return;
      entry.error = _errorText(error);
      if (error is MmReadRemoteError &&
          error.type == MmReadErrorType.staleSnapshot) {
        _generation++;
        _entries.clear();
        _queue.clear();
        _bytes = 0;
        _blocked = '자료가 바뀌었습니다. 목록을 다시 읽어 주세요.';
      }
    } finally {
      _active--;
      if (mounted) {
        if (generation == _generation) entry.done = true;
        setState(() {});
        _pump();
      }
      for (final gallery in _waiting.toList()) {
        gallery._pump();
      }
    }
  }

  void _retry() {
    setState(() {
      for (final item in _entries.entries) {
        if (item.value.done && item.value.error != null) {
          item.value.error = null;
          item.value.done = false;
          _queue.add(item.key);
        }
      }
      _paused = false;
    });
    _pump();
  }

  @override
  void dispose() {
    _generation++;
    _waiting.remove(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final done = _entries.values.where((e) => e.done).length;
    final failed = _entries.values.where((e) => e.error != null).length;
    final ready = _entries.values.where((e) => e.check?.ok == true).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '그림 $done / ${widget.rows.length} · 표시 $ready · 확인 필요 $failed',
              key: const ValueKey('mm-gallery-progress'),
              style: mmMutedStyle,
            ),
            if (done < widget.rows.length && _blocked == null)
              TextButton(
                key: const ValueKey('mm-gallery-pause'),
                onPressed: () {
                  setState(() => _paused = !_paused);
                  _pump();
                },
                child: Text(_paused ? '계속 불러오기' : '불러오기 멈춤'),
              ),
            if (failed > 0 && _blocked == null)
              TextButton(
                key: const ValueKey('mm-gallery-retry'),
                onPressed: _retry,
                child: const Text('실패한 그림 다시 읽기'),
              ),
          ],
        ),
        if (_blocked case final message?)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(message, style: mmMutedStyle),
              TextButton(
                onPressed: widget.onReload,
                child: const Text('목록 다시 읽기'),
              ),
            ],
          )
        else if (widget.snapshot == null)
          const Text('목록 snapshot이 없어 그림을 불러올 수 없습니다.', style: mmMutedStyle)
        else if (done < widget.rows.length)
          LinearProgressIndicator(
            value: widget.rows.isEmpty ? 0 : done / widget.rows.length,
            minHeight: 2,
          ),
        const SizedBox(height: 8),
        Expanded(
          child: widget.rows.isEmpty
              ? const MmEmptyTable(
                  key: ValueKey('mm-templates-empty'),
                  title: '조건에 맞는 템플릿이 없습니다',
                )
              : Scrollbar(
                  key: const ValueKey('mm-gallery-scrollbar'),
                  controller: _scroll,
                  thumbVisibility: true,
                  trackVisibility: true,
                  interactive: true,
                  child: GridView.builder(
                    key: const ValueKey('mm-gallery-grid'),
                    controller: _scroll,
                    padding: const EdgeInsets.only(right: 18, bottom: 12),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 230,
                          mainAxisExtent: 274,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                        ),
                    itemCount: widget.rows.length,
                    itemBuilder: (context, i) => _card(widget.rows[i]),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _card(MmTemplateRow row) {
    final entry = _entries[row.id];
    final check = entry?.check;
    return Material(
      color: widget.selection == row.id
          ? const Color(0xff44344e)
          : const Color(0xff17232e),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('mm-templates-row-${row.id}'),
        onTap: () => widget.onPick(row),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: check?.ok == true
                    ? MmTemplateThumbnail(
                        bytes: check!.bytes!,
                        label: row.label ?? row.id,
                      )
                    : Center(
                        child: Tooltip(
                          message: entry?.error ?? '그림을 불러오는 중입니다',
                          child: Text(
                            entry?.error != null ? '그림 확인 필요' : '불러오는 중…',
                            style: mmMutedStyle,
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 8),
              Tooltip(
                message: row.label ?? row.id,
                child: Text(
                  row.label ?? row.id,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: mmStrongStyle,
                ),
              ),
              Tooltip(
                message: row.id,
                child: Text(
                  row.id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mmMonoStyle.copyWith(fontSize: 10),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${row.categoryId} · ${row.representation}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mmMutedStyle.copyWith(fontSize: 11),
              ),
              Text(
                check?.ok == true
                    ? '${check!.width} × ${check.height} · 파일 대조 일치'
                    : '선택하여 상세 확인',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mmMutedStyle.copyWith(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
