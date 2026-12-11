# Third-party code review and integration record

Review date: 2026-12-11

## Integration target

Repository: https://github.com/Mdkashani/object-lock-ai  
Working base: `feature/workplace-presence-foundation`  
Integration branch: `feature/multi-person-tracking-foundation`

## Findings

### 1. stefano-code/MultiPoseEstimation

Source: https://github.com/stefano-code/MultiPoseEstimation  
License: MIT (copyright notice retained in `third_party/licenses/MULTIPOSE_MIT.txt`).

Reviewed components:
- `MoveNetMultiPose.kt`: on-device multi-person pose inference using MoveNet MultiPose / TensorFlow Lite.
- `BoundingBoxTracker.kt`: IoU-based association.
- `KeyPointsTracker.kt`: OKS-based pose association.
- `AbstractTracker.kt`: greedy detection-to-track association and stale-track expiry.
- `TrackerConfig.kt`: thresholds and track age configuration.

Integration decision:
- Port the detector-independent bounding-box/IoU association baseline into Dart.
- Do not copy the Android app or its Camera2 pipeline into the existing Flutter app.
- Do not claim that IoU IDs are employee identities or appearance-based re-identification.
- The OKS implementation remains a candidate for a later native pose module after model/runtime and performance tests.

Known source limitation:
- The upstream greedy tracker assumes detections are confidence-sorted and has an empty-similarity-matrix edge case when there are no detections but old tracks remain. The Dart implementation handles empty frames explicitly and sorts detections by confidence before association.

### 2. hugocornellier/object_detection

Source: https://github.com/hugocornellier/object_detection  
License: Apache-2.0.

Reviewed components:
- Flutter package API and example live-camera pipeline.
- EfficientDet-Lite0 / Lite2 models, person class, bounding boxes and confidence scores.
- Camera-frame conversion, orientation handling, throttling and background-isolate inference.

Integration decision:
- Do not add the dependency yet. Its current pubspec requires Dart >=3.10 and Flutter >=3.47.5, while this app currently declares Dart >=3.9 and has no verified Flutter SDK floor.
- Recheck package/runtime compatibility against the actual CI Flutter version before adding it.
- Model weights and package attribution must be retained if later integrated.

### 3. samimalikdev/mediavision

Source: https://github.com/samimalikdev/mediavision

Reviewed components:
- Flutter-to-Kotlin MethodChannel boundary.
- Native Kotlin processor pattern and EfficientDet-Lite crowd/person detector.
- Camera stream throttling pattern.

Integration decision:
- Do not copy code or assets. A repository license file was not found in the inspected repository tree, so reuse rights are not established.
- Its controller also uses GetX and its package constraints differ from this app; copying its app-level architecture would add unnecessary coupling.

### 4. FoundationVision/ByteTrack

Source: https://github.com/FoundationVision/ByteTrack  
License: MIT.

Reviewed README and license. The upstream implementation is Python/PyTorch/YOLOX-centric and is not a drop-in Flutter/Android library. No ByteTrack source code or model was copied in this change. Revisit only if the lightweight IoU baseline proves insufficient and a supported Android deployment path is selected.

## Current implementation

`lib/engines/tracking/multi_person_tracker.dart` provides:
- detector-agnostic normalized bounding-box input;
- confidence-ordered greedy IoU association;
- unique temporary IDs within a tracker session;
- one-to-one assignment per frame;
- stale-track expiry;
- empty-frame handling;
- monotonic timestamp validation;
- explicit separation between temporary Track ID and employee identity.

## Not implemented / not claimed

- Person detector or model inference.
- Appearance embedding / biometric re-identification.
- Cross-camera identity matching.
- Employee ID/name mapping.
- Entry/exit zone events.
- Work-activity classification.
- Physical-device performance or thermal validation.

## Verification status

Unit tests were added first in `test/engines/tracking/multi_person_tracker_test.dart`. The GitHub Actions workflow must run before this change is considered verified. No local Flutter test or Android APK build was executed during this integration operation.
