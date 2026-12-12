import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/main.dart';

void main() {
  testWidgets('LIVE mode exposes microphone recording only', (tester) async {
    await tester.pumpWidget(const ObjectLockApp());

    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('RECORD'), findsOneWidget);
    expect(find.text('Microphone recording is off'), findsOneWidget);
    expect(find.text('Start recording'), findsOneWidget);
    expect(find.text('VIDEO RECORDING OFF'), findsNothing);
    expect(find.text('Start video recording'), findsNothing);
  });

  testWidgets('RECORD mode exposes silent video controls only', (tester) async {
    await tester.pumpWidget(const ObjectLockApp());

    await tester.tap(find.text('RECORD'));
    await tester.pump();

    expect(find.text('VIDEO RECORDING OFF'), findsOneWidget);
    expect(find.text('Start video recording'), findsOneWidget);
    expect(find.text('Microphone recording is off'), findsNothing);
    expect(find.text('Start recording'), findsNothing);
  });
}
