import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/tracking/target_state.dart';

void main() {
  group('TargetState', () {
    test('starts in tracking state after target selection', () {
      expect(TargetState.fromSelection().status, TargetTrackingStatus.tracking);
    });

    test('transitions from tracking to lost and requires confirmation', () {
      final state = TargetState.fromSelection().markLost();
      expect(state.status, TargetTrackingStatus.lost);
      expect(state.requiresUserConfirmation, isTrue);
    });

    test('proposes reacquisition without silently resuming tracking', () {
      final state = TargetState.fromSelection().markLost().proposeReacquisition();
      expect(state.status, TargetTrackingStatus.reacquisitionPending);
      expect(state.requiresUserConfirmation, isTrue);
    });

    test('resumes only after explicit confirmation', () {
      final state = TargetState.fromSelection()
          .markLost()
          .proposeReacquisition()
          .confirmReacquisition();
      expect(state.status, TargetTrackingStatus.tracking);
      expect(state.requiresUserConfirmation, isFalse);
    });
  });
}
