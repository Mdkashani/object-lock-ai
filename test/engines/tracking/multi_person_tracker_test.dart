import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/geometry/normalized_rect.dart';
import 'package:object_lock_ai/engines/tracking/multi_person_tracker.dart';

void main() {
  NormalizedRect box(double left, double top, double right, double bottom) =>
      NormalizedRect.fromLTRB(left, top, right, bottom);

  group('MultiPersonTracker', () {
    test('assigns stable temporary IDs to detections across adjacent frames', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.3,
        maxTrackAge: const Duration(seconds: 2),
      );

      final first = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);
      final second = tracker.update([
        PersonDetection(box: box(0.11, 0.1, 0.31, 0.5), confidence: 0.92),
      ], timestampMs: 1100);

      expect(first.single.trackId, 1);
      expect(second.single.trackId, 1);
    });

    test('smooths small box jitter while following a track', () {
      final tracker = MultiPersonTracker(smoothingFactor: 0.5);
      tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);

      final result = tracker.update([
        PersonDetection(box: box(0.2, 0.1, 0.4, 0.5), confidence: 0.95),
      ], timestampMs: 1100);

      expect(result.single.detection.box.left, closeTo(0.15, 0.0001));
      expect(result.single.detection.box.right, closeTo(0.35, 0.0001));
    });

    test('creates distinct IDs for multiple people in one frame', () {
      final tracker = MultiPersonTracker();
      final result = tracker.update([
        PersonDetection(box: box(0.05, 0.1, 0.2, 0.6), confidence: 0.95),
        PersonDetection(box: box(0.7, 0.1, 0.9, 0.6), confidence: 0.90),
      ], timestampMs: 1000);

      expect(result.map((person) => person.trackId).toSet(), {1, 2});
    });

    test('does not associate different object categories to one track', () {
      final tracker = MultiPersonTracker(minimumIou: 0.1);
      final first = tracker.update([
        PersonDetection(
          box: box(0.1, 0.1, 0.4, 0.6),
          confidence: 0.95,
          label: 'person',
        ),
      ], timestampMs: 1000);
      final second = tracker.update([
        PersonDetection(
          box: box(0.11, 0.1, 0.41, 0.6),
          confidence: 0.95,
          label: 'car',
        ),
      ], timestampMs: 1100);

      expect(first.single.trackId, 1);
      expect(second.single.trackId, 2);
    });

    test('does not reuse a track for two detections in the same frame', () {
      final tracker = MultiPersonTracker(minimumIou: 0.1);
      tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.4, 0.6), confidence: 0.95),
      ], timestampMs: 1000);

      final result = tracker.update([
        PersonDetection(box: box(0.11, 0.1, 0.41, 0.6), confidence: 0.95),
        PersonDetection(box: box(0.12, 0.1, 0.42, 0.6), confidence: 0.80),
      ], timestampMs: 1100);

      expect(result.map((person) => person.trackId).toSet().length, 2);
    });

    test('zero minimum IoU never matches boxes with no overlap', () {
      final tracker = MultiPersonTracker(minimumIou: 0);
      final first = tracker.update([
        PersonDetection(box: box(0.05, 0.1, 0.2, 0.6), confidence: 0.95),
      ], timestampMs: 1000);
      final second = tracker.update([
        PersonDetection(box: box(0.7, 0.1, 0.9, 0.6), confidence: 0.95),
      ], timestampMs: 1100);

      expect(first.single.trackId, 1);
      expect(second.single.trackId, 2);
    });

    test('keeps unmatched tracks temporarily but does not emit them as detections', () {
      final tracker = MultiPersonTracker(
        maxTrackAge: const Duration(seconds: 2),
      );
      tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);

      expect(tracker.update([], timestampMs: 1500), isEmpty);
      expect(tracker.activeTrackCount, 1);
    });

    test('expires stale tracks and never reuses their IDs', () {
      final tracker = MultiPersonTracker(
        maxTrackAge: const Duration(milliseconds: 500),
      );
      tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);

      final result = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1600);

      expect(result.single.trackId, 2);
    });

    test('handles empty frames before any track exists', () {
      final tracker = MultiPersonTracker();
      expect(tracker.update([], timestampMs: 1000), isEmpty);
      expect(tracker.activeTrackCount, 0);
    });

    test('rejects timestamps that move backwards', () {
      final tracker = MultiPersonTracker();
      tracker.update([], timestampMs: 1000);
      expect(
        () => tracker.update([], timestampMs: 999),
        throwsArgumentError,
      );
    });

    test('recovers an existing track with a low-confidence detection', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.2,
        highConfidenceThreshold: 0.6,
        lowConfidenceThreshold: 0.1,
      );
      final first = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);

      final recovered = tracker.update([
        PersonDetection(box: box(0.11, 0.1, 0.31, 0.5), confidence: 0.35),
      ], timestampMs: 1100);

      expect(first.single.trackId, 1);
      expect(recovered.single.trackId, 1);
      expect(recovered.single.detection.confidence, 0.35);
    });

    test('does not create a new track from low-confidence detections', () {
      final tracker = MultiPersonTracker(
        highConfidenceThreshold: 0.6,
        lowConfidenceThreshold: 0.1,
      );

      final result = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.35),
      ], timestampMs: 1000);

      expect(result, isEmpty);
      expect(tracker.activeTrackCount, 0);
    });

    test('matches high-confidence detections before low-confidence recovery', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.2,
        highConfidenceThreshold: 0.6,
        lowConfidenceThreshold: 0.1,
      );
      tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);

      final result = tracker.update([
        PersonDetection(box: box(0.11, 0.1, 0.31, 0.5), confidence: 0.9),
        PersonDetection(box: box(0.12, 0.1, 0.32, 0.5), confidence: 0.3),
      ], timestampMs: 1100);

      expect(result, hasLength(1));
      expect(result.single.trackId, 1);
      expect(result.single.detection.confidence, 0.9);
      expect(tracker.activeTrackCount, 1);
    });

    test('recovers a low-confidence detection after a temporary empty frame', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.2,
        highConfidenceThreshold: 0.6,
        lowConfidenceThreshold: 0.1,
      );
      final first = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);
      expect(tracker.update([], timestampMs: 1100), isEmpty);

      final recovered = tracker.update([
        PersonDetection(box: box(0.12, 0.1, 0.32, 0.5), confidence: 0.3),
      ], timestampMs: 1200);

      expect(first.single.trackId, 1);
      expect(recovered.single.trackId, 1);
    });

    test('rejects inverted high and low confidence thresholds', () {
      expect(
        () => MultiPersonTracker(
          highConfidenceThreshold: 0.2,
          lowConfidenceThreshold: 0.3,
        ),
        throwsArgumentError,
      );
    });

    test('keeps the same ID through fast consistent movement using motion prediction', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.25,
        smoothingFactor: 1,
      );
      final first = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);
      final second = tracker.update([
        PersonDetection(box: box(0.2, 0.1, 0.4, 0.5), confidence: 0.95),
      ], timestampMs: 1100);
      final third = tracker.update([
        PersonDetection(box: box(0.35, 0.1, 0.55, 0.5), confidence: 0.95),
      ], timestampMs: 1200);

      expect(first.single.trackId, 1);
      expect(second.single.trackId, 1);
      expect(third.single.trackId, 1);
      expect(third.single.detection.box.left, closeTo(0.35, 0.0001));
    });


    test('preserves a track when camera pan shifts the whole scene', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.25,
        smoothingFactor: 1,
      );
      final first = tracker.update([
        PersonDetection(
          box: box(0.1, 0.1, 0.3, 0.5),
          confidence: 0.95,
        ),
      ], timestampMs: 1000);

      final afterCameraPan = tracker.update([
        PersonDetection(
          box: box(0.25, 0.1, 0.45, 0.5),
          confidence: 0.95,
        ),
      ], timestampMs: 1100, cameraMotionDx: 0.15);

      expect(first.single.trackId, 1);
      expect(afterCameraPan.single.trackId, 1);
    });

    test('does not double-count consecutive camera pan in velocity prediction', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.25,
        smoothingFactor: 1,
      );
      final first = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.95),
      ], timestampMs: 1000);
      final second = tracker.update([
        PersonDetection(box: box(0.2, 0.1, 0.4, 0.5), confidence: 0.95),
      ], timestampMs: 1100, cameraMotionDx: 0.1);
      final third = tracker.update([
        PersonDetection(box: box(0.3, 0.1, 0.5, 0.5), confidence: 0.95),
      ], timestampMs: 1200, cameraMotionDx: 0.1);

      expect(first.single.trackId, 1);
      expect(second.single.trackId, 1);
      expect(third.single.trackId, 1);
    });

    test('preserves track IDs as two same-class subjects cross paths', () {
      final tracker = MultiPersonTracker(
        minimumIou: 0.25,
        smoothingFactor: 1,
      );

      final first = tracker.update([
        PersonDetection(box: box(0.1, 0.1, 0.3, 0.5), confidence: 0.99),
        PersonDetection(box: box(0.7, 0.1, 0.9, 0.5), confidence: 0.95),
      ], timestampMs: 1000);
      final second = tracker.update([
        PersonDetection(box: box(0.2, 0.1, 0.4, 0.5), confidence: 0.99),
        PersonDetection(box: box(0.6, 0.1, 0.8, 0.5), confidence: 0.95),
      ], timestampMs: 1100);
      final crossing = tracker.update([
        PersonDetection(box: box(0.35, 0.1, 0.55, 0.5), confidence: 0.99),
        PersonDetection(box: box(0.45, 0.1, 0.65, 0.5), confidence: 0.95),
      ], timestampMs: 1200);
      final afterCrossing = tracker.update([
        PersonDetection(box: box(0.55, 0.1, 0.75, 0.5), confidence: 0.99),
        PersonDetection(box: box(0.25, 0.1, 0.45, 0.5), confidence: 0.95),
      ], timestampMs: 1300);

      expect(first.map((item) => item.trackId), [1, 2]);
      expect(second.map((item) => item.trackId), [1, 2]);
      expect(crossing.map((item) => item.trackId), [1, 2]);
      expect(afterCrossing.map((item) => item.trackId), [1, 2]);
    });

  });
}
