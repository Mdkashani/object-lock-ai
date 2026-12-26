import 'dart:math' as math;

import '../../engines/motion/exercise_motion_analyzer.dart';

/// Per-track joint-angle and angular-velocity metrics independent of Coach.
class PoseMotionMetrics {
  const PoseMotionMetrics({
    required this.trackId,
    required this.timestampMs,
    required this.leftKneeAngleDegrees,
    required this.rightKneeAngleDegrees,
    required this.leftElbowAngleDegrees,
    required this.rightElbowAngleDegrees,
    required this.leftShoulderAngleDegrees,
    required this.rightShoulderAngleDegrees,
    required this.maximumAngularVelocityDegreesPerSecond,
    required this.isMoving,
  });

  final int trackId;
  final int timestampMs;
  final double? leftKneeAngleDegrees;
  final double? rightKneeAngleDegrees;
  final double? leftElbowAngleDegrees;
  final double? rightElbowAngleDegrees;
  final double? leftShoulderAngleDegrees;
  final double? rightShoulderAngleDegrees;
  final double? maximumAngularVelocityDegreesPerSecond;
  final bool isMoving;
}

class _PoseMotionBaseline {
  const _PoseMotionBaseline({
    required this.timestampMs,
    required this.angles,
  });

  final int timestampMs;
  final Map<String, double> angles;
}

/// Computes independent joint articulation changes for each selected person.
///
/// This is a general movement signal, not a calibrated biomechanical or
/// medical measurement. Coach repetition counting remains a separate feature.
class PoseMotionAnalyzer {
  PoseMotionAnalyzer({
    this.minimumLandmarkConfidence = 0.4,
    this.movementThresholdDegreesPerSecond = 25,
    this.maximumObservationGap = const Duration(milliseconds: 1500),
  }) {
    if (!minimumLandmarkConfidence.isFinite ||
        minimumLandmarkConfidence < 0 ||
        minimumLandmarkConfidence > 1 ||
        !movementThresholdDegreesPerSecond.isFinite ||
        movementThresholdDegreesPerSecond <= 0 ||
        maximumObservationGap <= Duration.zero) {
      throw ArgumentError('Invalid pose-motion analysis policy.');
    }
  }

  final double minimumLandmarkConfidence;
  final double movementThresholdDegreesPerSecond;
  final Duration maximumObservationGap;
  final Map<int, _PoseMotionBaseline> _baselines = {};

  PoseMotionMetrics analyze({
    required int trackId,
    required int timestampMs,
    required Map<PoseJoint, PoseLandmark> landmarks,
    required double imageAspectRatio,
  }) {
    if (trackId <= 0 || timestampMs < 0) {
      throw ArgumentError('Track ID and timestamp must be valid.');
    }
    if (!imageAspectRatio.isFinite || imageAspectRatio <= 0) {
      throw ArgumentError.value(imageAspectRatio, 'imageAspectRatio');
    }
    final previous = _baselines[trackId];
    if (previous != null && timestampMs <= previous.timestampMs) {
      throw ArgumentError('Pose-motion timestamps must be monotonic per track.');
    }

    final angles = <String, double>{};
    double? angle(
      PoseJoint first,
      PoseJoint vertex,
      PoseJoint last,
    ) {
      final a = landmarks[first];
      final b = landmarks[vertex];
      final c = landmarks[last];
      if (a == null ||
          b == null ||
          c == null ||
          !_isUsable(a) ||
          !_isUsable(b) ||
          !_isUsable(c)) {
        return null;
      }
      return calculateJointAngle(
        first: a,
        joint: b,
        last: c,
        imageAspectRatio: imageAspectRatio,
      );
    }

    void add(String key, double? value) {
      if (value != null && value.isFinite) angles[key] = value;
    }

    add(
      'leftKnee',
      angle(PoseJoint.leftHip, PoseJoint.leftKnee, PoseJoint.leftAnkle),
    );
    add(
      'rightKnee',
      angle(PoseJoint.rightHip, PoseJoint.rightKnee, PoseJoint.rightAnkle),
    );
    add(
      'leftElbow',
      angle(PoseJoint.leftShoulder, PoseJoint.leftElbow, PoseJoint.leftWrist),
    );
    add(
      'rightElbow',
      angle(PoseJoint.rightShoulder, PoseJoint.rightElbow, PoseJoint.rightWrist),
    );
    add(
      'leftShoulder',
      angle(PoseJoint.leftElbow, PoseJoint.leftShoulder, PoseJoint.leftHip),
    );
    add(
      'rightShoulder',
      angle(PoseJoint.rightElbow, PoseJoint.rightShoulder, PoseJoint.rightHip),
    );

    double? angularVelocity;
    final elapsedMs = previous == null
        ? 0
        : timestampMs - previous.timestampMs;
    if (previous != null &&
        elapsedMs > 0 &&
        elapsedMs <= maximumObservationGap.inMilliseconds) {
      final velocities = <double>[];
      for (final entry in angles.entries) {
        final old = previous.angles[entry.key];
        if (old == null) continue;
        velocities.add(
          (entry.value - old).abs() * 1000 / elapsedMs,
        );
      }
      if (velocities.isNotEmpty) {
        angularVelocity = velocities.reduce(math.max);
      }
    }

    _baselines[trackId] = _PoseMotionBaseline(
      timestampMs: timestampMs,
      angles: Map.unmodifiable(angles),
    );

    return PoseMotionMetrics(
      trackId: trackId,
      timestampMs: timestampMs,
      leftKneeAngleDegrees: angles['leftKnee'],
      rightKneeAngleDegrees: angles['rightKnee'],
      leftElbowAngleDegrees: angles['leftElbow'],
      rightElbowAngleDegrees: angles['rightElbow'],
      leftShoulderAngleDegrees: angles['leftShoulder'],
      rightShoulderAngleDegrees: angles['rightShoulder'],
      maximumAngularVelocityDegreesPerSecond: angularVelocity,
      isMoving: angularVelocity != null &&
          angularVelocity >= movementThresholdDegreesPerSecond,
    );
  }

  bool _isUsable(PoseLandmark point) =>
      point.x.isFinite &&
      point.y.isFinite &&
      point.confidence.isFinite &&
      point.confidence >= minimumLandmarkConfidence;

  void remove(int trackId) => _baselines.remove(trackId);

  void retainOnly(Set<int> trackIds) {
    _baselines.removeWhere((trackId, _) => !trackIds.contains(trackId));
  }

  void reset() => _baselines.clear();
}
