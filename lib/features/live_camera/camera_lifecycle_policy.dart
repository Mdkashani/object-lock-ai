import 'package:flutter/widgets.dart';

/// The notification shade can make an Android app inactive without
/// backgrounding it. Keep the camera session alive in that state.
bool shouldSuspendCameraForLifecycleState(AppLifecycleState state) =>
    state == AppLifecycleState.hidden ||
    state == AppLifecycleState.paused ||
    state == AppLifecycleState.detached;


/// Returns true when the last successful detector result is too old.
///
/// Raw camera callbacks deliberately do not update this timestamp: they can
/// continue arriving while inference is stalled or failing.
bool isPoseFrameFresh({
  required int nowMs,
  required int frameTimestampMs,
  Duration maximumAge = const Duration(milliseconds: 1500),
}) {
  if (nowMs < 0 || frameTimestampMs < 0 || maximumAge <= Duration.zero) {
    throw ArgumentError('Pose freshness timestamps and maximum age must be valid.');
  }
  return nowMs >= frameTimestampMs &&
      nowMs - frameTimestampMs < maximumAge.inMilliseconds;
}

bool isRecordingAnalysisStale({
  required int nowMs,
  required int lastProcessedAtMs,
  int staleAfterMs = 1500,
}) =>
    lastProcessedAtMs < 0 || nowMs - lastProcessedAtMs >= staleAfterMs;

/// Prevents a delayed pose inference from updating a different or expired
/// selected subject.
bool shouldApplyPoseResult({
  required int analyzedTrackId,
  required int? activeTrackId,
  required int? currentTrackId,
  required bool frameIsFresh,
}) =>
    frameIsFresh &&
    activeTrackId == analyzedTrackId &&
    currentTrackId == analyzedTrackId;
