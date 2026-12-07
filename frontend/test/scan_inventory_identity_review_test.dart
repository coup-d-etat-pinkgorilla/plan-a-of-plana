import 'dart:convert';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/widgets/scan_inventory_identity_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart'
    show BackendRemoteException;
import 'dart:async';

typedef ReadDetail =
    Future<String> Function(
      ScannerUnresolvedSlot slot,
      ScannerDetailReadToken token,
    );

void main() {
  const identity = 'Item_Icon_SkillBook_Abydos_0';
  final slot = ScannerUnresolvedSlot(
    slot: 7,
    profile: InventoryScanProfile.techNotes,
    width: 1280,
    height: 720,
    cropPng: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL1WQAAAABJRU5ErkJggg==',
    ),
    candidates: const [
      ScannerIdentitySuggestion(identity: identity, score: 0.81),
    ],
  );
  const catalog = [
    InventoryCatalogEntry(
      resourceKey: identity,
      itemId: identity,
      displayName: 'Abydos 기술 노트 T1',
      category: 'tech_notes',
      profileId: 'tech_notes',
      orderIndex: 0,
      zeroFillAllowed: true,
      school: 'Abydos',
      family: 'tech_notes',
      tier: 1,
    ),
    InventoryCatalogEntry(
      resourceKey: 'Item_Icon_SkillBook_Abydos_1',
      itemId: 'Item_Icon_SkillBook_Abydos_1',
      displayName: 'Abydos 기술 노트 T2',
      category: 'tech_notes',
      profileId: 'tech_notes',
      orderIndex: 1,
      zeroFillAllowed: true,
      school: 'Abydos',
      family: 'tech_notes',
      tier: 2,
    ),
  ];

  testWidgets(
    'order suggestions and live detail both await explicit assignment',
    (tester) async {
      final observed = ScannerUnresolvedSlot(
        slot: 7,
        profile: InventoryScanProfile.equipment,
        width: 1280,
        height: 720,
        cropPng: slot.cropPng,
        candidates: const [],
        orderChoices: const ['barrel2', 'barrel3'],
        detailAvailable: true,
      );
      final assigned = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScanInventoryIdentityReview(
                slots: [observed],
                catalog: const [],
                onReadDetail: (_, _) async => 'barrel3',
                onAssign: (_, id, persist) async => assigned.add(id),
              ),
            ),
          ),
        ),
      );
      expect(find.text('목록 순서로 좁힌 후보'), findsOneWidget);
      await tester.tap(find.text('게임에서 상세 확인'));
      await tester.pumpAndSettle();
      expect(assigned, isEmpty);
      await tester.tap(find.text('상세창 판독 · barrel3'));
      await tester.pump();
      await tester.tap(find.text('이번 세션만'));
      await tester.pump();
      expect(assigned, ['barrel3']);
    },
  );

  testWidgets(
    'candidate selection exposes session-only and persistent actions',
    (tester) async {
      final calls = <(String, bool)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScanInventoryIdentityReview(
                slots: [slot],
                catalog: catalog,
                onAssign: (_, identity, persist) async {
                  calls.add((identity, persist));
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('확인이 필요한 새 아이템'), findsOneWidget);
      expect(find.textContaining('Abydos 기술 노트 T1 81%'), findsOneWidget);
      await tester.tap(find.byType(ChoiceChip));
      await tester.pump();
      await tester.tap(find.text('이번 세션만'));
      await tester.pump();
      expect(calls, [(identity, false)]);
    },
  );

  testWidgets('catalog search can select a profile-scoped identity', (
    tester,
  ) async {
    final calls = <(String, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScanInventoryIdentityReview(
            slots: [slot],
            catalog: catalog,
            onAssign: (_, identity, persist) async {
              calls.add((identity, persist));
            },
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'T2');
    await tester.pump();
    await tester.tap(find.text('Abydos 기술 노트 T2'));
    await tester.pump();
    await tester.tap(find.text('영구 승인'));
    await tester.pump();
    expect(calls, [('Item_Icon_SkillBook_Abydos_1', true)]);
  });

  group('R-25b-UI3 detail-check failure text', () {
    test('known codes map to an action, raw exception text never shows', () {
      final unknown = scanDetailReadErrorText(
        BackendRemoteException(
          code: 'inventory_selection_unknown',
          message: 'selection is not visible',
        ),
      );
      expect(unknown, startsWith('게임에서 이 칸을 찾아 고르지 못했습니다'));
      expect(unknown, endsWith('(inventory_selection_unknown)'));
      expect(unknown, isNot(contains('BackendRemoteException')));
      expect(
        scanDetailReadErrorText(
          BackendRemoteException(code: 'new_code', message: 'x'),
        ),
        '게임에서 상세 확인하지 못했습니다. 아래 후보에서 직접 골라 주십시오 (new_code)',
      );
      expect(
        scanDetailReadErrorText(StateError('검토 중인 후보가 바뀌었습니다.')),
        '검토 중인 후보가 바뀌었습니다.',
      );
      expect(
        scanDetailReadErrorText(StateError('session_not_found')),
        '스캔 세션이 사라졌습니다. 다시 스캔해 주십시오 (session_not_found)',
      );
      final timeout = scanDetailReadErrorText(
        TimeoutException('게임 상세 확인 시간이 초과됐습니다.'),
      );
      expect(timeout, isNot(contains('TimeoutException')));
      expect(timeout, contains('게임 창을 확인한 뒤 다시 눌러 주십시오'));
      for (final text in scanDetailReadErrorTexts.values) {
        expect(text, isNot(contains('Exception')));
      }
    });

    testWidgets('the card shows the readable text, not the exception', (
      tester,
    ) async {
      final observed = ScannerUnresolvedSlot(
        slot: 7,
        profile: InventoryScanProfile.equipment,
        width: 1280,
        height: 720,
        cropPng: slot.cropPng,
        candidates: const [],
        detailAvailable: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScanInventoryIdentityReview(
                slots: [observed],
                catalog: const [],
                onReadDetail: (_, _) async => throw BackendRemoteException(
                  code: 'inventory_selection_unknown',
                  message: 'selection is not visible',
                ),
                onAssign: (_, _, _) async {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('게임에서 상세 확인'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('상세 확인 실패 · 게임에서 이 칸을 찾아 고르지 못했습니다'),
        findsOneWidget,
      );
      expect(find.textContaining('BackendRemoteException'), findsNothing);
      expect(find.text('게임에서 상세 확인'), findsOneWidget);
    });
  });

  group('R-25b-UI4 leaving a detail check', () {
    ScannerUnresolvedSlot observed(ScannerUnresolvedSlot base) =>
        ScannerUnresolvedSlot(
          slot: 7,
          profile: InventoryScanProfile.equipment,
          width: 1280,
          height: 720,
          cropPng: base.cropPng,
          candidates: const [],
          detailAvailable: true,
        );

    Widget host(List<ScannerUnresolvedSlot> slots, ReadDetail read) =>
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScanInventoryIdentityReview(
                slots: slots,
                catalog: const [],
                onReadDetail: read,
                onAssign: (_, _, _) async {},
              ),
            ),
          ),
        );

    testWidgets('the card shows the wait note, and cancels the wait when '
        'the slot leaves or the card goes away', (tester) async {
      final target = observed(slot);
      final tokens = <ScannerDetailReadToken>[];
      final pending = <Completer<String>>[];
      Future<String> read(ScannerUnresolvedSlot _, ScannerDetailReadToken t) {
        tokens.add(t);
        final c = Completer<String>();
        pending.add(c);
        return c.future;
      }

      await tester.pumpWidget(host([target], read));
      await tester.tap(find.text('게임에서 상세 확인'));
      await tester.pump();
      expect(find.text('게임에서 확인 중…'), findsOneWidget);
      expect(find.text(scanDetailReadingNote), findsOneWidget);
      expect(tokens.single.cancelled, isFalse);

      // 칸이 빠진다(지정 · 다른 칸 선택): 기다림을 그만두고 오류를 보이지 않는다.
      await tester.pumpWidget(host(const [], read));
      expect(tokens.single.cancelled, isTrue);
      pending.single.completeError(const ScannerDetailReadCancelled());
      await tester.pumpAndSettle();
      expect(find.textContaining('상세 확인 실패'), findsNothing);
      expect(tester.takeException(), isNull);

      // 카드가 사라진다(검토 화면을 떠남).
      await tester.pumpWidget(host([target], read));
      await tester.tap(find.text('게임에서 상세 확인'));
      await tester.pump();
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(tokens.last.cancelled, isTrue);
      pending.last.completeError(const ScannerDetailReadCancelled());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('R-25b-UI5 while one slot reads, the other slot is locked and '
      'says why', (tester) async {
    ScannerUnresolvedSlot at(int index) => ScannerUnresolvedSlot(
      slot: index,
      profile: InventoryScanProfile.equipment,
      width: 1280,
      height: 720,
      cropPng: slot.cropPng,
      candidates: const [],
      detailAvailable: true,
    );
    final pending = Completer<String>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScanInventoryIdentityReview(
              slots: [at(3), at(4)],
              catalog: const [],
              onReadDetail: (_, _) => pending.future,
              onAssign: (_, _, _) async {},
            ),
          ),
        ),
      ),
    );
    expect(find.text(scanDetailOtherReadingNote), findsNothing);
    await tester.tap(find.text('게임에서 상세 확인').first);
    await tester.pump();
    expect(find.text(scanDetailOtherReadingNote), findsOneWidget);
    final note = find.byKey(const ValueKey('scan-identity-detail-locked-note'));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('inventory-unresolved-4')),
        matching: note,
      ),
      findsOneWidget,
    );
    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.every((field) => field.enabled == false), isTrue);
    pending.complete('barrel3');
    await tester.pumpAndSettle();
    expect(find.text(scanDetailOtherReadingNote), findsNothing);
    expect(
      tester
          .widgetList<TextField>(find.byType(TextField))
          .every((field) => field.enabled != false),
      isTrue,
    );
  });
}
