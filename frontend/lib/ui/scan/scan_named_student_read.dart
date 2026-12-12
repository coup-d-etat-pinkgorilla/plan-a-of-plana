part of 'scan_session_controller.dart';

/// The review board stays on its original result while a separate, single
/// student session owns the game input and the candidate it produces.
class _NamedRead {
  const _NamedRead(
    this.parent,
    this.source,
    this.studentId,
    this.profileId,
    this.rows,
    this.errors,
  );
  final ScannerRecentSummary parent;
  final ScannerCandidate source;
  final String studentId;
  final String profileId;
  final List<ScannerCandidate> rows;
  final Map<String, String> errors;
}

class _NamedResult {
  _NamedResult(this.session, this.profileId, this.candidate);
  final ScannerSession session;
  final String profileId;
  ScannerCandidate candidate;
}

extension NamedStudentReview on ScanSessionController {
  bool get supportsNamedRead => _service is NamedStudentScanner;
  ScannerSession? get namedReadParent => _namedRead?.parent.session;
  String? get namedReadSource => _namedRead?.source.id;
  String? get namedStudentId => _namedRead?.studentId;
  List<ScannerCandidate>? get namedReadRows => _namedRead?.rows;
  String? namedFailure(ScannerCandidate source) =>
      _namedFailures[ScanSessionController._candidateKey(source)];

  _NamedResult? _namedResultOf(ScannerCandidate row) =>
      _namedRows.isEmpty || row.selectedIdentity == null
      ? null
      : _namedRows.values
            .where(
              (r) =>
                  r.session.id == row.sessionId &&
                  r.session.generation == row.generation &&
                  r.candidate.id == row.id,
            )
            .firstOrNull;

  bool canReadNamedStudent(ScannerCandidate source) =>
      supportsNamedRead &&
      canStart &&
      _namedRead == null &&
      _stage == ScanSessionStage.terminal &&
      !pendingReviewShown &&
      _session?.id == source.sessionId &&
      _session?.generation == source.generation &&
      _sessionProfiles[source.sessionId] == _profile?.id &&
      _kind == ScannerKind.student &&
      source.unidentifiedStudent &&
      _isShownCandidate(source) &&
      _candidates[source.id]?.revision == source.revision &&
      !sessionExpiredOf(source) &&
      !isPendingReviewLocked(source) &&
      _busyCandidateIds.isEmpty &&
      _resolvedCandidates[ScanSessionController._candidateKey(source)] ==
          null &&
      _recent.any(
        (result) =>
            result.sessionId == source.sessionId &&
            result.generation == source.generation &&
            result.targetId == selectedTarget?.id,
      );

  Future<void> readNamedStudent(
    ScannerCandidate source,
    String studentId,
  ) async {
    final student = _studentCatalog[studentId];
    if (!canReadNamedStudent(source) ||
        student == null ||
        student.jpOnly ||
        student.isMultiForm) {
      return;
    }
    _syncShownToRecent();
    final parent = _recent.firstWhere(
      (r) =>
          r.sessionId == source.sessionId && r.generation == source.generation,
    );
    _namedFailures.remove(ScanSessionController._candidateKey(source));
    final read = _NamedRead(
      parent,
      source,
      studentId,
      _profile!.id,
      _candidates.values.toList(),
      Map.of(_candidateErrors)..remove(source.id),
    );
    await _start(named: read);
  }

  void _finishNamedRead(_NamedRead read, {Object? startError}) {
    if (!identical(_namedRead, read)) return;
    final child = _session;
    final result = _candidates.values.singleOrNull;
    final code = startError is BackendRemoteException
        ? startError.code
        : _terminalError?['code'] as String?;
    final sourceKey = ScanSessionController._candidateKey(read.source);
    final accepted =
        startError == null &&
        _profile?.id == read.profileId &&
        _outcome == 'completed' &&
        child != null &&
        child.kind == ScannerKind.student &&
        child.studentScanMode == StudentScanMode.single &&
        result != null &&
        result.sessionId == child.id &&
        result.generation == child.generation &&
        result.payload['student_id'] == read.studentId &&
        result.reviewRequired &&
        result.selectedIdentity?.status == 'uncertain' &&
        !read.rows.any(
          (other) => other.id == result.id && other.id != read.source.id,
        );
    final error = startError == null
        ? (_terminalError?['message'] as String?)
        : scanStartErrorText(startError);
    if (accepted) {
      _namedRows[sourceKey] = _NamedResult(child, read.profileId, result);
    } else if (code != null) {
      _namedFailures[sourceKey] = code;
    }
    _namedRead = null;
    _control = ScannerControlState.running;
    _pauseReason = null;
    _resetProjection();
    if (_profile?.id != read.profileId) {
      _session = null;
      _stage = ScanSessionStage.idle;
      return;
    }
    _showSummary(read.parent);
    _candidates.clear();
    for (final original in read.rows) {
      if (accepted &&
          ScanSessionController._candidateKey(original) == sourceKey) {
        continue;
      }
      _keepCandidate(original);
    }
    if (accepted) _keepCandidate(result);
    _candidateErrors.addAll(read.errors);
    if (!accepted &&
        error != null &&
        !const {
          'identity_override_mismatch',
          'identity_override_unverified',
          'identity_override_conflict',
          'panel_wrong_start',
        }.contains(code)) {
      _candidateErrors[read.source.id] = error;
    }
  }
}
