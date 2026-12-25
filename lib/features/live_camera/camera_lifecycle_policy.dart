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
