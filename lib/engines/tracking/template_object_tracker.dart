import 'dart:typed_data';

import '../../core/geometry/normalized_rect.dart';

/// Detector-independent local visual tracker for a user-selected image region.
///
/// The tracker matches a grayscale appearance template near its last location.
/// It is suitable as a lightweight arbitrary-ROI fallback, not as guaranteed
/// semantic recognition or long-occlusion re-identification.
class TemplateObjectTracker {
  TemplateObjectTracker({
    this.templateGridSize = 8,
    this.searchRadiusFraction = 0.35,
    this.maximumMeanAbsoluteError = 34,
    this.smoothingFactor = 0.75,
  }) {
    if (templateGridSize < 4 || templateGridSize > 24) {
      throw ArgumentError.value(templateGridSize, 'templateGridSize');
    }
    if (!searchRadiusFraction.isFinite || searchRadiusFraction <= 0) {
      throw ArgumentError.value(searchRadiusFraction, 'searchRadiusFraction');
    }
    if (!smoothingFactor.isFinite || smoothingFactor <= 0 || smoothingFactor > 1) {
      throw ArgumentError.value(smoothingFactor, 'smoothingFactor', 'Must be in (0, 1].');
    }
    if (!maximumMeanAbsoluteError.isFinite ||
        maximumMeanAbsoluteError < 0 ||
        maximumMeanAbsoluteError > 255) {
      throw ArgumentError.value(
        maximumMeanAbsoluteError,
        'maximumMeanAbsoluteError',
      );
    }
  }

  final int templateGridSize;
  final double searchRadiusFraction;
  final double maximumMeanAbsoluteError;
  final double smoothingFactor;

  Uint8List? _template;
  int _templateWidth = 0;
  int _templateHeight = 0;
  int _frameWidth = 0;
  int _frameHeight = 0;
  NormalizedRect? _target;

  bool get isLocked => _template != null && _target != null;
  NormalizedRect? get target => _target;

  NormalizedRect? select({
    required Uint8List luma,
    required int width,
    required int height,
    required int rowStride,
    required int pixelStride,
    required NormalizedRect target,
  }) {
    _validateFrame(luma, width, height, rowStride, pixelStride);
    final left = (target.left * width).round();
    final top = (target.top * height).round();
    final right = (target.right * width).round();
    final bottom = (target.bottom * height).round();
    final roiWidth = right - left;
    final roiHeight = bottom - top;
    if (roiWidth < 4 || roiHeight < 4) {
      clear();
      return null;
    }

    _frameWidth = width;
    _frameHeight = height;
    _templateWidth = roiWidth;
    _templateHeight = roiHeight;
    _template = _sample(
      luma,
      rowStride,
      pixelStride,
      left,
      top,
      roiWidth,
      roiHeight,
    );
    _target = target;
    return target;
  }

  NormalizedRect? update({
    required Uint8List luma,
    required int width,
    required int height,
    required int rowStride,
    required int pixelStride,
  }) {
    final template = _template;
    final previous = _target;
    if (template == null || previous == null) return null;
    _validateFrame(luma, width, height, rowStride, pixelStride);
    if (width != _frameWidth || height != _frameHeight) return null;

    final oldLeft = (previous.left * width).round();
    final oldTop = (previous.top * height).round();
    final radius = (width < height ? width : height) * searchRadiusFraction;
    final minX = (oldLeft - radius).round().clamp(0, width - _templateWidth).toInt();
    final maxX = (oldLeft + radius).round().clamp(0, width - _templateWidth).toInt();
    final minY = (oldTop - radius).round().clamp(0, height - _templateHeight).toInt();
    final maxY = (oldTop + radius).round().clamp(0, height - _templateHeight).toInt();

    var bestError = double.infinity;
    var bestX = oldLeft;
    var bestY = oldTop;
    final coarseStep = (radius / 12).floor().clamp(1, 32).toInt();
    for (var y = minY; y <= maxY; y += coarseStep) {
      for (var x = minX; x <= maxX; x += coarseStep) {
        final error = _compare(
          template, luma, rowStride, pixelStride, x, y,
        );
        if (error < bestError) {
          bestError = error;
          bestX = x;
          bestY = y;
        }
      }
    }

    final refineMinX = (bestX - coarseStep).clamp(minX, maxX).toInt();
    final refineMaxX = (bestX + coarseStep).clamp(minX, maxX).toInt();
    final refineMinY = (bestY - coarseStep).clamp(minY, maxY).toInt();
    final refineMaxY = (bestY + coarseStep).clamp(minY, maxY).toInt();
    for (var y = refineMinY; y <= refineMaxY; y++) {
      for (var x = refineMinX; x <= refineMaxX; x++) {
        final error = _compare(
          template, luma, rowStride, pixelStride, x, y,
        );
        if (error < bestError) {
          bestError = error;
          bestX = x;
          bestY = y;
        }
      }
    }

    if (bestError > maximumMeanAbsoluteError) return null;

    final alpha = smoothingFactor;
    final stableLeft = oldLeft + (bestX - oldLeft) * alpha;
    final stableTop = oldTop + (bestY - oldTop) * alpha;
    final next = NormalizedRect.fromLTRB(
      stableLeft / width,
      stableTop / height,
      (stableLeft + _templateWidth) / width,
      (stableTop + _templateHeight) / height,
    );
    _target = next;
    return next;
  }

  void clear() {
    _template = null;
    _target = null;
    _templateWidth = 0;
    _templateHeight = 0;
    _frameWidth = 0;
    _frameHeight = 0;
  }

  Uint8List _sample(
    Uint8List bytes,
    int rowStride,
    int pixelStride,
    int left,
    int top,
    int roiWidth,
    int roiHeight,
  ) {
    final result = Uint8List(templateGridSize * templateGridSize);
    var index = 0;
    for (var gy = 0; gy < templateGridSize; gy++) {
      final y = top + ((gy + 0.5) * roiHeight / templateGridSize).floor();
      for (var gx = 0; gx < templateGridSize; gx++) {
        final x = left + ((gx + 0.5) * roiWidth / templateGridSize).floor();
        result[index++] = bytes[y * rowStride + x * pixelStride];
      }
    }
    return result;
  }

  double _compare(
    Uint8List template,
    Uint8List bytes,
    int rowStride,
    int pixelStride,
    int left,
    int top,
  ) {
    var total = 0;
    var index = 0;
    for (var gy = 0; gy < templateGridSize; gy++) {
      final y = top + ((gy + 0.5) * _templateHeight / templateGridSize).floor();
      for (var gx = 0; gx < templateGridSize; gx++) {
        final x = left + ((gx + 0.5) * _templateWidth / templateGridSize).floor();
        total += (template[index++] - bytes[y * rowStride + x * pixelStride]).abs();
      }
    }
    return total / template.length;
  }

  void _validateFrame(
    Uint8List luma,
    int width,
    int height,
    int rowStride,
    int pixelStride,
  ) {
    if (width <= 0 ||
        height <= 0 ||
        pixelStride <= 0 ||
        rowStride < width * pixelStride ||
        luma.length < (height - 1) * rowStride +
            (width - 1) * pixelStride + 1) {
      throw ArgumentError('Invalid luma frame dimensions or strides.');
    }
  }
}
