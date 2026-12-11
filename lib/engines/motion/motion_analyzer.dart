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
  }

  final int maximumDimension;
  final int pixelDifferenceThreshold;
  final double motionRatioThreshold;
  final double globalChangeRatioThreshold;

  List<int>? _previous;
  int? _previousWidth;
  int? _previousHeight;
  int? _previousStep;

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
        previous.length != samples.length) {
      _storeBaseline(samples, width, height, step);
      return MotionAnalysisResult.baseline(samples.length);
    }

    final deltas = List<int>.generate(
      samples.length,
      (index) => samples[index] - previous[index],
      growable: false,
    );
    final sortedDeltas = List<int>.of(deltas)..sort();
    final middle = sortedDeltas.length ~/ 2;
    final medianOffset = sortedDeltas.length.isOdd
        ? sortedDeltas[middle].toDouble()
        : (sortedDeltas[middle - 1] + sortedDeltas[middle]) / 2;

    var changedSamples = 0;
    var totalDifference = 0.0;
    for (final delta in deltas) {
      final difference = (delta - medianOffset).abs();
      totalDifference += difference;
      if (difference >= pixelDifferenceThreshold) changedSamples++;
    }

    final changedRatio = changedSamples / samples.length;
    final result = MotionAnalysisResult(
      isMotion: changedRatio >= motionRatioThreshold,
      isGlobalChange: changedRatio >= globalChangeRatioThreshold,
      changedRatio: changedRatio,
      averageDifference: totalDifference / samples.length,
      sampleCount: samples.length,
    );
    _storeBaseline(samples, width, height, step);
    return result;
  }

  void reset() {
    _previous = null;
    _previousWidth = null;
    _previousHeight = null;
    _previousStep = null;
  }

  void _storeBaseline(List<int> samples, int width, int height, int step) {
    _previous = samples;
    _previousWidth = width;
    _previousHeight = height;
    _previousStep = step;
  }
}

class MotionAnalysisResult {
  const MotionAnalysisResult({
    required this.isMotion,
    required this.isGlobalChange,
    required this.changedRatio,
    required this.averageDifference,
    required this.sampleCount,
  });

  const MotionAnalysisResult.baseline(int sampleCount)
      : isMotion = false,
        isGlobalChange = false,
        changedRatio = 0,
        averageDifference = 0,
        sampleCount = sampleCount;

  final bool isMotion;
  final bool isGlobalChange;
  final double changedRatio;
  final double averageDifference;
  final int sampleCount;
}
