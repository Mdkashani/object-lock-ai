import '../../engines/tracking/multi_person_tracker.dart';

/// Fair, bounded scheduling of independent pose ROIs for selected people.
class PoseTargetScheduler {
  int _cursor = 0;

  List<TrackedPerson> select({
    required List<TrackedPerson> tracked,
    required Set<int> selectedTrackIds,
    required int? activeTrackId,
    int maxTargets = 3,
  }) {
    if (maxTargets <= 0) {
      throw ArgumentError.value(maxTargets, 'maxTargets', 'Must be positive.');
    }
    final visiblePeople = tracked
        .where((track) =>
            selectedTrackIds.contains(track.trackId) &&
            track.detection.label.toLowerCase() == 'person')
        .toList(growable: false);
    final active = visiblePeople.where(
      (track) => track.trackId == activeTrackId,
    );
    final remaining = visiblePeople
        .where((track) => track.trackId != activeTrackId)
        .toList(growable: false);
    if (remaining.isEmpty) {
      _cursor = 0;
      return active.take(maxTargets).toList(growable: false);
    }

    final start = _cursor % remaining.length;
    final rotated = <TrackedPerson>[
      for (var index = 0; index < remaining.length; index++)
        remaining[(start + index) % remaining.length],
    ];
    final selected = <TrackedPerson>[
      ...active,
      ...rotated,
    ].take(maxTargets).toList(growable: false);
    _cursor = (start + 1) % remaining.length;
    return selected;
  }

  void reset() {
    _cursor = 0;
  }
}
