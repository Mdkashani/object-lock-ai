# OBJECT LOCK AI

Android-first, offline-first camera analysis application. The current development target is the Android phone camera; future camera sources will be added through adapters rather than coupling detection to one camera vendor.

## Current implementation

- Flutter Android application with live camera preview, back-camera preference, and front/back switching when available.
- Camera audio is disabled in the video pipeline.
- Manual silent MP4 video recording from the live camera; completed files are copied to the app's private documents directory under `recordings/videos/`.
- Manual microphone recording is a separate, explicit opt-in feature, OFF by default, stored locally, and not synchronized with video.
- Camera lifecycle states cover initialization, permission denial, unavailable hardware, retry, pause, and resume.
- Normalized geometry primitives and a detector-agnostic multi-person IoU tracker.
- Temporary per-session Track IDs, one-to-one assignment, short missing-frame retention, stale-track expiry, and monotonic timestamp validation.
- Automated tests cover geometry, target state, camera session state, multi-person tracking, and initial recording controls.

## Not implemented yet

- Live person detector/model inference connected to the camera image stream.
- Live bounding-box overlay connected to detector and tracker results.
- Employee identity/name mapping (must be manager-confirmed; a Track ID is not an employee identity).
- Appearance-based re-identification after long occlusion or camera exit.
- Verified entry/exit zone events and attendance reporting.
- Work-activity classification and employee performance reports.
- Automatic framing/zoom, custom model import, dataset preparation, and model training.
- iPhone, desktop, IP camera, DVR/NVR, or CCTV vendor integration.

## Architecture direction

```text
Camera Source -> Frame Adapter -> Person Detector -> Multi-Person Tracker
                                             |                |
                                             v                v
                                        Detection       Temporary Track IDs
                                             \                /
                                              -> Live Overlay

Camera Controller -> Silent MP4 Recording (independent of detection)
```

The detection engine will be detector-agnostic. The preferred next detector candidate is EfficientDet-Lite0 through the Apache-2.0 `object_detection` package, subject to model bundling, APK-size, orientation, and physical-device performance verification. The tracker remains project-owned Dart code.

See [docs/THIRD_PARTY_INTEGRATION.md](docs/THIRD_PARTY_INTEGRATION.md) for repository review, licensing decisions, compatibility notes, and integration boundaries.

## Recording and privacy

- Video recording is silent; the camera controller is created with `enableAudio: false`.
- Video recording is OFF until the user explicitly presses Start.
- The active state is visibly indicated and can be stopped explicitly.
- Videos remain in the app's private local documents directory; this prototype does not upload them.
- Microphone recording is separate, OFF by default, requires explicit user action and Android permission, and is not synchronized to video.
- Workplace deployment must use clear notice, documented authorization, access controls, retention limits, and applicable law. The intended store-camera workflow remains silent-video only unless separately reviewed and authorized.
- Automated performance indicators must not independently trigger wage deductions or employment decisions; manager review and an opportunity to correct inaccurate records are required.

## Development and CI

GitHub Actions generates the Android platform scaffold and runs:

```bash
flutter pub get
flutter analyze
flutter test --reporter expanded
flutter build apk --release
```

The release APK is uploaded as a GitHub Actions artifact when the full workflow passes. The Android scaffold is currently generated during CI rather than committed as a complete platform directory.

## Current status

The app has camera-preview and silent-video-recording code, plus a separately tested tracking foundation. The detector is not yet connected to live camera frames. A successful CI run is necessary but not sufficient: recording, preview, inference speed, battery/thermal behavior, and camera lifecycle still require testing on the target Android phone.
