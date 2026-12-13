import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/main.dart';

void main() {
  testWidgets('camera placeholder fits a compact phone viewport', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;

    await tester.pumpWidget(const ObjectLockApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('microphone recording is off when the app opens', (tester) async {
    await tester.pumpWidget(const ObjectLockApp());

    expect(find.text('Microphone recording is off'), findsOneWidget);
    expect(find.text('Start recording'), findsOneWidget);
    expect(find.text('Stop recording'), findsNothing);
    expect(find.text('VIDEO RECORDING OFF'), findsOneWidget);
    expect(find.text('Start video recording'), findsOneWidget);
    expect(find.text('Stop video recording'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
