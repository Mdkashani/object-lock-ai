import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/nv21_region_cropper.dart';

void main() {
  test('crops Y and interleaved VU planes with even-aligned origin', () {
    const width = 8;
    const height = 8;
    final bytes = Uint8List(width * height * 3 ~/ 2);
    for (var i = 0; i < width * height; i++) {
      bytes[i] = i;
    }
    for (var i = width * height; i < bytes.length; i++) {
      bytes[i] = i;
    }

    final crop = Nv21RegionCropper.crop(
      bytes: bytes,
      frameWidth: width,
      frameHeight: height,
      left: 0.25,
      top: 0.25,
      right: 0.75,
      bottom: 0.75,
      paddingFraction: 0,
    );

    expect(crop, isNotNull);
    expect(crop!.left.isEven, isTrue);
    expect(crop.top.isEven, isTrue);
    expect(crop.width, 4);
    expect(crop.height, 4);
    expect(crop.bytes.take(4), [18, 19, 20, 21]);
    expect(crop.fullFrameX(0), crop.left / width);
    expect(crop.fullFrameY(0), crop.top / height);
  });

  test('pads and clamps region at frame edges', () {
    final bytes = Uint8List(16 * 16 * 3 ~/ 2);
    final crop = Nv21RegionCropper.crop(
      bytes: bytes,
      frameWidth: 16,
      frameHeight: 16,
      left: 0,
      top: 0,
      right: 0.25,
      bottom: 0.25,
      paddingFraction: 0.2,
    );
    expect(crop, isNotNull);
    expect(crop!.left, 0);
    expect(crop.top, 0);
    expect(crop.width, greaterThan(0));
    expect(crop.height, greaterThan(0));
  });

  test('rejects invalid boxes, odd frame dimensions and malformed buffers', () {
    final bytes = Uint8List(8 * 8 * 3 ~/ 2);
    Nv21Region? run({
      int width = 8,
      int height = 8,
      Uint8List? data,
      double left = 0.1,
      double top = 0.1,
      double right = 0.8,
      double bottom = 0.8,
    }) => Nv21RegionCropper.crop(
      bytes: data ?? bytes,
      frameWidth: width,
      frameHeight: height,
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );

    expect(run(left: 0.8, right: 0.2), isNull);
    expect(run(left: double.nan), isNull);
    expect(run(width: 7), isNull);
    expect(run(data: Uint8List(4)), isNull);
  });
}
