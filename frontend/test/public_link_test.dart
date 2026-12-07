// 공개 저장소(CM 2026-11-24 20:42): 앱이 여는 링크는 그 저장소 아래 https 주소뿐이다.
import 'package:ba_planner_v7/services/external_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('public links open only under the public repository', () async {
    final opened = <String>[];
    final previous = externalLinkOpener;
    externalLinkOpener = (link) async {
      opened.add(link);
      return true;
    };
    addTearDown(() => externalLinkOpener = previous);
    for (final link in [
      publicRepositoryUrl,
      publicIssuesNewUrl,
      publicHelpUrl,
    ]) {
      expect(isPublicRepositoryLink(link), isTrue, reason: link);
      expect(await openPublicRepositoryLink(link), isTrue);
    }
    for (final link in [
      'http://github.com/coup-d-etat-pinkgorilla/plan-a-of-plana',
      'https://github.com/coup-d-etat-pinkgorilla/plan-a-of-plana-evil',
      'https://github.com/someone-else/plan-a-of-plana',
      'https://example.com/coup-d-etat-pinkgorilla/plan-a-of-plana',
      'https://user@github.com/coup-d-etat-pinkgorilla/plan-a-of-plana',
      'file:///C:/Windows/notepad.exe',
    ]) {
      expect(isPublicRepositoryLink(link), isFalse, reason: link);
      expect(await openPublicRepositoryLink(link), isFalse, reason: link);
    }
    expect(opened, [publicRepositoryUrl, publicIssuesNewUrl, publicHelpUrl]);
  });
}
