import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' as mlkit;

import '../../core/geometry/normalized_rect.dart';
import '../motion/exercise_motion_analyzer.dart' as motion;
import 'yuv420_nv21_converter.dart';
import 'nv21_region_cropper.dart';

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
  CameraImage? _cachedFrame;
  Uint8List? _cachedNv21;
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
    final bytes = _nv21For(image);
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

  /// Runs pose inference only inside [region], then maps landmarks back to
  /// normalized coordinates of the original camera frame. The crop is tied to
  /// the caller's detector track; callers must never re-associate it by IoU.
  Future<PoseObservation?> detectForRegion(
    CameraImage image, {
    required int rotationDegrees,
    required NormalizedRect region,
    double paddingFraction = 0.08,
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
    final fullBytes = _nv21For(image);
    if (fullBytes == null) return null;
    final crop = Nv21RegionCropper.crop(
      bytes: fullBytes,
      frameWidth: image.width,
      frameHeight: image.height,
      left: region.left,
      top: region.top,
      right: region.right,
      bottom: region.bottom,
      paddingFraction: paddingFraction,
    );
    if (crop == null) return null;
    final input = InputImage.fromBytes(
      bytes: crop.bytes,
      metadata: InputImageMetadata(
        size: Size(crop.width.toDouble(), crop.height.toDouble()),
        rotation: rotation,
        format: InputImageFormat.nv21,
        bytesPerRow: crop.width,
      ),
    );
    final poses = await _detector.processImage(input);
    if (poses.isEmpty) return null;
    final raw = poses.first.landmarks;
    final local = _side(
      raw,
      left: true,
      width: crop.width,
      height: crop.height,
    );
    final rightSide = _side(
      raw,
      left: false,
      width: crop.width,
      height: crop.height,
    );
    final localScore = local.values.fold<double>(
      0,
      (sum, point) => sum + point.confidence,
    );
    final rightScore = rightSide.values.fold<double>(
      0,
      (sum, point) => sum + point.confidence,
    );
    final chosen = localScore >= rightScore ? local : rightSide;
    final mapped = <motion.PoseJoint, motion.PoseLandmark>{
      // Preserve side-neutral keys for the existing exercise analyzer.
      for (final entry in chosen.entries)
        entry.key: motion.PoseLandmark(
          x: crop.fullFrameX(entry.value.x * crop.width),
          y: crop.fullFrameY(entry.value.y * crop.height),
          confidence: entry.value.confidence,
        ),
      // Also retain both anatomical sides for the general-purpose skeleton.
      for (final entry in _bilateral(raw, crop.width, crop.height).entries)
        entry.key: motion.PoseLandmark(
          x: crop.fullFrameX(entry.value.x * crop.width),
          y: crop.fullFrameY(entry.value.y * crop.height),
          confidence: entry.value.confidence,
        ),
    };
    final visible = raw.values
        .where((point) => point.likelihood >= 0.2)
        .toList(growable: false);
    if (visible.length < 3) return null;
    final minX = visible.map((p) => p.x).reduce((a, b) => a < b ? a : b);
    final maxX = visible.map((p) => p.x).reduce((a, b) => a > b ? a : b);
    final minY = visible.map((p) => p.y).reduce((a, b) => a < b ? a : b);
    final maxY = visible.map((p) => p.y).reduce((a, b) => a > b ? a : b);
    final left = crop.fullFrameX(minX);
    final right = crop.fullFrameX(maxX);
    final top = crop.fullFrameY(minY);
    final bottom = crop.fullFrameY(maxY);
    if (right <= left || bottom <= top) return null;
    return PoseObservation(
      landmarks: mapped,
      bounds: NormalizedRect.fromLTRB(left, top, right, bottom),
    );
  }

  Map<motion.PoseJoint, motion.PoseLandmark> _bilateral(
    Map<mlkit.PoseLandmarkType, mlkit.PoseLandmark> raw,
    int width,
    int height,
  ) {
    final result = <motion.PoseJoint, motion.PoseLandmark>{};
    const pairs = <(motion.PoseJoint, mlkit.PoseLandmarkType)>[
      (motion.PoseJoint.leftShoulder, mlkit.PoseLandmarkType.leftShoulder),
      (motion.PoseJoint.leftElbow, mlkit.PoseLandmarkType.leftElbow),
      (motion.PoseJoint.leftWrist, mlkit.PoseLandmarkType.leftWrist),
      (motion.PoseJoint.leftHip, mlkit.PoseLandmarkType.leftHip),
      (motion.PoseJoint.leftKnee, mlkit.PoseLandmarkType.leftKnee),
      (motion.PoseJoint.leftAnkle, mlkit.PoseLandmarkType.leftAnkle),
      (motion.PoseJoint.rightShoulder, mlkit.PoseLandmarkType.rightShoulder),
      (motion.PoseJoint.rightElbow, mlkit.PoseLandmarkType.rightElbow),
      (motion.PoseJoint.rightWrist, mlkit.PoseLandmarkType.rightWrist),
      (motion.PoseJoint.rightHip, mlkit.PoseLandmarkType.rightHip),
      (motion.PoseJoint.rightKnee, mlkit.PoseLandmarkType.rightKnee),
      (motion.PoseJoint.rightAnkle, mlkit.PoseLandmarkType.rightAnkle),
    ];
    for (final pair in pairs) {
      final point = raw[pair.$2];
      if (point == null || point.likelihood < 0.2) continue;
      result[pair.$1] = motion.PoseLandmark(
        x: point.x / width,
        y: point.y / height,
        confidence: point.likelihood,
      );
    }
    return result;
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


  /// Converts each camera frame at most once even when several selected
  /// person ROIs are inferred sequentially from that same frame.
  Uint8List? _nv21For(CameraImage image) {
    if (identical(_cachedFrame, image)) return _cachedNv21;
    _cachedFrame = image;
    _cachedNv21 = Yuv420Nv21Converter.convert(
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
    return _cachedNv21;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cachedFrame = null;
    _cachedNv21 = null;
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
