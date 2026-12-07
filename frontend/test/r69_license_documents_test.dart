// ⑭ AW-02 ③(CM 11-29 19:35 · 23:58): 앱 안에서 라이선스 전문을 연다 — 이 앱의 MIT(고지 파일 끝) · 함께 배포한 구성요소의
// 고지와 전문 · Flutter 라이선스(엔진의 대체 루트 인증서 자료 MPL 2.0 포함). 자산이 실제로 들어 있고, 목록에서 열린다.
import 'dart:convert';

import 'package:ba_planner_v7/ui/settings/license_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<String> _asset(String path) async {
  // loadString은 큰 자산을 isolate로 디코드해 시험 시계에서 멈추므로 bytes를 직접 읽는다.
  final data = await rootBundle.load(path);
  return utf8.decode(data.buffer.asUint8List());
}

void main() {
  testWidgets('목록의 문서는 모두 앱 자산이고 고지에는 MIT 전문 · MPL 2.0 항목이 있다', (tester) async {
    await tester.runAsync(() async {
      expect(licenseDocuments.map((d) => d.asset).toSet(), hasLength(licenseDocuments.length));
      for (final document in licenseDocuments) {
        expect((await _asset(document.asset)).trim(), isNotEmpty, reason: document.asset);
      }
      final notices = await _asset('assets/licenses/THIRD-PARTY-NOTICES.txt');
      expect(notices, contains('Permission is hereby granted, free of charge'));
      expect(notices, contains('License: MPL-2.0'));
      expect(notices, contains('fallback_root_certificates'));
      expect(await _asset('assets/licenses/LGPL-2.1.txt'), contains('GNU LESSER GENERAL PUBLIC LICENSE'));
      expect(await _asset('assets/licenses/MaterialIcons-CC-BY-4.0.txt'), contains('Attribution 4.0 International'));
      // ⑮ AW-02 ③: NumPy OpenBLAS DLL의 GCC 런타임 — 예외 3.1 · GPL 3.0 전문을 앱에서 연다.
      final gcc = await _asset('assets/licenses/GCC-exception-3.1.txt');
      expect(gcc, startsWith('GCC RUNTIME LIBRARY EXCEPTION'));
      expect(gcc, contains('Version 3.1, 31 March 2009'));
      final gpl = await _asset('assets/licenses/GPL-3.0.txt');
      expect(gpl, contains('GNU GENERAL PUBLIC LICENSE'));
      expect(gpl, contains('Version 3, 29 June 2007'));
      expect(gpl, contains('END OF TERMS AND CONDITIONS'));
      expect(notices, contains('GCC-exception-3.1.txt and GPL-3.0.txt'));
      expect(
        licenseDocuments.map((d) => d.asset),
        containsAll(['assets/licenses/GCC-exception-3.1.txt', 'assets/licenses/GPL-3.0.txt']),
      );
    });
  });

  testWidgets('설정의 라이선스 목록에서 전문 · Flutter 라이선스를 연다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showLicenseDocuments(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('license-documents')), findsOneWidget);
    expect(find.text(licenseDialogIntro), findsOneWidget);
    for (final document in licenseDocuments) {
      expect(find.byKey(ValueKey('license-document-${document.id}')), findsOneWidget);
    }
    expect(find.text(licenseFlutterTitle), findsOneWidget);

    // 한 문서의 전문(시험용 읽기).
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LicenseTextDialog(
            document: licenseDocuments[1],
            load: (asset) async => 'GNU LESSER GENERAL PUBLIC LICENSE · $asset',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('GNU LESSER GENERAL PUBLIC LICENSE · assets/licenses/LGPL-2.1.txt'),
      findsOneWidget,
    );

    // 읽지 못하면 설치 폴더 안내.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LicenseTextDialog(
            document: licenseDocuments[2],
            load: (asset) async => throw const FormatException('missing'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(licenseLoadFailedText), findsOneWidget);
  });
}
