import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/multi_person_tracker.dart';
import 'package:object_lock_ai/features/live_camera/pose_target_scheduler.dart';

TrackedPerson track(int id, {String label = 'person'}) => TrackedPerson(
      trackId: id,
      detection: PersonDetection(
        box: NormalizedRect.fromLTRB(0.1, 0.1, 0.4, 0.8),
        confidence: 0.9,
        label: label,
      ),
      iou: 0.8,
    );

void main() {
  group('PoseTargetScheduler', () {
    test('prioritizes the active person and excludes non-person targets', () {
      final scheduler = PoseTargetScheduler();
      final selected = scheduler.select(
        tracked: [
          track(1),
          track(2, label: 'car'),
          track(3),
          track(4),
        ],
        selectedTrackIds: {1, 2, 3, 4},
        activeTrackId: 4,
      );

      expect(selected.map((item) => item.trackId).toList(), [4, 1, 3]);
    });

    test('round-robins remaining selected people beyond the per-cycle cap', () {
      final scheduler = PoseTargetScheduler();
      final tracked = [track(1), track(2), track(3), track(4), track(5)];
      const selected = {1, 2, 3, 4, 5};

      final first = scheduler.select(
        tracked: tracked,
        selectedTrackIds: selected,
        activeTrackId: 1,
      );
      final second = scheduler.select(
        tracked: tracked,
        selectedTrackIds: selected,
        activeTrackId: 1,
      );
      final third = scheduler.select(
        tracked: tracked,
        selectedTrackIds: selected,
        activeTrackId: 1,
      );

      expect(first.map((item) => item.trackId).toList(), [1, 2, 3]);
      expect(second.map((item) => item.trackId).toList(), [1, 3, 4]);
      expect(third.map((item) => item.trackId).toList(), [1, 4, 5]);
    });

    test('schedules without an active focus and resets after targets disappear', () {
      final scheduler = PoseTargetScheduler();
      final tracked = [track(1), track(2), track(3), track(4)];

      final first = scheduler.select(
        tracked: tracked,
        selectedTrackIds: {1, 2, 3, 4},
        activeTrackId: null,
        maxTargets: 2,
      );
      expect(first.map((item) => item.trackId).toList(), [1, 2]);

      expect(
        scheduler.select(
          tracked: const [],
          selectedTrackIds: {1, 2, 3, 4},
          activeTrackId: null,
          maxTargets: 2,
        ),
        isEmpty,
      );
      final afterReset = scheduler.select(
        tracked: tracked,
        selectedTrackIds: {1, 2, 3, 4},
        activeTrackId: null,
        maxTargets: 2,
      );
      expect(afterReset.map((item) => item.trackId).toList(), [1, 2]);
    });

    test('rejects a non-positive inference budget', () {
      expect(
        () => PoseTargetScheduler().select(
          tracked: [track(1)],
          selectedTrackIds: {1},
          activeTrackId: 1,
          maxTargets: 0,
        ),
        throwsArgumentError,
      );
    });
  });
}
