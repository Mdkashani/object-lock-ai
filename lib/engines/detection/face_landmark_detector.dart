import 'dart:typed_data';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:flutter_litert/flutter_litert.dart' show CameraFrameRotation;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

class FaceLandmarkPoint {
  const FaceLandmarkPoint({
    required this.name,
    required this.position,
  });

  final String name;

  /// Normalized in the rotation-corrected image coordinate space.
  final Offset position;
}

class FaceLandmarkObservation {
  const FaceLandmarkObservation({
    required this.normalizedBounds,
    required this.points,
    required this.trackingId,
  });

  final Rect normalizedBounds;
  final List<FaceLandmarkPoint> points;
  final int? trackingId;
}

/// Lightweight on-device facial geometry detection.
///
/// This detects face locations and landmarks only. It does not identify a
/// person, recognize identity, or compare faces across recordings.
class FaceLandmarkDetector {
  FaceLandmarkDetector()
      : _detector = FaceDetector(
          options: FaceDetectorOptions(
            enableLandmarks: true,
            enableContours: false,
            enableClassification: false,
            enableTracking: true,
            minFaceSize: 0.1,
            performanceMode: FaceDetectorMode.fast,
          ),
        );

  final FaceDetector _detector;

  Future<List<FaceLandmarkObservation>> detect(
    CameraImage image, {
    required CameraFrameRotation? rotation,
  }) async {
    if (image.planes.length != 3) return const [];
    final bytes = convertYuv420PlanesToNv21(
      width: image.width,
      height: image.height,
      yBytes: image.planes[0].bytes,
      yRowStride: image.planes[0].bytesPerRow,
      yPixelStride: image.planes[0].bytesPerPixel ?? 1,
      uBytes: image.planes[1].bytes,
      uRowStride: image.planes[1].bytesPerRow,
      uPixelStride: image.planes[1].bytesPerPixel ?? 1,
      vBytes: image.planes[2].bytes,
      vRowStride: image.planes[2].bytesPerRow,
      vPixelStride: image.planes[2].bytesPerPixel ?? 1,
    );

    final inputImage = InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: _inputRotation(rotation),
        format: InputImageFormat.nv21,
        bytesPerRow: image.width,
      ),
    );
    final faces = await _detector.processImage(inputImage);
    final rotated = rotation == CameraFrameRotation.cw90 ||
        rotation == CameraFrameRotation.cw270;
    final outputWidth = (rotated ? image.height : image.width).toDouble();
    final outputHeight = (rotated ? image.width : image.height).toDouble();

    return faces.map((face) {
      final bounds = face.boundingBox;
      final normalizedBounds = Rect.fromLTRB(
        (bounds.left / outputWidth).clamp(0.0, 1.0).toDouble(),
        (bounds.top / outputHeight).clamp(0.0, 1.0).toDouble(),
        (bounds.right / outputWidth).clamp(0.0, 1.0).toDouble(),
        (bounds.bottom / outputHeight).clamp(0.0, 1.0).toDouble(),
      );
      const landmarkNames = <FaceLandmarkType, String>{
        FaceLandmarkType.leftEye: 'left eye',
        FaceLandmarkType.rightEye: 'right eye',
        FaceLandmarkType.noseBase: 'nose',
        FaceLandmarkType.leftMouth: 'left mouth',
        FaceLandmarkType.rightMouth: 'right mouth',
        FaceLandmarkType.bottomMouth: 'mouth',
      };
      final points = <FaceLandmarkPoint>[];
      for (final entry in landmarkNames.entries) {
        final landmark = face.landmarks[entry.key];
        if (landmark == null) continue;
        final point = landmark.position;
        points.add(FaceLandmarkPoint(
          name: entry.value,
          position: Offset(
            (point.x / outputWidth).clamp(0.0, 1.0).toDouble(),
            (point.y / outputHeight).clamp(0.0, 1.0).toDouble(),
          ),
        ));
      }
      return FaceLandmarkObservation(
        normalizedBounds: normalizedBounds,
        points: List.unmodifiable(points),
        trackingId: face.trackingId,
      );
    }).toList(growable: false);
  }

  InputImageRotation _inputRotation(CameraFrameRotation? rotation) {
    return switch (rotation) {
      CameraFrameRotation.cw90 => InputImageRotation.rotation90deg,
      CameraFrameRotation.cw180 => InputImageRotation.rotation180deg,
      CameraFrameRotation.cw270 => InputImageRotation.rotation270deg,
      null => InputImageRotation.rotation0deg,
    };
  }

  Future<void> close() => _detector.close();
}

/// Converts Android's three-plane YUV420_888 camera image to the single-plane
/// NV21 layout accepted by ML Kit. Row and pixel strides are respected.
Uint8List convertYuv420PlanesToNv21({
  required int width,
  required int height,
  required Uint8List yBytes,
  required int yRowStride,
  required int yPixelStride,
  required Uint8List uBytes,
  required int uRowStride,
  required int uPixelStride,
  required Uint8List vBytes,
  required int vRowStride,
  required int vPixelStride,
}) {
  if (width <= 0 ||
      height <= 0 ||
      width.isOdd ||
      height.isOdd ||
      yRowStride <= 0 ||
      yPixelStride <= 0 ||
      uRowStride <= 0 ||
      uPixelStride <= 0 ||
      vRowStride <= 0 ||
      vPixelStride <= 0) {
    throw ArgumentError('Invalid YUV420 dimensions or plane strides.');
  }

  final ySize = width * height;
  final output = Uint8List(ySize + ySize ~/ 2);
  for (var row = 0; row < height; row++) {
    for (var column = 0; column < width; column++) {
      final columnOffset = column * yPixelStride;
      final sourceIndex = row * yRowStride + columnOffset;
      if (columnOffset >= yRowStride || sourceIndex >= yBytes.length) {
        throw ArgumentError('Y plane is shorter than its declared strides.');
      }
      output[row * width + column] = yBytes[sourceIndex];
    }
  }

  var outputIndex = ySize;
  for (var row = 0; row < height ~/ 2; row++) {
    for (var column = 0; column < width ~/ 2; column++) {
      final uColumnOffset = column * uPixelStride;
      final vColumnOffset = column * vPixelStride;
      final uIndex = row * uRowStride + uColumnOffset;
      final vIndex = row * vRowStride + vColumnOffset;
      if (uColumnOffset >= uRowStride ||
          vColumnOffset >= vRowStride ||
          uIndex >= uBytes.length ||
          vIndex >= vBytes.length) {
        throw ArgumentError('Chroma plane is shorter than its declared strides.');
      }
      output[outputIndex++] = vBytes[vIndex];
      output[outputIndex++] = uBytes[uIndex];
    }
  }
  return output;
}
