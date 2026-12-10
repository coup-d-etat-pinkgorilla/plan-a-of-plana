// 첫 실행 ①~③(F3b)의 판단 규칙과 문구표. 화면은 `first_run_modal.dart`가 그린다.
//
// - 언제 뜨나([decideFirstRun]): 새 저장소 없이 지금 상태(계정 목록 · `assets.prepare.status`의 cache.state)에서만 판단한다.
//   계정이 없으면 ①부터, 계정이 있고 캐시가 missing · stale · invalid면 ②만. 나머지는 띄우지 않는다.
//   ㉕-c R3: 캐시는 쓸 수 있고 화면 그림(`ui_images`)만 stale이어도 ②만(한 번 다시 준비 — [firstRunUiImagesOnlyStale]).
// - 진행 수(contracts/asset-preparation-v1): 단위는 번들이다. total이 null이면 분모 · % · 남은 시간을 숨긴다. 작업 전체의
//   고정 분모(예: 1,330 · 시안 예시 2,400)는 만들지 않는다. 결과 수의 null은 '—'(0으로 바꾸지 않음).
// - 알파-1(D-ALPHA-SPLIT)은 인식 캐시만 준비한다: 단계 줄은 아이템 아이콘(icons) · 스캔용 그림(sprites) · 글꼴(fonts)
//   셋이다. 시안의 학생 초상 · 엘레프 줄(화면 그림, 알파-2 F5b)은 그리지 않는다.
// - F2N(스캐너 필수 인식 자료 `native` · catalog 단계): 해독 · 보관은 늘 하고, 보이는 것은 [firstRunShowsNative] 한 곳이
//   정한다. 알파-1은 꺼 두었고, 1.0(그림 없는 설치본)은 켠다(아래 스위치 주석).
// - X2AA(프라나 그림 `plana` 단계, 사용자 결정 2026-10-31): status에 `plana`가 있거나 작업이 plana 단계를 낸 때만 단계 줄
//   '프라나 그림'을 더한다(없으면 화면 그대로). 그림이 없거나 맞지 않아도 실패로 세지 않는다 — plana 사유만의 partial은
//   완료로 보이고, 사유는 그 줄에만 적는다(상단 안내 · 결과 줄 · 다시 시도 강조에 쓰지 않는다).
// - R-13 2단계(사용자 결정 2026-11-24 ① · ② (a)): status에 `ui_images`가 있거나 작업이 `ui_images` 단계를 낸 때 마지막 줄
//   '화면 그림'을 더한다. 화면 그림만 빠진 partial(`ui_assets_missing`)은 완료로 보이고, 사유는 그 줄에만 적는다 — 그림 자리는
//   이름 첫 글자 판으로 보이고 설정 → 그림 다시 준비에서 다시 만들 수 있다([firstRunUiImagesLine]).
// - X2Z(사용자 결정 2026-10-31 20:19): 결과 줄 · 합계 문구의 수에서 프라나 그림 수를 뺀다([firstRunOutcomeWithoutPlana]).
//   백엔드 합계는 계약대로(plana 2가 더해진 값) 그대로 받고 화면에서만 뺀다.
import 'package:flutter/widgets.dart';

import '../../services/asset_preparation_service.dart';
import '../../services/repository_service.dart';
import 'asset_preparation_controller.dart' show AssetPreparationOutcome;

/// 첫 실행 모달을 켜는 방식(사용자 결정 2026-10-21: 기본은 끄고 `main.dart`가 실제 앱만 켠다).
enum FirstRunLaunch {
  /// 띄우지 않는다(시험 · golden 기본).
  off,

  /// [decideFirstRun] 규칙대로.
  auto,

  /// 계정이 있어도 ①부터(검수용 `--dart-define=BA_PLANNER_FIRST_RUN=full`).
  full;

  /// `BA_PLANNER_FIRST_RUN` 값(`off` · `full`, 그 밖은 [auto]).
  static FirstRunLaunch fromDefine(String value) => switch (value.trim()) {
    'off' => FirstRunLaunch.off,
    'full' => FirstRunLaunch.full,
    _ => FirstRunLaunch.auto,
  };
}

/// 모달이 어디서 시작하는가.
enum FirstRunEntry {
  /// ① 게임 설치 찾기 → ② 이미지 준비 → ③ 계정 만들기.
  full,

  /// ②만(계정은 있고 준비가 필요할 때 — 시안 "변형 · 게임 업데이트 뒤 앱 시작 때 ②만").
  imagesOnly,
}

/// 모달 안의 단계.
enum FirstRunStep { game, images, account }

/// ③ "만들고 튜토리얼 시작" 뒤에 부르는 자리(F3c 입력). [account]는 방금 만들고 고른 첫 계정이다.
typedef FirstRunTutorialStarter =
    void Function(BuildContext context, RepositoryProfile account);

/// ②만을 띄우는 캐시 상태.
const firstRunImagesOnlyCacheStates = {
  AssetCacheState.missing,
  AssetCacheState.stale,
  AssetCacheState.invalid,
};

/// 첫 실행 모달을 띄울지 정한다. null = 띄우지 않음.
///
/// [hasAccount]는 계정 목록을 읽은 결과다(읽지 못했으면 이 함수를 부르지 않는다). [cache]는 준비 status를 읽지 못했으면
/// null이다.
FirstRunEntry? decideFirstRun({
  required FirstRunLaunch launch,
  required bool hasAccount,
  required AssetCacheState? cache,
  AssetUiImagesState? uiImages,
}) {
  switch (launch) {
    case FirstRunLaunch.off:
      return null;
    case FirstRunLaunch.full:
      return FirstRunEntry.full;
    case FirstRunLaunch.auto:
      if (!hasAccount) return FirstRunEntry.full;
      if (cache != null && firstRunImagesOnlyCacheStates.contains(cache)) {
        return FirstRunEntry.imagesOnly;
      }
      if (firstRunUiImagesOnlyStale(cache: cache, uiImages: uiImages)) {
        return FirstRunEntry.imagesOnly;
      }
      return null;
  }
}

/// R3 (EV 12-07 18:52 · CM 12-08 01:50 ㉕-c): 인식 캐시는 쓸 수 있는데 화면 그림 세대만 `stale`이다(초상 팩이 들어옴 ·
/// 그림 규칙이 바뀜). 앱은 `stale` 동안 세대를 걸지 않아 게임 그림이 모두 이름 판이므로(`game_art_sources.dart`
/// `GameArtController.refresh`) 앱을 시작할 때 ②만으로 '그림 다시 준비'를 저절로 한 번 연다 — 앱 시작 때라 저장하지 않은
/// 스캔 결과가 없다(R-102). missing · invalid · partial은 넣지 않는다(건너뛴 사용자를 시작마다 붙잡지 않는다 — 설정
/// '그림 다시 준비' 줄이 그대로 안내한다).
bool firstRunUiImagesOnlyStale({
  required AssetCacheState? cache,
  required AssetUiImagesState? uiImages,
}) =>
    uiImages == AssetUiImagesState.stale &&
    cache != null &&
    !firstRunImagesOnlyCacheStates.contains(cache);

// --- 문구 ---------------------------------------------------------------

const firstRunTitle = '첫 실행 준비';
const firstRunInfoText =
    '플래너를 처음 열 때 한 번만 나옵니다. 언제든 건너뛸 수 있고, 설정에서 다시 열 수 있습니다.';
// 1.0.1(MMC 14:54 R2): 플래너 업데이트(인식 그림 PIN · 레시피 · rarity)도 같은 다시 준비를 부른다 — 1.0.1이 그 첫 판이다.
const firstRunUpdateTitle = '게임이나 플래너가 업데이트되어 이미지를 다시 준비합니다';
const firstRunUpdateInfoText =
    '바뀐 그림만 다시 만듭니다. 기다리는 동안 다른 탭은 열리지 않지만 건너뛸 수 있습니다.';
const firstRunSkipNote = '설정에서 다시 열 수 있습니다';

/// R3(㉕-c): 화면 그림만 다시 만드는 ②만의 제목 · 안내([firstRunUiImagesOnlyStale] — 워커 문구).
const firstRunUiRefreshTitle = '새 그림 자료가 들어와 화면 그림을 다시 준비합니다';
const firstRunUiRefreshInfoText =
    '다시 준비가 끝날 때까지 게임 그림 자리는 이름 판으로 보입니다. 기다리는 동안 다른 탭은 열리지 않지만 건너뛸 수 있습니다.';

/// 타이틀 첫 실행 ①의 건너뛰기 안내(F1R2, 사용자 결정 2026-10-27: ① 건너뛰기 → ③, ②는 건너뜀 — 워커 문구).
const firstRunGameSkipNote = '계정 만들기로 넘어갑니다 · 그림 준비는 나중에 설정에서 합니다';

/// 단계 표시에서 건너뛴 ②의 꼬리 글자(F1R2 — 워커 문구).
const firstRunStepSkippedLabel = '건너뜀';

/// ② 단계 줄: 작업이 그 단계 전에 끝났다(실패 · 취소 — F1R 발견 4, 워커 문구). 아직 시작 전은 '대기'.
const firstRunStageNotRunLabel = '진행 안 함';

/// ① 설명 둘째 줄(F3e, F3b 발견 2 CF 문구 — 알파-1은 화면 그림을 번들로 두고 인식 캐시만 준비한다).
// 알파-2(F5b) 시안 문구: '학생 · 아이템 그림은 이 PC의 게임 설치본에서 가져옵니다 — 플래너 배포본에는 그림이 들어 있지 않습니다.'
const firstRunArtSourceNote = '스캔이 게임 화면을 알아보는 데 쓸 그림을 이 PC의 게임 설치본에서 준비합니다.';

const firstRunStepLabels = {
  FirstRunStep.game: '게임 설치 찾기',
  FirstRunStep.images: '이미지 준비',
  FirstRunStep.account: '계정 만들기',
};

/// 폴더를 쓸 수 없는 이유 → (칩, 설명 첫 문장). 시안 문구는 `game_dir_not_found`뿐이고 나머지는 같은 말투로 만들었다.
const firstRunGameDirReasonTexts =
    <AssetGameDirReason, ({String chip, String sentence})>{
      AssetGameDirReason.gameDirNotFound: (
        chip: '찾지 못함',
        sentence: '설치 폴더를 찾지 못했습니다.',
      ),
      AssetGameDirReason.notBlueArchive: (
        chip: '게임 폴더 아님',
        sentence: '이 폴더에는 블루 아카이브가 설치되어 있지 않습니다.',
      ),
      AssetGameDirReason.catalogMissing: (
        chip: '게임 파일 없음',
        sentence: '게임 파일 목록이 없습니다.',
      ),
      AssetGameDirReason.catalogInvalid: (
        chip: '게임 파일 확인 실패',
        sentence: '게임 파일 목록을 읽지 못했습니다.',
      ),
      AssetGameDirReason.bundleRevisionMissing: (
        chip: '게임 버전 없음',
        sentence: '게임 버전 정보가 없습니다.',
      ),
      AssetGameDirReason.bundleRevisionInvalid: (
        chip: '게임 버전 확인 실패',
        sentence: '게임 버전 정보를 읽지 못했습니다.',
      ),
      AssetGameDirReason.bundleRevisionMismatch: (
        chip: '게임 버전 다름',
        sentence: '게임 파일의 버전이 서로 다릅니다.',
      ),
      AssetGameDirReason.gameDirUnreadable: (
        chip: '폴더 읽기 실패',
        sentence: '설치 폴더를 읽지 못했습니다.',
      ),
    };

/// 폴더 이유 뒤에 붙는 안내. 폴더를 잘못 고른 이유는 경로 안내(시안), 게임 파일 문제는 업데이트 안내.
String firstRunGameDirGuide(AssetGameDirReason reason) => switch (reason) {
  AssetGameDirReason.gameDirNotFound ||
  AssetGameDirReason.notBlueArchive ||
  AssetGameDirReason.gameDirUnreadable =>
    'Steam → 게임 → 관리 → 로컬 파일 보기로 연 경로를 넣어 주십시오.',
  _ => '게임을 실행해 업데이트를 마친 뒤 다시 지정해 주십시오.',
};

/// ① 못 찾았을 때 설명 첫 줄(이유 문장 + 안내).
String firstRunGameDirLead(AssetGameDirReason reason) =>
    '${firstRunGameDirReasonTexts[reason]!.sentence} ${firstRunGameDirGuide(reason)}';

/// 준비 요청이 거절된 코드 → 문구(시안 없음).
String firstRunPrepareErrorText(
  AssetPrepareErrorCode code,
  AssetGameDirReason? reason,
) => switch (code) {
  AssetPrepareErrorCode.scannerBusy =>
    '스캔 중에는 그림을 준비할 수 없습니다. 스캔을 끝낸 뒤 다시 시도해 주십시오.',
  AssetPrepareErrorCode.busy => '그림 준비가 이미 진행 중입니다.',
  AssetPrepareErrorCode.invalidGameDir =>
    reason == null
        ? '게임 설치 폴더를 쓸 수 없습니다.'
        : firstRunGameDirReasonTexts[reason]!.sentence,
  AssetPrepareErrorCode.unavailable => '이 연결에서는 그림을 준비할 수 없습니다.',
  AssetPrepareErrorCode.jobNotFound => '준비 작업을 찾지 못했습니다. 다시 시도해 주십시오.',
  AssetPrepareErrorCode.ioError => '준비 상태 파일을 읽거나 쓰지 못했습니다.',
  AssetPrepareErrorCode.invalidPayload => '요청을 보내지 못했습니다.',
  // R-28: 해상도 준비는 스캔 화면에서만 보낸다 — 첫 준비 · 설정에 오는 일은 없지만 문구는 둔다.
  AssetPrepareErrorCode.unsupportedAspectRatio =>
    '게임 창 비율이 16:9가 아니라 이 크기의 인식 자료를 준비할 수 없습니다.',
};

// --- F2N 스캐너 필수 인식 자료 표시 스위치 -----------------------------------
//
// CM D-ALPHA-RECOG(사용자 승인 2026-10-26 08:10): 알파-1은 인식 pack을 번들하므로 첫 실행 ② · 설정 '그림 다시 준비'는 보조
// 자료(아이콘 · 스캔용 그림 · 글꼴) 준비 중 / 완료만 보인다. 이 스위치가 꺼져 있으면 숨기는 것:
//   - ② 단계 줄의 catalog 줄(인식 자료)과 catalog 단계의 파일 수(진행 중이면 '마무리하는 중'으로만),
//   - status `native` 수 줄(② · 설정),
//   - 사유 `native_assets_missing` 문구와 그 때문의 partial 안내 — 추출이 다 됐으면 ②는 완료로 보인다(실패 · 다시 시도
//     아님. 번들 pack이 있으면 XB가 catalog를 complete로 알린다).
// 해독 · 상태 보관(`AssetPreparationViewState.native`, 작업 단위 · 사유)은 스위치와 무관하다. 스캔 탭의 선차단 안내
// (`asset_manifest_invalid`)도 스위치와 무관하게 보인다.
// R-19-FIRST-RUN-UI(XB 11-23): 1.0 그림 없는 설치본은 필수 인식 자료(약 3,379개)를 이 PC에서 만들고, 가장 오래 걸리는 단계가
// catalog다. 그래서 켠다 — ② 단계 줄의 네 번째 줄 '필수 인식 자료'(프라나를 준비하는 배포에서는 '프라나 그림' 줄 다음)와
// 그 파일 수 · native 줄 · native 때문의 partial 안내(스캔 불가)가 보인다(XB 인계 cf-handoff-v2 "native 안내 표시").
const firstRunNativeDisplayDefault = true;

/// 시험만 쓴다(켬 · 끔 확인). null이면 [firstRunNativeDisplayDefault].
@visibleForTesting
bool? debugFirstRunShowsNativeOverride;

/// 스캐너 필수 인식 자료를 보이는가(알파-1 false, 1.0 true).
bool get firstRunShowsNative =>
    debugFirstRunShowsNativeOverride ?? firstRunNativeDisplayDefault;

/// 알파-1 단계 줄(D-ALPHA-SPLIT): 화면 그림(학생 초상 · 엘레프) 줄은 없다.
const firstRunStageRows = [
  AssetPrepareStage.icons,
  AssetPrepareStage.sprites,
  AssetPrepareStage.fonts,
];

/// 보이는 단계 줄: 스위치를 켜면 catalog(인식 자료) 줄이 뒤에 붙는다.
List<AssetPrepareStage> get firstRunVisibleStageRows => firstRunShowsNative
    ? const [...firstRunStageRows, AssetPrepareStage.catalog]
    : firstRunStageRows;

/// X2AA: [plana]면 '프라나 그림' 줄을 추출 세 줄 뒤(작업 순서대로 catalog 앞)에 넣는다. R-13: [uiImages]면 '화면 그림' 줄을
/// 마지막(작업 순서대로 인식 · 프라나 뒤)에 넣는다.
List<AssetPrepareStage> firstRunStageRowsWith({
  required bool plana,
  bool uiImages = false,
}) => [
  ...firstRunStageRows,
  if (plana) AssetPrepareStage.plana,
  if (firstRunShowsNative) AssetPrepareStage.catalog,
  if (uiImages) AssetPrepareStage.uiImages,
];

const firstRunStageNames = {
  AssetPrepareStage.icons: '아이템 아이콘',
  AssetPrepareStage.sprites: '스캔용 그림',
  AssetPrepareStage.fonts: '글꼴',
  AssetPrepareStage.catalog: '필수 인식 자료',
  AssetPrepareStage.plana: '프라나 그림',
  AssetPrepareStage.uiImages: '화면 그림',
};

/// 진행 설명(시안 "아이템 아이콘을 만드는 중").
const firstRunStageActivity = {
  AssetPrepareStage.validating: '게임 버전을 확인하는 중',
  AssetPrepareStage.icons: '아이템 아이콘을 만드는 중',
  AssetPrepareStage.sprites: '스캔용 그림을 만드는 중',
  AssetPrepareStage.fonts: '글꼴을 만드는 중',
  AssetPrepareStage.catalog: '스캔 인식 자료를 확인하는 중',
  AssetPrepareStage.complete: '마무리하는 중',
  // R-44(사용자 11-28 19:3x): 준비가 37 ~ 66초로 길어져 튜토리얼 대기 문구와 같은 말로 쓴다.
  AssetPrepareStage.plana: '프라나가 나올 준비를 하는 중',

  /// R-13: 화면 그림 세대 준비(인식 · 프라나 뒤). 단계 줄은 따로 두지 않는다.
  AssetPrepareStage.uiImages: '화면 그림을 준비하는 중',
};

/// 보이는 진행 설명. 스위치가 꺼져 있으면 catalog 단계는 마무리로 보인다.
String firstRunShownActivity(AssetPrepareStage stage) =>
    firstRunStageActivity[stage == AssetPrepareStage.catalog &&
            !firstRunShowsNative
        ? AssetPrepareStage.complete
        : stage]!;

/// ㉕-d D4(CF 12-08 21:20): 같은 진행 값(단계 · 수 · 전체)이 이만큼 그대로면 진행 글에 지금 하는 일과 초를 덧붙인다.
const firstRunStallAfter = Duration(seconds: 5);

/// ㉕-d D4: 진행 글 — [stalled]가 [firstRunStallAfter] 이상이면 '같은 단계를 처리하는 중 · N초'(1분부터 'M분 S초', S가
/// 0이면 'M분')를 덧붙인다(멈춘 것처럼 보이지 않게 — 실패 글이 아니다). 초는 내림이다.
String firstRunStallCaption(String caption, Duration stalled) {
  if (stalled < firstRunStallAfter) return caption;
  final minutes = stalled.inMinutes;
  final seconds = stalled.inSeconds % 60;
  final elapsed = minutes == 0
      ? '$seconds초'
      : seconds == 0
      ? '$minutes분'
      : '$minutes분 $seconds초';
  return '$caption · 같은 단계를 처리하는 중 · $elapsed';
}

/// 진행 수를 보이는가(스위치가 꺼져 있으면 catalog 단계의 파일 수를 숨긴다).
bool firstRunShowsStageCount(AssetPrepareStage stage) =>
    stage != AssetPrepareStage.catalog || firstRunShowsNative;

/// 끝난 작업의 사유 → 짧은 문구(시안 "원본 파일을 읽지 못함").
const firstRunReasonTexts = {
  AssetPrepareReasonCode.assetsMissing: '원본 파일을 찾지 못함',
  AssetPrepareReasonCode.nativeAssetsMissing: '스캔에 필요한 인식 자료 일부가 없음',
  AssetPrepareReasonCode.cancelled: '취소함',
  AssetPrepareReasonCode.assetCacheInvalid: '준비한 그림을 확인하지 못함',
  AssetPrepareReasonCode.assetExtractFailed: '원본 파일을 읽지 못함',
  AssetPrepareReasonCode.resultNotSaved: '결과를 저장하지 못함',
  AssetPrepareReasonCode.planaAssetsMissing: '프라나 그림 원본을 찾지 못함',
  AssetPrepareReasonCode.planaPinMismatch: '게임 버전과 프라나 자료가 맞지 않음',

  /// R-13: 화면 그림 일부 · 전부를 준비하지 못함(빈 자리는 그림 자리로 둔다).
  AssetPrepareReasonCode.uiAssetsMissing: '화면 그림 일부를 준비하지 못함',
};

/// R-44(사용자 11-28 19:3x): 프라나 그림을 쓰지 못할 때 '프라나 그림' 줄 아래 한 줄(실패로 세지 않는 규칙은 그대로).
const firstRunPlanaFallbackNote = '튜토리얼은 프라나 그림 없이 대사로 진행합니다.';

/// X2AA: '프라나 그림' 줄에만 적는 사유(실패로 세지 않는다).
const firstRunPlanaReasons = {
  AssetPrepareReasonCode.planaAssetsMissing,
  AssetPrepareReasonCode.planaPinMismatch,
};

/// R-13: '화면 그림' 줄에만 적는 사유(실패로 세지 않는다 — 그림 자리는 자리 표시).
const firstRunUiReasons = {AssetPrepareReasonCode.uiAssetsMissing};

/// 천 단위 쉼표(시안 "1,380").
String firstRunGrouped(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// 모르는 수는 '—'.
String firstRunCount(int? value) =>
    value == null ? '—' : firstRunGrouped(value);

/// 보이는 사유(결과 줄): 스위치가 꺼져 있으면 `native_assets_missing`을 뺀다. plana · 화면 그림 사유는 늘 뺀다(그 줄에만).
List<AssetPrepareReasonCode> firstRunShownReasons(
  List<AssetPrepareReasonCode> codes,
) => [
  for (final code in codes)
    if ((firstRunShowsNative ||
            code != AssetPrepareReasonCode.nativeAssetsMissing) &&
        !firstRunPlanaReasons.contains(code) &&
        !firstRunUiReasons.contains(code))
      code,
];

/// 보조 추출은 다 됐고 스캐너 필수 자료 때문에만 partial이다(`native_assets_missing`, `assets_missing` 없음).
bool firstRunPartialOnlyNative(AssetPreparationOutcome outcome) =>
    outcome.state == AssetPrepareJobState.partial &&
    outcome.reasonCodes.contains(AssetPrepareReasonCode.nativeAssetsMissing) &&
    !outcome.reasonCodes.contains(AssetPrepareReasonCode.assetsMissing);

/// X2AA: 프라나 그림 때문에 partial이고, 그 밖의 사유는 없다(스위치가 꺼져 있으면 `native_assets_missing`은 함께여도 된다).
bool firstRunPartialOnlyPlana(AssetPreparationOutcome outcome) =>
    outcome.state == AssetPrepareJobState.partial &&
    outcome.reasonCodes.any(firstRunPlanaReasons.contains) &&
    outcome.reasonCodes.every(
      (code) =>
          firstRunPlanaReasons.contains(code) ||
          (!firstRunShowsNative &&
              code == AssetPrepareReasonCode.nativeAssetsMissing),
    );

/// R-13: 화면 그림 · 프라나 그림 때문에 partial이고 그 밖의 사유는 없다(스위치가 꺼져 있으면 `native_assets_missing`은
/// 함께여도 된다). 화면 그림이 하나라도 있어야 한다(사용자 결정 ② — 그림만 빠지면 준비 완료).
bool firstRunPartialOnlyArt(AssetPreparationOutcome outcome) =>
    outcome.state == AssetPrepareJobState.partial &&
    outcome.reasonCodes.any(firstRunUiReasons.contains) &&
    outcome.reasonCodes.every(
      (code) =>
          firstRunUiReasons.contains(code) ||
          firstRunPlanaReasons.contains(code) ||
          (!firstRunShowsNative &&
              code == AssetPrepareReasonCode.nativeAssetsMissing),
    );

/// 보이는 끝 상태: 스위치가 꺼져 있으면 native 때문만의 partial을, 그리고 plana 때문만의 partial(X2AA) · 화면 그림(+프라나)
/// 때문만의 partial(R-13)을 완료(succeeded)로 보인다. 스위치를 켠 채 native가 함께면 native partial 안내가 남는다.
AssetPrepareJobState firstRunShownState(AssetPreparationOutcome outcome) =>
    (!firstRunShowsNative && firstRunPartialOnlyNative(outcome)) ||
        firstRunPartialOnlyPlana(outcome) ||
        firstRunPartialOnlyArt(outcome)
    ? AssetPrepareJobState.succeeded
    : outcome.state;

/// R-13 '화면 그림' 줄의 사유: 끝난 작업의 화면 그림 사유, 없으면 status `ui_images` 상태. 준비됐거나 모르면 null.
String? firstRunUiReasonText(
  AssetPreparationOutcome? outcome,
  AssetUiImagesStatus? uiImages,
) {
  final codes = outcome?.reasonCodes ?? const <AssetPrepareReasonCode>[];
  if (codes.any(firstRunUiReasons.contains)) {
    final failed = uiImages?.failed;
    return failed != null && failed > 0
        ? '${firstRunReasonTexts[AssetPrepareReasonCode.uiAssetsMissing]} · ${firstRunGrouped(failed)}개'
        : firstRunReasonTexts[AssetPrepareReasonCode.uiAssetsMissing];
  }
  return switch (uiImages?.state) {
    AssetUiImagesState.partial =>
      '${firstRunReasonTexts[AssetPrepareReasonCode.uiAssetsMissing]} · ${firstRunCount(uiImages?.failed)}개',
    AssetUiImagesState.missing ||
    AssetUiImagesState.stale ||
    AssetUiImagesState.invalid => '화면 그림 준비 안 됨',
    AssetUiImagesState.ready || AssetUiImagesState.unknown || null => null,
  };
}

/// R-13 설정 '그림 다시 준비' 줄의 화면 그림 상태(사용자 결정 ② — 빠진 그림은 다시 준비로 다시 만든다). status에
/// `ui_images`가 없으면 null(줄 없음).
String? firstRunUiImagesLine(AssetUiImagesStatus? uiImages) {
  if (uiImages == null) return null;
  const label = '화면 그림';
  return switch (uiImages.state) {
    AssetUiImagesState.ready =>
      '$label ${firstRunCount(uiImages.available)}개 준비됨',
    AssetUiImagesState.partial =>
      '$label ${firstRunCount(uiImages.available)} / ${firstRunCount(uiImages.total)} · '
          '${firstRunCount(uiImages.failed)}개는 이름 판으로 보임 · 다시 준비로 다시 만들 수 있습니다',
    AssetUiImagesState.missing ||
    AssetUiImagesState.stale ||
    AssetUiImagesState.invalid =>
      '$label 준비 안 됨 · 그림 자리는 이름 판으로 보이고 다시 준비로 만들 수 있습니다',
    AssetUiImagesState.unknown => '$label —',
  };
}

/// X2AA '프라나 그림' 줄의 사유: 끝난 작업의 plana 사유, 없으면 status `plana` 상태. 준비됐거나 모르면 null.
String? firstRunPlanaReasonText(
  AssetPreparationOutcome? outcome,
  AssetPlanaStatus? plana,
) {
  final codes = outcome?.reasonCodes ?? const <AssetPrepareReasonCode>[];
  for (final code in firstRunPlanaReasons) {
    if (codes.contains(code)) return firstRunReasonTexts[code];
  }
  return switch (plana?.state) {
    AssetPlanaState.missing =>
      firstRunReasonTexts[AssetPrepareReasonCode.planaAssetsMissing],
    AssetPlanaState.pinMismatch =>
      firstRunReasonTexts[AssetPrepareReasonCode.planaPinMismatch],
    AssetPlanaState.ready || null => null,
  };
}

/// X2Z: 끝난 작업의 합계에서 프라나 그림 수를 뺀 값(결과 줄 · 합계 문구용). 백엔드는 plana 단계의 수를 합계에 더한다
/// (실패 = failed +2, 준비 = available +2와 created 또는 reused +2 — `assets.prepare` 계약).
/// - [planaStage]: 이 작업이 plana 단계를 거쳤다(진행을 봤거나 status에 `plana`가 있는 성공 · partial 끝).
/// - 실패(plana 사유)면 failed에서 [files]를 뺀다. 아니면 available과, [planaCreated]면 created · 아니면 reused에서 뺀다(그
///   칸이 모자라면 다른 칸). 수는 0 아래로 내려가지 않고 null('—')은 그대로다.
AssetPreparationOutcome firstRunOutcomeWithoutPlana(
  AssetPreparationOutcome outcome, {
  required bool planaStage,
  required bool planaCreated,
  int files = 2,
}) {
  final planaFailed = outcome.reasonCodes.any(firstRunPlanaReasons.contains);
  if (!planaFailed && !planaStage) return outcome;
  int? minus(int? value, int amount) =>
      value == null ? null : (value - amount).clamp(0, value);
  if (planaFailed) {
    return AssetPreparationOutcome(
      state: outcome.state,
      created: outcome.created,
      reused: outcome.reused,
      failed: minus(outcome.failed, files),
      available: outcome.available,
      reasonCodes: outcome.reasonCodes,
    );
  }
  var created = outcome.created;
  var reused = outcome.reused;
  final fromCreated = planaCreated
      ? (created ?? 0) >= files || (reused ?? 0) < files
      : (reused ?? 0) < files && (created ?? 0) >= files;
  if (fromCreated) {
    created = minus(created, files);
  } else {
    reused = minus(reused, files);
  }
  return AssetPreparationOutcome(
    state: outcome.state,
    created: created,
    reused: reused,
    failed: outcome.failed,
    available: minus(outcome.available, files)!,
    reasonCodes: outcome.reasonCodes,
  );
}

/// 스위치를 켰을 때 native 때문만의 partial 안내(스캔 가능으로 안내하지 않는다 — XB 인계).
String firstRunNativePartialLead(int? missing) => missing == null
    ? '스캔에 필요한 인식 자료가 아직 모두 준비되지 않아 스캔을 시작할 수 없습니다.'
    : '스캔에 필요한 인식 자료 ${firstRunGrouped(missing)}개가 아직 없어 스캔을 시작할 수 없습니다.';

/// status `native` 한 줄(② · 설정). 스위치가 꺼져 있거나 status를 읽지 못했으면 null(줄 없음). F2 수와 합치지 않는다.
String? firstRunNativeLine(AssetNativeStatus? native) {
  if (!firstRunShowsNative || native == null) return null;
  const label = '스캔 필수 인식 자료';
  return switch (native.state) {
    AssetNativeState.ready => '$label ${firstRunCount(native.required)}개 모두 있음',
    AssetNativeState.partial =>
      '$label ${firstRunCount(native.available)} / ${firstRunCount(native.required)} · '
          '없음 ${firstRunCount(native.missing)} · 이 PC에서 만듦 ${firstRunCount(native.generated)}',
    AssetNativeState.missing => '$label 준비 안 됨',
    AssetNativeState.invalid => '$label 확인 실패',
    AssetNativeState.unknown => '$label —',
  };
}

/// 진행 단위 글자.
String firstRunUnitName(AssetPrepareUnit unit) => switch (unit) {
  AssetPrepareUnit.bundles => '번들',
  AssetPrepareUnit.files => '파일',
};

/// 진행 큰 수 뒤 글자: 분모가 있으면 "/ n개 번들", 없으면 "개 번들"(분모 숨김). catalog 단계는 "개 파일".
String firstRunProgressSuffix(
  int? total, {
  AssetPrepareUnit unit = AssetPrepareUnit.bundles,
}) => total != null && total > 0
    ? '/ ${firstRunGrouped(total)}개 ${firstRunUnitName(unit)}'
    : '개 ${firstRunUnitName(unit)}';

/// 단계 줄 수: 분모가 있으면 "done / total", 없으면 "done".
String firstRunStageCount(int done, int? total) => total != null && total > 0
    ? '${firstRunGrouped(done)} / ${firstRunGrouped(total)}'
    : firstRunGrouped(done);

/// 끝난 작업 수 한 줄: "만든 n · 재사용 n · 실패 n"(null은 '—').
String firstRunOutcomeCounts({
  required int? created,
  required int? reused,
  required int? failed,
}) =>
    '만든 ${firstRunCount(created)} · 재사용 ${firstRunCount(reused)} · '
    '실패 ${firstRunCount(failed)}';
