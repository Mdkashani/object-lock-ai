# OBJECT LOCK AI

Offline-first Android application for detecting and tracking selected non-person objects through the phone camera.

## Current prototype scope

- Flutter Android application; phone camera is the first image source.
- On-device processing; no video upload or cloud inference.
- General object detection followed by manual target selection.
- Single-stream tracking with explicit tracking/lost/reacquisition states.
- Preserve the last known target box when detection is lost.
- Reacquisition is proposed to the user and requires confirmation.
- Custom model import is planned as a later phase.

## Microphone recording

Microphone recording is available for the user's explicitly started personal-device test session:

- Recording is OFF by default and never starts automatically.
- The user must press Start and grant Android microphone permission.
- A visible active-recording indicator and Stop control remain on screen.
- Audio is saved locally in the app's private documents directory under `recordings/`.
- No audio is uploaded or transmitted by this prototype.
- This is not permission to record other people without their required notice/consent or to deploy audio recording in a workplace. The previously discussed store-camera scope remains silent-video only unless separately reviewed and authorized.

## Development

After generating the Android scaffold, apply the microphone permission and build:

```bash
flutter create --platforms=android --project-name object_lock_ai .
python3 tool/ensure_android_permissions.py
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

GitHub Actions runs the same checks and uploads the release APK as a workflow artifact.

## Project status

Foundation and testable tracking primitives are in place. Camera preview, object detection, and visual tracking are not implemented yet.
