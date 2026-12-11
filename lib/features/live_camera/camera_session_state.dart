enum CameraSessionStatus {
  idle,
  initializing,
  ready,
  permissionDenied,
  unavailable,
  error,
}

class CameraSessionState {
  const CameraSessionState._(this.status, [this.message]);

  const CameraSessionState.idle() : this._(CameraSessionStatus.idle);
  const CameraSessionState.initializing()
      : this._(CameraSessionStatus.initializing);
  const CameraSessionState.ready() : this._(CameraSessionStatus.ready);
  const CameraSessionState.permissionDenied([String? message])
      : this._(CameraSessionStatus.permissionDenied, message);
  const CameraSessionState.unavailable([String? message])
      : this._(CameraSessionStatus.unavailable, message);
  const CameraSessionState.error(String message)
      : this._(CameraSessionStatus.error, message);

  final CameraSessionStatus status;
  final String? message;

  bool get isReady => status == CameraSessionStatus.ready;

  bool get canRetry =>
      status == CameraSessionStatus.idle ||
      status == CameraSessionStatus.permissionDenied ||
      status == CameraSessionStatus.unavailable ||
      status == CameraSessionStatus.error;
}
