# Four-repository face and mask integration audit

Review date: 2026-12-16

## Decision summary

The four repositories are not four interchangeable modules. They contain overlapping detection/embedding code, different model formats, incompatible application stacks, and different licensing evidence. The integration therefore reuses only the smallest compatible component and does not copy entire applications or model binaries blindly.

| Source | Code licence | Model / data findings | Decision |
|---|---|---|---|
| [FaceRecognitionFlutter](https://github.com/AvishakeAdhikary/FaceRecognitionFlutter) | MIT | The repository includes `mobilefacenet.tflite`, but its README does not identify the model publisher, weights licence, training dataset, or redistribution terms. Its Flutter/Dart constraints and Firebase ML Vision stack are obsolete for this app. | Do not copy its model or app code. Keep only the general separation between camera, embedding, and enrollment as an architectural reference. |
| [OnDevice-Face-Recognition-Android](https://github.com/shubham0204/OnDevice-Face-Recognition-Android) | Apache-2.0 for repository source | The current Android app uses Kotlin/Compose, CameraX, ObjectBox and ExecuTorch. Its current `FaceNet.kt` loads a separate `model.pte` from Hugging Face; the README's older TFLite/DeepFace description does not fully match the current implementation. Model and training-data redistribution terms are not sufficiently established for copying the weights. The bundled spoof models are anti-spoofing models, not face-mask classifiers. | Do not port the Android app or copy model binaries. Use its separation of embedding generation, vector search, and explicit unknown-match handling as design guidance only. |
| [face_detection_tflite](https://github.com/hugocornellier/face_detection_tflite) | Apache-2.0 | Package 7.0.1 is compatible with the repository's Dart/Flutter floor. Its MediaPipe detector/landmark models and Intel `face-reidentification-retail-0095` embedding weights are documented as Apache-2.0. Intel does not name its training data; the upstream audit considers VGGFace2 likely and explicitly flags the remaining training-data/copyright question. | Integrate the package through a project-owned adapter. Bundle only the back-camera detector, face-landmark model, and Intel embedding model. Keep production/legal review of training-data provenance open. |
| [Masked-Face-Recognition](https://github.com/leowjs/Masked-Face-Recognition) | No repository licence file found | Contains a Python/TensorFlow pipeline, a 4 MB mask detector, a roughly 98 MB recognition model and sample identity images. The README reports frame-to-frame identity flicker for masked faces. The repository does not establish redistribution rights for code, weights, or sample data. | Do not copy code, weights, or sample images. Do not claim masked-face recognition from this source. |

## Implemented in this branch

- Added `face_detection_tflite: ^7.0.1` as an isolated Flutter dependency.
- Added `FaceEmbeddingEngine`, a project-owned adapter that detects all faces in an encoded JPEG/PNG and extracts one 256-dimensional embedding per face.
- Added input validation for embedding dimensions, finite values, non-zero vectors, and caller-supplied similarity thresholds.
- Added unit tests for embedding validation, cosine similarity, and explicit threshold validation.
- Added checksum-verified model bundling to CI for:
  - `face_detection_back.tflite`
  - `face_landmark.tflite`
  - `intel0095_float32.tflite`
- The adapter does not store embeddings, name people, upload biometric data, or infer identity without a caller-controlled comparison threshold.

## Important boundaries

1. **This is not yet a live-camera identity pipeline.** The current camera callback supplies YUV camera frames. The adapter deliberately accepts encoded JPEG/PNG bytes and is not yet wired into the live frame callback. A frame conversion and performance-budget design must be tested before enabling per-frame embeddings.
2. **This is not a mask detector.** MediaPipe selfie segmentation separates people from the background; it does not classify whether a person is wearing a face mask. The only mask detector in the four sources is in the unlicensed Python repository and is excluded.
3. **Masked-face identity matching is not validated.** The Intel embedding model's published LFW thresholds are not a validated threshold for masks, this camera, or this target population. The app must not reuse a generic threshold as a production identity decision.
4. **No enrollment database is added yet.** Before persistent enrollment, add explicit consent, encrypted app-private storage, per-person deletion, retention controls, and a clear unknown/ambiguous result.
5. **No biometric identity claims.** Temporary tracker IDs remain separate from face embeddings and must never be treated as verified identity.

## Next engineering gates

- Run Flutter CI on this branch and resolve all dependency, native build, model download, analysis, test, and APK failures.
- Add encoded-frame conversion and bounded scheduling only after measuring latency, memory, thermal load, and dropped-frame impact on a physical Android device.
- Evaluate masked and unmasked samples from consenting participants; calibrate false-accept and false-reject rates separately. Do not deploy identity decisions until the evaluation meets an explicit acceptance target.
- Obtain a documented legal assessment of the Intel model's likely VGGFace2 training-data implications before commercial release.
- Keep the mask-classification feature blocked until a model with documented source, weight licence, training-data provenance, and acceptable masked/unmasked evaluation is selected.
