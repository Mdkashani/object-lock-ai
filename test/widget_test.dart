import 'package:flutter_test/flutter_test.dart';
import 'package:object_lock_ai/main.dart';

void main() {
  testWidgets('microphone recording is off when the app opens', (tester) async {
    await tester.pumpWidget(const ObjectLockApp());

    expect(find.text('Microphone recording is off'), findsOneWidget);
    expect(find.text('Start recording'), findsOneWidget);
    expect(find.text('Stop recording'), findsNothing);
    expect(find.text('VIDEO RECORDING OFF'), findsOneWidget);
    expect(find.text('Start video recording'), findsOneWidget);
    expect(find.text('Stop video recording'), findsNothing);
  });
}
