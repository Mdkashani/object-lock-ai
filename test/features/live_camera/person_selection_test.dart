import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/multi_person_tracker.dart';
import 'package:object_lock_ai/features/live_camera/person_selection.dart';

void main() {
  TrackedPerson person(int id, double left, double top, double right, double bottom) {
    return TrackedPerson(
      trackId: id,
      detection: PersonDetection(
        box: NormalizedRect.fromLTRB(left, top, right, bottom),
        confidence: 0.9,
      ),
      iou: 0,
    );
  }

  group('hitTestTrackedPerson', () {
    test('selects the person whose cover-fitted box contains the tap', () {
      final result = hitTestTrackedPerson(
        people: [person(7, 0.25, 0.25, 0.75, 0.75)],
        position: const Offset(100, 50),
        imageSize: const Size(100, 100),
        viewSize: const Size(200, 100),
      );

      expect(result, 7);
    });

    test('does not select a box cropped outside the visible preview', () {
      final result = hitTestTrackedPerson(
        people: [person(7, 0.0, 0.25, 0.1, 0.75)],
        position: const Offset(10, 100),
        imageSize: const Size(100, 100),
        viewSize: const Size(100, 200),
      );

      expect(result, isNull);
    });

    test('accounts for front-camera mirroring', () {
      final result = hitTestTrackedPerson(
        people: [person(3, 0.0, 0.25, 0.25, 0.75)],
        position: const Offset(25, 50),
        imageSize: const Size(100, 100),
        viewSize: const Size(100, 100),
        mirror: true,
      );

      expect(result, isNull);
    });

    test('chooses the closest box when hit regions overlap', () {
      final result = hitTestTrackedPerson(
        people: [
          person(1, 0.1, 0.1, 0.8, 0.9),
          person(2, 0.4, 0.1, 0.9, 0.9),
        ],
        position: const Offset(70, 50),
        imageSize: const Size(100, 100),
        viewSize: const Size(100, 100),
      );

      expect(result, 2);
    });

    test('returns null for invalid preview dimensions', () {
      final result = hitTestTrackedPerson(
        people: [person(1, 0.1, 0.1, 0.4, 0.4)],
        position: const Offset(20, 20),
        imageSize: const Size(0, 100),
        viewSize: const Size(100, 100),
      );

      expect(result, isNull);
    });
  });

  group('mapPreviewTapToNormalizedPoint', () {
    test('inverts the center-crop transform for a full-bleed preview', () {
      final point = mapPreviewTapToNormalizedPoint(
        position: const Offset(100, 10),
        imageSize: const Size(100, 100),
        viewSize: const Size(200, 100),
      );

      expect(point, isNotNull);
      expect(point!.dx, closeTo(0.5, 0.0001));
      expect(point.dy, closeTo(0.3, 0.0001));
    });

    test('maps front-camera taps through the horizontal mirror', () {
      final point = mapPreviewTapToNormalizedPoint(
        position: const Offset(25, 50),
        imageSize: const Size(100, 100),
        viewSize: const Size(100, 100),
        mirror: true,
      );

      expect(point, isNotNull);
      expect(point!.dx, closeTo(0.75, 0.0001));
      expect(point.dy, closeTo(0.5, 0.0001));
    });

    test('rejects invalid dimensions and non-finite tap positions', () {
      expect(
        mapPreviewTapToNormalizedPoint(
          position: const Offset(double.nan, 10),
          imageSize: const Size(100, 100),
          viewSize: const Size(100, 100),
        ),
        isNull,
      );
      expect(
        mapPreviewTapToNormalizedPoint(
          position: const Offset(10, 10),
          imageSize: const Size(0, 100),
          viewSize: const Size(100, 100),
        ),
        isNull,
      );
    });
  });

}
