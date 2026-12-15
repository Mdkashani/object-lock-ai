import 'package:flutter/widgets.dart';

/// The notification shade can make an Android app inactive without
/// backgrounding it. Keep the camera session alive in that state.
bool shouldSuspendCameraForLifecycleState(AppLifecycleState state) =>
    state == AppLifecycleState.hidden ||
    state == AppLifecycleState.paused ||
    state == AppLifecycleState.detached;
