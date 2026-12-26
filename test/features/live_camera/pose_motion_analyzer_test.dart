import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/motion/exercise_motion_analyzer.dart';
import 'package:object_lock_ai/features/live_camera/pose_motion_analyzer.dart';

PoseLandmark point(double x, double y) =>
    PoseLandmark(x: x, y: y, confidence: 0.95);

Map<PoseJoint, PoseLandmark> samplePose({
  double leftAnkleX = 0.1,
  double leftAnkleY = 0.8,
}) =>
    {
      PoseJoint.leftShoulder: point(0.2, 0.1),
      PoseJoint.leftElbow: point(0.2, 0.3),
      PoseJoint.leftWrist: point(0.2, 0.5),
      PoseJoint.leftHip: point(0.1, 0.2),
      PoseJoint.leftKnee: point(0.1, 0.5),
      PoseJoint.leftAnkle: point(leftAnkleX, leftAnkleY),
      PoseJoint.rightShoulder: point(0.8, 0.1),
      PoseJoint.rightElbow: point(0.8, 0.3),
      PoseJoint.rightWrist: point(0.8, 0.5),
      PoseJoint.rightHip: point(0.7, 0.2),
      PoseJoint.rightKnee: point(0.7, 0.5),
      PoseJoint.rightAnkle: point(0.7, 0.8),
    };

void main() {
  group('PoseMotionAnalyzer', () {
    test('calculates bilateral knee, elbow and shoulder angles', () {
      final analyzer = PoseMotionAnalyzer();
      final result = analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );

      expect(result.leftKneeAngleDegrees, closeTo(180, 0.01));
      expect(result.rightKneeAngleDegrees, closeTo(180, 0.01));
      expect(result.leftElbowAngleDegrees, closeTo(180, 0.01));
      expect(result.rightElbowAngleDegrees, closeTo(180, 0.01));
      expect(result.maximumAngularVelocityDegreesPerSecond, isNull);
      expect(result.isMoving, isFalse);
    });

    test('detects joint articulation independently for each track', () {
      final analyzer = PoseMotionAnalyzer();
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );
      analyzer.analyze(
        trackId: 2,
        timestampMs: 1000,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );

      final moving = analyzer.analyze(
        trackId: 1,
        timestampMs: 1100,
        landmarks: samplePose(leftAnkleX: 0.4, leftAnkleY: 0.5),
        imageAspectRatio: 1,
      );
      final still = analyzer.analyze(
        trackId: 2,
        timestampMs: 1100,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );

      expect(moving.leftKneeAngleDegrees, closeTo(90, 0.01));
      expect(moving.maximumAngularVelocityDegreesPerSecond, greaterThan(25));
      expect(moving.isMoving, isTrue);
      expect(still.maximumAngularVelocityDegreesPerSecond, closeTo(0, 0.01));
      expect(still.isMoving, isFalse);
    });

    test('resets movement continuity after a long observation gap', () {
      final analyzer = PoseMotionAnalyzer();
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );
      final result = analyzer.analyze(
        trackId: 1,
        timestampMs: 3000,
        landmarks: samplePose(leftAnkleX: 0.4, leftAnkleY: 0.5),
        imageAspectRatio: 1,
      );

      expect(result.maximumAngularVelocityDegreesPerSecond, isNull);
      expect(result.isMoving, isFalse);
    });

    test('removes expired and deselected tracks independently', () {
      final analyzer = PoseMotionAnalyzer();
      for (final id in [1, 2]) {
        analyzer.analyze(
          trackId: id,
          timestampMs: 1000,
          landmarks: samplePose(),
          imageAspectRatio: 1,
        );
      }

      analyzer.retainOnly({2});
      final retained = analyzer.analyze(
        trackId: 2,
        timestampMs: 2000,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );
      final removed = analyzer.analyze(
        trackId: 1,
        timestampMs: 2000,
        landmarks: samplePose(leftAnkleX: 0.4, leftAnkleY: 0.5),
        imageAspectRatio: 1,
      );
      expect(retained.maximumAngularVelocityDegreesPerSecond, closeTo(0, 0.01));
      expect(removed.maximumAngularVelocityDegreesPerSecond, isNull);

      analyzer.remove(2);
      final reset = analyzer.analyze(
        trackId: 2,
        timestampMs: 3000,
        landmarks: samplePose(leftAnkleX: 0.4, leftAnkleY: 0.5),
        imageAspectRatio: 1,
      );
      expect(reset.maximumAngularVelocityDegreesPerSecond, isNull);
    });

    test('rejects non-monotonic timestamps and invalid aspect ratios', () {
      final analyzer = PoseMotionAnalyzer();
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: samplePose(),
        imageAspectRatio: 1,
      );
      expect(
        () => analyzer.analyze(
          trackId: 1,
          timestampMs: 999,
          landmarks: samplePose(),
          imageAspectRatio: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => analyzer.analyze(
          trackId: 2,
          timestampMs: 1000,
          landmarks: samplePose(),
          imageAspectRatio: 0,
        ),
        throwsArgumentError,
      );
    });
  });
}
