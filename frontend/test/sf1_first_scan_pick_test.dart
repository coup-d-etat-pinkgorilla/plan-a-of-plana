// SF1 ①(XB 실기 2026-11-04 01:32): 스캔 기록 0회 빈 상태(시안 Empty-Scan)의 '스캔 시작'은 사용자가 명시로 고른 종류 · 모드를
// 보존한다 — 오른쪽 전환으로 학생 1명을 고르면 보낸 start가 single, 아무것도 고르지 않았으면(기본 · 고른 종류 해제) full.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 빈 계정(스캔 기록 0) 그대로, 보낸 start(종류 · 학생 모드)만 기록한다.
class _StartRecorder extends MockAppService {
  final List<(ScannerKind, StudentScanMode, InventoryScanProfile?)> starts = [];

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) {
    starts.add((kind, studentScanMode, inventoryScanProfile));
    return super.startScannerSession(
      kind,
      targetId,
      profileId: profileId,
      studentScanMode: studentScanMode,
      inventoryScanProfile: inventoryScanProfile,
    );
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

ScanSessionController _controller(WidgetTester tester) => tester
    .widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false))
    .controller;

/// 빈 스캔 탭을 열고 '창 찾기' 패널로 창을 연결한다(시작 가능 상태).
Future<_StartRecorder> _openEmpty(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = _StartRecorder();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  expect(_key('scan-empty-guide'), findsOneWidget);
  await tester.tap(_key('scan-empty-find'));
  await tester.pumpAndSettle();
  await tester.tap(_key('home-connect-panel-row-mock-window'));
  await tester.pumpAndSettle();
  await tester.tap(_key('home-connect-panel-use'));
  await tester.pumpAndSettle();
  expect(_key('scan-empty-start'), findsOneWidget);
  return service;
}

Future<void> _startEmpty(WidgetTester tester) async {
  await tester.tap(_key('scan-empty-start'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('오른쪽 전환으로 학생 1명 → 시작: 보낸 start가 single(덮어쓰기 0)', (tester) async {
    final service = await _openEmpty(tester);
    expect(_controller(tester).pick.studentScanMode, StudentScanMode.full);
    await tester.tap(_key('scan-detail-switch'));
    await tester.pumpAndSettle();
    expect(_controller(tester).pick.studentScanMode, StudentScanMode.single);
    // 빈 상태가 그대로다(시작 버튼은 같은 자리).
    expect(_key('scan-empty-start'), findsOneWidget);
    await _startEmpty(tester);
    expect(service.starts, [
      (ScannerKind.student, StudentScanMode.single, null),
    ]);
    expect(_controller(tester).pick.studentScanMode, StudentScanMode.single);
  });

  testWidgets('아무것도 바꾸지 않고 시작: 기본 학생 전체(full)', (tester) async {
    final service = await _openEmpty(tester);
    await _startEmpty(tester);
    expect(service.starts, [(ScannerKind.student, StudentScanMode.full, null)]);
  });

  testWidgets('고른 종류를 모두 풀었으면(none) 기본 학생 전체(full)', (tester) async {
    final service = await _openEmpty(tester);
    _controller(tester).clearPick();
    await tester.pumpAndSettle();
    expect(_controller(tester).pick.isNone, isTrue);
    await _startEmpty(tester);
    expect(service.starts, [(ScannerKind.student, StudentScanMode.full, null)]);
  });

  testWidgets('1명 → 전체로 다시 바꾸면 full(마지막 명시 선택)', (tester) async {
    final service = await _openEmpty(tester);
    await tester.tap(_key('scan-detail-switch'));
    await tester.pumpAndSettle();
    await tester.tap(_key('scan-detail-switch'));
    await tester.pumpAndSettle();
    expect(_controller(tester).pick.studentScanMode, StudentScanMode.full);
    await _startEmpty(tester);
    expect(service.starts, [(ScannerKind.student, StudentScanMode.full, null)]);
  });
}
