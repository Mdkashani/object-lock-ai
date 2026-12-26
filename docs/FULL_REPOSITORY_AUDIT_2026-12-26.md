# Object Lock AI — full repository audit

Audit date: 2026-12-26  
Audited branch: `feat/per-target-live-pose-analysis`  
PR: #22 (Draft; not merged)  
Base: `fix/recording-tracking-sports-motion`  
Scope inspected: 38 Dart source files under `lib/`, 37 Flutter test files under `test/`, Android build/setup scripts, both GitHub Actions workflows, recording native bridge, README, and integration/pose design records.

## Executive result

The repository has a coherent Android-first, offline-first architecture with project-owned adapters around detection, tracking, pose, face, and recording services. The automated test and release-build workflow is wired to produce an ARM64-only APK. The application is **not release-verified**: the exact latest-head CI run is the final authority for static analysis, tests, and APK creation, and physical Galaxy A16 testing remains outstanding.

This audit found and corrected several cross-module issues rather than adding new product features. The key fixes are listed below.

## Findings corrected during this audit

| Area | Finding | Correction |
|---|---|---|
| Multi-person pose | One shared ML Kit detector used stream mode across different people's ROI crops. Stream mode retains tracking state for the prior most-prominent person, so a later crop could inherit that state. | Pose ROI calls now use single-image mode so each crop is detected independently. |
| Camera orientation | Person detections are in upright coordinates, but pose cropping previously used the unrotated camera buffer. | YUV420 is converted to NV21 and rotated to upright coordinates before ROI cropping. ML Kit receives rotation 0 for the already-rotated crop. |
| Pose input quality | Small person crops could be far below ML Kit's recommended 480×360 input dimensions. | Added bounded, aspect-ratio-preserving NV21 resize before pose inference, with coordinate mapping back through the original crop. |
| Multi-person fairness | Scheduling logic lived inside the camera screen and had no isolated fairness tests. | Extracted a testable scheduler: active target first, person-only filtering, three-ROI budget, round-robin remainder. |
| Selection resource bound | The user could select more targets than the pose budget could refresh reliably. | Capped simultaneous target selection at six; the scheduler processes up to three ROIs per cycle. |
| Full skeleton | Only the major bilateral joints were mapped and rendered. | Added mapping and painting for all 33 ML Kit landmarks, with a deterministic 33-point mapping test. |
| General movement | General pose existed per track, but joint-motion metrics were not independent of Coach. | Added per-track left/right knee, elbow, and shoulder angles plus maximum angular velocity; Coach remains a separate optional active-track feature. |
| Pose stale state | A failed/stalled detector path could leave a frozen pose overlay because expiry only ran after successful person detection. | Added a periodic 250 ms expiry timer; each track expires independently after 1.5 seconds, and delayed results are rejected in both LIVE and RECORD. |
| Legacy pose fallback | A singleton pose map could be rendered after all per-track states were removed. | Removed the main-screen singleton pose state; the per-track store is now authoritative. |
| Camera-motion coordinates | Camera-motion vectors were measured in raw-buffer coordinates but applied to upright detector boxes. | Added 0/90/180/270 vector rotation before tracker compensation. |
| YUV safety | Some plane readers could cross a declared row boundary and accidentally read bytes from the next row if the flat buffer was long enough. | Added row-stride bounds checks in the shared pose converter, face-landmark converter, and mask preprocessor. |
| Face-match presentation | A possible face match could appear as a plain name on the object overlay. | Overlay names from face matching are now prefixed as probable/unverified candidates. |
| CI duplication | Feature PR updates could trigger duplicate ARM64 jobs and duplicate release builds. | ARM64 validation is PR-driven; general Flutter CI remains for PRs targeting main and pushes to main. |

## Architecture review

### Camera and lifecycle

- Camera operations are serialized through a camera-operation queue.
- LIVE uses the camera image stream; RECORD uses the camera recording callback rather than starting a competing image stream.
- Frame processing uses bounded gates and single-in-flight processing for the primary detector.
- Lifecycle teardown waits for pending frame, face, and pose work before closing native detectors.
- RECORD has a watchdog based on successful analysis timestamps, not merely raw callback arrival.
- Device-specific camera callback reliability, lifecycle interruption, and long-duration stability are not established by CI.

### Detection and tracking

- EfficientDet-Lite0 runs locally through a project-owned detector adapter.
- The tracker supports multiple COCO object categories, high-confidence association followed by low-confidence recovery, one-to-one assignment, short-term velocity smoothing, and stale-track retention.
- Non-person objects may use appearance signatures for manually named object re-identification.
- Track IDs are temporary camera-session IDs. The tracker is primarily IoU-based; it is not full ByteTrack and does not provide guaranteed identity through crossings or long occlusion.

### Pose and motion

- Pose is independent of Coach mode and is scheduled only for selected person tracks.
- ROI cropping, NV21 rotation, input resizing, coordinate mapping, per-track storage, fair scheduling, and stale expiry are covered by pure Dart tests.
- The overlay renders all 33 ML Kit landmarks per selected person. Per-track left/right knee, elbow, and shoulder angles plus a heuristic maximum angular-velocity signal run independently of Coach. The current motion signal is 2D and does not provide calibrated biomechanics, gait classification, or 3D motion.
- Camera-motion vectors are now transformed to upright coordinates before tracker compensation.
- The app still needs physical validation for multi-person pose association and acceptable inference performance. Upscaling an ROI to the API's input floor does not restore source detail; small/distant subjects can remain below the model's recommended pixel coverage.

### Face and mask

- Face landmarks and face embeddings are separate from tracker IDs.
- Biometric enrollment requires an explicit in-app consent checkbox and uses encrypted app-private storage.
- Android backup is disabled for the generated app manifest.
- Face matches remain candidates, not verified identities; the current similarity threshold is not calibrated for this camera/population and must not drive employment or other consequential decisions.
- Mask classification is experimental. CI checks the model conversion and tensor contract, but real-world false-positive/false-negative rates and training-data provenance remain open.

### Recording and archive

- Video and microphone audio are recorded as separate MP4/M4A files under one stable recording ID.
- A JSON sidecar records timestamps and measured audio start offset.
- Finalization can retain a valid audio-only archive if video finalization fails.
- Archive discovery/deletion validates expected directories and filenames and rejects cross-linked paths.
- Native Android muxing interleaves audio/video samples, verifies both tracks, and checks the measured start offset.
- Real-device recording, M4A validity, mux output, audio/video synchronization, and MediaStore behavior still require physical tests.

### Build and supply chain

- Android platform files are generated in CI; the custom native recording activity and permissions are injected by a repository-owned script.
- Model downloads/conversion are checksum- and tensor-shape-validated where supported.
- The ARM64 workflow runs dependency resolution, model bundling, analysis, tests, release build, ABI verification, and artifact upload.
- The release artifact is ARM64-only. It is a test build, not a production-signing or store-release validation; the generated package ID remains `com.example.object_lock_ai`.

## Remaining release blockers

1. **Physical Galaxy A16 validation:** install the latest exact-head ARM64 APK; test two or more selected people in LIVE and RECORD; test all four orientations and front/back cameras; confirm focus switching, track separation, stale clearing, and no frozen skeletons.
2. **Performance:** measure detector/pose/face/mask latency, processed FPS, dropped frames, RAM, battery, and thermal throttling with one, two, and three selected people.
3. **Tracking identity limits:** evaluate crossing people, partial occlusion, long occlusion, and similar clothing. Current IoU association can switch temporary track IDs.
4. **Pose scope:** all 33 landmarks are mapped and drawn, but only six major joint angles feed the general movement indicator. Gait classification, calibrated biomechanics, and 3D/depth motion analysis are not implemented.
5. **Face identity:** calibrate false-accept/false-reject behavior with consented data; masked-face identity is not validated. Keep candidate labels explicitly unverified.
6. **Mask classifier:** evaluate false-positive/false-negative rates on representative consented samples and resolve third-party training-data provenance.
7. **Recording data protection:** recordings remain in app-private storage but are not encrypted as a media vault. Define an at-rest encryption and retention policy before storing sensitive footage long-term; deletion is not guaranteed secure erasure on flash storage.
8. **Privacy/legal:** document recording notice/authorization, biometric retention limits, deletion/appeal procedures, and commercial-use legal review of model provenance.
9. **Recording:** verify actual microphone/camera concurrency, audio start offset, MP4 muxing, thumbnail generation, gallery export, and interruption recovery on a physical device.
10. **Platform support:** pose inference is Android-only; iOS, web, desktop, and external CCTV/IP-camera paths are not release-validated.
11. **Production packaging:** CI generates the default `com.example.object_lock_ai` application ID and uses Flutter's development signing setup. Choose a stable production application ID and configure a release keystore before store distribution.

## Merge and delivery policy

- Keep PR #22 Draft until the latest exact-head workflow is green and device evidence is recorded.
- Do not change or merge `main` during this audit.
- Do not reuse an APK built from an earlier commit as the artifact for the current head.
- Report source changes, tests written, tests executed, APK built, ABI verified, and physical-device validation as separate facts.
