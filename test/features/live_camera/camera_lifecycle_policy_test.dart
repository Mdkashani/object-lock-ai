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

  test('marks stalled analysis stale even if raw camera callbacks continue', () {
    expect(
      isRecordingAnalysisStale(nowMs: 2000, lastProcessedAtMs: 100),
      isTrue,
    );
    expect(
      isRecordingAnalysisStale(nowMs: 2000, lastProcessedAtMs: 600),
      isFalse,
    );
    expect(
      isRecordingAnalysisStale(nowMs: 2000, lastProcessedAtMs: -1),
      isTrue,
    );
  });

  test('rejects delayed pose results after selection or frame changes', () {
    expect(
      shouldApplyPoseResult(
        analyzedTrackId: 7,
        activeTrackId: 7,
        currentTrackId: 7,
        frameIsFresh: true,
      ),
      isTrue,
    );
    expect(
      shouldApplyPoseResult(
        analyzedTrackId: 7,
        activeTrackId: 8,
        currentTrackId: 7,
        frameIsFresh: true,
      ),
      isFalse,
    );
    expect(
      shouldApplyPoseResult(
        analyzedTrackId: 7,
        activeTrackId: 7,
        currentTrackId: null,
        frameIsFresh: true,
      ),
      isFalse,
    );
    expect(
      shouldApplyPoseResult(
        analyzedTrackId: 7,
        activeTrackId: 7,
        currentTrackId: 7,
        frameIsFresh: false,
      ),
      isFalse,
    );
  });
}
