import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/detection/nv21_frame_resizer.dart';

void main() {
  test('upscales luma and preserves VU chroma pairs', () {
    final source = Uint8List.fromList([
      1, 2, 3, 4,
      5, 6, 7, 8,
      90, 91, 92, 93,
    ]);
    final result = Nv21FrameResizer.resize(
      bytes: source,
      width: 4,
      height: 2,
      minimumWidth: 8,
      minimumHeight: 4,
      maximumDimension: 16,
    );

    expect(result, isNotNull);
    expect(result!.width, 8);
    expect(result.height, 4);
    expect(result.bytes.take(32), [
      1, 1, 2, 2, 3, 3, 4, 4,
      1, 1, 2, 2, 3, 3, 4, 4,
      5, 5, 6, 6, 7, 7, 8, 8,
      5, 5, 6, 6, 7, 7, 8, 8,
    ]);
    expect(result.bytes.skip(32), [
      90, 91, 90, 91, 92, 93, 92, 93,
      90, 91, 90, 91, 92, 93, 92, 93,
    ]);
  });


  test('preserves portrait ROI aspect ratio while meeting ML Kit input floor', () {
    final source = Uint8List(100 * 300 * 3 ~/ 2);
    final result = Nv21FrameResizer.resize(
      bytes: source,
      width: 100,
      height: 300,
    );

    expect(result, isNotNull);
    expect(result!.width, 480);
    expect(result.height, 1440);
    expect(result.width / result.height, closeTo(100 / 300, 0.001));
  });

  test('does not copy frames that already meet the minimum dimensions', () {
    final source = Uint8List(480 * 360 * 3 ~/ 2);
    final result = Nv21FrameResizer.resize(
      bytes: source,
      width: 480,
      height: 360,
    );

    expect(result, isNotNull);
    expect(result!.bytes, same(source));
    expect(result.width, 480);
    expect(result.height, 360);
  });

  test('rejects invalid frame geometry and malformed buffers', () {
    expect(
      Nv21FrameResizer.resize(
        bytes: Uint8List(10),
        width: 4,
        height: 2,
        minimumWidth: 8,
        minimumHeight: 4,
      ),
      isNull,
    );
    expect(
      Nv21FrameResizer.resize(
        bytes: Uint8List(12),
        width: 3,
        height: 2,
      ),
      isNull,
    );
  });
}
