import 'dart:typed_data';
import 'dart:ui';

import 'package:camera/camera.dart';
import 'package:face_detection_tflite/face_detection_tflite_native.dart' as face;
import 'package:flutter_litert/flutter_litert.dart'
    show CameraFrameRotation, prepareCameraFrameFromImage;

/// One face detected in a live or encoded image and its on-device embedding.
///
/// The embedding is biometric data. Keep it in memory only unless the user
/// explicitly enables an enrollment workflow with protected local storage.
class FaceEmbeddingObservation {
  const FaceEmbeddingObservation({
    required this.bounds,
    required this.embedding,
    required this.trackingId,
  });

  /// Pixel-space bounds in the decoded source image.
  final Rect bounds;

  /// Geometric ID from the embedding detector; not a persistent identity.
  final int? trackingId;

  /// L2-normalized 256-dimensional vector from Intel face-reidentification-0095.
  final Float32List embedding;
}

/// Isolated adapter for on-device face embedding extraction.
///
/// This module extracts embeddings but does not persist them or assign names.
/// The application-level identity repository is a separate consent-gated
/// component. Callers must supply an explicit matching threshold that
/// has been calibrated for their own camera, population, and operating
/// conditions. The upstream LFW threshold is not a validated masked-face
/// threshold.
class FaceEmbeddingEngine {
  face.FaceDetector? _detector;

  bool get isInitialized => _detector != null;

  Future<void> initialize() async {
    if (_detector != null) return;
    _detector = await face.FaceDetector.create(
      model: face.FaceDetectionModel.backCamera,
      enableTracking: true,
    );
  }

  /// Detects all faces in [encodedImage] and extracts one embedding per face.
  ///
  /// Input must be an encoded JPEG/PNG image. For live camera frames, use
  /// [extractFromCameraImage], which shares one rotation-corrected matrix
  /// between face detection and embedding extraction.
  Future<List<FaceEmbeddingObservation>> extractFromEncodedImage(
    Uint8List encodedImage,
  ) async {
    if (encodedImage.isEmpty) {
      throw ArgumentError.value(encodedImage, 'encodedImage', 'Must not be empty.');
    }
    final detector = _detector;
    if (detector == null) {
      throw StateError('FaceEmbeddingEngine.initialize() must be called first.');
    }

    final faces = await detector.detectFacesFromBytes(
      encodedImage,
      mode: face.FaceDetectionMode.standard,
    );
    final observations = <FaceEmbeddingObservation>[];
    for (final detectedFace in faces) {
      final embedding = await detector.getFaceEmbedding(
        detectedFace,
        encodedImage,
      );
      if (!isValidEmbedding(embedding)) {
        throw StateError('The face model returned an invalid embedding.');
      }
      observations.add(FaceEmbeddingObservation(
        bounds: _rectFromBoundingBox(detectedFace.boundingBox),
        embedding: embedding,
        trackingId: detectedFace.trackingId,
      ));
    }
    return List.unmodifiable(observations);
  }

  /// Detects and embeds faces from the live YUV camera frame.
  ///
  /// The same prepared, rotation-corrected BGR matrix is used for detection
  /// and embedding, so face coordinates cannot drift between two differently
  /// converted images. The matrix is always released after inference.
  Future<List<FaceEmbeddingObservation>> extractFromCameraImage(
    CameraImage image, {
    required CameraFrameRotation? rotation,
    int maxDimension = 640,
  }) async {
    if (maxDimension < 128) {
      throw ArgumentError.value(
        maxDimension,
        'maxDimension',
        'Must be at least 128 pixels for face embedding.',
      );
    }
    final detector = _detector;
    if (detector == null) {
      throw StateError('FaceEmbeddingEngine.initialize() must be called first.');
    }

    final cameraFrame = prepareCameraFrameFromImage(
      image,
      rotation: rotation,
    );
    if (cameraFrame == null) return const [];

    final mat = face.cameraFrameToBgrMat(
      cameraFrame,
      maxDim: maxDimension,
    );
    try {
      // Standard mode supplies the eye landmarks required by the alignment
      // stage used by the embedding model.
      final faces = await detector.detectFacesFromMat(
        mat,
        mode: face.FaceDetectionMode.standard,
      );
      final observations = <FaceEmbeddingObservation>[];
      for (final detectedFace in faces) {
        final embedding = await detector.getFaceEmbeddingFromMat(
          detectedFace,
          mat,
        );
        if (!isValidEmbedding(embedding)) {
          throw StateError('The face model returned an invalid embedding.');
        }
        observations.add(FaceEmbeddingObservation(
          bounds: _rectFromBoundingBox(detectedFace.boundingBox),
          embedding: embedding,
          trackingId: detectedFace.trackingId,
        ));
      }
      return List.unmodifiable(observations);
    } finally {
      mat.dispose();
    }
  }

  /// Converts all four corners to an axis-aligned rectangle in source pixels.
  static Rect _rectFromBoundingBox(face.BoundingBox box) {
    final corners = box.corners;
    if (corners.isEmpty) {
      throw StateError('The face model returned an empty bounding box.');
    }
    if (corners.any((point) => !point.x.isFinite || !point.y.isFinite)) {
      throw StateError('The face model returned non-finite face bounds.');
    }
    var left = corners.first.x;
    var top = corners.first.y;
    var right = left;
    var bottom = top;
    for (final point in corners.skip(1)) {
      if (point.x < left) left = point.x;
      if (point.x > right) right = point.x;
      if (point.y < top) top = point.y;
      if (point.y > bottom) bottom = point.y;
    }
    if (right <= left || bottom <= top) {
      throw StateError('The face model returned an invalid face rectangle.');
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// Validates the output shape and rejects NaN, infinity, and zero vectors.
  static bool isValidEmbedding(Float32List vector) {
    if (vector.length != 256) return false;
    var squaredNorm = 0.0;
    for (final value in vector) {
      if (!value.isFinite) return false;
      squaredNorm += value * value;
    }
    return squaredNorm.isFinite && squaredNorm > 1e-12;
  }

  /// Cosine similarity for two vectors emitted by the same model version.
  static double similarity(Float32List a, Float32List b) {
    if (!isValidEmbedding(a) || !isValidEmbedding(b)) {
      throw ArgumentError('Both inputs must be valid 256-dimensional embeddings.');
    }
    return face.FaceDetector.compareFaces(a, b);
  }

  /// Returns a match decision only when the caller supplies a calibrated
  /// threshold. This does not imply reliable recognition with face masks.
  static bool matches(
    Float32List a,
    Float32List b, {
    required double threshold,
  }) {
    if (!threshold.isFinite || threshold < 0 || threshold > 1) {
      throw ArgumentError.value(threshold, 'threshold', 'Must be between 0 and 1.');
    }
    return similarity(a, b) >= threshold;
  }

  Future<void> dispose() async {
    final detector = _detector;
    _detector = null;
    await detector?.dispose();
  }
}
