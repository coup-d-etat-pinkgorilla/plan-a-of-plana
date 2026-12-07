// 실제 백엔드 모드의 ② 학생 표(MM1 사용자 결정 2): 기존 `metadata.debug.list` · `metadata.debug.get` 응답을 표 행으로 옮긴다.
//
// 새 메서드 · 새 판정 규칙은 없다. 응답에 있는 값만 쓴다 — 이름 · 학교 · 공격/방어 · 폼 수 · KR 출시(JP 전용 여부) · 초상 · 엘레프 ·
// 인식 템플릿 있음 여부(플래너 자산 폴더 기준). 응답에 없는 칸(별명 · 스탯 · 선물 · 성장 재화 · JP 출시 · 마지막 변경)은 null(= '—').
import 'mm_parts.dart';
import 'mm_preview_source.dart';

/// 응답 모양이 기대와 다르다.
class MmLegacyFormatException implements Exception {
  const MmLegacyFormatException(this.message);

  final String message;

  @override
  String toString() => '기존 메서드 응답 모양이 다릅니다: $message';
}

String? _text(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value == null) return null;
  if (value is! String) throw MmLegacyFormatException('$key는 글자여야 합니다');
  final trimmed = value.trim();
  return trimmed.isEmpty || trimmed == '—' ? null : trimmed;
}

bool _flag(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! bool) throw MmLegacyFormatException('$key는 참/거짓이어야 합니다');
  return value;
}

int _count(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! int || value < 0) {
    throw MmLegacyFormatException('$key는 0 이상 정수여야 합니다');
  }
  return value;
}

/// 플래너 자산 폴더 기준 그림 · 인식 템플릿 상태.
class MmLocalAssets {
  const MmLocalAssets({
    required this.portrait,
    required this.portraitAsset,
    required this.eleph,
    required this.elephAsset,
    required this.matchFound,
    required this.matchTotal,
  });

  factory MmLocalAssets.fromRow(Map<String, dynamic> row) {
    final found = _count(row, 'match_found');
    final total = _count(row, 'match_total');
    if (found > total) {
      throw const MmLegacyFormatException('match_found > match_total');
    }
    return MmLocalAssets(
      portrait: _flag(row, 'portrait'),
      portraitAsset: _text(row, 'portrait_asset'),
      eleph: _flag(row, 'eleph'),
      elephAsset: _text(row, 'eleph_asset'),
      matchFound: found,
      matchTotal: total,
    );
  }

  final bool portrait;
  final String? portraitAsset;
  final bool eleph;
  final String? elephAsset;
  final int matchFound;
  final int matchTotal;

  MmBadgeKind get portraitKind =>
      portrait ? MmBadgeKind.ok : MmBadgeKind.blocked;
  MmBadgeKind get elephKind => eleph ? MmBadgeKind.ok : MmBadgeKind.blocked;

  /// 인식 템플릿: 모두 있음 정상 · 일부 경고 · 없음 막힘 · 셀 대상 없음 모름.
  MmBadgeKind get recognitionKind {
    if (matchTotal == 0) return MmBadgeKind.unknown;
    if (matchFound == matchTotal) return MmBadgeKind.ok;
    return matchFound == 0 ? MmBadgeKind.blocked : MmBadgeKind.warn;
  }
}

/// `metadata.debug.list`의 `rows` 한 줄 → 표 행.
MmStudentSummary mmSummaryFromDebugRow(Map<String, dynamic> row) {
  final id = _text(row, 'student_id');
  if (id == null) throw const MmLegacyFormatException('student_id가 없습니다');
  final server = _text(row, 'server');
  if (server != 'KR' && server != 'JP') {
    throw const MmLegacyFormatException('server는 KR 또는 JP여야 합니다');
  }
  final forms = _count(row, 'multi_form_count');
  final assets = MmLocalAssets.fromRow(row);
  final completeness = [
    MmBadgeKind.unknown,
    MmBadgeKind.unknown,
    MmBadgeKind.unknown,
    assets.portraitKind,
    assets.elephKind,
    assets.recognitionKind,
  ];
  final krUnreleased = server == 'JP';
  return MmStudentSummary(
    studentId: id,
    name: _text(row, 'display_name') ?? id,
    school: _text(row, 'school'),
    attack: _text(row, 'attack_type'),
    defense: _text(row, 'defense_type'),
    // 다중 폼 오버라이드가 없으면 폼 하나다.
    formCount: forms == 0 ? 1 : forms,
    kr: krUnreleased ? MmRelease.unreleased : MmRelease.released,
    completeness: completeness,
    status: MmBadgeKind.worst(completeness),
    portraitAsset: assets.portraitAsset,
    flags: {
      if (completeness.contains(MmBadgeKind.blocked)) MmStudentFilter.missing,
      if (krUnreleased) MmStudentFilter.krUnreleased,
      if (forms > 1) MmStudentFilter.hasForms,
    },
    problems: [
      if (!assets.portrait)
        const MmStudentProblem(
          MmBadgeKind.blocked,
          '초상 그림 없음 (플래너 자산 폴더)',
          MmJump.installLinks,
        ),
      if (!assets.eleph)
        const MmStudentProblem(
          MmBadgeKind.blocked,
          '엘레프 그림 없음 (플래너 자산 폴더)',
          MmJump.installLinks,
        ),
      if (assets.recognitionKind case MmBadgeKind.warn || MmBadgeKind.blocked)
        MmStudentProblem(
          assets.recognitionKind,
          '인식 템플릿 ${assets.matchFound} / ${assets.matchTotal}',
          MmJump.recognition,
        ),
    ],
  );
}

/// `metadata.debug.list` 결과 → 표 행 목록.
List<MmStudentSummary> mmSummariesFromDebugList(Map<String, dynamic> result) {
  final rows = result['rows'];
  if (rows is! List) throw const MmLegacyFormatException('rows가 목록이 아닙니다');
  return [
    for (final row in rows)
      if (row is Map)
        mmSummaryFromDebugRow(row.cast<String, dynamic>())
      else
        throw const MmLegacyFormatException('rows 항목이 객체가 아닙니다'),
  ];
}

/// `metadata.debug.get`의 폼 하나.
class MmLegacyForm {
  const MmLegacyForm({required this.label, required this.templateName});

  final String label;
  final String templateName;
}

/// `metadata.debug.get` 중 상세가 쓰는 값(폼 · 플래너 자산).
class MmLegacyDetail {
  const MmLegacyDetail({
    required this.studentId,
    required this.server,
    required this.forms,
    required this.assets,
  });

  factory MmLegacyDetail.fromResult(Map<String, dynamic> result) {
    final id = _text(result, 'student_id');
    if (id == null) throw const MmLegacyFormatException('student_id가 없습니다');
    final assets = result['assets'];
    if (assets is! Map) throw const MmLegacyFormatException('assets가 객체가 아닙니다');
    final forms = result['forms'];
    if (forms is! List) throw const MmLegacyFormatException('forms가 목록이 아닙니다');
    return MmLegacyDetail(
      studentId: id,
      server: _text(result, 'server') ?? '—',
      forms: [
        for (final (index, form) in forms.indexed)
          if (form is Map)
            MmLegacyForm(
              label:
                  _text(form.cast<String, dynamic>(), 'label') ??
                  '${index + 1}',
              templateName:
                  _text(form.cast<String, dynamic>(), 'template_name') ?? '—',
            )
          else
            throw const MmLegacyFormatException('forms 항목이 객체가 아닙니다'),
      ],
      assets: MmLocalAssets.fromRow(assets.cast<String, dynamic>()),
    );
  }

  final String studentId;
  final String server;
  final List<MmLegacyForm> forms;
  final MmLocalAssets assets;
}
