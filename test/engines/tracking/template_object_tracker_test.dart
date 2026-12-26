import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/template_object_tracker.dart';

Uint8List frameWithPatch({
  int width = 64,
  int height = 48,
  int left = 20,
  int top = 14,
  int patchSize = 10,
}) {
  final bytes = Uint8List(width * height);
  for (var y = 0; y < patchSize; y++) {
    for (var x = 0; x < patchSize; x++) {
      bytes[(top + y) * width + left + x] = ((x * 19 + y * 31 + x * y * 7) % 220) + 20;
    }
  }
  return bytes;
}

void main() {
  group('TemplateObjectTracker', () {
    test('locks a tapped region without requiring a person detection', () {
      final tracker = TemplateObjectTracker();
      final frame = frameWithPatch();
      final selected = tracker.select(
        luma: frame,
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
        target: NormalizedRect.fromLTRB(20 / 64, 14 / 48, 30 / 64, 24 / 48),
      );

      expect(selected, isNotNull);
      expect(tracker.isLocked, isTrue);
    });

    test('follows the same visual patch after it moves', () {
      final tracker = TemplateObjectTracker(searchRadiusFraction: 0.35);
      tracker.select(
        luma: frameWithPatch(),
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
        target: NormalizedRect.fromLTRB(20 / 64, 14 / 48, 30 / 64, 24 / 48),
      );

      final moved = tracker.update(
        luma: frameWithPatch(left: 25, top: 17),
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
      );

      expect(moved, isNotNull);
      expect(moved!.centerX, closeTo(30 / 64, 0.04));
      expect(moved.centerY, closeTo(22 / 48, 0.04));
    });

    test('does not silently jump to a poor visual match', () {
      final tracker = TemplateObjectTracker(maximumMeanAbsoluteError: 2);
      tracker.select(
        luma: frameWithPatch(),
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
        target: NormalizedRect.fromLTRB(20 / 64, 14 / 48, 30 / 64, 24 / 48),
      );

      final lost = tracker.update(
        luma: Uint8List(64 * 48),
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
      );

      expect(lost, isNull);
      expect(tracker.isLocked, isTrue);
    });

    test('clear removes the selected target', () {
      final tracker = TemplateObjectTracker();
      tracker.select(
        luma: frameWithPatch(),
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
        target: NormalizedRect.fromLTRB(20 / 64, 14 / 48, 30 / 64, 24 / 48),
      );

      tracker.clear();

      expect(tracker.isLocked, isFalse);
      expect(tracker.update(
        luma: frameWithPatch(),
        width: 64,
        height: 48,
        rowStride: 64,
        pixelStride: 1,
      ), isNull);
    });
  });
}
