# OBJECT LOCK AI

Android-first, offline-first Flutter application for on-device camera analysis, multi-object tracking, face/mask experiments, and private recording.

## Implemented in the current development branch

- Live Android camera preview, back-camera preference, camera switching, lifecycle handling, and YUV420 frame processing.
- On-device EfficientDet-Lite0 detection across COCO object categories, with normalized detections and a project-owned adapter.
- Multi-object tracking with confidence-aware association, temporary per-session track IDs, independent multi-subject selection, LOST state, and manual-region tracking fallback.
- Independent per-selected-person pose analysis in LIVE and RECORD, using upright NV21 ROI crops, bilateral major-joint overlays, fair bounded scheduling, and per-track stale expiry; Coach is optional.
- Face landmark detection for geometric overlays.
- Live face embedding extraction through an isolated adapter, using the same rotation-corrected frame for detection and embedding.
- Consent-gated enrollment of 256-dimensional face templates in encrypted app-private storage; local identity listing, rename, delete, and clear-all.
- Face matching is shown only as an unverified possible match. No automatic verified identity assignment is implemented.
- Experimental face-mask classification using the owner-authorized upstream frozen graph converted to TFLite in CI. Conversion checks source checksum, tensor shapes, and numerical parity against the frozen graph.
- Mask inference is rate-limited and dispatched through a worker isolate to reduce UI-thread blocking.
- Silent MP4 video and a separate microphone M4A track are paired under a stable recording ID with a JSON sidecar and measured audio start offset.
- Interrupted recording recovery preserves a valid audio-only archive when video finalization fails and does not publish an empty recording.
- Recording gallery previews video and audio, creates cached native video thumbnails on demand, filters video/audio entries, shows media sizes and duration, and supports explicit archive deletion.
- Gallery export supports video-only, audio-only, or muxed audio/video output while preserving original archive sources.
- Native Android MediaExtractor/MediaMuxer implementation interleaves audio and video samples using the measured signed start offset and verifies that the output contains both tracks.
- Recording archive discovery rejects missing, empty, cross-linked, and out-of-directory media paths; deletion is restricted to the matching recording ID and expected media filename.

## Model setup and CI

Model binaries are not committed when the upstream package provides a checksum-verifying download path. CI downloads the required EfficientDet and face detector/landmark/embedding models. It also fetches and converts the owner-authorized mask detector using the pinned TensorFlow converter.

The GitHub Actions workflow runs:
1. Mask model conversion and parity validation.
2. Android scaffold generation and permission configuration.
3. Dependency resolution and model bundling.
4. `flutter analyze`.
5. `flutter test --reporter expanded`.
6. ARM64-only (`arm64-v8a`) release APK build.
7. ARM64 APK ABI verification and artifact upload.

## Current verification boundary

CI evidence is commit-specific. Always inspect the workflow run attached to the exact current branch head before treating a build as verified. The current workflow produces only an `arm64-v8a` APK; historical universal, ARMv7, or x86_64 artifacts do not describe the current build configuration.

A successful CI run is not equivalent to physical-device validation. The following remain release gates:

- Install and exercise the APK on representative Android hardware.
- Measure camera and face/mask inference latency, dropped frames, RAM, battery, and thermal behavior.
- Evaluate mask false-positive and false-negative rates on representative, consented real-world samples.
- Calibrate face-match thresholds on representative consenting participants; masked-face identity matching is not validated.
- Test real MP4/M4A recordings through native muxing and verify audio/video synchronization.
- Obtain a documented legal assessment of the Intel embedding model's training-data provenance before commercial release.
- Define biometric retention limits, deletion behavior, workplace notice, and lawful authorization for any deployment.

## Privacy and safety boundaries

- Biometric templates are stored locally through encrypted secure storage after explicit enrollment consent. The app does not upload biometric images or templates.
- Android backup is disabled so encrypted biometric preferences are not copied without the device-bound Keystore key.
- Temporary tracker IDs are not employee identities.
- A face-match candidate is not a verified identity and must not be used as an automated employment decision.
- Camera and microphone recording is user-initiated. Users must have clear notice and authorization before recording other people.
- Original private archive media is retained when exporting a copy. Archive deletion is a separate explicit action.
- Workplace use requires applicable legal review, notice, access controls, retention limits, and a way to challenge inaccurate records.

## Architecture overview

```text
Camera Source
  -> Frame Gate / Rotation Adapter
  -> EfficientDet-Lite0 -> Multi-Object Tracker -> Overlay
  -> Face Landmarks / Face Embeddings / Mask Classifier

Camera Recording
  -> Silent MP4 + Separate M4A
  -> Recording Finalizer + JSON Sidecar
  -> Private Archive / Gallery
  -> Video-only, Audio-only, or Native Muxed MP4 Export
```

See `docs/PER_TARGET_LIVE_POSE_ANALYSIS.md` for the current pose pipeline and `docs/FULL_REPOSITORY_AUDIT_2026-12-26.md` for the full source audit, findings, and remaining release blockers. See `docs/THIRD_PARTY_INTEGRATION.md` and `docs/FOUR_REPOSITORY_AUDIT.md` for source review, licensing decisions, model provenance boundaries, and integration notes.
