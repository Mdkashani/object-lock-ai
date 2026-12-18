# Four-repository face and mask integration audit

Review date: 2026-12-16

## Decision summary

The four repositories are not four interchangeable modules. They contain overlapping detection/embedding code, different model formats, incompatible application stacks, and different licensing evidence. The integration therefore reuses only the smallest compatible component and does not copy entire applications or model binaries blindly.

| Source | Code licence | Model / data findings | Decision |
|---|---|---|---|
| [FaceRecognitionFlutter](https://github.com/AvishakeAdhikary/FaceRecognitionFlutter) | MIT | The repository includes `mobilefacenet.tflite`, but its README does not identify the model publisher, weights licence, training dataset, or redistribution terms. Its Flutter/Dart constraints and Firebase ML Vision stack are obsolete for this app. | Do not copy its model or app code. Keep only the general separation between camera, embedding, and enrollment as an architectural reference. |
| [OnDevice-Face-Recognition-Android](https://github.com/shubham0204/OnDevice-Face-Recognition-Android) | Apache-2.0 for repository source | The current Android app uses Kotlin/Compose, CameraX, ObjectBox and ExecuTorch. Its current `FaceNet.kt` loads a separate `model.pte` from Hugging Face; the README's older TFLite/DeepFace description does not fully match the current implementation. Model and training-data redistribution terms are not sufficiently established for copying the weights. The bundled spoof models are anti-spoofing models, not face-mask classifiers. | Do not port the Android app or copy model binaries. Use its separation of embedding generation, vector search, and explicit unknown-match handling as design guidance only. |
| [face_detection_tflite](https://github.com/hugocornellier/face_detection_tflite) | Apache-2.0 | Package 7.0.1 is compatible with the repository's Dart/Flutter floor. Its MediaPipe detector/landmark models and Intel `face-reidentification-retail-0095` embedding weights are documented as Apache-2.0. Intel does not name its training data; the upstream audit considers VGGFace2 likely and explicitly flags the remaining training-data/copyright question. | Integrate the package through a project-owned adapter. Bundle only the back-camera detector, face-landmark model, and Intel embedding model. Keep production/legal review of training-data provenance open. |
| [Masked-Face-Recognition](https://github.com/leowjs/Masked-Face-Recognition) | Owner permission reported directly by the user; no checked-in licence file | Contains a Python/TensorFlow pipeline and a 4,110,762-byte frozen-graph mask detector (`face_mask_detection.pb`, Git blob `67c2be1a834a04fbf21fd077bfe4722ec1250386`). The README reports frame-to-frame identity flicker for masked faces. Owner permission covers the owner's code/model as reported by the user; it does not automatically clear third-party training datasets or sample identity images. | Owner-authorized mask detector is converted to TFLite in CI with upstream Git-blob checksum verification, runtime tensor-shape checks, and numerical parity against the original frozen graph. The Flutter app runs the mask classifier on live YUV420 frames in a worker isolate. Exclude the old recognition model and sample identity database; training-data provenance and real-world accuracy remain separate release gates. |

## Implemented in this branch

- Added `face_detection_tflite: ^7.0.1` as an isolated Flutter dependency.
- Added `FaceEmbeddingEngine`, a project-owned adapter that detects faces and extracts 256-dimensional embeddings from encoded images and live camera frames.
- Added `FaceMaskDetectionEngine`, with checksum-pinned frozen-graph conversion, verified TFLite tensor shapes, numerical parity checks, YUV420 camera preprocessing, SSD anchor decoding, confidence filtering, NMS, and worker-isolate inference.
- Added a dedicated identity-management screen for listing, renaming, deleting one, and clearing all consented local biometric identities.
- Added input validation for embedding dimensions, finite values, non-zero vectors, and caller-supplied similarity thresholds.
- Added unit tests for embedding validation, cosine similarity, and explicit threshold validation.
- Added checksum-verified model bundling to CI for:
  - `face_detection_back.tflite`
  - `face_landmark.tflite`
  - `intel0095_float32.tflite`
- Live camera face embeddings and consent-gated local enrollment are now wired through the camera flow. Embeddings are stored in encrypted app-private storage; no biometric image upload is implemented. Matching remains a possible-match suggestion, not verified identity. See the current implementation and tests.

## Important boundaries

1. **Live-camera identity matching is implemented but not device-validated.** The adapter converts camera frames to a shared rotation-corrected matrix for detection and embedding. Runtime latency, thermal load, dropped-frame impact, and camera rotation behavior still require physical-device testing.
2. **Mask classification is integrated but not accuracy-validated.** The owner-authorized frozen graph is converted and numerically parity-checked against the original model in CI. The live camera engine uses the verified tensor contract and worker-isolate inference. Real-world false-positive/false-negative rates, device latency, thermal load, and color/preprocessing variation still require evaluation on consenting samples and physical devices.
3. **Masked-face identity matching is not validated.** The Intel embedding model's published LFW thresholds are not a validated threshold for masks, this camera, or this target population. The app must not reuse a generic threshold as a production identity decision.
4. **Biometric storage is consent-gated and local.** Explicit enrollment consent, encrypted app-private storage, model-version checks, ambiguous-match handling, and a management UI for rename/delete/clear-all are implemented. An automatic retention policy remains open.
5. **No biometric identity claims.** Temporary tracker IDs remain separate from face embeddings and must never be treated as verified identity.

## Next engineering gates

- Run Flutter CI on this branch and resolve all dependency, native build, model download, analysis, test, and APK failures.
- Measure camera inference latency, memory, thermal load, dropped-frame impact, and audio/video synchronization on physical Android devices.
- Evaluate masked and unmasked samples from consenting participants; calibrate false-accept and false-reject rates separately. Do not deploy identity decisions until the evaluation meets an explicit acceptance target.
- Obtain a documented legal assessment of the Intel model's likely VGGFace2 training-data implications before commercial release.
- Separately document third-party training-data provenance and evaluate mask false-positive/false-negative rates on a representative, consented test set before production use.
