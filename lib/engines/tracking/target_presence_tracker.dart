/// Records when a selected non-person object leaves and returns to the
/// current camera frame. This class does not identify objects; it consumes
/// transitions supplied by a detector/tracker.
class TargetPresenceTracker {
  TargetPresenceTracker({required this.targetId});

  final String targetId;
  DateTime? _absentSince;
  DateTime? _lastTransition;
  final List<AbsenceRecord> _absenceHistory = [];

  bool get isOutOfFrame => _absentSince != null;
  DateTime? get absentSince => _absentSince;
  List<AbsenceRecord> get absenceHistory =>
      List<AbsenceRecord>.unmodifiable(_absenceHistory);

  void recordOutOfFrame(DateTime at) {
    _validateMonotonic(at);
    if (_absentSince != null) return;
    _absentSince = at;
    _lastTransition = at;
  }

  void recordReturned(DateTime at) {
    _validateMonotonic(at);
    final startedAt = _absentSince;
    if (startedAt == null) return;
    if (at.isBefore(startedAt)) {
      throw ArgumentError.value(at, 'at', 'Return cannot precede absence.');
    }
    _absenceHistory.add(
      AbsenceRecord(
        targetId: targetId,
        startedAt: startedAt,
        returnedAt: at,
      ),
    );
    _absentSince = null;
    _lastTransition = at;
  }

  void _validateMonotonic(DateTime at) {
    final previous = _lastTransition;
    if (previous != null && at.isBefore(previous)) {
      throw ArgumentError.value(at, 'at', 'Timestamps must be monotonic.');
    }
  }
}

class AbsenceRecord {
  const AbsenceRecord({
    required this.targetId,
    required this.startedAt,
    required this.returnedAt,
  });

  final String targetId;
  final DateTime startedAt;
  final DateTime returnedAt;

  Duration get duration => returnedAt.difference(startedAt);
}
