import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_litert/flutter_litert.dart' show CameraFrameRotation;
import 'package:object_lock_ai/engines/tracking/camera_motion_estimator.dart';

void main() {
  group('CameraMotionEstimator', () {
    Uint8List texture(int width, int height) {
      final bytes = Uint8List(width * height);
      var value = 0x13579BDF;
      for (var i = 0; i < bytes.length; i++) {
        value = (value * 1103515245 + 12345) & 0x7fffffff;
        bytes[i] = 24 + (value % 208);
      }
      return bytes;
    }

    Uint8List translate(
      Uint8List source,
      int width,
      int height,
      int dx,
      int dy,
    ) {
      final result = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final sx = x - dx;
          final sy = y - dy;
          result[y * width + x] = sx >= 0 && sx < width && sy >= 0 && sy < height
              ? source[sy * width + sx]
              : 12;
        }
      }
      return result;
    }

    test('estimates horizontal and vertical camera translation', () {
      const width = 96;
      const height = 72;
      final estimator = CameraMotionEstimator(maximumDimension: 48);
      final first = texture(width, height);
      estimator.estimate(
        width: width,
        height: height,
        luma: first,
        rowStride: width,
      );

      final moved = translate(first, width, height, 6, -4);
      final result = estimator.estimate(
        width: width,
        height: height,
        luma: moved,
        rowStride: width,
      );

      expect(result.isReliable, isTrue);
      expect(result.dxNormalized, closeTo(6 / width, 0.035));
      expect(result.dyNormalized, closeTo(-4 / height, 0.035));
    });

    test('search range scales to full-resolution camera frames', () {
      const width = 1920;
      const height = 1080;
      final estimator = CameraMotionEstimator(maximumDimension: 48);
      final first = texture(width, height);
      estimator.estimate(
        width: width,
        height: height,
        luma: first,
        rowStride: width,
      );
      final moved = translate(first, width, height, 120, -80);
      final result = estimator.estimate(
        width: width,
        height: height,
        luma: moved,
        rowStride: width,
      );

      expect(result.isReliable, isTrue);
      expect(result.dxNormalized, closeTo(120 / width, 0.01));
      expect(result.dyNormalized, closeTo(-80 / height, 0.01));
    });

    test('rejects a textureless frame instead of inventing camera motion', () {
      final estimator = CameraMotionEstimator();
      final flat = Uint8List(64 * 48)..fillRange(0, 64 * 48, 100);
      estimator.estimate(width: 64, height: 48, luma: flat, rowStride: 64);
      final result = estimator.estimate(
        width: 64,
        height: 48,
        luma: Uint8List(64 * 48)..fillRange(0, 64 * 48, 180),
        rowStride: 64,
      );

      expect(result.isReliable, isFalse);
      expect(result.dxNormalized, 0);
      expect(result.dyNormalized, 0);
    });

    test('uses the first frame as baseline and resets cleanly', () {
      final estimator = CameraMotionEstimator();
      final frame = texture(64, 48);
      final first = estimator.estimate(
        width: 64,
        height: 48,
        luma: frame,
        rowStride: 64,
      );
      expect(first.isReliable, isFalse);

      estimator.reset();
      final afterReset = estimator.estimate(
        width: 64,
        height: 48,
        luma: frame,
        rowStride: 64,
      );
      expect(afterReset.isReliable, isFalse);
    });


    test('rotates raw camera motion into upright detector coordinates', () {
      const raw = CameraMotionEstimate(
        dxNormalized: 0.1,
        dyNormalized: -0.2,
        meanResidual: 4,
        uniquenessMargin: 3,
        isReliable: true,
      );

      final clockwise = raw.rotatedToUpright(CameraFrameRotation.cw90);
      expect(clockwise.dxNormalized, 0.2);
      expect(clockwise.dyNormalized, 0.1);

      final upsideDown = raw.rotatedToUpright(CameraFrameRotation.cw180);
      expect(upsideDown.dxNormalized, -0.1);
      expect(upsideDown.dyNormalized, 0.2);

      final counterClockwise = raw.rotatedToUpright(CameraFrameRotation.cw270);
      expect(counterClockwise.dxNormalized, -0.2);
      expect(counterClockwise.dyNormalized, -0.1);

      final unchanged = raw.rotatedToUpright(null);
      expect(unchanged.dxNormalized, 0.1);
      expect(unchanged.dyNormalized, -0.2);
    });

    test('rejects invalid plane geometry', () {
      expect(
        () => CameraMotionEstimator().estimate(
          width: 8,
          height: 8,
          luma: Uint8List(8),
          rowStride: 8,
        ),
        throwsArgumentError,
      );
    });
  });
}
