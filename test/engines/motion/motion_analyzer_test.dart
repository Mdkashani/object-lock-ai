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
