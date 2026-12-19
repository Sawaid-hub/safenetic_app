import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenetic_app/screens/sos_incoming_alert_screen.dart';

void main() {
  testWidgets('emergency screen becomes visually idle after entrance',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home:
          SosIncomingAlertScreen(userName: 'Test contact', alertType: 'manual'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('EMERGENCY ALERT'), findsOneWidget);
    expect(find.text('ACKNOWLEDGE'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
