import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/face_landmark_detector.dart';

void main() {
  group('convertYuv420PlanesToNv21', () {
    test('interleaves V then U after the luma plane', () {
      final result = convertYuv420PlanesToNv21(
        width: 4,
        height: 2,
        yBytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
        yRowStride: 4,
        yPixelStride: 1,
        uBytes: Uint8List.fromList([10, 11]),
        uRowStride: 2,
        uPixelStride: 1,
        vBytes: Uint8List.fromList([20, 21]),
        vRowStride: 2,
        vPixelStride: 1,
      );

      expect(result, [1, 2, 3, 4, 5, 6, 7, 8, 20, 10, 21, 11]);
    });

    test('respects padded rows and chroma pixel stride', () {
      final result = convertYuv420PlanesToNv21(
        width: 4,
        height: 2,
        yBytes: Uint8List.fromList([1, 2, 3, 4, 99, 5, 6, 7, 8]),
        yRowStride: 5,
        yPixelStride: 1,
        uBytes: Uint8List.fromList([10, 99, 11]),
        uRowStride: 3,
        uPixelStride: 2,
        vBytes: Uint8List.fromList([20, 99, 21]),
        vRowStride: 3,
        vPixelStride: 2,
      );

      expect(result, [1, 2, 3, 4, 5, 6, 7, 8, 20, 10, 21, 11]);
    });


    test('rejects a row stride that would read into the next row', () {
      expect(
        () => convertYuv420PlanesToNv21(
          width: 4,
          height: 2,
          yBytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
          yRowStride: 3,
          yPixelStride: 1,
          uBytes: Uint8List.fromList([10, 11]),
          uRowStride: 2,
          uPixelStride: 1,
          vBytes: Uint8List.fromList([20, 21]),
          vRowStride: 2,
          vPixelStride: 1,
        ),
        throwsArgumentError,
      );
    });

    test('rejects odd image dimensions and invalid plane layouts', () {
      expect(
        () => convertYuv420PlanesToNv21(
          width: 3,
          height: 2,
          yBytes: Uint8List(6),
          yRowStride: 3,
          yPixelStride: 1,
          uBytes: Uint8List(2),
          uRowStride: 2,
          uPixelStride: 1,
          vBytes: Uint8List(2),
          vRowStride: 2,
          vPixelStride: 1,
        ),
        throwsArgumentError,
      );
    });
  });
}
