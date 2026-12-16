import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/features/live_camera/person_selection.dart';

void main() {
  group('vehicle tap-region selection', () {
    test('recognizes supported vehicle categories case-insensitively', () {
      expect(isVehicleObjectCategory('car'), isTrue);
      expect(isVehicleObjectCategory('TRUCK'), isTrue);
      expect(isVehicleObjectCategory('Bus'), isTrue);
      expect(isVehicleObjectCategory('motorcycle'), isTrue);
      expect(isVehicleObjectCategory('person'), isFalse);
      expect(isVehicleObjectCategory('bicycle'), isFalse);
    });

    test('creates a normalized subregion around the tapped vehicle point', () {
      final region = createVehicleTapRegion(
        normalizedTap: const Offset(0.5, 0.5),
        imageSize: const Size(1000, 500),
      );

      expect(region, isNotNull);
      expect(region!.left, closeTo(0.48, 0.0001));
      expect(region.top, closeTo(0.46, 0.0001));
      expect(region.right, closeTo(0.52, 0.0001));
      expect(region.bottom, closeTo(0.54, 0.0001));
    });

    test('keeps tap regions inside image bounds near each corner', () {
      final region = createVehicleTapRegion(
        normalizedTap: const Offset(0, 0),
        imageSize: const Size(1000, 500),
      );

      expect(region, isNotNull);
      expect(region!.left, 0);
      expect(region.top, 0);
      expect(region.right, greaterThan(0));
      expect(region.bottom, greaterThan(0));
      expect(region.right, lessThanOrEqualTo(1));
      expect(region.bottom, lessThanOrEqualTo(1));
    });

    test('rejects invalid tap geometry', () {
      expect(
        createVehicleTapRegion(
          normalizedTap: const Offset(double.nan, 0.5),
          imageSize: const Size(1000, 500),
        ),
        isNull,
      );
      expect(
        createVehicleTapRegion(
          normalizedTap: const Offset(0.5, 0.5),
          imageSize: const Size(0, 500),
        ),
        isNull,
      );
    });
  });
}
