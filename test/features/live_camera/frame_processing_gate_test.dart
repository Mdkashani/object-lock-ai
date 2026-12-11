import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/frame_processing_gate.dart';

void main() {
  group('FrameProcessingGate', () {
    test('allows one in-flight frame and throttles subsequent frames', () {
      final gate = FrameProcessingGate(
        minimumInterval: const Duration(milliseconds: 200),
      );

      expect(gate.tryStart(1000), isTrue);
      expect(gate.tryStart(1200), isFalse);
      gate.complete();
      expect(gate.tryStart(1150), isFalse);
      expect(gate.tryStart(1200), isTrue);
    });

    test('reset clears the in-flight and interval state', () {
      final gate = FrameProcessingGate(
        minimumInterval: const Duration(milliseconds: 200),
      );
      expect(gate.tryStart(1000), isTrue);
      gate.reset();
      expect(gate.tryStart(1000), isTrue);
    });

    test('rejects negative frame timestamps', () {
      final gate = FrameProcessingGate();
      expect(() => gate.tryStart(-1), throwsArgumentError);
    });
  });
}
