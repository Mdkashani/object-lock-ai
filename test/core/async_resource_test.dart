import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/core/async_resource.dart';

void main() {
  group('AsyncResource', () {
    test('coalesces concurrent acquisitions into one creation', () async {
      final completer = Completer<Object>();
      var createCount = 0;
      final resource = AsyncResource<Object>(
        create: () {
          createCount++;
          return completer.future;
        },
        dispose: (_) async {},
      );

      final first = resource.acquire();
      final second = resource.acquire();
      expect(createCount, 1);

      final value = Object();
      completer.complete(value);
      expect(await first, same(value));
      expect(await second, same(value));
      expect(resource.value, same(value));
    });

    test('disposes a resource created while disposal is waiting', () async {
      final completer = Completer<Object>();
      final value = Object();
      var disposeCount = 0;
      final resource = AsyncResource<Object>(
        create: () => completer.future,
        dispose: (item) async {
          expect(item, same(value));
          disposeCount++;
        },
      );

      final acquisition = resource.acquire();
      final disposal = resource.dispose();
      completer.complete(value);

      await expectLater(acquisition, throwsStateError);
      await disposal;
      expect(disposeCount, 1);
      expect(resource.value, isNull);
    });

    test('can be acquired again after disposal completes', () async {
      var createCount = 0;
      var disposeCount = 0;
      final resource = AsyncResource<int>(
        create: () async => ++createCount,
        dispose: (_) async => disposeCount++,
      );

      expect(await resource.acquire(), 1);
      await resource.dispose();
      expect(await resource.acquire(), 2);
      expect(createCount, 2);
      expect(disposeCount, 1);
    });
  });
}

// Intentionally test-only: implementation is absent on this branch.
