import 'dart:ui' show Size;

import 'package:flutter/widgets.dart' show Directionality, TextDirection;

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

    // Recording controls are icon buttons with tooltips, not visible text labels.
    expect(find.text('Start recording'), findsNothing);
    expect(find.text('Stop recording'), findsNothing);
    expect(find.text('Microphone recording is off'), findsNothing);
    expect(find.byTooltip('شروع ضبط ویدئو'), findsOneWidget);
    expect(find.byTooltip('Stop video'), findsNothing);
    expect(find.byTooltip('تنظیمات دوربین'), findsOneWidget);
    expect(find.byTooltip('نمایش وضعیت تحلیل'), findsOneWidget);

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Directionality &&
            widget.textDirection == TextDirection.rtl,
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });
}
