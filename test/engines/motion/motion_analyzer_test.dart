import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/motion/motion_analyzer.dart';

void main() {
  group('MotionAnalyzer', () {
    test('uses the first frame only as a baseline', () {
      final result = MotionAnalyzer().analyze(
        width: 8,
        height: 8,
        luma: Uint8List(64)..fillRange(0, 64, 80),
        rowStride: 8,
      );
      expect(result.isMotion, isFalse);
      expect(result.changedRatio, 0);
    });

    test('does not report motion for an unchanged frame', () {
      final analyzer = MotionAnalyzer();
      final frame = Uint8List(64)..fillRange(0, 64, 80);
      analyzer.analyze(width: 8, height: 8, luma: frame, rowStride: 8);
      final result = analyzer.analyze(
        width: 8,
        height: 8,
        luma: Uint8List.fromList(frame),
        rowStride: 8,
      );
      expect(result.isMotion, isFalse);
      expect(result.changedRatio, 0);
    });

    test('detects a localized moving region without classifying it as global', () {
      final analyzer = MotionAnalyzer();
      final baseline = Uint8List(64)..fillRange(0, 64, 40);
      analyzer.analyze(width: 8, height: 8, luma: baseline, rowStride: 8);
      final changed = Uint8List.fromList(baseline);
      for (var y = 2; y < 6; y++) {
        for (var x = 2; x < 6; x++) {
          changed[y * 8 + x] = 220;
        }
      }
      final result = analyzer.analyze(
        width: 8,
        height: 8,
        luma: changed,
        rowStride: 8,
      );
      expect(result.isMotion, isTrue);
      expect(result.changedRatio, greaterThan(0.1));
      expect(result.isGlobalChange, isFalse);
    });

    test('compensates for a uniform exposure change', () {
      final analyzer = MotionAnalyzer();
      analyzer.analyze(
        width: 8,
        height: 8,
        luma: Uint8List(64)..fillRange(0, 64, 60),
        rowStride: 8,
      );
      final result = analyzer.analyze(
        width: 8,
        height: 8,
        luma: Uint8List(64)..fillRange(0, 64, 130),
        rowStride: 8,
      );
      expect(result.isMotion, isFalse);
      expect(result.changedRatio, 0);
    });

    test('flags a broad scene change separately', () {
      final analyzer = MotionAnalyzer();
      final baseline = Uint8List(64);
      for (var i = 0; i < baseline.length; i++) {
        baseline[i] = i.isEven ? 20 : 220;
      }
      analyzer.analyze(width: 8, height: 8, luma: baseline, rowStride: 8);
      final changed = Uint8List.fromList(baseline);
      for (var i = 0; i < changed.length; i++) {
        changed[i] = baseline[i] == 20 ? 220 : 20;
      }
      final result = analyzer.analyze(
        width: 8,
        height: 8,
        luma: changed,
        rowStride: 8,
      );
      expect(result.isMotion, isTrue);
      expect(result.isGlobalChange, isTrue);
    });

    test('detects motion affecting more than half of the sampled image', () {
      final analyzer = MotionAnalyzer();
      final baseline = Uint8List(100);
      for (var i = 0; i < baseline.length; i++) {
        baseline[i] = 30 + (i % 7) * 5;
      }
      analyzer.analyze(width: 10, height: 10, luma: baseline, rowStride: 10);
      final changed = Uint8List.fromList(baseline);
      for (var i = 0; i < 70; i++) {
        changed[i] = (changed[i] + 80).clamp(0, 255).toInt();
      }
      final result = analyzer.analyze(
        width: 10,
        height: 10,
        luma: changed,
        rowStride: 10,
      );
      expect(result.isMotion, isTrue);
      expect(result.changedRatio, greaterThan(0.1));
    });

    test('compensates for a small global camera translation', () {
      final analyzer = MotionAnalyzer();
      const width = 32;
      const height = 32;
      final baseline = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          baseline[y * width + x] =
              (((x * 73856093) ^ (y * 19349663) ^ (x * y * 83492791)) % 220) + 10;
        }
      }
      analyzer.analyze(
        width: width,
        height: height,
        luma: baseline,
        rowStride: width,
      );
      final translated = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final sourceX = (x + 2).clamp(0, width - 1);
          translated[y * width + x] = baseline[y * width + sourceX];
        }
      }

      final result = analyzer.analyze(
        width: width,
        height: height,
        luma: translated,
        rowStride: width,
      );

      expect(result.isGlobalChange, isFalse);
      expect(result.isCameraMotion, isTrue);
    });

    test('reports a synthetic camera pan as a broad scene change', () {
      final analyzer = MotionAnalyzer();
      const width = 16;
      const height = 16;
      final baseline = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          baseline[y * width + x] = (((x * 73856093) ^ (y * 19349663) ^ (x * y * 83492791)) % 220) + 10;
        }
      }
      analyzer.analyze(
        width: width,
        height: height,
        luma: baseline,
        rowStride: width,
      );
      final panned = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          panned[y * width + x] =
              baseline[y * width + ((x + 1) % width)];
        }
      }
      final result = analyzer.analyze(
        width: width,
        height: height,
        luma: panned,
        rowStride: width,
      );
      expect(result.isMotion, isTrue);
      expect(result.isGlobalChange, isFalse);
      expect(result.isCameraMotion, isTrue);
    });

    test('does not report low-amplitude luma noise as motion', () {
      final analyzer = MotionAnalyzer();
      final baseline = Uint8List(100)..fillRange(0, 100, 100);
      analyzer.analyze(width: 10, height: 10, luma: baseline, rowStride: 10);
      final noisy = Uint8List(100);
      for (var i = 0; i < noisy.length; i++) {
        noisy[i] = 96 + (i % 9);
      }
      final result = analyzer.analyze(
        width: 10,
        height: 10,
        luma: noisy,
        rowStride: 10,
      );
      expect(result.isMotion, isFalse);
    });

    test('supports padded rows and pixel stride', () {
      final analyzer = MotionAnalyzer();
      final baseline = Uint8List(28);
      final changed = Uint8List(28);
      for (var y = 0; y < 4; y++) {
        for (var x = 0; x < 4; x++) {
          baseline[y * 7 + x * 2] = 30;
          changed[y * 7 + x * 2] = x < 2 ? 30 : 220;
        }
      }
      analyzer.analyze(
        width: 4,
        height: 4,
        luma: baseline,
        rowStride: 7,
        pixelStride: 2,
      );
      final result = analyzer.analyze(
        width: 4,
        height: 4,
        luma: changed,
        rowStride: 7,
        pixelStride: 2,
      );
      expect(result.isMotion, isTrue);
    });

    test('reset clears the previous frame', () {
      final analyzer = MotionAnalyzer();
      analyzer.analyze(
        width: 8,
        height: 8,
        luma: Uint8List(64)..fillRange(0, 64, 20),
        rowStride: 8,
      );
      analyzer.reset();
      final result = analyzer.analyze(
        width: 8,
        height: 8,
        luma: Uint8List(64)..fillRange(0, 64, 230),
        rowStride: 8,
      );
      expect(result.isMotion, isFalse);
    });

    test('rejects invalid plane geometry', () {
      expect(
        () => MotionAnalyzer().analyze(
          width: 8,
          height: 8,
          luma: Uint8List(10),
          rowStride: 8,
        ),
        throwsArgumentError,
      );
    });
  });
}
