import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart'
    as mlkit;
import 'package:object_lock_ai/engines/detection/pose_detection_engine.dart';
import 'package:object_lock_ai/engines/motion/exercise_motion_analyzer.dart';

void main() {
  group('PoseDetectionEngine.mapBilateralLandmarks', () {
    test('maps all 33 ML Kit landmarks into normalized frame coordinates', () {
      final raw = <mlkit.PoseLandmarkType, mlkit.PoseLandmark>{
        for (final type in mlkit.PoseLandmarkType.values)
          type: mlkit.PoseLandmark(
            type: type,
            x: 320,
            y: 240,
            z: 0,
            likelihood: 0.95,
          ),
      };

      final mapped = PoseDetectionEngine.mapBilateralLandmarks(
        raw,
        width: 640,
        height: 480,
      );

      expect(mapped.length, 33);
      expect(mapped[PoseJoint.nose]?.x, closeTo(0.5, 0.001));
      expect(mapped[PoseJoint.leftEyeInner]?.y, closeTo(0.5, 0.001));
      expect(mapped[PoseJoint.rightFootIndex]?.x, closeTo(0.5, 0.001));
      expect(mapped[PoseJoint.leftHeel]?.confidence, 0.95);
    });

    test('omits low-confidence and non-finite landmarks', () {
      final raw = <mlkit.PoseLandmarkType, mlkit.PoseLandmark>{
        mlkit.PoseLandmarkType.nose: mlkit.PoseLandmark(
          type: mlkit.PoseLandmarkType.nose,
          x: 10,
          y: 10,
          z: 0,
          likelihood: 0.1,
        ),
        mlkit.PoseLandmarkType.leftShoulder: mlkit.PoseLandmark(
          type: mlkit.PoseLandmarkType.leftShoulder,
          x: double.nan,
          y: 10,
          z: 0,
          likelihood: 0.9,
        ),
      };

      final mapped = PoseDetectionEngine.mapBilateralLandmarks(
        raw,
        width: 640,
        height: 480,
      );

      expect(mapped, isEmpty);
    });

    test('rejects invalid frame dimensions', () {
      expect(
        () => PoseDetectionEngine.mapBilateralLandmarks(
          const {},
          width: 0,
          height: 480,
        ),
        throwsArgumentError,
      );
    });
  });
}
