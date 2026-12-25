import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/motion/exercise_motion_analyzer.dart';

void main() {
  PoseLandmark point(double x, double y, [double confidence = 0.95]) =>
      PoseLandmark(x: x, y: y, confidence: confidence);

  Map<PoseJoint, PoseLandmark> kneeAngle(double degrees) {
    if (degrees >= 179) {
      return {
        PoseJoint.hip: point(0, 0),
        PoseJoint.knee: point(0, 1),
        PoseJoint.ankle: point(0, 2),
      };
    }
    if (degrees <= 91) {
      return {
        PoseJoint.hip: point(0, 0),
        PoseJoint.knee: point(0, 1),
        PoseJoint.ankle: point(1, 1),
      };
    }
    return {
      PoseJoint.hip: point(0, 0),
      PoseJoint.knee: point(0, 1),
      PoseJoint.ankle: point(0.5, 1.866),
    };
  }

  group('ExerciseMotionAnalyzer', () {
    test('counts a complete squat only after return to standing', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);

      final standing = analyzer.analyze(
        trackId: 7,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );
      final bottom = analyzer.analyze(
        trackId: 7,
        timestampMs: 1200,
        landmarks: kneeAngle(90),
      );
      final rising = analyzer.analyze(
        trackId: 7,
        timestampMs: 1400,
        landmarks: kneeAngle(130),
      );
      final returned = analyzer.analyze(
        trackId: 7,
        timestampMs: 1600,
        landmarks: kneeAngle(180),
      );

      expect(standing.repCount, 0);
      expect(bottom.phase, ExercisePhase.bottom);
      expect(rising.phase, ExercisePhase.rising);
      expect(returned.completedRepetition, isTrue);
      expect(returned.repCount, 1);
    });

    test('does not count a partial repetition', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );
      final partial = analyzer.analyze(
        trackId: 1,
        timestampMs: 1200,
        landmarks: kneeAngle(120),
      );

      expect(partial.repCount, 0);
      expect(partial.completedRepetition, isFalse);
    });

    test('rejects a brief noisy dip that does not sustain the bottom phase', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1050,
        landmarks: kneeAngle(90),
      );
      final returned = analyzer.analyze(
        trackId: 1,
        timestampMs: 1100,
        landmarks: kneeAngle(180),
      );

      expect(returned.completedRepetition, isFalse);
      expect(returned.repCount, 0);
    });

    test('keeps repetition counts independent for each tracked person', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1100,
        landmarks: kneeAngle(90),
      );
      final otherPerson = analyzer.analyze(
        trackId: 2,
        timestampMs: 1100,
        landmarks: kneeAngle(180),
      );

      expect(otherPerson.repCount, 0);
      expect(analyzer.repCountFor(1), 0);
      expect(analyzer.repCountFor(2), 0);
    });

    test('resets repetition continuity when required landmarks drop out', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(trackId: 1, timestampMs: 1000, landmarks: kneeAngle(180));
      analyzer.analyze(trackId: 1, timestampMs: 1100, landmarks: kneeAngle(90));

      final invalid = analyzer.analyze(
        trackId: 1,
        timestampMs: 1200,
        landmarks: {
          PoseJoint.hip: point(0, 0, 0.1),
          PoseJoint.knee: point(0, 1),
          PoseJoint.ankle: point(1, 1),
        },
      );
      final returned = analyzer.analyze(
        trackId: 1,
        timestampMs: 1600,
        landmarks: kneeAngle(180),
      );

      expect(invalid.isValid, isFalse);
      expect(invalid.phase, ExercisePhase.awaitingStart);
      expect(returned.completedRepetition, isFalse);
      expect(returned.repCount, 0);
    });

    test('counts one track complete while keeping another track independent', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(trackId: 1, timestampMs: 1000, landmarks: kneeAngle(180));
      analyzer.analyze(trackId: 2, timestampMs: 1000, landmarks: kneeAngle(180));
      analyzer.analyze(trackId: 1, timestampMs: 1100, landmarks: kneeAngle(90));
      analyzer.analyze(trackId: 1, timestampMs: 1300, landmarks: kneeAngle(130));
      final completed = analyzer.analyze(
        trackId: 1,
        timestampMs: 1500,
        landmarks: kneeAngle(180),
      );

      expect(completed.completedRepetition, isTrue);
      expect(analyzer.repCountFor(1), 1);
      expect(analyzer.repCountFor(2), 0);
    });

    test('ignores low-confidence or missing landmarks without counting', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );
      final lowConfidence = analyzer.analyze(
        trackId: 1,
        timestampMs: 1200,
        landmarks: {
          PoseJoint.hip: point(0, 0, 0.2),
          PoseJoint.knee: point(0, 1),
          PoseJoint.ankle: point(1, 1),
        },
      );

      expect(lowConfidence.isValid, isFalse);
      expect(lowConfidence.repCount, 0);
    });

    test('does not count a repetition across a long pose-observation gap', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1200,
        landmarks: kneeAngle(90),
      );
      final afterGap = analyzer.analyze(
        trackId: 1,
        timestampMs: 4000,
        landmarks: kneeAngle(180),
      );

      expect(afterGap.completedRepetition, isFalse);
      expect(afterGap.repCount, 0);
      expect(afterGap.phase, ExercisePhase.ready);
    });

    test('rejects out-of-order frames for the same track', () {
      final analyzer = ExerciseMotionAnalyzer(profile: ExerciseProfile.squat);
      analyzer.analyze(
        trackId: 1,
        timestampMs: 1000,
        landmarks: kneeAngle(180),
      );

      expect(
        () => analyzer.analyze(
          trackId: 1,
          timestampMs: 999,
          landmarks: kneeAngle(90),
        ),
        throwsArgumentError,
      );
    });

    test('computes a straight joint angle as 180 degrees', () {
      final angle = calculateJointAngle(
        first: point(0, 0),
        joint: point(0, 1),
        last: point(0, 2),
      );
      expect(angle, closeTo(180, 0.001));
    });
  });
}
