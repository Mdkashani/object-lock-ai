import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/face_match_stability_gate.dart';

void main() {
  group('FaceMatchStabilityGate', () {
    test('does not confirm a match from a single frame', () {
      final gate = FaceMatchStabilityGate(minimumConsecutiveFrames: 3);
      expect(gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 1000), isFalse);
    });

    test('confirms only after repeated consecutive observations', () {
      final gate = FaceMatchStabilityGate(minimumConsecutiveFrames: 3);
      expect(gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 1000), isFalse);
      expect(gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 2000), isFalse);
      expect(gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 3000), isTrue);
    });

    test('resets the streak when identity changes', () {
      final gate = FaceMatchStabilityGate(minimumConsecutiveFrames: 3);
      gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 1000);
      gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 2000);
      expect(gate.observe(trackId: 1, identityId: 'face-b', timestampMs: 3000), isFalse);
      expect(gate.observe(trackId: 1, identityId: 'face-b', timestampMs: 4000), isFalse);
    });

    test('resets after a long gap and isolates separate tracks', () {
      final gate = FaceMatchStabilityGate(
        minimumConsecutiveFrames: 2,
        maximumGap: const Duration(seconds: 3),
      );
      gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 1000);
      expect(gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 5000), isFalse);
      expect(gate.observe(trackId: 2, identityId: 'face-a', timestampMs: 6000), isFalse);
    });


    test('prunes evidence for expired track IDs while retaining selected tracks', () {
      final gate = FaceMatchStabilityGate(minimumConsecutiveFrames: 2);
      gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 1000);
      gate.observe(trackId: 2, identityId: 'face-b', timestampMs: 1000);

      gate.retainOnly({2});

      expect(
        gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 2000),
        isFalse,
      );
      expect(
        gate.observe(trackId: 2, identityId: 'face-b', timestampMs: 2000),
        isTrue,
      );
    });

    test('clears evidence when a track is no longer visible', () {
      final gate = FaceMatchStabilityGate(minimumConsecutiveFrames: 2);
      gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 1000);
      gate.markMissing(1);
      expect(gate.observe(trackId: 1, identityId: 'face-a', timestampMs: 2000), isFalse);
    });
  });
}
