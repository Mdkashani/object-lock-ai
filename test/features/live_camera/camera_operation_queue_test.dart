import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/features/live_camera/camera_operation_queue.dart';

void main() {
  group('CameraOperationQueue', () {
    test('serializes operations in submission order', () async {
      final queue = CameraOperationQueue();
      final gate = Completer<void>();
      final events = <String>[];

      final first = queue.run(() async {
        events.add('first-start');
        await gate.future;
        events.add('first-end');
      });
      final second = queue.run(() async {
        events.add('second-start');
      });

      await Future<void>.delayed(Duration.zero);
      expect(events, ['first-start']);
      gate.complete();
      await Future.wait([first, second]);
      expect(events, ['first-start', 'first-end', 'second-start']);
    });

    test('continues processing after an operation fails', () async {
      final queue = CameraOperationQueue();
      var ranSecond = false;

      final failed = queue.run<void>(() async {
        throw StateError('expected failure');
      });
      final next = queue.run(() async {
        ranSecond = true;
        return 42;
      });

      await expectLater(failed, throwsStateError);
      expect(await next, 42);
      expect(ranSecond, isTrue);
    });
  });
}
