import '../../engines/motion/exercise_motion_analyzer.dart';
import 'pose_motion_analyzer.dart';

/// Immutable pose observation belonging to one detector track.
class PoseTrackState {
  PoseTrackState({
    required this.trackId,
    required this.lastUpdatedAtMs,
    required Map<PoseJoint, PoseLandmark> landmarks,
    this.motion,
  }) : landmarks = Map.unmodifiable(landmarks);

  final int trackId;
  final int lastUpdatedAtMs;
  final Map<PoseJoint, PoseLandmark> landmarks;
  final PoseMotionMetrics? motion;
}

/// Holds independent pose overlays for selected person tracks.
///
/// This store deliberately has no concept of an active/focused track. Focus is
/// a UI concern and must never evict another selected subject's pose.
class PoseTrackStore {
  PoseTrackStore({
    this.staleAfter = const Duration(milliseconds: 1500),
  }) {
    if (staleAfter <= Duration.zero) {
      throw ArgumentError.value(staleAfter, 'staleAfter', 'Must be positive.');
    }
  }

  final Duration staleAfter;
  final Map<int, PoseTrackState> _states = {};

  Map<int, PoseTrackState> get states => Map.unmodifiable(_states);

  void update({
    required int trackId,
    required int timestampMs,
    required Map<PoseJoint, PoseLandmark> landmarks,
    PoseMotionMetrics? motion,
  }) {
    if (trackId < 0 || timestampMs < 0) {
      throw ArgumentError('Track IDs and timestamps must be non-negative.');
    }
    final previous = _states[trackId];
    if (previous != null && timestampMs < previous.lastUpdatedAtMs) {
      throw ArgumentError('Pose timestamps must be monotonic per track.');
    }
    if (landmarks.isEmpty) {
      remove(trackId);
      return;
    }
    for (final point in landmarks.values) {
      if (!point.x.isFinite ||
          !point.y.isFinite ||
          !point.confidence.isFinite ||
          point.confidence < 0 ||
          point.confidence > 1) {
        throw ArgumentError('Pose landmarks must contain finite coordinates and confidence in [0, 1].');
      }
    }
    if (motion != null &&
        (motion.trackId != trackId || motion.timestampMs != timestampMs)) {
      throw ArgumentError(
        'Pose-motion metrics must match their track and frame timestamp.',
      );
    }
    _states[trackId] = PoseTrackState(
      trackId: trackId,
      lastUpdatedAtMs: timestampMs,
      landmarks: landmarks,
      motion: motion,
    );
  }

  /// Removes stale overlays independently and returns the expired track IDs.
  Set<int> expireStale({required int nowMs}) {
    if (nowMs < 0) {
      throw ArgumentError.value(nowMs, 'nowMs', 'Must be non-negative.');
    }
    final expired = _states.entries
        .where((entry) =>
            nowMs - entry.value.lastUpdatedAtMs >= staleAfter.inMilliseconds)
        .map((entry) => entry.key)
        .toSet();
    for (final trackId in expired) {
      _states.remove(trackId);
    }
    return Set.unmodifiable(expired);
  }

  bool remove(int trackId) => _states.remove(trackId) != null;

  void retainOnly(Set<int> selectedPersonTrackIds) {
    _states.removeWhere((trackId, _) => !selectedPersonTrackIds.contains(trackId));
  }

  void clear() => _states.clear();
}
