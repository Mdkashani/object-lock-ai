#!/usr/bin/env python3
"""Download and convert the owner-authorized frozen-graph mask detector.

The upstream recognition graph and sample identity database are intentionally
not downloaded. The conversion fails closed if graph tensors or output shapes
do not match the preprocessing/postprocessing contract.
"""
from __future__ import annotations

import hashlib
import pathlib
import time
import urllib.error
import urllib.request

import numpy as np
import tensorflow as tf

MODEL_URL = (
    "https://raw.githubusercontent.com/leowjs/Masked-Face-Recognition/"
    "main/face_mask_detection.pb"
)
EXPECTED_GIT_BLOB_SHA = "67c2be1a834a04fbf21fd077bfe4722ec1250386"
ROOT = pathlib.Path(__file__).resolve().parents[1]
MODEL_DIR = ROOT / "assets" / "models"
PB_PATH = MODEL_DIR / "face_mask_detection.pb"
TFLITE_PATH = MODEL_DIR / "face_mask_detection.tflite"

INPUT_NAME = "data_1"
BOX_OUTPUT_NAME = "loc_branch_concat_1/concat"
SCORE_OUTPUT_NAME = "cls_branch_concat_1/concat"
INPUT_SHAPE = [1, 260, 260, 3]
EXPECTED_BOX_SHAPE = [1, 5972, 4]
EXPECTED_SCORE_SHAPE = [1, 5972, 2]


def git_blob_sha(data: bytes) -> str:
    header = f"blob {len(data)}\0".encode("ascii")
    return hashlib.sha1(header + data).hexdigest()


def download_model() -> None:
    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    if not PB_PATH.exists():
        request = urllib.request.Request(
            MODEL_URL, headers={"User-Agent": "ObjectLockAI-model-builder"}
        )
        data = None
        last_error = None
        # GitHub raw occasionally responds with transient 429/5xx errors in CI.
        # Retry transport/server failures only; checksum mismatches fail closed.
        for attempt in range(5):
            try:
                with urllib.request.urlopen(request, timeout=90) as response:
                    data = response.read()
                break
            except urllib.error.HTTPError as error:
                last_error = error
                if error.code not in (408, 425, 429, 500, 502, 503, 504):
                    raise
            except urllib.error.URLError as error:
                last_error = error
            if attempt < 4:
                time.sleep(min(2 ** attempt * 3, 30))
        if data is None:
            raise RuntimeError(
                f"Unable to download mask model after retries: {last_error}"
            ) from last_error
        if git_blob_sha(data) != EXPECTED_GIT_BLOB_SHA:
            raise RuntimeError("Upstream mask model Git blob SHA-1 mismatch.")
        PB_PATH.write_bytes(data)
    data = PB_PATH.read_bytes()
    if git_blob_sha(data) != EXPECTED_GIT_BLOB_SHA:
        raise RuntimeError("Cached mask model Git blob checksum mismatch.")


def convert() -> None:
    graph_def = tf.compat.v1.GraphDef()
    graph_def.ParseFromString(PB_PATH.read_bytes())
    graph = tf.Graph()
    with graph.as_default():
        tf.import_graph_def(graph_def, name="")
    input_tensor = graph.get_tensor_by_name(f"{INPUT_NAME}:0")
    box_tensor = graph.get_tensor_by_name(f"{BOX_OUTPUT_NAME}:0")
    score_tensor = graph.get_tensor_by_name(f"{SCORE_OUTPUT_NAME}:0")

    input_shape = input_tensor.shape.as_list()
    box_shape = box_tensor.shape.as_list()
    score_shape = score_tensor.shape.as_list()
    if input_shape[0] not in (None, 1) or input_shape[1:] != INPUT_SHAPE[1:]:
        raise RuntimeError(f"Unexpected mask input shape: {input_shape}")
    if len(box_shape) != 3 or box_shape[-1] != 4:
        raise RuntimeError(f"Unexpected bbox output rank/channel shape: {box_shape}")
    if len(score_shape) != 3 or score_shape[-1] != 2:
        raise RuntimeError(f"Unexpected class output rank/channel shape: {score_shape}")

    # First execute the frozen graph with a deterministic RGB tensor. This
    # resolves dynamic detection dimensions and establishes the reference output.
    sample = np.random.default_rng(20261218).random(INPUT_SHAPE, dtype=np.float32)
    with tf.compat.v1.Session(graph=graph) as session:
        reference_boxes, reference_scores = session.run(
            [box_tensor, score_tensor], feed_dict={input_tensor: sample}
        )
    if reference_boxes.shape != tuple(EXPECTED_BOX_SHAPE):
        raise RuntimeError(f"Unexpected runtime bbox output shape: {reference_boxes.shape}")
    if reference_scores.shape != tuple(EXPECTED_SCORE_SHAPE):
        raise RuntimeError(f"Unexpected runtime class output shape: {reference_scores.shape}")

    converter = tf.compat.v1.lite.TFLiteConverter.from_frozen_graph(
        str(PB_PATH),
        [INPUT_NAME],
        [BOX_OUTPUT_NAME, SCORE_OUTPUT_NAME],
        input_shapes={INPUT_NAME: INPUT_SHAPE},
    )
    converter.allow_custom_ops = False
    converter.optimizations = []
    model = converter.convert()
    if len(model) < 8 or model[4:8] != b"TFL3":
        raise RuntimeError("Converted file is not a valid TFLite flatbuffer.")
    TFLITE_PATH.write_bytes(model)

    interpreter = tf.lite.Interpreter(model_path=str(TFLITE_PATH))
    interpreter.allocate_tensors()
    inputs = interpreter.get_input_details()
    outputs = interpreter.get_output_details()
    if len(inputs) != 1 or inputs[0]["shape"].tolist() != INPUT_SHAPE:
        raise RuntimeError(f"Unexpected converted input tensors: {inputs}")
    output_by_channels = {int(item["shape"][-1]): item for item in outputs}
    if set(output_by_channels) != {2, 4}:
        raise RuntimeError(f"Unexpected converted output tensors: {[item['shape'].tolist() for item in outputs]}")
    if output_by_channels[4]["shape"].tolist() != EXPECTED_BOX_SHAPE:
        raise RuntimeError(f"Unexpected converted bbox shape: {output_by_channels[4]['shape']}")
    if output_by_channels[2]["shape"].tolist() != EXPECTED_SCORE_SHAPE:
        raise RuntimeError(f"Unexpected converted score shape: {output_by_channels[2]['shape']}")
    interpreter.set_tensor(inputs[0]["index"], sample)
    interpreter.invoke()
    actual_boxes = interpreter.get_tensor(output_by_channels[4]["index"])
    actual_scores = interpreter.get_tensor(output_by_channels[2]["index"])
    np.testing.assert_allclose(actual_boxes, reference_boxes, rtol=1e-3, atol=1e-4)
    np.testing.assert_allclose(actual_scores, reference_scores, rtol=1e-3, atol=1e-4)
    print(f"Mask model converted and parity-checked: {TFLITE_PATH} ({len(model)} bytes)")
    print(f"Mask model input: {inputs[0]['name']} {inputs[0]['shape'].tolist()}")
    for item in outputs:
        print(f"Mask model output: {item['name']} {item['shape'].tolist()}")


if __name__ == "__main__":
    download_model()
    convert()
