import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';

void main() {
  group('NormalizedRect', () {
    test('clamps coordinates to the normalized image bounds', () {
      final rect = NormalizedRect.fromLTRB(-0.2, 0.1, 1.2, 0.9);
      expect(rect.left, 0);
      expect(rect.top, 0.1);
      expect(rect.right, 1);
      expect(rect.bottom, 0.9);
    });

    test('rejects rectangles with zero or negative area', () {
      expect(() => NormalizedRect.fromLTRB(0.5, 0.2, 0.5, 0.8), throwsArgumentError);
    });

    test('rejects NaN coordinates', () {
      expect(
        () => NormalizedRect.fromLTRB(0.1, 0.1, double.nan, 0.9),
        throwsArgumentError,
      );
    });

    test('rejects infinite coordinates', () {
      expect(
        () => NormalizedRect.fromLTRB(0.1, 0.1, double.infinity, 0.9),
        throwsArgumentError,
      );
    });

    test('exposes center and dimensions', () {
      final rect = NormalizedRect.fromLTRB(0.2, 0.3, 0.8, 0.9);
      expect(rect.width, closeTo(0.6, 1e-9));
      expect(rect.height, closeTo(0.6, 1e-9));
      expect(rect.centerX, closeTo(0.5, 1e-9));
      expect(rect.centerY, closeTo(0.6, 1e-9));
    });
  });
}
