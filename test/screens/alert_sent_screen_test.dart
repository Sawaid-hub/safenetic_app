import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenetic_app/screens/alert_sent_screen.dart';

void main() {
  testWidgets('SOS countdown updates in one-second steps without sending early',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: AlertSentScreen(sosDelaySeconds: 4),
    ));
    expect(find.text('4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2'), findsOneWidget);
    // Dispose before expiry so no real emergency network calls are made.
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
