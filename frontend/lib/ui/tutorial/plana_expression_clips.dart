// FD-183 프라나 표정 ↔ 대사 표정 bank(X2Z, contracts/plana-baked-v1.md "Six PlanaExpression mappings are chosen in
// the CF confirmation UI; they are not inferred from clip numbers").
// - 사용자 답(2026-10-31, X2Z 확인 화면 — status "X2Z 종료 기록"에 원문): 22개 bank 모두에 이름을 붙이고 "표정들을 최대한
//   다채롭게 쓸 수 있도록 시나리오에 사용해줘", 깜빡임 "켬". 그래서 대사 줄마다 bank를 골랐고([PlanaExpressionChoice.lines]
//   — 12-11 TU 답으로 갱신), 줄 지정이 없으면 표정 6 → bank 기본 짝([sourceClips])을 쓴다.
//   사용자가 붙인 "HOLD:21"은 22번째 후보 `hold:99`(눈을 감고 있음)다.
// - bank: 깜빡임을 끄면 `hold:<원 클립>`(표정을 공통 idle phase 위에 고정), 켜면 `blink:<원 클립>`(같은 phase의 고정 창에서
//   한 번 깜빡임, XB 기본 `default_enabled:false` — 켜는 것은 사용자 결정).
// - 고른 것이 없는 표정은 기준 대기 클립([planaIdleClipId])으로 그린다.
import 'tutorial_script.dart';

/// 기준 대기 클립(공통 idle phase).
const planaIdleClipId = 'src:Idle_01';

/// 사용자가 붙인 bank 이름(원 클립 → 이름, 2026-10-31 답 그대로).
const planaHoldLabels = <String, String>{
  '00': '기본',
  '01': '기본1',
  '02': '흥미있는표정',
  '03': '미소',
  '04': '걱정하는 표정+땀(헷갈려하는 표정)',
  '05': '단호한 표정',
  '06': '옆으로 시선을 돌리며 걱정하는 표정',
  '07': '놀란 표정+땀 (HOLD:08보다 조금 더 놀란)',
  '08': '놀란 표정',
  '09': '눈에 별 효과 + 홍조 + 기대하는 표정',
  '10': '단호한 표정에 입을 더 크게',
  '11': '심각한 표정',
  '12': '걱정하는 표정',
  '13': '당황한 표정',
  '14': '>< 표정(부끄러운 표정)',
  '15': '미소+살짝 벌린 입',
  '16': '생긋 웃는 표정',
  '17': '생긋 웃는 표정 + 홍조',
  '18': '미소 + 살짝 벌린 입 + 홍조',
  '19': '정색',
  '20': '정색 + 살짝 벌린 입',
  '99': '눈을 감고 있음',
};

/// 표정 → bank 고르기 결과.
class PlanaExpressionChoice {
  const PlanaExpressionChoice({
    required this.sourceClips,
    required this.blink,
    this.lines = const {},
  });

  /// 표정 → 원 표정 클립 이름(예: `'03'`). 줄 지정이 없을 때.
  final Map<PlanaExpression, String> sourceClips;

  /// 선택 깜빡임 bank를 쓰는가.
  final bool blink;

  /// 장면 id → 줄마다 원 표정 클립 이름(null이면 [sourceClips]).
  final Map<String, List<String?>> lines;

  String _bank(String source) => '${blink ? 'blink' : 'hold'}:$source';

  /// [expression] 줄에 그릴 클립 id. 고르지 않았으면 [planaIdleClipId].
  String clipIdFor(PlanaExpression expression) {
    final source = sourceClips[expression];
    return source == null ? planaIdleClipId : _bank(source);
  }

  /// 장면 [sceneId]의 [lineIndex]번째 줄([expression])에 그릴 클립 id.
  String clipIdForLine(
    String sceneId,
    int lineIndex,
    PlanaExpression expression,
  ) {
    final scene = lines[sceneId];
    final source = scene != null && lineIndex >= 0 && lineIndex < scene.length
        ? scene[lineIndex]
        : null;
    return source == null ? clipIdFor(expression) : _bank(source);
  }

  /// 읽어 둘 클립 id(대기 + 쓰는 bank 전부, 겹침 없음).
  List<String> get clipIds => {
    planaIdleClipId,
    for (final expression in PlanaExpression.values) clipIdFor(expression),
    for (final scene in lines.values)
      for (final source in scene) ?(source == null ? null : _bank(source)),
  }.toList();
}

/// X2Z 기본 짝과 깜빡임, 2026-12-11 TU에서 고른 줄별 표정.
const planaExpressionChoice = PlanaExpressionChoice(
  sourceClips: {
    PlanaExpression.neutral: '00', // 기본
    PlanaExpression.slightSmile: '03', // 미소
    PlanaExpression.smile: '16', // 생긋 웃는 표정
    PlanaExpression.troubled: '12', // 걱정하는 표정
    PlanaExpression.serious: '05', // 단호한 표정
    PlanaExpression.thinking: '02', // 흥미있는표정
  },
  blink: true,
  lines: {
    'plana-01': ['03', '06', '18', '02', '03'],
    'plana-02': ['03', '15'],
    'plana-03': ['02', '02'],
    'plana-04': ['08', '04', '11', '02', '15'],
    'plana-05': ['16', '09'],
    'plana-06': ['99', '11'],
    'plana-07': ['02', '13'],
    'plana-08': ['02', '05', '03', '02'],
    'plana-08c': ['02', '02', '15'],
    'plana-08g': ['99', '02', '02'],
    'plana-08d': ['02', '15', '99'],
    'plana-08e': ['02', '03', '03'],
    'plana-08f': ['18', '02', '03'],
    'plana-09': ['03', '03', '03'],
    'plana-09c': ['16', '02', '15'],
    'plana-09d': ['02', '02', '03'],
    'plana-10': ['99', '02'],
    'plana-11': ['17', '02', '14'],
    'plana-quit': ['13', '12'],
  },
);
