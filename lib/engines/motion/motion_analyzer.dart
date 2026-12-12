import 'dart:math' as math;
import 'dart:typed_data';

/// Lightweight luma-frame differencing for a live camera stream.
///
/// A median brightness offset is removed before pixel differences are counted,
/// reducing false positives caused by uniform exposure changes. This is a
/// visual-change signal only; it does not identify a person or prove work.
class MotionAnalyzer {
  MotionAnalyzer({
    this.maximumDimension = 96,
    this.pixelDifferenceThreshold = 22,
    this.motionRatioThreshold = 0.035,
    this.globalChangeRatioThreshold = 0.65,
    this.maximumGlobalShift = 4,
    this.globalMotionMinimumImprovement = 8,
    this.globalMotionMaximumResidual = 18,
  }) {
    if (maximumDimension < 8) {
      throw ArgumentError.value(maximumDimension, 'maximumDimension');
    }
    if (pixelDifferenceThreshold < 1 || pixelDifferenceThreshold > 255) {
      throw ArgumentError.value(pixelDifferenceThreshold, 'pixelDifferenceThreshold');
    }
    if (!motionRatioThreshold.isFinite ||
        motionRatioThreshold <= 0 ||
        motionRatioThreshold > 1) {
      throw ArgumentError.value(motionRatioThreshold, 'motionRatioThreshold');
    }
    if (!globalChangeRatioThreshold.isFinite ||
        globalChangeRatioThreshold <= motionRatioThreshold ||
        globalChangeRatioThreshold > 1) {
      throw ArgumentError.value(
        globalChangeRatioThreshold,
        'globalChangeRatioThreshold',
      );
    }
    if (maximumGlobalShift < 0 || maximumGlobalShift > 12) {
      throw ArgumentError.value(maximumGlobalShift, 'maximumGlobalShift');
    }
    if (!globalMotionMinimumImprovement.isFinite ||
        globalMotionMinimumImprovement <= 0 ||
        globalMotionMaximumResidual <= 0 ||
        !globalMotionMaximumResidual.isFinite) {
      throw ArgumentError('Invalid global motion matching thresholds.');
    }
  }

  final int maximumDimension;
  final int pixelDifferenceThreshold;
  final double motionRatioThreshold;
  final double globalChangeRatioThreshold;
  final int maximumGlobalShift;
  final double globalMotionMinimumImprovement;
  final double globalMotionMaximumResidual;

  List<int>? _previous;
  int? _previousWidth;
  int? _previousHeight;
  int? _previousStep;
  int? _previousSampleWidth;
  int? _previousSampleHeight;

  MotionAnalysisResult analyze({
    required int width,
    required int height,
    required Uint8List luma,
    required int rowStride,
    int pixelStride = 1,
  }) {
    if (width <= 0 ||
        height <= 0 ||
        rowStride < (width - 1) * pixelStride + 1 ||
        pixelStride <= 0 ||
        luma.isEmpty ||
        (height - 1) * rowStride + (width - 1) * pixelStride >= luma.length) {
      throw ArgumentError('Invalid luma plane dimensions or strides.');
    }

    final step = math.max(1, (math.max(width, height) / maximumDimension).ceil()).toInt();
    final sampleWidth = ((width - 1) ~/ step) + 1;
    final sampleHeight = ((height - 1) ~/ step) + 1;
    final samples = <int>[];
    for (var y = 0; y < height; y += step) {
      final rowOffset = y * rowStride;
      for (var x = 0; x < width; x += step) {
        samples.add(luma[rowOffset + x * pixelStride]);
      }
    }

    final previous = _previous;
    if (previous == null ||
        _previousWidth != width ||
        _previousHeight != height ||
        _previousStep != step ||
        _previousSampleWidth != sampleWidth ||
        _previousSampleHeight != sampleHeight ||
        previous.length != samples.length) {
      _storeBaseline(samples, width, height, step, sampleWidth, sampleHeight);
      return MotionAnalysisResult.baseline(samples.length);
    }

    final zeroShift = _alignmentDeltas(
      previous, samples, sampleWidth, sampleHeight, 0, 0,
    );
    final zeroScore = _compensatedError(zeroShift);
    final globalShift = _findGlobalShift(
      previous, samples, sampleWidth, sampleHeight, zeroScore,
    );
    final deltas = globalShift == null
        ? zeroShift
        : _alignmentDeltas(
            previous,
            samples,
            sampleWidth,
            sampleHeight,
            globalShift.dx,
            globalShift.dy,
          );
    final medianOffset = _median(deltas);
    var changedSamples = 0;
    var totalDifference = 0.0;
    for (final delta in deltas) {
      final difference = (delta - medianOffset).abs();
      totalDifference += difference;
      if (difference >= pixelDifferenceThreshold) changedSamples++;
    }

    final changedRatio = changedSamples / deltas.length;
    final isCameraMotion = globalShift != null;
    final result = MotionAnalysisResult(
      isMotion: isCameraMotion || changedRatio >= motionRatioThreshold,
      isGlobalChange: !isCameraMotion &&
          changedRatio >= globalChangeRatioThreshold,
      isCameraMotion: isCameraMotion,
      changedRatio: changedRatio,
      averageDifference: totalDifference / deltas.length,
      sampleCount: deltas.length,
    );
    _storeBaseline(
      samples, width, height, step, sampleWidth, sampleHeight,
    );
    return result;
  }

  _GlobalShift? _findGlobalShift(
    List<int> previous,
    List<int> current,
    int width,
    int height,
    double zeroScore,
  ) {
    if (maximumGlobalShift == 0 || width < 8 || height < 8) return null;
    _GlobalShift? best;
    for (var dy = -maximumGlobalShift; dy <= maximumGlobalShift; dy++) {
      for (var dx = -maximumGlobalShift; dx <= maximumGlobalShift; dx++) {
        if (dx == 0 && dy == 0) continue;
        final overlapWidth = width - dx.abs();
        final overlapHeight = height - dy.abs();
        if (overlapWidth * overlapHeight < width * height * 0.65) continue;
        final deltas = _alignmentDeltas(
          previous, current, width, height, dx, dy,
        );
        final score = _compensatedError(deltas);
        if (best == null || score < best.score) {
          best = _GlobalShift(dx, dy, score);
        }
      }
    }
    if (best == null ||
        best.score > globalMotionMaximumResidual ||
        zeroScore - best.score < globalMotionMinimumImprovement) {
      return null;
    }
    return best;
  }

  List<int> _alignmentDeltas(
    List<int> previous,
    List<int> current,
    int width,
    int height,
    int dx,
    int dy,
  ) {
    final deltas = <int>[];
    for (var y = 0; y < height; y++) {
      final previousY = y + dy;
      if (previousY < 0 || previousY >= height) continue;
      for (var x = 0; x < width; x++) {
        final previousX = x + dx;
        if (previousX < 0 || previousX >= width) continue;
        deltas.add(
          current[y * width + x] -
              previous[previousY * width + previousX],
        );
      }
    }
    return deltas;
  }

  double _compensatedError(List<int> deltas) {
    final offset = _median(deltas);
    var total = 0.0;
    for (final delta in deltas) {
      total += (delta - offset).abs();
    }
    return total / deltas.length;
  }

  double _median(List<int> values) {
    final sorted = List<int>.of(values)..sort();
    final middle = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[middle].toDouble()
        : (sorted[middle - 1] + sorted[middle]) / 2;
  }

  void reset() {
    _previous = null;
    _previousWidth = null;
    _previousHeight = null;
    _previousStep = null;
    _previousSampleWidth = null;
    _previousSampleHeight = null;
  }

  void _storeBaseline(
    List<int> samples,
    int width,
    int height,
    int step,
    int sampleWidth,
    int sampleHeight,
  ) {
    _previous = samples;
    _previousWidth = width;
    _previousHeight = height;
    _previousStep = step;
    _previousSampleWidth = sampleWidth;
    _previousSampleHeight = sampleHeight;
  }
}

class _GlobalShift {
  const _GlobalShift(this.dx, this.dy, this.score);

  final int dx;
  final int dy;
  final double score;
}

class MotionAnalysisResult {
  const MotionAnalysisResult({
    required this.isMotion,
    required this.isGlobalChange,
    required this.isCameraMotion,
    required this.changedRatio,
    required this.averageDifference,
    required this.sampleCount,
  });

  const MotionAnalysisResult.baseline(this.sampleCount)
      : isMotion = false,
        isGlobalChange = false,
        isCameraMotion = false,
        changedRatio = 0,
        averageDifference = 0;

  final bool isMotion;
  final bool isGlobalChange;
  final bool isCameraMotion;
  final double changedRatio;
  final double averageDifference;
  final int sampleCount;
}
