# Generated on-device models

The owner-authorized mask detector is fetched from its upstream source and converted to TensorFlow Lite during CI by `tool/convert_mask_model.py`. The conversion script verifies the upstream Git blob SHA-1 and expected graph tensor shapes before creating `face_mask_detection.tflite`.

Do not commit the generated model or the upstream identity recognition weights/database. The model's third-party training-data provenance remains a separate evaluation and release gate.
