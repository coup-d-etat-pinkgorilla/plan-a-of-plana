import 'package:flutter/foundation.dart';

import 'app_service.dart';

enum TheoryScope {
  all('all_students', '전 학생 최대'),
  owned('owned_students', '보유 학생 최대');

  const TheoryScope(this.wire, this.label);
  final String wire;
  final String label;
}

abstract interface class TheoryShortageService {
  Future<TheoryShortages> calculateTheoryShortages({
    required TheoryScope scope,
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
  });
}

@immutable
class TheoryIncompleteStudent {
  const TheoryIncompleteStudent(this.id, this.name, this.missing);
  final String id;
  final String name;
  final List<String> missing;
}

@immutable
class TheoryShortages {
  const TheoryShortages(
    this.scope,
    this.shortages,
    this.incomplete,
    this.excludedCount,
  );
  final TheoryScope scope;
  final InventoryShortageResult shortages;
  final List<TheoryIncompleteStudent> incomplete;
  final int excludedCount;

  factory TheoryShortages.fromWire(Map<String, dynamic> value) {
    const invalid = FormatException('Invalid theoretical shortage response');
    Map<String, dynamic> object(Object? raw, Set<String> fields) {
      if (raw is! Map<String, dynamic> ||
          raw.length != fields.length ||
          !raw.keys.toSet().containsAll(fields)) {
        throw invalid;
      }
      return raw;
    }

    String name(Object? raw) {
      if (raw is! String || raw.isEmpty) throw invalid;
      return raw;
    }

    object(value, {
      'scope',
      'rows',
      'warnings',
      'counts',
      'incomplete_students',
      'excluded_students',
      'basis',
    });
    final scope = TheoryScope.values
        .where((s) => s.wire == value['scope'])
        .firstOrNull;
    final counts = object(value['counts'], {
      'catalog',
      'students',
      'owned',
      'unowned',
      'jp_only',
      'at_max',
    });
    final basis = object(value['basis'], {
      'fingerprint',
      'catalog_revision',
      'memo_hit',
    });
    final digest = RegExp(r'^[0-9a-f]{64}$');
    final incomplete = value['incomplete_students'];
    final excluded = value['excluded_students'];
    if (scope == null ||
        counts.values.any((v) => v is! int || v < 0) ||
        !digest.hasMatch(name(basis['fingerprint'])) ||
        !digest.hasMatch(name(basis['catalog_revision'])) ||
        basis['memo_hit'] is! bool ||
        incomplete is! List ||
        excluded is! List) {
      throw invalid;
    }

    const reasons = {
      'skill_ex_rows',
      'skill_rows',
      'growth_materials',
      'plan_warnings',
      'plan_unresolved',
    };
    final students = <TheoryIncompleteStudent>[];
    for (final raw in incomplete) {
      final row = object(raw, {'student_id', 'display_name', 'missing'});
      final missing = row['missing'];
      if (missing is! List ||
          missing.isEmpty ||
          missing.any((v) => !reasons.contains(v)) ||
          missing.toSet().length != missing.length) {
        throw invalid;
      }
      students.add(
        TheoryIncompleteStudent(
          name(row['student_id']),
          name(row['display_name']),
          List.unmodifiable(missing.cast<String>()),
        ),
      );
    }
    for (final raw in excluded) {
      final row = object(raw, {'student_id', 'display_name', 'reason'});
      name(row['student_id']);
      name(row['display_name']);
      if (!const {
        'not_in_catalog',
        'calculation_failed',
      }.contains(row['reason'])) {
        throw invalid;
      }
    }
    return TheoryShortages(
      scope,
      InventoryShortageResult.fromWire({
        'rows': value['rows'],
        'warnings': value['warnings'],
      }),
      List.unmodifiable(students),
      excluded.length,
    );
  }
}
