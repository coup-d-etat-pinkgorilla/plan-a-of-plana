// R-100(CM 2026-12-04 00:50 · 외부 테스터 ㉑): 다른 PC의 첫 실행은 백엔드가 앱을 조립하고 준비 자료를 확인하느라 첫
// 계정 읽기(`repository.profile.list`)가 일반 요청 제한(10초)을 넘을 수 있다. 셸이 고른 계정을 비우고 설정의 계정 줄이
// 시간 초과 원문을 보였다. 부르는 쪽이 한 번만 다시 묻는다(F1R2와 같은 규칙 — 공통 재시도를 두지 않는다): 일반 제한에서
// 시간 초과면 [slowStartRetryLimit]만큼 기다리는 첫 읽기 요청([RepositoryFirstReadService])으로 한 번 더. 첫 읽기를
// 지원하지 않는 서비스(Mock)는 일반 요청으로 한 번 더. 그 밖의 오류는 다시 묻지 않는다.
import 'dart:async';

import 'app_service.dart' show RepositoryFirstReadService;
import 'repository_service.dart';

/// R-100: 시간 초과 뒤 한 번 더 물을 때의 제한(제목 화면 첫 읽기 F1R2와 같은 30초).
const slowStartRetryLimit = Duration(seconds: 30);

Future<List<RepositoryProfile>> listProfilesAfterSlowStart(
  RepositoryService repository, {
  Duration retryLimit = slowStartRetryLimit,
}) async {
  try {
    return await repository.listProfiles();
  } on TimeoutException {
    final Object service = repository;
    if (service is RepositoryFirstReadService) {
      return service.listProfilesWithin(retryLimit);
    }
    return repository.listProfiles();
  }
}
