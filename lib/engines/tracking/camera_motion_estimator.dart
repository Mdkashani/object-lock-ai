import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_litert/flutter_litert.dart' show CameraFrameRotation;

/// Estimates dominant frame translation from the luma plane.
///
/// This is a lightweight camera-pan estimate, not full visual SLAM. It is
/// deliberately conservative: low-texture, ambiguous, or exposure-only
/// changes are rejected so a bad estimate cannot drag every track.
class CameraMotionEstimator {
  CameraMotionEstimator({
    this.maximumDimension = 48,
    this.maximumSearchCells = 6,
    this.maximumMeanResidual = 24,
    this.minimumUniquenessMargin = 2,
  }) {
    if (maximumDimension < 12 ||
        maximumSearchCells < 1 ||
        maximumMeanResidual < 1 ||
        minimumUniquenessMargin < 1) {
      throw ArgumentError('Camera motion estimator limits must be positive.');
    }
  }

  final int maximumDimension;
  final int maximumSearchCells;
  final int maximumMeanResidual;
  final int minimumUniquenessMargin;

  List<int>? _previous;
  int _previousWidth = 0;
  int _previousHeight = 0;
  int _previousStep = 0;
  int _previousColumns = 0;
  int _previousRows = 0;

  CameraMotionEstimate estimate({
    required int width,
    required int height,
    required Uint8List luma,
    required int rowStride,
    int pixelStride = 1,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        pixelStride <= 0 ||
        rowStride < (width - 1) * pixelStride + 1 ||
        luma.isEmpty ||
        (height - 1) * rowStride + (width - 1) * pixelStride >= luma.length) {
      throw ArgumentError('Invalid luma plane dimensions or strides.');
    }

    final step = math.max(
      1,
      (math.max(width, height) / maximumDimension).ceil(),
    ).toInt();
    final columns = (width + step - 1) ~/ step;
    final rows = (height + step - 1) ~/ step;
    final samples = <int>[];
    for (var y = 0; y < height; y += step) {
      final rowOffset = y * rowStride;
      for (var x = 0; x < width; x += step) {
        samples.add(luma[rowOffset + x * pixelStride]);
      }
    }

    final previous = _previous;
    if (previous == null ||
        width != _previousWidth ||
        height != _previousHeight ||
        step != _previousStep ||
        columns != _previousColumns ||
        rows != _previousRows ||
        previous.length != samples.length) {
      _store(samples, width, height, step, columns, rows);
      return const CameraMotionEstimate.unavailable();
    }

    final maxDx = math.min(maximumSearchCells, columns ~/ 5).toInt();
    final maxDy = math.min(maximumSearchCells, rows ~/ 5).toInt();
    if (maxDx == 0 && maxDy == 0) {
      _store(samples, width, height, step, columns, rows);
      return const CameraMotionEstimate.unavailable();
    }

    final costs = <(double, int, int)>[];
    for (var dy = -maxDy; dy <= maxDy; dy++) {
      for (var dx = -maxDx; dx <= maxDx; dx++) {
        final cost = _translationCost(
          previous,
          samples,
          columns,
          rows,
          dx,
          dy,
        );
        if (cost != null) costs.add((cost, dx, dy));
      }
    }

    _store(samples, width, height, step, columns, rows);
    if (costs.isEmpty) return const CameraMotionEstimate.unavailable();
    costs.sort((a, b) => a.$1.compareTo(b.$1));
    final best = costs.first;
    final second = costs.skip(1).firstWhere(
      (candidate) =>
          (candidate.$2 - best.$2).abs() > 1 ||
          (candidate.$3 - best.$3).abs() > 1,
      orElse: () => (double.infinity, 0, 0),
    );
    final uniqueness = second.$1 - best.$1;
    final reliable = best.$1 <= maximumMeanResidual &&
        uniqueness >= minimumUniquenessMargin;
    if (!reliable) return const CameraMotionEstimate.unavailable();

    return CameraMotionEstimate(
      dxNormalized: best.$2 * step / width,
      dyNormalized: best.$3 * step / height,
      meanResidual: best.$1,
      uniquenessMargin: uniqueness,
      isReliable: true,
    );
  }

  double? _translationCost(
    List<int> previous,
    List<int> current,
    int columns,
    int rows,
    int dx,
    int dy,
  ) {
    final deltas = <int>[];
    for (var y = 1; y < rows - 1; y++) {
      final currentY = y + dy;
      if (currentY < 1 || currentY >= rows - 1) continue;
      for (var x = 1; x < columns - 1; x++) {
        final currentX = x + dx;
        if (currentX < 1 || currentX >= columns - 1) continue;
        deltas.add(
          current[currentY * columns + currentX] -
              previous[y * columns + x],
        );
      }
    }
    if (deltas.length < 24) return null;
    deltas.sort();
    final middle = deltas.length ~/ 2;
    final median = deltas.length.isOdd
        ? deltas[middle].toDouble()
        : (deltas[middle - 1] + deltas[middle]) / 2;
    var total = 0.0;
    for (final delta in deltas) {
      total += (delta - median).abs();
    }
    return total / deltas.length;
  }

  void _store(
    List<int> samples,
    int width,
    int height,
    int step,
    int columns,
    int rows,
  ) {
    _previous = samples;
    _previousWidth = width;
    _previousHeight = height;
    _previousStep = step;
    _previousColumns = columns;
    _previousRows = rows;
  }

  void reset() {
    _previous = null;
    _previousWidth = 0;
    _previousHeight = 0;
    _previousStep = 0;
    _previousColumns = 0;
    _previousRows = 0;
  }
}

class CameraMotionEstimate {
  const CameraMotionEstimate({
    required this.dxNormalized,
    required this.dyNormalized,
    required this.meanResidual,
    required this.uniquenessMargin,
    required this.isReliable,
  });

  const CameraMotionEstimate.unavailable()
      : dxNormalized = 0,
        dyNormalized = 0,
        meanResidual = double.infinity,
        uniquenessMargin = 0,
        isReliable = false;

  /// Dominant scene displacement in normalized image coordinates.
  final double dxNormalized;
  final double dyNormalized;
  final double meanResidual;
  final double uniquenessMargin;
  final bool isReliable;

  /// Converts raw-buffer motion into the same upright coordinate space used
  /// by detector boxes before the tracker applies camera-motion compensation.
  CameraMotionEstimate rotatedToUpright(CameraFrameRotation? rotation) {
    if (!isReliable) return this;
    final (dx, dy) = switch (rotation) {
      CameraFrameRotation.cw90 => (-dyNormalized, dxNormalized),
      CameraFrameRotation.cw180 => (-dxNormalized, -dyNormalized),
      CameraFrameRotation.cw270 => (dyNormalized, -dxNormalized),
      null => (dxNormalized, dyNormalized),
    };
    return CameraMotionEstimate(
      dxNormalized: dx,
      dyNormalized: dy,
      meanResidual: meanResidual,
      uniquenessMargin: uniquenessMargin,
      isReliable: true,
    );
  }
}
