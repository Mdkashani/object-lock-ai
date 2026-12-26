import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/yuv420_nv21_converter.dart';

void main() {
  test('converts padded Y rows and pixel-strided chroma to VU NV21', () {
    final result = Yuv420Nv21Converter.convert(
      width: 4,
      height: 2,
      y: Yuv420PlaneData(
        bytes: Uint8List.fromList([1, 2, 3, 4, 99, 5, 6, 7, 8, 99]),
        bytesPerRow: 5,
        bytesPerPixel: 1,
      ),
      u: Yuv420PlaneData(
        bytes: Uint8List.fromList([10, 99, 20]),
        bytesPerRow: 3,
        bytesPerPixel: 2,
      ),
      v: Yuv420PlaneData(
        bytes: Uint8List.fromList([30, 99, 40]),
        bytesPerRow: 3,
        bytesPerPixel: 2,
      ),
    );

    expect(result, [1, 2, 3, 4, 5, 6, 7, 8, 30, 10, 40, 20]);
  });

  test('rejects malformed or undersized camera planes safely', () {
    final result = Yuv420Nv21Converter.convert(
      width: 4,
      height: 2,
      y: Yuv420PlaneData(
        bytes: Uint8List.fromList([1, 2, 3]),
        bytesPerRow: 4,
        bytesPerPixel: 1,
      ),
      u: Yuv420PlaneData(
        bytes: Uint8List.fromList([1, 2]),
        bytesPerRow: 2,
        bytesPerPixel: 1,
      ),
      v: Yuv420PlaneData(
        bytes: Uint8List.fromList([1, 2]),
        bytesPerRow: 2,
        bytesPerPixel: 1,
      ),
    );

    expect(result, isNull);
  });
  test('rejects a row stride that would otherwise read into the next row', () {
    final result = Yuv420Nv21Converter.convert(
      width: 4,
      height: 2,
      y: Yuv420PlaneData(
        // The flat buffer is long enough, but each row only has 3 bytes.
        bytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
        bytesPerRow: 3,
        bytesPerPixel: 1,
      ),
      u: Yuv420PlaneData(
        bytes: Uint8List.fromList([1, 2]),
        bytesPerRow: 2,
        bytesPerPixel: 1,
      ),
      v: Yuv420PlaneData(
        bytes: Uint8List.fromList([3, 4]),
        bytesPerRow: 2,
        bytesPerPixel: 1,
      ),
    );

    expect(result, isNull);
  });

}
