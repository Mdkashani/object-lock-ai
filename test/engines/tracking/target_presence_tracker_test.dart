import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/engines/tracking/target_presence_tracker.dart';

void main() {
  group('TargetPresenceTracker', () {
    final start = DateTime.utc(2026, 12, 11, 10, 0);
    late TargetPresenceTracker tracker;

    setUp(() {
      tracker = TargetPresenceTracker(targetId: 'object-45');
    });

    test('starts visible with no absence history', () {
      expect(tracker.isOutOfFrame, isFalse);
      expect(tracker.absenceHistory, isEmpty);
    });

    test('records an out-of-frame transition once', () {
      tracker.recordOutOfFrame(start);
      tracker.recordOutOfFrame(start.add(const Duration(seconds: 5)));

      expect(tracker.isOutOfFrame, isTrue);
      expect(tracker.absentSince, start);
      expect(tracker.absenceHistory, isEmpty);
    });

    test('records return time and exact absence duration', () {
      final returned = start.add(const Duration(minutes: 5, seconds: 20));
      tracker.recordOutOfFrame(start);
      tracker.recordReturned(returned);

      expect(tracker.isOutOfFrame, isFalse);
      expect(tracker.absenceHistory, hasLength(1));
      expect(tracker.absenceHistory.single.startedAt, start);
      expect(tracker.absenceHistory.single.returnedAt, returned);
      expect(tracker.absenceHistory.single.duration,
          const Duration(minutes: 5, seconds: 20));
    });

    test('ignores a return when no absence is active', () {
      tracker.recordReturned(start);
      expect(tracker.absenceHistory, isEmpty);
      expect(tracker.isOutOfFrame, isFalse);
    });

    test('rejects timestamps earlier than the active transition', () {
      tracker.recordOutOfFrame(start);
      expect(
        () => tracker.recordReturned(start.subtract(const Duration(seconds: 1))),
        throwsArgumentError,
      );
    });
  });
}
