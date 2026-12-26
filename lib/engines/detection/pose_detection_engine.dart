import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart' as mlkit;

import '../../core/geometry/normalized_rect.dart';
import '../motion/exercise_motion_analyzer.dart' as motion;
import 'yuv420_nv21_converter.dart';
import 'nv21_region_cropper.dart';
import 'nv21_frame_rotator.dart';
import 'nv21_frame_resizer.dart';

/// Android on-device pose detector for independent selected-person ROIs.
///
/// Camera YUV420 frames are packed, rotated into upright coordinates, cropped
/// per selected person, and resized to ML Kit's recommended input dimensions.
class PoseDetectionEngine {
  PoseDetectionEngine()
      : _detector = mlkit.PoseDetector(
          options: mlkit.PoseDetectorOptions(
            // Each call analyzes a different selected person's ROI. Stream mode tracks
            // the previous call's most prominent person and is unsafe here.
            mode: mlkit.PoseDetectionMode.single,
            model: mlkit.PoseDetectionModel.base,
          ),
        );

  final mlkit.PoseDetector _detector;
  CameraImage? _cachedFrame;
  UprightNv21Frame? _cachedUprightFrame;
  int? _cachedRotationDegrees;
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
    final frame = _uprightNv21For(image, rotationDegrees);
    if (frame == null) return null;
    final input = InputImage.fromBytes(
      bytes: frame.bytes,
      metadata: InputImageMetadata(
        size: Size(frame.width.toDouble(), frame.height.toDouble()),
        rotation: InputImageRotationValue.fromRawValue(0)!,
        format: InputImageFormat.nv21,
        bytesPerRow: frame.width,
      ),
    );
    final poses = await _detector.processImage(input);
    if (poses.isEmpty) return null;

    final raw = poses.first.landmarks;
    final left = _side(
      raw,
      left: true,
      width: frame.width,
      height: frame.height,
    );
    final right = _side(
      raw,
      left: false,
      width: frame.width,
      height: frame.height,
    );
    final leftScore = left.values.fold<double>(0, (sum, p) => sum + p.confidence);
    final rightScore = right.values.fold<double>(0, (sum, p) => sum + p.confidence);
    final points = leftScore >= rightScore ? left : right;

    final all = raw.values
        .where((point) => point.likelihood >= 0.2)
        .toList(growable: false);
    if (all.length < 3) return null;
    final minX = all.map((point) => point.x).reduce((a, b) => a < b ? a : b);
    final maxX = all.map((point) => point.x).reduce((a, b) => a > b ? a : b);
    final minY = all.map((point) => point.y).reduce((a, b) => a < b ? a : b);
    final maxY = all.map((point) => point.y).reduce((a, b) => a > b ? a : b);
    final leftEdge = (minX / frame.width).clamp(0.0, 1.0).toDouble();
    final topEdge = (minY / frame.height).clamp(0.0, 1.0).toDouble();
    final rightEdge = (maxX / frame.width).clamp(0.0, 1.0).toDouble();
    final bottomEdge = (maxY / frame.height).clamp(0.0, 1.0).toDouble();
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
    // Detector boxes are normalized in the upright post-rotation frame.
    // Rotate the packed camera buffer first, then crop in that same space.
    final frame = _uprightNv21For(image, rotationDegrees);
    if (frame == null) return null;
    final crop = Nv21RegionCropper.crop(
      bytes: frame.bytes,
      frameWidth: frame.width,
      frameHeight: frame.height,
      left: region.left,
      top: region.top,
      right: region.right,
      bottom: region.bottom,
      paddingFraction: paddingFraction,
    );
    if (crop == null) return null;
    // ML Kit recommends at least 480x360 input. Preserve the crop aspect ratio
    // while scaling small distant subjects up to that floor.
    final modelFrame = Nv21FrameResizer.resize(
      bytes: crop.bytes,
      width: crop.width,
      height: crop.height,
    );
    if (modelFrame == null) return null;
    final input = InputImage.fromBytes(
      bytes: modelFrame.bytes,
      metadata: InputImageMetadata(
        size: Size(modelFrame.width.toDouble(), modelFrame.height.toDouble()),
        rotation: InputImageRotationValue.fromRawValue(0)!,
        format: InputImageFormat.nv21,
        bytesPerRow: modelFrame.width,
      ),
    );
    final poses = await _detector.processImage(input);
    if (poses.isEmpty) return null;
    final raw = poses.first.landmarks;
    final local = _side(
      raw,
      left: true,
      width: modelFrame.width,
      height: modelFrame.height,
    );
    final rightSide = _side(
      raw,
      left: false,
      width: modelFrame.width,
      height: modelFrame.height,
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
      for (final entry in mapBilateralLandmarks(
        raw,
        width: modelFrame.width,
        height: modelFrame.height,
      ).entries)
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
    final left = crop.fullFrameX(minX / modelFrame.width * crop.width);
    final right = crop.fullFrameX(maxX / modelFrame.width * crop.width);
    final top = crop.fullFrameY(minY / modelFrame.height * crop.height);
    final bottom = crop.fullFrameY(maxY / modelFrame.height * crop.height);
    if (right <= left || bottom <= top) return null;
    return PoseObservation(
      landmarks: mapped,
      bounds: NormalizedRect.fromLTRB(left, top, right, bottom),
    );
  }

  static Map<motion.PoseJoint, motion.PoseLandmark> mapBilateralLandmarks(
    Map<mlkit.PoseLandmarkType, mlkit.PoseLandmark> raw, {
    required int width,
    required int height,
  }) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Pose landmark frame dimensions must be positive.');
    }
    final result = <motion.PoseJoint, motion.PoseLandmark>{};
    const pairs = <(motion.PoseJoint, mlkit.PoseLandmarkType)>[
      (motion.PoseJoint.nose, mlkit.PoseLandmarkType.nose),
      (motion.PoseJoint.leftEyeInner, mlkit.PoseLandmarkType.leftEyeInner),
      (motion.PoseJoint.leftEye, mlkit.PoseLandmarkType.leftEye),
      (motion.PoseJoint.leftEyeOuter, mlkit.PoseLandmarkType.leftEyeOuter),
      (motion.PoseJoint.rightEyeInner, mlkit.PoseLandmarkType.rightEyeInner),
      (motion.PoseJoint.rightEye, mlkit.PoseLandmarkType.rightEye),
      (motion.PoseJoint.rightEyeOuter, mlkit.PoseLandmarkType.rightEyeOuter),
      (motion.PoseJoint.leftEar, mlkit.PoseLandmarkType.leftEar),
      (motion.PoseJoint.rightEar, mlkit.PoseLandmarkType.rightEar),
      (motion.PoseJoint.leftMouth, mlkit.PoseLandmarkType.leftMouth),
      (motion.PoseJoint.rightMouth, mlkit.PoseLandmarkType.rightMouth),
      (motion.PoseJoint.leftShoulder, mlkit.PoseLandmarkType.leftShoulder),
      (motion.PoseJoint.rightShoulder, mlkit.PoseLandmarkType.rightShoulder),
      (motion.PoseJoint.leftElbow, mlkit.PoseLandmarkType.leftElbow),
      (motion.PoseJoint.rightElbow, mlkit.PoseLandmarkType.rightElbow),
      (motion.PoseJoint.leftWrist, mlkit.PoseLandmarkType.leftWrist),
      (motion.PoseJoint.rightWrist, mlkit.PoseLandmarkType.rightWrist),
      (motion.PoseJoint.leftPinky, mlkit.PoseLandmarkType.leftPinky),
      (motion.PoseJoint.rightPinky, mlkit.PoseLandmarkType.rightPinky),
      (motion.PoseJoint.leftIndex, mlkit.PoseLandmarkType.leftIndex),
      (motion.PoseJoint.rightIndex, mlkit.PoseLandmarkType.rightIndex),
      (motion.PoseJoint.leftThumb, mlkit.PoseLandmarkType.leftThumb),
      (motion.PoseJoint.rightThumb, mlkit.PoseLandmarkType.rightThumb),
      (motion.PoseJoint.leftHip, mlkit.PoseLandmarkType.leftHip),
      (motion.PoseJoint.rightHip, mlkit.PoseLandmarkType.rightHip),
      (motion.PoseJoint.leftKnee, mlkit.PoseLandmarkType.leftKnee),
      (motion.PoseJoint.rightKnee, mlkit.PoseLandmarkType.rightKnee),
      (motion.PoseJoint.leftAnkle, mlkit.PoseLandmarkType.leftAnkle),
      (motion.PoseJoint.rightAnkle, mlkit.PoseLandmarkType.rightAnkle),
      (motion.PoseJoint.leftHeel, mlkit.PoseLandmarkType.leftHeel),
      (motion.PoseJoint.rightHeel, mlkit.PoseLandmarkType.rightHeel),
      (motion.PoseJoint.leftFootIndex, mlkit.PoseLandmarkType.leftFootIndex),
      (motion.PoseJoint.rightFootIndex, mlkit.PoseLandmarkType.rightFootIndex),
    ];
    for (final pair in pairs) {
      final point = raw[pair.$2];
      if (point == null ||
          !point.x.isFinite ||
          !point.y.isFinite ||
          !point.likelihood.isFinite ||
          point.likelihood < 0.2 ||
          point.likelihood > 1) {
        continue;
      }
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
      if (point == null || point.likelihood < 0.2) return;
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


  /// Packs and rotates each camera frame once for all selected-person ROIs.
  UprightNv21Frame? _uprightNv21For(
    CameraImage image,
    int rotationDegrees,
  ) {
    if (!const {0, 90, 180, 270}.contains(rotationDegrees)) {
      throw ArgumentError.value(rotationDegrees, 'rotationDegrees');
    }
    if (identical(_cachedFrame, image) &&
        _cachedRotationDegrees == rotationDegrees) {
      return _cachedUprightFrame;
    }
    final packed = Yuv420Nv21Converter.convert(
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
    _cachedFrame = image;
    _cachedRotationDegrees = rotationDegrees;
    _cachedUprightFrame = packed == null
        ? null
        : Nv21FrameRotator.rotate(
            bytes: packed,
            width: image.width,
            height: image.height,
            rotationDegrees: rotationDegrees,
          );
    return _cachedUprightFrame;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cachedFrame = null;
    _cachedUprightFrame = null;
    _cachedRotationDegrees = null;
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
