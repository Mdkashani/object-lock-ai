import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' as mlkit;

import '../../core/geometry/normalized_rect.dart';
import '../motion/exercise_motion_analyzer.dart' as motion;
import 'yuv420_nv21_converter.dart';

/// Android on-device pose detector for the currently most prominent person.
///
/// The camera plugin supplies YUV420 planes. ML Kit's byte-input contract uses
/// NV21 on Android, so this adapter performs an explicit stride-aware
/// YUV420-to-NV21 conversion before inference.
class PoseDetectionEngine {
  PoseDetectionEngine()
      : _detector = mlkit.PoseDetector(
          options: mlkit.PoseDetectorOptions(
            mode: mlkit.PoseDetectionMode.stream,
            model: mlkit.PoseDetectionModel.base,
          ),
        );

  final mlkit.PoseDetector _detector;
  bool _closed = false;

  Future<PoseObservation?> detect(
    CameraImage image, {
    required int rotationDegrees,
  }) async {
    if (_closed) throw StateError('Pose detector is closed.');
    if (!Platform.isAndroid) {
      throw UnsupportedError('Live pose detection is currently Android-only.');
    }
    if (image.format.group != ImageFormatGroup.yuv420 ||
        image.planes.length < 3) {
      return null;
    }
    final rotation = InputImageRotationValue.fromRawValue(rotationDegrees);
    if (rotation == null) {
      throw ArgumentError.value(rotationDegrees, 'rotationDegrees');
    }
    final bytes = Yuv420Nv21Converter.convert(
      width: image.width,
      height: image.height,
      y: Yuv420PlaneData(
        bytes: image.planes[0].bytes,
        bytesPerRow: image.planes[0].bytesPerRow,
        bytesPerPixel: image.planes[0].bytesPerPixel ?? 1,
      ),
      u: Yuv420PlaneData(
        bytes: image.planes[1].bytes,
        bytesPerRow: image.planes[1].bytesPerRow,
        bytesPerPixel: image.planes[1].bytesPerPixel ?? 1,
      ),
      v: Yuv420PlaneData(
        bytes: image.planes[2].bytes,
        bytesPerRow: image.planes[2].bytesPerRow,
        bytesPerPixel: image.planes[2].bytesPerPixel ?? 1,
      ),
    );
    if (bytes == null) return null;

    final input = InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: InputImageFormat.nv21,
        bytesPerRow: image.width,
      ),
    );
    final poses = await _detector.processImage(input);
    if (poses.isEmpty) return null;

    // ML Kit Pose Detection returns the most prominent pose. Keep this
    // limitation explicit; caller must associate its bounds with the selected
    // detector-backed person track before presenting a coaching result.
    final pose = poses.first;
    final raw = pose.landmarks;
    final points = <motion.PoseJoint, motion.PoseLandmark>{};
    final left = _side(raw, left: true, width: image.width, height: image.height);
    final right = _side(raw, left: false, width: image.width, height: image.height);
    final leftScore = left.values.fold<double>(0, (sum, p) => sum + p.confidence);
    final rightScore = right.values.fold<double>(0, (sum, p) => sum + p.confidence);
    points.addAll(leftScore >= rightScore ? left : right);

    final all = raw.values
        .where((point) => point.likelihood >= 0.2)
        .toList(growable: false);
    if (all.length < 3) return null;
    final minX = all.map((point) => point.x).reduce((a, b) => a < b ? a : b);
    final maxX = all.map((point) => point.x).reduce((a, b) => a > b ? a : b);
    final minY = all.map((point) => point.y).reduce((a, b) => a < b ? a : b);
    final maxY = all.map((point) => point.y).reduce((a, b) => a > b ? a : b);
    final leftEdge = (minX / image.width).clamp(0.0, 1.0).toDouble();
    final topEdge = (minY / image.height).clamp(0.0, 1.0).toDouble();
    final rightEdge = (maxX / image.width).clamp(0.0, 1.0).toDouble();
    final bottomEdge = (maxY / image.height).clamp(0.0, 1.0).toDouble();
    if (rightEdge <= leftEdge || bottomEdge <= topEdge) return null;

    return PoseObservation(
      landmarks: points,
      bounds: NormalizedRect.fromLTRB(
        leftEdge,
        topEdge,
        rightEdge,
        bottomEdge,
      ),
    );
  }

  Map<motion.PoseJoint, motion.PoseLandmark> _side(
    Map<mlkit.PoseLandmarkType, mlkit.PoseLandmark> raw, {
    required bool left,
    required int width,
    required int height,
  }) {
    final hipType = left ? mlkit.PoseLandmarkType.leftHip : mlkit.PoseLandmarkType.rightHip;
    final kneeType = left ? mlkit.PoseLandmarkType.leftKnee : mlkit.PoseLandmarkType.rightKnee;
    final ankleType = left ? mlkit.PoseLandmarkType.leftAnkle : mlkit.PoseLandmarkType.rightAnkle;
    final shoulderType = left
        ? mlkit.PoseLandmarkType.leftShoulder
        : mlkit.PoseLandmarkType.rightShoulder;
    final elbowType = left
        ? mlkit.PoseLandmarkType.leftElbow
        : mlkit.PoseLandmarkType.rightElbow;
    final wristType = left ? mlkit.PoseLandmarkType.leftWrist : mlkit.PoseLandmarkType.rightWrist;
    final result = <motion.PoseJoint, motion.PoseLandmark>{};
    void add(motion.PoseJoint joint, mlkit.PoseLandmarkType type) {
      final point = raw[type];
      if (point == null) return;
      result[joint] = motion.PoseLandmark(
        x: point.x / width,
        y: point.y / height,
        confidence: point.likelihood,
      );
    }
    add(motion.PoseJoint.shoulder, shoulderType);
    add(motion.PoseJoint.elbow, elbowType);
    add(motion.PoseJoint.wrist, wristType);
    add(motion.PoseJoint.hip, hipType);
    add(motion.PoseJoint.knee, kneeType);
    add(motion.PoseJoint.ankle, ankleType);
    return result;
  }


  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _detector.close();
  }
}

class PoseObservation {
  const PoseObservation({
    required this.landmarks,
    required this.bounds,
  });

  final Map<motion.PoseJoint, motion.PoseLandmark> landmarks;
  final NormalizedRect bounds;
}
