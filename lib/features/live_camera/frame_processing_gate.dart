/// Single-camera frame gate that drops busy and over-frequent frames.
///
/// Call [tryStart] synchronously before beginning asynchronous inference, then
/// call [complete] in a finally block. [reset] is used when the camera stream
/// stops or its controller is replaced.
class FrameProcessingGate {
  FrameProcessingGate({
    this.minimumInterval = const Duration(milliseconds: 150),
  }) {
    if (minimumInterval < Duration.zero) {
      throw ArgumentError.value(
        minimumInterval,
        'minimumInterval',
        'Must not be negative.',
      );
    }
  }

  final Duration minimumInterval;
  int? _lastStartedAtMs;
  bool _inFlight = false;

  bool get isProcessing => _inFlight;

  bool tryStart(int timestampMs) {
    if (timestampMs < 0) {
      throw ArgumentError.value(
        timestampMs,
        'timestampMs',
        'Must be non-negative.',
      );
    }
    if (_inFlight) return false;
    final lastStartedAtMs = _lastStartedAtMs;
    if (lastStartedAtMs != null &&
        timestampMs - lastStartedAtMs < minimumInterval.inMilliseconds) {
      return false;
    }
    _lastStartedAtMs = timestampMs;
    _inFlight = true;
    return true;
  }

  void complete() {
    _inFlight = false;
  }

  void reset() {
    _lastStartedAtMs = null;
    _inFlight = false;
  }
}
