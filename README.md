# OBJECT LOCK AI

Offline-first Android application for detecting and tracking selected non-person objects through the phone camera.

## Current scope

- Flutter Android application.
- Phone camera only in the first prototype.
- On-device processing; no video upload or cloud inference.
- General object detection followed by manual target selection.
- Single-stream tracking with explicit tracking/lost/reacquisition states.
- Preserve the last known target box when detection is lost.
- Reacquisition is proposed to the user and requires confirmation.
- Custom model import is planned as a later phase.

Person identification, face recognition, cross-camera identity tracking, and covert audio recording are out of scope.

## Development

GitHub Actions generates the Android platform scaffold, runs analysis and tests, then builds a release APK artifact.

Run locally: flutter create --platforms=android --project-name object_lock_ai .
Then run: flutter pub get, flutter analyze, flutter test, flutter build apk --release.

## Project status

Phase 0: repository foundation and testable tracking primitives.
Camera integration and on-device inference are not implemented yet.
