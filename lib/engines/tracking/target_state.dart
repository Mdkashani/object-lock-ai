enum TargetTrackingStatus { tracking, lost, reacquisitionPending }

/// Pure lifecycle state machine for one selected visual target.
class TargetState {
  const TargetState._(this.status);

  factory TargetState.fromSelection() =>
      const TargetState._(TargetTrackingStatus.tracking);

  final TargetTrackingStatus status;

  bool get requiresUserConfirmation =>
      status == TargetTrackingStatus.lost ||
      status == TargetTrackingStatus.reacquisitionPending;

  TargetState markLost() {
    if (status != TargetTrackingStatus.tracking) return this;
    return const TargetState._(TargetTrackingStatus.lost);
  }

  TargetState proposeReacquisition() {
    if (status != TargetTrackingStatus.lost) return this;
    return const TargetState._(TargetTrackingStatus.reacquisitionPending);
  }

  TargetState confirmReacquisition() {
    if (status != TargetTrackingStatus.reacquisitionPending) return this;
    return const TargetState._(TargetTrackingStatus.tracking);
  }
}
