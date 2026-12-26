import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/motion/exercise_motion_analyzer.dart';
import 'package:object_lock_ai/features/live_camera/pose_track_store.dart';
import 'package:object_lock_ai/features/live_camera/pose_motion_analyzer.dart';

void main() {
  const poseA = {
    PoseJoint.shoulder: PoseLandmark(x: 0.2, y: 0.1, confidence: 0.9),
    PoseJoint.elbow: PoseLandmark(x: 0.3, y: 0.2, confidence: 0.9),
  };
  const poseB = {
    PoseJoint.shoulder: PoseLandmark(x: 0.7, y: 0.1, confidence: 0.8),
    PoseJoint.elbow: PoseLandmark(x: 0.8, y: 0.2, confidence: 0.8),
  };

  group('PoseTrackStore', () {
    test('keeps pose observations independently for multiple track IDs', () {
      final store = PoseTrackStore();
      store.update(trackId: 11, timestampMs: 100, landmarks: poseA);
      store.update(trackId: 22, timestampMs: 120, landmarks: poseB);

      expect(store.states.keys.toSet(), {11, 22});
      expect(store.states[11]!.landmarks[PoseJoint.shoulder]!.x, 0.2);
      expect(store.states[22]!.landmarks[PoseJoint.shoulder]!.x, 0.7);
    });

    test('changing the focused track does not mutate other track state', () {
      final store = PoseTrackStore();
      store.update(trackId: 11, timestampMs: 100, landmarks: poseA);
      store.update(trackId: 22, timestampMs: 120, landmarks: poseB);

      store.update(trackId: 22, timestampMs: 220, landmarks: poseA);

      expect(store.states[11]!.landmarks, poseA);
      expect(store.states[22]!.landmarks, poseA);
      expect(store.states[11]!.lastUpdatedAtMs, 100);
      expect(store.states[22]!.lastUpdatedAtMs, 220);
    });

    test('expires only stale pose state and preserves fresh tracks', () {
      final store = PoseTrackStore(staleAfter: const Duration(milliseconds: 1500));
      store.update(trackId: 11, timestampMs: 100, landmarks: poseA);
      store.update(trackId: 22, timestampMs: 1000, landmarks: poseB);

      final expired = store.expireStale(nowMs: 1700);

      expect(expired, {11});
      expect(store.states.keys.toSet(), {22});
    });

    test('clears one missing target without clearing the others', () {
      final store = PoseTrackStore();
      store.update(trackId: 11, timestampMs: 100, landmarks: poseA);
      store.update(trackId: 22, timestampMs: 100, landmarks: poseB);

      store.remove(11);

      expect(store.states.keys, {22});
    });

    test('rejects invalid IDs, timestamps and non-monotonic per-track updates', () {
      final store = PoseTrackStore();
      expect(
        () => store.update(trackId: -1, timestampMs: 0, landmarks: poseA),
        throwsArgumentError,
      );
      expect(
        () => store.update(trackId: 1, timestampMs: -1, landmarks: poseA),
        throwsArgumentError,
      );
      store.update(trackId: 1, timestampMs: 100, landmarks: poseA);
      expect(
        () => store.update(trackId: 1, timestampMs: 99, landmarks: poseB),
        throwsArgumentError,
      );
    });



    test('stores motion metrics with the matching per-track frame', () {
      final store = PoseTrackStore();
      const metrics = PoseMotionMetrics(
        trackId: 7,
        timestampMs: 1200,
        leftKneeAngleDegrees: 120,
        rightKneeAngleDegrees: 130,
        leftElbowAngleDegrees: null,
        rightElbowAngleDegrees: null,
        leftShoulderAngleDegrees: null,
        rightShoulderAngleDegrees: null,
        maximumAngularVelocityDegreesPerSecond: 35,
        isMoving: true,
      );

      store.update(
        trackId: 7,
        timestampMs: 1200,
        landmarks: {
          PoseJoint.leftKnee: const PoseLandmark(x: 0.4, y: 0.5),
        },
        motion: metrics,
      );

      expect(store.states[7]?.motion, same(metrics));
      expect(
        () => store.update(
          trackId: 8,
          timestampMs: 1200,
          landmarks: {
            PoseJoint.leftKnee: const PoseLandmark(x: 0.4, y: 0.5),
          },
          motion: metrics,
        ),
        throwsArgumentError,
      );
    });

    test('rejects non-finite landmarks and invalid confidence values', () {
      final store = PoseTrackStore();
      expect(
        () => store.update(
          trackId: 1,
          timestampMs: 100,
          landmarks: {
            PoseJoint.shoulder: const PoseLandmark(
              x: double.nan,
              y: 0.2,
              confidence: 0.9,
            ),
          },
        ),
        throwsArgumentError,
      );
      expect(
        () => store.update(
          trackId: 2,
          timestampMs: 100,
          landmarks: {
            PoseJoint.shoulder: const PoseLandmark(
              x: 0.2,
              y: 0.2,
              confidence: 1.2,
            ),
          },
        ),
        throwsArgumentError,
      );
    });

    test('does not expose mutable internal state', () {
      final store = PoseTrackStore();
      store.update(trackId: 11, timestampMs: 100, landmarks: poseA);

      expect(
        () => store.states.clear(),
        throwsUnsupportedError,
      );
      expect(
        () => store.states[11]!.landmarks.clear(),
        throwsUnsupportedError,
      );
    });
  });
}
