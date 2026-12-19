import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/multi_person_tracker.dart';

void main() {
  test('default retention keeps a temporary track and ID through a short exit', () {
    final tracker = MultiPersonTracker();
    final first = tracker.update([
      PersonDetection(
        box: NormalizedRect.fromLTRB(0.05, 0.1, 0.25, 0.6),
        confidence: 0.95,
      ),
    ], timestampMs: 1000);

    expect(tracker.activeTrackIds, {first.single.trackId});
    expect(tracker.update([], timestampMs: 5000), isEmpty);
    expect(tracker.activeTrackIds, {first.single.trackId});

    final returned = tracker.update([
      PersonDetection(
        box: NormalizedRect.fromLTRB(0.06, 0.1, 0.26, 0.6),
        confidence: 0.95,
      ),
    ], timestampMs: 5200);

    expect(returned.single.trackId, first.single.trackId);
  });

  test('expired tracks are removed from active IDs', () {
    final tracker = MultiPersonTracker(
      maxTrackAge: const Duration(milliseconds: 500),
    );
    tracker.update([
      PersonDetection(
        box: NormalizedRect.fromLTRB(0.05, 0.1, 0.25, 0.6),
        confidence: 0.95,
      ),
    ], timestampMs: 1000);

    tracker.update([], timestampMs: 1600);
    expect(tracker.activeTrackIds, isEmpty);
  });
}
