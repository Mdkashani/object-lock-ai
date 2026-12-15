import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/camera_lifecycle_policy.dart';

void main() {
  test('notification shade inactive state keeps camera session alive', () {
    expect(shouldSuspendCameraForLifecycleState(AppLifecycleState.inactive), isFalse);
  });

  test('backgrounding suspends camera session', () {
    expect(shouldSuspendCameraForLifecycleState(AppLifecycleState.paused), isTrue);
  });

  test('detaching suspends camera session', () {
    expect(shouldSuspendCameraForLifecycleState(AppLifecycleState.detached), isTrue);
  });

  test('resuming never requests suspension', () {
    expect(shouldSuspendCameraForLifecycleState(AppLifecycleState.resumed), isFalse);
  });
}
