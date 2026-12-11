# OBJECT LOCK AI

Offline-first Android application for detecting and tracking selected non-person objects through the phone camera.

## Current implementation

- Flutter Android application; the phone camera is the first image source.
- Live camera preview with back-camera preference and front/back switching when available.
- Camera permission is declared in the Android manifest; the camera plugin requests runtime permission.
- Camera resources are released while the app is inactive and reinitialized on resume.
- Camera initialization, permission denial, unavailable hardware, retry, and error states are represented explicitly.
- Camera preview runs with camera audio disabled.
- Manual microphone recording remains OFF by default, starts only after an explicit user action, and is stored locally.
- Geometry primitives and the target tracking lifecycle state machine have unit tests.

## Not implemented yet

- Object detection model and on-device inference.
- Touch-to-select object and automatic target selection.
- Real visual tracking, last-known bounding-box rendering, and target reacquisition.
- Automatic framing and zoom control.
- Manual silent MP4 video recording from the live camera, saved locally in the app documents directory (new implementation; hardware verification pending).
- Synchronized audio/video capture.
- Custom model import, dataset preparation, and model training.

The live camera screen currently displays a preview only; it does not claim to detect or track objects.

## Microphone recording and privacy

- Recording is OFF by default and never starts automatically.
- The user must press Start and grant Android microphone permission.
- A visible active-recording indicator and Stop control remain on screen.
- Audio is saved locally in the app's private documents directory under `recordings/`.
- No audio is uploaded or transmitted by this prototype.
- This is not permission to record other people without their required notice/consent or to deploy audio recording in a workplace. The previously discussed store-camera scope remains silent-video only unless separately reviewed and authorized.

## Development

The CI workflow generates the Android platform scaffold, declares camera and microphone permissions, and then runs:

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

GitHub Actions uploads the release APK as a workflow artifact. The Android scaffold is currently generated during CI rather than committed as a complete platform directory.

## Current status

The app has a working camera-preview implementation in code, but hardware behavior still requires installation and verification on a physical Android phone. Detection and tracking remain future implementation stages.
