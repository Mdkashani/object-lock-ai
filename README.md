# OBJECT LOCK AI

Offline-first Android application for on-device person detection and tracking, starting with the phone camera.

## Current implementation

- Flutter Android application; the phone camera is the first image source.
- Live camera preview with back-camera preference and front/back switching when available.
- Camera permission is declared in the Android manifest; the camera plugin requests runtime permission.
- Camera resources are released while the app is inactive and reinitialized on resume.
- Camera initialization, permission denial, unavailable hardware, retry, and error states are represented explicitly.
- Camera preview runs with camera audio disabled.
- Manual microphone recording remains OFF by default, starts only after an explicit user action, and is stored locally.
- Geometry primitives and the selected-target lifecycle state machine have unit tests.
- A detector-agnostic multi-person IoU association foundation now assigns temporary per-session track IDs to normalized person detections.

## Not implemented yet

- Live camera detector/model inference and connection to the multi-person tracker.
- Touch-to-select employee and manager-confirmed employee ID/name mapping.
- Appearance-based re-identification after long occlusion or camera exit.
- Verified entry/exit zone events and attendance reporting.
- Work-activity classification and employee performance reports.
- Automatic framing and zoom control.
- Video recording and synchronized audio/video capture.
- Custom model import, dataset preparation, and model training.

The live camera screen currently displays a preview only; the new tracker is a separately tested-by-design foundation and is not yet connected to live camera detections. A temporary Track ID is not a verified employee identity.

## Third-party review

See [docs/THIRD_PARTY_INTEGRATION.md](docs/THIRD_PARTY_INTEGRATION.md) for the reviewed public repositories, license decisions, compatibility constraints, and exact integration boundaries. The MIT notice for the adapted IoU tracking approach is retained in `third_party/licenses/MULTIPOSE_MIT.txt`.

## Microphone recording and privacy

- Recording is OFF by default and never starts automatically.
- The user must press Start and grant Android microphone permission.
- A visible active-recording indicator and Stop control remain on screen.
- Audio is saved locally in the app's private documents directory under `recordings/`.
- No audio is uploaded or transmitted by this prototype.
- This is not permission to record other people without their required notice/consent or to deploy audio recording in a workplace. The discussed store-camera scope remains silent-video only unless separately reviewed and authorized.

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

The app has a working camera-preview implementation in code. The detector-agnostic tracker foundation has been added on a separate integration branch, but CI, APK build, and physical-device behavior must be verified before it is considered complete.
