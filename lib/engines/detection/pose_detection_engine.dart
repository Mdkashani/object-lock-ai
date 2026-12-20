import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' as mlkit;

import '../../core/geometry/normalized_rect.dart';
import '../motion/exercise_motion_analyzer.dart' as motion;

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
    final rotation = InputImageRotationValue.fromRawValue(rotationDegrees);
    if (rotation == null) {
      throw ArgumentError.value(rotationDegrees, 'rotationDegrees');
    }
    final bytes = _yuv420ToNv21(image);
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

  Uint8List? _yuv420ToNv21(CameraImage image) {
    final width = image.width;
    final height = image.height;
    if (width <= 0 ||
        height <= 0 ||
        width.isOdd ||
        height.isOdd ||
        image.planes.length < 3) {
      return null;
    }
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];
    final ySize = width * height;
    final chromaWidth = width ~/ 2;
    final chromaHeight = height ~/ 2;
    final output = Uint8List(ySize + chromaWidth * chromaHeight * 2);

    for (var y = 0; y < height; y++) {
      final row = y * yPlane.bytesPerRow;
      for (var x = 0; x < width; x++) {
        final index = row + x * (yPlane.bytesPerPixel ?? 1);
        if (index >= yPlane.bytes.length) return null;
        output[y * width + x] = yPlane.bytes[index];
      }
    }

    var outputIndex = ySize;
    for (var y = 0; y < chromaHeight; y++) {
      for (var x = 0; x < chromaWidth; x++) {
        final uIndex = y * uPlane.bytesPerRow +
            x * (uPlane.bytesPerPixel ?? 1);
        final vIndex = y * vPlane.bytesPerRow +
            x * (vPlane.bytesPerPixel ?? 1);
        if (uIndex >= uPlane.bytes.length || vIndex >= vPlane.bytes.length) {
          return null;
        }
        // NV21 stores interleaved V then U chroma bytes.
        output[outputIndex++] = vPlane.bytes[vIndex];
        output[outputIndex++] = uPlane.bytes[uIndex];
      }
    }
    return output;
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
