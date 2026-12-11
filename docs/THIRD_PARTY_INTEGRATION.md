# Third-party review and integration record

Review date: 2026-12-11

## Integration principles

- Keep the existing Flutter app and its camera lifecycle as the application shell.
- Keep image acquisition, detection, tracking, rendering, and recording behind separate boundaries.
- Port only small, license-compatible algorithms where doing so is simpler and safer than importing another app.
- Do not copy app-level UI, state-management frameworks, or unlicensed source.
- A temporary Track ID is not a verified employee identity.

## Reviewed public repositories

### 1. stefano-code/MultiPoseEstimation

Source: https://github.com/stefano-code/MultiPoseEstimation  
License: MIT. The applicable notice is retained in `third_party/licenses/MULTIPOSE_MIT.txt`.

Reviewed: MoveNet MultiPose inference, bounding-box IoU association, OKS/keypoint association, greedy matching, and stale-track expiry.

Decision:
- Adapt the detector-independent IoU association baseline into this project's Dart tracking engine.
- Do not copy the Android Camera2 application or its UI.
- Keep OKS/keypoint matching as a later option if appearance/pose cues are required and can be validated on the target phone.
- The upstream greedy tracker expects confidence-ordered detections and has an empty-similarity edge case. Our implementation sorts by confidence and handles empty frames explicitly.

### 2. hugocornellier/object_detection

Source: https://github.com/hugocornellier/object_detection  
License: Apache-2.0 for package source. Its NOTICE also documents the Google MediaPipe model assets and COCO dataset attribution.

Current upstream package version reviewed: 2.0.0.
- Requires Dart >=3.10.0 and Flutter >=3.47.5.
- The current GitHub CI uses Flutter 3.50.3, which satisfies the Flutter floor; this project must raise its declared Dart lower bound to >=3.10.0 before adding the dependency.
- Provides EfficientDet-Lite0/Lite2 inference in a background isolate and a direct `detectFromCameraImage` API.
- Supports category allowlists, confidence thresholds, frame rotation, and image downscaling.
- Model weights are not included in the published package by default. The upstream `download_models` CLI can bundle selected model assets into the app and verifies downloaded files with SHA-256.
- Lite0 is approximately 13.8 MB; Lite2 approximately 23.1 MB. Model bundling affects APK size. The model NOTICE must be retained.

Decision:
- This is the preferred detector candidate for the Android-first live-camera stage.
- Use EfficientDet-Lite0 first for a lower model-size/inference-cost baseline.
- Integrate it through a project-owned detector adapter; do not make the UI depend directly on third-party detection classes.
- Before enabling it in the production camera loop, verify orientation, frame throttling, memory use, thermal behavior, cold-start model load, and APK size on a physical Android phone.
- The package is reviewed but not yet added to pubspec or connected to the camera stream in this integration commit.

### 3. samimalikdev/mediavision

Source: https://github.com/samimalikdev/mediavision

Reviewed: Flutter-to-Kotlin MethodChannel boundary, native processor pattern, EfficientDet-Lite/crowd detection, and camera frame throttling.

Decision:
- No source or model assets copied. No repository license file was found in the inspected repository tree, so reuse rights are not established.
- The existing Flutter architecture does not need its GetX app-level structure.
- Revisit only if profiling proves that a native Kotlin bridge is necessary.

### 4. FoundationVision/ByteTrack

Source: https://github.com/FoundationVision/ByteTrack  
License: MIT.

Reviewed: two-stage association strategy and low-confidence detection recovery. The upstream implementation is Python/PyTorch/YOLOX-oriented, not a drop-in Flutter/Android library.

Decision:
- No source code copied.
- Keep the current lightweight IoU tracker as the first baseline.
- Consider a carefully tested ByteTrack-inspired Dart/native implementation only if crossing, occlusion, or crowded-scene tests show the baseline is insufficient. Do not describe the current tracker as ByteTrack.

## Project architecture

```text
Camera Source (Android phone today)
        |
        v
Camera Frame Adapter
        |
        v
Person Detector Adapter (EfficientDet-Lite candidate)
        |
        v
Normalized PersonDetection[]
        |
        v
MultiPersonTracker (temporary Track IDs)
        |
        +--> Live overlay (next implementation stage)
        |
        +--> Recording remains a separate silent MP4 path
        |
        +--> Future manager-confirmed employee mapping and reports
```

The camera source is isolated from detection and tracking so future iPhone, IP camera, DVR/NVR, and desktop adapters can be added without rewriting the tracking core. Those sources are not implemented in this Android-first stage.

## Current implementation in this integration branch

- Silent MP4 recording through the existing Android camera controller, saved in the app's private documents directory.
- Detector-agnostic normalized person detection model.
- Single-camera greedy IoU association with confidence-ordered detections.
- One-to-one track assignment per frame.
- Temporary IDs, short missing-frame retention, stale-track expiry, and monotonic timestamp validation.
- Regression coverage for zero-overlap detections when the IoU threshold is configured as zero.
- MIT attribution retained for the adapted tracking approach.

## Explicitly not implemented or claimed

- Live person detector initialization or camera image-stream inference.
- Live bounding-box overlay connected to the detector/tracker.
- Appearance-based or cross-camera re-identification.
- Verified employee identity mapping.
- Entry/exit zone events or attendance.
- Work-activity classification or performance scoring.
- Physical-device recording, inference, thermal, and battery validation.

## Google Code Wiki

The public Code Wiki service was considered as an architecture-navigation aid. Its repository pages were not accessible from the current connected environment during this review. Therefore, no Code Wiki-generated diagram or answer is treated as inspected evidence. The decisions above are based on the public repository source, package metadata, and license/NOTICE files.

## Verification boundary

GitHub Actions is the authoritative verification path for this branch:
- `flutter analyze`
- `flutter test --reporter expanded`
- `flutter build apk --release`

A passing CI build proves compile/test status in the runner, not camera behavior on a physical phone.
