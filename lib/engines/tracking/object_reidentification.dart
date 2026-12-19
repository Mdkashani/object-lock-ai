import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/geometry/normalized_rect.dart';

/// Illumination-normalized grayscale appearance sampled from an object crop.
/// This is a lightweight re-identification cue, not a semantic embedding.
class ObjectAppearanceSignature {
  ObjectAppearanceSignature._(this.values);

  static const int gridSize = 8;
  final Float32List values;

  factory ObjectAppearanceSignature.fromLuma({
    required Uint8List luma,
    required int width,
    required int height,
    required int rowStride,
    required int pixelStride,
    required NormalizedRect region,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        pixelStride <= 0 ||
        rowStride < width * pixelStride ||
        luma.length < (height - 1) * rowStride +
            (width - 1) * pixelStride + 1 ||
        !region.left.isFinite ||
        !region.top.isFinite ||
        !region.right.isFinite ||
        !region.bottom.isFinite ||
        region.left < 0 ||
        region.top < 0 ||
        region.right > 1 ||
        region.bottom > 1 ||
        region.width <= 0 ||
        region.height <= 0) {
      throw ArgumentError('Invalid luma frame or object region.');
    }

    final left = (region.left * width).floor().clamp(0, width - 1).toInt();
    final top = (region.top * height).floor().clamp(0, height - 1).toInt();
    final right = (region.right * width).ceil().clamp(left + 1, width).toInt();
    final bottom = (region.bottom * height).ceil().clamp(top + 1, height).toInt();
    final samples = Float32List(gridSize * gridSize);
    var mean = 0.0;
    var index = 0;
    for (var gy = 0; gy < gridSize; gy++) {
      final y = top + (((gy + 0.5) * (bottom - top) / gridSize).floor());
      for (var gx = 0; gx < gridSize; gx++) {
        final x = left + (((gx + 0.5) * (right - left) / gridSize).floor());
        final value = luma[y * rowStride + x * pixelStride].toDouble();
        samples[index++] = value;
        mean += value;
      }
    }

    mean /= samples.length;
    var squaredNorm = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final centered = samples[i] - mean;
      samples[i] = centered;
      squaredNorm += centered * centered;
    }
    final norm = math.sqrt(squaredNorm);
    if (!norm.isFinite || norm < 1e-6) {
      throw StateError('Object crop has insufficient visual texture.');
    }
    for (var i = 0; i < samples.length; i++) {
      samples[i] /= norm;
    }
    return ObjectAppearanceSignature._(samples);
  }

  /// Cosine similarity in [-1, 1]. Uniform brightness offsets are normalized.
  double similarityTo(ObjectAppearanceSignature other) {
    var dot = 0.0;
    for (var i = 0; i < values.length; i++) {
      dot += values[i] * other.values[i];
    }
    return dot.clamp(-1.0, 1.0).toDouble();
  }
}

class ObjectIdentityMatch {
  const ObjectIdentityMatch({
    required this.identityKey,
    required this.label,
    required this.displayName,
    required this.similarity,
  });

  final String identityKey;
  final String label;
  final String displayName;
  final double similarity;
}

class _ObjectIdentityMemory {
  _ObjectIdentityMemory({
    required this.identityKey,
    required this.label,
    required this.displayName,
    required this.lastSeenMs,
    required ObjectAppearanceSignature signature,
  }) : signatures = [signature];

  final String identityKey;
  final String label;
  String displayName;
  int lastSeenMs;
  final List<ObjectAppearanceSignature> signatures;
}

/// Long-lived, category-scoped appearance gallery for manually named objects.
/// Entries survive temporary detector-track expiry within the camera session.
class ObjectReidentificationGallery {
  ObjectReidentificationGallery({
    this.minimumSimilarity = 0.82,
    this.minimumMargin = 0.08,
    this.retention = const Duration(hours: 24),
    this.maximumSamplesPerObject = 5,
  }) {
    if (!minimumSimilarity.isFinite ||
        minimumSimilarity < -1 ||
        minimumSimilarity > 1 ||
        !minimumMargin.isFinite ||
        minimumMargin < 0 ||
        retention <= Duration.zero ||
        maximumSamplesPerObject < 1) {
      throw ArgumentError('Invalid object re-identification policy.');
    }
  }

  final double minimumSimilarity;
  final double minimumMargin;
  final Duration retention;
  final int maximumSamplesPerObject;
  final Map<String, _ObjectIdentityMemory> _memories = {};

  int get length => _memories.length;

  void remember({
    required String identityKey,
    required String label,
    required String displayName,
    required ObjectAppearanceSignature signature,
    required int timestampMs,
  }) {
    final key = identityKey.trim();
    final category = label.trim().toLowerCase();
    final name = displayName.trim();
    if (key.isEmpty || category.isEmpty || name.isEmpty || timestampMs < 0) {
      throw ArgumentError('Identity key, category, name and timestamp are required.');
    }
    final existing = _memories[key];
    if (existing == null) {
      _memories[key] = _ObjectIdentityMemory(
        identityKey: key,
        label: category,
        displayName: name,
        lastSeenMs: timestampMs,
        signature: signature,
      );
      return;
    }
    if (existing.label != category) {
      throw StateError('An object identity cannot change category.');
    }
    existing
      ..displayName = name
      ..lastSeenMs = timestampMs;
    existing.signatures.add(signature);
    if (existing.signatures.length > maximumSamplesPerObject) {
      existing.signatures.removeAt(0);
    }
  }

  /// Refreshes a remembered object's evidence while its live track is visible.
  void refresh({
    required String identityKey,
    required ObjectAppearanceSignature signature,
    required int timestampMs,
  }) {
    final memory = _memories[identityKey];
    if (memory == null) return;
    if (timestampMs < memory.lastSeenMs) {
      throw ArgumentError('Object gallery timestamps must be monotonic.');
    }
    memory.lastSeenMs = timestampMs;
    memory.signatures.add(signature);
    if (memory.signatures.length > maximumSamplesPerObject) {
      memory.signatures.removeAt(0);
    }
  }

  ObjectIdentityMatch? match({
    required String label,
    required ObjectAppearanceSignature signature,
    required int timestampMs,
  }) {
    if (timestampMs < 0) {
      throw ArgumentError.value(timestampMs, 'timestampMs');
    }
    _memories.removeWhere(
      (_, memory) => timestampMs - memory.lastSeenMs > retention.inMilliseconds,
    );
    final category = label.trim().toLowerCase();
    final ranked = <ObjectIdentityMatch>[];
    for (final memory in _memories.values) {
      if (memory.label != category) continue;
      final similarity = memory.signatures
          .map(signature.similarityTo)
          .reduce((a, b) => a > b ? a : b);
      ranked.add(ObjectIdentityMatch(
        identityKey: memory.identityKey,
        label: memory.label,
        displayName: memory.displayName,
        similarity: similarity,
      ));
    }
    ranked.sort((a, b) => b.similarity.compareTo(a.similarity));
    if (ranked.isEmpty || ranked.first.similarity < minimumSimilarity) {
      return null;
    }
    if (ranked.length > 1 &&
        ranked.first.similarity - ranked[1].similarity < minimumMargin) {
      return null;
    }
    refresh(
      identityKey: ranked.first.identityKey,
      signature: signature,
      timestampMs: timestampMs,
    );
    return ranked.first;
  }

  void forget(String identityKey) => _memories.remove(identityKey);

  void clear() => _memories.clear();
}
