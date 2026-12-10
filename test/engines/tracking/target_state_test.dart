import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/tracking/target_state.dart';

void main() {
  group('TargetState', () {
    test('starts tracking after a target is selected', () {
      expect(TargetState.fromSelection(), TargetTrackingStatus.tracking);
    });

    test('moves from tracking to lost while preserving last known box', () {
      final state = TargetState.fromSelection().markLost();
      expect(state.status, TargetTrackingStatus.lost);
      expect(state.requiresUserConfirmation, isTrue);
    });

    test('reacquisition is proposed but requires user confirmation', () {
      final state = TargetState.fromSelection().markLost().proposeReacquisition();
      expect(state.status, TargetTrackingStatus.reacquisitionPending);
      expect(state.requiresUserConfirmation, isTrue);
    });

    test('confirmation resumes tracking', () {
      final state = TargetState.fromSelection()
          .markLost()
          .proposeReacquisition()
          .confirmReacquisition();
      expect(state.status, TargetTrackingStatus.tracking);
      expect(state.requiresUserConfirmation, isFalse);
    });
  });
}
