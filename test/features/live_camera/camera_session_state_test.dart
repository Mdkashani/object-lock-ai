import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/camera_session_state.dart';

void main() {
  group('CameraSessionState', () {
    test('starts idle and does not expose a preview', () {
      const state = CameraSessionState.idle();
      expect(state.status, CameraSessionStatus.idle);
      expect(state.isReady, isFalse);
      expect(state.canRetry, isTrue);
    });

    test('only ready state exposes the camera preview', () {
      const ready = CameraSessionState.ready();
      const initializing = CameraSessionState.initializing();
      const denied = CameraSessionState.permissionDenied();

      expect(ready.isReady, isTrue);
      expect(ready.canRetry, isFalse);
      expect(initializing.isReady, isFalse);
      expect(denied.isReady, isFalse);
      expect(denied.canRetry, isTrue);
    });

    test('unavailable and error states allow retry', () {
      const unavailable = CameraSessionState.unavailable();
      const error = CameraSessionState.error('Camera failed');

      expect(unavailable.canRetry, isTrue);
      expect(error.canRetry, isTrue);
      expect(error.message, 'Camera failed');
    });
  });
}
