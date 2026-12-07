import 'dart:async' show TimeoutException;

import 'package:flutter/material.dart';

import '../../services/app_service.dart';
import '../../services/planning_protocol_client.dart'
    show BackendDisconnectedException, BackendRemoteException;
import '../../services/scanner_service.dart';
import '../kit/ime_caret.dart';

/// R-25b-UI5: 다른 칸을 게임에서 확인하는 동안 이 칸이 잠긴 까닭.
const scanDetailOtherReadingNote = '다른 칸을 게임에서 확인하는 중이라 끝날 때까지 이 칸은 고를 수 없습니다';

/// R-25b-UI4: 상세 확인을 기다리는 동안 카드 안내. 이 화면을 떠나면 앱은 기다리지 않지만 게임 조작은 백엔드에서 최대 90초 이어진다.
const scanDetailReadingNote =
    '게임에서 이 칸을 열어 확인하는 중입니다(최대 90초). 그동안 게임 창을 건드리지 마십시오. 이 화면을 떠나도 게임 조작은 그 안에 끝납니다';

/// R-25b-UI3: `scanner.review.read_detail`(상세 확인) 오류 코드별 사용자 문구(할 일). 코드는 괄호로 남긴다.
const scanDetailReadErrorTexts = <String, String>{
  'session_not_found': '스캔 세션이 사라졌습니다. 다시 스캔해 주십시오',
  'candidate_revision_conflict': '그사이 이 칸의 결과가 바뀌었습니다. 결과를 다시 읽은 뒤 다시 눌러 주십시오',
  'unresolved_slot_not_found': '이 칸은 지금 게임에서 상세 확인할 수 없습니다. 아래 후보에서 직접 골라 주십시오',
  'identity_conflict': '게임 상세창의 품목이 이미 다른 칸에 들어 있습니다. 아래 후보에서 직접 골라 주십시오',
  'scanner_busy': '다른 스캔 작업이 진행 중입니다. 끝난 뒤 다시 눌러 주십시오',
  'target_not_found': '스캔했던 게임 창을 찾지 못했습니다. 그 게임 창을 띄운 뒤 다시 눌러 주십시오',
  'cancelled': '상세 확인이 취소됐거나 90초 안에 끝나지 않았습니다. 다시 눌러 주십시오',
  'inventory_selection_unknown':
      '게임에서 이 칸을 찾아 고르지 못했습니다. 게임이 그 목록 화면인지 확인한 뒤 다시 누르거나, 아래 후보에서 직접 골라 주십시오',
  'inventory_page_changed': '게임 화면이 그 목록에서 벗어났습니다. 목록 화면으로 돌아간 뒤 다시 눌러 주십시오',
  'inventory_page_inactive': '게임 화면이 그 목록에서 벗어났습니다. 목록 화면으로 돌아간 뒤 다시 눌러 주십시오',
  'inventory_page_active': '게임 화면이 아직 목록 밖으로 나가지 않았습니다. 잠시 뒤 다시 눌러 주십시오',
  'inventory_detail_unconfirmed': '게임 상세창에서 품목을 확정하지 못했습니다. 아래 후보에서 직접 골라 주십시오',
  'inventory_restore_failed':
      '상세 확인 뒤 게임 화면을 원래 칸으로 되돌리지 못했습니다. 게임 화면을 확인해 주십시오',
};

/// R-25b-UI3: 상세 확인 실패 [error]의 사용자 문구. 백엔드 오류는 코드로 찾고(모르는 코드는 일반 문구 + 코드),
/// 앱 쪽 확인(`StateError`)은 그 글자를, 시간 초과 · 연결 끊김은 할 일을 보인다. 예외 원문(`Bad state:` 등)은 보이지 않는다.
String scanDetailReadErrorText(Object error) {
  if (error is BackendRemoteException) {
    final text = scanDetailReadErrorTexts[error.code];
    return '${text ?? '게임에서 상세 확인하지 못했습니다. 아래 후보에서 직접 골라 주십시오'} (${error.code})';
  }
  if (error is StateError) {
    final text = scanDetailReadErrorTexts[error.message];
    return text == null ? error.message : '$text (${error.message})';
  }
  if (error is TimeoutException) {
    return '게임 상세 확인이 제때 끝나지 않았습니다. 게임 창을 확인한 뒤 다시 눌러 주십시오';
  }
  if (error is BackendDisconnectedException) {
    return '계산 엔진 연결이 끊겨 상세 확인을 마치지 못했습니다. 다시 연결한 뒤 다시 스캔해 주십시오';
  }
  return '게임에서 상세 확인하지 못했습니다. 아래 후보에서 직접 골라 주십시오';
}

typedef InventoryIdentityAssignAction =
    Future<void> Function(
      ScannerUnresolvedSlot slot,
      String identity,
      bool persist,
    );

typedef InventoryIdentitySkipAction =
    Future<void> Function(ScannerUnresolvedSlot slot);

/// C5e-6e review surface for an inventory tile whose detail panel was readable
/// but did not yield a catalog identity.
///
/// This widget deliberately never guesses or mutates a candidate by itself.
/// Its caller owns protocol calls and replaces [slots] after each assignment.
class ScanInventoryIdentityReview extends StatefulWidget {
  const ScanInventoryIdentityReview({
    super.key,
    required this.slots,
    required this.catalog,
    required this.onAssign,
    this.onSkip,
    this.onReadDetail,
    this.busySlots = const {},
    this.errors = const {},
  });

  final List<ScannerUnresolvedSlot> slots;
  final List<InventoryCatalogEntry> catalog;
  final InventoryIdentityAssignAction onAssign;
  final InventoryIdentitySkipAction? onSkip;

  /// 게임 상세 확인. R-25b-UI4: 카드가 그 칸을 더 보이지 않거나 사라지면 [ScannerDetailReadToken]을 취소한다.
  final Future<String> Function(
    ScannerUnresolvedSlot slot,
    ScannerDetailReadToken token,
  )?
  onReadDetail;
  final Set<int> busySlots;
  final Map<int, String> errors;

  @override
  State<ScanInventoryIdentityReview> createState() =>
      _ScanInventoryIdentityReviewState();
}

class _ScanInventoryIdentityReviewState
    extends State<ScanInventoryIdentityReview> {
  final Map<int, String> _queries = {};
  final Map<int, String> _selected = {};
  final Map<int, String> _details = {};
  final Map<int, String> _detailErrors = {};
  final Set<int> _reading = {};
  final Map<int, ScannerDetailReadToken> _readTokens = {};

  @override
  void dispose() {
    for (final token in _readTokens.values) {
      token.cancel();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(ScanInventoryIdentityReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final active = widget.slots.map((slot) => slot.slot).toSet();
    _readTokens.removeWhere((slot, token) {
      if (active.contains(slot)) return false;
      token.cancel();
      return true;
    });
    _queries.removeWhere((slot, _) => !active.contains(slot));
    _selected.removeWhere((slot, _) => !active.contains(slot));
    _details.removeWhere((slot, _) => !active.contains(slot));
    _detailErrors.removeWhere((slot, _) => !active.contains(slot));
  }

  List<InventoryCatalogEntry> _results(ScannerUnresolvedSlot slot) {
    final query = _queries[slot.slot] ?? '';
    if (query.trim().isEmpty) return const [];
    return widget.catalog
        .where(
          (entry) =>
              entry.profileId == slot.profile.wireName &&
              entry.itemId != null &&
              entry.matches(query),
        )
        .take(6)
        .toList(growable: false);
  }

  String _label(String identity) =>
      widget.catalog
          .where((entry) => entry.itemId == identity)
          .map((entry) => entry.displayName)
          .firstOrNull ??
      identity;

  @override
  Widget build(BuildContext context) {
    if (widget.slots.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.slots.any(
                (s) => s.detailAvailable || s.orderChoices.isNotEmpty,
              )
              ? '품목 확인이 필요한 칸'
              : '확인이 필요한 새 아이템',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final slot in widget.slots) ...[
          _card(context, slot),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _card(BuildContext context, ScannerUnresolvedSlot slot) {
    // R-25b-UI5: 한 칸을 게임에서 확인하는 동안 이 후보의 다른 칸도 잠근다(유지). 백엔드는 상세 확인을 한 번에 하나만
    // 받고(scanner_busy), 결과는 시작 때 후보 revision에 묶여 다른 칸 지정이 끼면 잃는다(candidate_revision_conflict).
    final lockedByOther = _reading.isNotEmpty && !_reading.contains(slot.slot);
    final busy = widget.busySlots.contains(slot.slot) || _reading.isNotEmpty;
    final selected = _selected[slot.slot];
    final results = _results(slot);
    return Card(
      key: ValueKey('inventory-unresolved-${slot.slot}'),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 112,
                  height: 92,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Image.memory(
                    slot.cropPng,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('슬롯 ${slot.slot + 1} · ${slot.profile.wireName}'),
                      Text(
                        '${slot.width}×${slot.height}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      if (slot.orderChoices.isNotEmpty) ...[
                        // R-45(나): 순서 제안(후보 하나)은 확정이 아니다 — 골라 지정해야 칸이 정해진다.
                        Text(
                          slot.orderProposal == null
                              ? '목록 순서로 좁힌 후보'
                              : '순서로 채운 제안 · 골라 지정해야 정해집니다',
                        ),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final identity in slot.orderChoices)
                              ChoiceChip(
                                label: Text(_label(identity)),
                                selected: selected == identity,
                                onSelected: busy
                                    ? null
                                    : (_) => setState(
                                        () => _selected[slot.slot] = identity,
                                      ),
                              ),
                          ],
                        ),
                      ],
                      if (slot.candidates.isEmpty && slot.orderChoices.isEmpty)
                        const Text('추천 후보 없음 · 아래에서 검색하세요')
                      else
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final candidate in slot.candidates)
                              ChoiceChip(
                                label: Text(
                                  '${_label(candidate.identity)} ${(candidate.score * 100).toStringAsFixed(0)}%',
                                ),
                                selected: selected == candidate.identity,
                                onSelected: busy
                                    ? null
                                    : (_) => setState(
                                        () => _selected[slot.slot] =
                                            candidate.identity,
                                      ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (slot.detailAvailable && widget.onReadDetail != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final token = ScannerDetailReadToken();
                          setState(() {
                            _reading.add(slot.slot);
                            _readTokens[slot.slot] = token;
                            _details.remove(slot.slot);
                            _detailErrors.remove(slot.slot);
                          });
                          try {
                            final id = await widget.onReadDetail!(slot, token);
                            if (mounted && widget.slots.contains(slot)) {
                              setState(() => _details[slot.slot] = id);
                            }
                          } on ScannerDetailReadCancelled {
                            // 카드가 빠져 기다림을 그만뒀다 — 보일 것이 없다.
                          } catch (error) {
                            if (mounted && widget.slots.contains(slot)) {
                              setState(
                                () => _detailErrors[slot.slot] =
                                    '상세 확인 실패 · ${scanDetailReadErrorText(error)}',
                              );
                            }
                          } finally {
                            if (identical(_readTokens[slot.slot], token)) {
                              _readTokens.remove(slot.slot);
                            }
                            if (mounted) {
                              setState(() => _reading.remove(slot.slot));
                            }
                          }
                        },
                  child: Text(
                    _reading.contains(slot.slot) ? '게임에서 확인 중…' : '게임에서 상세 확인',
                  ),
                ),
              ),
              if (_reading.contains(slot.slot))
                Text(
                  scanDetailReadingNote,
                  key: const ValueKey('scan-identity-detail-reading-note'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (_details[slot.slot] case final id?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: ChoiceChip(
                    label: Text('상세창 판독 · ${_label(id)}'),
                    selected: selected == id,
                    onSelected: busy
                        ? null
                        : (_) => setState(() => _selected[slot.slot] = id),
                  ),
                ),
              if (_detailErrors[slot.slot] case final message?) Text(message),
            ],
            if (lockedByOther)
              Text(
                scanDetailOtherReadingNote,
                key: const ValueKey('scan-identity-detail-locked-note'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ImeCaretGuard(
              builder: (_, controller, showCursor) => TextField(
                controller: controller,
                enabled: !busy,
                decoration: const InputDecoration(
                  labelText: '카탈로그/팩 검색',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
                onChanged: (value) =>
                    setState(() => _queries[slot.slot] = value),
                showCursor: showCursor,
              ),
            ),
            if (results.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 190),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final entry = results[index];
                    final chosen = selected == entry.itemId;
                    return ListTile(
                      dense: true,
                      selected: chosen,
                      leading: Icon(
                        chosen
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(entry.displayName),
                      subtitle: Text(entry.itemId!),
                      onTap: busy
                          ? null
                          : () => setState(
                              () => _selected[slot.slot] = entry.itemId!,
                            ),
                    );
                  },
                ),
              ),
            if (widget.errors[slot.slot] case final error?) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.onSkip != null)
                  TextButton(
                    onPressed: busy ? null : () => widget.onSkip!(slot),
                    child: const Text('건너뛰기'),
                  ),
                OutlinedButton(
                  onPressed: busy || selected == null
                      ? null
                      : () => widget.onAssign(slot, selected, false),
                  child: const Text('이번 세션만'),
                ),
                FilledButton(
                  onPressed: busy || selected == null
                      ? null
                      : () => widget.onAssign(slot, selected, true),
                  child: const Text('영구 승인'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
