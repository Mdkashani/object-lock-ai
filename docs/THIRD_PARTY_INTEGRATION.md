# Third-party review and integration record

Review date: 2026-12-11

## Integration principles

- Keep the existing Flutter app and camera lifecycle as the application shell.
- Separate camera acquisition, frame throttling, detector inference, tracking, overlay rendering, and recording.
- Keep the tracking domain model project-owned and independent of the detector package.
- Adapt only the minimum algorithmic ideas needed; do not transplant unrelated app UI or state-management frameworks.
- A temporary Track ID is not a verified employee identity.

## 1. stefano-code/MultiPoseEstimation

Source: https://github.com/stefano-code/MultiPoseEstimation  
License: MIT. The applicable notice is retained in third_party/licenses/MULTIPOSE_MIT.txt.

Reviewed: MoveNet MultiPose inference, bounding-box IoU association, OKS/keypoint association, greedy matching, and stale-track expiry.

Use in this project:
- The detector-independent IoU association baseline in lib/engines/tracking/multi_person_tracker.dart was adapted from its bounding-box association approach.
- The tracker sorts detections by confidence, handles empty frames, enforces one-to-one assignment, and expires stale tracks.
- Android Camera2 application code and UI were not copied.
- OKS/keypoint matching remains a future option only if pose-based cues are justified and validated on the target device.

## 2. hugocornellier/object_detection

Source: https://github.com/hugocornellier/object_detection  
Package: object_detection: ^2.0.0  
License: Apache-2.0 for package source. See:
- third_party/licenses/OBJECT_DETECTION_APACHE_2.0.txt
- third_party/licenses/OBJECT_DETECTION_NOTICE.txt

Compatibility reviewed:
- Requires Dart >=3.10.0 and Flutter >=3.47.5.
- CI uses Flutter stable 3.50.3; the app's Dart lower bound is now >=3.10.0.
- EfficientDet-Lite0 is used first; inference runs in the package's background isolate.
- detectFromCameraImage performs camera-plane packing, color conversion, optional rotation, and downscaling off the UI thread.
- The detector is configured for all available COCO object categories, score threshold 0.1, maximum 30 detections, and maximum frame dimension 640.
- Model weights are not part of the pub.dev package. CI runs dart run object_detection:download_models --models efficientdet_lite0.tflite --no-pubspec before analysis/build. The package downloader verifies the model checksum. The model is not committed to this repository.
- The model is approximately 13.8 MB. Its MediaPipe/COCO attribution is retained in the NOTICE file.

Project-owned adapter:
- lib/engines/detection/efficientdet_person_detector.dart is the only app-facing boundary to the package's result types.
- It converts pixel-space detections into normalized PersonDetection values.
- The tracker and UI do not depend on third-party detection classes.

## 3. samimalikdev/mediavision

Source: https://github.com/samimalikdev/mediavision

Reviewed:
- Flutter camera image stream lifecycle and frame throttling.
- Flutter-to-Kotlin MethodChannel separation.
- Native background executor and processor lifecycle.
- EfficientDet-Lite person filtering and result delivery.

Permission record (user-reported, not independently witnessed):
- On 2026-12-11, the user reported a direct Zoom conversation with the repository author.
- According to the user, the author said the project was made public so others could freely use and develop all its code, and explicitly confirmed personal and commercial use plus public distribution of derivative work.
- The upstream README describes the project as MIT-licensed and links to a LICENSE file, but the inspected repository tree did not contain a LICENSE file. The permission record is therefore based on the user's report of the direct author conversation, not on a checked-in license document.
- No MediaVision source files or model binaries have been copied into this repository in this integration. Its frame-processing and native-boundary ideas informed the design.
- If direct source code is copied in a later change, retain a written copy of the permission or ask the author to add the LICENSE file so the provenance is auditable.

Architecture decision:
- Do not add a second Kotlin/TFLite inference stack alongside object_detection. The selected package already performs YUV conversion, rotation, downscaling, and inference in a background isolate. A parallel MethodChannel + MediaPipe pipeline would duplicate the detector, increase APK/native dependency complexity, and create two competing frame paths.
- Revisit a dedicated Kotlin bridge only if physical-device profiling demonstrates a measurable limitation that the selected package cannot address.

## 4. FoundationVision/ByteTrack

Source: https://github.com/FoundationVision/ByteTrack  
License: MIT. The license text is retained in third_party/licenses/BYTETRACK_MIT.txt.

Reviewed: two-stage association and low-confidence detection recovery. The upstream implementation is Python/PyTorch/YOLOX-oriented, not a drop-in Flutter/Android library.

Use in this project:
- The project-owned tracker now associates high-confidence detections first (>=0.5).
- Low-confidence detections (>=0.1 and <0.5) may recover an unmatched existing track.
- Low-confidence detections never create new tracks.
- This is a limited ByteTrack-inspired association strategy, not a full ByteTrack port. The project does not claim to implement ByteTrack's Kalman filter, global assignment, or full track-state logic.
- No ByteTrack source code was copied.

## Implemented pipeline

~~~text
Android CameraController
        |
        v
startImageStream (YUV420)
        |
        v
FrameProcessingGate (single in-flight frame, >=150 ms spacing)
        |
        v
rotationForFrame + detectionSize
        |
        v
EfficientDetPersonDetector
  object_detection / EfficientDet-Lite0
  background isolate, COCO object classes, score >=0.1, maxDim 640
        |
        v
Normalized PersonDetection[]
        |
        v
MultiPersonTracker
  high-confidence association first
  low-confidence recovery second
        |
        +--> CoverFitTransform-aware live bounding-box overlay
        |
        +--> temporary session Track IDs only

Silent MP4 recording remains a separate camera path. During recording, the official camera plugin `startVideoRecording(onAvailable:)` callback supplies frames to the same bounded detector pipeline; a second `startImageStream` is not started concurrently.
The luma motion analyzer runs on the Y plane with median brightness-offset compensation. Person inference remains bounded by the existing 150 ms single-in-flight frame gate.
~~~

## Current implementation

- Android-first Flutter camera preview, back-camera preference, camera switching, and lifecycle handling.
- Silent MP4 recording remains independent from the detector. During recording, `startVideoRecording(onAvailable:)` supplies frames for motion analysis and bounded person inference; the separate image stream is not run concurrently.
- EfficientDet-Lite0 COCO object-class inference through a project-owned adapter.
- YUV420 camera stream, orientation compensation, frame throttling, and a 640-pixel maximum detection dimension.
- Normalized person boxes and a cover-fit/mirror-aware live overlay.
- ByteTrack-inspired high/low-confidence two-stage IoU association.
- Temporary per-session track IDs, one-to-one assignment, missing-frame retention, stale-track expiry, and monotonic timestamps.
- Regression tests for tracking, low-confidence recovery, no low-confidence track creation, high-confidence priority, and frame-gate behavior.
- Model download is checksum-verified by the upstream package CLI during CI; Apache-2.0 and model NOTICE are retained.

## Mobile integration updates

- Manual target selection uses a cover-fit-aware hit test that shares the preview overlay transform, including front-camera mirroring. The selected temporary Track ID is highlighted; it is not an identity claim.
- Video export uses the `gal` Flutter package to publish the finalized MP4 to the Android Gallery album `Object Lock AI`, while retaining the app-private copy. The UI distinguishes local-save success from gallery-export failure.
- Recording diagnostics count callback frames received, inference frames completed, and inference errors. These counters are intended to establish whether a physical device delivers frames through `startVideoRecording(onAvailable:)`; they do not themselves prove callback reliability.
- One video-record action starts silent MP4 capture and, when enabled and permitted, a separate AAC-LC M4A microphone capture. Both files use the same session ID; a JSON sidecar records start/stop timestamps and measured start offset. The share sheet supports video-only, audio-only, or both files. This is not sample-accurate synchronization until verified on target devices.

## Generic object lock

- EfficientDet-Lite0 is configured for its COCO object categories rather than a person-only allowlist. Same-category overlapping detections are reduced with non-maximum suppression before tracking.
- Detected objects retain their category label and are associated only with tracks of the same category. Track boxes use temporal interpolation to reduce frame-to-frame jitter.
- A tap on a detected object initializes a visual template from that object's region. A tap outside detections initializes a small image-region template, so selection is not gated on semantic recognition.
- The visual ROI tracker searches the raw camera luma plane near the last position and maps the resulting rectangle back into the upright preview coordinate space.
- The selected target is rendered as one distinct lock overlay; its regular detector outline is hidden to avoid drawing two boxes around the same selection.
- The template tracker is a lightweight appearance-matching fallback. It is not license-plate OCR, does not identify object meaning, and cannot promise recovery after long occlusion, abrupt scale changes, or a similar-looking object entering the search area. Physical-device tuning is still required.

## Face embedding and mask classification (2026-12-18)

- `face_detection_tflite: ^7.0.1` is used through the project-owned `FaceEmbeddingEngine` boundary for encoded images and live YUV420 camera frames.
- Face embeddings are stored only after explicit consent, using encrypted app-private storage. A separate management screen supports rename, per-record deletion, and clear-all.
- The model comparison threshold is still an uncalibrated candidate threshold; no verified identity decision is made, and masked-face identity matching is not validated.
- The owner-authorized `face_mask_detection.pb` is fetched with Git-blob checksum verification and converted in CI to `assets/models/face_mask_detection.tflite`.
- CI checks graph input/output runtime shapes and compares deterministic frozen-graph outputs with TFLite outputs. The Flutter engine performs YUV420 RGB preprocessing, SSD decode/NMS, and runs inference through `IsolateInterpreter` to avoid blocking the UI isolate.
- The mask detector is a classifier only; it is not an identity model. Third-party training-data provenance and real-world accuracy still require separate review.
- Model source/licence review and the exclusion rationale for the other candidates are recorded in `docs/FOUR_REPOSITORY_AUDIT.md`.
\n## Explicitly not implemented or claimed

- Full ByteTrack implementation, Kalman filtering, or appearance embeddings.
- Verified identity mapping. Live camera embeddings, consent-gated encrypted enrollment, and identity management are implemented; match output remains an unverified candidate.
- Cross-camera re-identification.
- Verified employee identity mapping.
- Entry/exit zone events, attendance, or payroll integration.
- Work-activity classification or employee performance scoring.
- Physical-device callback delivery during MP4 recording, inference speed, motion sensitivity, false-positive rate, battery, thermal, and long-duration stability validation.
- Physical-device verification of microphone/camera concurrency, mask detector latency/accuracy, M4A validity, audio/video drift, permission denial behavior, lifecycle interruption, and multi-file sharing. Native muxing of audio+video into MP4 is implemented and CI-built, but not yet verified against real recordings on a device.
- iPhone, desktop, IP camera, DVR/NVR, or CCTV vendor integration.

## Verification boundary

GitHub Actions runs:
- flutter pub get
- model bundling with checksum verification
- flutter analyze
- flutter test --reporter expanded
- flutter build apk --release

A passing CI run verifies the build and automated tests in the runner. It does not establish correct bounding-box alignment or acceptable inference performance on a physical Android phone. Those still require on-device validation.
