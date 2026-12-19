import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenetic_app/widgets/dashboard/status_card.dart';

void main() {
  testWidgets('StatusCard renders correctly without continuous animations',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const StatusCard(isMonitoring: true),
        ),
      ),
    );

    // Verify it renders the expected text
    expect(find.text('Protection active'), findsOneWidget);
    expect(find.text('Automatic detection enabled'), findsOneWidget);

    // Check for icons
    expect(find.byIcon(Icons.shield_rounded), findsOneWidget);

    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
