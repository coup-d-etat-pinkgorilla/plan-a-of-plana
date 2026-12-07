// AW-02 ③ (⑭, CM 11-29 19:35 · 23:58): 앱 안에서 라이선스 전문을 연다. 이 앱의 코드는 MIT이고(전문은 고지 파일 끝),
// 함께 배포한 구성요소의 고지 · 전문(LGPL 2.1 · CC BY 4.0 · SIL OFL 1.1)은 앱 자산으로 들어 있다. Flutter 엔진 · 패키지의
// 라이선스(엔진의 대체 루트 인증서 자료 MPL 2.0 전문 포함)는 Flutter가 만든 NOTICES를 Flutter 라이선스 화면으로 연다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../app/theme.dart';

@immutable
class LicenseDocument {
  const LicenseDocument({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.asset,
  });

  final String id;
  final String title;
  final String subtitle;
  final String asset;
}

/// 앱 자산으로 든 고지 · 전문(포장이 고지 파일 · LGPL · GCC 예외 · GPL · CC BY를 검사한다 — `backend/tools/package_release.py`).
const licenseDocuments = <LicenseDocument>[
  LicenseDocument(
    id: 'third-party-notices',
    title: '함께 배포한 구성요소 고지 · 이 앱의 MIT 라이선스',
    subtitle: '구성요소별 라이선스와 전문 위치 · 끝에 이 앱의 MIT 라이선스 전문',
    asset: 'assets/licenses/THIRD-PARTY-NOTICES.txt',
  ),
  LicenseDocument(
    id: 'lgpl-2.1',
    title: 'GNU LGPL 2.1 전문',
    subtitle: 'Pillow가 함께 싣는 FriBiDi 로더(fribidi-shim)',
    asset: 'assets/licenses/LGPL-2.1.txt',
  ),
  // ⑮ AW-02 ③(CM 11-30 09:30): NumPy의 OpenBLAS DLL에 정적 연결된 GCC 런타임의 예외 · GPL 전문
  // (NumPy가 함께 싣는 LICENSE.txt의 본문 그대로).
  LicenseDocument(
    id: 'gcc-exception-3.1',
    title: 'GCC 런타임 라이브러리 예외 3.1 전문',
    subtitle: 'NumPy의 OpenBLAS DLL에 들어 있는 GCC 런타임',
    asset: 'assets/licenses/GCC-exception-3.1.txt',
  ),
  LicenseDocument(
    id: 'gpl-3.0',
    title: 'GNU GPL 3.0 전문',
    subtitle: '같은 GCC 런타임(GPL 3.0 이상 + 위 예외)',
    asset: 'assets/licenses/GPL-3.0.txt',
  ),
  LicenseDocument(
    id: 'cc-by-4.0',
    title: 'CC BY 4.0 전문',
    subtitle: 'Material Icons 글꼴(Google)',
    asset: 'assets/licenses/MaterialIcons-CC-BY-4.0.txt',
  ),
  LicenseDocument(
    id: 'ofl-1.1',
    title: 'SIL Open Font License 1.1 전문',
    subtitle: 'Pretendard 글꼴',
    asset: 'assets/licenses/Pretendard-OFL.txt',
  ),
];

const licenseFlutterTitle = 'Flutter 엔진 · 패키지 라이선스';
const licenseFlutterSubtitle =
    'Flutter가 만든 고지(NOTICES) · 엔진의 대체 루트 인증서 자료(MPL 2.0) 전문 포함';
const licenseDialogTitle = '라이선스';
const licenseDialogIntro =
    '이 앱의 코드는 MIT 라이선스입니다. MIT 라이선스는 이 앱의 코드에만 적용되고, 함께 배포한 구성요소는 각자의 라이선스를 따릅니다.';
const licenseLoadFailedText = '이 문서를 읽지 못했습니다. 설치 폴더의 같은 파일을 열어 주십시오.';

/// 설정 줄 글자.
const settingsLicenseTitle = '라이선스';
const settingsLicenseDescription = '이 앱은 MIT 라이선스 · 함께 배포한 구성요소의 고지와 전문';

/// 라이선스 목록을 연다.
Future<void> showLicenseDocuments(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => const LicenseDocumentsDialog(),
);

class LicenseDocumentsDialog extends StatelessWidget {
  const LicenseDocumentsDialog({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('license-documents'),
    title: const Text(licenseDialogTitle),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              licenseDialogIntro,
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            for (final document in licenseDocuments)
              ListTile(
                key: ValueKey('license-document-${document.id}'),
                leading: const Icon(Icons.description_outlined),
                title: Text(document.title),
                subtitle: Text(document.subtitle),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => LicenseTextDialog(document: document),
                ),
              ),
            ListTile(
              key: const ValueKey('license-document-flutter'),
              leading: const Icon(Icons.open_in_new),
              title: const Text(licenseFlutterTitle),
              subtitle: const Text(licenseFlutterSubtitle),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Plan A of Plana',
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('license-documents-close'),
        onPressed: () => Navigator.pop(context),
        child: const Text('닫기'),
      ),
    ],
  );
}

/// 한 문서의 전문(고를 수 있는 글자 · 스크롤).
class LicenseTextDialog extends StatelessWidget {
  const LicenseTextDialog({super.key, required this.document, this.load});

  final LicenseDocument document;

  /// 시험용 읽기(기본은 앱 자산).
  final Future<String> Function(String asset)? load;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: ValueKey('license-text-${document.id}'),
    title: Text(document.title),
    content: SizedBox(
      width: 720,
      height: 520,
      child: FutureBuilder<String>(
        future: (load ?? rootBundle.loadString)(document.asset),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text(licenseLoadFailedText));
          }
          final text = snapshot.data;
          if (text == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return Scrollbar(
            thumbVisibility: true,
            child: SingleChildScrollView(
              child: SelectableText(
                text,
                key: ValueKey('license-text-body-${document.id}'),
                style: const TextStyle(fontSize: 12, height: 1.45),
              ),
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('닫기'),
      ),
    ],
  );
}
