class _FaceMatchEvidence {
  _FaceMatchEvidence(this.identityId, this.timestampMs) : count = 1;

  String identityId;
  int timestampMs;
  int count;
  bool confirmed = false;
}

/// Requires temporally consistent face matches before a name is shown.
/// This reduces one-frame false matches; it does not calibrate model scores.
class FaceMatchStabilityGate {
  FaceMatchStabilityGate({
    this.minimumConsecutiveFrames = 3,
    this.maximumGap = const Duration(seconds: 4),
  }) {
    if (minimumConsecutiveFrames < 1 || maximumGap <= Duration.zero) {
      throw ArgumentError('Invalid face-match stability policy.');
    }
  }

  final int minimumConsecutiveFrames;
  final Duration maximumGap;
  final Map<int, _FaceMatchEvidence> _evidence = {};

  bool observe({
    required int trackId,
    required String identityId,
    required int timestampMs,
  }) {
    if (trackId <= 0 || identityId.trim().isEmpty || timestampMs < 0) {
      throw ArgumentError('Track, identity and timestamp must be valid.');
    }
    final key = identityId.trim();
    final previous = _evidence[trackId];
    if (previous == null ||
        previous.identityId != key ||
        timestampMs <= previous.timestampMs ||
        timestampMs - previous.timestampMs > maximumGap.inMilliseconds) {
      _evidence[trackId] = _FaceMatchEvidence(key, timestampMs);
      return minimumConsecutiveFrames == 1;
    }

    previous.timestampMs = timestampMs;
    previous.count += 1;
    if (previous.count >= minimumConsecutiveFrames) {
      previous.confirmed = true;
    }
    return previous.confirmed;
  }

  void markMissing(int trackId) => _evidence.remove(trackId);

  /// Drops evidence for tracks that are no longer retained by the tracker.
  void retainOnly(Set<int> retainedTrackIds) {
    _evidence.removeWhere((trackId, _) => !retainedTrackIds.contains(trackId));
  }

  void clear() => _evidence.clear();
}
