# Face detection and embedding model attribution

The application uses the `face_detection_tflite` Flutter package (Apache-2.0) and the following model files downloaded by its checksum-verifying CLI:

- `face_detection_back.tflite` — Google MediaPipe BlazeFace, Apache-2.0.
- `face_landmark.tflite` — Google MediaPipe Face Mesh, Apache-2.0.
- `intel0095_float32.tflite` — Intel Open Model Zoo `face-reidentification-retail-0095`, release 2023.0, Apache-2.0.

Sources:
- https://github.com/hugocornellier/face_detection_tflite
- https://github.com/google-ai-edge/mediapipe
- https://github.com/openvinotoolkit/open_model_zoo

The upstream package's `LICENSE` and `NOTICE` contain the full applicable notices and model provenance. The Intel model card does not identify its training dataset; VGGFace2 is a documented inference, not a confirmed fact. The upstream README notes the dataset's withdrawal and unresolved questions about whether its terms or image copyrights affect trained weights. This uncertainty is recorded in `docs/FOUR_REPOSITORY_AUDIT.md` and requires legal review before commercial release.

No model binary is copied into source control. CI downloads the exact selected files and verifies their SHA-256 values before analysis and build.
