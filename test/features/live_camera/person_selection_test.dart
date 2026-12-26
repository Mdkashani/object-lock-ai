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

  test('empty detector frames cannot produce a selectable target', () {
    expect(
      hitTestTrackedPerson(
        people: const [],
        position: const Offset(50, 50),
        imageSize: const Size(100, 100),
        viewSize: const Size(100, 100),
      ),
      isNull,
    );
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


  group('SelectedTargetLock', () {
    test('updates only from the selected track ID when other subjects move', () {
      final lock = SelectedTargetLock()
        ..select(
          trackId: 7,
          box: NormalizedRect.fromLTRB(0.1, 0.1, 0.3, 0.5),
        );

      lock.updateFromTracks([
        person(8, 0.6, 0.1, 0.8, 0.5),
        person(7, 0.2, 0.1, 0.4, 0.5),
      ]);

      expect(lock.trackId, 7);
      expect(lock.box!.left, closeTo(0.2, 0.0001));
      expect(lock.isLost, isFalse);
    });

    test('does not jump to another subject when the selected track disappears', () {
      final originalBox = NormalizedRect.fromLTRB(0.1, 0.1, 0.3, 0.5);
      final lock = SelectedTargetLock()
        ..select(trackId: 7, box: originalBox);

      lock.updateFromTracks([person(8, 0.6, 0.1, 0.8, 0.5)]);

      expect(lock.trackId, 7);
      expect(lock.box, same(originalBox));
      expect(lock.isLost, isTrue);
    });

    test('recovers the same selected track after a temporary missed frame', () {
      final lock = SelectedTargetLock()
        ..select(
          trackId: 7,
          box: NormalizedRect.fromLTRB(0.1, 0.1, 0.3, 0.5),
        );

      lock.updateFromTracks([]);
      expect(lock.isLost, isTrue);

      lock.updateFromTracks([person(7, 0.25, 0.1, 0.45, 0.5)]);

      expect(lock.isLost, isFalse);
      expect(lock.box!.left, closeTo(0.25, 0.0001));
    });

    test('uses visual fallback only for manually selected regions', () {
      final manual = SelectedTargetLock()
        ..select(
          trackId: null,
          box: NormalizedRect.fromLTRB(0.1, 0.1, 0.2, 0.2),
        );
      final nextBox = NormalizedRect.fromLTRB(0.3, 0.3, 0.4, 0.4);
      manual.updateFromVisualTracking(nextBox);
      expect(manual.box, same(nextBox));
      expect(manual.isLost, isFalse);

      final identity = SelectedTargetLock()
        ..select(
          trackId: 7,
          box: NormalizedRect.fromLTRB(0.1, 0.1, 0.2, 0.2),
        );
      identity.updateFromVisualTracking(nextBox);
      expect(identity.box!.left, closeTo(0.1, 0.0001));
    });
  });

  group('MultiTargetSelection', () {
    test('adds multiple subjects and toggles an already selected subject off', () {
      final selection = MultiTargetSelection();
      final first = person(1, 0.1, 0.1, 0.3, 0.4);
      final second = person(2, 0.6, 0.1, 0.8, 0.4);

      expect(selection.toggle(first), isTrue);
      expect(selection.toggle(second), isTrue);
      expect(selection.selectedTrackIds, {1, 2});
      expect(selection.count, 2);

      expect(selection.toggle(first), isFalse);
      expect(selection.selectedTrackIds, {2});
      expect(selection.count, 1);
    });


    test('bounds simultaneous selected tracks to the pose scheduling budget', () {
      final selection = MultiTargetSelection();
      for (var id = 1; id <= MultiTargetSelection.maximumSelectedTracks; id++) {
        expect(
          selection.toggle(person(id, 0.1, 0.1, 0.3, 0.4)),
          isTrue,
        );
      }

      expect(selection.count, MultiTargetSelection.maximumSelectedTracks);
      expect(selection.canAddMore, isFalse);
      expect(selection.toggle(person(99, 0.5, 0.1, 0.7, 0.4)), isFalse);
      expect(selection.selectedTrackIds, {1, 2, 3, 4, 5, 6});
    });

    test('updates every selected subject independently', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4))
        ..toggle(person(2, 0.6, 0.1, 0.8, 0.4));

      selection.updateFromTracks([
        person(1, 0.2, 0.1, 0.4, 0.4),
        person(2, 0.5, 0.1, 0.7, 0.4),
      ]);

      expect(selection.boxes[1]!.left, closeTo(0.2, 0.0001));
      expect(selection.boxes[2]!.left, closeTo(0.5, 0.0001));
      expect(selection.lostTrackIds, isEmpty);
    });

    test('marks a missing subject lost without adopting another subject', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4))
        ..toggle(person(2, 0.6, 0.1, 0.8, 0.4));

      selection.updateFromTracks([person(2, 0.55, 0.1, 0.75, 0.4)]);

      expect(selection.lostTrackIds, {1});
      expect(selection.boxes[1]!.left, closeTo(0.1, 0.0001));
      expect(selection.boxes[2]!.left, closeTo(0.55, 0.0001));
    });

    test('recovers the same selected subject and supports explicit removal', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4));

      selection.updateFromTracks([]);
      expect(selection.lostTrackIds, {1});

      selection.updateFromTracks([person(1, 0.2, 0.1, 0.4, 0.4)]);
      expect(selection.lostTrackIds, isEmpty);
      expect(selection.boxes[1]!.left, closeTo(0.2, 0.0001));

      expect(selection.remove(1), isTrue);
      expect(selection.count, 0);
      expect(selection.remove(1), isFalse);
    });

    test('stores names per track and keeps the remaining active target', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4));
      expect(selection.activeTrackId, 1);
      expect(selection.setName(1, 'Person One'), isTrue);

      selection.toggle(person(2, 0.6, 0.1, 0.8, 0.4));
      expect(selection.activeTrackId, 2);
      expect(selection.setName(2, 'Person Two'), isTrue);
      expect(selection.names, {1: 'Person One', 2: 'Person Two'});

      selection.toggle(person(2, 0.6, 0.1, 0.8, 0.4));
      expect(selection.activeTrackId, 1);
      expect(selection.nameFor(2), isNull);
      expect(selection.nameFor(1), 'Person One');

      selection.clearActiveSelection();
      expect(selection.activeTrackId, isNull);
      expect(selection.nameFor(1), 'Person One');
    });

    test('rebinds a LOST named target only after confirmed identity match', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4))
        ..setName(1, 'Mostafa');
      selection.updateFromTracks([]);

      expect(
        selection.rebindLostTrack(
          previousTrackId: 1,
          nextTrackId: 3,
          nextBox: NormalizedRect.fromLTRB(0.2, 0.1, 0.4, 0.4),
        ),
        isTrue,
      );
      expect(selection.selectedTrackIds, {3});
      expect(selection.lostTrackIds, isEmpty);
      expect(selection.nameFor(3), 'Mostafa');
      expect(selection.activeTrackId, 3);
    });

    test('does not rebind a visible or unselected track', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4));

      expect(
        selection.rebindLostTrack(
          previousTrackId: 1,
          nextTrackId: 2,
          nextBox: NormalizedRect.fromLTRB(0.2, 0.1, 0.4, 0.4),
        ),
        isFalse,
      );
    });

    test('clear removes all selected subjects and lost markers', () {
      final selection = MultiTargetSelection()
        ..toggle(person(1, 0.1, 0.1, 0.3, 0.4))
        ..toggle(person(2, 0.6, 0.1, 0.8, 0.4));
      selection.updateFromTracks([]);

      selection.clear();

      expect(selection.count, 0);
      expect(selection.boxes, isEmpty);
      expect(selection.lostTrackIds, isEmpty);
      expect(selection.names, isEmpty);
      expect(selection.activeTrackId, isNull);
    });
  });
}
