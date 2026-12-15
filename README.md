# OBJECT LOCK AI

Android-first, offline-first camera analysis application. The current development target is the Android phone camera; future camera sources will be added through adapters rather than coupling detection to one camera vendor.

## Current implementation

- Flutter Android application with live camera preview, back-camera preference, and front/back switching when available.
- On-device EfficientDet-Lite0 object detection across the 80 COCO classes from the live YUV420 camera stream.
- Throttled on-device ML Kit face landmark detection for eye, nose, and mouth points. Face tracking IDs are temporary session IDs, not identity recognition.
- Detector runs through the object_detection package's background isolate; camera-frame conversion, orientation compensation, and downscaling are performed off the UI thread.
- Live bounding-box overlay uses the detector's post-rotation coordinate space and cover-fit mapping, including front-camera mirroring.
- Tap-to-select detected objects using the same cover-fit and front-camera mirror transform as the overlay; when a tap misses a model detection, a detector-independent visual ROI tracker locks the tapped image region.
- Original video and separate microphone audio are retained in a private in-app recording archive. A dedicated gallery screen previews each source and lets the user choose video, audio, or both for export.
- During video recording, the app displays received, analyzed, and failed frame counts to diagnose device-specific `onAvailable` callback behavior.
- Frame processing is bounded to one in-flight frame with a minimum 150 ms interval.
- Project-owned multi-object tracker with category-aware association, high-confidence matching first, low-confidence recovery second, duplicate-box suppression, and temporal box smoothing.
- Low-confidence detections can recover an existing track but cannot create a new track.
- Temporary per-session Track IDs, one-to-one assignment, short missing-frame retention, stale-track expiry, and monotonic timestamp validation.
- Silent MP4 video recording with the camera's `startVideoRecording(onAvailable:)` callback delivering frames during recording. When enabled, a separate AAC-LC M4A microphone track starts from the same record action; camera video remains silent and EfficientDet-Lite0 detection plus luma motion analysis continue while both files are written.
- Motion analysis samples the Y/luma plane, compensates for uniform brightness shifts, and distinguishes localized motion from broad scene changes. Frame inference is limited to one in-flight frame with a 150 ms minimum interval; motion status UI updates are throttled.
- Manual microphone recording is a separate, explicit opt-in feature, OFF by default, stored locally, and not synchronized with video.
- Camera lifecycle states cover initialization, permission denial, unavailable hardware, retry, pause, and resume.

## Model setup

The EfficientDet-Lite0 model is not committed to the repository. CI downloads it with the package's checksum-verifying tool before analysis and APK build:

~~~bash
flutter pub get
dart run object_detection:download_models --models efficientdet_lite0.tflite --no-pubspec
~~~

The model is approximately 13.8 MB. The Apache-2.0 package license and MediaPipe/COCO model attribution are retained in third_party/licenses/.

## Tracking design

The tracker combines:
- The detector-independent IoU association foundation adapted from MultiPoseEstimation (MIT).
- A limited ByteTrack-inspired two-stage association: high-confidence detections first, then low-confidence recovery for unmatched existing tracks.

This is not a full ByteTrack implementation. It does not include Kalman filtering, appearance embeddings, or cross-camera identity matching. A Track ID is temporary and is not an employee identity.

## Not implemented yet

- Face recognition or identity verification (facial landmarks are geometric points only and are not identity matching).
- Cross-camera re-identification.
- Employee identity/name mapping (must be manager-confirmed; a Track ID is not an employee identity).
- Verified entry/exit zone events and attendance reporting.
- Work-activity classification and employee performance reports.
- Automatic framing/zoom, custom model import, dataset preparation, and model training.
- iPhone, desktop, IP camera, DVR/NVR, or CCTV vendor integration.

## Architecture

~~~text
Camera Source -> Frame Gate -> Rotation / Frame Adapter
             -> EfficientDet-Lite0 -> Normalized Detections
             -> Multi-Person Tracker -> Live Overlay

Camera Controller -> Silent MP4 Recording + onAvailable frame callback
             -> Luma Motion Analyzer + bounded EfficientDet-Lite0 inference
~~~

See docs/THIRD_PARTY_INTEGRATION.md for repository review, licensing decisions, compatibility notes, permission provenance, and integration boundaries.

## Recording and privacy

- Video recording is silent; the camera controller is created with enableAudio: false.
- Video recording is OFF until the user explicitly presses Start.
- The active state is visibly indicated and can be stopped explicitly.
- During recording, camera frames are delivered through the official `startVideoRecording(onAvailable:)` callback for motion and person analysis; the separate `startImageStream` is not started concurrently.
- Motion percentages and broad-scene-change indicators describe visual changes only; they do not prove that a person is working.
- Silent MP4 and separate M4A originals remain in the app's private recordings archive. Export is user-controlled: video-only creates a silent MP4 in Gallery, audio-only copies the M4A into Music/Object Lock AI, and selecting both muxes the two tracks into a playable MP4 in Gallery. Original source tracks are not deleted. No media is uploaded by the app.
- Automatic separate microphone recording is ON by default and can be disabled in camera settings. The app requests microphone permission before recording; denial or recorder failure does not block silent video. Video and M4A audio share a recording ID, and a JSON sidecar stores their start/stop timestamps and measured start offset. The share sheet supports video-only, audio-only, or both files.
- Workplace deployment must use clear notice, documented authorization, access controls, retention limits, and applicable law.
- Automated performance indicators must not independently trigger wage deductions or employment decisions; manager review and an opportunity to correct inaccurate records are required.

## Development and CI

GitHub Actions generates the Android platform scaffold and runs:

~~~bash
flutter pub get
dart run object_detection:download_models --models efficientdet_lite0.tflite --no-pubspec
flutter analyze
flutter test --reporter expanded
flutter build apk --release
~~~

The release APK is uploaded as a GitHub Actions artifact when the full workflow passes. The Android scaffold is currently generated during CI rather than committed as a complete platform directory.

## Physical-device validation still required

The app's detector and overlay are connected in code, but a successful CI run is not proof of correct operation on a phone. Validate camera orientation, preview/box alignment, front-camera mirroring, camera switching, video record/resume behavior, inference latency, APK size, battery/thermal behavior, and long-duration stability on the target Android device.
