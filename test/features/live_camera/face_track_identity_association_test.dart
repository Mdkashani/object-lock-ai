import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/multi_person_tracker.dart';
import 'package:object_lock_ai/features/live_camera/face_track_identity_association.dart';

void main() {
  TrackedPerson track(int id, double l, double t, double r, double b) =>
      TrackedPerson(
        trackId: id,
        detection: PersonDetection(
          box: NormalizedRect.fromLTRB(l, t, r, b),
          confidence: 0.95,
        ),
        iou: 0,
      );

  group('associateFaceToTrack', () {
    test('associates a face with the body track containing its center', () {
      expect(
        associateFaceToTrack(
          faceBounds: const Rect.fromLTRB(40, 10, 70, 50),
          imageSize: const Size(200, 200),
          tracks: [track(7, 0.1, 0.05, 0.5, 0.9)],
        ),
        7,
      );
    });

    test('does not attach a face to an unrelated or non-overlapping object', () {
      expect(
        associateFaceToTrack(
          faceBounds: const Rect.fromLTRB(140, 10, 170, 50),
          imageSize: const Size(200, 200),
          tracks: [track(7, 0.1, 0.05, 0.5, 0.9)],
        ),
        isNull,
      );
    });

    test('chooses the smallest containing person box when boxes overlap', () {
      expect(
        associateFaceToTrack(
          faceBounds: const Rect.fromLTRB(90, 20, 110, 50),
          imageSize: const Size(200, 200),
          tracks: [
            track(1, 0.1, 0.0, 0.8, 0.9),
            track(2, 0.35, 0.05, 0.7, 0.8),
          ],
        ),
        2,
      );
    });

    test('rejects invalid face geometry and image dimensions', () {
      expect(
        associateFaceToTrack(
          faceBounds: const Rect.fromLTRB(10, 10, 10, 30),
          imageSize: const Size(200, 200),
          tracks: [track(1, 0, 0, 1, 1)],
        ),
        isNull,
      );
      expect(
        associateFaceToTrack(
          faceBounds: const Rect.fromLTRB(10, 10, 20, 30),
          imageSize: const Size(0, 200),
          tracks: [track(1, 0, 0, 1, 1)],
        ),
        isNull,
      );
    });
  });

  group('resolveUniqueFaceTrackIdentities', () {
    test('resolves independent identities for multiple tracks', () {
      final result = resolveUniqueFaceTrackIdentities([
        const FaceTrackIdentityCandidate(
          trackId: 1, identityId: 'a', displayName: 'Ali', similarity: 0.91,
        ),
        const FaceTrackIdentityCandidate(
          trackId: 2, identityId: 'b', displayName: 'Sara', similarity: 0.88,
        ),
      ]);

      expect(result.keys, {1, 2});
      expect(result[1]!.displayName, 'Ali');
      expect(result[2]!.displayName, 'Sara');
    });

    test('rejects ambiguous top matches for one track', () {
      final result = resolveUniqueFaceTrackIdentities([
        const FaceTrackIdentityCandidate(
          trackId: 1, identityId: 'a', displayName: 'Ali', similarity: 0.91,
        ),
        const FaceTrackIdentityCandidate(
          trackId: 1, identityId: 'b', displayName: 'Reza', similarity: 0.89,
        ),
      ]);

      expect(result, isEmpty);
    });

    test('never assigns one enrolled identity to two simultaneous tracks', () {
      final result = resolveUniqueFaceTrackIdentities([
        const FaceTrackIdentityCandidate(
          trackId: 1, identityId: 'a', displayName: 'Ali', similarity: 0.91,
        ),
        const FaceTrackIdentityCandidate(
          trackId: 2, identityId: 'a', displayName: 'Ali', similarity: 0.90,
        ),
      ]);

      expect(result, isEmpty);
    });

    test('keeps the clearly stronger track when duplicate identity candidates differ', () {
      final result = resolveUniqueFaceTrackIdentities([
        const FaceTrackIdentityCandidate(
          trackId: 1, identityId: 'a', displayName: 'Ali', similarity: 0.96,
        ),
        const FaceTrackIdentityCandidate(
          trackId: 2, identityId: 'a', displayName: 'Ali', similarity: 0.72,
        ),
      ]);

      expect(result.keys, {1});
    });
  });
}
