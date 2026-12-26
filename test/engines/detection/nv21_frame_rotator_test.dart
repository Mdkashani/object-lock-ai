import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/nv21_frame_rotator.dart';

void main() {
  // 4x2 luma plus a 2x1 chroma plane containing two VU samples.
  final source = Uint8List.fromList([
    1, 2, 3, 4,
    5, 6, 7, 8,
    90, 91, 92, 93,
  ]);

  group('Nv21FrameRotator', () {
    test('rotates luma and VU chroma 90 degrees clockwise', () {
      final result = Nv21FrameRotator.rotate(
        bytes: source,
        width: 4,
        height: 2,
        rotationDegrees: 90,
      );

      expect(result, isNotNull);
      expect(result!.width, 2);
      expect(result.height, 4);
      expect(result.bytes.take(8), [5, 1, 6, 2, 7, 3, 8, 4]);
      expect(result.bytes.skip(8), [90, 91, 92, 93]);
    });

    test('rotates luma and VU chroma 180 degrees', () {
      final result = Nv21FrameRotator.rotate(
        bytes: source,
        width: 4,
        height: 2,
        rotationDegrees: 180,
      );

      expect(result, isNotNull);
      expect(result!.width, 4);
      expect(result.height, 2);
      expect(result.bytes.take(8), [8, 7, 6, 5, 4, 3, 2, 1]);
      expect(result.bytes.skip(8), [92, 93, 90, 91]);
    });

    test('rotates luma and VU chroma 270 degrees clockwise', () {
      final result = Nv21FrameRotator.rotate(
        bytes: source,
        width: 4,
        height: 2,
        rotationDegrees: 270,
      );

      expect(result, isNotNull);
      expect(result!.width, 2);
      expect(result.height, 4);
      expect(result.bytes.take(8), [4, 8, 3, 7, 2, 6, 1, 5]);
      expect(result.bytes.skip(8), [92, 93, 90, 91]);
    });

    test('keeps zero-degree frames without copying their bytes', () {
      final result = Nv21FrameRotator.rotate(
        bytes: source,
        width: 4,
        height: 2,
        rotationDegrees: 0,
      );

      expect(result, isNotNull);
      expect(result!.bytes, same(source));
      expect(result.width, 4);
      expect(result.height, 2);
    });

    test('rejects unsupported rotation, odd dimensions and malformed data', () {
      expect(
        Nv21FrameRotator.rotate(
          bytes: source,
          width: 4,
          height: 2,
          rotationDegrees: 45,
        ),
        isNull,
      );
      expect(
        Nv21FrameRotator.rotate(
          bytes: source,
          width: 3,
          height: 2,
          rotationDegrees: 0,
        ),
        isNull,
      );
      expect(
        Nv21FrameRotator.rotate(
          bytes: Uint8List(3),
          width: 4,
          height: 2,
          rotationDegrees: 0,
        ),
        isNull,
      );
    });
  });
}
