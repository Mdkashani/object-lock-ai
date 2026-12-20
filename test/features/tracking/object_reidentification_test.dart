import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/object_reidentification.dart';
import 'package:object_lock_ai/engines/tracking/multi_person_tracker.dart';

void main() {
  Uint8List patternedFrame({int offset = 0, bool inverted = false}) {
    final bytes = Uint8List(16 * 16);
    for (var y = 0; y < 16; y++) {
      for (var x = 0; x < 16; x++) {
        final value = ((x * 17 + y * 11) % 180) + 30;
        bytes[y * 16 + x] =
            (inverted ? 255 - value : value + offset).clamp(0, 255).toInt();
      }
    }
    return bytes;
  }

  ObjectAppearanceSignature signature(Uint8List frame) =>
      ObjectAppearanceSignature.fromLuma(
        luma: frame,
        width: 16,
        height: 16,
        rowStride: 16,
        pixelStride: 1,
        region: NormalizedRect.fromLTRB(0, 0, 1, 1),
      );

  group('ObjectAppearanceSignature', () {
    test('is stable under uniform brightness changes', () {
      final first = signature(patternedFrame());
      final brighter = signature(patternedFrame(offset: 25));

      expect(first.similarityTo(brighter), greaterThan(0.98));
    });

    test('distinguishes a different spatial appearance', () {
      final first = signature(patternedFrame());
      final inverted = signature(patternedFrame(inverted: true));

      expect(first.similarityTo(inverted), lessThan(0.5));
    });

    test('rejects invalid frame geometry', () {
      expect(
        () => ObjectAppearanceSignature.fromLuma(
          luma: Uint8List(4),
          width: 16,
          height: 16,
          rowStride: 16,
          pixelStride: 1,
          region: NormalizedRect.fromLTRB(0, 0, 1, 1),
        ),
        throwsArgumentError,
      );
    });
  });

  group('ObjectReidentificationGallery', () {
    test("refreshes an object's retention while it remains visible", () {
      final gallery = ObjectReidentificationGallery(
        retention: const Duration(hours: 2),
      );
      final appearance = signature(patternedFrame());
      gallery.remember(
        identityKey: 'object-1',
        label: 'car',
        displayName: 'خودروی آبی',
        signature: appearance,
        timestampMs: 1000,
      );
      gallery.refresh(
        identityKey: 'object-1',
        signature: appearance,
        timestampMs: 60 * 60 * 1000,
      );

      expect(
        gallery.match(
          label: 'car',
          signature: appearance,
          timestampMs: 150 * 60 * 1000,
        )?.identityKey,
        'object-1',
      );
    });

    test('tracker re-identifies a named non-face object after track expiry', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.2,
        smoothingFactor: 1,
        maxTrackAge: const Duration(seconds: 1),
      );
      final appearance = signature(patternedFrame());
      final first = tracker.update([
        PersonDetection(
          box: NormalizedRect.fromLTRB(0.05, 0.1, 0.25, 0.5),
          confidence: 0.95,
          label: 'car',
          appearance: appearance,
        ),
      ], timestampMs: 1000).single;
      final identityKey = tracker.rememberIdentity(
        trackId: first.trackId,
        displayName: 'خودروی آبی',
        timestampMs: 1000,
      );

      final returned = tracker.update([
        PersonDetection(
          box: NormalizedRect.fromLTRB(0.7, 0.1, 0.9, 0.5),
          confidence: 0.95,
          label: 'car',
          appearance: appearance,
        ),
      ], timestampMs: 5000).single;

      expect(returned.trackId, isNot(first.trackId));
      expect(returned.identityKey, identityKey);
    });


    test('matches a named object after its live track has expired', () {
      final gallery = ObjectReidentificationGallery();
      final appearance = signature(patternedFrame());
      gallery.remember(
        identityKey: 'object-1',
        label: 'car',
        displayName: 'خودروی آبی',
        signature: appearance,
        timestampMs: 1000,
      );

      final match = gallery.match(
        label: 'car',
        signature: signature(patternedFrame(offset: 20)),
        timestampMs: 60 * 60 * 1000,
      );

      expect(match?.identityKey, 'object-1');
      expect(match?.displayName, 'خودروی آبی');
    });

    test('never matches across different object categories', () {
      final gallery = ObjectReidentificationGallery();
      final appearance = signature(patternedFrame());
      gallery.remember(
        identityKey: 'object-1',
        label: 'car',
        displayName: 'خودروی آبی',
        signature: appearance,
        timestampMs: 1000,
      );

      expect(
        gallery.match(
          label: 'bus',
          signature: appearance,
          timestampMs: 2000,
        ),
        isNull,
      );
    });

    test('rejects ambiguous matches between visually similar named objects', () {
      final gallery = ObjectReidentificationGallery(
        minimumSimilarity: 0.5,
        minimumMargin: 0.1,
      );
      final appearance = signature(patternedFrame());
      for (final id in ['object-1', 'object-2']) {
        gallery.remember(
          identityKey: id,
          label: 'car',
          displayName: id,
          signature: appearance,
          timestampMs: 1000,
        );
      }

      expect(
        gallery.match(
          label: 'car',
          signature: appearance,
          timestampMs: 2000,
        ),
        isNull,
      );
    });

    test('expires gallery entries after the configured retention window', () {
      final gallery = ObjectReidentificationGallery(
        retention: const Duration(hours: 2),
      );
      final appearance = signature(patternedFrame());
      gallery.remember(
        identityKey: 'object-1',
        label: 'car',
        displayName: 'خودروی آبی',
        signature: appearance,
        timestampMs: 1000,
      );

      expect(
        gallery.match(
          label: 'car',
          signature: appearance,
          timestampMs: 3 * 60 * 60 * 1000,
        ),
        isNull,
      );
    });
  });
}
