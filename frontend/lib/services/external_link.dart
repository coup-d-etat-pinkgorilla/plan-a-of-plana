// 공개 저장소 주소와 바깥 브라우저로 열기(CM 2026-11-24 20:42 — 공개 저장소가 정해졌다).
//
// - 여는 주소는 이 저장소 아래 https 주소뿐이다([isPublicRepositoryLink]). 그 밖의 주소는 열지 않는다.
// - Windows에서는 `explorer.exe <주소>`로 기본 브라우저에 넘긴다(새 패키지 없음). 파일 · 신고 내용을 보내지 않는다 —
//   신고 ZIP은 지금처럼 사용자가 새 글에 직접 끌어다 놓는다.
// - 시험은 [externalLinkOpener]를 바꿔 끼운다.
import 'dart:io';

/// 공개 저장소.
const publicRepositoryUrl =
    'https://github.com/coup-d-etat-pinkgorilla/plan-a-of-plana';

/// 스캔 문제 신고 새 글.
const publicIssuesNewUrl = '$publicRepositoryUrl/issues/new';

/// 도움말(저장소 설명서).
const publicHelpUrl = '$publicRepositoryUrl#readme';

/// [link]가 공개 저장소 아래 https 주소인가.
bool isPublicRepositoryLink(String link) {
  final uri = Uri.tryParse(link);
  final repository = Uri.parse(publicRepositoryUrl);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host == repository.host &&
      uri.userInfo.isEmpty &&
      !uri.hasPort &&
      (uri.path == repository.path ||
          uri.path.startsWith('${repository.path}/'));
}

/// 주소를 바깥 브라우저로 연다. 열지 못했으면 false.
typedef ExternalLinkOpener = Future<bool> Function(String link);

/// 앱이 쓰는 열기(시험은 바꿔 끼운다).
ExternalLinkOpener externalLinkOpener = _openWithShell;

Future<bool> _openWithShell(String link) async {
  if (!Platform.isWindows) return false;
  try {
    await Process.start('explorer.exe', [link], runInShell: false);
    return true;
  } on Object {
    return false;
  }
}

/// 공개 저장소 주소만 연다. 그 밖의 주소 · 실패는 false.
Future<bool> openPublicRepositoryLink(String link) async {
  if (!isPublicRepositoryLink(link)) return false;
  return externalLinkOpener(link);
}
