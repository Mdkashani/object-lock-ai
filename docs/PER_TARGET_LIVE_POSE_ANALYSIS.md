# Per-target LIVE and RECORD pose analysis

## Current design

Pose inference is a Tracking capability and is not gated by Coach mode.

1. EfficientDet-Lite0 detects people and the tracker assigns temporary per-session track IDs.
2. The user can select multiple tracks. Only selected tracks whose detector category is `person` enter the pose scheduler.
3. The active person is prioritized. Other selected people are scheduled round-robin, with a maximum of three ROI inferences per detector cycle.
4. The camera's YUV420 planes are packed into NV21 with row/pixel-stride validation.
5. The packed frame is rotated into the upright detector coordinate space before cropping. This keeps ROI coordinates consistent for 0°, 90°, 180°, and 270° camera orientations.
6. Each person's ROI is cropped independently, resized while preserving aspect ratio to meet ML Kit's recommended 480×360 minimum input floor (with a bounded maximum dimension), and passed to ML Kit in single-image mode. Single-image mode is intentional: a shared stream-mode detector would carry person-tracking state from one person's crop into the next person's crop.
7. Crop-local landmarks and pose bounds are mapped back to normalized full-frame coordinates and stored under the originating track ID.
8. The overlay paints all 33 ML Kit landmarks independently for each selected track: face, shoulders, elbows, wrists, hands, hips, knees, ankles, heels, and foot indices. Crop-local x/y coordinates are mapped to normalized full-frame coordinates before storage and painting.
9. A 250 ms expiry timer clears stale track poses independently after 1.5 seconds, even if camera inference stops producing successful detections.

## Coach behavior

- General pose inference runs with Coach disabled.
- General joint-angle and angular-velocity metrics run independently for every selected person: left/right knee, elbow, and shoulder angles, plus maximum angular velocity. A 25°/s threshold is a heuristic movement indicator, not a calibrated measurement.
- Coach exercise repetition analysis is optional and consumes the active person's pose.
- Coach mode does not own, start, or gate the underlying pose inference pipeline.
- Non-person targets never enter the pose scheduler. Their generic object tracking and motion behavior remains separate.

## Scheduling and performance limits

- Pose inference calls are sequential, not concurrent.
- The active selected person is first; remaining people rotate fairly.
- At most three person ROIs are processed in one scheduler cycle.
- The UI limits simultaneous selected targets to six so the round-robin scheduler has a bounded workload.
- The frame gate spaces scheduler cycles by at least 250 ms.
- The same pipeline is used for LIVE preview and the camera recording callback.
- The NV21 conversion/rotation result is cached for all ROI crops from the same camera frame.
- The app is Android-first. Pose inference currently rejects non-Android platforms.
- Galaxy A16 latency, thermal load, RAM use, battery use, and dropped-frame impact have not been physically measured.

## Regression coverage

Automated tests cover:
- NV21 conversion, padded rows, pixel stride, and invalid row-stride rejection.
- NV21 90°, 180°, and 270° luma/chroma rotation, including VU pair order.
- ROI crop bounds and crop-to-full-frame coordinate mapping.
- NV21 ROI resizing, aspect-ratio preservation, and malformed input rejection.
- Independent pose state and joint-angle/angular-velocity metrics by track ID, focus changes, independent stale expiry, and invalid landmark rejection.
- Person-only scheduler filtering, active-target priority, round-robin fairness, and inference budget validation.
- Camera-motion vector rotation into the same upright coordinate space as detector boxes.

The ML Kit native inference itself, real multi-person overlays, and camera rotation behavior still require physical-device validation.

## Known limitations

- The tracker uses detector-box IoU association for short-term tracks. Crossings, long occlusion, similar overlapping people, or abrupt camera movement can still cause temporary track-ID switches. A track ID is not a verified identity.
- The current overlay renders 12 major bilateral joints, not all 33 ML Kit landmarks.
- The single-image mode performs independent person detection per ROI and can cost more CPU than stream mode. The three-target cap is a safety bound, not a measured Galaxy A16 optimum.
- ML Kit recommends a 480×360 input image and sufficient source detail; its Android guidance says the person should occupy a significant portion of the image (roughly at least 256×256 pixels for best accuracy). Upscaling a small crop meets tensor dimensions but cannot restore missing source detail. Distant, occluded, cropped, or low-confidence people may still produce no reliable pose.
- Physical validation must cover at least two people simultaneously, focus switching, one-person disappearance/reappearance, front/back camera, four orientations, LIVE, and RECORD.

## Release acceptance

- `flutter analyze` succeeds on the exact PR head.
- The complete Flutter test suite succeeds on the exact PR head.
- The ARM64-only release APK builds and its native ABI contents are verified.
- A physical Galaxy A16 test confirms independent skeletons for at least two selected people in LIVE and RECORD, correct rotation mapping, independent stale clearing, and acceptable performance.
- Do not merge to `main` or claim device completion before those gates are evidenced.
