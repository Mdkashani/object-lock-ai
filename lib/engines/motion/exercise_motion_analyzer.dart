import 'dart:math' as math;

/// Minimal pose landmark contract independent of a particular pose backend.
enum PoseJoint {
  // Side-neutral aliases are retained for exercise-profile compatibility.
  shoulder,
  elbow,
  wrist,
  hip,
  knee,
  ankle,
  leftShoulder,
  leftElbow,
  leftWrist,
  leftHip,
  leftKnee,
  leftAnkle,
  rightShoulder,
  rightElbow,
  rightWrist,
  rightHip,
  rightKnee,
  rightAnkle,
  nose,
  leftEyeInner,
  leftEye,
  leftEyeOuter,
  rightEyeInner,
  rightEye,
  rightEyeOuter,
  leftEar,
  rightEar,
  leftMouth,
  rightMouth,
  leftPinky,
  rightPinky,
  leftIndex,
  rightIndex,
  leftThumb,
  rightThumb,
  leftHeel,
  rightHeel,
  leftFootIndex,
  rightFootIndex,
}

class PoseLandmark {
  const PoseLandmark({
    required this.x,
    required this.y,
    this.confidence = 1,
  });

  final double x;
  final double y;
  final double confidence;
}

class ExerciseProfile {
  const ExerciseProfile({
    required this.name,
    required this.firstJoint,
    required this.vertexJoint,
    required this.lastJoint,
    required this.bottomAngleDegrees,
    required this.topAngleDegrees,
  }) : assert(bottomAngleDegrees >= 0 && bottomAngleDegrees < topAngleDegrees),
       assert(topAngleDegrees <= 180);

  /// Knee flexion/extension profile for a basic bodyweight squat.
  static const squat = ExerciseProfile(
    name: 'squat',
    firstJoint: PoseJoint.hip,
    vertexJoint: PoseJoint.knee,
    lastJoint: PoseJoint.ankle,
    bottomAngleDegrees: 105,
    topAngleDegrees: 160,
  );

  /// Elbow flexion/extension profile for a standard push-up.
  static const pushUp = ExerciseProfile(
    name: 'push-up',
    firstJoint: PoseJoint.shoulder,
    vertexJoint: PoseJoint.elbow,
    lastJoint: PoseJoint.wrist,
    bottomAngleDegrees: 95,
    topAngleDegrees: 155,
  );

  /// Elbow flexion/extension profile for a basic biceps curl.
  static const bicepCurl = ExerciseProfile(
    name: 'bicep-curl',
    firstJoint: PoseJoint.shoulder,
    vertexJoint: PoseJoint.elbow,
    lastJoint: PoseJoint.wrist,
    bottomAngleDegrees: 65,
    topAngleDegrees: 145,
  );

  final String name;
  final PoseJoint firstJoint;
  final PoseJoint vertexJoint;
  final PoseJoint lastJoint;
  final double bottomAngleDegrees;
  final double topAngleDegrees;
}

enum ExercisePhase {
  awaitingStart,
  ready,
  bottom,
  rising,
}

class ExerciseMotionResult {
  const ExerciseMotionResult({
    required this.trackId,
    required this.repCount,
    required this.phase,
    required this.isValid,
    required this.completedRepetition,
    this.jointAngleDegrees,
  });

  final int trackId;
  final int repCount;
  final ExercisePhase phase;
  final bool isValid;
  final bool completedRepetition;
  final double? jointAngleDegrees;
}

class _TrackExerciseState {
  int repCount = 0;
  int? lastTimestampMs;
  int? cycleStartedAtMs;
  int? bottomStartedAtMs;
  ExercisePhase phase = ExercisePhase.awaitingStart;
}

/// Counts complete joint-angle cycles independently for each temporary track.
///
/// This is a pose-analysis core. It requires real pose landmarks from a pose
/// detector; image differencing or bounding boxes alone cannot supply them.
class ExerciseMotionAnalyzer {
  ExerciseMotionAnalyzer({
    required this.profile,
    this.minimumLandmarkConfidence = 0.55,
    this.minimumBottomHold = const Duration(milliseconds: 180),
    this.minimumRepetitionDuration = const Duration(milliseconds: 400),
    this.maximumObservationGap = const Duration(milliseconds: 1500),
  }) {
    if (!minimumLandmarkConfidence.isFinite ||
        minimumLandmarkConfidence < 0 ||
        minimumLandmarkConfidence > 1) {
      throw ArgumentError.value(
        minimumLandmarkConfidence,
        'minimumLandmarkConfidence',
        'Must be in [0, 1].',
      );
    }
    if (minimumBottomHold <= Duration.zero ||
        minimumRepetitionDuration <= Duration.zero ||
        maximumObservationGap <= Duration.zero) {
      throw ArgumentError('Exercise timing thresholds must be positive.');
    }
  }

  final ExerciseProfile profile;
  final double minimumLandmarkConfidence;
  final Duration minimumBottomHold;
  final Duration minimumRepetitionDuration;
  final Duration maximumObservationGap;
  final Map<int, _TrackExerciseState> _states = {};

  int repCountFor(int trackId) => _states[trackId]?.repCount ?? 0;

  ExerciseMotionResult analyze({
    required int trackId,
    required int timestampMs,
    required Map<PoseJoint, PoseLandmark> landmarks,
    double imageAspectRatio = 1,
  }) {
    if (trackId < 0 || timestampMs < 0) {
      throw ArgumentError('Track IDs and timestamps must be non-negative.');
    }
    final state = _states.putIfAbsent(trackId, _TrackExerciseState.new);
    if (state.lastTimestampMs != null &&
        timestampMs < state.lastTimestampMs!) {
      throw ArgumentError('Pose timestamps must be monotonic per track.');
    }
    if (state.lastTimestampMs != null &&
        timestampMs - state.lastTimestampMs! >
            maximumObservationGap.inMilliseconds) {
      // A long pose gap breaks the continuity needed to validate a repetition.
      state
        ..phase = ExercisePhase.awaitingStart
        ..cycleStartedAtMs = null
        ..bottomStartedAtMs = null;
    }
    state.lastTimestampMs = timestampMs;

    final first = landmarks[profile.firstJoint];
    final vertex = landmarks[profile.vertexJoint];
    final last = landmarks[profile.lastJoint];
    if (first == null ||
        vertex == null ||
        last == null ||
        !_isUsable(first) ||
        !_isUsable(vertex) ||
        !_isUsable(last)) {
      _resetCycleContinuity(state);
      return ExerciseMotionResult(
        trackId: trackId,
        repCount: state.repCount,
        phase: state.phase,
        isValid: false,
        completedRepetition: false,
      );
    }

    final angle = calculateJointAngle(
      first: first,
      joint: vertex,
      last: last,
      imageAspectRatio: imageAspectRatio,
    );
    if (angle == null) {
      _resetCycleContinuity(state);
      return ExerciseMotionResult(
        trackId: trackId,
        repCount: state.repCount,
        phase: state.phase,
        isValid: false,
        completedRepetition: false,
      );
    }

    var completed = false;
    if (angle >= profile.topAngleDegrees) {
      if (state.phase == ExercisePhase.bottom ||
          state.phase == ExercisePhase.rising) {
        final bottomDuration = timestampMs -
            (state.bottomStartedAtMs ?? timestampMs);
        final cycleDuration = timestampMs -
            (state.cycleStartedAtMs ?? timestampMs);
        if (bottomDuration >= minimumBottomHold.inMilliseconds &&
            cycleDuration >= minimumRepetitionDuration.inMilliseconds) {
          state.repCount += 1;
          completed = true;
        }
      }
      state
        ..phase = ExercisePhase.ready
        ..cycleStartedAtMs = timestampMs
        ..bottomStartedAtMs = null;
    } else if (angle <= profile.bottomAngleDegrees) {
      if (state.phase == ExercisePhase.ready ||
          state.phase == ExercisePhase.rising) {
        state
          ..phase = ExercisePhase.bottom
          ..bottomStartedAtMs = timestampMs;
      } else if (state.phase == ExercisePhase.awaitingStart) {
        state.bottomStartedAtMs = timestampMs;
      }
    } else if (state.phase == ExercisePhase.bottom) {
      state.phase = ExercisePhase.rising;
    }

    return ExerciseMotionResult(
      trackId: trackId,
      repCount: state.repCount,
      phase: state.phase,
      isValid: true,
      completedRepetition: completed,
      jointAngleDegrees: angle,
    );
  }

  bool _isUsable(PoseLandmark point) =>
      point.x.isFinite &&
      point.y.isFinite &&
      point.confidence.isFinite &&
      point.confidence >= minimumLandmarkConfidence;

  void _resetCycleContinuity(_TrackExerciseState state) {
    state
      ..phase = ExercisePhase.awaitingStart
      ..cycleStartedAtMs = null
      ..bottomStartedAtMs = null;
  }

  void resetTrack(int trackId) => _states.remove(trackId);

  void retainOnly(Set<int> trackIds) {
    _states.removeWhere((trackId, _) => !trackIds.contains(trackId));
  }

  void reset() => _states.clear();
}

/// Returns the angle at [joint], or null for degenerate/non-finite geometry.
double? calculateJointAngle({
  required PoseLandmark first,
  required PoseLandmark joint,
  required PoseLandmark last,
  double imageAspectRatio = 1,
}) {
  if (!imageAspectRatio.isFinite || imageAspectRatio <= 0) return null;
  final ax = (first.x - joint.x) * imageAspectRatio;
  final ay = first.y - joint.y;
  final bx = (last.x - joint.x) * imageAspectRatio;
  final by = last.y - joint.y;
  final aLength = math.sqrt(ax * ax + ay * ay);
  final bLength = math.sqrt(bx * bx + by * by);
  if (!aLength.isFinite ||
      !bLength.isFinite ||
      aLength < 1e-6 ||
      bLength < 1e-6) {
    return null;
  }
  final cosine = ((ax * bx + ay * by) / (aLength * bLength))
      .clamp(-1.0, 1.0);
  final angle = math.acos(cosine) * 180 / math.pi;
  return angle.isFinite ? angle : null;
}
