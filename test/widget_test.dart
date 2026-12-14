import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/main.dart';

void main() {
  testWidgets('camera interface fits a compact phone viewport', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ObjectLockApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('audio is configured through camera settings, not separate mic controls', (tester) async {
    await tester.pumpWidget(const ObjectLockApp());
    await tester.pump();

    expect(find.text('Start recording'), findsNothing);
    expect(find.text('Stop recording'), findsNothing);
    expect(find.text('Microphone recording is off'), findsNothing);
    expect(find.text('VIDEO RECORDING OFF'), findsOneWidget);
    expect(find.text('Start video recording'), findsOneWidget);
    expect(find.text('Stop video recording'), findsNothing);
    expect(find.byTooltip('Camera settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
