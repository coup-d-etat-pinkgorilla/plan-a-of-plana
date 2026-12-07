// R-105 B-1 (CM 2026-12-04 14:00 · EV ui-scale.md 5절): 머리 띠 · 탭 줄이 섹션과 같은 비율로 줄고, 글자 배율은 1배에서 멈춘다.
// 앱이 쓰는 논리 크기 7개(1366×768 · 1920×1080 · 노트북 배율 · 4K 배율) × Windows 텍스트 크기 1.0 · 1.3 × 상단 탭 전부에서
// 넘침 오류가 없어야 한다. 기준은 개발 PC 2560×1440 · 100%(앱 2560×1369 이상이면 배율 1 — golden 그대로).
//
// 사진: R105_MATRIX_SHOTS=<폴더>를 주고 이 파일만 돌리면 경우마다 PNG를 그 폴더에 남긴다(관문에서는 남기지 않는다).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _sizes = <Size>[
  Size(1366, 697), // 1366×768 · 100%
  Size(1920, 1009), // 1920×1080 · 100% (4K · 200%)
  Size(1536, 793), // 1920×1080 · 125%
  Size(1280, 649), // 1920×1080 · 150%
  Size(2048, 1081), // 2560×1440 · 125%
  Size(1707, 889), // 2560×1440 · 150%
  Size(2560, 1369), // 2560×1440 · 100% (4K · 150%) — 기준
  // 16:10 — 레일 · 목록 폭은 창 폭을 따르므로 머리 띠는 덜 준다.
  Size(1920, 1129), // 1920×1200 · 100%
  Size(1536, 889), // 1920×1200 · 125%
  Size(1280, 729), // 1920×1200 · 150%
  Size(1440, 900), // 시험 창(home_app_shell)
];

const _textScales = <double>[1.0, 1.3];

final _shots = Platform.environment['R105_MATRIX_SHOTS'];

Future<void> _shoot(WidgetTester tester, String name) async {
  final folder = _shots;
  if (folder == null || folder.isEmpty) return;
  final view = tester.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & view.size);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$folder${Platform.pathSeparator}$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  test('the header scale follows the app height between 0.4 and 1', () {
    expect(shellReferenceHeight, closeTo(1366.83, 0.01));
    // 기준 이상이면 1(golden 2560×1392 그대로).
    expect(shellHeaderScale(2560, 1369), 1.0);
    expect(shellHeaderScale(2560, 1392), 1.0);
    // 16:9: 앱 높이 비율 그대로.
    expect(
      shellHeaderScale(1366, 697),
      closeTo(697 / shellReferenceHeight, 1e-12),
    );
    expect(shellHeaderScale(1280, 649), closeTo(0.4748, 1e-4));
    // 16:10: 섹션 배율이 폭 비율(또는 예전 배율)을 넘지 않게 — 1440×900은 예전 배치(머리 띠 1배) 그대로.
    expect(shellHeaderScale(1440, 900), 1.0);
    final s1536 = shellHeaderScale(1536, 889);
    expect(s1536, lessThan(1.0));
    expect(
      (889 - 184 * s1536) / (shellReferenceHeight - 184),
      closeTo(1536 / 2560, 1e-12),
    );
    expect(shellHeaderScale(1280, 300), 0.4);
    expect(shellHeaderScale(1280, double.infinity), 1.0);
    expect(appMaxTextScale, 1.0);
  });

  for (final size in _sizes) {
    for (final textScale in _textScales) {
      final label =
          '${size.width.toInt()}x${size.height.toInt()} text ${textScale.toStringAsFixed(1)}';
      testWidgets('$label: every top tab draws without overflow', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final service = MockAppService();
        addTearDown(service.dispose);
        await tester.pumpWidget(BAPlannerApp(service: service));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 머리 띠는 앱 높이 비율로 준다(170 + 위 여백 14 = 184가 1배).
        final scale = shellHeaderScale(size.width, size.height);
        final header = tester.getRect(
          find.byKey(const ValueKey('page-header-surface')),
        );
        expect(header.height, closeTo(170 * scale, 0.5));
        expect(header.top, closeTo(14 * scale, 0.5));
        // Windows 텍스트 크기 1.3도 앱 안에서는 1배다.
        final context = tester.element(
          find.byKey(const ValueKey('page-header-surface')),
        );
        expect(MediaQuery.textScalerOf(context).scale(10), 10);

        for (final section in AppSection.primary) {
          await tester.tap(find.byKey(ValueKey('top-tab-${section.name}')));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '$label · ${section.name}',
          );
          await _shoot(
            tester,
            '${size.width.toInt()}x${size.height.toInt()}'
            '-t${(textScale * 10).round()}-${section.name}',
          );
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
